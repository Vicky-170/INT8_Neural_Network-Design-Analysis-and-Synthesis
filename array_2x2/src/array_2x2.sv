// =============================================================================
// array_2x2.sv -- 2x2 Output-Stationary Systolic Array (Stage 4)
// =============================================================================

`timescale 1ns / 1ps

module array_2x2 #(
    parameter int data_width = 8,
    parameter int acc_width  = 32
) (
    input  logic clk,
    input  logic rst_n,

    input  logic start,   // 1-cycle pulse: begin loading a new A,B pair

    input  logic signed [data_width-1:0] a_row0_0, a_row0_1,  // A[0][0], A[0][1]
    input  logic signed [data_width-1:0] a_row1_0, a_row1_1,  // A[1][0], A[1][1]
    input  logic signed [data_width-1:0] b_col0_0, b_col0_1,  // B[0][0], B[1][0]
    input  logic signed [data_width-1:0] b_col1_0, b_col1_1,  // B[0][1], B[1][1]

    output logic signed [acc_width-1:0] c00, c01, c10, c11,
    output logic                        done
);


    //  The correct total active cycle count for the REAL hardware topology is  3N-1
    // (5 for N=2), not 3N-2. 
    
    localparam int total_cycles = 3*2 - 1; // corrected: N=2 -> 5 (real hardware)

    // -------------------------------------------------------------------
    // Controller: active-cycle counter + done detection.
    // -------------------------------------------------------------------
    logic        active;
    logic [3:0]  cycle_cnt;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            active    <= 1'b0;
            cycle_cnt <= '0;
            done      <= 1'b0;
        end else begin
            if (start) begin
                active    <= 1'b1;
                cycle_cnt <= '0;
                done      <= 1'b0;
            end else if (active) begin
                if (cycle_cnt == total_cycles - 1) begin
                    active <= 1'b0;
                    done   <= 1'b1;
                end else begin
                    cycle_cnt <= cycle_cnt + 1'b1;
                end
            end
        end
    end

    logic en;
    assign en = start || active;

    // Cycle index actually in effect THIS cycle (0 on the start pulse
    // cycle, else the registered cycle_cnt).
    logic [3:0] cur_cycle;
    assign cur_cycle = start ? 4'd0 : cycle_cnt;

    // -------------------------------------------------------------------
    // Edge operand tables -- directly encode the verified golden-model
    // edge-feed values per cycle (see header comment for derivation).
    // -------------------------------------------------------------------
    logic signed [data_width-1:0] a_edge_row0, a_edge_row1;
    logic signed [data_width-1:0] b_edge_col0, b_edge_col1;

    always_comb begin
        case (cur_cycle)
            4'd0:    a_edge_row0 = a_row0_0;
            4'd1:    a_edge_row0 = a_row0_1;
            default: a_edge_row0 = '0;
        endcase
        case (cur_cycle)
            4'd1:    a_edge_row1 = a_row1_0;
            4'd2:    a_edge_row1 = a_row1_1;
            default: a_edge_row1 = '0;
        endcase
        case (cur_cycle)
            4'd0:    b_edge_col0 = b_col0_0;
            4'd1:    b_edge_col0 = b_col0_1;
            default: b_edge_col0 = '0;
        endcase
        case (cur_cycle)
            4'd1:    b_edge_col1 = b_col1_0;
            4'd2:    b_edge_col1 = b_col1_1;
            default: b_edge_col1 = '0;
        endcase
    end

    // clear_acc pulses for PE(row,col) exactly on cur_cycle == row+col.
    logic clear00, clear01, clear10, clear11;
    assign clear00 = en && (cur_cycle == 4'd0);  // row+col = 0
    assign clear01 = en && (cur_cycle == 4'd1);  // row+col = 1
    assign clear10 = en && (cur_cycle == 4'd1);  // row+col = 1
    assign clear11 = en && (cur_cycle == 4'd2);  // row+col = 2

    // -------------------------------------------------------------------
    // Internal PE-to-PE wiring
    // -------------------------------------------------------------------
    logic signed [data_width-1:0] a00_out, a01_out, a10_out, a11_out;
    logic signed [data_width-1:0] b00_out, b01_out, b10_out, b11_out;

    // -------------------------------------------------------------------
    // PE instances -- the Stage 3 `pe` module, unmodified, x4.
    // -------------------------------------------------------------------
    pe #(.data_width(data_width), .acc_width(acc_width)) pe00 (
        .clk(clk), .rst_n(rst_n), .en(en), .clear_acc(clear00),
        .a_in(a_edge_row0), .b_in(b_edge_col0),
        .a_out(a00_out), .b_out(b00_out), .acc_out(c00)
    );

    pe #(.data_width(data_width), .acc_width(acc_width)) pe01 (
        .clk(clk), .rst_n(rst_n), .en(en), .clear_acc(clear01),
        .a_in(a00_out), .b_in(b_edge_col1),
        .a_out(a01_out), .b_out(b01_out), .acc_out(c01)
    );

    pe #(.data_width(data_width), .acc_width(acc_width)) pe10 (
        .clk(clk), .rst_n(rst_n), .en(en), .clear_acc(clear10),
        .a_in(a_edge_row1), .b_in(b00_out),
        .a_out(a10_out), .b_out(b10_out), .acc_out(c10)
    );

    pe #(.data_width(data_width), .acc_width(acc_width)) pe11 (
        .clk(clk), .rst_n(rst_n), .en(en), .clear_acc(clear11),
        .a_in(a10_out), .b_in(b01_out),
        .a_out(a11_out), .b_out(b11_out), .acc_out(c11)
    );

endmodule

