#!/usr/bin/env python3
"""Game-free ACE + BupChip images for tb_ace.sv: random ROM bytes with the
synthetic CoreTone chunks of ../model/synth_arsc.py placed at every byte
alignment, and the edge cases. Writes OUT/NAME.a78 and OUT/list.

  gen.py OUT [EXTRA.a78 ...]     EXTRA: more images to run (local files)
"""
import os, random, struct, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'model'))
import synth_arsc as sa

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
rng = random.Random(7)
TAGS = (b'CSMP', b'CINS', b'CMUS', b'CSFX', b'ARSC')


def rnd(n):
    b = bytearray(rng.randbytes(n))
    for i in range(n - 3):               # no tag by chance
        if bytes(b[i:i + 4]) in TAGS:
            b[i] ^= 0x20
    return b


def chunks():
    """The synthetic block's CSMP, CINS and its CMUS songs (not the bad tag)."""
    blk = sa.build(4, 'loop')
    o = struct.unpack('<II32I', blk[4:140])
    def at(off):
        ends = sorted(x for x in o if x > off) + [len(blk)]
        return blk[off:ends[0]]
    songs = [at(x) for x in o[2:] if x and blk[x:x + 4] == b'CMUS']
    return at(o[0]), at(o[1]), songs


SMP, INS, MUS = chunks()


def a78(rom, ver=4, mapper=5, aud=0x80, title=b'ace capture bench'):
    h = bytearray(128)
    h[0] = ver
    h[1:17] = b'ATARI7800'.ljust(16, b'\0')
    h[17:49] = title.ljust(32, b'\0')
    h[49:53] = len(rom).to_bytes(4, 'big')
    h[64] = mapper
    h[66] = aud
    h[100:128] = b'ACTUAL CART DATA STARTS HERE'
    return bytes(h) + bytes(rom)


def layout(parts, lead, size=None, gaps=None):
    """lead random bytes, then each part after a gap of gaps[i] random bytes,
    then random bytes up to size."""
    rom = rnd(lead)
    for i, p in enumerate(parts):
        rom += rnd(gaps[i % len(gaps)] if gaps else 0) + p
    if size is not None:
        rom += rnd(size - len(rom))
    return rom


lines = []
def add(name, data, fw=0, pace=0):
    p = os.path.join(out, name + '.a78')
    open(p, 'wb').write(data)
    lines.append(f'{p} {fw} {pace}')

base = [SMP, INS] + MUS
# every residue for every chunk: the lead and gaps move the tags
for r in range(4):
    add(f'align{r}', a78(layout(base, 4096 + r, 65536, gaps=[0, 1 + r, 2, 3, 0])))
add('contiguous', a78(layout(base, 32768 + 1, 98304)))
# the last chunk to the last byte of the ROM, both parities of the tail
for r in range(4):
    add(f'tail{r}', a78(layout(base, 1000 + r, gaps=[r, 0, 1, 0, 2])))
add('tag_at_rom0', a78(layout([MUS[0], SMP, INS] + MUS[1:], 0, 8192 * 4)))
add('ins_before_smp', a78(layout([INS, SMP] + MUS, 777, 65536)))
add('second_csmp_ignored', a78(layout(base + [SMP, INS], 123, 65536)))
add('33_songs', a78(layout([SMP, INS] + [MUS[i % len(MUS)] for i in range(33)], 501, 131072)))
add('no_csmp', a78(layout([INS] + MUS, 300, 32768)))
add('no_cins', a78(layout([SMP] + MUS, 300, 32768)))
add('no_tags', a78(rnd(32768)))
add('v3_header', a78(layout(base, 4097, 65536), ver=3))
add('mapper5_no_bupchip', a78(layout(base, 4097, 65536), aud=0x00))
add('souper_like_mapper0', a78(layout(base, 4097, 65536), mapper=0))
add('fw_after', a78(layout(base, 2049, 65536, gaps=[3, 1, 2, 3, 1])), fw=1)
add('jitter', a78(layout(base, 3001, 65536, gaps=[1, 2, 3, 0, 1])), pace=1)
add('reload_same', a78(layout(base, 3001, 65536, gaps=[1, 2, 3, 0, 1])))
for x in sys.argv[2:]:
    lines.append(f'{os.path.abspath(x)} 0 0')
open(os.path.join(out, 'list'), 'w').write('\n'.join(lines) + '\n')
print(f'{len(lines)} images in {out}')
