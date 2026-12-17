#ifndef RUNTIME_QEMU_ADAPTER_H
#define RUNTIME_QEMU_ADAPTER_H
#include "RuntimeVMLifecycle.h"
/* Compile inside the pinned QEMU build with its generated headers.
 * Never use alongside a probe which initializes QEMU in the same process. */
int rvl_qemu_backend(rvl_session *session, int argc, char **argv);
#endif
