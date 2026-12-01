//
//  DOFFGameEngine.m
//  Dopamine
//
//  Reads the FreeFire match state through DOFreeFireBridge's kernel-chain
//  reads and produces snapshots for the overlay. Aim writes follow the
//  DSWUnity write model: rotation quaternion to Player+0x614/0x628/0x1A8C,
//  speed as a float multiplier to PlayerAttributes.RunSpeedUpScale.
//

#import "DOFFGameEngine.h"
#import "DOFreeFireBridge.h"
#import "DOFFGameOffsets.h"
#import <UIKit/UIKit.h>
#import <math.h>

static inline BOOL ffValid(uint64_t v)
{
    return v > 0x100000000ULL && v < 0x800000000000ULL;
}

typedef struct {
    float x, y, z;
} FVec3;

typedef struct {
    float x, y, z, w;
} FQuat;

typedef struct {
    FVec3 position;
    FQuat rotation;
    FVec3 scale;
} FTMatrix;

static inline BOOL rd(DOFreeFireBridge *b, uint64_t addr, void *out, size_t len);

// helper: read n bytes, return success
static inline BOOL rd(DOFreeFireBridge *b, uint64_t addr, void *out, size_t len)
{
    return addr && [b ffRead:addr into:out length:len] == 0;
}

static inline float frd32(DOFreeFireBridge *b, uint64_t addr)
{
    float v = 0;
    if (rd(b, addr, &v, 4)) return v;
    return 0;
}
static inline uint64_t rd64(DOFreeFireBridge *b, uint64_t addr)
{
    uint64_t v = 0;
    if (rd(b, addr, &v, 8)) return v;
    return 0;
}
static inline uint32_t rd32(DOFreeFireBridge *b, uint64_t addr)
{
    uint32_t v = 0;
    if (rd(b, addr, &v, 4)) return v;
    return 0;
}
static inline uint16_t rd16(DOFreeFireBridge *b, uint64_t addr)
{
    uint16_t v = 0;
    if (rd(b, addr, &v, 2)) return v;
    return 0;
}
static inline uint8_t rd8(DOFreeFireBridge *b, uint64_t addr)
{
    uint8_t v = 0;
    if (rd(b, addr, &v, 1)) return v;
    return 0;
}
static inline FVec3 rdv3(DOFreeFireBridge *b, uint64_t addr)
{
    FVec3 v = {0, 0, 0};
    if (addr) [b ffRead:addr into:&v length:12];
    return v;
}

// ---------------------------------------------------------------- transform

#define FF_MAX_BONE_INDEX 8192

static BOOL readParentIndex(DOFreeFireBridge *b, uint64_t indices, int child, int *parent)
{
    return rd(b, indices + (uint64_t)child * 4, parent, 4);
}

static BOOL applyParentMatrix(DOFreeFireBridge *b, uint64_t matrixList, int idx, FVec3 *inout)
{
    FTMatrix m;
    if (!rd(b, matrixList + (uint64_t)idx * sizeof(FTMatrix), &m, sizeof(m))) return NO;
    if (!isfinite(m.position.x) || !isfinite(m.scale.x)) return NO;

    float rotX = m.rotation.x, rotY = m.rotation.y, rotZ = m.rotation.z, rotW = m.rotation.w;
    float sX = inout->x * m.scale.x;
    float sY = inout->y * m.scale.y;
    float sZ = inout->z * m.scale.z;

    inout->x = m.position.x + sX + (sX * ((rotY * rotY * -2.0f) - (rotZ * rotZ * 2.0f))) +
               (sY * ((rotW * rotZ * -2.0f) - (rotY * rotX * -2.0f))) +
               (sZ * ((rotZ * rotX * 2.0f) - (rotW * rotY * -2.0f)));
    inout->y = m.position.y + sY +
               (sX * ((rotX * rotY * 2.0f) - (rotW * rotZ * -2.0f))) +
               (sY * ((rotZ * rotZ * -2.0f) - (rotX * rotX * 2.0f))) +
               (sZ * ((rotW * rotX * -2.0f) - (rotZ * rotY * -2.0f)));
    inout->z = m.position.z + sZ +
               (sX * ((rotW * rotY * -2.0f) - (rotX * rotZ * -2.0f))) +
               (sY * ((rotY * rotZ * 2.0f) - (rotW * rotX * -2.0f))) +
               (sZ * ((rotX * rotX * -2.0f) - (rotY * rotY * 2.0f)));
    return isfinite(inout->x) && isfinite(inout->y) && isfinite(inout->z);
}

