# The geometry CPU (gp_cpu)

`src/fpga/core/gp/gp_cpu.sv`: an RV32IM CPU in five stages, meant to run the TRIXIE geometry (the cart's
`trixie_geom.c` and `trixie_wload.c`, unchanged C: the copies in `src/fpga/core/trixie/fw/geom`) inside the core. It is not yet part of the core's build.

| Parameter | Default | |
|---|---|---|
| `DIV_BITS` | 2 | quotient bits a clock: a full divide 18 clocks (1: 34) |
| `DIV_EARLY` | 1 | skip the quotient's leading bits that must be 0 (a perspective divide: about 10 clocks) |
| `BTB_BITS` | 8 | a 256-entry branch target buffer read with each fetch (one M10K); 0: none |
| `CODE_BITS` | 18 | the code's address width (the buffer keeps targets this wide) |

Its timing is in the file's header. Both ports behave as synchronous block RAMs and can hold the pipeline
(`i_valid`, `d_wait`), so a cache or a slower memory can stand behind either.

## Checks: `sim/gp/run.sh [N]`

Needs Verilator and Python's `unicorn`; for step 3, the RISC-V GCC (`riscv64-unknown-elf-gcc`, or `RVCC`).

1. `tb_gp` built in five configurations (`DIV_BITS`, `BTB_BITS`, `DIV_EARLY`): 1 0 0, 1 0 1, 2 0 1, 1 8 1, 2 8 1.
2. `randtest.py`: N random programs (default 200) on each build, against Unicorn (QEMU's RV32IM), without wait
   states and with the ports held at random: every instruction's result in order, and the data memory at the end.
3. With `DEMOS` (a directory of `mkin.py`'s inputs): the test program (`fw/`, with the engine in
   `src/fpga/core/trixie/fw/geom`, or `TRIXIE`'s directory) on the host (the reference digests), on `model.py` (the clock model the CPU was sized with) and on every
   build. Each build must give the host's digests and the model's instruction counts; the builds without the buffer
   the model's clocks exactly, frame by frame.

`sim/gp/fit` (and `.github/workflows/gp_fit.yml`): the CPU alone, fitted for the Pocket's FPGA with 32 KB of code
RAM and 64 KB of data RAM around it, for its size and its speed.

## Results

Clocks a frame (mean / heaviest) on six demo worlds, about 70 frames each, the geometry as of its speed-up
(December 2026); with every build, the same output as the host's on every frame:

| Demo | 1 0 0 | 1 0 1 | 2 0 1 | 1 8 1 | 2 8 1 |
|---|---|---|---|---|---|
| Showroom | 574k / 606k | 522k / 548k | 513k / 539k | 468k / 492k | 459k / 482k |
| Dusk Run | 410k / 487k | 373k / 444k | 367k / 437k | 336k / 401k | 331k / 393k |
| Clockwork | 258k | 257k | 257k | 238k | 238k |
| Bench | 132k / 148k | 122k / 136k | 120k / 134k | 110k / 123k | 108k / 120k |
| Curio | 111k / 131k | 111k / 131k | 111k / 131k | 102k / 119k | 102k / 119k |
| Crane | 18k | 18k | 18k | 16k | 16k |

At 50 MHz the heaviest Showroom frame (482k) takes 9.6 ms.

## The fit (`sim/gp/fit`, Quartus 21.1, 5CEBA4F23C8, the default parameters)

| | |
|---|---|
| Logic | 1,680 ALMs (9% of the device), 1,288 registers |
| DSP blocks | 3 (the 33 x 33 multiply) |
| RAM | the register file (two copies) and the branch target buffer; the fit's 32 KB code RAM and 64 KB data RAM 96 more M10K |
| Fmax | 70.9 MHz (slow 85C), 70.4 MHz (slow 0C): 70 MHz met in every corner |

The longest path: execute's branch compare, through the redirect, to the code RAM's address. At 70 MHz the
heaviest Showroom frame takes 6.9 ms.
