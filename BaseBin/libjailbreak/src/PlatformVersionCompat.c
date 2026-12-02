#include <stdint.h>
#include <stdio.h>
#include <sys/sysctl.h>

// The iOS SDK's compiler-rt helper is missing from the 16.5 SDK / older dyld.
// Provide it so dylibs built with @available resolve in the flat namespace.
int ___isPlatformVersionAtLeast(uint32_t platform, uint32_t major, uint32_t minor, uint32_t patch) {
    if (platform != 2) return 1; // PLATFORM_IOS only; be permissive elsewhere
    char buf[64] = {0};
    size_t len = sizeof(buf);
    if (sysctlbyname("kern.osproductversion", buf, &len, NULL, 0) != 0) return 1;
    uint32_t cmaj = 0, cmin = 0, cpat = 0;
    sscanf(buf, "%u.%u.%u", &cmaj, &cmin, &cpat);
    if (cmaj != major) return cmaj > major;
    if (cmin != minor) return cmin > minor;
    return cpat >= patch;
}
