/* A TRIXIE world file (.trx, version 1 or 2) checked and converted for trixie_geom.c: tx_world_load (trixie_geom.h).
 * The checks are tools/trixie/trxworld.py's unpack, rule for rule, in the same order and with the same numbers and
 * messages: the first rule that fails decides. They are the only barrier between a file on the SD card and the
 * engine's 32-bit arithmetic and its fixed arrays, so every bound the engine relies on is checked here (the design,
 * notes/trixie-world-design.md, section 6, says which rule keeps which value in range).
 *
 * The file is read a byte at a time (little-endian, packed, any alignment) and never through casts. What the engine
 * reads is written into the arena, through typed lvalues, in this order: the tx_world, the tx_model, tx_inst, tx_mat
 * and tx_rect arrays, then each model's vertices, faces, normals and palettes, each part rounded up to 4 bytes. The
 * size is worked out exactly before anything is written (rule 16), and rules 17, 18 and 19 run before anything is
 * written too, so a world that does not fit or load leaves the arena as it was.
 * The arena must be aligned for a tx_world (4 bytes on the cart, 8 on a 64-bit host); a NULL or misaligned arena is
 * treated as one that is too small.
 *
 * The test build can plant one mistake (firmware/trixie/test/run.sh): TX_MUT_NOIDX skips the check that each face's
 * vertex indices are below the model's vertex count; TX_MUT_CRCHEAD takes the CRC of bytes 16 to the end only (the
 * head's flags, counts and length not covered); TX_MUT_NOPERSP leaves out rule 14's perspective limit (4096 for
 * every world); TX_MUT_PERSPALL takes rule 14's limit from all four projection entries, the modes not in modes among
 * them (all zero, so kind 0, perspective); TX_MUT_RECTGROW takes rule 18's grow without its + 2; TX_MUT_RECTV1 reads
 * byte 19 as nrect in version 1 too; TX_MUT_CANVASANY accepts the resizable canvas's sizes for mode 4 in version 2
 * (W even 2-128, H a multiple of 16, 16-192); TX_MUT_RECT3 keeps rule 17 to the canvas only (modes 0x10);
 * TX_MUT_RECTWH4 checks a mode-3 world's rects against mode 4's W x H (proj[3]); TX_MUT_CSQRT0 takes csqrt without
 * its n = 0 case; TX_MUT_NO19 leaves out rule 19. None is ever built for the cart, nor is TX_TEST_SKIP18 (rule 18
 * left out: only for the test of the engine's guard on a world past the bound, testworlds.rectguard()), nor
 * TX_TEST_SKIP19 (rule 19 left out: only for the tests that draw the mode-4 test worlds with the engine's mode 4,
 * kept while it exists).
 *
 * Version 2 (trxworld.py): byte 19 nrect (0-32), instance +14 its rect (0 none, else 1..nrect: a static place), the
 * rect table (20 bytes each) after the instances; rule 8 the same in both versions (mode 4 exactly 48 x 48); rule 17
 * the rects' fields (the canvas or the full 160B picture, orthographic), rule 18 the containment bound in exact
 * integers. Rule 19, the last: the 48 x 48 canvas is retired (its bitstream, trixiespr, is no longer built), so a world
 * whose modes has bit 4 is refused. */
#include "trixie_geom.h"
#include <string.h>

_Static_assert(TX_MAX_VERTS >= 256, "a loaded model can have 256 vertices");

#define HEAD 288                    /* the file's fixed head; the materials start here */
#define MAT_SIZE 36
#define MREC_SIZE 16
#define INST_SIZE 28
#define RECT_SIZE 20
#define OFF_PROJ 28
#define PROJ_SIZE 32
#define OFF_CAM 156
#define OFF_HUD 180
#define HUD_SIZE 108
#define CONST 0xFF                  /* an offset meaning "none" (or an angle spec's "constant") */
#define VMAX 38400                  /* |vertex| (Q6) */
#define NMAX 16384                  /* |normal| and |light| (Q14) */
#define BIG 2560                    /* a model with a vertex beyond this is "big" (its facing test in 64 bits) */
#define CAM_MAX 8192                /* the chase camera's back and up */
#define COORD 8191                  /* the rasterizer's coordinates: within +-8191 (1/16 pixel) */
#define PERSP_FACE_BUDGET 900       /* rule 14's limit when a mode in modes is perspective: a clipped face costs up to
                                     * about 5,100 M33 instructions, so 900 keeps a frame within about 5 M (about
                                     * 33 ms at 150 MHz); 4,096 such faces took 17.7 M */

static const char *const why_of[20] = {
    0, "world file: wrong length", "world file: not a TRIXIE world", "world file: CRC mismatch", "world file: counts",
    "world file: layout", "world file: reserved byte", "world file: modes", "world file: projection",
    "world file: light", "world file: camera", "world file: HUD", "world file: model", "world file: instance",
    "world file: too many faces", "world file: material", "world file: too large", "world file: rect",
    "world file: object leaves its rect", "world file: 48x48 canvas retired"};

