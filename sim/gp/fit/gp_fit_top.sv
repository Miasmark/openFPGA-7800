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

	// the code RAM: port A fetches, port B is the data port's; the data RAM. Block RAMs instantiated (altsyncram),
	// not inferred: Quartus built these as logic when inferred
	logic [31:0] code_b, data_q;
	altsyncram #(
		.operation_mode("BIDIR_DUAL_PORT"), .intended_device_family("Cyclone V"), .lpm_type("altsyncram"),
		.ram_block_type("M10K"), .power_up_uninitialized("FALSE"),
		.width_a(32), .widthad_a(13), .numwords_a(8192), .outdata_reg_a("UNREGISTERED"),
		.width_b(32), .widthad_b(13), .numwords_b(8192), .outdata_reg_b("UNREGISTERED"),
		.width_byteena_a(1), .width_byteena_b(4), .byte_size(8),
		.address_reg_b("CLOCK0"), .indata_reg_b("CLOCK0"), .wrcontrol_wraddress_reg_b("CLOCK0"),
		.byteena_reg_b("CLOCK0"), .read_during_write_mode_mixed_ports("DONT_CARE")
	) code (
		.clock0(clk),
		.address_a(i_addr[14:2]), .data_a(32'd0), .wren_a(1'b0), .q_a(i_rdata),
		.address_b(d_addr[14:2]), .data_b(d_wdata), .wren_b(d_req && in_code && d_we), .byteena_b(d_be), .q_b(code_b),
		.aclr0(1'b0), .aclr1(1'b0), .addressstall_a(1'b0), .addressstall_b(1'b0), .byteena_a(1'b1),
		.clock1(1'b1), .clocken0(1'b1), .clocken1(1'b1), .clocken2(1'b1), .clocken3(1'b1), .eccstatus(),
		.rden_a(1'b1), .rden_b(1'b1)
	);
	altsyncram #(
		.operation_mode("SINGLE_PORT"), .intended_device_family("Cyclone V"), .lpm_type("altsyncram"),
		.ram_block_type("M10K"), .power_up_uninitialized("FALSE"),
		.width_a(32), .widthad_a(14), .numwords_a(16384), .outdata_reg_a("UNREGISTERED"),
		.width_byteena_a(4), .byte_size(8), .read_during_write_mode_port_a("DONT_CARE")
	) data (
		.clock0(clk),
		.address_a(d_addr[15:2]), .data_a(d_wdata), .wren_a(d_req && in_data && d_we), .byteena_a(d_be), .q_a(data_q),
		.aclr0(1'b0), .aclr1(1'b0), .address_b(1'b1), .addressstall_a(1'b0), .addressstall_b(1'b0), .byteena_b(1'b1),
		.clock1(1'b1), .clocken0(1'b1), .clocken1(1'b1), .clocken2(1'b1), .clocken3(1'b1), .data_b(1'b1),
		.eccstatus(), .q_b(), .rden_a(1'b1), .rden_b(1'b1), .wren_b(1'b0)
	);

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
