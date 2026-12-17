#define _POSIX_C_SOURCE 200809L
#include "RuntimeDisk.h"
#include "RuntimeVMConfig.h"
#include "RuntimeVMLifecycle.h"
#include "RuntimeDiagnostics.h"
#include "RuntimeAppBackend.h"
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static atomic_int after_cleanup_gate;
static atomic_int shutdown_seen;
static pthread_t launch_thread;
static void nap(void) { struct timespec t={0,1000000}; nanosleep(&t,NULL); }
static void wait_state(rvl_session *s,rvl_state want) {
    for(int i=0;i<3000;i++) {
        if(rvl_read(s).state==want)return;
        nap();
    }
    fprintf(stderr,"state %d != %d\n",rvl_read(s).state,want);abort();
}
static char *arg(int argc,char **argv,const char *flag) {
    for(int i=0;i<argc-1;i++) if(!strcmp(argv[i],flag)) return argv[i+1];
    return NULL;
}
int rvl_qemu_backend(rvl_session *s,int argc,char **argv) {
    /* Test-only fake backend; never linked into the app target. */
    assert(!pthread_equal(pthread_self(),launch_thread));
    assert(!strcmp(arg(argc,argv,"-accel"),"tcg,thread=single,tb-size=16"));
    assert(!strcmp(arg(argc,argv,"-display"),"none"));
    assert(!strcmp(arg(argc,argv,"-nic"),"none"));
    assert(!strcmp(arg(argc,argv,"-m"),"512M"));
    assert(strstr(arg(argc,argv,"-drive"),",format=qcow2,"));
    assert(!strcmp(argv[argc-1],"-S"));
    char *serial=arg(argc,argv,"-serial");assert(serial && !strncmp(serial,"file:",5));
    FILE *out=fopen(serial+5,"a");assert(out);
    assert(!rvl_ready(s,0));
    int done=0;
    while(!done) {
        rvl_command c=rvl_take(s);
        if(c==RVL_RESUME) {
            fputs("RUNTIME_LINUX_USERSPACE_OK\n",out);fflush(out);
            assert(!rvl_ack(s,c,0));
        } else if(c==RVL_PAUSE) assert(!rvl_ack(s,c,0));
        else if(c==RVL_SHUTDOWN) {
            assert(!rvl_ack(s,c,0));
            shutdown_seen=1;done=1;
        } else assert(c==RVL_NONE);
        nap();
    }
    assert(!rvl_cleaning(s));
    while(!after_cleanup_gate)nap();
    fputs("shutdown complete\n",out);assert(!fclose(out));
    return 0;
}
typedef struct { rvl_session *s; rv_argv *args; int result; } launch;
static void *start(void *opaque) {
    launch *l=opaque;launch_thread=pthread_self();
    l->result=rvl_run(l->s,l->args->argc,l->args->argv,runtime_app_backend());
    return NULL;
}
static int touch(const char *path) {
    int fd=open(path,O_WRONLY|O_CREAT|O_EXCL,0600);assert(fd>=0);return close(fd);
}
int main(void) {
    char dir[]="/tmp/runtime-app-test-XXXXXX";assert(mkdtemp(dir));
    char serial[512],kernel[512],initrd[512],disk[512];
    assert(snprintf(serial,sizeof serial,"%s/serial.log",dir)>0);
    assert(snprintf(kernel,sizeof kernel,"%s/test.Image",dir)>0);
    assert(snprintf(initrd,sizeof initrd,"%s/test.cpio.gz",dir)>0);
    assert(snprintf(disk,sizeof disk,"%s/data.qcow2",dir)>0);
    assert(!touch(kernel));assert(!touch(initrd));assert(!touch(serial));
    int dirfd=open(dir,O_RDONLY|O_DIRECTORY);assert(dirfd>=0);
    assert(!rdisk_create_at(dirfd,"data.qcow2",4ull*1024*1024*1024));
    rdisk_info info;int lease=-1,other=-1;
    assert(!rdisk_acquire_at(dirfd,"data.qcow2",&info,&lease));
    rv_config c={.version=1,.cpu_model=RV_CPU_A57,.vcpus=1,
                 .memory_mib=512,.boot_mode=RV_BOOT_LINUX_INITRAMFS,.attach_disk=1};
    rv_argv args={0};
    assert(!rv_build_argv(&c,"/runtime/app",kernel,initrd,disk,serial,&args));
    rvl_session *s=rvl_create();assert(s && !rvl_begin(s));
    assert(runtime_app_backend()!=NULL);
    rlog_reader *reader=rlog_create(serial);assert(reader);
    launch l={s,&args,-1};pthread_t t;assert(!pthread_create(&t,NULL,start,&l));
    wait_state(s,RVL_PAUSED);
    assert(!rlog_poll(reader,0));assert(!rlog_read(reader).markers);
    assert(rdisk_acquire_at(dirfd,"data.qcow2",&info,&other)==EBUSY);
    assert(!rvl_request(s,RVL_RESUME));wait_state(s,RVL_RUNNING);
    assert(!rlog_poll(reader,0));assert(rlog_read(reader).markers==RLOG_LINUX_OK);
    assert(!rvl_request(s,RVL_PAUSE));wait_state(s,RVL_PAUSED);
    assert(!rvl_request(s,RVL_RESUME));wait_state(s,RVL_RUNNING);
    assert(!rvl_request(s,RVL_SHUTDOWN));wait_state(s,RVL_CLEANING);
    assert(shutdown_seen && !rvl_read(s).forced);
    assert(rdisk_acquire_at(dirfd,"data.qcow2",&info,&other)==EBUSY);
    after_cleanup_gate=1;assert(!pthread_join(t,NULL));
    assert(l.result==0 && rvl_read(s).state==RVL_STOPPED);
    assert(!rlog_poll(reader,1));assert(rlog_read(reader).finished);
    assert(rlog_read(reader).count==3);
    rdisk_release(lease);assert(!rdisk_acquire_at(dirfd,"data.qcow2",&info,&other));rdisk_release(other);
    rv_free_argv(&args);rlog_destroy(reader);assert(!rvl_destroy(s));close(dirfd);
    unlink(serial);unlink(kernel);unlink(initrd);unlink(disk);
    /* Cooperating storage API keeps lock sidecar; remove test directory contents. */
    char lock[512];snprintf(lock,sizeof lock,"%s/data.qcow2.lock",dir);unlink(lock);
    (void)rmdir(dir);
    puts("PASS: real storage/config/lifecycle/log cores integrated with mock backend; disk held through cleanup");
}
