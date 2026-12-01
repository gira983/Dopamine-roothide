//
//  ffesp.mm — in-process ESP overlay payload for Free Fire
//
//  Injected via remote dlopen. Runs entirely inside the game process:
//  native memory reads (no kernel primitive needed), il2cpp chain walk,
//  UIKit overlay window + CADisplayLink draw.
//
//  Chain (FF 1.132.1):
//    UnityFramework + GameFacadeTypeInfo → Il2CppClass* → +0xB8 static_fields
//      → +0x8 CurrentMatchGame → +0x90 Match
//        → +0xD8 LocalPlayer, +0x148 Dictionary<byte,Player>
//      MatchGame +0xD8 CameraControllerManager → +0x20 GameCamera
//    Player node → +0x10 TransformNode.transform → +0x10 m_CachedPtr
//      → native Transform → +0x38 hierarchy/+0x40 index
//      → hierarchy +0x18 TransformData[], +0x20 parents[] → TRS walk
//
//  Config: <NSTemporaryDirectory>/kfun_esp.cfg → "flags=N" polled per tick.
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <mach-o/dyld.h>
#import <math.h>
#import <string.h>
#import <stdio.h>
#import <pthread.h>
#import <unistd.h>
#import <setjmp.h>
#import <signal.h>

#import "Offsets.h"
using namespace GameOffsets;

// ------------------------------------------------------------- fault guard
// Every pointer below comes from the game's own objects — a wrong offset for
// the running build derefs an unmapped VA and SIGSEGV kills ALL of Free Fire
// (observed: enabling ESP → instant game crash). Wrap every untrusted read in
// a per-thread sigjmp so a fault skips the read instead of killing the game.
static __thread sigjmp_buf               gEspJmp;
static __thread volatile sig_atomic_t    gEspArmed = 0;

static void esp_fault_handler(int sig, siginfo_t *si, void *uc)
{
    (void)si; (void)uc;
    if (gEspArmed) siglongjmp(gEspJmp, 1);
    // Not our guarded region — restore the default handler and re-fault so
    // genuine game crashes still produce a normal crash report.
    struct sigaction dfl = {0};
    dfl.sa_handler = SIG_DFL;
    sigaction(sig, &dfl, NULL);
}

static void esp_install_guard(void)
{
    struct sigaction sa = {0};
    sa.sa_sigaction = esp_fault_handler;
    sa.sa_flags = SA_SIGINFO | SA_NODEFER;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGSEGV, &sa, NULL);
    sigaction(SIGBUS,  &sa, NULL);
    sigaction(SIGILL,  &sa, NULL);
    sigaction(SIGTRAP, &sa, NULL);
    sigaction(SIGFPE,  &sa, NULL);
}

static bool esp_read(uint64_t a, void *out, size_t n)
{
    if (!a || !out || !n) return false;
    if (sigsetjmp(gEspJmp, 1)) { gEspArmed = 0; return false; }
    gEspArmed = 1;
    memcpy(out, (const void *)(uintptr_t)a, n);
    gEspArmed = 0;
    return true;
}

// ---------------------------------------------------------------- reader

static uint64_t gBase = 0;        // UnityFramework base
static uint64_t gStatics = 0;     // GameFacade static_fields
static int      gFlags = 0x3F;    // feature mask from kfun_esp.cfg

static inline uint64_t R64(uint64_t a) { uint64_t v = 0; esp_read(a, &v, 8); return v; }
static inline uint32_t R32(uint64_t a) { uint32_t v = 0; esp_read(a, &v, 4); return v; }
static inline uint8_t  R8 (uint64_t a) { uint8_t  v = 0; esp_read(a, &v, 1); return v; }

static bool user_ptr(uint64_t p)
{
    return p >= 0x100000000ULL && p <= 0x4000000000ULL;
}

typedef struct { float x, y, z; }    V3;
typedef struct { float x, y, z, w; } Q4;
typedef struct { float m[16]; }      M4;    // column-major

