// Multiple-input signature register (Galois form).
// signature <= (signature << 1) ^ (msb ? FEEDBACK_MASK : 0) ^ data_in
// Default polynomial x^48 + x^47 + x^21 + x^20 + 1 (maximal length).
module misr #(
    parameter MISR_WIDTH = 48,
    parameter [MISR_WIDTH-1:0] FEEDBACK_MASK = 48'h8000_0030_0001
)(
    input                   clk,
    input                   clear,
    input                   sample_en,
    input  [MISR_WIDTH-1:0] data_in,
    output reg [MISR_WIDTH-1:0] signature
);
    always @(posedge clk) begin
        if (clear)
            signature <= {MISR_WIDTH{1'b0}};
        else if (sample_en)
            signature <= ({signature[MISR_WIDTH-2:0], 1'b0}
                          ^ (signature[MISR_WIDTH-1] ? FEEDBACK_MASK : {MISR_WIDTH{1'b0}})
                          ^ data_in);
    end
endmodule
