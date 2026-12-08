#!/usr/bin/env python3
"""gp_cpu against Unicorn (QEMU's RV32IM) on random programs.

  randtest.py TB [TB ...] [--n N] [--len L] [--seed S] [--work DIR]

Each program: every register given a random value, then L random items: register and immediate arithmetic, shifts,
LUI and AUIPC, the multiplies, the divides (often on 0, -1, 1, 0x80000000 and small values), loads and stores of every width around a
data area, forward branches and jumps (JAL, and JALR through AUIPC) over the next 1-3 items, and short counted loops
(a backward branch). The registers are drawn from x1-x12, so that most instructions read what the last few wrote
(forwarding, and the load and multiply waits). It ends with a store to MARK (0xE0000000).
Each TB (a tb_gp build: one for each DIV_BITS) runs every program three times: no wait states, and with the fetch and
data ports held at random (two seeds). Compared with Unicorn: every instruction that leaves, in order (pc, the register
written, its value) and the data area (2 KB) at the end. Exit 0 when all agree."""
import os, random, struct, subprocess, sys, tempfile
from unicorn import Uc, UC_ARCH_RISCV, UC_MODE_RISCV32, UC_HOOK_CODE, UC_HOOK_MEM_WRITE
from unicorn.riscv_const import UC_RISCV_REG_X0

DATA, MARK = 0x40000000, 0xE0000000


def r_t(f7, rs2, rs1, f3, rd, op): return f7 << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | rd << 7 | op
def i_t(imm, rs1, f3, rd, op): return (imm & 0xFFF) << 20 | rs1 << 15 | f3 << 12 | rd << 7 | op
def s_t(imm, rs2, rs1, f3, op): return ((imm >> 5) & 0x7F) << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | (imm & 31) << 7 | op
def b_t(imm, rs2, rs1, f3):
    return (((imm >> 12) & 1) << 31 | ((imm >> 5) & 0x3F) << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 |
            ((imm >> 1) & 0xF) << 8 | ((imm >> 11) & 1) << 7 | 0x63)
def u_t(imm20, rd, op): return (imm20 & 0xFFFFF) << 12 | rd << 7 | op
def j_t(imm, rd):
    return (((imm >> 20) & 1) << 31 | ((imm >> 1) & 0x3FF) << 21 | ((imm >> 11) & 1) << 20 | ((imm >> 12) & 0xFF) << 12 |
            rd << 7 | 0x6F)


def li(rd, v):
    v &= 0xFFFFFFFF
    lo = v & 0xFFF
    if lo >= 0x800: lo -= 0x1000
    hi = ((v - lo) >> 12) & 0xFFFFF
    return [u_t(hi, rd, 0x37), i_t(lo, rd, 0, rd, 0x13)]