static M4 mat_identity(void)
{
    M4 m = {};
    m.m[0] = m.m[5] = m.m[10] = m.m[15] = 1.f;
    return m;
}

static M4 mat_mul(M4 a, M4 b)
{
    M4 r = {};
    for (int c = 0; c < 4; c++)
        for (int rw = 0; rw < 4; rw++)
            for (int k = 0; k < 4; k++)
                r.m[c*4 + rw] += a.m[k*4 + rw] * b.m[c*4 + k];
    return r;
}

static M4 mat_trs(V3 t, Q4 q, V3 s)
{
    M4 m = mat_identity();
    float x2 = q.x+q.x, y2 = q.y+q.y, z2 = q.z+q.z;
    float xx = q.x*x2, yy = q.y*y2, zz = q.z*z2;
    float xy = q.x*y2, xz = q.x*z2, yz = q.y*z2;
    float wx = q.w*x2, wy = q.w*y2, wz = q.w*z2;
    m.m[0] = (1.f - (yy+zz)) * s.x;  m.m[4] = (xy - wz) * s.y;  m.m[8]  = (xz + wy) * s.z;
    m.m[1] = (xy + wz) * s.x;        m.m[5] = (1.f - (xx+zz)) * s.y;  m.m[9] = (yz - wx) * s.z;
    m.m[2] = (xz - wy) * s.x;        m.m[6] = (yz + wx) * s.y;  m.m[10] = (1.f - (xx+yy)) * s.z;
    m.m[12] = t.x; m.m[13] = t.y; m.m[14] = t.z;
    return m;
}

// TransformData element layout (auto-detected once, same as external reader)
static uint64_t gTdStride = 0;
static int      gTdScaleOff = -1;

static bool td_detect(uint64_t elemAddr, uint64_t stride)
{
    uint8_t elem[0xB0];
    if (stride > sizeof(elem)) return false;
    if (!esp_read(elemAddr, elem, stride)) return false;
    for (int off = 0x10; off + 12 <= (int)stride; off += 4) {
        V3 sc;
        memcpy(&sc, elem + off, sizeof(sc));
        if (sc.x > 0.9f && sc.x < 1.1f && sc.y > 0.9f && sc.y < 1.1f &&
            sc.z > 0.9f && sc.z < 1.1f) {
            Q4 q;
            memcpy(&q, elem + off - 16, sizeof(q));
            float n = q.x*q.x + q.y*q.y + q.z*q.z + q.w*q.w;
            if (n > 0.5f && n < 2.0f) { gTdScaleOff = off; return true; }
        }
    }
    return false;
}

static uint64_t native_transform(uint64_t nodePtr)
{
    uint64_t node = R64(nodePtr);
    if (!user_ptr(node)) return 0;
    uint64_t mT = R64(node + TransformNodeTransform);
    if (!user_ptr(mT)) return 0;
    return R64(mT + UnityObjectCachedPtr);
}

static bool transform_pos(uint64_t nativeT, V3 *out)
{
    uint64_t hier  = R64(nativeT + TransformAccess);
    uint32_t index = R32(nativeT + TransformIndex);
    if (!hier || index > 0x100000) return false;
    uint64_t tdata = R64(hier + TransformData);
    uint64_t parr  = R64(hier + TransformParents);
    if (!tdata || !parr) return false;

    if (!gTdStride) {
        static const uint64_t strides[] = { 0x88, 0x80, 0x78, 0x70, 0x68,
                                            0x60, 0x58, 0x50, 0x48, 0x40, 0x38 };
        for (size_t s = 0; s < sizeof(strides)/sizeof(strides[0]); s++) {
            if (td_detect(tdata + index * strides[s], strides[s])) {
                gTdStride = strides[s];
                break;
            }
        }
        if (!gTdStride) return false;
        NSLog(@"[FFESP] TransformData stride=%#llx scaleOff=%#x",
              gTdStride, gTdScaleOff);
    }
    if (gTdScaleOff < 28) return false;   // pos sits 28B below scale in the elem

    M4 world = mat_identity();
    int depth = 0;
    for (;;) {
        uint8_t raw[0xB0];
        if (gTdStride > sizeof(raw) ||
            !esp_read(tdata + index * gTdStride, raw, gTdStride)) return false;
        V3 lp, ls; Q4 lr;
        memcpy(&lp, raw + gTdScaleOff - 28, sizeof(lp));
        memcpy(&lr, raw + gTdScaleOff - 16, sizeof(lr));
        memcpy(&ls, raw + gTdScaleOff,      sizeof(ls));
        world = mat_mul(mat_trs(lp, lr, ls), world);
        int32_t parent = (int32_t)R32(parr + index * 4);
        if (parent < 0 || parent == (int32_t)index || depth++ > 64) break;
        index = (uint32_t)parent;
    }
    out->x = world.m[12]; out->y = world.m[13]; out->z = world.m[14];
    return true;
}

