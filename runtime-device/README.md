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
obtain permission before proceeding. The unsigned CI package cannot simply be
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

The verified private backup release `backup-v0.0.35` now contains the exact
`android-runtime-v0.0.35-successful-build.zip`; v53 makes that tag the default.
Clearing the tag explicitly selects the original Actions artifact while it
remains available. No release is created automatically by the workflow; the
local backup can instead be used in
an authorized Mac development environment:

```sh
python3 runtime-device/restore_device_sdk.py /path/to/android-runtime-v0.0.35-successful-build.zip work/device-input
bash runtime-device/build_device_framework.sh
```

The workflow preserves the framework/adapter link kit even if the subsequent
SwiftUI App build fails. Older outputs labeled UNSIGNED-NOT-INSTALLABLE were App-folder ZIPs.
Current unsigned IPA outputs also do not install directly. A successful build is not evidence of runtime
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

## v0.0.49 — development installation and first device test

This is a local Xcode project generator, not a signing service. It requires the
trusted v48 physical-device link kit from the existing workflow report
(`RuntimeQEMU-v0.0.48-arm64-device-link-kit.zip`). That kit is not yet produced
or verified by an actual Mac build. The script checks the kit's binary
checksums, source revision, framework report, device Mach-O types/platform,
and framework install name; it does not independently authenticate the
origin of a downloaded ZIP. Use only your own trusted build artifact.

On an authorized Mac with Xcode installed, in a checkout of this repository:

```sh
python3 runtime-device/prepare_device_project.py /path/to/RuntimeQEMU-v0.0.48-arm64-device-link-kit.zip
open runtime-app/AndroidRuntimeDevice.xcodeproj
```

The separate, generated Debug project points to the same Swift packages and
App sources as the default project. It is arm64 iPhoneOS only, links the kit's
adapter and framework, includes a copy-files phase for the framework with
CodeSignOnCopy, and includes the original tiny ARM64 arithmetic guest.
The existing project is untouched. Generated binary files and the development
project are locally ignored; regeneration refuses to overwrite them.

In Xcode, select your authorized development team in Signing & Capabilities
(and an appropriate unique app bundle identifier if needed), select your
authorized connected iPad as the run destination, and use the normal Xcode
development build/run procedure. Xcode handles appropriate provisioning and
signing; no keys or passwords are sent to the repository, and no entitlements
for JIT or alternate signing are added. The physical app is not installed by
this script. If you do not have an authorized Xcode/signing environment,
that remains a separate requirement even when CI cross-compilation succeeds.

### First launch

1. Open Android Runtime normally: no guest runs automatically.
2. Choose **Device test → ARM64 self-test**, then **Initialize test**.
3. Once the VM is paused, select **Resume**. It runs only the bundled
   digest-verified bare-metal guest, with 128 MiB, one vCPU, no disk/network.
4. A PASS requires an exact guest serial success marker, no failure marker
   or serial discontinuity/error, zero native exit/cleanup error, complete
   log drain, and non-forced shutdown. A timeout/stall or force stop is
   not a successful test. If stalled, normal debugging/force stop may be
   required; do not repeatedly launch within the same process.
5. The normal VM console and self-test outcome are visible in the App;
   share the outcome or screenshot. Results are not Android boot evidence.

The optional manual workflow `runtime-device-development-v49.yml` reuses an
existing v48 kit, verifies it before allocating macOS, and builds an unsigned
v49 App without rebuilding QEMU. No CI signing or installation is attempted.
The full portable suite and synthetic project/packaging tests passed locally.
The generated Xcode project, Swift UI, framework signing, real device boot and
guest cleanup still require Apple/device validation.

## v0.0.50 — standard IPA output for Windows-assisted device development

The three existing manual device workflows now produce a standard
`Payload/AndroidRuntime.app/...` IPA immediately after a successful physical
App build, instead of an App-folder ZIP. Bundle version numbers remain the
actual compiled App versions (47 shell, 48 linked App, 49 development App);
v50 is the packaging/tooling revision, not a claimed new compiled build.
No Mac run is needed merely to repackage a verified existing device App.
The v48 framework/adapter link kit is still preserved independently.

Example, from an already-built, unsigned device App directory:

```sh
python3 runtime-device/package_device_ipa.py AndroidRuntime.app AndroidRuntime-v0.0.49-arm64-UNSIGNED.ipa --version 0.0.49
```

