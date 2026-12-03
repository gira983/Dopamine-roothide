#import "DopamineKRW.h"
#import <dlfcn.h>
#import <sys/sysctl.h>
#import <dirent.h>
#import <unistd.h>
#import <libjailbreak/libjailbreak.h>
#import <libjailbreak/primitives.h>
#import <libjailbreak/primitives_IOSurface.h>
#import <libjailbreak/translation.h>
#import <libjailbreak/kcall_arm64.h>
#import <libjailbreak/physrw.h>
#import "XPF/src/xpf.h"
#import "kexploit/kutils.h"
#import "kexploit/offsets.h"
#import <libgrabkernel2/libgrabkernel2.h>
#import "LogTextView.h"
#import <stdarg.h>
#import <fcntl.h>
#import <unistd.h>
#import <string.h>
#import <stdio.h>

#define KDY_ENABLE_TITAN 0
#define KDY_DRYRUN 0
#define KDY_ENABLE_TRANSLATION 0
#define KDY_ENABLE_PHYSRW 0

static BOOL gReady;
static BOOL gOffsetsReady;
static BOOL gHasIOSurfaceOffsets;
static void *gDarkSword;
static void *gTitan;
static void *gJB;

// Unbuffered file log survives a kernel panic, unlike the chain log buffer.
static void kdy_log(const char *fmt, ...) {
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/DopamineKRW.log"];
    int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        write(fd, buf, strlen(buf));
        fsync(fd);
        close(fd);
    }
    log_user("%s", buf);
}

static void *kdy_open_framework(NSString *name) {
    NSString *path = [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:
        [NSString stringWithFormat:@"Frameworks/%@.framework/%@", name, name]];
    return dlopen(path.fileSystemRepresentation, RTLD_NOW);
}


static NSString *kdy_sysctl_string(const char *name) {
    char buf[256] = {0};
    size_t size = sizeof(buf) - 1;
    if (sysctlbyname(name, buf, &size, NULL, 0) != 0) return nil;
    return [NSString stringWithUTF8String:buf];
}

static BOOL kdy_grab_kernelcache_lara(NSString *outPath) {
    void *h = dlopen("@rpath/libgrabkernel2.dylib", RTLD_NOW);
    if (!h) h = dlopen("@executable_path/Frameworks/libgrabkernel2.dylib", RTLD_NOW);
    if (!h) {
        kdy_log("[DopamineKRW] donor libgrabkernel2 load failed: %s\n", dlerror());
        return NO;
    }
    BOOL (*fn)(NSString *) = (BOOL (*)(NSString *))dlsym(h, "grab_kernelcache");
    if (!fn) {
        kdy_log("[DopamineKRW] donor grab_kernelcache missing\n");
        return NO;
    }
    kdy_log("[DopamineKRW] donor grab_kernelcache -> %s\n", outPath.UTF8String);
    return fn(outPath);
}

static BOOL kdy_file_contains_build(NSString *path, NSString *build);

static BOOL kdy_kernelcache_magic(NSString *path) {
    NSFileHandle *h = [NSFileHandle fileHandleForReadingAtPath:path];
    NSData *d = [h readDataOfLength:2];
    [h closeFile];
    if (d.length == 2) {
        const uint8_t *b = d.bytes;
        if (b[0] == 0x30 && b[1] == 0x84) return YES;
    }
    return NO;
}

static BOOL kdy_kernelcache_valid(NSString *path, NSString *build) {
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return NO;
    if (kdy_kernelcache_magic(path)) return YES;
    return build ? kdy_file_contains_build(path, build) : NO;
}

static BOOL kdy_file_contains_build(NSString *path, NSString *build) {
    if (!path || !build) return NO;
    NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    NSData *needle = [build dataUsingEncoding:NSUTF8StringEncoding];
    if (!data || !needle) return NO;
    return [data rangeOfData:needle options:0 range:NSMakeRange(0, data.length)].location != NSNotFound;
}