static V3 player_bone(uint64_t player, uint64_t nodeOff)
{
    V3 v = {0,0,0};
    uint64_t nat = native_transform(player + nodeOff);
    if (nat) transform_pos(nat, &v);
    return v;
}

static void read_name(uint64_t strObj, char *out, size_t cap)
{
    out[0] = 0;
    if (!strObj || !user_ptr(strObj)) return;
    int32_t len = (int32_t)R32(strObj + StringLength);
    if (len <= 0 || len > 64) return;
    uint16_t s[64];
    if (!esp_read(strObj + StringFirstChar, s, (size_t)len * 2)) return;
    size_t w = 0;
    for (int32_t i = 0; i < len && w + 1 < cap; i++)
        out[w++] = (s[i] < 0x80) ? (char)s[i] : '?';
    out[w] = 0;
}

// ---------------------------------------------------------------- il2cpp W2S

typedef V3 (*W2SFn)(uint64_t camera, V3 pos, void *methodInfo);
static W2SFn gW2S = NULL;

// ---------------------------------------------------------------- data model

#define MAXP 64
typedef struct {
    char     name[64];
    V3       head, feet;
    float    dist;
    uint8_t  dead, bot, isLocal;
} EspPlayer;

static EspPlayer gPlayers[MAXP];
static int       gPlayerCount = 0;
static int       gDictCount = 0;
static uint64_t  gCamera = 0;