// Unity transform chain: node -> inner -> matrix-list/index, walk parents.
static FVec3 readTransformWorld(DOFreeFireBridge *b, uint64_t transObj2)
{
    FVec3 out = {0, 0, 0};
    const GameOffsets *o = GameOffsetsCurrent();
    if (!ffValid(transObj2)) return out;

    uint64_t transObj = rd64(b, transObj2 + o->TransformInner);
    if (!ffValid(transObj)) return out;
    uint64_t matrix = rd64(b, transObj + o->TransformMatrix);
    if (!ffValid(matrix)) return out;

    int32_t index = -1;
    if (!rd(b, transObj + o->TransformIndex, &index, 4) || index < 0 || index > FF_MAX_BONE_INDEX)
        return out;

    uint64_t matrixList = rd64(b, matrix + o->MatrixList);
    uint64_t matrixIndices = rd64(b, matrix + o->MatrixIndices);
    if (!ffValid(matrixList) || !ffValid(matrixIndices)) return out;

    if (!rd(b, matrixList + (uint64_t)index * sizeof(FTMatrix), &out, sizeof(FVec3))) return (FVec3){0, 0, 0};
    if (!isfinite(out.x) || !isfinite(out.y) || !isfinite(out.z)) return (FVec3){0, 0, 0};

    int visited[65];
    int vsize = 0;
    visited[vsize++] = index;
    int cur = index, parent = -1;
    if (!readParentIndex(b, matrixIndices, cur, &parent)) return (FVec3){0, 0, 0};
    while (parent >= 0) {
        if (parent > FF_MAX_BONE_INDEX || vsize >= 64) return (FVec3){0, 0, 0};
        for (int i = 0; i < vsize; i++) if (visited[i] == parent) return (FVec3){0, 0, 0};
        visited[vsize++] = parent;
        if (!applyParentMatrix(b, matrixList, parent, &out)) return (FVec3){0, 0, 0};
        cur = parent;
        if (!readParentIndex(b, matrixIndices, cur, &parent)) return (FVec3){0, 0, 0};
    }
    return out;
}

static FVec3 readBoneWorld(DOFreeFireBridge *b, uint64_t player, uint64_t nodeOffset)
{
    const GameOffsets *o = GameOffsetsCurrent();
    uint64_t bodyPart = rd64(b, player + nodeOffset);
    if (!ffValid(bodyPart)) return (FVec3){0, 0, 0};
    uint64_t node = rd64(b, bodyPart + o->BodyPartTransNode);
    if (!ffValid(node)) return (FVec3){0, 0, 0};
    return readTransformWorld(b, node);
}

// -------------------------------------------------------------------- math

static BOOL worldToScreen(const FVec3 *obj, const float *m, float screenW, float screenH,
                          float *outX, float *outY, float *outW)
{
    float w = m[3] * obj->x + m[7] * obj->y + m[11] * obj->z + m[15];
    if (outW) *outW = w;
    if (!isfinite(w) || w < 0.001f) return NO;

    float x = (screenW / 2) + (m[0] * obj->x + m[4] * obj->y + m[8] * obj->z + m[12]) / w * (screenW / 2);
    float y = (screenH / 2) - (m[1] * obj->x + m[5] * obj->y + m[9] * obj->z + m[13]) / w * (screenH / 2);
    if (!isfinite(x) || !isfinite(y)) return NO;
    // A garbage matrix or bone can project to a finite but absurd coordinate;
    // Core Graphics chokes on huge layer frames.
    if (fabsf(x) > 100000.0f || fabsf(y) > 100000.0f) return NO;

    *outX = x;
    *outY = y;
    return YES;
}

static void mat4Mul(const float *P, const float *V, float *out)
{
    for (int col = 0; col < 4; col++) {
        for (int row = 0; row < 4; row++) {
            float s = 0;
            for (int k = 0; k < 4; k++) s += P[k * 4 + row] * V[col * 4 + k];
            out[col * 4 + row] = s;
        }
    }
}

