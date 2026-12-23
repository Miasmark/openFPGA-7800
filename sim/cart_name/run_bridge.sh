#!/bin/bash
# tb_bridge.sv: the name check through core_bridge_cmd.v with a host model,
# before and after core_top.v's sticky status_setup_done. Exit 0 when the
# old wiring fails the load after a retune (four questions, no name) and the
# new one passes both loads.
# Environment: VERILATOR, WORK (default sim/work/cart_name). SPDX-License-Identifier: MIT
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WORK="${WORK:-$ROOT/sim/work/cart_name}"
VERILATOR="${VERILATOR:-$( [ -x /opt/verilator-5.040/bin/verilator ] && echo /opt/verilator-5.040/bin/verilator || echo verilator)}"
mkdir -p "$WORK"
"$VERILATOR" --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD --top-module tb_bridge \
	-Mdir "$WORK/obj_bridge" -o vtb "$ROOT/src/fpga/core/core_bridge_cmd.v" "$ROOT/src/fpga/apf/common.v" "$ROOT/src/fpga/core/cart_name.sv" \
	"$HERE/tb_bridge.sv" > "$WORK/build_bridge.log" 2>&1 || { grep -E "^%Error" "$WORK/build_bridge.log" | head; exit 1; }
echo "-- before (status_setup_done follows the lock):"
"$WORK/obj_bridge/vtb" | grep -v "^- " | tee "$WORK/bridge_old.log"
echo "-- now (status_setup_done from the first lock on):"
"$WORK/obj_bridge/vtb" +sticky | grep -v "^- " | tee "$WORK/bridge_new.log"
# before: the load after the retune asks four times and gets no name (as the
# Pocket showed); now: both loads get theirs
grep -q "^ok  load after a retune: s78 0; asked 4," "$WORK/bridge_old.log" && grep -q "^result: sticky=1 bad=0$" "$WORK/bridge_new.log"
