#!/bin/bash
# Copies of the TRIXIE cart's sources (the same author's) kept in this repository, byte for byte:
#   its firmware's geometry engine -> src/fpga/core/trixie/fw/geom/ (trixie_geom.c, trixie_geom.h, trixie_wload.c,
#                                     trixie_world.h)
#   its reference rasterizer       -> tools/trixie/rast.py
#   its display list layout        -> tools/trixie/layout.py
# (src/fpga/core/trixie/trixie_u.v is the cart's rasterizer with its format chosen at run time: not a copy.)
#   tools/trixie/sync.sh CART [--check]
# CART: a checkout of the cart's repository. --check: only report which copies differ (exit 1 if any).
set -e
here=$(cd "$(dirname "$0")" && pwd); top=$(cd "$here/../.." && pwd)
cart=${1:?the path of a checkout of the cart repository}; check=${2:-}
pairs="firmware/trixie/trixie_geom.c:src/fpga/core/trixie/fw/geom/trixie_geom.c
firmware/trixie/trixie_geom.h:src/fpga/core/trixie/fw/geom/trixie_geom.h
firmware/trixie/trixie_wload.c:src/fpga/core/trixie/fw/geom/trixie_wload.c
firmware/trixie/trixie_world.h:src/fpga/core/trixie/fw/geom/trixie_world.h
tools/trixie/rast.py:tools/trixie/rast.py
tools/trixie/layout.py:tools/trixie/layout.py"
diff=0
for p in $pairs; do
    s=${p%%:*}; d=${p#*:}
    if cmp -s "$cart/$s" "$top/$d"; then echo "same     $d"; continue; fi
    diff=1
    if [ "$check" = --check ]; then echo "differs  $d"; else cp "$cart/$s" "$top/$d"; echo "updated  $d"; fi
done
[ "$check" = --check ] && exit $diff || exit 0
