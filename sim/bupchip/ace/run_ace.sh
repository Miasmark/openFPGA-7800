#!/bin/bash
# The BupChip's capture of ACE cartridges with a BupChip (tb_ace.sv;
# bup_capture.sv, "ACE mode"): game-free images from gen.py, plus any
# local images given as arguments, through bup_capture, bup_asset_wr,
# psram.sv and psram_model.sv; check.py compares each block with
# ace_model.py. With PCM=SECS and the firmware at
# src/fpga/mister/rtl/bupchip.hex, each song is also rendered from the
# dump and from the model's block (../model/armemu.py), which must match.
#   ./run_ace.sh [IMAGE.a78 ...]
# Environment: WORK (default sim/work/bupchip/ace), VERILATOR, PCM.
# SPDX-License-Identifier: MIT
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
WORK="${WORK:-$ROOT/sim/work/bupchip/ace}"
VERILATOR="${VERILATOR:-$( [ -x /opt/verilator-5.040/bin/verilator ] && echo /opt/verilator-5.040/bin/verilator || echo verilator)}"
mkdir -p "$WORK/files" "$WORK/dump"
SRCS=("$ROOT/src/fpga/core/bupchip/bup_capture.sv" "$ROOT/src/fpga/core/bupchip/bup_asset_wr.sv"
	"$ROOT/src/fpga/pocket_utils/psram.sv" "$ROOT/sim/bupchip/s4/psram_model.sv" "$HERE/tb_ace.sv")
OBJ="$WORK/obj"
if ! [ -x "$OBJ/vtb" ] || [ -n "$(find "${SRCS[@]}" -newer "$OBJ/vtb" 2>/dev/null)" ]; then
	rm -rf "$OBJ"
	"$VERILATOR" --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
		--top-module tb_ace -Mdir "$OBJ" -o vtb "${SRCS[@]}" > "$WORK/build.log" 2>&1 \
		|| { grep -E "^%Error" "$WORK/build.log" | head -20 >&2; exit 1; }
fi
python3 "$HERE/gen.py" "$WORK/files" "$@"
"$OBJ/vtb" +list="$WORK/files/list" +out="$WORK/dump" 2>&1 | grep -v "^\[0\] -Info: psram.sv" | grep -v "^- " > "$WORK/run.log"
grep -E "^(result|%)" "$WORK/run.log" || true
grep -q "^result: files=[0-9]* seq=0 lost=0 overrun=0 close=0$" "$WORK/run.log" || { echo "FAIL: $(grep ^result "$WORK/run.log")"; exit 1; }
python3 "$HERE/check.py" "$WORK/files/list" "$WORK/dump" "$WORK/run.log" ${PCM:+--pcm "$PCM"}
