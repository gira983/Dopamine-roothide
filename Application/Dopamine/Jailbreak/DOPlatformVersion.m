#import <Foundation/Foundation.h>

// Xcode statically links compiler-rt's builtin for @available checks. The
// Linux iOS toolchain has no iOS compiler-rt, so the symbol stayed undefined
// and dyld aborted at launch. Mirror the builtin's check at runtime.
int __isPlatformVersionAtLeast(int platform, int major, int minor, int patch)
{
    (void)platform;
    NSOperatingSystemVersion version = [[NSProcessInfo processInfo] operatingSystemVersion];
    if (version.majorVersion != major) return version.majorVersion > major;
    if (version.minorVersion != minor) return version.minorVersion > minor;
    return version.patchVersion >= patch;
}
