/* TRIXIE's geometry on the RP2354: tools/trixie/scene.py's frame_w in C (see there and trixie_geom.h), one engine
 * driven by a world. Every division and shift rounds down, as Python's // and >> do (fdiv; >> of a negative int64 is
 * arithmetic in GCC).
 *
 * The test builds (firmware/trixie/test/run.sh) can plant one mistake each, to show that a comparison catches it:
 * TX_MUT_LAYER (every layer 1), TX_MUT_REC14 (14-byte records in every mode), TX_MUT_NOPAIRS (no shade bit 6),
 * TX_MUT_STEPLE (a material's step taken at lit <= thr), TX_MUT_TWOSIDE (two-sided faces culled as one-sided),
 * TX_MUT_LIGHTWORLD (LIGHT_CAM ignored), TX_MUT_ORTHO (the orthographic scale >> 15), TX_MUT_ANGK (an angle spec's
 * gain ignored), TX_MUT_SEL (model select ignored), TX_MUT_CAPSORT (the cap of TX_MAX_TRIS taken after the sort, not
 * in the order made), TX_MUT_HUDLAST (a HUD number's first digits kept), TX_MUT_NODX (the clip planes not reduced by
 * DX and DY), TX_MUT_NODROP (no drop of a face with a corner outside +-8191), TX_MUT_NOCAPSTOP (the faces after the
 * cap still looked at), TX_MUT_NOSTALL (tx_serve_w without its stall bound), TX_MUT_NOABORT (tx_serve_w's wait not
 * asking the link's abort), TX_MUT_PARTREC (tx_serve_w sending part of a record), TX_MUT_RECTCAM (the camera subtracted
 * for an object with a rect), TX_MUT_RECTAXIS (the mode's ox, oy, sx, sy used for it), TX_MUT_NOGUARD (its faces
 * dropped by the +-8191 test, not by its rectangle). None is ever built for the cart. */
#include "trixie_geom.h"
#include "trixie_world.h"
#include <string.h>

#define Q 14
typedef int64_t i64;
typedef int32_t i32;

/* Most of the arithmetic is 32-bit (on the 2600's ELF build an ARMv6-M has no 64-bit multiply or any divide, and a
 * library call for each costs tens to hundreds of instructions). Where it is, the true value fits in 32 bits for any
 * scene of a world that passed the load checks (trixie_wload.c; the bounds are by each, and the demo's sea corners,
 * +-38400, are the largest a world may have; the positions are 16-bit), so the result is Python's. Sums are taken
 * modulo 2^32 (acc: unsigned, so no C overflow) and only the final value has to fit. The host test builds with
 * TX_CHECK, where acc is 64-bit and every such value is checked to fit, as are the world's indices. */
#ifdef TX_CHECK
#include <stdio.h>
#include <stdlib.h>
typedef i64 acc;
static i32 fit(i64 v, int line) { if (v != (i32)v) { fprintf(stderr, "trixie_geom.c:%d: %lld does not fit 32 bits\n", line, (long long)v); abort(); } return (i32)v; }
#define FIT(v) fit((v), __LINE__)
static void chk(int ok, int line) { if (!ok) { fprintf(stderr, "trixie_geom.c:%d: the world is not as loaded\n", line); abort(); } }
#define CHK(c) chk((c), __LINE__)
#else
typedef uint32_t acc;
#define FIT(v) ((i32)(v))
#define CHK(c) ((void)0)
#endif

static i32 fdiv32(i32 a, i32 b)
{
    i32 q = a / b;
    if ((a - q * b != 0) && ((a < 0) != (b < 0))) q--;
    return q;
}
static i64 fdiv(i64 a, i64 b)
{
    if (a == (i32)a && b == (i32)b && a != INT32_MIN) return fdiv32((i32)a, (i32)b);
    i64 q = a / b;
    if ((a - q * b != 0) && ((a < 0) != (b < 0))) q--;
    return q;
}

static int s16(const uint8_t *b, int i) { return (int16_t)(b[i] | b[i + 1] << 8); }
static int s8(uint8_t v) { return (int8_t)v; }
static i32 tsin(int a) { return tw_sin[a & 255]; }
static i32 tcos(int a) { return tw_sin[(a + 64) & 255]; }

/* rotations: entries |m| <= 16384 and a little (Q14, rounded sines) */
typedef struct { i32 m[3][3]; } mat;

