//
// Atari 7800 for Analogue Pocket - APF top level
//
// Instantiated by the real top-level: apf_top.
//
// Port list and APF plumbing come from Analogue's core template. The system
// itself is the MiSTer Atari7800 core, wrapped by atari7800_pocket.sv.
//

`default_nettype none

module core_top (

//
// physical connections
//

///////////////////////////////////////////////////
// clock inputs 74.25mhz. not phase aligned, so treat these domains as asynchronous

input   wire            clk_74a, // mainclk1
input   wire            clk_74b, // mainclk1 

///////////////////////////////////////////////////
// cartridge interface
// switches between 3.3v and 5v mechanically
// output enable for multibit translators controlled by pic32

// GBA AD[15:8]
inout   wire    [7:0]   cart_tran_bank2,
output  wire            cart_tran_bank2_dir,

// GBA AD[7:0]
inout   wire    [7:0]   cart_tran_bank3,
output  wire            cart_tran_bank3_dir,

// GBA A[23:16]
inout   wire    [7:0]   cart_tran_bank1,
output  wire            cart_tran_bank1_dir,

// GBA [7] PHI#
// GBA [6] WR#
// GBA [5] RD#
// GBA [4] CS1#/CS#
//     [3:0] unwired
inout   wire    [7:4]   cart_tran_bank0,
output  wire            cart_tran_bank0_dir,

// GBA CS2#/RES#
inout   wire            cart_tran_pin30,
output  wire            cart_tran_pin30_dir,
// when GBC cart is inserted, this signal when low or weak will pull GBC /RES low with a special circuit
// the goal is that when unconfigured, the FPGA weak pullups won't interfere.
// thus, if GBC cart is inserted, FPGA must drive this high in order to let the level translators
// and general IO drive this pin.
output  wire            cart_pin30_pwroff_reset,

// GBA IRQ/DRQ
inout   wire            cart_tran_pin31,
output  wire            cart_tran_pin31_dir,

// infrared
input   wire            port_ir_rx,
output  wire            port_ir_tx,
output  wire            port_ir_rx_disable, 

// GBA link port
inout   wire            port_tran_si,
output  wire            port_tran_si_dir,
inout   wire            port_tran_so,
output  wire            port_tran_so_dir,
inout   wire            port_tran_sck,
output  wire            port_tran_sck_dir,
inout   wire            port_tran_sd,
output  wire            port_tran_sd_dir,
 
///////////////////////////////////////////////////
// cellular psram 0 and 1, two chips (64mbit x2 dual die per chip)

output  wire    [21:16] cram0_a,
inout   wire    [15:0]  cram0_dq,
input   wire            cram0_wait,
output  wire            cram0_clk,
output  wire            cram0_adv_n,
output  wire            cram0_cre,
output  wire            cram0_ce0_n,
output  wire            cram0_ce1_n,
output  wire            cram0_oe_n,
output  wire            cram0_we_n,
output  wire            cram0_ub_n,
output  wire            cram0_lb_n,

output  wire    [21:16] cram1_a,
inout   wire    [15:0]  cram1_dq,
input   wire            cram1_wait,
output  wire            cram1_clk,
output  wire            cram1_adv_n,
output  wire            cram1_cre,
output  wire            cram1_ce0_n,
output  wire            cram1_ce1_n,
output  wire            cram1_oe_n,
output  wire            cram1_we_n,
output  wire            cram1_ub_n,
output  wire            cram1_lb_n,

///////////////////////////////////////////////////
// sdram, 512mbit 16bit

output  wire    [12:0]  dram_a,
output  wire    [1:0]   dram_ba,
inout   wire    [15:0]  dram_dq,
output  wire    [1:0]   dram_dqm,
output  wire            dram_clk,
output  wire            dram_cke,
output  wire            dram_ras_n,
output  wire            dram_cas_n,
output  wire            dram_we_n,

///////////////////////////////////////////////////
// sram, AS6C2016-55: 2 Mbit as 128K x 16, 55 ns

output  wire    [16:0]  sram_a,
inout   wire    [15:0]  sram_dq,
output  wire            sram_oe_n,
output  wire            sram_we_n,
output  wire            sram_ub_n,
output  wire            sram_lb_n,

///////////////////////////////////////////////////
// vblank driven by dock for sync in a certain mode

input   wire            vblank,

///////////////////////////////////////////////////
// i/o to 6515D breakout usb uart

output  wire            dbg_tx,
input   wire            dbg_rx,

///////////////////////////////////////////////////
// i/o pads near jtag connector user can solder to

output  wire            user1,
input   wire            user2,

///////////////////////////////////////////////////
// RFU internal i2c bus 

inout   wire            aux_sda,
output  wire            aux_scl,

///////////////////////////////////////////////////
// RFU, do not use
output  wire            vpll_feed,


//
// logical connections
//

///////////////////////////////////////////////////
// video, audio output to scaler
output  wire    [23:0]  video_rgb,
output  wire            video_rgb_clock,
output  wire            video_rgb_clock_90,
output  wire            video_de,
output  wire            video_skip,
output  wire            video_vs,
output  wire            video_hs,
    
output  wire            audio_mclk,
input   wire            audio_adc,
output  wire            audio_dac,
output  wire            audio_lrck,

///////////////////////////////////////////////////
// bridge bus connection
// synchronous to clk_74a
output  wire            bridge_endian_little,
input   wire    [31:0]  bridge_addr,
input   wire            bridge_rd,
output  reg     [31:0]  bridge_rd_data,
input   wire            bridge_wr,
input   wire    [31:0]  bridge_wr_data,

///////////////////////////////////////////////////
// controller data
// 
// key bitmap:
//   [0]    dpad_up
//   [1]    dpad_down
//   [2]    dpad_left
//   [3]    dpad_right
//   [4]    face_a
//   [5]    face_b
//   [6]    face_x
//   [7]    face_y
//   [8]    trig_l1
//   [9]    trig_r1
//   [10]   trig_l2
//   [11]   trig_r2
//   [12]   trig_l3
//   [13]   trig_r3
//   [14]   face_select
//   [15]   face_start
//   [31:28] type
// joy values - unsigned
//   [ 7: 0] lstick_x
//   [15: 8] lstick_y
//   [23:16] rstick_x
//   [31:24] rstick_y
// trigger values - unsigned
//   [ 7: 0] ltrig
//   [15: 8] rtrig
//
input   wire    [31:0]  cont1_key,
input   wire    [31:0]  cont2_key,
input   wire    [31:0]  cont3_key,
input   wire    [31:0]  cont4_key,
input   wire    [31:0]  cont1_joy,
input   wire    [31:0]  cont2_joy,
input   wire    [31:0]  cont3_joy,
input   wire    [31:0]  cont4_joy,
input   wire    [15:0]  cont1_trig,
input   wire    [15:0]  cont2_trig,
input   wire    [15:0]  cont3_trig,
input   wire    [15:0]  cont4_trig
    
);

// not using the IR port, so turn off both the LED, and
// disable the receive circuit to save power
assign port_ir_tx = 0;
assign port_ir_rx_disable = 1;

// bridge endianness
assign bridge_endian_little = 0;

// cart is unused, so set all level translators accordingly
// directions are 0:IN, 1:OUT
assign cart_tran_bank3 = 8'hzz;
assign cart_tran_bank3_dir = 1'b0;
assign cart_tran_bank2 = 8'hzz;
assign cart_tran_bank2_dir = 1'b0;
assign cart_tran_bank1 = 8'hzz;
assign cart_tran_bank1_dir = 1'b0;
wire fn_txd, fn_tx_en;  // the FujiNet's serial TX (below)
// A FujiNet swap's cartridge load and console restart (atari7800_pocket.sv,
// fujinet_loader.sv), clk_sys registers
wire        fn_ld_dl, fn_ld_wr, fn_restart;
wire        fn_sel;     // the swap's load selected (below, with the loader's registers)
wire [24:0] fn_ld_addr;
wire  [7:0] fn_ld_dout;
// Bank 0 is an output, held high, as the template leaves it. Bit 4
// (cartridge pin 5, GBA /CS) is also the FujiNet's TX while a FujiNet
// program runs (below); idle, a UART line is high too.
assign cart_tran_bank0 = {3'b111, fn_tx_en ? fn_txd : 1'b1};
assign cart_tran_bank0_dir = 1'b1;
assign cart_tran_pin30 = 1'b0;      // reset or cs2, we let the hw control it by itself
assign cart_tran_pin30_dir = 1'bz;
assign cart_pin30_pwroff_reset = 1'b0;  // hardware can control this
assign cart_tran_pin31 = 1'bz;      // input
assign cart_tran_pin31_dir = 1'b0;  // input

// FujiNet (atari7800_pocket.sv, fujinet_mailbox.sv): a FujiNet program
// talks to a FujiNet device over a 115,200 baud serial line, on the link
// port (TX on SO, RX on SI) or in the cartridge slot (TX on pin 5, RX on
// pin 31). TX goes out on both; the mailbox listens to the one that
// answers. SO is driven only while such a program is loaded; otherwise the
// link port stays as the template leaves it (cartridge pin 5 is the
// template's output, held high, either way).
assign port_tran_so = fn_tx_en ? fn_txd : 1'bz;
assign port_tran_so_dir = fn_tx_en;
assign port_tran_si = 1'bz;
assign port_tran_si_dir = 1'b0;     // SI is input only
assign port_tran_sck = 1'bz;
assign port_tran_sck_dir = 1'b0;    // clock direction can change
assign port_tran_sd = 1'bz;
assign port_tran_sd_dir = 1'b0;     // SD is input and not used

// tie off the rest of the pins we are not using
`ifndef POCKET_BUPCHIP
// (POCKET_BUPCHIP: cram0 holds the BupChip's assets, driven by
// atari7800_pocket's psram.sv; cram1 stays unused.)
assign cram0_a = 'h0;
assign cram0_dq = {16{1'bZ}};
assign cram0_clk = 0;
assign cram0_adv_n = 1;
assign cram0_cre = 0;
assign cram0_ce0_n = 1;
assign cram0_ce1_n = 1;
assign cram0_oe_n = 1;
assign cram0_we_n = 1;
assign cram0_ub_n = 1;
assign cram0_lb_n = 1;
`endif

assign cram1_a = 'h0;
assign cram1_dq = {16{1'bZ}};
assign cram1_clk = 0;
assign cram1_adv_n = 1;
assign cram1_cre = 0;
assign cram1_ce0_n = 1;
assign cram1_ce1_n = 1;
assign cram1_oe_n = 1;
assign cram1_we_n = 1;
assign cram1_ub_n = 1;
assign cram1_lb_n = 1;


// The SRAM is driven by atari7800_pocket (sram_ctrl in POCKET_SRAM builds).

assign dbg_tx = 1'bZ;
assign user1 = 1'bZ;
assign aux_scl = 1'bZ;
assign vpll_feed = 1'bZ;




////////////////////////////////////////////////////////////////////////////////
// Clocks
//
// clk_sys is the 7800's 14.318181 MHz master crystal. MARIA divides it for
// the CPU and hands the TIA a 7.16 MHz (2x colour clock) enable; that ratio
// is what puts TIA audio at the right pitch, so nothing here may run the
// system from any other clock. clk_arm, from the same VCO, runs only the
// BupChip (POCKET_BUPCHIP): 2 x clk_sys, or VCO/18 (38.18 MHz) with DARIA
// (POCKET_DARIA; pll/pll_core.v).
////////////////////////////////////////////////////////////////////////////////

    wire    clk_sys;
    wire    clk_sdram;
    wire    clk_sys_90;
    wire    clk_arm;
    wire    pll_core_locked;
    wire    pll_core_locked_s;

    wire    [63:0]  reconfig_to_pll, reconfig_from_pll;
    reg             pll_busy;               // core held in reset across a retune

pll_core pll (
    .refclk     ( clk_74a ),
    .rst        ( 1'b0 ),
    .outclk_0   ( clk_sys ),
    .outclk_1   ( clk_sdram ),
    .outclk_2   ( clk_sys_90 ),
    .outclk_3   ( clk_arm ),
    .locked     ( pll_core_locked ),
    .reconfig_to_pll   ( reconfig_to_pll ),
    .reconfig_from_pll ( reconfig_from_pll )
);

synch_3 s01(pll_core_locked, pll_core_locked_s, clk_74a);


////////////////////////////////////////////////////////////////////////////////
// Bridge
////////////////////////////////////////////////////////////////////////////////

// Bridge address map
//   0x00000000  cartridge image (data slot 0)       -> SDRAM via the loader
//   0x02000000  7800 BIOS       (data slot 1)       -> BIOS block RAM
//   0x04000000  HSC firmware    (data slot 4)       -> HSC ROM block RAM
//   0x06000000  Supercharger BIOS (data slot 5)     -> AR ROM block RAM
//   0x08000000  HSC firmware as hsc.a78 (data slot 6) -> HSC ROM block RAM
//   0x0A000000  BupChip firmware (data slot 7)      -> BupChip ROM block RAM
//                                                      (POCKET_BUPCHIP)
//   0x10000000  settings (interact.json)
//   0x20000000  high score cartridge RAM (save slot 2, 2 KiB)
//   0x30000000  SaveKey EEPROM RAM (save slot 3, 32 KiB)
//   0x40000000  FA2 cartridge flash (save slot 8, 256 bytes)
//   0xF8000000  APF command interface

localparam [15:0] SLOT_CART = 16'h0100;
localparam [15:0] SLOT_BIOS = 16'h0103;
localparam [15:0] SLOT_HSCFW = 16'h0106;
localparam [15:0] SLOT_ARFW = 16'h0107;
localparam [15:0] SLOT_HSCA78 = 16'h0108;
localparam [15:0] SLOT_BUPFW = 16'h0109;

// Settings. Written by the host from interact.json, clk_74a.
    reg             set_swap      = 1'b0;
    reg             set_ldiff_b   = 1'b1;
    reg             set_rdiff_b   = 1'b1;
    reg     [1:0]   set_region    = 2'd0;
    reg     [1:0]   set_palette   = 2'd0;
    reg     [1:0]   set_hsc       = 2'd0;
    reg             set_overscan  = 1'b0;
    reg             set_border    = 1'b0;
    reg             set_stereo    = 1'b0;
    reg             set_skip_bios = 1'b1;
    reg             set_blend     = 1'b0;
    reg             set_pokey_irq = 1'b0;
    reg     [1:0]   set_savekey   = 2'd0;
    reg     [1:0]   set_stmix     = 2'd0;   // stereo mix: none, 25%, 50%, 100%
    reg             set_clear_rnd = 1'b0;   // clear RAM to random values
    reg             set_decomb    = 1'b0;   // 2600 de-comb
    reg     [4:0]   set_bs        = 5'd0;   // 2600 bankswitching: 0 auto, else forced
    reg     [2:0]   set_port1     = 3'd0;   // 0 auto, 1 joystick, 2 paddles, 3 driving, 4 light gun
    reg     [2:0]   set_port2     = 3'd0;
    reg     [1:0]   set_turbo     = 2'd0;   // X / Y turbo: off, fast, medium, slow
    reg     [1:0]   set_atarivox  = 2'd2;   // AtariVox voice: off, quiet, normal, loud
    reg             set_composite = 1'b0;   // composite video (artifact colour)
    reg             set_artifact  = 1'b0;   // artifact colour on the sharp picture
    reg     [7:0]   menu_reset_cnt = 8'd0;

always @(posedge clk_74a) begin
    if (menu_reset_cnt != 0)
        menu_reset_cnt <= menu_reset_cnt - 1'b1;

    if (bridge_wr && bridge_addr[31:24] == 8'h10) begin
        case (bridge_addr[11:0])
            12'h200: menu_reset_cnt <= 8'hFF;
            12'h260: set_swap      <= bridge_wr_data[0];
            12'h264: set_ldiff_b   <= bridge_wr_data[0];
            12'h268: set_rdiff_b   <= bridge_wr_data[0];
            12'h26C: set_region    <= bridge_wr_data[1:0];
            12'h270: {set_artifact, set_composite, set_palette} <= bridge_wr_data[3:0];   // Palette: bit 2 Composite, bit 3 Artifact
            12'h274: set_hsc       <= bridge_wr_data[1:0];
            12'h278: set_overscan  <= bridge_wr_data[0];
            12'h27C: set_border    <= bridge_wr_data[0];
            12'h280: set_stereo    <= bridge_wr_data[0];
            12'h284: set_skip_bios <= bridge_wr_data[0];
            12'h288: set_blend     <= bridge_wr_data[0];
            12'h28C: set_pokey_irq <= bridge_wr_data[0];
            12'h290: set_savekey   <= bridge_wr_data[1:0];
            12'h294: set_stmix     <= bridge_wr_data[1:0];
            12'h298: set_clear_rnd <= bridge_wr_data[0];
            12'h29C: set_decomb    <= bridge_wr_data[0];
            12'h2A0: set_bs        <= bridge_wr_data[4:0];
`ifdef POCKET_NO_2600
            // the 7800-only menus offer no paddles, driving controller or
            // Booster Grip (2600 controllers): a value saved by an earlier
            // version is Auto, which still follows an A78 header asking for one
            12'h2A4: set_port1     <= bridge_wr_data[2:0] == 3'd2 || bridge_wr_data[2:0] == 3'd3 ||
                                      bridge_wr_data[2:0] >= 3'd6 ? 3'd0 : bridge_wr_data[2:0];
            12'h2A8: set_port2     <= bridge_wr_data[2:0] == 3'd2 || bridge_wr_data[2:0] == 3'd3 ||
                                      bridge_wr_data[2:0] >= 3'd5 ? 3'd0 : bridge_wr_data[2:0];
`else
            12'h2A4: set_port1     <= bridge_wr_data[2:0];
            12'h2A8: set_port2     <= bridge_wr_data[2:0];
`endif
            12'h2AC: set_turbo     <= bridge_wr_data[1:0];
            12'h2C4: set_atarivox  <= bridge_wr_data[1:0];
            // Combined menu entries (the Pocket takes at most 16): each
            // sets two of the settings above.
            12'h2B0: {set_rdiff_b, set_ldiff_b}   <= bridge_wr_data[1:0];
            12'h2B4: {set_overscan, set_border}   <= bridge_wr_data[1:0];
            12'h2B8: {set_stereo, set_stmix}      <= bridge_wr_data[2:0];
            12'h2BC: {set_decomb, set_blend}      <= bridge_wr_data[1:0];
            12'h2C0: {set_clear_rnd, set_pokey_irq} <= bridge_wr_data[1:0];
            default: ;
        endcase
    end
end

// High score cartridge RAM, bridge side: 512 words of 32 bits at
// 0x20000000. Writes go straight in.
//
// Reads follow the APF bridge's one-transaction lag: the host samples
// bridge_rd_data a few cycles into a read and pulses bridge_rd afterwards,
// and what it expects to sample is the word latched at the previous
// bridge_rd, for the previous address (core_bridge_cmd and agg23's
// data_unloader work the same way). Answering with the current address
// instead shifted every saved word by one: the .sav files came out rotated
// by four bytes, the HSC signature at $1002 moved, and the HSC firmware
// asked to be personalised again after every load.
// The latch lives in atari7800_pocket.sv (hsc_bridge_rd), where the
// simulation exercises it.
    wire    [31:0]  hsc_rd_latched;
wire hsc_sel = bridge_addr[31:24] == 8'h20;
wire hsc_wr  = bridge_wr && hsc_sel;

// SaveKey EEPROM RAM: 8192 words of 32 bits at 0x30000000, same scheme.
    wire    [31:0]  sk_rd_latched;
wire sk_sel = bridge_addr[31:24] == 8'h30;
wire sk_wr  = bridge_wr && sk_sel;

// FA2 cartridge flash (fa2.sav): 64 words of 32 bits at 0x40000000, same scheme.
    wire    [31:0]  fa2_rd_latched;
wire fa2_sel = bridge_addr[31:24] == 8'h40;
wire fa2_wr  = bridge_wr && fa2_sel;

// for bridge write data, we just broadcast it to all bus devices
// for bridge read data, we have to mux it
always @(*) begin
    casex(bridge_addr)
    default: begin
        bridge_rd_data <= 0;
    end
    32'h20xxxxxx: begin
        bridge_rd_data <= hsc_rd_latched;
    end
    32'h30xxxxxx: begin
        bridge_rd_data <= sk_rd_latched;
    end
    32'h40xxxxxx: begin
        bridge_rd_data <= fa2_rd_latched;
    end
    32'hF8xxxxxx: begin
        bridge_rd_data <= cmd_bridge_rd_data;
    end
    endcase
end


//
// host/target command handler
//
    wire            reset_n;                // driven by host commands, can be used as core-wide reset
    wire    [31:0]  cmd_bridge_rd_data;

// bridge host commands
// synchronous to clk_74a
    wire            status_boot_done = pll_core_locked_s;
    // Setup is done once, at the first lock: its rising edge makes
    // core_bridge_cmd send the host "ready to run" (0x0140) and wait for the
    // host's answer before any other target command. A region retune
    // (pll_region.v) unlocks the PLL and locks it again; following the lock,
    // this rose again mid-session, and the host does not answer a second
    // 0x0140, so every later target command waited for ever: the cartridge
    // name check (cart_name.sv) timed out on each load after a PAL/NTSC
    // change (3.0.0-test2 on a Pocket).
    reg             setup_done_r = 1'b0;
always @(posedge clk_74a) if (pll_core_locked_s) setup_done_r <= 1'b1;
    wire            status_setup_done = setup_done_r;
    wire            status_running = reset_n; // we are running as soon as reset_n goes high

    wire            dataslot_requestread;
    wire    [15:0]  dataslot_requestread_id;
    wire            dataslot_requestread_ack = 1;
    wire            dataslot_requestread_ok = 1;

    wire            dataslot_requestwrite;
    wire    [15:0]  dataslot_requestwrite_id;
    wire    [31:0]  dataslot_requestwrite_size;
    wire            dataslot_requestwrite_ack = 1;
    wire            dataslot_requestwrite_ok = 1;

    wire            dataslot_update;
    wire    [15:0]  dataslot_update_id;
    wire    [31:0]  dataslot_update_size;

    wire            dataslot_allcomplete;

    wire     [31:0] rtc_epoch_seconds;
    wire     [31:0] rtc_date_bcd;
    wire     [31:0] rtc_time_bcd;
    wire            rtc_valid;

    wire            savestate_supported = 1'b0;
    wire    [31:0]  savestate_addr = 32'd0;
    wire    [31:0]  savestate_size = 32'd0;
    wire    [31:0]  savestate_maxloadsize = 32'd0;

    wire            savestate_start;
    wire            savestate_start_ack = 1'b0;
    wire            savestate_start_busy = 1'b0;
    wire            savestate_start_ok = 1'b0;
    wire            savestate_start_err = 1'b0;

    wire            savestate_load;
    wire            savestate_load_ack = 1'b0;
    wire            savestate_load_busy = 1'b0;
    wire            savestate_load_ok = 1'b0;
    wire            savestate_load_err = 1'b0;

    wire            osnotify_inmenu;

// bridge target commands
// synchronous to clk_74a

    reg             target_dataslot_read = 1'b0;
    reg             target_dataslot_write = 1'b0;
    reg             target_dataslot_getfile = 1'b0;
    reg             target_dataslot_openfile = 1'b0;

    wire            target_dataslot_ack;
    wire            target_dataslot_done;
    wire    [2:0]   target_dataslot_err;

    reg     [15:0]  target_dataslot_id = 16'd0;
    reg     [31:0]  target_dataslot_slotoffset = 32'd0;
    reg     [31:0]  target_dataslot_bridgeaddr = 32'd0;
    reg     [31:0]  target_dataslot_length = 32'd0;

    wire    [31:0]  target_buffer_param_struct;
    wire    [31:0]  target_buffer_resp_struct;
    wire            target_rtr_pending;     // 0x0140 queued or unanswered (cart_name.sv waits)
    wire            target_rtr_gaveup;      // 0x0140 given up after 5 s (a load from the menu)

// bridge data slot access
// synchronous to clk_74a

    reg     [9:0]   datatable_addr = 10'd0;
    reg             datatable_wren = 1'b0;
    reg     [31:0]  datatable_data = 32'd0;
    wire    [31:0]  datatable_q;

core_bridge_cmd icb (

    .clk                ( clk_74a ),
    .reset_n            ( reset_n ),

    .bridge_endian_little   ( bridge_endian_little ),
    .bridge_addr            ( bridge_addr ),
    .bridge_rd              ( bridge_rd ),
    .bridge_rd_data         ( cmd_bridge_rd_data ),
    .bridge_wr              ( bridge_wr ),
    .bridge_wr_data         ( bridge_wr_data ),

    .status_boot_done       ( status_boot_done ),
    .status_setup_done      ( status_setup_done ),
    .status_running         ( status_running ),

    .dataslot_requestread       ( dataslot_requestread ),
    .dataslot_requestread_id    ( dataslot_requestread_id ),
    .dataslot_requestread_ack   ( dataslot_requestread_ack ),
    .dataslot_requestread_ok    ( dataslot_requestread_ok ),

    .dataslot_requestwrite      ( dataslot_requestwrite ),
    .dataslot_requestwrite_id   ( dataslot_requestwrite_id ),
    .dataslot_requestwrite_size ( dataslot_requestwrite_size ),
    .dataslot_requestwrite_ack  ( dataslot_requestwrite_ack ),
    .dataslot_requestwrite_ok   ( dataslot_requestwrite_ok ),

    .dataslot_update            ( dataslot_update ),
    .dataslot_update_id         ( dataslot_update_id ),
    .dataslot_update_size       ( dataslot_update_size ),

    .dataslot_allcomplete   ( dataslot_allcomplete ),

    .rtc_epoch_seconds      ( rtc_epoch_seconds ),
    .rtc_date_bcd           ( rtc_date_bcd ),
    .rtc_time_bcd           ( rtc_time_bcd ),
    .rtc_valid              ( rtc_valid ),

    .savestate_supported    ( savestate_supported ),
    .savestate_addr         ( savestate_addr ),
    .savestate_size         ( savestate_size ),
    .savestate_maxloadsize  ( savestate_maxloadsize ),

    .savestate_start        ( savestate_start ),
    .savestate_start_ack    ( savestate_start_ack ),
    .savestate_start_busy   ( savestate_start_busy ),
    .savestate_start_ok     ( savestate_start_ok ),
    .savestate_start_err    ( savestate_start_err ),

    .savestate_load         ( savestate_load ),
    .savestate_load_ack     ( savestate_load_ack ),
    .savestate_load_busy    ( savestate_load_busy ),
    .savestate_load_ok      ( savestate_load_ok ),
    .savestate_load_err     ( savestate_load_err ),

    .osnotify_inmenu        ( osnotify_inmenu ),

    .target_dataslot_read       ( target_dataslot_read ),
    .target_dataslot_write      ( target_dataslot_write ),
    .target_dataslot_getfile    ( target_dataslot_getfile ),
    .target_dataslot_openfile   ( target_dataslot_openfile ),

    .target_dataslot_ack        ( target_dataslot_ack ),
    .target_dataslot_done       ( target_dataslot_done ),
    .target_dataslot_err        ( target_dataslot_err ),

    .target_dataslot_id         ( target_dataslot_id ),
    .target_dataslot_slotoffset ( target_dataslot_slotoffset ),
    .target_dataslot_bridgeaddr ( target_dataslot_bridgeaddr ),
    .target_dataslot_length     ( target_dataslot_length ),

    .target_buffer_param_struct ( target_buffer_param_struct ),
    .target_buffer_resp_struct  ( target_buffer_resp_struct ),
    .target_rtr_pending         ( target_rtr_pending ),
    .target_rtr_gaveup          ( target_rtr_gaveup ),

    .datatable_addr         ( datatable_addr ),
    .datatable_wren         ( datatable_wren ),
    .datatable_data         ( datatable_data ),
    .datatable_q            ( datatable_q )

);


////////////////////////////////////////////////////////////////////////////////
// Loading
////////////////////////////////////////////////////////////////////////////////

// Which data slot is being written. The host announces each slot with
// requestwrite before streaming it, and signals allcomplete at the end.
    reg             is_downloading = 1'b0;
    reg     [15:0]  download_slot = 16'd0;

always @(posedge clk_74a) begin
    if (dataslot_requestwrite) begin
        is_downloading <= 1'b1;
        download_slot  <= dataslot_requestwrite_id;
    end else if (dataslot_allcomplete) begin
        is_downloading <= 1'b0;
    end
end

`ifdef POCKET_NO_2600
// The cartridge's file name (cart_name.sv): in the 7800-only build a
// headerless .s78 is an ACE cartridge, a headerless .bin a plain 7800 ROM. The console waits in reset for the
// answer (name_hold, into core_reset below).
    wire            name_getfile, name_hold, name_tog, name_s78, name_bin;
    wire    [47:0]  name_dbg;
    assign target_buffer_resp_struct = 32'h50000000;
cart_name #(.SLOT(16'h0100), .NAME_ADDR(32'h50000000)) cart_name (
    .clk             ( clk_74a ),
    .reset_n         ( reset_n ),
    .is_downloading  ( is_downloading ),
    .rtr_pending     ( target_rtr_pending ),
    .rtr_gaveup      ( target_rtr_gaveup ),
    .requestwrite    ( dataslot_requestwrite ),
    .requestwrite_id ( dataslot_requestwrite_id ),
    .bridge_wr       ( bridge_wr ),
    .bridge_addr     ( bridge_addr ),
    .bridge_wr_data  ( bridge_wr_data ),
    .dataslot_done   ( target_dataslot_done ),
    .dataslot_err    ( target_dataslot_err ),
    .getfile         ( name_getfile ),
    .hold            ( name_hold ),
    .tog             ( name_tog ),
    .s78             ( name_s78 ),
    .bin             ( name_bin ),
    .dbg             ( name_dbg )
);
always @(posedge clk_74a) begin
    target_dataslot_getfile <= name_getfile;
    target_dataslot_id      <= 16'h0100;
end
`endif

// Save slot sizes, constants: one shared file each for every cart. The HSC's
// is 2 KiB, always (see hsc_active in atari7800_pocket.sv). dt_sel rotates
// over the three save slots, one size field written per clk_74a.
    wire            hsc_active;
    reg             hsc_active_74a;
    reg     [1:0]   dt_sel = 2'd0;
always @(posedge clk_74a) begin
    hsc_active_74a <= hsc_active;
    datatable_wren <= 1'b1;
    dt_sel         <= dt_sel == 2'd2 ? 2'd0 : dt_sel + 2'd1;
    case (dt_sel)
    2'd0: begin
        datatable_addr <= 10'd2 * 2 + 1;   // data slot index 2 (HSC), size field
        datatable_data <= hsc_active_74a ? 32'd2048 : 32'd0;
    end
    2'd1: begin
        datatable_addr <= 10'd3 * 2 + 1;   // data slot index 3 (SaveKey), size field
        datatable_data <= 32'd32768;       // always, like the HSC: one shared file
    end
    default: begin
`ifdef POCKET_NO_2600
        // The 7800-only build has no FA2 slot (tools/variant_7800only.py)
        datatable_addr <= 10'd3 * 2 + 1;
        datatable_data <= 32'd32768;
`else
        datatable_addr <= 10'd8 * 2 + 1;   // data slot index 8 (FA2), size field
        datatable_data <= 32'd256;         // always: one shared fa2.sav
`endif
    end
    endcase
end

// The loader runs on clk_sdram and holds each byte's write strobe for four
// cycles: clk_sdram is exactly 4 x clk_sys and edge aligned, so every
// clk_sys consumer (header parser, BIOS RAM) sees exactly one write per byte,
// and the SDRAM controller sees a single rising edge.
    wire            ioctl_wr;
    wire    [27:0]  ioctl_addr;
    wire    [7:0]   ioctl_dout;

data_loader #(
    .ADDRESS_MASK_UPPER_4       ( 4'h0 ),
    .ADDRESS_SIZE               ( 28 ),
    .WRITE_MEM_CLOCK_DELAY      ( 10 ),
    .WRITE_MEM_EN_CYCLE_LENGTH  ( 4 ),
    .OUTPUT_WORD_SIZE           ( 1 )
) loader (
    .clk_74a                ( clk_74a ),
    .clk_memory             ( clk_sdram ),
    .bridge_wr              ( bridge_wr ),
    .bridge_endian_little   ( bridge_endian_little ),
    .bridge_addr            ( bridge_addr ),
    .bridge_wr_data         ( bridge_wr_data ),
    .write_en               ( ioctl_wr ),
    .write_addr             ( ioctl_addr ),
    .write_data             ( ioctl_dout )
);

// Register the loader's output on clk_sys before anything uses it. The
// loader changes strobe, address and data together on clk_sdram, and the
// strobe spans exactly one clk_sys edge, so this register sees each byte
// once, a cycle later. Without it, everything the bytes feed (header
// parser, 2600 mapper detection) had to settle within one clk_sdram period
// (17.5 ns) instead of one clk_sys period (69.8 ns): those crossings were
// all of the build's tightest setup paths.
// (The registers themselves are below, after the slot flags: a FujiNet
// swap's load is selected at their inputs.)
    reg             ioctl_wr_r = 1'b0;
    reg     [24:0]  ioctl_addr_r = 25'd0;
    reg     [7:0]   ioctl_dout_r = 8'd0;
`ifdef POCKET_BUPCHIP
// The BupChip takes its bytes by their own bridge address, not by the slot
// flags below: bits 27:25 tell the slots apart (data.json's addresses), and
// a slot's last bytes can still be in the loader when the host's next
// requestwrite or allcomplete moves the flags (bup_capture.sv, "Which bytes
// are the BupChip's").
    reg     [2:0]   ioctl_hi_r = 3'd0;
`endif

// Into clk_sys
    reg     [2:0]   dl_s, cart_s, bios_s, hscfw_s, arfw_s, bupfw_s, rst_s, mrst_s;
`ifdef POCKET_NO_2600
    reg     [2:0]   nhold_s = 3'd0;
`endif
    reg             cart_download = 1'b0;
    reg             bios_download = 1'b0;
    reg             hscfw_download = 1'b0;
    reg             arfw_download = 1'b0;
    reg             bupfw_download = 1'b0;
    reg             core_reset = 1'b1;

always @(posedge clk_sys) begin
    dl_s   <= {dl_s[1:0],   is_downloading};
    cart_s <= {cart_s[1:0], download_slot == SLOT_CART};
    bios_s <= {bios_s[1:0], download_slot == SLOT_BIOS};
    hscfw_s <= {hscfw_s[1:0], download_slot == SLOT_HSCFW || download_slot == SLOT_HSCA78};
    arfw_s <= {arfw_s[1:0], download_slot == SLOT_ARFW};
    bupfw_s <= {bupfw_s[1:0], download_slot == SLOT_BUPFW};
    rst_s  <= {rst_s[1:0],  reset_n};
    mrst_s <= {mrst_s[1:0], menu_reset_cnt != 0};

    cart_download <= (dl_s[2] & cart_s[2]) | fn_sel;   // fn_sel: a FujiNet swap's load (below)
    bios_download <= dl_s[2] & bios_s[2];
    hscfw_download <= dl_s[2] & hscfw_s[2];
    arfw_download <= dl_s[2] & arfw_s[2];
`ifdef POCKET_BUPCHIP
    bupfw_download <= dl_s[2] & bupfw_s[2];
`endif
`ifdef POCKET_NO_2600
    nhold_s <= {nhold_s[1:0], name_hold};
    core_reset    <= ~rst_s[2] | mrst_s[2] | fn_restart | nhold_s[2];
`else
    core_reset    <= ~rst_s[2] | mrst_s[2] | fn_restart;
`endif
end

// The loader's registers (above), and a FujiNet swap's load
// (fujinet_loader.sv, docs/FUJINET_GAME_LOADING.md 3.4) selected at their
// inputs, so that atari7800_pocket's load inputs stay registers, as
// cart_download (above) takes it too: fn_sel while a swap runs, until the
// bridge's next load sequence starts (dl_s[1], a clock before dl_s[2]:
// cart_download then falls for a clock between the two loads). With fn_sel
// low, which it is unless a swap runs, every one of these registers takes
// the bridge's value as before. A swap's bytes reach the core a clock after
// the loader sends them, its download flag with them.
assign fn_sel = fn_ld_dl & ~dl_s[1];
always @(posedge clk_sys) begin
    ioctl_wr_r   <= fn_sel ? fn_ld_wr   : ioctl_wr;
    ioctl_addr_r <= fn_sel ? fn_ld_addr : ioctl_addr[24:0];
    ioctl_dout_r <= fn_sel ? fn_ld_dout : ioctl_dout;
`ifdef POCKET_BUPCHIP
    ioctl_hi_r   <= fn_sel ? 3'd0       : ioctl_addr[27:25];
`endif
end

// Settings into clk_sys. They change rarely and only ever from the menu;
// a two stage synchroniser per bit is enough.
    reg     [38:0]  set_s1, set_s2;
always @(posedge clk_sys) begin
    set_s1 <= {set_artifact, set_composite, set_atarivox, set_turbo, set_port2, set_port1, set_bs, set_decomb, set_clear_rnd, set_stmix,
               set_swap, set_ldiff_b, set_rdiff_b, set_region, set_palette,
               set_hsc, set_overscan, set_border, set_stereo, set_skip_bios,
               set_blend, set_pokey_irq, set_savekey, 1'b0};
    set_s2 <= set_s1;
end


////////////////////////////////////////////////////////////////////////////////
// Controllers
////////////////////////////////////////////////////////////////////////////////

// Pocket key bitmap -> MiSTer joystick layout
//   0 R, 1 L, 2 D, 3 U, 4 Fire1, 5 Fire2, 6 Pause/B&W, 7 Select, 8 Reset,
//   9 A, 10 B, 11 X, 12 Y
function [15:0] map_joy;
    input [31:0] k;
    begin
        map_joy = 16'd0;
        map_joy[0] = k[3];              // right
        map_joy[1] = k[2];              // left
        map_joy[2] = k[1];              // down
        map_joy[3] = k[0];              // up
        // X and Y repeat their neighbours on the diamond: X (top) is a
        // second A (right), Y (left) a second B (bottom).
        map_joy[4] = k[4] | k[6];       // A / X: left button (fire 1)
        map_joy[5] = k[5] | k[7];       // B / Y: right button (fire 2)
        map_joy[6] = k[8];              // L: pause (7800) / colour-B&W (2600)
        map_joy[7] = k[14];             // select
        map_joy[8] = k[15];             // start -> reset switch
        // Raw face buttons, for the virtual paddles, driving controllers and
        // light gun (atari7800_pocket.sv): A or B fire, X slow, Y fast.
        map_joy[9]  = k[4];             // A
        map_joy[10] = k[5];             // B
        map_joy[11] = k[6];             // X
        map_joy[12] = k[7];             // Y
    end
endfunction

    reg     [15:0]  joy0_s1, joy0_s2, joy1_s1, joy1_s2;
    reg     [15:0]  joy2_s1, joy2_s2, joy3_s1, joy3_s2;
always @(posedge clk_sys) begin
    joy0_s1 <= map_joy(cont1_key);
    joy1_s1 <= map_joy(cont2_key);
    joy2_s1 <= map_joy(cont3_key);
    joy3_s1 <= map_joy(cont4_key);
    joy0_s2 <= joy0_s1;
    joy1_s2 <= joy1_s1;
    joy2_s2 <= joy2_s1;
    joy3_s2 <= joy3_s1;
end

// Analog sticks, {y, x}, unsigned with 128 at rest: the left sticks of all
// four controllers, and the right sticks of the first two (dual stick). A
// value torn by crossing clocks mid-change lasts one clk_sys cycle, and
// everything that reads them (a 1 kHz tick, direction thresholds a game
// polls far more slowly) shrugs that off.
    reg     [15:0]  ana0_s1, ana0_s2, ana1_s1, ana1_s2;
    reg     [15:0]  ana2_s1, ana2_s2, ana3_s1, ana3_s2;
    reg     [15:0]  anr0_s1, anr0_s2, anr1_s1, anr1_s2;
always @(posedge clk_sys) begin
    anr0_s1 <= cont1_joy[31:16];
    anr1_s1 <= cont2_joy[31:16];
    anr0_s2 <= anr0_s1;
    anr1_s2 <= anr1_s1;
    ana0_s1 <= cont1_joy[15:0];
    ana1_s1 <= cont2_joy[15:0];
    ana2_s1 <= cont3_joy[15:0];
    ana3_s1 <= cont4_joy[15:0];
    ana0_s2 <= ana0_s1;
    ana1_s2 <= ana1_s1;
    ana2_s2 <= ana2_s1;
    ana3_s2 <= ana3_s1;
end


////////////////////////////////////////////////////////////////////////////////
// System
////////////////////////////////////////////////////////////////////////////////

    wire    [7:0]   core_r, core_g, core_b;
    wire            core_hs, core_vs, core_hb, core_vb, core_ce;
    wire            core_tia_mode;
    wire            core_is_pal;
    wire            core_video_pal;
    wire    [15:0]  audio_l, audio_r;
    wire            dram_dqml, dram_dqmh;

atari7800_pocket atari (
    .clk_sys        ( clk_sys ),
    .clk_sdram      ( clk_sdram ),
`ifdef POCKET_BUPCHIP
    .clk_arm        ( clk_arm ),
`endif
    .pll_locked     ( pll_core_locked ),
    .pll_busy       ( pll_busy ),
    .reset_in       ( core_reset ),
`ifdef POCKET_NO_2600
    .cart_name_tog  ( name_tog ),        // clk_74a; atari7800_pocket syncs it
    .cart_name_s78  ( name_s78 ),
    .cart_name_bin  ( name_bin ),
    .cart_name_dbg  ( name_dbg ),
`endif

    // cart_download and ioctl_*_r carry a FujiNet swap's load as well as
    // the bridge's (above)
    .cart_download  ( cart_download ),
    .bios_download  ( bios_download ),
    .hscfw_download ( hscfw_download ),
    .arfw_download  ( arfw_download ),
`ifdef POCKET_BUPCHIP
    .bupfw_download ( bupfw_download ),
    .ioctl_wr_any   ( ioctl_wr_r ),
    .ioctl_hi       ( ioctl_hi_r ),
`endif
    .ioctl_wr       ( ioctl_wr_r & (cart_download | bios_download | hscfw_download | arfw_download | bupfw_download) ),
    .ioctl_addr     ( ioctl_addr_r ),
    .ioctl_dout     ( ioctl_dout_r ),

    .swap_joysticks ( set_s2[17] ),
    .diff_left_b    ( set_s2[16] ),
    .diff_right_b   ( set_s2[15] ),
    .region_setting ( set_s2[14:13] ),
    .palette_temp   ( set_s2[12:11] ),
    .hsc_setting    ( set_s2[10:9] ),
    .show_overscan  ( set_s2[8] ),
    .hide_border    ( set_s2[7] ),
    .stereo_tia     ( set_s2[6] ),
    .skip_bios      ( set_s2[5] ),
    .flicker_blend  ( set_s2[4] ),
    .pokey_irq      ( set_s2[3] ),
    .savekey_setting( set_s2[2:1] ),
    .fn_txd( fn_txd ),
    .fn_tx_en( fn_tx_en ),
    .fn_rxd_link( port_tran_si ),
    .fn_rxd_cart( cart_tran_pin31 ),
    .fn_ld_dl( fn_ld_dl ),
    .fn_ld_wr( fn_ld_wr ),
    .fn_ld_addr( fn_ld_addr ),
    .fn_ld_dout( fn_ld_dout ),
    .fn_restart( fn_restart ),
    .fn_host_dl( dl_s[1] ),
    .atarivox_setting( set_s2[36:35] ),
    .clear_random   ( set_s2[20] ),
    .decomb         ( set_s2[21] ),
    .composite      ( set_s2[37] ),
    .artifact       ( set_s2[38] ),
    .bs_override    ( set_s2[26:22] ),
    .port1_input    ( set_s2[29:27] ),
    .port2_input    ( set_s2[32:30] ),
    .turbo          ( set_s2[34:33] ),
    .pause_core     ( 1'b0 ),

    .joy0           ( joy0_s2 ),
    .joy1           ( joy1_s2 ),
    .joy2           ( joy2_s2 ),
    .joy3           ( joy3_s2 ),
    .analog0        ( ana0_s2 ),
    .analog1        ( ana1_s2 ),
    .analog2        ( ana2_s2 ),
    .analog3        ( ana3_s2 ),
    .analog0r       ( anr0_s2 ),
    .analog1r       ( anr1_s2 ),

    .R              ( core_r ),
    .G              ( core_g ),
    .B              ( core_b ),
    .HSync          ( core_hs ),
    .VSync          ( core_vs ),
    .HBlank         ( core_hb ),
    .VBlank         ( core_vb ),
    .ce_pix         ( core_ce ),
    .tia_mode_o     ( core_tia_mode ),
    .is_pal_o       ( core_is_pal ),
    .video_pal_o    ( core_video_pal ),

    .AUDIO_L        ( audio_l ),
    .AUDIO_R        ( audio_r ),

    .clk_74a        ( clk_74a ),
    .hsc_bridge_addr( bridge_addr[10:2] ),
    .hsc_bridge_wr  ( hsc_wr ),
    .hsc_bridge_rd  ( bridge_rd && hsc_sel ),
    .hsc_bridge_din ( bridge_wr_data ),
    .hsc_bridge_dout( hsc_rd_latched ),
    .hsc_active     ( hsc_active ),
    .sk_bridge_addr ( bridge_addr[14:2] ),
    .sk_bridge_wr   ( sk_wr ),
    .sk_bridge_rd   ( bridge_rd && sk_sel ),
    .sk_bridge_din  ( bridge_wr_data ),
    .sk_bridge_dout ( sk_rd_latched ),
    .fa2_bridge_addr( bridge_addr[7:2] ),
    .fa2_bridge_wr  ( fa2_wr ),
    .fa2_bridge_rd  ( bridge_rd && fa2_sel ),
    .fa2_bridge_din ( bridge_wr_data ),
    .fa2_bridge_dout( fa2_rd_latched ),

    .SDRAM_A        ( dram_a ),
    .SDRAM_BA       ( dram_ba ),
    .SDRAM_DQ       ( dram_dq ),
    .SDRAM_DQML     ( dram_dqml ),
    .SDRAM_DQMH     ( dram_dqmh ),
    .SDRAM_nWE      ( dram_we_n ),
    .SDRAM_nRAS     ( dram_ras_n ),
    .SDRAM_nCAS     ( dram_cas_n ),
    .SDRAM_CLK      ( dram_clk ),
    .SDRAM_CKE      ( dram_cke ),

`ifdef POCKET_BUPCHIP
    .cram0_a        ( cram0_a ),
    .cram0_dq       ( cram0_dq ),
    .cram0_wait     ( cram0_wait ),
    .cram0_clk      ( cram0_clk ),
    .cram0_adv_n    ( cram0_adv_n ),
    .cram0_cre      ( cram0_cre ),
    .cram0_ce0_n    ( cram0_ce0_n ),
    .cram0_ce1_n    ( cram0_ce1_n ),
    .cram0_oe_n     ( cram0_oe_n ),
    .cram0_we_n     ( cram0_we_n ),
    .cram0_ub_n     ( cram0_ub_n ),
    .cram0_lb_n     ( cram0_lb_n ),
`endif

    .SRAM_A         ( sram_a ),
    .SRAM_DQ        ( sram_dq ),
    .SRAM_OE_N      ( sram_oe_n ),
    .SRAM_WE_N      ( sram_we_n ),
    .SRAM_UB_N      ( sram_ub_n ),
    .SRAM_LB_N      ( sram_lb_n )
);

// MiSTer's SDRAM module routes DQM through A12/A11; the Pocket has real pins.
assign dram_dqm = {dram_dqmh, dram_dqml};


////////////////////////////////////////////////////////////////////////////////
// Video
//
// The core produces a pixel on each ce_pix of clk_sys: every other cycle for
// MARIA (7.16 MHz, 320 wide), every fourth for the TIA (3.58 MHz, 160 wide).
// The Pocket samples every clk_sys cycle and drops those marked skip.
//
// The scaler slot index is sent in rgb[23:13] on the first cycle after
// active video ends.
////////////////////////////////////////////////////////////////////////////////

    reg     [23:0]  vid_rgb;
    reg             vid_de, vid_skip, vid_vs, vid_hs;
    reg             de_prev, hs_prev, vs_prev;
    reg     [3:0]   hs_delay;

wire core_de = ~(core_hb | core_vb);

// Scaler slots (video.json). The height must match what MARIA or the TIA
// actually sends, or the Pocket shows the top of the frame and cuts the rest.
//        with border  no border  2600
//   NTSC      0 372x224  1 320x224  2 160x240
//   PAL       3 372x274  4 320x274  5 160x288
// Show Overscan (MARIA's full blanking window instead of vblank_ex; the
// TIA's window is unchanged), NTSC only:
//   NTSC      6 372x242  7 320x242
// The APF takes at most 8 scaler modes, so there is no PAL overscan mode;
// atari7800_pocket.sv ignores Show Overscan in PAL instead (274 lines already
// show the whole PAL picture). Slots 8 and above make the Pocket fall back to
// the wrong height, which is what a 292 line PAL mode did on hardware.
wire       hide_border = set_s2[7];
wire       overscan    = set_s2[8] & ~core_video_pal;
wire [2:0] video_slot  = core_tia_mode ? (core_video_pal ? 3'd5 : 3'd2) :
                         overscan      ? 3'd6 + {2'd0, hide_border} :
                                         (core_video_pal ? 3'd3 : 3'd0) + {2'd0, hide_border};

always @(posedge clk_sys) begin
    vid_de   <= 1'b0;
    vid_skip <= 1'b0;
    vid_hs   <= 1'b0;
    vid_rgb  <= 24'h0;

    if (core_de) begin
        vid_de   <= 1'b1;
        vid_skip <= ~core_ce;
        vid_rgb  <= {core_r, core_g, core_b};
    end else if (de_prev) begin
        vid_rgb  <= {8'd0, video_slot, 13'd0};
    end

    // HSync rising edge, delayed so it never lands on the VSync cycle.
    if (hs_delay != 0)
        hs_delay <= hs_delay - 1'b1;
    if (hs_delay == 4'd1)
        vid_hs <= 1'b1;
    if (~hs_prev && core_hs)
        hs_delay <= 4'd8;

    vid_vs  <= ~vs_prev && core_vs;
    hs_prev <= core_hs;
    vs_prev <= core_vs;
    de_prev <= core_de;
end

assign video_rgb_clock    = clk_sys;
assign video_rgb_clock_90 = clk_sys_90;
assign video_rgb  = vid_rgb;
assign video_de   = vid_de;
assign video_skip = vid_skip;
assign video_vs   = vid_vs;
assign video_hs   = vid_hs;


////////////////////////////////////////////////////////////////////////////////
// Audio
//
// The core's mix is 16 bit unsigned around a midpoint at clk_sys rate. It is
// box filtered down to ~55.9 kHz (256 clk_sys samples per output,
// core/audio_filter.sv), the DC offset is removed, and the result goes to the
// I2S DAC.
////////////////////////////////////////////////////////////////////////////////

    wire    [15:0]  aud_l_f, aud_r_f;

// Stereo Mix, as on MiSTer: 25% / 50% / 100% blends each side with 1/8,
// 1/4 and 1/2 of the other (100% is mono). Only matters with Stereo TIA or
// a stereo cart (two POKEYs, YM2151).
    wire    [1:0]   stmix = set_s2[19:18];
    reg     [15:0]  mix_l = 16'd0, mix_r = 16'd0;
always @(posedge clk_sys) begin
    case (stmix)
    2'd0: begin mix_l <= audio_l; mix_r <= audio_r; end
    2'd1: begin
        mix_l <= audio_l - (audio_l >> 3) + (audio_r >> 3);
        mix_r <= audio_r - (audio_r >> 3) + (audio_l >> 3);
    end
    2'd2: begin
        mix_l <= audio_l - (audio_l >> 2) + (audio_r >> 2);
        mix_r <= audio_r - (audio_r >> 2) + (audio_l >> 2);
    end
    default: begin
        mix_l <= (audio_l >> 1) + (audio_r >> 1);
        mix_r <= (audio_l >> 1) + (audio_r >> 1);
    end
    endcase
end

audio_filter afilt (
    .clk        ( clk_sys ),
    .in_l       ( mix_l ),
    .in_r       ( mix_r ),
    .out_l      ( aud_l_f ),
    .out_r      ( aud_r_f )
);

sound_i2s #(
    .CHANNEL_WIDTH  ( 16 ),
    .SIGNED_INPUT   ( 1 )
) sound (
    .clk_74a    ( clk_74a ),
    .clk_audio  ( clk_sys ),
    .audio_l    ( aud_l_f ),
    .audio_r    ( aud_r_f ),
    .audio_mclk ( audio_mclk ),
    .audio_lrck ( audio_lrck ),
    .audio_dac  ( audio_dac )
);


////////////////////////////////////////////////////////////////////////////////
// PAL / NTSC master clock
////////////////////////////////////////////////////////////////////////////////

// A PAL 7800 runs from 14.18758 MHz (MARIA = 2/5 of 4 x 4.43361875 MHz), an
// NTSC one from 14.3181818 MHz. As on MiSTer, the PLL's fractional multiplier
// is the only value that changes (pll_core.v), so clk_sdram stays exactly
// 4 x clk_sys and the 90 degree clock keeps its phase.
//
// The sequence is in pll_region.v; it runs on clk_74a, which the PLL does
// not generate.
    wire            cfg_waitrequest;
    wire            cfg_write;
    wire    [5:0]   cfg_address;
    wire    [31:0]  cfg_writedata;
    wire            pll_busy_w;

// A FujiNet swap is a load sequence too: a retune waits for its end, as for
// the bridge's (its region follows the header's byte 57 mid-load)
    reg     [1:0]   fn_ld_74a = 2'b00;
always @(posedge clk_74a)
    fn_ld_74a <= {fn_ld_74a[0], fn_ld_dl};

pll_region pll_region (
    .clk             ( clk_74a ),
    .is_pal          ( core_is_pal ),
    .loading         ( is_downloading | fn_ld_74a[1] ),
    .pll_locked      ( pll_core_locked_s ),
    .busy            ( pll_busy_w ),
    .cfg_waitrequest ( cfg_waitrequest ),
    .cfg_write       ( cfg_write ),
    .cfg_address     ( cfg_address ),
    .cfg_writedata   ( cfg_writedata )
);
always @(*) pll_busy = pll_busy_w;

pll_cfg pll_cfg (
    .mgmt_clk          ( clk_74a ),
    .mgmt_reset        ( 1'b0 ),
    .mgmt_waitrequest  ( cfg_waitrequest ),
    .mgmt_read         ( 1'b0 ),
    .mgmt_readdata     ( ),
    .mgmt_write        ( cfg_write ),
    .mgmt_address      ( cfg_address ),
    .mgmt_writedata    ( cfg_writedata ),
    .reconfig_to_pll   ( reconfig_to_pll ),
    .reconfig_from_pll ( reconfig_from_pll )
);

endmodule
