#!/usr/bin/env python3
"""Turn a checkout (or a copy of one) into the 7800-only build (POCKET_NO_2600).

    tools/variant_7800only.py [ROOT] [--trixie]      ROOT: default this checkout

Edits, in ROOT, the files the build and the SD card package read; the
sources stay as they are, so a build of an unchanged checkout is the
release build:

src/fpga/ap_core.qsf
    - adds VERILOG_MACRO "POCKET_NO_2600=1": core/cart2600_stub.sv in place
      of cart2600.sv, so a 2600 image gets a screen sending it to the 2600
      core;
    - removes DARIA's three lines (POCKET_DARIA, core/daria.qip,
      core/daria_constraints.sdc): DARIA runs only the 2600's ARM
      cartridges. The BupChip keeps ARIA, as builds before 2.2.1 had it
      (clk_arm = 2 x clk_sys).
    - with --trixie, adds VERILOG_MACRO "POCKET_TRIXIE=1" and
      core/trixie.qip: TRIXIE, the 3D accelerator (core/trixie/README.md).
dist/Cores/Miasmark.7800/data.json
    - removes the Supercharger BIOS (0x107) and FA2 flash (0x10A) slots;
    - the Cartridge slot no longer offers .a26, and offers .s78: an ACE
      cartridge's ROM without a header (an SN Cart image). A headerless
      .bin is a 7800 ROM with a header's defaults (linear up to 52K); the
      core tells them apart by name (core/cart_name.sv).
dist/Cores/Miasmark.7800/interact.json
    - removes the 2600 Video setting.

From 3.0.0 the checkout is already the 7800-only build (this script was run
on it), so the release is that build; on such a tree --trixie only adds
TRIXIE, as the build workflow's trixie variant does (workflow_dispatch). It
refuses to edit a file twice.

The first trial fit (2026-12-03, seed 3, tree 73fcd78; CI runs 47133522927
and, for the release build of the same tree, 47133527721):

                 release     7800-only
    ALMs         16,666      12,576    (90 % -> 68 %; 4,090 fewer)
    RAM blocks   222         100       (of 308)
    DSP blocks   43          43
    clk_sdram    +3.151 ns   +3.114 ns (worst setup, slow 85C)
    clk_arm      +2.436 ns   +9.130 ns (DARIA's 38.18 MHz -> ARIA's 28.64)

Both meet timing. The release figures match 2.2.7's seed 3 in ap_core.qsf.
"""
import json
import os
import sys

args = [a for a in sys.argv[1:] if a != '--trixie']
trixie = '--trixie' in sys.argv[1:]
root = os.path.abspath(args[0] if args else os.path.join(os.path.dirname(__file__), '..'))
qsf = os.path.join(root, 'src', 'fpga', 'ap_core.qsf')
core = os.path.join(root, 'dist', 'Cores', 'Miasmark.7800')

DARIA_LINES = (
    'set_global_assignment -name VERILOG_MACRO "POCKET_DARIA=1"',
    'set_global_assignment -name QIP_FILE core/daria.qip',
    'set_global_assignment -name SDC_FILE core/daria_constraints.sdc',
)
NO_2600 = 'set_global_assignment -name VERILOG_MACRO "POCKET_NO_2600=1"'

lines = open(qsf).read().split('\n')
TRIXIE_LINES = [
    '# With TRIXIE (--trixie; core/trixie/README.md).',
    'set_global_assignment -name VERILOG_MACRO "POCKET_TRIXIE=1"',
    'set_global_assignment -name QIP_FILE core/trixie.qip',
]
if NO_2600 in lines:
    # From 3.0.0 the checkout is the 7800-only build already: --trixie adds
    # TRIXIE to it, and that is all there is left to do.
    if not trixie:
        sys.exit('%s: already the 7800-only build' % qsf)
    if TRIXIE_LINES[1] in lines:
        sys.exit('%s: already has TRIXIE' % qsf)
    i = lines.index(NO_2600) + 1
    lines[i:i] = TRIXIE_LINES
    open(qsf, 'w').write('\n'.join(lines))
    print('TRIXIE added to the 7800-only build in %s' % root)
    sys.exit(0)
for d in DARIA_LINES:
    if d not in lines:
        sys.exit('%s: no line %r' % (qsf, d))
out = []
for l in lines:
    if l in DARIA_LINES:
        continue
    out.append(l)
    if l == 'set_global_assignment -name VERILOG_MACRO "POCKET_BUPCHIP=1"':
        out.append('# The 7800-only build (tools/variant_7800only.py): no 2600 cartridge')
        out.append('# logic, and no DARIA.')
        out.append(NO_2600)
        if trixie:
            out += TRIXIE_LINES
open(qsf, 'w').write('\n'.join(out))

p = os.path.join(core, 'data.json')
d = json.load(open(p))
slots = d['data']['data_slots']
slots[:] = [s for s in slots if s['id'] not in ('0x107', '0x10A')]
for s in slots:
    if s['id'] == '0x100':
        s['extensions'] = [e for e in s['extensions'] if e != 'a26'] + ['s78']
json.dump(d, open(p, 'w'), indent=2)

p = os.path.join(core, 'interact.json')
d = json.load(open(p))
v = d['interact']['variables']
v[:] = [x for x in v if x['name'] != '2600 Video']
json.dump(d, open(p, 'w'), indent=2)

print('7800-only build set up in %s' % root)
