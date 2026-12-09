//------------------------------------------------------------------------------
// TRIXIE in the core: the geometry processor (gp_cpu and its memories), the
// rasterizer (trixie_u) and what the 6502 and MARIA see of them, as the
// TRIXIE cart presents them (its programmer's guide, sections 3, 4 and 12).
//
// The 6502 ($0500-$057F: bus_wr, bus_a, bus_d; status_q for $0540):
//   $0500-$053F  the scene, 64 bytes; the write to $053F marks it complete
//   $0540        read: bits 5-0 the pictures swapped (mod 64), bit 6 0 (the
//                cart's queue overflow: here the processor waits instead),
//                bit 7 a picture is drawn and waits for the swap
//   $0541        the byte the back picture is cleared to after a swap
//   $0544        the segmented canvas (seg): the swap, taken if a picture
//                waits and the rasterizer is idle, else lost
//   $0545-$0546  the segmented canvas: the regions' mask (bits 7-0, 11-8),
//                all on after rst (rst is the block's: a new image, not the
//                console's RESET button)
// MARIA (m_addr, m_rd; m_hit, m_q): her reads of $4000-$5FFF (160A) or
// $4000-$7FFF (320B, 160B) are the front picture's (m_hit, from m_addr
// alone; the byte in m_q the clock after the address); columns 240-255 of
// every page read $00. 16-line zones side by side, three of 80 bytes (six of
// 40 in 160A), a zone's first row on its highest page; the segmented canvas
// reads by the strip map and only where its mask is on. The picture swaps at
// her read of $8000 (m_rd with m_addr $8000), the display list list's first
// byte, unless seg (then at the 6502's $0544).
// The image: dl_we for each byte of the ROM data (the image less its 128-byte
// header) at dl_off; the embedded world's bytes (embed_off on, at most
// 63,488 of them) are kept in the processor's RAM for its loader.
//
// The geometry processor (fw/pocket.c; the map in fw/tx_mmio.h):
//   ROM  0x00000000  32 KB, its program (trixie_fw.mif / .hex): fetched on
//                    port A, read as data on port B
//   RAM  0x40000000  128 KB: the world's arena, the scratch (the embedded
//                    world as the download left it, then the engine's work),
//                    the stack; port B takes the download's bytes
//   I/O  0xE0000000  the scene, its flag, the game's configuration, the queue
// It is held in reset until img_done. Its records go into a 256-entry queue
// (a store waits while it is full); the rasterizer draws them in order, as
// the cart's FPGA draws the link's.
//
// One clock (clk_sdram in the core). SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------

