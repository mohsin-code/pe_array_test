module pe (
    input clk, rst, gated_clk,
    
    input [7:0] weight_in, iact_in,
    input [23:0] psum_in,
    
    output [7:0] weight_out, iact_out,
    output [23:0] psum_out, delta_out
);
    reg [7:0] weight_reg, iact_reg;
    reg [23:0] psum_reg, delta_reg;
    wire comp_result = (psum_reg == delta_reg);
    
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
            // 1 → normal path, 0 → bypass MAC and use delta_reg value
            if (comp_result) begin
                psum_reg <= (weight_reg * iact_reg) + psum_in;
            end else begin
                psum_reg <= delta_reg;
            end
        end
    end
    
    always @(negedge gated_clk) begin
        if (rst) begin
            delta_reg <= 24'b0;
        end else begin
            delta_reg <= psum_reg;
        end 
    end
    
    assign psum_out = psum_reg;
    assign weight_out = weight_reg;
    assign iact_out = iact_reg;
    assign delta_out = delta_reg;
endmodule
