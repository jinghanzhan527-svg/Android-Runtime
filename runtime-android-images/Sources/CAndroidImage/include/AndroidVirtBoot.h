#ifndef ANDROID_VIRT_BOOT_H
#define ANDROID_VIRT_BOOT_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef int (*rb_cancel_fn)(void *);
typedef struct { int argc, owned_count; char **argv, **owned; } rb_argv;
/* Source files are verified private catalog objects; destinations must be
 * new empty regular O_RDWR files in private staging, never equal/aliased.
 * init_boot_fd < 0 means use the boot image's own ramdisk. */
int rb_extract(int boot_fd,int init_boot_fd,int kernel_out,int ramdisk_out,
               rb_cancel_fn cancel,void *context);
/* Accept raw ext4/EROFS or Android sparse; decode to raw with a limit of
 * 8 GiB per partition. Embedded sparse CRC32 is checked if present.
 * Do not use output on failure. No mounting or filesystem verification. */
int rb_stage_partition(int source,int output,rb_cancel_fn cancel,void *context);
int rb_build_argv(const char *exe,const char *kernel,const char *ramdisk,
                  const char *system,const char *vendor,const char *data,
                  const char *serial,uint32_t memory_mib,uint32_t vcpus,rb_argv *out);
void rb_free_argv(rb_argv *argv);
#ifdef __cplusplus
}
#endif
#endif
