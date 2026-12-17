#define _POSIX_C_SOURCE 200809L
#include "AndroidVirtBoot.h"
#include "AndroidImage.h"
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <zlib.h>
static int temp(void){char p[]="/tmp/rb-XXXXXX";int fd=mkstemp(p);assert(fd>=0);unlink(p);return fd;}
static void w16(uint8_t *p,uint16_t n){p[0]=n;p[1]=n>>8;}
static void w32(uint8_t *p,uint32_t n){w16(p,n);w16(p+2,n>>16);}
static void put(int fd,uint64_t off,const void *p,size_t n){assert(pwrite(fd,p,n,(off_t)off)==(ssize_t)n);}
static void boot(int fd,int kernel,int rd){
    uint8_t h[1584]={0},k[64]={0};memcpy(h,"ANDROID!",8);w32(h+8,kernel?64:0);
    w32(h+12,rd?6:0);w32(h+20,1584);w32(h+40,4);
    assert(!ftruncate(fd,0));assert(!ftruncate(fd,rd?(kernel?8198:4102):4160));
    put(fd,0,h,sizeof h);if(kernel){w32(k+56,0x644d5241);put(fd,4096,k,sizeof k);}
    if(rd)put(fd,kernel?8192:4096,"070701",6);
}
static void chunk(int fd,int offset,uint16_t type,uint32_t count,uint32_t size){
    uint8_t h[12]={0};w16(h,type);w32(h+4,count);w32(h+8,size);put(fd,offset,h,sizeof h);
}
static int stop(void *unused){(void)unused;return 1;}
int main(void){
    int b=temp(),i=temp(),k=temp(),r=temp(),sp=temp(),out=temp();
    boot(b,1,1);assert(!rb_extract(b,-1,k,r,NULL,NULL));
    char bytes[64];assert(pread(k,bytes,64,0)==64&&!memcmp(bytes+56,"ARMd",4));
    assert(pread(r,bytes,6,0)==6&&!memcmp(bytes,"070701",6));
    assert(rb_extract(b,-1,k,r,NULL,NULL)==EINVAL);
    assert(!ftruncate(k,0));assert(!ftruncate(r,0));
    boot(i,0,1);assert(rb_extract(b,i,k,r,NULL,NULL)==EINVAL);
    boot(b,1,0);assert(!rb_extract(b,i,k,r,NULL,NULL));
    assert(!ftruncate(k,0));assert(!ftruncate(r,0));
    assert(rb_extract(b,i,k,r,stop,NULL)==ECANCELED);assert(lseek(k,0,SEEK_END)==0);
    /* Sparse image whose expanded bytes have a synthetic ext4 signature. */
    uint8_t h[28]={0},raw[4096]={0},fill[4096],zero[4096]={0},pattern[4]={1,2,3,4};
    raw[1080]=0x53;raw[1081]=0xef;
    for(size_t j=0;j<sizeof fill;j+=4)memcpy(fill+j,pattern,4);
    uLong crc=crc32(0L,Z_NULL,0);crc=crc32(crc,raw,sizeof raw);crc=crc32(crc,fill,sizeof fill);crc=crc32(crc,zero,sizeof zero);
    w32(h,0xed26ff3a);w16(h+4,1);w16(h+8,28);w16(h+10,12);w32(h+12,4096);w32(h+16,3);w32(h+20,4);w32(h+24,(uint32_t)crc);
    assert(!ftruncate(sp,4180));put(sp,0,h,28);
    chunk(sp,28,0xcac1,1,4108);put(sp,40,raw,4096);
    chunk(sp,4136,0xcac2,1,16);put(sp,4148,pattern,4);
    chunk(sp,4152,0xcac3,1,12);chunk(sp,4164,0xcac4,0,16);
    uint8_t c[4];w32(c,(uint32_t)crc);put(sp,4176,c,4);
    assert(!rb_stage_partition(sp,out,NULL,NULL));assert(lseek(out,0,SEEK_END)==12288);
    uint8_t actual[4096];assert(pread(out,actual,4096,4096)==4096&&!memcmp(actual,fill,4096));
    assert(pread(out,actual,4096,8192)==4096&&!memcmp(actual,zero,4096));
    assert(!ftruncate(out,0));c[0]^=1;put(sp,4176,c,4);
    assert(rb_stage_partition(sp,out,NULL,NULL)==EBADMSG&&lseek(out,0,SEEK_END)==0);
    c[0]^=1;put(sp,4176,c,4);
    assert(rb_stage_partition(sp,out,stop,NULL)==ECANCELED&&lseek(out,0,SEEK_END)==0);
    assert(rb_stage_partition(sp,sp,NULL,NULL)==EINVAL);
    assert(!rb_stage_partition(sp,out,NULL,NULL));
    int rawcopy=temp();assert(!rb_stage_partition(out,rawcopy,NULL,NULL));
    assert(pread(rawcopy,actual,4096,4096)==4096&&!memcmp(actual,fill,4096));
    rb_argv a={0};
    assert(!rb_build_argv("/app/runtime","/boot/Image","/boot/initrd","/vm/system.raw","/vm/vendor.raw",
                        "/vm/data.qcow2","/logs/serial",1024,1,&a));
    int ro=0,rw=0,cmd=0;
    for(int j=0;j<a.argc;j++){
        if(strstr(a.argv[j],"format=raw")&&strstr(a.argv[j],"readonly=on"))ro++;
        if(strstr(a.argv[j],"format=qcow2")&&strstr(a.argv[j],"cache=writethrough"))rw++;
        if(strstr(a.argv[j],"androidboot.hardware=runtimevirt"))cmd++;
        assert(!strstr(a.argv[j],"verifiedbootstate")&&!strstr(a.argv[j],"veritymode"));
    }
    assert(ro==2&&rw==1&&cmd==1&&!strcmp(a.argv[a.argc-1],"-S"));
    rb_free_argv(&a);
    assert(rb_build_argv("/app/runtime","/boot/Image","/boot/initrd","/vm/sys,tem.raw",NULL,
                        "/vm/data.qcow2","/logs/serial",1024,1,&a)==EINVAL);
    assert(rb_build_argv("/app/runtime","/boot/Image","/boot/initrd","/vm/system.raw",NULL,
                        "/vm/system.raw","/logs/serial",1024,1,&a)==EINVAL);
    close(b);close(i);close(k);close(r);close(sp);close(out);close(rawcopy);
    puts("PASS: kernel/ramdisk extraction, split init_boot, sparse RAW/FILL/zero/CRC decoding, CRC rejection, cancellation, raw copy and read-only QEMU launch arguments");
}
