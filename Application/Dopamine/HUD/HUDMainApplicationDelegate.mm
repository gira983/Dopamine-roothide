#import <objc/runtime.h>
#import "HUDMainApplicationDelegate.h"
#import "HUDMainWindow.h"
#import "HUDLog.h"
#import "SBSAccessibilityWindowHostingController.h"
#import "UIWindow+Private.h"
#import "DOESPOverlayView.h"
#import "DOFFGameEngine.h"
#import "DOFreeFireBridge.h"
#import "DOJailbreaker.h"

@implementation HUDMainApplicationDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary<UIApplicationLaunchOptionsKey,id> *)launchOptions
{
    log_debug(OS_LOG_DEFAULT, "HUD didFinishLaunching");

    DOESPOverlayView *overlay = [DOESPOverlayView overlayView];
    UIViewController *root = [UIViewController new];
    root.view = overlay;

    self.window = [[HUDMainWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    [self.window setRootViewController:root];
    [self.window setWindowLevel:10000010.0];
    [self.window setHidden:NO];
    [self.window makeKeyAndVisible];

    SBSAccessibilityWindowHostingController *host = [[objc_getClass("SBSAccessibilityWindowHostingController") alloc] init];
    unsigned int contextId = [self.window _contextId];
    double level = [self.window windowLevel];
    NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:"v@:Id"];
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
    [inv setTarget:host];
    [inv setSelector:NSSelectorFromString(@"registerWindowWithContextID:atLevel:")];
    [inv setArgument:&contextId atIndex:2];
    [inv setArgument:&level atIndex:3];
    [inv invoke];
    log_debug(OS_LOG_DEFAULT, "HUD registered context=%u level=%.0f", contextId, level);

    [overlay show];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        DOJailbreaker *krw = [DOJailbreaker sharedInstance];
        if (!krw.kernelRWReady) {
            NSError *err = nil;
            BOOL didRemove = NO, showLogs = NO;
            [krw runWithError:&err didRemoveJailbreak:&didRemove showLogs:&showLogs];
            log_debug(OS_LOG_DEFAULT, "HUD krw run err=%@", err);
        }
        [[DOFreeFireBridge sharedInstance] attachWithError:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            [[DOFFGameEngine sharedInstance] start];
        });
    });

    return YES;
}

@end
