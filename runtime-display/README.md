# Runtime display foundation · v0.0.47

Offline audit of the exact v0.0.35 simulator backup found exported VirtIO GPU
device/scanout, QEMU console/surface, display-listener and Pixman symbols.
Pixman/TCI configured; SDL/GTK/VNC disabled. The binary proves these symbols
exist, not that a device can be instantiated or that a guest display works.
See audit-v35-result.json and audit_v35.py (does not upload the backup).

Portable C latest-frame mailbox accepts bounded BGRX8888, RGBX8888 and RGB565
little-endian, converts to tightly packed opaque BGRA, and copies complete
snapshots under a mutex. Max 2560×1600 (16,384,000 bytes per frame).
Only latest frame retained; transient copies exist and guest surface memory
must be valid during submit. Producer(s) must serialize guest source access;
a single owner-thread producer is intended. No guest pointers retained.
Clear advances sequence; readers use bounded retry on resize.
Local synthetic stride, color, bounds, reset and concurrent publication
tests and ASan/UBSan passed.

The SwiftUI display diagnostics page renders an explicitly synthetic local
color bar, not Android output. Swift/CGImage and actual iPad builds untested.
No real QEMU framebuffer adapter, virtual GPU launch flag, accelerated 3D,
touch input, or physical guest display yet. Existing launch modes stay
headless until verified. The next display integration must bind a pinned
QEMU console listener on the owner thread and submit valid surface snapshots
before enabling the VirtIO GPU launch device.

Local: sh runtime-display/tests/run.sh