The packager verifies the appropriate device App, embedded framework and
built-in guest (where applicable), keeps executable permissions, checks
archive contents against source hashes, rejects incompatible simulator builds,
provisioning profiles, unsafe members and overwrites, and reports an IPA
SHA-256. This is an **unsigned input for legitimate development signing**,
not an independently installable App. Successful packaging does not prove
that any third-party development signing tool can sign this exact app.

### Preferred wireless development renewal

The user's Windows PC and iPad can use an existing authorized development
signing workflow such as AltStore Classic with AltServer. According to
AltStore documentation, after initial authorized setup, the computer and
device on the same Wi-Fi can refresh apps without a cable while AltServer
is running. Background renewal is a best-effort operation, not a guarantee.
A failed refresh or an expired profile may require manual action or a cable.
Free Personal Team device development profiles expire after seven days.

- https://faq.altstore.io/altstore-classic/altserver
- https://developer.apple.com/tw/help/account/basics/about-your-developer-account

No Apple credential, device pairing record, signing private key, or
authentication token is requested or put into CI. No network service is
exposed to the Internet for automatic device access. An appropriately
authorized Apple Account and device configuration remain prerequisites.
CI produces an unsigned IPA; it cannot remotely install to an arbitrary iPad.
Actual signing, installation, launch, background renewal and QEMU device
execution remain untested.

The preferred first full build is v48 linked-device with app_variant=self-test
(default): build the Framework, preserve the link kit, and build the current
v49 device self-test IPA in the *same Mac job*. The basic-linked variant is
optional; v49 device-project can retry the App alone using a saved kit.
v47 device-shell is an optional quicker UI/installation check only and does
not emulate a guest. Do not dispatch any workflow until the user has approved
using available runner quota.


## v0.0.51 — Windows offline IPA preflight

This is a host-side tool revision, not a new compiled App. It does not consume
macOS runner minutes, use a signing key, call Apple, connect to a device or
install anything. It validates the exact unsigned IPA produced by v50's
packager before handing it to a permitted development signing workflow.

### Windows 11 usage

1. Keep a checkout of this repository (Python 3.10+ required, standard library only).
2. Once the Mac build succeeds, download the unsigned `AndroidRuntime-v0.0.49-arm64-UNSIGNED.ipa`
   and matching trusted `ipa-report.json` from the same private Actions artifact.
   Keep both files in the same folder.
3. Drag the IPA file onto `runtime-device/verify-ipa-windows.cmd`. The launcher
   will use Python and automatically compare the sibling CI report if present.
   No dependencies are installed by the launcher.
4. Alternatively, run this in PowerShell from the repository root:

```powershell
py -3 runtime-device/verify_device_ipa.py "C:\Downloads\AndroidRuntime-v0.0.49-arm64-UNSIGNED.ipa" --report "C:\Downloads\ipa-report.json"
```

Use `--json` for structured output or `--sha256 <64-hex-digest>` to compare an
expected digest obtained separately from a trusted source. A report downloaded
from the same untrusted source is not independent authentication. If no trusted
report or digest is available the tool reports this limitation explicitly.
Exit status 0 means only that preflight checks passed; 2 means refused/rejected.

The verifier streams every file and verifies archive CRCs, checks SHA-256 and
CI report metadata, rejects unsafe Windows paths, duplicate/colliding entries,
ZIP traversal, unusual modes, signing-profile material, oversized archives,
missing executables, simulator builds and invalid Framework or guest data.
Only the few fixed inspection paths are copied into an automatically cleaned
temporary directory. It does not run files inside the IPA. Compiled build
versions 47 (shell only), 48 (linked), and 49 (linked self-test) are supported.

**PASS is not permission to install an unsigned IPA.** No cryptographic code
signature, certificate, provisioning authorization, installation, wireless
renewal, Android boot or game compatibility is verified. Follow the authorized
device signing procedure in the previous section after obtaining a genuine
build. Before the first real build, no valid installable IPA exists.

### Offline preflight regression

The v0.0.35 saved archive's actual SHA-256 matched the existing manifest and
GitHub Actions digest. All 251 exact device SDK/source/patch files restored
and re-verified locally without allocating a runner. The v51 synthetic IPA
tests cover the three supported build versions, hash/report mismatch, damaged
CRC, unsafe names, signing data, permission and guest/Framework failures, and
CLI exit status. Local Linux tests are not evidence of a Windows launcher or
physical iPad run. An actual Mac build remains the next compile milestone.


## v0.0.52 — local Windows renewal readiness and reminders

This tooling revision does not sign or install an App and does not perform
automatic renewal itself. It only prepares for testing a permitted existing
development signing workflow on the user's Windows PC and iPad. The first
genuine IPA and physical ARM64 self-test are still required.

