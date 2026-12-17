#ifndef RUNTIME_DISPLAY_H
#define RUNTIME_DISPLAY_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
enum {
    RDF_BGRX8888=1, RDF_RGBX8888=2, RDF_RGB565_LE=3,
    RDF_MAX_WIDTH=2560, RDF_MAX_HEIGHT=1600
};
typedef struct rdf_mailbox rdf_mailbox;
typedef struct {
    uint64_t sequence;
    uint32_t width,height,row_bytes;
    size_t data_bytes;
} rdf_frame;
/* Single latest-frame mailbox; never retains a caller-owned pointer.
 * Source bytes must be stable during submit. Caller retains the mailbox
 * until every producer/reader has completed. No QEMU APIs called here. */
rdf_mailbox *rdf_create(void);
void rdf_destroy(rdf_mailbox *m);
/* Source layouts: B,G,R,X or R,G,B,X bytes; RGB565 little endian.
 * Output is tightly packed opaque BGRA. Padding bytes are not copied. */
int rdf_submit(rdf_mailbox *m,uint32_t width,uint32_t height,uint32_t source_stride,
               uint32_t format,const uint8_t *source,size_t source_bytes);
/* Clear old frame on reset/guest exit; sequence advances. */
int rdf_clear(rdf_mailbox *m);
/* EAGAIN: no new frame. ENOSPC: meta describes required buffer capacity.
 * Success copies one coherent snapshot; cleared frame has zero size. */
int rdf_read(rdf_mailbox *m,uint64_t after,rdf_frame *meta,uint8_t *buffer,size_t capacity);
/* Explicit synthetic test pattern, never guest output. */
int rdf_test_pattern(rdf_mailbox *m);
#ifdef __cplusplus
}
#endif
#endif
