#!/usr/bin/env python3
"""The 7800-only build's screen for a 2600 cartridge (POCKET_NO_2600).

A 2 KiB 2600 program, run by the core's own 2600 mode in place of the
cartridge: three lines of playfield text on a blue screen,

    2600 CART
     USE THE
    2600 CORE

Writes src/fpga/core/notice2600.mif (Quartus) and notice2600.hex
($readmemh), and with --png FILE a picture of the frame, drawn from the
playfield writes the program makes when py65 runs it (each write takes
effect at the colour clock of its write cycle; the TIA's own small delay
is inside the margins below).

Needs py65 (pip install py65) for its assembler and 6502 model; py65's
assembler reads numbers as hex, so every constant below is written $hex.

The kernel writes an asymmetric playfield: the left half's PF0, PF1, PF2
before the picture starts (colour clock 68), the right half's after the
left half has drawn each register. Write cycles (CPU cycles after WSYNC;
one cycle is three colour clocks):
    left  PF0  6    PF1 13   PF2 20     (before clock 68: cycle 22)
    right PF0 29    PF1 40   PF2 51
against the windows PF0 28-49, PF1 39-54, PF2 50-65.
"""
import argparse
import os
import sys

from py65.assembler import Assembler
from py65.devices.mpu6502 import MPU

ORG = 0xF800
SIZE = 2048
TABLES = 0xFC00                     # the six playfield tables, 21 bytes each

# ---------------------------------------------------------------- the text
FONT = {  # 3 x 5, rows top to bottom, bit 2 = left column
    ' ': [0, 0, 0, 0, 0],
    '0': [7, 5, 5, 5, 7], 'O': [7, 5, 5, 5, 7],
    '2': [7, 1, 7, 4, 7], '6': [7, 4, 7, 5, 7],
    'A': [7, 5, 7, 5, 5], 'C': [7, 4, 4, 4, 7], 'E': [7, 4, 6, 4, 7],
    'G': [7, 4, 5, 5, 7], 'H': [5, 5, 7, 5, 5], 'M': [5, 7, 7, 5, 5],
    'R': [6, 5, 6, 5, 5], 'S': [7, 4, 7, 1, 7], 'T': [7, 2, 2, 2, 2],
    'U': [5, 5, 5, 5, 7],
}
LINES = ["2600 CART", "USE THE", "2600 CORE"]
GAP_ROWS = 3            # blank rows between text lines
ROW_LINES = 8           # scanlines per playfield row


def text_rows():
    """40-pixel rows (lists of 0/1, left to right) for the whole text block."""
    rows = []
    for n, s in enumerate(LINES):
        width = 4 * len(s) - 1
        left = (40 - width) // 2
        for r in range(5):
            px = [0] * 40
            for i, ch in enumerate(s):
                bits = FONT[ch][r]
                for c in range(3):
                    if bits & (4 >> c):
                        px[left + 4 * i + c] = 1
            rows.append(px)
        if n != len(LINES) - 1:
            rows += [[0] * 40 for _ in range(GAP_ROWS)]
    return rows


def pf_bytes(px):
    """One half (20 pixels) as PF0, PF1, PF2."""
    pf0 = sum(px[i] << (4 + i) for i in range(4))           # bits 4-7, left to right
    pf1 = sum(px[4 + i] << (7 - i) for i in range(8))       # bits 7-0
    pf2 = sum(px[12 + i] << i for i in range(8))            # bits 0-7
    return pf0, pf1, pf2


# ------------------------------------------------------------- the program
VSYNC, VBLANK, WSYNC = 0x00, 0x01, 0x02
COLUPF, COLUBK, CTRLPF = 0x08, 0x09, 0x0A
PF0, PF1, PF2 = 0x0D, 0x0E, 0x0F


