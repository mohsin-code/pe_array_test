// Latch-based integrated clock gate (glitch-free AND gate).
// The enable is latched while clk is low, so changing enable while clk is
// high never produces a runt pulse. Enable set before a rising edge takes
// effect on that edge.
module clock_gate (
    input  clk,
    input  enable,
    output gated_clk
);
    reg enable_latched;

    // synthesis translate_off
    initial enable_latched = 1'b0;
    // synthesis translate_on

    always @(clk or enable) begin
        if (!clk) enable_latched = enable;
    end

    assign gated_clk = clk & enable_latched;
endmodule
