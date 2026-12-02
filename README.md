# FBReannounce

Updated 2026-12-02. Version **0.3.0** supports the **HP Elite x2 1012 G2** on Ventura 13.7.8 and Tahoe 26.7.3. Tahoe-specific cleanup and HiDPI patches are described below. Ventura 0.2.5 behavior remains supported. Tahoe runtime is boot verified; physical rotation/HiDPI behavior on Tahoe is not claimed here.

This is a custom workaround for that machine/OS build. It requires the **patched Lilu user patcher**, not stock upstream Lilu. The SkyLight guard functionality that was previously distributed as standalone **WSNullGuard** is incorporated here; do not load that old bundle alongside FBReannounce.

## What it does

During rotation the internal display can disappear from WindowServer's display list. SkyLight code can then dereference a missing display. The plugin registers two guards: a 56-byte menu-bar null check and a 42-byte connection-cleanup guard. They handle the missing-display cases while preserving normal display behavior.

The plugin also watches the internal framebuffer's `IOFBTransform`. After a change settles for 1.6 seconds, it calls IOGraphics' connection-change function to restore display enumeration without plugging or unplugging a monitor.

`DisplayHelper/FBDisplayHelper.swift` is a companion user-session helper. It reads CoreGraphics mirror bounds and rotation and sends the active viewport to the Wacom touchscreen driver through IORegistry. The helper and kext together keep touch coordinates aligned when the internal panel mirrors a different aspect ratio. It is independent of IntelISHRotation, which continues to own sensor-driven orientation changes.

An IOResources bootstrap registers the guard before Lilu closes registration. The IOGraphics function is resolved when IOGraphics loads; there are no graphics-symbol imports at boot injection.

## Dependencies and source

