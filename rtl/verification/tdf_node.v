`include "bist_defs.vh"
// Transition-delay fault model for one node (simulation only).
//
// With TDF_INJECT defined and `active` high, bit `bit_idx` of the node passes
// through an inertial delay of TDF_DELAY_NS in the slow direction only:
//   slow_to_rise = 1 : 0->1 delayed, 1->0 immediate
//   slow_to_rise = 0 : 1->0 delayed, 0->1 immediate
// All other bits, and every bit when inactive, pass straight through.
// `excited` is high while the delayed bit differs from the fault-free value,
// i.e. while the fault effect is present on the node. `selected_raw` is the
// fault-free value of the selected bit (0 when inactive), for testbench checks.
// Without TDF_INJECT the module is a plain wire.
module tdf_node #(
    parameter WIDTH = 8
)(
    input  [WIDTH-1:0] value_in,
    input              active,
    input  [5:0]       bit_idx,
    input              slow_to_rise,
    output [WIDTH-1:0] value_out,
    output             excited,
    output             selected_raw
);
`ifdef TDF_INJECT
    wire [WIDTH-1:0] rise_late, fall_late;
    genvar i;
    generate
        for (i = 0; i < WIDTH; i = i + 1) begin : g_bit
            assign #(`TDF_DELAY_NS, 0) rise_late[i] = value_in[i];
            assign #(0, `TDF_DELAY_NS) fall_late[i] = value_in[i];
        end
    endgenerate

    wire [WIDTH:0]   one_hot  = {{WIDTH{1'b0}}, 1'b1} << bit_idx;
    wire [WIDTH-1:0] bit_mask = active ? one_hot[WIDTH-1:0] : {WIDTH{1'b0}};
    wire [WIDTH-1:0] late     = slow_to_rise ? rise_late : fall_late;

    assign value_out = (value_in & ~bit_mask) | (late & bit_mask);
    assign excited   = |((value_out ^ value_in) & bit_mask);
    assign selected_raw = |(value_in & bit_mask);
`else
    assign value_out = value_in;
    assign excited   = 1'b0;
    assign selected_raw = 1'b0;
`endif
endmodule
