#define _POSIX_C_SOURCE 200809L
#include "AndroidImage.h"
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
static void w16(uint8_t *p,uint16_t n){p[0]=(uint8_t)n;p[1]=(uint8_t)(n>>8);}
static void w32(uint8_t *p,uint32_t n){w16(p,(uint16_t)n);w16(p+2,(uint16_t)(n>>16));}
static void b64(uint8_t *p,uint64_t n){for(int j=7;j>=0;j--){p[j]=(uint8_t)n;n>>=8;}}
static void put(int fd,uint64_t off,const void *p,size_t n){assert(pwrite(fd,p,n,(off_t)off)==(ssize_t)n);}
static void reset(int fd,uint64_t n){assert(!ftruncate(fd,0));assert(!ftruncate(fd,(off_t)n));}
static void chunk(int fd,uint64_t pos,uint16_t type,uint32_t blocks,uint32_t bytes){
    uint8_t h[12]={0};w16(h,type);w32(h+4,blocks);w32(h+8,bytes);put(fd,pos,h,12);
}
static void sparse_header(int fd,uint32_t blocks,uint32_t chunks){
    uint8_t h[28]={0};w32(h,0xed26ff3a);w16(h+4,1);w16(h+8,28);w16(h+10,12);
    w32(h+12,4096);w32(h+16,blocks);w32(h+20,chunks);put(fd,0,h,28);
}
static void reject(int fd){ri_info i;assert(ri_inspect_fd(fd,&i)!=0);assert(!i.format);}
int main(void) {
    char path[]="/tmp/android-image-test-XXXXXX";int fd=mkstemp(path);assert(fd>=0);unlink(path);
    ri_info i;
    /* Synthetic modern boot image, not an Android system. */
    reset(fd,8192+16);uint8_t b[1584]={0};memcpy(b,"ANDROID!",8);
    w32(b+8,128);w32(b+12,16);w32(b+20,1580);w32(b+40,3);put(fd,0,b,1580);
    assert(!ri_inspect_fd(fd,&i));assert(i.format==RI_BOOT&&i.version==3&&i.kernel_offset==4096&&i.ramdisk_offset==8192);
    assert(!ri_validate_role(&i,RI_ROLE_BOOT)&&ri_validate_role(&i,RI_ROLE_SYSTEM));
    assert(lseek(fd,0,SEEK_CUR)==0);
    assert(!ftruncate(fd,8200));reject(fd);
    reset(fd,4096+32);memset(b,0,sizeof b);memcpy(b,"ANDROID!",8);
    w32(b+12,32);w32(b+20,1584);w32(b+40,4);put(fd,0,b,1584);
    assert(!ri_inspect_fd(fd,&i));assert(!ri_validate_role(&i,RI_ROLE_INIT_BOOT)&&ri_validate_role(&i,RI_ROLE_BOOT));
    w32(b+1580,32);put(fd,0,b,1584);reject(fd);
    assert(!ftruncate(fd,8192+32));assert(!ri_inspect_fd(fd,&i));assert(i.flags&RI_SIGNATURE_PRESENT);
    w32(b+40,2);put(fd,0,b,1584);assert(ri_inspect_fd(fd,&i)==ENOTSUP);
    /* Vendor boot v3 and v4 ramdisk/DTB/table/bootconfig. */
    uint8_t v[2128]={0};memcpy(v,"VNDRBOOT",8);w32(v+8,3);w32(v+12,4096);
    w32(v+24,64);w32(v+2096,2112);w32(v+2100,16);
    reset(fd,8192+16);put(fd,0,v,2112);
    assert(!ri_inspect_fd(fd,&i));assert(i.format==RI_VENDOR_BOOT&&i.dtb_offset==8192);
    assert(!ri_validate_role(&i,RI_ROLE_VENDOR_BOOT));
    w32(v+8,4);w32(v+2096,2128);w32(v+2112,108);w32(v+2116,1);w32(v+2120,108);w32(v+2124,8);
    reset(fd,16384+8);put(fd,0,v,2128);uint8_t table[108]={0};w32(table,64);put(fd,12288,table,108);
    assert(!ri_inspect_fd(fd,&i));w32(table+4,1);put(fd,12288,table,108);reject(fd);
    w32(v+2116,0xffffffff);put(fd,0,v,2128);reject(fd);
    /* Sparse RAW, FILL, DONT_CARE and CRC chunk. */
    reset(fd,28+12+4096+16+12+16);sparse_header(fd,3,4);
    chunk(fd,28,0xcac1,1,4108);chunk(fd,4136,0xcac2,1,16);
    chunk(fd,4152,0xcac3,1,12);chunk(fd,4164,0xcac4,0,16);
    assert(!ri_inspect_fd(fd,&i));assert(i.format==RI_SPARSE&&i.logical_bytes==12288&&i.chunk_count==4);
    assert(i.flags&RI_CHECKSUM_PRESENT);assert(!ri_validate_role(&i,RI_ROLE_SYSTEM));
    chunk(fd,4136,0xcac2,2,16);reject(fd);
    chunk(fd,4136,0xcac2,1,16);chunk(fd,4164,0xcac4,1,16);reject(fd);
    chunk(fd,4164,0xcac4,0,16);assert(!ftruncate(fd,4179));reject(fd);
    reset(fd,40);sparse_header(fd,0xffffffff,1);chunk(fd,28,0xcac3,0xffffffff,12);
    assert(ri_inspect_fd(fd,&i)==EFBIG);
    reset(fd,40);sparse_header(fd,1,1);chunk(fd,28,0xcac3,1,12);
    assert(!ri_inspect_fd(fd,&i));assert(!ftruncate(fd,41));reject(fd);
    /* Filesystem detection is magic-only, not filesystem validation. */
    reset(fd,4096);uint8_t magic[4]={0x53,0xef};put(fd,1080,magic,2);
    assert(!ri_inspect_fd(fd,&i));assert(i.format==RI_EXT4&&!ri_validate_role(&i,RI_ROLE_VENDOR));
    assert(ri_validate_role(&i,RI_ROLE_SUPER)==ENOTSUP);
    reset(fd,4096);w32(magic,0xe0f5e1e2);put(fd,1024,magic,4);
    assert(!ri_inspect_fd(fd,&i));assert(i.format==RI_EROFS);
    /* AVB header checks only: bounds of authentication and auxiliary blocks. */
    reset(fd,384);uint8_t a[256]={0};memcpy(a,"AVB0",4);a[7]=1;b64(a+12,64);b64(a+20,64);
    b64(a+48,32);b64(a+56,32);b64(a+64,0);b64(a+72,64);put(fd,0,a,256);
    assert(!ri_inspect_fd(fd,&i));assert(i.format==RI_VBMETA&&i.flags&RI_SIGNATURE_PRESENT);
    b64(a+72,65);put(fd,0,a,256);reject(fd);
    reset(fd,4096);reject(fd);
    reset(fd,32ull*1024*1024*1024+1);assert(ri_inspect_fd(fd,&i)==EFBIG);
    close(fd);
    int p[2];assert(!pipe(p));assert(ri_inspect_fd(p[0],&i)==EINVAL);close(p[0]);close(p[1]);
    puts("PASS: boot v3/v4, init_boot, vendor_boot v3/v4, sparse chunks, ext4/EROFS signatures, AVB bounds, role checks and malformed/oversized files");
}
