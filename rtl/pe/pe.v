`include "bist_defs.vh"
// Low-power (ThUnderVolt-style) weight-stationary PE with delta register and
// comparator-controlled bypass, as in Lee et al., "A Robust Test Architecture
// for Low-Power AI Accelerators" (TCAD 2025).
//
//   inputs_match = (psum_in == delta_in)         comparator on the upstream registers
//   next_value   = inputs_match ? w*a + psum_in  // MAC path
//                              : delta_in        // bypass path
//   psum_reg  <= next_value   on psum_clk  (the one clock the DFT gates)
//   delta_reg <= next_value   on main_clk  (keeps shifting when psum_clk is held)
//
// No scan, no test mux, no extra control in the PE: test data is shifted
// through these functional paths.
//
// Dataflow: weights shift down a column, activations shift left to right along
// a row, psum/delta shift down a column.
//
// fault_* inputs are simulation-only stuck-at injection (tie to 0 in silicon;
// synthesis removes the logic).
module pe #(
    parameter WEIGHT_WIDTH = 8,
    parameter ACT_WIDTH    = 8,
    parameter PSUM_WIDTH   = 24
)(
    input                     wt_clk,
    input                     main_clk,
    input                     psum_clk,

    input  [WEIGHT_WIDTH-1:0] weight_in,
    input  [ACT_WIDTH-1:0]    act_in,
    input  [PSUM_WIDTH-1:0]   psum_in,
    input  [PSUM_WIDTH-1:0]   delta_in,

    output [WEIGHT_WIDTH-1:0] weight_out,
    output [ACT_WIDTH-1:0]    act_out,
    output [PSUM_WIDTH-1:0]   psum_out,
    output [PSUM_WIDTH-1:0]   delta_out,

    input                     fault_en,
    input  [3:0]              fault_node,
    input  [5:0]              fault_bit,
    input                     fault_val
);
    reg [WEIGHT_WIDTH-1:0] weight_reg;
    reg [ACT_WIDTH-1:0]    act_reg;
    reg [PSUM_WIDTH-1:0]   psum_reg;
    reg [PSUM_WIDTH-1:0]   delta_reg;

`ifdef RANDOM_INIT
    // Power-up state is arbitrary in silicon; the BIST must not depend on it.
    initial begin
        weight_reg = $random; act_reg   = $random;
        psum_reg   = $random; delta_reg = $random;
    end
