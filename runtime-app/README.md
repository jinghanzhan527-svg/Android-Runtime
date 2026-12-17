# Android Runtime App · v0.0.47

First integrated SwiftUI iPad app shell in the repository, connecting the
actual v0.0.39 storage, v0.0.40 profile/planner, v0.0.41 lifecycle and
v0.0.42 diagnostics packages.

## App functionality (source; Xcode validation still pending)

- v0.0.44 adds the Android Images library in the sidebar: import, catalog,
  digest verification and removal of private copies. It remains separate
  from persistent test VM profiles.
- v0.0.45 adds the Android development VM sheet. It re-verifies and stages
  selected boot/init_boot/system/optional vendor images, locks the chosen
  writable data disk, then routes the prepared arguments into the same native
  lifecycle. Default build remains unlinked; actual Android boot is untested.
  See runtime-android-images/VIRT-BOOT.md for the custom virt build contract.

- Private, persistent profile and QCOW2 disk catalog.
- Create/edit test VM configuration, select ARM64 ELF or ARM64 Linux Image
  plus gzip initramfs through the system picker, optionally attach a
  sparse 1–32 GiB QCOW2 disk.
- Basic streaming boot-asset header/size checks, UUID filenames, exclusive
  staging and rollback if profile creation fails. This is not full image
  verification or Android system-image management.
- Initialize, resume, pause, graceful shutdown, separately confirmed force
  stop. One process-wide launch gate; the original QEMU probe and adapter
  must not both be initialized. No fake success state.
- Live serial console, observed boot markers, lifecycle and I/O errors.
  Updates use the v0.0.42 bounded reader; no hard limit on on-disk serial
  log growth yet.
- Default unloaded native bridge returns NULL, so configuration and
  storage remain available but the VM start button is disabled. The default
  project does **not** contain an Android emulator binary or run QEMU.

## v0.0.50 IPA packaging

The device workflows now emit standard unsigned IPA archives ready for
authorized developer signing tools to inspect. This is tooling only; the
compiled App keeps its true version, and a signed IPA/device run has not
been produced or validated. See runtime-device/README.md.

## v0.0.49 physical device development project

An opt-in generated project embeds and links a verified v48 device kit and
prepares normal Xcode development signing. On a real arm64 iPad with the
bundled fixture, a user-confirmed ARM64 self-test uses the same one-shot VM
lifecycle, displays serial evidence, and requires clean shutdown before
reporting PASS. It does not boot Android. See runtime-device/README.md.
This revision passed portable/structural tests only; Xcode and physical
device validation remain pending.

## v0.0.48 linked device build preparation

The separate manual device-linked workflow reuses the exact v35 device SDK,
rebuilds a matching arm64 iPhoneOS TCI library, compiles the source-matched
QEMU lifecycle adapter, and aims to cross-link the full App as build 48.
The default project is still the unlinked v47 shell. No v48 Apple compilation,
signing, launch or guest boot has been verified yet. See runtime-device.

## v0.0.47 device shell and display

The manual runtime-device-shell-v47 workflow can compile an unsigned arm64
physical-device App, deliberately without the QEMU framework. An authorized
Xcode signing/provisioning setup is still required for installation.
Display diagnostics renders a labelled local test pattern; no guest display.

## v0.0.46 validation

Added a gated Debug-only simulator validation view, reusable exact-artifact
adapter link configuration and staged manual workflow in runtime-validation.
Default App is unlinked, and no Apple build has yet run for this revision.

## Local tests performed

The Linux portable integration test uses the real C storage, profile
configuration, lifecycle, and log cores together, with a deliberately mock
backend. It verifies generated TCI/headless arguments, asynchronous paused
initialization, resume, pause, shutdown, guest marker detection, and the
disk lease being held through cleanup. The unlinked bridge is tested to
return null. ASan/UBSan and project-reference structure checks pass.
This is not a Swift compiler, simulator or physical-device test.

## Xcode build

When a Mac build environment and quota are available:

    xcodebuild -project runtime-app/AndroidRuntime.xcodeproj \
      -scheme AndroidRuntime -configuration Debug -sdk iphonesimulator \
      -destination 'generic/platform=iOS Simulator' \
      CODE_SIGNING_ALLOWED=NO build

The current project uses the local Swift package at the same directory and
its sibling packages. The above builds the unlinked App shell only. No
real Xcode build has yet been performed; Xcode, SwiftUI, and import-flow
validation remain pending. The manual GitHub workflow has an opt-in Mac
build (false by default) and was not dispatched.

## Real native backend (deferred)

The adapter in runtime-vm-lifecycle/integration must be compiled in the
original pinned QEMU 10.2.0 TCI build environment, using its generated
headers. Link a verified platform-matching adapter object and framework
together with the core package, not a simulator slice into a device app.
Embed the exact framework in the App Frameworks build phase and sign it
for the target. Config/Linked.example.xcconfig illustrates link settings;
it is not a completed distribution configuration. Do not enable the macro
until the adapter/framework exist and the linked app has been tested.
On actual hardware use a legitimate development/signing environment.
The in-process runtime cannot contain a fatal QEMU abort/exit.

The current app UI is English, iPad-focused, and intentionally exposes
diagnostics rather than pretending a virtual Android graphical console
is implemented. Android image and display integration are future work.

Manual portable test: sh runtime-app/tests/run.sh