// quaternion that rotates from to dir (Unity LookRotation, up = +Y)
static FQuat quatLookRotation(FVec3 dir)
{
    FQuat q = {0, 0, 0, 1};
    float len = sqrtf(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z);
    if (len < 1e-6f) return q;
    dir.x /= len; dir.y /= len; dir.z /= len;

    FVec3 up = {0, 1, 0};
    float d = up.x * dir.x + up.y * dir.y + up.z * dir.z;
    if (fabsf(d) > 0.9999f) {
        // looking straight up/down — build orthonormal basis manually
        FVec3 alt = {1, 0, 0};
        q.x = alt.z * dir.y - alt.y * dir.z; // cross(alt, dir)
        q.y = alt.x * dir.z - alt.z * dir.x;
        q.z = alt.y * dir.x - alt.x * dir.y;
        float half = sqrtf(2.0f * (1.0f + 0.0f)) * 0.5f;
        q.x *= half; q.y *= half; q.z *= half;
        q.w = 0.0f;
        return q;
    }

    FVec3 right = { dir.z * up.y - dir.y * up.z, dir.x * up.z - dir.z * up.x, dir.y * up.x - dir.x * up.y };
    float rl = sqrtf(right.x * right.x + right.y * right.y + right.z * right.z);
    if (rl < 1e-6f) return q;
    right.x /= rl; right.y /= rl; right.z /= rl;

    FVec3 newUp = { dir.y * right.z - dir.z * right.y, dir.z * right.x - dir.x * right.z, dir.x * right.y - dir.y * right.x };

    // rotation matrix columns
    float m00 = right.x, m01 = newUp.x, m02 = dir.x;
    float m10 = right.y, m11 = newUp.y, m12 = dir.y;
    float m20 = right.z, m21 = newUp.z, m22 = dir.z;

    float trace = m00 + m11 + m22;
    if (trace > 0) {
        float s = 0.5f / sqrtf(trace + 1.0f);
        q.w = 0.25f / s;
        q.x = (m21 - m12) * s;
        q.y = (m02 - m20) * s;
        q.z = (m10 - m01) * s;
    } else if (m00 > m11 && m00 > m22) {
        float s = 2.0f * sqrtf(1.0f + m00 - m11 - m22);
        q.w = (m21 - m12) / s;
        q.x = 0.25f * s;
        q.y = (m01 + m10) / s;
        q.z = (m02 + m20) / s;
    } else if (m11 > m22) {
        float s = 2.0f * sqrtf(1.0f + m11 - m00 - m22);
        q.w = (m02 - m20) / s;
        q.x = (m01 + m10) / s;
        q.y = 0.25f * s;
        q.z = (m12 + m21) / s;
    } else {
        float s = 2.0f * sqrtf(1.0f + m22 - m00 - m11);
        q.w = (m10 - m01) / s;
        q.x = (m02 + m20) / s;
        q.y = (m12 + m21) / s;
        q.z = 0.25f * s;
    }
    return q;
}

static FQuat quatNormalize(FQuat q)
{
    float n = sqrtf(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w);
    if (n < 1e-8f) return (FQuat){0, 0, 0, 1};
    q.x /= n; q.y /= n; q.z /= n; q.w /= n;
    return q;
}

static FQuat quatSlerp(FQuat a, FQuat b, float t)
{
    float dot = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
    if (dot < 0) { b.x = -b.x; b.y = -b.y; b.z = -b.z; b.w = -b.w; dot = -dot; }
    float bx = b.x, by = b.y, bz = b.z, bw = b.w;
    if (dot < 0.9995f) {
        float theta = acosf(dot);
        float st = sinf(theta);
        float wa = sinf((1 - t) * theta) / st;
        float wb = sinf(t * theta) / st;
        bx *= wb; by *= wb; bz *= wb; bw *= wb;
        a.x *= wa; a.y *= wa; a.z *= wa; a.w *= wa;
        return quatNormalize((FQuat){a.x + bx, a.y + by, a.z + bz, a.w + bw});
    }
    return quatNormalize((FQuat){a.x + (bx - a.x) * t, a.y + (by - a.y) * t,
                                 a.z + (bz - a.z) * t, a.w + (bw - a.w) * t});
}

// ---------------------------------------------------------------- HP / PRI

