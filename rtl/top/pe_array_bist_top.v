`include "bist_defs.vh"
// PE array with functional-path BIST.
//
// Normal mode (bist busy low): the array is driven by the func_* ports and the
// func_*_en clock controls (the weight clock and main clock controls already
// exist in a weight-stationary design); psum_en is held high, so the added
// DFT gate is transparent.
//
// BIST mode (bist busy high): the test controller drives the array stimulus and
// clock enables, and compacts the bottom-row response into a MISR signature that
// is compared with golden_signature when the run ends.
//
// delta_in is tied to psum_in in normal mode; the BIST drives it separately
// (top-of-column ports only, nothing is added inside the PEs).
module pe_array_bist_top #(
    parameter ROWS              = 4,
    parameter COLS              = 4,
    parameter WEIGHT_WIDTH      = 8,
    parameter ACT_WIDTH         = 8,
    parameter PSUM_WIDTH        = 24,
    parameter NUM_MAC_PATTERNS  = 16,
    parameter ALLOW_WIDE_COLS   = 0
)(
    input clk,
    input rst_n,

    // normal operation
    input                          func_wt_en,
    input                          func_main_en,
    input  [COLS*WEIGHT_WIDTH-1:0] func_weight_in,
    input  [ROWS*ACT_WIDTH-1:0]    func_act_in,
    input  [COLS*PSUM_WIDTH-1:0]   func_psum_in,
    output [COLS*PSUM_WIDTH-1:0]   psum_out,
    output [COLS*PSUM_WIDTH-1:0]   delta_out,

    // BIST
    input                          bist_start,
    output                         bist_busy,
    output                         bist_done,
    output                         bist_pass,
    output [2*PSUM_WIDTH-1:0]      bist_signature,
    input  [2*PSUM_WIDTH-1:0]      bist_golden_signature,
    output [31:0]                  bist_cycle_count,

    // simulation-only fault injection (tie to 0 in silicon)
    input        fault_en,
    input  [7:0] fault_row,
    input  [7:0] fault_col,
    input  [3:0] fault_node,
    input  [5:0] fault_bit,
    input        fault_val
);
    wire                          bist_wt_en, bist_main_en, bist_psum_en;
    wire [COLS*WEIGHT_WIDTH-1:0]  bist_weight_in;
    wire [ROWS*ACT_WIDTH-1:0]     bist_act_in;
    wire [COLS*PSUM_WIDTH-1:0]    bist_psum_in, bist_delta_in;

    test_controller #(
        .ROWS(ROWS), .COLS(COLS), .WEIGHT_WIDTH(WEIGHT_WIDTH), .ACT_WIDTH(ACT_WIDTH),
        .PSUM_WIDTH(PSUM_WIDTH), .NUM_MAC_PATTERNS(NUM_MAC_PATTERNS), .ALLOW_WIDE_COLS(ALLOW_WIDE_COLS)
    ) u_test_controller (
        .clk(clk), .rst_n(rst_n), .start(bist_start),
        .busy(bist_busy), .done(bist_done), .pass(bist_pass),
        .signature(bist_signature), .golden_signature(bist_golden_signature),
        .cycle_count(bist_cycle_count),
        .wt_en(bist_wt_en), .main_en(bist_main_en), .psum_en(bist_psum_en),
        .weight_in(bist_weight_in), .act_in(bist_act_in),
        .psum_in(bist_psum_in), .delta_in(bist_delta_in),
        .psum_out(psum_out), .delta_out(delta_out)
    );

    pe_array #(
        .ROWS(ROWS), .COLS(COLS), .WEIGHT_WIDTH(WEIGHT_WIDTH),
        .ACT_WIDTH(ACT_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)
    ) u_pe_array (
        .clk(clk),
        .wt_en    (bist_busy ? bist_wt_en   : func_wt_en),
        .main_en  (bist_busy ? bist_main_en : func_main_en),
        .psum_en  (bist_busy ? bist_psum_en : 1'b1),
        .weight_in(bist_busy ? bist_weight_in : func_weight_in),
        .act_in   (bist_busy ? bist_act_in    : func_act_in),
        .psum_in  (bist_busy ? bist_psum_in   : func_psum_in),
        .delta_in (bist_busy ? bist_delta_in  : func_psum_in),
        .psum_out(psum_out), .delta_out(delta_out),
        .fault_en(fault_en), .fault_row(fault_row), .fault_col(fault_col),
        .fault_node(fault_node), .fault_bit(fault_bit), .fault_val(fault_val)
    );
endmodule
