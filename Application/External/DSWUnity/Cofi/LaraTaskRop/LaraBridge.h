#ifndef LARA_BRIDGE_H
#define LARA_BRIDGE_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

int lara_rc_init(const char *process, int timeout_ms);
int lara_rc_destroy(void);
bool lara_rc_has_state(void);
bool lara_rc_success(void);
int lara_rc_pid(void);
uint64_t lara_rc_trojan_mem(void);
uint64_t lara_rc_call(int timeout, const char *name,
                      uint64_t x0, uint64_t x1, uint64_t x2, uint64_t x3,
                      uint64_t x4, uint64_t x5, uint64_t x6, uint64_t x7);
uint64_t lara_rc_call_addr(int timeout, uint64_t pcAddr, const char *name,
                           uint64_t x0, uint64_t x1, uint64_t x2, uint64_t x3,
                           uint64_t x4, uint64_t x5, uint64_t x6, uint64_t x7);
bool lara_rc_read(uint64_t src, void *dst, uint64_t size);
uint64_t lara_rc_read64(uint64_t src);
bool lara_rc_write(uint64_t dst, const void *src, uint64_t size);
bool lara_rc_write64(uint64_t dst, uint64_t val);
bool lara_rc_write_str(uint64_t dst, const char *str);
int lara_rc_last_failure(void);

#ifdef __cplusplus
}
#endif

#endif
