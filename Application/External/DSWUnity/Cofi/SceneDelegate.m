//
//  SceneDelegate.m
//  RenewFF
//

#import "SceneDelegate.h"
#import "SettingsViewController.h"
#import "ESPInstallerViewController.h"
#import "LogViewController.h"
#import "UITheme.h"

@implementation SceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    UIApplyTheme();
    if (![scene isKindOfClass:[UIWindowScene class]]) return;
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];

    ESPInstallerViewController *game = [[ESPInstallerViewController alloc] init];
    UINavigationController *gameNav = [[UINavigationController alloc] initWithRootViewController:game];
    gameNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Game"
                                                       image:[UIImage systemImageNamed:@"gamecontroller"]
                                                         tag:0];

    SettingsViewController *settings = [[SettingsViewController alloc]
        initWithUnderlyingSection:NSIntegerMax bundleTitle:@"Settings"];
    UINavigationController *settingsNav = [[UINavigationController alloc] initWithRootViewController:settings];
    settingsNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Settings"
                                                          image:[UIImage systemImageNamed:@"gearshape"]
                                                            tag:1];

    LogViewController *logs = [[LogViewController alloc] init];
    UINavigationController *logsNav = [[UINavigationController alloc] initWithRootViewController:logs];
    logsNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Logs"
                                                      image:[UIImage systemImageNamed:@"doc.text.magnifyingglass"]
                                                        tag:2];

    UITabBarController *tab = [[UITabBarController alloc] init];
    tab.viewControllers = @[gameNav, settingsNav, logsNav];
    window.rootViewController = tab;
    [window makeKeyAndVisible];
    self.window = window;
}

- (void)sceneDidDisconnect:(UIScene *)scene {
}

- (void)sceneDidBecomeActive:(UIScene *)scene {
    UIApplyTheme();
    settings_application_did_become_active();
}

- (void)sceneWillResignActive:(UIScene *)scene {
}

- (void)sceneWillEnterForeground:(UIScene *)scene {
    settings_application_will_enter_foreground();
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
    // Backgrounding is not a stop request. Keep ESP alive while minimized;
    // cleanup is reserved for an explicit Stop/Clean Up or termination.
    settings_application_did_enter_background();
}

@end
