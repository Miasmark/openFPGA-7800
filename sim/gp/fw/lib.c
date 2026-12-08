/* memcpy (by words when both are aligned) and memset: all the geometry needs. SPDX-License-Identifier: MIT */
#include <stddef.h>
#include <stdint.h>
void *memcpy(void *d, const void *s, size_t n)
{
    unsigned char *a = d; const unsigned char *b = s;
    if ((((uintptr_t)a | (uintptr_t)b) & 3) == 0) {
        uint32_t *wa = (uint32_t *)a; const uint32_t *wb = (const uint32_t *)b;
        while (n >= 16) { wa[0] = wb[0]; wa[1] = wb[1]; wa[2] = wb[2]; wa[3] = wb[3]; wa += 4; wb += 4; n -= 16; }
        while (n >= 4) { *wa++ = *wb++; n -= 4; }
        a = (unsigned char *)wa; b = (const unsigned char *)wb;
    }
    while (n--) *a++ = *b++;
    return d;
}
void *memset(void *d, int c, size_t n) { unsigned char *a = d; while (n--) *a++ = (unsigned char)c; return d; }
