/* Compile in the QEMU v10.2.0 source/build environment; no invented ABI
 * struct layouts or hard-coded enum ordinals. QEMU-side code is GPL-2.0-or-later. */
#include "qemu/osdep.h"
#include "system/system.h"
#include "system/runstate.h"
#include "system/replay.h"
#include "qemu/main-loop.h"
#include "qemu/rcu.h"
#include "qemu/timer.h"
#include "qapi/error.h"
#include "qapi/qapi-commands-misc.h"
#include "RuntimeQEMUAdapter.h"
#ifndef CONFIG_TCG_INTERPRETER
#error Runtime requires TCI
#endif
static gint started;
typedef struct { rvl_session *session; QEMUTimer *timer; } Control;
static void tick(void *opaque) {
    Control *c=opaque;
    rvl_command cmd=rvl_take(c->session);
    Error *err=NULL;
    int rc=0;
    switch(cmd) {
    case RVL_PAUSE: qmp_stop(&err); break;
    case RVL_RESUME: qmp_cont(&err); break;
    case RVL_SHUTDOWN: qemu_system_powerdown_request(); break;
    case RVL_FORCE_STOP:
        qemu_system_shutdown_request(SHUTDOWN_CAUSE_HOST_QMP_QUIT); break;
    default: break;
    }
    if (err) {
        fprintf(stderr,"Runtime VM command failed: %s\n",error_get_pretty(err));
        error_free(err); rc=EIO;
    }
    if (!rc && cmd==RVL_PAUSE && runstate_is_running()) rc=EAGAIN;
    if (!rc && cmd==RVL_RESUME && !runstate_is_running()) rc=EAGAIN;
    if (cmd!=RVL_NONE) rvl_ack(c->session,cmd,rc);
    rvl_observe(c->session,runstate_is_running());
    /* No pending timer at cleanup; cancellation precedes free. */
    if (cmd!=RVL_FORCE_STOP)
        timer_mod(c->timer,qemu_clock_get_ms(QEMU_CLOCK_REALTIME)+25);
}
int rvl_qemu_backend(rvl_session *session,int argc,char **argv) {
    /* QEMU process globals are not re-entrant after qemu_cleanup. */
    if (!g_atomic_int_compare_and_exchange(&started,0,1)) return EALREADY;
    rcu_register_thread();
    qemu_init(argc,argv);
    Control c={.session=session};
    c.timer=timer_new_ms(QEMU_CLOCK_REALTIME,tick,&c);
    rvl_ready(session,runstate_is_running());
    timer_mod(c.timer,qemu_clock_get_ms(QEMU_CLOCK_REALTIME)+25);
    int status=qemu_main_loop();
    rvl_cleaning(session);
    timer_del(c.timer);
    timer_free(c.timer);
    qemu_cleanup(status);
    bql_unlock();
    replay_mutex_unlock();
    rcu_unregister_thread();
    return status;
}
