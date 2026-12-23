//------------------------------------------------------------------------------
// The cartridge's file name, for the 7800-only build (POCKET_NO_2600), on
// clk_74a.
//
// The core receives a data slot's bytes, never its name. In the release
// build that is enough: a file without an A78 header is a 2600 game. The
// 7800-only build has no 2600 games, so headerless files can be 7800
// cartridges, told apart by name: .s78 is an ACE cartridge (an SN Cart's ROM
// image), .bin a 7800 ROM with the header's defaults (linear up to 52K), and
// any other headerless file still gets the screen sending it to the 2600
// core.
//
// After the cartridge slot loads, once the host lets the core run (reset_n,
// and no load in progress), target command 0x0190 ("Get filename of data
// slot") asks for the slot's path. The host writes it, null-terminated, into
// the 256-byte struct at NAME_ADDR before the command completes
// (analogue.co/developer/docs/host-target-commands, get_dataslot_file_t). The
// bridge is big-endian: a word's first byte is bits 31:24, as data_loader.sv
// takes them with bridge_endian_little low. The struct's bytes are read in
// order and the last four before the NUL kept, in lower case.
//
//   hold   high from the cartridge slot's requestwrite until the answer;
//          core_top holds the console in reset meanwhile, so the cartridge's
//          mapper is settled before its first cycle. The question goes
//          2^DELAY_BITS clk_74a (56 ms) after the load is over (reset_n
//          high, no load in progress): loaded from the core's menu while it
//          runs, the host is still busy with the load when allcomplete
//          comes, and the first test build's question, sent at once, got no
//          good answer there. An error result or no answer within
//          2^TIMEOUT_BITS clk_74a (0.9 s; counted from the question, not the
//          load, which for 512 KiB alone can take longer) asks again, the
//          same wait first, up to TRIES times in all; then the image is
//          taken as having no name the core knows.
//          The wait also lasts while core_bridge_cmd still has Ready to run
//          (0x0140) queued or unanswered (rtr_pending): it sends target
//          commands one at a time, and a 0x0190 behind an unanswered 0x0140
//          never goes out. After a load from the core's menu the Pocket
//          leaves 0x0140 unanswered (3.0.0-test2 and -test3: four questions,
//          no answer), and core_bridge_cmd gives it up after 5 s, as the
//          Intellivision core's does for its .cfg beside the .bin.
//   tog    flips with each answer (and each timeout); s78 and bin are the
//          answer: the path ends in ".s78" or ".bin", in any case, and the
//          command returned 0.
//          The documentation does not give the struct's byte order within a
//          bridge word, so the path is read both ways: in bridge order (the
//          first byte in bits 31:24, as file data comes) and reversed.
//   dbg    for the 7800-only build's 2600 screen (cart_name_osd.sv):
//          {asked, answered, timed out, error result, NUL seen, a struct
//          word written, ".s78" (either order), ".bin" (either order)}, the
//          last four characters in bridge order, then {questions asked (4
//          bits), the last error result (3 bits), Ready to run given up}. The
//          flags are the last attempt's.
//
// target_dataslot_done stays high from one command's end until the next
// command starts, so after asking, the answer is the next rising edge of
// done, not done's level.
//
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------

