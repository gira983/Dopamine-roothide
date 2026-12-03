/*
 * Host-side tests for extmod_guard. No Apple headers, no kernel: the
 * backend below pretends the two host buffers are kernel task structs,
 * so the resolver, fail-closed gate and readback verification run for
 * real on a desktop compiler.
 *
 *   cc -std=c11 -Wall -Wextra -Werror -I../include \
 *      test_guard.c ../src/extmod_guard.c -o test_guard && ./test_guard
 */
#include "extmod_guard.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define TASK_SIZE 0x3000
#define MAP_OFF 0x10
#define TRUE_OFF 0x438
#define DECOY_OFF 0x9f0

typedef struct {
    pid_t pid;
    uint64_t task;
} fake_proc;

static uint8_t g_self_img[TASK_SIZE];
static uint8_t g_target_img[TASK_SIZE];
static uint8_t g_map_marker;
static int64_t g_live[EG_STATS_WORDS];
static fake_proc g_self_proc;
static fake_proc g_target_proc;
static const char *g_build = "TESTBUILD";
static int g_perturb_ok = 1;
static int g_perturbs;
static int g_fail_write;
static int g_fail_read;

static void put_stats(uint8_t *img, uint32_t off, const int64_t *stats)
{
    memcpy(img + off, stats, EG_STATS_BYTES);
}

static void reset_world(void)
{
    memset(g_self_img, 0, sizeof(g_self_img));
    memset(g_target_img, 0, sizeof(g_target_img));
    memset(g_live, 0, sizeof(g_live));
    g_perturbs = 0;
    g_fail_write = 0;
    g_fail_read = 0;
    g_perturb_ok = 1;

    g_self_proc.pid = 1000;
    g_self_proc.task = (uint64_t)(uintptr_t)g_self_img;
    g_target_proc.pid = 2000;
    g_target_proc.task = (uint64_t)(uintptr_t)g_target_img;

    uint64_t map = (uint64_t)(uintptr_t)&g_map_marker;
    memcpy(g_self_img + MAP_OFF, &map, sizeof(map));
    memcpy(g_target_img + MAP_OFF, &map, sizeof(map));

    /* A second copy of the same counters sits far from the real field.
     * It is stale: perturbing updates only TRUE_OFF, so intersecting two
     * perturbations must eliminate it. */
    int64_t decoy[EG_STATS_WORDS] = {1, 1, 0, 0, 0, 0};
    put_stats(g_self_img, DECOY_OFF, decoy);
}

static int fake_kread(uint64_t addr, void *out, size_t len)
{
    if (g_fail_read) return -1;
    uint8_t *base = NULL;
    size_t size = 0;
    uint64_t self = (uint64_t)(uintptr_t)g_self_img;
    uint64_t target = (uint64_t)(uintptr_t)g_target_img;

    if (addr >= self && addr + len <= self + TASK_SIZE) {
        base = g_self_img;
        size = TASK_SIZE;
        addr -= self;
    } else if (addr >= target && addr + len <= target + TASK_SIZE) {
        base = g_target_img;
        size = TASK_SIZE;
        addr -= target;
    } else {
        return -1;
    }
    if (addr + len > size) return -1;
    memcpy(out, base + addr, len);
    return 0;
}

static int fake_kwrite(uint64_t addr, const void *in, size_t len)
{
    if (g_fail_write) return -1;
    uint8_t *base = NULL;
    size_t size = 0;
    uint64_t self = (uint64_t)(uintptr_t)g_self_img;
    uint64_t target = (uint64_t)(uintptr_t)g_target_img;

    if (addr >= self && addr + len <= self + TASK_SIZE) {
        base = g_self_img;
        size = TASK_SIZE;
        addr -= self;
    } else if (addr >= target && addr + len <= target + TASK_SIZE) {
        base = g_target_img;
        size = TASK_SIZE;
        addr -= target;
    } else {
        return -1;
    }
    if (addr + len > size) return -1;
    memcpy(base + addr, in, len);
    return 0;
}

