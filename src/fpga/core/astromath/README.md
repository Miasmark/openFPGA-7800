# The AstroCart math unit

`astromath.v` and `MATHUNIT.md` are the AstroCart's math unit (version 2:
multiply, divide, square root, accumulator, random bytes, and the trig block)
and its definition, copied unchanged from Jason Frowe's Atari_AstroCart_v4
(`rtl/math/astromath.v`, `docs/MATHUNIT.md`, commit `a0eae5f`), under that
repository's GPL-3.0 license (`../../../../LICENSES/GPL-3.0.txt`;
`THIRD_PARTY_NOTICES.md`).

`astro_bus.sv` (this project's, MIT) puts it on the 7800's bus for a cartridge
whose A78 header has "ACM" at bytes 59-61: it is the unit at `$0420-$043F`,
on `clk_sdram`, answering through the bus's mailbox path
(`../atari7800_pocket.sv`). With it on, `cart.sv` keeps its Covox (and the ACE
board's SN76489) off `$0430-$043F`, so the unit's writes don't reach the DAC
(`POCKET_ASTROMATH`; `../../mister/POCKET_CHANGES.md`).