def program(nrows):
    top = (192 - nrows * ROW_LINES) // 2
    bottom = 192 - nrows * ROW_LINES - top
    return f"""
start:  SEI
        CLD
        LDX #$FF
        TXS
        LDA #$00
clear:  STA $00,X
        DEX
        BNE clear
        STA $00
        LDA #$84
        STA ${COLUBK:02X}
        LDA #$0E
        STA ${COLUPF:02X}
        LDA #$00
        STA ${CTRLPF:02X}
frame:  LDA #$02
        STA ${VBLANK:02X}
        STA ${VSYNC:02X}
        STA ${WSYNC:02X}
        STA ${WSYNC:02X}
        STA ${WSYNC:02X}
        LDA #$00
        STA ${VSYNC:02X}
        LDX #$25
vb:     STA ${WSYNC:02X}
        DEX
        BNE vb
        STA ${VBLANK:02X}
        LDX #${top:02X}
tb:     STA ${WSYNC:02X}
        DEX
        BNE tb
row:    LDY #${ROW_LINES:02X}
line:   STA ${WSYNC:02X}
        LDA pf0l,X
        STA ${PF0:02X}
        LDA pf1l,X
        STA ${PF1:02X}
        LDA pf2l,X
        STA ${PF2:02X}
        LDA pf0r,X
        NOP
        STA ${PF0:02X}
        LDA pf1r,X
        NOP
        NOP
        STA ${PF1:02X}
        LDA pf2r,X
        NOP
        NOP
        STA ${PF2:02X}
        DEY
        BNE line
        INX
        CPX #${nrows:02X}
        BNE row
        STA ${WSYNC:02X}
        LDA #$00
        STA ${PF0:02X}
        STA ${PF1:02X}
        STA ${PF2:02X}
        LDX #${bottom - 1:02X}
bb:     STA ${WSYNC:02X}
        DEX
        BNE bb
        LDA #$02
        STA ${VBLANK:02X}
        LDX #$1E
os:     STA ${WSYNC:02X}
        DEX
        BNE os
        JMP frame
"""


def assemble(src, tables):
    asm = Assembler(MPU())
    lines = []
    for raw in src.strip().splitlines():
        label, _, ins = raw.partition(':') if ':' in raw.split(';')[0] else ('', '', raw)
        lines.append((label.strip(), ins.strip()))
    labels = {}
    code_len = 0
    for _ in range(2):                      # pass 1: sizes with placeholder labels
        pc = ORG
        for label, ins in lines:
            if label:
                labels[label] = pc
            if ins:
                pc += len(asm.assemble(resolve(ins, labels, pc), pc))
        code_len = pc - ORG
        t = TABLES                          # a page of their own: no page crossing
        for name, data in tables:
            labels[name] = t
            t += len(data)
    out = []
    pc = ORG
    for label, ins in lines:
        if ins:
            b = asm.assemble(resolve(ins, labels, pc), pc)
            out += b
            pc += len(b)
    assert pc <= TABLES, hex(pc)
    out += [0xFF] * (TABLES - pc)
    for _, data in tables:
        out += data
    assert len(out) <= SIZE - 6, len(out)
    rom = out + [0xFF] * (SIZE - len(out))
    for v in (0xFFFA, 0xFFFC, 0xFFFE):      # NMI, RESET, IRQ: start
        rom[v - ORG] = ORG & 0xFF
        rom[v - ORG + 1] = ORG >> 8
    return rom, labels, code_len


def resolve(ins, labels, pc):
    op, _, arg = ins.partition(' ')
    arg = arg.strip()
    if not arg:
        return ins
    base, sep, idx = arg.partition(',')
    if base in labels or (base.isidentifier() and base not in ('A',)):
        addr = labels.get(base, pc)         # unknown on pass 1: any address
        if op.upper().startswith('B') and op.upper() not in ('BIT', 'BRK'):
            return f"{op} ${addr:04X}"
        return f"{op} ${addr:04X}{sep}{idx}"
    return ins