def program(rng, length):
    R = lambda: rng.randint(1, 12)
    S = lambda: rng.choice([0] + list(range(1, 13)))        # a source: x0 now and then
    def simple():
        k = rng.random()
        if k < 0.18:
            f3 = rng.randrange(8); f7 = 0x20 if f3 in (0, 5) and rng.random() < 0.5 else 0
            return [r_t(f7, S(), S(), f3, R(), 0x33)]
        if k < 0.36:
            f3 = rng.randrange(8)
            if f3 == 1: return [i_t(rng.randrange(32), S(), 1, R(), 0x13)]
            if f3 == 5: return [i_t(rng.randrange(32) | (0x400 if rng.random() < 0.5 else 0), S(), 5, R(), 0x13)]
            return [i_t(rng.randint(-2048, 2047), S(), f3, R(), 0x13)]
        if k < 0.40: return [u_t(rng.randrange(1 << 20), R(), rng.choice([0x37, 0x17]))]
        if k < 0.52: return [r_t(1, S(), S(), rng.randrange(4), R(), 0x33)]
        if k < 0.60:
            pre = []
            a, b = R(), R()
            k = rng.random()                                   # the divisor: 0, -1, 1, small, or as it is
            if k < 0.25: pre += [i_t(rng.choice([0, -1, 1]), 0, 0, b, 0x13)]
            elif k < 0.55: pre += [i_t(rng.randint(-2048, 2047), 0, 0, b, 0x13)]
            k = rng.random()                                   # the dividend: 0x80000000, small, or as it is
            if k < 0.2: pre += [u_t(0x80000, a, 0x37)]
            elif k < 0.35: pre += [i_t(rng.randint(-2048, 2047), 0, 0, a, 0x13)]
            return pre + [r_t(1, b, a, rng.randrange(4, 8), R(), 0x33)]
        if k < 0.80:
            f3 = rng.choice([0, 1, 2, 4, 5]); al = {0: 1, 1: 2, 2: 4, 4: 1, 5: 2}[f3]
            return [i_t(rng.randrange(0, 2048 // al) * al, 31, f3, R(), 0x03)]
        f3 = rng.randrange(3); al = 1 << f3
        return [s_t(rng.randrange(0, 2048 // al) * al, S(), 31, f3, 0x23)]

    items = []                                                 # (kind, words, skip)
    for i in range(length):
        k = rng.random()
        if k < 0.10: items.append(('br', [rng.choice([0, 1, 4, 5, 6, 7]), S(), S()], rng.randint(1, 3)))
        elif k < 0.12: items.append(('jal', [R() if rng.random() < 0.7 else 0], rng.randint(1, 3)))
        elif k < 0.14: items.append(('jalr', [R() if rng.random() < 0.7 else 0], rng.randint(1, 3)))
        elif k < 0.16:
            body = sum((simple() for _ in range(rng.randint(2, 10))), [])
            n = rng.randint(1, 4)
            loop = [i_t(n, 0, 0, 30, 0x13)] + body + [i_t(-1, 30, 0, 30, 0x13)]
            loop.append(b_t(-4 * (len(loop) - 1), 0, 30, 1))   # bne x30, x0, back to the body's start
            items.append(('raw', loop, 0))
        else: items.append(('raw', simple(), 0))
    # the layout: every item's size known (a branch 1 word, a JAL 1, a JALR 2)
    size = [len(w) if kd == 'raw' else (2 if kd == 'jalr' else 1) for kd, w, _ in items]
    pro = []
    for r in range(1, 31): pro += li(r, rng.getrandbits(32))
    pro += li(31, DATA)
    for k in range(32): pro += [s_t(4 * k * 16, rng.randint(1, 30), 31, 2, 0x23)]
    addr, a = [], 4 * len(pro)
    for s in size: addr.append(a); a += 4 * s
    end = a
    code = list(pro)
    for i, (kd, w, sk) in enumerate(items):
        tgt = addr[i + 1 + sk] if i + 1 + sk < len(items) else end
        if kd == 'raw': code += w
        elif kd == 'br': code.append(b_t(tgt - addr[i], w[2], w[1], w[0]))
        elif kd == 'jal': code.append(j_t(tgt - addr[i], w[0]))
        else: code += [u_t(0, 29, 0x17), i_t(tgt - addr[i], 29, 0, w[0], 0x67)]
    code += li(29, MARK) + [i_t(-1, 0, 0, 28, 0x13), s_t(0, 28, 29, 2, 0x23)]
    code += [j_t(0, 0)]
    return struct.pack('<%dI' % len(code), *code)


def writes_rd(w):
    op = w & 0x7F
    return op in (0x37, 0x17, 0x6F, 0x67, 0x03, 0x13, 0x33) and (w >> 7) & 31 != 0


def unicorn_run(code):
    mu = Uc(UC_ARCH_RISCV, UC_MODE_RISCV32)
    mu.mem_map(0, 0x40000); mu.mem_write(0, code)
    mu.mem_map(DATA, 0x10000); mu.mem_map(MARK, 0x1000)
    out, pend = [], [None]
    def fin(uc):
        if pend[0] is not None:
            pc, w = pend[0]
            rd = (w >> 7) & 31 if writes_rd(w) else 0
            out.append((pc, rd, uc.reg_read(UC_RISCV_REG_X0 + rd) & 0xFFFFFFFF if rd else 0))
            pend[0] = None
    def on_code(uc, a, size, _):
        fin(uc)
        pend[0] = (a, struct.unpack('<I', uc.mem_read(a, 4))[0])
    def on_mark(uc, acc, a, size, v, _):
        fin(uc); uc.emu_stop()
    mu.hook_add(UC_HOOK_CODE, on_code)
    mu.hook_add(UC_HOOK_MEM_WRITE, on_mark, begin=MARK, end=MARK + 0xFFF)
    mu.emu_start(0, 0x40000, count=2_000_000)
    return out, bytes(mu.mem_read(DATA, 2048))


def main():
    a = sys.argv[1:]
    tbs, n, length, seed, work = [], 200, 300, 1, None
    while a:
        x = a.pop(0)
        if x == '--n': n = int(a.pop(0))
        elif x == '--len': length = int(a.pop(0))
        elif x == '--seed': seed = int(a.pop(0))
        elif x == '--work': work = a.pop(0)
        else: tbs.append(x)
    if not tbs: sys.exit(__doc__)
    work = work or tempfile.mkdtemp()
    os.makedirs(work, exist_ok=True)
    bad = 0; total = 0
    for p in range(n):
        rng = random.Random(seed * 100003 + p)
        code = program(rng, length)
        exp, mem = unicorn_run(code)
        f = os.path.join(work, 'p.bin'); open(f, 'wb').write(code)
        for tb in tbs:
            for waits in ([], ['--iwait', '0.2', '--dwait', '0.2', '--seed', str(p)],
                          ['--iwait', '0.5', '--dwait', '0.05', '--seed', str(p + 7777)]):
                tr, dm = os.path.join(work, 't.txt'), os.path.join(work, 'd.bin')
                r = subprocess.run([tb, '--code', f, '--trace', tr, '--dump', '0x40000000:2048:' + dm, '--max', '4000000']
                                   + waits, capture_output=True, text=True)
                got = []
                for l in open(tr):
                    pc, w, rd, v = l.split()[:4]
                    got.append((int(pc, 16), int(rd, 16), int(v, 16)))
                total += 1
                why = None
                if r.returncode != 0: why = 'exit %d: %s' % (r.returncode, r.stderr.strip()[:200])
                elif got != exp:
                    k = next((i for i, (x, y) in enumerate(zip(got, exp)) if x != y), min(len(got), len(exp)))
                    why = 'instruction %d: RTL %s, Unicorn %s (of %d / %d)' % (
                        k, tuple(map(hex, got[k])) if k < len(got) else '-', tuple(map(hex, exp[k])) if k < len(exp) else '-',
                        len(got), len(exp))
                elif open(dm, 'rb').read() != mem: why = 'the data area differs'
                if why:
                    bad += 1
                    if bad <= 5:
                        keep = os.path.join(work, 'fail%d.bin' % p); open(keep, 'wb').write(code)
                        print('FAIL program %d (%s, %s): %s; kept as %s' % (p, os.path.basename(os.path.dirname(tb)),
                              ' '.join(waits) or 'no waits', why, keep))
    print('%s: %d programs of %d items, %d runs, %d failed' % ('PASS' if not bad else 'FAIL', n, length, total, bad))
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
