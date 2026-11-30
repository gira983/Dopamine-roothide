//
//  DOFreeFireBridge.m
//  Dopamine
//

#import "DOFreeFireBridge.h"
#import "DOJailbreaker.h"
#import <libjailbreak/libjailbreak.h>
#import "TaskRop/RemoteCall.h"

NSString * const DOFreeFireBridgeAttachDidChangeNotification = @"DOFreeFireBridgeAttachDidChange";

extern int proc_listpids(uint32_t type, uint32_t typeinfo, void *buffer, int buffersize);
extern int proc_name(int pid, void *buffer, uint32_t buffersize);
extern void lara_offsets_init(void);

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
@property (nonatomic, assign) uint64_t resolvedTtep;
@property (nonatomic, assign) int resolvedVariant;
@property (nonatomic, assign) uint64_t targetVmMap;
@property (nonatomic, strong) RemoteCall *remoteMirror;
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
        _resolvedTtep = 0;
        _resolvedVariant = -1;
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

// The top-level translation table lives in the target pmap, but neither the
// field nor its encoding is stable across builds: pmap+0 held a kernel virtual
// address on one kernel, pmap+8 a physical address with the ASID in the low bits
// on the same one, and the struct table's pmap.ttep pointed at a field holding a
// PTE. So do not trust a constant, and do not hand unverified values to the
// physrw primitive either: it maps whatever physical address it is given and a
// wild one panics the kernel. Instead take every pointer-shaped word out of the
// pmap, normalise it to a kernel virtual address, walk the target page tables
// with kernel reads only, and keep the candidate that resolves the target's own
// Mach-O header.

// Geometry is architectural, not per-device. kconstant(ARM_TT_L1_INDEX_MASK) is
// zero when the boot constants do not carry it, and then every walk silently
// fails, so the tables below are spelled out.
typedef struct {
    uint64_t offMask;
    uint64_t shift;
    uint64_t indexMask;
    uint64_t typeBlock;
} DOKRWTTLevel;

static const DOKRWTTLevel kDOKRWTT16K[4] = {
    { 0x00007fffffffffffull, 47, 0x0001800000000000ull, 0 },
    { 0x0000000fffffffffull, 36, 0x0000007ff0000000ull, 0 },
    { 0x0000000001ffffffull, 25, 0x0000000ffe000000ull, 0 },
    { 0x0000000000003fffull, 14, 0x0000000001ffc000ull, 2 },
};

static const DOKRWTTLevel kDOKRWTT4K[4] = {
    { 0x0000007fffffffffull, 39, 0x0000ff8000000000ull, 0 },
    { 0x000000003fffffffull, 30, 0x0000003fc0000000ull, 0 },
    { 0x00000000001fffffull, 21, 0x000000003fe00000ull, 0 },
    { 0x0000000000000fffull, 12, 0x00000000001ff000ull, 2 },
};

typedef struct {
    int firstShift;
    int nlevels;
    int stride;
    BOOL alignRoot;
    BOOL rawRoot;
} DOKRWTTVariant;

// XNU pmap roots are not uniform: 16K kernels use a 3-level L1 root, some
// builds expose a tt_entry array with 16-byte entries, and PPL may hand back
// a raw physical root. Try the known layouts and remember the one that works.
static const DOKRWTTVariant kDOKRWTTVariants[] = {
    { 36, 3,  8, YES, NO  },
    { 36, 3,  8, NO,  NO  },
    { 36, 3,  8, NO,  YES },
    { 36, 3, 16, NO,  YES },
    { 36, 3, 16, NO,  NO  },
    { 47, 4,  8, YES, NO  },
    { 47, 4, 16, NO,  NO  },
    { 25, 2,  8, YES, NO  },
};
static const int kDOKRWTTVariantCount = (int)(sizeof(kDOKRWTTVariants) / sizeof(kDOKRWTTVariants[0]));

#define DOKRW_TTE_VALID      0x1ull
#define DOKRW_TTE_TYPE_MASK  0x2ull
#define DOKRW_TTE_ADDR_MASK  0x0000fffffffff000ull

