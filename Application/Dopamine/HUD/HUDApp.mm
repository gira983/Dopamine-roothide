#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <notify.h>
#import <mach-o/dyld.h>
#import <unistd.h>
#import <signal.h>
#import <string.h>
#import <stdlib.h>
#import "HUDHelper.h"
#import "HUDLog.h"
#import "HUDMainApplication.h"
#import "HUDMainApplicationDelegate.h"
#import "UIApplication+Private.h"
#import <objc/runtime.h>
extern "C" void UIApplicationInstantiateSingleton(Class cls);

extern "C" int DOHUDMain(int argc, char *argv[])
{
    @autoreleasepool {
        NSString *pidPath = [NSTemporaryDirectory() stringByAppendingString:@"ffkrw-hud.pid"];
        if (argc >= 2 && !strcmp(argv[1], "-hud")) {
            pid_t pid = getpid();
            [[NSString stringWithFormat:@"%d", pid] writeToFile:pidPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
            [UIScreen initialize];
            CFRunLoopGetCurrent();
            UIApplicationInstantiateSingleton(objc_getClass("HUDMainApplication"));
            static id<UIApplicationDelegate> appDelegate = [[objc_getClass("HUDMainApplicationDelegate") alloc] init];
            [UIApplication.sharedApplication setDelegate:appDelegate];
            [NSRunLoop currentRunLoop];
            [UIApplication.sharedApplication __completeAndRunAsPlugin];
            static int token;
            notify_register_dispatch("SBSpringBoardDidLaunchNotification", &token, dispatch_get_main_queue(), ^(int t) {
                notify_cancel(t);
                notify_post(NOTIFY_DISMISSAL_HUD);
                SetHUDEnabled(YES);
                kill(pid, SIGKILL);
            });
            CFRunLoopRun();
            return EXIT_SUCCESS;
        }
        if (argc >= 2 && !strcmp(argv[1], "-exit")) {
            NSString *s = [NSString stringWithContentsOfFile:pidPath encoding:NSUTF8StringEncoding error:nil];
            if (s) {
                kill((pid_t)[s intValue], SIGKILL);
                unlink(pidPath.UTF8String);
            }
            return EXIT_SUCCESS;
        }
        if (argc >= 2 && !strcmp(argv[1], "-check")) {
            NSString *s = [NSString stringWithContentsOfFile:pidPath encoding:NSUTF8StringEncoding error:nil];
            if (s) {
                int k = kill((pid_t)[s intValue], 0);
                return (k == 0 ? EXIT_FAILURE : EXIT_SUCCESS);
            }
            return EXIT_SUCCESS;
        }
    }
    return EXIT_SUCCESS;
}
