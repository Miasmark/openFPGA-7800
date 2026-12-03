// SPDX-License-Identifier: MIT
//
// The 7800-only build's 2600 cartridge (POCKET_NO_2600; top.sv picks it in
// place of cart2600.sv, with the same ports).
//
// The 7800 core still runs a 2600 cartridge's image in 2600 mode, as the
// console would, but no 2600 bank switching, cartridge RAM, ARM or tape
// scheme is built: this answers every cartridge read with a 2 KiB program of
// its own, a screen that says "2600 CART / USE THE 2600 CORE"
// (tools/make_notice2600.py writes notice2600.mif and .hex). It drives the
// bus as cart2600.sv does for its unsupported-cartridge screen (ooo.mif):
// every line, on every read the core routes to the cartridge.
//
// Every other output is idle: no ROM reads, no cartridge RAM, no load wait,
// no ARM, DDR, FA2 or tape activity. Quartus then removes what fed them.

module cart2600_stub
(
`ifdef EXTERNAL_FIRMWARE
	input           fw_load,
	input           fw_wr,
	input   [10:0]  fw_addr,
	input   [7:0]   fw_data,
`endif
	output logic [7:0]  d_out,
	input    [7:0]  d_in,
	input    [12:0] a_in,
	input           rw,

	input           clk,
	input           reset,
	input           ce,
	input           phi1,
	input           phi2,
	input           arm_driver_run,
	output logic [7:0] oe,

	input           sc,
	input           pal,
	input           ddr_timeout,
	input    [5:0]  mapper,
	input    [2:0]  mapper_revision,
	input           cdf_ldx,
	input           cdf_ldy,
	input           cdf_fetch_offset_enable,
	input    [7:0]  cdf_fetch_offset,
	input   [31:0]  cdfj_entry,
	input   [31:0]  cdfj_stack,
	input   [15:0]  arm_audio_size_addr,

	input    [7:0]  rom_do,
	input   [31:0]  rom_size,
	output  [18:0]  rom_a,
	output          rom_read,

	output   [17:0] cartram_addr,
	output          cartram_wr,
	output          cartram_rd,
	output   [7:0]  cartram_wrdata,
	input    [7:0]  cartram_data,
	input           clk_arm,
	input           reset_arm,
	input   [31:0]  cartram_word_data,
	input           load_start,
	input   [24:0]  load_addr,
	input           load_valid,
	input    [7:0]  load_data,
	input           load_end,
	output          load_wait,
	input   [15:0]  mapper_ram_size,
	output          mapper_init_busy,

	output          arm_ram_en,
	output          arm_ram_write,
	output  [14:0]  arm_ram_addr,
	output  [31:0]  arm_ram_wdata,
	output   [3:0]  arm_ram_wstrb,
	input           arm_ram_accepted,
	input   [31:0]  arm_ram_rdata,

	output  [28:0]  ddr_addr,
	output  [63:0]  ddr_din,
	output   [7:0]  ddr_be,
	output   [7:0]  ddr_len,
	output          ddr_req,
	output          ddr_rnw,
	input           ddr_ack,
	input   [63:0]  ddr_dout,
	input           ddr_rvalid,

	output          halt_req,
	input           cpu_halted,
	input           mem_ce,
	input           mem_req,
	output          mem_ready,
	output          mem_abort,
	input   [31:0]  mem_addr,
	input           mem_write,
	input   [31:0]  mem_wdata,
	output  [31:0]  mem_rdata,
	input    [1:0]  mem_size,
	input    [3:0]  mem_wstrb,
	input           mem_fetch,
	output          state_req,
	output          state_write,
	output   [5:0]  state_index,
	output  [31:0]  state_wdata,
	input   [31:0]  state_rdata,
	input           state_ready,
	output          state_commit,

	output          arm_call_busy,
	output          arm_dma_busy,
	output          fa2_nvram_request,
	output          fa2_nvram_write,
	output   [7:0]  fa2_nvram_addr,
	output   [7:0]  fa2_nvram_wdata,
	input    [7:0]  fa2_nvram_rdata,
	input           fa2_nvram_ready,
	output          fa2_nvram_dirty,

	output          bus_stuff_valid,
	output   [7:0]  bus_stuff_data,

	output          tape_audio,
	input    [1:0]  tape_in,
`ifdef POCKET_SUPERCHARGER
	input           tape_rewind,
`endif
	input           fix_sc_cs
`ifdef NO_ARM_MAPPER
`ifdef POCKET_DARIA
	,
	input    [7:0]  fe_do,
	input           fe_oe,
	input           fe_call_busy,
	input           fe_dma_busy
`endif
`endif
);

`ifdef POCKET_DARIA
	// DARIA runs the 2600's ARM cartridges: nothing for it to do here
	POCKET_NO_2600_needs_POCKET_DARIA_off error_no_daria();
`endif

	logic [7:0] notice_q;

	spram #(
		.addr_width(11),
		.mem_init_file("core/notice2600.mif"),
		.sim_init_file("core/notice2600.hex")
	) notice_rom
	(
		.clock      (clk),
		.address    (a_in[10:0]),
		.data       (8'd0),
		.wren       (1'b0),
		.cs         (1'b1),
		.q          (notice_q)
	);

	assign d_out = notice_q;
	assign oe    = 8'hFF;

	assign rom_a = '0;
	assign rom_read = 1'b0;
	assign cartram_addr = '0;
	assign cartram_wr = 1'b0;
	assign cartram_rd = 1'b0;
	assign cartram_wrdata = '0;
	assign load_wait = 1'b0;
	assign mapper_init_busy = 1'b0;

	assign arm_ram_en = 1'b0;
	assign arm_ram_write = 1'b0;
	assign arm_ram_addr = '0;
	assign arm_ram_wdata = '0;
	assign arm_ram_wstrb = '0;

	assign ddr_addr = '0;
	assign ddr_din = '0;
	assign ddr_be = '0;
	assign ddr_len = '0;
	assign ddr_req = 1'b0;
	assign ddr_rnw = 1'b0;

	assign halt_req = 1'b0;
	assign mem_ready = 1'b0;
	assign mem_abort = 1'b0;
	assign mem_rdata = '0;
	assign state_req = 1'b0;
	assign state_write = 1'b0;
	assign state_index = '0;
	assign state_wdata = '0;
	assign state_commit = 1'b0;

	assign arm_call_busy = 1'b0;
	assign arm_dma_busy = 1'b0;
	assign fa2_nvram_request = 1'b0;
	assign fa2_nvram_write = 1'b0;
	assign fa2_nvram_addr = '0;
	assign fa2_nvram_wdata = '0;
	assign fa2_nvram_dirty = 1'b0;

	assign bus_stuff_valid = 1'b0;
	assign bus_stuff_data = '0;
	assign tape_audio = 1'b0;

endmodule
