#import "DSWExtmodGuard.h"

#import <dispatch/dispatch.h>

@implementation DSWExtmodGuard {
    eg_guard _guard;
    BOOL _inited;
    dispatch_queue_t _queue;
    dispatch_source_t _timer;
    double _hz;
}

+ (instancetype)shared
{
    static DSWExtmodGuard *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [DSWExtmodGuard new]; });
    return shared;
}

- (instancetype)init
{
    self = [super init];
    if (!self) return nil;
    _queue = dispatch_queue_create("ds.extmod.guard", DISPATCH_QUEUE_SERIAL);
    _lastStatus = EG_E_ARG;
    return self;
}

- (BOOL)ensureInit
{
    if (_inited) return YES;
    eg_backend be;
    if (eg_backend_dswunity(&be) != 0) return NO;

    NSString *docs = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *cache = [docs stringByAppendingPathComponent:@"extmod_offsets.txt"];
    eg_guard_init(&_guard, &be, cache.UTF8String);
    _inited = YES;
    return YES;
}

- (BOOL)attachToPid:(pid_t)pid name:(NSString *)name
{
    @synchronized (self) {
        if (![self ensureInit]) {
            _lastStatus = EG_E_ARG;
            return NO;
        }
        eg_status st = eg_attach(&_guard, pid, name.UTF8String);
        _lastStatus = st;
        NSLog(@"[extmod] attach pid=%d name=%@ off=0x%x status=%s",
              pid, name, _guard.offset, eg_status_str(st));
        return st == EG_OK;
    }
}

- (void)startWatchdogWithHz:(double)hz
{
    if (hz <= 0) return;
    @synchronized (self) {
        if (!_inited || !_guard.attached) return;
        [self stopWatchdog];
        _hz = hz;
        _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
        uint64_t interval = (uint64_t)(NSEC_PER_SEC / hz);
        dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, interval),
                                  interval, interval / 2);
        __weak typeof(self) weakSelf = self;
        dispatch_source_set_event_handler(_timer, ^{
            __strong typeof(self) self_ = weakSelf;
            if (!self_) return;
            eg_status st = eg_tick(&self_->_guard);
            if (st != EG_OK) {
                self_->_lastStatus = st;
                NSLog(@"[extmod] tick pid=%d status=%s", self_->_guard.pid,
                      eg_status_str(st));
            }
        });
        dispatch_resume(_timer);
    }
}

- (void)stopWatchdog
{
    if (_timer) {
        dispatch_source_cancel(_timer);
        _timer = nil;
    }
}

- (uint32_t)offset
{
    return _guard.offset;
}

@end
