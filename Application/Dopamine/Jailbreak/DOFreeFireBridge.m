//
//  DOFreeFireBridge.m
//  Dopamine
//

#import "DOFreeFireBridge.h"
#import "DOJailbreaker.h"
#import <libjailbreak/libjailbreak.h>

NSString * const DOFreeFireBridgeAttachDidChangeNotification = @"DOFreeFireBridgeAttachDidChange";

extern int proc_listpids(uint32_t type, uint32_t typeinfo, void *buffer, int buffersize);
extern int proc_name(int pid, void *buffer, uint32_t buffersize);

#ifndef PROC_ALL_PIDS
#define PROC_ALL_PIDS 1
#endif

// iOS user-space image region; excludes the dyld shared cache above it.
static const uint64_t kImageRegionLow  = 0x100000000ULL;
static const uint64_t kImageRegionHigh = 0x1600000000ULL;

static const char *kUnityFrameworkName = "UnityFramework";

@interface DOFreeFireBridge ()
@property (nonatomic, assign) pid_t attachedPid;
@property (nonatomic, assign) uint64_t targetProc;
@property (nonatomic, assign) uint64_t targetTask;
@property (nonatomic, assign) BOOL targetTaskPinned;
@property (nonatomic, assign) uint64_t unityBase;
@end

@implementation DOFreeFireBridge

+ (instancetype)sharedInstance
{
    static DOFreeFireBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[DOFreeFireBridge alloc] init];
    });
    return instance;
}

- (instancetype)init
{
    if ((self = [super init])) {
        _attached = NO;
        _attachedPid = 0;
        _targetProc = 0;
        _targetTask = 0;
        _targetTaskPinned = NO;
        _unityBase = 0;
        _espEnabled = NO;
        _espShowBoxes = YES;
        _espShowLines = YES;
        _espShowHealth = YES;
        _espShowNames = YES;
        _espShowDistance = YES;
        _espShowPlayerCount = YES;
        _espShowBones = NO;
        _aimEnabled = NO;
        _aimShowFov = YES;
        _aimFov = 250.0f;
        _aimSpeed = 1000.0f;
        _aimPos = 0;
        _aimTrigger = 0;
        _aimIgnoreBot = NO;
        _aimIgnoreKnock = NO;
        _aimCheckVisible = YES;
        _aimLine = NO;
        _silentAim = NO;
        _speedEnabled = NO;
    }
    return self;
}

- (NSDictionary *)functionState
{
    return @{
        @"espEnabled" : @(self.espEnabled),
        @"espShowBoxes" : @(self.espShowBoxes),
        @"espShowLines" : @(self.espShowLines),
        @"espShowHealth" : @(self.espShowHealth),
        @"espShowNames" : @(self.espShowNames),
        @"espShowDistance" : @(self.espShowDistance),
        @"espShowPlayerCount" : @(self.espShowPlayerCount),
        @"espShowBones" : @(self.espShowBones),
        @"aimEnabled" : @(self.aimEnabled),
        @"aimShowFov" : @(self.aimShowFov),
        @"aimFov" : @(self.aimFov),
        @"aimSpeed" : @(self.aimSpeed),
        @"aimPos" : @(self.aimPos),
        @"aimTrigger" : @(self.aimTrigger),
        @"aimIgnoreBot" : @(self.aimIgnoreBot),
        @"aimIgnoreKnock" : @(self.aimIgnoreKnock),
        @"aimCheckVisible" : @(self.aimCheckVisible),
        @"aimLine" : @(self.aimLine),
        @"silentAim" : @(self.silentAim),
        @"speedEnabled" : @(self.speedEnabled),
    };
}

- (NSString *)statusText
{
    if (!self.attached) return @"not attached";
    return [NSString stringWithFormat:@"pid %d · UnityFramework 0x%llx",
            self.attachedPid, (unsigned long long)self.unityBase];
}

// ------------------------------------------------------------------- pid

