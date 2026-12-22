//------------------------------------------------------------------------------
// TRIXIE on the 7800's bus: trixie_pocket (one clock, clk_sdram) and the
// crossings from the system's bus and the image download (clk_sys).
//
// clk_sdram is 4 x clk_sys from the same PLL with the edges aligned, so the
// crossings are synchronous:
//   - the download's bytes (dl_we, one clk_sys pulse each, at least a
//     clk_sys apart) and the 6502's writes to $0500-$057F (the bus's write
//     cycle as cart.sv takes it: phi2, !rw, in cartridge space) are held in
//     clk_sys registers and announced by a toggle, which clk_sdram turns into
//     one pulse;
//   - the address bus and MARIA's DMA flag are registered on clk_sdram, and
//     the block's answer comes back from clk_sdram registers (oe, dout): a
//     MARIA read of the window (the front picture) or the 6502's read of
//     $0540 (the status). They are ready three clk_sdram after the address,
//     and the bus samples two clk_sys after it (core_constraints.sdc gives
//     these registers the SDRAM byte's two clk_sdram).
// on: a TRIXIE game is loaded (the header's "TRX" and a known mode letter);
// otherwise the block answers nothing and its processor stays in reset.
//
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------

`default_nettype none

module trixie_bus #(
	parameter string ROM_MIF = "core/trixie/trixie_fw.mif",
`ifdef TRIXIE_FW_HEX
	parameter string ROM_HEX = `TRIXIE_FW_HEX
`else
	parameter string ROM_HEX = "trixie_fw.hex"
`endif
) (
	input  wire        clk_sdram,
	input  wire        clk_sys,
	input  wire        rst_sys,          // a new image, the PLL: clk_sys

	input  wire        on,
	input  wire  [1:0] mode,
	input  wire        seg,
	input  wire        embed,
	input  wire        need,
	input  wire [31:0] embed_off,
	input  wire [31:0] rom_size,
	input  wire        img_done,

	input  wire        dl_we,            // clk_sys: a byte of the ROM data
	input  wire [24:0] dl_off,
	input  wire  [7:0] dl_data,

	input  wire [15:0] ab,               // clk_sys: the bus
	input  wire        rw,
	input  wire        phi2,
	input  wire        cs_cart,
	input  wire        maria,            // MARIA drives the address bus (DMA)
	input  wire  [7:0] wdata,
	output logic       oe,               // clk_sdram registers, read on clk_sys
	output logic [7:0] dout,

	output logic [31:0] gp_status        // clk_sdram
);

	// ---- clk_sys: the download's bytes and the 6502's writes, held, and toggles
	logic [24:0] dl_off_h;
	logic  [7:0] dl_data_h, wr_d_h;
	logic  [6:0] wr_a_h;
	logic        dl_t = 1'b0, wr_t = 1'b0;
	always_ff @(posedge clk_sys) begin
		if (dl_we && on) begin
			dl_off_h <= dl_off; dl_data_h <= dl_data; dl_t <= !dl_t;
		end
		if (on && phi2 && !rw && cs_cart && ab[15:7] == 9'h00A) begin
			wr_a_h <= ab[6:0]; wr_d_h <= wdata; wr_t <= !wr_t;
		end
	end

	// ---- clk_sdram: the pulses, the bus registered, the reset ----------------
	logic dl_tq = 1'b0, wr_tq = 1'b0, rst_q = 1'b1, done_q = 1'b0, on_q = 1'b0;
	logic [15:0] ab_q;
	logic        dma_q = 1'b0, rw_q = 1'b1;
	// embed_off and rom_size come from clk_sys registers that are set long
	// before they are used (the header's bytes 96-99, the download's length),
	// and are registered here once: straight into the world RAM's address
	// port the crossing left the fitter no room to meet hold (Fast 0C, -0.15
	// ns, 7800only_trixie). rom_size_q is current when done_q is.
	logic [31:0] embed_off_q = 32'd0, rom_size_q = 32'd0;
	always_ff @(posedge clk_sdram) begin
		dl_tq <= dl_t; wr_tq <= wr_t;
		rst_q <= rst_sys || !on;
		done_q <= img_done;
		embed_off_q <= embed_off;
		rom_size_q <= rom_size;
		on_q <= on;
		ab_q <= ab; dma_q <= maria && rw; rw_q <= rw;
	end
	wire dl_p = dl_t != dl_tq, wr_p = wr_t != wr_tq;

	wire       m_hit;
	wire [7:0] m_q, status_q;
	trixie_pocket #(.ROM_MIF(ROM_MIF), .ROM_HEX(ROM_HEX)) u_tx (
		.clk(clk_sdram), .rst(rst_q),
		.mode, .seg, .embed, .need, .embed_off(embed_off_q), .rom_size(rom_size_q), .img_done(done_q),
		.dl_we(dl_p), .dl_off({7'd0, dl_off_h}), .dl_data(dl_data_h),
		.bus_wr(wr_p), .bus_a(wr_a_h), .bus_d(wr_d_h), .status_q,
		.m_rd(dma_q), .m_addr(ab_q), .m_hit, .m_q,
		.gp_status, .illegal()
	);

	// the answer: MARIA's read of the window (m_q is the byte at the address of the clock before, which the bus
	// holds), or the 6502's of $0540
	logic dma_q2 = 1'b0;
	always_ff @(posedge clk_sdram) begin
		dma_q2 <= dma_q;
		oe   <= on_q && rw_q && (dma_q ? m_hit : (ab_q == 16'h0540));
		dout <= dma_q2 ? m_q : status_q;
	end

endmodule

`default_nettype wire
