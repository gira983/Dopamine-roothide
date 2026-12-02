#ifndef DopamineKRW_h
#define DopamineKRW_h
#import <Foundation/Foundation.h>
#import <stdint.h>
#import <sys/types.h>
BOOL kdy_dopamine_krw_bootstrap(void);
BOOL kdy_dopamine_krw_ready(void);
ssize_t kdy_dopamine_kread(uint64_t addr, void *buf, size_t size);
ssize_t kdy_dopamine_kwrite(uint64_t addr, const void *buf, size_t size);
#endif
