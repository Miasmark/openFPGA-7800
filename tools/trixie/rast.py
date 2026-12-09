#!/usr/bin/env python3
"""The 3D experiment's reference rasterizer (notes/trixie.md): exactly what rtl/trixie/trixie.v must draw.

The picture, in one of three of MARIA's formats:
  160A  160 x 192, 40 bytes a row, four pixels a byte, pixel k (0 the leftmost) in bits 7-2k and 6-2k;
  320B  320 x 192, 80 bytes a row, four pixels a byte, pixel k's colour in bits 7-k (high) and 3-k (low) (the openFPGA
        core's line_ram.sv);
  160B  160 x 192, 80 bytes a row, two pixels a byte: pixel 0's colour in bits 7-6 and its palette in bits 3-2, pixel 1's
        in bits 5-4 and 1-0 (MARIA's palettes 0-3; colour 0 is the background in any palette). A pixel's value here is
        palette * 4 + colour; a triangle gives the palette as its eighth field (0 if left out).
row y at byte y * (bytes a row). Vertices in 1/16 pixel (signed, within +-8191: +-512 pixels); a pixel is sampled at its centre,
(16x + 8, 16y + 8). For edge a->b, E = (xb - xa)(sy - ya) - (yb - ya)(sx - xa); the triangle is turned so that its
area is positive (swapping vertices 1 and 2), and a pixel is drawn when all three E >= 0, an E of 0 counting only on a
top edge (dy == 0, dx > 0) or a left edge (dy < 0): neighbouring triangles neither overlap nor leave gaps. Triangles
are drawn in the order given, each over what is there (painter's order); a triangle of no area draws nothing.

Shading: a triangle's shade S (0-63) is a colour S >> 4 and a fraction S & 15 of the way to the next colour, made by
ordered dithering: a pixel takes the next colour up when the fraction is above BAYER[y & 3][xd & 3] (a 4 x 4 Bayer
matrix), colour 3 being the last (S >= 48 is all colour 3). S = 16c is plain colour c. xd is x, or x >> 1 when the
dither goes by pairs of pixels (the 320 modes' choice: a pattern that changes every pixel there is a luminance wave at
the colour subcarrier's frequency, which a TV shows as colour)."""
import numpy as np

FMTS = {"160A": (160, 40), "320B": (320, 80), "160B": (160, 80)}      # pixels across, bytes a row
PPB = {"160A": 4, "320B": 4, "160B": 2}                                # pixels a byte
W, H, ROWB = 160, 192, 40           # (160A's; Frame takes the format)
LIM = 8191
BAYER = ((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5))


def check(t):
    for v in t[:6]:
        assert -LIM <= v <= LIM, "vertex coordinate %d out of range" % v
    assert 0 <= t[6] <= 63
    assert len(t) < 8 or 0 <= t[7] <= 3


def shade_px(S, ys, xs, pairs):
    """The colours a shade S gives the pixels (ys, xs)."""
    base, frac = S >> 4, S & 15
    if base >= 3:
        return np.full(len(ys), 3, np.uint8)
    xd = (xs >> 1) if pairs else xs
    th = np.array(BAYER, np.uint8)[ys & 3, xd & 3]
    return (base + (frac > th)).astype(np.uint8)


def coverage(t, W=160, Hc=None):
    """(ys, xs) of the pixels a triangle (x0, y0, x1, y1, x2, y2, colour) covers (in a picture W x Hc; Hc: H, 192)."""
    Hh = H if Hc is None else Hc
    x0, y0, x1, y1, x2, y2 = t[:6]
    area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0)
    if area == 0:
        return None
    if area < 0:
        x1, y1, x2, y2 = x2, y2, x1, y1
    vx0, vx1 = min(x0, x1, x2) >> 4, max(x0, x1, x2) >> 4
    vy0, vy1 = min(y0, y1, y2) >> 4, max(y0, y1, y2) >> 4
    bx0, bx1, by0, by1 = max(vx0, 0), min(vx1, W - 1), max(vy0, 0), min(vy1, Hh - 1)
    if bx0 > bx1 or by0 > by1:
        return None
    X, Y = np.meshgrid(np.arange(bx0, bx1 + 1), np.arange(by0, by1 + 1))
    sx, sy = 16 * X + 8, 16 * Y + 8
    inside = np.ones(X.shape, bool)
    for (xa, ya, xb, yb) in ((x0, y0, x1, y1), (x1, y1, x2, y2), (x2, y2, x0, y0)):
        dx, dy = xb - xa, yb - ya
        e = dx * (sy - ya) - dy * (sx - xa)
        tl = (dy == 0 and dx > 0) or dy < 0
        inside &= (e >= 0) if tl else (e > 0)
    return Y[inside], X[inside]


