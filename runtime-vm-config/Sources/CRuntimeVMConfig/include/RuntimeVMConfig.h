#ifndef RUNTIME_VM_CONFIG_H
#define RUNTIME_VM_CONFIG_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

enum { RV_CPU_A57=1, RV_CPU_MAX_EXPERIMENTAL=2 };
enum { RV_BOOT_ELF=1, RV_BOOT_LINUX_INITRAMFS=2 };
typedef struct rv_config {
    uint32_t version;
    uint32_t cpu_model;
    uint32_t vcpus;
    uint32_t memory_mib;
    uint32_t boot_mode;
    uint32_t attach_disk;
    uint32_t verbose_boot;
} rv_config;
typedef struct rv_argv {
    int argc;
    char **argv;
    /* Separate ownership list survives QEMU's permutation of argv. */
    char **owned;
    int owned_count;
} rv_argv;

/* Returns a positive errno on failure; configuration does not allocate guest RAM. */
int rv_validate_config(const rv_config *config);
/* Builds a NULL-terminated, mutable argument vector. Caller owns all paths;
 * the runtime must resolve trusted, app-owned local files, not raw user paths.
 * Hold the result until qemu_cleanup returns. This function never starts QEMU.
 */
int rv_build_argv(const rv_config *config, const char *exe, const char *kernel,
                  const char *initrd, const char *disk, const char *serial, rv_argv *out);
void rv_free_argv(rv_argv *args);
#ifdef __cplusplus
}
#endif
#endif
