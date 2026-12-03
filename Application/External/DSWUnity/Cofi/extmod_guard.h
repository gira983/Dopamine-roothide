/*
 * extmod_guard — kernel-side zeroing of task->extmod_statistics.
 *
 * The block is six int64 counters the kernel bumps whenever an external
 * agent looks up a task port (task_for_pid), creates a thread in the task,
 * or sets another task's thread state. Free Fire's integrity checks and
 * most jailbreak detectors read it through task_info(TASK_EXTMOD_INFO)
 * and treat any non-zero value as "this process was touched".
 *
 * Layout is fixed by XNU, not by iOS: struct vm_extmod_statistics is
 * 6 * int64 = 48 bytes, embedded in struct task. Only its offset inside
 * struct task changes between kernel builds, so the offset is resolved
 * once per build and cached.
 */
#ifndef EXTMOD_GUARD_H
#define EXTMOD_GUARD_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

#define EG_STATS_WORDS 6
#define EG_STATS_BYTES 48
#define EG_BUILD_MAX 32
#define EG_NAME_MAX 64
#define EG_CACHE_PATH_MAX 256
#define EG_DEFAULT_SCAN 0x2000u

typedef enum {
    EG_OK = 0,
    EG_E_ARG = -1,
    EG_E_NO_PROC = -2,
    EG_E_BAD_TASK = -3,
    EG_E_NO_OFFSET = -4,
    EG_E_IO = -5,
    EG_E_VERIFY = -6,
} eg_status;

/*
 * Everything the core needs from a kernel R/W provider. Both shipped
 * backends (libjailbreak for Dopamine, kexploit_opa334 for DSWUnity)
 * implement this; the core never calls into a provider directly.
 */
typedef struct eg_backend {
    int (*kread)(uint64_t addr, void *out, size_t len);       /* 0 on success */
    int (*kwrite)(uint64_t addr, const void *in, size_t len); /* 0 on success */
    uint64_t (*proc_find)(pid_t pid);                         /* 0 if absent */
    uint32_t (*proc_pid)(uint64_t proc);                      /* 0 if unreadable */
    uint64_t (*proc_task)(uint64_t proc);                     /* 0 on failure */
    uint64_t (*task_map)(uint64_t task);                      /* task->map */

    /* Required for offset discovery. self_extmod fills six int64 counters. */
    int (*self_extmod)(int64_t out[EG_STATS_WORDS]);
    int (*perturb_self)(void); /* bump own counters; 0 on success */

    bool (*is_kaddr)(uint64_t addr);
    const char *(*os_build)(void); /* "20G75", cached by the backend */
    int (*self_task)(uint64_t *out);

    pid_t (*self_pid)(void);
    uint32_t task_scan_limit; /* bytes scanned from task base; 0 = default */
} eg_backend;

typedef struct eg_guard {
    eg_backend be;
    pid_t pid;
    char name[EG_NAME_MAX];
    char build[EG_BUILD_MAX];
    char cache_path[EG_CACHE_PATH_MAX];

    uint64_t proc;
    uint64_t task;
    uint32_t offset;
    int64_t last[EG_STATS_WORDS];

    bool attached;
    unsigned ticks;
    unsigned zeros;
} eg_guard;

/* Copies the backend; the guard owns no memory. cache_path may be NULL. */
void eg_guard_init(eg_guard *g, const eg_backend *be, const char *cache_path);

/*
 * Resolves proc/task, resolves the statistics offset for this kernel build,
 * then zeroes the block synchronously and reads it back. A write is never
 * issued while the offset is unresolved.
 */
eg_status eg_attach(eg_guard *g, pid_t pid, const char *name);

/* Re-reads proc/task, and zeroes the block only if any counter is non-zero. */
eg_status eg_tick(eg_guard *g);

/* Unconditional zero + readback verification. */
eg_status eg_zero(eg_guard *g);

/* Reads the six counters of the attached task. */
eg_status eg_read(eg_guard *g, int64_t out[EG_STATS_WORDS]);

/* Offset resolution without attaching a target (diagnostics). */
eg_status eg_resolve(eg_guard *g);

bool eg_stats_are_zero(const int64_t stats[EG_STATS_WORDS]);
const char *eg_status_str(eg_status s);

#ifdef __cplusplus
}
#endif

#endif
