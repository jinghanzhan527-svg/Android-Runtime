#include "RuntimeAppBackend.h"
#include <stddef.h>
#if defined(RUNTIME_QEMU_LINKED) && RUNTIME_QEMU_LINKED
extern int rvl_qemu_backend(struct rvl_session *, int, char **);
#endif
runtime_app_backend_fn runtime_app_backend(void) {
#if defined(RUNTIME_QEMU_LINKED) && RUNTIME_QEMU_LINKED
    return rvl_qemu_backend;
#else
    return NULL;
#endif
}
