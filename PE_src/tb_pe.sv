// =============================================================================
// tb_pe.sv -- Testbench for the single PE module
// =============================================================================
// Phase 3 sub-stages:
//   3.12 Build PE testbench
//   3.13 Compare RTL against Python (golden model) values -- this testbench
//        drives the EXACT PE00 sequence from the Phase 2 golden model run
//        on A=[[1,2],[3,4]], B=[[5,6],[7,8]] and checks the accumulator
//        matches the golden model's cycle-by-cycle trace for PE00:
//            cycle 0: acc = 5
//            cycle 1: acc = 19  (done)
//   3.14 Corner cases: max positive * max positive, max negative * max
//        negative (both should produce correctly-signed large products),
//        enable-gating (holding state when en=0), and clear_acc behavior.
// =============================================================================

`timescale 1ns / 1ps

module tb_pe;

    localparam int DATA_WIDTH = 8;
    localparam int ACC_WIDTH  = 32;
    localparam time CLK_PERIOD = 10ns;

    logic clk;
    logic rst_n;
    logic en;
    logic clear_acc;
    logic signed [DATA_WIDTH-1:0] a_in;
    logic signed [DATA_WIDTH-1:0] b_in;
    logic signed [DATA_WIDTH-1:0] a_out;
    logic signed [DATA_WIDTH-1:0] b_out;
    logic signed [ACC_WIDTH-1:0]  acc_out;

    int errors = 0;
    int checks = 0;

    pe #(.DATA_WIDTH(DATA_WIDTH), .ACC_WIDTH(ACC_WIDTH)) dut (
        .clk(clk), .rst_n(rst_n), .en(en), .clear_acc(clear_acc),
        .a_in(a_in), .b_in(b_in),
        .a_out(a_out), .b_out(b_out), .acc_out(acc_out)
    );

    // Clock generation
    initial clk = 0;
    always #(CLK_PERIOD/2) clk = ~clk;

    task automatic check_acc(input logic signed [ACC_WIDTH-1:0] expected, input string label);
        checks++;
        if (acc_out !== expected) begin
            errors++;
            $display("  FAIL [%s]: expected acc=%0d, got acc=%0d", label, expected, acc_out);
        end else begin
            $display("  PASS [%s]: acc=%0d (matches golden model)", label, acc_out);
        end
    endtask

    task automatic check_val(input logic signed [DATA_WIDTH-1:0] actual,
                              input logic signed [DATA_WIDTH-1:0] expected,
                              input string label);
        checks++;
        if (actual !== expected) begin
            errors++;
            $display("  FAIL [%s]: expected=%0d, got=%0d", label, expected, actual);
        end else begin
            $display("  PASS [%s]: value=%0d", label, actual);
        end
    endtask

    initial begin
        $display("=========================================================");
        $display("TEST 1: Reproduce Phase 2 golden model PE00 trace exactly");
        $display("        (A=[[1,2],[3,4]], B=[[5,6],[7,8]])");
        $display("=========================================================");

        // Reset
        rst_n = 0; en = 0; clear_acc = 0; a_in = 0; b_in = 0;
        @(posedge clk);
        @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // Golden model cycle 0: PE00 gets a=1 (A[0][0]), b=5 (B[0][0]) -> acc=5
        // In RTL: a_in/b_in must be presented BEFORE the clock edge that
        // registers them into a_reg/b_reg; the MAC using those registered
        // values happens on the FOLLOWING edge (this is the one-cycle
        // register latency inherent to a registered-input PE -- see the
        // Phase 3 markdown's timing diagram for the full explanation of
        // why this is a feature, not a bug, of a systolic pipeline).
        en = 1; clear_acc = 1;  // clear accumulator to start a fresh matmul
        a_in = 8'sd1; b_in = 8'sd5;
        @(posedge clk);   // this edge: a_reg<=1, b_reg<=5, acc_reg<=0 (cleared)
        clear_acc = 0;

        a_in = 8'sd2; b_in = 8'sd7;  // present cycle-1 values
        @(posedge clk);   // this edge: MAC uses a_reg=1,b_reg=5 -> acc=0+1*5=5
        check_acc(32'sd5, "cycle after 1st MAC term (golden: 5)");

        a_in = 8'sd0; b_in = 8'sd0;  // no more inputs for this row/col
        @(posedge clk);   // this edge: MAC uses a_reg=2,b_reg=7 -> acc=5+2*7=19
        check_acc(32'sd19, "cycle after 2nd MAC term (golden: 19, DONE)");

        en = 0;
        @(posedge clk);
        check_acc(32'sd19, "acc holds when en=0");

        $display("");
        $display("=========================================================");
        $display("TEST 2: Corner cases");
        $display("=========================================================");

        // Corner case: most negative * most negative INT8 value.
        // -128 * -128 = 16384, must not overflow/wrap in the accumulator.
        rst_n = 0; @(posedge clk); rst_n = 1; @(posedge clk);
        en = 1; clear_acc = 1;
        a_in = -8'sd128; b_in = -8'sd128;
        @(posedge clk);
        clear_acc = 0;
        a_in = 0; b_in = 0;
        @(posedge clk);
        check_acc(32'sd16384, "(-128)*(-128) = 16384, no overflow");

        // Corner case: max positive * max positive (127*127=16129), then
        // accumulate a second identical term to check running-sum correctness.
        rst_n = 0; @(posedge clk); rst_n = 1; @(posedge clk);
        en = 1; clear_acc = 1;
        a_in = 8'sd127; b_in = 8'sd127;
        @(posedge clk);
        clear_acc = 0;
        a_in = 8'sd127; b_in = 8'sd127;
        @(posedge clk);
        check_acc(32'sd16129, "127*127 = 16129 (first term)");
        a_in = 0; b_in = 0;
        @(posedge clk);
        check_acc(32'sd32258, "16129*2 = 32258 (accumulated second term)");

        // Corner case: enable-gating -- while en=0, a_reg/b_reg/acc_reg must
        // hold, and no forwarding/accumulation should occur even if a_in/b_in
        // change underneath. (a_reg/b_reg currently hold 0/0, since that was
        // the last value driven before the previous edge in the block above.)
        en = 0;
        a_in = 8'sd99; b_in = 8'sd99;   // should be ignored entirely
        @(posedge clk);
        @(posedge clk);
        check_acc(32'sd32258, "acc unchanged while en=0, regardless of a_in/b_in");
        check_val(a_out, 8'sd0, "a_out holds previous value while en=0");
        check_val(b_out, 8'sd0, "b_out holds previous value while en=0");

        // Corner case: forwarding path -- a_out/b_out must equal what was
        // registered on the previous enabled edge (this is the mechanism
        // the array relies on for PE-to-PE communication).
        en = 1; clear_acc = 1;
        a_in = 8'sd42; b_in = -8'sd17;
        @(posedge clk);
        check_val(a_out, 8'sd42, "a_out forwards registered a_in");
        check_val(b_out, -8'sd17, "b_out forwards registered b_in");

        $display("");
        $display("=========================================================");
        if (errors == 0)
            $display("ALL %0d CHECKS PASSED", checks);
        else
            $display("%0d OF %0d CHECKS FAILED", errors, checks);
        $display("=========================================================");

        if (errors != 0) $fatal(1, "Testbench reported failures");
        $finish;
    end

endmodule
