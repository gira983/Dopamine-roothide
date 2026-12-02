#import "DopamineKRW.h"
#import <dlfcn.h>
#import <libjailbreak/libjailbreak.h>
#import <libjailbreak/primitives.h>

static BOOL gReady;
static void *gDarkSword;
static void *gTitan;

static void *kdy_open_framework(NSString *name) {
    NSString *path = [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:
        [NSString stringWithFormat:@"Frameworks/%@.framework/%@", name, name]];
    return dlopen(path.fileSystemRepresentation, RTLD_NOW);
}

BOOL kdy_dopamine_krw_ready(void) { return gReady; }

BOOL kdy_dopamine_krw_bootstrap(void) {
    if (gReady) return YES;
    NSString *jbPath = [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:@"Frameworks/libjailbreak.dylib"];
    void *jb = dlopen(jbPath.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
    if (!jb) {
        printf("[DopamineKRW] libjailbreak load failed: %s\n", dlerror());
        return NO;
    }
    gDarkSword = kdy_open_framework(@"DarkSword");
    if (!gDarkSword) {
        printf("[DopamineKRW] DarkSword load failed: %s\n", dlerror());
        return NO;
    }
    int (*darkInit)(const char *) = (int (*)(const char *))dlsym(gDarkSword, "exploit_init");
    if (!darkInit) {
        printf("[DopamineKRW] DarkSword exploit_init missing\n");
        return NO;
    }
    int r = darkInit("default");
    printf("[DopamineKRW] DarkSword init=%d\n", r);
    if (r != 0) return NO;

    gTitan = kdy_open_framework(@"Titan");
    if (gTitan) {
        int (*titanInit)(const char *) = (int (*)(const char *))dlsym(gTitan, "exploit_init");
        if (titanInit) {
            printf("[DopamineKRW] Titan init=%d\n", titanInit("default"));
        }
    }

    gReady = YES;
    printf("[DopamineKRW] kernel r/w ready\n");
    return YES;
}

ssize_t kdy_dopamine_kread(uint64_t addr, void *buf, size_t size) {
    if (!gReady || !gPrimitives.kreadbuf) return -1;
    gPrimitives.kreadbuf(addr, buf, size);
    return (ssize_t)size;
}

ssize_t kdy_dopamine_kwrite(uint64_t addr, const void *buf, size_t size) {
    if (!gReady || !gPrimitives.kwritebuf) return -1;
    gPrimitives.kwritebuf(addr, (void *)buf, size);
    return (ssize_t)size;
}
