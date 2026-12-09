/* TRIXIE's geometry on the RP2354 (notes/trixie.md, "The demo"): the 64 bytes of scene the 6502 wrote become the
 * frame's triangles for the FPGA's rasterizer. One generic engine driven by a world (tx_world: the models, the
 * materials, a projection per mode, the camera, the instances and the HUD; a game's .trx file converted by
 * tx_world_load, or the demo's built-in one, tx_demo_world). The same computation as tools/trixie/scene.py's
 * frame_w, in integers, so that the two give the same bytes (firmware/trixie/test checks it). No floating point, no
 * allocation. */
#ifndef TRIXIE_GEOM_H
#define TRIXIE_GEOM_H
#include <stdint.h>
#include <stddef.h>

/* TX_TICK(c): called every so often with an estimate of the ARM cycles spent since the last: a function the 2600's ELF
 * game names (TX_TICK_FN=t26_tick: it gives way to its kernel there, firmware/trixie26/trixie26.c); nothing elsewhere */
#ifdef TX_TICK_FN
void TX_TICK_FN(uint32_t cycles);
#define TX_TICK(c) TX_TICK_FN((uint32_t)(c))
#else
#define TX_TICK(c) ((void)0)
#endif

#define TX_MAX_TRIS 1024            /* triangles made a frame, at most, counted in the order made (a demo frame: about 400) */
#define TX_WORK_SIZE 0x10000        /* (TX_WORK_ADDR: where trixie_geom.c's working memory is on the cart, this much) */

/* The modes, as the FPGA's HAS_TRIXIE numbers them (header byte 62 picks one): 160A, 320B, 160B and the 48x48 canvas */
enum { TXF_160A = 1, TXF_320B = 2, TXF_160B = 3, TXF_SPR = 4 };

#define TX_MAX_MODELS 16
#define TX_MAX_INST   32
#define TX_MAX_MATS   16
#define TX_MAX_RECTS  32          /* a version-2 world's rectangles, at most */
#ifndef TX_MAX_VERTS
#define TX_MAX_VERTS  256          /* a model's vertices, at most (the 2600 ELF builds with -DTX_MAX_VERTS=128) */
#endif
#define TX_MAX_FACES  1024         /* a model's faces, at most */
#define TX_FACE_BUDGET 4096        /* the faces a frame can bring, over all the instances */
#define TX_WORLD_MAX  0x18000u     /* a .trx file's largest size */

typedef struct { int16_t x0, y0, x1, y1, x2, y2; uint8_t shade, pal, model; } tx_tri;   /* model: the world's model id; the HUD's its hud.model */
#define TX_HUD_MODEL 4              /* (the demo world's HUD model id, for firmware/trixie26) */

/* An angle (1/256 turn) from the scene: off 0xFF a constant, lo; else clamp((s8(scene[off]) * k) >> 6, lo, hi) */
typedef struct { uint8_t off; int8_t k, lo, hi; } tx_ang;
/* A material (STEPS shading): the first of s[0..n-2] whose thr the face's light is below, else s[n-1] */
typedef struct { int16_t thr; uint8_t pal, shade; } tx_step;
typedef struct { uint8_t n; tx_step s[8]; } tx_mat;
enum { TX_FIXED = 0, TX_LINEAR = 1, TX_STEPS = 2 };          /* tx_model.shading */
#define TX_TWO_SIDED 1                                        /* tx_model.flags */
/* A model: v Q6, n Q14 face normals, p a palette (FIXED, LINEAR) or a material (STEPS) per face; big: a vertex beyond
 * +-2560 (derived when loaded: such a model's facing test is done in 64 bits) */
typedef struct { uint16_t nv, nf; uint8_t layer, shading, flags, a, b, big;
                 const int32_t (*v)[3]; const uint16_t (*f)[3]; const int16_t (*n)[3]; const uint8_t *p; } tx_model;
/* An instance: model + (scene[sel_off] & sel_mask), at the s16 triple at pos_off (0xFF: pos), shown unless show_mask
 * and the state byte scene[st_off] has none of it, in palette pal_value when the state has a bit of pal_mask; rect 0
 * none, else drawn through rects[rect - 1] (its static pos, without the camera; a version-2 world's) */
typedef struct { uint8_t model, pos_off, st_off, show_mask, pal_mask, pal_value, sel_off, sel_mask;
                 int16_t pos[3]; tx_ang ang[3]; uint8_t rect; } tx_inst;
