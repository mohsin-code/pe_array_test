// Area-measurement wrappers (synthesis only, not part of the design).
// The stuck-at fault_* ports are simulation-only and tied to 0 in silicon, so
// they are tied to 0 here and synthesis removes the injection logic.
module pe_nofault (
    input         wt_clk, main_clk, psum_clk,
    input  [7:0]  weight_in, act_in,
    input  [23:0] psum_in, delta_in,
    output [7:0]  weight_out, act_out,
    output [23:0] psum_out, delta_out
);
    pe u_pe (
        .wt_clk(wt_clk), .main_clk(main_clk), .psum_clk(psum_clk),
        .weight_in(weight_in), .act_in(act_in), .psum_in(psum_in), .delta_in(delta_in),
        .weight_out(weight_out), .act_out(act_out), .psum_out(psum_out), .delta_out(delta_out),
        .fault_en(1'b0), .fault_node(4'd0), .fault_bit(6'd0), .fault_val(1'b0)
    );
endmodule

module pe_array_nofault #(
    parameter ROWS = 4,
    parameter COLS = 4
)(
    input                 clk, wt_en, main_en, psum_en,
    input  [COLS*8-1:0]   weight_in,
    input  [ROWS*8-1:0]   act_in,
    input  [COLS*24-1:0]  psum_in, delta_in,
    output [COLS*24-1:0]  psum_out, delta_out
);
    pe_array #(.ROWS(ROWS), .COLS(COLS)) u_array (
        .clk(clk), .wt_en(wt_en), .main_en(main_en), .psum_en(psum_en),
        .weight_in(weight_in), .act_in(act_in), .psum_in(psum_in), .delta_in(delta_in),
        .psum_out(psum_out), .delta_out(delta_out),
        .fault_en(1'b0), .fault_row(8'd0), .fault_col(8'd0), .fault_node(4'd0),
        .fault_bit(6'd0), .fault_val(1'b0)
    );
endmodule
