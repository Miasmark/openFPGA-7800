/* The geometry processor's view of trixie_pocket.sv: its memory map and registers (the RTL's header says the same).
 * SPDX-License-Identifier: MIT */
#ifndef TX_MMIO_H
#define TX_MMIO_H
#include <stdint.h>

#define TXP_ARENA      0x40000000u      /* the world, converted (tx_world_load's arena) */
#define TXP_ARENA_CAP  0x00010000u
#define TXP_SCRATCH    0x40010000u      /* the world file as the download left it; then the engine's work and the triangles */
#define TXP_FILE_CAP   0x0000F800u      /* the most of the world file the download keeps (63,488 bytes) */
#define TXP_WORK       TXP_SCRATCH      /* = TX_WORK_ADDR */
#define TXP_TRIS       0x4001A000u      /* TX_MAX_TRIS triangles, 16 bytes each, after the work (about 38 KB) */
#define TXP_TOP        0x40020000u      /* the stack's top: .bss and the stack have 0x4001F800 up (2 KB) */

#define TXP_IO         ((volatile uint32_t *)0xE0000000u)
#define TXP_SCENE      0     /* words 0-15: the scene, bytes 4k..4k+3 in word k (little-endian) */
#define TXP_FLAGS      16    /* read: bit 0 a scene is complete (the 6502 wrote $053F); write: clears bit 0 */
#define TXP_CFG        17    /* read: bits 1-0 the mode (TXF_160A 1, TXF_320B 2, TXF_160B 3), bit 2 the segmented canvas,
                                bit 3 a world embedded (the header's locator), bit 4 the game needs its own world (a
                                lowercase mode letter), bit 5 the image is complete (the download ended) */
#define TXP_EMBED_OFF  18    /* read: the embedded world's offset in the ROM data */
#define TXP_ROM_SIZE   19    /* read: the ROM data's bytes (the image less its 128-byte header) */
#define TXP_REC0       20    /* write: x0 | y0 << 16 */
#define TXP_REC1       21    /* write: x1 | y1 << 16 */
#define TXP_REC2       22    /* write: x2 | y2 << 16 */
#define TXP_REC3       23    /* write: shade (bits 5-0) | pairs << 6 | end of frame << 7 | palette << 8: queues the record
                                (the store waits while the queue is full) */
#define TXP_STATUS     24    /* write: what the processor is doing (TXS_*), for the core and its debug */

enum {                       /* TXP_STATUS */
    TXS_LOADING = 1,         /* waiting for the image, then loading the world */
    TXS_RUNNING = 2,         /* serving scenes */
    TXS_REFUSED = 3,         /* the world was refused: bits 15-8 the reason (TXR_*), bits 23-16 the loader's code */
};
enum {                       /* the reasons, the cart's checks (E1-E7) and the Pocket's own */
    TXR_OUTSIDE = 1,         /* E1, E4: the embedded world is outside the image */
    TXR_TOO_LARGE = 3,       /* E3: longer than 98,304 bytes */
    TXR_LOAD = 6,            /* E6: the loader refused it (its code in bits 23-16) */
    TXR_MODE = 7,            /* E7: not for this mode */
    TXR_NO_WORLD = 8,        /* the game needs its own world and has none embedded */
    TXR_POCKET_CAP = 9,      /* the world is longer than the Pocket keeps (TXP_FILE_CAP) */
};
#endif
