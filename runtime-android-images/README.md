# Android image library · v0.0.44

Private catalog for user-selected Android images. Does not obtain proprietary
firmware, mount or execute images, extract partitions, change the bootloader,
bypass signatures, or claim Android can boot.

## Support and limits

| Image | What is checked |
|---|---|
| boot / init_boot | v3/v4 header, page alignment, payload sizes/offsets; init_boot requires v4 with no kernel |
| vendor_boot | v3/v4 bounds, v4 ramdisk table sizing and per-entry ranges |
| Android sparse v1.0 | header/chunk bounds, output extent, chunk count, RAW/FILL/DONT_CARE/CRC chunk structure |
| ext4 / EROFS | identifying magic only; NOT full filesystem validation |
| vbmeta | AVB header/auth/aux region bounds; NOT signature verification |
| super | sparse-format candidate only; dynamic partition metadata NOT validated/extracted |

Legacy boot versions, unknown raw images, raw super, compressed archives and
unsupported sparse revisions are rejected. Source max 32 GiB, sparse logical
max 64 GiB, max 1,000,000 chunks. CRC fields are identified, not validated.
AVB and boot signatures may be detected, not authenticated. Role selection
is user-provided; matching a format does not establish its actual partition
identity or hardware compatibility.

The Swift catalog copies selected files with a bounded streaming SHA-256,
checks again on staged data, publishes the image plus metadata together,
and supports digest re-verification and explicit removal of the imported
copy. SHA-256 verifies equality to imported bytes, not authenticity. It
currently has no live VM links; future attachment must add reference and
lease protection before removal is permitted. Interrupted imports can leave
hidden staging folders if the app process is killed; these are not cataloged.
A file's sparse representation is retained unchanged; raw conversion and
dynamic partition handling are deferred.

## Validation

Local C synthetic-fixture tests and ASan/UBSan pass. Swift, app UI, SHA-256
catalog operations, actual Android images, and iPadOS runtime remain untested
in this environment. No image contents are shipped or uploaded.

Run: sh runtime-android-images/tests/run.sh
Manual Actions workflow only; not dispatched.

Format references:
- https://source.android.com/docs/core/architecture/bootloader/boot-image-header
- https://source.android.com/docs/core/architecture/partitions/vendor-boot-partitions
- https://android.googlesource.com/platform/system/tools/mkbootimg/+/refs/heads/main/include/bootimg/bootimg.h
- https://android.googlesource.com/platform/system/core/+/android-8.1.0_r1/libsparse/sparse_format.h
- https://android.googlesource.com/platform/external/avb/+/refs/heads/main/libavb/avb_vbmeta_image.h