// lara/offsets.m pins the two supported kernel VA windows: A-series
// 0xffffffdc00000000..0xfffffffbffffffff and M-series iPad
// 0xfffffe0000000000..0xfffffe8fffffffff. The previous 0xffffffe000000000 floor
// rejected real objects: on 20G75 the target vm_map is 0xffffffdc0f9bd180, so
// every attach died with "task has no vm_map". The all-ones region above
// 0xffffffff00000000 is never a kernel object and holds sentinels such as
// 0xffffffffffffffe7 that panic copy_validate if they reach the socket kread.
static BOOL DOKRWLooksLikeKernelPointer(uint64_t value)
{
    if (value >= 0xffffffdc00000000ULL && value < 0xfffffffc00000000ULL) return YES;
    if (value >= 0xfffffe0000000000ULL && value < 0xfffffe9000000000ULL) return YES;
    return NO;
}

// DRAM on these SoCs starts at 0x800000000; nothing below that is a page table.
static BOOL DOKRWLooksLikePhysical(uint64_t value)
{
    return value >= 0x800000000ULL && value < 0x1000000000ULL;
}

// The kernel direct map sits just above the kernel base. Anything outside that
// window is an unmapped kernel address, and the socket kread faults on those, so
// they must never reach it.
static BOOL DOKRWLooksLikeDirectMap(uint64_t value)
{
    return value >= 0xfffffff000000000ULL && value < 0xfffffff200000000ULL;
}

// Walks the page tables with kernel reads only. The root may be a kernel virtual
// address or a physical one: kconstant(cpuTTEP) on 20G75 is physical
// (0x806df4000), and the pmap fields we probe can be either, so both modes are
// handled the same way libjailbreak's vtophys does, just with the socket kread
// instead of physrw. A virtual root is read in place (pmap.tte can point into the
// 0xffffffd... heap, outside the direct map); only a physical root is first
// converted with phystokv.
- (uint64_t)translate:(uint64_t)root va:(uint64_t)va levels:(const DOKRWTTLevel *)levels
{
    BOOL physical = (root & 0xf000000000000000ULL) == 0;
    if (physical ? !DOKRWLooksLikePhysical(root) : !DOKRWLooksLikeKernelPointer(root)) return 0;

    uint64_t base = root;
    for (int level = 1; level <= 3; level++) {
        const DOKRWTTLevel *lvl = &levels[level];
        uint64_t index = (va & lvl->indexMask) >> lvl->shift;
        uint64_t entryAddr = base + index * sizeof(uint64_t);
        uint64_t readAddr = physical ? phystokv(entryAddr) : entryAddr;
        if (physical ? !DOKRWLooksLikeDirectMap(readAddr) : !DOKRWLooksLikeKernelPointer(readAddr)) return 0;

        uint64_t entry = 0;
        if (kreadbuf(readAddr, &entry, sizeof(entry)) != 0) return 0;
        if ((entry & DOKRW_TTE_VALID) != DOKRW_TTE_VALID) return 0;

        if ((entry & DOKRW_TTE_TYPE_MASK) == lvl->typeBlock) {
            uint64_t pa = (entry & DOKRW_TTE_ADDR_MASK & ~lvl->offMask) | (va & lvl->offMask);
            return DOKRWLooksLikePhysical(pa) ? pa : 0;
        }

        uint64_t next = entry & DOKRW_TTE_ADDR_MASK;
        if (physical) {
            if (!DOKRWLooksLikePhysical(next)) return 0;
            base = next;
        } else {
            uint64_t nextVA = phystokv(next);
            if (!DOKRWLooksLikeDirectMap(nextVA)) return 0;
            base = nextVA;
        }
    }
    return 0;
}

- (uint64_t)readPteAt:(uint64_t)addr
{
    if (DOKRWLooksLikePhysical(addr)) {
        // physrw is the safe path for PPL-owned tables. The direct-map fallback
        // only covers the launchd translation path, where physrw is absent.
        uint64_t value = 0;
        if ([[DOJailbreaker sharedInstance] physreadbuf:addr to:&value size:sizeof(value)] == 0) return value;
        uint64_t kva = phystokv(addr);
        if (!DOKRWLooksLikeDirectMap(kva)) return 0;
        value = 0;
        if (kreadbuf(kva, &value, sizeof(value)) != 0) return 0;
        return value;
    }
    if (!DOKRWLooksLikeDirectMap(addr)) return 0;
    uint64_t value = 0;
    if (kreadbuf(addr, &value, sizeof(value)) != 0) return 0;
    return value;
}