`default_nettype none

module cart_name #(
	parameter logic [15:0] SLOT = 16'h0100,
	parameter logic [31:0] NAME_ADDR = 32'h50000000,
	parameter int          TIMEOUT_BITS = 26,       // the bench shortens these
	parameter int          DELAY_BITS = 22,
	parameter int          TRIES = 4
) (
	input  wire        clk,                 // clk_74a
	input  wire        reset_n,             // the host's: the core may run
	input  wire        is_downloading,
	input  wire        rtr_pending,         // core_bridge_cmd: 0x0140 queued or unanswered
	input  wire        rtr_gaveup,          // core_bridge_cmd: 0x0140 given up (diagnostics)
	input  wire        requestwrite,
	input  wire [15:0] requestwrite_id,
	input  wire        bridge_wr,
	/* verilator lint_off UNUSEDSIGNAL */
	input  wire [31:0] bridge_addr,     // bits 7:0 unused: the struct's words come in order
	/* verilator lint_on UNUSEDSIGNAL */
	input  wire [31:0] bridge_wr_data,
	input  wire        dataslot_done,
	input  wire  [2:0] dataslot_err,

	output logic       getfile,             // core_bridge_cmd's target_dataslot_getfile
	output logic       hold,
	output logic       tog,
	output logic       s78,
	output logic       bin,
	output logic [47:0] dbg
);
	initial getfile = 1'b0;
	initial hold = 1'b0;
	initial tog = 1'b0;
	initial s78 = 1'b0;
	initial bin = 1'b0;

	logic        asked = 1'b0, done_q = 1'b1, nul = 1'b0, nul_r = 1'b0, wr_q = 1'b0;
	logic [31:0] last = 32'd0, last_r = 32'd0;     // bridge order, reversed
	logic [TIMEOUT_BITS-1:0] timeout = '0;
	logic [DELAY_BITS-1:0]   delay = '0;
	logic  [3:0] tries = 4'd0;
	logic  [2:0] last_err = 3'd0;
	logic        answered = 1'b0, timed_out = 1'b0, err_nz = 1'b0, wrote = 1'b0;
	initial dbg = 48'd0;
	always_ff @(posedge clk)
		dbg <= {asked, answered, timed_out, err_nz, nul, wrote, is_s78, is_bin, last, tries, last_err, rtr_gaveup};

	function automatic logic [7:0] lc(input logic [7:0] c);
		return (c >= "A" && c <= "Z") ? c + 8'd32 : c;
	endfunction

	// the struct's four bytes in this write, in order, after the ones before:
	// in bridge order (bits 31:24 first) and reversed (bits 7:0 first)
	logic [31:0] last_n, last_rn;
	logic        nul_n, nul_rn;
	always_comb begin
		last_n = last;
		nul_n = nul;
		last_rn = last_r;
		nul_rn = nul_r;
		for (int k = 3; k >= 0; k--) begin
			if (!nul_n) begin
				if (bridge_wr_data[8 * k +: 8] == 8'd0) nul_n = 1'b1;
				else last_n = {last_n[23:0], lc(bridge_wr_data[8 * k +: 8])};
			end
			if (!nul_rn) begin
				if (bridge_wr_data[8 * (3 - k) +: 8] == 8'd0) nul_rn = 1'b1;
				else last_rn = {last_rn[23:0], lc(bridge_wr_data[8 * (3 - k) +: 8])};
			end
		end
	end
	wire is_s78 = last == ".s78" || last_r == ".s78";
	wire is_bin = last == ".bin" || last_r == ".bin";
	wire name_wr = bridge_wr && !wr_q && bridge_addr[31:8] == NAME_ADDR[31:8];

	always_ff @(posedge clk) begin
		wr_q <= bridge_wr;
		done_q <= dataslot_done;
		getfile <= 1'b0;
		if (requestwrite && requestwrite_id == SLOT) begin
			hold <= 1'b1;
			asked <= 1'b0;
			timeout <= '0;
			delay <= '0;
			tries <= 4'd0;
			last_err <= 3'd0;
			answered <= 1'b0;
			timed_out <= 1'b0;
			err_nz <= 1'b0;
			wrote <= 1'b0;
		end else if (hold) begin
			if (!asked) begin
				// the wait before each question, restarted while the host is
				// still loading, holds the core in reset, or has not answered
				// Ready to run (a question behind it would not go out)
				if (!reset_n || is_downloading || rtr_pending)
					delay <= '0;
				else if (!(&delay))
					delay <= delay + 1'b1;
				else begin
					getfile <= 1'b1;
					asked <= 1'b1;
					timeout <= '0;
					tries <= tries + 4'd1;
					answered <= 1'b0;
					timed_out <= 1'b0;
					err_nz <= 1'b0;
					wrote <= 1'b0;
					nul <= 1'b0;
					nul_r <= 1'b0;
					last <= 32'd0;
					last_r <= 32'd0;
				end
			end else begin
				timeout <= timeout + 1'b1;
				if (name_wr) begin
					last <= last_n;
					nul <= nul_n;
					last_r <= last_rn;
					nul_r <= nul_rn;
					wrote <= 1'b1;
				end
				if (dataslot_done && !done_q) begin
					answered <= 1'b1;
					err_nz <= dataslot_err != 3'd0;
					last_err <= dataslot_err;
					if (dataslot_err == 3'd0 || tries == 4'(TRIES)) begin
						s78 <= dataslot_err == 3'd0 && is_s78;
						bin <= dataslot_err == 3'd0 && is_bin;
						tog <= !tog;
						hold <= 1'b0;
					end else begin	// an error: ask again
						asked <= 1'b0;
						delay <= '0;
					end
				end else if (&timeout) begin
					timed_out <= 1'b1;
					if (tries == 4'(TRIES)) begin
						s78 <= 1'b0;
						bin <= 1'b0;
						tog <= !tog;
						hold <= 1'b0;
					end else begin	// no answer: ask again
						asked <= 1'b0;
						delay <= '0;
					end
				end
			end
		end
	end
endmodule

`default_nettype wire
