#ifndef RUNTIME_DIAGNOSTICS_H
#define RUNTIME_DIAGNOSTICS_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
#define RLOG_LINE_CAP 2048
#define RLOG_HISTORY_CAP 256
#define RLOG_POLL_CAP 65536
#define RLOG_SIZE_WARNING (64u * 1024u * 1024u)
enum {
    RLOG_ARM64_OK       = 1u << 0,
    RLOG_ARM64_FAIL     = 1u << 1,
    RLOG_LINUX_OK       = 1u << 2,
    RLOG_LINUX_FAIL     = 1u << 3,
    RLOG_DISK_OK        = 1u << 4,
    RLOG_DISK_FAIL      = 1u << 5,
    RLOG_ANDROID_MARKER = 1u << 6,
    RLOG_KERNEL_PANIC   = 1u << 7
};
enum {
    RLOG_TRUNCATED = 1u << 0,
    RLOG_PARTIAL   = 1u << 1
};
typedef struct rlog_reader rlog_reader;
typedef struct {
    uint64_t sequence;
    uint64_t generation;
    uint32_t length;
    uint32_t flags;
} rlog_record;
typedef struct {
    uint64_t generation, offset, observed_size, dropped, discontinuities;
    uint32_t markers, count;
    int32_t io_error, backlog, finished, size_warning;
} rlog_snapshot;
/* Caller serializes all reader operations. Path must be the trusted,
 * private per-launch serial log supplied by VMPreparedLaunch. */
rlog_reader *rlog_create(const char *path);
void rlog_destroy(rlog_reader *reader);
/* Up to 64 KiB per call. Pass terminal=1 ONLY after native cleanup has ended.
 * Any remaining bytes may require repeated calls until finished==1.
 * On missing/unreadable/replaced file, returns errno and preserves history. */
int rlog_poll(rlog_reader *reader, int terminal);
rlog_snapshot rlog_read(const rlog_reader *reader);
/* Oldest-first; buffer requires RLOG_LINE_CAP bytes. Raw bytes are NOT
 * a C string. The caller must decode as data with the provided length. */
int rlog_copy(const rlog_reader *reader, size_t index, rlog_record *meta,
              uint8_t *buffer, size_t capacity);
#ifdef __cplusplus
}
#endif
#endif
