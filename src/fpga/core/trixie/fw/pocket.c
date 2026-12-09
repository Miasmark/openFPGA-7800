/* The geometry processor's program in the core: TRIXIE's geometry for the game in the cartridge slot.
 *
 * Once the image is in: the world, the one embedded in the image (the header's locator) or, when the game allows it,
 * the built-in one, checked as the cart checks it (rules E1-E7) and converted into the arena. Then, for each scene
 * the 6502 completes: the triangles (tx_frame_w, as the cart's tx_serve_w calls it) into the rasterizer's queue, as
 * the cart's records (tx_records_fmt: the shade byte with the world's pairs bit, the palette), then the frame's end.
 * SPDX-License-Identifier: MIT */
#include <stdint.h>
#include <stddef.h>
#include "trixie_geom.h"
#include "tx_mmio.h"

#define IO TXP_IO

static void status(uint32_t s) { IO[TXP_STATUS] = s; }
static void refuse(int why, int code) { status(TXS_REFUSED | (uint32_t)why << 8 | (uint32_t)(code & 0xFF) << 16); for (;;) ; }

static const tx_world *world(int mode)
{
    uint32_t cfg = IO[TXP_CFG];
    if (!(cfg & 8)) {
        if (cfg & 16) refuse(TXR_NO_WORLD, 0);
        return tx_demo_world();
    }
    const uint8_t *f = (const uint8_t *)TXP_SCRATCH;
    uint32_t size = IO[TXP_ROM_SIZE], off = IO[TXP_EMBED_OFF];
    if (off > size || size - off < 12) refuse(TXR_OUTSIDE, 0);                       /* E1 */
    uint32_t len = f[8] | (uint32_t)f[9] << 8 | (uint32_t)f[10] << 16 | (uint32_t)f[11] << 24;
    if (len > 98304u) refuse(TXR_TOO_LARGE, 0);                                     /* E3 */
    if (len > size - off) refuse(TXR_OUTSIDE, 0);                                   /* E4 */
    if (len > TXP_FILE_CAP) refuse(TXR_POCKET_CAP, 0);
    int err = 0; const char *why = NULL;
    const tx_world *w = tx_world_load(f, len, (void *)TXP_ARENA, TXP_ARENA_CAP, &err, &why);
    if (!w) refuse(TXR_LOAD, err);                                                  /* E6 */
    if (!(w->modes >> mode & 1)) refuse(TXR_MODE, 0);                               /* E7 */
    return w;
}

int main(void)
{
    status(TXS_LOADING);
    while (!(IO[TXP_CFG] & 32)) ;
    int mode = (int)(IO[TXP_CFG] & 3);
    const tx_world *w = world(mode);
    uint32_t pb = tx_pairs(w, mode) ? 0x40u : 0u;
    tx_tri *tris = (tx_tri *)TXP_TRIS;
    uint32_t sc[16];
    status(TXS_RUNNING);
    for (;;) {
        while (!(IO[TXP_FLAGS] & 1)) ;
        for (int k = 0; k < 16; k++) sc[k] = IO[TXP_SCENE + k];
        IO[TXP_FLAGS] = 1;                       /* read: a scene completed from now on raises the flag again */
        int n = tx_frame_w(w, mode, (const uint8_t *)sc, tris, TX_MAX_TRIS, 0xFFFFFFFFu, 1);
        for (int i = 0; i < n; i++) {
            const tx_tri *t = &tris[i];
            IO[TXP_REC0] = (uint16_t)t->x0 | (uint32_t)(uint16_t)t->y0 << 16;
            IO[TXP_REC1] = (uint16_t)t->x1 | (uint32_t)(uint16_t)t->y1 << 16;
            IO[TXP_REC2] = (uint16_t)t->x2 | (uint32_t)(uint16_t)t->y2 << 16;
            IO[TXP_REC3] = (t->shade | pb) | (uint32_t)(t->pal & 3) << 8;
        }
        IO[TXP_REC3] = 0x80;                     /* the frame's end */
    }
}
