# Consolidated validation · v0.0.46

Manual-only validation for the accumulated runtime changes. No workflow has
been dispatched and no billing or repository privacy setting changed.

## Choose only the stage needed
| Mode | Work |
|---|---|
| portable (default) | Linux C tests, sanitizers, structure and adapter mock |
| swift-app | portable + full unlinked SwiftUI simulator App compile |
| linked-app | portable + Ubuntu artifact/hash gate + full App compile/link to pinned QEMU |
| smoke-baremetal | linked App + one iPad simulator, separate hold/pause/resume/force and guest-shutdown processes |
| smoke-linux | same bare-metal tests plus exact previously verified Linux payload, in a fresh process |

The first Mac stage is allocated only after prerequisites pass. All simulator
stages share the same booted simulator in that job; a fresh app process is
launched for each native QEMU initialization. No fallback QEMU build or
Linux payload download/build is attempted. On missing/expired artifacts
stop before macOS. The optional existing private backup release tag can
restore the exact original ZIP; this workflow does not create a release.
Do not dispatch until included Actions quota is available.

## Verified local results
- All portable tests from v0.0.39 through v0.0.45 ran together locally and
  passed, including ASan/UBSan.
- Restored the actual original ZIP AND the selected artifact-directory
  form and matched identical framework binary SHA-256.
- Rejected wrong architecture/platform, malformed Mach-O and wrong ZIP.
- Checked the adapter mock's owner-thread pause/resume, normal and forced
  shutdown, timer cancellation/deinit order, cleanup and one-shot gate.
- Checked Xcode project structure, disposable Debug-only linked settings,
  simulator selection, guest fixture headers, YAML and shell syntax.
- Actual Xcode build, Swift catalog/UI, actual QEMU native integration,
  simulator and Linux guest validation are **pending**, not claimed passed.
  Synthetic guests are validation fixtures, not Android OS images.

## Exact framework
- v0.0.35 successful pthread run 49991070114, artifact
  qemu-ios-vm-init-v0.0.35-report.
- QEMU commit 698104725efad4b29079d857dfdebbd804e34c99 (10.2.0).
- Binary SHA-256 05abfdf61775190f143ba07840193449c8881b0e7e4b622c4d58473e95d56440.
- Original ZIP SHA-256 97b4affc463bde4f0b9907b518582f85597f430fcb590a260120990b2bd0159c.
- Thin x86_64 iOS-simulator dylib only, no ARM64 device slice.
  The simulator adapter uses a source-checked private QEMU timer ABI from
  that exact revision and the v0.0.37 bridge. Static layout checks and
  exact artifact gate are mandatory. It is not a general-purpose ABI
  compatibility shim or device backend. No Apple private APIs.
- Apple job validates binary hash and exports again, compiles only a tiny
  adapter object and full App code, embeds and ad-hoc signs the reused
  framework. No original QEMU build step. Signing changes the embedded
  binary, so hash verification precedes signing.
- Embedded smoke view is Debug/explicit validation flag only and requires
  x86_64 simulator. Default App stays unlinked. No mock backend is shipped.
- Existing verified Linux reference artifact run 49999862130 is optional;
  its exact kernel and initramfs hashes are required for smoke-linux.

The backup in local/Library storage is not uploaded by v0.0.46. The
original simulator artifact may expire; a backup can be added by the
repository owner in an existing private release when needed. Genuine
Android boot requires a compatible ARM virt image and actual Apple
execution. Positive Linux/bare-metal results will not prove Android.

Local suite: bash runtime-validation/run_portable.sh