static BOOL readDataPoolUInt16(DOFreeFireBridge *b, uint64_t player, int index, uint16_t *outValue)
{
    const GameOffsets *o = GameOffsetsCurrent();
    if (index < 0 || index > 32) return NO;
    uint64_t pool = rd64(b, player + o->DataPool);
    if (!ffValid(pool)) return NO;
    uint64_t entries = rd64(b, pool + o->DataPoolInner);
    if (!ffValid(entries)) return NO;
    uint64_t entry = rd64(b, entries + o->DataPoolEntriesBase + (uint64_t)index * o->DataPoolEntryStride);
    if (!ffValid(entry)) return NO;
    uint16_t value = rd16(b, entry + o->DataPoolValue);
    *outValue = value;
    return YES;
}

static BOOL readPlayerHP(DOFreeFireBridge *b, uint64_t player, int *outHp, int *outMaxHp)
{
    const GameOffsets *o = GameOffsetsCurrent();
    uint64_t pool = rd64(b, player + o->DataPool);
    if (!ffValid(pool)) return NO;
    uint64_t entries = rd64(b, pool + o->DataPoolInner);
    if (!ffValid(entries)) return NO;
    uint64_t current = rd64(b, entries + o->DataPoolEntriesBase);
    uint64_t maximum = rd64(b, entries + o->DataPoolEntriesBase + o->DataPoolEntryStride);
    if (!ffValid(current) || !ffValid(maximum)) return NO;
    uint16_t hp = rd16(b, current + o->DataPoolValue);
    uint16_t maxHp = rd16(b, maximum + o->DataPoolValue);
    if (!maxHp || maxHp > 10000 || hp > maxHp) return NO;
    *outHp = hp;
    *outMaxHp = maxHp;
    return YES;
}

// ---------------------------------------------------------------- nickname

static NSString *readNickname(DOFreeFireBridge *b, uint64_t player)
{
    const GameOffsets *o = GameOffsetsCurrent();
    uint64_t strAddr = rd64(b, player + o->Nickname);
    if (!ffValid(strAddr)) return nil;
    int32_t len = 0;
    if (!rd(b, strAddr + 0x10, &len, 4) || len <= 0 || len > 64) return nil;
    if (len * 2 > 128) return nil;
    char buf[130];
    if (!rd(b, strAddr + 0x14, buf, (size_t)(len * 2))) return nil;
    buf[len * 2] = 0;
    return [NSString stringWithCharacters:(const unichar *)buf length:len];
}

// ------------------------------------------------------------------ engine

@interface DOFFGameEngine ()
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic, strong) NSMutableArray<DOFFPlayerInfo *> *snapshot;
@property (nonatomic, strong) DOFFPlayerInfo *snapshotTarget;
@property (nonatomic, copy) NSString *snapshotStatus;
@property (nonatomic, assign) BOOL snapshotInMatch;
@property (nonatomic, readonly) float *viewMatrix;
@property (nonatomic, assign) BOOL hasViewMatrix;
@property (nonatomic, assign) uint64_t localPlayer;
@property (nonatomic, assign) FVec3 cameraPos;
@end

@implementation DOFFPlayerInfo
@end

@implementation DOFFGameEngine
{
    float _vm[16];
}

+ (instancetype)sharedInstance
{
    static DOFFGameEngine *inst = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _snapshot = [NSMutableArray array];
        _viewMatrix = _vm;
        _snapshotStatus = @"idle";
        _speedMultiplier = 1.0f;
    }
    return self;
}

- (void)start
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.link) {
            self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
            self.link.preferredFrameRateRange = (CAFrameRateRange){ .minimum = 20, .maximum = 30, .preferred = 30 };
            [self.link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        }
    });
}

- (void)stop
{
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.link invalidate];
        self.link = nil;
    });
}

- (NSString *)statusText { return self.snapshotStatus; }
- (BOOL)inMatch { return self.snapshotInMatch; }
- (NSArray<DOFFPlayerInfo *> *)players { return [self.snapshot copy]; }
- (DOFFPlayerInfo *)aimTarget { return self.snapshotTarget; }

// -------------------------------------------------------------- tick

- (void)tick
{
    @autoreleasepool {
        [self runTick];
    }
}

