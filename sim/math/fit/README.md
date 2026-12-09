# The AstroCart math unit, sized

`astromath.v` (the AstroCart's math unit, version 2: multiply, divide, square root, accumulator, random byte and the
CORDIC trig block; GPL-3.0) alone on the Pocket's FPGA at `clk_sdram`'s 57.27 MHz, its inputs and read byte
registered. The "Math unit fit" workflow fetches the source at a pinned commit; it is not kept here.

| Run 48215082456 (Quartus 21.1, 5CEBA4F23C8, seed 3) | |
|---|---|
| Logic | 505 ALMs, 947 registers |
| RAM | none |
| DSP blocks | 6 |
| Fmax | 113.2 MHz (slow 85C), 115.9 MHz (slow 0C): +8.6 ns of slack at 57.27 MHz |

Its latency: the AstroCart's own bench (`sim/math`, 400,000 random operations against the reference model) passes
with a write's result read about 79 clocks later and fails at about 71: the trig block on a short vector is the
slowest. In the core a 6502 write and the next instruction's read are at least four bus cycles apart, 128 clocks of
`clk_sdram` (less a few for the crossings), so the unit runs on `clk_sdram`; `clk_sys` would give it 32.
