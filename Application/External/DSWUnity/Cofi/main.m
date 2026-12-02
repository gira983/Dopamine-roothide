//
//  main.m
//  Cofi
//
//  Created by seo on 3/24/26.
//

#import <UIKit/UIKit.h>
#import "AppDelegate.h"
#import <fcntl.h>
#import <unistd.h>
#import <string.h>

int main(int argc, char * argv[]) {
    NSString * appDelegateClassName;
    @autoreleasepool {
        NSString *logPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/DopamineKRW.log"];
        int fd = open(logPath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fd >= 0) {
            const char *marker = "[DopamineKRW] app launched build 2026-12-03-1000\n";
            write(fd, marker, strlen(marker));
            fsync(fd);
            close(fd);
        }
        appDelegateClassName = NSStringFromClass([AppDelegate class]);
    }
    return UIApplicationMain(argc, argv, nil, appDelegateClassName);
}
