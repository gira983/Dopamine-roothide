#include "extmod_guard.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/*
 * Pinned offsets are a shortcut only: every value is re-verified against
 * the live kernel before it is used, because a wrong offset here means a
 * 48-byte write into an unrelated field of struct task.
 *
 * 20G75 (iOS 16.6, iPhone 12) is reported by the upstream kernel-rw-only
 * branch; it is not baked in as trusted, only as a first candidate.
 * iOS 17-26 entries are deliberately absent: those builds are resolved at
 * runtime and cached by kern.osversion.
 */
typedef struct {
    const char *build;
    uint32_t offset;
} eg_pinned_entry;

static const eg_pinned_entry k_pinned[] = {
    { "20G75", 0x438 },
    { NULL, 0 },
};

typedef struct {
    char build[EG_BUILD_MAX];
    uint32_t offset;
} eg_cache_entry;

static void eg_copy(char *dst, size_t cap, const char *src)
{
    if (!cap) return;
    if (!src) src = "";
    strncpy(dst, src, cap - 1);
    dst[cap - 1] = '\0';
}

static bool eg_stats_zero(const int64_t *s)
{
    for (int i = 0; i < EG_STATS_WORDS; i++) {
        if (s[i] != 0) return false;
    }
    return true;
}

bool eg_stats_are_zero(const int64_t stats[EG_STATS_WORDS])
{
    return stats ? eg_stats_zero(stats) : true;
}

const char *eg_status_str(eg_status s)
{
    switch (s) {
    case EG_OK: return "ok";
    case EG_E_ARG: return "invalid argument";
    case EG_E_NO_PROC: return "process not found";
    case EG_E_BAD_TASK: return "task pointer failed validation";
    case EG_E_NO_OFFSET: return "extmod offset unresolved";
    case EG_E_IO: return "kernel read/write failed";
    case EG_E_VERIFY: return "readback did not match";
    default: return "unknown";
    }
}

void eg_guard_init(eg_guard *g, const eg_backend *be, const char *cache_path)
{
    if (!g) return;
    memset(g, 0, sizeof(*g));
    if (be) g->be = *be;
    eg_copy(g->cache_path, sizeof(g->cache_path), cache_path);
}

static const char *eg_build(eg_guard *g)
{
    if (g->build[0]) return g->build;
    const char *b = g->be.os_build ? g->be.os_build() : NULL;
    eg_copy(g->build, sizeof(g->build), b ? b : "unknown");
    return g->build;
}

static int eg_cache_load(const char *path, eg_cache_entry *out, int max)
{
    if (!path || !path[0] || max <= 0) return 0;
    FILE *f = fopen(path, "r");
    if (!f) return 0;
    int n = 0;
    char line[128];
    while (n < max && fgets(line, sizeof(line), f)) {
        if (line[0] == '#' || line[0] == '\n' || line[0] == '\r') continue;
        char build[EG_BUILD_MAX];
        unsigned off = 0;
        if (sscanf(line, "%31s %x", build, &off) != 2) continue;
        if (!off || off >= 0x10000) continue;
        eg_copy(out[n].build, sizeof(out[n].build), build);
        out[n].offset = off;
        n++;
    }
    fclose(f);
    return n;
}

static int eg_cache_store(const char *path, const char *build, uint32_t offset)
{
    if (!path || !path[0]) return -1;
    eg_cache_entry entries[64];
    int n = eg_cache_load(path, entries, 64);

    int replaced = 0;
    for (int i = 0; i < n; i++) {
        if (strcmp(entries[i].build, build) == 0) {
            entries[i].offset = offset;
            replaced = 1;
            break;
        }
    }
    if (!replaced) {
        if (n == 64) n = 63;
        eg_copy(entries[n].build, sizeof(entries[n].build), build);
        entries[n].offset = offset;
        n++;
    }

    FILE *f = fopen(path, "w");
    if (!f) return -1;
    fprintf(f, "# build offset\n");
    for (int i = 0; i < n; i++) {
        fprintf(f, "%s 0x%x\n", entries[i].build, entries[i].offset);
    }
    fclose(f);
    return 0;
}

static void eg_cache_drop(const char *path, const char *build)
{
    if (!path || !path[0]) return;
    eg_cache_entry entries[64];
    int n = eg_cache_load(path, entries, 64);
    FILE *f = fopen(path, "w");
    if (!f) return;
    fprintf(f, "# build offset\n");
    for (int i = 0; i < n; i++) {
        if (strcmp(entries[i].build, build) == 0) continue;
        fprintf(f, "%s 0x%x\n", entries[i].build, entries[i].offset);
    }
    fclose(f);
}

static bool eg_task_ok(eg_guard *g, uint64_t task)
{
    if (!task || (task & 7)) return false;
    if (g->be.is_kaddr && !g->be.is_kaddr(task)) return false;

    /* A live task always has a vm_map; a shifted proc_task() lands in the
     * proc zone and reads a non-pointer here. This is the cheap sanity gate
     * that keeps a bad offset from becoming a kernel write. */
    uint64_t map = g->be.task_map ? g->be.task_map(task) : 0;
    if (!map || (map & 7)) return false;
    if (g->be.is_kaddr && !g->be.is_kaddr(map)) return false;
    return true;
}

