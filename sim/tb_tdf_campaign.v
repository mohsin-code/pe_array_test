`timescale 1ns/1ps
`include "bist_defs.vh"
// Transition-delay fault campaign for one target PE (build with +define+TDF_INJECT).
//
// Fault list (slow-to-rise and slow-to-fall on every bit):
//   target PE : activation reg, multiplier, adder, comparator, mux output
//   upper PE  : psum reg, delta reg (the launch registers of the target's inputs)
//   control   : target weight reg (static, outside the at-speed domain)
// Per fault, one full TDF BIST run. Reported separately:
//   injected, activated (fault effect present on the node at a capture edge,
//   split by pattern type A / B), detected (MISR signature != golden),
//   activated-but-not-detected, never activated.
// Activated = the fault-free bit made the slow transition between launch and
// capture AND the fault effect was present at the capture edge. Excitation with
// no real transition (delta-cycle glitch) is counted as glitch-seen.
// Detected without a real activation is an error.
// -gFAST_PERIOD_NS=<n> -gEXPECT_NO_DETECTION=1 runs the timing control:
// with FAST >= TDF_DELAY_NS nothing may be detected.
module tb_tdf_campaign #(
    parameter NUM_PATTERNS        = 64,
    parameter FIRST_PHASE         = 3,
    parameter SLOW_PERIOD_NS      = 40,
    parameter FAST_PERIOD_NS      = 10,
    parameter EXPECT_NO_DETECTION = 0
);
    localparam PSUM_WIDTH = 24, SIG_WIDTH = 2*PSUM_WIDTH;
    localparam TARGET_ROW = FIRST_PHASE >> 1, TARGET_COL = FIRST_PHASE & 1;
    localparam NUM_CLASSES = 8;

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
    wire [SIG_WIDTH-1:0] psum_out, delta_out;

    pe_tdf_cell_top #(.NUM_PATTERNS(NUM_PATTERNS), .NUM_PHASES(1), .FIRST_PHASE(FIRST_PHASE)) dut (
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

    wire any_excited = dut.u_pe_array.g_row[0].g_col[0].u_pe.tdf_excited
                     | dut.u_pe_array.g_row[0].g_col[1].u_pe.tdf_excited
                     | dut.u_pe_array.g_row[1].g_col[0].u_pe.tdf_excited
                     | dut.u_pe_array.g_row[1].g_col[1].u_pe.tdf_excited;

    wire any_selected_raw = dut.u_pe_array.g_row[0].g_col[0].u_pe.tdf_selected_raw
                          | dut.u_pe_array.g_row[0].g_col[1].u_pe.tdf_selected_raw
                          | dut.u_pe_array.g_row[1].g_col[0].u_pe.tdf_selected_raw
                          | dut.u_pe_array.g_row[1].g_col[1].u_pe.tdf_selected_raw;

    // An activation counts only if the fault-free bit really made the slow
    // transition between the launch and capture edges; an `excited` with no
    // such transition (delta-cycle glitch) is counted separately.
    reg activated_a, activated_b, glitch_only;
    reg raw_before_launch, real_transition;
    always @(posedge clk) begin
        if (tdf_busy && dut.u_tdf_controller.state == `TDF_S_LAUNCH)
            raw_before_launch = (any_selected_raw === 1'b1);
        if (tdf_busy && dut.u_tdf_controller.state == `TDF_S_CAPTURE && any_excited === 1'b1) begin
            real_transition = (raw_before_launch != fault_val) && ((any_selected_raw === 1'b1) == fault_val);
            if (!real_transition)                     glitch_only = 1'b1;
            else if (dut.u_tdf_controller.is_type_a)  activated_a = 1'b1;
            else                                      activated_b = 1'b1;
        end
    end

    // class -> (pe row, pe col, node, width)
    function [3:0] class_node;
        input integer cls;
        case (cls)
            0: class_node = `FAULT_NODE_ACT_REG;
            1: class_node = `FAULT_NODE_PRODUCT;
            2: class_node = `FAULT_NODE_ADDER;
            3: class_node = `FAULT_NODE_COMPARATOR;
            4: class_node = `FAULT_NODE_MUX_OUT;
            5: class_node = `FAULT_NODE_PSUM_REG;
            6: class_node = `FAULT_NODE_DELTA_REG;
            default: class_node = `FAULT_NODE_WEIGHT_REG;
        endcase
    endfunction
    function integer class_width;
        input integer cls;
        case (cls)
            0: class_width = 8;
            1: class_width = 16;
            3: class_width = 1;
            7: class_width = 8;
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
            default: class_name = "target weight (control)";
        endcase
    endfunction

    integer injected [0:NUM_CLASSES-1];
    integer activated [0:NUM_CLASSES-1];
    integer activated_in_a [0:NUM_CLASSES-1];
    integer activated_in_b [0:NUM_CLASSES-1];
    integer detected [0:NUM_CLASSES-1];
    integer glitch_runs [0:NUM_CLASSES-1];
    integer cls, bit_idx, slow_rise, errors, watchdog, fd, rc, golden_patterns, golden_cycles;
    integer total_injected, total_activated, total_detected, first_class;
    reg detected_now, activated_now;
    reg [8*128-1:0] golden_file;
    reg [SIG_WIDTH-1:0] golden_signature;

    task run_bist;
        begin
            activated_a = 0; activated_b = 0; glitch_only = 0;
            @(negedge clk); tdf_start = 1;
            @(negedge clk); tdf_start = 0;
            watchdog = 0;
            while (!tdf_done && watchdog < 200000) begin @(negedge clk); watchdog = watchdog + 1; end
            @(negedge clk);
        end
    endtask

    initial begin
        errors = 0;
`ifndef TDF_INJECT
        $display("FAIL: tb_tdf_campaign needs +define+TDF_INJECT");
        $finish;
`endif
        if (!$value$plusargs("GOLDEN=%s", golden_file)) begin $display("FAIL: needs +GOLDEN=<file>"); $finish; end
        fd = $fopen(golden_file, "r");
        if (fd == 0) begin $display("FAIL: cannot open %0s", golden_file); $finish; end
        rc = $fscanf(fd, "%h %d %d\n", golden_signature, golden_patterns, golden_cycles);
        $fclose(fd);
        golden = golden_signature;
        for (cls = 0; cls < NUM_CLASSES; cls = cls + 1) begin
            injected[cls] = 0; activated[cls] = 0; activated_in_a[cls] = 0; activated_in_b[cls] = 0; detected[cls] = 0; glitch_runs[cls] = 0;
        end

        repeat (3) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);

        run_bist;
        if (tdf_pass !== 1'b1) begin errors = errors + 1; $display("FAIL: fault-free run did not pass"); end

        // upper-PE classes only exist for a row-1 target
        first_class = 0;
        for (cls = 0; cls < NUM_CLASSES; cls = cls + 1) begin
            if (!(TARGET_ROW == 0 && (cls == 5 || cls == 6))) begin
                for (bit_idx = 0; bit_idx < class_width(cls); bit_idx = bit_idx + 1) begin
                    for (slow_rise = 0; slow_rise < 2; slow_rise = slow_rise + 1) begin
                        fault_en   = 1;
                        fault_row  = (cls == 5 || cls == 6) ? TARGET_ROW - 1 : TARGET_ROW;
                        fault_col  = TARGET_COL;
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
                            $display("FAIL: detected without a real slow transition (glitch only or none): class %0d bit %0d %0s", cls, bit_idx, slow_rise ? "STR" : "STF");
                        end
                        if (!detected_now && cls != 7)
                            $display("UNDETECTED: %0s bit %0d %0s (%0s)", class_name(cls), bit_idx,
                                     slow_rise ? "slow-to-rise" : "slow-to-fall", activated_now ? "activated" : "never activated");
                    end
                end
            end
        end
        fault_en = 0;

        $display("---- transition-delay campaign: target PE(%0d,%0d), %0d patterns, fast %0d ns, slow %0d ns, delay %0d ns ----",
                 TARGET_ROW, TARGET_COL, NUM_PATTERNS, FAST_PERIOD_NS, SLOW_PERIOD_NS, `TDF_DELAY_NS);
        $display("%-24s %9s %10s %6s %6s %9s %16s %16s %12s", "class", "injected", "activated", "in A", "in B",
                 "detected", "act-not-detected", "never-activated", "glitch-seen");
        total_injected = 0; total_activated = 0; total_detected = 0;
        for (cls = 0; cls < NUM_CLASSES; cls = cls + 1) begin
            if (injected[cls] > 0) begin
                $display("%-24s %9d %10d %6d %6d %9d %16d %16d %12d", class_name(cls), injected[cls], activated[cls],
                         activated_in_a[cls], activated_in_b[cls], detected[cls],
                         activated[cls] - detected[cls], injected[cls] - activated[cls], glitch_runs[cls]);
                if (cls != 7) begin
                    total_injected  = total_injected + injected[cls];
                    total_activated = total_activated + activated[cls];
                    total_detected  = total_detected + detected[cls];
                end
            end
        end
        $display("TOTAL (excluding control): injected %0d, activated %0d, detected %0d, undetected %0d",
                 total_injected, total_activated, total_detected, total_injected - total_detected);

        if (detected[7] != 0) begin errors = errors + 1; $display("FAIL: weight (static) TDF detected"); end
        if (EXPECT_NO_DETECTION && total_detected != 0) begin
            errors = errors + 1; $display("FAIL: control run detected %0d faults", total_detected);
        end
        if (errors == 0) $display("PASS: tb_tdf_campaign");
        else             $display("FAIL: tb_tdf_campaign errors=%0d", errors);
        $finish;
    end
endmodule