static uint64_t fake_proc_find(pid_t pid)
{
    if (pid == g_self_proc.pid) return (uint64_t)(uintptr_t)&g_self_proc;
    if (pid == g_target_proc.pid) return (uint64_t)(uintptr_t)&g_target_proc;
    return 0;
}

static uint32_t fake_proc_pid(uint64_t proc)
{
    return ((fake_proc *)(uintptr_t)proc)->pid;
}

static uint64_t fake_proc_task(uint64_t proc)
{
    return ((fake_proc *)(uintptr_t)proc)->task;
}

static uint64_t fake_task_map(uint64_t task)
{
    uint64_t map = 0;
    memcpy(&map, (void *)(uintptr_t)(task + MAP_OFF), sizeof(map));
    return map;
}

static int fake_self_extmod(int64_t out[EG_STATS_WORDS])
{
    if (g_fail_read) return -1;
    memcpy(out, g_live, EG_STATS_BYTES);
    return 0;
}

static int fake_perturb(void)
{
    if (!g_perturb_ok) return -1;
    g_perturbs++;
    g_live[1]++;
    put_stats(g_self_img, TRUE_OFF, g_live);
    /* The first bump is also snapshotted into the stale copy: the resolver
     * must not accept a single-bump match, it has to intersect a second
     * independent bump before the offset is trusted. */
    if (g_perturbs == 1) put_stats(g_self_img, DECOY_OFF, g_live);
    return 0;
}

static bool fake_is_kaddr(uint64_t addr)
{
    return addr != 0;
}

static const char *fake_os_build(void)
{
    return g_build;
}

static int fake_self_task(uint64_t *out)
{
    *out = g_self_proc.task;
    return 0;
}

static pid_t fake_self_pid(void)
{
    return g_self_proc.pid;
}

static eg_backend make_backend(void)
{
    eg_backend be;
    memset(&be, 0, sizeof(be));
    be.kread = fake_kread;
    be.kwrite = fake_kwrite;
    be.proc_find = fake_proc_find;
    be.proc_pid = fake_proc_pid;
    be.proc_task = fake_proc_task;
    be.task_map = fake_task_map;
    be.self_extmod = fake_self_extmod;
    be.perturb_self = fake_perturb;
    be.is_kaddr = fake_is_kaddr;
    be.os_build = fake_os_build;
    be.self_task = fake_self_task;
    be.self_pid = fake_self_pid;
    return be;
}

static int failures;

static void check(int cond, const char *what)
{
    if (cond) {
        printf("  ok   %s\n", what);
    } else {
        printf("  FAIL %s\n", what);
        failures++;
    }
}

static void test_attach_zeroes_and_finds_true_offset(void)
{
    printf("attach: immediate zero + offset discovery\n");
    reset_world();
    int64_t stats[EG_STATS_WORDS] = {3, 0, 0, 0, 0, 0};
    put_stats(g_target_img, TRUE_OFF, stats);

    eg_backend be = make_backend();
    eg_guard g;
    eg_guard_init(&g, &be, NULL);
    eg_status st = eg_attach(&g, 2000, "freefire");

    check(st == EG_OK, "attach returns ok");
    check(g.offset == TRUE_OFF, "discovered the real offset, not the decoy");
    check(g_perturbs >= 2, "intersected more than one perturbation");
    check(eg_stats_are_zero((int64_t *)(g_target_img + TRUE_OFF)), "target counters zeroed");
    check(g.zeros == 1, "zero counter incremented once");
}

