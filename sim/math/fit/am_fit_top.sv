//------------------------------------------------------------------------------
// The AstroCart math unit (astromath.v, fetched by .github/workflows/
// math_fit.yml at a pinned commit; not kept in this repository) alone, for a
// size and timing fit on the Pocket's FPGA at clk_sdram's rate: its inputs
// and its read byte registered at pins, so the fit times the unit itself.
//
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------

`default_nettype none

module am_fit_top (
	input  wire       clk,
	input  wire       rst_n,
	input  wire       we,
	input  wire [4:0] waddr,
	input  wire [7:0] wdata,
	input  wire       rd_evt,
	input  wire [3:0] raddr_evt,
	input  wire [4:0] raddr,
	output logic [7:0] rdata
);
	logic       we_q, rd_evt_q, rst_q;
	logic [4:0] waddr_q, raddr_q;
	logic [7:0] wdata_q;
	logic [3:0] raddr_evt_q;
	wire  [7:0] rd;
	always_ff @(posedge clk) begin
		rst_q <= rst_n;
		we_q <= we; waddr_q <= waddr; wdata_q <= wdata;
		rd_evt_q <= rd_evt; raddr_evt_q <= raddr_evt; raddr_q <= raddr;
		rdata <= rd;
	end
	astromath u_math (
		.clk, .rst_n(rst_q), .we(we_q), .waddr(waddr_q), .wdata(wdata_q),
		.rd_evt(rd_evt_q), .raddr_evt(raddr_evt_q), .raddr(raddr_q), .rdata(rd)
	);
endmodule

`default_nettype wire