- (void)runTick
{
    DOFreeFireBridge *bridge = [DOFreeFireBridge sharedInstance];
    if (!bridge.isAttached || bridge.unityBase == 0) {
        self.snapshotStatus = @"FreeFire не подключен";
        self.snapshotInMatch = NO;
        [self.snapshot removeAllObjects];
        return;
    }

    const GameOffsets *o = GameOffsetsCurrent();
    uint64_t base = bridge.unityBase;

    // ---- statics chain
    uint64_t typeInfo = rd64(bridge, base + o->GameFacadeTypeInfo);
    if (!ffValid(typeInfo)) {
        self.snapshotStatus = @"GameFacade_TypeInfo не найден (оффсеты под другую версию?)";
        self.snapshotInMatch = NO;
        [self.snapshot removeAllObjects];
        return;
    }
    uint64_t statics = rd64(bridge, typeInfo + o->TypeInfoStatics);
    if (!ffValid(statics)) {
        self.snapshotStatus = @"statics не найден";
        self.snapshotInMatch = NO;
        [self.snapshot removeAllObjects];
        return;
    }
    uint64_t matchGame = rd64(bridge, statics + o->CurrentMatchGame);
    if (!ffValid(matchGame)) matchGame = rd64(bridge, statics + o->CurrentGame);
    if (!ffValid(matchGame)) {
        self.snapshotStatus = @"лобби (MatchGame отсутствует)";
        self.snapshotInMatch = NO;
        [self.snapshot removeAllObjects];
        return;
    }

    uint64_t match = rd64(bridge, matchGame + o->Match);
    if (!ffValid(match)) {
        self.snapshotStatus = @"Match не найден";
        self.snapshotInMatch = NO;
        [self.snapshot removeAllObjects];
        return;
    }

    uint64_t localPlayer = rd64(bridge, match + o->MatchLocalPlayer);
    self.localPlayer = localPlayer;

    // ---- camera
    uint64_t camMgr = rd64(bridge, matchGame + o->CameraControllerManager);
    uint64_t camMain = ffValid(camMgr) ? rd64(bridge, camMgr + o->MainCamera) : 0;
    BOOL haveMatrix = NO;
    if (ffValid(camMain)) {
        uint64_t camInner = rd64(bridge, camMain + o->CameraInner);
        if (ffValid(camInner)) {
            self.cameraPos = rdv3(bridge, camInner + 0x2c);
            if (o->ProjMatrixOff == o->ViewMatrixOff + sizeof(float) * 16) {
                float vp[32];
                if (rd(bridge, camInner + o->ViewMatrixOff, vp, sizeof(vp))) {
                    mat4Mul(vp + 16, vp, self.viewMatrix);
                    haveMatrix = YES;
                }
            } else {
                float V[16], P[16];
                if (rd(bridge, camInner + o->ViewMatrixOff, V, sizeof(V)) &&
                    rd(bridge, camInner + o->ProjMatrixOff, P, sizeof(P))) {
                    mat4Mul(P, V, self.viewMatrix);
                    haveMatrix = YES;
                }
            }
        }
    }
    self.hasViewMatrix = haveMatrix;
    if (!haveMatrix) {
        self.snapshotStatus = @"камера не прочитана";
        self.snapshotInMatch = NO;
        [self.snapshot removeAllObjects];
        return;
    }

    // ---- player dictionary
    uint64_t playerDict = rd64(bridge, match + 0x148);
    uint64_t entryStride = o->DictEntryStrideBytePlayer ? o->DictEntryStrideBytePlayer : 0x28;
    uint64_t entryValueOff = o->DictEntryValueOffByte ? o->DictEntryValueOffByte : 0x20;
    int slotCap = 0;
    if (ffValid(playerDict)) {
        int cnt = (int)rd32(bridge, playerDict + o->DictCount);
        uint64_t entriesArr = rd64(bridge, playerDict + o->DictEntries);
        slotCap = ffValid(entriesArr) ? (int)rd32(bridge, entriesArr + o->Il2CppArrayMaxLength) : 0;
        if (cnt > 0 && entriesArr && slotCap >= cnt && slotCap <= 256) {
            entryStride = 24;
            entryValueOff = 16;
        } else {
            playerDict = rd64(bridge, match + o->MatchPlayerDict);
            if (ffValid(playerDict)) {
                cnt = (int)rd32(bridge, playerDict + o->DictCount);
                entriesArr = rd64(bridge, playerDict + o->DictEntries);
            } else {
                cnt = 0;
                entriesArr = 0;
            }
        }
        if (!ffValid(playerDict) || !ffValid(entriesArr) || cnt <= 0 || cnt > 256) {
            self.snapshotStatus = @"в лобби";
            self.snapshotInMatch = NO;
            [self.snapshot removeAllObjects];
            return;
        }
        if (slotCap <= 0 || slotCap > 2048 || cnt > slotCap || slotCap > 16 * (cnt + 1) + 64) {
            self.snapshotStatus = [NSString stringWithFormat:@"dict garbage (count=%d cap=%d)", cnt, slotCap];
            self.snapshotInMatch = NO;
            [self.snapshot removeAllObjects];
            return;
        }
        self.snapshotInMatch = YES;
        [self collectPlayersWithBridge:bridge dictEntries:entriesArr count:cnt
                               stride:entryStride valueOff:entryValueOff
                           localPlayer:localPlayer];
    } else {
        self.snapshotStatus = @"в лобби";
        self.snapshotInMatch = NO;
        [self.snapshot removeAllObjects];
        return;
    }

    // ---- speed
    if (bridge.speedEnabled && ffValid(localPlayer) && self.speedMultiplier != 1.0f) {
        uint64_t attrs = rd64(bridge, localPlayer + o->PlayerAttributes);
        if (ffValid(attrs)) {
            float cur = frd32(bridge, attrs + o->RunSpeedUpScale);
            if (isfinite(cur) && cur > 0.05f && cur < 100.0f && fabsf(cur - self.speedMultiplier) > 0.001f) {
                [bridge ffWrite:attrs + o->RunSpeedUpScale from:&self->_speedMultiplier length:4];
            }
        }
    }

    self.snapshotStatus = [NSString stringWithFormat:@"match ok · players=%lu", (unsigned long)self.snapshot.count];

    [self runAimWithBridge:bridge];
}

