#ifndef ANDROID_IMAGE_H
#define ANDROID_IMAGE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
enum {
    RI_BOOT=1, RI_VENDOR_BOOT, RI_SPARSE, RI_EXT4, RI_EROFS, RI_VBMETA
};
enum {
    RI_ROLE_BOOT=1, RI_ROLE_INIT_BOOT, RI_ROLE_VENDOR_BOOT,
    RI_ROLE_SYSTEM, RI_ROLE_VENDOR, RI_ROLE_PRODUCT, RI_ROLE_SYSTEM_EXT,
    RI_ROLE_SUPER, RI_ROLE_VBMETA
};
enum { RI_CHECKSUM_PRESENT=1, RI_SIGNATURE_PRESENT=2 };
typedef struct {
    uint32_t format, version, flags, block_size, chunk_count;
    uint64_t file_bytes, logical_bytes;
    uint64_t kernel_offset, kernel_bytes, ramdisk_offset, ramdisk_bytes;
    uint64_t dtb_offset, dtb_bytes;
} ri_info;
/* Inspect a regular, open read-only file without changing its position.
 * Returns 0 or positive errno. Structural checks only, no cryptographic
 * verification, extraction, host mount or execution. */
int ri_inspect_fd(int fd, ri_info *result);
int ri_validate_role(const ri_info *info, uint32_t role);
#ifdef __cplusplus
}
#endif
#endif
