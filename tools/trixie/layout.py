#!/usr/bin/env python3
"""How MARIA shows TRIXIE's picture (notes/trixie.md): the window the FPGA answers, and the display lists, which are
fixed bytes in the cartridge's image (they never change: the FPGA swaps which buffer answers).

    zones       twelve zones of 16 lines (picture rows 16z to 16z + 15). MARIA reads a zone's line with offset o (15
                for its first line, 0 for its last) from page (the object's high byte + o), so a zone's 16 rows are 16
                pages, its first row on the highest. Zones sit side by side in those pages, 240 bytes of each page used:
    window      160A: six zones of 40 bytes a page (z = 6s + j at byte 40j), two sets of 16 pages: $4000-$5FFF;
                320B and 160B: three zones of 80 bytes a page (z = 3s + j at byte 80j), four sets: $4000-$7FFF.
                The FPGA serves MARIA's reads there from the front buffer (index = row * bytes a row + column);
                bytes 240-255 of a page read $00
    DLL         $8000: two blank zones (16 + 9 lines), the 12 picture zones, two blank zones (16 + 10 lines)
    zone DLs    $8100 + z * 32: an object a 20 bytes (palette 0; 160A two with 4-byte headers, 320B and 160B four with
                5-byte, write mode 1), then two zero bytes. CTRL: 160A $40, 320B $46 (read mode 2, kangaroo mode), 160B
                $40 (read mode 0; a pixel of colour 0 shows the background whatever is written, so no kangaroo mode)
    blank DL    $8080: two zero bytes
    seg         Fmt("160B", seg=True), the segmented canvas (a game launched with header byte 62 'G' or 'g'): the strip
                map. Picture row R is at page $7F - (R mod 64), column 80 * (R div 64) + byte: each 64-row strip is a
                column of consecutive pages, its first row on the highest. Region k (the mask bit, region()) is picture
                rows 16k to 16k + 15: k = 4j + 3 - g, j the column third, g = A13-A12. The full view's lists are 160B's
                (zone z: high byte $70 - 16 * (z mod 4), low bytes 80 * (z div 4) + 20i), so are their DMA costs

    python3 tools/trixie/layout.py [--fmt 160A|320B|160B] --check DUMP [--toolkit PATH]
walks the DLL and the lists as MARIA does (the zones, the headers, the graphics bytes through the window's mapping)
for every frame of a framebuffer dump, decodes the pixels with the a7800-toolkit's mariapix.py, and compares the
picture that comes out with the framebuffer's own pixels; and gives a row's DMA cost by the toolkit's measured
figures.
    python3 tools/trixie/layout.py --selftest [--want FILE] [--toolkit PATH]
checks rom(), walk() and dma_cost() of 160A, 320B and 160B against their digests here (or FILE's, a JSON of them), the
strip map's row_addr, fb_index and region, walk()'s mask, and two planted faults in a copy of this file."""
import argparse, os, sys
HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(os.path.dirname(HERE))

ROWS = 192
ZH = 16                           # lines a zone
ZONES = ROWS // ZH
TOP = (16, 9)                     # blank lines above the picture: a 16-line zone and a 9-line zone
LINES = 243                       # zones MARIA reads in an NTSC frame (rasters 16-258)