- (pid_t)freeFirePid
{
    if (self.attachedPid > 0) return self.attachedPid;
    return [self findFreeFirePid];
}

- (pid_t)findFreeFirePid
{
    int size = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
    if (size <= 0) return -1;
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)size];
    int used = proc_listpids(PROC_ALL_PIDS, 0, data.mutableBytes, size);
    if (used <= 0) return -1;
    int count = used / (int)sizeof(pid_t);
    pid_t *pids = (pid_t *)data.mutableBytes;
    for (int i = 0; i < count; i++) {
        pid_t pid = pids[i];
        if (pid <= 0) continue;
        char name[256] = {0};
        if (proc_name(pid, name, sizeof(name)) <= 0) continue;
        NSString *procName = [NSString stringWithUTF8String:name];
        if (procName && [procName.lowercaseString containsString:@"freefire"]) {
            return pid;
        }
    }
    return -1;
}

- (BOOL)isFreeFireRunning
{
    return [self findFreeFirePid] > 0;
}

// --------------------------------------------------- kernel-chain vm read
// The whole read path lives in the kernel chain: proc -> task -> vm_map ->
// pmap -> ttep, then vreadbuf walks the target page tables and reads the
// physical page via the physrw primitive. No task port is ever created.

- (void)dumpWordsAt:(uint64_t)addr count:(int)count label:(NSString *)label
{
    if (addr < 0xffff000000000000ULL) {
        DOKRWLog(@"ff: dump %@ skipped (addr=0x%llx)", label, addr);
        return;
    }
    for (int base = 0; base < count; base += 4) {
        uint64_t w[4] = {0, 0, 0, 0};
        if (kreadbuf(addr + base * 8, w, sizeof(w)) != 0) {
            DOKRWLog(@"ff: dump %@ +0x%x read failed", label, base * 8);
            return;
        }
        DOKRWLog(@"ff: dump %@ +0x%02x: %016llx %016llx %016llx %016llx",
                 label, base * 8, w[0], w[1], w[2], w[3]);
    }
}

static BOOL DOKRWLooksLikeKernelPointer(uint64_t value)
{
    if (value >= 0xffffffdc00000000ULL && value < 0xfffffffc00000000ULL) return YES;
    if (value >= 0xfffffe0000000000ULL && value < 0xfffffe9000000000ULL) return YES;
    return NO;
}

// Target access goes through libjailbreak's proc_vreadbuf/proc_vwritebuf: the
// kernel walks the target pmap->ttep itself, so the per-device page-table and
// vm_map mirror code is not needed.
- (int)ffCopy:(uint64_t)va buffer:(void *)buffer length:(size_t)len write:(BOOL)write
{
    if (!self.targetProc || !buffer || len == 0) return -1;
    int r = write ? proc_vwritebuf(self.targetProc, (const void *)va, buffer, len)
                  : proc_vreadbuf(self.targetProc, (const void *)va, buffer, len);
    if (r != 0) {
        DOKRWLog(@"ff: proc_v%s failed va=0x%llx len=%zu", write ? "write" : "read", va, len);
        return -1;
    }
    return 0;
}

- (int)ffRead:(uint64_t)va into:(void *)outData length:(size_t)len
{
    if (!self.targetProc || !outData || len == 0) return -1;
    return [self ffCopy:va buffer:outData length:len write:NO];
}

- (int)ffWrite:(uint64_t)va from:(const void *)data length:(size_t)len
{
    if (!self.targetProc || !data || len == 0) return -1;
    return [self ffCopy:va buffer:(void *)data length:len write:YES];
}

// ------------------------------------------------- Mach-O install-name check
// Ported from DSWUnity / darksword-fun (ff_is_module_macho): a mapped base is
// a real dylib when its LC_ID_DYLIB install name contains image_name. The
// result is self-validating, no dyld_all_image_infos dependency.

