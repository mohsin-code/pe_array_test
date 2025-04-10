module pe (
    input clk, gated_clk, rst,
    
    input [7:0] weight_in,
    input [7:0] iact_in,
    input [23:0] psum_in,
    
    output [7:0] weight_out,
    output [7:0] iact_out,
    output [23:0] psum_out,
    
    output [23:0] delta_out
);
    reg [7:0] weight_reg;
    reg [7:0] iact_reg;
    reg [23:0] psum_reg;
    reg [23:0] delta_reg;
    
    wire [15:0] mult_result;
    wire [23:0] sum_result;
    wire comp_result;
    
    assign mult_result = weight_reg * iact_reg;
    assign sum_result = mult_result + psum_in;
    
    // Timing error detection
    assign comp_result = (psum_reg == delta_reg);
    
    // Output based on timing error
    // 1 → normal path, 0 → bypass MAC and use delta_reg value
    assign psum_out = comp_result ? sum_result : delta_reg;
    
    assign weight_out = weight_reg;
    assign iact_out = iact_reg;
    assign delta_out = delta_reg;
    
    always @(posedge clk) begin
        if (rst) begin
            weight_reg <= 8'b0;
            iact_reg <= 8'b0;
        end else begin
            weight_reg <= weight_in;
            iact_reg <= iact_in;
        end
    end
    
    always @(posedge gated_clk) begin
        if (rst) begin
            psum_reg <= 24'b0;
        end else begin
            psum_reg <= psum_out;
        end
    end
    
    always @(negedge clk) begin
        if (rst) begin
            delta_reg <= 24'b0;
        end else begin
            delta_reg <= psum_reg;
        end
    end
endmodule