AltStore Classic documents that AltServer must run on a computer on the same
Wi-Fi network as the device (or via USB). With Background Refresh enabled,
AltStore attempts periodic refresh; the device or AltStore UI must confirm
whether refresh succeeded. Free Personal Team development provisioning expires
after seven days. Neither a running process nor a calendar reminder proves
that the iPad is connected or that a profile is valid.

References:
- https://faq.altstore.io/altstore-classic/altserver
- https://faq.altstore.io/altstore-classic/your-altstore
- https://developer.apple.com/help/account/basics/about-your-developer-account/

### Local companion (Python 3.10+, standard library)

Double-click `runtime-device/renewal-windows.cmd` for a small interactive menu,
or use PowerShell from the repository root:

```powershell
py -3 runtime-device/renewal_assistant.py status
```

The companion looks for a process with the exact name AltServer.exe on Windows.
This is a name-only signal, not authentication of the process, Wi-Fi discovery,
an app installation check, or proof that AltServer can communicate with the iPad.
No process is launched and no settings or firewall rules are modified.

After you have actually installed the app via an authorized Apple development
signing workflow, personally check the app's remaining-days display in your
device's AltStore UI. Record only the value you observed, for example:

```powershell
py -3 runtime-device/renewal_assistant.py record --days 7 --confirmed
py -3 runtime-device/renewal_assistant.py status --json
```

The command above is an example for an actual observed seven-day display,
not a claim that signing or refresh already occurred. If the display is
different, enter its observed value. Do not record a fictional success.

The local JSON stores only schema, observation timestamp, displayed day count
and source label. It is saved under the current user's LOCALAPPDATA in
AndroidRuntime/renewal-v52.json. No passwords, certificates, pairing records,
device identifiers, Apple account identifiers, tokens, or network addresses
are collected. The companion makes no network requests, does not alter the
IPA, and never marks signing or refresh as verified.

Because a displayed number of days is not an exact authenticated expiry,
the tool sets a conservative check-by time one day before the displayed
duration, warns another 48 hours earlier, and treats a 0 or 1 day display
as needing an immediate check. Clock inconsistencies are flagged rather
than inventing a future estimate. All timestamps in CLI output are UTC.
The observation is not automatically advanced; record a new device
observation after each confirmed refresh.

Optional local calendar reminder:

```powershell
py -3 runtime-device/renewal_assistant.py calendar android-runtime-renewal.ics
```

The ICS contains only a reminder to check the app, with an alert at the event
time. It never imports itself, changes a calendar, or attempts signing. It
refuses an already urgent date, a conflicting clock, and existing output.
Calendar alert delivery depends on the user's calendar app and settings.

### Verification scope

Thirteen new portable test groups exercise missing or invalid observations,
conservative dates, clock changes, user confirmation, process-name parsing,
calendar output and rejection paths. No actual Windows machine, Apple account,
physical iPad, real signature or wireless renewal has been tested. No Actions
workflow is intentionally dispatched by this change. The essential next
milestone remains the first real Mac cross-build and device validation; no
new host utility can prove that milestone without a genuine build.


## v0.0.53 — make the verified private recovery archive the default

The private `backup-v0.0.35` release was published on 2026-12-17 as a pre-release
backup, not a compiled App. Its attached asset (not the autogenerated source
archive) is `android-runtime-v0.0.35-successful-build.zip`, 21841935 bytes.
The GitHub asset SHA-256 exactly matches the existing pinned ZIP digest:
`97b4affc463bde4f0b9907b518582f85597f430fcb590a260120990b2bd0159c`.
Release tag points to the v52 repository commit; the asset itself is from the
original successful v35 Actions run, not a new v52 binary.

When runner quota is available and approved, manually run `runtime-device-linked-v48.yml`
on `main` with `mode=linked-device`, `app_variant=self-test`, and the new default
`backup_release_tag=backup-v0.0.35`. Leave the original integration run ID
unchanged. The default mode remains `portable`; Mac execution is opt-in.
Linux preflight downloads the named release asset and checks the exact archive
hash and all 251 selected files before allocating a macOS runner. If it fails,
stop and investigate; do not attempt to work around verification.

Local restoration from the exact backup passed (251 files). Six local device
Python test programs and static YAML checks passed. These checks did not run
the GitHub-hosted download step, compile for iPhoneOS or test on the iPad.
No workflow has been intentionally dispatched; no new IPA is claimed.
The next meaningful milestone remains the first authorized physical-device
cross-build and then signing and ARM64 self-test on the actual iPad.
