module pe (
    input clk, rst, psum_rst,

    input [7:0] weight_in,
    input [7:0] iact_in,
    input [23:0] psum_in,
    
    output [7:0] weight_out,
    output [7:0] activation_out,
    output [23:0] partial_sum_out,
    
    output [23:0] delta_out
);
    reg [7:0] weight_reg;
    reg [7:0] activation_reg;
    reg [23:0] partial_sum_reg;
    reg [23:0] delta_reg;
    
    wire [15:0] mult_result;
    wire [23:0] sum_result;
    wire comp_result;
    
    assign mult_result = weight_reg * activation_reg;
    assign sum_result = mult_result + partial_sum_in;
    
    assign comp_result = (partial_sum_reg == delta_reg);
    
    // Output selection based on comparator result
    // If comp_result is 1, use normal path through MAC
    // If comp_result is 0 (timing error), bypass MAC and use delta_reg value
    assign partial_sum_out = comp_result ? sum_result : delta_reg;
    
    assign weight_out = weight_reg;
    assign activation_out = activation_reg;
    assign delta_out = delta_reg;
    
    always @(posedge clk) begin
        if (reset) begin
            weight_reg <= 8'b0;
            activation_reg <= 8'b0;
            partial_sum_reg <= 24'b0;
            delta_reg <= 24'b0;
        end else if (partial_sum_reset) begin
            partial_sum_reg <= 24'b0;
        end else begin
            weight_reg <= weight_in;
            activation_reg <= activation_in;
            partial_sum_reg <= partial_sum_out;

            delta_reg <= partial_sum_reg;
        end
    end

endmodule