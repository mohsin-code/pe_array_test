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
//
// Per-capture attribution: the fault-free run records a trace (every PE's
// psum/delta after each capture edge, every MISR input word, the signature after
// each pattern). Each faulty capture is classed real (slow transition + excited),
// glitch (excited, no slow transition) or none, and compared with the trace:
// faulty value captured anywhere in the array, this pattern's MISR input changed,
// signature differs after this pattern. A fault is detected-by-real if a real
// capture changed the MISR input. Errors: a change on a none capture, or a
// detection that only glitch captures explain. +RECORD=<file> writes one CSV
// line per excited or differing capture.
module tb_tdf_array_campaign #(
    parameter ROWS                = 4,
    parameter COLS                = 4,
    parameter SITE_ROW            = 1,
    parameter SITE_COL            = 1,
    parameter ALL_PHASES          = 0,
    parameter NUM_PATTERNS        = 64,
    parameter SLOW_PERIOD_NS      = 40,
    parameter FAST_PERIOD_NS      = 10,
    parameter EXPECT_NO_DETECTION = 0,
    parameter REGISTER_OUTPUTS    = 1,
    parameter EXPECT_NO_GLITCH    = 0,
    parameter OBSERVE_LAST_ROW    = 1,
    parameter FORCE_LAST_ROW_Q    = 0,   // control: inject the last-row own-output class even without the capture-edge sample
    parameter ALLOW_WIDE_COLS     = 0,
    parameter EXPECT_UNDETECTED   = 0    // the number of injected faults (excluding control) that must stay undetected
);
    localparam PSUM_WIDTH = 24, SIG_WIDTH = 2*PSUM_WIDTH;
    localparam SITE_PHASE  = (SITE_ROW % 2) * 2 + (SITE_COL % 2);
    localparam NUM_PHASES  = ALL_PHASES ? 4 : 1;
    localparam FIRST_PHASE = ALL_PHASES ? 0 : SITE_PHASE;
    localparam NUM_CLASSES = 10;
    localparam NUM_CAPTURES = NUM_PHASES * NUM_PATTERNS;
    localparam SAMPLES_PER_PATTERN = ROWS + OBSERVE_LAST_ROW;   // SHIFT_OUT samples plus the capture-edge sample
    localparam STATE_BITS   = ROWS * COLS * 2 * PSUM_WIDTH;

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
                       .NUM_PHASES(NUM_PHASES), .FIRST_PHASE(FIRST_PHASE), .REGISTER_OUTPUTS(REGISTER_OUTPUTS), .OBSERVE_LAST_ROW(OBSERVE_LAST_ROW), .ALLOW_WIDE_COLS(ALLOW_WIDE_COLS)) dut (
        .clk(clk), .rst_n(rst_n),
        .tdf_start(tdf_start), .tdf_busy(tdf_busy), .tdf_done(tdf_done), .tdf_pass(tdf_pass),
        .tdf_signature(tdf_signature), .tdf_golden_signature(golden), .tdf_cycle_count(tdf_cycle_count),
        .fast_clock_request(fast_clock_request),
        .psum_out(psum_out), .delta_out(delta_out),
        .fault_en(fault_en), .fault_row(fault_row), .fault_col(fault_col),
        .fault_node(fault_node), .fault_bit(fault_bit), .fault_val(fault_val)
    );

    // The controller raises fast_clock_request one interval before the fast interval, so the
    // request seen just before a rising edge picks the length of the interval that edge starts.
    reg fast_next = 1'b0;
    always begin
        fast_next = fast_clock_request;
        clk = 1'b1;
        #1;
        if (fast_next) begin #(FAST_PERIOD_NS/2 - 1); clk = 1'b0; #(FAST_PERIOD_NS/2); end
        else                    begin #(SLOW_PERIOD_NS/2 - 1); clk = 1'b0; #(SLOW_PERIOD_NS/2); end
    end

    wire [ROWS*COLS-1:0] excited_vec, raw_vec;
    wire [STATE_BITS-1:0] array_state;
    genvar gr, gc;
    generate
        for (gr = 0; gr < ROWS; gr = gr + 1) begin : g_mon_row
            for (gc = 0; gc < COLS; gc = gc + 1) begin : g_mon_col
                assign excited_vec[gr*COLS+gc] = dut.u_pe_array.g_row[gr].g_col[gc].u_pe.tdf_excited;
                assign raw_vec[gr*COLS+gc]     = dut.u_pe_array.g_row[gr].g_col[gc].u_pe.tdf_selected_raw;
                assign array_state[(gr*COLS+gc)*2*PSUM_WIDTH +: 2*PSUM_WIDTH] =
                    {dut.u_pe_array.g_row[gr].g_col[gc].u_pe.psum_reg, dut.u_pe_array.g_row[gr].g_col[gc].u_pe.delta_reg};
            end
        end
    endgenerate
    wire any_excited = |excited_vec;
    wire any_raw     = |raw_vec;

    reg activated_a, activated_b, glitch_only;
    reg raw_before_launch, real_transition;
    always @(posedge clk) begin
        if (tdf_busy && dut.u_tdf_controller.array_state == `TDF_S_LAUNCH)
            raw_before_launch = (any_raw === 1'b1);
        if (tdf_busy && dut.u_tdf_controller.array_state == `TDF_S_CAPTURE && any_excited === 1'b1) begin
            real_transition = (raw_before_launch != fault_val) && ((any_raw === 1'b1) == fault_val);
            if (!real_transition)                     glitch_only = 1'b1;
            else if (dut.u_tdf_controller.is_type_a)  activated_a = 1'b1;
            else                                      activated_b = 1'b1;
        end
    end

    // ---------------- per-capture trace and attribution ----------------
    reg [STATE_BITS-1:0] golden_capture_state [0:NUM_CAPTURES-1];
    reg [SIG_WIDTH-1:0]  golden_misr_input    [0:NUM_CAPTURES*SAMPLES_PER_PATTERN-1];
    reg [SIG_WIDTH-1:0]  golden_pattern_sig   [0:NUM_CAPTURES-1];
    reg recording_golden = 0;
    integer record_fd = 0;
    integer capture_index, misr_sample_index;
    reg capture_pending, pattern_end_pending;
    reg previous_array_in_out = 1'b0;
    reg cap_slow_transition, cap_excited, cap_type_a, cap_faulty_captured, cap_input_changed, cap_sig_differs;
    reg [1:0]  cap_phase;
    reg [15:0] cap_pattern;
    // Class of a capture: 2 = real, 1 = glitch, 0 = none.
    reg [1:0] cap_class;   // a register, set at the capture edge before the capture-edge sample uses it
    reg [SIG_WIDTH-1:0] shadow_all_signature, shadow_real_signature;
    function [SIG_WIDTH-1:0] misr_step;
        input [SIG_WIDTH-1:0] current;
        input [SIG_WIDTH-1:0] data;
        misr_step = {current[SIG_WIDTH-2:0], 1'b0} ^ (current[SIG_WIDTH-1] ? 48'h8000_0030_0001 : {SIG_WIDTH{1'b0}}) ^ data;
    endfunction
    // per fault run
    integer run_real_caps, run_glitch_caps, run_real_captured, run_glitch_captured;
    integer run_real_changed, run_glitch_changed, run_unexplained, run_first_change_class;

    always @(posedge clk) begin
        if (tdf_busy && dut.u_tdf_controller.array_state == `TDF_S_CAPTURE) begin
            cap_slow_transition = (raw_before_launch != fault_val) && ((any_raw === 1'b1) == fault_val);
            cap_excited  = (any_excited === 1'b1);
            cap_class = !cap_excited ? 2'd0 : (cap_slow_transition ? 2'd2 : 2'd1);
            cap_type_a   = dut.u_tdf_controller.is_type_a;
            cap_phase    = dut.u_tdf_controller.array_phase;
            cap_pattern  = dut.u_tdf_controller.pattern_index;
            cap_input_changed = 1'b0;
            capture_pending = 1'b1;
        end
        // SHIFT_OUT samples, and the capture-edge sample (taken at the edge that ends the capture interval,
        // after the capture class above has been evaluated)
        if (tdf_busy && (dut.u_tdf_controller.array_state == `TDF_S_SHIFT_OUT || dut.u_tdf_controller.array_s_obs)) begin
            if (recording_golden) golden_misr_input[misr_sample_index] = dut.u_tdf_controller.fold;
            else if (dut.u_tdf_controller.fold !== golden_misr_input[misr_sample_index]) cap_input_changed = 1'b1;
            // Shadow MISRs (misr.v update rule): all inputs, and real captures only
            // (glitch/none patterns replaced by the fault-free input).
            shadow_all_signature  = misr_step(shadow_all_signature, dut.u_tdf_controller.fold);
            shadow_real_signature = misr_step(shadow_real_signature,
                (cap_class == 2'd2) ? dut.u_tdf_controller.fold : golden_misr_input[misr_sample_index]);
            misr_sample_index = misr_sample_index + 1;
        end
        // the pattern is over when the array leaves SHIFT_OUT; the signature holds until the next one
        if (previous_array_in_out && dut.u_tdf_controller.array_state != `TDF_S_SHIFT_OUT) pattern_end_pending = 1'b1;
        previous_array_in_out = (tdf_busy && dut.u_tdf_controller.array_state == `TDF_S_SHIFT_OUT);
    end

    always @(negedge clk) begin
        if (capture_pending) begin
            capture_pending = 1'b0;
            if (recording_golden) golden_capture_state[capture_index] = array_state;
            else cap_faulty_captured = (array_state !== golden_capture_state[capture_index]);
        end
        if (pattern_end_pending) begin
            pattern_end_pending = 1'b0;
            if (recording_golden) golden_pattern_sig[capture_index] = tdf_signature;
            else begin
                cap_sig_differs = (tdf_signature !== golden_pattern_sig[capture_index]);
                case (cap_class)
                    2'd2: begin
                        run_real_caps = run_real_caps + 1;
                        if (cap_faulty_captured) run_real_captured = run_real_captured + 1;
                        if (cap_input_changed)   run_real_changed  = run_real_changed + 1;
                    end
                    2'd1: begin
                        run_glitch_caps = run_glitch_caps + 1;
                        if (cap_faulty_captured) run_glitch_captured = run_glitch_captured + 1;
                        if (cap_input_changed)   run_glitch_changed  = run_glitch_changed + 1;
                    end
                    default:
                        if (cap_faulty_captured || cap_input_changed) run_unexplained = run_unexplained + 1;
                endcase
                if (cap_input_changed && run_first_change_class < 0) run_first_change_class = cap_class;
                if (record_fd != 0 && (cap_excited || cap_faulty_captured || cap_input_changed))
                    $fdisplay(record_fd, "%0d,%0d,%0d,%0d,%0s,%0d,%0s,%0d,%0d,%0s,%0s,%0d,%0d,%0d,%0d,%0d",
                              SITE_ROW, SITE_COL, fault_row, fault_col, class_label(cls), fault_bit,
                              fault_val ? "STR" : "STF", cap_phase, cap_pattern, cap_type_a ? "A" : "B",
                              cap_class == 2'd2 ? "real" : (cap_class == 2'd1 ? "glitch" : "none"),
                              cap_slow_transition, cap_excited, cap_faulty_captured, cap_input_changed, cap_sig_differs);
            end
            capture_index = capture_index + 1;
        end
    end

    function class_exists;
        input integer cls;
        case (cls)
            5, 6:    class_exists = (SITE_ROW > 0);
            7, 8:    class_exists = (SITE_ROW < ROWS - 1) || OBSERVE_LAST_ROW || FORCE_LAST_ROW_Q;   // last row: observed by the capture-edge sample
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

    function [8*12-1:0] class_label;
        input integer cls;
        case (cls)
            0: class_label = "act";
            1: class_label = "mult";
            2: class_label = "adder";
            3: class_label = "comp";
            4: class_label = "mux";
            5: class_label = "upper_psum";
            6: class_label = "upper_delta";
            7: class_label = "own_psum";
            8: class_label = "own_delta";
            default: class_label = "weight_ctrl";
        endcase
    endfunction

    // per-capture attribution, summed per class
    integer real_caps [0:NUM_CLASSES-1];
    integer real_captured [0:NUM_CLASSES-1];
    integer real_changed [0:NUM_CLASSES-1];
    integer glitch_caps [0:NUM_CLASSES-1];
    integer glitch_captured [0:NUM_CLASSES-1];
    integer glitch_changed [0:NUM_CLASSES-1];
    integer detected_by_real [0:NUM_CLASSES-1];
    integer detected_glitch_only [0:NUM_CLASSES-1];
    integer first_change_glitch [0:NUM_CLASSES-1];
    integer aliased [0:NUM_CLASSES-1];
    integer unexplained [0:NUM_CLASSES-1];
    reg [8*128-1:0] record_file;

    integer injected [0:NUM_CLASSES-1];
    integer activated [0:NUM_CLASSES-1];
    integer activated_in_a [0:NUM_CLASSES-1];
    integer activated_in_b [0:NUM_CLASSES-1];
    integer detected [0:NUM_CLASSES-1];
    integer glitch_runs [0:NUM_CLASSES-1];
    integer cls, bit_idx, slow_rise, errors, watchdog, fd, rc, golden_patterns, golden_cycles, golden_checks;
    integer total_injected, total_activated, total_detected, total_glitch_captures;
    reg detected_now, activated_now, detected_real_only;
    reg [8*128-1:0] golden_file;
    reg [SIG_WIDTH-1:0] golden_signature;

    task run_bist;
        begin
            activated_a = 0; activated_b = 0; glitch_only = 0;
            capture_index = 0; misr_sample_index = 0; capture_pending = 0; pattern_end_pending = 0;
            run_real_caps = 0; run_glitch_caps = 0; run_real_captured = 0; run_glitch_captured = 0;
            run_real_changed = 0; run_glitch_changed = 0; run_unexplained = 0; run_first_change_class = -1;
            shadow_all_signature = 0; shadow_real_signature = 0;
            @(negedge clk); tdf_start = 1;
            @(negedge clk); tdf_start = 0;
            repeat (3) @(negedge clk);   // registered busy/done lag the start; the previous run's done is still high
            watchdog = 0;
            while (!tdf_done && watchdog < 2000000) begin @(negedge clk); watchdog = watchdog + 1; end
            repeat (3) @(negedge clk);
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
            real_caps[cls] = 0; real_captured[cls] = 0; real_changed[cls] = 0;
            glitch_caps[cls] = 0; glitch_captured[cls] = 0; glitch_changed[cls] = 0;
            detected_by_real[cls] = 0; detected_glitch_only[cls] = 0; first_change_glitch[cls] = 0;
            aliased[cls] = 0; unexplained[cls] = 0;
        end
        if ($value$plusargs("RECORD=%s", record_file)) begin
            record_fd = $fopen(record_file, "w");
            if (record_fd == 0) begin $display("FAIL: cannot open %0s", record_file); $finish; end
            $fdisplay(record_fd, "site_row,site_col,fault_row,fault_col,class,bit,polarity,phase,pattern,type,capture_class,slow_transition,excited,faulty_captured,misr_input_changed,signature_differs_after");
        end

        repeat (3) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);

        recording_golden = 1;
        run_bist;
        recording_golden = 0;
        if (tdf_pass !== 1'b1) begin errors = errors + 1; $display("FAIL: fault-free run did not pass"); end
        if (capture_index != NUM_CAPTURES || misr_sample_index != NUM_CAPTURES * SAMPLES_PER_PATTERN) begin
            errors = errors + 1;
            $display("FAIL: trace has %0d captures / %0d MISR samples, expected %0d / %0d",
                     capture_index, misr_sample_index, NUM_CAPTURES, NUM_CAPTURES * SAMPLES_PER_PATTERN);
        end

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
                        real_caps[cls]       = real_caps[cls] + run_real_caps;
                        real_captured[cls]   = real_captured[cls] + run_real_captured;
                        real_changed[cls]    = real_changed[cls] + run_real_changed;
                        glitch_caps[cls]     = glitch_caps[cls] + run_glitch_caps;
                        glitch_captured[cls] = glitch_captured[cls] + run_glitch_captured;
                        glitch_changed[cls]  = glitch_changed[cls] + run_glitch_changed;
                        unexplained[cls]     = unexplained[cls] + run_unexplained;
                        detected_real_only = (shadow_real_signature !== golden_signature);
                        if (shadow_all_signature !== tdf_signature) begin
                            errors = errors + 1; $display("FAIL: shadow MISR %h != RTL signature %h", shadow_all_signature, tdf_signature);
                        end
                        if (detected_real_only)                   detected_by_real[cls] = detected_by_real[cls] + 1;
                        if (detected_now && !detected_real_only)  detected_glitch_only[cls] = detected_glitch_only[cls] + 1;
                        if (run_first_change_class == 1)           first_change_glitch[cls] = first_change_glitch[cls] + 1;
                        if (!detected_now && (run_real_changed + run_glitch_changed) > 0) aliased[cls] = aliased[cls] + 1;
                        if (capture_index != NUM_CAPTURES) begin
                            errors = errors + 1; $display("FAIL: faulty run had %0d captures", capture_index);
                        end
                        if (run_unexplained > 0) begin
                            errors = errors + 1;
                            $display("FAIL: %0s bit %0d %0s: %0d captures changed state or MISR input without excitation",
                                     class_name(cls), bit_idx, slow_rise ? "STR" : "STF", run_unexplained);
                        end
                        if (detected_now && !detected_real_only) begin
                            errors = errors + 1;
                            $display("FAIL: %0s bit %0d %0s detected, but real captures alone do not change the signature",
                                     class_name(cls), bit_idx, slow_rise ? "STR" : "STF");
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

        $display("attribution: ->Q = faulty value captured, ->MI = MISR input changed (captures, summed over faults);");
        $display("  det-real = signature differs with real captures only (shadow MISR); det-glit = detected, but not by real captures alone;");
        $display("  1st-glit = first MISR input change came from a glitch capture; aliased / unexpl (fault counts)");
        $display("%-24s %9s %9s %9s %9s %9s %9s %9s %9s %9s %9s %9s", "class",
                 "real cap", "real ->Q", "real->MI", "glit cap", "glit ->Q", "glit->MI",
                 "det-real", "det-glit", "1st-glit", "aliased", "unexpl");
        for (cls = 0; cls < NUM_CLASSES; cls = cls + 1) begin
            if (injected[cls] > 0)
                $display("%-24s %9d %9d %9d %9d %9d %9d %9d %9d %9d %9d %9d", class_name(cls),
                         real_caps[cls], real_captured[cls], real_changed[cls],
                         glitch_caps[cls], glitch_captured[cls], glitch_changed[cls],
                         detected_by_real[cls], detected_glitch_only[cls], first_change_glitch[cls],
                         aliased[cls], unexplained[cls]);
        end
        total_glitch_captures = 0;
        for (cls = 0; cls < NUM_CLASSES; cls = cls + 1) total_glitch_captures = total_glitch_captures + glitch_caps[cls];
        $display("glitch captures at site PE(%0d,%0d), all classes: %0d (REGISTER_OUTPUTS=%0d)", SITE_ROW, SITE_COL, total_glitch_captures, REGISTER_OUTPUTS);
        if (EXPECT_NO_GLITCH && total_glitch_captures != 0) begin
            errors = errors + 1; $display("FAIL: %0d glitch captures, expected none", total_glitch_captures);
        end
        if (record_fd != 0) $fclose(record_fd);

        if (detected[9] != 0) begin errors = errors + 1; $display("FAIL: weight (static) TDF detected"); end
        if (!EXPECT_NO_DETECTION && (total_injected - total_detected) != EXPECT_UNDETECTED) begin
            errors = errors + 1; $display("FAIL: %0d undetected faults, expected %0d", total_injected - total_detected, EXPECT_UNDETECTED);
        end
        if (EXPECT_NO_DETECTION && total_detected != 0) begin
            errors = errors + 1; $display("FAIL: control run detected %0d faults", total_detected);
        end
        if (errors == 0) $display("PASS: tb_tdf_array_campaign %0dx%0d site (%0d,%0d)", ROWS, COLS, SITE_ROW, SITE_COL);
        else             $display("FAIL: tb_tdf_array_campaign errors=%0d", errors);
        $finish;
    end
endmodule
