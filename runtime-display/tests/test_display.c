#include "RuntimeDisplay.h"
#include <assert.h>
#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
static atomic_int done;
static void *produce(void *p){
    rdf_mailbox *m=p;
    uint8_t b[64*32*4];
    for(unsigned i=1;i<=500;i++){
        memset(b,(int)(i%251),sizeof b);
        assert(!rdf_submit(m,64,32,64*4,RDF_BGRX8888,b,sizeof b));
        memset(b,0,sizeof b); /* source is never retained */
    }
    done=1;return NULL;
}
int main(void){
    rdf_mailbox *m=rdf_create();assert(m);rdf_frame f;
    uint8_t buf[64*32*4];assert(rdf_read(m,0,&f,buf,sizeof buf)==EAGAIN);
    const uint8_t bgrx[]={3,2,1,0,6,5,4,0,99,99,99,99,9,8,7,0,12,11,10,0};
    assert(!rdf_submit(m,2,2,12,RDF_BGRX8888,bgrx,sizeof bgrx));
    assert(rdf_read(m,0,&f,NULL,0)==ENOSPC&&f.data_bytes==16&&f.row_bytes==8);
    assert(!rdf_read(m,0,&f,buf,sizeof buf));
    const uint8_t expected[]={3,2,1,255,6,5,4,255,9,8,7,255,12,11,10,255};
    assert(!memcmp(buf,expected,16));
    uint64_t seq=f.sequence;assert(rdf_read(m,seq,&f,buf,sizeof buf)==EAGAIN);
    const uint8_t rgbx[]={1,2,3,0};
    assert(!rdf_submit(m,1,1,4,RDF_RGBX8888,rgbx,4));
    assert(!rdf_read(m,seq,&f,buf,sizeof buf)&&!memcmp(buf,expected,4));
    const uint8_t rgb565[]={0,0xf8,0xe0,7,0x1f,0};
    assert(!rdf_submit(m,3,1,6,RDF_RGB565_LE,rgb565,6));
    assert(!rdf_read(m,0,&f,buf,sizeof buf));
    const uint8_t primary[]={0,0,255,255,0,255,0,255,255,0,0,255};
    assert(!memcmp(buf,primary,12));
    assert(rdf_submit(m,0,1,4,RDF_BGRX8888,bgrx,20)==EINVAL);
    assert(rdf_submit(m,RDF_MAX_WIDTH+1,1,4,RDF_BGRX8888,bgrx,20)==EINVAL);
    assert(rdf_submit(m,1,1,4,999,bgrx,20)==ENOTSUP);
    assert(rdf_submit(m,2,2,7,RDF_BGRX8888,bgrx,20)==EINVAL);
    assert(rdf_submit(m,2,2,12,RDF_BGRX8888,bgrx,19)==EINVAL);
    assert(rdf_submit(m,1,2,UINT32_MAX,RDF_BGRX8888,bgrx,20)==EINVAL);
    assert(!rdf_clear(m));assert(!rdf_read(m,0,&f,NULL,0)&&!f.data_bytes);
    pthread_t t;assert(!pthread_create(&t,NULL,produce,m));seq=f.sequence;
    while(!done){
        int rc=rdf_read(m,seq,&f,buf,sizeof buf);assert(rc==0||rc==EAGAIN);
        if(!rc){assert(f.width==64&&f.height==32);seq=f.sequence;
            for(size_t i=0;i<f.data_bytes;i+=4)assert(buf[i]==buf[0]&&buf[i+1]==buf[0]&&buf[i+2]==buf[0]&&buf[i+3]==255);
        }
    }
    assert(!pthread_join(t,NULL));
    assert(!rdf_test_pattern(m));
    assert(rdf_read(m,0,&f,NULL,0)==ENOSPC&&f.width==320&&f.height==180);
    rdf_destroy(m);
    puts("PASS: BGRX/RGBX/RGB565, opaque BGRA, padding, size/stride validation, reset, coherent concurrent frames and test pattern");
}
