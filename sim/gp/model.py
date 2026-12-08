#!/usr/bin/env python3
"""The clock model gp_cpu was sized with, on Unicorn (QEMU's RV32IM): tb_gp's inputs, tb_gp's RESULT.json.

  model.py PROG.bin BLOB RESULT.json [--div-bits 1|2] [--early 0|1]

An instruction 1 clock; +2 after a jump or a taken branch (a jump always, even to the next address); +1 when it reads
the register a load or a multiply wrote the instruction before (OP-IMM, LOAD and JALR read rs1; OP, STORE and BRANCH
rs1 and rs2); a divide or remainder 2 + 32 / bits clocks, or with --early 3 + n / bits (n: gp_cpu.sv's). No branch
target buffer: gp_cpu built with BTB_BITS=0 and the same divider must give exactly these clocks a frame, and the same
instructions; with the buffer, fewer clocks and the same instructions. The memory map and the marks are tb_gp's."""
import json, struct, sys
from unicorn import Uc, UC_ARCH_RISCV, UC_MODE_RISCV32, UC_HOOK_CODE, UC_HOOK_MEM_WRITE
from unicorn.riscv_const import UC_RISCV_REG_X0


def clz(v):
    return 32 - v.bit_length()


def div_clocks(a, b, f3, bits, early):
    if not early: return 2 + 32 // bits
    signed = not (f3 & 1)
    if signed:
        a = (-a if a & 0x80000000 else a) & 0xFFFFFFFF
        b = (-b if b & 0x80000000 else b) & 0xFFFFFFFF
    if b == 0: n = 32
    else: n = clz(b) - clz(a) + 1 if clz(a) <= clz(b) else 0
    if bits == 2: n = (n + 1) & ~1
    return 3 + n // bits


def main():
    args = sys.argv[1:]
    bits, early = 1, 0
    if '--div-bits' in args: i = args.index('--div-bits'); bits = int(args[i + 1]); del args[i:i + 2]
    if '--early' in args: i = args.index('--early'); early = int(args[i + 1]); del args[i:i + 2]
    if len(args) != 3: sys.exit(__doc__)
    code, blob = open(args[0], 'rb').read(), open(args[1], 'rb').read()
    mu = Uc(UC_ARCH_RISCV, UC_MODE_RISCV32)
    mu.mem_map(0, 0x40000); mu.mem_write(0, code)
    mu.mem_map(0x02000000, (len(blob) + 0xFFFF) & ~0xFFFF); mu.mem_write(0x02000000, blob)
    mu.mem_map(0x40000000, 0x2000000); mu.mem_map(0xE0000000, 0x1000)
    st = dict(clk=0, ins=0, prev=None, wr=0, frames=[], f0=(0, 0), done=False, bad=False)

    def on_code(uc, addr, size, _):
        w = struct.unpack('<I', uc.mem_read(addr, 4))[0]
        st['ins'] += 1
        c = 1
        p = st['prev']
        if p is not None:
            pa, pop = p
            if pop in (0x6F, 0x67) or (pop == 0x63 and addr != pa + 4): c += 2
        op = w & 0x7F; rs1 = (w >> 15) & 31; rs2 = (w >> 20) & 31; rd = (w >> 7) & 31
        reads = {rs1} if op in (0x13, 0x03, 0x67) else {rs1, rs2} if op in (0x33, 0x23, 0x63) else set()
        if st['wr'] and st['wr'] in reads: c += 1
        st['wr'] = 0
        if op == 0x03: st['wr'] = rd
        elif op == 0x33 and (w >> 25) == 1:
            f3 = (w >> 12) & 7
            if f3 < 4: st['wr'] = rd
            else:
                a = uc.reg_read(UC_RISCV_REG_X0 + rs1) & 0xFFFFFFFF if rs1 else 0
                b = uc.reg_read(UC_RISCV_REG_X0 + rs2) & 0xFFFFFFFF if rs2 else 0
                c += div_clocks(a, b, f3, bits, early) - 1
        st['clk'] += c
        st['prev'] = (addr, op)

    def on_mark(uc, access, addr, size, value, _):
        if value == 0xFFFFFFFF: st['done'] = True; uc.emu_stop()
        elif (value >> 16) == 0xEEEE: print('world refused', value & 0xFFFF); st['bad'] = True; uc.emu_stop()
        elif value & 0x80000000: st['frames'].append((st['clk'] - st['f0'][0], st['ins'] - st['f0'][1]))
        else: st['f0'] = (st['clk'], st['ins'])

    mu.hook_add(UC_HOOK_CODE, on_code)
    mu.hook_add(UC_HOOK_MEM_WRITE, on_mark, begin=0xE0000000, end=0xE0000FFF)
    mu.emu_start(0, 0xFFFFFFFF)
    n = len(st['frames'])
    out = mu.mem_read(0x41000000, 12 * n)
    dig = [list(struct.unpack_from('<III', out, 12 * i)) for i in range(n)]
    clk = [f[0] for f in st['frames']]; ins = [f[1] for f in st['frames']]
    rnd = lambda s: (s + n // 2) // n if n else 0
    res = dict(frames=n, done=st['done'] and not st['bad'], clk_mean=rnd(sum(clk)), clk_max=max(clk, default=0),
               ins_mean=rnd(sum(ins)))
    json.dump(dict(res=res, dig=dig, clk=clk, ins=ins), open(args[2], 'w'))
    print(json.dumps(res))
    sys.exit(0 if res['done'] else 1)


if __name__ == '__main__':
    main()
