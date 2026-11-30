`timescale 1ns/1ps
`include "bist_defs.vh"
// End-to-end BIST run against the Python golden model (+GOLDEN=<file>).
//   1. fault-free run: pass, signature == golden, cycle count == model
//   2. rerun from DONE: identical result (repeatability)
//   3. wrong golden signature: pass must drop
//   4. a stuck-at fault in each node class: signature must differ / pass drop
// Build with +define+RANDOM_INIT to start every PE register from random values.
module tb_bist #(
    parameter ROWS = 4,
    parameter COLS = 4,
    parameter NUM_MAC_PATTERNS  = 16
);
    localparam WEIGHT_WIDTH = 8, ACT_WIDTH = 8, PSUM_WIDTH = 24, SIG_WIDTH = 2*PSUM_WIDTH;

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

    pe_array_bist_top #(.ROWS(ROWS), .COLS(COLS), .NUM_MAC_PATTERNS(NUM_MAC_PATTERNS)) dut (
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

    integer errors = 0, fd, rc, node;
    reg [255:0] golden_file;
    reg [SIG_WIDTH-1:0] golden_signature;
    integer golden_patterns, golden_cycles;
    reg [SIG_WIDTH-1:0] first_signature;
    integer watchdog;

    task run_bist;
        begin
            @(negedge clk); bist_start = 1;
            @(negedge clk); bist_start = 0;
            watchdog = 0;
            while (!bist_done && watchdog < 2000000) begin
                @(negedge clk);
                watchdog = watchdog + 1;
            end
            if (watchdog >= 2000000) begin errors = errors + 1; $display("FAIL: BIST timeout"); end
            @(negedge clk);
        end
    endtask

    task expect_true;
        input condition;
        input [255:0] label;
        begin
            if (!condition) begin errors = errors + 1; $display("FAIL: %0s", label); end
        end
    endtask

    initial begin
        if ($test$plusargs("DUMP")) begin
            $dumpfile("waveforms/tb_bist.vcd");
            $dumpvars(0, tb_bist);
        end
        if (!$value$plusargs("GOLDEN=%s", golden_file)) begin
            $display("FAIL: tb_bist needs +GOLDEN=<file>");
            $finish;
        end
        fd = $fopen(golden_file, "r");
        if (fd == 0) begin $display("FAIL: cannot open %0s", golden_file); $finish; end
        rc = $fscanf(fd, "%h %d %d\n", golden_signature, golden_patterns, golden_cycles);
        $fclose(fd);
        golden = golden_signature;

        repeat (3) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);

        // 1. fault-free
        run_bist;
        $display("run1: signature=%h golden=%h cycles=%0d (model %0d) pass=%b",
                 bist_signature, golden, bist_cycle_count, golden_cycles, bist_pass);
        expect_true(bist_pass === 1'b1,                 "fault-free pass");
        expect_true(bist_signature === golden_signature, "signature matches Python model");
        expect_true(bist_cycle_count == golden_cycles,   "cycle count matches Python model");
        expect_true(bist_busy === 1'b0,                  "busy low after done");
        first_signature = bist_signature;

        // 2. rerun from DONE
        run_bist;
        expect_true(bist_pass === 1'b1 && bist_signature === first_signature, "repeatable rerun");

        // 3. wrong golden
        golden = golden_signature ^ 48'd1;
        run_bist;
        expect_true(bist_pass === 1'b0, "wrong golden must fail");
        golden = golden_signature;

        // 4. one stuck-at per node class at an interior PE
        fault_row = ROWS/2; fault_col = COLS/2;
        for (node = 0; node < `FAULT_NODE_COUNT; node = node + 1) begin
            fault_en = 1; fault_node = node; fault_bit = 2; fault_val = (node % 2);
            run_bist;
            if (bist_pass !== 1'b0 || bist_signature === golden_signature) begin
                errors = errors + 1;
                $display("FAIL: fault node %0d bit 2 stuck-at-%0d not detected", node, fault_val);
            end
        end
        fault_en = 0;
        run_bist;
        expect_true(bist_pass === 1'b1, "pass again after faults removed");

        if (errors == 0) $display("PASS: tb_bist ROWS=%0d COLS=%0d NUM_MAC=%0d", ROWS, COLS, NUM_MAC_PATTERNS);
        else             $display("FAIL: tb_bist errors=%0d", errors);
        $finish;
    end
endmodule
