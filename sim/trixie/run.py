#!/usr/bin/env python3
"""trixie_pocket alone, against the reference: the geometry on the host (hostref.c, the same engine and world checks as
the processor's program) and the cart's reference rasterizer (tools/trixie/rast.py), picture for picture.

  sim/trixie/run.py [--frames N] [--demos DIR] [--work DIR] [--quick]

Builds hostref and tb_trixie (Verilator), then runs:
  1  the built-in world in 160A, 320B and 160B, and 160B as the segmented canvas, N scenes each (default 12) of the
     demo's layout (the plane, five rings, the HUD) at random, the clear byte $00, then $55 in one case; every picture
     read through MARIA's window (tools/trixie/layout.py's row_addr) equal to the reference's, byte for byte
  2  the window: every address $3F00-$80FF in each format (and the segmented canvas under four masks): whether TRIXIE
     answers (m_hit) and the byte, against layout.py's fb_index and region
  3  the refusals: a game that needs its own world and has none; a world not for the mode; a broken world (the
     loader's own code); each status equal to hostref's
  4  with --demos DIR (each NAME/NAME.trx with NAME.hex, the scenes, and NAME.mode, its mode letter as in header byte
     62): every demo's world and scenes, as in 1
Exit 0 when everything agrees."""
import os, random, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOP = os.path.abspath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, os.path.join(TOP, 'tools', 'trixie'))
import layout, rast                                                   # noqa: E402

FMT = {1: '160A', 2: '320B', 3: '160B'}
GEOM = os.path.join(TOP, 'src', 'fpga', 'core', 'trixie', 'fw', 'geom')
FW = os.path.join(TOP, 'src', 'fpga', 'core', 'trixie', 'fw')
CORE = os.path.join(TOP, 'src', 'fpga', 'core')


def build(work):
    subprocess.run(['cc', '-O2', '-Wall', '-Wextra', '-I' + GEOM, '-I' + FW, '-o', os.path.join(work, 'hostref'),
                    os.path.join(HERE, 'hostref.c'), os.path.join(GEOM, 'trixie_geom.c'),
                    os.path.join(GEOM, 'trixie_wload.c')], check=True)
    log = os.path.join(work, 'verilator.log')
    r = subprocess.run(['verilator', '--cc', '--exe', '--build', '-O3', '-j', '4', '--top-module', 'trixie_pocket',
                        '-Wno-fatal', '-Wno-WIDTH', '-Wno-UNUSED', '-Wno-PINCONNECTEMPTY', '-Wno-MULTIDRIVEN',
                        '-GROM_HEX="%s"' % os.path.join(CORE, 'trixie', 'trixie_fw.hex'),
                        os.path.join(CORE, 'gp', 'gp_cpu.sv'), os.path.join(CORE, 'trixie', 'tx_ram.sv'),
                        os.path.join(CORE, 'trixie', 'trixie_u.v'), os.path.join(CORE, 'trixie', 'trixie_pocket.sv'),
                        os.path.join(HERE, 'tb_trixie.cpp'), '-Mdir', os.path.join(work, 'obj'), '-o', 'tb_trixie'],
                       stdout=open(log, 'w'), stderr=subprocess.STDOUT)
    if r.returncode:
        sys.exit(open(log).read()[-3000:] + '\nFAIL  the Verilator build')
    return os.path.join(work, 'hostref'), os.path.join(work, 'obj', 'tb_trixie')


def demo_scenes(rng, n):
    """Scenes of the built-in world's layout (the programmer's guide, "The demo's scene")."""
    out = []
    for k in range(n):
        b = bytearray(64)
        b[0] = k & 0xFF
        b[1] = rng.randrange(2)                                       # the HUD
        b[2] = rng.randrange(100)
        px, py, pz = (rng.randint(-1500, 1500) for _ in range(3))
        for i, v in enumerate((px, py, pz)):
            b[4 + 2 * i:6 + 2 * i] = (v & 0xFFFF).to_bytes(2, 'little')
        b[0x0A] = rng.randrange(256)
        b[0x0B] = rng.randint(-40, 40) & 0xFF
        b[0x0C] = rng.randint(-60, 60) & 0xFF
        for i in range(5):
            o = 0x10 + 8 * i
            for j, v in enumerate((px + rng.randint(-900, 900), py + rng.randint(-500, 500), pz + rng.randint(-2500, 2500))):
                b[o + 2 * j:o + 2 * j + 2] = (max(-32768, min(32767, v)) & 0xFFFF).to_bytes(2, 'little')
            b[o + 6] = rng.randrange(256)
            b[o + 7] = rng.choice([0x80, 0x81, 0x00])
        out.append(bytes(b))
    return out


