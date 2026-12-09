# TRIXIE in the core

TRIXIE is the 3D accelerator of the author's 7800 flash cart: the 6502 describes a scene in 64 bytes, a processor
works out the triangles (transform, cull, light, clip, project, sort), and an FPGA rasterizer draws them into a
picture that MARIA reads as cartridge memory. In this core the geometry runs on `gp_cpu` (`../gp/gp_cpu.sv`) and the
rasterizer beside it, in the 7800-only build with TRIXIE (`tools/variant_7800only.py --trixie`, which adds
`POCKET_TRIXIE` and `core/trixie.qip`; the build workflow's `7800only_trixie` variant). Not in the release build:
it has no room (90% of the ALMs).

## In the core

- **The game.** An `.a78` whose header has `"TRX"` at bytes 59-61 and one of the cart's mode letters at byte 62:
  `0` or `B` 160B, `G` the segmented canvas, `A` 160A, `W` 320B; lower case when the game needs its own world. Its
  world is the one embedded in the image (`"TRXE"` at bytes 92-95, its offset in the ROM data at 96-99, big-endian:
  the cart's `trxembed.py` writes them), or, for an upper-case letter without one, the built-in world. A world beside
  the image (`<game>.trx`, as the cart also takes) is not read: the Pocket gives the core one file.
- **Where the world is.** Anywhere in the image's ROM data: inside the cartridge (in a bank the game never switches
  in, if it likes), or **appended past the ROM size the header declares**, as the BupChip's music is: then it is no
  part of the cartridge and its mapper is as without it (the header must declare the ROM's size; 0 would make the
  whole file cartridge). `tools/trixie/trxappend.py GAME.a78 WORLD.trx OUT.a78` appends one and writes the locator.
  The core keeps the bytes of the world as they download, whatever the mapper, and checks the world against the
  bytes downloaded, not the cartridge's extent.
- **Any mapper.** Linear (52K too), SuperGame, BankSet: MARIA's reads of TRIXIE's window are TRIXIE's whatever the
  6502 sees there (a bank, RAM). (The cart's loader takes linear and BankSet images only.)
- **The bus** (`trixie_bus.sv`): the 6502's writes to `$0500-$057F` and the image's bytes cross from `clk_sys` by
  toggles; MARIA's reads of the window and the 6502's of `$0540` are answered through `top.sv`'s `tx_oe` / `tx_do`,
  ahead of the FujiNet mailbox, from `clk_sdram` registers ready three `clk_sdram` after the address (the bus takes
  them at the second `clk_sys` edge after it: `core_constraints.sdc` gives them the SDRAM byte's multicycle).
- **The clock.** Everything runs on `clk_sdram`, 57.27 MHz (4 x `clk_sys`; the cart's FPGA runs at 57.38). The
  heaviest demo frame, Showroom's, takes 480k clocks from the scene to the picture: 8.4 ms.
- **The console's RESET** does not reset TRIXIE (as on the cart): a new image or the PLL does.
- **The fit** (the build workflow's `7800only_trixie`, run 48212160632, seed 3, tree e1903f4), against the 7800-only
  build without TRIXIE (`tools/variant_7800only.py`'s figures):

  | | 7800-only | with TRIXIE |
  |---|---|---|
  | ALMs | 12,576 (68%) | 15,587 (84%) |
  | RAM blocks | 100 | 298 of 308 (97%) |
  | DSP blocks | 43 | 47 |
  | `clk_sdram` worst setup (slow 85C) | +3.114 ns | +1.794 ns |

  Timing is met in every corner. The RAM is the tight resource: 10 blocks are left. The processor's RAM (128
  blocks) and ROM (32) are most of TRIXIE's 198; the arena or the scratch could be made smaller if another block
  (the AstroCart math unit) needs room.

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

Showroom, whose 50,924-byte world does not fit its 32K image, runs appended (`trxappend.py`) and as a 128K SuperGame
image with its world in a bank the game never switches in; Hello B as a 52K linear image with its world at $3000: every
picture equal to the host's.

`sim/trixie/core_run.sh IMAGE.a78 ...` runs games through the whole core (`tb_load`, `+trixielog`) and checks every
picture the core swapped in against the host (`sim/trixie/core_check.py`); `DUMP=N` keeps N video frames as PNG.

`sim/trixie/run.py` checks the block alone (Verilator) against the geometry on the host (`hostref.c`, the same
engine and world checks) and `tools/trixie/rast.py`: the built-in world's scenes in 160A, 320B, 160B and the segmented
canvas, every address of MARIA's window against `tools/trixie/layout.py` (the canvas under four masks), the refusals,
and with `--demos DIR` the demo worlds and their recorded scenes, every picture byte for byte.

The copies are kept equal to the cart's with `tools/trixie/sync.sh CART` (`--check` reports which differ). Edit them
in the cart's repository, then sync: the engine there has its own test suite against its Python reference.