def unpack(fmt, b):
    """A byte's pixels' values (160B: palette * 4 + colour)."""
    if fmt == "160B":
        return [((b >> 2) & 3) << 2 | (b >> 6) & 3, (b & 3) << 2 | (b >> 4) & 3]
    if fmt == "160A":
        return [(b >> 6) & 3, (b >> 4) & 3, (b >> 2) & 3, b & 3]
    return [((b >> (7 - k)) & 1) << 1 | ((b >> (3 - k)) & 1) for k in range(4)]


class Frame:
    """A picture: the screen in the format, or a canvas (w x h pixels: cart_top's HAS_TRIXIE 4, 48 x 48 in 160B)."""
    def __init__(self, fmt="160A", pairs=None, w=None, h=None):
        self.fmt = fmt
        self.pairs = (fmt == "320B") if pairs is None else pairs    # dither by pairs of pixels: 320B's default
        self.W, self.ROWB = FMTS[fmt]
        if w is not None:
            self.W, self.ROWB = w, w // PPB[fmt]
        self.H = H if h is None else h
        self.px = np.zeros((self.H, self.W), np.uint8)

    def clear(self, byte):
        # the clear writes one byte to every byte of the picture
        self.px[:, :] = np.array(unpack(self.fmt, byte & 0xFF), np.uint8)[np.arange(self.W) % PPB[self.fmt]]

    def tri(self, t):
        check(t)
        cov = coverage(t, self.W, self.H)
        if cov is not None:
            pal = t[7] if (self.fmt == "160B" and len(t) > 7) else 0
            self.px[cov] = shade_px(t[6], cov[0], cov[1], self.pairs) | (pal << 2)

    def bytes(self):
        p = self.px.reshape(self.H, self.ROWB, PPB[self.fmt]).astype(np.uint16)
        if self.fmt == "160B":
            c, q = p & 3, p >> 2
            b = (c[:, :, 0] << 6) | (c[:, :, 1] << 4) | (q[:, :, 0] << 2) | q[:, :, 1]
        elif self.fmt == "160A":
            b = (p[:, :, 0] << 6) | (p[:, :, 1] << 4) | (p[:, :, 2] << 2) | p[:, :, 3]
        else:
            hi, lo = p >> 1, p & 1
            b = (hi[:, :, 0] << 7) | (hi[:, :, 1] << 6) | (hi[:, :, 2] << 5) | (hi[:, :, 3] << 4) | (lo[:, :, 0] << 3) | (lo[:, :, 1] << 2) | (lo[:, :, 2] << 1) | lo[:, :, 3]
        return b.astype(np.uint8).reshape(-1)


def canvas_boxes(tris, W=48, Hc=48, fmt="160B"):
    """rtl/trixie/trixie.v's piece boxes for a canvas: for each 16-row piece, (first byte, last byte, first row, last
    row) (rows 0-15 within the piece) over the boxes of the triangles that have area, each clipped to the canvas; None
    for a piece none reaches. As cart_top's $0550-$055B give them (a None as first byte $FF)."""
    out = [None] * (Hc // 16)
    sh = {"160B": 1}.get(fmt, 2)
    for t in tris:
        x0, y0, x1, y1, x2, y2 = t[:6]
        if (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0) == 0:
            continue
        bx0, bx1 = max(min(x0, x1, x2) >> 4, 0), min(max(x0, x1, x2) >> 4, W - 1)
        by0, by1 = max(min(y0, y1, y2) >> 4, 0), min(max(y0, y1, y2) >> 4, Hc - 1)
        if bx0 > bx1 or by0 > by1:
            continue
        for k in range(len(out)):
            if by0 <= 16 * k + 15 and by1 >= 16 * k:
                b = (bx0 >> sh, bx1 >> sh, max(by0 - 16 * k, 0), min(by1 - 16 * k, 15))
                o = out[k]
                out[k] = b if o is None else (min(o[0], b[0]), max(o[1], b[1]), min(o[2], b[2]), max(o[3], b[3]))
    return out
