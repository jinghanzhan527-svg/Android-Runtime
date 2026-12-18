#define _POSIX_C_SOURCE 200809L
#include "AndroidVirtBoot.h"
#include "AndroidImage.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

#define MAX_PART (UINT64_C(8)*1024*1024*1024)
#define MAX_KERNEL (UINT64_C(128)*1024*1024)
#define MAX_RAMDISK (UINT64_C(512)*1024*1024)
#define BUF_SIZE 65536
static uint16_t u16(const unsigned char *p){return (uint16_t)(p[0]|(uint16_t)p[1]<<8);}
static uint32_t u32(const unsigned char *p){return u16(p)|(uint32_t)u16(p+2)<<16;}
static int within(uint64_t off,uint64_t len,uint64_t total){return off<=total&&len<=total-off;}
static int cancelled(rb_cancel_fn f,void *ctx){return f&&f(ctx);}
static int read_exact(int fd,uint64_t off,void *buf,size_t len){
    unsigned char *p=buf;
    while(len){ssize_t n=pread(fd,p,len,(off_t)off);if(n<0){if(errno==EINTR)continue;return errno;}
        if(!n)return EINVAL;
        off+=(uint64_t)n;p+=n;len-=(size_t)n;}
    return 0;
}
static int write_exact(int fd,uint64_t off,const void *buf,size_t len){
    const unsigned char *p=buf;
    while(len){ssize_t n=pwrite(fd,p,len,(off_t)off);if(n<0){if(errno==EINTR)continue;return errno;}
        if(!n)return EIO;
        off+=(uint64_t)n;p+=n;len-=(size_t)n;}
    return 0;
}
/* If resetting an output fails, report that failure; never claim a clean rollback. */
static int reset_failed_output(int fd,int original_error){
    int rc;
    do {rc=ftruncate(fd,0);} while(rc<0&&errno==EINTR);
    return rc<0?errno:original_error;
}
static int check_distinct(int a,int b){
    struct stat x,y;if(fstat(a,&x)||fstat(b,&y))return errno;
    if(!S_ISREG(x.st_mode)||!S_ISREG(y.st_mode))return EINVAL;
    return x.st_dev==y.st_dev&&x.st_ino==y.st_ino?EINVAL:0;
}
static int empty_out(int fd){
    struct stat st;if(fstat(fd,&st))return errno;
    int f=fcntl(fd,F_GETFL);if(f<0)return errno;
    return S_ISREG(st.st_mode)&&st.st_size==0&&(f&O_ACCMODE)==O_RDWR&&!(f&O_APPEND)?0:EINVAL;
}
static int copy_range(int in,int out,uint64_t off,uint64_t bytes,uint64_t target,
                      uLong *crc,rb_cancel_fn f,void *ctx){
    unsigned char b[BUF_SIZE];
    while(bytes){
        if(cancelled(f,ctx))return ECANCELED;
        size_t n=bytes>sizeof b?sizeof b:(size_t)bytes;
        int rc=read_exact(in,off,b,n);if(rc)return rc;
        if(crc)*crc=crc32(*crc,b,(uInt)n);
        rc=write_exact(out,target,b,n);if(rc)return rc;
        off+=n;target+=n;bytes-=n;
    }return 0;
}
static int ramdisk_magic(int fd,uint64_t off,uint64_t len){
    unsigned char b[6]={0};if(len<6)return EINVAL;
    int rc=read_exact(fd,off,b,6);if(rc)return rc;
    return (b[0]==0x1f&&b[1]==0x8b&&b[2]==8)||
        u32(b)==0x184d2204||u32(b)==0x184c2102||
        !memcmp(b,"070701",6)||!memcmp(b,"070702",6)?0:ENOTSUP;
}
int rb_extract(int boot,int init,int ko,int ro,rb_cancel_fn f,void *ctx){
    int rc=empty_out(ko);if(rc)return rc;rc=empty_out(ro);if(rc)return rc;
    if((rc=check_distinct(ko,ro))||(rc=check_distinct(boot,ko))||(rc=check_distinct(boot,ro)))return rc;
    if(init>=0&&((rc=check_distinct(init,ko))||(rc=check_distinct(init,ro))))return rc;
    ri_info b,i;
    if((rc=ri_inspect_fd(boot,&b))||(rc=ri_validate_role(&b,RI_ROLE_BOOT)))return rc;
    int ram_source=boot;i=b;
    if(init>=0){
        if(b.ramdisk_bytes)return EINVAL; /* no ambiguous combination */
        if((rc=ri_inspect_fd(init,&i))||(rc=ri_validate_role(&i,RI_ROLE_INIT_BOOT)))return rc;
        ram_source=init;
    }
    if(b.kernel_bytes<64||!i.ramdisk_bytes||b.kernel_bytes>MAX_KERNEL||i.ramdisk_bytes>MAX_RAMDISK)return EINVAL;
    unsigned char h[64];if((rc=read_exact(boot,b.kernel_offset,h,sizeof h)))return rc;
    if(u32(h+56)!=0x644d5241)return ENOTSUP; /* uncompressed ARM64 Linux Image only */
    if((rc=ramdisk_magic(ram_source,i.ramdisk_offset,i.ramdisk_bytes)))return rc;
    if(!(rc=copy_range(boot,ko,b.kernel_offset,b.kernel_bytes,0,NULL,f,ctx)))
        rc=copy_range(ram_source,ro,i.ramdisk_offset,i.ramdisk_bytes,0,NULL,f,ctx);
    if(!rc&&(fsync(ko)||fsync(ro)))rc=errno;
    if(rc){rc=reset_failed_output(ko,rc);rc=reset_failed_output(ro,rc);}
    return rc;
}
static int fill_range(int fd,uint64_t off,uint64_t n,const unsigned char *pattern,
                      uLong *crc,rb_cancel_fn f,void *ctx){
    unsigned char b[BUF_SIZE];int hole=!pattern||!u32(pattern);
    if(hole&&!crc)return cancelled(f,ctx)?ECANCELED:0;
    if(hole)memset(b,0,sizeof b);
    else for(size_t k=0;k<sizeof b;k+=4)memcpy(b+k,pattern,4);
    while(n){
        if(cancelled(f,ctx))return ECANCELED;
        size_t count=n>sizeof b?sizeof b:(size_t)n;
        if(crc)*crc=crc32(*crc,b,(uInt)count);
        if(!hole){int rc=write_exact(fd,off,b,count);if(rc)return rc;}
        off+=count;n-=count;
    }return 0;
}
static int decode(int in,int out,const ri_info *i,rb_cancel_fn f,void *ctx){
    unsigned char h[28];int rc=read_exact(in,0,h,sizeof h);if(rc)return rc;
    uint32_t fh=u16(h+8),ch=u16(h+10),block=u32(h+12),chunks=u32(h+20),expected=u32(h+24);
    if(u32(h)!=0xed26ff3a||u16(h+4)!=1||u16(h+6)!=0||fh<28||ch<12||
        !block||block%4||block!=i->block_size||chunks!=i->chunk_count||
        (uint64_t)u32(h+16)*block!=i->logical_bytes)return EINVAL;
    uint64_t p=fh,o=0;
    uLong checksum=crc32(0L,Z_NULL,0);uLong *crc=(i->flags&RI_CHECKSUM_PRESENT)?&checksum:NULL;
    for(uint32_t k=0;k<chunks;k++){
        if(cancelled(f,ctx))return ECANCELED;
        unsigned char b[12],pattern[4];
        if(!within(p,ch,i->file_bytes)||(rc=read_exact(in,p,b,12)))return EINVAL;
        uint32_t type=u16(b),num=u32(b+4),size=u32(b+8);
        uint64_t extent=(uint64_t)num*block, payload=0;
        switch(type){
        case 0xcac1:if(!num)return EINVAL;payload=extent;break;
        case 0xcac2:if(!num)return EINVAL;payload=4;break;
        case 0xcac3:if(!num)return EINVAL;break;
        case 0xcac4:if(num||!crc)return EINVAL;payload=4;break;
        default:return ENOTSUP;
        }
        if(size<ch||(uint64_t)(size-ch)!=payload||!within(p,size,i->file_bytes)||!within(o,extent,i->logical_bytes))return EINVAL;
        if(type==0xcac1)rc=copy_range(in,out,p+ch,extent,o,crc,f,ctx);
        else if(type==0xcac2){rc=read_exact(in,p+ch,pattern,4);if(!rc)rc=fill_range(out,o,extent,pattern,crc,f,ctx);}
        else if(type==0xcac3)rc=fill_range(out,o,extent,NULL,crc,f,ctx);
        else {rc=read_exact(in,p+ch,pattern,4);if(!rc&&u32(pattern)!=(uint32_t)checksum)rc=EBADMSG;}
        if(rc)return rc;
        p+=size;o+=extent;
    }
    if(p!=i->file_bytes||o!=i->logical_bytes||(expected&&expected!=(uint32_t)checksum))return EBADMSG;
    return 0;
}
int rb_stage_partition(int source,int out,rb_cancel_fn f,void *ctx){
    int rc=empty_out(out);if(rc)return rc;
    if((rc=check_distinct(source,out)))return rc;
    ri_info i;if((rc=ri_inspect_fd(source,&i)))return rc;
    if(i.logical_bytes>MAX_PART)return EFBIG;
    if(i.format!=RI_EXT4&&i.format!=RI_EROFS&&i.format!=RI_SPARSE)return ENOTSUP;
    if(ftruncate(out,(off_t)i.logical_bytes))return errno;
    if(i.format==RI_SPARSE)rc=decode(source,out,&i,f,ctx);
    else rc=copy_range(source,out,0,i.file_bytes,0,NULL,f,ctx);
    ri_info raw;
    if(!rc){rc=ri_inspect_fd(out,&raw);if(!rc&&raw.format!=RI_EXT4&&raw.format!=RI_EROFS)rc=ENOTSUP;}
    if(!rc&&fsync(out))rc=errno;
    if(rc)rc=reset_failed_output(out,rc);
    return rc;
}