static mat mul(const mat *A, const mat *B)        /* terms < 2^28, three of them < 2^30 */
{
    mat r;
    for (int i = 0; i < 3; i++)
        for (int j = 0; j < 3; j++)
            r.m[i][j] = FIT((acc)A->m[i][0] * B->m[0][j] + (acc)A->m[i][1] * B->m[1][j] + (acc)A->m[i][2] * B->m[2][j]) >> Q;
    return r;
}

static mat tr(const mat *A)
{
    mat r;
    for (int i = 0; i < 3; i++) for (int j = 0; j < 3; j++) r.m[i][j] = A->m[j][i];
    return r;
}

/* a rotation of a vertex (|v| <= 38400: 3 x 16386 x 38400 < 2^31) or of a normal (<= 16384) */
static void apply(const mat *M, const i32 v[3], i32 out[3])
{
    for (int i = 0; i < 3; i++) out[i] = FIT((acc)M->m[i][0] * v[0] + (acc)M->m[i][1] * v[1] + (acc)M->m[i][2] * v[2]) >> Q;
}
/* of an object's place relative to the camera (up to 2^17 each way: in 64 bits; once an object) */
static void apply64(const mat *M, const i32 v[3], i32 out[3])
{
    for (int i = 0; i < 3; i++) out[i] = (i32)(((i64)M->m[i][0] * v[0] + (i64)M->m[i][1] * v[1] + (i64)M->m[i][2] * v[2]) >> Q);
}

/* rot(yaw, pitch, roll) = Ry(yaw) (Rx(pitch) Rz(roll)); rot(0, 0, 0) is exactly the identity */
static mat rot(int yaw, int pitch, int roll)
{
    i32 cy = tcos(yaw), sy = tsin(yaw), cp = tcos(pitch), sp = tsin(pitch), cr = tcos(roll), sr = tsin(roll);
    mat ry = {{{cy, 0, sy}, {0, 1 << Q, 0}, {-sy, 0, cy}}};
    mat rx = {{{1 << Q, 0, 0}, {0, cp, sp}, {0, -sp, cp}}};
    mat rz = {{{cr, -sr, 0}, {sr, cr, 0}, {0, 0, 1 << Q}}};
    mat t = mul(&rx, &rz);
    return mul(&ry, &t);
}

/* An angle spec's angle: a constant, or the scene's byte times k / 64 (floor) within lo..hi */
static int ang(const tx_ang *a, const uint8_t *b)
{
    if (a->off == 0xFF) return a->lo;
    CHK(a->off < 64);
#ifdef TX_MUT_ANGK
    int v = s8(b[a->off]);
#else
    int v = (s8(b[a->off]) * a->k) >> 6;
#endif
    return v < a->lo ? a->lo : v > a->hi ? a->hi : v;
}

static void pos_at(const uint8_t *b, int off, i32 p[3])
{
    CHK(off <= 58);
    p[0] = s16(b, off); p[1] = s16(b, off + 2); p[2] = s16(b, off + 4);
}
static void inst_pos(const tx_inst *in, const uint8_t *b, i32 p[3])
{
    if (in->pos_off == 0xFF) { p[0] = in->pos[0]; p[1] = in->pos[1]; p[2] = in->pos[2]; }
    else pos_at(b, in->pos_off, p);
}

/* The perspective clip planes (inside where the distance is >= 0): z - NEAR, FAR - z, then the screen's edges
 * (pKX 0 pGX) (-pKX 0 pGX) (0 pKY pGY) (0 -pKY pGY), the world's KX and GX divided by its DX, KY and GY by DY (the same
 * signs and the same crossings, smaller numbers). The camera-space points are < 2^19 (an object's place turned, a
 * vertex turned) and the reduced sums <= 4000 (a load check), so the distances < 4000 x 2^19 < 2^31. A point a clip
 * makes lies between two such, so within the same bounds. */
#ifdef TX_MUT_NODX
#define PKX(P) ((i32)(P)->kx)
#define PGX(P) ((i32)(P)->gx)
#define PKY(P) ((i32)(P)->ky)
#define PGY(P) ((i32)(P)->gy)
#define MARGIN(P, pl) ((pl) < 2 ? 6 : (pl) < 4 ? 6 * (PKX(P) + PGX(P)) : 6 * (PKY(P) + PGY(P)))
#else
#define PKX(P) ((P)->pkx)
#define PGX(P) ((P)->pgx)
#define PKY(P) ((P)->pky)
#define PGY(P) ((P)->pgy)
#define MARGIN(P, pl) ((P)->margin[pl])
#endif
static i32 dist(int pl, const i32 *v, const tx_proj *P)
{
    switch (pl) {
    case 0: return v[2] - P->near;
    case 1: return P->far - v[2];
    case 2: return FIT((acc)PKX(P) * v[0] + (acc)PGX(P) * v[2]);
    case 3: return FIT((acc)PGX(P) * v[2] - (acc)PKX(P) * v[0]);
    case 4: return FIT((acc)PKY(P) * v[1] + (acc)PGY(P) * v[2]);
    default: return FIT((acc)PGY(P) * v[2] - (acc)PKY(P) * v[1]);
    }
}

