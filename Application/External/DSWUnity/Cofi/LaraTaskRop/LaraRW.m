#import <Foundation/Foundation.h>
#import "darksword.h"
#import "../kexploit/krw.h"
#import "../kexploit/kutils.h"

uint64_t ds_kread64(uint64_t a) { return kread64(a); }
uint32_t ds_kread32(uint64_t a) { return kread32(a); }
uint16_t ds_kread16(uint64_t a) { return kread16(a); }
uint8_t ds_kread8(uint64_t a) { return kread8(a); }
void ds_kwrite64(uint64_t a, uint64_t v) { kwrite64(a, v); }
void ds_kwrite32(uint64_t a, uint32_t v) { kwrite32(a, v); }
void ds_kwrite16(uint64_t a, uint16_t v) { kwrite16(a, v); }
void ds_kwrite8(uint64_t a, uint8_t v) { kwrite8(a, v); }
void ds_kread(uint64_t a, void *b, uint64_t n) { kreadbuf(a, b, n); }
void ds_kwrite(uint64_t a, void *b, uint64_t n) { kwritebuf(a, b, n); }
void ds_kreadbuf(uint64_t a, void *b, uint64_t n) { kreadbuf(a, b, n); }
void ds_kwritebuf(uint64_t a, const void *b, uint64_t n) { kwritebuf(a, b, n); }
void ds_kwritezoneelement(uint64_t dst, const void *src, uint64_t len) { kwrite_zone_element(dst, src, len); }
uint64_t ds_kreadptr(uint64_t va) { return kread_ptr(va); }
uint64_t ds_kreadsmrptr(uint64_t va) { return kread_smrptr(va); }
uint64_t ds_kallocarrdec(uint64_t ptr) { return kalloc_array_decode(ptr); }
bool ds_isvalid(uint64_t addr) { return is_kaddr_valid(addr); }
