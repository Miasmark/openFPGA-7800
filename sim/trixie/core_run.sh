#!/bin/bash
# TRIXIE games through the whole core: tb_load built as the 7800-only build with TRIXIE (sim/run_sim.sh with
# NO_2600=1 DARIA=0 TRIXIE=1 BUILD_TOP=tb_load), each image run for MS simulated milliseconds with +trixielog, then
# sim/trixie/core_check.py: every picture the core swapped in against the geometry on the host. With DUMP=N, N
# frames of the video from 3/4 of the run on, as PNG beside the run (needs Python's PIL).
#   sim/trixie/core_run.sh IMAGE.a78 [IMAGE.a78 ...]
# Environment: WORK (default sim/work_trixie), MS (default 400), JOBS (runs at once, default 4), DUMP (default 0),
# VERILATOR (5.040, as run_sim.sh needs), NOBUILD=1 (use the bench that is there).
# Exit 0 when every image passes.
set -e -o pipefail
here=$(cd "$(dirname "$0")" && pwd); top=$(cd "$here/../.." && pwd)
W=${WORK:-$top/sim/work_trixie}; mkdir -p "$W"; W=$(cd "$W" && pwd)
MS=${MS:-400}; JOBS=${JOBS:-4}; DUMP=${DUMP:-0}
[ $# -gt 0 ] || { sed -n 2,9p "$0"; exit 2; }
if [ "${NOBUILD:-0}" != 1 ]; then
    WORK=$W NO_2600=1 DARIA=0 TRIXIE=1 BUILD_TOP=tb_load bash "$top/sim/run_sim.sh" > "$W/build.log" 2>&1 \
        || { tail -20 "$W/build.log"; echo "FAIL  the bench's build"; exit 1; }
fi
one() {
    local img=$1 name; name=$(basename "$img" .a78)
    local r="$W/runs/$name"; rm -rf "$r"; mkdir -p "$r"
    ln -sfn "$W/rtl" "$r/rtl"                                  # (the bench reads its palettes from rtl/)
    local dump=""; [ "$DUMP" -gt 0 ] && dump="+dumpat=$((MS * 3 / 4)) +dump=$DUMP"
    # shellcheck disable=SC2086
    (cd "$r" && "$W/obj_load/vtb" +image="$img" +wav="$MS" +trixielog $dump > run.log 2>&1) || true
    local res; res=$(python3 "$here/core_check.py" "$img" "$r" --work "$r/chk" 2>&1 | tail -1)
    echo "$res  [$(grep -h 'TRIXIE MARIA.s latches' "$r/run.log" | sed 's/^TRIXIE //')]" > "$r/result.txt"
    if [ "$DUMP" -gt 0 ]; then
        python3 -c "
import glob, sys
from PIL import Image
for f in sorted(glob.glob(sys.argv[1] + '/frame_*.ppm')):
    im = Image.open(f); im.resize((im.size[0] * 2, im.size[1] * 2), Image.NEAREST).save(f[:-4] + '.png')" "$r" || true
    fi
}
n=0
for img in "$@"; do
    one "$(cd "$(dirname "$img")" && pwd)/$(basename "$img")" &
    n=$((n + 1)); [ $((n % JOBS)) = 0 ] && wait
done
wait
fail=0
for img in "$@"; do
    r="$W/runs/$(basename "$img" .a78)"
    cat "$r/result.txt"
    grep -q '^PASS' "$r/result.txt" || fail=1
done
[ $fail = 0 ] && echo "PASS: $# images" || echo "FAIL"
exit $fail
