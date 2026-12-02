`timescale 1ns/1ps

module pe #(
    parameter int data_width = 8,
    parameter int acc_width  = 32
) (
    input  logic clk,
    input  logic rst_n,
    input  logic en,
    input  logic clear_acc,

    input  logic signed [data_width-1:0] a_in,
    input  logic signed [data_width-1:0] b_in,

    output logic signed [data_width-1:0] a_out,
    output logic signed [data_width-1:0] b_out,
    output logic signed [acc_width-1:0]  acc_out
);

    logic signed [data_width-1:0] a_reg;
    logic signed [data_width-1:0] b_reg;

    logic signed [2*data_width-1:0] product;
    logic signed [acc_width-1:0] product_ext;


    logic [acc_width-1:0] acc_sum_reg;
    logic [acc_width-1:0] acc_carry_reg;

    logic [acc_width-1:0] csa_sum;
    logic [acc_width-1:0] csa_carry;


    assign product     = a_reg * b_reg;
    assign product_ext = product;


    always_comb begin
        csa_sum   = acc_sum_reg ^ acc_carry_reg
                                  ^ $unsigned(product_ext);

        csa_carry = (
            (acc_sum_reg & acc_carry_reg) |
            (acc_sum_reg & $unsigned(product_ext)) |
            (acc_carry_reg & $unsigned(product_ext))
        ) << 1;
    end


    assign acc_out = $signed(acc_sum_reg + acc_carry_reg);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a_reg        <= '0;
            b_reg        <= '0;
            acc_sum_reg  <= '0;
            acc_carry_reg <= '0;
        end else if (en) begin
            a_reg <= a_in;
            b_reg <= b_in;

            if (clear_acc) begin
                acc_sum_reg   <= '0;
                acc_carry_reg <= '0;
            end else begin
                acc_sum_reg   <= csa_sum;
                acc_carry_reg <= csa_carry;
            end
        end
    end

    assign a_out = a_reg;
    assign b_out = b_reg;

endmodule

