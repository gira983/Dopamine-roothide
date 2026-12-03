/*
 * DSWExtmodGuard.h — DSWUnity-side wrapper around extmod_guard.
 * Add to the Cofi target together with src/extmod_guard.c.
 */
#import <Foundation/Foundation.h>
#include "extmod_guard.h"

extern int eg_backend_dswunity(eg_backend *out);

@interface DSWExtmodGuard : NSObject

@property (nonatomic, readonly) uint32_t offset;
@property (nonatomic, readonly) eg_status lastStatus;

+ (instancetype)shared;

/* Resolves the game task through the kernel and zeroes the counters
 * synchronously. Returns NO when anything failed; lastStatus says what. */
- (BOOL)attachToPid:(pid_t)pid name:(NSString *)name;

/* Re-zero on a timer. 5 Hz is enough: the counters only move when another
 * agent touches the task, and detection reads them between frames. */
- (void)startWatchdogWithHz:(double)hz;
- (void)stopWatchdog;

@end