- (uint64_t)translateVariant:(int)variant root:(uint64_t)root va:(uint64_t)va
{
    if (variant < 0 || variant >= kDOKRWTTVariantCount) return 0;
    const DOKRWTTVariant *v = &kDOKRWTTVariants[variant];

    uint64_t base = root;
    if (v->alignRoot && DOKRWLooksLikeKernelPointer(base)) base &= ~0x3fffull;

    for (int lvl = 0; lvl < v->nlevels; lvl++) {
        int shift = v->firstShift - lvl * 11;
        uint64_t idx = (va >> shift) & 0x7ffull;
        uint64_t desc = [self readPteAt:base + idx * (uint64_t)v->stride];
        if (!desc) return 0;

        if (lvl == 0 && v->rawRoot) {
            uint64_t next = desc & ~0x3fffull;
            if (!DOKRWLooksLikePhysical(next)) return 0;
            base = next;
            continue;
        }

        if ((desc & 3) == 1) {
            uint64_t mask = (1ull << shift) - 1;
            uint64_t pa = (desc & ~mask) | (va & mask);
            return DOKRWLooksLikePhysical(pa) ? pa : 0;
        }
        if ((desc & 3) != 3) return 0;

        uint64_t next = desc & ~0x3fffull;
        if (!DOKRWLooksLikePhysical(next)) return 0;
        if (lvl == v->nlevels - 1) {
            uint64_t pa = next | (va & 0x3fffull);
            return DOKRWLooksLikePhysical(pa) ? pa : 0;
        }
        base = next;
    }
    return 0;
}

- (uint64_t)translateAnyGeometry:(uint64_t)root va:(uint64_t)va
{
    if (self.resolvedVariant >= 0 && self.resolvedVariant < kDOKRWTTVariantCount) {
        uint64_t pa = [self translateVariant:self.resolvedVariant root:root va:va];
        if (pa) return pa;
    }
    for (int i = 0; i < kDOKRWTTVariantCount; i++) {
        if (i == self.resolvedVariant) continue;
        uint64_t pa = [self translateVariant:i root:root va:va];
        if (pa) {
            if (self.resolvedVariant != i) {
                DOKRWLog(@"ff: page-table variant %d selected (shift=%d levels=%d stride=%d raw=%d)",
                         i, kDOKRWTTVariants[i].firstShift,
                         kDOKRWTTVariants[i].nlevels,
                         kDOKRWTTVariants[i].stride,
                         kDOKRWTTVariants[i].rawRoot ? 1 : 0);
                self.resolvedVariant = i;
            }
            return pa;
        }
    }
    return 0;
}

- (BOOL)ttepCandidate:(uint64_t)candidate translates:(uint64_t)va
{
    BOOL physical = (candidate & 0xf000000000000000ULL) == 0;
    if (physical ? !DOKRWLooksLikePhysical(candidate) : !DOKRWLooksLikeDirectMap(candidate)) return NO;
    uint64_t pa = [self translateAnyGeometry:candidate va:va];
    if (!pa) return NO;
    uint64_t kva = phystokv(pa);
    if (!DOKRWLooksLikeDirectMap(kva)) return NO;
    return kread32(kva) == 0xfeedfacf;
}

