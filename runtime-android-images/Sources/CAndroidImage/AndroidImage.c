#define _POSIX_C_SOURCE 200809L
#include "AndroidImage.h"
#include <errno.h>
#include <stddef.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#define MAX_FILE (UINT64_C(32)*1024*1024*1024)
#define MAX_LOGICAL (UINT64_C(64)*1024*1024*1024)
#define MAX_CHUNKS 1000000u
static uint16_t le16(const uint8_t *p) {return (uint16_t)(p[0]|(uint16_t)p[1]<<8);}
static uint32_t le32(const uint8_t *p) {return le16(p)|(uint32_t)le16(p+2)<<16;}
static uint64_t be64(const uint8_t *p) {
    uint64_t n=0;for(int i=0;i<8;i++)n=(n<<8)|p[i];return n;
}
static int range(uint64_t off,uint64_t n,uint64_t total) {return off<=total && n<=total-off;}
static uint64_t aligned(uint64_t n,uint32_t page) {return (n+page-1)/page*page;}
static int read_at(int fd,uint64_t offset,uint8_t *buf,size_t size,uint64_t total) {
    if(!range(offset,size,total))return EINVAL;
    while(size) {
        ssize_t n=pread(fd,buf,size,(off_t)offset);
        if(n<0){if(errno==EINTR)continue;return errno;}
        if(!n)return EINVAL;
        offset+=(uint64_t)n;buf+=n;size-=(size_t)n;
    }
    return 0;
}
static int sparse(int fd,const uint8_t *h,ri_info *i) {
    uint64_t n=i->file_bytes;
    uint32_t block=le32(h+12),blocks=le32(h+16),chunks=le32(h+20);
    uint32_t fh=le16(h+8),ch=le16(h+10);
    if(le16(h+4)!=1 || le16(h+6)!=0)return ENOTSUP;
    if(fh<28||ch<12||!block||block%4||!blocks||!chunks)return EINVAL;
    uint64_t logical=(uint64_t)block*blocks;
    if(logical>MAX_LOGICAL || chunks>MAX_CHUNKS)return EFBIG;
    if(fh>n || chunks>(n-fh)/ch)return EINVAL;
    uint64_t pos=fh,out=0;
    uint32_t flags=le32(h+24)?RI_CHECKSUM_PRESENT:0;
    for(uint32_t k=0;k<chunks;k++) {
        uint8_t b[12];int rc=read_at(fd,pos,b,sizeof b,n);if(rc)return rc;
        uint32_t type=le16(b),num=le32(b+4),bytes=le32(b+8);
        uint64_t extent=(uint64_t)num*block,payload=0;
        if(type==0xcac1){if(!num)return EINVAL;payload=extent;}
        else if(type==0xcac2){if(!num)return EINVAL;payload=4;}
        else if(type==0xcac3){if(!num)return EINVAL;}
        else if(type==0xcac4){if(num)return EINVAL;payload=4;flags|=RI_CHECKSUM_PRESENT;}
        else return ENOTSUP;
        if(bytes<ch || (uint64_t)(bytes-ch)!=payload ||
           !range(pos,bytes,n) || !range(out,extent,logical))return EINVAL;
        pos+=bytes;out+=extent;
    }
    if(pos!=n||out!=logical)return EINVAL;
    i->format=RI_SPARSE;i->version=1;i->logical_bytes=logical;
    i->block_size=block;i->chunk_count=chunks;i->flags=flags;
    return 0;
}
static int boot(int fd,const uint8_t *h,ri_info *i) {
    uint32_t v=le32(h+40);
    if(v!=3&&v!=4)return ENOTSUP;
    uint32_t hs=v==3?1580:1584;
    if(le32(h+20)!=hs||i->file_bytes<4096)return EINVAL;
    uint8_t full[1584];
    int rc=read_at(fd,0,full,hs,i->file_bytes);if(rc)return rc;
    uint64_t k=le32(h+8),r=le32(h+12),ko=4096,ro=aligned(ko+k,4096);
    if((!k&&!r)||!range(ko,k,i->file_bytes) ||
        (r&&!range(ro,r,i->file_bytes)))return EINVAL;
    uint32_t sig=v==4?le32(full+1580):0;
    if(sig&&!range(aligned(ro+r,4096),sig,i->file_bytes))return EINVAL;
    i->format=RI_BOOT;i->version=v;i->block_size=4096;
    i->kernel_offset=ko;i->kernel_bytes=k;i->ramdisk_offset=ro;i->ramdisk_bytes=r;
    if(sig)i->flags|=RI_SIGNATURE_PRESENT;
    return 0;
}
static int vendor_boot(int fd,const uint8_t *h,ri_info *i) {
    uint32_t v=le32(h+8),page=le32(h+12);
    if(v!=3&&v!=4)return ENOTSUP;
    uint32_t hs=v==3?2112:2128;
    if(page<hs||page>65536||(page&(page-1))||i->file_bytes<page)return EINVAL;
    uint8_t full[2128];int rc=read_at(fd,0,full,hs,i->file_bytes);if(rc)return rc;
    if(le32(full+2096)!=hs)return EINVAL;
    uint64_t r=le32(full+24),d=le32(full+2100),ro=page,dt=aligned(ro+r,page);
    if((!r&&!d)||!range(ro,r,i->file_bytes)||(d&&!range(dt,d,i->file_bytes)))return EINVAL;
    if(v==4) {
        uint32_t size=le32(full+2112),count=le32(full+2116),entry=le32(full+2120),cfg=le32(full+2124);
        uint64_t to=aligned(dt+d,page),co=aligned(to+size,page);
        if(count>4096 || (count&&(entry<108||entry>4096)) ||
            (uint64_t)count*entry!=size || (size&&!range(to,size,i->file_bytes)) ||
            (cfg&&!range(co,cfg,i->file_bytes)))return EINVAL;
        for(uint32_t j=0;j<count;j++) {
            uint8_t rec[8];rc=read_at(fd,to+(uint64_t)j*entry,rec,8,i->file_bytes);if(rc)return rc;
            if(!range(le32(rec+4),le32(rec),r))return EINVAL;
        }
    }
    i->format=RI_VENDOR_BOOT;i->version=v;i->block_size=page;
    i->ramdisk_offset=ro;i->ramdisk_bytes=r;i->dtb_offset=dt;i->dtb_bytes=d;
    return 0;
}
static int vbmeta(int fd,ri_info *i) {
    uint8_t h[256];int rc=read_at(fd,0,h,sizeof h,i->file_bytes);if(rc)return rc;
    uint64_t auth=be64(h+12),aux=be64(h+20);
    if(!range(256,auth,i->file_bytes)||!range(256+auth,aux,i->file_bytes))return EINVAL;
    for(size_t x=32;x<=48;x+=16)if(!range(be64(h+x),be64(h+x+8),auth))return EINVAL;
    for(size_t x=64;x<=96;x+=16)if(!range(be64(h+x),be64(h+x+8),aux))return EINVAL;
    i->format=RI_VBMETA;i->version=((uint32_t)h[4]<<24)|((uint32_t)h[5]<<16)|((uint32_t)h[6]<<8)|h[7];
    if(be64(h+56))i->flags|=RI_SIGNATURE_PRESENT;
    return 0;
}
int ri_inspect_fd(int fd,ri_info *result) {
    if(!result)return EINVAL;
    memset(result,0,sizeof *result);
    struct stat st;
    if(fstat(fd,&st)<0)return errno;
    if(!S_ISREG(st.st_mode)||st.st_size<4)return EINVAL;
    uint64_t bytes=(uint64_t)st.st_size;
    if(bytes>MAX_FILE)return EFBIG;
    ri_info info={.file_bytes=bytes,.logical_bytes=bytes};
    uint8_t h[64]={0};
    int rc=read_at(fd,0,h,bytes<sizeof h?(size_t)bytes:sizeof h,bytes);
    if(rc)return rc;
    if(le32(h)==0xed26ff3a)rc=bytes<28?EINVAL:sparse(fd,h,&info);
    else if(bytes>=8&&!memcmp(h,"ANDROID!",8))rc=bytes<64?EINVAL:boot(fd,h,&info);
    else if(bytes>=8&&!memcmp(h,"VNDRBOOT",8))rc=bytes<64?EINVAL:vendor_boot(fd,h,&info);
    else if(!memcmp(h,"AVB0",4))rc=vbmeta(fd,&info);
    else {
        uint8_t sb[64];
        if(bytes<2048)return ENOTSUP;
        rc=read_at(fd,1024,sb,sizeof sb,bytes);
        if(!rc) {
            if(le32(sb)==0xe0f5e1e2)info.format=RI_EROFS;
            else if(le16(sb+56)==0xef53)info.format=RI_EXT4;
            else rc=ENOTSUP;
        }
    }
    if(rc)return rc;
    struct stat end;
    if(fstat(fd,&end)<0)return errno;
    if(end.st_size!=st.st_size)return ESTALE;
    *result=info;
    return 0;
}
int ri_validate_role(const ri_info *i,uint32_t role) {
    if(!i||!i->format)return EINVAL;
    switch(role) {
    case RI_ROLE_BOOT: return i->format==RI_BOOT&&i->kernel_bytes?0:EINVAL;
    case RI_ROLE_INIT_BOOT: return i->format==RI_BOOT&&i->version==4&&!i->kernel_bytes&&i->ramdisk_bytes?0:EINVAL;
    case RI_ROLE_VENDOR_BOOT: return i->format==RI_VENDOR_BOOT?0:EINVAL;
    case RI_ROLE_VBMETA: return i->format==RI_VBMETA?0:EINVAL;
    case RI_ROLE_SUPER: return i->format==RI_SPARSE?0:ENOTSUP;
    case RI_ROLE_SYSTEM: case RI_ROLE_VENDOR: case RI_ROLE_PRODUCT: case RI_ROLE_SYSTEM_EXT:
        return i->format==RI_SPARSE||i->format==RI_EXT4||i->format==RI_EROFS?0:EINVAL;
    default:return EINVAL;
    }
}
