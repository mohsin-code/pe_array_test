`timescale 1ns/1ps
`include "bist_defs.vh"
// Directed check of the transition-delay model (build with +define+TDF_INJECT):
// the selected bit lags by TDF_DELAY_NS only in the slow direction, other bits
// and the inactive case pass straight through, and `excited` marks the lag.
module tb_tdf_node;
    localparam WIDTH = 4;
    reg  [WIDTH-1:0] value_in = 0;
    reg              active = 0, slow_to_rise = 1;
    reg  [5:0]       bit_idx = 2;
    wire [WIDTH-1:0] value_out;
    wire             excited;
    integer errors = 0;

    tdf_node #(.WIDTH(WIDTH)) dut (.value_in(value_in), .active(active), .bit_idx(bit_idx),
                                   .slow_to_rise(slow_to_rise), .value_out(value_out), .excited(excited));

    task check;
        input [WIDTH-1:0] want;
        input             want_excited;
        input [255:0]     label;
        begin
            if (value_out !== want || excited !== want_excited) begin
                errors = errors + 1;
                $display("FAIL: %0s at t=%0t out=%b want %b excited=%b", label, $time, value_out, want, excited);
            end
        end
    endtask

    initial begin
`ifndef TDF_INJECT
        $display("FAIL: tb_tdf_node needs +define+TDF_INJECT");
        $finish;
`endif
        #20;
        // inactive: no delay at all
        value_in = 4'b1111; #1 check(4'b1111, 0, "inactive rise passes");
        value_in = 4'b0000; #1 check(4'b0000, 0, "inactive fall passes");
        #20;

        // slow-to-rise on bit 2
        active = 1; slow_to_rise = 1; #20;
        value_in = 4'b0100;
        #1                    check(4'b0000, 1, "STR: bit 2 still low");
        #(`TDF_DELAY_NS - 2)  check(4'b0000, 1, "STR: still low before delay");
        #2                    check(4'b0100, 0, "STR: high after delay");
        value_in = 4'b0000;
        #1                    check(4'b0000, 0, "STR: fall is immediate");
        value_in = 4'b1011;   // other bits rise: no delay
        #1                    check(4'b1011, 0, "STR: other bits immediate");
        value_in = 4'b0000; #20;

        // slow-to-fall on bit 2
        slow_to_rise = 0; value_in = 4'b0100; #1 check(4'b0100, 0, "STF: rise is immediate");
        #20 value_in = 4'b0000;
        #1                    check(4'b0100, 1, "STF: bit 2 still high");
        #(`TDF_DELAY_NS - 2)  check(4'b0100, 1, "STF: still high before delay");
        #2                    check(4'b0000, 0, "STF: low after delay");

        // a pulse shorter than the delay is swallowed (inertial)
        slow_to_rise = 1; #20 value_in = 4'b0100; #5 value_in = 4'b0000;
        #(`TDF_DELAY_NS + 2)  check(4'b0000, 0, "STR: short pulse filtered");

        if (errors == 0) $display("PASS: tb_tdf_node (delay %0d ns)", `TDF_DELAY_NS);
        else             $display("FAIL: tb_tdf_node errors=%0d", errors);
        $finish;
    end
endmodule
