#!/usr/bin/env python3
"""Check tb_ace.sv's dumps against ace_model.py.

  check.py LIST DUMPDIR LOG [--pcm SECS]

For each image: asset_ready and asset_size as the model says; in the
block, the ARSC header (tag, CSMP and CINS offsets, 32 song offsets) and
every ROM byte the model places, all written. Bytes the model leaves out
(the pads) may hold anything. Not ACE mode (no block to build): the
size must be the ARSC mode's, which for these images is 0 or the bytes
past the declared size.
With --pcm, and the firmware at src/fpga/mister/rtl/bupchip.hex: each
song's PCM for SECS seconds from the dump equals the model block's.
"""
import os, re, struct, subprocess, sys
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
from ace_model import model, block

lst, dd, log = sys.argv[1:4]
pcm = float(sys.argv[sys.argv.index('--pcm') + 1]) if '--pcm' in sys.argv else 0
paths = [l.split()[0] for l in open(lst) if l.strip()]
res = {}
for l in open(log):
    m = re.match(r'file (\d+): ready (\d) size (\d+)', l)
    if m:
        res[int(m[1])] = (int(m[2]), int(m[3]))
bad = 0
def fail(i, msg):
    global bad
    bad += 1
    print(f'BAD {i} {os.path.basename(paths[i])}: {msg}')

for i, p in enumerate(paths):
    d = open(p, 'rb').read()
    if i not in res:
        fail(i, 'no result'); continue
    ready, size = res[i]
    m = model(d)
    if m is None:
        decl = int.from_bytes(d[49:53], 'big')
        exp = max(0, len(d) - 128 - decl) if decl else 0
        if size != exp or ready != (exp >= 4):
            fail(i, f'not ACE: ready {ready} size {size}, expected size {exp}')
        else:
            print(f'ok {i} {os.path.basename(p)}: not ACE mode, size {size}')
        continue
    if size != m['size'] or ready != (m['size'] >= 4):
        fail(i, f'ready {ready} size {size}, expected {m["size"]}'); continue
    if not size:
        print(f'ok {i} {os.path.basename(p)}: no block'); continue
    blk = open(os.path.join(dd, f'{i}.blk'), 'rb').read()
    msk = open(os.path.join(dd, f'{i}.msk'), 'rb').read()
    ref = block(d)
    want = bytearray(size)
    want[0:140] = b'\1' * 140
    for q, k, n in m['pieces']:
        want[q:q + n] = b'\1' * n
    errs = [j for j in range(size) if want[j] and (not msk[j] or blk[j] != ref[j])]
    if errs:
        j = errs[0]
        fail(i, f'{len(errs)} bytes wrong, first at {j}: {blk[j]:02x} written {msk[j]}, expected {ref[j]:02x}'); continue
    for q, _, _ in m['pieces']:
        if q % 4:
            fail(i, f'chunk at {q} not aligned')
    print(f'ok {i} {os.path.basename(p)}: {size} bytes, CSMP {m["csmp"]}, CINS {m["cins"]}, '
          f'{len(m["songs"])} songs, {len(m["pieces"])} chunks')
    if pcm and os.path.exists(os.path.join(here, '..', '..', '..', 'src/fpga/mister/rtl/bupchip.hex')):
        emu = os.path.join(here, '..', 'model', 'armemu.py')
        for s in range(len(m['songs'])):
            outs = []
            for name, b in (('dump', blk), ('model', ref)):
                f = os.path.join(dd, f'{i}.{name}.arsc')
                open(f, 'wb').write(b)
                r = subprocess.run([sys.executable, emu, f, '--song', str(s), '--secs', str(pcm),
                                    '--pcm', f + f'.s{s}.pcm'], capture_output=True, text=True)
                outs.append(open(f + f'.s{s}.pcm', 'rb').read() if r.returncode == 0 else None)
            nz = sum(1 for k in range(0, len(outs[0] or b''), 4) if outs[0][k:k + 4] != b'\0\0\0\0')
            if outs[0] is None or outs[0] != outs[1]:
                fail(i, f'song {s}: PCM differs from the model block\'s')
            else:
                print(f'   song {s}: PCM equal, {nz} non-zero frames')
print(f'checked {len(paths)}: {bad} bad')
sys.exit(1 if bad else 0)
