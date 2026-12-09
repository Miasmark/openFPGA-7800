# TRIXIE in the core

TRIXIE is the 3D accelerator of the author's 7800 flash cart: the 6502 describes a scene in 64 bytes, a processor
works out the triangles (transform, cull, light, clip, project, sort), and an FPGA rasterizer draws them into a
picture that MARIA reads as cartridge memory. In this core the geometry runs on `gp_cpu` (`../gp/gp_cpu.sv`) and the
rasterizer beside it, in the 7800-only build. Work in progress: nothing here is in a build yet.

| Here | What | Where from |
|---|---|---|
| `trixie_u.v` | the rasterizer, 160A, 320B and 160B in one (`fmt`) | the cart's, its format made a run-time input |
| `fw/geom/` | the geometry engine and world loader (C), and the built-in world | the cart's firmware, byte for byte |
| `../../../../tools/trixie/rast.py`, `layout.py` | the reference rasterizer, and where MARIA reads each picture byte (Python) | the cart's, byte for byte |

| `trixie_pocket.sv` | the block: the geometry processor and its memories, the download's capture of the embedded world, the 6502's registers, the triangle queue, the rasterizer's frames, MARIA's window | ported from the cart's FPGA (its `cart_top` TRIXIE part) |
| `tx_ram.sv` | the block RAMs (`altsyncram` for Quartus, a model with `$readmemh` in simulation) | |
| `fw/pocket.c`, `fw/tx_mmio.h` | the processor's program: the world (embedded, or the built-in one when the game allows it, checked as the cart checks it), then each scene's triangles into the queue | |
| `trixie_fw.mif`, `trixie_fw.hex` | that program, built (`fw/build.sh`; `--check` confirms they are the source's) | |

The processor's memory: 32 KB of ROM, 128 KB of RAM (64 KB the world's arena, 62 KB the embedded world as downloaded
and then the engine's work and its triangles, 2 KB the stack). An embedded world is kept up to 63,488 bytes and
converted into at most 64 KB (every demo world fits; the largest, Showroom, is 50,924 bytes). The cart takes worlds up
to 98,304 bytes.

`sim/trixie/run.py` checks the block alone (Verilator) against the geometry on the host (`hostref.c`, the same
engine and world checks) and `tools/trixie/rast.py`: the built-in world's scenes in 160A, 320B, 160B and the segmented
canvas, every address of MARIA's window against `tools/trixie/layout.py` (the canvas under four masks), the refusals,
and with `--demos DIR` the demo worlds and their recorded scenes, every picture byte for byte.

The copies are kept equal to the cart's with `tools/trixie/sync.sh CART` (`--check` reports which differ). Edit them
in the cart's repository, then sync: the engine there has its own test suite against its Python reference.
