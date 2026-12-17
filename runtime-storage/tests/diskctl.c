#define _POSIX_C_SOURCE 200809L
#include "RuntimeDisk.h"
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc,char **argv) {
    if(argc<4||argc>5){fprintf(stderr,"usage: diskctl create DIR NAME BYTES | diskctl info DIR NAME\n");return 2;}
    int fd=open(argv[2],O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
    if(fd<0){perror("directory");return 1;}
    int e=0;
    if(!strcmp(argv[1],"create")&&argc==5){
        char *end=NULL;errno=0;
        uint64_t size=strtoull(argv[4],&end,10);
        if(errno||!end||*end||end==argv[4]||argv[4][0]<'0'||argv[4][0]>'9')e=EINVAL;
        else e=rdisk_create_at(fd,argv[3],size);
    }else if(!strcmp(argv[1],"info")&&argc==4){
        rdisk_info info;e=rdisk_inspect_at(fd,argv[3],&info);
        if(!e)printf("{\"virtual_bytes\":%" PRIu64 ",\"file_bytes\":%" PRIu64 ",\"allocated_bytes\":%" PRIu64 ",\"cluster_bytes\":%" PRIu32 "}\n",info.virtual_bytes,info.file_bytes,info.allocated_bytes,info.cluster_bytes);
    }else e=EINVAL;
    close(fd);
    if(e){fprintf(stderr,"disk operation failed: %s (%d)\n",strerror(e),e);return 1;}
    return 0;
}
