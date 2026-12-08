//------------------------------------------------------------------------------
// gp_cpu with its memories in the testbench (tb_gp.cpp, through DPI)
//
// Both ports behave as synchronous block RAMs: the address taken at a clock
// edge, the word in the clock after. The testbench may add wait states (its
// --iwait and --dwait chances) to exercise the holds; the program's results
// must not change, only its clocks.
//
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------

`default_nettype none

module gp_sim #(
	parameter int DIV_BITS = 2,
	parameter int BTB_BITS = 8,
	parameter int DIV_EARLY = 1
) (
	input  wire clk,
	input  wire rst
);

	import "DPI-C" function int unsigned gp_fetch(input int unsigned addr);
	import "DPI-C" function int unsigned gp_load(input int unsigned addr);
	import "DPI-C" function void gp_store(input int unsigned addr, input int unsigned data, input int unsigned be,
	                                      input int unsigned pc);
	import "DPI-C" function int unsigned gp_iwait();
	import "DPI-C" function int unsigned gp_dwait();
	import "DPI-C" function void gp_retire(input int unsigned pc, input int unsigned insn, input int unsigned rd,
	                                       input int unsigned val);
	import "DPI-C" function void gp_illegal(input int unsigned pc, input int unsigned insn);

	logic [31:0] i_addr, i_rdata, d_addr, d_wdata, d_rdata, r_pc, r_insn, r_wdata;
	logic  [3:0] d_be;
	logic  [4:0] r_rd;
	logic        i_valid, d_req, d_we, d_wait, r_valid, illegal;

	gp_cpu #(.DIV_BITS(DIV_BITS), .BTB_BITS(BTB_BITS), .DIV_EARLY(DIV_EARLY)) cpu (
		.clk, .rst,
		.i_addr, .i_rdata, .i_valid,
		.d_req, .d_we, .d_be, .d_addr, .d_wdata, .d_rdata, .d_wait,
		.r_valid, .r_pc, .r_insn, .r_rd, .r_wdata, .illegal
	);

	always_ff @(posedge clk) begin
		i_rdata <= gp_fetch(i_addr);
		i_valid <= rst || gp_iwait() == 0;
	end

	logic       pend;
	logic [7:0] cnt;
	always_ff @(posedge clk) begin
		if (rst) begin
			pend <= 1'b0;
			cnt  <= 8'd0;
		end else if (d_req) begin
			if (d_we) gp_store(d_addr, d_wdata, {28'd0, d_be}, cpu.e_pc);
			else      d_rdata <= gp_load(d_addr);
			pend <= 1'b1;
			cnt  <= 8'(gp_dwait());
		end else if (pend && cnt != 8'd0) cnt <= cnt - 8'd1;
		else pend <= 1'b0;
	end
	assign d_wait = pend && cnt != 8'd0;

	always_ff @(posedge clk) begin
		if (!rst && r_valid) gp_retire(r_pc, r_insn, {27'd0, r_rd}, r_wdata);
		if (!rst && illegal) gp_illegal(cpu.e_pc, cpu.e_insn);
	end

endmodule

`default_nettype wire