static eg_status eg_refresh(eg_guard *g)
{
    if (!g->pid) return EG_E_ARG;
    uint64_t proc = g->be.proc_find(g->pid);
    if (!proc) return EG_E_NO_PROC;

    if (g->be.proc_pid) {
        uint32_t pid = g->be.proc_pid(proc);
        /* pid 0 means the read failed; only reject on a definite mismatch. */
        if (pid && (pid_t)pid != g->pid) return EG_E_NO_PROC;
    }

    uint64_t task = g->be.proc_task(proc);
    if (!eg_task_ok(g, task)) return EG_E_BAD_TASK;

    g->proc = proc;
    g->task = task;
    return EG_OK;
}

static int eg_self_stats(eg_guard *g, int64_t out[EG_STATS_WORDS])
{
    if (!g->be.self_extmod) return -1;
    memset(out, 0, EG_STATS_BYTES);
    return g->be.self_extmod(out);
}

static uint64_t eg_self_task(eg_guard *g)
{
    uint64_t task = 0;
    if (g->be.self_task && g->be.self_task(&task) == 0 && task) return task;

    pid_t pid = g->be.self_pid ? g->be.self_pid() : getpid();
    uint64_t proc = g->be.proc_find(pid);
    return proc ? g->be.proc_task(proc) : 0;
}

static int eg_read_stats(eg_guard *g, int64_t out[EG_STATS_WORDS])
{
    if (!g->task || !g->offset) return -1;
    memset(out, 0, EG_STATS_BYTES);
    return g->be.kread(g->task + g->offset, out, EG_STATS_BYTES);
}

/* Compares the live counters against the candidate offset in our own task.
 * With allow_perturb, a zero counter block is bumped once first, because a
 * zero block cannot be told apart from any other zero run in struct task. */
static bool eg_verify_offset(eg_guard *g, uint32_t offset, bool allow_perturb)
{
    if (!offset) return false;
    uint64_t task = eg_self_task(g);
    if (!task || !eg_task_ok(g, task)) return false;

    int64_t stats[EG_STATS_WORDS];
    if (eg_self_stats(g, stats) != 0) return false;

    if (eg_stats_zero(stats)) {
        if (!allow_perturb || !g->be.perturb_self) return false;
        if (g->be.perturb_self() != 0) return false;
        if (eg_self_stats(g, stats) != 0) return false;
        if (eg_stats_zero(stats)) return false;
    }

    int64_t disk[EG_STATS_WORDS];
    if (g->be.kread(task + offset, disk, EG_STATS_BYTES) != 0) return false;
    return memcmp(stats, disk, EG_STATS_BYTES) == 0;
}

static int eg_count_bits(const uint8_t *cand, size_t n)
{
    int count = 0;
    for (size_t i = 0; i < n; i++) {
        uint8_t v = cand[i];
        while (v) {
            count += v & 1;
            v >>= 1;
        }
    }
    return count;
}

static int eg_first_candidate(const uint8_t *cand, size_t n)
{
    for (size_t i = 0; i < n; i++) {
        if (cand[i]) return (int)i;
    }
    return -1;
}

/*
 * Locates extmod_statistics by matching the six live counters against the
 * task image. One perturbation can produce a coincidental match, so up to
 * four independent bumps are intersected; a block that survives all of
 * them is the real one. Returns 0 and leaves *out untouched on failure.
 */
static int eg_discover(eg_guard *g, uint32_t *out)
{
    uint64_t task = eg_self_task(g);
    if (!task || !eg_task_ok(g, task)) return -1;

    size_t limit = g->be.task_scan_limit ? g->be.task_scan_limit : EG_DEFAULT_SCAN;
    if (limit < EG_STATS_BYTES || limit > 0x10000) return -1;

    size_t slots = limit / 8;
    uint8_t *cand = calloc(slots, 1);
    uint8_t *match = calloc(slots, 1);
    uint8_t *buf = malloc(limit);
    if (!cand || !match || !buf) {
        free(cand);
        free(match);
        free(buf);
        return -1;
    }

    int have = 0;
    int found = 0;
    int observations = 0;

    for (int attempt = 0; attempt < 4 && !found; attempt++) {
        if (attempt > 0) {
            if (!g->be.perturb_self || g->be.perturb_self() != 0) break;
        }

        int64_t stats[EG_STATS_WORDS];
        if (eg_self_stats(g, stats) != 0) break;
        if (eg_stats_zero(stats)) continue;
        observations++;

        size_t got = 0;
        for (size_t off = 0; off < limit; off += 0x100) {
            size_t chunk = limit - off < 0x100 ? limit - off : 0x100;
            if (g->be.kread(task + off, buf + off, chunk) != 0) break;
            got = off + chunk;
        }
        if (got < EG_STATS_BYTES) break;

        memset(match, 0, slots);
        for (size_t off = 0; off + EG_STATS_BYTES <= got; off += 8) {
            if (memcmp(buf + off, stats, EG_STATS_BYTES) == 0) {
                match[off / 8] = 1;
            }
        }

        if (!have) {
            memcpy(cand, match, slots);
            have = 1;
        } else {
            for (size_t i = 0; i < slots; i++) cand[i] &= match[i];
        }

        if (eg_count_bits(cand, slots) == 1 && observations >= 2) found = 1;
        else if (eg_count_bits(cand, slots) == 0) break;
    }

    int result = -1;
    if (found) {
        int idx = eg_first_candidate(cand, slots);
        if (idx >= 0) {
            uint32_t off = (uint32_t)idx * 8;
            if (off >= EG_STATS_BYTES && off < limit) {
                *out = off;
                result = 0;
            }
        }
    }

    free(cand);
    free(match);
    free(buf);
    return result;
}

