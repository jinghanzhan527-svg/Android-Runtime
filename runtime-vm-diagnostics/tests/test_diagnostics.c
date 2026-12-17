#define _POSIX_C_SOURCE 200809L
#include "RuntimeDiagnostics.h"
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void write_all(const char *path,const void *data,size_t n,int truncate) {
    int fd=open(path,O_WRONLY|O_CREAT|(truncate?O_TRUNC:O_APPEND),0600);
    assert(fd>=0);
    const uint8_t *p=data;
    while(n){ssize_t written=write(fd,p,n);assert(written>0);p+=written;n-=(size_t)written;}
    assert(close(fd)==0);
}
#define WRITE(path,lit) write_all(path,lit,sizeof(lit)-1,0)
static rlog_record line(rlog_reader *r,size_t i,const void *expected,size_t n,uint32_t flags) {
    uint8_t bytes[RLOG_LINE_CAP]; rlog_record m;
    assert(rlog_copy(r,i,&m,bytes,sizeof bytes)==0);
    assert(m.length==n && m.flags==flags && !memcmp(bytes,expected,n));
    return m;
}
int main(void) {
    char dir[]="/tmp/rlog-test-XXXXXX";assert(mkdtemp(dir));
    char path[512],other[512],sym[512],fifo[512];
    assert(snprintf(path,sizeof path,"%s/serial.log",dir)>0);
    assert(snprintf(other,sizeof other,"%s/other.log",dir)>0);
    assert(snprintf(sym,sizeof sym,"%s/symlink",dir)>0);
    assert(snprintf(fifo,sizeof fifo,"%s/fifo",dir)>0);
    assert(!rlog_create(NULL));
    rlog_reader *r=rlog_create(path);assert(r);
    assert(rlog_poll(r,0)==ENOENT);
    WRITE(path,"RUNTIME_ARM64_TCI_");
    assert(!rlog_poll(r,0));assert(!rlog_read(r).markers && !rlog_read(r).count);
    WRITE(path,"OK\r");
    assert(!rlog_poll(r,0));assert(!rlog_read(r).count);
    WRITE(path,"\nRUNTIME_LINUX_USERSPACE_OK\nnot RUNTIME_ANDROID_BOOT_COMPLETED\n");
    assert(!rlog_poll(r,0));
    rlog_snapshot s=rlog_read(r);
    assert(s.count==3 && s.markers==(RLOG_ARM64_OK|RLOG_LINUX_OK) && !s.io_error);
    rlog_record first=line(r,0,"RUNTIME_ARM64_TCI_OK",strlen("RUNTIME_ARM64_TCI_OK"),0);
    assert(first.sequence==1 && first.generation==1);
    assert(!rlog_poll(r,0));assert(rlog_read(r).count==3);
    uint8_t binary[]={0,0x1b,0xff,0xc3,0xa9,'\n'};
    write_all(path,binary,sizeof binary,0);assert(!rlog_poll(r,0));
    line(r,3,binary,sizeof binary-1,0);
    WRITE(path,"[    0.123] Kernel panic - not syncing: test\nRUNTIME_DISK_WRITE_FAIL\n");
    assert(!rlog_poll(r,0));s=rlog_read(r);
    assert(s.markers==(RLOG_ARM64_OK|RLOG_LINUX_OK|RLOG_DISK_FAIL|RLOG_KERNEL_PANIC));
    char longline[RLOG_LINE_CAP+99];memset(longline,'x',sizeof longline);
    memcpy(longline,"RUNTIME_ANDROID_BOOT_COMPLETED",strlen("RUNTIME_ANDROID_BOOT_COMPLETED"));
    write_all(path,longline,sizeof longline,0);assert(!rlog_poll(r,0));
    WRITE(path,"\n");assert(!rlog_poll(r,0));
    line(r,6,longline,RLOG_LINE_CAP,RLOG_TRUNCATED);
    assert(!(rlog_read(r).markers&RLOG_ANDROID_MARKER));
    for(int i=0;i<300;i++) WRITE(path,"repeat\n");
    assert(!rlog_poll(r,0));s=rlog_read(r);
    assert(s.count==RLOG_HISTORY_CAP && s.dropped==307-RLOG_HISTORY_CAP);
    assert(line(r,0,"repeat",6,0).sequence==52);
    assert(!rlog_poll(r,0));assert(rlog_read(r).dropped==51);
    WRITE(path,"unfinished");
    assert(!rlog_poll(r,0));
    write_all(path,"RUNTIME_LINUX_USERSPACE_FAIL\n",strlen("RUNTIME_LINUX_USERSPACE_FAIL\n"),1);
    assert(!rlog_poll(r,0));s=rlog_read(r);
    assert(s.generation==2 && s.discontinuities==1 && s.count==1 && s.markers==RLOG_LINUX_FAIL);
    assert(line(r,0,"RUNTIME_LINUX_USERSPACE_FAIL",strlen("RUNTIME_LINUX_USERSPACE_FAIL"),0).generation==2);
    WRITE(path,"RUNTIME_ANDROID_BOOT_COMPLETED");assert(!rlog_poll(r,0));
    assert(!rlog_poll(r,1));s=rlog_read(r);
    assert(s.finished && !(s.markers&RLOG_ANDROID_MARKER) && s.count==2);
    line(r,1,"RUNTIME_ANDROID_BOOT_COMPLETED",strlen("RUNTIME_ANDROID_BOOT_COMPLETED"),RLOG_PARTIAL);
    WRITE(path,"\n");assert(!rlog_poll(r,0));assert(rlog_read(r).count==2);
    rlog_destroy(r);

    /* Size-limited reads and draining a terminal file. */
    write_all(path,"",0,1);
    char chunk[4096];memset(chunk,'z',sizeof chunk);chunk[sizeof chunk-1]='\n';
    for(int i=0;i<40;i++)write_all(path,chunk,sizeof chunk,0);
    WRITE(path,"RUNTIME_DISK_WRITE_OK\nRUNTIME_ANDROID_BOOT_COMPLETED\nRUNTIME_ARM64_TCI_FAIL\n");
    r=rlog_create(path);assert(r);
    assert(!rlog_poll(r,1));s=rlog_read(r);
    assert(s.offset==RLOG_POLL_CAP && s.backlog && !s.finished);
    assert(!rlog_poll(r,1));s=rlog_read(r);
    assert(s.offset==2*RLOG_POLL_CAP && s.backlog && !s.finished);
    assert(!rlog_poll(r,1));s=rlog_read(r);
    assert(s.finished && !s.backlog && s.markers==(RLOG_DISK_OK|RLOG_ANDROID_MARKER|RLOG_ARM64_FAIL));
    rlog_destroy(r);

    /* An existing per-launch log cannot silently switch to another inode. */
    r=rlog_create(path);assert(r);assert(!rlog_poll(r,0));
    uint64_t prior=rlog_read(r).offset;
    assert(!rename(path,other));WRITE(path,"RUNTIME_LINUX_USERSPACE_OK\n");
    assert(rlog_poll(r,0)==ESTALE && rlog_read(r).offset==prior);
    rlog_destroy(r);
    assert(!symlink(path,sym));r=rlog_create(sym);assert(r);
    assert(rlog_poll(r,0)==ELOOP);rlog_destroy(r);
    assert(!mkfifo(fifo,0600));r=rlog_create(fifo);assert(r);
    assert(rlog_poll(r,0)==EINVAL);rlog_destroy(r);
    r=rlog_create(dir);assert(r);assert(rlog_poll(r,0)==EINVAL);rlog_destroy(r);

    /* A sparse log tests warning threshold without allocating 64 MiB. */
    int fd=open(path,O_WRONLY);assert(fd>=0);assert(!ftruncate(fd,RLOG_SIZE_WARNING+10));assert(!close(fd));
    r=rlog_create(path);assert(r);assert(!rlog_poll(r,0));
    s=rlog_read(r);assert(s.size_warning && s.backlog && s.offset==RLOG_POLL_CAP);
    rlog_destroy(r);
    assert(!unlink(path));assert(!unlink(other));assert(!unlink(sym));assert(!unlink(fifo));assert(!rmdir(dir));
    puts("PASS: incremental/CRLF/binary input, bounded history and scan, marker integrity, truncation, terminal drain, replaced file, symlink/FIFO rejection and size warning");
}