def reference(hostref, world, mode, need, scenes_file, clr):
    r = subprocess.run([hostref, world or '-', str(mode), str(need), scenes_file], capture_output=True, text=True, check=True)
    lines = r.stdout.split('\n')
    if lines[0].startswith('refused'):
        return lines[0].split()[1:], None
    pics, i = [], 0
    while i < len(lines) and lines[i].startswith('frame'):
        n = int(lines[i].split()[1]); i += 1
        tris = [list(map(int, l.split())) for l in lines[i:i + n]]; i += n
        f = rast.Frame(FMT[mode], pairs=bool(tris and tris[0][7]) if tris else False)
        f.clear(clr if pics else 0)        # (the first picture was cleared at the reset, with $0541's reset value, 0)
        for t in tris:
            f.pairs = bool(t[7])
            f.tri(t[:7] + [t[8]])
        pics.append(f.bytes())
    return None, pics


def run_case(name, tb, hostref, work, mode, seg=0, need=0, world=None, scenes=(), clr=0, eoff=0x1000):
    F = layout.Fmt(FMT[mode], seg=bool(seg))
    rows = os.path.join(work, 'rows_%d_%d.txt' % (mode, seg))
    with open(rows, 'w') as f:
        for r in range(192):
            for c in range(F.ROWB):
                f.write('%04x\n' % F.row_addr(r, c))
    sf = os.path.join(work, name + '.scenes')
    with open(sf, 'w') as f:
        f.write(''.join(s.hex() + '\n' for s in scenes))
    want_refused, pics = reference(hostref, world, mode, need, sf, clr)
    dump = os.path.join(work, name + '.dump')
    cmd = [tb, '--mode', str(mode), '--seg', str(seg), '--need', str(need), '--clear', str(clr), '--scenes', sf,
           '--rows', rows, '--out', dump, '--embed-off', str(eoff)] + (['--world', world] if world else [])
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode:
        return 'FAIL  %s: tb_trixie: %s' % (name, (r.stderr or r.stdout).strip()[-300:])
    st = r.stdout.split('\n')[0].split()
    if want_refused is not None:
        got = ['%d' % int(st[2]), '%d' % int(st[3])] if st[1] == '3' else ['(running)']
        return ('ok    %s: refused, as the reference (%s)' % (name, ' '.join(got)) if got == want_refused
                else 'FAIL  %s: status %s, the reference refused %s' % (name, ' '.join(st[1:]), ' '.join(want_refused)))
    if st[1] != '2':
        return 'FAIL  %s: the processor did not start (status %s)' % (name, ' '.join(st[1:]))
    data = open(dump, 'rb').read()
    n = 192 * F.ROWB
    bad = [k for k in range(len(pics)) if data[k * n:(k + 1) * n] != bytes(pics[k])]
    if len(data) != n * len(pics):
        return 'FAIL  %s: %d pictures read, %d expected' % (name, len(data) // n, len(pics))
    clocks = [int(l.split()[3]) for l in r.stdout.split('\n') if l.startswith('frame')]
    lit = sum(sum(1 for b in p if b) for p in pics)
    if bad:
        k = bad[0]; p = data[k * n:(k + 1) * n]
        i = next(i for i in range(n) if p[i] != pics[k][i])
        return 'FAIL  %s: %d of %d pictures differ; frame %d first at row %d byte %d: %02x, the reference %02x' % (
            name, len(bad), len(pics), k, i // F.ROWB, i % F.ROWB, p[i], pics[k][i])
    return 'ok    %s: %d pictures equal the reference (%d bytes not 0); clocks from $053F to the picture: mean %d, max %d' % (
        name, len(pics), lit, sum(clocks) // max(1, len(clocks)), max(clocks, default=0))


def map_case(name, tb, work, mode, seg, masks):
    F = layout.Fmt(FMT[mode], seg=bool(seg))
    rows = os.path.join(work, 'rows_%d_%d.txt' % (mode, seg))
    mf = os.path.join(work, name + '.map')
    sf = os.path.join(work, name + '.scenes')
    open(sf, 'w').write(bytes(64).hex() + '\n')
    r = subprocess.run([tb, '--mode', str(mode), '--seg', str(seg), '--scenes', sf, '--rows', rows, '--out',
                        os.path.join(work, name + '.dump'), '--map', mf, '--masks', ','.join('0x%x' % m for m in masks)],
                       capture_output=True, text=True)
    if r.returncode:
        return 'FAIL  %s: tb_trixie: %s' % (name, r.stderr.strip()[-300:])
    pic = open(os.path.join(work, name + '.dump'), 'rb').read()
    fb = bytearray(192 * F.ROWB)                                       # the picture by fb index, from its row-order read
    for r_ in range(192):
        for c in range(F.ROWB):
            fb[F.fb_index(F.row_addr(r_, c))] = pic[r_ * F.ROWB + c]
    bad, checked = [], 0
    for l in open(mf):
        m, a, hit, b = l.split(); m, a, hit, b = int(m, 16), int(a, 16), int(hit), int(b, 16)
        win = (0x4000 <= a < (0x6000 if mode == 1 else 0x8000))
        want_hit = win and (not seg or F.fb_index(a) is None or (m >> F.region(a) & 1) == 1)
        if hit != want_hit:
            bad.append('mask %03x $%04x: hit %d, expected %d' % (m, a, hit, want_hit)); continue
        if hit:
            i = F.fb_index(a)
            want = 0 if i is None else fb[i]
            checked += 1
            if b != want:
                bad.append('mask %03x $%04x: %02x, expected %02x' % (m, a, b, want))
    if bad:
        return 'FAIL  %s: %d addresses wrong, the first %s' % (name, len(bad), bad[0])
    return 'ok    %s: %d addresses with %d masks: every hit and byte as layout.py says' % (name, 0x80FF - 0x3F00, len(masks))


def main():
    a = sys.argv[1:]
    frames, demos, work, quick = 12, None, None, False
    while a:
        x = a.pop(0)
        if x == '--frames': frames = int(a.pop(0))
        elif x == '--demos': demos = a.pop(0)
        elif x == '--work': work = a.pop(0)
        elif x == '--quick': quick = True
        else: sys.exit(__doc__)
    work = work or tempfile.mkdtemp()
    os.makedirs(work, exist_ok=True)
    hostref, tb = build(work)
    rng = random.Random(7800)
    res = []
    for mode, seg, clr in ((1, 0, 0), (2, 0, 0), (3, 0, 0x00), (3, 1, 0x55)):
        res.append(run_case('builtin_%s%s' % (FMT[mode], '_seg' if seg else ''), tb, hostref, work, mode, seg,
                            scenes=demo_scenes(rng, frames), clr=clr))
        print(res[-1], flush=True)
    for mode, seg, masks in ((1, 0, [0xFFF]), (2, 0, [0xFFF]), (3, 0, [0xFFF]), (3, 1, [0xFFF, 0x000, 0xA5C, 0x3F1])):
        res.append(map_case('map_%s%s' % (FMT[mode], '_seg' if seg else ''), tb, work, mode, seg, masks))
        print(res[-1], flush=True)
    # the refusals
    hello = None
    res.append(run_case('refuse_need', tb, hostref, work, 3, need=1, scenes=demo_scenes(rng, 1)))
    print(res[-1], flush=True)
    bw = os.path.join(work, 'broken.trx')
    if demos and os.path.exists(os.path.join(demos, 'hello_b', 'hello_b.trx')):
        hello = os.path.join(demos, 'hello_b', 'hello_b.trx')
    if hello:
        b = bytearray(open(hello, 'rb').read()); b[20] ^= 0x5A
        open(bw, 'wb').write(b)
        res.append(run_case('refuse_broken', tb, hostref, work, 3, world=bw, scenes=demo_scenes(rng, 1)))
        print(res[-1], flush=True)
        res.append(run_case('refuse_mode', tb, hostref, work, 1, world=hello, scenes=demo_scenes(rng, 1)))
        print(res[-1], flush=True)
    if demos:
        for name in sorted(os.listdir(demos)):
            d = os.path.join(demos, name)
            if not os.path.exists(os.path.join(d, name + '.mode')): continue
            letter = open(os.path.join(d, name + '.mode')).read().strip()
            mode = {'A': 1, 'a': 1, 'W': 2, 'w': 2, 'B': 3, 'b': 3, 'G': 3, 'g': 3}[letter]
            sc = [bytes.fromhex(l.strip()) for l in open(os.path.join(d, name + '.hex')) if l.strip()]
            if quick: sc = sc[:4]
            res.append(run_case('demo_' + name, tb, hostref, work, mode, seg=int(letter in 'Gg'), need=int(letter.islower()),
                                world=os.path.join(d, name + '.trx'), scenes=sc))
            print(res[-1], flush=True)
    bad = [r for r in res if not r.startswith('ok')]
    print('%s: %d checks, %d failed' % ('PASS' if not bad else 'FAIL', len(res), len(bad)))
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