- (uint64_t)resolveTtepForPmap:(uint64_t)pmap anchors:(const uint64_t *)anchors count:(int)anchorCount
{

    uint64_t kernelBase = kconstant(base);
    uint64_t ttBase = kconstant(cpuTTEP);
    DOKRWLog(@"ff: selftest page=0x%llx base=0x%llx physBase=0x%llx virtBase=0x%llx ttBase=0x%llx kvtophys(base)=0x%llx mine16=0x%llx mine4k=0x%llx",
             (uint64_t)vm_real_kernel_page_size, kernelBase,
             (uint64_t)kconstant(physBase), (uint64_t)kconstant(virtBase), ttBase,
             (uint64_t)kvtophys(kernelBase),
             [self translate:ttBase va:kernelBase levels:kDOKRWTT16K],
             [self translate:ttBase va:kernelBase levels:kDOKRWTT4K]);

    uint64_t words[64] = {0};
    if (kreadbuf(pmap, words, sizeof(words)) != 0) {
        DOKRWLog(@"ff: pmap 0x%llx unreadable", pmap);
        return 0;
    }

    uint64_t tried[128] = {0};
    int triedCount = 0;
    uint64_t firstTable = 0;

    for (int i = 0; i < 64; i++) {
        uint64_t raw = words[i];
        if (!raw) continue;

        uint64_t variants[6] = {0};
        int variantCount = 0;

        if (DOKRWLooksLikeKernelPointer(raw)) {
            variants[variantCount++] = raw;
            variants[variantCount++] = raw & ~0x3fffULL;
            uint64_t deref = kread_ptr(raw);
            if (DOKRWLooksLikeKernelPointer(deref)) {
                // pmap fields often point at a {KVA, PA} tt_entry pair, not at
                // the table base itself. The KVA can be non-page-aligned
                // (e.g. 0xfffffff10dcf39c0), so try it both raw and aligned.
                variants[variantCount++] = deref;
                variants[variantCount++] = deref & ~0x3fffULL;
                uint64_t deref2 = kread64(raw + 8);
                if (DOKRWLooksLikePhysical(deref2)) {
                    variants[variantCount++] = deref2;
                }
            }
        }
        else if (DOKRWLooksLikePhysical(raw)) {
            variants[variantCount++] = raw;
            variants[variantCount++] = raw & ~0xfffULL;
            variants[variantCount++] = raw & ~0x3fffULL;
        }

        for (int v = 0; v < variantCount; v++) {
            uint64_t candidate = variants[v];
            if (!candidate) continue;

            BOOL seen = NO;
            for (int t = 0; t < triedCount; t++) {
                if (tried[t] == candidate) { seen = YES; break; }
            }
            if (seen) continue;
            if (triedCount < 128) tried[triedCount++] = candidate;

            if (!firstTable && (candidate & 3) == 0) {
                uint64_t l1 = [self readPteAt:candidate];
                if ((l1 & 3) == 3) firstTable = candidate;
            }

            BOOL virtualCandidate = (candidate & 0xf000000000000000ULL) != 0;
            uint64_t probeAddr = virtualCandidate ? candidate : phystokv(candidate);
            uint64_t probe[2] = {0, 0};
            BOOL probeReadable = virtualCandidate ? DOKRWLooksLikeKernelPointer(probeAddr)
                                                  : DOKRWLooksLikeDirectMap(probeAddr);
            if (probeReadable && kreadbuf(probeAddr, probe, sizeof(probe)) == 0) {
                DOKRWLog(@"ff: cand pmap+0x%02x 0x%llx e0=0x%llx e1=0x%llx", i * 8, candidate, probe[0], probe[1]);
            }

            for (int a = 0; a < anchorCount; a++) {
                if ([self ttepCandidate:candidate translates:anchors[a]]) {
                    DOKRWLog(@"ff: ttep resolved 0x%llx from pmap+0x%x (raw=0x%llx) anchor=0x%llx",
                             candidate, i * 8, raw, anchors[a]);
                    return candidate;
                }
            }
        }
    }

    if (firstTable) {
        uint64_t l1 = [self readPteAt:firstTable];
        uint64_t l2 = l1 & ~0x3fffull;
        DOKRWLog(@"ff: diag table=0x%llx L1=0x%llx L2=0x%llx", firstTable, l1, l2);
        for (int i = 0; i < 16; i++) {
            DOKRWLog(@"ff: diag L2[%d]=0x%llx", i, [self readPteAt:l2 + (uint64_t)i * 8]);
        }
    }
    DOKRWLog(@"ff: ttep unresolved for pmap 0x%llx after %d candidates", pmap, triedCount);
    return 0;
}

