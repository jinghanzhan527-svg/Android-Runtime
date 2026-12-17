#include "RuntimeVMLifecycle.h"
#include <errno.h>
#include <pthread.h>
#include <stdlib.h>

struct rvl_session {
    pthread_mutex_t lock;
    rvl_snapshot view;
    rvl_command pending, inflight;
    rvl_state previous;
    int claimed, owner_valid;
    pthread_t owner;
};
static void set_state(rvl_session *s,rvl_state state) {
    s->view.state=state; s->view.revision++;
}
static int owner(rvl_session *s) {
    return s->owner_valid && pthread_equal(s->owner,pthread_self());
}
rvl_session *rvl_create(void) {
    rvl_session *s=calloc(1,sizeof *s);
    if (!s) return NULL;
    if (pthread_mutex_init(&s->lock,NULL)) { free(s); return NULL; }
    return s;
}
int rvl_destroy(rvl_session *s) {
    if (!s) return EINVAL;
    pthread_mutex_lock(&s->lock);
    int ok=s->view.state==RVL_IDLE || (!s->claimed &&
        (s->view.state==RVL_STOPPED || s->view.state==RVL_FAILED));
    pthread_mutex_unlock(&s->lock);
    if (!ok) return EBUSY;
    pthread_mutex_destroy(&s->lock); free(s); return 0;
}
rvl_snapshot rvl_read(rvl_session *s) {
    rvl_snapshot v={.state=RVL_FAILED,.last_error=EINVAL};
    if (!s) return v;
    pthread_mutex_lock(&s->lock); v=s->view; pthread_mutex_unlock(&s->lock);
    return v;
}
int rvl_begin(rvl_session *s) {
    if (!s) return EINVAL;
    pthread_mutex_lock(&s->lock);
    int rc=s->view.state==RVL_IDLE ? 0 : EALREADY;
    if (!rc) set_state(s,RVL_STARTING);
    pthread_mutex_unlock(&s->lock); return rc;
}
int rvl_cancel_start(rvl_session *s,int error) {
    if (!s || error<=0) return EINVAL;
    pthread_mutex_lock(&s->lock);
    int rc=(s->view.state==RVL_STARTING && !s->claimed)?0:EBUSY;
    if (!rc) { s->view.last_error=error; s->view.exit_status=error; set_state(s,RVL_FAILED); }
    pthread_mutex_unlock(&s->lock); return rc;
}
int rvl_request(rvl_session *s,rvl_command cmd) {
    if (!s || cmd<RVL_PAUSE || cmd>RVL_FORCE_STOP) return EINVAL;
    pthread_mutex_lock(&s->lock);
    rvl_state st=s->view.state, next=st;
    int rc=EBUSY;
    if (!s->pending && !s->inflight) {
        if (cmd==RVL_PAUSE && st==RVL_RUNNING) next=RVL_PAUSING;
        else if (cmd==RVL_RESUME && st==RVL_PAUSED) next=RVL_RESUMING;
        else if (cmd==RVL_SHUTDOWN && st==RVL_RUNNING) next=RVL_SHUTDOWN_PENDING;
        else if (cmd==RVL_FORCE_STOP &&
            (st==RVL_RUNNING || st==RVL_PAUSED || st==RVL_SHUTDOWN_PENDING))
            next=RVL_FORCE_PENDING;
        if (next!=st) {
            s->previous=st; s->pending=cmd; s->view.last_error=0;
            set_state(s,next); rc=0;
        }
    }
    pthread_mutex_unlock(&s->lock); return rc;
}
int rvl_ready(rvl_session *s,int running) {
    if (!s) return EINVAL;
    pthread_mutex_lock(&s->lock);
    int rc=owner(s) && s->view.state==RVL_STARTING ? 0 : EPERM;
    if (!rc) set_state(s,running?RVL_RUNNING:RVL_PAUSED);
    pthread_mutex_unlock(&s->lock); return rc;
}
rvl_command rvl_take(rvl_session *s) {
    if (!s) return RVL_NONE;
    pthread_mutex_lock(&s->lock);
    rvl_command cmd=RVL_NONE;
    if (owner(s) && !s->inflight) {
        cmd=s->pending; s->pending=RVL_NONE; s->inflight=cmd;
    }
    pthread_mutex_unlock(&s->lock); return cmd;
}
int rvl_ack(rvl_session *s,rvl_command cmd,int error) {
    if (!s || cmd<RVL_PAUSE || cmd>RVL_FORCE_STOP || error<0) return EINVAL;
    pthread_mutex_lock(&s->lock);
    int rc=owner(s) && s->inflight==cmd ? 0 : EPERM;
    if (!rc) {
        s->inflight=RVL_NONE; s->view.last_error=error;
        rvl_state next=s->previous;
        if (!error) {
            switch(cmd) {
            case RVL_PAUSE: next=RVL_PAUSED; break;
            case RVL_RESUME: next=RVL_RUNNING; break;
            case RVL_SHUTDOWN: next=RVL_SHUTDOWN_PENDING; break;
            case RVL_FORCE_STOP: next=RVL_STOPPING; s->view.forced=1; break;
            default: break;
            }
        }
        set_state(s,next);
    }
    pthread_mutex_unlock(&s->lock); return rc;
}
int rvl_observe(rvl_session *s,int running) {
    if (!s) return EINVAL;
    pthread_mutex_lock(&s->lock);
    int rc=owner(s)?0:EPERM;
    if (!rc && !s->pending && !s->inflight &&
        (s->view.state==RVL_RUNNING || s->view.state==RVL_PAUSED)) {
        rvl_state st=running?RVL_RUNNING:RVL_PAUSED;
        if (st!=s->view.state) set_state(s,st);
    }
    pthread_mutex_unlock(&s->lock); return rc;
}
int rvl_cleaning(rvl_session *s) {
    if (!s) return EINVAL;
    pthread_mutex_lock(&s->lock);
    int rc=owner(s) && s->view.state!=RVL_CLEANING &&
        s->view.state!=RVL_STARTING ? 0 : EPERM;
    if (!rc) {
        s->pending=s->inflight=RVL_NONE; set_state(s,RVL_CLEANING);
    }
    pthread_mutex_unlock(&s->lock); return rc;
}
typedef struct {
    rvl_session *s; int argc; char **argv; rvl_backend backend; int result;
} job;
static void *worker(void *opaque) {
    job *j=opaque;
    pthread_mutex_lock(&j->s->lock);
    j->s->owner=pthread_self(); j->s->owner_valid=1;
    pthread_mutex_unlock(&j->s->lock);
    j->result=j->backend(j->s,j->argc,j->argv);
    pthread_mutex_lock(&j->s->lock);
    if (!j->result && j->s->view.state!=RVL_CLEANING) j->result=EPROTO;
    j->s->owner_valid=0;
    pthread_mutex_unlock(&j->s->lock); return NULL;
}
int rvl_run(rvl_session *s,int argc,char **argv,rvl_backend backend) {
    if (!s || argc<=0 || !argv || !argv[0] || !backend) return EINVAL;
    pthread_mutex_lock(&s->lock);
    if (s->view.state!=RVL_STARTING || s->claimed) {
        pthread_mutex_unlock(&s->lock); return EBUSY;
    }
    s->claimed=1; pthread_mutex_unlock(&s->lock);
    job j={s,argc,argv,backend,EIO};
    pthread_t thread;
    int rc=pthread_create(&thread,NULL,worker,&j);
    if (!rc) {
        /* A failed join cannot safely return with stack arguments still
         * reachable by the worker. This invariant violation is fatal. */
        if (pthread_join(thread,NULL)) abort();
        rc=j.result;
    }
    pthread_mutex_lock(&s->lock);
    s->pending=s->inflight=RVL_NONE; s->claimed=0;
    s->view.exit_status=rc;
    if (rc) s->view.last_error=rc>0?rc:EIO;
    set_state(s,rc?RVL_FAILED:RVL_STOPPED);
    pthread_mutex_unlock(&s->lock); return rc;
}