/* the mode's screen (HAS_TRIXIE 1-4): 160A, 320B, 160B, the canvas */
static const uint16_t mode_w[4] = {160, 320, 160, 48}, mode_h[4] = {192, 192, 192, 48};

static unsigned u8at(const uint8_t *b, uint32_t o) { return b[o]; }
static int s8at(const uint8_t *b, uint32_t o) { return (int8_t)b[o]; }
static unsigned u16at(const uint8_t *b, uint32_t o) { return (unsigned)b[o] | (unsigned)b[o + 1] << 8; }
static int s16at(const uint8_t *b, uint32_t o) { return (int16_t)(uint16_t)u16at(b, o); }
static uint32_t u32at(const uint8_t *b, uint32_t o)
{
    return (uint32_t)b[o] | (uint32_t)b[o + 1] << 8 | (uint32_t)b[o + 2] << 16 | (uint32_t)b[o + 3] << 24;
}
static int32_t s32at(const uint8_t *b, uint32_t o) { return (int32_t)u32at(b, o); }
static int64_t abs64(int64_t v) { return v < 0 ? -v : v; }
static uint32_t r4(uint32_t n) { return (n + 3u) & ~3u; }

/* rule 18's arithmetic, exact: the floor square root (bit by bit), csqrt (the smallest s with s * s >= n; csqrt(0)
 * is 0: n - 1 is never formed for 0, where it would wrap and give 2^32) and grow (n + ceil(n / 512) + 2) */
#ifndef TX_TEST_SKIP18
static uint64_t isqrt64(uint64_t n)
{
    uint64_t r = 0, bit = (uint64_t)1 << 62;
    while (bit > n) bit >>= 2;
    while (bit) {
        if (n >= r + bit) { n -= r + bit; r = (r >> 1) + bit; } else r >>= 1;
        bit >>= 2;
    }
    return r;
}
static uint64_t csqrt64(uint64_t n)
{
#ifdef TX_MUT_CSQRT0
    return isqrt64(n - 1) + 1;
#else
    return n == 0 ? 0 : isqrt64(n - 1) + 1;
#endif
}
static uint64_t grow(uint64_t n)
{
#ifdef TX_MUT_RECTGROW
    return n + ((n + 511) >> 9);
#else
    return n + ((n + 511) >> 9) + 2;
#endif
}
#endif

/* CRC-32 as zlib.crc32 (IEEE, reflected, polynomial 0xEDB88320, init and final xor all ones), a bit at a time: the
 * cart loads a world once a launch, so the table's 1 KB is not worth it. crc_run carries the register (not yet
 * xored) on over another run of bytes. */
static uint32_t crc_run(uint32_t c, const uint8_t *p, uint32_t n)
{
    while (n--) {
        c ^= *p++;
        for (int k = 0; k < 8; k++) c = c >> 1 ^ (0xEDB88320u & (0u - (c & 1u)));
    }
    return c;
}
/* the CRC field's value: every byte of the file but the field's own, bytes 0-11 then 16 to the end (len >= 16) */
static uint32_t crc_file(const uint8_t *b, uint32_t len)
{
#ifdef TX_MUT_CRCHEAD
    return crc_run(0xFFFFFFFFu, b + 16, len - 16) ^ 0xFFFFFFFFu;
#else
    return crc_run(crc_run(0xFFFFFFFFu, b, 12), b + 16, len - 16) ^ 0xFFFFFFFFu;
#endif
}

static tx_ang ang_at(const uint8_t *b, uint32_t o)
{
    tx_ang a;
    a.off = (uint8_t)u8at(b, o); a.k = (int8_t)s8at(b, o + 1); a.lo = (int8_t)s8at(b, o + 2); a.hi = (int8_t)s8at(b, o + 3);
    return a;
}
/* an angle spec as section 5.2 has it: a constant (k 0, hi = lo), or a scene offset 0-63 with lo <= hi */
static int ang_ok(tx_ang a)
{
    if (a.off == CONST) return a.k == 0 && a.hi == a.lo;
    return a.off <= 63 && a.lo <= a.hi;
}
static int any_set(const uint8_t *b, uint32_t from, uint32_t to)
{
    for (uint32_t o = from; o < to; o++) if (b[o]) return 1;
    return 0;
}

