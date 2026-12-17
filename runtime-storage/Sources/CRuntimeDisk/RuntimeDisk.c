#define _POSIX_C_SOURCE 200809L
#ifndef _DARWIN_C_SOURCE
#define _DARWIN_C_SOURCE
#endif
#include "RuntimeDisk.h"
#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

enum { CLUSTER_BITS=16, CLUSTER=1<<CLUSTER_BITS, HEADER=104, MAX_ID=64 };
#define MIN_CAPACITY UINT64_C(1048576)
#define MAX_CAPACITY UINT64_C(1099511627776)
#define L1_SPAN (UINT64_C(65536)*UINT64_C(8192))
#define QCOW_MAGIC UINT32_C(0x514649fb)

static bool valid_name(const char *name) {
    if (!name) return false;
    size_t n=strlen(name);
    if (n <= 6 || n > MAX_ID+6 || strcmp(name+n-6,".qcow2")) return false;
    for (size_t i=0;i<n-6;i++) {
        unsigned char c=(unsigned char)name[i];
        if (!((c>='A'&&c<='Z')||(c>='a'&&c<='z')||(c>='0'&&c<='9')||c=='-'||c=='_')) return false;
    }
    return true;
}

static bool valid_capacity(uint64_t size) {
    return size >= MIN_CAPACITY && size <= MAX_CAPACITY && size % 512 == 0;
}

static uint32_t l1_entries(uint64_t size) {
    return (uint32_t)((size+L1_SPAN-1)/L1_SPAN);
}

static void put32(uint8_t *p,uint32_t v) {
    for (int i=3;i>=0;i--) {p[i]=(uint8_t)v;v>>=8;}
}
static void put64(uint8_t *p,uint64_t v) {
    for (int i=7;i>=0;i--) {p[i]=(uint8_t)v;v>>=8;}
}
static uint32_t get32(const uint8_t *p) {
    uint32_t v=0;for (int i=0;i<4;i++) v=(v<<8)|p[i];return v;
}
static uint64_t get64(const uint8_t *p) {
    uint64_t v=0;for (int i=0;i<8;i++) v=(v<<8)|p[i];return v;
}
static int write_all(int fd,const uint8_t *buf,size_t n,off_t offset) {
    while(n) {
        ssize_t k=pwrite(fd,buf,n,offset);
        if(k<0) {if(errno==EINTR)continue;return errno;}
        if(!k)return EIO;
        buf+=k;n-=(size_t)k;offset+=k;
    }
    return 0;
}
static int read_all(int fd,uint8_t *buf,size_t n,off_t offset) {
    while(n) {
        ssize_t k=pread(fd,buf,n,offset);
        if(k<0) {if(errno==EINTR)continue;return errno;}
        if(!k)return EINVAL;
        buf+=k;n-=(size_t)k;offset+=k;
    }
    return 0;
}
static bool region(uint64_t offset,uint64_t bytes,uint64_t file) {
    return offset>=CLUSTER && offset%CLUSTER==0 && bytes>0 &&
        offset<=file && bytes<=file-offset;
}

/* Conservative header/metadata bounds validation; not a full qcow2 check.
 * QEMU owns and updates allocation tables after creation. Never repair or
 * otherwise mutate an existing image in this module.
 */
static int inspect_fd(int fd,rdisk_info *info) {
    struct stat st;
    if(fstat(fd,&st))return errno;
    if(!S_ISREG(st.st_mode)||st.st_nlink!=1||st.st_size<HEADER)return EINVAL;
    uint64_t file=(uint64_t)st.st_size;
    uint8_t h[HEADER];
    int e=read_all(fd,h,sizeof(h),0);
    if(e)return e;
    if(get32(h)!=QCOW_MAGIC||get32(h+4)!=3)return EINVAL;
    if(get64(h+8)||get32(h+16)||get32(h+32)||get32(h+60)||get64(h+64))return ENOTSUP;
    if(get32(h+20)!=CLUSTER_BITS||get32(h+96)!=4)return ENOTSUP;
    /* Dirty/corrupt flags and unsupported extensions are never auto-repaired. */
    if(get64(h+72)||get64(h+80)||get64(h+88))return ENOTSUP;
    uint32_t len=get32(h+100);
    if(len<HEADER||len%8||len>CLUSTER-8||file<len)return EINVAL;
    uint64_t size=get64(h+24);
    if(!valid_capacity(size))return EINVAL;
    uint32_t entries=get32(h+36);
    if(entries<l1_entries(size)||entries>CLUSTER/8)return EINVAL;
    uint64_t l1=get64(h+40),l1bytes=(uint64_t)entries*8;
    uint64_t rt=get64(h+48);
    uint32_t rtc=get32(h+56);
    if(!rtc||rtc>128)return EINVAL;
    uint64_t rtbytes=(uint64_t)rtc*CLUSTER;
    if(!region(l1,l1bytes,file)||!region(rt,rtbytes,file))return EINVAL;
    if(l1<rt+rtbytes&&rt<l1+l1bytes)return EINVAL;
    uint8_t rb[8];
    e=read_all(fd,rb,sizeof(rb),(off_t)rt);
    if(e)return e;
    uint64_t block=get64(rb);
    if(!region(block,CLUSTER,file)||
       (block<l1+l1bytes&&l1<block+CLUSTER)||
       (block<rt+rtbytes&&rt<block+CLUSTER))return EINVAL;
    info->virtual_bytes=size;
    info->file_bytes=file;
    info->allocated_bytes=st.st_blocks<0?0:(uint64_t)st.st_blocks*512;
    info->cluster_bytes=CLUSTER;
    return 0;
}