- (BOOL)regionIsImageNamed:(uint64_t)base imageName:(const char *)imageName
{
    if (base < kImageRegionLow || base >= kImageRegionHigh) return NO;

    struct mach_header_64 header;
    memset(&header, 0, sizeof(header));
    if ([self ffRead:base into:&header length:sizeof(header)] != 0) return NO;
    if (header.magic != MH_MAGIC_64 || header.filetype != MH_DYLIB ||
        header.ncmds == 0 || header.ncmds >= 256) return NO;

    uint64_t cmdOffset = base + sizeof(struct mach_header_64);
    uint64_t commandsEnd = cmdOffset + header.sizeofcmds;

    for (uint32_t i = 0; i < header.ncmds; i++) {
        uint32_t cmd = 0, cmdsize = 0;
        if ([self ffRead:cmdOffset into:&cmd length:sizeof(cmd)] != 0) break;
        if ([self ffRead:cmdOffset + 4 into:&cmdsize length:sizeof(cmdsize)] != 0) break;
        if (cmdsize < 8 || cmdsize > 4096 || cmdOffset + cmdsize > commandsEnd) break;

        if (cmd == LC_ID_DYLIB) {
            uint32_t strOffset = 0;
            if ([self ffRead:cmdOffset + 8 into:&strOffset length:sizeof(strOffset)] != 0) break;
            if (strOffset >= cmdsize) break;
            char nameBuf[128] = {0};
            size_t readLen = sizeof(nameBuf) - 1;
            if (cmdsize - strOffset < readLen) readLen = cmdsize - strOffset;
            if ([self ffRead:cmdOffset + strOffset into:nameBuf length:readLen] != 0) break;
            return strstr(nameBuf, imageName) != NULL;
        }
        cmdOffset += cmdsize;
    }
    return NO;
}

// Walk the target's vm_map from the kernel side (header -> first entry ->
// next links) and test every executable low-address region start for a
// Mach-O dylib whose install name matches. No task port, no user-side
// region API — pure kernel R/W.
- (uint64_t)scanForImageNamed:(const char *)imageName
{
    uint64_t found = 0;
    int checked = 0;

    uint64_t task = self.targetTask ?: proc_task(self.targetProc);
    if (!task) return 0;
    uint64_t map = kread_ptr(task + koffsetof(task, map));
    if (!map) return 0;

    uint64_t hdr = map + koffsetof(vm_map, hdr);
    uint64_t entry = kread_ptr(hdr + koffsetof(vm_map_header, first));
    int walked = 0;
    while (entry && entry != hdr && walked < 8192) {
        uint64_t start = kread64(entry + koffsetof(vm_map_entry, start));
        uint64_t end = kread64(entry + koffsetof(vm_map_entry, end));
        uint64_t next = kread_ptr(entry + koffsetof(vm_map_entry, next));

        if (end > start && (end - start) >= 0x4000 &&
            start >= kImageRegionLow && start < kImageRegionHigh) {
            checked++;
            if (checked > 6000) break;
            if ([self regionIsImageNamed:start imageName:imageName]) {
                found = start;
                break;
            }
        }
        entry = next;
        walked++;
    }
    DOKRWLog(@"ff: vm_map walk: %d entries, %d candidates checked, %s found=0x%llx",
             walked, checked, imageName, (unsigned long long)found);
    return found;
}

// ------------------------------------------------------------------ attach

