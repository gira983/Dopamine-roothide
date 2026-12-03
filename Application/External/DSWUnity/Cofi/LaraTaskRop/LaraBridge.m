#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import "RemoteCall.h"
#import "LaraBridge.h"

static RemoteCall *g_lara_rc = nil;
static int g_lara_last_failure = 0;

bool islcruntime(void) { return false; }

int lara_rc_init(const char *process, int timeout_ms) {
    (void)timeout_ms;
    if (g_lara_rc) return 0;
    @autoreleasepool {
        NSString *name = process ? @(process) : @"SpringBoard";
        g_lara_rc = [[RemoteCall alloc] initWithProcess:name useMigFilterBypass:NO];
    }
    if (!g_lara_rc) {
        g_lara_last_failure = 7;
        return -1;
    }
    g_lara_last_failure = 0;
    return 0;
}

int lara_rc_destroy(void) {
    if (!g_lara_rc) return 0;
    int r = [g_lara_rc destroyRemoteCall];
    g_lara_rc = nil;
    return r;
}

bool lara_rc_has_state(void) { return g_lara_rc != nil; }
bool lara_rc_success(void) { return g_lara_rc != nil; }
int lara_rc_pid(void) { return g_lara_rc ? g_lara_rc.pid : -1; }
uint64_t lara_rc_trojan_mem(void) { return g_lara_rc ? g_lara_rc.trojanMem : 0; }

uint64_t lara_rc_call(int timeout, const char *name,
                      uint64_t x0, uint64_t x1, uint64_t x2, uint64_t x3,
                      uint64_t x4, uint64_t x5, uint64_t x6, uint64_t x7) {
    if (!g_lara_rc || !name) return 0;
    void *pc = dlsym(RTLD_DEFAULT, name);
    if (!pc) return 0;
    uint64_t args[8] = {x0, x1, x2, x3, x4, x5, x6, x7};
    return [g_lara_rc doRemoteCallStableWithTimeout:timeout
                                       functionName:(char *)name
                                    functionPointer:pc
                                               args:args
                                           argCount:8];
}

uint64_t lara_rc_call_addr(int timeout, uint64_t pcAddr, const char *name,
                           uint64_t x0, uint64_t x1, uint64_t x2, uint64_t x3,
                           uint64_t x4, uint64_t x5, uint64_t x6, uint64_t x7) {
    if (!g_lara_rc) return 0;
    uint64_t args[8] = {x0, x1, x2, x3, x4, x5, x6, x7};
    return [g_lara_rc doRemoteCallStableWithTimeout:timeout
                                       functionName:(char *)(name ?: "(addr)")
                                    functionPointer:(void *)pcAddr
                                               args:args
                                           argCount:8];
}

bool lara_rc_read(uint64_t src, void *dst, uint64_t size) {
    return g_lara_rc ? [g_lara_rc remoteRead:src to:dst size:size] : false;
}
uint64_t lara_rc_read64(uint64_t src) {
    return g_lara_rc ? [g_lara_rc remoteRead64From:src] : 0;
}
bool lara_rc_write(uint64_t dst, const void *src, uint64_t size) {
    return g_lara_rc ? [g_lara_rc remote_write:dst from:src size:size] : false;
}
bool lara_rc_write64(uint64_t dst, uint64_t val) {
    return g_lara_rc ? [g_lara_rc remote_write64:dst value:val] : false;
}
bool lara_rc_write_str(uint64_t dst, const char *str) {
    return g_lara_rc ? [g_lara_rc remote_write:dst string:str] : false;
}
int lara_rc_last_failure(void) { return g_lara_last_failure; }