`default_nettype none

module trixie_pocket #(
	parameter string ROM_MIF = "trixie_fw.mif",
	parameter string ROM_HEX = "trixie_fw.hex",
	parameter int    DIV_BITS = 2,
	parameter int    BTB_BITS = 8
) (
	input  wire        clk,
	input  wire        rst,

	// the game (from the header; static while it runs)
	input  wire  [1:0] mode,             // 1 160A, 2 320B, 3 160B
	input  wire        seg,              // the segmented canvas ('G', 'g')
	input  wire        embed,            // the header has the world's locator
	input  wire        need,             // the game needs its own world (a lowercase mode letter)
	input  wire [31:0] embed_off,
	input  wire [31:0] rom_size,
	input  wire        img_done,

	input  wire        dl_we,
	input  wire [31:0] dl_off,
	input  wire  [7:0] dl_data,

	input  wire        bus_wr,
	input  wire  [6:0] bus_a,
	input  wire  [7:0] bus_d,
	output wire  [7:0] status_q,

	input  wire        m_rd,
	input  wire [15:0] m_addr,
	output wire        m_hit,
	output wire  [7:0] m_q,

	output logic [31:0] gp_status,
	output wire        illegal
);

	localparam logic [31:0] FILE_CAP = 32'h0000_F800;

	// ---- the geometry processor -------------------------------------------------
	logic [31:0] i_addr, i_rdata, d_addr, d_wdata, d_rdata;
	logic  [3:0] d_be;
	logic        d_req, d_we, d_wait;
	wire         gp_rst = rst || !img_done;

	gp_cpu #(.DIV_BITS(DIV_BITS), .BTB_BITS(BTB_BITS), .CODE_BITS(15)) u_gp (
		.clk, .rst(gp_rst),
		.i_addr, .i_rdata, .i_valid(1'b1),
		.d_req, .d_we, .d_be, .d_addr, .d_wdata, .d_rdata, .d_wait,
		.r_valid(), .r_pc(), .r_insn(), .r_rd(), .r_wdata(), .illegal
	);

	wire in_rom = d_addr[31:15] == 17'd0;
	wire in_ram = d_addr[31:17] == 15'h2000;
	wire in_io  = d_addr[31:28] == 4'hE;

	logic [31:0] rom_q;
	tx_ram #(.AW(13), .INIT_MIF(ROM_MIF), .INIT_HEX(ROM_HEX)) u_rom (
		.clk,
		.addr_a(i_addr[14:2]), .we_a(1'b0), .be_a(4'h0), .wd_a(32'd0), .q_a(i_rdata),
		.addr_b(d_addr[14:2]), .we_b(1'b0), .be_b(4'h0), .wd_b(32'd0), .q_b(rom_q)
	);

	// the download's bytes of the embedded world, into the scratch (byte 0x10000 on)
	wire [31:0] cap_i = dl_off - embed_off;
	wire        cap = dl_we && embed && dl_off >= embed_off && cap_i < FILE_CAP;
	wire [16:0] cap_a = 17'h10000 + cap_i[16:0];
	logic [31:0] ram_q;
	tx_ram #(.AW(15)) u_ram (
		.clk,
		.addr_a(d_addr[16:2]), .we_a(d_req && d_we && in_ram), .be_a(d_be), .wd_a(d_wdata), .q_a(ram_q),
		.addr_b(cap_a[16:2]), .we_b(cap), .be_b(4'b0001 << cap_a[1:0]), .wd_b({4{dl_data}}), .q_b()
	);

	// ---- the 6502's registers ---------------------------------------------------
	logic [7:0]  scene [0:63];
	logic        ready = 1'b0;
	logic [7:0]  clr_byte = 8'h00;
	logic [11:0] mask = 12'hFFF;
	logic        swap_wr = 1'b0;
	wire         io_wr = d_req && d_we && in_io;
	always_ff @(posedge clk) begin
		swap_wr <= bus_wr && bus_a == 7'h44;
		if (bus_wr && !bus_a[6]) scene[bus_a[5:0]] <= bus_d;
		if (bus_wr && bus_a == 7'h41) clr_byte <= bus_d;
		if (rst) mask <= 12'hFFF;
		else if (bus_wr && bus_a == 7'h45) mask[7:0] <= bus_d;
		else if (bus_wr && bus_a == 7'h46) mask[11:8] <= bus_d[3:0];
		// the flag: set by the 6502's $053F, cleared by the processor once it has read the scene (a set wins)
		if (rst) ready <= 1'b0;
		else if (bus_wr && bus_a == 7'h3F) ready <= 1'b1;
		else if (io_wr && d_addr[7:2] == 6'd16) ready <= 1'b0;
	end

	// ---- the queue: the processor's records -------------------------------------
	// {x0, y0, x1, y1, x2, y2 (16 bits each), palette (2), end (1), pairs (1), shade (6)}
	logic [31:0]  rec0, rec1, rec2;
	logic [105:0] q_mem [0:255];
	logic [105:0] q_out;
	logic   [8:0] q_wp = '0, q_rp = '0;
	wire    [8:0] q_used = q_wp - q_rp;
	wire          q_full = q_used[8];
	logic         push_pend = 1'b0;
	logic  [31:0] rec3;
	always_ff @(posedge clk) begin
		if (io_wr && d_addr[7:2] == 6'd20) rec0 <= d_wdata;
		if (io_wr && d_addr[7:2] == 6'd21) rec1 <= d_wdata;
		if (io_wr && d_addr[7:2] == 6'd22) rec2 <= d_wdata;
		if (io_wr && d_addr[7:2] == 6'd24) gp_status <= d_wdata;
		if (rst) begin
			push_pend <= 1'b0;
			q_wp <= '0;
			gp_status <= '0;
		end else if (io_wr && d_addr[7:2] == 6'd23) begin
			rec3 <= d_wdata;
			push_pend <= 1'b1;
		end else if (push_pend && !q_full) begin
			q_mem[q_wp[7:0]] <= {rec0[15:0], rec0[31:16], rec1[15:0], rec1[31:16], rec2[15:0], rec2[31:16],
			                     rec3[9:8], rec3[7], rec3[6], rec3[5:0]};
			q_wp <= q_wp + 9'd1;
			push_pend <= 1'b0;
		end
		q_out <= q_mem[q_rp[7:0]];
	end
	// the record's store waits in the memory stage until the queue has taken it
	assign d_wait = push_pend;

	// ---- the processor's reads: registered with the request -------------------
	logic [1:0]  rsel;
	logic [31:0] io_q;
	always_ff @(posedge clk) begin
		if (d_req && !d_we) begin
			rsel <= in_rom ? 2'd0 : in_ram ? 2'd1 : 2'd2;
			case (d_addr[7:2])
				6'd16:   io_q <= {31'd0, ready};
				6'd17:   io_q <= {26'd0, img_done, need, embed, seg, mode};
				6'd18:   io_q <= embed_off;
				6'd19:   io_q <= rom_size;
				default: io_q <= d_addr[7:6] == 2'd0 ? {scene[{d_addr[5:2], 2'd3}], scene[{d_addr[5:2], 2'd2}],
				                                        scene[{d_addr[5:2], 2'd1}], scene[{d_addr[5:2], 2'd0}]} : 32'd0;
			endcase
		end
	end
	assign d_rdata = rsel == 2'd0 ? rom_q : rsel == 2'd1 ? ram_q : io_q;

	// ---- the rasterizer and its frames (the cart's state machine) ------------
	wire  [1:0] fmt = mode - 2'd1;
	logic [105:0] rec;
	logic  [2:0] st = 3'd7;
	logic        tv = 1'b0, fl = 1'b0, cl = 1'b0, pend = 1'b0;
	logic  [5:0] fc = '0;
	wire         tr;
	// the frame starts: MARIA reads $8000 (the display list list's first byte); the segmented canvas: the 6502's $0544
	logic        d0q = 1'b0;
	wire         d0 = m_rd && m_addr == 16'h8000;
	always_ff @(posedge clk) d0q <= d0;
	wire         fs = (fmt == 2'd2 && seg) ? swap_wr : (d0 && !d0q);
	always_ff @(posedge clk) begin
		fl <= 1'b0; cl <= 1'b0;
		if (rst) begin
			q_rp <= '0; st <= 3'd7; tv <= 1'b0; pend <= 1'b0; fc <= '0;
		end else case (st)
			3'd0: if (q_used != 9'd0) st <= 3'd1;                    // q_out is the record at q_rp from the next clock
			3'd1: begin rec <= q_out; q_rp <= q_rp + 9'd1; st <= 3'd2; end
			3'd2: if (rec[7]) begin st <= 3'd4; pend <= 1'b1; end    // the frame's end
			      else begin tv <= 1'b1; st <= 3'd3; end
			3'd3: if (tr) begin tv <= 1'b0; st <= 3'd0; end            // (tr with tv: taken this clock)
			3'd4: if (tr && fs) begin fl <= 1'b1; st <= 3'd5; end      // drawn, and a frame begins: swap
			3'd5: if (tr) begin cl <= 1'b1; st <= 3'd6; pend <= 1'b0; fc <= fc + 6'd1; end
			3'd7: if (tr) begin cl <= 1'b1; st <= 3'd6; end            // after rst: clear the back picture
			default: st <= 3'd0;                                       // 6: the clear has begun
		endcase
	end
	assign status_q = {pend, 1'b0, fc};

	// MARIA's read (see the header): zone or strip, and the byte within it
	wire       w80 = fmt != 2'd0;
	wire [7:0] lo = m_addr[7:0];
	wire [2:0] j = w80 ? ((lo >= 8'd160) ? 3'd2 : (lo >= 8'd80) ? 3'd1 : 3'd0)
	                   : ((lo >= 8'd200) ? 3'd5 : (lo >= 8'd160) ? 3'd4 : (lo >= 8'd120) ? 3'd3 :
	                      (lo >= 8'd80) ? 3'd2 : (lo >= 8'd40) ? 3'd1 : 3'd0);
	wire [3:0] z = w80 ? {1'b0, m_addr[13:12], 1'b0} + {2'b00, m_addr[13:12]} + {1'b0, j}
	                   : {1'b0, m_addr[12], m_addr[12], 1'b0} + {1'b0, j};
	wire [7:0] jb = w80 ? {j[1:0], 6'd0} + {1'b0, j, 4'd0} : {j, 5'd0} + {2'b00, j, 3'd0};
	wire [7:0] row = {(fmt == 2'd2 && seg) ? {j[1:0], ~m_addr[13:12]} : z, ~m_addr[11:8]};
	wire [7:0] cb8 = lo - jb;
	wire [6:0] col = cb8[6:0];
	wire [13:0] ridx = w80 ? {row, 6'd0} + {2'd0, row, 4'd0} + {7'd0, col}
	                       : {1'b0, row, 5'd0} + {3'd0, row, 3'd0} + {7'd0, col};
	// the segmented canvas's mask: region 4j + 3 - g (g = A13-A12) on
	wire       c80 = m_addr[7] | (m_addr[6] & (m_addr[5] | m_addr[4])), c160 = m_addr[7] & (m_addr[6] | m_addr[5]);
	wire       c240 = &m_addr[7:4];
	wire [2:0] gm = m_addr[13] ? (m_addr[12] ? {mask[8], mask[4], mask[0]} : {mask[9], mask[5], mask[1]})
	                           : (m_addr[12] ? {mask[10], mask[6], mask[2]} : {mask[11], mask[7], mask[3]});
	wire       zon = c240 | (c160 ? gm[2] : c80 ? gm[1] : gm[0]);
	assign m_hit = fmt == 2'd0 ? m_addr[15:13] == 3'b010
	                           : m_addr[15:14] == 2'b01 && (fmt != 2'd2 || !seg || zon);
	logic inq = 1'b0;
	always_ff @(posedge clk) inq <= lo < 8'd240;
	wire  [7:0] rq;

	trixie_u u_raster (
		.fmt, .clk, .rst,
		.tri_valid(tv && st == 3'd3), .tri_ready(tr),
		.x0(rec[105:90]), .y0(rec[89:74]), .x1(rec[73:58]), .y1(rec[57:42]), .x2(rec[41:26]), .y2(rec[25:10]),
		.shade(rec[5:0]), .pairs(rec[6]), .palette(rec[9:8]),
		.clr(cl), .clr_byte(clr_byte), .flip(fl), .front(),
		.rd_idx(ridx), .rd_q(rq), .box_sel(4'd0), .box_q(), .busy_clocks()
	);
	assign m_q = inq ? rq : 8'h00;

endmodule

`default_nettype wire
