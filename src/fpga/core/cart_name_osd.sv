//------------------------------------------------------------------------------
// The cartridge name check's status (cart_name.sv) over the 7800-only build's
// 2600 screen (POCKET_NO_2600): when a headerless file was not taken for an
// .s78, these cells say why.
//
// While en (tia_mode: the 2600 screen is up), the top-left 64 x 48 pixels
// are six rows of eight cells, each an 8 x 8 pixel cell with a 6 x 6 box on
// black. A lit box is a 1 bit, a grey box a 0; most significant bit left.
//
//   row 0  green: the core asked, the host answered; red: it timed out, the
//          answer was an error; green: a NUL ended the path, the struct was
//          written, ".s78" (either byte order), ".bin" (either byte order)
//   rows 1-4  cyan: the last four characters of the path, in bridge order
//          (lower case), one byte a row
//   row 5  yellow: how many times the core asked (4 bits); orange: the last
//          error result the host gave (3 bits), then Ready to run (0x0140)
//          given up unanswered (a load from the core's menu)
//
// A .s78 that loads shows none of it: its console runs in 7800 mode. dbg
// comes from clk_74a registers that change only around a load, and is
// registered twice here; display only.
//
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------

`default_nettype none

module cart_name_osd (
	input  wire        clk,         // clk_sys
	input  wire        en,
	input  wire [47:0] dbg,         // cart_name.sv's (clk_74a)
	input  wire        ce_pix,
	input  wire        hblank,
	input  wire        vblank,
	input  wire        vsync,       // the frame's start too: the 2600 mode's vblank is short
	input  wire  [7:0] r_in,
	input  wire  [7:0] g_in,
	input  wire  [7:0] b_in,
	output wire  [7:0] r_out,
	output wire  [7:0] g_out,
	output wire  [7:0] b_out
);
	logic [47:0] d1 = 48'd0, d2 = 48'd0;
	logic        en_q = 1'b0;
	always_ff @(posedge clk) begin
		d1 <= dbg;
		d2 <= d1;
		en_q <= en;
	end

	// pixel within the active line and line within the frame, saturating
	logic [6:0] xc = 7'd0;
	logic [5:0] yc = 6'd0;
	logic       hb_q = 1'b1;
	always_ff @(posedge clk) begin
		hb_q <= hblank;
		if (hblank)
			xc <= 7'd0;
		else if (ce_pix && !vblank && xc != 7'd127)
			xc <= xc + 7'd1;
		if (vblank || vsync)
			yc <= 6'd0;
		else if (hblank && !hb_q && yc != 6'd63)
			yc <= yc + 6'd1;
	end

	wire [2:0] row = yc[5:3];
	wire [2:0] col = xc[5:3];
	wire       box = xc[2:0] != 3'd0 && xc[2:0] != 3'd7 && yc[2:0] != 3'd0 && yc[2:0] != 3'd7;
	wire       in_osd = en_q && !hblank && !vblank && !xc[6] && row < 3'd6;

	logic [7:0] bits;
	always_comb begin
		case (row)
			3'd0:    bits = d2[47:40];
			3'd1:    bits = d2[39:32];
			3'd2:    bits = d2[31:24];
			3'd3:    bits = d2[23:16];
			3'd4:    bits = d2[15:8];
			default: bits = d2[7:0];
		endcase
	end
	wire        lit = bits[3'd7 - col];
	logic [23:0] on_rgb;
	always_comb begin
		if (row == 3'd5)                       on_rgb = col[2] ? 24'hFF8000 : 24'hFFE000;	// orange / yellow
		else if (row != 3'd0)                  on_rgb = 24'h00E0E0;	// cyan
		else if (col == 3'd2 || col == 3'd3)   on_rgb = 24'hFF2020;	// red: timed out, error
		else                                   on_rgb = 24'h20E020;	// green
	end
	wire [23:0] osd_rgb = !box ? 24'h000000 : (lit ? on_rgb : (col[2] ? 24'h505050 : 24'h383838));
	assign {r_out, g_out, b_out} = in_osd ? osd_rgb : {r_in, g_in, b_in};
endmodule

`default_nettype wire