static void esp_refresh(void)
{
    gPlayerCount = 0;
    gDictCount = 0;

    if (!gBase) {
        uint32_t n = _dyld_image_count();
        for (uint32_t i = 0; i < n; i++) {
            const char *nm = _dyld_get_image_name(i);
            if (nm && strstr(nm, "UnityFramework")) {
                gBase = (uint64_t)_dyld_get_image_header(i);
                gW2S = (W2SFn)(gBase + 0x8CFE9C0);   // Camera.WorldToScreenPoint
                NSLog(@"[FFESP] UnityFramework base=%#llx", gBase);
                break;
            }
        }
        if (!gBase) return;
    }
    if (!gStatics) {
        uint64_t klass = R64(gBase + GameFacadeTypeInfo);
        if (klass < 0x100000000ULL || klass > 0x7FFFFFFFFFFFULL) return;
        gStatics = R64(klass + Il2CppClassStaticFields);
        NSLog(@"[FFESP] klass=%#llx statics=%#llx", klass, gStatics);
    }
    uint64_t mg = R64(gStatics + GameFacadeCurrentMatchGame);
    if (!user_ptr(mg)) return;
    uint64_t match = R64(mg + MatchGameMatch);
    if (!user_ptr(match)) return;

    // camera
    uint64_t ccm = R64(mg + MatchGameCameraControllerManager);
    gCamera = ccm ? R64(ccm + CameraControllerManagerGameCamera) : 0;

    uint64_t lp = R64(match + MatchLocalPlayer);
    uint64_t dict = R64(match + MatchShortIdToPlayers);
    if (!user_ptr(dict)) return;

    int cnt = (int)R32(dict + DictionaryCount);
    uint64_t entries = R64(dict + DictionaryEntries);
    int alen = entries ? (int)R32(entries + ArrayLength) : 0;
    if (cnt <= 0 || cnt > 200 || !user_ptr(entries)) return;
    if (alen > 0 && cnt > alen) cnt = alen;
    gDictCount = cnt;

    V3 lpHead = user_ptr(lp) ? player_bone(lp, PlayerHeadNode) : (V3){0,0,0};

    for (int i = 0; i < cnt && gPlayerCount < MAXP; i++) {
        uint64_t ent = entries + ArrayItems + (uint64_t)i * BytePlayerEntrySize;
        if ((int32_t)R32(ent + 0) < 0) continue;
        uint64_t p = R64(ent + BytePlayerEntryValue);
        if (!user_ptr(p)) continue;

        EspPlayer *ep = &gPlayers[gPlayerCount];
        memset(ep, 0, sizeof(*ep));
        ep->dead = R8(p + PlayerIsDead);
        ep->bot  = R8(p + PlayerIsClientBot);
        ep->isLocal = (p == lp);
        read_name(R64(p + PlayerOriginalNickName), ep->name, sizeof(ep->name));
        ep->head = player_bone(p, PlayerHeadNode);
        ep->feet = player_bone(p, PlayerLeftAnkleNode);
        if (!ep->feet.x && !ep->feet.y && !ep->feet.z)
            ep->feet = player_bone(p, PlayerHipNode);

        float dx = ep->head.x - lpHead.x, dy = ep->head.y - lpHead.y,
              dz = ep->head.z - lpHead.z;
        ep->dist = sqrtf(dx*dx + dy*dy + dz*dz);
        gPlayerCount++;
    }
}

static void poll_config(void)
{
    NSString *p = [NSTemporaryDirectory() stringByAppendingString:@"kfun_esp.cfg"];
    NSString *s = [NSString stringWithContentsOfFile:p
                                          encoding:NSUTF8StringEncoding error:nil];
    if (!s) return;
    NSScanner *sc = [NSScanner scannerWithString:s];
    [sc scanUpToString:@"=" intoString:nil];
    [sc scanString:@"=" intoString:nil];
    NSInteger f = 0;
    if ([sc scanInteger:&f]) gFlags = (int)f;
}

// ---------------------------------------------------------------- overlay UI

static bool w2s(V3 w, CGPoint *out, CGSize scr)
{
    if (!gW2S || !gCamera) return false;
    // Jumping into the game's WorldToScreenPoint with a wrong RVA/camera
    // executes arbitrary code — guard it like the raw derefs.
    if (sigsetjmp(gEspJmp, 1)) { gEspArmed = 0; return false; }
    gEspArmed = 1;
    V3 r = gW2S(gCamera, w, NULL);
    gEspArmed = 0;
    if (r.z <= 0.05f) return false;                 // behind camera
    float scale = UIScreen.mainScreen.nativeScale;
    out->x = r.x / scale;
    out->y = scr.height - r.y / scale;              // Unity y-up → UIKit y-down
    return true;
}

@interface FFEspView : UIView
@end

@implementation FFEspView