static NSString *kdy_remembered_path(void) {
    NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/kernelcache.path"];
    NSString *s = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil];
    if (s.length && [[NSFileManager defaultManager] fileExistsAtPath:s]) return s;
    return nil;
}

static void kdy_remember_path(NSString *path) {
    NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/kernelcache.path"];
    [path writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static NSString *kdy_cached_kernelcache(void) {
    NSString *docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/kernelcache"];
    NSString *marker = [docs stringByAppendingString:@".build"];
    NSString *build = kdy_sysctl_string("kern.osversion");
    NSString *cached = [NSString stringWithContentsOfFile:marker encoding:NSUTF8StringEncoding error:nil];
    if (![[NSFileManager defaultManager] fileExistsAtPath:docs]) return nil;
    if (build && cached && [cached isEqualToString:build]) return docs;
    if (kdy_kernelcache_valid(docs, build)) {
        if (build) [build writeToFile:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
        return docs;
    }
    return nil;
}

static void kdy_cache_kernelcache(NSString *src) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/kernelcache"];
    NSString *marker = [docs stringByAppendingString:@".build"];
    if ([src isEqualToString:docs]) return;
    [fm removeItemAtPath:docs error:nil];
    if ([fm copyItemAtPath:src toPath:docs error:nil]) {
        NSString *build = kdy_sysctl_string("kern.osversion");
        if (build) [build writeToFile:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

static NSString *kdy_kernelcache_path(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *inApp = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"kernelcache"];
    if ([fm fileExistsAtPath:inApp]) return inApp;
    NSString *cached = kdy_cached_kernelcache();
    if (cached) return cached;
    NSString *remembered = kdy_remembered_path();
    if (remembered) { kdy_cache_kernelcache(remembered); return remembered; }
    const char *hash = get_bootManifestHash();
    if (hash) {
        NSString *preboot = [NSString stringWithFormat:@"/private/preboot/%s/System/Library/Caches/com.apple.kernelcaches/kernelcache", hash];
        if ([fm fileExistsAtPath:preboot]) {
            kdy_remember_path(preboot); kdy_cache_kernelcache(preboot); return preboot;
        }
    }
    static const char *knownHashes[] = {
        "E24576819347DBC971312582B8E7EDA46049558DE956CBFF02CFD25D54D1DB1D762560C8644E4C6AF6E0B32A411C96A2",
        NULL
    };
    for (int i = 0; knownHashes[i]; i++) {
        NSString *preboot = [NSString stringWithFormat:@"/private/preboot/%s/System/Library/Caches/com.apple.kernelcaches/kernelcache", knownHashes[i]];
        if ([fm fileExistsAtPath:preboot]) {
            kdy_remember_path(preboot); kdy_cache_kernelcache(preboot); return preboot;
        }
    }
    DIR *dir = opendir("/private/preboot");
    if (dir) {
        struct dirent *ent;
        while ((ent = readdir(dir))) {
            if (ent->d_name[0] == '.') continue;
            NSString *preboot = [NSString stringWithFormat:@"/private/preboot/%s/System/Library/Caches/com.apple.kernelcaches/kernelcache", ent->d_name];
            if ([fm fileExistsAtPath:preboot]) {
                closedir(dir); kdy_remember_path(preboot); kdy_cache_kernelcache(preboot); return preboot;
            }
        }
        closedir(dir);
    }
    kdy_log("[DopamineKRW] preboot kernelcache unavailable, fetching exact build\n");
    NSString *docsDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
    NSString *build = kdy_sysctl_string("kern.osversion");
    NSString *model = kdy_sysctl_string("hw.machine");
    NSString *board = kdy_sysctl_string("hw.target");
    NSString *osStr = [[UIDevice currentDevice] systemVersion];
    NSString *donorOut = [docsDir stringByAppendingPathComponent:@"kernelcache"];
    NSString *donorErr = [docsDir stringByAppendingPathComponent:@"grabkernel.err"];
    int savedErr = dup(2);
    int errFd = open(donorErr.fileSystemRepresentation, O_CREAT | O_WRONLY | O_TRUNC, 0644);
    if (errFd >= 0) dup2(errFd, 2);
    BOOL fetched = kdy_grab_kernelcache_lara(donorOut);
    fflush(stderr);
    if (errFd >= 0) { dup2(savedErr, 2); close(errFd); }
    if (savedErr >= 0) close(savedErr);
    NSString *errText = [NSString stringWithContentsOfFile:donorErr encoding:NSUTF8StringEncoding error:nil];
    if (errText.length) kdy_log("[DopamineKRW] donor stderr: %s\n", errText.UTF8String);
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:donorOut error:nil];
    uint8_t head[16] = {0};
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:donorOut];
    NSData *hd = [fh readDataOfLength:sizeof(head)];
    [fh closeFile];
    if (hd.length) memcpy(head, hd.bytes, hd.length);
    kdy_log("[DopamineKRW] donor ret=%d size=%llu head=%02x%02x%02x%02x\n",
            fetched, (unsigned long long)[attrs fileSize], head[0], head[1], head[2], head[3]);
    if (fetched && kdy_kernelcache_valid(donorOut, build)) {
        kdy_remember_path(donorOut);
        kdy_cache_kernelcache(donorOut);
        return donorOut;
    }
    fetched = NO;
    if (build && model && board) {
        fetched = grab_images_for(osStr, build, model, board, docsDir);
        kdy_log("[DopamineKRW] grab_images_for ret=%d build=%s\n", fetched, build.UTF8String);
    }
    NSString *docs = [docsDir stringByAppendingPathComponent:@"kernelcache"];
    if (!fetched || !kdy_kernelcache_valid(docs, build)) {
        kdy_log("[DopamineKRW] exact fetch failed, trying latest firmware\n");
        fetched = grab_images(docsDir);
        if (!fetched || !kdy_kernelcache_valid(docs, build)) {
            [fm removeItemAtPath:docs error:nil];
            kdy_log("[DopamineKRW] kernelcache not found\n");
            return nil;
        }
    }
    kdy_remember_path(docs);
    kdy_cache_kernelcache(docs);
    return docs;
}

// DarkSword reads kernel fields through koffsetof()/ksymbol(), which come from
// XPF patchfinding. Without this the exploit writes through zeroed offsets and
// the kernel panics in mbuf_watchdog.
static BOOL kdy_prepare_offsets(void) {
    if (gOffsetsReady) return YES;
    offsets_init();
    NSString *path = kdy_kernelcache_path();
    if (!path) {
        kdy_log("[DopamineKRW] kernelcache not found\n");
        return NO;
    }
    kdy_log("[DopamineKRW] xpf start %s\n", path.fileSystemRepresentation);
    if (xpf_start_with_kernel_path(path.fileSystemRepresentation) != 0) {
        kdy_log("[DopamineKRW] xpf start failed: %s\n", xpf_get_error() ?: "?");
        return NO;
    }
    const char *all[] = {"translation","trustcache","sandbox","physmap","struct","physrw","IOSurface"};
    xpc_object_t dict = xpc_dictionary_create_empty();
    int n = 0;
    for (int i = 0; i < 7; i++) {
        const char *one[] = { all[i], NULL };
        xpc_object_t d = xpf_construct_offset_dictionary(one);
        if (!d) {
            kdy_log("[DopamineKRW] xpf skip %s: %s\n", all[i], xpf_get_error() ?: "?");
            continue;
        }
        xpc_dictionary_apply(d, ^bool(const char *k, xpc_object_t v) {
            xpc_dictionary_set_value(dict, k, v);
            return true;
        });
        n++;
        if (strcmp(all[i], "IOSurface") == 0) gHasIOSurfaceOffsets = YES;
    }
    kdy_log("[DopamineKRW] xpf sets=%d iosurface=%d\n", n, gHasIOSurfaceOffsets);
    uint64_t staticBase = gXPF.kernelBase;
    if (staticBase == 0) staticBase = 0xfffffff007004000ULL; // canonical static kernel base, iOS 15-16
    xpc_dictionary_set_uint64(dict, "kernelConstant.staticBase", staticBase);
    jbinfo_initialize_dynamic_offsets(dict);
    jbinfo_initialize_hardcoded_offsets();
    uint32_t kv;
    if ((kv = (uint32_t)koffsetof(thread, machine_kstackptr))) off_thread_machine_kstackptr = kv;
    if ((kv = (uint32_t)koffsetof(thread, machine_contextData))) off_thread_machine_contextdata = kv;
    if ((kv = (uint32_t)koffsetof(task, itk_space))) off_task_itk_space = kv;
    if ((kv = (uint32_t)koffsetof(task, threads))) off_task_threads_next = kv;
    if ((kv = (uint32_t)koffsetof(ipc_space, table))) off_ipc_space_is_table = kv;
    if ((kv = (uint32_t)koffsetof(ipc_entry, object))) off_ipc_entry_ie_object = kv;
    if ((kv = (uint32_t)koffsetof(ipc_port, kobject))) off_ipc_port_ip_kobject = kv;
    kdy_log("[DopamineKRW] koffsetof kstack=0x%x ctx=0x%x itk=0x%x threads=0x%x\n",
            off_thread_machine_kstackptr, off_thread_machine_contextdata,
            off_task_itk_space, off_task_threads_next);
    xpf_stop();
    gOffsetsReady = YES;
    kdy_log("[DopamineKRW] offsets ready staticBase=0x%llx xpfBase=0x%llx\n",
            (unsigned long long)staticBase, (unsigned long long)gXPF.kernelBase);
    kdy_log("[DopamineKRW] check slide=0x%llx socket.usecount=0x%x inpcb.next=0x%x protosw.input=0x%x\n",
            (unsigned long long)kconstant(slide),
            (unsigned)koffsetof(socket, usecount),
            (unsigned)koffsetof(inpcb, list_next),
            (unsigned)koffsetof(protosw, input));
    return YES;
}

BOOL kdy_dopamine_krw_ready(void) { return gReady; }

BOOL kdy_dopamine_krw_bootstrap(void) {
    if (gReady) return YES;
    kdy_log("[DopamineKRW] bootstrap enter\n");
    if (!kdy_prepare_offsets()) return NO;
#if KDY_DRYRUN
    kdy_log("[DopamineKRW] dry run: stopping before exploits\n");
    return NO;
#endif

    NSString *jbPath = [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:@"Frameworks/libjailbreak.dylib"];
    void *jb = dlopen(jbPath.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
    if (!jb) {
        kdy_log("[DopamineKRW] libjailbreak load failed: %s\n", dlerror());
        return NO;
    }
    gJB = jb;
    BOOL kernelOK = NO;
    gDarkSword = kdy_open_framework(@"DarkSword");
    if (gDarkSword) {
        int (*darkInit)(const char *) = (int (*)(const char *))dlsym(gDarkSword, "exploit_init");
        if (darkInit) {
            kdy_log("[DopamineKRW] DarkSword run...\n");
            int r = darkInit("default");
            kdy_log("[DopamineKRW] DarkSword init=%d kread=%p kwrite=%p\n", r,
                    (void *)gPrimitives.kreadbuf, (void *)gPrimitives.kwritebuf);
            kernelOK = (r == 0);
        } else {
            kdy_log("[DopamineKRW] DarkSword exploit_init missing\n");
        }
    } else {
        kdy_log("[DopamineKRW] DarkSword load failed: %s\n", dlerror());
    }
    if (!kernelOK) {
        void *clearSword = kdy_open_framework(@"ClearSword");
        if (clearSword) {
            int (*csInit)(const char *) = (int (*)(const char *))dlsym(clearSword, "exploit_init");
            if (csInit) {
                kdy_log("[DopamineKRW] ClearSword run...\n");
                int r = csInit("default");
                kdy_log("[DopamineKRW] ClearSword init=%d\n", r);
                kernelOK = (r == 0);
            }
        }
    }
    if (!kernelOK) return NO;

    jbinfo_initialize_boot_constants();
#if KDY_ENABLE_TRANSLATION
    libjailbreak_translation_init();
    if (gHasIOSurfaceOffsets) libjailbreak_IOSurface_primitives_init();
#else
    kdy_log("[DopamineKRW] translation/IOSurface skipped (DarkSword primitives kept)\n");
#endif

#if KDY_ENABLE_TITAN
    kdy_log("[DopamineKRW] Titan run...\n");
    gTitan = kdy_open_framework(@"Titan");
    if (gTitan) {
        int (*titanInit)(const char *) = (int (*)(const char *))dlsym(gTitan, "exploit_init");
        if (titanInit) {
            kdy_log("[DopamineKRW] Titan init=%d\n", titanInit("default"));
        }
    }
#else
    kdy_log("[DopamineKRW] Titan skipped (isolation build)\n");
#endif

    cpu_subtype_t subtype = 0;
    size_t sz = sizeof(subtype);
    sysctlbyname("hw.cpusubtype", &subtype, &sz, NULL, 0);
    if ((subtype & ~CPU_SUBTYPE_MASK) != CPU_SUBTYPE_ARM64E) {
        kdy_log("[DopamineKRW] arm64_kcall_init=%d\n", arm64_kcall_init());
    }
#if KDY_ENABLE_PHYSRW
    kdy_log("[DopamineKRW] physrw=%d\n", libjailbreak_physrw_init(false));
#else
    kdy_log("[DopamineKRW] physrw skipped\n");
#endif

    gReady = YES;
    kdy_log("[DopamineKRW] kernel r/w ready base=0x%llx slide=0x%llx\n",
           (unsigned long long)gSystemInfo.kernelConstant.base,
           (unsigned long long)gSystemInfo.kernelConstant.slide);
    return YES;
}

BOOL kdy_jb_available(void) { return gJB != NULL; }

uint64_t kdy_jb_proc_find(pid_t pid) {
    static uint64_t (*fn)(pid_t);
    if (!fn && gJB) fn = (uint64_t (*)(pid_t))dlsym(gJB, "proc_find");
    return fn ? fn(pid) : 0;
}

uint64_t kdy_jb_proc_task(uint64_t proc) {
    static uint64_t (*fn)(uint64_t);
    if (!fn && gJB) fn = (uint64_t (*)(uint64_t))dlsym(gJB, "proc_task");
    return fn ? fn(proc) : 0;
}

pid_t kdy_find_pid_by_name(const char *name) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0 || size == 0) return -1;
    struct kinfo_proc *procs = malloc(size);
    if (!procs) return -1;
    if (sysctl(mib, 4, procs, &size, NULL, 0) != 0) { free(procs); return -1; }
    int count = (int)(size / sizeof(struct kinfo_proc));
    pid_t found = -1;
    for (int i = 0; i < count; i++) {
        if (strcmp(procs[i].kp_proc.p_comm, name) == 0) { found = procs[i].kp_proc.p_pid; break; }
    }
    free(procs);
    return found;
}

static BOOL kdy_valid_kaddr(uint64_t addr) {
    return addr >= 0xffff000000000000ULL;
}

ssize_t kdy_dopamine_kread(uint64_t addr, void *buf, size_t size) {
    if (!gReady || !gPrimitives.kreadbuf) return -1;
    if (!kdy_valid_kaddr(addr) || addr + size < addr) return -1;
    gPrimitives.kreadbuf(addr, buf, size);
    return (ssize_t)size;
}

ssize_t kdy_dopamine_kwrite(uint64_t addr, const void *buf, size_t size) {
    if (!gReady || !gPrimitives.kwritebuf) return -1;
    if (!kdy_valid_kaddr(addr) || addr + size < addr) return -1;
    gPrimitives.kwritebuf(addr, (void *)buf, size);
    return (ssize_t)size;
}
