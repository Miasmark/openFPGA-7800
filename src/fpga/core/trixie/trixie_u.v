//------------------------------------------------------------------------------
// TRIXIE's rasterizer, the three formats in one: the TRIXIE cart's rasterizer
// (the same author's), its format chosen at run time (fmt) instead of at build
// time (FMT); otherwise unchanged, and checked against the cart's own streams
// (tools/trixie/rast.py's pictures, byte for byte). Its own description:
//
// flat-shaded triangles into a double-buffered
// picture in block RAM, the front buffer read by MARIA through its own port. Three of MARIA's formats:
//   FMT = 0: 160A, 160 x 192, 40 bytes a row, four pixels a byte, pixel k (0 the leftmost) in bits 7-2k and 6-2k;
//   FMT = 1: 320B, 320 x 192, 80 bytes a row, four pixels a byte, pixel k's colour in bits 7-k (high) and 3-k (low);
//   FMT = 2: 160B, 160 x 192, 80 bytes a row, two pixels a byte, pixel 0's colour in bits 7-6 and palette in 3-2, pixel
//            1's in 5-4 and 1-0 (the triangle's palette, 0-3). Triangles come in screen space, in 1/16 pixel,
// already transformed, culled, sorted and shaded (the geometry processor's work); this draws them in the order given.
//
// The rules are tools/trixie/rast.py's: pixel centres sampled, all
// three edge functions >= 0 with the top-left rule for an edge function of 0, the triangle turned to positive area.
// Shading: a triangle's shade (0-63) is colour shade >> 4 and a fraction shade & 15 of the way to the next, dithered
// with a 4 x 4 Bayer matrix by pixel, or by pairs of pixels (pairs: the 320 modes' way to keep a pattern below the
// colour subcarrier's frequency, which a TV would show as colour).
//
// A canvas (CW, CH) instead of the screen: the same, the picture CW x CH, the triangles in its coordinates, clipped to it.
// For each of its 16-row pieces it keeps the box the frame's triangles' boxes (clipped) cover there: bytes and rows, the
// rows within the piece; the front picture's at box_sel (the 6502 trims the pieces' display list entries to them).
//
// Per triangle: about 13 clocks of setup (eight products through one multiplier: the area, then each edge's value at
// the first pixel; the box, the area's compare and the end of a row each registered a step ahead, for timing), then one byte (four pixels, two in 160B) a clock over the triangle's bounding box, each byte read and written
// back a clock later with the covered pixels changed. A clear writes a byte to every byte of the back buffer, one a
// clock (7,680 clocks; 15,360 in the 80-byte formats). A flip (when idle) swaps the buffers.
//
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------

