`timescale 1ns/1ps
`include "bist_defs.vh"
// Transition-delay fault campaign for one target site of a ROWS x COLS array
// (build with +define+TDF_INJECT). One simulation per site; the BIST runs the
// site's own phase (r%2, c%2) unless ALL_PHASES = 1.
//
// Fault classes (slow-to-rise and slow-to-fall on every bit):
//   target    : activation reg, multiplier, adder, comparator, mux output
//   upper PE  : psum reg, delta reg            (site row > 0)
//   own Q     : target psum reg, delta reg     (site row < ROWS-1; observed by the PE below)
//   control   : target weight reg (static, outside the at-speed domain)
// Activated = the fault-free bit made the slow transition between launch and
// capture and the fault effect was present at the capture edge; excitation
// without that transition is counted as glitch-seen. Detected = MISR signature
// differs from golden. Detected without a real activation is an error.
module tb_tdf_array_campaign #(
    parameter ROWS                = 4,
    parameter COLS                = 4,
    parameter SITE_ROW            = 1,
    parameter SITE_COL            = 1,
    parameter ALL_PHASES          = 0,
    parameter NUM_PATTERNS        = 64,
    parameter SLOW_PERIOD_NS      = 40,
    parameter FAST_PERIOD_NS      = 10,
    parameter EXPECT_NO_DETECTION = 0
);
    localparam PSUM_WIDTH = 24, SIG_WIDTH = 2*PSUM_WIDTH;
    localparam SITE_PHASE  = (SITE_ROW % 2) * 2 + (SITE_COL % 2);
    localparam NUM_PHASES  = ALL_PHASES ? 4 : 1;
    localparam FIRST_PHASE = ALL_PHASES ? 0 : SITE_PHASE;
    localparam NUM_CLASSES = 10;

    reg clk = 0;
    reg rst_n = 0;
    reg tdf_start = 0;
    reg [SIG_WIDTH-1:0] golden = 0;
    reg        fault_en = 0;
    reg [7:0]  fault_row = 0, fault_col = 0;
    reg [3:0]  fault_node = 0;
    reg [5:0]  fault_bit = 0;
    reg        fault_val = 0;

    wire tdf_busy, tdf_done, tdf_pass, fast_clock_request;
    wire [SIG_WIDTH-1:0] tdf_signature;
    wire [31:0] tdf_cycle_count;
    wire [COLS*PSUM_WIDTH-1:0] psum_out, delta_out;

    pe_tdf_array_top #(.ROWS(ROWS), .COLS(COLS), .NUM_PATTERNS(NUM_PATTERNS),
                       .NUM_PHASES(NUM_PHASES), .FIRST_PHASE(FIRST_PHASE)) dut (
        .clk(clk), .rst_n(rst_n),
        .tdf_start(tdf_start), .tdf_busy(tdf_busy), .tdf_done(tdf_done), .tdf_pass(tdf_pass),
        .tdf_signature(tdf_signature), .tdf_golden_signature(golden), .tdf_cycle_count(tdf_cycle_count),
        .fast_clock_request(fast_clock_request),
        .psum_out(psum_out), .delta_out(delta_out),
        .fault_en(fault_en), .fault_row(fault_row), .fault_col(fault_col),
        .fault_node(fault_node), .fault_bit(fault_bit), .fault_val(fault_val)
    );

    always begin
        clk = 1'b1;
        #1;
        if (fast_clock_request) begin #(FAST_PERIOD_NS/2 - 1); clk = 1'b0; #(FAST_PERIOD_NS/2); end
        else                    begin #(SLOW_PERIOD_NS/2 - 1); clk = 1'b0; #(SLOW_PERIOD_NS/2); end
    end

    wire [ROWS*COLS-1:0] excited_vec, raw_vec;
    genvar gr, gc;
    generate
        for (gr = 0; gr < ROWS; gr = gr + 1) begin : g_mon_row
            for (gc = 0; gc < COLS; gc = gc + 1) begin : g_mon_col
                assign excited_vec[gr*COLS+gc] = dut.u_pe_array.g_row[gr].g_col[gc].u_pe.tdf_excited;
                assign raw_vec[gr*COLS+gc]     = dut.u_pe_array.g_row[gr].g_col[gc].u_pe.tdf_selected_raw;
            end
        end
    endgenerate
    wire any_excited = |excited_vec;
    wire any_raw     = |raw_vec;

    reg activated_a, activated_b, glitch_only;
    reg raw_before_launch, real_transition;
    always @(posedge clk) begin
        if (tdf_busy && dut.u_tdf_controller.state == `TDF_S_LAUNCH)
            raw_before_launch = (any_raw === 1'b1);
        if (tdf_busy && dut.u_tdf_controller.state == `TDF_S_CAPTURE && any_excited === 1'b1) begin
            real_transition = (raw_before_launch != fault_val) && ((any_raw === 1'b1) == fault_val);
            if (!real_transition)                     glitch_only = 1'b1;
            else if (dut.u_tdf_controller.is_type_a)  activated_a = 1'b1;
            else                                      activated_b = 1'b1;
        end
    end

    function class_exists;
        input integer cls;
        case (cls)
            5, 6:    class_exists = (SITE_ROW > 0);
            7, 8:    class_exists = (SITE_ROW < ROWS - 1);
            default: class_exists = 1'b1;
        endcase
    endfunction
    function [3:0] class_node;
        input integer cls;
        case (cls)
            0: class_node = `FAULT_NODE_ACT_REG;
            1: class_node = `FAULT_NODE_PRODUCT;
            2: class_node = `FAULT_NODE_ADDER;
            3: class_node = `FAULT_NODE_COMPARATOR;
            4: class_node = `FAULT_NODE_MUX_OUT;
            5, 7: class_node = `FAULT_NODE_PSUM_REG;
            6, 8: class_node = `FAULT_NODE_DELTA_REG;
            default: class_node = `FAULT_NODE_WEIGHT_REG;
        endcase
    endfunction
    function integer class_width;
        input integer cls;
        case (cls)
            0, 9: class_width = 8;
            1:    class_width = 16;
            3:    class_width = 1;
            default: class_width = 24;
        endcase
    endfunction
    function [8*24-1:0] class_name;
        input integer cls;
        case (cls)
            0: class_name = "target act reg";
            1: class_name = "target multiplier";
            2: class_name = "target adder";
            3: class_name = "target comparator";
            4: class_name = "target mux out";
            5: class_name = "upper psum reg";
            6: class_name = "upper delta reg";
            7: class_name = "own psum reg (Q)";
            8: class_name = "own delta reg (Q)";
            default: class_name = "target weight (control)";
        endcase
    endfunction

    integer injected [0:NUM_CLASSES-1];
    integer activated [0:NUM_CLASSES-1];
    integer activated_in_a [0:NUM_CLASSES-1];
    integer activated_in_b [0:NUM_CLASSES-1];
    integer detected [0:NUM_CLASSES-1];
    integer glitch_runs [0:NUM_CLASSES-1];
    integer cls, bit_idx, slow_rise, errors, watchdog, fd, rc, golden_patterns, golden_cycles, golden_checks;
    integer total_injected, total_activated, total_detected;
    reg detected_now, activated_now;
    reg [8*128-1:0] golden_file;
    reg [SIG_WIDTH-1:0] golden_signature;

    task run_bist;
        begin
            activated_a = 0; activated_b = 0; glitch_only = 0;
            @(negedge clk); tdf_start = 1;
            @(negedge clk); tdf_start = 0;
            watchdog = 0;
            while (!tdf_done && watchdog < 2000000) begin @(negedge clk); watchdog = watchdog + 1; end
            @(negedge clk);
        end
    endtask

    initial begin
        errors = 0;
`ifndef TDF_INJECT
        $display("FAIL: tb_tdf_array_campaign needs +define+TDF_INJECT");
        $finish;
`endif
        if (!$value$plusargs("GOLDEN=%s", golden_file)) begin $display("FAIL: needs +GOLDEN=<file>"); $finish; end
        fd = $fopen(golden_file, "r");
        if (fd == 0) begin $display("FAIL: cannot open %0s", golden_file); $finish; end
        rc = $fscanf(fd, "%h %d %d %d\n", golden_signature, golden_patterns, golden_cycles, golden_checks);
        $fclose(fd);
        golden = golden_signature;
        for (cls = 0; cls < NUM_CLASSES; cls = cls + 1) begin
            injected[cls] = 0; activated[cls] = 0; activated_in_a[cls] = 0; activated_in_b[cls] = 0;
            detected[cls] = 0; glitch_runs[cls] = 0;
        end

        repeat (3) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);

        run_bist;
        if (tdf_pass !== 1'b1) begin errors = errors + 1; $display("FAIL: fault-free run did not pass"); end

        for (cls = 0; cls < NUM_CLASSES; cls = cls + 1) begin
            if (class_exists(cls)) begin
                for (bit_idx = 0; bit_idx < class_width(cls); bit_idx = bit_idx + 1) begin
                    for (slow_rise = 0; slow_rise < 2; slow_rise = slow_rise + 1) begin
                        fault_en   = 1;
                        fault_row  = (cls == 5 || cls == 6) ? SITE_ROW - 1 : SITE_ROW;
                        fault_col  = SITE_COL;
                        fault_node = `FAULT_NODE_TDF_BASE + class_node(cls);
                        fault_bit  = bit_idx;
                        fault_val  = slow_rise;
                        run_bist;
                        activated_now = activated_a | activated_b;
                        detected_now  = (tdf_signature !== golden_signature);
                        injected[cls] = injected[cls] + 1;
                        if (activated_now) activated[cls] = activated[cls] + 1;
                        if (activated_a)   activated_in_a[cls] = activated_in_a[cls] + 1;
                        if (activated_b)   activated_in_b[cls] = activated_in_b[cls] + 1;
                        if (detected_now)  detected[cls] = detected[cls] + 1;
                        if (glitch_only)   glitch_runs[cls] = glitch_runs[cls] + 1;
                        if (detected_now && !activated_now) begin
                            errors = errors + 1;
                            $display("FAIL: detected without a real slow transition: class %0d bit %0d %0s", cls, bit_idx, slow_rise ? "STR" : "STF");
                        end
                        if (!detected_now && cls != 9)
                            $display("UNDETECTED: %0s bit %0d %0s (%0s)", class_name(cls), bit_idx,
                                     slow_rise ? "slow-to-rise" : "slow-to-fall", activated_now ? "activated" : "never activated");
                    end
                end
            end
        end
        fault_en = 0;

        $display("---- TDF campaign %0dx%0d, site PE(%0d,%0d), phases %0d..%0d, %0d patterns, fast %0d ns, slow %0d ns, delay %0d ns ----",
                 ROWS, COLS, SITE_ROW, SITE_COL, FIRST_PHASE, FIRST_PHASE + NUM_PHASES - 1, NUM_PATTERNS,
                 FAST_PERIOD_NS, SLOW_PERIOD_NS, `TDF_DELAY_NS);
        $display("%-24s %9s %10s %6s %6s %9s %16s %16s %12s", "class", "injected", "activated", "in A", "in B",
                 "detected", "act-not-detected", "never-activated", "glitch-seen");
        total_injected = 0; total_activated = 0; total_detected = 0;
        for (cls = 0; cls < NUM_CLASSES; cls = cls + 1) begin
            if (injected[cls] > 0) begin
                $display("%-24s %9d %10d %6d %6d %9d %16d %16d %12d", class_name(cls), injected[cls], activated[cls],
                         activated_in_a[cls], activated_in_b[cls], detected[cls],
                         activated[cls] - detected[cls], injected[cls] - activated[cls], glitch_runs[cls]);
                if (cls != 9) begin
                    total_injected  = total_injected + injected[cls];
                    total_activated = total_activated + activated[cls];
                    total_detected  = total_detected + detected[cls];
                end
            end
        end
        $display("TOTAL site PE(%0d,%0d) (excluding control): injected %0d, activated %0d, detected %0d, undetected %0d",
                 SITE_ROW, SITE_COL, total_injected, total_activated, total_detected, total_injected - total_detected);

        if (detected[9] != 0) begin errors = errors + 1; $display("FAIL: weight (static) TDF detected"); end
        if (EXPECT_NO_DETECTION && total_detected != 0) begin
            errors = errors + 1; $display("FAIL: control run detected %0d faults", total_detected);
        end
        if (errors == 0) $display("PASS: tb_tdf_array_campaign %0dx%0d site (%0d,%0d)", ROWS, COLS, SITE_ROW, SITE_COL);
        else             $display("FAIL: tb_tdf_array_campaign errors=%0d", errors);
        $finish;
    end
endmodule
