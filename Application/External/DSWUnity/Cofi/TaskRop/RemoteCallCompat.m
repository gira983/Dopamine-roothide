#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <pthread.h>
#import "RemoteCall.h"
#import "../LaraTaskRop/LaraBridge.h"

typedef int (*lara_init_fn)(const char *, int);
typedef int (*lara_destroy_fn)(void);
typedef bool (*lara_state_fn)(void);
typedef int (*lara_pid_fn)(void);
typedef uint64_t (*lara_trojan_fn)(void);
typedef uint64_t (*lara_call_fn)(int, const char *, uint64_t, uint64_t, uint64_t, uint64_t,
                                 uint64_t, uint64_t, uint64_t, uint64_t);
typedef uint64_t (*lara_call_addr_fn)(int, uint64_t, const char *, uint64_t, uint64_t, uint64_t, uint64_t,
                                      uint64_t, uint64_t, uint64_t, uint64_t);
typedef bool (*lara_read_fn)(uint64_t, void *, uint64_t);
typedef uint64_t (*lara_read64_fn)(uint64_t);
typedef bool (*lara_write_fn)(uint64_t, const void *, uint64_t);
typedef bool (*lara_write64_fn)(uint64_t, uint64_t);
typedef bool (*lara_write_str_fn)(uint64_t, const char *);
typedef int (*lara_failure_fn)(void);

static lara_init_fn p_lara_init;
static lara_destroy_fn p_lara_destroy;
static lara_state_fn p_lara_has_state;
static lara_state_fn p_lara_success;
static lara_pid_fn p_lara_pid;
static lara_trojan_fn p_lara_trojan;
static lara_call_fn p_lara_call;
static lara_call_addr_fn p_lara_call_addr;
static lara_read_fn p_lara_read;
static lara_read64_fn p_lara_read64;
static lara_write_fn p_lara_write;
static lara_write64_fn p_lara_write64;
static lara_write_str_fn p_lara_write_str;
static lara_failure_fn p_lara_failure;

static int g_lara_state = -1;
static pthread_once_t g_lara_once = PTHREAD_ONCE_INIT;

extern int cfi_init_remote_call(const char *, bool);
extern int cfi_init_remote_call_with_first_exception_timeout(const char *, bool, int);
extern int cfi_init_remote_call_original_thread_only_with_first_exception_timeout(const char *, bool, int);
extern uint64_t cfi_do_remote_call_stable(int, const char *, uint64_t, uint64_t, uint64_t, uint64_t,
                                          uint64_t, uint64_t, uint64_t, uint64_t);
extern uint64_t cfi_do_remote_call_stable_addr(int, uint64_t, const char *, uint64_t, uint64_t, uint64_t, uint64_t,
                                               uint64_t, uint64_t, uint64_t, uint64_t);
extern void cfi_sign_state(uint64_t, arm_thread_state64_internal *, uint64_t, uint64_t);
extern bool cfi_remote_read(uint64_t, void *, uint64_t);
extern uint64_t cfi_remote_read64(uint64_t);
extern void cfi_remote_hexdump(uint64_t, size_t);
extern bool cfi_remote_write(uint64_t, const void *, uint64_t);
extern bool cfi_remote_write64(uint64_t, uint64_t);
extern bool cfi_remote_writeStr(uint64_t, const char *);
extern uint64_t cfi_remote_call_trojan_mem(void);
extern int cfi_destroy_remote_call(void);
extern void cfi_abandon_remote_call(void);
extern bool cfi_remote_call_has_local_state(void);
extern bool cfi_remote_call_current_success(void);
extern int cfi_remote_call_current_pid(void);
extern bool cfi_remote_call_uses_vphone_bridge(void);
extern int cfi_remote_call_set_stable_timeout_floor_ms(int);
extern RemoteCallInitFailure cfi_remote_call_last_init_failure(void);
extern uint32_t cfi_remote_call_last_init_failure_pid(void);
extern const char *cfi_remote_call_init_failure_description(RemoteCallInitFailure);
extern void cfi_remote_call_with_session(RemoteCallSession *, void (^)(void));

static void lara_load_once(void) {
    if (@available(iOS 17.0, *)) { g_lara_state = 0; return; }
    void *h = dlopen("@executable_path/Frameworks/LaraTaskRop.dylib", RTLD_NOW | RTLD_LOCAL);
    if (!h) {
        printf("[RC] LaraTaskRop load failed: %s\n", dlerror());
        g_lara_state = 0;
        return;
    }
    p_lara_init = (lara_init_fn)dlsym(h, "lara_rc_init");
    p_lara_destroy = (lara_destroy_fn)dlsym(h, "lara_rc_destroy");
    p_lara_has_state = (lara_state_fn)dlsym(h, "lara_rc_has_state");
    p_lara_success = (lara_state_fn)dlsym(h, "lara_rc_success");
    p_lara_pid = (lara_pid_fn)dlsym(h, "lara_rc_pid");
    p_lara_trojan = (lara_trojan_fn)dlsym(h, "lara_rc_trojan_mem");
    p_lara_call = (lara_call_fn)dlsym(h, "lara_rc_call");
    p_lara_call_addr = (lara_call_addr_fn)dlsym(h, "lara_rc_call_addr");
    p_lara_read = (lara_read_fn)dlsym(h, "lara_rc_read");
    p_lara_read64 = (lara_read64_fn)dlsym(h, "lara_rc_read64");
    p_lara_write = (lara_write_fn)dlsym(h, "lara_rc_write");
    p_lara_write64 = (lara_write64_fn)dlsym(h, "lara_rc_write64");
    p_lara_write_str = (lara_write_str_fn)dlsym(h, "lara_rc_write_str");
    p_lara_failure = (lara_failure_fn)dlsym(h, "lara_rc_last_failure");
    g_lara_state = (p_lara_init && p_lara_call && p_lara_read && p_lara_write) ? 1 : 0;
    printf("[RC] LaraTaskRop backend %s\n", g_lara_state ? "active" : "unavailable");
}

