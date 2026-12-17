#define _POSIX_C_SOURCE 200809L
#include "RuntimeVMConfig.h"
#include <errno.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { RV_MAX_ARGS=48, RV_PATH_MAX=4096 };

int rv_validate_config(const rv_config *c) {
    if(!c||c->version!=1)return EINVAL;
    if(c->cpu_model!=RV_CPU_A57&&c->cpu_model!=RV_CPU_MAX_EXPERIMENTAL)return EINVAL;
    if(c->vcpus<1||c->vcpus>4)return EINVAL;
    if(c->memory_mib<128||c->memory_mib>4096||c->memory_mib%64)return EINVAL;
    if(c->attach_disk>1||c->verbose_boot>1)return EINVAL;
    if(c->boot_mode==RV_BOOT_ELF) {
        if(c->attach_disk||c->verbose_boot)return EINVAL;
    } else if(c->boot_mode==RV_BOOT_LINUX_INITRAMFS) {
        if(c->memory_mib<256)return EINVAL;
    } else return EINVAL;
    return 0;
}

static bool path_ok(const char *p) {
    if(!p||p[0]!='/'||!p[1])return false;
    size_t n=strnlen(p,RV_PATH_MAX+1);
    if(n>RV_PATH_MAX||p[n-1]=='/')return false;
    for(size_t i=0;i<n;i++) {
        unsigned char ch=(unsigned char)p[i];
        if(ch<32||ch==127)return false;
        if(p[i]=='/'&&(p[i+1]=='/'||
            (p[i+1]=='.'&&(p[i+2]=='/'||p[i+2]=='\0'))||
            (p[i+1]=='.'&&p[i+2]=='.'&&(p[i+3]=='/'||p[i+3]=='\0'))))return false;
    }
    return true;
}

void rv_free_argv(rv_argv *a) {
    if(!a)return;
    for(int i=0;i<a->owned_count;i++)free(a->owned[i]);
    free(a->owned);free(a->argv);
    memset(a,0,sizeof(*a));
}
static int add(rv_argv *a,const char *s) {
    if(a->argc>=RV_MAX_ARGS)return E2BIG;
    char *p=strdup(s);if(!p)return ENOMEM;
    a->owned[a->owned_count++]=p;
    a->argv[a->argc++]=p;
    a->argv[a->argc]=NULL;
    return 0;
}
static int pair(rv_argv *a,const char *k,const char *v) {
    int e=add(a,k);return e?e:add(a,v);
}

/* QEMU's documented -drive key/value syntax doubles a literal comma in
 * filenames. Paths must be absolute; format is never sniffed. No shell.
 */
static int disk_spec(const char *path,char **result) {
    static const char prefix[]="file=";
    static const char suffix[]=",format=qcow2,if=none,id=data0,cache=writethrough";
    size_t n=strlen(path);
    char *out=malloc(sizeof(prefix)+2*n+sizeof(suffix));if(!out)return ENOMEM;
    char *p=out;memcpy(p,prefix,sizeof(prefix)-1);p+=sizeof(prefix)-1;
    for(size_t i=0;i<n;i++) {if(path[i]==',')*p++=',';*p++=path[i];}
    memcpy(p,suffix,sizeof(suffix));*result=out;return 0;
}

int rv_build_argv(const rv_config *c,const char *exe,const char *kernel,
                  const char *initrd,const char *disk,const char *serial,rv_argv *out) {
    if(!out)return EINVAL;
    memset(out,0,sizeof(*out));
    int e=rv_validate_config(c);
    if(e)return e;
    if(!path_ok(exe)||!path_ok(kernel)||!path_ok(serial))return EINVAL;
    /* File serial backend remains compatible with the validated probe; to
       avoid ambiguous chardev option parsing, comma in its path is rejected. */
    if(strchr(serial,','))return EINVAL;
    bool linux_boot=c->boot_mode==RV_BOOT_LINUX_INITRAMFS;
    if(linux_boot ? !path_ok(initrd) : initrd!=NULL)return EINVAL;
    if(c->attach_disk ? !path_ok(disk) : disk!=NULL)return EINVAL;
    if(!strcmp(serial,kernel)||!strcmp(serial,exe)||
       (initrd&&!strcmp(serial,initrd))||(disk&&!strcmp(serial,disk))||
       (disk&&!strcmp(disk,kernel))||(disk&&initrd&&!strcmp(disk,initrd)))return EINVAL;
    out->argv=calloc(RV_MAX_ARGS+1,sizeof(char*));
    out->owned=calloc(RV_MAX_ARGS,sizeof(char*));
    if(!out->argv||!out->owned){rv_free_argv(out);return ENOMEM;}
    char mem[16],cpu_count[16];
    snprintf(mem,sizeof(mem),"%uM",c->memory_mib);
    snprintf(cpu_count,sizeof(cpu_count),"%u",c->vcpus);
    char *ser=malloc(strlen(serial)+6),*drive=NULL;
    if(!ser){e=ENOMEM;goto fail;}
    sprintf(ser,"file:%s",serial);
    if(c->attach_disk&&(e=disk_spec(disk,&drive)))goto fail;
#define ARG(s) do {if((e=add(out,(s))))goto fail;} while(0)
#define PAIR(k,v) do {if((e=pair(out,(k),(v))))goto fail;} while(0)
    ARG(exe);
    ARG("-no-user-config");
    PAIR("-machine","virt,secure=off,virtualization=off");
    PAIR("-accel","tcg,thread=single,tb-size=16");
    PAIR("-cpu",c->cpu_model==RV_CPU_A57?"cortex-a57":"max");
    PAIR("-m",mem);PAIR("-smp",cpu_count);
    ARG("-nodefaults");PAIR("-display","none");PAIR("-monitor","none");PAIR("-nic","none");
    PAIR("-serial",ser);
    PAIR("-kernel",kernel);
    if(linux_boot) {
        PAIR("-initrd",initrd);
        PAIR("-append",c->verbose_boot?
             "console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init nokaslr loglevel=8":
             "console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init nokaslr loglevel=5");
    }
    if(c->attach_disk) {
        PAIR("-drive",drive);PAIR("-device","virtio-blk-device,drive=data0");
    }
    ARG("-S");
#undef PAIR
#undef ARG
    free(drive);free(ser);return 0;
fail:
    free(drive);free(ser);rv_free_argv(out);return e;
}
