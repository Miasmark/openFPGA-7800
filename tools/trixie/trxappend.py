#!/usr/bin/env python3
"""Append a TRIXIE world to a game's .a78, past the ROM its header declares (as the BupChip's ARSC block is), and point
the header's locator at it.

  trxappend.py GAME.a78 WORLD.trx OUT.a78 [--mode LETTER] [--replace]

GAME.a78's header must say "TRX" at bytes 59-61 (or give --mode, which writes "TRX" and the mode letter at 62: one of
B b G g A a W w, or 0). Its declared ROM size (bytes 49-52, big-endian) stays what it is, so the cartridge, and its
mapper, are as before; a header that declares 0 (the whole file) gets the ROM's length first, or the world would
become part of the cartridge. The world goes straight after the ROM, and bytes 92-99 get "TRXE" and its offset in the
ROM data (big-endian). An image with a locator already is refused unless --replace (the old world, if it was appended,
is dropped first). The world is checked only for its own length field (+8) and the format's limit, 98,304 bytes; the
core keeps at most 63,488 of it (src/fpga/core/trixie/README.md), and says so here.
SPDX-License-Identifier: MIT"""
import sys

LETTERS = b'BbGgAaWw\x00'
FORMAT_MAX, POCKET_MAX = 98304, 63488


def fail(msg):
    sys.exit('trxappend.py: ' + msg)


def main():
    a = sys.argv[1:]
    mode, replace = None, False
    if '--mode' in a:
        i = a.index('--mode'); m = a[i + 1]; del a[i:i + 2]
        mode = 0 if m == '0' else ord(m) if len(m) == 1 else None
        if mode is None or bytes([mode]) not in LETTERS: fail('--mode: one of B b G g A a W w, or 0')
    if '--replace' in a: a.remove('--replace'); replace = True
    if len(a) != 3: sys.exit(__doc__)
    img, world = bytearray(open(a[0], 'rb').read()), open(a[1], 'rb').read()
    if len(img) < 128 or img[1:10] != b'ATARI7800': fail('%s: not an .a78 (no "ATARI7800" at bytes 1-9)' % a[0])
    if mode is not None:
        img[59:62] = b'TRX'; img[62] = mode
    if img[59:62] != b'TRX': fail('%s: no "TRX" at bytes 59-61 (give --mode)' % a[0])
    if len(world) < 12 or int.from_bytes(world[8:12], 'little') != len(world):
        fail('%s: not a world file (its length at +8 is not the file\'s)' % a[1])
    if len(world) > FORMAT_MAX: fail('%s: %d bytes, over the format\'s %d' % (a[1], len(world), FORMAT_MAX))
    rom = len(img) - 128
    declared = int.from_bytes(img[49:53], 'big')
    if img[92:96] == b'TRXE':
        if not replace: fail('%s: has a world locator already (--replace)' % a[0])
        old = int.from_bytes(img[96:100], 'big')
        if declared and old >= declared:
            del img[128 + declared:]                     # the old world was appended: drop it
            rom = declared
    if declared == 0:
        img[49:53] = rom.to_bytes(4, 'big'); declared = rom
    if declared > rom: fail('%s: declares %d bytes of ROM, has %d' % (a[0], declared, rom))
    del img[128 + declared:]                             # anything already past the ROM goes (one appended block)
    img[92:96] = b'TRXE'
    img[96:100] = declared.to_bytes(4, 'big')
    img += world
    open(a[2], 'wb').write(img)
    note = '' if len(world) <= POCKET_MAX else '; over the %d bytes the Pocket core keeps: it will refuse it' % POCKET_MAX
    print('%s: %s (%d bytes) appended at ROM offset 0x%X, after %d bytes of cartridge%s'
          % (a[2], a[1], len(world), declared, declared, note))


if __name__ == '__main__':
    main()
