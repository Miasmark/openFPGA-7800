/* The geometry test program built for the host: the reference. host BLOB: the driver's {n, bytes, fnv} a frame, as
 * JSON (tb_gp's "dig"). SPDX-License-Identifier: MIT */
#include <stdio.h>
#include <stdint.h>
#include <string.h>
static uint8_t inbuf[4 << 20];
static uint32_t outbuf[3 * 65536];
static volatile uint32_t mark;
#define IN inbuf
#define OUT outbuf
#define MARK mark
#include "driver.c"
int main(int argc, char **argv)
{
    FILE *f = argc == 2 ? fopen(argv[1], "rb") : NULL;
    if (!f) { fprintf(stderr, "host BLOB\n"); return 2; }
    size_t n = fread(inbuf, 1, sizeof inbuf, f);
    fclose(f);
    if (n < 16) return 2;
    if (run() != 0) { fprintf(stderr, "host: refused (0x%08x)\n", mark); return 1; }
    uint32_t ns; memcpy(&ns, inbuf + 12, 4);
    printf("[");
    for (uint32_t i = 0; i < ns; i++) printf("%s[%u, %u, %u]", i ? ", " : "", outbuf[3 * i], outbuf[3 * i + 1], outbuf[3 * i + 2]);
    printf("]\n");
    return 0;
}
