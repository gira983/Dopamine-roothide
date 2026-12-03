# Dopamine-roothide / FFKRW (DSWUnity Cofi)

- Active branch: `dswunity-15-26`. CI: `.github/workflows/build-dswunity.yml` → artifact `Cofi-linux` (`Cofi-linux.ipa`).
- Full green build: run `46762037854` (commit `5b8b1c1`), all steps through Upload IPA.
- IPA payload: `Payload/Cofi.app/{Cofi, libxpf.dylib, Info.plist}`; bundle id `Ds.Dswunity.Esp`, MinimumOSVersion 13.0.
- Cofi Theos build requirements (Linux toolchain):
  - `APPLICATION_NAME = Cofi` is mandatory; without it `master/application.mk` expands an empty target and make is a no-op.
  - `ARCHS = arm64` only: the Linux clang emits arm64 for arm64e, so llvm-lipo rejects the universal binary.
  - Explicit `$(wildcard ...)` for `Cofi_FILES`; `find`-based expansion evaluated empty.
  - Includes: `BaseBin/.include/libjailbreak` (CPUFAMILY in `machine_info.h`), `BaseBin/_external/include` (xpc).
  - `Cofi/sys/fileport.h` copied from `Application/Dopamine/LaraPersistence/fileport.h` for `#import <sys/fileport.h>`.
  - Entitlements path is `$(THEOS_PROJECT_DIR)/../../../Dopamine/Dopamine.entitlements` (3 levels up).
  - `Info.plist` is not emitted by Theos `all`; CI copies `Cofi/Info.plist` into Payload explicitly.
  - Warning relaxations in `Cofi_CFLAGS`: nullability-completeness, deprecated-declarations, literal-conversion, objc-designated-initializers, incomplete-implementation, implicit-const-int-float-conversion, unused-function/variable/but-set-variable, nontrivial-memaccess, incompatible-pointer-types-discards-qualifiers, nonnull.
- extmod zeroing in `DarkSwordMemoryProvider.m` is version-independent: `TASK_EXTMOD_INFO` (19) own stats → perturb via `task_for_pid`/`posix_spawn` → scan own task 0x1000 for the 48-byte block → zero target task; 0x438 only a 20G75 fallback.
- `proc → proc_ro → task → vm_map` + extmod zeroing order preserved.

## Launch crash fix (2026-12-02)
- Crash `SIGABRT` in `-[UIStoryboard initWithBundle:storyboardFileName:...]` was caused by `Info.plist` pointing at `Main`/`LaunchScreen` storyboards that were never bundled (Theos `all` copies no resources).
- `SceneDelegate` now creates `UIWindow` programmatically with `SettingsViewController` (`initWithUnderlyingSection:NSIntegerMax bundleTitle:`) inside `UINavigationController`; `AppDelegate` sets `config.delegateClass = [SceneDelegate class]`.
- `Info.plist` has no `UISceneStoryboardFile`/`UIMainStoryboardFile`/`UILaunchStoryboardName`; uses `CFBundleIconFiles` with loose PNGs.
- CI copies `Assets.xcassets/AppIcon.appiconset/icon-ios-*.png` to `AppIcon*.png`; IPA grew from 450 KB to ~2.2 MB.
- Green run: `46822783584` (commit `b288797`).

## License server removed (2026-12-02)
- Deleted `DuyServer.mm/.h`, `HeaderAPI.h`, `api/khanhduy.mm`; the app no longer calls khanhduyz.fun or shows a key gate.
- `ESPInstallerViewController` starts the activation chain directly (no `LicenseCore`/`LicenseActivateESPCheck`/`kdy_offsets_check_*`).
- `Core/GameOffsets.h` now holds the real 1.132.1 values copied from `Application/Dopamine/ExternalZ/Core/GameOffsets.h`; `OffsetRegistry.mm` has a constructor that marks offsets ready locally.
- Green run: `46824180087` (commit `f3d90e7`); IPA 2.1 MB, no `khanhduyz`/`DuyServer`/`connect.php` strings.
- `.theos/` under Cofi is now gitignored.

