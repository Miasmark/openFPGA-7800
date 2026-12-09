//------------------------------------------------------------------------------
// TRIXIE's block RAMs: true dual-port, one clock, 32-bit words with byte
// enables, optionally preloaded (INIT_MIF for Quartus, INIT_HEX in
// simulation: the same contents, src/fpga/core/trixie/fw/build.sh).
//
// Quartus gets an altsyncram instance: it built RAMs with byte lanes as logic
// when they were inferred (sim/gp/fit). A read of a word the other port
// writes in the same clock is undefined; the users never do it.
//
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------

`default_nettype none

module tx_ram #(
	parameter int    AW = 13,
	parameter int    WORDS = 1 << AW,
	parameter string INIT_MIF = "",
	parameter string INIT_HEX = ""
) (
	input  wire          clk,
	input  wire [AW-1:0] addr_a,
	input  wire          we_a,
	input  wire    [3:0] be_a,
	input  wire   [31:0] wd_a,
	output wire   [31:0] q_a,
	input  wire [AW-1:0] addr_b,
	input  wire          we_b,
	input  wire    [3:0] be_b,
	input  wire   [31:0] wd_b,
	output wire   [31:0] q_b
);

`ifdef ALTERA_RESERVED_QIS
	altsyncram #(
		.intended_device_family        ("Cyclone V"),
		.lpm_type                      ("altsyncram"),
		.operation_mode                ("BIDIR_DUAL_PORT"),
		.numwords_a                    (WORDS),
		.numwords_b                    (WORDS),
		.widthad_a                     (AW),
		.widthad_b                     (AW),
		.width_a                       (32),
		.width_b                       (32),
		.width_byteena_a               (4),
		.width_byteena_b               (4),
		.byte_size                     (8),
		.address_reg_b                 ("CLOCK0"),
		.indata_reg_b                  ("CLOCK0"),
		.wrcontrol_wraddress_reg_b     ("CLOCK0"),
		.byteena_reg_b                 ("CLOCK0"),
		.outdata_reg_a                 ("UNREGISTERED"),
		.outdata_reg_b                 ("UNREGISTERED"),
		.outdata_aclr_a                ("NONE"),
		.outdata_aclr_b                ("NONE"),
		.init_file                     (INIT_MIF == "" ? "UNUSED" : INIT_MIF),
		.power_up_uninitialized        ("FALSE"),
		.ram_block_type                ("M10K"),
		.read_during_write_mode_mixed_ports ("DONT_CARE"),
		.read_during_write_mode_port_a ("NEW_DATA_NO_NBE_READ"),
		.read_during_write_mode_port_b ("NEW_DATA_NO_NBE_READ")
	) u_ram (
		.clock0 (clk),
		.address_a (addr_a), .wren_a (we_a), .byteena_a (be_a), .data_a (wd_a), .q_a (q_a),
		.address_b (addr_b), .wren_b (we_b), .byteena_b (be_b), .data_b (wd_b), .q_b (q_b),
		.aclr0 (1'b0), .aclr1 (1'b0), .addressstall_a (1'b0), .addressstall_b (1'b0),
		.clock1 (1'b1), .clocken0 (1'b1), .clocken1 (1'b1), .clocken2 (1'b1), .clocken3 (1'b1),
		.eccstatus (), .rden_a (1'b1), .rden_b (1'b1));
`else
	logic [31:0] mem [0:WORDS-1];
	logic [31:0] qa = '0, qb = '0;
	initial begin
		for (int i = 0; i < WORDS; i++) mem[i] = '0;
		if (INIT_HEX != "") $readmemh(INIT_HEX, mem);
	end
	always @(posedge clk) begin
		logic [31:0] w;
		w = mem[addr_a];
		if (we_a) begin
			for (int b = 0; b < 4; b++) if (be_a[b]) w[b*8 +: 8] = wd_a[b*8 +: 8];
			mem[addr_a] <= w;
		end
		qa <= w;
	end
	always @(posedge clk) begin
		logic [31:0] w;
		w = mem[addr_b];
		if (we_b) begin
			for (int b = 0; b < 4; b++) if (be_b[b]) w[b*8 +: 8] = wd_b[b*8 +: 8];
			mem[addr_b] <= w;
		end
		qb <= w;
	end
	assign q_a = qa;
	assign q_b = qb;
`endif

endmodule

`default_nettype wire
