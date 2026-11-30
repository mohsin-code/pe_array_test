// 64-bit Galois LFSR that advances STEPS_PER_PATTERN bits per `step`, so each
// step yields a fresh, decorrelated 64-bit test word.
// Polynomial x^64 + x^63 + x^61 + x^60 + 1 (maximal length).
module lfsr_pattern_gen #(
    parameter LFSR_WIDTH         = 64,
    parameter STEPS_PER_PATTERN  = 64,
    parameter [63:0] FEEDBACK_MASK = 64'hB000_0000_0000_0001,
    parameter [63:0] SEED          = 64'hACE1_5EED_1234_ABCD
)(
    input                   clk,
    input                   load_seed,
    input                   step,
    output reg [LFSR_WIDTH-1:0] state,
    output [LFSR_WIDTH-1:0] next_state
);
    function [LFSR_WIDTH-1:0] advance;
        input [LFSR_WIDTH-1:0] value;
        integer idx;
        begin
            advance = value;
            for (idx = 0; idx < STEPS_PER_PATTERN; idx = idx + 1)
                advance = {advance[LFSR_WIDTH-2:0], 1'b0} ^ (advance[LFSR_WIDTH-1] ? FEEDBACK_MASK[LFSR_WIDTH-1:0] : {LFSR_WIDTH{1'b0}});
        end
    endfunction

    assign next_state = advance(state);

    always @(posedge clk) begin
        if (load_seed)  state <= SEED[LFSR_WIDTH-1:0];
        else if (step)  state <= next_state;
    end
endmodule
