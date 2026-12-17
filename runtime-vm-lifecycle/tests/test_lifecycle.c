#define _POSIX_C_SOURCE 200809L
#include "RuntimeVMLifecycle.h"
#include <assert.h>
#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <time.h>
static atomic_int fail_resume, guest_exit, cleanup_gate, backend_mode;
static atomic_int ready_gate;
static pthread_t caller;
static void nap(void) { struct timespec t={0,1000000}; nanosleep(&t,NULL); }
static void wait_state(rvl_session *s,rvl_state st) {
    for(int i=0;i<5000;i++){ if(rvl_read(s).state==st) return; nap(); }
    fprintf(stderr,"wanted %d got %d\n",st,rvl_read(s).state); assert(0);
}
static int mock(rvl_session *s,int argc,char **argv) {
    assert(!pthread_equal(caller,pthread_self()));
    assert(argc==1 && argv && argv[0]);
    if(backend_mode==1) return EIO;
    if(backend_mode==2) return 0; /* missing ready/cleanup is a protocol error */
    while(!ready_gate) nap();
    assert(rvl_ready(s,0)==0);
    int running=0,done=0;
    while(!done && !guest_exit) {
        rvl_command cmd=rvl_take(s);
        int rc=0;
        switch(cmd) {
            case RVL_RESUME: if(fail_resume) rc=EIO; else running=1; break;
            case RVL_PAUSE: running=0; break;
            case RVL_SHUTDOWN: break; /* guest deliberately ignores request */
            case RVL_FORCE_STOP: done=1; break;
            default: break;
        }
        if(cmd!=RVL_NONE) assert(rvl_ack(s,cmd,rc)==0);
        assert(rvl_observe(s,running)==0); nap();
    }
    assert(rvl_cleaning(s)==0);
    while(!cleanup_gate) nap();
    return 0;
}
typedef struct { rvl_session *s; int rc; } test_run;
static void *run(void *p) {
    test_run *r=p; char *a[]={"test",NULL}; r->rc=rvl_run(r->s,1,a,mock); return NULL;
}
static void init(test_run *r,pthread_t *t,int mode) {
    fail_resume=guest_exit=cleanup_gate=ready_gate=0; backend_mode=mode;
    r->s=rvl_create(); assert(r->s); r->rc=-1;
    assert(rvl_read(r->s).state==RVL_IDLE);
    assert(rvl_request(r->s,RVL_RESUME)==EBUSY);
    assert(rvl_begin(r->s)==0);
    assert(rvl_begin(r->s)==EALREADY);
    assert(rvl_destroy(r->s)==EBUSY);
    assert(pthread_create(t,NULL,run,r)==0);
}
static void finish(test_run *r,pthread_t t,int expected) {
    assert(pthread_join(t,NULL)==0); assert(r->rc==expected);
    assert(rvl_read(r->s).state==(expected?RVL_FAILED:RVL_STOPPED));
    assert(rvl_read(r->s).exit_status==expected);
    assert(rvl_begin(r->s)==EALREADY);
    assert(rvl_request(r->s,RVL_FORCE_STOP)==EBUSY);
    assert(rvl_destroy(r->s)==0);
}
typedef struct {rvl_session *s; atomic_int *winners;} racer;
static void *race(void *arg) {
    racer *r=arg;
    if(rvl_request(r->s,RVL_RESUME)==0) atomic_fetch_add(r->winners,1);
    return NULL;
}
int main(void) {
    caller=pthread_self();
    test_run r; pthread_t t;
    for(int round=0;round<30;round++) {
        init(&r,&t,0);
        assert(rvl_read(r.s).state==RVL_STARTING);
        assert(rvl_request(r.s,RVL_FORCE_STOP)==EBUSY);
        assert(rvl_ready(r.s,1)==EPERM);
        assert(rvl_take(r.s)==RVL_NONE);
        assert(rvl_cleaning(r.s)==EPERM);
        ready_gate=1; wait_state(r.s,RVL_PAUSED);
        assert(rvl_request(r.s,RVL_SHUTDOWN)==EBUSY);
        fail_resume=1;
        assert(rvl_request(r.s,RVL_RESUME)==0);
        wait_state(r.s,RVL_PAUSED);
        assert(rvl_read(r.s).last_error==EIO);
        fail_resume=0;
        pthread_t peers[8]; atomic_int winners=0; racer ra={r.s,&winners};
        for(int i=0;i<8;i++) assert(pthread_create(&peers[i],NULL,race,&ra)==0);
        for(int i=0;i<8;i++) assert(pthread_join(peers[i],NULL)==0);
        assert(winners==1); wait_state(r.s,RVL_RUNNING);
        assert(!rvl_read(r.s).last_error);
        for(int i=0;i<10;i++) {
            assert(rvl_request(r.s,RVL_PAUSE)==0); wait_state(r.s,RVL_PAUSED);
            assert(rvl_request(r.s,RVL_RESUME)==0); wait_state(r.s,RVL_RUNNING);
        }
        assert(rvl_request(r.s,RVL_SHUTDOWN)==0);
        wait_state(r.s,RVL_SHUTDOWN_PENDING);
        for(int i=0;i<10;i++) nap();
        assert(rvl_read(r.s).state==RVL_SHUTDOWN_PENDING);
        assert(!rvl_read(r.s).forced);
        int rc=EBUSY;
        for(int i=0;i<1000 && rc==EBUSY;i++){rc=rvl_request(r.s,RVL_FORCE_STOP); if(rc==EBUSY) nap();}
        assert(rc==0);
        wait_state(r.s,RVL_CLEANING); assert(rvl_read(r.s).forced);
        assert(rvl_destroy(r.s)==EBUSY);
        assert(rvl_request(r.s,RVL_RESUME)==EBUSY);
        cleanup_gate=1; finish(&r,t,0);
    }
    init(&r,&t,0); ready_gate=1; wait_state(r.s,RVL_PAUSED);
    guest_exit=1; wait_state(r.s,RVL_CLEANING); assert(!rvl_read(r.s).forced);
    cleanup_gate=1; finish(&r,t,0);
    init(&r,&t,0); ready_gate=1; wait_state(r.s,RVL_PAUSED);
    assert(rvl_request(r.s,RVL_FORCE_STOP)==0); wait_state(r.s,RVL_CLEANING);
    cleanup_gate=1; finish(&r,t,0);
    init(&r,&t,1); finish(&r,t,EIO);
    init(&r,&t,2); finish(&r,t,EPROTO);
    r.s=rvl_create(); assert(r.s); assert(rvl_begin(r.s)==0);
    assert(rvl_cancel_start(r.s,EINVAL)==0);
    assert(rvl_read(r.s).state==RVL_FAILED); assert(rvl_destroy(r.s)==0);
    puts("PASS: 30 concurrent lifecycle sessions; 300 pause/resume cycles; guest exit, forced exit, errors, cleanup and thread ownership");
}
