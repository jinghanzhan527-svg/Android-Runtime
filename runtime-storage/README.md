# RuntimeDiskStore v0.0.39

Portable C storage component with an iOS 17+ Swift package interface. Creates
empty QCOW2 v3 disks with 64 KiB clusters, no backing files, no snapshots,
no encryption, and explicit capacities from 1 MiB to 1 TiB in 512-byte steps.
A new image has a 256 KiB logical file length; actual allocated bytes depend
on the app's filesystem. QEMU allocates guest data as needed after opening it.

## Swift use (integration remains pending)

Add the repository's runtime-storage directory as a local Swift package.
Use a dedicated directory under Application Support for the disk catalog.
Call create, listIDs, inspect, and acquire. Retain the returned DiskLease
while QEMU uses its url, and release only after QEMU cleanup completes.
The component does not start QEMU or implement guest I/O. Pass the URL via
QEMU's explicit qcow2 block driver, not automatic image format detection.

Disks are discovered from UUID filenames. Newly created images are published
without replacing an existing file. Metadata inspection is conservative and
read-only: it rejects unsupported options, obvious out-of-file offsets and
dirty/corrupt flags. It is not a full consistency checker or recovery tool.
A cooperating-app sidecar lease prevents a second manager from acquiring the
same disk; QEMU's own image locking remains necessary. Do not open the
managed directory concurrently with uncoordinated external tools. There is
no delete, resize, snapshot, or automatic repair API in this version. Directory
sync after creation is best effort; interrupted creation may leave hidden
temporary files, which are not considered managed disks.

## Local checks

Compile the C component using cc and run tests/test_runtime_disk.c against a
fresh temporary directory; then run tests/verify_layout.py on that directory.
The manual Ubuntu-only workflow validates the images independently with
qemu-img and qemu-io, including modifications across two L1 regions and
reopening in a second process. Running it consumes Actions quota; it has no
automatic triggers or macOS job. Until it runs, do not claim QEMU interoperability.

Format reference: https://www.qemu.org/docs/master/interop/qcow2.html
