//------------------------------------------------------------------------------
// The AstroCart math unit (astromath.v, version 2; MATHUNIT.md beside it) on
// the 7800's bus, for a cartridge whose A78 header has "ACM" at bytes 59-61.
//
// The unit runs on clk_sdram (57.27 MHz, 4 x clk_sys from the same PLL with
// the edges aligned): its slowest results (the trig block's, about 80
// clocks) must be there by the next instruction's read, three bus cycles
// after a write, which is about 96 clk_sdram here (on the AstroCart it runs
// at 67.5 MHz). The crossings are those of trixie_bus.sv:
//   - the 6502's writes to $0420-$043F (the bus's write cycle as cart.sv
//     takes it: phi2, !rw, in cartridge space) are held in clk_sys registers
//     and announced by a toggle, which clk_sdram turns into one we pulse;
//   - a read of $043E (RND) is announced the same way at its phi2, the end
//     of the cycle, so the generator steps after the 6502 has its byte;
//   - the address is registered on clk_sdram, and the answer (oe, dout)
//     comes back from clk_sdram registers three clk_sdram after it; the bus
//     samples two clk_sys after the address (core_constraints.sdc gives these
//     registers two clk_sdram, as it does TRIXIE's).
// on: the header asks for the unit. Otherwise nothing answers at
// $0420-$043F and the unit is held in reset, its power-on state.
//
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------

`default_nettype none

module astro_bus (
	input  wire        clk_sdram,
	input  wire        clk_sys,
	input  wire        on,               // clk_sys
	input  wire [15:0] ab,               // clk_sys: the bus
	input  wire        rw,
	input  wire        phi2,
	input  wire        cs_cart,
	input  wire        maria,            // MARIA drives the address bus (DMA)
	input  wire  [7:0] wdata,
	output logic       oe,               // clk_sdram registers, read on clk_sys
	output logic [7:0] dout
);
	initial oe = 1'b0;
	initial dout = 8'hFF;

	wire in_unit = ab[15:5] == 11'h021;  // $0420-$043F

	// ---- clk_sys: the 6502's writes and RND reads, held, and toggles
	logic [4:0] wa_h = 5'd0;
	logic [7:0] wd_h = 8'd0;
	logic       w_t = 1'b0, r_t = 1'b0;
	always_ff @(posedge clk_sys) begin
		if (on && phi2 && !rw && cs_cart && !maria && in_unit) begin
			wa_h <= ab[4:0]; wd_h <= wdata; w_t <= !w_t;
		end
		if (on && phi2 && rw && cs_cart && !maria && ab == 16'h043E)
			r_t <= !r_t;
	end

	// ---- clk_sdram: the pulses, the bus registered, the unit
	// Each toggle is taken twice on clk_sdram and the pulse is the change
	// between the two copies, so taking it a clock early (the same-edge
	// hold check, which core_constraints.sdc relaxes for w_t1 / r_t1) moves
	// the pulse a clock and loses nothing: the held address and data were
	// launched with the toggle, a clk_sdram before the unit takes them.
	logic        w_t1 = 1'b0, w_t2 = 1'b0, r_t1 = 1'b0, r_t2 = 1'b0;
	logic        on_q = 1'b0, rw_q = 1'b1, dma_q = 1'b0;
	logic [15:0] ab_q = 16'd0;
	always_ff @(posedge clk_sdram) begin
		w_t1 <= w_t; w_t2 <= w_t1;
		r_t1 <= r_t; r_t2 <= r_t1;
		on_q <= on;
		ab_q <= ab; rw_q <= rw; dma_q <= maria;
	end
	wire       we = w_t1 != w_t2;
	wire       rd = r_t1 != r_t2;
	wire [7:0] rdata;
	astromath u_math (
		.clk       (clk_sdram),
		.rst_n     (on_q),
		.we        (we),
		.waddr     (wa_h),
		.wdata     (wd_h),
		.rd_evt    (rd),
		.raddr_evt (4'hE),
		.raddr     (ab_q[4:0]),
		.rdata     (rdata)
	);

	always_ff @(posedge clk_sdram) begin
		oe   <= on_q && rw_q && !dma_q && ab_q[15:5] == 11'h021;
		dout <= rdata;
	end
endmodule

`default_nettype wire
