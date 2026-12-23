#!/bin/bash
# Builds and runs tb_cart_name.sv against src/fpga/core/cart_name.sv.
#   sim/cart_name/run.sh        Environment: VERILATOR, WORK (default sim/work/cart_name)
# Exit 0 when every check passes. SPDX-License-Identifier: MIT
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WORK="${WORK:-$ROOT/sim/work/cart_name}"
VERILATOR="${VERILATOR:-$( [ -x /opt/verilator-5.040/bin/verilator ] && echo /opt/verilator-5.040/bin/verilator || echo verilator)}"
mkdir -p "$WORK"
# lint the module alone (register initialisers are this repository's power-up values)
"$VERILATOR" --lint-only -Wall -Wno-PROCASSINIT --top-module cart_name "$ROOT/src/fpga/core/cart_name.sv" > "$WORK/lint.log" 2>&1 \
	|| { cat "$WORK/lint.log"; echo "lint failed"; exit 1; }
"$VERILATOR" --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD --top-module tb_cart_name \
	-Mdir "$WORK/obj" -o vtb "$ROOT/src/fpga/core/cart_name.sv" "$HERE/tb_cart_name.sv" > "$WORK/build.log" 2>&1 \
	|| { grep -E "^%Error" "$WORK/build.log" | head; exit 1; }
"$WORK/obj/vtb" | tee "$WORK/run.log" | grep -v "^- "
grep -q "^result: [0-9]* checks, 0 bad$" "$WORK/run.log"
