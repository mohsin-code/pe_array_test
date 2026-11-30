`timescale 1ns/1ps
// Normal-mode check of the array through the BIST top (bist idle): weight
// loading plus skewed activation streaming must give y_c = sum_r W[r][c]*v_r,
// proving the DFT gate/muxes do not disturb function.
//   vsim ... -gROWS=3 -gCOLS=5 tb_pe_array_functional
module tb_pe_array_functional #(
    parameter ROWS = 4,
    parameter COLS = 4,
    parameter NUM_VECTORS = 40
);
    localparam WEIGHT_WIDTH = 8, ACT_WIDTH = 8, PSUM_WIDTH = 24;

    reg clk = 0;
    always #5 clk = ~clk;
    reg rst_n = 0;

    reg                           func_wt_en = 0, func_main_en = 0;
    reg  [COLS*WEIGHT_WIDTH-1:0]  func_weight_in = 0;
    reg  [ROWS*ACT_WIDTH-1:0]     func_act_in = 0;
    wire [COLS*PSUM_WIDTH-1:0]    psum_out, delta_out;
    wire                          bist_busy, bist_done, bist_pass;
    wire [2*PSUM_WIDTH-1:0]       bist_signature;
    wire [31:0]                   bist_cycle_count;

    pe_array_bist_top #(.ROWS(ROWS), .COLS(COLS)) dut (
        .clk(clk), .rst_n(rst_n),
        .func_wt_en(func_wt_en), .func_main_en(func_main_en),
        .func_weight_in(func_weight_in), .func_act_in(func_act_in),
        .func_psum_in({COLS*PSUM_WIDTH{1'b0}}),
        .psum_out(psum_out), .delta_out(delta_out),
        .bist_start(1'b0), .bist_busy(bist_busy), .bist_done(bist_done), .bist_pass(bist_pass),
        .bist_signature(bist_signature), .bist_golden_signature({2*PSUM_WIDTH{1'b0}}),
        .bist_cycle_count(bist_cycle_count),
        .fault_en(1'b0), .fault_row(8'd0), .fault_col(8'd0),
        .fault_node(4'd0), .fault_bit(6'd0), .fault_val(1'b0)
    );

    reg [WEIGHT_WIDTH-1:0] weight_matrix [0:ROWS*COLS-1];
    reg [ACT_WIDTH-1:0]    vectors [0:NUM_VECTORS*ROWS-1];     // vectors[t*ROWS + r]
    integer errors = 0, checks = 0;
    integer r, c, k, edge_idx, tau, row;
    reg [PSUM_WIDTH-1:0] expected;

    function [PSUM_WIDTH-1:0] expected_output;
        input integer col;
        input integer edge_no;
        integer rr, t;
        reg [PSUM_WIDTH-1:0] acc;
        begin
            acc = 0;
            t = edge_no - col - ROWS;                   // vector index leaving the array this edge
            if (t >= 0 && t < NUM_VECTORS)
                for (rr = 0; rr < ROWS; rr = rr + 1)
                    acc = acc + weight_matrix[rr*COLS+col] * vectors[t*ROWS+rr];
            expected_output = acc;
        end
    endfunction

    initial begin
        for (k = 0; k < ROWS*COLS; k = k + 1)     weight_matrix[k] = $random;
        for (k = 0; k < NUM_VECTORS*ROWS; k = k + 1) vectors[k] = $random;

        repeat (3) @(negedge clk);
        rst_n = 1;

        // Weight load: weights shift down, so the bottom row's weights go in first.
        func_wt_en = 1;
        for (k = 0; k < ROWS; k = k + 1) begin
            row = ROWS - 1 - k;
            for (c = 0; c < COLS; c = c + 1)
                func_weight_in[c*WEIGHT_WIDTH +: WEIGHT_WIDTH] = weight_matrix[row*COLS+c];
            @(negedge clk);
        end
        func_wt_en = 0;

        // Stream skewed activations: row r gets vector (edge - r).
        func_main_en = 1;
        for (edge_idx = 0; edge_idx < NUM_VECTORS + ROWS + COLS + 2; edge_idx = edge_idx + 1) begin
            for (r = 0; r < ROWS; r = r + 1) begin
                tau = edge_idx - r;
                func_act_in[r*ACT_WIDTH +: ACT_WIDTH] = (tau >= 0 && tau < NUM_VECTORS) ? vectors[tau*ROWS+r] : {ACT_WIDTH{1'b0}};
            end
            @(posedge clk); #1;                          // edge `edge_idx` has just happened
            for (c = 0; c < COLS; c = c + 1) begin
                expected = expected_output(c, edge_idx);
                checks = checks + 1;
                if (psum_out[c*PSUM_WIDTH +: PSUM_WIDTH] !== expected) begin
                    errors = errors + 1;
                    $display("FAIL: edge %0d col %0d psum=%0d want %0d", edge_idx, c, psum_out[c*PSUM_WIDTH +: PSUM_WIDTH], expected);
                end
                if (delta_out[c*PSUM_WIDTH +: PSUM_WIDTH] !== psum_out[c*PSUM_WIDTH +: PSUM_WIDTH]) begin
                    errors = errors + 1;
                    $display("FAIL: edge %0d col %0d delta != psum in normal mode", edge_idx, c);
                end
            end
            @(negedge clk);
        end

        if (errors == 0) $display("PASS: tb_pe_array_functional ROWS=%0d COLS=%0d (%0d checks)", ROWS, COLS, checks);
        else             $display("FAIL: tb_pe_array_functional errors=%0d", errors);
        $finish;
    end
endmodule
