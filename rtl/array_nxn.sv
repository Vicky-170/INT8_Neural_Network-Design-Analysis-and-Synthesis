`timescale 1ns / 1ps

module array_nxn #(
    parameter int N          = 4,     
    parameter int data_width = 8,
    parameter int acc_width  = 32,
    parameter int cyc_width  = 8  
) (
    input  logic clk,
    input  logic rst_n,
    input  logic start,

    input  logic signed [N*N*data_width-1:0] a_flat,
    input  logic signed [N*N*data_width-1:0] b_flat,

    output logic signed [N*N*acc_width-1:0]  c_flat,
    output logic                             done
);

    logic signed [data_width-1:0] a_rows [0:N-1][0:N-1];
    logic signed [data_width-1:0] b_cols [0:N-1][0:N-1];
    logic signed [acc_width-1:0]  c      [0:N-1][0:N-1];

    genvar ur, uc;
    generate
        for (ur = 0; ur < N; ur = ur + 1) begin : g_unflat_row
            for (uc = 0; uc < N; uc = uc + 1) begin : g_unflat_col
                assign a_rows[ur][uc] = a_flat[((ur*N+uc)+1)*data_width-1 -: data_width];
                assign b_cols[ur][uc] = b_flat[((ur*N+uc)+1)*data_width-1 -: data_width];
            end
        end
    endgenerate

    genvar fr, fc;
    generate
        for (fr = 0; fr < N; fr = fr + 1) begin : g_flat_row
            for (fc = 0; fc < N; fc = fc + 1) begin : g_flat_col
                assign c_flat[((fr*N+fc)+1)*acc_width-1 -: acc_width] = c[fr][fc];
            end
        end
    endgenerate

    localparam int TOTAL_CYCLES = 3*N - 1;  // will be verified/corrected by simulation for N=4

    logic active;
    logic [cyc_width-1:0] cyc_reg;      
    logic [cyc_width-1:0] cyc;          

    assign cyc = start ? '0 : cyc_reg;
    logic en;
    assign en = start || active;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            active  <= 1'b0;
            cyc_reg <= '0;
            done    <= 1'b0;
        end else begin
            if (start) begin
                active  <= 1'b1;
                cyc_reg <= '0;
                done    <= 1'b0;
            end else if (active) begin
                if (cyc == TOTAL_CYCLES - 1) begin
                    active <= 1'b0;
                    done   <= 1'b1;
                end else begin
                    cyc_reg <= cyc + 1'b1;
                end
            end
        end
    end

    logic signed [data_width-1:0] a_edge [0:N-1];  
    logic signed [data_width-1:0] b_edge [0:N-1];  

    genvar gi;
    generate
        for (gi = 0; gi < N; gi = gi + 1) begin : g_edge
            logic [cyc_width-1:0] k_a, k_b;
            logic in_range_a, in_range_b;

            assign in_range_a = (cyc >= gi) && ((cyc - gi) < N);
            assign in_range_b = (cyc >= gi) && ((cyc - gi) < N);
            assign k_a = cyc - gi;
            assign k_b = cyc - gi;

            always_comb begin
                if (in_range_a)
                    a_edge[gi] = a_rows[gi][k_a];
                else
                    a_edge[gi] = '0;

                if (in_range_b)
                    b_edge[gi] = b_cols[gi][k_b];
                else
                    b_edge[gi] = '0;
            end
        end
    endgenerate


    logic clear_acc [0:N-1][0:N-1];
    genvar cr, cc;
    generate
        for (cr = 0; cr < N; cr = cr + 1) begin : g_clear_row
            for (cc = 0; cc < N; cc = cc + 1) begin : g_clear_col
                assign clear_acc[cr][cc] = en && (cyc == (cr + cc));
            end
        end
    endgenerate


    logic signed [data_width-1:0] a_link [0:N-1][0:N-1];  // a_link[r][c] = PE(r,c).a_out
    logic signed [data_width-1:0] b_link [0:N-1][0:N-1];  // b_link[r][c] = PE(r,c).b_out

    genvar r, cidx;
    generate
        for (r = 0; r < N; r = r + 1) begin : g_row
            for (cidx = 0; cidx < N; cidx = cidx + 1) begin : g_col
                logic signed [data_width-1:0] a_in_sel;
                logic signed [data_width-1:0] b_in_sel;

                if (cidx == 0)
                    assign a_in_sel = a_edge[r];
                else
                    assign a_in_sel = a_link[r][cidx-1];

                if (r == 0)
                    assign b_in_sel = b_edge[cidx];
                else
                    assign b_in_sel = b_link[r-1][cidx];

                pe #(.data_width(data_width), .acc_width(acc_width)) pe_inst (
                    .clk(clk), .rst_n(rst_n), .en(en),
                    .clear_acc(clear_acc[r][cidx]),
                    .a_in(a_in_sel), .b_in(b_in_sel),
                    .a_out(a_link[r][cidx]), .b_out(b_link[r][cidx]),
                    .acc_out(c[r][cidx])
                );
            end
        end
    endgenerate

endmodule