- (instancetype)initWithFrame:(CGRect)frame
{
    if ((self = [super initWithFrame:frame])) {
        self.opaque = NO;
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)drawRect:(CGRect)rect
{
    CGSize scr = self.bounds.size;
    CGContextRef c = UIGraphicsGetCurrentContext();
    if (!c) return;
    CGContextClearRect(c, self.bounds);

    // player count (bit5 = master)
    if (!(gFlags & 0x20)) return;

    NSString *hdr = [NSString stringWithFormat:@"Players: %d", gDictCount];
    [hdr drawAtPoint:CGPointMake(10, 60)
      withAttributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:15],
                       NSForegroundColorAttributeName:UIColor.yellowColor}];

    CGContextSetLineWidth(c, 1.2);
    for (int i = 0; i < gPlayerCount; i++) {
        EspPlayer *p = &gPlayers[i];
        if (p->isLocal || p->dead) continue;

        CGPoint sh, sf;
        if (!w2s(p->head, &sh, scr) || !w2s(p->feet, &sf, scr)) continue;

        UIColor *col = p->bot ? UIColor.cyanColor : UIColor.redColor;
        CGContextSetStrokeColorWithColor(c, col.CGColor);

        float h = sf.y - sh.y;
        if (h < 6 || h > scr.height) continue;
        float w = h * 0.45f;
        float cx = sh.x;

        if (gFlags & 0x01)   // box
            CGContextStrokeRect(c, CGRectMake(cx - w/2, sh.y - h*0.12f, w, h*1.12f));

        if (gFlags & 0x10) { // line from top-center
            CGContextMoveToPoint(c, scr.width/2, 0);
            CGContextAddLineToPoint(c, cx, sh.y - h*0.12f);
            CGContextStrokePath(c);
        }

        NSMutableString *label = [NSMutableString string];
        if ((gFlags & 0x02) && p->name[0]) [label appendString:@(p->name)];
        if (gFlags & 0x08)
            [label appendFormat:@"%s%.0fm", label.length ? " " : "", p->dist];
        if (p->bot) [label appendString:@" [BOT]"];
        if (label.length)
            [label drawAtPoint:CGPointMake(cx - w/2, sh.y - h*0.12f - 16)
                withAttributes:@{NSFontAttributeName:[UIFont systemFontOfSize:11],
                                 NSForegroundColorAttributeName:col}];
    }
}

@end

static UIWindow *gEspWindow = nil;
static FFEspView *gEspView = nil;

static void esp_install_overlay(void)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gEspWindow) return;
        UIWindowScene *scene = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if ([s isKindOfClass:UIWindowScene.class] &&
                s.activationState == UISceneActivationStateForegroundActive) {
                scene = (UIWindowScene *)s;
                break;
            }
        }
        if (!scene) {
            // game scene not foreground yet — retry shortly
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                           dispatch_get_main_queue(), ^{ gEspWindow = nil; esp_install_overlay(); });
            return;
        }
        gEspWindow = [[UIWindow alloc] initWithWindowScene:scene];
        gEspWindow.frame = UIScreen.mainScreen.bounds;
        gEspWindow.windowLevel = UIWindowLevelAlert + 1000;
        gEspWindow.userInteractionEnabled = NO;
        gEspWindow.backgroundColor = UIColor.clearColor;
        UIViewController *vc = [UIViewController new];
        gEspView = [[FFEspView alloc] initWithFrame:gEspWindow.bounds];
        vc.view = gEspView;
        gEspWindow.rootViewController = vc;
        gEspWindow.hidden = NO;
        NSLog(@"[FFESP] overlay installed (scene=%p)", scene);
    });
}

// Tiny target object for CADisplayLink
@interface FFEspTicker : NSObject
- (void)tick:(CADisplayLink *)link;
@end

@implementation FFEspTicker
- (void)tick:(CADisplayLink *)link
{
    poll_config();
    esp_refresh();
    [gEspView setNeedsDisplay];
}
@end

static void esp_start_displaylink(void)
{
    FFEspTicker *t = [[FFEspTicker alloc] init];
    CADisplayLink *dl = [CADisplayLink displayLinkWithTarget:t
                                                    selector:@selector(tick:)];
    [dl addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

// ---------------------------------------------------------------- entry

__attribute__((constructor))
static void ffesp_init(void)
{
    esp_install_guard();   // must be first — protects every read below
    NSLog(@"[FFESP] payload loaded — waiting for UnityFramework + scene");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        // Wait until UnityFramework is in the image list and a scene exists.
        for (int i = 0; i < 300; i++) {
            esp_refresh();
            if (gBase) break;
            usleep(500 * 1000);
        }
        esp_install_overlay();
        dispatch_async(dispatch_get_main_queue(), ^{ esp_start_displaylink(); });
    });
}