#define MAX_ARGS 64
static int path_ok(const char *p){
    if(!p||p[0]!='/'||!p[1]||strlen(p)>4096||strchr(p,','))return 0;
    for(size_t i=0;p[i];i++){
        unsigned char c=(unsigned char)p[i];if(c<32||c==127)return 0;
        if(c=='/'&&(p[i+1]=='/'||p[i+1]==0||
            (p[i+1]=='.'&&(p[i+2]=='/'||!p[i+2]))||
            (p[i+1]=='.'&&p[i+2]=='.'&&(p[i+3]=='/'||!p[i+3]))))return 0;
    }return 1;
}
void rb_free_argv(rb_argv *a){
    if(!a)return;
    for(int k=0;k<a->owned_count;k++)free(a->owned[k]);
    free(a->owned);free(a->argv);memset(a,0,sizeof *a);
}
static int add(rb_argv *a,const char *s){
    if(a->argc>=MAX_ARGS)return E2BIG;
    char *p=strdup(s);if(!p)return ENOMEM;
    a->owned[a->owned_count++]=p;a->argv[a->argc++]=p;a->argv[a->argc]=NULL;return 0;
}
static int pair(rb_argv *a,const char *k,const char *v){int e=add(a,k);return e?e:add(a,v);}
static int disk(rb_argv *a,const char *path,const char *id,int writable){
    size_t n=strlen(path)+128;char *spec=malloc(n);if(!spec)return ENOMEM;
    snprintf(spec,n,"file=%s,format=%s,if=none,id=%s,%s",path,writable?"qcow2":"raw",id,
             writable?"cache=writethrough":"readonly=on");
    int e=pair(a,"-drive",spec);free(spec);if(e)return e;
    char dev[96];snprintf(dev,sizeof dev,"virtio-blk-device,drive=%s,serial=%s",id,id);
    return pair(a,"-device",dev);
}
int rb_build_argv(const char *exe,const char *kernel,const char *ramdisk,
                  const char *system,const char *vendor,const char *data,
                  const char *serial,uint32_t memory,uint32_t vcpus,rb_argv *a){
    if(!a)return EINVAL;
    memset(a,0,sizeof *a);
    const char *paths[]={exe,kernel,ramdisk,system,data,serial,vendor};
    for(size_t k=0;k<7;k++){
        if(k==6&&!paths[k])continue;
        if(!path_ok(paths[k]))return EINVAL;
        for(size_t j=0;j<k;j++)if(!strcmp(paths[k],paths[j]))return EINVAL;
    }
    if(memory<1024||memory>2048||memory%256||vcpus<1||vcpus>2)return EINVAL;
    a->argv=calloc(MAX_ARGS+1,sizeof(char*));a->owned=calloc(MAX_ARGS,sizeof(char*));
    if(!a->argv||!a->owned){rb_free_argv(a);return ENOMEM;}
    char mem[16],cpus[16];snprintf(mem,sizeof mem,"%uM",memory);snprintf(cpus,sizeof cpus,"%u",vcpus);
    char *ser=malloc(strlen(serial)+6);int e=0;
    if(!ser){rb_free_argv(a);return ENOMEM;}sprintf(ser,"file:%s",serial);
#define A(s) do{if((e=add(a,s)))goto done;}while(0)
#define P(k,v) do{if((e=pair(a,k,v)))goto done;}while(0)
    A(exe);A("-no-user-config");P("-machine","virt,secure=off,virtualization=off");
    P("-accel","tcg,thread=single,tb-size=16");P("-cpu","cortex-a57");P("-m",mem);P("-smp",cpus);
    A("-nodefaults");P("-display","none");P("-monitor","none");P("-nic","none");P("-serial",ser);
    P("-kernel",kernel);P("-initrd",ramdisk);
    P("-append","console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init androidboot.hardware=runtimevirt");
    if((e=disk(a,system,"runtime-system",0)))goto done;
    if(vendor&&(e=disk(a,vendor,"runtime-vendor",0)))goto done;
    if((e=disk(a,data,"runtime-data",1)))goto done;
    A("-S");
done:
    free(ser);if(e)rb_free_argv(a);return e;
#undef A
#undef P
}