/* An object all of whose points are outside one plane by more than the clip's rounding can move a point (under 1 a
 * coordinate a clip, five clips before the last: 6 x the plane's |a| + |b| + |c|, the world's margin) gives no
 * triangle: skipped whole. */
static int outside(i32 (*vs)[3], int nv, const tx_proj *P)
{
    for (int pl = 0; pl < 6; pl++) {
        i32 mg = MARGIN(P, pl);
        int i = 0;
        while (i < nv && dist(pl, vs[i], P) <= -mg) i++;
        if (i == nv) return 1;
    }
    return 0;
}

static int lex_le(const i32 *a, const i32 *b)
{
    for (int i = 0; i < 3; i++) { if (a[i] != b[i]) return a[i] < b[i]; }
    return 1;
}

#define MAXP 12
/* Sutherland-Hodgman against the six planes; returns the vertex count (0: nothing left). */
static int clip(i32 poly[MAXP][3], int n, const tx_proj *P)
{
    i32 tmpb[MAXP][3];
    i32 (*src)[3] = poly, (*tmp)[3] = tmpb;              /* (the two buffers by turns: no copy back after each plane) */
    for (int pl = 0; pl < 6; pl++) {
        if (n < 3) return 0;
        int m = 0, out = 0;
        i32 d[MAXP];
        for (int k = 0; k < n; k++) { d[k] = dist(pl, src[k], P); out |= d[k] < 0; }
        if (!out) continue;                                  /* (all inside: the polygon as it was) */
        for (int k = 0; k < n; k++) {
            int k1 = k + 1 < n ? k + 1 : 0;
            const i32 *a = src[k], *b = src[k1];
            i32 da = d[k], db = d[k1];
            if (da >= 0) { tmp[m][0] = a[0]; tmp[m][1] = a[1]; tmp[m][2] = a[2]; m++; }
            if ((da >= 0) != (db >= 0)) {
                const i32 *u = a, *v = b; i64 du = da, dv = db;
                if (!lex_le(a, b)) { u = b; v = a; du = db; dv = da; }
                for (int i = 0; i < 3; i++) tmp[m][i] = (i32)(u[i] + fdiv((i64)(v[i] - u[i]) * du, du - dv));
                m++;
                TX_TICK(2600);
            }
        }
        i32 (*sw)[3] = src; src = tmp; tmp = sw;
        n = m;
    }
    if (src != poly && n >= 3) memcpy(poly, src, sizeof(i32) * 3 * (size_t)n);
    return n >= 3 ? n : 0;
}

/* an object of the frame: an instance shown, its model (select applied), its rotation, its place, its palette or -1,
 * its rectangle or NULL */
typedef struct { const tx_model *m; mat R; i32 pos[3]; int16_t pal; uint8_t mid; const tx_rect *rc; } tx_obj;
#ifdef TX_MUT_CAPSORT
#define TX_KEYS 8192                /* (the mutant makes every triangle, up to this, and caps after the sort) */
#else
#define TX_KEYS TX_MAX_TRIS
#endif
/* the working memory (about 37 KB): on the cart (TX_WORK_ADDR) in the ARM games' memory, which nothing else uses
 * while a TRIXIE game runs; on the host and in the 2600's ELF game, static */
typedef struct { uint64_t keys[TX_KEYS]; tx_tri raw[TX_KEYS]; uint64_t tmpk[TX_KEYS]; i32 vs[TX_MAX_VERTS][3];
                 uint8_t oc[TX_MAX_VERTS];
                 tx_obj objs[TX_MAX_INST]; int dropped, full, seen; } tx_work;
#ifdef TX_WORK_ADDR
#define WK ((tx_work *)(TX_WORK_ADDR))
#else
static tx_work wk_mem;
#define WK (&wk_mem)
#endif
#ifndef TX_MUT_CAPSORT
_Static_assert(sizeof(tx_work) <= TX_WORK_SIZE, "the geometry's working memory");
#endif
_Static_assert(sizeof(tx_tri) == 16, "tx_tri: 16 bytes");
_Static_assert(sizeof(tx_rect) == 24, "tx_rect: 24 bytes (trxworld.RECT_CSIZE)");
_Static_assert(sizeof(tx_inst) == 28, "tx_inst: 28 bytes (trxworld.struct_sizes)");
#define keys (WK->keys)
#define raw (WK->raw)
#define tmpk (WK->tmpk)