// ----------------------------------------------------------- player collect

- (void)collectPlayersWithBridge:(DOFreeFireBridge *)bridge
                     dictEntries:(uint64_t)entriesArr
                           count:(int)count
                          stride:(uint64_t)stride
                        valueOff:(uint64_t)valueOff
                     localPlayer:(uint64_t)localPlayer
{
    const GameOffsets *o = GameOffsetsCurrent();
    CGSize screen = UIScreen.mainScreen.bounds.size;
    NSMutableArray *fresh = [NSMutableArray arrayWithCapacity:count];

    for (int i = 0; i < count; i++) {
        uint64_t entryAddr = entriesArr + o->Il2CppArrayItems + (uint64_t)i * stride;
        uint64_t player = rd64(bridge, entryAddr + valueOff);
        if (!ffValid(player)) continue;

        DOFFPlayerInfo *info = [[DOFFPlayerInfo alloc] init];
        info.kaddr = player;

        // embedded PlayerID struct: {uint32 value; uint32 id; uint8 team; uint8 shortid; uint64 mask}
        info.teamID = rd8(bridge, player + o->PlayerID + 8);

        info.isBot = rd8(bridge, player + o->IsClientBot) != 0;
        info.isDead = rd8(bridge, player + o->IsDead) != 0;
        int hp = 0, maxHp = 0;
        if (readPlayerHP(bridge, player, &hp, &maxHp)) {
            info.hp = hp;
            info.maxHp = maxHp;
        }
        info.name = readNickname(bridge, player) ?: @"?";

        BOOL isLocal = (player == localPlayer);
        if (isLocal) {
            info.isTeammate = YES;
            info.onScreen = NO;
            [fresh addObject:info];
            continue;
        }
        info.isTeammate = NO;

        FVec3 head = readBoneWorld(bridge, player, o->HeadNode);
        FVec3 hip = readBoneWorld(bridge, player, o->HipNode);
        info.hasHead = isfinite(head.x) && (head.x || head.y || head.z);
        info.hasHip = isfinite(hip.x) && (hip.x || hip.y || hip.z);
        if (info.hasHead) {
            info.headX = head.x; info.headY = head.y; info.headZ = head.z;
        }
        if (info.hasHip) {
            info.hipX = hip.x; info.hipY = hip.y; info.hipZ = hip.z;
        }

        FVec3 body = info.hasHip ? hip : head;
        float dx = body.x - self.cameraPos.x;
        float dy = body.y - self.cameraPos.y;
        float dz = body.z - self.cameraPos.z;
        info.worldDist = sqrtf(dx * dx + dy * dy + dz * dz);

        if (info.hasHead && self.hasViewMatrix) {
            float sx, sy, sw;
            if (worldToScreen(&head, self.viewMatrix, screen.width, screen.height, &sx, &sy, &sw)) {
                info.onScreen = sx >= -50 && sx <= screen.width + 50 && sy >= -50 && sy <= screen.height + 50;
                info.screenHeadX = sx;
                info.screenHeadY = sy;
            }
        }
        if (info.hasHip && self.hasViewMatrix) {
            float sx, sy;
            if (worldToScreen(&body, self.viewMatrix, screen.width, screen.height, &sx, &sy, NULL)) {
                info.screenBodyX = sx;
                info.screenBodyY = sy;
                if (!info.onScreen) info.onScreen = sx >= -50 && sx <= screen.width + 50 && sy >= -50 && sy <= screen.height + 50;
            }
        }

        float cdx = info.screenHeadX - screen.width / 2;
        float cdy = info.screenHeadY - screen.height / 2;
        info.crosshairDist = sqrtf(cdx * cdx + cdy * cdy);

        if (self.snapshot.count < 200) [fresh addObject:info];
    }

    self.snapshot = fresh;
}

