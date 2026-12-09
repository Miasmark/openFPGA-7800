/* The reference for trixie_pocket: the geometry on the host, choosing and checking the world as the Pocket's program
 * does (src/fpga/core/trixie/fw/pocket.c), and printing each scene's records as the program queues them.
 *   hostref WORLD|- MODE NEED SCENES
 * WORLD: the embedded world's bytes ("-": none embedded); MODE 1-3; NEED 1 for a lowercase mode letter; SCENES: one
 * scene a line, 64 bytes in hex. Prints "refused WHY CODE", or per scene "frame N" and N lines of
 * "x0 y0 x1 y1 x2 y2 shade pairs pal". SPDX-License-Identifier: MIT */
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "trixie_geom.h"
#include "tx_mmio.h"

static uint8_t file[1 << 17];
static uint64_t arena[TXP_ARENA_CAP / 8];
static tx_tri tris[TX_MAX_TRIS];

int main(int argc, char **argv)
{
    if (argc != 5) { fprintf(stderr, "hostref WORLD|- MODE NEED SCENES\n"); return 2; }
    int mode = atoi(argv[2]), need = atoi(argv[3]);
    const tx_world *w;
    if (strcmp(argv[1], "-")) {
        FILE *f = fopen(argv[1], "rb");
        if (!f) { perror(argv[1]); return 2; }
        size_t len = fread(file, 1, sizeof file, f);
        fclose(f);
        if (len < 12) { printf("refused %d 0\n", TXR_OUTSIDE); return 0; }
        uint32_t l = file[8] | (uint32_t)file[9] << 8 | (uint32_t)file[10] << 16 | (uint32_t)file[11] << 24;
        if (l > 98304u) { printf("refused %d 0\n", TXR_TOO_LARGE); return 0; }
        if (l > len) { printf("refused %d 0\n", TXR_OUTSIDE); return 0; }
        if (l > TXP_FILE_CAP) { printf("refused %d 0\n", TXR_POCKET_CAP); return 0; }
        int err = 0; const char *why = NULL;
        w = tx_world_load(file, l, arena, TXP_ARENA_CAP, &err, &why);
        if (!w) { printf("refused %d %d\n", TXR_LOAD, err & 0xFF); return 0; }
        if (!(w->modes >> mode & 1)) { printf("refused %d 0\n", TXR_MODE); return 0; }
    } else if (need) { printf("refused %d 0\n", TXR_NO_WORLD); return 0; }
    else w = tx_demo_world();
    int pairs = tx_pairs(w, mode) ? 1 : 0;
    FILE *s = fopen(argv[4], "r");
    if (!s) { perror(argv[4]); return 2; }
    char line[512];
    while (fgets(line, sizeof line, s)) {
        uint8_t sc[64];
        if (strlen(line) < 128) continue;
        for (int i = 0; i < 64; i++) { unsigned v; sscanf(line + 2 * i, "%2x", &v); sc[i] = (uint8_t)v; }
        int n = tx_frame_w(w, mode, sc, tris, TX_MAX_TRIS, 0xFFFFFFFFu, 1);
        printf("frame %d\n", n);
        for (int i = 0; i < n; i++)
            printf("%d %d %d %d %d %d %d %d %d\n", tris[i].x0, tris[i].y0, tris[i].x1, tris[i].y1, tris[i].x2, tris[i].y2,
                   tris[i].shade, pairs, tris[i].pal & 3);
    }
    fclose(s);
    return 0;
}