## UI tabs + logging (2026-12-02)
- Root is a `UITabBarController`: Game (`ESPInstallerViewController`), Settings (`SettingsViewController` root mode), Logs (`LogViewController`). SettingsViewController expects `tabBarController.viewControllers.firstObject` to be the Game nav.
- Without the Game tab the Activate ESP button was unreachable; the hamburger then reported "SpringBoard channel is not open. Activate ESP first."
- Verbose logs: `log_user` step logs in ESPInstaller, `printf` diagnostics in DarkSwordMemoryProvider extmod discovery and OffsetRegistry local init; Logs tab shows the ring buffer.
- CI `Package IPA` now validates required entries, Info.plist keys, and absence of storyboard refs.
- Green run: `46826303348` (commit `f5aafae`), IPA 2.1 MB.

## extmod provenance
- `Application/Dopamine/ExternalZ`, `BaseBin`, `XPF` contain no extmod zeroing.
- Only `Cofi/DarkSwordMemoryProvider.m` (this app) and `Application/Dopamine/Jailbreak/DOJailbreaker.m` (Dopamine app) implement it; both perturb own TASK_EXTMOD_INFO stats, locate the block, zero it. DOJailbreaker gets offset/limit from Dopamine's libjailbreak helper; Cofi scans 0x1000 because XPF exposes no jb.extmodOffset. `0x438` is only a 20G75 fallback.

## Activate ESP "crash" root cause (2026-12-02)
- `kexploit/offsets.m:offsets_init` called `exit(EXIT_FAILURE)` when iOS < 17.0; the user is on 16.6 (20G75), so the app vanished instantly with no logs.
- `kexploit_opa334.m` also had `FAILURE(c) -> exit(c)`; replaced with logged `longjmp` back to the entry, which now returns an error and keeps Cofi alive.
- `offsets_init` now sets `offsets_supported()`; `kexploit_opa334` returns -1 with a log. Game card uses `sysctl(KERN_PROC_ALL)` to show FreeFire as Running before kernel r/w.
- Green run: `46829064491` (commit `aadd915`), IPA 2.1 MB.
- IMPORTANT: Cofi kexploit (Z-ffc / External-FF) supports iOS 17.0-26.0.x only. iOS 16.6 needs the Dopamine 15-16 libjailbreak/kfd path from `Application/Dopamine` (DOJailbreaker), not an extmod tweak.

## Donor comparison (2026-12-02)
- `kvyy01391-sudo/new-darksword-` is `darksword-kexploit-fun` for iOS 26.0.1 A15, SwiftUI, DarkSword; not 16.6.
- `Tranduc1124/Minhduchehe` has `esp/esp/esp.mm` with full `AimSilent` (magic bullet) and `app/sources/ESPAimViewController.mm`/`ModMenuViewController.mm` toggles; Cofi uses a different "VIP" `Core/AimAssistEngine` from Z-ffc and has no AimSilent.
- Cofi UI/aim engine = Z-ffc VIP build; donor2 esp = Minhduchehe full ESP; merging AimSilent means porting donor2 esp/Aim settings, not just a toggle.
- Cofi kexploit remains 17-26; iOS 16.6 needs Dopamine 15-16 libjailbreak/kfd path from Application/Dopamine.

## Dopamine 16.6 exploit chain (user-confirmed)
- Dopamine app on iPhone13,2 / iOS 16.6 works with DarkSword kernel exploit + Titan PPL bypass (and ClearSword variants), orchestrated by `Application/Dopamine/Jailbreak/DOJailbreaker.m` + `DOExploitManager`.
- `Application/Dopamine/Exploits/DarkSword/DarkSword.m` is the kernel exploit; `Titan` is the PPL bypass; `Cofi/DarkSwordMemoryProvider.m` is only the game memory provider, not the exploit.
- Cofi's `kexploit_opa334` is the 17-26 External-FF exploit. For 16.6 the plan is to build Dopamine's Jailbreak/Exploits + 15-16 libjailbreak into Cofi and route ensureKernelExploit/kread/kwrite to DOJailbreaker for iOS <17.
