`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Project: Enhancing Memory BIST With an Optimized RTL-BIST IP Core
//          A Low-Power, High-Fault-Coverage Approach (IEEE TVLSI, Sept 2025)
// Authors (Paper): Ming-Yi Lin, Wei-Kuan Chiang, and Chin-Hung Wang
// Module: rtl_bist_ip_core.v
// Description:
//   Complete synthesizable Verilog RTL implementation of the hierarchical
//   RTL-BIST IP Core (Fig. 3) integrating the proposed March mSR+ algorithm
//   (Fig. 1, Table II, Algorithm 1) alongside 8 benchmark March algorithms
//   (Table VII: March A, March B, March C-, MATS++, March XR, March X+,
//   March AZ2, and March mSR).
//
// Hierarchical Sub-Modules (matching Fig. 3):
//   1. BIST_Controller      (bist_ctrl)      - Main FSM & element sequencer
//   2. Test_Mode_Control    (test_mode_ctrl) - Decodes algorithm & step modes
//   3. Address_Generator    (addr_gen)       - Ascending (UP) / Descending (DOWN)
//   4. Pattern_Generator    (pattern_gen)    - Generates 32-bit w0/w1/r0/r1 patterns
//   5. Data_Comparator      (data_comp)      - Compares SRAM read data vs expected
//   6. Fault_Logger         (fault_log)      - Captures failing address & count
//   7. Status_Monitor       (status_mon)     - Tracks current address & error count
//   8. Pass_Fail_Indicator  (pass_fail)      - Drives pass_led, fail_led, test_done
//////////////////////////////////////////////////////////////////////////////////

// ------------------------------------------------------------------------------
// 1. Test_Mode_Control (Fig. 3: Test_Mode_Control:test_mode_ctrl)
// ------------------------------------------------------------------------------
module Test_Mode_Control (
    input  wire       clk,
    input  wire       reset,
    input  wire [3:0] jtag_instruction, // Selects algorithm (0..8)
    input  wire [1:0] step_op_code,     // 00: r0, 01: r1, 10: w0, 11: w1
    input  wire       step_dir,         // 0: Ascending (UP), 1: Descending (DOWN)
    output reg  [1:0] test_mode,        // 00: r0, 01: r1, 10: w0, 11: w1
    output reg  [1:0] addr_mode,        // 01: Inc (UP), 10: Dec (DOWN)
    output wire [3:0] active_algo
);
    assign active_algo = (jtag_instruction <= 4'd8) ? jtag_instruction : 4'd8;

    always @(*) begin
        if (reset) begin
            test_mode = 2'b00;
            addr_mode = 2'b01;
        end else begin
            test_mode = step_op_code;
            addr_mode = step_dir ? 2'b10 : 2'b01;
        end
    end
endmodule

// ------------------------------------------------------------------------------
// 2. Address_Generator (Fig. 3: Address_Generator:addr_gen)
// ------------------------------------------------------------------------------
module Address_Generator #(
    parameter ADDR_WIDTH = 8,
    parameter MEM_DEPTH  = 256
)(
    input  wire                  clk,
    input  wire                  reset,
    input  wire                  load_preset,
    input  wire                  preset_dir, // 0: Preset to 0 (UP), 1: Preset to MAX_ADDR (DOWN)
    input  wire                  advance_en,
    input  wire [1:0]            addr_mode,  // 01: Ascending (UP), 10: Descending (DOWN)
    output reg  [ADDR_WIDTH-1:0] addr,
    output wire                  at_boundary
);
    localparam [ADDR_WIDTH-1:0] MAX_ADDR = MEM_DEPTH - 1;

    assign at_boundary = (addr_mode == 2'b10) ? (addr == {ADDR_WIDTH{1'b0}}) :
                                                (addr == MAX_ADDR);

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            addr <= {ADDR_WIDTH{1'b0}};
        end else if (load_preset) begin
            addr <= preset_dir ? MAX_ADDR : {ADDR_WIDTH{1'b0}};
        end else if (advance_en) begin
            if (addr_mode == 2'b10) begin
                if (addr > {ADDR_WIDTH{1'b0}})
                    addr <= addr - 1'b1;
            end else if (addr_mode == 2'b01) begin
                if (addr < MAX_ADDR)
                    addr <= addr + 1'b1;
            end
        end
    end
endmodule

// ------------------------------------------------------------------------------
// 3. Pattern_Generator (Fig. 3: Pattern_Generator:pattern_gen)
// ------------------------------------------------------------------------------
module Pattern_Generator #(
    parameter DATA_WIDTH = 32
)(
    input  wire                  clk,
    input  wire                  reset,
    input  wire                  active,
    input  wire [1:0]            test_mode, // 00: r0, 01: r1, 10: w0, 11: w1
    output reg  [DATA_WIDTH-1:0] test_pattern,
    output reg                   wren,
    output reg                   read_en
);
    always @(*) begin
        if (reset || !active) begin
            test_pattern = {DATA_WIDTH{1'b0}};
            wren         = 1'b0;
            read_en      = 1'b0;
        end else begin
            case (test_mode)
                2'b00: begin // r0: Read expected 0 (32'h00000000)
                    test_pattern = {DATA_WIDTH{1'b0}};
                    wren         = 1'b0;
                    read_en      = 1'b1;
                end
                2'b01: begin // r1: Read expected 1 (32'hFFFFFFFF)
                    test_pattern = {DATA_WIDTH{1'b1}};
                    wren         = 1'b0;
                    read_en      = 1'b1;
                end
                2'b10: begin // w0: Write 0 (32'h00000000)
                    test_pattern = {DATA_WIDTH{1'b0}};
                    wren         = 1'b1;
                    read_en      = 1'b0;
                end
                2'b11: begin // w1: Write 1 (32'hFFFFFFFF)
                    test_pattern = {DATA_WIDTH{1'b1}};
                    wren         = 1'b1;
                    read_en      = 1'b0;
                end
                default: begin
                    test_pattern = {DATA_WIDTH{1'b0}};
                    wren         = 1'b0;
                    read_en      = 1'b0;
                end
            endcase
        end
    end
endmodule

// ------------------------------------------------------------------------------
// 4. Data_Comparator (Fig. 3: Data_Comparator:data_comp)
// ------------------------------------------------------------------------------
module Data_Comparator #(
    parameter DATA_WIDTH = 32
)(
    input  wire                  read_valid,
    input  wire [DATA_WIDTH-1:0] sram_data,
    input  wire [DATA_WIDTH-1:0] expected_data,
    output wire                  compare_error
);
    assign compare_error = read_valid && (sram_data !== expected_data);
endmodule

// ------------------------------------------------------------------------------
// 5. Fault_Logger (Fig. 3: Fault_Logger:fault_log)
// ------------------------------------------------------------------------------
module Fault_Logger #(
    parameter ADDR_WIDTH = 8
)(
    input  wire                  clk,
    input  wire                  reset,
    input  wire                  clear_log,
    input  wire                  error_flag,
    input  wire [ADDR_WIDTH-1:0] error_addr,
    input  wire [1:0]            error_type,
    output reg  [7:0]            error_count,
    output reg  [ADDR_WIDTH:0]   fail_addr_reg
);
    always @(posedge clk or posedge reset) begin
        if (reset || clear_log) begin
            error_count   <= 8'd0;
            fail_addr_reg <= {(ADDR_WIDTH+1){1'b1}}; // Default 0x1FF when no fault
        end else if (error_flag) begin
            if (error_count < 8'hFF)
                error_count <= error_count + 8'd1;
            fail_addr_reg <= {1'b0, error_addr};
        end
    end
endmodule

// ------------------------------------------------------------------------------
// 6. Status_Monitor (Fig. 3: Status_Monitor:status_mon)
// ------------------------------------------------------------------------------
module Status_Monitor #(
    parameter ADDR_WIDTH = 8
)(
    input  wire                  clk,
    input  wire                  reset,
    input  wire [ADDR_WIDTH-1:0] current_addr,
    input  wire [7:0]            error_count_in,
    output reg  [ADDR_WIDTH-1:0] monitored_addr,
    output wire [7:0]            error_count_out
);
    assign error_count_out = error_count_in;

    always @(posedge clk or posedge reset) begin
        if (reset)
            monitored_addr <= {ADDR_WIDTH{1'b0}};
        else
            monitored_addr <= current_addr;
    end
endmodule

// ------------------------------------------------------------------------------
// 7. Pass_Fail_Indicator (Fig. 3: Pass_Fail_Indicator:pass_fail)
// ------------------------------------------------------------------------------
module Pass_Fail_Indicator (
    input  wire       test_done,
    input  wire [7:0] error_count,
    output wire       fail_led,
    output wire       pass_led
);
    assign fail_led = test_done && (error_count != 8'd0);
    assign pass_led = test_done && (error_count == 8'd0);
endmodule

// ------------------------------------------------------------------------------
// 8. BIST_Controller (Fig. 3: BIST_Controller:bist_ctrl & Fig. 1 / Table II FSM)
//    Supports all 9 March Algorithms from Table VII (page 12) with zero dead
//    cycles between March elements:
//      4'd0 : March A       (10N = 2,560 cycles @ N=256)
//      4'd1 : March B       (17N = 4,352 cycles @ N=256)
//      4'd2 : March C-      (10N = 2,560 cycles @ N=256)
//      4'd3 : MATS++        ( 6N = 1,536 cycles @ N=256)
//      4'd4 : March XR      (14N = 3,584 cycles @ N=256)
//      4'd5 : March X+      (16N = 4,096 cycles @ N=256)
//      4'd6 : March AZ2     (14N = 3,584 cycles @ N=256)
//      4'd7 : March mSR     (13N = 3,328 cycles @ N=256)
//      4'd8 : March mSR+    (22N = 5,632 cycles @ N=256, S0..S12 in Fig. 1)
// ------------------------------------------------------------------------------
module BIST_Controller (
    input  wire       clk,
    input  wire       reset,
    input  wire       test_start,
    input  wire [3:0] algo_sel,
    input  wire       at_boundary,
    output reg        active,
    output reg        test_done,
    output reg        load_preset,
    output reg        preset_dir,
    output reg        advance_en,
    output reg  [3:0] march_state,  // S0..S12 for March mSR+ (Fig. 1)
    output reg  [2:0] sub_op_idx,   // Sub-operation index within current March element
    output reg  [1:0] step_op_code, // 00: r0, 01: r1, 10: w0, 11: w1
    output reg        step_dir      // 0: UP (Ascending), 1: DOWN (Descending)
);
    localparam [1:0] OP_R0 = 2'b00,
                     OP_R1 = 2'b01,
                     OP_W0 = 2'b10,
                     OP_W1 = 2'b11;

    localparam DIR_UP   = 1'b0,
               DIR_DOWN = 1'b1;

    localparam [3:0] ALGO_MARCH_A        = 4'd0,
                     ALGO_MARCH_B        = 4'd1,
                     ALGO_MARCH_C_MINUS  = 4'd2,
                     ALGO_MATS_PP        = 4'd3,
                     ALGO_MARCH_XR       = 4'd4,
                     ALGO_MARCH_X_PLUS   = 4'd5,
                     ALGO_MARCH_AZ2      = 4'd6,
                     ALGO_MARCH_MSR      = 4'd7,
                     ALGO_MARCH_MSR_PLUS = 4'd8;

    localparam [1:0] CTRL_IDLE = 2'd0,
                     CTRL_RUN  = 2'd1,
                     CTRL_DONE = 2'd2;

    reg [1:0] ctrl_state;
    reg [3:0] num_elements;
    reg [2:0] elem_len;
    reg       next_step_dir;
    wire [3:0] next_march_state = march_state + 4'd1;

    // Combinational lookup for element properties: (algo_sel, march_state, sub_op_idx)
    always @(*) begin
        num_elements = 4'd13;
        elem_len     = 3'd1;
        step_dir     = DIR_UP;
        step_op_code = OP_W0;

        case (algo_sel)
            // 0. March A (10N)
            ALGO_MARCH_A: begin
                num_elements = 4'd4;
                case (march_state)
                    4'd0: begin elem_len = 3'd1; step_dir = DIR_UP;   step_op_code = OP_W0; end
                    4'd1, 4'd2: begin
                        elem_len = 3'd4; step_dir = DIR_UP;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R0;
                            3'd1: step_op_code = OP_W1;
                            3'd2: step_op_code = OP_R1;
                            default: step_op_code = OP_W0;
                        endcase
                    end
                    default: begin elem_len = 3'd1; step_dir = DIR_DOWN; step_op_code = OP_R0; end
                endcase
            end

            // 1. March B (17N)
            ALGO_MARCH_B: begin
                num_elements = 4'd5;
                case (march_state)
                    4'd0: begin elem_len = 3'd1; step_dir = DIR_UP; step_op_code = OP_W0; end
                    4'd1: begin
                        elem_len = 3'd6; step_dir = DIR_UP;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R0;
                            3'd1: step_op_code = OP_W1;
                            3'd2: step_op_code = OP_R1;
                            3'd3: step_op_code = OP_W0;
                            3'd4: step_op_code = OP_R0;
                            default: step_op_code = OP_W1;
                        endcase
                    end
                    4'd2: begin
                        elem_len = 3'd3; step_dir = DIR_UP;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R1;
                            3'd1: step_op_code = OP_W0;
                            default: step_op_code = OP_W1;
                        endcase
                    end
                    4'd3: begin
                        elem_len = 3'd4; step_dir = DIR_DOWN;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R1;
                            3'd1: step_op_code = OP_W0;
                            3'd2: step_op_code = OP_W1;
                            default: step_op_code = OP_W0;
                        endcase
                    end
                    default: begin
                        elem_len = 3'd3; step_dir = DIR_DOWN;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R0;
                            3'd1: step_op_code = OP_W1;
                            default: step_op_code = OP_W0;
                        endcase
                    end
                endcase
            end

            // 2. March C- (10N)
            ALGO_MARCH_C_MINUS: begin
                num_elements = 4'd6;
                case (march_state)
                    4'd0: begin elem_len = 3'd1; step_dir = DIR_UP;   step_op_code = OP_W0; end
                    4'd1: begin elem_len = 3'd2; step_dir = DIR_UP;   step_op_code = (sub_op_idx == 3'd0) ? OP_R0 : OP_W1; end
                    4'd2: begin elem_len = 3'd2; step_dir = DIR_UP;   step_op_code = (sub_op_idx == 3'd0) ? OP_R1 : OP_W0; end
                    4'd3: begin elem_len = 3'd2; step_dir = DIR_DOWN; step_op_code = (sub_op_idx == 3'd0) ? OP_R0 : OP_W1; end
                    4'd4: begin elem_len = 3'd2; step_dir = DIR_DOWN; step_op_code = (sub_op_idx == 3'd0) ? OP_R1 : OP_W0; end
                    default: begin elem_len = 3'd1; step_dir = DIR_UP; step_op_code = OP_R0; end
                endcase
            end

            // 3. MATS++ (6N)
            ALGO_MATS_PP: begin
                num_elements = 4'd3;
                case (march_state)
                    4'd0: begin elem_len = 3'd1; step_dir = DIR_UP; step_op_code = OP_W0; end
                    4'd1: begin elem_len = 3'd2; step_dir = DIR_UP; step_op_code = (sub_op_idx == 3'd0) ? OP_R0 : OP_W1; end
                    default: begin
                        elem_len = 3'd3; step_dir = DIR_DOWN;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R1;
                            3'd1: step_op_code = OP_W0;
                            default: step_op_code = OP_R0;
                        endcase
                    end
                endcase
            end

            // 4. March XR (14N)
            ALGO_MARCH_XR: begin
                num_elements = 4'd8;
                case (march_state)
                    4'd0: begin elem_len = 3'd1; step_dir = DIR_UP;   step_op_code = OP_W0; end
                    4'd1: begin elem_len = 3'd2; step_dir = DIR_DOWN; step_op_code = (sub_op_idx == 3'd0) ? OP_R0 : OP_W1; end
                    4'd2: begin
                        elem_len = 3'd3; step_dir = DIR_UP;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R1;
                            3'd1: step_op_code = OP_R1;
                            default: step_op_code = OP_W0;
                        endcase
                    end
                    4'd3: begin elem_len = 3'd2; step_dir = DIR_DOWN; step_op_code = (sub_op_idx == 3'd0) ? OP_R0 : OP_W0; end
                    4'd4: begin elem_len = 3'd2; step_dir = DIR_UP;   step_op_code = (sub_op_idx == 3'd0) ? OP_W0 : OP_R0; end
                    4'd5: begin elem_len = 3'd1; step_dir = DIR_DOWN; step_op_code = OP_R0; end
                    4'd6: begin elem_len = 3'd2; step_dir = DIR_DOWN; step_op_code = (sub_op_idx == 3'd0) ? OP_W1 : OP_R1; end
                    default: begin elem_len = 3'd1; step_dir = DIR_UP; step_op_code = OP_R1; end
                endcase
            end

            // 5. March X+ (16N)
            ALGO_MARCH_X_PLUS: begin
                num_elements = 4'd6;
                case (march_state)
                    4'd0: begin elem_len = 3'd1; step_dir = DIR_UP; step_op_code = OP_W0; end
                    4'd1: begin elem_len = 3'd2; step_dir = DIR_UP; step_op_code = (sub_op_idx == 3'd0) ? OP_R0 : OP_W0; end
                    4'd2: begin
                        elem_len = 3'd4; step_dir = DIR_UP;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R0;
                            3'd1: step_op_code = OP_W1;
                            3'd2: step_op_code = OP_W1;
                            default: step_op_code = OP_R1;
                        endcase
                    end
                    4'd3: begin
                        elem_len = 3'd4; step_dir = DIR_DOWN;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R1;
                            3'd1: step_op_code = OP_W0;
                            3'd2: step_op_code = OP_W0;
                            default: step_op_code = OP_R0;
                        endcase
                    end
                    4'd4: begin
                        elem_len = 3'd4; step_dir = DIR_DOWN;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R0;
                            3'd1: step_op_code = OP_W1;
                            3'd2: step_op_code = OP_W1;
                            default: step_op_code = OP_R1;
                        endcase
                    end
                    default: begin elem_len = 3'd1; step_dir = DIR_UP; step_op_code = OP_R1; end
                endcase
            end

            // 6. March AZ2 (14N)
            ALGO_MARCH_AZ2: begin
                num_elements = 4'd6;
                case (march_state)
                    4'd0: begin elem_len = 3'd1; step_dir = DIR_UP;   step_op_code = OP_W0; end
                    4'd1: begin elem_len = 3'd2; step_dir = DIR_DOWN; step_op_code = (sub_op_idx == 3'd0) ? OP_W0 : OP_R0; end
                    4'd2: begin
                        elem_len = 3'd4; step_dir = DIR_UP;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R0;
                            3'd1: step_op_code = OP_W1;
                            3'd2: step_op_code = OP_W1;
                            default: step_op_code = OP_R1;
                        endcase
                    end
                    4'd3: begin elem_len = 3'd2; step_dir = DIR_UP; step_op_code = (sub_op_idx == 3'd0) ? OP_R1 : OP_W0; end
                    4'd4: begin
                        elem_len = 3'd4; step_dir = DIR_DOWN;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R0;
                            3'd1: step_op_code = OP_W1;
                            3'd2: step_op_code = OP_W1;
                            default: step_op_code = OP_R1;
                        endcase
                    end
                    default: begin elem_len = 3'd1; step_dir = DIR_UP; step_op_code = OP_R1; end
                endcase
            end

            // 7. March mSR (13N)
            ALGO_MARCH_MSR: begin
                num_elements = 4'd6;
                case (march_state)
                    4'd0: begin elem_len = 3'd1; step_dir = DIR_UP; step_op_code = OP_W0; end
                    4'd1: begin
                        elem_len = 3'd3; step_dir = DIR_UP;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_W1;
                            3'd1: step_op_code = OP_R1;
                            default: step_op_code = OP_W0;
                        endcase
                    end
                    4'd2: begin elem_len = 3'd2; step_dir = DIR_UP; step_op_code = OP_R0; end
                    4'd3: begin elem_len = 3'd1; step_dir = DIR_UP; step_op_code = OP_W1; end
                    4'd4: begin
                        elem_len = 3'd4; step_dir = DIR_DOWN;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R1;
                            3'd1: step_op_code = OP_W0;
                            3'd2: step_op_code = OP_R0;
                            default: step_op_code = OP_W1;
                        endcase
                    end
                    default: begin elem_len = 3'd2; step_dir = DIR_DOWN; step_op_code = OP_R1; end
                endcase
            end

            // 8. Proposed March mSR+ (22N, 13 States S0..S12 in Fig. 1 & Table II)
            default: begin
                num_elements = 4'd13;
                case (march_state)
                    4'd0:  begin elem_len = 3'd1; step_dir = DIR_UP;   step_op_code = OP_W0; end
                    4'd1:  begin elem_len = 3'd1; step_dir = DIR_UP;   step_op_code = OP_W1; end
                    4'd2:  begin elem_len = 3'd2; step_dir = DIR_UP;   step_op_code = (sub_op_idx == 3'd0) ? OP_R1 : OP_W0; end
                    4'd3:  begin elem_len = 3'd1; step_dir = DIR_UP;   step_op_code = OP_R0; end
                    4'd4:  begin elem_len = 3'd1; step_dir = DIR_UP;   step_op_code = OP_R0; end
                    4'd5:  begin elem_len = 3'd2; step_dir = DIR_UP;   step_op_code = (sub_op_idx == 3'd0) ? OP_R0 : OP_W1; end
                    4'd6:  begin elem_len = 3'd2; step_dir = DIR_UP;   step_op_code = (sub_op_idx == 3'd0) ? OP_R1 : OP_W1; end
                    4'd7:  begin
                        elem_len = 3'd3; step_dir = DIR_UP;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R1;
                            3'd1: step_op_code = OP_W0;
                            default: step_op_code = OP_W1;
                        endcase
                    end
                    4'd8:  begin elem_len = 3'd2; step_dir = DIR_DOWN; step_op_code = (sub_op_idx == 3'd0) ? OP_R1 : OP_W0; end
                    4'd9:  begin elem_len = 3'd2; step_dir = DIR_DOWN; step_op_code = (sub_op_idx == 3'd0) ? OP_R0 : OP_W1; end
                    4'd10: begin elem_len = 3'd1; step_dir = DIR_DOWN; step_op_code = OP_R1; end
                    4'd11: begin elem_len = 3'd1; step_dir = DIR_DOWN; step_op_code = OP_R1; end
                    default: begin // S12: DOWN(r1, w0, r0)
                        elem_len = 3'd3; step_dir = DIR_DOWN;
                        case (sub_op_idx)
                            3'd0: step_op_code = OP_R1;
                            3'd1: step_op_code = OP_W0;
                            default: step_op_code = OP_R0;
                        endcase
                    end
                endcase
            end
        endcase
    end

    // Direction of next_march_state for zero-dead-cycle address preset
    always @(*) begin
        next_step_dir = DIR_UP;
        case (algo_sel)
            ALGO_MARCH_A:        next_step_dir = (next_march_state == 4'd3) ? DIR_DOWN : DIR_UP;
            ALGO_MARCH_B:        next_step_dir = (next_march_state >= 4'd3) ? DIR_DOWN : DIR_UP;
            ALGO_MARCH_C_MINUS:  next_step_dir = (next_march_state == 4'd3 || next_march_state == 4'd4) ? DIR_DOWN : DIR_UP;
            ALGO_MATS_PP:        next_step_dir = (next_march_state == 4'd2) ? DIR_DOWN : DIR_UP;
            ALGO_MARCH_XR:       next_step_dir = (next_march_state == 4'd1 || next_march_state == 4'd3 || next_march_state == 4'd5 || next_march_state == 4'd6) ? DIR_DOWN : DIR_UP;
            ALGO_MARCH_X_PLUS:   next_step_dir = (next_march_state == 4'd3 || next_march_state == 4'd4) ? DIR_DOWN : DIR_UP;
            ALGO_MARCH_AZ2:      next_step_dir = (next_march_state == 4'd1 || next_march_state == 4'd4) ? DIR_DOWN : DIR_UP;
            ALGO_MARCH_MSR:      next_step_dir = (next_march_state >= 4'd4) ? DIR_DOWN : DIR_UP;
            default:             next_step_dir = (next_march_state >= 4'd8) ? DIR_DOWN : DIR_UP;
        endcase
    end

    // Address Generator control signals
    always @(*) begin
        load_preset = 1'b0;
        preset_dir  = DIR_UP;
        advance_en  = 1'b0;

        if (ctrl_state == CTRL_IDLE && test_start) begin
            load_preset = 1'b1;
            preset_dir  = DIR_UP;
        end else if (ctrl_state == CTRL_RUN && (sub_op_idx == (elem_len - 3'd1))) begin
            if (!at_boundary) begin
                advance_en = 1'b1;
            end else if (march_state < (num_elements - 4'd1)) begin
                load_preset = 1'b1;
                preset_dir  = next_step_dir;
            end
        end
    end

    // Sequential FSM progression
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            ctrl_state  <= CTRL_IDLE;
            march_state <= 4'd0;
            sub_op_idx  <= 3'd0;
            active      <= 1'b0;
            test_done   <= 1'b0;
        end else begin
            case (ctrl_state)
                CTRL_IDLE: begin
                    march_state <= 4'd0;
                    sub_op_idx  <= 3'd0;
                    if (test_start) begin
                        active     <= 1'b1;
                        test_done  <= 1'b0;
                        ctrl_state <= CTRL_RUN;
                    end else begin
                        active     <= 1'b0;
                    end
                end

                CTRL_RUN: begin
                    if (sub_op_idx < (elem_len - 3'd1)) begin
                        sub_op_idx <= sub_op_idx + 3'd1;
                    end else begin
                        sub_op_idx <= 3'd0;
                        if (at_boundary) begin
                            if (march_state < (num_elements - 4'd1)) begin
                                march_state <= march_state + 4'd1;
                            end else begin
                                active     <= 1'b0;
                                test_done  <= 1'b1;
                                ctrl_state <= CTRL_DONE;
                            end
                        end
                    end
                end

                CTRL_DONE: begin
                    active    <= 1'b0;
                    test_done <= 1'b1;
                    if (!test_start) begin
                        test_done  <= 1'b0;
                        ctrl_state <= CTRL_IDLE;
                    end
                end

                default: ctrl_state <= CTRL_IDLE;
            endcase
        end
    end
endmodule

// ------------------------------------------------------------------------------
// 9. Top-Level RTL-BIST IP Core (Fig. 3 + Figs. 4-23 Unified Interface)
// ------------------------------------------------------------------------------
module RTL_BIST_IP_Core #(
    parameter ADDR_WIDTH = 8,
    parameter DATA_WIDTH = 32,
    parameter MEM_DEPTH  = 256
)(
    input  wire                  clk,
    input  wire                  reset,
    input  wire                  start_test,        // Starts BIST execution
    input  wire [3:0]            jtag_instruction,  // Selects March algorithm (0..8, 8=March mSR+)
    input  wire [DATA_WIDTH-1:0] sram_read_data,    // Data read from SRAM (data_read[31:0])
    output wire                  finish_test,       // Asserted when BIST completes (test_done)
    output wire                  wren,              // SRAM write enable (1=Write, 0=Read)
    output wire                  read_en,           // SRAM read enable (1=Active Read)
    output wire [ADDR_WIDTH:0]   addr_test,         // 9-bit padded SRAM address bus (sram_addr)
    output wire [DATA_WIDTH-1:0] sram_write_data,   // Data written to SRAM (data_write[31:0])
    output wire                  fail,              // Instantaneous fault detection flag
    output wire [ADDR_WIDTH:0]   fail_addr,         // Address of detected fault
    output wire [7:0]            error_count,       // Total detected fault count
    output wire                  pass_led,          // High if test finished with 0 errors
    output wire                  fail_led,          // High if test finished with >0 errors
    output wire [3:0]            current_state_dbg  // Current March element state (S0..S12)
);
    wire                  bist_active;
    wire                  load_preset_sig;
    wire                  preset_dir_sig;
    wire                  advance_en_sig;
    wire [3:0]            march_state_sig;
    wire [2:0]            sub_op_idx_sig;
    wire [1:0]            step_op_code_sig;
    wire                  step_dir_sig;
    wire [1:0]            test_mode_sig;
    wire [1:0]            addr_mode_sig;
    wire [3:0]            active_algo_sig;
    wire [ADDR_WIDTH-1:0] core_addr;
    wire                  at_boundary_sig;
    wire                  compare_error_sig;
    wire [7:0]            raw_error_count;
    wire [ADDR_WIDTH-1:0] monitored_addr_sig;

    assign current_state_dbg = march_state_sig;
    assign addr_test         = {1'b0, core_addr};
    assign fail              = compare_error_sig && bist_active;

    // 1. BIST_Controller instance
    BIST_Controller bist_ctrl (
        .clk          (clk),
        .reset        (reset),
        .test_start   (start_test),
        .algo_sel     (active_algo_sig),
        .at_boundary  (at_boundary_sig),
        .active       (bist_active),
        .test_done    (finish_test),
        .load_preset  (load_preset_sig),
        .preset_dir   (preset_dir_sig),
        .advance_en   (advance_en_sig),
        .march_state  (march_state_sig),
        .sub_op_idx   (sub_op_idx_sig),
        .step_op_code (step_op_code_sig),
        .step_dir     (step_dir_sig)
    );

    // 2. Test_Mode_Control instance
    Test_Mode_Control test_mode_ctrl (
        .clk              (clk),
        .reset            (reset),
        .jtag_instruction (jtag_instruction),
        .step_op_code     (step_op_code_sig),
        .step_dir         (step_dir_sig),
        .test_mode        (test_mode_sig),
        .addr_mode        (addr_mode_sig),
        .active_algo      (active_algo_sig)
    );

    // 3. Address_Generator instance
    Address_Generator #(
        .ADDR_WIDTH (ADDR_WIDTH),
        .MEM_DEPTH  (MEM_DEPTH)
    ) addr_gen (
        .clk         (clk),
        .reset       (reset),
        .load_preset (load_preset_sig),
        .preset_dir  (preset_dir_sig),
        .advance_en  (advance_en_sig),
        .addr_mode   (addr_mode_sig),
        .addr        (core_addr),
        .at_boundary (at_boundary_sig)
    );

    // 4. Pattern_Generator instance
    Pattern_Generator #(
        .DATA_WIDTH (DATA_WIDTH)
    ) pattern_gen (
        .clk          (clk),
        .reset        (reset),
        .active       (bist_active),
        .test_mode    (test_mode_sig),
        .test_pattern (sram_write_data),
        .wren         (wren),
        .read_en      (read_en)
    );

    // 5. Data_Comparator instance
    Data_Comparator #(
        .DATA_WIDTH (DATA_WIDTH)
    ) data_comp (
        .read_valid    (read_en),
        .sram_data     (sram_read_data),
        .expected_data (sram_write_data),
        .compare_error (compare_error_sig)
    );

    // 6. Fault_Logger instance
    Fault_Logger #(
        .ADDR_WIDTH (ADDR_WIDTH)
    ) fault_log (
        .clk           (clk),
        .reset         (reset),
        .clear_log     (start_test && !bist_active && !finish_test),
        .error_flag    (fail),
        .error_addr    (core_addr),
        .error_type    (test_mode_sig),
        .error_count   (raw_error_count),
        .fail_addr_reg (fail_addr)
    );

    // 7. Status_Monitor instance
    Status_Monitor #(
        .ADDR_WIDTH (ADDR_WIDTH)
    ) status_mon (
        .clk             (clk),
        .reset           (reset),
        .current_addr    (core_addr),
        .error_count_in  (raw_error_count),
        .monitored_addr  (monitored_addr_sig),
        .error_count_out (error_count)
    );

    // 8. Pass_Fail_Indicator instance
    Pass_Fail_Indicator pass_fail (
        .test_done   (finish_test),
        .error_count (error_count),
        .fail_led    (fail_led),
        .pass_led    (pass_led)
    );

endmodule
