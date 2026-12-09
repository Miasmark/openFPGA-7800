# TRIXIE in the core

TRIXIE is the 3D accelerator of the author's 7800 flash cart: the 6502 describes a scene in 64 bytes, a processor
works out the triangles (transform, cull, light, clip, project, sort), and an FPGA rasterizer draws them into a
picture that MARIA reads as cartridge memory. In this core the geometry runs on `gp_cpu` (`../gp/gp_cpu.sv`) and the
rasterizer beside it, in the 7800-only build. Work in progress: nothing here is in a build yet.

| Here | What | Where from |
|---|---|---|
| `trixie_u.v` | the rasterizer, 160A, 320B and 160B in one (`fmt`) | the cart's, its format made a run-time input |
| `fw/geom/` | the geometry engine and world loader (C), and the built-in world | the cart's firmware, byte for byte |
| `../../../../tools/trixie/rast.py` | the reference rasterizer (Python) | the cart's, byte for byte |

The copies are kept equal to the cart's with `tools/trixie/sync.sh CART` (`--check` reports which differ). Edit them
in the cart's repository, then sync: the engine there has its own test suite against its Python reference.