static bool lara_active(void) {
    pthread_once(&g_lara_once, lara_load_once);
    return g_lara_state == 1;
}

int init_remote_call(const char *process, bool useMigFilterBypass) {
    if (lara_active()) return p_lara_init(process, 120000);
    return cfi_init_remote_call(process, useMigFilterBypass);
}
int init_remote_call_with_first_exception_timeout(const char *process, bool useMigFilterBypass, int timeoutMS) {
    if (lara_active()) return p_lara_init(process, timeoutMS);
    return cfi_init_remote_call_with_first_exception_timeout(process, useMigFilterBypass, timeoutMS);
}
int init_remote_call_original_thread_only_with_first_exception_timeout(const char *process, bool useMigFilterBypass, int timeoutMS) {
    if (lara_active()) return p_lara_init(process, timeoutMS);
    return cfi_init_remote_call_original_thread_only_with_first_exception_timeout(process, useMigFilterBypass, timeoutMS);
}
uint64_t do_remote_call_stable(int timeout, const char *name, uint64_t x0, uint64_t x1, uint64_t x2, uint64_t x3, uint64_t x4, uint64_t x5, uint64_t x6, uint64_t x7) {
    if (lara_active()) return p_lara_call(timeout, name, x0, x1, x2, x3, x4, x5, x6, x7);
    return cfi_do_remote_call_stable(timeout, name, x0, x1, x2, x3, x4, x5, x6, x7);
}
uint64_t do_remote_call_stable_addr(int timeout, uint64_t pcAddr, const char *name, uint64_t x0, uint64_t x1, uint64_t x2, uint64_t x3, uint64_t x4, uint64_t x5, uint64_t x6, uint64_t x7) {
    if (lara_active()) return p_lara_call_addr(timeout, pcAddr, name, x0, x1, x2, x3, x4, x5, x6, x7);
    return cfi_do_remote_call_stable_addr(timeout, pcAddr, name, x0, x1, x2, x3, x4, x5, x6, x7);
}
void sign_state(uint64_t t, arm_thread_state64_internal *s, uint64_t pc, uint64_t lr) { cfi_sign_state(t, s, pc, lr); }
bool remote_read(uint64_t src, void *dst, uint64_t size) {
    if (lara_active()) return p_lara_read(src, dst, size);
    return cfi_remote_read(src, dst, size);
}
uint64_t remote_read64(uint64_t src) {
    if (lara_active()) return p_lara_read64(src);
    return cfi_remote_read64(src);
}
void remote_hexdump(uint64_t addr, size_t size) { cfi_remote_hexdump(addr, size); }
bool remote_write(uint64_t dst, const void *src, uint64_t size) {
    if (lara_active()) return p_lara_write(dst, src, size);
    return cfi_remote_write(dst, src, size);
}
bool remote_write64(uint64_t dst, uint64_t val) {
    if (lara_active()) return p_lara_write64(dst, val);
    return cfi_remote_write64(dst, val);
}
bool remote_writeStr(uint64_t dst, const char *str) {
    if (lara_active()) return p_lara_write_str(dst, str);
    return cfi_remote_writeStr(dst, str);
}
uint64_t remote_call_trojan_mem(void) {
    if (lara_active()) return p_lara_trojan();
    return cfi_remote_call_trojan_mem();
}
int destroy_remote_call(void) {
    if (lara_active()) return p_lara_destroy();
    return cfi_destroy_remote_call();
}
void abandon_remote_call(void) {
    if (lara_active()) { p_lara_destroy(); return; }
    cfi_abandon_remote_call();
}
bool remote_call_has_local_state(void) {
    if (lara_active()) return p_lara_has_state();
    return cfi_remote_call_has_local_state();
}
bool remote_call_current_success(void) {
    if (lara_active()) return p_lara_success();
    return cfi_remote_call_current_success();
}
int remote_call_current_pid(void) {
    if (lara_active()) return p_lara_pid();
    return cfi_remote_call_current_pid();
}
bool remote_call_uses_vphone_bridge(void) {
    if (lara_active()) return false;
    return cfi_remote_call_uses_vphone_bridge();
}
int remote_call_set_stable_timeout_floor_ms(int ms) {
    if (lara_active()) return 0;
    return cfi_remote_call_set_stable_timeout_floor_ms(ms);
}
RemoteCallInitFailure remote_call_last_init_failure(void) {
    if (lara_active()) return p_lara_failure && p_lara_failure() ? RemoteCallInitFailureOther : RemoteCallInitFailureNone;
    return cfi_remote_call_last_init_failure();
}
uint32_t remote_call_last_init_failure_pid(void) {
    if (lara_active()) return (uint32_t)p_lara_pid();
    return cfi_remote_call_last_init_failure_pid();
}
const char *remote_call_init_failure_description(RemoteCallInitFailure f) {
    return cfi_remote_call_init_failure_description(f);
}
void remote_call_with_session(RemoteCallSession *session, void (^block)(void)) {
    cfi_remote_call_with_session(session, block);
}
