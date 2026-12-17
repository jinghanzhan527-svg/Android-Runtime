# Android virt development boot · v0.0.45

Experimental direct kernel boot path for a trusted custom Android build
explicitly built for QEMU ARM virt, not generic commercial phone firmware.
It does not generate, download or ship an Android system.

## What the app now prepares
- boot v3/v4 with uncompressed AArch64 Linux Image; generic ramdisk from
  that image or separate init_boot v4 if boot has no ramdisk. Ambiguous
  dual ramdisks rejected. Ramdisk gzip/LZ4/newc magic check only.
- system and optional vendor raw ext4/EROFS or Android sparse.
  Sparse v1.0 RAW/FILL/DONT_CARE decoded to raw; holes are zero-filled
  logically; header CRC and CRC chunk verified when present. Output
  magic checked again; filesystem integrity not proven. Max 8 GiB per
  staged partition; kernel 128 MiB, ramdisk 512 MiB. Preparation supports
  cancellation and clears partial outputs on error.
- SHA-256 recheck on the exact open source descriptor; immutable catalog
  files are not attached directly. Staging copies survive through native
  cleanup, then removed. Fresh serial log remains for diagnostics.
- Required separate leased QCOW2 data disk. System/vendor attach read-only
  as virtio block devices. Data disk writable; lease through native join.
- Fixed QEMU ARM virt, Cortex-A57 TCI, 1–2 vCPUs, 1024–2048 MiB,
  headless/offline, initially paused. No user-supplied arbitrary QEMU
  CLI or changes to Android verified boot configuration.

The development build must already have a compatible ARM64 kernel, init,
ramdisk configuration, virtio support, suitable Android fstab/device paths
and any required platform/vendor components; the custom hardware identifier
is runtimevirt. A generic Android boot header does not establish that
compatibility. Android must be built for this direct boot layout with its
own legitimate boot/security policy. This version does not assemble
vendor_boot, extract super/dynamic partitions, implement an Android
bootloader, match stock hardware, implement AVB verification, or bypass AVB.
There is no graphics, input or audio yet. Device memory use is untested.

The App Android development VM sheet selects these images and a data disk.
Initialization is disabled unless the actual native backend is linked.
Existing Linux/bare-metal launch type conforms to a shared protocol; the
Android launch owns a separate staging directory and plugs into the same
native worker and serial diagnostics. Process-wide one-launch rule remains.

## Tests and limitations

Synthetic local C fixtures cover split init_boot, extraction, sparse
decoding including CRC errors, cancellation, immutable/empty output guards,
raw copy, and read-only / writable data argument construction. Sanitizers
pass. Fixtures contain signatures and fake payloads, not bootable Android.
Swift, CryptoKit and QEMU adapter linking/boot remain pending Apple builds.
Interrupted process termination may leave staging files; no automatic
cleanup of an active launch. Large output can require substantial local
storage (up to 16 GiB across two partitions).

Run: sh runtime-android-images/tests/run-virt.sh
Workflow manual only. No Actions run dispatched.

References: https://source.android.com/docs/core/architecture/partitions/generic-boot
and https://www.qemu.org/docs/master/system/arm/virt.html
