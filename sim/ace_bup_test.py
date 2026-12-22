#!/usr/bin/env python3
"""Build a game-free ACE cartridge with a BupChip that sends one command, for
the whole-core test in run_sim.sh (tb_load.sv +bupfw), and the ARSC block the
core must build from it (bupchip/ace/ace_model.py), for the model's PCM.

  ace_bup_test.py OUT.a78 --arsc BLOCK [--cmd 0x80] [--delay-ms 30]

The image is an A78 v4 header with mapper byte 64 = 5 (ACE) and byte 66 =
$80 (a BupChip), and a 128 KiB ROM. The synthetic CoreTone chunks
(bupchip/model/synth_arsc.py: a CSMP, a CINS and the CMUS songs) sit inside
the ROM from offset 0x10001, each one byte further off a multiple of 4 than
the last, as a real image's fall where they will; there is no ARSC block.
The program at $8000 (the board's fixed first 32 KiB) locks the console in
7800 mode, waits --delay-ms, then sends the command as these games do: one
write to $8007, then a write to $8000.
"""
import argparse, os, struct, sys
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "bupchip", "model"))
sys.path.insert(0, os.path.join(here, "bupchip", "ace"))
import synth_arsc
from ace_model import block

ap = argparse.ArgumentParser()
ap.add_argument("out")
ap.add_argument("--arsc", required=True, help="write the block the core must build here")
ap.add_argument("--cmd", default="0x80", help="the command byte ($80 | n plays song n)")
ap.add_argument("--delay-ms", type=float, default=30.0)
a = ap.parse_args()

# the synthetic block's chunks; its "XMUS" song is no CMUS and stays out
blk = synth_arsc.build()
o = struct.unpack("<II32I", blk[4:140])
def at(off):
    ends = sorted(x for x in o if x > off) + [len(blk)]
    return blk[off:ends[0]]
chunks = [at(o[0]), at(o[1])] + [at(x) for x in o[2:] if x and blk[x:x + 4] == b"CMUS"]

passes = max(1, min(255, round(a.delay_ms * 1789.77 / 1287)))
cmd = int(a.cmd, 0) & 0xFF
prog = bytes([
    0x78, 0xD8,                          # SEI, CLD
    0xA9, 0x07, 0x85, 0x01,              # INPTCTRL: lock, MARIA on, BIOS out
    0xA0, passes,                        # LDY #passes
    0xA2, 0x00,                          # outer: LDX #0
    0xCA, 0xD0, 0xFD,                    # inner: DEX, BNE inner
    0x88, 0xD0, 0xF8,                    # DEY, BNE outer
    0xA9, cmd, 0x8D, 0x07, 0x80,         # LDA #cmd, STA $8007
    0xA9, 0x00, 0x8D, 0x00, 0x80,        # LDA #0, STA $8000
    0x4C, 0x1A, 0x80,                    # idle: JMP idle
    0x40,                                # rti
])
assert prog[0x1A] == 0x4C
rom = bytearray([0xFF] * 0x20000)
rom[0:len(prog)] = prog
rti = 0x8000 + len(prog) - 1
for vec, v in ((0x7FFA, rti), (0x7FFC, 0x8000), (0x7FFE, rti)):
    rom[vec], rom[vec + 1] = v & 0xFF, v >> 8
pos = 0x10001
for c in chunks:
    rom[pos:pos + len(c)] = c
    pos += len(c) + 1 + (pos & 1)        # move the next one off its alignment
assert pos < len(rom)

hdr = bytearray(128)
hdr[0] = 4                               # header version: v4 has the mapper byte
hdr[1:17] = b"ATARI7800".ljust(16, b"\0")
hdr[17:49] = b"Pocket ACE BupChip test".ljust(32, b"\0")
hdr[49:53] = len(rom).to_bytes(4, "big")
hdr[55] = 1; hdr[56] = 1                 # joysticks
hdr[57] = 0                              # NTSC
hdr[64] = 5                              # mapper: ACE
hdr[66] = 0x80                           # a BupChip
hdr[100:128] = b"ACTUAL CART DATA STARTS HERE"
img = bytes(hdr) + bytes(rom)
open(a.out, "wb").write(img)
b = block(img)
open(a.arsc, "wb").write(b)
print(f"{a.out}: {len(img)} bytes, {len(chunks)} chunks; block {len(b)} bytes; command ${cmd:02X} after "
      f"{passes} delay passes (~{passes * 1287 / 1789.77:.1f} ms)")
