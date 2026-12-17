#define _POSIX_C_SOURCE 200809L
#include "RuntimeDiagnostics.h"
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

typedef struct {
    rlog_record meta;
    uint8_t bytes[RLOG_LINE_CAP];
} stored_line;
struct rlog_reader {
    char *path;
    int identified;
    dev_t dev;
    ino_t ino;
    rlog_snapshot view;
    uint64_t next_seq;
    size_t head, fragment_len;
    int fragment_overflow;
    uint8_t fragment[RLOG_LINE_CAP];
    stored_line history[RLOG_HISTORY_CAP];
};
rlog_reader *rlog_create(const char *path) {
    if (!path || !path[0]) { errno=EINVAL; return NULL; }
    rlog_reader *r=calloc(1,sizeof *r);
    if (!r) return NULL;
    r->path=strdup(path);
    if (!r->path) { free(r); return NULL; }
    r->view.generation=1;
    return r;
}
void rlog_destroy(rlog_reader *r) {
    if (r) { free(r->path); free(r); }
}
static uint32_t marker(const uint8_t *s,size_t n) {
#define MATCH(lit) (n==sizeof(lit)-1 && memcmp(s,lit,sizeof(lit)-1)==0)
    if (MATCH("RUNTIME_ARM64_TCI_OK")) return RLOG_ARM64_OK;
    if (MATCH("RUNTIME_ARM64_TCI_FAIL")) return RLOG_ARM64_FAIL;
    if (MATCH("RUNTIME_LINUX_USERSPACE_OK")) return RLOG_LINUX_OK;
    if (MATCH("RUNTIME_LINUX_USERSPACE_FAIL")) return RLOG_LINUX_FAIL;
    if (MATCH("RUNTIME_DISK_WRITE_OK")) return RLOG_DISK_OK;
    if (MATCH("RUNTIME_DISK_WRITE_FAIL")) return RLOG_DISK_FAIL;
    /* Reserved for explicit future guest instrumentation. Text is
     * evidence of an observed marker, not a trusted attestation. */
    if (MATCH("RUNTIME_ANDROID_BOOT_COMPLETED")) return RLOG_ANDROID_MARKER;
#undef MATCH
    static const char panic[]="Kernel panic - not syncing:";
    /* Linux may prefix a timestamp; recognize the conventional diagnostic
     * text anywhere in a complete line, without claiming its authenticity. */
    for(size_t i=0;i+sizeof(panic)-1<=n;i++)
        if(!memcmp(s+i,panic,sizeof(panic)-1)) return RLOG_KERNEL_PANIC;
    return 0;
}
static void emit(rlog_reader *r,uint32_t flags) {
    size_t n=r->fragment_len;
    if (n && r->fragment[n-1]=='\r' && !r->fragment_overflow) n--;
    if (r->fragment_overflow) flags|=RLOG_TRUNCATED;
    if (!flags) r->view.markers|=marker(r->fragment,n);
    size_t slot=(r->head+r->view.count)%RLOG_HISTORY_CAP;
    if (r->view.count==RLOG_HISTORY_CAP) {
        slot=r->head; r->head=(r->head+1)%RLOG_HISTORY_CAP; r->view.dropped++;
    } else r->view.count++;
    stored_line *line=&r->history[slot];
    line->meta=(rlog_record){++r->next_seq,r->view.generation,(uint32_t)n,flags};
    memcpy(line->bytes,r->fragment,n);
    r->fragment_len=0; r->fragment_overflow=0;
}
static void consume(rlog_reader *r,const uint8_t *bytes,size_t n) {
    for(size_t i=0;i<n;i++) {
        if(bytes[i]=='\n') emit(r,0);
        else if(r->fragment_len<RLOG_LINE_CAP) {
            r->fragment[r->fragment_len++]=bytes[i];
        } else r->fragment_overflow=1;
    }
}
static int fail(rlog_reader *r,int error) {
    r->view.io_error=error; r->view.backlog=0; return error;
}
static void discontinuity(rlog_reader *r) {
    r->view.generation++; r->view.discontinuities++;
    r->view.dropped+=r->view.count; r->view.count=0;
    r->view.markers=0; r->view.offset=0; r->head=0;
    r->fragment_len=0; r->fragment_overflow=0;
}
int rlog_poll(rlog_reader *r,int terminal) {
    if(!r) return EINVAL;
    if(r->view.finished) return 0;
    int fd=open(r->path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK);
    if(fd<0) return fail(r,errno);
    struct stat st;
    if(fstat(fd,&st)<0) { int e=errno; close(fd); return fail(r,e); }
    if(!S_ISREG(st.st_mode) || st.st_size<0) { close(fd); return fail(r,EINVAL); }
    if(!r->identified) { r->identified=1; r->dev=st.st_dev; r->ino=st.st_ino; }
    else if(r->dev!=st.st_dev || r->ino!=st.st_ino) {
        close(fd); return fail(r,ESTALE); /* new file is never this launch's log */
    }
    if((uint64_t)st.st_size<r->view.offset) discontinuity(r);
    r->view.observed_size=(uint64_t)st.st_size;
    r->view.size_warning=r->view.observed_size>=RLOG_SIZE_WARNING;
    r->view.io_error=0;
    uint8_t buf[4096];
    size_t remaining=RLOG_POLL_CAP;
    while(remaining) {
        size_t want=remaining<sizeof buf?remaining:sizeof buf;
        ssize_t got=pread(fd,buf,want,(off_t)r->view.offset);
        if(got<0) {
            if(errno==EINTR) continue;
            int e=errno; close(fd); return fail(r,e);
        }
        if(!got) break;
        consume(r,buf,(size_t)got);
        r->view.offset+=(uint64_t)got; remaining-=(size_t)got;
    }
    if(fstat(fd,&st)<0) { int e=errno; close(fd); return fail(r,e); }
    close(fd);
    if(st.st_size<0) return fail(r,EINVAL);
    r->view.observed_size=(uint64_t)st.st_size;
    r->view.size_warning=r->view.observed_size>=RLOG_SIZE_WARNING;
    if(r->view.observed_size<r->view.offset) {
        discontinuity(r); r->view.backlog=1; return 0;
    }
    r->view.backlog=r->view.observed_size>r->view.offset;
    if(terminal && !r->view.backlog) {
        if(r->fragment_len || r->fragment_overflow) emit(r,RLOG_PARTIAL);
        r->view.finished=1;
    }
    return 0;
}
rlog_snapshot rlog_read(const rlog_reader *r) {
    return r?r->view:(rlog_snapshot){.io_error=EINVAL};
}
int rlog_copy(const rlog_reader *r,size_t index,rlog_record *meta,
              uint8_t *buffer,size_t capacity) {
    if(!r||!meta||!buffer||capacity<RLOG_LINE_CAP) return EINVAL;
    if(index>=r->view.count) return ENOENT;
    const stored_line *line=&r->history[(r->head+index)%RLOG_HISTORY_CAP];
    *meta=line->meta;
    memcpy(buffer,line->bytes,line->meta.length);
    return 0;
}
