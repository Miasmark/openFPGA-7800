#!/bin/bash
# The geometry processor's program: pocket.c, the engine (geom/) and the start, built for RV32IM into
#   ../trixie_fw.hex  (one 32-bit word a line, ROM_WORDS of them: $readmemh in simulation)
#   ../trixie_fw.mif  (the same for Quartus's init_file)
# Both are committed: the core's build needs no RISC-V compiler. build.sh --check rebuilds into a temporary folder
# and fails if either differs from the committed file. Needs riscv64-unknown-elf-gcc (or RVCC).
set -e -o pipefail
here=$(cd "$(dirname "$0")" && pwd); cd "$here"
ROM_WORDS=8192
CC=${RVCC:-riscv64-unknown-elf-gcc}
out=..; [ "${1:-}" = --check ] && { out=$(mktemp -d); trap 'rm -rf "$out"' EXIT; }
b=$(mktemp -d); trap 'rm -rf "$b"; [ "${1:-}" = --check ] && rm -rf "$out"' EXIT
$CC -march=rv32im -mabi=ilp32 -O2 -ffreestanding -fno-builtin -nostdlib -Wall -Wextra -Werror -fstack-usage \
    -DTX_WORK_ADDR=0x40010000 -Iinc -Igeom -I. -Wl,-T,link.ld -Wl,--gc-sections -ffunction-sections \
    -o "$b/pocket.elf" start.S pocket.c lib.c geom/trixie_geom.c geom/trixie_wload.c -lgcc
${CC%gcc}objcopy -O binary -j .text "$b/pocket.elf" "$b/pocket.bin"
python3 - "$b/pocket.bin" "$out/trixie_fw.hex" "$out/trixie_fw.mif" "$ROM_WORDS" <<'PY'
import sys
b = open(sys.argv[1], 'rb').read(); n = int(sys.argv[4])
assert len(b) <= 4 * n, 'the program is %d bytes, the ROM %d' % (len(b), 4 * n)
b += bytes(-len(b) % 4)
w = [int.from_bytes(b[i:i + 4], 'little') for i in range(0, len(b), 4)] + [0] * (n - (len(b) + 3) // 4)
open(sys.argv[2], 'w').write(''.join('%08x\n' % x for x in w))
open(sys.argv[3], 'w').write('-- the geometry processor\'s program (src/fpga/core/trixie/fw/build.sh)\n'
    'WIDTH=32;\nDEPTH=%d;\nADDRESS_RADIX=HEX;\nDATA_RADIX=HEX;\nCONTENT BEGIN\n' % n
    + ''.join('  %04x : %08x;\n' % (i, x) for i, x in enumerate(w)) + 'END;\n')
print('the program: %d bytes of %d' % (len(b), 4 * n))
PY
if [ "${1:-}" = --check ]; then
    for f in trixie_fw.hex trixie_fw.mif; do cmp -s "$out/$f" "../$f" || { echo "FAIL  ../$f is not this build's"; exit 1; }; done
    echo "ok    trixie_fw.hex and trixie_fw.mif are this source's"
fi
