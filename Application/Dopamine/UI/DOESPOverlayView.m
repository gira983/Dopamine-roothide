//
//  DOESPOverlayView.m
//  Dopamine
//
//  Passthrough window that draws the ESP boxes / bones / health / names over
//  the game, driven by DOFFGameEngine snapshots at display rate.
//

#import "DOESPOverlayView.h"
#import <objc/runtime.h>
#import <math.h>
#import "DOFFGameEngine.h"
#import "DOFreeFireBridge.h"

@interface DOESPOverlayView ()
@property (nonatomic, strong) CADisplayLink *link;
@end

static inline UIColor *ffEnemyColor(void) { return [UIColor colorWithRed:1.0 green:0.25 blue:0.25 alpha:0.9]; }
static inline UIColor *ffMateColor(void) { return [UIColor colorWithRed:0.35 green:0.8 blue:0.4 alpha:0.9]; }

// Keep the overlay's backing view at the full scene size through rotations.
// The window itself follows the scene; the root view needs the new bounds so
// drawFrame's self.bounds.size matches the game's screen after a turn.
@interface DOESPOverlayRootController : UIViewController
@end

@implementation DOESPOverlayRootController
- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    if (self.view.superview) self.view.frame = self.view.superview.bounds;
}
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator
{
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    self.view.frame = CGRectMake(0, 0, size.width, size.height);
}
@end

@implementation DOESPOverlayView

+ (instancetype)sharedOverlay
{
    static DOESPOverlayView *inst = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIWindowScene *scene = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if (s.activationState == UISceneActivationStateForegroundActive &&
                [s isKindOfClass:UIWindowScene.class]) {
                scene = (UIWindowScene *)s;
                break;
            }
        }
        if (!scene) scene = (UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject;
        if (!scene) return;

        UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
        window.frame = scene.coordinateSpace.bounds;
        window.windowLevel = UIWindowLevelAlert + 100;
        window.hidden = NO;
        window.userInteractionEnabled = NO;
        window.backgroundColor = [UIColor clearColor];

        DOESPOverlayView *view = [[self alloc] initWithFrame:window.bounds];
        view.backgroundColor = [UIColor clearColor];
        DOESPOverlayRootController *root = [DOESPOverlayRootController new];
        root.view = view;
        window.rootViewController = root;

        inst = view;
        objc_setAssociatedObject(view, "window", window, OBJC_ASSOCIATION_RETAIN);
    });
    return inst;
}

+ (instancetype)overlayView
{
    static DOESPOverlayView *view = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        view = [[self alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
        view.backgroundColor = [UIColor clearColor];
    });
    return view;
}

- (void)show
{
    self.hidden = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.link) {
            self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(redraw)];
            self.link.preferredFrameRateRange = (CAFrameRateRange){ .minimum = 20, .maximum = 60, .preferred = 60 };
            [self.link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        }
    });
}

- (void)hide
{
    self.hidden = YES;
    [self.link invalidate];
    self.link = nil;
    [self clearShapes];
}

- (void)dealloc
{
    [self.link invalidate];
}

- (void)clearShapes
{
    // removeFromSuperlayer mutates layer.sublayers; enumerate a snapshot or
    // UIKit throws "collection was mutated while being enumerated".
    NSArray<CALayer *> *sublayers = [self.layer.sublayers copy];
    for (CALayer *sub in sublayers) {
        if (sub.name && [sub.name hasPrefix:@"ffesp"]) [sub removeFromSuperlayer];
    }
}

- (void)redraw
{
    @autoreleasepool {
        [self drawFrame];
    }
}

- (void)drawFrame
{
    [self clearShapes];
    DOFreeFireBridge *bridge = [DOFreeFireBridge sharedInstance];
    DOFFGameEngine *engine = [DOFFGameEngine sharedInstance];
    if (!bridge.espEnabled || !bridge.isAttached) return;
    if (!engine.inMatch) return;

    CGSize size = self.bounds.size;
    [self drawFovCircle:bridge size:size];

    for (DOFFPlayerInfo *p in engine.players) {
        if (p.isTeammate && !bridge.espShowHealth) continue;
        if (!p.hasHead && !p.hasHip) continue;
        // A bad view matrix or bone can leave NaN/Inf in the snapshot even
        // when onScreen is false. Core Graphics crashes on those frames.
        if (!isfinite(p.screenHeadX) || !isfinite(p.screenHeadY) ||
            !isfinite(p.screenBodyX) || !isfinite(p.screenBodyY)) continue;
        UIColor *color = p.isTeammate ? ffMateColor() : ffEnemyColor();
        if (p.isTeammate) continue; // draw enemies only, keep the screen clean

        if (bridge.espShowBoxes) [self drawBoxForPlayer:p color:color size:size];
        if (bridge.espShowHealth) [self drawHealthForPlayer:p color:color];
        if (bridge.espShowNames && p.name && p.onScreen) [self drawText:p.name atX:p.screenHeadY > 0 ? p.screenHeadX : p.screenBodyX y:MIN(p.screenHeadY, p.screenBodyY) - 14 color:color];
        if (bridge.espShowDistance && p.onScreen) {
            NSString *dist = [NSString stringWithFormat:@"%.0fm", p.worldDist];
            [self drawText:dist atX:p.screenBodyX y:MAX(p.screenHeadY, p.screenBodyY) + 4 color:color];
        }
        if (bridge.espShowLines && p.onScreen) {
            [self addLineFrom:CGPointMake(size.width / 2, size.height) to:CGPointMake(p.screenBodyX, p.screenBodyY) color:color];
        }
        if (bridge.espShowBones && p.onScreen && p.hasHead && p.hasHip) {
            [self addLineFrom:CGPointMake(p.screenHeadX, p.screenHeadY) to:CGPointMake(p.screenBodyX, p.screenBodyY) color:color];
        }
    }

    if (bridge.espShowPlayerCount) {
        int alive = 0;
        for (DOFFPlayerInfo *p in engine.players) alive += (!p.isTeammate && !p.isDead) ? 1 : 0;
        NSString *count = [NSString stringWithFormat:@"Players: %d", alive];
        [self drawText:count atX:size.width / 2 y:40 color:[UIColor whiteColor]];
    }

    if (bridge.aimShowFov || bridge.aimEnabled) {
        DOFFPlayerInfo *t = engine.aimTarget;
        if (t && bridge.aimLine && isfinite(t.screenHeadX) && isfinite(t.screenHeadY)) {
            [self addLineFrom:CGPointMake(size.width / 2, size.height / 2) to:CGPointMake(t.screenHeadX, t.screenHeadY) color:[UIColor yellowColor]];
        }
    }
}

