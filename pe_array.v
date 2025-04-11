module pe_array (
    input clk, clk_gate_en, rst,
    
    input [7:0] weight_in_0, weight_in_1, weight_in_2, weight_in_3,
    input [7:0] iact_in_0, iact_in_1, iact_in_2, iact_in_3,
    input [23:0] psum_in_0, psum_in_1, psum_in_2, psum_in_3,
    
    output [7:0] weight_out_0, weight_out_1, weight_out_2, weight_out_3,
    output [7:0] iact_out_0, iact_out_1, iact_out_2, iact_out_3,
    output [23:0] psum_out_0, psum_out_1, psum_out_2, psum_out_3,
    
    output [23:0] delta_out_0_0, delta_out_0_1, delta_out_0_2, delta_out_0_3,
    output [23:0] delta_out_1_0, delta_out_1_1, delta_out_1_2, delta_out_1_3,
    output [23:0] delta_out_2_0, delta_out_2_1, delta_out_2_2, delta_out_2_3,
    output [23:0] delta_out_3_0, delta_out_3_1, delta_out_3_2, delta_out_3_3
);
    wire gated_clk = clk & clk_gate_en;
    
    wire [7:0] weight0_cn_1, weight0_cn_2, weight0_cn_3;
    wire [7:0] weight1_cn_1, weight1_cn_2, weight1_cn_3;
    wire [7:0] weight2_cn_1, weight2_cn_2, weight2_cn_3;
    wire [7:0] weight3_cn_1, weight3_cn_2, weight3_cn_3;
    
    wire [7:0] iact1_cn_0, iact1_cn_1, iact1_cn_2, iact1_cn_3;
    wire [7:0] iact2_cn_0, iact2_cn_1, iact2_cn_2, iact2_cn_3;
    wire [7:0] iact3_cn_0, iact3_cn_1, iact3_cn_2, iact3_cn_3;
    
    wire [23:0] psum1_cn_0, psum1_cn_1, psum1_cn_2, psum1_cn_3;
    wire [23:0] psum2_cn_0, psum2_cn_1, psum2_cn_2, psum2_cn_3;
    wire [23:0] psum3_cn_0, psum3_cn_1, psum3_cn_2, psum3_cn_3;
    
    pe pe_0_0 (clk, rst, gated_clk, weight_in_0 , iact_in_0 , psum_in_0 , weight0_cn_1, iact1_cn_0, psum1_cn_0, delta_out_0_0);    
    pe pe_0_1 (clk, rst, gated_clk, weight0_cn_1, iact_in_1 , psum_in_1 , weight0_cn_2, iact1_cn_1, psum1_cn_1, delta_out_0_1);    
    pe pe_0_2 (clk, rst, gated_clk, weight0_cn_2, iact_in_2 , psum_in_2 , weight0_cn_3, iact1_cn_2, psum1_cn_2, delta_out_0_2);    
    pe pe_0_3 (clk, rst, gated_clk, weight0_cn_3, iact_in_3 , psum_in_3 , weight_out_0, iact1_cn_3, psum_out_0, delta_out_0_3);    
    pe pe_1_0 (clk, rst, gated_clk, weight_in_1 , iact1_cn_0, psum1_cn_0, weight1_cn_1, iact2_cn_0, psum2_cn_0, delta_out_1_0);    
    pe pe_1_1 (clk, rst, gated_clk, weight1_cn_1, iact1_cn_1, psum1_cn_1, weight1_cn_2, iact2_cn_1, psum2_cn_1, delta_out_1_1);    
    pe pe_1_2 (clk, rst, gated_clk, weight1_cn_2, iact1_cn_2, psum1_cn_2, weight1_cn_3, iact2_cn_2, psum2_cn_2, delta_out_1_2);    
    pe pe_1_3 (clk, rst, gated_clk, weight1_cn_3, iact1_cn_3, psum1_cn_3, weight_out_1, iact2_cn_3, psum_out_1, delta_out_1_3);    
    pe pe_2_0 (clk, rst, gated_clk, weight_in_2 , iact2_cn_0, psum2_cn_0, weight2_cn_1, iact3_cn_0, psum3_cn_0, delta_out_2_0);    
    pe pe_2_1 (clk, rst, gated_clk, weight2_cn_1, iact2_cn_1, psum2_cn_1, weight2_cn_2, iact3_cn_1, psum3_cn_1, delta_out_2_1);    
    pe pe_2_2 (clk, rst, gated_clk, weight2_cn_2, iact2_cn_2, psum2_cn_2, weight2_cn_3, iact3_cn_2, psum3_cn_2, delta_out_2_2);    
    pe pe_2_3 (clk, rst, gated_clk, weight2_cn_3, iact2_cn_3, psum2_cn_3, weight_out_2, iact3_cn_3, psum_out_2, delta_out_2_3);    
    pe pe_3_0 (clk, rst, gated_clk, weight_in_3 , iact3_cn_0, psum3_cn_0, weight3_cn_1, iact_out_0, psum4_cn_0, delta_out_3_0);    
    pe pe_3_1 (clk, rst, gated_clk, weight3_cn_1, iact3_cn_1, psum3_cn_1, weight3_cn_2, iact_out_1, psum4_cn_1, delta_out_3_1);    
    pe pe_3_2 (clk, rst, gated_clk, weight3_cn_2, iact3_cn_2, psum3_cn_2, weight3_cn_3, iact_out_2, psum4_cn_2, delta_out_3_2);    
    pe pe_3_3 (clk, rst, gated_clk, weight3_cn_3, iact3_cn_3, psum3_cn_3, weight_out_3, iact_out_3, psum_out_3, delta_out_3_3);
    
endmodule