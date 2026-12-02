// =============================================================================
// tb_pe_random.sv -- Randomized cross-check testbench for the PE module
// =============================================================================
// Phase 3 sub-stage 3.13 (rigorous version): rather than a handful of
// hand-picked values, this testbench drives N_TRIALS random INT8 x INT8
// MAC sequences into the PE and logs the exact operand sequence used for
// each trial, plus the resulting accumulator value after every term. A
// companion Python script (compare_pe_vs_golden.py) re-computes the same
// sequences using plain Python integer arithmetic and diffs the two -- an
// automated, scalable version of "compare RTL against Python" rather than
// relying on a handful of manually transcribed expected values.
// =============================================================================

`timescale 1ns / 1ps

module tb_pe_random;

    localparam int DATA_WIDTH = 8;
    localparam int ACC_WIDTH  = 32;
    localparam int N_TRIALS   = 500;   // independent MAC sequences
    localparam int SEQ_LEN    = 8;     // terms accumulated per trial (matches max array size N=8)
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

    pe #(.DATA_WIDTH(DATA_WIDTH), .ACC_WIDTH(ACC_WIDTH)) dut (
        .clk(clk), .rst_n(rst_n), .en(en), .clear_acc(clear_acc),
        .a_in(a_in), .b_in(b_in),
        .a_out(a_out), .b_out(b_out), .acc_out(acc_out)
    );

    initial clk = 0;
    always #(CLK_PERIOD/2) clk = ~clk;

    integer seed = 32'hC0FFEE;
    integer logfile;

    // Per-trial operand storage so we can log the full sequence used,
    // not just the final result -- lets the Python side reconstruct and
    // verify EVERY intermediate accumulator value, not only the final one.
    logic signed [DATA_WIDTH-1:0] a_seq [0:SEQ_LEN-1];
    logic signed [DATA_WIDTH-1:0] b_seq [0:SEQ_LEN-1];

    initial begin
        logfile = $fopen("pe_random_trace.csv", "w");
        $fwrite(logfile, "trial,term_idx,a,b,acc_after\n");

        rst_n = 0; en = 0; clear_acc = 0; a_in = 0; b_in = 0;
        @(posedge clk); @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        for (int t = 0; t < N_TRIALS; t++) begin
            // Pre-generate this trial's full operand sequence up front,
            // so the log can record exactly what was applied.
            for (int k = 0; k < SEQ_LEN; k++) begin
                a_seq[k] = $random(seed) % 256;
                b_seq[k] = $random(seed) % 256;
            end

            en = 1;
            clear_acc = 1;
            a_in = a_seq[0];
            b_in = b_seq[0];
            @(posedge clk);   // registers term 0 into a_reg/b_reg; acc cleared
            clear_acc = 0;

            for (int k = 1; k <= SEQ_LEN; k++) begin
                if (k < SEQ_LEN) begin
                    a_in = a_seq[k];
                    b_in = b_seq[k];
                end else begin
                    a_in = 0;
                    b_in = 0;
                end
                @(posedge clk);  // MAC resolves for term (k-1) using previously-registered values
                $fwrite(logfile, "%0d,%0d,%0d,%0d,%0d\n", t, k-1, a_seq[k-1], b_seq[k-1], acc_out);
            end
        end

        $fclose(logfile);
        $display("Wrote %0d trials x %0d terms to pe_random_trace.csv", N_TRIALS, SEQ_LEN);
        $finish;
    end

endmodule