- [yjmd2222/Lilu](https://github.com/yjmd2222/Lilu): required branch `x2g2-userpatch`. Working code baseline: `0ed8decd8be0c875ed4a8102647e06dd5562de60`, runtime 1.7.3. The repository's default upstream branch is not sufficient; the HP branch must be published separately.
- [MacKernelSDK](https://github.com/acidanthera/MacKernelSDK): kernel headers and libraries, excluded from this repository.
- [YogaSMC](https://github.com/yjmd2222/YogaSMC): optional companion app on `x2g2-auto-rotation`, using [IntelISH](https://github.com/yjmd2222/IntelISH) accelerometer samples. FBReannounce itself does not depend on either driver.

The Lilu fork re-enables user-space patching and supports validated shared-cache page patches. Stock Lilu's normal lookup path expects the target library on disk, while Ventura keeps SkyLight's executable in the dyld shared cache. The HP fork also restores the upstream public `KernelPatcher::LookupPatch` ABI; an earlier incompatible layout caused a kernel panic through AppleALC. Use the tested corrected revision.

## Build

Keep the patched Lilu checkout next to this repository under the name `Lilu`; the project references `../Lilu/Lilu` (the older `../LiluPatched/Lilu` path is also accepted). Place MacKernelSDK inside FBReannounce:

```text
parent/
  Lilu/
  FBReannounce/
    MacKernelSDK/
    FBReannounce.xcodeproj/
```

```sh
xcodebuild -project FBReannounce.xcodeproj -target FBReannounce \
  -configuration Release build
```

The tested compiler is Xcode 15.2. Output is `build/Release/FBReannounce.kext`. SDKs and build products are not tracked.

Build the display helper on macOS with `swiftc DisplayHelper/FBDisplayHelper.swift -o FBDisplayHelper`. Install it as a per-user LaunchAgent using `DisplayHelper/org.yjmd2222.FBDisplayHelper.plist`; update its program path to the installed executable.

## Install and verify

Back up the working EFI config and kext bundles. Copy FBReannounce.kext into OpenCore's `OC/Kexts` and enable its `Kernel → Add` entry immediately after the patched Lilu. Executable path: `Contents/MacOS/FBReannounce`; plist path: `Contents/Info.plist`. Remove the old standalone WSNullGuard entry/bundle if migrating. Install through OpenCore, then reboot; no system-directory installation is required.

Read the internal framebuffer properties:

```sh
ioreg -r -c AppleIntelFramebuffer -l -w0
```

- `FBReannounce-WindowServerGuard=registered`: Lilu accepted registration; this alone does not prove patch application.
- `FBReannounce-CleanupGuard=registered`: Lilu accepted the new cleanup guard registration; application requires the 42-byte boot-log patch message.
- `FBReannounce-Resolve=connection-change symbol resolved`: runtime graphics-function lookup succeeded.
- `FBReannounce-Status`: current transform, changes and fired counter. The fired counter should advance after rotation.

Actual guard application appears in boot kernel diagnostics as `x2g2: patched cache page ... size:56 ... SkyLight`. Capture with `sudo dmesg` on the tested machine. The existing 56-byte guard and framebuffer notification were verified on 0.2.0. Version0.2.1 additionally requires a `size:42` patch message; that application was confirmed after reboot on2026-10-09.

## Disable or roll back

Turn automatic rotation off before disabling the guard. Manual unguarded internal rotation can crash WindowServer.

- `-fbreannounceoff`: disables the combined plugin.
- `-wsngoff`: disables both SkyLight guards while retaining framebuffer reannounce.
- `-wscleanupoff`: disables only the new connection-cleanup guard.
- `-liluuseroff`: disables Lilu user patching, including the guard.

To undo installation, restore the backed-up kexts and matching OpenCore config. To return to the earlier working pair, restore FBReannounce 0.1.2 together with standalone WSNullGuard and their entries. Do not pair stock Lilu with a guard expecting the patched runtime.

## Credits and license

- [vit9696 / Acidanthera](https://github.com/acidanthera/Lilu): Lilu and MacKernelSDK.
- [joevt](https://github.com/joevt/Lilu): the shared-cache user-patcher work used by the required Lilu fork.
- [Apple's IOGraphics sources](https://github.com/apple-oss-distributions/IOGraphics): reference for framebuffer connection-change behavior.
- yjmd2222's HP port: the SkyLight guard, framebuffer helper and combined plugin.

FBReannounce source is [GPL-2.0-only](LICENSE). Dependencies retain their own licenses and attribution.

## Connection cleanup guard (0.2.1)

Adds a second Ventura 13.7.8 SkyLight guard for a null display in `connectionDeallocate`. It stores display ID zero when lookup fails, retains the normal getter for valid displays, and preserves shared-pointer release and the remaining connection cleanup. The exact 42-byte replacement is unique in the tested SkyLight and fits one validated cache page. The existing 56-byte menu-bar guard remains unchanged.

Run `python3 tests/check-cleanup-guard.py` to exercise the actual original/replacement instructions with ASan/UBSan, including null/valid display, absent control and reference-count edge cases. Boot application is verified; the formerly failing mirrored-to-extended portrait test and landscape return passed with the same WindowServer PID and no crash report. `-wscleanupoff` disables only this new guard; `-wsngoff` disables both. `FBReannounce-CleanupGuard=registered` confirms registration only; the Lilu boot log must show the 42-byte cache-page patch applied.

## Experimental rotated scaling (0.2.2)

Adds only kIOScaleCanRotate (0x20) to the internal framebuffer IOFBScalerInfo, preserving all other bytes. Boot test restored ordinary scaled portrait modes (4->128 CoreGraphics entries) but no HiDPI modes; this is a partial result, not a HiDPI fix. Reapplies after driver property replacement. FBReannounce-RotatedScaling records original/current features and write count; IOLog records changes. Boot argument -fbscaledrotateoff disables this experiment without disabling existing reannounce/SkyLight guards. No added reannounce interrupts.

Capability definition: [Apple IOGraphicsTypes.h](https://github.com/apple-oss-distributions/IOGraphics/blob/main/IOGraphicsFamily/IOKit/graphics/IOGraphicsTypes.h), IODisplayScalerInformation/kIOScaleCanRotate. Runtime verified on Ventura13.7.8: internal features0xe->0x2e, external unchanged; native-backed912x1368 HiDPI still absent.

## Experimental native HiDPI orientation check (0.2.3)

Ventura 13.7.8 CoreDisplay creates density-2 portrait entries but removes their valid flag and marks them unavailable. Its automatic native Retina predicate requires width >= 2048, height >= 1536, nonzero physical dimensions and diagonal density > 160 PPI. A native 2736x1824 panel passes in landscape; its 1824x2736 portrait dimensions fail the width threshold. The mode builder clears the valid bit on HiDPI clones when this predicate fails and the source mode lacks the high-resolution override flag. The HP boot test confirms that correcting this predicate restores public portrait HiDPI modes.

The 125-byte exact-match CoreDisplay patch at __TEXT+0x9b169 checks max(width,height) >= 2048 and min(width,height) >= 1536. It preserves the density calculation, thresholds and surrounding function. It fits one validated cache page and applies only inside WindowServer via the same patched Lilu. No mode flag restoration or unavailable-check bypass is added. Both SkyLight guards and the 0.2.2 scaler capability remain intact. `-fbhidpioff` disables only this new patch. `FBReannounce-NativeHiDPI=registered` records registration; the boot log must also show the 125-byte CoreDisplay cache patch. Boot verified on the HP: the125-byte CoreDisplay patch and both SkyLight guards applied; portrait public mode count128->196, with912x1368 logical/1824x2736 backing at60/40Hz. Current portrait mode is already912x1368/density2/60Hz. No flag restoration or forced selection is required.

With Python capstone installed, `python3 tests/native-hidpi/check.py` executes the exact original/replacement x86-64 bytes. Tests preserve landscape behavior, accept portrait at the same density, reject zero physical size, cover threshold boundaries and compare 20,000 randomized cases against the original predicate with sorted dimensions. To regenerate from an extracted Ventura 13.7.8 CoreDisplay image: `python3 tests/native-hidpi/generate.py /path/to/CoreDisplay`; the generator resolves local branches and redirects the two RIP-relative operands to the original 25.4/160 constants. Tests require an x86-64 host.

## Conditional reannounce experiment (0.2.4)

The former policy always simulated a connection change 1.6 seconds after each full IOFBTransform change. This can reconfigure the display after rotation already succeeded. The app test recorded initial correct portrait HiDPI, later 1× resets and mode repairs; the delayed notification is a suspected cause of the extra blanking, not yet proven by a controlled test.

The0.2.4 policy retains the settle delay, then skips the notification when the internal framebuffer has an IODisplayConnect child, nonzero IOFBCurrentPixelClock/IOFBCurrentPixelCount and CurrentPowerState >= 2. These are enumeration/timing/power proxies, not proof of a visible picture. Missing or inactive signals keep the previous notification fallback. `-fbreannouncealways` restores unconditional notification without disabling guards or HiDPI/scaler patches.

`FBReannounce-ReannouncePolicy` identifies the policy. `FBReannounce-Status` adds skipped count and the panel signals from the latest decision. `FBReannounce-ReannounceEvents` retains the latest64 status events as copy-on-write strings; IOLog records the same events. Existing `pending=1` formatting remains compatible with ISHRotation’s HiDPI preservation. External framebuffers are untouched. The app and its preservation policy are unchanged for this test.

Run `clang++ -std=c++14 -Wall -Wextra -Werror -fsanitize=address,undefined tests/reannounce-policy-tests.cpp -o /tmp/reannounce-policy-test && /tmp/reannounce-policy-test` for the active/missing/forced decision cases. Policy tests and existing exact-instruction guards/HiDPI tests pass; Release build and deployment checks pass. Hardware must verify visible image, scaling and fewer blanks with/without the external display before adopting this policy. Restore the saved0.2.3 EFI bundle/config and reboot for complete rollback.

### Power-state correction (0.2.5)

The0.2.4 hardware test recorded6 changes,6 fired reconnects and0 skipped. Display child and clock/count were valid, but power always read0. `IOPowerManagement` stores an IOServicePM object which serializes as a dictionary; casting the kernel property to OSDictionary failed.0.2.5 reads the provider’s completed state using `IOService::getPowerState()` instead, as documented by MacKernelSDK/IOKit/IOService.h and [Apple’s XNU implementation](https://github.com/apple-oss-distributions/xnu/blob/main/iokit/Kernel/IOServicePM.cpp). Thus0.2.4 did not establish whether actually skipping reconnects helps blanking. First portrait still required two app HiDPI repairs; subsequent transitions stayed HiDPI.0.2.5 keeps the same policy and diagnostics. It booted with all guards/HiDPI patches active; the first portrait still starts with small text in the user’s retest. Controlled software rotation and decision-log analysis are the next steps; no further physical test is needed merely to collect logging.

## Tahoe 26.7.3 support (0.3.0)

Tahoe patterns are isolated in `FBReannounce/TahoePatches.hpp` and were derived from macOS 26.7.3 (25G342) images. Tahoe already null-checks the menu-bar display lookup, so FBReannounce skips that Ventura guard. It registers a Tahoe-specific `connectionDeallocate` cleanup guard and a CoreDisplay portrait HiDPI eligibility patch that sorts pixel dimensions before applying the existing thresholds. Patterns are build-specific; do not assume they match later Tahoe releases.

Boot verified on Tahoe 26.7.3: FBReannounce loads, its cleanup and NativeHiDPI patches register, the IOGraphics connection-change symbol resolves, and rotated scaling is advertised. The deployed kext's `CFBundleVersion` remains 0.2.5 although its Lilu module version is 0.3.0.
