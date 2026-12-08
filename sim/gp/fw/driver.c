/* SPDX-License-Identifier: MIT */
/* The cart's geometry (tx_world_load, tx_frame_w, tx_records_fmt as tx_serve_w calls them) over a run's scenes.
 * In: at IN (read-only): magic "TXIN", mode, world length, scene count, the world, the scenes (64 bytes each).
 * Out: one {n, bytes, fnv} per scene at OUT; marks for the harness: a write to MARK (frame number at its start,
 * | 0x80000000 at its end, 0xFFFFFFFF when done, 0xEEEE0000 | err if the world is refused). */
#include <stdint.h>
#include <stddef.h>
#include "trixie_geom.h"
#ifndef IN
#define IN   ((const uint8_t *)0x02000000)
#define OUT  ((uint32_t *)0x41000000)
#define MARK (*(volatile uint32_t *)0xE0000000)
#endif
static uint64_t arena[0x1A000 / 8];
static tx_tri tris[TX_MAX_TRIS];
static uint8_t buf[TX_MAX_TRIS * 14 + 14];
static uint32_t rd32(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
int run(void)
{
    if (rd32(IN) != 0x4E495854u) return -1;
    int mode = (int)rd32(IN + 4);
    uint32_t wlen = rd32(IN + 8), ns = rd32(IN + 12);
    const uint8_t *world = IN + 16, *sc = IN + 16 + ((wlen + 3) & ~3u);
    int err = 0; const char *why = 0;
    const tx_world *w = tx_world_load(world, wlen, arena, sizeof arena, &err, &why);
    if (!w) { MARK = 0xEEEE0000u | (uint32_t)(err & 0xFFFF); return -2; }
    for (uint32_t i = 0; i < ns; i++) {
        MARK = i;
        int n = tx_frame_w(w, mode, sc + 64 * i, tris, TX_MAX_TRIS, 0xFFFFFFFFu, 1);
        size_t len = tx_records_fmt(tris, n, mode, tx_pairs(w, mode), buf, sizeof buf);
        MARK = i | 0x80000000u;
        uint32_t h = 2166136261u;
        for (size_t k = 0; k < len; k++) h = (h ^ buf[k]) * 16777619u;
        OUT[3 * i] = (uint32_t)n; OUT[3 * i + 1] = (uint32_t)len; OUT[3 * i + 2] = h;
    }
    MARK = 0xFFFFFFFFu;
    return 0;
}