/* a key: the layer, then the depth far to near, then the order made; ascending as unsigned 64-bit words */
static inline uint64_t mkkey(unsigned layer, i32 zs, int seq)
{
    return (uint64_t)layer << 48 | (uint64_t)(uint32_t)~((uint32_t)zs ^ 0x80000000u) << 16 | (uint16_t)seq;
}

/* the sort: bottom-up merges between keys and tmpk by turns (stable; the keys are unique anyway); returns the buffer
 * the sorted keys are in */
static const uint64_t *ksort(int n)
{
    uint64_t *a = keys, *b = tmpk;
    for (int w = 1; w < n; w *= 2) {
        for (int s = 0; s < n; s += 2 * w) {
            int m = s + w < n ? s + w : n, e = s + 2 * w < n ? s + 2 * w : n, i = s, j = m, o = s;
            while (i < m && j < e) b[o++] = a[j] < a[i] ? a[j++] : a[i++];
            while (i < m) b[o++] = a[i++];
            while (j < e) b[o++] = a[j++];
        }
        uint64_t *sw = a; a = b; b = sw;
        TX_TICK(400 + 60 * n);
    }
    return a;
}

/* The HUD: each field's number (decimal, no leading zeros, its last ndigits digits) drawn left to right, each lit
 * segment of a digit's glyph as two triangles; x scaled by 2^hud_xs (320B). Appended while there is room. */
static int hud(const tx_hud *h, const tx_proj *P, const uint8_t *b, tx_tri *out, int at, int max)
{
    int xm = 1 << P->hud_xs, nfl = h->nfields < 4 ? h->nfields : 4;
    for (int f = 0; f < nfl; f++) {
        const tx_hudf *fd = &h->f[f];
        CHK(fd->num_off < 64);
        int v = b[fd->num_off], all[3], na = 0, digits[3], nd = 0;
        if (v >= 100) all[na++] = v / 100;
        if (v >= 10) all[na++] = v / 10 % 10;
        all[na++] = v % 10;
#ifdef TX_MUT_HUDLAST
        for (int k = 0; k < na && k < fd->ndigits; k++) digits[nd++] = all[k];
#else
        for (int k = na > fd->ndigits ? na - fd->ndigits : 0; k < na; k++) digits[nd++] = all[k];
#endif
        for (int k = 0; k < nd; k++) {
            int x0 = (fd->x + k * h->step) * 16 * xm, y0 = fd->y * 16;
            for (int s = 0; s < 7; s++) {
                if (!(h->glyph[digits[k]] >> s & 1)) continue;
                int a = h->segs[s][0] * xm, c = h->segs[s][1], e = h->segs[s][2] * xm, g = h->segs[s][3];
                if (at < max) out[at++] = (tx_tri){(int16_t)(x0 + a), (int16_t)(y0 + c), (int16_t)(x0 + e), (int16_t)(y0 + c), (int16_t)(x0 + e), (int16_t)(y0 + g), h->shade, h->pal, h->model};
                if (at < max) out[at++] = (tx_tri){(int16_t)(x0 + a), (int16_t)(y0 + c), (int16_t)(x0 + e), (int16_t)(y0 + g), (int16_t)(x0 + a), (int16_t)(y0 + g), h->shade, h->pal, h->model};
            }
        }
    }
    return at;
}

#define COORD 8191                  /* the rasterizer's coordinates: within +-8191 (1/16 pixel) */

