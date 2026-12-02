// tb_array_2x2.sv -- Directed, self-checking testbench for array_2x2

`timescale 1ns / 1ps

module tb_array_2x2;

    localparam int data_width = 8;
    localparam int acc_width  = 32;
    localparam time clk_period = 10ns;

    logic clk, rst_n, start;
    logic signed [data_width-1:0] a_row0_0, a_row0_1, a_row1_0, a_row1_1;
    logic signed [data_width-1:0] b_col0_0, b_col0_1, b_col1_0, b_col1_1;
    logic signed [acc_width-1:0]  c00, c01, c10, c11;
    logic done;

    int errors = 0;
    int checks = 0;

    array_2x2 #(.data_width(data_width), .acc_width(acc_width)) dut (
        .clk(clk), .rst_n(rst_n), .start(start),
        .a_row0_0(a_row0_0), .a_row0_1(a_row0_1),
        .a_row1_0(a_row1_0), .a_row1_1(a_row1_1),
        .b_col0_0(b_col0_0), .b_col0_1(b_col0_1),
        .b_col1_0(b_col1_0), .b_col1_1(b_col1_1),
        .c00(c00), .c01(c01), .c10(c10), .c11(c11),
        .done(done)
    );

    initial begin
        $dumpfile("debug.vcd");
        $dumpvars(0, tb_array_2x2);
    end

    initial clk = 0;
    always #(clk_period/2) clk = ~clk;


    task automatic run_matmul(
        input logic signed [7:0] a00, a01, a10, a11,
        input logic signed [7:0] b00, b01, b10, b11
    );
        a_row0_0 = a00; a_row0_1 = a01;
        a_row1_0 = a10; a_row1_1 = a11;
        b_col0_0 = b00; b_col0_1 = b10;  // column 0 = B[0][0], B[1][0]
        b_col1_0 = b01; b_col1_1 = b11;  // column 1 = B[0][1], B[1][1]
        start = 1;
        @(posedge clk);
        start = 0;
        // Wait for done, with a generous timeout to catch a hung controller.
        for (int i = 0; i < 20 && !done; i++) @(posedge clk);
    endtask

    task automatic check(
        input logic signed [31:0] actual, expected, input string label
    );
        checks++;
        if (actual !== expected) begin
            errors++;
            $display(" FAIL [%s]: expected=%0d got=%0d", label, expected, actual);
        end else begin
            $display(" PASS [%s]: %0d", label, actual);
        end
    endtask

    task automatic check_full(
        input logic signed [31:0] c00_e, c01_e, c10_e, c11_e, input string tag
    );
        check(c00, c00_e, {tag, ".c00"});
        check(c01, c01_e, {tag, ".c01"});
        check(c10, c10_e, {tag, ".c10"});
        check(c11, c11_e, {tag, ".c11"});
        checks++;
        if (!done) begin
            errors++;
            $display("  FAIL [%s.done]: expected done=1, got done=0", tag);
        end else begin
            $display("  PASS [%s.done]: done asserted correctly", tag);
        end
    endtask

    initial begin
        $display("=============================================================");
        $display("Stage 4 / Part 6: array_2x2 directed testbench");
        $display("=============================================================");

        rst_n = 0; start = 0;
        a_row0_0=0; a_row0_1=0; a_row1_0=0; a_row1_1=0;
        b_col0_0=0; b_col0_1=0; b_col1_0=0; b_col1_1=0;
        @(posedge clk); 
        @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // --- Test 1: basic multiplication  ---
        $display("\n-- Test 1: basic multiplication [[1,2],[3,4]] x [[5,6],[7,8]] --");
        run_matmul(8'sd1, 8'sd2, 8'sd3, 8'sd4, 8'sd5, 8'sd6, 8'sd7, 8'sd8);
        check_full(32'sd19, 32'sd22, 32'sd43, 32'sd50, "basic");

        // --- Test 2: zero matrix (A all zero) ---
        $display("\n-- Test 2: zeros (A all-zero) --");
        run_matmul(8'sd0, 8'sd0, 8'sd0, 8'sd0, 8'sd5, 8'sd6, 8'sd7, 8'sd8);
        check_full(32'sd0, 32'sd0, 32'sd0, 32'sd0, "zeros");

        // --- Test 3: identity matrix (B = identity, C should equal A) ---
        $display("\n-- Test 3: identity (B=I, C should equal A) --");
        run_matmul(8'sd9, -8'sd3, 8'sd7, 8'sd2, 8'sd1, 8'sd0, 8'sd0, 8'sd1);
        check_full(32'sd9, -32'sd3, 32'sd7, 32'sd2, "identity");

        // --- Test 4: negative values throughout ---
        $display("\n-- Test 4: all-negative operands --");
        // A=[[-1,-2],[-3,-4]], B=[[-5,-6],[-7,-8]]
        // C[0][0] = (-1)(-5)+(-2)(-7) = 5+14 = 19
        // C[0][1] = (-1)(-6)+(-2)(-8) = 6+16 = 22
        // C[1][0] = (-3)(-5)+(-4)(-7) = 15+28 = 43
        // C[1][1] = (-3)(-6)+(-4)(-8) = 18+32 = 50
        // (same magnitude as Test 1 since negating both operands preserves products)
        run_matmul(-8'sd1, -8'sd2, -8'sd3, -8'sd4, -8'sd5, -8'sd6, -8'sd7, -8'sd8);
        check_full(32'sd19, 32'sd22, 32'sd43, 32'sd50, "all-negative");

        // --- Test 5: INT8 bounds (min/max values) ---
        $display("\n-- Test 5: INT8 bounds (-128, 127) --");
        // A=[[127,127],[-128,-128]], B=[[127,127],[-128,-128]]
        // C[0][0] = 127*127 + 127*(-128) = 16129 - 16256 = -127
        // C[0][1] = same = -127
        // C[1][0] = (-128)*127 + (-128)*(-128) = -16256 + 16384 = 128
        // C[1][1] = same = 128
        run_matmul(8'sd127, 8'sd127, -8'sd128, -8'sd128,
                   8'sd127, 8'sd127, -8'sd128, -8'sd128);
        check_full(-32'sd127, -32'sd127, 32'sd128, 32'sd128, "int8-bounds");

        // --- Test 6: mixed signed values ---
        $display("\n-- Test 6: mixed signed values --");
        // A=[[5,-3],[-7,2]], B=[[-4,6],[8,-1]]
        // C[0][0]=5*-4 + -3*8 = -20-24=-44
        // C[0][1]=5*6 + -3*-1 = 30+3=33
        // C[1][0]=-7*-4 + 2*8 = 28+16=44
        // C[1][1]=-7*6 + 2*-1 = -42-2=-44
        run_matmul(8'sd5, -8'sd3, -8'sd7, 8'sd2, -8'sd4, 8'sd6, 8'sd8, -8'sd1);
        check_full(-32'sd44, 32'sd33, 32'sd44, -32'sd44, "mixed-signed");

        // --- Test 7: reset mid-operation ---
        $display("\n-- Test 7: reset asserted mid-operation --");
        a_row0_0=8'sd1; a_row0_1=8'sd2; a_row1_0=8'sd3; a_row1_1=8'sd4;
        b_col0_0=8'sd5; b_col0_1=8'sd7; b_col1_0=8'sd6; b_col1_1=8'sd8;  // col0=B[0][0],B[1][0]; col1=B[0][1],B[1][1]
        start = 1;
        @(posedge clk);
        start = 0;
        @(posedge clk);   
        rst_n = 0;        
        @(posedge clk);
        rst_n = 1;
        @(posedge clk);
        checks++;
        if (c00 !== 32'sd0 || c01 !== 32'sd0 || c10 !== 32'sd0 || c11 !== 32'sd0 || done !== 1'b0) begin
            errors++;
            $display("  FAIL [reset-mid-op]: expected all outputs 0 and done=0 after reset, got c00=%0d c01=%0d c10=%0d c11=%0d done=%0d",
                      c00, c01, c10, c11, done);
        end else begin
            $display("  PASS [reset-mid-op]: array correctly cleared by mid-operation reset");
        end

        // --- Test 8: back-to-back operations (no reset between) ---
        $display("\n-- Test 8: back-to-back operations (throughput check) --");
        run_matmul(8'sd1, 8'sd0, 8'sd0, 8'sd1, 8'sd2, 8'sd0, 8'sd0, 8'sd2); // identity*2 -> C=2*I
        check_full(32'sd2, 32'sd0, 32'sd0, 32'sd2, "back2back-run1");
        // Immediately launch a second, different matmul with no extra reset
        run_matmul(8'sd3, 8'sd1, 8'sd1, 8'sd3, 8'sd2, 8'sd0, 8'sd0, 8'sd2);
        // A=[[3,1],[1,3]], B=[[2,0],[0,2]] -> C=[[6,2],[2,6]]
        check_full(32'sd6, 32'sd2, 32'sd2, 32'sd6, "back2back-run2");

        // --- Test 9: output-valid (done) timing -- done must be LOW during
        // the active window and rise exactly once processing completes.
        // NOTE: the array needs 5 active cycles (3N-1 for N=2), not the
        // golden model's abstract 3N-2=4 -- see array_2x2.sv's
        // total_cycles comment and the Stage 4 documentation's
        // "lessons learned" for why real PE-to-PE forwarding hops need
        // one more cycle than the golden model's formula implies.
        $display("\n-- Test 9: done timing check --");
        rst_n = 0; @(posedge clk); rst_n = 1; @(posedge clk);
        a_row0_0=8'sd1; a_row0_1=8'sd2; a_row1_0=8'sd3; a_row1_1=8'sd4;
        b_col0_0=8'sd5; b_col0_1=8'sd7; b_col1_0=8'sd6; b_col1_1=8'sd8;  // col0=B[0][0],B[1][0]; col1=B[0][1],B[1][1]
        start = 1;
        checks++;
        if (done !== 1'b0) begin 
        	errors++; 
        	$display("  FAIL [done-pre]: done should be 0 before start's edge"); 
        end
        else 
        	$display("  PASS [done-pre]: done=0 before start's edge");
        
        @(posedge clk);
        start = 0;

        for (int i = 0; i < 5; i++) begin
            checks++;
            if (done !== 1'b0) begin
                errors++;
                $display("  FAIL [done-during-cyc%0d]: done should still be 0, got 1", i);
            end else begin
                $display("  PASS [done-during-cyc%0d]: done=0 as expected", i);
            end
            @(posedge clk);
        end
        checks++;
        if (done !== 1'b1) begin
            errors++;
            $display("  FAIL [done-final]: expected done=1 after 5 total cycles, got 0");
        end else begin
            $display("  PASS [done-final]: done=1 exactly when expected (5 real-hardware cycles)");
        end
        check_full(32'sd19, 32'sd22, 32'sd43, 32'sd50, "done-timing-values");
        

        $display("\n=============================================================");
        if (errors == 0)
            $display("ALL %0d CHECKS PASSED", checks);
        else
            $display("%0d OF %0d CHECKS FAILED", errors, checks);
        $display("=============================================================");

        if (errors != 0) $fatal(1, "Testbench reported failures");
        $finish;
    end

endmodule

