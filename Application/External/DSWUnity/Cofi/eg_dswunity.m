/*
 * eg_dswunity.m — backend for the DSWUnity host (iOS 17.0 - 26.0.1).
 *
 * Copy into Application/External/DSWUnity/Cofi/ and add to the Cofi target.
 * Requires kexploit_opa334's kernel R/W to be live: kread/kwrite, proc_find
 * and offsets_init() all come from that tree.
 */
#include "extmod_guard.h"

#import <Foundation/Foundation.h>
#import <mach/mach.h>
#import <spawn.h>
#import <signal.h>
#import <sys/sysctl.h>
#import <sys/wait.h>
#import <unistd.h>
#import <string.h>
#import <crt_externs.h>

#import "kexploit/krw.h"
#import "kexploit/kutils.h"
#import "kexploit/offsets.h"

#ifndef TASK_EXTMOD_INFO
#define TASK_EXTMOD_INFO 19
#endif

extern kern_return_t task_for_pid(mach_port_t target_tport, int pid, mach_port_t *t);
extern char ***_NSGetEnviron(void);

static int dsw_read(uint64_t addr, void *out, size_t len)
{
    if (!is_kaddr_valid(addr)) return -1;
    if (len && !is_kaddr_valid(addr + len - 1)) return -1;
    kreadbuf(addr, out, len);
    return 0;
}

static int dsw_write(uint64_t addr, const void *in, size_t len)
{
    if (!is_kaddr_valid(addr)) return -1;
    if (len && !is_kaddr_valid(addr + len - 1)) return -1;
    kwritebuf(addr, in, len);
    return 0;
}

static uint64_t dsw_proc_find(pid_t pid)
{
    uint64_t proc = proc_find(pid);
    if (proc == (uint64_t)-1) return 0;
    return proc;
}

static uint32_t dsw_proc_pid(uint64_t proc)
{
    if (!off_proc_p_pid) return 0;
    return kread32(proc + off_proc_p_pid);
}

static uint64_t dsw_proc_task(uint64_t proc)
{
    return proc_task(proc);
}

static uint64_t dsw_task_map(uint64_t task)
{
    if (!off_task_map) return 0;
    return kread_ptr(task + off_task_map);
}

static int dsw_self_extmod(int64_t out[EG_STATS_WORDS])
{
    uint64_t buf[8] = {0}; /* task_uuid[16] + 6 * int64 */
    mach_msg_type_number_t count = 16;
    kern_return_t kr = task_info(mach_task_self(), TASK_EXTMOD_INFO,
                                 (task_info_t)buf, &count);
    if (kr != KERN_SUCCESS || count < 16) return -1;
    memcpy(out, ((uint8_t *)buf) + 16, EG_STATS_BYTES);
    return 0;
}

/*
 * Bumps one of our own counters. Only task_for_pid on a *different* task
 * increments the caller counter, so this walks the process list until one
 * lookup succeeds; the spawned copy of ourselves is the fallback for hosts
 * whose entitlement is narrowed to their own pid.
 */
static int dsw_perturb_self(void)
{
    uint64_t self = dsw_proc_find(getpid());
    if (self) {
        uint64_t cur = kread64(self + off_proc_p_list_le_next);
        int guard = 0;
        while (cur && cur != self && guard++ < 128) {
            pid_t pid = (pid_t)kread32(cur + off_proc_p_pid);
            if (pid > 0 && pid != getpid()) {
                mach_port_t port = MACH_PORT_NULL;
                if (task_for_pid(mach_task_self(), pid, &port) == KERN_SUCCESS) {
                    mach_port_deallocate(mach_task_self(), port);
                    return 0;
                }
            }
            uint64_t next = kread64(cur + off_proc_p_list_le_next);
            if (!next || next == cur) break;
            cur = next;
        }
    }

    NSString *exe = [NSBundle mainBundle].executablePath;
    if (!exe) return -1;
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP);
    pid_t child = 0;
    char *argv[] = {(char *)exe.fileSystemRepresentation, (char *)"extmod-perturb", NULL};
    int rc = posix_spawn(&child, exe.fileSystemRepresentation, NULL, &attr,
                         argv, *_NSGetEnviron());
    posix_spawnattr_destroy(&attr);
    if (rc != 0 || child <= 0) return -1;

    usleep(300000);
    mach_port_t port = MACH_PORT_NULL;
    int ok = task_for_pid(mach_task_self(), child, &port) == KERN_SUCCESS;
    if (ok) mach_port_deallocate(mach_task_self(), port);
    kill(child, SIGKILL);
    waitpid(child, NULL, 0);
    return ok ? 0 : -1;
}

static bool dsw_is_kaddr(uint64_t addr)
{
    return is_kaddr_valid(addr);
}

static const char *dsw_os_build(void)
{
    static char build[EG_BUILD_MAX];
    if (build[0]) return build;
    size_t size = sizeof(build);
    if (sysctlbyname("kern.osversion", build, &size, NULL, 0) != 0) {
        build[0] = '\0';
    }
    return build[0] ? build : "unknown";
}

static int dsw_self_task(uint64_t *out)
{
    uint64_t proc = dsw_proc_find(getpid());
    if (!proc) return -1;
    *out = dsw_proc_task(proc);
    return *out ? 0 : -1;
}

int eg_backend_dswunity(eg_backend *out)
{
    if (!out) return -1;
    memset(out, 0, sizeof(*out));
    out->kread = dsw_read;
    out->kwrite = dsw_write;
    out->proc_find = dsw_proc_find;
    out->proc_pid = dsw_proc_pid;
    out->proc_task = dsw_proc_task;
    out->task_map = dsw_task_map;
    out->self_extmod = dsw_self_extmod;
    out->perturb_self = dsw_perturb_self;
    out->is_kaddr = dsw_is_kaddr;
    out->os_build = dsw_os_build;
    out->self_task = dsw_self_task;
    out->self_pid = getpid;
    out->task_scan_limit = 0x2000;
    return 0;
}
