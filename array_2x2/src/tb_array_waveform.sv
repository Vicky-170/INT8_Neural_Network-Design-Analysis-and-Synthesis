// tb_array_waveform.sv -- Dedicated waveform-generation testbench

`timescale 1ns / 1ps

module tb_array_waveform;

    localparam int data_width = 8;
    localparam int acc_width  = 32;
    localparam time clk_period = 10ns;

    logic clk, rst_n, start;
    logic signed [data_width-1:0] a_row0_0, a_row0_1, a_row1_0, a_row1_1;
    logic signed [data_width-1:0] b_col0_0, b_col0_1, b_col1_0, b_col1_1;
    logic signed [acc_width-1:0]  c00, c01, c10, c11;
    logic done;

    array_2x2 #(.data_width(data_width), .acc_width(acc_width)) dut (
        .clk(clk), .rst_n(rst_n), .start(start),
        .a_row0_0(a_row0_0), .a_row0_1(a_row0_1),
        .a_row1_0(a_row1_0), .a_row1_1(a_row1_1),
        .b_col0_0(b_col0_0), .b_col0_1(b_col0_1),
        .b_col1_0(b_col1_0), .b_col1_1(b_col1_1),
        .c00(c00), .c01(c01), .c10(c10), .c11(c11),
        .done(done)
    );

    initial clk = 0;
    always #(clk_period/2) clk = ~clk;

    initial begin
        $dumpfile("array_2x2_waveform.vcd");
        $dumpvars(0, tb_array_waveform);
    end

    initial begin
        rst_n = 0; start = 0;
        a_row0_0=0;a_row0_1=0;a_row1_0=0;a_row1_1=0;
        b_col0_0=0;b_col0_1=0;b_col1_0=0;b_col1_1=0;
        @(posedge clk); @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        
        a_row0_0 = 8'sd1; a_row0_1 = 8'sd2;
        a_row1_0 = 8'sd3; a_row1_1 = 8'sd4;
        b_col0_0 = 8'sd5; b_col0_1 = 8'sd7;  // col0 = B[0][0], B[1][0]
        b_col1_0 = 8'sd6; b_col1_1 = 8'sd8;  // col1 = B[0][1], B[1][1]
        start = 1;
        @(posedge clk);
        start = 0;


        for (int i = 0; i < 10 && !done; i++) @(posedge clk);
        @(posedge clk);
        @(posedge clk);

        $display("Final: c00=%0d c01=%0d c10=%0d c11=%0d done=%b", c00,c01,c10,c11,done);
        $display("Waveform written to array_2x2_waveform.vcd");
        $finish;
    end

endmodule

