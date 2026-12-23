//------------------------------------------------------------------------------
// The cartridge name check through Analogue's core_bridge_cmd.v, with a host
// model on the bridge: the host's commands (requestwrite, allcomplete, reset
// enter / exit) and its service of the target commands, 0x0140 ("ready to
// run") and 0x0190 (the slot's path, written into cart_name's struct).
//
// The case 3.0.0-test2 failed on a Pocket: a cartridge load at the start,
// then a region retune (the PLL unlocks and locks again), then another
// load. +sticky gives status_setup_done as core_top.v now makes it (high
// from the first lock on); without it, as before (the lock itself). The
// host answers the first 0x0140 only, as the Pocket appears to: a second
// one, mid-session, gets no answer. Expected: with +sticky both loads get
// their name; without it the second load's questions all go unanswered.
// +noack: the host never answers 0x0140, as after a load from the core's
// menu (3.0.0-test2 and -test3: four questions, no answer). Built with
// -DOLD_BRIDGE: core_bridge_cmd never gives 0x0140 up and cart_name does not
// wait for it, as before; without: the give-up (RTR_GIVEUP, shortened here)
// and the wait (rtr_pending).
//   run_bridge.sh (beside this file) runs these.
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_bridge;
	logic clk = 0;
	always #6.734 clk = ~clk;

	logic [31:0] baddr = 0, bwdata = 0;
	logic        brd = 0, bwr = 0, locked = 0;
	wire  [31:0] brdata;
	wire         reset_n, rq, allcomplete;
	wire  [15:0] rq_id;
	wire         t_ack, t_done;
	wire   [2:0] t_err;

	bit sticky;
	bit noack;
	initial begin
		sticky = $test$plusargs("sticky");
		noack = $test$plusargs("noack");
	end
	logic setup_r = 0;
	always @(posedge clk) if (locked) setup_r <= 1;
	wire setup_done = sticky ? setup_r : locked;

	// is_downloading, as core_top.v keeps it
	logic is_dl = 0;
	always @(posedge clk) if (rq) is_dl <= 1; else if (allcomplete) is_dl <= 0;

	wire        getfile, hold, tog, s78, bin;
	wire [47:0] dbg;
	logic       getfile_q = 0;
	always @(posedge clk) getfile_q <= getfile;	// core_top registers it

	wire rtr_pending, rtr_gaveup;
`ifdef OLD_BRIDGE
	localparam [31:0] GIVEUP = 32'hFFFFFFFF;
	wire rtr_wait = 1'b0;
`else
	localparam [31:0] GIVEUP = 32'd30000;
	wire rtr_wait = rtr_pending;