static void test_tick_rezeroes_after_bump(void)
{
    printf("tick: re-zero after an external bump\n");
    reset_world();
    int64_t stats[EG_STATS_WORDS] = {0};
    put_stats(g_target_img, TRUE_OFF, stats);

    eg_backend be = make_backend();
    eg_guard g;
    eg_guard_init(&g, &be, NULL);
    check(eg_attach(&g, 2000, "freefire") == EG_OK, "attach ok");

    int64_t bumped[EG_STATS_WORDS] = {1, 1, 0, 0, 0, 0};
    put_stats(g_target_img, TRUE_OFF, bumped);

    check(eg_tick(&g) == EG_OK, "tick ok");
    check(eg_stats_are_zero((int64_t *)(g_target_img + TRUE_OFF)), "tick restored zeros");
    check(g.ticks == 1, "tick counted");

    check(eg_tick(&g) == EG_OK, "clean tick ok");
    check(eg_stats_are_zero((int64_t *)(g_target_img + TRUE_OFF)), "clean tick wrote nothing harmful");
}

static void test_fail_closed_without_offset(void)
{
    printf("fail closed: no perturbation, no offset\n");
    reset_world();
    g_perturb_ok = 0;
    int64_t stats[EG_STATS_WORDS] = {9, 0, 0, 0, 0, 0};
    put_stats(g_target_img, TRUE_OFF, stats);

    eg_backend be = make_backend();
    eg_guard g;
    eg_guard_init(&g, &be, NULL);
    eg_status st = eg_attach(&g, 2000, "freefire");

    check(st == EG_E_NO_OFFSET, "attach refuses to write");
    check(g.offset == 0, "offset left unresolved");
    check(memcmp(g_target_img + TRUE_OFF, stats, EG_STATS_BYTES) == 0,
          "target memory untouched");
}

static void test_missing_process(void)
{
    printf("attach: missing pid\n");
    reset_world();
    eg_backend be = make_backend();
    eg_guard g;
    eg_guard_init(&g, &be, NULL);
    check(eg_attach(&g, 4040, "ghost") == EG_E_NO_PROC, "reports missing process");
}

static void test_write_failure(void)
{
    printf("zero: write failure is reported\n");
    reset_world();
    g_live[0] = 1;
    put_stats(g_self_img, TRUE_OFF, g_live);

    eg_backend be = make_backend();
    eg_guard g;
    eg_guard_init(&g, &be, NULL);
    check(eg_attach(&g, 2000, "freefire") == EG_OK, "attach ok");

    g_fail_write = 1;
    int64_t bumped[EG_STATS_WORDS] = {2, 0, 0, 0, 0, 0};
    put_stats(g_target_img, TRUE_OFF, bumped);
    check(eg_tick(&g) == EG_E_IO, "write failure surfaces");
}

static void test_stale_cache_is_dropped(void)
{
    printf("cache: stale offset is verified and dropped\n");
    reset_world();
    g_live[0] = 7;
    put_stats(g_self_img, TRUE_OFF, g_live);

    const char *path = "eg_cache_test.txt";
    FILE *f = fopen(path, "w");
    if (!f) {
        printf("  FAIL cannot create cache file\n");
        failures++;
        return;
    }
    fprintf(f, "# build offset\nTESTBUILD 0x100\n");
    fclose(f);

    eg_backend be = make_backend();
    eg_guard g;
    eg_guard_init(&g, &be, path);
    eg_status st = eg_attach(&g, 2000, "freefire");

    check(st == EG_OK, "attach ok despite stale cache");
    check(g.offset == TRUE_OFF, "stale entry replaced by the real offset");

    f = fopen(path, "r");
    char line[128] = {0};
    int seen_bad = 0, seen_good = 0;
    while (f && fgets(line, sizeof(line), f)) {
        if (strstr(line, "0x100")) seen_bad = 1;
        if (strstr(line, "0x438")) seen_good = 1;
    }
    if (f) fclose(f);
    check(!seen_bad && seen_good, "cache rewritten with the verified offset");
    remove(path);
}

int main(void)
{
    test_attach_zeroes_and_finds_true_offset();
    test_tick_rezeroes_after_bump();
    test_fail_closed_without_offset();
    test_missing_process();
    test_write_failure();
    test_stale_cache_is_dropped();

    printf("\n%s (%d failure%s)\n", failures ? "FAILED" : "PASSED",
           failures, failures == 1 ? "" : "s");
    return failures ? 1 : 0;
}
