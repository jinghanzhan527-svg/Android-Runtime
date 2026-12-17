#define _POSIX_C_SOURCE 200809L
#include "RuntimeDisk.h"
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

static void overwrite(int dir,const char *name,off_t offset,const uint8_t *bytes,size_t n) {
    int fd=openat(dir,name,O_RDWR);
    assert(fd>=0);
    assert(pwrite(fd,bytes,n,offset)==(ssize_t)n);
    assert(close(fd)==0);
}
static void check_disk(int dir,const char *name,uint64_t size) {
    rdisk_info info;
    assert(rdisk_inspect_at(dir,name,&info)==0);
    assert(info.virtual_bytes==size && info.cluster_bytes==65536);
    assert(info.file_bytes==4*65536 && info.allocated_bytes<=info.file_bytes);
}
int main(int argc,char **argv) {
    assert(argc==2);
    int dir=open(argv[1],O_RDONLY|O_DIRECTORY);
    assert(dir>=0);
    rdisk_info info;
    const uint64_t mib=1048576, tib=UINT64_C(1099511627776);
    const struct {const char *name;uint64_t size;} cases[] = {
        {"min.qcow2",mib},{"edge.qcow2",UINT64_C(536870912)},
        {"cross.qcow2",UINT64_C(536871424)},{"8GiB.qcow2",UINT64_C(8589934592)},
        {"max.qcow2",tib}
    };
    for(size_t i=0;i<sizeof(cases)/sizeof(cases[0]);i++){
        assert(rdisk_create_at(dir,cases[i].name,cases[i].size)==0);
        check_disk(dir,cases[i].name,cases[i].size);
        assert(rdisk_create_at(dir,cases[i].name,mib)==EEXIST);
        check_disk(dir,cases[i].name,cases[i].size);
    }
    assert(rdisk_create_at(dir,"bad.qcow2",mib-512)==EINVAL);
    assert(rdisk_create_at(dir,"bad.qcow2",mib+1)==EINVAL);
    assert(rdisk_create_at(dir,"bad.qcow2",tib+512)==EINVAL);
    assert(rdisk_create_at(dir,"bad.qcow2",UINT64_MAX)==EINVAL);
    assert(rdisk_create_at(dir,"../escape.qcow2",mib)==EINVAL);
    assert(rdisk_create_at(dir,"/absolute.qcow2",mib)==EINVAL);
    assert(rdisk_create_at(dir,".qcow2",mib)==EINVAL);
    assert(rdisk_create_at(dir,"bad.raw",mib)==EINVAL);
    assert(rdisk_inspect_at(dir,"absent.qcow2",&info)==ENOENT);
    assert(rdisk_inspect_at(dir,"min.qcow2",NULL)==EINVAL);
    assert(symlinkat("min.qcow2",dir,"link.qcow2")==0);
    assert(rdisk_create_at(dir,"link.qcow2",mib)==EEXIST);
    assert(rdisk_inspect_at(dir,"link.qcow2",&info)!=0);
    assert(mkfifoat(dir,"fifo.qcow2",0600)==0);
    assert(rdisk_inspect_at(dir,"fifo.qcow2",&info)!=0);
    check_disk(dir,"min.qcow2",mib);

    int lease=-1, another=-1;
    assert(rdisk_acquire_at(dir,"8GiB.qcow2",&info,&lease)==0 && lease>=0);
    assert(rdisk_acquire_at(dir,"8GiB.qcow2",&info,&another)==EBUSY && another==-1);
    assert(rdisk_inspect_at(dir,"8GiB.qcow2",&info)==EBUSY);
    pid_t child=fork();assert(child>=0);
    if(!child){
        int fd=-1;
        int rc=rdisk_acquire_at(dir,"8GiB.qcow2",&info,&fd);
        _exit(rc==EBUSY&&fd==-1?0:1);
    }
    int status;assert(waitpid(child,&status,0)==child&&WIFEXITED(status)&&WEXITSTATUS(status)==0);
    rdisk_release(lease);
    assert(rdisk_acquire_at(dir,"8GiB.qcow2",&info,&lease)==0);
    rdisk_release(lease);
    check_disk(dir,"8GiB.qcow2",UINT64_C(8589934592));

    assert(rdisk_create_at(dir,"corrupt.qcow2",mib)==0);
    const uint8_t dirty[]={0,0,0,0,0,0,0,1};
    overwrite(dir,"corrupt.qcow2",72,dirty,sizeof(dirty));
    assert(rdisk_inspect_at(dir,"corrupt.qcow2",&info)==ENOTSUP);
    assert(rdisk_acquire_at(dir,"corrupt.qcow2",&info,&lease)==ENOTSUP&&lease==-1);
    assert(rdisk_create_at(dir,"bounds.qcow2",mib)==0);
    const uint8_t out[]={0,0,0,0,0x80,0,0,0};
    overwrite(dir,"bounds.qcow2",40,out,sizeof(out));
    assert(rdisk_inspect_at(dir,"bounds.qcow2",&info)==EINVAL);
    assert(rdisk_create_at(dir,"truncated.qcow2",mib)==0);
    int fd=openat(dir,"truncated.qcow2",O_RDWR);assert(fd>=0);
    assert(ftruncate(fd,64)==0);close(fd);
    assert(rdisk_inspect_at(dir,"truncated.qcow2",&info)==EINVAL);

    /* A disk whose lock path is replaced by a symlink is never inspected or leased. */
    assert(rdisk_create_at(dir,"lock-symlink.qcow2",mib)==0);
    assert(symlinkat("min.qcow2",dir,"lock-symlink.qcow2.lock")==0);
    assert(rdisk_acquire_at(dir,"lock-symlink.qcow2",&info,&lease)!=0&&lease==-1);

    /* Reopening the directory reconstructs the same disk info without an index. */
    close(dir);
    dir=open(argv[1],O_RDONLY|O_DIRECTORY);assert(dir>=0);
    check_disk(dir,"cross.qcow2",UINT64_C(536871424));
    close(dir);
    puts("PASS: capacity boundaries, no overwrite, persistent reopen, invalid names, symlinks/FIFO, leases, bad headers");
}
