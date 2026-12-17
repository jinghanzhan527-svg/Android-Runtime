#ifndef RUNTIME_DISK_H
#define RUNTIME_DISK_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct rdisk_info {
    uint64_t virtual_bytes;
    uint64_t file_bytes;
    uint64_t allocated_bytes;
    uint32_t cluster_bytes;
} rdisk_info;

/* All functions return 0 on success or a positive errno value.
 * Use a directory fd opened on an app-owned directory. Names are limited to
 * ASCII alphanumeric, '-' and '_' plus a literal .qcow2 suffix.
 * Creation never overwrites an existing name. Disk capacity is 1 MiB..1 TiB,
 * aligned to a 512-byte sector. No backing file, encryption or snapshots.
 */
int rdisk_create_at(int dirfd, const char *name, uint64_t capacity);
int rdisk_inspect_at(int dirfd, const char *name, rdisk_info *info);

/* Acquire an exclusive app-level lease for the entire QEMU VM lifetime.
 * The returned fd must remain open until QEMU finishes cleanup.
 * Cooperating callers get EBUSY instead of opening a disk already leased.
 * This is NOT a replacement for QEMU's own image locking.
 */
int rdisk_acquire_at(int dirfd, const char *name, rdisk_info *info, int *lease_fd);
void rdisk_release(int lease_fd);

#ifdef __cplusplus
}
#endif
#endif
