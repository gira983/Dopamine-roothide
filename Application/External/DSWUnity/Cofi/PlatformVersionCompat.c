#include <stdint.h>
#import <Foundation/Foundation.h>

// The iOS SDK's compiler-rt helper is missing from the 16.5 SDK / older dyld.
// Provide it so dylibs built with @available resolve in the flat namespace.
int ___isPlatformVersionAtLeast(uint32_t platform, uint32_t major, uint32_t minor, uint32_t patch) {
    if (platform != 2) return 1; // PLATFORM_IOS only; be permissive elsewhere
    NSOperatingSystemVersion v = { (NSInteger)major, (NSInteger)minor, (NSInteger)patch };
    return [[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:v] ? 1 : 0;
}
