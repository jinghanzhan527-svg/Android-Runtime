#define _POSIX_C_SOURCE 200809L
#include "RuntimeVMConfig.h"
#include <assert.h>
#include <stdbool.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>

static const char *value(const rv_argv *a,const char *key){
    for(int i=1;i<a->argc-1;i++)if(!strcmp(a->argv[i],key))return a->argv[i+1];
    return NULL;
}
static int has(const rv_argv *a,const char *v){
    for(int i=0;i<a->argc;i++)if(!strcmp(a->argv[i],v))return 1;
    return 0;
}
int main(void){
    rv_config c={1,RV_CPU_A57,1,512,RV_BOOT_LINUX_INITRAMFS,0,0};
    rv_argv a={0};
    assert(rv_validate_config(&c)==0);
    assert(rv_build_argv(&c,"/app","/assets/linux.Image","/assets/init.cpio.gz",NULL,"/logs/serial.log",&a)==0);
    assert(!strcmp(value(&a,"-cpu"),"cortex-a57"));
    assert(!strcmp(value(&a,"-m"),"512M"));
    assert(!strcmp(value(&a,"-smp"),"1"));
    assert(!strcmp(value(&a,"-accel"),"tcg,thread=single,tb-size=16"));
    assert(!strcmp(value(&a,"-nic"),"none")&&has(&a,"-S"));
    assert(!value(&a,"-drive")&&a.argv[a.argc]==NULL);
    assert(!strcmp(value(&a,"-initrd"),"/assets/init.cpio.gz"));
    /* QEMU may reorder pointers: freeing remains correct regardless. */
    char *tmp=a.argv[0];a.argv[0]=a.argv[1];a.argv[1]=tmp;
    rv_free_argv(&a);assert(!a.argv&&!a.owned&&!a.argc);rv_free_argv(&a);

    c.attach_disk=1;c.vcpus=4;c.memory_mib=4096;c.cpu_model=RV_CPU_MAX_EXPERIMENTAL;c.verbose_boot=1;
    assert(rv_validate_config(&c)==0);
    assert(rv_build_argv(&c,"/app","/assets/Image","/assets/init", "/disk/my,cache=unsafe.qcow2","/logs/out",&a)==0);
    assert(!strcmp(value(&a,"-drive"),"file=/disk/my,,cache=unsafe.qcow2,format=qcow2,if=none,id=data0,cache=writethrough"));
    assert(!strcmp(value(&a,"-device"),"virtio-blk-device,drive=data0"));
    assert(!strcmp(value(&a,"-smp"),"4")&&!strcmp(value(&a,"-m"),"4096M")&&!strcmp(value(&a,"-cpu"),"max"));
    assert(strstr(value(&a,"-append"),"loglevel=8"));
    assert(!has(&a,"-enable-kvm")&&!has(&a,"-enable-hvf"));
    rv_free_argv(&a);
    assert(rv_build_argv(&c,"/app","/assets/Image","/assets/init",NULL,"/logs/out",&a)==EINVAL);
    assert(rv_build_argv(&c,"/app","/assets/Image",NULL,"/disk/id.qcow2","/logs/out",&a)==EINVAL);
    assert(rv_build_argv(&c,"/app","/assets/Image","/assets/init","../outside","/logs/out",&a)==EINVAL);
    assert(rv_build_argv(&c,"/app","/assets/Image","/assets/init","/disk/../out","/logs/out",&a)==EINVAL);
    assert(rv_build_argv(&c,"/app","/assets/Image","/assets/init","/disk/id","/logs/out,extra",&a)==EINVAL);
    assert(rv_build_argv(&c,"/app","/assets/Image","/assets/init","/disk/id","/logs/out\n",&a)==EINVAL);
    assert(rv_build_argv(&c,"/app","/assets/Image","/assets/init","/disk/id","/disk/id",&a)==EINVAL);
    assert(!a.argv&&!a.owned);

    c=(rv_config){1,RV_CPU_A57,1,128,RV_BOOT_ELF,0,0};
    assert(rv_build_argv(&c,"/app","/assets/guest.elf",NULL,NULL,"/logs/out",&a)==0);
    assert(!value(&a,"-initrd")&&!value(&a,"-append")&&!value(&a,"-drive"));
    assert(!strcmp(value(&a,"-m"),"128M"));
    rv_free_argv(&a);
    assert(rv_build_argv(&c,"/app","/assets/guest.elf","/assets/init",NULL,"/logs/out",&a)==EINVAL);
    c.cpu_model=0;assert(rv_validate_config(&c)==EINVAL);
    c.cpu_model=RV_CPU_A57;c.vcpus=0;assert(rv_validate_config(&c)==EINVAL);
    c.vcpus=5;assert(rv_validate_config(&c)==EINVAL);
    c.vcpus=1;c.memory_mib=127;assert(rv_validate_config(&c)==EINVAL);
    c.memory_mib=4097;assert(rv_validate_config(&c)==EINVAL);
    c.memory_mib=129;assert(rv_validate_config(&c)==EINVAL);
    c.memory_mib=128;c.boot_mode=RV_BOOT_LINUX_INITRAMFS;assert(rv_validate_config(&c)==EINVAL);
    c.memory_mib=256;c.version=2;assert(rv_validate_config(&c)==EINVAL);
    c.version=1;c.attach_disk=2;assert(rv_validate_config(&c)==EINVAL);
    c.attach_disk=0;c.verbose_boot=2;assert(rv_validate_config(&c)==EINVAL);

    unsigned accepted=0;
    for(unsigned cpu=0;cpu<4;cpu++)
      for(unsigned v=0;v<=5;v++)
        for(unsigned mem=0;mem<=4160;mem+=64) {
            c=(rv_config){1,cpu,v,mem,RV_BOOT_LINUX_INITRAMFS,0,0};
            int rc=rv_validate_config(&c);
            bool want=(cpu==1||cpu==2)&&v>=1&&v<=4&&mem>=256&&mem<=4096;
            assert((rc==0)==want);
            if(rc==0) accepted++;
        }
    printf("PASS: %u valid combinations, invalid combinations rejected, exact argv, comma escaping, pointer lifetime\n",accepted);
    return 0;
}
