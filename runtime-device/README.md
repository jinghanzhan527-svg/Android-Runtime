# First physical iPad App milestone · v0.0.47

Do not wait for an Android graphical guest to install the development App.
Three distinct milestones:

1. Device-shell compile: compile the existing full SwiftUI App for arm64
   using the iPhoneOS SDK; native QEMU stays deliberately unlinked.
2. Install/open that shell on the owner's authorized iPad using legitimate
   development signing/provisioning. Test management/import/storage UI
   and explicitly synthetic display diagnostics.
3. Build and link a real arm64 iPadOS QEMU TCI framework and verify guest
   lifecycle on device, then Android boot/display. The v0.0.35 x86_64
   simulator framework cannot be reused for this third milestone.

The new manual workflow has a cheap default portable mode and explicit
device-shell Mac opt-in. It builds Debug for generic iOS device (arm64),
checks Mach-O platform, dependencies, device family and version, and
exports an UNSIGNED .app ZIP for inspection. It does not make an
installable IPA, sign, provision, upload to TestFlight or install anything.
No workflow was dispatched; GitHub Actions quota must be checked first.

With access to an authorized Mac/Xcode environment, open the original
runtime-app/AndroidRuntime.xcodeproj in the repository with sibling
packages present. Select the AndroidRuntime scheme and the connected iPad.
Use a legitimate permitted development team and automatic signing in Xcode;
choose an available bundle identifier if necessary. Run from Xcode. Do not
share account passwords, certificates, signing keys or provisioning secrets
in a repository. If a device/account policy disallows development signing,
obtain permission before proceeding. The unsigned CI ZIP cannot simply be
opened on iPadOS to install it. Consult Apple's official device workflow:
https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices
https://developer.apple.com/documentation/xcode/distributing-apps-to-your-development-devices

Local checks here: synthetic Mach-O platform/architecture/dependency gate,
portable display C tests and sanitizers. No Swift compiler or device build
has been run, no signing credentials available, and no physical iPad tool
connection. No schedule or App installation success can yet be promised.


## v0.0.48 — link the full physical-device App

v0.0.32 proved an arm64 iPhoneOS framework and a minimal SwiftUI probe could
link at build time. It did not install or launch on a device. The exact v35
backup contains the successful *device* dependency SDK, patches, and source
provenance (plus a separate Intel simulator framework). This workflow restores
only the device inputs. All 251 selected files must match their pinned hashes;
no fallback to an incompatible simulator library or implicit dependency rebuild.

Manual workflow: `runtime-device-linked-v48.yml`. Default mode is portable.
Select `linked-device` only when macOS quota is available. It first performs
Linux preflight, then rebuilds QEMU 10.2.0 TCI for arm64-apple-ios17.0 and compiles
the real lifecycle adapter using QEMU-generated headers/compiler options, not
the simulator-only ABI shim. It builds the full Debug App with build
version 48 and embeds the matching framework. The default Xcode project remains
unlinked and the prior v47 shell workflow remains available.

If the original v35 Actions artifact expires, provide the tag of an existing
private release containing the exact `android-runtime-v0.0.35-successful-build.zip`.
No release is created automatically; the local backup can instead be used in
an authorized Mac development environment:

```sh
python3 runtime-device/restore_device_sdk.py /path/to/android-runtime-v0.0.35-successful-build.zip work/device-input
bash runtime-device/build_device_framework.sh
```

The workflow preserves the framework/adapter link kit even if the subsequent
SwiftUI App build fails. Output labeled UNSIGNED-NOT-INSTALLABLE is not an IPA
and does not install directly. A successful build is not evidence of runtime
behavior. Installation requires appropriate Apple development signing and
provisioning for the authorized device, including the embedded framework.
No elevated JIT entitlement, simulator boot or signing secret is requested.

QEMU and dependency source/license provenance remains in the exact v35 archive
and pinned QEMU revision. This is a private engineering build, not a
redistributable release; review applicable source/license obligations before
distribution. Real device boot, CPU performance, guest display, input, Android
compatibility and lifecycle behavior remain unverified.

Portable v48 tests passed locally, including the consolidated C regression
suite, exact backup restoration, wrong-platform checks against the actual v35
simulator dylib, and synthetic link/load-path validation. macOS compilation
and device installation have not yet been performed.
