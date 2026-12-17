#define _POSIX_C_SOURCE 200809L
#include "RuntimeVMLifecycle.h"
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
typedef struct TimerABI {
    int64_t expire;void *list;void (*callback)(void *);void *opaque;
    struct TimerABI *next;int attrs,scale;
} TimerABI;
typedef struct Error Error;
static TimerABI *timer;
static int armed,deleted,deinitialized,cleaned,registered,unlocked,replay_unlocked,shutdown;
static bool running;
static pthread_t owner;
static void owner_only(void){assert(pthread_equal(owner,pthread_self()));}
unsigned runtime_qemu_abi_version(void){return 1;}
int runtime_qemu_is_tci(void){return 1;}
void rcu_register_thread(void){owner=pthread_self();registered=1;}
void rcu_unregister_thread(void){owner_only();assert(cleaned&&unlocked&&replay_unlocked);registered=0;}
void qemu_init(int argc,char **argv){owner_only();assert(registered&&argc==1&&argv[0]);}
bool runstate_is_running(void){owner_only();return running;}
void qmp_stop(Error **err){owner_only();assert(!*err);running=false;}
void qmp_cont(Error **err){owner_only();assert(!*err);running=true;}
const char *error_get_pretty(Error *e){(void)e;return "mock";}
void error_free(Error *e){(void)e;}
void qemu_system_powerdown_request(void){owner_only();shutdown=1;}
void qemu_system_shutdown_request(int reason){owner_only();assert(reason==2);shutdown=1;}
void timer_init_full(TimerABI *t,void *list,int type,int scale,int attrs,void(*cb)(void *),void *ctx){
    owner_only();assert(!list&&type==0&&scale==1&&attrs==0);timer=t;t->callback=cb;t->opaque=ctx;
}
int64_t qemu_clock_get_ns(int type){owner_only();assert(type==0);return 100;}
void timer_mod_ns(TimerABI *t,int64_t when){owner_only();assert(timer==t&&when==25000100);armed=1;}
void timer_del(TimerABI *t){owner_only();assert(t==timer);armed=0;deleted=1;}
void timer_deinit(TimerABI *t){owner_only();assert(t==timer&&deleted&&!armed);deinitialized=1;}
void qemu_cleanup(int status){owner_only();assert(!status&&deinitialized);cleaned=1;}
void bql_unlock(void){owner_only();assert(cleaned);unlocked=1;}
void replay_mutex_unlock(void){owner_only();assert(unlocked);replay_unlocked=1;}
static void nap(void){struct timespec t={0,1000000};nanosleep(&t,NULL);}
int qemu_main_loop(void){
    owner_only();
    while(!shutdown){if(armed){armed=0;timer->callback(timer->opaque);}nap();}
    return 0;
}
extern int rvl_qemu_backend(rvl_session *,int,char **);
static void wait_state(rvl_session *s,rvl_state state){
    for(int i=0;i<3000;i++){if(rvl_read(s).state==state)return;nap();}assert(0);
}
static void *run(void *p){char *a[]={"test",NULL};assert(!rvl_run(p,1,a,rvl_qemu_backend));return NULL;}
int main(int argc,char **argv){
    assert(argc==2);int force=!strcmp(argv[1],"force");
    rvl_session *s=rvl_create();assert(s&&!rvl_begin(s));pthread_t thread;assert(!pthread_create(&thread,0,run,s));
    wait_state(s,RVL_PAUSED);
    assert(!rvl_request(s,RVL_RESUME));wait_state(s,RVL_RUNNING);
    assert(!rvl_request(s,RVL_PAUSE));wait_state(s,RVL_PAUSED);
    assert(!rvl_request(s,RVL_RESUME));wait_state(s,RVL_RUNNING);
    assert(!rvl_request(s,force?RVL_FORCE_STOP:RVL_SHUTDOWN));
    assert(!pthread_join(thread,NULL));assert(rvl_read(s).state==RVL_STOPPED&&rvl_read(s).forced==force);
    assert(!registered&&cleaned&&deleted&&deinitialized&&replay_unlocked);
    assert(!rvl_destroy(s));
    s=rvl_create();assert(s&&!rvl_begin(s));char *args[]={"second",NULL};
    assert(rvl_run(s,1,args,rvl_qemu_backend)!=0&&rvl_read(s).state==RVL_FAILED);assert(!rvl_destroy(s));
    puts("PASS: mock pinned adapter owner-thread commands, timer delete/deinit, cleanup and one-shot gate");
}