`else
    // synthesis translate_off
    initial begin
        weight_reg = 0; act_reg = 0; psum_reg = 0; delta_reg = 0;
    end
    // synthesis translate_on
`endif

    // Stuck-at on one bit of a node; bit_idx beyond the node width has no effect.
    function [31:0] inject;
        input [31:0] value;
        input        active;
        input [5:0]  bit_idx;
        input        stuck_val;
        reg   [31:0] bit_mask;
        begin
            bit_mask = 32'd1 << bit_idx;
            inject = !active ? value : (stuck_val ? (value | bit_mask) : (value & ~bit_mask));
        end
    endfunction

    wire [WEIGHT_WIDTH-1:0] weight_sa = inject(weight_reg, fault_en && fault_node == `FAULT_NODE_WEIGHT_REG, fault_bit, fault_val);
    wire [ACT_WIDTH-1:0]    act_sa    = inject(act_reg,    fault_en && fault_node == `FAULT_NODE_ACT_REG,    fault_bit, fault_val);
    wire [PSUM_WIDTH-1:0]   psum_sa   = inject(psum_reg,   fault_en && fault_node == `FAULT_NODE_PSUM_REG,   fault_bit, fault_val);
    wire [PSUM_WIDTH-1:0]   delta_sa  = inject(delta_reg,  fault_en && fault_node == `FAULT_NODE_DELTA_REG,  fault_bit, fault_val);

    // Transition-delay faults (simulation only, TDF_INJECT): tdf_node delays one
    // bit of a node in the slow direction; passthrough otherwise.
    wire tdf_on = fault_en && fault_node >= `FAULT_NODE_TDF_BASE;
    wire [3:0] tdf_node_sel = fault_node - `FAULT_NODE_TDF_BASE;
    wire [7:0] tdf_excited_node;
    wire tdf_excited = |tdf_excited_node;
    wire [7:0] tdf_selected_node;
    wire tdf_selected_raw = |tdf_selected_node;

    wire [WEIGHT_WIDTH-1:0] weight_q;
    wire [ACT_WIDTH-1:0]    act_q;
    wire [PSUM_WIDTH-1:0]   psum_q, delta_q;
    tdf_node #(.WIDTH(WEIGHT_WIDTH)) u_tdf_weight (.value_in(weight_sa), .active(tdf_on && tdf_node_sel == `FAULT_NODE_WEIGHT_REG), .bit_idx(fault_bit), .slow_to_rise(fault_val), .value_out(weight_q), .excited(tdf_excited_node[0]), .selected_raw(tdf_selected_node[0]));
    tdf_node #(.WIDTH(ACT_WIDTH))    u_tdf_act    (.value_in(act_sa),    .active(tdf_on && tdf_node_sel == `FAULT_NODE_ACT_REG),    .bit_idx(fault_bit), .slow_to_rise(fault_val), .value_out(act_q),    .excited(tdf_excited_node[1]), .selected_raw(tdf_selected_node[1]));
    tdf_node #(.WIDTH(PSUM_WIDTH))   u_tdf_psum   (.value_in(psum_sa),   .active(tdf_on && tdf_node_sel == `FAULT_NODE_PSUM_REG),   .bit_idx(fault_bit), .slow_to_rise(fault_val), .value_out(psum_q),   .excited(tdf_excited_node[2]), .selected_raw(tdf_selected_node[2]));
    tdf_node #(.WIDTH(PSUM_WIDTH))   u_tdf_delta  (.value_in(delta_sa),  .active(tdf_on && tdf_node_sel == `FAULT_NODE_DELTA_REG),  .bit_idx(fault_bit), .slow_to_rise(fault_val), .value_out(delta_q),  .excited(tdf_excited_node[3]), .selected_raw(tdf_selected_node[3]));

    wire [WEIGHT_WIDTH+ACT_WIDTH-1:0] product_sa = inject(weight_q * act_q, fault_en && fault_node == `FAULT_NODE_PRODUCT, fault_bit, fault_val);
    wire [WEIGHT_WIDTH+ACT_WIDTH-1:0] product;
    tdf_node #(.WIDTH(WEIGHT_WIDTH+ACT_WIDTH)) u_tdf_product (.value_in(product_sa), .active(tdf_on && tdf_node_sel == `FAULT_NODE_PRODUCT), .bit_idx(fault_bit), .slow_to_rise(fault_val), .value_out(product), .excited(tdf_excited_node[4]), .selected_raw(tdf_selected_node[4]));

    wire [PSUM_WIDTH-1:0] mac_sum_sa = inject(product + psum_in, fault_en && fault_node == `FAULT_NODE_ADDER, fault_bit, fault_val);
    wire [PSUM_WIDTH-1:0] mac_sum;
    tdf_node #(.WIDTH(PSUM_WIDTH)) u_tdf_adder (.value_in(mac_sum_sa), .active(tdf_on && tdf_node_sel == `FAULT_NODE_ADDER), .bit_idx(fault_bit), .slow_to_rise(fault_val), .value_out(mac_sum), .excited(tdf_excited_node[5]), .selected_raw(tdf_selected_node[5]));

    wire inputs_match = (psum_in == delta_in);
    wire use_mac_path_sa = (fault_en && fault_node == `FAULT_NODE_COMPARATOR) ? fault_val : inputs_match;
    wire use_mac_path;
    tdf_node #(.WIDTH(1)) u_tdf_comparator (.value_in(use_mac_path_sa), .active(tdf_on && tdf_node_sel == `FAULT_NODE_COMPARATOR), .bit_idx(fault_bit), .slow_to_rise(fault_val), .value_out(use_mac_path), .excited(tdf_excited_node[6]), .selected_raw(tdf_selected_node[6]));

    wire [PSUM_WIDTH-1:0] next_value_sa = inject(use_mac_path ? mac_sum : delta_in,
                                                 fault_en && fault_node == `FAULT_NODE_MUX_OUT, fault_bit, fault_val);
    wire [PSUM_WIDTH-1:0] next_value;
    tdf_node #(.WIDTH(PSUM_WIDTH)) u_tdf_mux (.value_in(next_value_sa), .active(tdf_on && tdf_node_sel == `FAULT_NODE_MUX_OUT), .bit_idx(fault_bit), .slow_to_rise(fault_val), .value_out(next_value), .excited(tdf_excited_node[7]), .selected_raw(tdf_selected_node[7]));

    always @(posedge wt_clk) weight_reg <= weight_in;
    always @(posedge main_clk) begin
        act_reg   <= act_in;
        delta_reg <= next_value;
    end
    always @(posedge psum_clk) psum_reg <= next_value;

    assign weight_out = weight_q;
    assign act_out    = act_q;
    assign psum_out   = psum_q;
    assign delta_out  = delta_q;
endmodule