- (NSError *)attachWithError:(NSError **)error
{
    if (self.attached) {
        pid_t current = [self findFreeFirePid];
        if (current > 0 && current == self.attachedPid) return nil;
        DOKRWLog(@"ff: attached pid %d is gone (current %d), re-attaching",
                 self.attachedPid, current);
        [self detach];
    }

    DOJailbreaker *krw = [DOJailbreaker sharedInstance];
    if (!krw.kernelRWReady) {
        if (error) *error = [NSError errorWithDomain:@"DOFreeFireBridge" code:1
            userInfo:@{NSLocalizedDescriptionKey : @"Kernel R/W required. Get kernel R/W first."}];
        return *error;
    }

    DOKRWLog(@"ff: attach requested");

    pid_t pid = [self findFreeFirePid];
    if (pid <= 0) {
        if (error) *error = [NSError errorWithDomain:@"DOFreeFireBridge" code:2
            userInfo:@{NSLocalizedDescriptionKey : @"FreeFire process not found. Launch the game and try again."}];
        return *error;
    }
    DOKRWLog(@"ff: found FreeFire pid=%d", pid);

    uint64_t ffProc = proc_find(pid);
    if (!ffProc) {
        if (error) *error = [NSError errorWithDomain:@"DOFreeFireBridge" code:3
            userInfo:@{NSLocalizedDescriptionKey :
                       [NSString stringWithFormat:@"proc_find(%d) failed in the kernel chain.", pid]}];
        return *error;
    }

    uint64_t ffTask = proc_task(ffProc);
    if (!ffTask) {
        if (error) *error = [NSError errorWithDomain:@"DOFreeFireBridge" code:3
            userInfo:@{NSLocalizedDescriptionKey : @"FreeFire task is not available."}];
        return *error;
    }

    // task starts with lck_mtx_t (16 bytes), then os_refcnt_t ref_count at
    // +0x10. Pin one reference so the task and its vm_map cannot be freed
    // while ESP reads run. Never decrement: a non-atomic dec can free a live
    // task, and leaking one ref per attach is harmless.
    uint32_t refCount = kread32(ffTask + 0x10);
    uint8_t taskActive = 0;
    kreadbuf(ffTask + 0x14, &taskActive, 1);
    if (!refCount || refCount > 0x10000 || !taskActive) {
        DOKRWLog(@"ff: task dead/suspicious task=0x%llx ref=%u active=%u",
                 (unsigned long long)ffTask, refCount, taskActive);
        if (error) *error = [NSError errorWithDomain:@"DOFreeFireBridge" code:3
            userInfo:@{NSLocalizedDescriptionKey : @"FreeFire task is exiting; retry after the game is stable."}];
        return *error;
    }
    if (kwrite32(ffTask + 0x10, refCount + 1) == 0) {
        self.targetTaskPinned = YES;
        DOKRWLog(@"ff: task 0x%llx pinned ref %u -> %u",
                 (unsigned long long)ffTask, refCount, refCount + 1);
    } else {
        DOKRWLog(@"ff: task pin failed for 0x%llx ref=%u",
                 (unsigned long long)ffTask, refCount);
    }

    self.targetProc = ffProc;
    self.targetTask = ffTask;
    self.attachedPid = pid;

    BOOL zeroed = [krw zeroExtmodStatisticsForPid:pid];
    DOKRWLog(@"ff: extmod zero target=%@", zeroed ? @"yes" : @"no");

    uint64_t base = [self scanForImageNamed:kUnityFrameworkName];
    if (base == 0) {
        self.targetProc = 0;
        self.targetTask = 0;
        self.attachedPid = 0;
        if (error) *error = [NSError errorWithDomain:@"DOFreeFireBridge" code:5
            userInfo:@{NSLocalizedDescriptionKey : @"UnityFramework base not found in FreeFire regions."}];
        return *error;
    }

    self.unityBase = base;
    _attached = YES;
    DOKRWLog(@"ff: attached pid=%d proc=0x%llx UnityFramework base=0x%llx",
             pid, (unsigned long long)ffProc, (unsigned long long)base);

    [[NSNotificationCenter defaultCenter] postNotificationName:DOFreeFireBridgeAttachDidChangeNotification object:self];
    return nil;
}

- (void)detach
{
    if (!self.attached && self.targetProc == 0) return;
    DOKRWLog(@"ff: detach pid=%d", self.attachedPid);

    _attached = NO;
    _attachedPid = 0;
    _targetProc = 0;
    _targetTask = 0;
    _targetTaskPinned = NO;
    _unityBase = 0;

    [[NSNotificationCenter defaultCenter] postNotificationName:DOFreeFireBridgeAttachDidChangeNotification object:self];
}

@end