- (uint64_t)targetTtep
{
    if (!self.targetProc) return 0;
    if (self.resolvedTtep) return self.resolvedTtep;
    lara_offsets_init();

    uint64_t task = self.targetTask ?: proc_task(self.targetProc);
    if (!task) return 0;

    uint64_t map = kread_ptr(task + koffsetof(task, map));
    if (!DOKRWLooksLikeKernelPointer(map)) {
        DOKRWLog(@"ff: task 0x%llx has no vm_map (map=0x%llx)", task, map);
        return 0;
    }
    uint64_t pmap = kread_ptr(map + koffsetof(vm_map, pmap));
    if (!DOKRWLooksLikeKernelPointer(pmap)) {
        DOKRWLog(@"ff: vm_map 0x%llx has no pmap (pmap=0x%llx)", map, pmap);
        return 0;
    }

    self.targetVmMap = map;
    if (!self.remoteMirror) {
        RemoteCall *mirror = [[RemoteCall alloc] init];
        [mirror setPageMirrorVmMap:map];
        self.remoteMirror = mirror;
        DOKRWLog(@"ff: page mirror vm_map=0x%llx", map);
    }
    if (self.remoteMirror) {
        DOKRWLog(@"ff: page mirror active, skipping TTEP walk");
        return 0;
    }

    // Anchors come from the target's own map, not from a hardcoded 0x100000000:
    // every entry start that is above the page-zero is a virtual address the
    // process really has mapped, so a candidate table that resolves one of them
    // to a Mach-O header is the right table.
    uint64_t anchors[64];
    int anchorCount = 0;
    anchors[anchorCount++] = 0x100000000ULL;

    uint64_t hdr = map + koffsetof(vm_map, hdr);
    uint32_t nentries = kread32(hdr + koffsetof(vm_map_header, nentries));
    DOKRWLog(@"ff: map 0x%llx pmap 0x%llx hdr 0x%llx nentries=%u", map, pmap, hdr, nentries);

    uint64_t entry = kread_ptr(hdr + koffsetof(vm_map_header, first));
    for (int i = 0; i < 48 && DOKRWLooksLikeKernelPointer(entry) && i < (int)nentries; i++) {
        uint64_t start = kread64(entry + koffsetof(vm_map_entry, start));
        uint64_t end = kread64(entry + koffsetof(vm_map_entry, end));
        DOKRWLog(@"ff: vme[%d] 0x%llx-0x%llx", i, start, end);
        if (end > start && start >= 0x100000000ULL && anchorCount < 64) {
            anchors[anchorCount++] = start;
        }
        entry = kread_ptr(entry + koffsetof(vm_map_entry, next));
    }

    uint64_t ttep = [self resolveTtepForPmap:pmap anchors:anchors count:anchorCount];
    if (ttep) self.resolvedTtep = ttep;
    return ttep;
}

