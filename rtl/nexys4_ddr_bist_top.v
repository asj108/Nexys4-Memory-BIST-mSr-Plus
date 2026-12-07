`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Project: Enhancing Memory BIST With an Optimized RTL-BIST IP Core
//          A Low-Power, High-Fault-Coverage Approach (IEEE TVLSI, Sept 2025)
// Target Board: Digilent Nexys 4 DDR (Xilinx Artix-7 XC7A100T-1CSG324C)
// Module: nexys4_ddr_bist_top.v
// Description:
//   Complete 100% hardware implementation wrapper for the Nexys 4 DDR board:
//     - Generates the exact 50 MHz BIST clock (from 100 MHz pin E3) matching
//       Section IV-C of the paper, plus a selectable Slow Visual Demo Clock
//       (SW[9] = 1) so you can watch states S0..S12 and addresses count live.
//     - Drives all 8 digits of the onboard 7-Segment Display (AN[7:0], CA..CG, DP)
//       to display:
//         Digit 7 : Selected March Algorithm (0..8, where 8 = March mSR+)
//         Digit 6 : Selected Fault Model (0..A in Hex)
//         Digit 5 : Current March Element State (0..C for S0..S12)
//         Digit 4 : Status ('P' = Pass, 'F' = Fail, 'r' = Running, '-' = Idle)
//         Digit 3 : Detected Fault Count High Nibble (Hex)
//         Digit 2 : Detected Fault Count Low Nibble (Hex)
//         Digit 1 : Failing/Current SRAM Address High Nibble (Hex)
//         Digit 0 : Failing/Current SRAM Address Low Nibble (Hex)
//     - Drives all 16 standard LEDs (LED[15:0]) and Tri-Color RGB LEDs
//       (LED16_G = Green on PASS, LED17_R = Red on FAIL).
//////////////////////////////////////////////////////////////////////////////////

module nexys4_ddr_bist_top (
    input  wire        CLK100MHZ,   // Pin E3: 100 MHz onboard crystal oscillator
    input  wire        CPU_RESETN,  // Pin C12: Active-low red CPU_RESETN pushbutton
    input  wire        BTNC,        // Pin N17: Active-high Center Pushbutton (Reset)
    input  wire        BTNU,        // Pin M18: Active-high Up Pushbutton (Start BIST)
    input  wire        BTND,        // Pin P18: Active-high Down Pushbutton (Manual Write in Normal Mode)
    input  wire [15:0] SW,          // 16 Slide Switches (SW[15:0])
    output wire [15:0] LED,         // 16 Standard Green LEDs (LED[15:0])
    output wire        LED16_G,     // Pin M16: RGB LED 16 Green (PASS indicator)
    output wire        LED17_R,     // Pin N16: RGB LED 17 Red (FAIL indicator)
    output reg  [7:0]  AN,          // 8-Digit 7-Segment Anode Enables (Active Low)
    output reg         CA, CB, CC, CD, CE, CF, CG, // 7-Segment Cathodes (Active Low)
    output wire        DP           // 7-Segment Decimal Point (Active Low)
);

    // --------------------------------------------------------------------------
    // 1. Reset & Switch Assignments
    // --------------------------------------------------------------------------
    wire sys_reset     = (~CPU_RESETN) | BTNC;
    wire [3:0] algo_sel      = SW[3:0];   // SW[3:0]  : 0..8 (8 = Proposed March mSR+)
    wire [3:0] fault_sel     = SW[7:4];   // SW[7:4]  : 0..10 (Table V Fault Models)
    wire       bist_mode_en  = SW[8];     // SW[8]    : 1 = BIST Mode, 0 = Normal SRAM Mode
    wire       slow_mode_en  = SW[9];     // SW[9]    : 0 = 50 MHz Full Speed, 1 = Slow Demo Clock
    wire [5:0] norm_sw_Input = SW[15:10]; // SW[15:10]: Address/Data for Normal SRAM Mode

    // --------------------------------------------------------------------------
    // 2. Clock Generation: 50 MHz BIST Clock + Slow Visual Demo Clock + 7-Seg Scan
    // --------------------------------------------------------------------------
    reg        clk_50mhz = 1'b0;
    reg [23:0] div_cnt   = 24'd0;

    always @(posedge CLK100MHZ) begin
        clk_50mhz <= ~clk_50mhz; // Exact 50 MHz clock (20 ns period) per Section IV-C
        div_cnt   <= div_cnt + 24'd1;
    end

    // Slow clock (~24 Hz) when SW[9]=1 so S0..S12 transitions are visible to the eye
    wire bist_clk = slow_mode_en ? div_cnt[21] : clk_50mhz;

    // Synchronize start button to bist_clk domain and latch run request
    reg start_sync_0, start_sync_1;
    reg run_latched;
    wire finish_test_sig;

    always @(posedge bist_clk or posedge sys_reset) begin
        if (sys_reset) begin
            start_sync_0 <= 1'b0;
            start_sync_1 <= 1'b0;
            run_latched  <= 1'b0;
        end else begin
            start_sync_0 <= BTNU;
            start_sync_1 <= start_sync_0;
            if (start_sync_1)
                run_latched <= 1'b1;
        end
    end

    // --------------------------------------------------------------------------
    // 3. Instantiate Complete BIST + Fault-Injectable SRAM System
    // --------------------------------------------------------------------------
    wire        wren_sig;
    wire [8:0]  addr_test_sig;
    wire [31:0] data_write_sig;
    wire [31:0] data_read_sig;
    wire [31:0] norm_data_read_sig;
    wire        fail_sig;
    wire [8:0]  fail_addr_sig;
    wire [7:0]  error_count_sig;
    wire        pass_led_sig;
    wire        fail_led_sig;
    wire [3:0]  current_state_sig;

    BIST_SRAM_System_Top #(
        .ADDR_WIDTH (8),
        .DATA_WIDTH (32),
        .MEM_DEPTH  (256)
    ) u_bist_system (
        .clk               (bist_clk),
        .reset             (sys_reset),
        .bist_mode_en      (bist_mode_en),
        .start_test        (run_latched),
        .algo_sel          (algo_sel),
        .fault_mode_sel    (fault_sel),
        .norm_wren         (BTND),
        .norm_addr         ({2'b00, norm_sw_Input}),
        .norm_data_write   ({26'd0, norm_sw_Input}),
        .norm_data_read    (norm_data_read_sig),
        .finish_test       (finish_test_sig),
        .wren              (wren_sig),
        .addr_test         (addr_test_sig),
        .data_write        (data_write_sig),
        .data_read         (data_read_sig),
        .fail              (fail_sig),
        .fail_addr         (fail_addr_sig),
        .error_count       (error_count_sig),
        .pass_led          (pass_led_sig),
        .fail_led          (fail_led_sig),
        .current_state_dbg (current_state_sig)
    );

    // --------------------------------------------------------------------------
    // 4. LED Assignments (LED[15:0] and RGB LEDs)
    // --------------------------------------------------------------------------
    // Show detected fail_addr[7:0] once test finishes; show live addr_test[7:0] while running
    wire [7:0] display_addr = finish_test_sig ? fail_addr_sig[7:0] : addr_test_sig[7:0];

    assign LED[7:0]   = bist_mode_en ? display_addr : norm_data_read_sig[7:0];
    assign LED[11:8]  = current_state_sig; // S0..S12 binary state
    assign LED[12]    = wren_sig;          // Write Enable indicator
    assign LED[13]    = finish_test_sig;   // Test Done
    assign LED[14]    = fail_led_sig;      // Test Failed
    assign LED[15]    = pass_led_sig;      // Test Passed

    assign LED16_G    = pass_led_sig;      // Bright Green RGB LED on PASS
    assign LED17_R    = fail_led_sig;      // Bright Red RGB LED on FAIL

    // --------------------------------------------------------------------------
    // 5. 8-Digit 7-Segment Display Controller (Multiplexed at ~1.5 kHz)
    // --------------------------------------------------------------------------
    wire [2:0] digit_sel = div_cnt[18:16];
    reg  [4:0] hex_char; // 0..15 = Hex 0..F, 16 = 'P', 17 = 'r', 18 = '-', 19 = 'F'

    assign DP = 1'b1; // Decimal point off (active low)

    always @(*) begin
        AN = 8'b1111_1111;
        AN[digit_sel] = 1'b0; // Enable active digit (active low)

        case (digit_sel)
            3'd0: hex_char = {1'b0, display_addr[3:0]};     // Digit 0: Address Low Nibble
            3'd1: hex_char = {1'b0, display_addr[7:4]};     // Digit 1: Address High Nibble
            3'd2: hex_char = {1'b0, error_count_sig[3:0]};  // Digit 2: Error Count Low Nibble
            3'd3: hex_char = {1'b0, error_count_sig[7:4]};  // Digit 3: Error Count High Nibble
            3'd4: begin                                     // Digit 4: BIST Status Character
                if (finish_test_sig)
                    hex_char = pass_led_sig ? 5'd16 : 5'd15; // 'P' (16) or 'F' (15)
                else if (run_latched)
                    hex_char = 5'd17;                        // 'r' (Running)
                else
                    hex_char = 5'd18;                        // '-' (Idle)
            end
            3'd5: hex_char = {1'b0, current_state_sig};     // Digit 5: FSM State (0..C for S0..S12)
            3'd6: hex_char = {1'b0, fault_sel};             // Digit 6: Selected Fault (0..A)
            3'd7: hex_char = {1'b0, algo_sel};              // Digit 7: Selected Algorithm (0..8)
            default: hex_char = 5'd0;
        endcase
    end

    // Active-Low 7-Segment Cathode Decoder {CA, CB, CC, CD, CE, CF, CG}
    always @(*) begin
        case (hex_char)
            5'd0:  {CA,CB,CC,CD,CE,CF,CG} = 7'b0000001; // '0'
            5'd1:  {CA,CB,CC,CD,CE,CF,CG} = 7'b1001111; // '1'
            5'd2:  {CA,CB,CC,CD,CE,CF,CG} = 7'b0010010; // '2'
            5'd3:  {CA,CB,CC,CD,CE,CF,CG} = 7'b0000110; // '3'
            5'd4:  {CA,CB,CC,CD,CE,CF,CG} = 7'b1001100; // '4'
            5'd5:  {CA,CB,CC,CD,CE,CF,CG} = 7'b0100100; // '5'
            5'd6:  {CA,CB,CC,CD,CE,CF,CG} = 7'b0100000; // '6'
            5'd7:  {CA,CB,CC,CD,CE,CF,CG} = 7'b0001111; // '7'
            5'd8:  {CA,CB,CC,CD,CE,CF,CG} = 7'b0000000; // '8'
            5'd9:  {CA,CB,CC,CD,CE,CF,CG} = 7'b0000100; // '9'
            5'd10: {CA,CB,CC,CD,CE,CF,CG} = 7'b0001000; // 'A'
            5'd11: {CA,CB,CC,CD,CE,CF,CG} = 7'b1100000; // 'b'
            5'd12: {CA,CB,CC,CD,CE,CF,CG} = 7'b0110001; // 'C'
            5'd13: {CA,CB,CC,CD,CE,CF,CG} = 7'b1000010; // 'd'
            5'd14: {CA,CB,CC,CD,CE,CF,CG} = 7'b0110000; // 'E'
            5'd15: {CA,CB,CC,CD,CE,CF,CG} = 7'b0111000; // 'F' (Fail / Hex F)
            5'd16: {CA,CB,CC,CD,CE,CF,CG} = 7'b0011000; // 'P' (Pass)
            5'd17: {CA,CB,CC,CD,CE,CF,CG} = 7'b1111010; // 'r' (Running)
            5'd18: {CA,CB,CC,CD,CE,CF,CG} = 7'b1111110; // '-' (Idle)
            default: {CA,CB,CC,CD,CE,CF,CG} = 7'b1111111;
        endcase
    end

endmodule
