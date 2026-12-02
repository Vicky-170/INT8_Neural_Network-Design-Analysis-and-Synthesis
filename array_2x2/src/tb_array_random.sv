// tb_array_random.sv -- Randomized cross-check testbench for array_2x2

`timescale 1ns / 1ps

module tb_array_random;

    localparam int data_width = 8;
    localparam int acc_width  = 32;
    localparam int n_trials   = 1000;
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

    integer seed = 32'hFEEDBEE5;
    integer logfile;


    function automatic logic signed [7:0] rand_i8();
        rand_i8 = $random(seed) % 256;
    endfunction

    task automatic run_matmul(
        input logic signed [7:0] a00, a01, a10, a11,
        input logic signed [7:0] b00, b01, b10, b11,
        output int cycles_taken
    );
        int cnt;
        a_row0_0 = a00; a_row0_1 = a01;
        a_row1_0 = a10; a_row1_1 = a11;
        b_col0_0 = b00; b_col0_1 = b10;  
        b_col1_0 = b01; b_col1_1 = b11;
        start = 1;
        @(posedge clk);
        start = 0;
        cnt = 1;
        while (!done && cnt < 20) begin
            @(posedge clk);
            cnt++;
        end
        cycles_taken = cnt;
    endtask

    initial begin
        int cyc;
        logfile = $fopen("array_random_trace.csv", "w");
        $fwrite(logfile, "trial,a00,a01,a10,a11,b00,b01,b10,b11,c00,c01,c10,c11,cycles,done\n");

        rst_n = 0; start = 0;
        a_row0_0=0;a_row0_1=0;a_row1_0=0;a_row1_1=0;
        b_col0_0=0;b_col0_1=0;b_col1_0=0;b_col1_1=0;
        @(posedge clk); @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        for (int t = 0; t < n_trials; t++) begin
            logic signed [7:0] a00,a01,a10,a11,b00,b01,b10,b11;
            a00 = rand_i8(); a01 = rand_i8(); a10 = rand_i8(); a11 = rand_i8();
            b00 = rand_i8(); b01 = rand_i8(); b10 = rand_i8(); b11 = rand_i8();

            run_matmul(a00,a01,a10,a11, b00,b01,b10,b11, cyc);

            $fwrite(logfile, "%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d\n",
                    t, a00,a01,a10,a11, b00,b01,b10,b11,
                    c00,c01,c10,c11, cyc, done);
        end
	

        $fclose(logfile);
        $display("Wrote %0d randomized trials to array_random_trace.csv", n_trials);
        $finish;
    end

endmodule