// Target access goes through the kernel direct map: translate the target page,
// turn the physical address into a kernel virtual one and use the socket
// kread/kwrite. physrw is not involved, so a fresh exploit and a stash recovery
// behave the same.
- (int)ffCopy:(uint64_t)va buffer:(void *)buffer length:(size_t)len write:(BOOL)write
{
    if (self.remoteMirror) {
        BOOL ok = write ? [self.remoteMirror remote_write:va from:buffer size:len]
                        : [self.remoteMirror remoteRead:va to:buffer size:len];
        if (!ok) {
            DOKRWLog(@"ff: mirror %@ failed va=0x%llx len=%zu", write ? @"write" : @"read", va, len);
        }
        return ok ? 0 : -1;
    }

    uint64_t ttep = [self targetTtep];
    if (!ttep) return -1;

    uint8_t *bytes = (uint8_t *)buffer;
    size_t pageSize = vm_real_kernel_page_size ? vm_real_kernel_page_size : 0x4000;
    size_t done = 0;
    while (done < len) {
        uint64_t cur = va + done;
        size_t pageOff = (size_t)(cur & (pageSize - 1));
        size_t chunk = MIN(len - done, pageSize - pageOff);

        uint64_t pa = [self translateAnyGeometry:ttep va:cur];
        if (!pa) {
            DOKRWLog(@"ff: translate failed for 0x%llx", cur);
            return -1;
        }
        if (!DOKRWLooksLikePhysical(pa)) return -1;

        // Read/write through physrw, not phystokv+kread: a stale leaf can
        // point at an in-range-but-unmapped direct-map hole and panic.
        int r = write ? [[DOJailbreaker sharedInstance] physwritebuf:pa from:&bytes[done] size:chunk]
                      : [[DOJailbreaker sharedInstance] physreadbuf:pa to:&bytes[done] size:chunk];
        if (r != 0) return -1;
        done += chunk;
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

// ---------------------------------------------------------------- dyld images
// Primary discovery: the task keeps dyld_all_image_infos (all_image_info_addr
// right in the task struct). It holds every loaded image's Mach-O pointer and
// install path - exact, no scanning, no task port. The struct address is found
// by scanning the first 0x548 bytes of the task for a user-space pointer whose
// target self-validates as dyld_all_image_infos (version + sane infoArray).
// 0x548 is the task-struct field limit the extmod resolver probes; reading the
// old 0x800 crossed into the next zone element and the socket kread tripped
// zalloc's zone bound check.
// No fixed task offset is kept: the heuristic is self-validating.
static const size_t kFFTaskScanSize = 0x548;

- (uint64_t)scanForImageViaDyldInfo:(const char *)imageName {
    if (!self.targetProc) return 0;
    uint64_t task = self.targetTask ?: proc_task(self.targetProc);
    if (!task) return 0;

    uint8_t buf[kFFTaskScanSize];
    memset(buf, 0, sizeof(buf));
    if (kreadbuf(task, buf, sizeof(buf)) != 0) {
        DOKRWLog(@"ff: dyld scan: task read failed");
        return 0;
    }

    for (NSUInteger off = 0x8; off + sizeof(uint64_t) <= sizeof(buf); off += 8) {
        uint64_t v;
        memcpy(&v, buf + off, sizeof(v));
        if (v < 0x100000000ULL || v >= 0x8000000000ULL) continue;

        uint32_t version = 0, count = 0;
        uint64_t infoArray = 0;
        if ([self ffRead:v into:&version length:4] != 0) continue;
        if ([self ffRead:v + 4 into:&count length:4] != 0) continue;
        if ([self ffRead:v + 8 into:&infoArray length:8] != 0) continue;
        if (version < 15 || version > 40 || count == 0 || count > 4096 || infoArray < 0x100000000ULL) continue;

        DOKRWLog(@"ff: dyld info @0x%llx (task+0x%lx) version=%u images=%u",
                 (unsigned long long)v, (unsigned long)off, version, count);

        for (uint32_t i = 0; i < count; i++) {
            uint64_t entry = infoArray + (uint64_t)i * 0x20;
            uint64_t imageHeader = 0, filePathPtr = 0;
            if ([self ffRead:entry into:&imageHeader length:8] != 0) break;
            if (!imageHeader || imageHeader < 0x100000000ULL) continue;
            if ([self ffRead:entry + 0x10 into:&filePathPtr length:8] != 0) continue;
            if (!filePathPtr || filePathPtr < 0x100000000ULL) continue;

            char pathBuf[512] = {0};
            size_t readLen = sizeof(pathBuf) - 1;
            if ([self ffRead:filePathPtr into:pathBuf length:readLen] != 0) continue;
            pathBuf[readLen] = 0;
            if (strstr(pathBuf, imageName) != NULL) {
                DOKRWLog(@"ff: dyld image match: %s base=0x%llx (index %u)",
                         pathBuf, (unsigned long long)imageHeader, i);
                return imageHeader;
            }
        }
    }
    DOKRWLog(@"ff: dyld scan: no match for %s", imageName);
    return 0;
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
    self.resolvedTtep = 0;
    self.resolvedVariant = -1;

    BOOL zeroed = [krw zeroExtmodStatisticsForPid:pid];
    DOKRWLog(@"ff: extmod zero target=%@", zeroed ? @"yes" : @"no");

    // Sanity check: the pmap walk must be able to read the target's memory
    // before we report a successful attach.
    uint64_t probeTtep = [self targetTtep];
    if (!probeTtep && !self.remoteMirror) {
        self.targetProc = 0;
        self.targetTask = 0;
        self.attachedPid = 0;
        if (error) *error = [NSError errorWithDomain:@"DOFreeFireBridge" code:4
            userInfo:@{NSLocalizedDescriptionKey : @"Failed to resolve the target page tables."}];
        return *error;
    }

    uint64_t base = [self scanForImageViaDyldInfo:kUnityFrameworkName];
    if (!base) base = [self scanForImageNamed:kUnityFrameworkName];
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
    _resolvedTtep = 0;
    _resolvedVariant = -1;
    _targetVmMap = 0;
    _remoteMirror = nil;

    [[NSNotificationCenter defaultCenter] postNotificationName:DOFreeFireBridgeAttachDidChangeNotification object:self];
}

@end
