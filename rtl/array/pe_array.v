`include "bist_defs.vh"
// ROWS x COLS weight-stationary systolic array of low-power PEs.
// Buses are flattened: column buses have COLS slices, row buses ROWS slices.
//   weight_in / psum_in / delta_in : top of each column
//   act_in                         : left of each row
//   psum_out / delta_out           : bottom of each column
//
// Three gated clocks:
//   wt_clk   : weight registers (independent weight-load clock of a WS array)
//   main_clk : activation + delta registers
//   psum_clk : psum registers. This is the only clock the DFT adds control for:
//              enable = main_en & psum_en, so psum_en low freezes psum while
//              delta keeps shifting.
module pe_array #(
    parameter ROWS         = 4,
    parameter COLS         = 4,
    parameter WEIGHT_WIDTH = 8,
    parameter ACT_WIDTH    = 8,
    parameter PSUM_WIDTH   = 24
)(
    input clk,
    input wt_en,
    input main_en,
    input psum_en,

    input  [COLS*WEIGHT_WIDTH-1:0] weight_in,
    input  [ROWS*ACT_WIDTH-1:0]    act_in,
    input  [COLS*PSUM_WIDTH-1:0]   psum_in,
    input  [COLS*PSUM_WIDTH-1:0]   delta_in,

    output [COLS*PSUM_WIDTH-1:0]   psum_out,
    output [COLS*PSUM_WIDTH-1:0]   delta_out,

    input        fault_en,
    input  [7:0] fault_row,
    input  [7:0] fault_col,
    input  [3:0] fault_node,
    input  [5:0] fault_bit,
    input        fault_val
);
    wire wt_clk, main_clk, psum_clk;
    clock_gate u_wt_gate   (.clk(clk), .enable(wt_en),             .gated_clk(wt_clk));
    clock_gate u_main_gate (.clk(clk), .enable(main_en),           .gated_clk(main_clk));
    clock_gate u_psum_gate (.clk(clk), .enable(main_en & psum_en), .gated_clk(psum_clk));

    // Chain row r is the input side of PE row r; chain row ROWS is the bottom output.
    wire [(ROWS+1)*COLS*WEIGHT_WIDTH-1:0] weight_chain;
    wire [(ROWS+1)*COLS*PSUM_WIDTH-1:0]   psum_chain;
    wire [(ROWS+1)*COLS*PSUM_WIDTH-1:0]   delta_chain;
    wire [ROWS*(COLS+1)*ACT_WIDTH-1:0]    act_chain;

    assign weight_chain[COLS*WEIGHT_WIDTH-1:0] = weight_in;
    assign psum_chain[COLS*PSUM_WIDTH-1:0]     = psum_in;
    assign delta_chain[COLS*PSUM_WIDTH-1:0]    = delta_in;

    genvar r, c;
    generate
        for (r = 0; r < ROWS; r = r + 1) begin : g_row
            assign act_chain[(r*(COLS+1))*ACT_WIDTH +: ACT_WIDTH] = act_in[r*ACT_WIDTH +: ACT_WIDTH];
            for (c = 0; c < COLS; c = c + 1) begin : g_col
                pe #(
                    .WEIGHT_WIDTH(WEIGHT_WIDTH), .ACT_WIDTH(ACT_WIDTH), .PSUM_WIDTH(PSUM_WIDTH)
                ) u_pe (
                    .wt_clk(wt_clk), .main_clk(main_clk), .psum_clk(psum_clk),
                    .weight_in (weight_chain[(r*COLS+c)*WEIGHT_WIDTH +: WEIGHT_WIDTH]),
                    .act_in    (act_chain[(r*(COLS+1)+c)*ACT_WIDTH +: ACT_WIDTH]),
                    .psum_in   (psum_chain[(r*COLS+c)*PSUM_WIDTH +: PSUM_WIDTH]),
                    .delta_in  (delta_chain[(r*COLS+c)*PSUM_WIDTH +: PSUM_WIDTH]),
                    .weight_out(weight_chain[((r+1)*COLS+c)*WEIGHT_WIDTH +: WEIGHT_WIDTH]),
                    .act_out   (act_chain[(r*(COLS+1)+c+1)*ACT_WIDTH +: ACT_WIDTH]),
                    .psum_out  (psum_chain[((r+1)*COLS+c)*PSUM_WIDTH +: PSUM_WIDTH]),
                    .delta_out (delta_chain[((r+1)*COLS+c)*PSUM_WIDTH +: PSUM_WIDTH]),
                    .fault_en  (fault_en && fault_row == r && fault_col == c),
                    .fault_node(fault_node), .fault_bit(fault_bit), .fault_val(fault_val)
                );
            end
        end
    endgenerate

    assign psum_out  = psum_chain[ROWS*COLS*PSUM_WIDTH +: COLS*PSUM_WIDTH];
    assign delta_out = delta_chain[ROWS*COLS*PSUM_WIDTH +: COLS*PSUM_WIDTH];
endmodule