// --------------------------------------------------------------- aim

- (void)runAimWithBridge:(DOFreeFireBridge *)bridge
{
    const GameOffsets *o = GameOffsetsCurrent();
    uint64_t localPlayer = self.localPlayer;
    if (!bridge.aimEnabled || !ffValid(localPlayer)) return;

    CGSize screen = UIScreen.mainScreen.bounds.size;

    DOFFPlayerInfo *best = nil;
    for (DOFFPlayerInfo *p in self.snapshot) {
        if (p.isDead || p.isTeammate || !p.onScreen) continue;
        if (bridge.aimIgnoreBot && p.isBot) continue;
        if (p.crosshairDist > bridge.aimFov) continue;
        if (!best || p.crosshairDist < best.crosshairDist) best = p;
    }
    self.snapshotTarget = best;
    if (!best) return;

    // aim point: 0 = head, 1 = neck (14%), 2 = chest (52%)
    FVec3 head = {best.headX, best.headY, best.headZ};
    FVec3 hip = {best.hipX, best.hipY, best.hipZ};
    FVec3 aimPoint;
    if (bridge.aimPos == 0 || !best.hasHip) {
        aimPoint = head;
    } else {
        float t = (bridge.aimPos == 1) ? 0.14f : 0.52f;
        aimPoint.x = head.x + (hip.x - head.x) * t;
        aimPoint.y = head.y + (hip.y - head.y) * t;
        aimPoint.z = head.z + (hip.z - head.z) * t;
    }

    FQuat targetQ = quatLookRotation((FVec3){
        aimPoint.x - self.cameraPos.x,
        aimPoint.y - self.cameraPos.y,
        aimPoint.z - self.cameraPos.z,
    });
    if (!isfinite(targetQ.x)) return;
    targetQ = quatNormalize(targetQ);

    FQuat cur;
    if (!rd(bridge, localPlayer + o->AimRotation, &cur, 16)) return;
    float n = cur.x * cur.x + cur.y * cur.y + cur.z * cur.z + cur.w * cur.w;
    FQuat outQ = targetQ;
    if (n > 0.0001f) {
        cur = quatNormalize(cur);
        // smooth: blend by aimSpeed (points/second scaled)
        float speed = bridge.aimSpeed > 0 ? bridge.aimSpeed : 60.0f;
        float alpha = speed >= 1000.0f ? 1.0f : fminf(speed / 1000.0f * 4.0f, 1.0f);
        outQ = quatSlerp(cur, targetQ, alpha);
    }

    [bridge ffWrite:localPlayer + o->AimRotation from:&outQ length:16];
    [bridge ffWrite:localPlayer + o->AimRotationAux from:&outQ length:16];
    [bridge ffWrite:localPlayer + o->CurrentAimRotation from:&outQ length:16];
}

@end