/* A rectangle of the canvas (a version-2 world's, converted): x, y, w, h in pixels; the axis ox, oy (1/16 pixel,
 * absolute: 16 x plus the file's), the scales sx, sy (Q16, as an orthographic entry's) and the extent lx0..lx1,
 * ly0..ly1 (1/16 pixel) outside which an object's face is dropped (load rule 18 keeps a valid world's inside) */
typedef struct { uint8_t x, y, w, h; int16_t ox, oy, lx0, lx1, ly0, ly1; int32_t sx, sy; } tx_rect;
/* A mode's projection: kind 0 perspective (KX, KY, GX, GY, NEAR, FAR; the clip planes are reduced by the exact
 * divisors DX and DY, pkx = KX / DX and so on, derived when loaded, with the margins outside() uses: 6, 6,
 * 6 (pkx + pgx) twice, 6 (pky + pgy) twice), kind 1 orthographic (SX, SY: Q16, 1/16 pixel per Q6 unit) */
typedef struct { uint8_t kind, hud_xs, dx, dy; uint16_t w, h; int16_t ox, oy;
                 uint16_t kx, ky, gx, gy, near, far; int32_t sx, sy;
                 int32_t pkx, pgx, pky, pgy, margin[6]; } tx_proj;
enum { TX_PERSP = 0, TX_ORTHO = 1 };                          /* tx_proj.kind */
/* The camera: kind 0 fixed at p, 1 at the s16 triple at pos_off, 2 chasing instance target (p: back, up) */
typedef struct { uint8_t kind, target, pos_off; int16_t p[3]; tx_ang ang[3]; } tx_cam;
typedef struct { uint8_t num_off, ndigits; int16_t x, y; } tx_hudf;
typedef struct { uint8_t on, flag_off, flag_mask, shade, pal, model, nfields, step; tx_hudf f[4];
                 uint8_t glyph[10]; int16_t segs[7][4]; } tx_hud;
#define TX_LIGHT_CAM 2                                        /* tx_world.flags: the light is in camera space */
typedef struct tx_world { uint8_t modes, flags, pairs, nmodels, ninst, nmat; int16_t light[3];
                          tx_proj proj[4]; tx_cam cam; tx_hud hud;
                          const tx_model *models; const tx_inst *inst; const tx_mat *mats;
                          const tx_rect *rects; uint8_t nrect; } tx_world;    /* rects: NULL when nrect is 0 */

/* The built-in world: the demo's (flash; trixie_world.h) */
const tx_world *tx_demo_world(void);
/* A world's triangles for a scene in a mode (TXF_*), in drawing order, into out (at most max); returns how many.
 * models: bit n draws model n; hud_on: the HUD or not. A mode the world is not for gives none. */
int tx_frame_w(const tx_world *w, int mode, const uint8_t scene[64], tx_tri *out, int max, uint32_t models, int hud_on);
/* The faces the last tx_frame_w dropped for a corner outside +-8191, or (an object with a rect) outside its
 * rectangle (a valid perspective world, a valid rect object: none), among the faces it looked at: once TX_MAX_TRIS
 * triangles are made it looks at no more faces (the triangles are the same as if it did, the cap being in the order
 * made), so the faces after that are not counted, dropped or not */
int tx_dropped(void);
/* Whether the cap cut the last tx_frame_w: 1 if a face's triangles were cut short by it, or faces of a drawn model
 * were left unlooked at; else 0 */
int tx_full(void);
/* The faces the last tx_frame_w looked at (past the cap's checks): for the tests, which compare it with the Python
 * model's, so that the cap's stop (the frame's time bound) is checked and not only its flag */
int tx_seen(void);
/* The link 0x48 record's length in a mode: 13 (160A, 320B) or 14 (160B, the canvas) */
int tx_rec_len(int mode);
/* Whether a mode's records have the shade byte's bit 6 (the 320B pairs): the world's pairs 1, or 2 in 320B; 0 for NULL */
int tx_pairs(const tx_world *w, int mode);
/* The link 0x48 records for the triangles in a mode (x0 y0 x1 y1 x2 y2 big-endian, the shade (with bit 6 if pairs),
 * then in the 14-byte modes the palette), then the frame's end (a record with the shade byte's bit 7 set); returns
 * the bytes written (at most cap; a record only with room for the end after it). */
size_t tx_records_fmt(const tx_tri *t, int n, int mode, int pairs, uint8_t *buf, size_t cap);

