`timescale 1ns/1ps
`include "bist_defs.vh"
// Single stuck-at fault campaign. For three PE sites (top-left corner, centre,
// bottom-right corner) every bit of every node class is forced to 0 and to 1 in
// turn; a fault counts as detected when the BIST signature differs from golden.
// Prints per-node-class coverage and every undetected fault.
//   +GOLDEN=<file> as for tb_bist.   -gMIN_COVERAGE_PERCENT=<n> sets the pass bar.
module tb_fault_campaign #(
    parameter ROWS = 4,
    parameter COLS = 4,
    parameter NUM_MAC_PATTERNS  = 16,
    parameter MIN_COVERAGE_PERCENT = 100,
    parameter SITE_ONLY = -1,    // -1: all three sites; 0, 1, 2: only that site
    parameter ALLOW_WIDE_COLS = 0
);
    localparam WEIGHT_WIDTH = 8, ACT_WIDTH = 8, PSUM_WIDTH = 24, SIG_WIDTH = 2*PSUM_WIDTH;
    localparam NUM_SITES = 3;

    reg clk = 0;
    always #5 clk = ~clk;
    reg rst_n = 0;
    reg bist_start = 0;
    reg [SIG_WIDTH-1:0] golden = 0;
    reg        fault_en = 0;
    reg [7:0]  fault_row = 0, fault_col = 0;
    reg [3:0]  fault_node = 0;
    reg [5:0]  fault_bit = 0;
    reg        fault_val = 0;

    wire [COLS*PSUM_WIDTH-1:0] psum_out, delta_out;
    wire bist_busy, bist_done, bist_pass;
    wire [SIG_WIDTH-1:0] bist_signature;
    wire [31:0] bist_cycle_count;

    pe_array_bist_top #(.ROWS(ROWS), .COLS(COLS), .NUM_MAC_PATTERNS(NUM_MAC_PATTERNS), .ALLOW_WIDE_COLS(ALLOW_WIDE_COLS)) dut (
        .clk(clk), .rst_n(rst_n),
        .func_wt_en(1'b0), .func_main_en(1'b0),
        .func_weight_in({COLS*WEIGHT_WIDTH{1'b0}}), .func_act_in({ROWS*ACT_WIDTH{1'b0}}),
        .func_psum_in({COLS*PSUM_WIDTH{1'b0}}),
        .psum_out(psum_out), .delta_out(delta_out),
        .bist_start(bist_start), .bist_busy(bist_busy), .bist_done(bist_done), .bist_pass(bist_pass),
        .bist_signature(bist_signature), .bist_golden_signature(golden), .bist_cycle_count(bist_cycle_count),
        .fault_en(fault_en), .fault_row(fault_row), .fault_col(fault_col),
        .fault_node(fault_node), .fault_bit(fault_bit), .fault_val(fault_val)
    );

    function integer node_width;
        input integer node;
        begin
            case (node)
                `FAULT_NODE_WEIGHT_REG: node_width = WEIGHT_WIDTH;
                `FAULT_NODE_ACT_REG:    node_width = ACT_WIDTH;
                `FAULT_NODE_PRODUCT:    node_width = WEIGHT_WIDTH + ACT_WIDTH;
                `FAULT_NODE_COMPARATOR: node_width = 1;
                default:                node_width = PSUM_WIDTH;
            endcase
        end
    endfunction

    integer total [0:`FAULT_NODE_COUNT-1];
    integer detected [0:`FAULT_NODE_COUNT-1];
    integer site, node, bit_idx, stuck, fd, rc, grand_total, grand_detected, errors;
    reg [255:0] golden_file;
    reg [SIG_WIDTH-1:0] golden_signature;
    integer golden_patterns, golden_cycles, watchdog;

    task run_bist;
        begin
            @(negedge clk); bist_start = 1;
            @(negedge clk); bist_start = 0;
            watchdog = 0;
            while (!bist_done && watchdog < 2000000) begin
                @(negedge clk);
                watchdog = watchdog + 1;
            end
            @(negedge clk);
        end
    endtask

    initial begin
        errors = 0;
        if (!$value$plusargs("GOLDEN=%s", golden_file)) begin
            $display("FAIL: tb_fault_campaign needs +GOLDEN=<file>");
            $finish;
        end
        fd = $fopen(golden_file, "r");
        if (fd == 0) begin $display("FAIL: cannot open %0s", golden_file); $finish; end
        rc = $fscanf(fd, "%h %d %d\n", golden_signature, golden_patterns, golden_cycles);
        $fclose(fd);
        golden = golden_signature;
        for (node = 0; node < `FAULT_NODE_COUNT; node = node + 1) begin total[node] = 0; detected[node] = 0; end

        repeat (3) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);

        run_bist;                                         // sanity: fault-free must pass
        if (bist_pass !== 1'b1) begin errors = errors + 1; $display("FAIL: fault-free run did not pass"); end

        for (site = (SITE_ONLY < 0 ? 0 : SITE_ONLY); site < (SITE_ONLY < 0 ? NUM_SITES : SITE_ONLY + 1); site = site + 1) begin
            case (site)
                0: begin fault_row = 0;        fault_col = 0;        end
                1: begin fault_row = ROWS/2;   fault_col = COLS/2;   end
                default: begin fault_row = ROWS-1; fault_col = COLS-1; end
            endcase
            for (node = 0; node < `FAULT_NODE_COUNT; node = node + 1) begin
                for (bit_idx = 0; bit_idx < node_width(node); bit_idx = bit_idx + 1) begin
                    for (stuck = 0; stuck < 2; stuck = stuck + 1) begin
                        fault_en = 1; fault_node = node; fault_bit = bit_idx; fault_val = stuck;
                        run_bist;
                        total[node] = total[node] + 1;
                        if (bist_signature !== golden_signature) detected[node] = detected[node] + 1;
                        else $display("UNDETECTED: PE(%0d,%0d) node %0d bit %0d stuck-at-%0d", fault_row, fault_col, node, bit_idx, stuck);
                    end
                end
            end
        end
        fault_en = 0;

        grand_total = 0; grand_detected = 0;
        $display("---- stuck-at coverage (%0d sites, %0d MAC patterns + %0d bypass patterns) ----", NUM_SITES, NUM_MAC_PATTERNS, golden_patterns - NUM_MAC_PATTERNS);
        for (node = 0; node < `FAULT_NODE_COUNT; node = node + 1) begin
            $display("node %0d: %0d / %0d detected", node, detected[node], total[node]);
            grand_total = grand_total + total[node];
            grand_detected = grand_detected + detected[node];
        end
        $display("TOTAL: %0d / %0d detected = %0d.%0d%0d%%", grand_detected, grand_total,
                 (grand_detected * 100) / grand_total,
                 (((grand_detected * 10000) / grand_total) % 100) / 10,
                 (((grand_detected * 10000) / grand_total) % 100) % 10);

        if (errors == 0 && grand_detected * 100 >= MIN_COVERAGE_PERCENT * grand_total)
            $display("PASS: tb_fault_campaign");
        else
            $display("FAIL: tb_fault_campaign (coverage below %0d%% or errors=%0d)", MIN_COVERAGE_PERCENT, errors);
        $finish;
    end
endmodule
