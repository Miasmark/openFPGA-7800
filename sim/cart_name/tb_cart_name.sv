//------------------------------------------------------------------------------
// cart_name.sv (src/fpga/core/): the host's side of target command 0x0190
// played here. Each case loads the cartridge slot (requestwrite, the load,
// allcomplete, reset_n); the host process below answers each question the
// way the case sets it up: it writes the path into the struct at 0x50000000
// (big-endian words, a word's first byte in bits 31:24, as the bridge sends
// them, or reversed), then completes the command with a result, or sends
// nothing. The case then checks hold, tog, s78, bin, the questions asked and
// the status.
//   run.sh (beside this file) builds and runs it.
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_cart_name;
	localparam int TB = 12, DB = 6, TRIES = 4;	// timeout and delay bits, as the dut gets them
	logic clk = 0;
	always #6.734 clk = ~clk;

	logic        reset_n = 0, is_dl = 0, rq = 0, bwr = 0, done = 0, rtr = 0, gaveup = 0;
	logic [15:0] rq_id = 0;
	logic [31:0] baddr = 0, bdata = 0;
	logic  [2:0] err = 0;
	wire         getfile, hold, tog, s78, bin;
	wire  [47:0] dbg;
	cart_name #(.SLOT(16'h0100), .NAME_ADDR(32'h50000000), .TIMEOUT_BITS(TB), .DELAY_BITS(DB), .TRIES(TRIES)) dut (
		.clk, .reset_n, .is_downloading(is_dl), .rtr_pending(rtr), .rtr_gaveup(gaveup), .requestwrite(rq), .requestwrite_id(rq_id),
		.bridge_wr(bwr), .bridge_addr(baddr), .bridge_wr_data(bdata),
		.dataslot_done(done), .dataslot_err(err), .getfile, .hold, .tog, .s78, .bin, .dbg);

	int bad = 0, n = 0, gets = 0;

	// ---- the host: answers each question as h_* say
	string   h_path = "";
	int      h_words = 64;	// struct words written
	bit      h_nul_pad = 1;	// zeros after the path (else junk after its NUL)
	bit      h_rev = 0;	// words in the other byte order
	logic [2:0] h_err = 0;	// the result
	int      h_bad_first = 0;	// the first N questions: result 1 (an error)
	int      h_silent_first = 0;	// the first N questions: no answer at all
	int      h_late = 3;	// clocks before the answer starts
	int      asked_now = 0;

	task automatic answer(input logic [2:0] e);
		automatic byte b [256];
		for (int i = 0; i < 256; i++)
			b[i] = (i < h_path.len()) ? h_path[i] : (h_nul_pad || i == h_path.len() ? 8'h00 : 8'h41);
		repeat (h_late) @(posedge clk);
		done <= 0;
		for (int w = 0; w < h_words; w++) begin
			repeat (4) @(posedge clk);
			baddr <= 32'h50000000 + 4 * w;
			bdata <= h_rev ? {b[4 * w + 3], b[4 * w + 2], b[4 * w + 1], b[4 * w]}
			               : {b[4 * w], b[4 * w + 1], b[4 * w + 2], b[4 * w + 3]};
			bwr <= 1;
			repeat (2) @(posedge clk);	// held two clocks: one write
			bwr <= 0;
		end
		repeat (3) @(posedge clk);
		err <= e;
		done <= 1;
	endtask

	always @(posedge clk) if (getfile) begin
		gets++;
		asked_now++;
		if (asked_now > h_silent_first) begin
			fork
				answer(asked_now <= h_silent_first + h_bad_first ? 3'd1 : h_err);
			join_none
		end
	end

	task automatic load(input [15:0] slot, input int dl_clocks = 20);
		@(posedge clk); reset_n <= 0; rq <= 1; rq_id <= slot; is_dl <= 1;
		@(posedge clk); rq <= 0;
		asked_now = 0;
		repeat (dl_clocks) @(posedge clk);
		is_dl <= 0;
		repeat (5) @(posedge clk);
		reset_n <= 1;
	endtask

	// wait for the answer (hold low), at most the whole retry budget
	task automatic settle();
		for (int i = 0; i < TRIES * ((1 << TB) + (1 << DB) + 4000) && hold; i++) @(posedge clk);
		repeat (5) @(posedge clk);
	endtask

	task automatic check(input string label, input bit e_s78, input bit e_bin, input int e_asks, input logic t0);
		n++;
		if (hold || s78 !== e_s78 || bin !== e_bin || tog === t0 || asked_now != e_asks) begin
			bad++;
			$display("BAD %s: hold %0d s78 %0d (want %0d) bin %0d (want %0d) tog %0d (was %0d) asked %0d (want %0d)",
				label, hold, s78, e_s78, bin, e_bin, tog, t0, asked_now, e_asks);
		end else $display("ok  %s: s78 %0d bin %0d, asked %0d", label, s78, bin, asked_now);
	endtask

	function automatic bit ends(input string p, input string x);
		return p.len() >= 4 && p.substr(p.len() - 4, p.len() - 1).tolower() == x;
	endfunction

	// one load answered with path, result e: a good answer the first time
	task automatic one(input string label, input string path, input logic [2:0] e = 0, input int words = 64,
	                   input bit nul_pad = 1);
		automatic logic t0 = tog;
		h_path = path; h_err = e; h_words = words; h_nul_pad = nul_pad;
		load(16'h0100);
		settle();
		check(label, e == 0 && ends(path, ".s78"), e == 0 && ends(path, ".bin"), e == 0 ? 1 : TRIES, t0);
		h_words = 64; h_nul_pad = 1; h_err = 0;
	endtask

	initial begin
		repeat (5) @(posedge clk);
		// no question before the host lets the core run, nor before the wait
		@(posedge clk); rq <= 1; rq_id <= 16'h0100; is_dl <= 1; h_path = "/Assets/7800/common/Yoomp.s78";
		@(posedge clk); rq <= 0;
		repeat (200) @(posedge clk);
		n++;
		if (gets != 0 || !hold) begin bad++; $display("BAD during the load: %0d questions, hold %0d", gets, hold); end
		is_dl <= 0; repeat (5) @(posedge clk); reset_n <= 1;
		repeat ((1 << DB) - 8) @(posedge clk);
		n++;
		if (gets != 0) begin bad++; $display("BAD asked before the wait was over"); end
		settle();
		check("first load, .s78", 1, 0, 1, 1'b0);

		one("upper case .S78", "/Assets/7800/x/YOOMP.S78");
		one(".bin", "/Assets/7800/x/game.bin");
		one(".BIN", "/Assets/7800/x/GAME.BIN");
		one(".a78", "/Assets/7800/x/game.a78");
		one(".s78 in a folder name", "/Assets/7800/a.s78/game.bin");
		one(".s780", "/Assets/7800/x/game.s780");
		one("s78 without the dot", "/Assets/7800/x/games78");
		one("bin without the dot", "/Assets/7800/x/gamebin");
		one("only the words up to the NUL written", "/Assets/7800/x/z.s78", 0, 6);
		one("bytes after the NUL not zero", "/Assets/7800/x/z.s78", 0, 64, 0);
		one("an error every time: asked TRIES times", "/Assets/7800/x/game.s78", 3'd2);

		// a load longer than the timeout (a 512 KiB image on the Pocket)
		begin
			automatic logic t0 = tog;
			h_path = "/Assets/7800/x/Yoomp.s78";
			load(16'h0100, 3 * (1 << TB));
			settle();
			check("load longer than the timeout", 1, 0, 1, t0);
		end
		// the struct's words in the other byte order
		h_rev = 1;
		one("reversed byte order, .s78", "/Assets/7800/x/Yoomp.s78");
		one("reversed byte order, .bin", "/Assets/7800/x/game.bin");
		h_rev = 0;
		// the menu reload on the Pocket: an error, then a good answer
		begin
			automatic logic t0 = tog;
			h_path = "/Assets/7800/x/Yoomp.s78"; h_bad_first = 1;
			load(16'h0100);
			settle();
			check("an error, then the answer", 1, 0, 2, t0);
			h_bad_first = 0;
		end
		// no answer to the first two questions, then one
		begin
			automatic logic t0 = tog;
			h_path = "/Assets/7800/x/Yoomp.s78"; h_silent_first = 2;
			load(16'h0100);
			settle();
			check("no answer twice, then the answer", 1, 0, 3, t0);
			h_silent_first = 0;
		end
		// an answer slower than the wait between questions but within the timeout
		begin
			automatic logic t0 = tog;
			h_path = "/Assets/7800/x/Yoomp.s78"; h_late = (1 << TB) - 2000;
			load(16'h0100);
			settle();
			check("a slow answer", 1, 0, 1, t0);
			h_late = 3;
		end
		// the status for the screen
		one("status", "/a/b.s78");
		n++;
		if (dbg[47:40] !== 8'b1100_1110 || dbg[39:8] !== ".s78" || dbg[7:4] !== 4'd1 || dbg[3:1] !== 3'd0) begin
			bad++; $display("BAD status %08b %08x %0d %0d", dbg[47:40], dbg[39:8], dbg[7:4], dbg[3:1]);
		end else $display("ok  status: %08b \"%s\", asked %0d, error %0d", dbg[47:40], dbg[39:8], dbg[7:4], dbg[3:1]);
		// Ready to run unanswered (a load from the menu): no question until
		// core_bridge_cmd gives it up, then the answer as usual
		begin
			automatic logic t0 = tog;
			automatic int g0 = gets;
			h_path = "/Assets/7800/x/Yoomp.s78"; rtr <= 1;
			load(16'h0100);
			repeat (3 * (1 << TB)) @(posedge clk);
			n++;
			if (gets != g0 || !hold) begin bad++; $display("BAD asked behind Ready to run (%0d) or let go (hold %0d)", gets - g0, hold); end
			else $display("ok  no question while Ready to run is pending");
			rtr <= 0; gaveup <= 1;
			settle();
			check("Ready to run given up, then the answer", 1, 0, 1, t0);
			n++;
			if (dbg[0] !== 1'b1) begin bad++; $display("BAD give-up not in the status"); end
			gaveup <= 0;
		end
		// another slot's load: no question
		begin
			automatic int g0 = gets;
			load(16'h0103);
			repeat (2000) @(posedge clk);
			n++;
			if (gets != g0 || hold) begin bad++; $display("BAD another slot asked (%0d) or held (%0d)", gets - g0, hold); end
			else $display("ok  another slot's load: no question, no hold");
		end
		// no answer at all: TRIES questions, then s78 0
		begin
			automatic logic t0 = tog;
			h_path = "/x/y.s78"; h_silent_first = 99;
			load(16'h0100);
			settle();
			check("no answer at all", 0, 0, TRIES, t0);
			n++;
			if (dbg[47:45] !== 3'b101 || dbg[7:4] !== 4'(TRIES)) begin
				bad++; $display("BAD no-answer status %08b, asked %0d", dbg[47:40], dbg[7:4]);
			end
			h_silent_first = 0;
		end
		// an error every time: the last error result shown
		n++;
		h_path = "/x/y.s78"; h_err = 3'd5;
		load(16'h0100);
		settle();
		if (dbg[3:1] !== 3'd5 || dbg[44] !== 1'b1 || s78) begin bad++; $display("BAD error status %08b err %0d", dbg[47:40], dbg[3:1]); end
		else $display("ok  error status: err %0d after %0d questions", dbg[3:1], dbg[7:4]);
		h_err = 0;
		$display("result: %0d checks, %0d bad", n, bad);
		$finish;
	end
endmodule
