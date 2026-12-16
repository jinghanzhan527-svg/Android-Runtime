#include <stdint.h>
uint64_t runtime_probe(uint64_t x, uint32_t count) {
    for (uint32_t i=0;i<count;i++) x=x*UINT64_C(1664525)+UINT64_C(1013904223);
    return x;
}