const tx_world *tx_world_load(const uint8_t *b, uint32_t len, void *arena, uint32_t cap, int *err, const char **why)
{
    int code = 0;
#define FAIL(n) do { code = (n); goto out; } while (0)
    const tx_world *res = NULL;

    /* 1 the length; 2 the magic and the version; 3 the CRC of every byte but its own field (0-11, 16 to the end) */
    if (!b || len < HEAD || u32at(b, 8) != len) FAIL(1);
    if (b[0] != 'T' || b[1] != 'R' || b[2] != 'X' || b[3] != 'W' || (b[4] != 1 && b[4] != 2)) FAIL(2);
    if (crc_file(b, len) != u32at(b, 12)) FAIL(3);
    unsigned version = b[4];

    /* 4 the counts (nrect: version 2's byte 19) */
    unsigned flags = b[5], nm = b[6], ni = b[7], nmat = b[16];
#ifdef TX_MUT_RECTV1
    unsigned nrect = b[19];
#else
    unsigned nrect = version == 2 ? b[19] : 0;
#endif
    if (nm < 1 || nm > TX_MAX_MODELS || ni < 1 || ni > TX_MAX_INST || nmat > TX_MAX_MATS || nrect > TX_MAX_RECTS) FAIL(4);

    /* 5 the layout: each model's data where the one before it ends (the first's after the instances and the rects),
     * the last's ending the file */
    uint32_t o_mat = HEAD, o_rec = o_mat + MAT_SIZE * nmat, o_inst = o_rec + MREC_SIZE * nm, o_rect = o_inst + INST_SIZE * ni;
    uint32_t base = o_rect + RECT_SIZE * nrect;
    if (base > len) FAIL(5);
    {
        uint64_t run = base;
        for (unsigned k = 0; k < nm; k++) {
            uint32_t r = o_rec + MREC_SIZE * k;
            if (u32at(b, r + 12) != run) FAIL(5);
            run += 12u * u16at(b, r) + 13u * u16at(b, r + 2);
        }
        if (run != len) FAIL(5);
    }

    /* 6 every reserved byte 0 (the HUD's too when it is not in use), flags bits 7-2; byte 19 and instance +14 only in
     * version 1 (in version 2 nrect and the rect); each rect's +16..+19 */
    if (flags & 0xFC) FAIL(6);
    {
        static const uint16_t fixed[] = {26, 27, OFF_CAM + 3, OFF_CAM + 10, OFF_CAM + 11, OFF_HUD + 7, OFF_HUD + 50, OFF_HUD + 51};
        if (version == 1 && b[19]) FAIL(6);
        for (unsigned i = 0; i < sizeof fixed / sizeof fixed[0]; i++) if (b[fixed[i]]) FAIL(6);
        for (unsigned m = 0; m < 4; m++) if (any_set(b, OFF_PROJ + PROJ_SIZE * m + 24, OFF_PROJ + PROJ_SIZE * m + 32)) FAIL(6);
        for (unsigned j = 0; j < 4; j++) if (b[OFF_HUD + 8 + 8 * j + 6] || b[OFF_HUD + 8 + 8 * j + 7]) FAIL(6);
        for (unsigned i = 0; i < nmat; i++) if (any_set(b, o_mat + MAT_SIZE * i + 1, o_mat + MAT_SIZE * i + 4)) FAIL(6);
        for (unsigned k = 0; k < nm; k++) if (any_set(b, o_rec + MREC_SIZE * k + 9, o_rec + MREC_SIZE * k + 12)) FAIL(6);
        for (unsigned i = 0; i < ni; i++) if ((version == 1 && b[o_inst + INST_SIZE * i + 14]) || b[o_inst + INST_SIZE * i + 15]) FAIL(6);
        for (unsigned k = 0; k < nrect; k++) if (any_set(b, o_rect + RECT_SIZE * k + 16, o_rect + RECT_SIZE * k + 20)) FAIL(6);
    }

    /* 7 modes (bits 1-4 only, at least one) and pairs */
    unsigned modes = b[17], pairs = b[18];
    if (modes == 0 || (modes & 0xE1) || pairs > 2) FAIL(7);

    /* 8 the projections: a mode not in modes all zero; else its screen, and perspective's bounds (the reduced plane
     * sums within 4000; the clip's overshoot bound, so that every projected corner is within +-8191) or
     * orthographic's scales */
    tx_proj proj[4];
    memset(proj, 0, sizeof proj);
    for (unsigned m = 1; m <= 4; m++) {
        uint32_t o = OFF_PROJ + PROJ_SIZE * (m - 1);
        tx_proj *e = &proj[m - 1];
        if (!(modes >> m & 1)) {
            if (any_set(b, o, o + PROJ_SIZE)) FAIL(8);
            continue;
        }
        e->kind = (uint8_t)b[o]; e->hud_xs = (uint8_t)b[o + 1]; e->w = (uint16_t)u16at(b, o + 2); e->h = (uint16_t)u16at(b, o + 4);
        e->dx = (uint8_t)b[o + 6]; e->dy = (uint8_t)b[o + 7]; e->ox = (int16_t)s16at(b, o + 8); e->oy = (int16_t)s16at(b, o + 10);
        int size_ok;
#ifdef TX_MUT_CANVASANY
        if (m == 4 && version == 2)                     /* (the mutant: the resizable canvas's sizes in version 2) */
            size_ok = e->w >= 2 && e->w <= 128 && !(e->w & 1) && e->h >= 16 && e->h <= 192 && !(e->h & 15);
        else
#endif
            size_ok = e->w == mode_w[m - 1] && e->h == mode_h[m - 1];   /* the mode's screen, in both versions */
        if (e->kind > TX_ORTHO || e->hud_xs > 1 || !size_ok) FAIL(8);
        if (e->kind == TX_PERSP) {
            unsigned kx = u16at(b, o + 12), ky = u16at(b, o + 14), gx = u16at(b, o + 16), gy = u16at(b, o + 18);
            unsigned nr = u16at(b, o + 20), fr = u16at(b, o + 22), dx = e->dx, dy = e->dy;
            if (kx < 1 || kx > 4095 || ky < 1 || ky > 4095 || gx < 1 || gx > 8191 || gy < 1 || gy > 8191 || nr < 1 || nr >= fr) FAIL(8);
            if (dx < 1 || dy < 1 || kx % dx || gx % dx || ky % dy || gy % dy) FAIL(8);
            if ((kx + gx) / dx > 4000 || (ky + gy) / dy > 4000) FAIL(8);
            int64_t bx = abs64(e->ox) + gx + (6 * (int64_t)(kx + gx) + nr - 1) / nr + 1;
            int64_t by = abs64(e->oy) + gy + (6 * (int64_t)(ky + gy) + nr - 1) / nr + 1;
            if (bx > COORD || by > COORD) FAIL(8);
            e->kx = (uint16_t)kx; e->ky = (uint16_t)ky; e->gx = (uint16_t)gx; e->gy = (uint16_t)gy;
            e->near = (uint16_t)nr; e->far = (uint16_t)fr;
            e->pkx = (int32_t)(kx / dx); e->pgx = (int32_t)(gx / dx); e->pky = (int32_t)(ky / dy); e->pgy = (int32_t)(gy / dy);
            e->margin[0] = 6; e->margin[1] = 6;
            e->margin[2] = e->margin[3] = 6 * (e->pkx + e->pgx);
            e->margin[4] = e->margin[5] = 6 * (e->pky + e->pgy);
        } else {
            int64_t sx = s32at(b, o + 12), sy = s32at(b, o + 16);
            if (abs64(sx) < 1 || abs64(sx) > (1 << 30) || abs64(sy) < 1 || abs64(sy) > (1 << 30) || e->dx || e->dy || any_set(b, o + 20, o + 24)) FAIL(8);
            e->sx = (int32_t)sx; e->sy = (int32_t)sy;
        }
    }

    /* 9 the light */
    int light[3] = {s16at(b, 20), s16at(b, 22), s16at(b, 24)};
    for (int c = 0; c < 3; c++) if (light[c] > NMAX || light[c] < -NMAX) FAIL(9);

    /* 10 the camera: kind 0 fixed (target 0, no offset), 1 from the scene (an offset within the scene, p zero), 2
     * chasing an instance (back and up within 8192, yaw the constant 0); every angle spec valid */
    tx_cam cam;
    memset(&cam, 0, sizeof cam);
    cam.kind = (uint8_t)b[OFF_CAM]; cam.target = (uint8_t)b[OFF_CAM + 1]; cam.pos_off = (uint8_t)b[OFF_CAM + 2];
    for (int c = 0; c < 3; c++) cam.p[c] = (int16_t)s16at(b, OFF_CAM + 4 + 2 * c);
    for (int j = 0; j < 3; j++) cam.ang[j] = ang_at(b, OFF_CAM + 12 + 4 * j);
    {
        int ok;
        if (cam.kind == 0) ok = cam.target == 0 && cam.pos_off == CONST;
        else if (cam.kind == 1) ok = cam.target == 0 && cam.pos_off <= 58 && !cam.p[0] && !cam.p[1] && !cam.p[2];
        else if (cam.kind == 2)
            ok = cam.target < ni && cam.pos_off == CONST && cam.p[0] <= CAM_MAX && cam.p[0] >= -CAM_MAX && cam.p[1] <= CAM_MAX &&
                 cam.p[1] >= -CAM_MAX && cam.p[2] == 0 && cam.ang[0].off == CONST && cam.ang[0].k == 0 && cam.ang[0].lo == 0 &&
                 cam.ang[0].hi == 0;
        else ok = 0;
        for (int j = 0; j < 3; j++) ok = ok && ang_ok(cam.ang[j]);
        if (!ok) FAIL(10);
    }

    /* 11 the HUD: all zero when not in use; else its fields, and every digit within +-8191 in every mode */
    tx_hud hud;
    memset(&hud, 0, sizeof hud);
    if (!(flags & 1)) {
        if (any_set(b, OFF_HUD, OFF_HUD + HUD_SIZE)) FAIL(11);
    } else {
        const uint8_t *h = b + OFF_HUD;
        hud.on = 1; hud.flag_off = h[0]; hud.flag_mask = h[1]; hud.shade = h[2]; hud.pal = h[3]; hud.model = h[4];
        hud.nfields = h[5]; hud.step = h[6];
        int ok = hud.flag_off <= 63 && hud.flag_mask != 0 && hud.shade <= 63 && hud.pal <= 3 && hud.model >= nm &&
                 hud.nfields >= 1 && hud.nfields <= 4;
        for (unsigned j = 0; j < 4 && ok; j++) {
            uint32_t o = OFF_HUD + 8 + 8 * j;
            if (j >= hud.nfields) { ok = !any_set(b, o, o + 8); continue; }
            tx_hudf *f = &hud.f[j];
            f->num_off = b[o]; f->ndigits = b[o + 1]; f->x = (int16_t)s16at(b, o + 2); f->y = (int16_t)s16at(b, o + 4);
            ok = f->num_off <= 63 && f->ndigits >= 1 && f->ndigits <= 3;
            for (unsigned m = 1; m <= 4 && ok; m++) {
                if (!(modes >> m & 1)) continue;
                int64_t x = (abs64(f->x) + (int64_t)(f->ndigits - 1) * hud.step) * 16 + 255;
                ok = (x << proj[m - 1].hud_xs) <= COORD && abs64(f->y) * 16 + 255 <= COORD;
            }
        }
        for (int g = 0; g < 10; g++) hud.glyph[g] = h[40 + g];
        for (int s = 0; s < 7; s++)
            for (int c = 0; c < 4; c++) {
                hud.segs[s][c] = (int16_t)s16at(b, OFF_HUD + 52 + 8 * s + 2 * c);
                ok = ok && hud.segs[s][c] <= 255 && hud.segs[s][c] >= -255;
            }
        if (!ok) FAIL(11);
    }

    /* 12 the models: each record (counts, shading and its a and b, flags), then its arrays: the vertices within
     * 38400, the face indices below nv, the normals within 16384, each palette within 3 (or material below nmat),
     * and a two-sided face's normal on the side of its winding (n . ((v1 - v0) x (v2 - v0)) >= 0, in 64 bits) */
    uint8_t big[TX_MAX_MODELS];
    for (unsigned k = 0; k < nm; k++) {
        uint32_t r = o_rec + MREC_SIZE * k;
        unsigned nv = u16at(b, r), nf = u16at(b, r + 2), shading = b[r + 5], mfl = b[r + 6], a = b[r + 7], bb = b[r + 8];
        int ok = nv >= 1 && nv <= 256 && nf >= 1 && nf <= TX_MAX_FACES && shading <= TX_STEPS && !(mfl & ~TX_TWO_SIDED);
        if (shading == TX_FIXED) ok = ok && a <= 63 && bb == 0;
        else if (shading == TX_LINEAR) ok = ok && a + bb <= 63;
        else ok = ok && a == 0 && bb == 0 && nmat >= 1;
        if (!ok) FAIL(12);
        uint32_t ov = u32at(b, r + 12), of = ov + 12 * nv, on = of + 6 * nf, op = on + 6 * nf;
        int64_t vmax = 0;
        for (uint32_t i = 0; i < 3 * nv; i++) { int64_t c = abs64(s32at(b, ov + 4 * i)); if (c > vmax) vmax = c; }
        if (vmax > VMAX) FAIL(12);
#ifndef TX_MUT_NOIDX
        for (uint32_t i = 0; i < 3 * nf; i++) if (u16at(b, of + 2 * i) >= nv) FAIL(12);
#endif
        for (uint32_t i = 0; i < 3 * nf; i++) { int c = s16at(b, on + 2 * i); if (c > NMAX || c < -NMAX) FAIL(12); }
        for (uint32_t i = 0; i < nf; i++) if (shading == TX_STEPS ? b[op + i] >= nmat : b[op + i] > 3) FAIL(12);
        if (mfl & TX_TWO_SIDED)
            for (uint32_t i = 0; i < nf; i++) {
                int64_t p[3][3];
                for (int j = 0; j < 3; j++) {
                    uint32_t vo = ov + 12 * u16at(b, of + 6 * i + 2 * (uint32_t)j);
                    for (int c = 0; c < 3; c++) p[j][c] = s32at(b, vo + 4 * (uint32_t)c);
                }
                int64_t e1[3], e2[3];
                for (int c = 0; c < 3; c++) { e1[c] = p[1][c] - p[0][c]; e2[c] = p[2][c] - p[0][c]; }
                int64_t cr0 = e1[1] * e2[2] - e1[2] * e2[1], cr1 = e1[2] * e2[0] - e1[0] * e2[2], cr2 = e1[0] * e2[1] - e1[1] * e2[0];
                if (s16at(b, on + 6 * i) * cr0 + s16at(b, on + 6 * i + 2) * cr1 + s16at(b, on + 6 * i + 4) * cr2 < 0) FAIL(12);
            }
        big[k] = vmax > BIG;
    }

    /* 13 the instances: the model (and the models select can reach) below nmodels, each offset within the scene or
     * none, a static position only without an offset, masks only with a state byte, every angle spec valid */
    for (unsigned i = 0; i < ni; i++) {
        uint32_t o = o_inst + INST_SIZE * i;
        unsigned mo = b[o], po = b[o + 1], so = b[o + 2], shm = b[o + 3], pm = b[o + 4], pv = b[o + 5], sel = b[o + 6], sm = b[o + 7];
        int zero_pos = !s16at(b, o + 8) && !s16at(b, o + 10) && !s16at(b, o + 12);
        int ok = mo < nm && (po <= 58 || po == CONST) && (so <= 63 || so == CONST) && pv <= 3 && (pm || pv == 0);
        ok = ok && (sel <= 63 || sel == CONST) && (sel != CONST || sm == 0) && mo + sm < nm;
        ok = ok && (po == CONST || zero_pos) && (so != CONST || (shm == 0 && pm == 0));
        unsigned rc = version == 2 ? b[o + 14] : 0;
        ok = ok && rc <= nrect && (rc == 0 || po == CONST);              /* a rect object: a static place */
        for (int j = 0; j < 3; j++) ok = ok && ang_ok(ang_at(b, o + 16 + 4 * (uint32_t)j));
        if (!ok) FAIL(13);
    }

    /* 14 the faces the instances can bring a frame: each instance the most of the models it can select; at most
     * TX_FACE_BUDGET (4096), or PERSP_FACE_BUDGET (900) if a mode in modes is perspective */
    {
        uint32_t faces = 0, limit = TX_FACE_BUDGET;
        for (unsigned i = 0; i < ni; i++) {
            uint32_t o = o_inst + INST_SIZE * i, most = 0;
            for (unsigned k = b[o]; k <= (unsigned)b[o] + b[o + 7]; k++) {
                uint32_t nf = u16at(b, o_rec + MREC_SIZE * k + 2);
                if (nf > most) most = nf;
            }
            faces += most;
        }
#ifndef TX_MUT_NOPERSP
        for (unsigned m = 1; m <= 4; m++)
#ifdef TX_MUT_PERSPALL
            if (proj[m - 1].kind == TX_PERSP) { limit = PERSP_FACE_BUDGET; break; }
#else
            if ((modes >> m & 1) && proj[m - 1].kind == TX_PERSP) { limit = PERSP_FACE_BUDGET; break; }
#endif
#endif
        if (faces > limit) FAIL(14);
    }

    /* 15 the materials: 1-8 steps, the unused ones zero, the last one's threshold 0, palettes and shades in range,
     * the thresholds before the last strictly ascending */
    for (unsigned i = 0; i < nmat; i++) {
        uint32_t o = o_mat + MAT_SIZE * i;
        unsigned n = b[o];
        if (n < 1 || n > 8 || any_set(b, o + 4 + 4 * n, o + MAT_SIZE) || s16at(b, o + 4 + 4 * (n - 1)) != 0) FAIL(15);
        for (unsigned j = 0; j < n; j++) if (b[o + 4 + 4 * j + 2] > 3 || b[o + 4 + 4 * j + 3] > 63) FAIL(15);
        for (unsigned j = 0; j + 2 < n; j++) if (s16at(b, o + 4 + 4 * j) >= s16at(b, o + 8 + 4 * j)) FAIL(15);
    }

    /* 16 the converted world fits the arena */
    uint32_t sz = r4(sizeof(tx_world)) + r4((uint32_t)sizeof(tx_model) * nm) + r4((uint32_t)sizeof(tx_inst) * ni) +
                  r4((uint32_t)sizeof(tx_mat) * nmat) + r4((uint32_t)sizeof(tx_rect) * nrect);
    for (unsigned k = 0; k < nm; k++) {
        uint32_t r = o_rec + MREC_SIZE * k, nv = u16at(b, r), nf = u16at(b, r + 2);
        sz += r4(12 * nv) + 2 * r4(6 * nf) + r4(nf);
    }
    if (!arena || ((uintptr_t)arena % _Alignof(tx_world)) || sz > cap) FAIL(16);

    /* 17 the rects: the canvas or the full 160B picture (modes 0x10 or 0x08, not both), orthographic there; each x
     * even, w even and at least 2, h at least 1, within that mode's W x H (48 x 48 or 160 x 192, rule 8), its axis
     * (from its corner) within it, its scales within 1..2^30 (m below is the proj[] index) */
    if (nrect) {
#ifdef TX_MUT_RECT3
        unsigned m = modes == 0x10 ? 3 : 4;
#else
        unsigned m = modes == 0x10 ? 3 : modes == 0x08 ? 2 : 4;
#endif
        if (m == 4 || proj[m].kind != TX_ORTHO) FAIL(17);
#ifdef TX_MUT_RECTWH4
        unsigned W = proj[3].w, H = proj[3].h;
#else
        unsigned W = proj[m].w, H = proj[m].h;
#endif
        for (unsigned k = 0; k < nrect; k++) {
            uint32_t o = o_rect + RECT_SIZE * k;
            unsigned x = b[o], y = b[o + 1], w = b[o + 2], h = b[o + 3];
            int ox = s16at(b, o + 4), oy = s16at(b, o + 6);
            int64_t sx = s32at(b, o + 8), sy = s32at(b, o + 12);
            if ((x & 1) || (w & 1) || w < 2 || h < 1 || x + w > W || y + h > H) FAIL(17);
            if (ox < 0 || ox > 16 * (int)w - 1 || oy < 0 || oy > 16 * (int)h - 1) FAIL(17);
            if (abs64(sx) < 1 || abs64(sx) > (1 << 30) || abs64(sy) < 1 || abs64(sy) > (1 << 30)) FAIL(17);
        }
    }

#ifndef TX_TEST_SKIP18
    /* 18 the containment bound: for each instance with a rect, each model it can select, E = grow(csqrt(the largest
     * x^2 + y^2 + z^2 of its vertices)) + grow(csqrt(|pos|^2)) bounds the turned and placed vertices' |(x, y)| (the
     * rotations' rounding: trxworld.py's self-test recomputes the bound from tw_sin), X = ceil(E |sx| / 65536) and Y likewise how far the
     * projection moves a corner from the axis; each must fit the room on both sides of it */
    for (unsigned i = 0; i < ni; i++) {
        uint32_t o = o_inst + INST_SIZE * i;
        unsigned rc = version == 2 ? b[o + 14] : 0;
        if (!rc) continue;
        uint32_t ro = o_rect + RECT_SIZE * (rc - 1);
        int64_t px = s16at(b, o + 8), py = s16at(b, o + 10), pz = s16at(b, o + 12);
        uint64_t ep = grow(csqrt64((uint64_t)(px * px + py * py + pz * pz)));
        uint64_t w16 = 16u * b[ro + 2], h16 = 16u * b[ro + 3], ox = (uint64_t)s16at(b, ro + 4), oy = (uint64_t)s16at(b, ro + 6);
        uint64_t sx = (uint64_t)abs64(s32at(b, ro + 8)), sy = (uint64_t)abs64(s32at(b, ro + 12));
        for (unsigned k = b[o]; k <= (unsigned)b[o] + b[o + 7]; k++) {
            uint32_t r = o_rec + MREC_SIZE * k, nv = u16at(b, r), ov = u32at(b, r + 12);
            uint64_t vm = 0;
            for (uint32_t j = 0; j < nv; j++) {
                int64_t x = s32at(b, ov + 12 * j), y = s32at(b, ov + 12 * j + 4), z = s32at(b, ov + 12 * j + 8);
                uint64_t q = (uint64_t)(x * x + y * y + z * z);
                if (q > vm) vm = q;
            }
            uint64_t e = grow(csqrt64(vm)) + ep;
            uint64_t X = (e * sx + 65535u) >> 16, Y = (e * sy + 65535u) >> 16;
            if (X > ox || X > w16 - 1 - ox || Y > oy || Y > h16 - 1 - oy) FAIL(18);
        }
    }
#endif

#if !defined(TX_TEST_SKIP19) && !defined(TX_MUT_NO19)
    /* 19 (the last rule) the 48 x 48 canvas, retired: no bitstream shows mode 4 any more */
    if (modes & 0x10) FAIL(19);
#endif

    /* the conversion: everything is checked; the tables written in place */
    {
        uint8_t *A = (uint8_t *)arena;
        memset(A, 0, sz);
        tx_world *W = (tx_world *)A;
        uint32_t at = r4(sizeof(tx_world));
        tx_model *M = (tx_model *)(A + at); at += r4((uint32_t)sizeof(tx_model) * nm);
        tx_inst *I = (tx_inst *)(A + at); at += r4((uint32_t)sizeof(tx_inst) * ni);
        tx_mat *T = (tx_mat *)(A + at); at += r4((uint32_t)sizeof(tx_mat) * nmat);
        tx_rect *R = (tx_rect *)(A + at); at += r4((uint32_t)sizeof(tx_rect) * nrect);
        W->modes = (uint8_t)modes; W->flags = (uint8_t)flags; W->pairs = (uint8_t)pairs;
        W->nmodels = (uint8_t)nm; W->ninst = (uint8_t)ni; W->nmat = (uint8_t)nmat;
        for (int c = 0; c < 3; c++) W->light[c] = (int16_t)light[c];
        for (int m = 0; m < 4; m++) W->proj[m] = proj[m];
        W->cam = cam;
        W->hud = hud;
        for (unsigned i = 0; i < nmat; i++) {
            uint32_t o = o_mat + MAT_SIZE * i;
            T[i].n = b[o];
            for (unsigned j = 0; j < 8; j++) {
                T[i].s[j].thr = (int16_t)s16at(b, o + 4 + 4 * j);
                T[i].s[j].pal = b[o + 6 + 4 * j]; T[i].s[j].shade = b[o + 7 + 4 * j];
            }
        }
        for (unsigned k = 0; k < nm; k++) {
            uint32_t r = o_rec + MREC_SIZE * k, nv = u16at(b, r), nf = u16at(b, r + 2);
            uint32_t ov = u32at(b, r + 12), of = ov + 12 * nv, on = of + 6 * nf, op = on + 6 * nf;
            int32_t (*v)[3] = (int32_t (*)[3])(A + at); at += r4(12 * nv);
            uint16_t (*f)[3] = (uint16_t (*)[3])(A + at); at += r4(6 * nf);
            int16_t (*n)[3] = (int16_t (*)[3])(A + at); at += r4(6 * nf);
            uint8_t *p = A + at; at += r4(nf);
            for (uint32_t i = 0; i < nv; i++) for (int c = 0; c < 3; c++) v[i][c] = s32at(b, ov + 12 * i + 4 * (uint32_t)c);
            for (uint32_t i = 0; i < nf; i++)
                for (int c = 0; c < 3; c++) {
                    f[i][c] = (uint16_t)u16at(b, of + 6 * i + 2 * (uint32_t)c);
                    n[i][c] = (int16_t)s16at(b, on + 6 * i + 2 * (uint32_t)c);
                }
            for (uint32_t i = 0; i < nf; i++) p[i] = b[op + i];
            M[k].nv = (uint16_t)nv; M[k].nf = (uint16_t)nf; M[k].layer = b[r + 4]; M[k].shading = b[r + 5];
            M[k].flags = b[r + 6]; M[k].a = b[r + 7]; M[k].b = b[r + 8]; M[k].big = big[k];
            M[k].v = (const int32_t (*)[3])v; M[k].f = (const uint16_t (*)[3])f; M[k].n = (const int16_t (*)[3])n; M[k].p = p;
        }
        for (unsigned i = 0; i < ni; i++) {
            uint32_t o = o_inst + INST_SIZE * i;
            I[i].model = b[o]; I[i].pos_off = b[o + 1]; I[i].st_off = b[o + 2]; I[i].show_mask = b[o + 3];
            I[i].pal_mask = b[o + 4]; I[i].pal_value = b[o + 5]; I[i].sel_off = b[o + 6]; I[i].sel_mask = b[o + 7];
            for (int c = 0; c < 3; c++) I[i].pos[c] = (int16_t)s16at(b, o + 8 + 2 * (uint32_t)c);
            for (int j = 0; j < 3; j++) I[i].ang[j] = ang_at(b, o + 16 + 4 * (uint32_t)j);
            I[i].rect = version == 2 ? b[o + 14] : 0;
        }
        for (unsigned k = 0; k < nrect; k++) {
            uint32_t o = o_rect + RECT_SIZE * k;
            unsigned x = b[o], y = b[o + 1], w = b[o + 2], h = b[o + 3];
            R[k].x = (uint8_t)x; R[k].y = (uint8_t)y; R[k].w = (uint8_t)w; R[k].h = (uint8_t)h;
            R[k].ox = (int16_t)(16 * (int)x + s16at(b, o + 4)); R[k].oy = (int16_t)(16 * (int)y + s16at(b, o + 6));
            R[k].lx0 = (int16_t)(16 * x); R[k].lx1 = (int16_t)(16 * (x + w) - 1);
            R[k].ly0 = (int16_t)(16 * y); R[k].ly1 = (int16_t)(16 * (y + h) - 1);
            R[k].sx = s32at(b, o + 8); R[k].sy = s32at(b, o + 12);
        }
        W->models = M; W->inst = I; W->mats = nmat ? T : NULL;
        W->rects = nrect ? R : NULL; W->nrect = (uint8_t)nrect;
        res = W;
    }
out:
    if (err) *err = code;
    if (why) *why = code ? why_of[code] : NULL;
    return res;
#undef FAIL
}