int tx_frame_w(const tx_world *w, int mode, const uint8_t b[64], tx_tri *out, int max, uint32_t models, int hud_on)
{
    WK->dropped = 0; WK->full = 0; WK->seen = 0;
    if (!w || mode < 1 || mode > 4 || !(w->modes >> mode & 1)) return 0;
    const tx_proj *P = &w->proj[mode - 1];
    int persp = P->kind == TX_PERSP;

    /* the camera: fixed, from the scene, or chasing an instance (its place and yaw, whether it is shown or not) */
    const tx_cam *cm = &w->cam;
    i32 C[3]; int cy;
    if (cm->kind == 2) {
        CHK(cm->target < w->ninst);
        const tx_inst *t = &w->inst[cm->target];
        i32 T[3]; inst_pos(t, b, T);
        int Y = ang(&t->ang[0], b);
        C[0] = T[0] - ((cm->p[0] * tsin(Y)) >> Q); C[1] = T[1] + cm->p[1]; C[2] = T[2] - ((cm->p[0] * tcos(Y)) >> Q);
        cy = Y;
    } else {
        if (cm->kind == 1) pos_at(b, cm->pos_off, C);
        else { C[0] = cm->p[0]; C[1] = cm->p[1]; C[2] = cm->p[2]; }
        cy = ang(&cm->ang[0], b);
    }
    mat rc = rot(cy, ang(&cm->ang[1], b), ang(&cm->ang[2], b)), rct = tr(&rc);

    /* the objects, in the world's order (its order decides the sort's ties) */
    tx_obj *objs = WK->objs;
    int no = 0;
    for (int i = 0; i < w->ninst && no < TX_MAX_INST; i++) {
        const tx_inst *in = &w->inst[i];
        int st = 0;
        if (in->st_off != 0xFF) { CHK(in->st_off < 64); st = b[in->st_off]; }
        if (in->show_mask && !(st & in->show_mask)) continue;
        int mid = in->model;
#ifndef TX_MUT_SEL
        if (in->sel_off != 0xFF) { CHK(in->sel_off < 64); mid += b[in->sel_off] & in->sel_mask; }
#endif
        CHK(mid < w->nmodels);
        tx_obj *o = &objs[no++];
        o->mid = (uint8_t)mid; o->m = &w->models[mid];
        o->pal = (int16_t)(in->pal_mask && (st & in->pal_mask) ? in->pal_value : -1);
        o->R = rot(ang(&in->ang[0], b), ang(&in->ang[1], b), ang(&in->ang[2], b));
        inst_pos(in, b, o->pos);
        CHK(in->rect <= w->nrect);
        o->rc = in->rect ? &w->rects[in->rect - 1] : NULL;
    }

    TX_TICK(16000);                                       /* (the camera, the objects' rotations) */
    int nt = 0, seq = 0;
    i32 (*vs)[3] = WK->vs;
    for (int k = 0; k < no; k++) {
        const tx_obj *o = &objs[k];
        if (o->mid >= 32 || !(models >> o->mid & 1)) continue;
#ifndef TX_MUT_NOCAPSTOP
        if (nt >= TX_KEYS) { WK->full = 1; break; }       /* the cap reached: no object after it is looked at */
#endif
        const tx_model *m = o->m;
        CHK(m->nv <= TX_MAX_VERTS);
        if (m->nv > TX_MAX_VERTS) continue;               /* (never, for a loaded world: the vertices' room) */
        mat M = mul(&rct, &o->R);
        i32 d[3] = {o->pos[0] - C[0], o->pos[1] - C[1], o->pos[2] - C[2]}, t[3];
#ifndef TX_MUT_RECTCAM
        if (o->rc) { d[0] = o->pos[0]; d[1] = o->pos[1]; d[2] = o->pos[2]; }   /* a rect object: its place, no camera */
#endif
        apply64(&rct, d, t);
        for (int i = 0; i < m->nv; i++) {
            i32 v[3] = {m->v[i][0], m->v[i][1], m->v[i][2]}, r[3];
            apply(&M, v, r);
            for (int c = 0; c < 3; c++) vs[i][c] = r[c] + t[c];
        }
        TX_TICK(800 + 150 * m->nv);
        int out = persp && outside(vs, m->nv, P);
        TX_TICK(100 + 40 * m->nv);
        if (out) continue;
        uint8_t *oc = WK->oc;
        if (persp)
            for (int i = 0; i < m->nv; i++) {
                int c = 0;
                for (int pl = 0; pl < 6; pl++) c |= (dist(pl, vs[i], P) < 0) << pl;
                oc[i] = (uint8_t)c;
            }
#ifdef TX_MUT_LIGHTWORLD
        const mat *LR = &o->R;
#else
        const mat *LR = (w->flags & TX_LIGHT_CAM) ? &M : &o->R;  /* the light in camera space, or the world's */
#endif
#ifdef TX_MUT_TWOSIDE
        int two = 0;
#else
        int two = m->flags & TX_TWO_SIDED;
#endif
        for (int fi = 0; fi < m->nf; fi++) {
#ifndef TX_MUT_NOCAPSTOP
            if (nt >= TX_KEYS) { WK->full = 1; break; }   /* nor any face (the triangles made are the same: the cap is
                                                           * in the order made; only the time and tx_dropped change) */
#endif
            WK->seen++;                                   /* (the faces looked at: the cap's stop, checked by the tests) */
            CHK(m->f[fi][0] < m->nv && m->f[fi][1] < m->nv && m->f[fi][2] < m->nv);
            const i32 *v0 = vs[m->f[fi][0]], *v1 = vs[m->f[fi][1]], *v2 = vs[m->f[fi][2]];
            TX_TICK(m->big ? 1200 : 450);
            /* facing away: s >= 0. Perspective, (v1 - v0) x (v2 - v0) . v0: a big model's in 64 bits (as v0 . (v1 x v2),
             * the same value: < 2^58); the other models' vertices are within 2560 (turned: 7681), so the edges' cross
             * product fits 32. Orthographic, the screen-space winding of camera x and y. */
            i64 s;
            if (!persp) {
                i32 e1x = v1[0] - v0[0], e1y = v1[1] - v0[1], e2x = v2[0] - v0[0], e2y = v2[1] - v0[1];
                s = (i64)e1x * e2y - (i64)e1y * e2x;
            } else if (m->big) {
                i64 c0 = (i64)v1[1] * v2[2] - (i64)v1[2] * v2[1], c1 = (i64)v1[2] * v2[0] - (i64)v1[0] * v2[2], c2 = (i64)v1[0] * v2[1] - (i64)v1[1] * v2[0];
                s = c0 * v0[0] + c1 * v0[1] + c2 * v0[2];
            } else {
                i32 e1[3] = {v1[0] - v0[0], v1[1] - v0[1], v1[2] - v0[2]}, e2[3] = {v2[0] - v0[0], v2[1] - v0[1], v2[2] - v0[2]};
                i32 n0 = FIT((acc)e1[1] * e2[2] - (acc)e1[2] * e2[1]), n1 = FIT((acc)e1[2] * e2[0] - (acc)e1[0] * e2[2]), n2 = FIT((acc)e1[0] * e2[1] - (acc)e1[1] * e2[0]);
                s = (i64)n0 * v0[0] + (i64)n1 * v0[1] + (i64)n2 * v0[2];
            }
            int flip = 0;
            if (s >= 0) {
                if (!two) continue;
                flip = 1;                                 /* a two-sided face seen from behind: its normal turned round */
            }
            int shade, pal;
            if (m->shading == TX_FIXED) { shade = m->a; pal = m->p[fi]; }
            else {
                i32 nm[3] = {m->n[fi][0], m->n[fi][1], m->n[fi][2]}, nw[3];
                apply(LR, nm, nw);
                if (flip) { nw[0] = -nw[0]; nw[1] = -nw[1]; nw[2] = -nw[2]; }
                i32 lit = FIT((acc)nw[0] * w->light[0] + (acc)nw[1] * w->light[1] + (acc)nw[2] * w->light[2]) >> Q;
                if (m->shading == TX_LINEAR) {
                    if (lit < 0) lit = 0;
                    shade = m->a + (int)((lit * m->b) >> Q);
                    pal = m->p[fi];
                } else {
                    CHK(m->p[fi] < w->nmat);
                    const tx_mat *mt = &w->mats[m->p[fi]];
                    int j = 0;
#ifdef TX_MUT_STEPLE
                    while (j < mt->n - 1 && !(lit <= mt->s[j].thr)) j++;
#else
                    while (j < mt->n - 1 && !(lit < mt->s[j].thr)) j++;
#endif
                    shade = mt->s[j].shade; pal = mt->s[j].pal;
                }
            }
            if (shade > 63) shade = 63;
            if (o->pal >= 0) pal = o->pal;
            i32 poly[MAXP][3];
            const i32 *pp[MAXP];                          /* the polygon's corners: the face's own, or the clip's */
            int np;
            i64 xs[MAXP], ys[MAXP];
            int inside = persp && !(oc[m->f[fi][0]] | oc[m->f[fi][1]] | oc[m->f[fi][2]]);
            if (inside || !persp) { pp[0] = v0; pp[1] = v1; pp[2] = v2; }   /* (orthographic: never clipped) */
            else {
                memcpy(poly[0], v0, sizeof poly[0]); memcpy(poly[1], v1, sizeof poly[1]); memcpy(poly[2], v2, sizeof poly[2]);
                for (int i = 0; i < MAXP; i++) pp[i] = poly[i];
            }
            if (persp) {
                np = inside ? 3 : clip(poly, 3, P);
                TX_TICK(1100);
                if (!np) continue;
                /* |v| < 2^19 and KX, KY <= 4095: the products < 2^31; z >= NEAR >= 1 after the clip */
                for (int i = 0; i < np; i++) {
                    xs[i] = (i64)P->ox + fdiv32(FIT((acc)pp[i][0] * P->kx), pp[i][2]);
                    ys[i] = (i64)P->oy - fdiv32(FIT((acc)pp[i][1] * P->ky), pp[i][2]);
                }
                TX_TICK(400 * np);
            } else {
                np = 3;
                TX_TICK(1100);
#ifdef TX_MUT_ORTHO
                const int sh = 15;
#else
                const int sh = 16;
#endif
#ifdef TX_MUT_RECTAXIS
                const tx_rect *ra = NULL;
#else
                const tx_rect *ra = o->rc;
#endif
                if (ra) {                                 /* a rect object: the rectangle's axis and scales */
                    for (int i = 0; i < 3; i++) {
                        xs[i] = (i64)ra->ox + (((i64)pp[i][0] * ra->sx) >> 16);
                        ys[i] = (i64)ra->oy - (((i64)pp[i][1] * ra->sy) >> 16);
                    }
                } else {
                    for (int i = 0; i < 3; i++) {
                        xs[i] = (i64)P->ox + (((i64)pp[i][0] * P->sx) >> sh);
                        ys[i] = (i64)P->oy - (((i64)pp[i][1] * P->sy) >> sh);
                    }
                }
                TX_TICK(400 * 3);
            }
            int far_out = 0;
#ifndef TX_MUT_NODROP
            for (int i = 0; i < np; i++) far_out |= xs[i] < -COORD || xs[i] > COORD || ys[i] < -COORD || ys[i] > COORD;
#endif
#ifndef TX_MUT_NOGUARD
            /* the guard, for a rect object: a corner outside its rectangle (which lies inside +-8191, so this replaces
             * the test above for these faces; after it, so that the other faces' path is as it was) */
            if (!far_out && o->rc) {
                const tx_rect *rc = o->rc;
                for (int i = 0; i < np; i++) far_out |= xs[i] < rc->lx0 || xs[i] > rc->lx1 || ys[i] < rc->ly0 || ys[i] > rc->ly1;
            }
#endif
            if (far_out) { WK->dropped++; continue; }     /* (a corner the rasterizer cannot take: the whole face) */
            if (nt + np - 2 > TX_KEYS) WK->full = 1;     /* (this face's fan cut short by the cap) */
#ifdef TX_MUT_CAPSORT
            for (int i = 1; i < np - 1 && nt < TX_KEYS; i++) {
#else
            for (int i = 1; i < np - 1 && nt < TX_MAX_TRIS; i++) {
#endif
#ifdef TX_MUT_LAYER
                keys[nt] = mkkey(1, pp[0][2] + pp[i][2] + pp[i + 1][2], seq++);
#else
                keys[nt] = mkkey(m->layer, pp[0][2] + pp[i][2] + pp[i + 1][2], seq++);
#endif
                raw[nt] = (tx_tri){(int16_t)xs[0], (int16_t)ys[0], (int16_t)xs[i], (int16_t)ys[i], (int16_t)xs[i + 1], (int16_t)ys[i + 1], (uint8_t)shade, (uint8_t)pal, o->mid};
                nt++;
            }
        }
    }
    const uint64_t *sorted = ksort(nt);
    int n = 0;
#ifdef TX_MUT_CAPSORT
    for (int i = 0; i < nt && n < max && n < TX_MAX_TRIS; i++) out[n++] = raw[(uint16_t)sorted[i]];
#else
    for (int i = 0; i < nt && n < max; i++) out[n++] = raw[(uint16_t)sorted[i]];
#endif
    TX_TICK(200 + 60 * nt);
    const tx_hud *h = &w->hud;
    if (h->on && hud_on) {
        CHK(h->flag_off < 64);
        if (b[h->flag_off] & h->flag_mask) n = hud(h, P, b, out, n, max);
    }
    return n;
}

int tx_dropped(void) { return WK->dropped; }
int tx_full(void) { return WK->full; }
int tx_seen(void) { return WK->seen; }

const tx_world *tx_demo_world(void) { return &tw_demo; }

int tx_frame(const uint8_t b[64], tx_tri *out, int max) { return tx_frame_w(&tw_demo, TXF_160B, b, out, max, 0xFFFFFFFFu, 1); }

int tx_frame_sel(const uint8_t b[64], tx_tri *out, int max, unsigned models, int hud_on)
{
    return tx_frame_w(&tw_demo, TXF_160B, b, out, max, models, hud_on);
}

int tx_rec_len(int mode)
{
#ifdef TX_MUT_REC14
    (void)mode; return 14;
#else
    return mode == TXF_160A || mode == TXF_320B ? 13 : 14;
#endif
}

int tx_pairs(const tx_world *w, int mode) { return w && (w->pairs == 1 || (w->pairs == 2 && mode == TXF_320B)); }

size_t tx_records_fmt(const tx_tri *t, int n, int mode, int pairs, uint8_t *buf, size_t cap)
{
    size_t rec = (size_t)tx_rec_len(mode), k = 0;
#ifdef TX_MUT_NOPAIRS
    uint8_t pb = 0; (void)pairs;
#else
    uint8_t pb = pairs ? 0x40 : 0;
#endif
    for (int i = 0; i < n && k + 2 * rec <= cap; i++) {
        const int16_t v[6] = {t[i].x0, t[i].y0, t[i].x1, t[i].y1, t[i].x2, t[i].y2};
        for (int j = 0; j < 6; j++) { buf[k++] = (uint8_t)((uint16_t)v[j] >> 8); buf[k++] = (uint8_t)v[j]; }
        buf[k++] = (uint8_t)(t[i].shade | pb);
        if (rec == 14) buf[k++] = t[i].pal & 3;
    }
    if (k + rec <= cap) { memset(&buf[k], 0, rec); buf[k + 12] = 0x80; k += rec; }
    return k;
}

size_t tx_records(const tx_tri *t, int n, uint8_t *buf, size_t cap) { return tx_records_fmt(t, n, TXF_160B, 0, buf, cap); }

/* the queue's level (link 0x70 at 0xA040: 11 bits) */
static size_t queue_used(const tx_link *lk)
{
    uint8_t q[2];
    lk->read(0xA040, q, 2);
    return (size_t)q[0] | (size_t)(q[1] & 7) << 8;
}

static int aborted(const tx_link *lk)
{
#ifdef TX_MUT_NOABORT
    (void)lk; return 0;
#else
    return lk->abort_frame && lk->abort_frame();
#endif
}

int tx_serve_w(const tx_link *lk, const tx_world *w, int mode, tx_tri *tris, uint8_t *buf)
{
    if (aborted(lk)) return TX_SERVE_ABORT;               /* (the scene not read: "ready" stays) */
    uint8_t scene[64];
    lk->read(0xA000, scene, 64);
    lk->ack();
    int n = w ? tx_frame_w(w, mode, scene, tris, TX_MAX_TRIS, 0xFFFFFFFFu, 1) : 0;
    size_t rec = (size_t)tx_rec_len(mode);
    size_t len = tx_records_fmt(tris, n, mode, tx_pairs(w, mode), buf, (size_t)TX_MAX_TRIS * 14 + 14), at = 0;
    /* the stall bound: the time (the link's clock) or the queue reads since the level last moved or a send was made */
    uint32_t limit = lk->now_ms ? (lk->stall_ms ? lk->stall_ms : TX_STALL_MS) : TX_STALL_POLLS, t0 = 0, polls = 0;
    size_t last = (size_t)-1;
    while (at < len) {
        if (aborted(lk)) {
            /* the frame closed with its end if the queue has room for it now, so that what the queue holds is whole
             * frames (with no room: whole records, which the next frame's records continue) */
            size_t used = queue_used(lk);
            if (at && used + rec <= TX_QUEUE - 1 - TX_ROOM_MARGIN) lk->send(buf + len - rec, (uint32_t)rec);
            return TX_SERVE_ABORT;
        }
        size_t used = queue_used(lk);
        size_t room = TX_QUEUE - 1 - TX_ROOM_MARGIN > used ? TX_QUEUE - 1 - TX_ROOM_MARGIN - used : 0;
        if (room > len - at) room = len - at;
#ifndef TX_MUT_PARTREC
        room -= room % rec;                               /* whole records only */
#endif
        if (room) {
            lk->send(buf + at, (uint32_t)room); at += room;
            last = (size_t)-1;                            /* (the level moves: the bound starts again) */
            continue;
        }
        if (used != last) { last = used; polls = 0; if (lk->now_ms) t0 = lk->now_ms(); continue; }
#ifndef TX_MUT_NOSTALL
        if (lk->now_ms ? (uint32_t)(lk->now_ms() - t0) >= limit : ++polls >= limit) return TX_SERVE_STALL;
#else
        (void)polls; (void)limit; (void)t0;
#endif
    }
    return n;
}

int tx_serve(const tx_link *lk, tx_tri *tris, uint8_t *buf) { return tx_serve_w(lk, &tw_demo, TXF_160B, tris, buf); }
