#ifndef RUNTIME_VM_LIFECYCLE_H
#define RUNTIME_VM_LIFECYCLE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct rvl_session rvl_session;
typedef enum {
    RVL_IDLE, RVL_STARTING, RVL_PAUSED, RVL_RUNNING,
    RVL_PAUSING, RVL_RESUMING, RVL_SHUTDOWN_PENDING,
    RVL_FORCE_PENDING, RVL_STOPPING, RVL_CLEANING, RVL_STOPPED, RVL_FAILED
} rvl_state;
typedef enum {
    RVL_NONE, RVL_PAUSE, RVL_RESUME, RVL_SHUTDOWN, RVL_FORCE_STOP
} rvl_command;
typedef struct {
    rvl_state state;
    uint64_t revision;
    int32_t last_error; /* errno-style request/backend error; zero if clear */
    int32_t exit_status; /* backend result, meaningful after terminal state */
    int32_t forced; /* explicit force command was accepted by backend */
} rvl_snapshot;
/* One session per launch. Caller owns the session and must keep it alive
 * until the blocking rvl_run() returns, including all concurrent readers. */
rvl_session *rvl_create(void);
int rvl_destroy(rvl_session *s);
rvl_snapshot rvl_read(rvl_session *s);
int rvl_begin(rvl_session *s);
int rvl_cancel_start(rvl_session *s, int error);
int rvl_request(rvl_session *s, rvl_command cmd);
typedef int (*rvl_backend)(rvl_session *, int, char **);
/* Runs backend on a dedicated pthread; joins after backend cleanup.
 * argv must remain valid through return. Backend returns 0 on success. */
int rvl_run(rvl_session *s, int argc, char **argv, rvl_backend backend);
/* Backend-only calls, permitted exclusively on the worker thread. */
int rvl_ready(rvl_session *s, int running);
rvl_command rvl_take(rvl_session *s);
int rvl_ack(rvl_session *s, rvl_command cmd, int error);
int rvl_observe(rvl_session *s, int running);
int rvl_cleaning(rvl_session *s);
#ifdef __cplusplus
}
#endif
#endif
