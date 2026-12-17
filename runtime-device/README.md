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
