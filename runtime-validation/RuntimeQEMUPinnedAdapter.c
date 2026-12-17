/* Only the exact hash-verified v0.0.35 Intel simulator binary may use this
 * adapter. ABI checked against pinned QEMU 10.2.0 source and v0.0.37 bridge.
 * Normal device builds must compile the original adapter against QEMU headers.
 * No Apple-private API; these are internal QEMU symbols.
 */
#include "RuntimeVMLifecycle.h"
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdatomic.h>
#if !defined(RUNTIME_VALIDATION_TEST)
#include <TargetConditionals.h>
#if !defined(__x86_64__) || !TARGET_OS_SIMULATOR
#error Exact v0.0.35 simulator adapter requires x86_64 Apple simulator
#endif
#endif

typedef struct TimerABI {
    int64_t expire;
    void *list;
    void (*callback)(void *);
    void *opaque;
    struct TimerABI *next;
    int attributes;
    int scale;
} TimerABI;
_Static_assert(sizeof(TimerABI)==48 && offsetof(TimerABI,list)==8 &&
    offsetof(TimerABI,callback)==16 && offsetof(TimerABI,opaque)==24 &&
    offsetof(TimerABI,next)==32 && offsetof(TimerABI,attributes)==40 &&
    offsetof(TimerABI,scale)==44,"Pinned QEMU timer ABI mismatch");
typedef struct Error Error;
extern unsigned int runtime_qemu_abi_version(void);
extern int runtime_qemu_is_tci(void);
extern void qemu_init(int, char **);
extern int qemu_main_loop(void);
extern void qemu_cleanup(int);
extern bool runstate_is_running(void);
extern void qmp_stop(Error **);
extern void qmp_cont(Error **);
extern const char *error_get_pretty(Error *);
extern void error_free(Error *);
extern void qemu_system_powerdown_request(void);
extern void qemu_system_shutdown_request(int);
extern void timer_init_full(TimerABI *,void *,int,int,int,void (*)(void *),void *);
extern void timer_mod_ns(TimerABI *,int64_t);
extern void timer_del(TimerABI *);
extern void timer_deinit(TimerABI *);
extern int64_t qemu_clock_get_ns(int);
extern void bql_unlock(void);
extern void replay_mutex_unlock(void);
extern void rcu_register_thread(void);
extern void rcu_unregister_thread(void);
enum { REALTIME=0, HOST_QMP_QUIT=2 };
static atomic_int started=0;
typedef struct { rvl_session *s; TimerABI timer; } Control;

static void tick(void *opaque) {
    Control *c=opaque; rvl_command cmd=rvl_take(c->s);
    Error *error=NULL;int rc=0;
    switch(cmd){
    case RVL_PAUSE:qmp_stop(&error);break;
    case RVL_RESUME:qmp_cont(&error);break;
    case RVL_SHUTDOWN:qemu_system_powerdown_request();break;
    case RVL_FORCE_STOP:qemu_system_shutdown_request(HOST_QMP_QUIT);break;
    default:break;
    }
    if(error){fprintf(stderr,"QEMU command: %s\n",error_get_pretty(error));error_free(error);rc=EIO;}
    if(!rc&&cmd==RVL_PAUSE&&runstate_is_running())rc=EAGAIN;
    if(!rc&&cmd==RVL_RESUME&&!runstate_is_running())rc=EAGAIN;
    if(cmd!=RVL_NONE)(void)rvl_ack(c->s,cmd,rc);
    (void)rvl_observe(c->s,runstate_is_running());
    if(cmd!=RVL_FORCE_STOP)timer_mod_ns(&c->timer,qemu_clock_get_ns(REALTIME)+25000000);
}
int rvl_qemu_backend(rvl_session *s,int argc,char **argv){
    if(runtime_qemu_abi_version()!=1||runtime_qemu_is_tci()!=1)return ENOTSUP;
    int zero=0;if(!atomic_compare_exchange_strong(&started,&zero,1))return EALREADY;
    rcu_register_thread();
    qemu_init(argc,argv);
    Control c={.s=s};
    timer_init_full(&c.timer,NULL,REALTIME,1,0,tick,&c);
    (void)rvl_ready(s,runstate_is_running());
    timer_mod_ns(&c.timer,qemu_clock_get_ns(REALTIME)+25000000);
    int status=qemu_main_loop();
    (void)rvl_cleaning(s);
    timer_del(&c.timer);timer_deinit(&c.timer);
    qemu_cleanup(status);bql_unlock();replay_mutex_unlock();rcu_unregister_thread();
    return status;
}