eg_status eg_resolve(eg_guard *g)
{
    if (!g) return EG_E_ARG;
    if (g->offset) return EG_OK;
    if (!g->be.kread || !g->be.kwrite || !g->be.proc_find ||
        !g->be.proc_task || !g->be.task_map || !g->be.self_extmod) {
        return EG_E_ARG;
    }

    const char *build = eg_build(g);
    eg_cache_entry entries[64];
    int n = eg_cache_load(g->cache_path, entries, 64);

    for (int i = 0; i < n; i++) {
        if (strcmp(entries[i].build, build) != 0) continue;
        if (eg_verify_offset(g, entries[i].offset, true)) {
            g->offset = entries[i].offset;
            return EG_OK;
        }
        /* A cached value that fails live verification is stale or wrong.
         * Dropping it prevents the next launch from trusting it again. */
        eg_cache_drop(g->cache_path, build);
        break;
    }

    for (int i = 0; k_pinned[i].build; i++) {
        if (strcmp(k_pinned[i].build, build) != 0) continue;
        if (eg_verify_offset(g, k_pinned[i].offset, true)) {
            g->offset = k_pinned[i].offset;
            eg_cache_store(g->cache_path, build, g->offset);
            return EG_OK;
        }
    }

    uint32_t discovered = 0;
    if (eg_discover(g, &discovered) == 0) {
        g->offset = discovered;
        eg_cache_store(g->cache_path, build, discovered);
        return EG_OK;
    }

    return EG_E_NO_OFFSET;
}

eg_status eg_attach(eg_guard *g, pid_t pid, const char *name)
{
    if (!g || pid <= 0) return EG_E_ARG;
    if (!g->be.kread || !g->be.kwrite || !g->be.proc_find ||
        !g->be.proc_task || !g->be.task_map) {
        return EG_E_ARG;
    }

    g->attached = false;
    g->pid = pid;
    g->task = 0;
    g->proc = 0;
    eg_copy(g->name, sizeof(g->name), name);
    eg_build(g);

    eg_status st = eg_refresh(g);
    if (st != EG_OK) return st;

    st = eg_resolve(g);
    if (st != EG_OK) return st;

    st = eg_zero(g);
    if (st != EG_OK) return st;

    g->attached = true;
    return EG_OK;
}

eg_status eg_read(eg_guard *g, int64_t out[EG_STATS_WORDS])
{
    if (!g || !out) return EG_E_ARG;
    if (!g->task) {
        eg_status st = eg_refresh(g);
        if (st != EG_OK) return st;
    }
    if (eg_read_stats(g, out) != 0) return EG_E_IO;
    memcpy(g->last, out, EG_STATS_BYTES);
    return EG_OK;
}

eg_status eg_zero(eg_guard *g)
{
    if (!g || !g->task) return EG_E_ARG;
    if (!g->offset) return EG_E_NO_OFFSET;

    const uint64_t zeros[EG_STATS_WORDS] = {0};
    int64_t now[EG_STATS_WORDS];

    /* Two attempts: a counter can be bumped by another agent between the
     * write and the readback, and that is exactly the race this guards. */
    for (int attempt = 0; attempt < 2; attempt++) {
        if (g->be.kwrite(g->task + g->offset, zeros, EG_STATS_BYTES) != 0) {
            return EG_E_IO;
        }
        if (eg_read_stats(g, now) != 0) return EG_E_IO;
        memcpy(g->last, now, EG_STATS_BYTES);
        if (eg_stats_zero(now)) {
            g->zeros++;
            return EG_OK;
        }
    }
    return EG_E_VERIFY;
}

eg_status eg_tick(eg_guard *g)
{
    if (!g) return EG_E_ARG;
    eg_status st = eg_refresh(g);
    if (st != EG_OK) {
        g->task = 0;
        return st;
    }

    if (!g->offset) {
        st = eg_resolve(g);
        if (st != EG_OK) return st;
    }

    int64_t now[EG_STATS_WORDS];
    if (eg_read_stats(g, now) != 0) return EG_E_IO;
    memcpy(g->last, now, EG_STATS_BYTES);

    g->ticks++;
    if (eg_stats_zero(now)) return EG_OK;
    return eg_zero(g);
}
