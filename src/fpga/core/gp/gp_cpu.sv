//------------------------------------------------------------------------------
// The geometry processor's CPU: RV32IM in five stages
//
// Fetch, decode, execute, memory, write-back; in order, one instruction a
// clock at best. Its timing, which sim/gp checks clock for clock against the
// model it was sized with:
//   - a taken branch or a jump: two clocks lost (resolved in execute; the two
//     instructions fetched behind it are dropped); with the branch target
//     buffer (BTB_BITS > 0), none when the fetch stage guessed it, and two
//     when it guessed wrong
//   - a load's or a multiply's result: ready after the memory stage, so the
//     instruction straight after that reads it waits one clock (every other
//     result is forwarded to the next instruction without a wait)
//   - a divide or remainder: 2 + 32 / DIV_BITS clocks in execute (34 or 18);
//     with DIV_EARLY, 3 + n / DIV_BITS, n the quotient's bits that can be
//     other than 0 (the dividend's bits less the divisor's, plus one; 32 for a
//     divide by 0; n rounded up to a multiple of DIV_BITS)
// No interrupts, no exceptions, no privileged state: the geometry needs none.
// The branch target buffer: 2^BTB_BITS entries (a block RAM, read with the
// instruction), each a branch's or a jump's address (its tag), its last
// target and a two-bit counter; a branch is guessed taken when its counter is
// 2 or 3, a jump (JALR, a return, too) always, to its last target. Execute
// checks each guess and corrects it. Code is fetched within 2^CODE_BITS bytes
// (the targets kept are that wide).
// CSRs: cycle and instret (and their high halves) read; writes ignored.
// Anything else (ECALL, EBREAK, an unknown opcode, a misaligned access) raises
// `illegal` for a clock and is otherwise a no-op.
//
// The instruction port: i_addr every clock (the next fetch); i_rdata the word
// at the address of the previous clock edge when i_valid (else the fetch is
// repeated). A synchronous block RAM is always valid; a cache may hold off.
// The data port: a request (d_req, d_we, d_be, d_addr, d_wdata) in the clock
// before the edge that takes it; the load data (d_rdata) in the clock after,
// unless d_wait, which holds the pipeline until it falls.
//
// SPDX-License-Identifier: MIT
//------------------------------------------------------------------------------

