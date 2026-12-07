`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Project: Enhancing Memory BIST With an Optimized RTL-BIST IP Core
//          A Low-Power, High-Fault-Coverage Approach (IEEE TVLSI, Sept 2025)
// Module: sram_fault_injectable.v
// Description:
//   1. Fault_Injectable_SRAM:
//      Synthesizable 256x32-bit SRAM with hardware fault-injection engine
//      implementing all 11 memory fault models and exact fault addresses from
//      Table I (page 2) and Table V (page 11):
//        4'd0  : FAULT_NONE     (Fig. 13: No Fault / Clean SRAM)
//        4'd1  : FAULT_SAF      (Fig. 14: Stuck-At Fault @ 0x10->0, 0x11->1)
//        4'd2  : FAULT_TF       (Fig. 15: Transition Fault @ 0x08 (0->1), 0x07 (1->0))
//        4'd3  : FAULT_CFID     (Fig. 16: Coupling Fault Inversion Dominant @ 0x06..0x13)
//        4'd4  : FAULT_CFDRD    (Fig. 17: Deceptive Read Disturb CF @ 0x10..0x24)
//        4'd5  : FAULT_CFIN     (Fig. 18: Coupling Fault Idempotent @ 0x05, 0x08, 0x09, 0x12)
//        4'd6  : FAULT_RDF_DRDF (Fig. 19: Read Disturb & Deceptive Read Disturb @ 0x08, 0x09)
//        4'd7  : FAULT_IRF      (Fig. 20: Inversion Read Fault @ 0x0A, 0x0B)
//        4'd8  : FAULT_CFTR     (Fig. 21: Coupling Fault Transition @ 0x05,0x08,0x09,0x12,0x1F,0x21,0x23,0x26)
//        4'd9  : FAULT_CFWD     (Fig. 22: Coupling Fault Write Disturb @ same 8 addresses)
//        4'd10 : FAULT_WDF      (Fig. 23: Word-Line Disturb Fault @ 0x0A, 0x0B, 0x0C)
//
//   2. BIST_SRAM_System_Top:
//      Integrates RTL_BIST_IP_Core + MUX (Normal vs BIST mode) + Fault_Injectable_SRAM.
//
//   3. FPGA_BIST_Top:
//      Ready-to-synthesize FPGA board wrapper with clock divider, switches for
//      algorithm & fault selection, and LEDs for pass/fail/address status.
//////////////////////////////////////////////////////////////////////////////////

module Fault_Injectable_SRAM #(
    parameter ADDR_WIDTH = 8,
    parameter DATA_WIDTH = 32,
    parameter MEM_DEPTH  = 256
)(
    input  wire                  clk,
    input  wire                  reset,
    input  wire                  wren,         // 1 = Write, 0 = Read
    input  wire                  read_active,  // 1 when a valid read cycle is active
    input  wire [ADDR_WIDTH-1:0] addr,
    input  wire [DATA_WIDTH-1:0] data_write,
    input  wire [3:0]            fault_mode,   // Selects fault scenario (0..10)
    output reg  [DATA_WIDTH-1:0] data_read
);
    // Fault Mode Encodings (Table V, Figs. 13-23)
    localparam [3:0] FAULT_NONE     = 4'd0,
                     FAULT_SAF      = 4'd1,
                     FAULT_TF       = 4'd2,
                     FAULT_CFID     = 4'd3,
                     FAULT_CFDRD    = 4'd4,
                     FAULT_CFIN     = 4'd5,
                     FAULT_RDF_DRDF = 4'd6,
                     FAULT_IRF      = 4'd7,
                     FAULT_CFTR     = 4'd8,
                     FAULT_CFWD     = 4'd9,
                     FAULT_WDF      = 4'd10;

    // Memory array and per-cell history tracking for dynamic/disturb faults
    reg [DATA_WIDTH-1:0] mem [0:MEM_DEPTH-1];
    reg [MEM_DEPTH-1:0]   initialized_0;
    reg [MEM_DEPTH-1:0]  initialized_1;
    reg [MEM_DEPTH-1:0]  write_repeat_cnt; // Tracks consecutive writes of same value (CFwd)
    reg [MEM_DEPTH-1:0]  aggr_sensitized;  // Tracks aggressor coupling activation

    integer i;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            initialized_0    <= {MEM_DEPTH{1'b0}};
            initialized_1    <= {MEM_DEPTH{1'b0}};
            write_repeat_cnt <= {MEM_DEPTH{1'b0}};
            aggr_sensitized  <= {MEM_DEPTH{1'b0}};
            for (i = 0; i < MEM_DEPTH; i = i + 1) begin
                mem[i] <= {DATA_WIDTH{1'b0}};
            end
        end else if (wren) begin
            // Track whether cell has ever been written 0 or 1
            if (data_write == {DATA_WIDTH{1'b0}})
                initialized_0[addr] <= 1'b1;
            else
                initialized_1[addr] <= 1'b1;

            // Default write behavior
            mem[addr] <= data_write;

            // Track repeated identical write to same cell (for CFwd in S6/S7)
            if (mem[addr] == data_write && initialized_1[addr])
                write_repeat_cnt[addr] <= 1'b1;
            else
                write_repeat_cnt[addr] <= 1'b0;

            // Apply write-triggered fault models (Table V)
            case (fault_mode)
                // Fig. 14 (SAF): 0x10 stuck at 0, 0x11 stuck at 1
                FAULT_SAF: begin
                    if (addr == 8'h10) mem[8'h10] <= {DATA_WIDTH{1'b0}};
                    if (addr == 8'h11) mem[8'h11] <= {DATA_WIDTH{1'b1}};
                end

                // Fig. 15 (TF): 0x08 fails 0->1 transition, 0x07 fails 1->0 transition
                FAULT_TF: begin
                    if (addr == 8'h08 && mem[8'h08] == {DATA_WIDTH{1'b0}} && data_write == {DATA_WIDTH{1'b1}} && initialized_0[8'h08])
                        mem[8'h08] <= {DATA_WIDTH{1'b0}};
                    if (addr == 8'h07 && mem[8'h07] == {DATA_WIDTH{1'b1}} && data_write == {DATA_WIDTH{1'b0}} && initialized_1[8'h07])
                        mem[8'h07] <= {DATA_WIDTH{1'b1}};
                end

                // Fig. 16 (CFid): Aggressors 0x06, 0x09 force victims 0x07, 0x08 to 0;
                //                 Aggressors 0x10, 0x13 force victims 0x11, 0x12 to 1.
                FAULT_CFID: begin
                    if (addr == 8'h07 && mem[8'h06] == {DATA_WIDTH{1'b1}} && data_write == {DATA_WIDTH{1'b1}})
                        mem[8'h07] <= {DATA_WIDTH{1'b0}};
                    if (addr == 8'h09 && data_write == {DATA_WIDTH{1'b1}})
                        mem[8'h08] <= {DATA_WIDTH{1'b0}};
                    if (addr == 8'h11 && mem[8'h10] == {DATA_WIDTH{1'b0}} && data_write == {DATA_WIDTH{1'b0}} && initialized_1[8'h11])
                        mem[8'h11] <= {DATA_WIDTH{1'b1}};
                    if (addr == 8'h13 && data_write == {DATA_WIDTH{1'b0}} && initialized_1[8'h12])
                        mem[8'h12] <= {DATA_WIDTH{1'b1}};
                end

                // Fig. 17 (CFdrd): Aggressor writes in 0x10..0x24 sensitize victims
                FAULT_CFDRD: begin
                    if (addr >= 8'h10 && addr <= 8'h24)
                        aggr_sensitized[addr] <= 1'b1;
                end

                // Fig. 18 (CFin): Idempotent CF at 0x05, 0x08, 0x09, 0x12 triggered by neighbor transitions
                FAULT_CFIN: begin
                    if (addr == 8'h06 && mem[8'h06] != data_write)
                        mem[8'h05] <= {DATA_WIDTH{1'b1}};
                    if (addr == 8'h09 && mem[8'h09] != data_write)
                        mem[8'h08] <= {DATA_WIDTH{1'b0}};
                    if (addr == 8'h0A && mem[8'h0A] != data_write)
                        mem[8'h09] <= {DATA_WIDTH{1'b1}};
                    if (addr == 8'h13 && mem[8'h13] != data_write)
                        mem[8'h12] <= {DATA_WIDTH{1'b0}};
                end

                // Fig. 21 (CFtr): Transition CF at 0x05, 0x08, 0x09, 0x12, 0x1F, 0x21, 0x23, 0x26
                FAULT_CFTR: begin
                    if ((addr == 8'h05 || addr == 8'h08 || addr == 8'h09 || addr == 8'h12 ||
                         addr == 8'h1F || addr == 8'h21 || addr == 8'h23 || addr == 8'h26) &&
                        initialized_1[addr] && data_write == {DATA_WIDTH{1'b0}}) begin
                        mem[addr] <= {DATA_WIDTH{1'b1}}; // Coupled cell fails 1->0 transition
                    end
                end

                // Fig. 22 (CFwd): Write-disturb CF at 0x05, 0x08, 0x09, 0x12, 0x1F, 0x21, 0x23, 0x26
                // Triggered by multi-write / rewrite disturbance sequences (S6: r1,w1 and S7: r1,w0,w1)
                FAULT_CFWD: begin
                    if ((addr == 8'h05 || addr == 8'h08 || addr == 8'h09 || addr == 8'h12 ||
                         addr == 8'h1F || addr == 8'h21 || addr == 8'h23 || addr == 8'h26) &&
                        (mem[addr] == {DATA_WIDTH{1'b1}} && data_write == {DATA_WIDTH{1'b1}} && initialized_1[addr])) begin
                        mem[addr] <= ~data_write;
                    end
                end

                // Fig. 23 (WDF): Word-Line Disturb Fault at 0x0A, 0x0B, 0x0C
                FAULT_WDF: begin
                    if (addr == 8'h0A && initialized_1[8'h0A] && data_write == {DATA_WIDTH{1'b0}}) begin
                        mem[8'h0A] <= {DATA_WIDTH{1'b1}};
                        mem[8'h0B] <= {DATA_WIDTH{1'b0}};
                        mem[8'h0C] <= {DATA_WIDTH{1'b0}};
                    end
                end

                default: ;
            endcase
        end else if (read_active) begin
            // Read-triggered state disturbance (executed at posedge clk AFTER current read is sampled)
            // This accurately models Deceptive Read Disturb Faults (DRDF & CFdrd):
            // The 1st read sees the uncorrupted value, and flips the cell in memory so a
            // subsequent Read-After-Read (RAR) in S4, S11, or S12 catches the fault!
            case (fault_mode)
                FAULT_CFDRD: begin
                    if ((addr == 8'h10 || addr == 8'h12 || addr == 8'h14 || addr == 8'h16 ||
                         addr == 8'h18 || addr == 8'h1A || addr == 8'h20 || addr == 8'h24) &&
                        aggr_sensitized[addr]) begin
                        mem[addr] <= ~mem[addr];
                    end
                end

                FAULT_RDF_DRDF: begin
                    // 0x09: Deceptive Read Disturb Fault (flips stored value AFTER first read)
                    if (addr == 8'h09) begin
                        mem[8'h09] <= ~mem[8'h09];
                    end
                    // 0x08: Read Disturb Fault (corrupts cell on read)
                    if (addr == 8'h08) begin
                        mem[8'h08] <= ~mem[8'h08];
                    end
                end

                default: ;
            endcase
        end
    end

    // Combinational Read Output (with immediate read-inversion for IRF and RDF)
    always @(*) begin
        data_read = mem[addr];
        if (read_active) begin
            case (fault_mode)
                // Fig. 20 (IRF): Reading 0x0A or 0x0B returns inverted data immediately
                FAULT_IRF: begin
                    if (addr == 8'h0A || addr == 8'h0B)
                        data_read = ~mem[addr];
                end

                // Fig. 19 (RDF @ 0x08): Reading 0x08 after initialization returns disturbed data
                FAULT_RDF_DRDF: begin
                    if (addr == 8'h08 && initialized_1[8'h08])
                        data_read = ~mem[8'h08];
                end

                default: data_read = mem[addr];
            endcase
        end
    end

endmodule

// ------------------------------------------------------------------------------
// Complete System Wrapper: RTL-BIST IP Core + Normal/BIST MUX + SRAM
// ------------------------------------------------------------------------------
module BIST_SRAM_System_Top #(
    parameter ADDR_WIDTH = 8,
    parameter DATA_WIDTH = 32,
    parameter MEM_DEPTH  = 256
)(
    input  wire                  clk,
    input  wire                  reset,
    input  wire                  bist_mode_en,     // 1 = BIST Mode, 0 = Normal System Mode
    input  wire                  start_test,
    input  wire [3:0]            algo_sel,         // 0..8 (8 = Proposed March mSR+)
    input  wire [3:0]            fault_mode_sel,   // 0..10 (Table V fault injection selector)
    // Normal functional mode ports (zero-latency bypass when bist_mode_en == 0)
    input  wire                  norm_wren,
    input  wire [ADDR_WIDTH-1:0] norm_addr,
    input  wire [DATA_WIDTH-1:0] norm_data_write,
    output wire [DATA_WIDTH-1:0] norm_data_read,
    // BIST observation & waveform signals (matching Figs. 4-23)
    output wire                  finish_test,
    output wire                  wren,
    output wire [ADDR_WIDTH:0]   addr_test,
    output wire [DATA_WIDTH-1:0] data_write,
    output wire [DATA_WIDTH-1:0] data_read,
    output wire                  fail,
    output wire [ADDR_WIDTH:0]   fail_addr,
    output wire [7:0]            error_count,
    output wire                  pass_led,
    output wire                  fail_led,
    output wire [3:0]            current_state_dbg
);
    wire                  bist_wren;
    wire                  bist_read_en;
    wire [ADDR_WIDTH:0]   bist_addr_test;
    wire [DATA_WIDTH-1:0] bist_data_write;
    wire [DATA_WIDTH-1:0] sram_dout;

    // Seamless Multiplexing between Normal Mode and BIST Mode (Section IV-B, p. 2564)
    wire                  mux_wren = bist_mode_en ? bist_wren              : norm_wren;
    wire [ADDR_WIDTH-1:0] mux_addr = bist_mode_en ? bist_addr_test[7:0]    : norm_addr;
    wire [DATA_WIDTH-1:0] mux_din  = bist_mode_en ? bist_data_write        : norm_data_write;
    wire                  mux_ren  = bist_mode_en ? bist_read_en : (!norm_wren);

    assign wren           = mux_wren;
    assign addr_test      = bist_mode_en ? bist_addr_test : {1'b0, norm_addr};
    assign data_write     = mux_din;
    assign data_read      = sram_dout;
    assign norm_data_read = sram_dout;

    // Instantiate RTL-BIST IP Core
    RTL_BIST_IP_Core #(
        .ADDR_WIDTH (ADDR_WIDTH),
        .DATA_WIDTH (DATA_WIDTH),
        .MEM_DEPTH  (MEM_DEPTH)
    ) u_rtl_bist_ip_core (
        .clk               (clk),
        .reset             (reset),
        .start_test        (start_test && bist_mode_en),
        .jtag_instruction  (algo_sel),
        .sram_read_data    (sram_dout),
        .finish_test       (finish_test),
        .wren              (bist_wren),
        .read_en           (bist_read_en),
        .addr_test         (bist_addr_test),
        .sram_write_data   (bist_data_write),
        .fail              (fail),
        .fail_addr         (fail_addr),
        .error_count       (error_count),
        .pass_led          (pass_led),
        .fail_led          (fail_led),
        .current_state_dbg (current_state_dbg)
    );

    // Instantiate Fault-Injectable 256x32 SRAM
    Fault_Injectable_SRAM #(
        .ADDR_WIDTH (ADDR_WIDTH),
        .DATA_WIDTH (DATA_WIDTH),
        .MEM_DEPTH  (MEM_DEPTH)
    ) u_sram (
        .clk         (clk),
        .reset       (reset),
        .wren        (mux_wren),
        .read_active (mux_ren),
        .addr        (mux_addr),
        .data_write  (mux_din),
        .fault_mode  (fault_mode_sel),
        .data_read   (sram_dout)
    );

endmodule

// ------------------------------------------------------------------------------
// Synthesizable FPGA Board Top-Level Wrapper (50 MHz BIST Clock Domain)
// ------------------------------------------------------------------------------
module FPGA_BIST_Top (
    input  wire        clk_100mhz,   // Standard 100 MHz board oscillator (divided to 50 MHz)
    input  wire        btn_reset,    // Pushbutton Reset
    input  wire        btn_start,    // Pushbutton Start BIST
    input  wire [3:0]  sw_algo_sel,  // Slide Switches [3:0]: Select March Algorithm (0..8)
    input  wire [3:0]  sw_fault_sel, // Slide Switches [7:4]: Select Injected Fault (0..10)
    output wire        led_pass,     // Green LED: BIST Passed (0 faults)
    output wire        led_fail,     // Red LED: BIST Failed (>0 faults)
    output wire        led_done,     // LED: Test Completed
    output wire [7:0]  led_fail_addr,// 8 LEDs: Detected Failing SRAM Address (or Error Count)
    output wire [3:0]  led_state     // 4 LEDs: Current FSM State (S0..S12)
);
    // Divide 100 MHz board clock by 2 to generate the 50 MHz clock used in Section IV-C
    reg clk_50mhz = 1'b0;
    always @(posedge clk_100mhz) begin
        clk_50mhz <= ~clk_50mhz;
    end

    wire [8:0] fail_addr_bus;
    wire [7:0] err_cnt_bus;

    BIST_SRAM_System_Top #(
        .ADDR_WIDTH (8),
        .DATA_WIDTH (32),
        .MEM_DEPTH  (256)
    ) u_system (
        .clk               (clk_50mhz),
        .reset             (btn_reset),
        .bist_mode_en      (1'b1),
        .start_test        (btn_start),
        .algo_sel          (sw_algo_sel),
        .fault_mode_sel    (sw_fault_sel),
        .norm_wren         (1'b0),
        .norm_addr         (8'h00),
        .norm_data_write   (32'h0000_0000),
        .norm_data_read    (),
        .finish_test       (led_done),
        .wren              (),
        .addr_test         (),
        .data_write        (),
        .data_read         (),
        .fail              (),
        .fail_addr         (fail_addr_bus),
        .error_count       (err_cnt_bus),
        .pass_led          (led_pass),
        .fail_led          (led_fail),
        .current_state_dbg (led_state)
    );

    assign led_fail_addr = fail_addr_bus[7:0];

endmodule