/* The demo's world in 160B, as before the worlds: tx_frame_w(tx_demo_world(), TXF_160B, ...) with every model and
 * the HUD; tx_frame_sel with only some of the models (bit n: model n: 0 the sea, 1 the island, 2 the plane, 3 the
 * rings) and the HUD or not, for the 2600's picture (firmware/trixie26); tx_records: tx_records_fmt in 160B without
 * pairs (14 bytes each). */
int tx_frame(const uint8_t scene[64], tx_tri *out, int max);
int tx_frame_sel(const uint8_t scene[64], tx_tri *out, int max, unsigned models, int hud_on);
size_t tx_records(const tx_tri *t, int n, uint8_t *buf, size_t cap);

/* One frame on the cart: the scene read, its triangles sent as the FPGA's queue has room. The link through
 * these, so that the host test can stand in for it. The last three may be left 0 (out of a designated initializer):
 * then nothing gives a frame up but the stall bound, counted in queue reads. */
typedef struct {
    void (*read)(uint32_t addr, uint8_t *data, uint32_t len);      /* link 0x70: 0xA000 the scene, 0xA040 the queue */
    void (*send)(const uint8_t *data, uint32_t len);               /* link 0x48 */
    void (*ack)(void);                                             /* link 0x4A: the scene is read (clears "ready") */
    void *ctx;                                                     /* (not used by trixie_geom.c) */
    int (*abort_frame)(void);   /* nonzero: give the frame up now (the cart: a menu command waiting). Asked once on
                                 * entry and once before each queue read while the frame is sent; keep it quick */
    uint32_t (*now_ms)(void);   /* a clock in milliseconds (wrapping; the cart: cart_ms) for the stall bound */
    uint32_t stall_ms;          /* the stall bound with now_ms: 0 is TX_STALL_MS */
} tx_link;

#define TX_QUEUE 2048            /* the FPGA's queue, bytes */
#define TX_ROOM_MARGIN 16        /* never filled closer than this (its count is a clock or two behind) */
#define TX_STALL_MS 250          /* a frame given up when the queue has had no room and its level has not moved this
                                  * long (the rasterizer waits a video frame or two for a swap, not more) */
#define TX_STALL_POLLS 1000000u  /* without now_ms: the same, counted in queue reads */
#define TX_SERVE_ABORT (-1)      /* tx_serve_w's returns when it gave a frame up: abort_frame said so */
#define TX_SERVE_STALL (-2)      /* the queue did not move for the stall bound */
/* Reads the scene, says so (the FPGA's "ready" falls: a scene the 6502 completes from now on raises it again), works
 * the frame out from world w in mode (w NULL: no triangles, only the frame's end) and sends it, whole records at a
 * time; returns the triangles sent. buf: TX_MAX_TRIS * 14 + 14 bytes (13-byte records need less). tx_serve: the
 * demo's world in 160B.
 * It gives the frame up, and returns at once, in two cases:
 *   TX_SERVE_ABORT  abort_frame gave nonzero. On entry: nothing done (the scene not read, so "ready" stays up and the
 *                   caller sees it again). While sending: the scene was read and acknowledged; what was sent is whole
 *                   records, closed by the frame's end when the queue had room for one record at that moment.
 *   TX_SERVE_STALL  the queue had no room for a record and its level did not change for stall_ms (TX_STALL_MS) by
 *                   now_ms, or for TX_STALL_POLLS reads without now_ms: the rasterizer is not draining (no swap
 *                   comes). What was sent is whole records, without the frame's end.
 * Nothing of a given-up frame is kept here: the next call starts a new frame. If the queue still holds whole records
 * of the given-up frame without its end, the rasterizer draws them with the next frame, once. The geometry itself
 * is not interrupted: abort_frame is asked on entry, then only after tx_frame_w, in the wait. */
int tx_serve_w(const tx_link *lk, const tx_world *w, int mode, tx_tri *tris, uint8_t *buf);
int tx_serve(const tx_link *lk, tx_tri *tris, uint8_t *buf);

/* trixie_wload.c (the cart and the host tests; not in the 2600's ELF game): a .trx file's load checks (in order, the
 * first that fails giving *err its number and *why its message, as tools/trixie/trxworld.py's unpack) and its
 * conversion into typed tables in arena (4-aligned, cap bytes); the world, or NULL. */
const tx_world *tx_world_load(const uint8_t *file, uint32_t len, void *arena, uint32_t cap, int *err, const char **why);

#endif