/* Header at cluster 0, one refcount table at cluster 1, refcount block at 2,
 * zero-filled L1 at 3. Each of the four metadata clusters has refcount 1.
 * This smallest supported layout contains no guest data or L2 tables.
 */
static int write_empty_image(int fd,uint64_t size) {
    uint8_t h[HEADER+8]={0};
    uint8_t refptr[8]={0},counts[8]={0,1,0,1,0,1,0,1};
    put32(h,QCOW_MAGIC);
    put32(h+4,3);
    put32(h+20,CLUSTER_BITS);
    put64(h+24,size);
    put32(h+36,l1_entries(size));
    put64(h+40,3*CLUSTER);
    put64(h+48,CLUSTER);
    put32(h+56,1);
    put32(h+96,4);
    put32(h+100,HEADER);
    put64(refptr,2*CLUSTER);
    if(ftruncate(fd,4*CLUSTER))return errno;
    int e=write_all(fd,h,sizeof(h),0);
    if(!e)e=write_all(fd,refptr,sizeof(refptr),CLUSTER);
    if(!e)e=write_all(fd,counts,sizeof(counts),2*CLUSTER);
    if(!e&&fsync(fd))e=errno;
    return e;
}

int rdisk_create_at(int dirfd,const char *name,uint64_t size) {
    if(!valid_name(name)||!valid_capacity(size))return EINVAL;
    static atomic_uint sequence=0;
    char temp[MAX_ID+64];
    int fd=-1;
    for(int attempt=0;attempt<32;attempt++){
        unsigned serial=atomic_fetch_add_explicit(&sequence,1,memory_order_relaxed);
        snprintf(temp,sizeof(temp),".rdisk-%ld-%u.tmp",(long)getpid(),serial);
        fd=openat(dirfd,temp,O_RDWR|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);
        if(fd>=0)break;
        if(errno!=EEXIST)return errno;
    }
    if(fd<0)return EEXIST;
    int e=write_empty_image(fd,size);
    rdisk_info info;
    if(!e)e=inspect_fd(fd,&info);
    if(!e&&close(fd)){e=errno;fd=-1;}else if(!e)fd=-1;
    if(fd>=0)close(fd);
    /* Same-directory atomic no-replace publication. The temp file is never
       exposed as a managed disk. Crash leftovers are ignored by the catalog. */
    if(!e&&linkat(dirfd,temp,dirfd,name,0))e=errno;
    if(unlinkat(dirfd,temp,0)&&!e) {
        /* Publication succeeded, but a leftover hard link needs manual cleanup.
           Never overwrite or automatically delete the published disk. */
        e=errno;
    }
    /* File contents were synced before publication. Directory sync is best
       effort, since some filesystems do not support it. */
    if(!e)(void)fsync(dirfd);
    return e;
}

static int lock_and_inspect(int dirfd,const char *name,rdisk_info *info,int *lease,int kind) {
    if(!info||!lease)return EINVAL;
    memset(info,0,sizeof(*info));*lease=-1;
    if(!valid_name(name))return EINVAL;
    int disk=openat(dirfd,name,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);
    if(disk<0)return errno;
    char lockname[MAX_ID+6+6];
    snprintf(lockname,sizeof(lockname),"%s.lock",name);
    int lock=openat(dirfd,lockname,O_RDWR|O_CREAT|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC,0600);
    if(lock<0){int e=errno;close(disk);return e;}
    struct stat st;
    int e=0;
    if(fstat(lock,&st))e=errno;
    else if(!S_ISREG(st.st_mode)||st.st_nlink!=1)e=EINVAL;
    if(!e&&flock(lock,kind|LOCK_NB))e=(errno==EWOULDBLOCK||errno==EAGAIN)?EBUSY:errno;
    if(!e)e=inspect_fd(disk,info);
    close(disk);
    if(e){close(lock);return e;}
    *lease=lock;
    return 0;
}

int rdisk_inspect_at(int dirfd,const char *name,rdisk_info *info) {
    int fd=-1;int e=lock_and_inspect(dirfd,name,info,&fd,LOCK_SH);
    if(!e)rdisk_release(fd);
    return e;
}
int rdisk_acquire_at(int dirfd,const char *name,rdisk_info *info,int *lease_fd) {
    return lock_and_inspect(dirfd,name,info,lease_fd,LOCK_EX);
}
void rdisk_release(int lease_fd) {if(lease_fd>=0)close(lease_fd);}
