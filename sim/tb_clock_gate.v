`timescale 1ns/1ps
// Clock gate: enable changes while clk is high must not glitch or truncate pulses;
// enable set before a rising edge takes effect on that edge.
module tb_clock_gate;
    reg  clk = 1'b0;
    reg  enable = 1'b0;
    wire gated_clk;
    integer errors = 0;
    integer rise_count = 0;

    clock_gate dut (.clk(clk), .enable(enable), .gated_clk(gated_clk));

    always #5 clk = ~clk;                 // rising edges at 5, 15, 25, ...
    always @(posedge gated_clk) rise_count = rise_count + 1;

    task check;
        input condition;
        input [255:0] label;
        begin
            if (!condition) begin
                errors = errors + 1;
                $display("FAIL: %0s at t=%0t", label, $time);
            end
        end
    endtask

    initial begin
        #7  enable = 1'b1;                // clk high: must not start a pulse now
        #1  check(gated_clk === 1'b0, "no pulse when enabled mid-high");
        #8  check(rise_count == 1,    "pulse on next edge (t=15)");
        #2  check(gated_clk === 1'b1, "pulse high at t=17");
        enable = 1'b0;                    // clk high: must not truncate the pulse
        #1  check(gated_clk === 1'b1, "pulse not truncated by disable");
        #3  check(gated_clk === 1'b0, "pulse ends with clk fall (t=20)");
        #20 check(rise_count == 1,    "no pulse while disabled");
        enable = 1'b1;                    // t=42: clk low, effective on edge at t=45
        #4  check(rise_count == 2,    "edge right after enable");
        #50;
        if (errors == 0) $display("PASS: tb_clock_gate");
        else             $display("FAIL: tb_clock_gate errors=%0d", errors);
        $finish;
    end
endmodule