`endif
	core_bridge_cmd #(.RTR_GIVEUP(GIVEUP)) icb (
		.clk(clk), .reset_n(reset_n), .bridge_endian_little(1'b0),
		.bridge_addr(baddr), .bridge_rd(brd), .bridge_rd_data(brdata), .bridge_wr(bwr), .bridge_wr_data(bwdata),
		.status_boot_done(locked), .status_setup_done(setup_done), .status_running(reset_n),
		.dataslot_requestread(), .dataslot_requestread_id(), .dataslot_requestread_ack(1'b1), .dataslot_requestread_ok(1'b1),
		.dataslot_requestwrite(rq), .dataslot_requestwrite_id(rq_id), .dataslot_requestwrite_size(),
		.dataslot_requestwrite_ack(1'b1), .dataslot_requestwrite_ok(1'b1),
		.dataslot_update(), .dataslot_update_id(), .dataslot_update_size(),
		.dataslot_allcomplete(allcomplete),
		.rtc_epoch_seconds(), .rtc_date_bcd(), .rtc_time_bcd(), .rtc_valid(),
		.savestate_supported(1'b0), .savestate_addr(32'd0), .savestate_size(32'd0), .savestate_maxloadsize(32'd0),
		.osnotify_inmenu(),
		.savestate_start(), .savestate_start_ack(1'b0), .savestate_start_busy(1'b0), .savestate_start_ok(1'b0), .savestate_start_err(1'b0),
		.savestate_load(), .savestate_load_ack(1'b0), .savestate_load_busy(1'b0), .savestate_load_ok(1'b0), .savestate_load_err(1'b0),
		.target_dataslot_read(1'b0), .target_dataslot_write(1'b0), .target_dataslot_getfile(getfile_q), .target_dataslot_openfile(1'b0),
		.target_dataslot_ack(t_ack), .target_dataslot_done(t_done), .target_dataslot_err(t_err),
		.target_dataslot_id(16'h0100), .target_dataslot_slotoffset(32'd0), .target_dataslot_bridgeaddr(32'd0), .target_dataslot_length(32'd0),
		.target_buffer_param_struct(32'd0), .target_buffer_resp_struct(32'h50000000),
		.target_rtr_pending(rtr_pending), .target_rtr_gaveup(rtr_gaveup),
		.datatable_addr(10'd0), .datatable_wren(1'b0), .datatable_data(32'd0), .datatable_q());

	cart_name #(.SLOT(16'h0100), .NAME_ADDR(32'h50000000), .TIMEOUT_BITS(14), .DELAY_BITS(8), .TRIES(4)) cn (
		.clk, .reset_n, .is_downloading(is_dl), .rtr_pending(rtr_wait), .rtr_gaveup, .requestwrite(rq), .requestwrite_id(rq_id),
		.bridge_wr(bwr), .bridge_addr(baddr), .bridge_wr_data(bwdata),
		.dataslot_done(t_done), .dataslot_err(t_err), .getfile, .hold, .tog, .s78, .bin, .dbg);

	// ---- the bridge: one access at a time, the host's and its target poller's
	semaphore bus = new(1);
	task automatic bwrite(input [31:0] a, input [31:0] d);
		bus.get(1);
		@(posedge clk); baddr <= a; bwdata <= d; bwr <= 1;
		repeat (2) @(posedge clk); bwr <= 0;
		repeat (2) @(posedge clk);
		bus.put(1);
	endtask
	task automatic bread(input [31:0] a, output [31:0] d);
		bus.get(1);
		@(posedge clk); baddr <= a; brd <= 1;
		@(posedge clk); brd <= 0;
		repeat (3) @(posedge clk);
		d = brdata;
		bus.put(1);
	endtask

	// a host command: parameters, the command word, then poll for "ok"
	task automatic host_cmd(input [15:0] cmd, input [31:0] p20 = 0, input [31:0] p24 = 0);
		automatic logic [31:0] r;
		bwrite(32'hF8000020, p20);
		bwrite(32'hF8000024, p24);
		bwrite(32'hF8000000, {16'h434D, cmd});
		do begin repeat (20) @(posedge clk); bread(32'hF8000000, r); end while (r[31:16] != 16'h4F4B);
	endtask

	// the host's target poller
	string path = "/Assets/7800/common/Yoomp.s78";
	int    rtr_seen = 0, gf_seen = 0, gf_done = 0;
	initial begin
		automatic logic [31:0] r, p;
		automatic byte b [256];
		forever begin
			repeat (50) @(posedge clk);
			bread(32'hF8001000, r);
			if (r[31:16] == 16'h636D) begin
				if (r[15:0] == 16'h0140) begin
					rtr_seen++;
					if (rtr_seen == 1 && !noack) bwrite(32'hF8001000, 32'h6F6B0000);	// only the first is answered
				end else if (r[15:0] == 16'h0190) begin
					gf_seen++;
					bwrite(32'hF8001000, {16'h6275, 16'h0000});	// busy
					bread(32'hF8001024, p);
					for (int i = 0; i < 256; i++) b[i] = i < path.len() ? path[i] : 8'h00;
					for (int w = 0; w < 64; w++)
						bwrite(p + 4 * w, {b[4 * w], b[4 * w + 1], b[4 * w + 2], b[4 * w + 3]});
					bwrite(32'hF8001000, 32'h6F6B0000);
					gf_done++;
				end
			end
		end
	end

	int bad = 0;
	bit e1, e2;	// the loads' expected s78
	task automatic load(input string label, input bit e_s78);
		automatic logic t0 = tog;
		host_cmd(16'h0010);			// reset enter
		host_cmd(16'h0082, 32'h0100, 32'd524288);	// requestwrite, the cartridge slot
		repeat (200) @(posedge clk);		// (the data: data_loader, not modelled)
		host_cmd(16'h008F);			// allcomplete
		host_cmd(16'h0011);			// reset exit
		for (int i = 0; i < 4 * ((1 << 14) + (1 << 8)) * 2 && (hold || tog === t0); i++) @(posedge clk);
		repeat (20) @(posedge clk);
		if (hold || tog === t0 || s78 !== e_s78) begin
			bad++;
			$display("BAD %s: hold %0d s78 %0d (want %0d); asked %0d, 0x0190 served %0d, 0x0140 seen %0d",
				label, hold, s78, e_s78, dbg[7:4], gf_done, rtr_seen);
		end else $display("ok  %s: s78 %0d; asked %0d, 0x0190 served %0d, 0x0140 seen %0d, given up %0d",
				label, s78, dbg[7:4], gf_done, rtr_seen, rtr_gaveup);
	endtask

	initial begin
		repeat (20) @(posedge clk);
		locked <= 1;				// the PLL locks: setup done, 0x0140
		repeat (3000) @(posedge clk);
`ifdef OLD_BRIDGE
		e1 = !noack; e2 = sticky && !noack;
`else
		e1 = 1; e2 = 1;
`endif
		load("load at start-up", e1);
		// a region retune: the PLL unlocks and locks again
		locked <= 0; repeat (500) @(posedge clk); locked <= 1;
		repeat (3000) @(posedge clk);
		load("load after a retune", e2);
		$display("result: sticky=%0d noack=%0d bad=%0d", sticky, noack, bad);
		$finish;
	end
endmodule

// mf_datatable is an Altera RAM (src/fpga/apf/); the name check never uses
// the data table, so here it is a plain array.
module mf_datatable (
	input  [7:0]  address_a, address_b,
	input         clock_a, clock_b,
	input  [31:0] data_a, data_b,
	input         wren_a, wren_b,
	output reg [31:0] q_a, q_b
);
	reg [31:0] m [0:255];
	always @(posedge clock_a) begin if (wren_a) m[address_a] <= data_a; q_a <= m[address_a]; end
	always @(posedge clock_b) begin if (wren_b) m[address_b] <= data_b; q_b <= m[address_b]; end
endmodule
