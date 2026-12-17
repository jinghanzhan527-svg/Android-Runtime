#ifndef RUNTIME_APP_BACKEND_H
#define RUNTIME_APP_BACKEND_H
struct rvl_session;
typedef int (*runtime_app_backend_fn)(struct rvl_session *, int, char **);
/* NULL is a real unsupported state, never a fake backend. */
runtime_app_backend_fn runtime_app_backend(void);
#endif
