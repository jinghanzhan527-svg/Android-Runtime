#include "RuntimeDisplay.h"
#include <errno.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
struct rdf_mailbox {
    pthread_mutex_t mutex;
    rdf_frame frame;
    uint8_t *pixels;
};
rdf_mailbox *rdf_create(void) {
    rdf_mailbox *m=calloc(1,sizeof *m);
    if(!m)return NULL;
    if(pthread_mutex_init(&m->mutex,NULL)){free(m);return NULL;}
    return m;
}
void rdf_destroy(rdf_mailbox *m) {
    if(m){free(m->pixels);pthread_mutex_destroy(&m->mutex);free(m);}
}
int rdf_submit(rdf_mailbox *m,uint32_t w,uint32_t h,uint32_t stride,
               uint32_t format,const uint8_t *src,size_t len) {
    if(!m||!src||!w||!h||w>RDF_MAX_WIDTH||h>RDF_MAX_HEIGHT)return EINVAL;
    uint32_t pixel=format==RDF_RGB565_LE?2:4;
    if(format!=RDF_BGRX8888&&format!=RDF_RGBX8888&&format!=RDF_RGB565_LE)return ENOTSUP;
    uint64_t needed=(uint64_t)(h-1)*stride+(uint64_t)w*pixel;
    if(stride<w*pixel||needed>len)return EINVAL;
    size_t row=(size_t)w*4,size=row*h;
    uint8_t *out=malloc(size);
    if(!out)return ENOMEM;
    for(uint32_t y=0;y<h;y++){
        const uint8_t *in=src+(size_t)y*stride;
        uint8_t *dst=out+(size_t)y*row;
        for(uint32_t x=0;x<w;x++){
            if(format==RDF_RGB565_LE){
                uint16_t v=(uint16_t)(in[0]|(uint16_t)in[1]<<8);
                unsigned r=(v>>11)&31,g=(v>>5)&63,b=v&31;
                dst[0]=(uint8_t)((b<<3)|(b>>2));
                dst[1]=(uint8_t)((g<<2)|(g>>4));
                dst[2]=(uint8_t)((r<<3)|(r>>2));
            } else {
                dst[0]=in[format==RDF_BGRX8888?0:2];
                dst[1]=in[1];
                dst[2]=in[format==RDF_BGRX8888?2:0];
            }
            dst[3]=255; in+=pixel;dst+=4;
        }
    }
    pthread_mutex_lock(&m->mutex);
    if(m->frame.sequence==UINT64_MAX){
        pthread_mutex_unlock(&m->mutex);free(out);return EOVERFLOW;
    }
    uint8_t *old=m->pixels;m->pixels=out;
    m->frame=(rdf_frame){m->frame.sequence+1,w,h,(uint32_t)row,size};
    pthread_mutex_unlock(&m->mutex);
    free(old);return 0;
}
int rdf_clear(rdf_mailbox *m){
    if(!m)return EINVAL;
    pthread_mutex_lock(&m->mutex);
    if(m->frame.sequence==UINT64_MAX){pthread_mutex_unlock(&m->mutex);return EOVERFLOW;}
    uint8_t *old=m->pixels;m->pixels=NULL;
    m->frame=(rdf_frame){.sequence=m->frame.sequence+1};
    pthread_mutex_unlock(&m->mutex);free(old);return 0;
}
int rdf_read(rdf_mailbox *m,uint64_t after,rdf_frame *meta,uint8_t *dst,size_t capacity){
    if(!m||!meta)return EINVAL;
    pthread_mutex_lock(&m->mutex);
    *meta=m->frame;int rc=0;
    if(after==meta->sequence)rc=EAGAIN;
    else if(meta->data_bytes>capacity||(!dst&&meta->data_bytes))rc=ENOSPC;
    else if(meta->data_bytes)memcpy(dst,m->pixels,meta->data_bytes);
    pthread_mutex_unlock(&m->mutex);return rc;
}
int rdf_test_pattern(rdf_mailbox *m){
    enum{W=320,H=180};
    uint8_t *p=malloc(W*H*4);if(!p)return ENOMEM;
    /* RGB color bars + subtle grid: visible evidence of channel order. */
    static const uint8_t rgb[][3]={{230,57,70},{50,180,109},{47,110,230},{241,193,65},
        {80,197,210},{177,106,221},{245,245,245},{25,29,38}};
    for(unsigned y=0;y<H;y++)for(unsigned x=0;x<W;x++){
        unsigned band=x/40; uint8_t *q=p+(y*W+x)*4;
        for(int c=0;c<3;c++)q[c]=(uint8_t)(y%30==0?rgb[band][c]/2:rgb[band][c]);
        q[3]=0;
    }
    int rc=rdf_submit(m,W,H,W*4,RDF_RGBX8888,p,W*H*4);free(p);return rc;
}
