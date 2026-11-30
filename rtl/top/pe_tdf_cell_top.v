`include "bist_defs.vh"
// Transition-delay test cell: one 2x2 PE group (the existing pe_array, unchanged)
// driven by the launch/capture BIST controller. This is the single-PE /
// four-phase unit; array-wide integration is a later step.
//
// The array clock `clk` must come from a clock controller that makes the
// interval ending at the capture edge FAST when fast_clock_request is high and
// slow otherwise (modelled in the testbench).
module pe_tdf_cell_top #(
    parameter WEIGHT_WIDTH = 8,
    parameter ACT_WIDTH    = 8,
    parameter PSUM_WIDTH   = 24,
    parameter NUM_PATTERNS = 64,
    parameter NUM_PHASES   = 1,
    parameter FIRST_PHASE  = 3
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

    output [2*PSUM_WIDTH-1:0] psum_out,
    output [2*PSUM_WIDTH-1:0] delta_out,

    // simulation-only fault injection (tie to 0 in silicon)
    input        fault_en,
    input  [7:0] fault_row,
    input  [7:0] fault_col,
    input  [3:0] fault_node,
    input  [5:0] fault_bit,
    input        fault_val
);
    wire                      wt_en, main_en, psum_en;
    wire [2*WEIGHT_WIDTH-1:0] weight_in;
    wire [2*ACT_WIDTH-1:0]    act_in;
    wire [2*PSUM_WIDTH-1:0]   psum_in, delta_in;

    tdf_controller #(
        .WEIGHT_WIDTH(WEIGHT_WIDTH), .ACT_WIDTH(ACT_WIDTH), .PSUM_WIDTH(PSUM_WIDTH),
        .NUM_PATTERNS(NUM_PATTERNS), .NUM_PHASES(NUM_PHASES), .FIRST_PHASE(FIRST_PHASE)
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
        .ROWS(2), .COLS(2), .WEIGHT_WIDTH(WEIGHT_WIDTH), .ACT_WIDTH(ACT_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)
    ) u_pe_array (
        .clk(clk), .wt_en(wt_en), .main_en(main_en), .psum_en(psum_en),
        .weight_in(weight_in), .act_in(act_in), .psum_in(psum_in), .delta_in(delta_in),
        .psum_out(psum_out), .delta_out(delta_out),
        .fault_en(fault_en), .fault_row(fault_row), .fault_col(fault_col),
        .fault_node(fault_node), .fault_bit(fault_bit), .fault_val(fault_val)
    );
endmodule
