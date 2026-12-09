#!/usr/bin/env python3
"""A whole-core run of a TRIXIE game (sim/tb_load.sv with +trixielog, built with TRIXIE=1) against the geometry on the
host: each scene the processor took (trixie_scenes.hex) gives the picture it must have drawn (hostref.c, then
tools/trixie/rast.py over the byte its buffer was cleared to), and each picture swapped in (trixie_pics.bin) must be
it, byte for byte.

  sim/trixie/core_check.py IMAGE.a78 RUNDIR [--work DIR]

The mode and whether the game needs its own world come from the header (byte 62); the world is the one embedded in the
image (bytes 92-99), or the built-in one. Exit 0 when every picture shown equals its reference."""
import os, struct, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOP = os.path.abspath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, os.path.join(TOP, 'tools', 'trixie'))
import rast                                                           # noqa: E402

GEOM = os.path.join(TOP, 'src', 'fpga', 'core', 'trixie', 'fw', 'geom')
FW = os.path.join(TOP, 'src', 'fpga', 'core', 'trixie', 'fw')
LETTERS = {0: (3, 0), ord('B'): (3, 0), ord('b'): (3, 1), ord('G'): (3, 0), ord('g'): (3, 1),
           ord('A'): (1, 0), ord('a'): (1, 1), ord('W'): (2, 0), ord('w'): (2, 1)}
FMT = {1: ('160A', 40), 2: ('320B', 80), 3: ('160B', 80)}


def main():
    a = sys.argv[1:]
    work = None
    if '--work' in a: i = a.index('--work'); work = a[i + 1]; del a[i:i + 2]
    if len(a) != 2: sys.exit(__doc__)
    img, run = open(a[0], 'rb').read(), a[1]
    work = work or tempfile.mkdtemp()
    os.makedirs(work, exist_ok=True)
    if img[59:62] != b'TRX' or img[62] not in LETTERS:
        sys.exit('FAIL  %s: not a TRIXIE image this core takes' % a[0])
    mode, need = LETTERS[img[62]]
    world = None
    if img[92:96] == b'TRXE':
        off = 128 + int.from_bytes(img[96:100], 'big')
        length = int.from_bytes(img[off + 8:off + 12], 'little')
        world = os.path.join(work, 'embedded.trx')
        open(world, 'wb').write(img[off:off + length])
    host = os.path.join(work, 'hostref')
    subprocess.run(['cc', '-O2', '-I' + GEOM, '-I' + FW, '-o', host, os.path.join(HERE, 'hostref.c'),
                    os.path.join(GEOM, 'trixie_geom.c'), os.path.join(GEOM, 'trixie_wload.c')], check=True)
    scenes = os.path.join(run, 'trixie_scenes.hex')
    r = subprocess.run([host, world or '-', str(mode), str(need), scenes], capture_output=True, text=True, check=True)
    lines = r.stdout.split('\n')
    if lines[0].startswith('refused'):
        sys.exit('FAIL  the reference refuses the world (%s): the core should not have served scenes' % lines[0])
    frames, i = [], 0
    while i < len(lines) and lines[i].startswith('frame'):
        n = int(lines[i].split()[1]); i += 1
        frames.append([list(map(int, l.split())) for l in lines[i:i + n]]); i += n
    pics = open(os.path.join(run, 'trixie_pics.bin'), 'rb').read()
    rec = 1 + 15360
    shown = len(pics) // rec
    fmt, rowb = FMT[mode]
    n = min(shown, len(frames))
    if n == 0:
        sys.exit('FAIL  no picture shown (%d scenes served, %d pictures)' % (len(frames), shown))
    bad = []
    for k in range(n):
        clr, got = pics[k * rec], pics[k * rec + 1:k * rec + 1 + 192 * rowb]
        f = rast.Frame(fmt, pairs=bool(frames[k] and frames[k][0][7]))
        f.clear(clr)
        for t in frames[k]:
            f.pairs = bool(t[7])
            f.tri(t[:7] + [t[8]])
        want = bytes(f.bytes())
        if got != want:
            j = next(j for j in range(len(want)) if got[j] != want[j])
            bad.append('picture %d (%d triangles): row %d byte %d %02x, the reference %02x' % (
                k, len(frames[k]), j // rowb, j % rowb, got[j], want[j]))
    tris = sum(len(f) for f in frames[:n])
    if bad:
        print('FAIL  %d of %d pictures differ; the first: %s' % (len(bad), n, bad[0]))
        sys.exit(1)
    print('PASS  %s (%s, %s world): %d scenes served, %d pictures shown, every one equal to the reference (%d triangles)'
          % (os.path.basename(a[0]), fmt + (' segmented' if img[62] in b'Gg' else ''),
             'embedded' if world else 'built-in', len(frames), shown, tris))


if __name__ == '__main__':
    main()