- (void)drawFovCircle:(DOFreeFireBridge *)bridge size:(CGSize)size
{
    if (!bridge.aimShowFov) return;
    CAShapeLayer *circle = [CAShapeLayer layer];
    circle.name = @"ffespfov";
    circle.frame = self.bounds;
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddEllipseInRect(path, NULL, CGRectMake(size.width / 2 - bridge.aimFov, size.height / 2 - bridge.aimFov, bridge.aimFov * 2, bridge.aimFov * 2));
    circle.path = path;
    CGPathRelease(path);
    circle.strokeColor = [UIColor whiteColor].CGColor;
    circle.fillColor = [UIColor clearColor].CGColor;
    circle.lineWidth = 1.5;
    [self.layer addSublayer:circle];
}

- (void)drawBoxForPlayer:(DOFFPlayerInfo *)p color:(UIColor *)color size:(CGSize)size
{
    if (!p.onScreen) return;
    float headY = MIN(p.screenHeadY, p.screenBodyY);
    float bodyY = MAX(p.screenHeadY, p.screenBodyY);
    float boxH = MAX(bodyY - headY, 12.0f);
    float boxW = boxH * 0.45f;
    float x = p.screenBodyX - boxW / 2;
    float y = headY - boxH * 0.12f;

    UIBezierPath *path = [UIBezierPath bezierPathWithRect:CGRectMake(x, y, boxW, boxH + boxH * 0.12f)];
    CAShapeLayer *box = [CAShapeLayer layer];
    box.name = @"ffespbox";
    box.path = path.CGPath;
    box.strokeColor = color.CGColor;
    box.fillColor = [UIColor clearColor].CGColor;
    box.lineWidth = 1.5;
    [self.layer addSublayer:box];
}

- (void)drawHealthForPlayer:(DOFFPlayerInfo *)p color:(UIColor *)color
{
    if (p.maxHp <= 0 || !p.onScreen) return;
    float headY = MIN(p.screenHeadY, p.screenBodyY);
    float bodyY = MAX(p.screenHeadY, p.screenBodyY);
    float boxH = MAX(bodyY - headY, 12.0f);
    float barX = p.screenBodyX + boxH * 0.225f + 4;
    float barH = boxH + boxH * 0.12f;

    CAShapeLayer *bg = [CAShapeLayer layer];
    bg.name = @"ffesphp";
    bg.frame = CGRectMake(barX, headY - boxH * 0.12f, 3, barH);
    bg.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6].CGColor;
    [self.layer addSublayer:bg];

    float frac = (float)p.hp / (float)p.maxHp;
    if (frac < 0) frac = 0;
    if (frac > 1) frac = 1;
    UIColor *hpColor = frac > 0.5f ? [UIColor greenColor] : (frac > 0.25f ? [UIColor orangeColor] : [UIColor redColor]);
    CAShapeLayer *fill = [CAShapeLayer layer];
    fill.name = @"ffesphpf";
    fill.frame = CGRectMake(barX, headY - boxH * 0.12f + barH * (1 - frac), 3, barH * frac);
    fill.backgroundColor = hpColor.CGColor;
    [self.layer addSublayer:fill];
}

- (void)drawText:(NSString *)text atX:(float)x y:(float)y color:(UIColor *)color
{
    if (!text.length) return;
    CATextLayer *label = [CATextLayer layer];
    label.name = @"ffesptext";
    label.string = text;
    label.fontSize = 10;
    label.foregroundColor = color.CGColor;
    label.contentsScale = UIScreen.mainScreen.scale;
    label.frame = CGRectMake(x - 30, y - 2, 60, 14);
    label.alignmentMode = @"center";
    [self.layer addSublayer:label];
}

- (void)addLineFrom:(CGPoint)from to:(CGPoint)to color:(UIColor *)color
{
    CAShapeLayer *line = [CAShapeLayer layer];
    line.name = @"ffespline";
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:from];
    [path addLineToPoint:to];
    line.path = path.CGPath;
    line.strokeColor = color.CGColor;
    line.lineWidth = 1;
    [self.layer addSublayer:line];
}

@end