class Fmt:
    """Where things are for one picture format."""
    def __init__(self, fmt="160A", seg=False):
        self.fmt = fmt
        assert not seg or fmt == "160B", "the segmented canvas is 160B's"
        self.seg = seg
        self.WIN, self.DLL, self.BLANK, self.DLS, self.DLSTEP = 0x4000, 0x8000, 0x8080, 0x8100, 32
        if fmt == "160A":
            self.ROWB, self.NOBJ, self.HDR, self.CTRL = 40, 2, 4, 0x40          # DMA on, read mode 0
        elif fmt == "320B":
            self.ROWB, self.NOBJ, self.HDR, self.CTRL = 80, 4, 5, 0x46          # DMA on, kangaroo (no transparency), read mode 2
        else:
            self.ROWB, self.NOBJ, self.HDR, self.CTRL = 80, 4, 5, 0x40          # 160B: DMA on, read mode 0 (write mode 1 in the headers)
        self.SPP = 240 // self.ROWB                       # zones side by side in a page
        self.END = self.WIN + (ZONES // self.SPP) * ZH * 256 - 1
        self.ROMBASE = self.DLL
        self.ROMSIZE = self.DLS + self.DLSTEP * ZONES - self.DLL

    def row_addr(self, r, c):
        """The console address MARIA reads row r's byte c at."""
        if self.seg:
            return ((0x7F - r % 64) << 8) | (80 * (r // 64) + c)
        z, i = divmod(r, ZH); s, j = divmod(z, self.SPP)
        return ((self.WIN >> 8) + ZH * s + (ZH - 1 - i)) << 8 | (j * self.ROWB + c)

    def fb_index(self, a):
        """The front buffer's byte for a read of console address a, or None (the window answers $00 there)."""
        if not (self.WIN <= a <= self.END):
            return None
        pg, lo = (a >> 8) - (self.WIN >> 8), a & 0xFF
        j = lo // self.ROWB
        if j >= self.SPP:
            return None
        if self.seg:
            return (64 * j + 0x3F - pg) * self.ROWB + lo - j * self.ROWB
        r = ZH * (self.SPP * (pg // ZH) + j) + ZH - 1 - pg % ZH
        return r * self.ROWB + lo - j * self.ROWB

    def region(self, a):
        """The segmented canvas's mask bit for a read of console address a (picture rows 16k to 16k + 15), or None where
        fb_index is None."""
        assert self.seg
        if self.fb_index(a) is None:
            return None
        j, g = (a & 0xFF) // 80, (a >> 12) & 3
        return 4 * j + 3 - g

    def rom(self):
        """The cartridge's bytes for the DLL, the blank list and the zone lists."""
        m = bytearray(self.ROMSIZE)
        put = lambda a, bs: m.__setitem__(slice(a - self.ROMBASE, a - self.ROMBASE + len(bs)), bytes(bs))
        ent = [(n - 1, self.BLANK) for n in TOP] + [(ZH - 1, self.DLS + self.DLSTEP * z) for z in range(ZONES)]
        rest = LINES - sum(TOP) - ROWS
        while rest > 0:
            n = min(16, rest); ent.append((n - 1, self.BLANK)); rest -= n
        dll = []
        for off, a in ent:
            dll += [off, a >> 8, a & 0xFF]
        assert len(dll) <= self.BLANK - self.DLL
        put(self.DLL, dll)
        put(self.BLANK, [0, 0])
        w = self.ROWB // self.NOBJ                        # 20 bytes an object either way
        for z in range(ZONES):
            dl = []
            for k in range(self.NOBJ):
                a = self.row_addr(ZH * z + ZH - 1, w * k)    # the zone's last row: offset 0
                hp = (4 * w if self.fmt == "160A" else 2 * w) * k        # hpos counts 160-wide positions: 4 or 2 a byte
                if self.HDR == 4:
                    dl += [a & 0xFF, (0 << 5) | ((-w) & 0x1F), a >> 8, hp]
                else:                                     # 5 bytes: write mode 1 (bit 7), the 5-byte flag (bit 6)
                    dl += [a & 0xFF, 0xC0, a >> 8, (0 << 5) | ((-w) & 0x1F), hp]
            assert len(dl) + 2 <= self.DLSTEP
            put(self.DLS + self.DLSTEP * z, dl + [0, 0])
        return bytes(m)


def walk(F, front, read_rom, mariapix, kangaroo=True, mask=0xFFF, read_image=None):
    """The picture MARIA draws: [(raster line index, [colour index per pixel])], from the DLL down. In the segmented
    canvas (F.seg) a read where the region's bit of mask is off is not TRIXIE's: it gives read_image(a) (0 when
    read_image is None); columns 240-255 read 0 either way. 160A and 160B are
    decoded with the toolkit's mariapix.py (160B's value palette * 4 + colour, 0 for colour 0: the background); 320B as the openFPGA core's line_ram.sv has it (mariapix does not decode it): each byte
    written as two line-RAM cells [P2 D3 D2 D7 D6] and [P2 D1 D0 D5 D4], a cell written only when its D7-D6 (D5-D4)
    are not both 0 or in kangaroo mode, each cell played as two pixels, colours {D7, D3} and {D6, D2}."""
    out = []
    p = F.DLL
    line = 0
    wm = 0
    W = 160 if F.fmt == "160A" else 320
    while line < LINES:
        off = read_rom(p); hi = read_rom(p + 1); lo = read_rom(p + 2); p += 3
        dl = (hi << 8) | lo
        for o in range(off, -1, -1):                       # a zone's lines: offset counts down to 0
            cells = [None] * 160                           # the line RAM: 160 cells, None = not written (transparent)
            q = dl
            while True:
                b1 = read_rom(q + 1)
                if b1 == 0:
                    break
                if b1 & 0x5F == 0x40:                      # a 5-byte header: its write mode
                    lo_, hi_, pw, hp = read_rom(q), read_rom(q + 2), read_rom(q + 3), read_rom(q + 4)
                    wm = (b1 >> 7) & 1; q += 5
                else:
                    lo_, pw, hi_, hp = read_rom(q), b1, read_rom(q + 2), read_rom(q + 3); q += 4
                w, pal = 32 - (pw & 0x1F), pw >> 5
                cx = hp
                for i in range(w):
                    a = (((hi_ + o) & 0xFF) << 8) + lo_ + i
                    k = F.fb_index(a)
                    if F.seg and k is not None and not mask >> F.region(a) & 1:
                        b = read_image(a) if read_image is not None else 0
                    else:
                        b = front[k] if k is not None else 0
                    if F.fmt != "320B":
                        for sel, colour in mariapix.decode(mariapix.pixel_format(0, wm), b):
                            if 0 <= cx < 160 and (colour or kangaroo):
                                cells[cx] = colour if sel is None or not colour else 4 * mariapix.palette_used(pal, sel) + colour
                            cx += 1
                    else:
                        assert wm == 1
                        for cell, gate in (((b >> 2) & 3) << 2 | (b >> 6) & 3, (b >> 6) & 3), ((b & 3) << 2 | (b >> 4) & 3, (b >> 4) & 3):
                            if 0 <= cx < 160 and (gate or kangaroo):
                                cells[cx] = cell
                            cx += 1
            buf = []
            for cell in cells:
                if F.fmt != "320B":
                    buf.append(cell or 0)
                else:
                    c = cell or 0                          # (an unwritten cell shows the background)
                    buf += [((c >> 1) & 1) << 1 | ((c >> 3) & 1), (c & 1) << 1 | ((c >> 2) & 1)]
            out.append((line, buf))
            line += 1
            if line >= LINES:
                break
    return out


def dma_cost(F, sim):
    """CPU cycles MARIA takes on a picture line, by the toolkit's measured figures (sim.Bus): the zone's DLL entry shared by its 16 lines."""
    B = sim.Bus
    return B.DMA_LINE + F.NOBJ * (B.DMA_OBJ + (F.ROWB // F.NOBJ) * B.DMA_BYTE + (B.DMA_FIVE if F.HDR == 5 else 0)) + B.DMA_ZONE / ZH


# --selftest's wants: rom(), walk() and dma_cost() of the three formats as they were before the segmented canvas (commit
# 7371c5b). The fixture: front = random.Random(62).randbytes(192 * F.ROWB), read_rom = lambda x: rom[x - F.ROMBASE]; walk()'s
# digest is the sha256 of json.dumps([[line, buf], ...], separators=(",", ":")), kangaroo on and off
WANT = {"160A": ("f4c49ce6a6c8764f2a38ed7fedf4cfa2cc6c6614616f7d64ae20b7ac357c124f", "8b17664fa599f222d98e4f6e9bea95f6274309bf959a736b840eb0e900303ea7",
                 "8b17664fa599f222d98e4f6e9bea95f6274309bf959a736b840eb0e900303ea7", "39.922000000000004"),
        "320B": ("0204a2bf835317734491a2898e599bc144379bb76ac949da95502d37c73648af", "bd114ad0449f8ea5b4f58c4366ee35a30ebab0a833ddfedb02a63efb3de04d46",
                 "5cf6952b2e19d70a7214ad2c3120d0015d0751ac1df33b072ed72e71abe3c31e", "76.03399999999999"),
        "160B": ("0204a2bf835317734491a2898e599bc144379bb76ac949da95502d37c73648af", "4f43f8672344972d8a9c2d325bc6b9aeded2b1a2054c15c93c27c822c9c33f2b",
                 "4f43f8672344972d8a9c2d325bc6b9aeded2b1a2054c15c93c27c822c9c33f2b", "76.03399999999999")}


def selftest(mod, mariapix, sim, want=None, items=(1, 2, 3, 4, 5)):
    """--selftest on module mod (this one, or a planted copy): a list of (item, PASS or FAIL, text)."""
    import hashlib, json, random
    sha = lambda b: hashlib.sha256(b).hexdigest()
    out = []
    def res(i, ok, text): out.append((i, "PASS" if ok else "FAIL", text))
    if 1 in items:          # 1: today's formats, as before
        for fmt in ("160A", "320B", "160B"):
            F = mod.Fmt(fmt); rom = F.rom(); front = random.Random(62).randbytes(mod.ROWS * F.ROWB)
            rd = lambda x: rom[x - F.ROMBASE]
            got = [sha(rom)] + [sha(json.dumps([[ln, list(buf)] for ln, buf in mod.walk(F, front, rd, mariapix, kangaroo=kg)], separators=(",", ":")).encode())
                                for kg in (True, False)] + [repr(mod.dma_cost(F, sim))]
            w = list(WANT[fmt]) if want is None else [want[fmt]["rom_sha256"], want[fmt]["walk_kangaroo_1"]["sha256"], want[fmt]["walk_kangaroo_0"]["sha256"], want[fmt]["dma_cost_repr"]]
            res(1, got == w, "%s: rom() %s, walk() %s / %s, dma_cost() %s%s" % (fmt, got[0][:16], got[1][:16], got[2][:16], got[3], "" if got == w else " (wanted %s, %s / %s, %s)" % (w[0][:16], w[1][:16], w[2][:16], w[3])))
    G = mod.Fmt("160B", seg=True)
    if 2 in items:          # 2: the strip map's inverse; columns 240-255 not TRIXIE's picture
        bad = sum(G.fb_index(G.row_addr(r, c)) != r * 80 + c for r in range(mod.ROWS) for c in range(80))
        hole = sum(G.fb_index(pg << 8 | lo) is not None for pg in range(0x40, 0x80) for lo in range(240, 256))
        rows = len({G.row_addr(r, c) for r in range(mod.ROWS) for c in range(80)})
        res(2, bad == 0 and hole == 0 and rows == mod.ROWS * 80, "seg: fb_index(row_addr(R, c)) wrong for %d of %d, %d of 1024 bytes at columns 240-255 in the picture, %d addresses"
            % (bad, mod.ROWS * 80, hole, rows))
    if 3 in items:          # 3: the mask bit of every picture byte is its 16-row region
        bad = sum(G.region(G.row_addr(r, c)) != r // 16 for r in range(mod.ROWS) for c in range(80))
        res(3, bad == 0, "seg: region(row_addr(R, c)) != R // 16 for %d of %d" % (bad, mod.ROWS * 80))
    if 4 in items:          # 4: walk() with a mask: the picture where the bit is on, the image's byte elsewhere; the full view's lists
        rom = G.rom(); rd = lambda x: rom[x - G.ROMBASE]
        front = random.Random(62).randbytes(mod.ROWS * 80)
        P = lambda a: ((a & 0xFF) ^ (a >> 8) ^ 0xA5) | 0x01
        eff = bytearray(front)
        for r in range(mod.ROWS):
            for c in range(80):
                if not 0x6B5 >> (r // 16) & 1: eff[r * 80 + c] = P(G.row_addr(r, c))
        got = mod.walk(G, front, rd, mariapix, mask=0x6B5, read_image=P)
        ok_mask = got == mod.walk(G, bytes(eff), rd, mariapix) and got != mod.walk(G, front, rd, mariapix)
        zero = mod.walk(G, front, rd, mariapix, mask=0x000) == mod.walk(G, bytes(len(front)), rd, mariapix)
        same = got == mod.walk(G, front, rd, mariapix, mask=0x6B5, read_image=P, kangaroo=False)
        lists = []
        for z in range(mod.ZONES):
            dl = rom[G.DLS + G.DLSTEP * z - G.ROMBASE:][:20]
            lists.append([(dl[5 * i + 2], dl[5 * i]) for i in range(4)] == [(0x70 - 16 * (z % 4), 80 * (z // 4) + 20 * i) for i in range(4)])
        cost = mod.dma_cost(G, sim) == mod.dma_cost(mod.Fmt("160B"), sim)
        res(4, ok_mask and zero and same and all(lists) and cost, "seg: walk(mask=0x6B5, read_image=P) %s, mask 0 %s; the 12 zone lists as section 3.1 %s; dma_cost() %s"
            % ("as the picture with P in the off regions" if ok_mask else "WRONG", "as no picture" if zero else "WRONG",
               "yes" if all(lists) else "NO (%d wrong)" % lists.count(False), "160B's" if cost else "NOT 160B's"))
    if 5 in items:          # 5: planted faults in a copy of this file, each of which its item must find
        import importlib.util, tempfile
        src = open(os.path.abspath(__file__)).read()
        # (the texts are put together here, so that this code does not hold them itself)
        for name, old, new, item in (("r % 64 as r % 48", "0x7F - r %" + " 64", "0x7F - r % 48", 2), ("3 - g as g", "return 4 * j" + " + 3 - g", "return 4 * j + g", 3)):
            if src.count(old) != 1:
                res(5, False, "control %s: the text it changes is not in layout.py once" % name); continue
            d = tempfile.mkdtemp(); path = os.path.join(d, "layout_ctl.py")
            open(path, "w").write(src.replace(old, new))
            spec = importlib.util.spec_from_file_location("layout_ctl", path); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
            r = selftest(m, mariapix, sim, items=(item,))
            caught = [t for i, v, t in r if v == "FAIL"]
            res(5, bool(caught), "control %s: item %d %s" % (name, item, "fails (caught): " + caught[0] if caught else "passes (NOT caught)"))
    return out


if __name__ == "__main__":
    ap = argparse.ArgumentParser(); ap.add_argument("--check"); ap.add_argument("--fmt", default="160A")
    ap.add_argument("--no-kangaroo", action="store_true"); ap.add_argument("--toolkit", default=os.path.join(ROOT, "..", "a7800-toolkit"))
    ap.add_argument("--selftest", action="store_true"); ap.add_argument("--want")
    a = ap.parse_args()
    sys.path.insert(0, os.path.join(a.toolkit, "tools")); sys.path.insert(0, HERE)
    import mariapix, sim
    if a.selftest:
        import json
        r = selftest(sys.modules[__name__], mariapix, sim, json.load(open(a.want))["fmts"] if a.want else None)
        for i, v, t in r:
            print("%s %d: %s" % (v, i, t))
        nf = sum(v == "FAIL" for i, v, t in r)
        print("%s: layout.py --selftest, %d checks, %d failed" % ("PASS" if nf == 0 else "FAIL", len(r), nf))
        sys.exit(1 if nf else 0)
    import numpy as np
    import render
    F = Fmt(a.fmt)
    r = F.rom()
    rd = lambda x: r[x - F.ROMBASE]
    print("%s: window $%04X-$%04X, DLL $%04X (%d bytes), zone lists $%04X-$%04X, CTRL $%02X; a picture line costs %.1f of 113.5 CPU cycles (the 6502 keeps %.1f)"
          % (F.fmt, F.WIN, F.END, F.DLL, 3 * (len(TOP) + ZONES + 2), F.DLS, F.DLS + F.DLSTEP * ZONES - 1, F.CTRL, dma_cost(F, sim), 113.5 - dma_cost(F, sim)))
    if a.check:
        bad = n = 0
        for fb in render.frames_from_dump(a.check, F.fmt):
            pic = walk(F, fb, rd, mariapix, kangaroo=not a.no_kangaroo)
            shown = [buf for line, buf in pic[sum(TOP):sum(TOP) + ROWS]]
            want = render.pixels(fb, F.fmt)
            blank = all(not any(buf) for line, buf in pic[:sum(TOP)] + pic[sum(TOP) + ROWS:])
            n += 1
            if not (np.array_equal(np.array(shown), want) and blank and len(pic) == LINES):
                bad += 1
        print("%s: %d frames walked through the display lists%s, %d not as the framebuffer" % ("PASS" if bad == 0 and n else "FAIL", n, " (kangaroo mode off)" if a.no_kangaroo else "", bad))
        sys.exit(0 if bad == 0 and n else 1)
