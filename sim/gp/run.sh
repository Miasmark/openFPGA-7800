#!/bin/bash
# gp_cpu's checks (Verilator; Python's unicorn for 2 and 3).
#   sim/gp/run.sh [N]
#   1  tb_gp built in five configurations (DIV_BITS BTB_BITS DIV_EARLY): 1 0 0 and 1 0 1 and 2 0 1 (no branch target
#      buffer: the model's clocks exactly), 1 8 1 and 2 8 1 (the buffer)
#   2  randtest.py: N random programs (default 200) on each, against Unicorn, with and without wait states
#   3  with TRIXIE (a directory holding trixie_geom.c, trixie_geom.h, trixie_wload.c and trixie_world.h) and DEMOS
#      (a directory of mkin.py's *.in): the geometry test program (fw/) built for RV32IM and for the host; each demo
#      on the host (the digests), on the model (each configuration without the buffer) and on every build: the same
#      digests as the host's, the same instructions a frame as the model's, and without the buffer the same clocks
# Exit 0 when every check passes. WORK=DIR keeps the builds (default sim/work_gp).
set -e -o pipefail
here=$(cd "$(dirname "$0")" && pwd); top=$(cd "$here/../.." && pwd)
W=${WORK:-$top/sim/work_gp}; mkdir -p "$W"
N=${1:-200}
CFGS="1_0_0 1_0_1 2_0_1 1_8_1 2_8_1"
fail=0
for c in $CFGS; do
    IFS=_ read -r db bb de <<< "$c"
    verilator --cc --exe --build -O3 -j 4 --top-module gp_sim -GDIV_BITS=$db -GBTB_BITS=$bb -GDIV_EARLY=$de \
        -Wall -Wno-fatal -Wno-UNUSEDSIGNAL -Wno-DECLFILENAME \
        "$top/src/fpga/core/gp/gp_cpu.sv" "$here/gp_sim.sv" "$here/tb_gp.cpp" -Mdir "$W/obj_$c" -o tb_gp \
        > "$W/build_$c.log" 2>&1 || { tail -20 "$W/build_$c.log"; echo "FAIL  build $c"; exit 1; }
    if grep -q "%Warning" "$W/build_$c.log"; then grep "%Warning" "$W/build_$c.log" | head; echo "FAIL  build $c: warnings"; fail=1; fi
done
echo "ok    built: $CFGS"
TBS=$(for c in $CFGS; do echo "$W/obj_$c/tb_gp"; done)
# shellcheck disable=SC2086
if python3 "$here/randtest.py" $TBS --n "$N" --work "$W/rand"; then echo "ok    random programs"; else fail=1; fi

if [ -z "${TRIXIE:-}" ] || [ -z "${DEMOS:-}" ]; then
    echo "SKIP  the geometry (TRIXIE and DEMOS not set)"; exit $fail
fi
CC=${RVCC:-riscv64-unknown-elf-gcc}
$CC -march=rv32im -mabi=ilp32 -O2 -ffreestanding -fno-builtin -nostdlib -I"$here/fw/inc" -I"$TRIXIE" \
    -Wl,-T,"$here/fw/link.ld" -o "$W/geom.elf" "$here/fw/start.S" "$here/fw/driver.c" "$here/fw/lib.c" \
    "$TRIXIE/trixie_geom.c" "$TRIXIE/trixie_wload.c" -lgcc
${CC%gcc}objcopy -O binary -j .text "$W/geom.elf" "$W/geom.bin"
cc -O2 -I"$TRIXIE" -I"$here/fw" -o "$W/host" "$here/fw/host.c" "$TRIXIE/trixie_geom.c" "$TRIXIE/trixie_wload.c"
echo "ok    the test program: $(stat -c %s "$W/geom.bin") bytes"
printf '%-12s' demo; for c in $CFGS; do printf '%17s' "$c"; done; echo
for d in "$DEMOS"/*.in; do
    name=$(basename "$d" .in)
    "$W/host" "$d" > "$W/$name.host.json"
    line=$(printf '%-12s' "$name")
    for c in $CFGS; do
        IFS=_ read -r db bb de <<< "$c"
        "$W/obj_$c/tb_gp" --code "$W/geom.bin" --in "$d" --out "$W/$name.$c.json" > /dev/null || { echo "FAIL  $name $c: tb_gp"; fail=1; continue; }
        mf="$W/$name.model_${db}_$de.json"
        [ -f "$mf" ] || python3 "$here/model.py" "$W/geom.bin" "$d" "$mf" --div-bits "$db" --early "$de" > /dev/null
        r=$(python3 - "$W/$name.$c.json" "$mf" "$W/$name.host.json" "$bb" <<'PY'
import json, sys
r, m, h = json.load(open(sys.argv[1])), json.load(open(sys.argv[2])), json.load(open(sys.argv[3]))
why = []
if r['dig'] != h: why.append('digests')
if r['ins'] != m['ins']: why.append('instructions')
if sys.argv[4] == '0' and r['clk'] != m['clk']: why.append('clocks')
print(('BAD:' + ','.join(why)) if why else '%dk/%dk' % (r['res']['clk_mean'] / 1000, r['res']['clk_max'] / 1000))
PY
)
        case $r in BAD*) fail=1;; esac
        line="$line$(printf '%17s' "$r")"
    done
    echo "$line"
done
[ $fail = 0 ] && echo "PASS" || echo "FAIL"
exit $fail
