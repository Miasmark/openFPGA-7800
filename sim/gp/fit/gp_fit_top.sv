//------------------------------------------------------------------------------
// gp_cpu alone, for a timing fit (gp_fit.qpf): its memories as they will be
//
// 32 KB of code RAM (block RAM: the fetch port, and the data port's read and
// write for constants), 64 KB of data RAM at 0x40000000, a register at
// 0xE0000000 whose low byte is on pins, and nothing else. Every result can
// reach the pins, so nothing is optimised away.
//
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------

`default_nettype none

module gp_fit_top (
	input  wire       clk,
	input  wire       rst_n,
	output logic [7:0] mark,
	output logic       illegal
);

	logic        rst = 1'b1;
	always_ff @(posedge clk) rst <= !rst_n;

	logic [31:0] i_addr, i_rdata, d_addr, d_wdata, d_rdata, r_pc, r_insn, r_wdata;
	logic  [3:0] d_be;
	logic  [4:0] r_rd;
	logic        d_req, d_we, r_valid, ill;

	gp_cpu cpu (
		.clk, .rst,
		.i_addr, .i_rdata, .i_valid(1'b1),
		.d_req, .d_we, .d_be, .d_addr, .d_wdata, .d_rdata, .d_wait(1'b0),
		.r_valid, .r_pc, .r_insn, .r_rd, .r_wdata, .illegal(ill)
	);

	wire in_code = d_addr[31:15] == 17'd0;
	wire in_data = d_addr[31:16] == 16'h4000;
	wire in_mark = d_addr[31:28] == 4'hE;

	// the code RAM: port A fetches, port B is the data port's
	logic [31:0] code [0:8191];
	logic [31:0] code_b;
	always_ff @(posedge clk) i_rdata <= code[i_addr[14:2]];
	always_ff @(posedge clk) begin
		if (d_req && in_code && d_we) begin
			if (d_be[0]) code[d_addr[14:2]][7:0]   <= d_wdata[7:0];
			if (d_be[1]) code[d_addr[14:2]][15:8]  <= d_wdata[15:8];
			if (d_be[2]) code[d_addr[14:2]][23:16] <= d_wdata[23:16];
			if (d_be[3]) code[d_addr[14:2]][31:24] <= d_wdata[31:24];
		end
		code_b <= code[d_addr[14:2]];
	end

	logic [31:0] data [0:16383];
	logic [31:0] data_q;
	always_ff @(posedge clk) begin
		if (d_req && in_data && d_we) begin
			if (d_be[0]) data[d_addr[15:2]][7:0]   <= d_wdata[7:0];
			if (d_be[1]) data[d_addr[15:2]][15:8]  <= d_wdata[15:8];
			if (d_be[2]) data[d_addr[15:2]][23:16] <= d_wdata[23:16];
			if (d_be[3]) data[d_addr[15:2]][31:24] <= d_wdata[31:24];
		end
		data_q <= data[d_addr[15:2]];
	end

	logic [31:0] mark_r;
	logic        sel_code;
	always_ff @(posedge clk) begin
		if (d_req) sel_code <= in_code;
		if (rst) mark_r <= 32'd0;
		else if (d_req && in_mark && d_we) mark_r <= d_wdata;
		mark    <= mark_r[7:0] ^ mark_r[15:8] ^ mark_r[23:16] ^ mark_r[31:24];
		illegal <= ill;
	end
	assign d_rdata = sel_code ? code_b : data_q;

endmodule

`default_nettype wire
