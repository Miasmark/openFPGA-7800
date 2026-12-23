#!/bin/bash
# tb_bridge.sv: the name check through core_bridge_cmd.v with a host model.
# Built twice: -DOLD_BRIDGE (no give-up on an unanswered Ready to run, no
# wait for it), and as now. Runs each with the host answering the first
# 0x0140 only (a retune's second goes unanswered) and with the host never
# answering it (a load from the core's menu). Exit 0 when the old bridge
# fails the way the Pocket did (four questions, no name) and the new one
# passes every load.
# Environment: VERILATOR, WORK (default sim/work/cart_name). SPDX-License-Identifier: MIT
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WORK="${WORK:-$ROOT/sim/work/cart_name}"
VERILATOR="${VERILATOR:-$( [ -x /opt/verilator-5.040/bin/verilator ] && echo /opt/verilator-5.040/bin/verilator || echo verilator)}"
mkdir -p "$WORK"
build() {	# $1: obj dir, $2...: extra flags
	local obj="$1"; shift
	"$VERILATOR" --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD --top-module tb_bridge "$@" \
		-Mdir "$WORK/$obj" -o vtb "$ROOT/src/fpga/core/core_bridge_cmd.v" "$ROOT/src/fpga/apf/common.v" "$ROOT/src/fpga/core/cart_name.sv" \
		"$HERE/tb_bridge.sv" > "$WORK/build_$obj.log" 2>&1 || { grep -E "^%Error" "$WORK/build_$obj.log" | head; exit 1; }
}
build obj_bridge_old -DOLD_BRIDGE
build obj_bridge
run() {	# $1: obj dir, $2: log name, $3...: plusargs
	local obj="$1" log="$2"; shift 2
	echo "-- $obj $*:"
	"$WORK/$obj/vtb" "$@" | grep -v "^- " | tee "$WORK/$log.log"
}
run obj_bridge_old old_retune
run obj_bridge_old old_menu +sticky +noack
run obj_bridge new_retune
run obj_bridge new_sticky +sticky
run obj_bridge new_menu +sticky +noack
# before: the load after a retune, and every load with 0x0140 unanswered,
# ask four times and get no name (as the Pocket showed); now: every load
# gets its name
grep -q "^ok  load after a retune: s78 0; asked 4," "$WORK/old_retune.log"
grep -q "^ok  load at start-up: s78 0; asked 4," "$WORK/old_menu.log"
for l in new_retune new_sticky new_menu; do grep -q " bad=0$" "$WORK/$l.log"; done
grep -q "^ok  load at start-up: s78 1; asked 1, .* given up 1" "$WORK/new_menu.log"
echo "run_bridge: pass"
