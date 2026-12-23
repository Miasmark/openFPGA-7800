//------------------------------------------------------------------------------
// cart_name.sv (src/fpga/core/): the host's side of target command 0x0190
// played here. Each case loads the cartridge slot (requestwrite, the load,
// allcomplete, reset_n), waits for getfile, writes the path into the struct
// at 0x50000000 big-endian (a word's first byte in bits 31:24, as the bridge
// sends it) and completes the command, then checks hold, tog and s78.
//   run.sh (beside this file) builds and runs it.
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_cart_name;
	logic clk = 0;
	always #6.734 clk = ~clk;

	logic        reset_n = 0, is_dl = 0, rq = 0, bwr = 0, done = 0;
	logic [15:0] rq_id = 0;
	logic [31:0] baddr = 0, bdata = 0;
	logic  [2:0] err = 0;
	wire         getfile, hold, tog, s78, bin;
	wire  [39:0] dbg;
	int          dl_clocks = 20;	// the load's length in clocks
	bit          rev = 0;		// the host's words in the other byte order
	cart_name #(.SLOT(16'h0100), .NAME_ADDR(32'h50000000), .TIMEOUT_BITS(12)) dut (
		.clk, .reset_n, .is_downloading(is_dl), .requestwrite(rq), .requestwrite_id(rq_id),
		.bridge_wr(bwr), .bridge_addr(baddr), .bridge_wr_data(bdata),
		.dataslot_done(done), .dataslot_err(err), .getfile, .hold, .tog, .s78, .bin, .dbg);

	int bad = 0, n = 0, gets = 0;
	always @(posedge clk) if (getfile) gets++;

	task automatic load(input [15:0] slot);
		@(posedge clk); reset_n <= 0; rq <= 1; rq_id <= slot; is_dl <= 1;
		@(posedge clk); rq <= 0;
		repeat (dl_clocks) @(posedge clk);
		is_dl <= 0;
		repeat (5) @(posedge clk);
		reset_n <= 1;
	endtask

	// The host: the command starts (done falls), the struct is written,
	// then done rises with the result.
	task automatic answer(input string path, input int words, input [2:0] e, input bit nul_pad);
		automatic byte b [256];
		for (int i = 0; i < 256; i++) b[i] = (i < path.len()) ? path[i] : (nul_pad || i == path.len() ? 8'h00 : 8'h41);
		repeat (3) @(posedge clk); done <= 0;
		for (int w = 0; w < words; w++) begin
			repeat (4) @(posedge clk);
			baddr <= 32'h50000000 + 4 * w;
			bdata <= rev ? {b[4 * w + 3], b[4 * w + 2], b[4 * w + 1], b[4 * w]}
			             : {b[4 * w], b[4 * w + 1], b[4 * w + 2], b[4 * w + 3]};
			bwr <= 1;
			repeat (2) @(posedge clk);	// held two clocks: one write
			bwr <= 0;
		end
		repeat (3) @(posedge clk); err <= e; done <= 1;
	endtask

	task automatic check(input string label, input bit exp_s78, input logic t0, input bit exp_bin = 0);
		repeat (5) @(posedge clk);
		n++;
		if (hold || s78 !== exp_s78 || bin !== exp_bin || tog === t0) begin
			bad++;
			$display("BAD %s: hold %0d s78 %0d (want %0d) bin %0d (want %0d) tog %0d (was %0d)",
				label, hold, s78, exp_s78, bin, exp_bin, tog, t0);
		end else $display("ok  %s: s78 %0d bin %0d", label, s78, bin);
	endtask

	function automatic bit ends_bin(input string p);
		return p.len() >= 4 && p.substr(p.len() - 4, p.len() - 1).tolower() == ".bin";
	endfunction

	task automatic one(input string label, input string path, input bit exp_s78,
	                   input [2:0] e = 0, input int words = 64, input bit nul_pad = 1);
		automatic logic t0;
		automatic int g0;
		load(16'h0100);
		t0 = tog;
		g0 = gets;
		for (int i = 0; i < 50000 && gets == g0; i++) @(posedge clk);
		if (gets == g0) begin
			bad++; n++;
			$display("BAD %s: no question (hold %0d, tog %0d)", label, hold, tog);
			return;
		end
		if (!hold) begin bad++; $display("BAD %s: hold low while asking", label); end
		answer(path, words, e, nul_pad);
		check(label, exp_s78, t0, ends_bin(path) && e == 0);
		if (gets != g0 + 1) begin bad++; $display("BAD %s: %0d getfile pulses", label, gets - g0); end
	endtask

	initial begin
		repeat (5) @(posedge clk);
		// no getfile before the host lets the core run
		@(posedge clk); rq <= 1; rq_id <= 16'h0100; is_dl <= 1;
		@(posedge clk); rq <= 0;
		repeat (50) @(posedge clk);
		if (gets != 0) begin bad++; $display("BAD getfile during the load"); end
		if (!hold) begin bad++; $display("BAD no hold during the load"); end
		is_dl <= 0; repeat (5) @(posedge clk); reset_n <= 1;
		wait (getfile); @(posedge clk);
		answer("/Assets/7800/common/Yoomp.s78", 64, 0, 1);
		check("first load, .s78", 1, 0);
		one("upper case .S78", "/Assets/7800/x/YOOMP.S78", 1);
		one(".bin", "/Assets/7800/x/game.bin", 0);
		one(".a78", "/Assets/7800/x/game.a78", 0);
		one(".BIN", "/Assets/7800/x/GAME.BIN", 0);
		one(".bin with an error result", "/Assets/7800/x/game.bin", 0, 3'd2);
		one("bin without the dot", "/Assets/7800/x/gamebin", 0);
		one(".s78 in a folder name", "/Assets/7800/a.s78/game.bin", 0);
		one(".s780", "/Assets/7800/x/game.s780", 0);
		one("s78 without the dot", "/Assets/7800/x/games78", 0);
		one("error result", "/Assets/7800/x/game.s78", 0, 3'd1);
		one("only the words up to the NUL written", "/Assets/7800/x/z.s78", 1, 0, 6);
		one("bytes after the NUL not zero", "/Assets/7800/x/z.s78", 1, 0, 64, 0);
		// a load longer than the timeout (a 512 KiB image on the Pocket): the
		// timeout counts from the question
		dl_clocks = 20000;
		one("load longer than the timeout", "/Assets/7800/x/Yoomp.s78", 1);
		dl_clocks = 20;
		// the struct's words in the other byte order
		rev = 1;
		one("reversed byte order, .s78", "/Assets/7800/x/Yoomp.s78", 1);
		one("reversed byte order, .bin", "/Assets/7800/x/game.bin", 0);
		rev = 0;
		// the status for the screen: asked, answered, no timeout, no error,
		// NUL seen, written, bridge-order match; the last characters
		one("status", "/a/b.s78", 1);
		repeat (3) @(posedge clk);
		n++;
		if (dbg[39:32] !== 8'b1100_1110 || dbg[31:0] !== ".s78") begin
			bad++; $display("BAD status %08b %08x", dbg[39:32], dbg[31:0]);
		end else $display("ok  status: %08b \"%s\"", dbg[39:32], dbg[31:0]);
		// done still high from the last command: the answer is its next rise
		begin
			automatic logic t0;
			load(16'h0100); t0 = tog;
			wait (getfile); @(posedge clk);
			repeat (30) @(posedge clk);	// done is still high; nothing must happen yet
			if (!hold) begin bad++; $display("BAD stale done taken as the answer"); end
			answer("/x/again.s78", 64, 0, 1);
			check("stale done before the answer", 1, t0);
		end
		// another slot's load: no question
		begin
			automatic int g0 = gets;
			load(16'h0103);
			repeat (100) @(posedge clk);
			if (gets != g0 || hold) begin bad++; $display("BAD another slot asked (%0d) or held (%0d)", gets - g0, hold); end
			else $display("ok  another slot's load: no question, no hold");
		end
		// no answer: the timeout releases the hold with s78 0
		begin
			automatic logic t0;
			load(16'h0100); t0 = tog;
			wait (getfile); @(posedge clk);
			repeat (5000) @(posedge clk);
			check("no answer: timeout", 0, t0);
			n++;
			if (dbg[39:37] !== 3'b101) begin bad++; $display("BAD timeout status %08b", dbg[39:32]); end
		end
		$display("result: %0d checks, %0d bad", n + 3, bad);
		$finish;
	end
endmodule
