# Engine selection v0.0.15

Preferred candidate: UTM SE's QEMU threaded interpreter (TCTI), ARM64 system emulation. Reference: https://github.com/utmapp/UTM/blob/main/Documentation/Architecture.md and https://github.com/utmapp/UTM/blob/main/scripts/build_dependencies.sh . Upstream QEMU TCI is a fallback baseline, not a performance promise: https://www.qemu.org/docs/master/about/build-platforms.html .

Existing Swift interpreter remains a separate educational baseline. Unicorn is not a complete system emulator. No JIT, private entitlements, modified games, or anti-cheat bypass in scope.

Acceptance gates: (1) identify and pin upstream source revision and licenses; (2) reproduce no-JIT ARM64 host build; (3) boot a minimal self-authored ARM64 guest or authorized Linux image; (4) reproduce iOS device build using supported APIs; (5) authorized device installation and measure sustained guest throughput, memory and thermal state; (6) only then evaluate Android boot and graphics. Simulator tests do not establish physical iPad performance. No claim of Android or game compatibility.

Stop or reconsider if no supported installation path or adequate throughput. Keep existing v0.0.14 workflows unchanged. This document is a selection decision, not an integrated engine.