# --------------------------------------------------------------- the check
def run(rom, frames=2):
    """Run the program; return a 262 x 160 picture (playfield on / off) of its last frame."""
    mpu = MPU()
    mem = mpu.memory
    for i, b in enumerate(rom):
        mem[ORG + i] = b
    mpu.pc = rom[0xFFFC - ORG] | rom[0xFFFD - ORG] << 8
    tia = {PF0: 0, PF1: 0, PF2: 0, VSYNC: 0, VBLANK: 0}
    cyc = 0                                 # CPU cycles since the line began
    line = 0
    pics, pic = [], []
    cur = [0] * 160
    drawn = 0                               # colour clocks of this line drawn

    def pf_pixel(x):                        # x: 0-159
        half, p = divmod(x // 4, 20)
        bits = ([(tia[PF0] >> (4 + i)) & 1 for i in range(4)] +
                [(tia[PF1] >> (7 - i)) & 1 for i in range(8)] +
                [(tia[PF2] >> i) & 1 for i in range(8)])
        return bits[p]

    def draw_to(clock):
        nonlocal drawn
        while drawn < min(clock, 228):
            if drawn >= 68:
                cur[drawn - 68] = pf_pixel(drawn - 68) and not (tia[VBLANK] & 2)
            drawn += 1

    def end_line():
        nonlocal cyc, line, cur, drawn, pic
        draw_to(228)
        pic.append(cur)
        cur = [0] * 160
        drawn = 0
        cyc = 0
        line += 1

    vs_was = 0
    steps = 0
    while len(pics) < frames and steps < 5_000_000:
        steps += 1
        before = mpu.processorCycles
        op = mem[mpu.pc]
        addr = mem[mpu.pc + 1]
        mpu.step()
        n = mpu.processorCycles - before
        is_sta_zp = op in (0x85, 0x86, 0x84)     # STA / STX / STY zero page
        if is_sta_zp:
            draw_to(3 * (cyc + n - 1))           # up to the write cycle
            val = {0x85: mpu.a, 0x86: mpu.x, 0x84: mpu.y}[op]
            cyc += n
            if addr == WSYNC:
                end_line()
                continue
            if addr in tia:
                tia[addr] = val
            if addr == VSYNC:
                if val & 2 and not vs_was:
                    if pic:
                        pics.append(pic)
                    pic = []
                vs_was = val & 2
        else:
            cyc += n
        if cyc >= 76:
            draw_to(228)
            cyc -= 76
            pic.append(cur)
            cur = [0] * 160
            drawn = 0
    return pics


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--out', default=os.path.join(os.path.dirname(__file__), '..', 'src', 'fpga', 'core'))
    ap.add_argument('--png')
    a = ap.parse_args()
    rows = text_rows()
    halves = [(pf_bytes(r[:20]), pf_bytes(r[20:])) for r in rows]
    tables = [
        ('pf0l', [h[0][0] for h in halves]), ('pf1l', [h[0][1] for h in halves]),
        ('pf2l', [h[0][2] for h in halves]), ('pf0r', [h[1][0] for h in halves]),
        ('pf1r', [h[1][1] for h in halves]), ('pf2r', [h[1][2] for h in halves]),
    ]
    rom, labels, code_len = assemble(program(len(rows)), tables)
    # Tables must not cross a page: LDA abs,X takes a cycle more if they do
    for name, _ in tables:
        assert (labels[name] & 0xFF) + len(rows) <= 0x100, name
    with open(os.path.join(a.out, 'notice2600.hex'), 'w') as f:
        f.write('\n'.join('%02x' % b for b in rom) + '\n')
    with open(os.path.join(a.out, 'notice2600.mif'), 'w') as f:
        f.write('WIDTH=8;\nDEPTH=%d;\n\nADDRESS_RADIX=HEX;\nDATA_RADIX=HEX;\n\nCONTENT BEGIN\n' % SIZE)
        for i, b in enumerate(rom):
            f.write('\t%x   :   %02x;\n' % (i, b))
        f.write('END;\n')
    pics = run(rom)
    last = pics[-1]
    print('code %d bytes, %d frames run, last frame %d lines' % (code_len, len(pics), len(last)))
    # The picture must be the text: compare the drawn rows with the wanted ones
    lit = [i for i, l in enumerate(last) if any(l)]
    want = [[p for p in r for _ in range(4)] for r in rows for _ in range(ROW_LINES)]
    got = last[lit[0]:lit[0] + len(want)] if lit else []
    ok = len(got) == len(want) and all(list(map(int, g)) == w for g, w in zip(got, want)) \
        and all(not any(l) for l in last[lit[0] + len(want):]) if lit else False
    print('frame lines %d, text from line %d: %s' % (len(last), lit[0] if lit else -1, 'MATCHES' if ok else 'DIFFERS'))
    if a.png:
        from PIL import Image
        img = Image.new('RGB', (160, len(last)))
        for y, l in enumerate(last):
            for x, p in enumerate(l):
                img.putpixel((x, y), (236, 236, 236) if p else (24, 26, 167))
        img.resize((640, 2 * len(last)), Image.NEAREST).save(a.png)
    sys.exit(0 if ok and len(last) == 262 else 1)


if __name__ == '__main__':
    main()
