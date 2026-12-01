`include "bist_defs.vh"
// Transition-delay test of a ROWS x COLS PE array: the existing pe_array
// (unchanged) driven by the generalized launch/capture controller.
//
// The array clock `clk` must come from a clock controller that makes the
// interval ending at the capture edge FAST and every other interval slow. The
// controller raises fast_clock_request one interval BEFORE the fast interval,
// so the clock controller sees it ahead of the launch edge (modelled in the
// testbench: the request seen before a rising edge picks the interval that
// edge starts).
module pe_tdf_array_top #(
    parameter ROWS         = 4,
    parameter COLS         = 4,
    parameter WEIGHT_WIDTH = 8,
    parameter ACT_WIDTH    = 8,
    parameter PSUM_WIDTH   = 24,
    parameter NUM_PATTERNS = 64,
    parameter NUM_PHASES   = 4,
    parameter FIRST_PHASE  = 0,
    parameter LOW_POWER_MASK = 1,
    parameter REGISTER_OUTPUTS = 1,
    parameter OBSERVE_LAST_ROW = 1,
    parameter ALLOW_WIDE_COLS = 0
)(
    input clk,
    input rst_n,

    input                     tdf_start,
    output                    tdf_busy,
    output                    tdf_done,
    output                    tdf_pass,
    output [2*PSUM_WIDTH-1:0] tdf_signature,
    input  [2*PSUM_WIDTH-1:0] tdf_golden_signature,
    output [31:0]             tdf_cycle_count,
    output                    fast_clock_request,

    output [COLS*PSUM_WIDTH-1:0] psum_out,
    output [COLS*PSUM_WIDTH-1:0] delta_out,

    // simulation-only fault injection (tie to 0 in silicon)
    input        fault_en,
    input  [7:0] fault_row,
    input  [7:0] fault_col,
    input  [3:0] fault_node,
    input  [5:0] fault_bit,
    input        fault_val
);
    wire                         wt_en, main_en, psum_en;
    wire [COLS*WEIGHT_WIDTH-1:0] weight_in;
    wire [ROWS*ACT_WIDTH-1:0]    act_in;
    wire [COLS*PSUM_WIDTH-1:0]   psum_in, delta_in;

    tdf_array_controller #(
        .ROWS(ROWS), .COLS(COLS),
        .WEIGHT_WIDTH(WEIGHT_WIDTH), .ACT_WIDTH(ACT_WIDTH), .PSUM_WIDTH(PSUM_WIDTH),
        .NUM_PATTERNS(NUM_PATTERNS), .NUM_PHASES(NUM_PHASES), .FIRST_PHASE(FIRST_PHASE),
        .LOW_POWER_MASK(LOW_POWER_MASK), .REGISTER_OUTPUTS(REGISTER_OUTPUTS), .OBSERVE_LAST_ROW(OBSERVE_LAST_ROW), .ALLOW_WIDE_COLS(ALLOW_WIDE_COLS)
    ) u_tdf_controller (
        .clk(clk), .rst_n(rst_n), .start(tdf_start),
        .busy(tdf_busy), .done(tdf_done), .pass(tdf_pass),
        .signature(tdf_signature), .golden_signature(tdf_golden_signature),
        .cycle_count(tdf_cycle_count), .fast_clock_request(fast_clock_request),
        .wt_en(wt_en), .main_en(main_en), .psum_en(psum_en),
        .weight_in(weight_in), .act_in(act_in), .psum_in(psum_in), .delta_in(delta_in),
        .psum_out(psum_out), .delta_out(delta_out)
    );

    pe_array #(
        .ROWS(ROWS), .COLS(COLS), .WEIGHT_WIDTH(WEIGHT_WIDTH), .ACT_WIDTH(ACT_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)
    ) u_pe_array (
        .clk(clk), .wt_en(wt_en), .main_en(main_en), .psum_en(psum_en),
        .weight_in(weight_in), .act_in(act_in), .psum_in(psum_in), .delta_in(delta_in),
        .psum_out(psum_out), .delta_out(delta_out),
        .fault_en(fault_en), .fault_row(fault_row), .fault_col(fault_col),
        .fault_node(fault_node), .fault_bit(fault_bit), .fault_val(fault_val)
    );
endmodule
