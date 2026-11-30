`timescale 1ns/1ps
`include "bist_defs.vh"
// PE unit test: MAC path, bypass path, independent psum clock, independent
// weight clock, and each stuck-at injection node.
module tb_pe;
    localparam WEIGHT_WIDTH = 8, ACT_WIDTH = 8, PSUM_WIDTH = 24;

    reg wt_clk = 0, main_clk = 0, psum_clk = 0;
    reg [WEIGHT_WIDTH-1:0] weight_in = 0;
    reg [ACT_WIDTH-1:0]    act_in = 0;
    reg [PSUM_WIDTH-1:0]   psum_in = 0, delta_in = 0;
    reg        fault_en = 0;
    reg [3:0]  fault_node = 0;
    reg [5:0]  fault_bit = 0;
    reg        fault_val = 0;
    wire [WEIGHT_WIDTH-1:0] weight_out;
    wire [ACT_WIDTH-1:0]    act_out;
    wire [PSUM_WIDTH-1:0]   psum_out, delta_out;
    integer errors = 0;

    pe dut (.wt_clk(wt_clk), .main_clk(main_clk), .psum_clk(psum_clk),
            .weight_in(weight_in), .act_in(act_in), .psum_in(psum_in), .delta_in(delta_in),
            .weight_out(weight_out), .act_out(act_out), .psum_out(psum_out), .delta_out(delta_out),
            .fault_en(fault_en), .fault_node(fault_node), .fault_bit(fault_bit), .fault_val(fault_val));

    // One edge on the selected clocks.
    task pulse;
        input wt, main, psum;
        begin
            #1 wt_clk = wt; main_clk = main; psum_clk = psum;
            #1 wt_clk = 0;  main_clk = 0;    psum_clk = 0;
        end
    endtask

    task expect_psum_delta;
        input [PSUM_WIDTH-1:0] want_psum, want_delta;
        input [255:0] label;
        begin
            if (psum_out !== want_psum || delta_out !== want_delta) begin
                errors = errors + 1;
                $display("FAIL: %0s psum=%0d(want %0d) delta=%0d(want %0d)", label, psum_out, want_psum, delta_out, want_delta);
            end
        end
    endtask

    initial begin
        // weight/act load, then MAC path: psum = 3*5 + 100
        weight_in = 3; act_in = 5; psum_in = 100; delta_in = 100;
        pulse(1, 1, 1);                          // loads w,a; psum = 0*0 + 100
        expect_psum_delta(100, 100, "first edge uses old w/a");
        pulse(0, 1, 1);                          // psum = 3*5 + 100
        expect_psum_delta(115, 115, "MAC path");
        if (weight_out !== 8'd3 || act_out !== 8'd5) begin errors = errors + 1; $display("FAIL: w/a regs"); end

        // weight clock is independent: weight changes with wt only
        weight_in = 9; pulse(0, 1, 1);
        if (weight_out !== 8'd3) begin errors = errors + 1; $display("FAIL: weight changed without wt_clk"); end
        pulse(1, 0, 0);
        if (weight_out !== 8'd9) begin errors = errors + 1; $display("FAIL: weight not loaded by wt_clk"); end

        // bypass path: psum_in != delta_in selects delta_in, MAC ignored
        psum_in = 7; delta_in = 42;
        pulse(0, 1, 1);
        expect_psum_delta(42, 42, "bypass path");

        // psum clock gated off: delta follows the mux, psum holds
        psum_in = 7; delta_in = 60;
        pulse(0, 1, 0);
        expect_psum_delta(42, 60, "psum held, delta clocked");
        psum_in = 60;  delta_in = 60;            // match: MAC path again, w=9 a=5
        pulse(0, 1, 0);
        expect_psum_delta(42, 9*5 + 60, "delta MAC with psum held");

        // stuck-at injection: comparator stuck at 1 forces MAC path despite mismatch
        psum_in = 1; delta_in = 2; fault_en = 1; fault_node = `FAULT_NODE_COMPARATOR; fault_val = 1;
        pulse(0, 1, 1);
        expect_psum_delta(9*5 + 1, 9*5 + 1, "comparator stuck-at-1");
        fault_node = `FAULT_NODE_COMPARATOR; fault_val = 0; psum_in = 4; delta_in = 4;  // stuck 0 -> bypass
        pulse(0, 1, 1);
        expect_psum_delta(4, 4, "comparator stuck-at-0 bypasses (delta_in)");

        // adder bit 1 stuck-at-1 / mux bit 0 stuck-at-0
        fault_node = `FAULT_NODE_ADDER; fault_bit = 1; fault_val = 1; psum_in = 0; delta_in = 0;
        pulse(0, 1, 1);
        expect_psum_delta((9*5) | 2, (9*5) | 2, "adder bit stuck-at-1");
        fault_node = `FAULT_NODE_MUX_OUT; fault_bit = 0; fault_val = 0; psum_in = 4; delta_in = 4;
        pulse(0, 1, 1);
        expect_psum_delta((9*5 + 4) & ~1, (9*5 + 4) & ~1, "mux bit stuck-at-0");

        // fault_en low: no effect
        fault_en = 0; psum_in = 10; delta_in = 10;
        pulse(0, 1, 1);
        expect_psum_delta(9*5 + 10, 9*5 + 10, "faults off");

        if (errors == 0) $display("PASS: tb_pe");
        else             $display("FAIL: tb_pe errors=%0d", errors);
        $finish;
    end
endmodule