module trixie_u #(parameter CW = 0, parameter CH = 0) (
    input  wire [1:0]         fmt,              // 0 160A, 1 320B, 2 160B: static while the game runs
    input  wire               clk,
    input  wire               rst,
    // a triangle: vertices in 1/16 pixel, within +-8191; colour 0-3
    input  wire               tri_valid,
    output wire               tri_ready,
    input  wire signed [15:0] x0, y0, x1, y1, x2, y2,
    input  wire [5:0]         shade,            // colour shade[5:4], dithered a fraction shade[3:0]/16 towards the next
    input  wire               pairs,            // dither by pairs of pixels (taken with the triangle)
    input  wire [1:0]         palette,          // 160B: the triangle's palette (taken with the triangle; unused otherwise)
    // commands, taken when idle (tri_ready)
    input  wire               clr,              // fill the back buffer with clr_byte
    input  wire [7:0]         clr_byte,
    input  wire               flip,             // the back buffer becomes the front
    output reg                front,            // which buffer MARIA reads
    // MARIA's reads of the front buffer: byte row * (bytes a row) + column, the byte a clock later
    input  wire [13:0]        rd_idx,
    output wire [7:0]         rd_q,
    input  wire [3:0]         box_sel,          // (a canvas) the front picture's piece box_sel[3:2]: its box's byte box_sel[1:0]
    output reg  [7:0]         box_q,            //   (0 first byte, 1 last byte, 2 first row, 3 last row; first byte $FF: empty)
    output reg  [31:0]        busy_clocks       // clocks spent not idle, for measuring
);
    wire two = fmt == 2'd2;                                                 // 160B: two pixels a byte, else four
    // CW, CH: a canvas of that many pixels across and rows (the cart's retired 48 x 48 sprite canvas, in 160B); 0: the screen
    localparam H = 192, NBMAX = 80 * 192;
    wire [8:0]  W1   = (fmt == 2'd1) ? 9'd319 : 9'd159;                 // the last column
    wire [6:0]  ROWB = (fmt == 2'd0) ? 7'd40 : 7'd80;
    wire [13:0] NB1  = (fmt == 2'd0) ? 14'd7679 : 14'd15359;            // the last byte
    localparam S_IDLE = 3'd0, S_CLEAR = 3'd1, S_SETUP = 3'd2, S_RASTER = 3'd3, S_DRAIN = 3'd4;
    reg [2:0] st;
    reg rstq = 1'b1; always @(posedge clk) rstq <= rst;    // (the reset, registered here: timing)
    assign tri_ready = (st == S_IDLE) && !clr && !flip;

    // ---------------- the two buffers
    reg  [7:0] fb0 [0:NBMAX-1], fb1 [0:NBMAX-1];
    reg  [7:0] q0, q1;
    reg        we; reg [13:0] wa; reg [7:0] wd;          // the back buffer's write
    wire [13:0] ra;                                       // the rasterizer's read of the back buffer
    always @(posedge clk) begin
        if (we && front)  fb0[wa] <= wd;
        if (we && !front) fb1[wa] <= wd;
        q0 <= fb0[front ? ra : rd_idx];
        q1 <= fb1[front ? rd_idx : ra];
    end
    assign rd_q = front ? q1 : q0;
    wire [7:0] back_q = front ? q0 : q1;

    // ---------------- setup: one multiplier, eight products
    reg signed [15:0] vx0, vy0, vx1, vy1, vx2, vy2; reg [5:0] c; reg dpair; reg [1:0] dpal;
    reg signed [17:0] ma, mb; reg signed [35:0] mp;
    always @(posedge clk) mp <= ma * mb;
    reg [3:0] step;
    reg signed [35:0] p1;
    reg signed [16:0] dx [0:2], dy [0:2];
    reg tl [0:2];
    reg [8:0] bx0, bx1; reg [7:0] by0, by1;
    // the pieces' boxes (a canvas: up to three pieces of 16 rows): the back picture's, being drawn, and the front's
    reg [6:0] kb0 [0:2], kb1 [0:2]; reg [3:0] kr0 [0:2], kr1 [0:2]; reg [2:0] kv;
    reg [6:0] fb0b [0:2], fb1b [0:2]; reg [3:0] fr0 [0:2], fr1 [0:2]; reg [2:0] fv;
    // the box's bytes, and for each piece whether the box reaches it and its rows there (0-15)
    wire [6:0] pb0 = two ? bx0 >> 1 : bx0 >> 2, pb1 = two ? bx1 >> 1 : bx1 >> 2;
    wire [2:0] pin; wire [3:0] pr0 [0:2], pr1 [0:2];
    genvar gp;
    generate for (gp = 0; gp < 3; gp = gp + 1) begin: g_piece
        localparam [7:0] T = 16 * gp, B = 16 * gp + 15;
        assign pin[gp] = by0 <= B && by1 >= T;
        assign pr0[gp] = (by0 < T) ? 4'd0 : by0[3:0];
        assign pr1[gp] = (by1 > B) ? 4'd15 : by1[3:0];
    end endgenerate
    always @(*) begin
        case (box_sel[1:0])
            2'd0: box_q = fv[box_sel[3:2]] ? {1'b0, fb0b[box_sel[3:2]]} : 8'hFF;
            2'd1: box_q = {1'b0, fb1b[box_sel[3:2]]};
            2'd2: box_q = {4'd0, fr0[box_sel[3:2]]};
            default: box_q = {4'd0, fr1[box_sel[3:2]]};
        endcase
    end
    // the bounding box, in pixels (arithmetic shift: floor), clamped to the screen
    function signed [15:0] min3(input signed [15:0] a, input signed [15:0] b, input signed [15:0] d);
        min3 = (a < b) ? ((a < d) ? a : d) : ((b < d) ? b : d);
    endfunction
    function signed [15:0] max3(input signed [15:0] a, input signed [15:0] b, input signed [15:0] d);
        max3 = (a > b) ? ((a > d) ? a : d) : ((b > d) ? b : d);
    endfunction
    // (timing: the box in three registered steps during the area's products, steps 0-2: the min and max, then clamped,
    // then whether it is empty; the turn at step 4 swaps two vertices, which changes neither)
    wire signed [11:0] mnx = min3(vx0, vx1, vx2) >>> 4, mxx = max3(vx0, vx1, vx2) >>> 4;
    wire signed [11:0] mny = min3(vy0, vy1, vy2) >>> 4, mxy = max3(vy0, vy1, vy2) >>> 4;
    reg signed [11:0] rmnx, rmxx, rmny, rmxy, cbx0, cbx1, cby0, cby1; reg bbox_empty;
    reg aeq, alt;                                         // the area's compare (step 3), acted on at step 4
    // the first sample: the first byte's first pixel on the box's first row
    wire [8:0] bxa = two ? {bx0[8:1], 1'b0} : {bx0[8:2], 2'b00};
    wire signed [16:0] sx0 = {4'd0, bxa, 4'd8}, sy0 = {5'd0, by0, 4'd8};
    // the vertex an edge starts from (after the turn: edges v0->v1, v1->v2, v2->v0)
    function signed [15:0] ea_x(input [1:0] i); ea_x = (i == 0) ? vx0 : (i == 1) ? vx1 : vx2; endfunction
    function signed [15:0] ea_y(input [1:0] i); ea_y = (i == 0) ? vy0 : (i == 1) ? vy1 : vy2; endfunction

    // ---------------- the raster walk
    // (widths: |E| < 2^30: the products are below 2^28, a row adds at most 160 steps of 2^18)
    reg signed [31:0] e [0:2], er [0:2];                 // at the current byte's first pixel; at the row's first
    reg signed [21:0] sxs [0:2], sys [0:2];              // a pixel's step in x (-16 dy), a row's in y (16 dx)
    reg signed [23:0] sx3 [0:2];                         // three pixels' step
    reg [6:0] cx, cx0, cx1; reg [7:0] cy; reg [13:0] rowb;
    reg lastc;                                            // cx is the row's last byte (worked out a clock ahead: timing)
    wire [13:0] idx = rowb + {7'd0, cx};
    assign ra = idx;
    // the byte's pixels (four, or two in 160B: cov[3] the first): covered when all three edges are >= 0 (each E has its
    // tie bias in it)
    wire [3:0] cov;
    genvar k;
    wire [3:0] cov4;
    assign cov = two ? {cov4[3:2], 2'b00} : cov4;
    generate for (k = 0; k < 4; k = k + 1) begin: g_px
        // (each step kept signed: an unsigned operand anywhere would zero-extend it)
        wire signed [31:0] s0 = (k == 0) ? 32'sd0 : (k == 1) ? sxs[0] : (k == 2) ? (sxs[0] <<< 1) : sx3[0];
        wire signed [31:0] s1 = (k == 0) ? 32'sd0 : (k == 1) ? sxs[1] : (k == 2) ? (sxs[1] <<< 1) : sx3[1];
        wire signed [31:0] s2 = (k == 0) ? 32'sd0 : (k == 1) ? sxs[2] : (k == 2) ? (sxs[2] <<< 1) : sx3[2];
        wire signed [31:0] a0 = e[0] + s0, a1 = e[1] + s1, a2 = e[2] + s2;
        assign cov4[3 - k] = !a0[31] && !a1[31] && !a2[31];
    end endgenerate
    reg pv; reg [13:0] pidx; reg [3:0] pmask;            // the byte read last clock, to be written back
    reg [1:0] pcx; reg [1:0] py;                          // its column's lowest two bits and its row's: where in the dither
    // the bits a byte's covered pixels own, and the colour in them
    wire [7:0] M  = (fmt == 2'd1) ? {pmask, pmask}
                  : two ? {{2{pmask[3]}}, {2{pmask[2]}}, {2{pmask[3]}}, {2{pmask[2]}}}
                  :              {{2{pmask[3]}}, {2{pmask[2]}}, {2{pmask[1]}}, {2{pmask[0]}}};
    integer i;
    reg [13:0] ci;                                        // the clear's index
    // the pixels' colours: the Bayer matrix's threshold at each (x by pixel, or x / 2 by pair), against the fraction
    function [3:0] bayer(input [1:0] y, input [1:0] x);
        case ({y, x})
            4'h0: bayer = 0;  4'h1: bayer = 8;  4'h2: bayer = 2;  4'h3: bayer = 10;
            4'h4: bayer = 12; 4'h5: bayer = 4;  4'h6: bayer = 14; 4'h7: bayer = 6;
            4'h8: bayer = 3;  4'h9: bayer = 11; 4'hA: bayer = 1;  4'hB: bayer = 9;
            default: case (x) 2'd0: bayer = 15; 2'd1: bayer = 7; 2'd2: bayer = 13; default: bayer = 5; endcase
        endcase
    endfunction
    wire [1:0] pc [0:3];
    generate for (k = 0; k < 4; k = k + 1) begin: g_col
        localparam [1:0] KK = k;
        // the pixel's x, low bits: 4 x column + k (two pixels a byte: 2 x column + k)
        wire [1:0] xd = !two ? (dpair ? {pcx[0], KK[1]} : KK) : (dpair ? pcx : {pcx[0], KK[0]});
        assign pc[k] = (c[5:4] == 2'd3) ? 2'd3 : c[5:4] + {1'b0, c[3:0] > bayer(py, xd)};
    end endgenerate
    wire [7:0] CB = (fmt == 2'd1) ? {pc[0][1], pc[1][1], pc[2][1], pc[3][1], pc[0][0], pc[1][0], pc[2][0], pc[3][0]}
                  : two ? {pc[0], pc[1], dpal, dpal}
                  :              {pc[0], pc[1], pc[2], pc[3]};

    always @(posedge clk) begin
        if (rstq) begin st <= S_IDLE; front <= 1'b0; we <= 1'b0; pv <= 1'b0; busy_clocks <= 0; kv <= 3'd0; fv <= 3'd0; end
        else begin
            we <= 1'b0;
            if (st != S_IDLE) busy_clocks <= busy_clocks + 1;
            // the write-back of the byte read last clock
            if (pv) begin we <= 1'b1; wa <= pidx; wd <= (back_q & ~M) | (CB & M); end
            pv <= 1'b0;
            case (st)
                S_IDLE:
                    if (clr) begin st <= S_CLEAR; ci <= 14'd0; kv <= 3'd0; end
                    else if (flip) begin
                        front <= ~front;
                        fv <= kv;
                        for (i = 0; i < 3; i = i + 1) begin fb0b[i] <= kb0[i]; fb1b[i] <= kb1[i]; fr0[i] <= kr0[i]; fr1[i] <= kr1[i]; end
                    end
                    else if (tri_valid) begin
                        vx0 <= x0; vy0 <= y0; vx1 <= x1; vy1 <= y1; vx2 <= x2; vy2 <= y2; c <= shade; dpair <= pairs; dpal <= palette;
                        st <= S_SETUP; step <= 4'd0;
                    end
                S_CLEAR: begin
                    we <= 1'b1; wa <= ci; wd <= clr_byte;
                    ci <= ci + 14'd1;
                    if (ci == NB1) st <= S_IDLE;
                end
                S_SETUP: begin
                    step <= step + 4'd1;
                    case (step)
                        // the area, to turn the triangle: (x1 - x0)(y2 - y0) - (y1 - y0)(x2 - x0)
                        4'd0: begin ma <= vx1 - vx0; mb <= vy2 - vy0; rmnx <= mnx; rmxx <= mxx; rmny <= mny; rmxy <= mxy; end
                        4'd1: begin
                            ma <= vy1 - vy0; mb <= vx2 - vx0;
                            cbx0 <= (rmnx < 0) ? 12'sd0 : rmnx; cbx1 <= (rmxx > $signed({3'd0, W1})) ? $signed({3'd0, W1}) : rmxx;
                            cby0 <= (rmny < 0) ? 12'sd0 : rmny; cby1 <= (rmxy > H - 1) ? H - 1 : rmxy;
                        end
                        4'd2: begin p1 <= mp; bbox_empty <= (cbx0 > cbx1) || (cby0 > cby1); end
                        4'd3: begin aeq <= p1 == mp; alt <= p1 < mp; end
                        4'd4: begin
                            if (aeq) st <= S_IDLE;                       // no area: nothing drawn
                            else if (alt) begin vx1 <= vx2; vy1 <= vy2; vx2 <= vx1; vy2 <= vy1; end
                        end
                        4'd5: begin
                            // the edges, the box
                            dx[0] <= vx1 - vx0; dy[0] <= vy1 - vy0;
                            dx[1] <= vx2 - vx1; dy[1] <= vy2 - vy1;
                            dx[2] <= vx0 - vx2; dy[2] <= vy0 - vy2;
                            bx0 <= cbx0[8:0]; bx1 <= cbx1[8:0]; by0 <= cby0[7:0]; by1 <= cby1[7:0];
                            if (bbox_empty) st <= S_IDLE;
                        end
                        // each edge's value at the first sample: dx (sy0 - ya) - dy (sx0 - xa); and (a canvas) each piece
                        // the box reaches grows its box, from the box's registers (a clock after it is known: timing)
                        4'd6:  begin
                            ma <= dx[0]; mb <= sy0 - ea_y(0);
                            for (i = 0; i < 3; i = i + 1)
                                if (CH != 0 && pin[i]) begin
                                    kv[i] <= 1'b1;
                                    if (!kv[i] || pb0 < kb0[i]) kb0[i] <= pb0;
                                    if (!kv[i] || pb1 > kb1[i]) kb1[i] <= pb1;
                                    if (!kv[i] || pr0[i] < kr0[i]) kr0[i] <= pr0[i];
                                    if (!kv[i] || pr1[i] > kr1[i]) kr1[i] <= pr1[i];
                                end
                        end
                        4'd7:  begin ma <= dy[0]; mb <= sx0 - ea_x(0); end
                        // (each edge's value built in place: its first product, then less the second)
                        4'd8:  begin ma <= dx[1]; mb <= sy0 - ea_y(1); e[0] <= mp[31:0]; end
                        4'd9:  begin ma <= dy[1]; mb <= sx0 - ea_x(1); e[0] <= e[0] - mp[31:0]; end
                        4'd10: begin ma <= dx[2]; mb <= sy0 - ea_y(2); e[1] <= mp[31:0]; end
                        4'd11: begin ma <= dy[2]; mb <= sx0 - ea_x(2); e[1] <= e[1] - mp[31:0]; end
                        4'd12: e[2] <= mp[31:0];
                        4'd13: begin
                            e[2] <= e[2] - mp[31:0];
                            for (i = 0; i < 3; i = i + 1) begin
                                tl[i]  <= (dy[i] == 0 && dx[i] > 0) || dy[i] < 0;
                                sxs[i] <= -(dy[i] <<< 4);
                                sys[i] <= dx[i] <<< 4;
                                sx3[i] <= -(dy[i] <<< 5) - (dy[i] <<< 4);
                            end
                        end
                        default: begin                                   // 14: the tie bias, then go
                            for (i = 0; i < 3; i = i + 1) begin
                                e[i]  <= e[i] - (tl[i] ? 32'sd0 : 32'sd1);
                                er[i] <= e[i] - (tl[i] ? 32'sd0 : 32'sd1);
                            end
                            cx0 <= pb0; cx1 <= pb1; cx <= pb0; cy <= by0;
                            lastc <= pb0 == pb1;
                            rowb <= two || fmt == 2'd1 ? {by0, 6'd0} + {2'd0, by0, 4'd0} : {1'b0, by0, 5'd0} + {3'd0, by0, 3'd0};
                            st <= S_RASTER;
                        end
                    endcase
                end
                S_RASTER: begin
                    // this byte: read now (ra = idx), written back next clock
                    pv <= 1'b1; pidx <= idx; pmask <= cov; pcx <= cx[1:0]; py <= cy[1:0];
                    if (lastc) begin
                        if (cy == by1) st <= S_DRAIN;
                        cx <= cx0; cy <= cy + 8'd1; rowb <= rowb + ROWB; lastc <= cx0 == cx1;
                        for (i = 0; i < 3; i = i + 1) begin er[i] <= er[i] + sys[i]; e[i] <= er[i] + sys[i]; end
                    end else begin
                        cx <= cx + 7'd1; lastc <= cx + 7'd1 == cx1;
                        for (i = 0; i < 3; i = i + 1) e[i] <= e[i] + (two ? sxs[i] <<< 1 : sxs[i] <<< 2);
                    end
                end
                default: st <= S_IDLE;                           // S_DRAIN: the last write-back goes this clock
            endcase
        end
    end
endmodule
