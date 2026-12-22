//------------------------------------------------------------------------------
// The BupChip's capture of an ACE cartridge with a BupChip (bup_capture.sv,
// "ACE mode"; bup_ace_scan): bup_capture on clk_sys, bup_asset_wr on clk_arm
// (2 x clk_sys, the BupChip's), psram.sv (src/fpga/pocket_utils/) on
// psram_model.sv (sim/bupchip/s4/). No CPU.
//
// +list=FILE names the cartridge files, one per line:
//
//   PATH FW PACE
//
//   FW    1: a firmware download of 7,827 random bytes follows, its flag
//         rising in the clock the cartridge's falls, so its messages meet
//         the block's after the download
//   PACE  0: one byte every 2.5 clk_sys (data_loader.sv's fastest),
//         1: that plus a random 0-80 ns
//
// After each it waits 2 ms, then writes OUT/N.blk (the block's bytes,
// [0, asset_size); a byte never written reads 0) and OUT/N.msk (1 per byte
// written), and prints "file N: ready R size S". check.py reads them.
// Always: seq_err, lost and overrun stay 0, and no message leaves less than
// 5 clk_sys after the one before. The last line, "result: ...", is for
// run_ace.sh.
//
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------
`timescale 1ps/1ps

module tb_ace;
	localparam longint SYS_HALF = 34920, ARM_HALF = 17460;
	logic clk_sys = 1, clk_arm = 1;
	initial fork
		forever begin #(SYS_HALF); clk_sys = ~clk_sys; end
		forever begin #(ARM_HALF); clk_arm = ~clk_arm; end
	join_none

	logic        cart_dl = 0, cart_dl_q = 0, fw_dl = 0, ld_wr = 0, ld_fw = 0;
	logic [24:0] ld_addr = 0;
	logic  [7:0] ld_data = 0;
	always @(posedge clk_sys) cart_dl_q <= cart_dl;
	wire load_start = cart_dl && !cart_dl_q, load_end = !cart_dl && cart_dl_q;

	wire  [2:0] msg_type;
	wire [43:0] msg_pl;
	wire        msg_tog, seq_err, lost, cart_win, fw_win;
	bup_capture cap (
		.clk(clk_sys), .load_start, .load_addr(ld_addr), .load_valid(ld_wr && !ld_fw), .load_data(ld_data),
		.load_end, .fw_download(fw_dl), .fw_valid(ld_wr && ld_fw), .msg_type, .msg_pl, .msg_tog,
		.seq_err, .lost, .cart_win, .fw_win);

	wire        asset_ready, fw_loaded, img_ready, rom_we, overrun, win_we, rd_ack, fw_start;
	wire [23:0] asset_size;
	wire [19:0] img_size;
	wire [11:0] rom_wa;
	wire [31:0] rom_wd, win_wd;
	wire [14:0] win_wa;
	wire  [3:0] win_be;
	wire        p_bank, p_we, p_hi, p_lo, p_re, p_avail, p_busy;
	wire [21:0] p_addr;
	wire [15:0] p_din, p_dout;
	bup_asset_wr wr (
		.clk(clk_arm), .msg_type, .msg_pl, .msg_tog,
		.asset_ready, .asset_size, .fw_loaded, .img_ready, .img_size,
		.rom_we, .rom_wa, .rom_wd, .win_we, .win_wa, .win_wd, .win_be,
		.rd_req(1'b0), .rd_addr(22'd0), .rd_ack,
		.psram_bank_sel(p_bank), .psram_addr(p_addr), .psram_write_en(p_we), .psram_data_in(p_din),
		.psram_write_high_byte(p_hi), .psram_write_low_byte(p_lo), .psram_read_en(p_re),
		.psram_busy(p_busy), .overrun, .fw_start);

	wire [21:16] cram_a;
	wire  [15:0] cram_dq;
	wire         cram_wait, cram_clk, cram_adv_n, cram_cre, cram_ce0_n, cram_ce1_n;
	wire         cram_oe_n, cram_we_n, cram_ub_n, cram_lb_n;
	psram #(.CLOCK_SPEED(28.636364)) ps (
		.clk(clk_arm), .bank_sel(p_bank), .addr(p_addr), .write_en(p_we), .data_in(p_din),
		.write_high_byte(p_hi), .write_low_byte(p_lo), .read_en(p_re),
		.read_avail(p_avail), .data_out(p_dout), .busy(p_busy),
		.cram_a, .cram_dq, .cram_wait, .cram_clk, .cram_adv_n, .cram_cre, .cram_ce0_n, .cram_ce1_n,
		.cram_oe_n, .cram_we_n, .cram_ub_n, .cram_lb_n);
	psram_model chip (
		.cram_a, .cram_dq, .cram_wait, .cram_clk, .cram_adv_n, .cram_cre, .cram_ce0_n, .cram_ce1_n,
		.cram_oe_n, .cram_we_n, .cram_ub_n, .cram_lb_n);

	// messages at least 5 clk_sys apart
	logic tog_q = 0;
	int   since = 99, close_msgs = 0;
	always @(posedge clk_sys) begin
		tog_q <= msg_tog;
		since <= (msg_tog != tog_q) ? 1 : since + 1;
		if (msg_tog != tog_q && since < 5) close_msgs <= close_msgs + 1;
	end

	logic [7:0] img [0:4194431];
	real        bp = 174600.0, jit = 0.0, t_next = 0.0;
	task automatic send(input bit fw, input int n, input int pace);
		for (int k = 0; k < n; k++) begin
			t_next += bp + (pace != 0 ? real'($urandom_range(80000)) : 0.0);
			while ($realtime < t_next - 69840.0) @(posedge clk_sys);
			ld_wr <= 1;
			ld_fw <= fw;
			ld_addr <= 25'(k);
			ld_data <= fw ? 8'($urandom) : img[k];
			@(posedge clk_sys);
			ld_wr <= 0;
			ld_data <= 8'($urandom);
		end
	endtask

	initial begin
		string list, out, path, line;
		int fl, fd, fm, n, fw, pace, k, nf;
		logic [15:0] h;
		logic  [1:0] w;
		if (!$value$plusargs("list=%s", list) || !$value$plusargs("out=%s", out)) $fatal(1, "+list= and +out=");
		fl = $fopen(list, "r");
		nf = 0;
		repeat (20) @(posedge clk_sys);
		while ($fgets(line, fl)) begin
			if ($sscanf(line, "%s %d %d", path, fw, pace) != 3) continue;
			fd = $fopen(path, "rb");
			n = $fread(img, fd);
			$fclose(fd);
			@(posedge clk_sys);
			cart_dl <= 1;
			repeat (5) @(posedge clk_sys);
			t_next = $realtime;
			send(0, n, pace);
			repeat (2) @(posedge clk_sys);
			cart_dl <= 0;
			if (fw != 0) begin
				fw_dl <= 1;
				t_next = $realtime;
				send(1, 7827, 0);
				repeat (2) @(posedge clk_sys);
				fw_dl <= 0;
			end
			#2_000_000_000;
			$display("file %0d: ready %0d size %0d fw %0d (%s)", nf, asset_ready, asset_size, fw_loaded, path);
			fd = $fopen($sformatf("%s/%0d.blk", out, nf), "wb");
			fm = $fopen($sformatf("%s/%0d.msk", out, nf), "wb");
			for (k = 0; k < int'(asset_size); k++) begin
				h = chip.bd_read(0, k >> 1);
				w = chip.bd_written(0, k >> 1);
				$fwrite(fd, "%c", k[0] ? h[15:8] : h[7:0]);
				$fwrite(fm, "%c", 8'(k[0] ? w[1] : w[0]));
			end
			$fclose(fd);
			$fclose(fm);
			chip.bd_clear();
			nf++;
		end
		$display("result: files=%0d seq=%0d lost=%0d overrun=%0d close=%0d", nf, seq_err, lost, overrun, close_msgs);
		$finish;
	end
endmodule