`default_nettype none

module gp_cpu #(
	parameter [31:0] RESET_PC = 32'h0,
	parameter int    DIV_BITS = 2,              // quotient bits a clock: 1 or 2
	parameter int    DIV_EARLY = 1,             // 1: skip the quotient's leading bits that must be 0
	parameter int    BTB_BITS = 8,              // the branch target buffer's entries, 2^BTB_BITS; 0: none
	parameter int    CODE_BITS = 18
) (
	input  wire         clk,
	input  wire         rst,

	output logic [31:0] i_addr,
	input  wire  [31:0] i_rdata,
	input  wire         i_valid,

	output logic        d_req,
	output logic        d_we,
	output logic  [3:0] d_be,
	output logic [31:0] d_addr,
	output logic [31:0] d_wdata,
	input  wire  [31:0] d_rdata,
	input  wire         d_wait,

	// each instruction as it leaves (simulation and debug)
	output logic        r_valid,
	output logic [31:0] r_pc,
	output logic [31:0] r_insn,
	output logic  [4:0] r_rd,                   // 0 when it writes no register
	output logic [31:0] r_wdata,
	output logic        illegal
);

	localparam [6:0] OP_LUI = 7'h37, OP_AUIPC = 7'h17, OP_JAL = 7'h6F, OP_JALR = 7'h67, OP_BR = 7'h63,
	                 OP_LD = 7'h03, OP_ST = 7'h23, OP_IMM = 7'h13, OP_OP = 7'h33, OP_FENCE = 7'h0F, OP_SYS = 7'h73;

	// ---- the stages' registers --------------------------------------------
	logic [31:0] pc_f;                          // fetch: the address whose word arrives this clock

	logic        d_v;                           // decode
	logic [31:0] d_pc, d_insn;
	logic        d_pt, d_hit;                   // the fetch's guess: taken, the entry found; its target, counter
	logic [31:0] d_ptgt;
	logic  [1:0] d_ctr;

	logic        e_v;                           // execute
	logic [31:0] e_pc, e_insn, e_imm, e_tgt, e_pc4, e_a, e_b;
	logic  [4:0] e_rd, e_rs1, e_rs2;
	logic  [2:0] e_f3;
	logic        e_pt, e_hit;
	logic [31:0] e_ptgt;
	logic  [1:0] e_ctr;
	logic        e_wr, e_alt, e_opimm, e_lui, e_auipc, e_jal, e_jalr, e_br, e_ld, e_st, e_alu, e_mul, e_div, e_csr,
	             e_bad;

	logic        m_v;                           // memory
	logic [31:0] m_pc, m_insn, m_alu;
	logic  [4:0] m_rd;
	logic  [2:0] m_f3;
	logic  [1:0] m_off;
	logic        m_wr, m_ld, m_mem, m_mul;
	logic [32:0] m_ma, m_mb;

	logic        w_v;                           // write-back
	logic [31:0] w_pc, w_insn, w_val;
	logic  [4:0] w_rd;
	logic        w_wr;

	logic [63:0] cyc, ins;

	// ---- holds and the redirect ---------------------------------------------
	logic mem_hold, ex_hold, id_hold, hazard, redirect, div_busy, div_done;
	logic [31:0] redirect_pc;

	assign mem_hold = m_v && m_mem && d_wait;
	assign ex_hold  = mem_hold || (e_v && e_div && !div_done);
	assign id_hold  = ex_hold || hazard;

	// ---- fetch ---------------------------------------------------------------
	// the branch target buffer, read with the instruction (its entry for pc_f arrives with pc_f's word)
	localparam int BB = BTB_BITS > 0 ? BTB_BITS : 1;
	localparam int TW = CODE_BITS - 2 - BB;     // the tag's width
	localparam int EW = 1 + TW + (CODE_BITS - 2) + 2;
	logic          f_pt, f_hit;
	logic   [31:0] f_ptgt;
	logic    [1:0] f_ctr;
	logic          bt_we;
	logic [BB-1:0] bt_wa;
	logic [EW-1:0] bt_wd, bt_q;
	generate if (BTB_BITS > 0) begin : g_btb
		logic [EW-1:0] btb [0:(1 << BB) - 1];
		initial for (int k = 0; k < (1 << BB); k++) btb[k] = '0;
		always_ff @(posedge clk) begin
			bt_q <= btb[i_addr[BB+1:2]];
			if (bt_we) btb[bt_wa] <= bt_wd;
		end
		// {valid, tag, target[CODE_BITS-1:2], counter}
		assign f_hit  = bt_q[EW-1] && bt_q[EW-2 -: TW] == pc_f[CODE_BITS-1 -: TW];
		assign f_ctr  = bt_q[1:0];
		assign f_ptgt = {pc_f[31:CODE_BITS], bt_q[CODE_BITS-1:2], 2'b00};
		assign f_pt   = f_hit && f_ctr[1];
	end else begin : g_nobtb
		assign bt_q = '0;
		assign f_hit = 1'b0; assign f_ctr = 2'd0; assign f_ptgt = 32'd0; assign f_pt = 1'b0;
	end endgenerate

	always_comb begin
		if (rst)                      i_addr = RESET_PC;
		else if (redirect)            i_addr = redirect_pc;
		else if (i_valid && !id_hold) i_addr = f_pt ? f_ptgt : pc_f + 32'd4;
		else                          i_addr = pc_f;
	end

	always_ff @(posedge clk) begin
		pc_f <= i_addr;
		if (rst) d_v <= 1'b0;
		else if (!id_hold) begin                // (a redirect never meets a hold: it kills what comes in)
			d_v    <= i_valid && !redirect;
			d_pc   <= pc_f;
			d_insn <= i_rdata;
			d_pt   <= f_pt;  d_hit <= f_hit;  d_ptgt <= f_ptgt;  d_ctr <= f_ctr;
		end
	end

	// ---- decode ----------------------------------------------------------------
	wire  [6:0] dop  = d_insn[6:0];
	wire  [4:0] drd  = d_insn[11:7], drs1 = d_insn[19:15], drs2 = d_insn[24:20];
	wire  [2:0] df3  = d_insn[14:12];
	wire  [6:0] df7  = d_insn[31:25];
	wire [31:0] imm_i = {{20{d_insn[31]}}, d_insn[31:20]};
	wire [31:0] imm_s = {{20{d_insn[31]}}, d_insn[31:25], d_insn[11:7]};
	wire [31:0] imm_b = {{19{d_insn[31]}}, d_insn[31], d_insn[7], d_insn[30:25], d_insn[11:8], 1'b0};
	wire [31:0] imm_u = {d_insn[31:12], 12'b0};
	wire [31:0] imm_j = {{11{d_insn[31]}}, d_insn[31], d_insn[19:12], d_insn[20], d_insn[30:21], 1'b0};

	logic        k_lui, k_auipc, k_jal, k_jalr, k_br, k_ld, k_st, k_imm, k_op, k_mul, k_div, k_csr, k_nop, k_ok,
	             use1, use2;
	logic [31:0] k_imm32;
	always_comb begin
		k_lui   = dop == OP_LUI;
		k_auipc = dop == OP_AUIPC;
		k_jal   = dop == OP_JAL;
		k_jalr  = dop == OP_JALR && df3 == 3'd0;
		k_br    = dop == OP_BR && df3 != 3'd2 && df3 != 3'd3;
		k_ld    = dop == OP_LD && (df3 == 3'd0 || df3 == 3'd1 || df3 == 3'd2 || df3 == 3'd4 || df3 == 3'd5);
		k_st    = dop == OP_ST && df3 <= 3'd2;
		k_imm   = dop == OP_IMM && (df3 == 3'd1 ? df7 == 7'h00 : df3 == 3'd5 ? (df7 == 7'h00 || df7 == 7'h20) : 1'b1);
		k_op    = dop == OP_OP && (df7 == 7'h00 || (df7 == 7'h20 && (df3 == 3'd0 || df3 == 3'd5)));
		k_mul   = dop == OP_OP && df7 == 7'h01 && !df3[2];
		k_div   = dop == OP_OP && df7 == 7'h01 && df3[2];
		k_csr   = dop == OP_SYS && df3 != 3'd0 && df3 != 3'd4;
		k_nop   = dop == OP_FENCE;
		k_ok    = k_lui || k_auipc || k_jal || k_jalr || k_br || k_ld || k_st || k_imm || k_op || k_mul || k_div ||
		          k_csr || k_nop;
		use1    = dop == OP_IMM || dop == OP_LD || dop == OP_JALR || dop == OP_OP || dop == OP_ST || dop == OP_BR;
		use2    = dop == OP_OP || dop == OP_ST || dop == OP_BR;
		case (1'b1)
			k_st:            k_imm32 = imm_s;
			k_br:            k_imm32 = imm_b;
			k_lui, k_auipc:  k_imm32 = imm_u;
			k_jal:           k_imm32 = imm_j;
			default:         k_imm32 = imm_i;
		endcase
	end

	// a load's or a multiply's result read by the instruction straight after it: one clock's wait
	assign hazard = d_v && e_v && (e_ld || e_mul) && e_rd != 5'd0 &&
	                ((use1 && drs1 == e_rd) || (use2 && drs2 == e_rd));

	// the register file: two copies (a read port each), read as the instruction comes in from the fetch (its word's
	// register fields the address; while decode holds, its own, every clock), so the values are there in decode.
	// Passed straight through: the write-back stage's result (written at the next edge) and the write made at the
	// edge the read was taken at (the RAM gives the word from before it)
	wire        w_we = w_v && w_wr;
	wire  [4:0] ra1 = id_hold ? d_insn[19:15] : i_rdata[19:15];
	wire  [4:0] ra2 = id_hold ? d_insn[24:20] : i_rdata[24:20];
	logic [31:0] rf1 [0:31], rf2 [0:31];
	logic [31:0] rq1, rq2, lw_val;
	logic  [4:0] lw_rd;
	logic        lw_we;
	always_ff @(posedge clk) begin
		if (w_we) begin
			rf1[w_rd] <= w_val;
			rf2[w_rd] <= w_val;
		end
		rq1    <= rf1[ra1];
		rq2    <= rf2[ra2];
		lw_we  <= w_we;
		lw_rd  <= w_rd;
		lw_val <= w_val;
	end
	wire [31:0] rv1 = drs1 == 5'd0 ? 32'd0 : (w_we && w_rd == drs1) ? w_val : (lw_we && lw_rd == drs1) ? lw_val : rq1;
	wire [31:0] rv2 = drs2 == 5'd0 ? 32'd0 : (w_we && w_rd == drs2) ? w_val : (lw_we && lw_rd == drs2) ? lw_val : rq2;

	// ---- execute ----------------------------------------------------------------
	wire m_we = m_v && m_wr;
	function automatic [31:0] fwd(input [4:0] rs, input [31:0] v);
		if (rs == 5'd0)                fwd = 32'd0;
		else if (m_we && m_rd == rs)   fwd = m_alu;
		else if (w_we && w_rd == rs)   fwd = w_val;
		else                           fwd = v;
	endfunction
	wire [31:0] opa = fwd(e_rs1, e_a);
	wire [31:0] opb = fwd(e_rs2, e_b);
	wire [31:0] alu_b = e_opimm ? e_imm : opb;
	wire  [4:0] sh = alu_b[4:0];

	logic [31:0] alu;
	always_comb begin
		case (e_f3)
			3'd0: alu = (e_alt && !e_opimm) ? opa - alu_b : opa + alu_b;
			3'd1: alu = opa << sh;
			3'd2: alu = {31'd0, $signed(opa) < $signed(alu_b)};
			3'd3: alu = {31'd0, opa < alu_b};
			3'd4: alu = opa ^ alu_b;
			3'd5: alu = e_alt ? 32'($signed(opa) >>> sh) : opa >> sh;
			3'd6: alu = opa | alu_b;
			default: alu = opa & alu_b;
		endcase
	end

	logic taken;
	always_comb begin
		case (e_f3)
			3'd0: taken = opa == opb;
			3'd1: taken = opa != opb;
			3'd4: taken = $signed(opa) < $signed(opb);
			3'd5: taken = $signed(opa) >= $signed(opb);
			3'd6: taken = opa < opb;
			default: taken = opa >= opb;
		endcase
	end
	wire [31:0] jalr_tgt = (opa + e_imm) & ~32'd1;
	wire        e_go  = e_jal || e_jalr || (e_br && taken);           // where it really goes
	wire [31:0] e_to  = e_jalr ? jalr_tgt : e_tgt;
	assign redirect    = e_v && !ex_hold && (e_go != e_pt || (e_go && e_to != e_ptgt));
	assign redirect_pc = e_go ? e_to : e_pc4;

	// the buffer's update: a taken branch or a jump kept (a jump's counter 3); a branch's counter moved
	wire [1:0] ctr_up = !e_hit ? 2'd2 : (taken ? (e_ctr == 2'd3 ? 2'd3 : e_ctr + 2'd1)
	                                           : (e_ctr == 2'd0 ? 2'd0 : e_ctr - 2'd1));
	always_comb begin
		bt_we = BTB_BITS > 0 && e_v && !ex_hold && (e_jal || e_jalr || (e_br && (taken || e_hit)));
		bt_wa = e_pc[BB+1:2];
		bt_wd = {1'b1, e_pc[CODE_BITS-1 -: TW], (e_go ? e_to[CODE_BITS-1:2] : e_ptgt[CODE_BITS-1:2]),
		         e_br ? ctr_up : 2'd3};
	end

	// the data port: the address from execute, so that a block RAM's address register takes it
	wire [31:0] ea = opa + e_imm;
	assign d_req   = e_v && (e_ld || e_st) && !mem_hold;
	assign d_we    = e_st;
	assign d_addr  = ea;
	always_comb begin
		case (e_f3[1:0])
			2'd0:    begin d_be = 4'b0001 << ea[1:0]; d_wdata = {4{opb[7:0]}}; end
			2'd1:    begin d_be = ea[1] ? 4'b1100 : 4'b0011; d_wdata = {2{opb[15:0]}}; end
			default: begin d_be = 4'b1111; d_wdata = opb; end
		endcase
	end
	wire misaligned = (e_ld || e_st) && ((e_f3[1:0] == 2'd1 && ea[0]) || (e_f3[1:0] == 2'd2 && ea[1:0] != 2'd0));

	// the divider: a clock to start (the operands made positive), with DIV_EARLY a clock to skip what it can, the steps
	// (DIV_BITS quotient bits each), a clock to finish
	logic  [5:0] dv_cnt;
	logic [31:0] dv_q, dv_d;
	logic [32:0] dv_r;
	logic        dv_negq, dv_negr, dv_prep;
	wire         dv_signed = !e_f3[0];
	assign div_done = div_busy && !dv_prep && dv_cnt == 6'd0;

	// the skip: the quotient has at most n bits (the dividend's top 32 - n bits are below the divisor, so the first
	// 32 - n steps would only shift them into the remainder): start from there
	function automatic [5:0] clz32(input [31:0] v);
		clz32 = 6'd32;
		for (int k = 0; k < 32; k++) if (v[k]) clz32 = 6'(31 - k);
	endfunction
	wire  [5:0] dv_za = clz32(dv_q), dv_zd = clz32(dv_d);
	wire  [5:0] dv_n0 = dv_d == 32'd0 ? 6'd32 : (dv_za <= dv_zd ? dv_zd - dv_za + 6'd1 : 6'd0);
	wire  [5:0] dv_n  = DIV_BITS == 2 ? ((dv_n0 + 6'd1) & 6'b111110) : dv_n0;

	// a step: the remainder (always below the divisor, so 32 bits) shifted left with the dividend's next bit; the
	// divisor taken off when it fits, the quotient's bit 1 then
	logic [31:0] q_n;
	logic [32:0] r_n;
	logic [33:0] dv_s, dv_t;
	always_comb begin
		q_n = dv_q; r_n = dv_r; dv_s = 34'd0; dv_t = 34'd0;
		for (int k = 0; k < DIV_BITS; k++) begin
			dv_s = {r_n, q_n[31]};
			dv_t = dv_s - {2'b0, dv_d};
			r_n  = dv_t[33] ? dv_s[32:0] : dv_t[32:0];
			q_n  = {q_n[30:0], !dv_t[33]};
		end
	end
	wire [31:0] dv_res = e_f3[1] ? (dv_negr ? -dv_r[31:0] : dv_r[31:0]) : (dv_negq ? -dv_q : dv_q);

	always_ff @(posedge clk) begin
		if (rst) div_busy <= 1'b0;
		else if (e_v && e_div && !div_busy) begin
			div_busy <= 1'b1;
			dv_prep  <= DIV_EARLY != 0;
			dv_cnt   <= 6'(32 / DIV_BITS);
			dv_q     <= (dv_signed && opa[31]) ? -opa : opa;
			dv_d     <= (dv_signed && opb[31]) ? -opb : opb;
			dv_r     <= 33'd0;
			dv_negq  <= dv_signed && (opa[31] ^ opb[31]) && opb != 32'd0;
			dv_negr  <= dv_signed && opa[31];
		end else if (div_busy && dv_prep) begin
			dv_prep <= 1'b0;
			dv_cnt  <= DIV_BITS == 2 ? dv_n >> 1 : dv_n;
			dv_r    <= {1'b0, dv_q >> dv_n};
			dv_q    <= dv_q << (6'd32 - dv_n);
		end else if (div_busy && dv_cnt != 6'd0) begin
			dv_cnt <= dv_cnt - 6'd1;
			dv_q   <= q_n;
			dv_r   <= r_n;
		end else if (div_done && !mem_hold) div_busy <= 1'b0;
	end

	logic [31:0] csr_v;
	always_comb begin
		case (e_insn[31:20])
			12'hC00, 12'hB00: csr_v = cyc[31:0];
			12'hC80, 12'hB80: csr_v = cyc[63:32];
			12'hC02, 12'hB02: csr_v = ins[31:0];
			12'hC82, 12'hB82: csr_v = ins[63:32];
			default:          csr_v = 32'd0;
		endcase
	end

	logic [31:0] ex_res;
	always_comb begin
		case (1'b1)
			e_lui:         ex_res = e_imm;
			e_auipc:       ex_res = e_tgt;
			e_jal, e_jalr: ex_res = e_pc4;
			e_div:         ex_res = dv_res;
			e_csr:         ex_res = csr_v;
			default:       ex_res = alu;
		endcase
	end

	always_ff @(posedge clk) begin
		if (rst || redirect) e_v <= 1'b0;
		else if (!ex_hold) begin
			e_v    <= d_v && !hazard;
			e_pc   <= d_pc;  e_insn <= d_insn;
			e_pt   <= d_pt;  e_hit <= d_hit;  e_ptgt <= d_ptgt;  e_ctr <= d_ctr;
			e_imm  <= k_imm32;
			e_tgt  <= d_pc + k_imm32;
			e_pc4  <= d_pc + 32'd4;
			e_a    <= rv1;   e_b <= rv2;
			e_rd   <= drd;   e_rs1 <= drs1; e_rs2 <= drs2;
			e_f3   <= df3;
			e_alt  <= d_insn[30];
			e_opimm <= dop == OP_IMM;
			e_wr   <= (k_lui || k_auipc || k_jal || k_jalr || k_ld || k_imm || k_op || k_mul || k_div || k_csr) &&
			          drd != 5'd0;
			e_lui  <= k_lui;  e_auipc <= k_auipc; e_jal <= k_jal; e_jalr <= k_jalr; e_br <= k_br;
			e_ld   <= k_ld;   e_st <= k_st;  e_alu <= k_imm || k_op; e_mul <= k_mul; e_div <= k_div;
			e_csr  <= k_csr;  e_bad <= !k_ok;
		end else begin
			// held: keep what the forwarding gives now, as the stages ahead move on
			e_a <= opa;
			e_b <= opb;
		end
	end

	// ---- memory -----------------------------------------------------------------
	always_ff @(posedge clk) begin
		if (rst) m_v <= 1'b0;
		else if (!mem_hold) begin
			m_v    <= e_v && !ex_hold;
			m_pc   <= e_pc;  m_insn <= e_insn;
			m_alu  <= ex_res;
			m_rd   <= e_rd;  m_f3 <= e_f3; m_off <= ea[1:0];
			m_wr   <= e_wr;  m_ld <= e_ld; m_mem <= e_ld || e_st; m_mul <= e_mul;
			m_ma   <= {(e_f3[1:0] == 2'd1 || e_f3[1:0] == 2'd2) && opa[31], opa};
			m_mb   <= {e_f3[1:0] == 2'd1 && opb[31], opb};
		end
	end
	assign illegal = e_v && !ex_hold && (e_bad || misaligned);

	wire signed [65:0] prod = $signed(m_ma) * $signed(m_mb);
	wire [31:0] mul_res = m_f3[1:0] == 2'd0 ? prod[31:0] : prod[63:32];
	wire [31:0] ld_w = d_rdata >> {m_off, 3'b000};
	logic [31:0] ld_res;
	always_comb begin
		case (m_f3)
			3'd0:    ld_res = {{24{ld_w[7]}}, ld_w[7:0]};
			3'd1:    ld_res = {{16{ld_w[15]}}, ld_w[15:0]};
			3'd4:    ld_res = {24'd0, ld_w[7:0]};
			3'd5:    ld_res = {16'd0, ld_w[15:0]};
			default: ld_res = ld_w;
		endcase
	end

	// ---- write-back -------------------------------------------------------------
	always_ff @(posedge clk) begin
		if (rst) w_v <= 1'b0;
		else begin
			w_v    <= m_v && !mem_hold;
			w_pc   <= m_pc; w_insn <= m_insn;
			w_rd   <= m_rd; w_wr <= m_wr;
			w_val  <= m_ld ? ld_res : m_mul ? mul_res : m_alu;
		end
	end

	always_ff @(posedge clk) begin
		if (rst) begin cyc <= 64'd0; ins <= 64'd0; end
		else begin cyc <= cyc + 64'd1; ins <= ins + {63'd0, w_v}; end
	end

	assign r_valid = w_v;
	assign r_pc    = w_pc;
	assign r_insn  = w_insn;
	assign r_rd    = w_we ? w_rd : 5'd0;
	assign r_wdata = w_val;

endmodule

`default_nettype wire
