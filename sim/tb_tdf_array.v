`timescale 1ns/1ps
`include "bist_defs.vh"
// Transition-delay BIST on a ROWS x COLS array (build with +define+TDF_INJECT).
//
// Clock: on-chip clock controller model; only the interval ending at a capture
// edge is FAST_PERIOD_NS, every other interval SLOW_PERIOD_NS.
//
// Checks
//   - every interval length
//   - non-target lanes (columns / rows of the other parity) carry only zeros
//   - every target PE of the phase captures the closed form, every pattern
//   - signature, cycles and number of target captures equal tests/tdf_array_model.py
//   - rerun identical
//   - slow-to-rise / slow-to-fall on an adder bit of PE (FAULT_ROW, FAULT_COL):
//     activated by a real transition, that PE's activated type-A captures have exactly
//     that bit wrong, detected through the MISR
//   - TDF on the static weight register: never activated, not detected
//   - stuck-at fault detected in the same build
//   - before every launch edge every PE holds the parity-rule state (weights 0
//     except at targets); after it every upper PE in a target column holds V2
//   - register toggle ratio during the fault-free run
//   - +REFERENCE=<file>: fault-free signature equals a reference signature (2x2 gate)
// -gLOW_POWER_MASK=0: toggle baseline only (no masking of non-target lanes);
//   only the target captures are checked, no golden.
module tb_tdf_array #(
    parameter ROWS           = 4,
    parameter COLS           = 4,
    parameter NUM_PATTERNS   = 64,
    parameter NUM_PHASES     = 4,
    parameter FIRST_PHASE    = 0,
    parameter SLOW_PERIOD_NS = 40,
    parameter FAST_PERIOD_NS = 10,
    parameter ADDER_FAULT_BIT = 0,
    parameter FAULT_ROW      = (ROWS > 1) ? 1 : 0,
    parameter FAULT_COL      = (COLS > 1) ? 1 : 0,
    parameter LOW_POWER_MASK = 1,
    parameter REGISTER_OUTPUTS = 1,
    parameter OBSERVE_LAST_ROW = 1,
    parameter ALLOW_WIDE_COLS = 0
);
    localparam PSUM_WIDTH = 24, SIG_WIDTH = 2*PSUM_WIDTH;
    localparam [3:0] TDF_ADDER  = `FAULT_NODE_TDF_BASE + `FAULT_NODE_ADDER;
    localparam [3:0] TDF_WEIGHT = `FAULT_NODE_TDF_BASE + `FAULT_NODE_WEIGHT_REG;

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
                       .NUM_PHASES(NUM_PHASES), .FIRST_PHASE(FIRST_PHASE), .LOW_POWER_MASK(LOW_POWER_MASK),
                       .REGISTER_OUTPUTS(REGISTER_OUTPUTS), .OBSERVE_LAST_ROW(OBSERVE_LAST_ROW), .ALLOW_WIDE_COLS(ALLOW_WIDE_COLS)) dut (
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

    `define CTRL dut.u_tdf_controller
    integer errors = 0;
    integer interval_checks = 0, capture_checks = 0, schedule_checks = 0;
    integer activated_captures = 0, wrong_bit_captures = 0;
    integer state_checks = 0, toggle_bits = 0, toggle_edges = 0;
    reg check_captures = 0, check_faulty_bit = 0, measure_toggles = 0;

    function integer popcount;
        input [63:0] value;
        integer k;
        begin
            popcount = 0;
            for (k = 0; k < 64; k = k + 1) popcount = popcount + value[k];
        end
    endfunction
    realtime last_edge = 0;

    // pre-edge controller view, captured once per edge
    reg [3:0] state_at_edge;
    reg [1:0] phase_at_edge;
    reg       type_a_at_edge;
    reg [PSUM_WIDTH-1:0] want_psum, want_delta;
    always @(posedge clk) begin
        state_at_edge  = `CTRL.array_state;
        phase_at_edge  = `CTRL.array_phase;
        type_a_at_edge = `CTRL.is_type_a;
        want_psum  = type_a_at_edge ? (`CTRL.pat_weight * `CTRL.pat_act2 + `CTRL.pat_psum2) : `CTRL.pat_psum1;
        want_delta = type_a_at_edge ? want_psum : `CTRL.pat_delta;
    end

    // ---------------- per-PE monitors ----------------
    wire [ROWS*COLS-1:0] excited_vec, raw_vec;
    genvar gr, gc;
    generate
        for (gr = 0; gr < ROWS; gr = gr + 1) begin : g_mon_row
            for (gc = 0; gc < COLS; gc = gc + 1) begin : g_mon_col
                assign excited_vec[gr*COLS+gc] = dut.u_pe_array.g_row[gr].g_col[gc].u_pe.tdf_excited;
                assign raw_vec[gr*COLS+gc]     = dut.u_pe_array.g_row[gr].g_col[gc].u_pe.tdf_selected_raw;
                wire [63:0] pe_state = {dut.u_pe_array.g_row[gr].g_col[gc].u_pe.weight_reg,
                                        dut.u_pe_array.g_row[gr].g_col[gc].u_pe.act_reg,
                                        dut.u_pe_array.g_row[gr].g_col[gc].u_pe.psum_reg,
                                        dut.u_pe_array.g_row[gr].g_col[gc].u_pe.delta_reg};
                reg [63:0] previous_state;
                reg        t_row, t_col;
                reg [7:0]  want_w, want_a;
                reg [PSUM_WIDTH-1:0] want_p, want_d;
                always @(posedge clk) begin
                    if (measure_toggles && tdf_busy) begin
                        #1;
                        toggle_bits = toggle_bits + popcount(pe_state ^ previous_state);
                    end
                    previous_state = pe_state;
                end
                always @(posedge clk) begin
                    t_row = ((gr % 2) == `CTRL.array_phase[1]);
                    t_col = ((gc % 2) == `CTRL.array_phase[0]);
                    if (check_captures && LOW_POWER_MASK && tdf_busy && `CTRL.array_state == `TDF_S_LAUNCH) begin
                        want_w = (t_row && t_col) ? `CTRL.pat_weight : 8'd0;
                        want_a = t_row ? (t_col ? `CTRL.pat_act1 : `CTRL.pat_act2) : 8'd0;
                        want_p = t_col ? (t_row ? `CTRL.v2_psum  : `CTRL.v1_psum)  : 0;
                        want_d = t_col ? (t_row ? `CTRL.v2_delta : `CTRL.v1_delta) : 0;
                        state_checks = state_checks + 1;
                        if (pe_state !== {want_w, want_a, want_p, want_d}) begin
                            errors = errors + 1;
                            $display("FAIL: pre-launch PE(%0d,%0d) phase %0d w=%h a=%h p=%h d=%h want %h %h %h %h", gr, gc,
                                     `CTRL.array_phase, pe_state[63:56], pe_state[55:48], pe_state[47:24], pe_state[23:0],
                                     want_w, want_a, want_p, want_d);
                        end
                    end
                    if (check_captures && LOW_POWER_MASK && tdf_busy && `CTRL.array_state == `TDF_S_CAPTURE && t_col && !t_row) begin
                        state_checks = state_checks + 1;
                        if (pe_state[47:0] !== {`CTRL.v2_psum, `CTRL.v2_delta}) begin
                            errors = errors + 1;
                            $display("FAIL: upper PE(%0d,%0d) after launch p=%h d=%h want V2 %h %h", gr, gc,
                                     pe_state[47:24], pe_state[23:0], `CTRL.v2_psum, `CTRL.v2_delta);
                        end
                    end
                end
                always @(posedge clk) begin
                    if (tdf_busy && `CTRL.array_state == `TDF_S_CAPTURE && check_captures &&
                        (gr % 2) == `CTRL.array_phase[1] && (gc % 2) == `CTRL.array_phase[0]) begin
                        #2;  // after the capture edge
                        capture_checks = capture_checks + 1;
                        if (dut.u_pe_array.g_row[gr].g_col[gc].u_pe.psum_reg !== want_psum ||
                            dut.u_pe_array.g_row[gr].g_col[gc].u_pe.delta_reg !== want_delta) begin
                            errors = errors + 1;
                            $display("FAIL: PE(%0d,%0d) phase %0d capture psum=%h delta=%h want %h %h", gr, gc,
                                     phase_at_edge, dut.u_pe_array.g_row[gr].g_col[gc].u_pe.psum_reg,
                                     dut.u_pe_array.g_row[gr].g_col[gc].u_pe.delta_reg, want_psum, want_delta);
                        end
                    end
                end
            end
        end
    endgenerate
    wire any_excited = |excited_vec;
    wire any_raw     = |raw_vec;

    // real-transition activation and faulty-bit check at the faulted PE
    reg raw_before_launch, excited_at_capture, real_transition, faulted_is_target;
    always @(posedge clk) begin
        if (tdf_busy && `CTRL.array_state == `TDF_S_LAUNCH) raw_before_launch = (any_raw === 1'b1);
        if (tdf_busy && `CTRL.array_state == `TDF_S_CAPTURE) begin
            excited_at_capture = (any_excited === 1'b1);
            real_transition = (raw_before_launch != fault_val) && ((any_raw === 1'b1) == fault_val);
            faulted_is_target = ((FAULT_ROW % 2) == `CTRL.array_phase[1]) && ((FAULT_COL % 2) == `CTRL.array_phase[0]);
            if (excited_at_capture && real_transition) activated_captures = activated_captures + 1;
            if (check_faulty_bit && excited_at_capture && real_transition && `CTRL.is_type_a && faulted_is_target) begin
                #2;
                if (dut.u_pe_array.g_row[FAULT_ROW].g_col[FAULT_COL].u_pe.psum_reg !== (want_psum ^ (24'd1 << ADDER_FAULT_BIT))) begin
                    errors = errors + 1;
                    $display("FAIL: activated adder fault at PE(%0d,%0d): capture %h, want %h", FAULT_ROW, FAULT_COL,
                             dut.u_pe_array.g_row[FAULT_ROW].g_col[FAULT_COL].u_pe.psum_reg, want_psum ^ (24'd1 << ADDER_FAULT_BIT));
                end else
                    wrong_bit_captures = wrong_bit_captures + 1;
            end
        end
    end

    // interval and schedule checks
    integer lane;
    always @(posedge clk) begin
        if (tdf_busy && last_edge > 0) begin
            interval_checks = interval_checks + 1;
            if (($realtime - last_edge) != ((`CTRL.array_state == `TDF_S_CAPTURE) ? FAST_PERIOD_NS : SLOW_PERIOD_NS)) begin
                errors = errors + 1;
                $display("FAIL: interval %0t before edge in state %0d", $realtime - last_edge, `CTRL.array_state);
            end
            schedule_checks = schedule_checks + 1;
            if (LOW_POWER_MASK)
            for (lane = 0; lane < COLS; lane = lane + 1)
                if ((lane % 2) != `CTRL.array_phase[0] &&
                    (`CTRL.psum_in[lane*PSUM_WIDTH +: PSUM_WIDTH] !== 0 || `CTRL.delta_in[lane*PSUM_WIDTH +: PSUM_WIDTH] !== 0 ||
                     `CTRL.weight_in[lane*8 +: 8] !== 0)) begin
                    errors = errors + 1;
                    $display("FAIL: non-target column %0d not zero (phase %0d)", lane, `CTRL.array_phase);
                end
            if (LOW_POWER_MASK)
            for (lane = 0; lane < ROWS; lane = lane + 1)
                if ((lane % 2) != `CTRL.array_phase[1] && `CTRL.act_in[lane*8 +: 8] !== 0) begin
                    errors = errors + 1;
                    $display("FAIL: non-target row %0d act not zero (phase %0d)", lane, `CTRL.array_phase);
                end
        end
        last_edge = $realtime;
    end

    // ---------------- runs ----------------
    integer fd, rc, golden_patterns, golden_cycles, golden_checks, watchdog;
    reg [8*128-1:0] golden_file, reference_file;
    reg [SIG_WIDTH-1:0] reference_signature;
    reg [SIG_WIDTH-1:0] golden_signature, first_signature;

    task run_bist;
        begin
            @(negedge clk); tdf_start = 1;
            @(negedge clk); tdf_start = 0;
            repeat (3) @(negedge clk);   // registered busy/done lag the start; the previous run's done is still high
            watchdog = 0;
            while (!tdf_done && watchdog < 2000000) begin @(negedge clk); watchdog = watchdog + 1; end
            if (watchdog >= 2000000) begin errors = errors + 1; $display("FAIL: timeout"); end
            repeat (3) @(negedge clk);
        end
    endtask

    task expect_true;
        input condition;
        input [255:0] label;
        begin
            if (!condition) begin errors = errors + 1; $display("FAIL: %0s", label); end
        end
    endtask

    task adder_fault_run;
        input slow_to_rise;
        input [255:0] label;
        begin
            activated_captures = 0; wrong_bit_captures = 0;
            fault_en = 1; fault_row = FAULT_ROW; fault_col = FAULT_COL;
            fault_node = TDF_ADDER; fault_bit = ADDER_FAULT_BIT; fault_val = slow_to_rise;
            check_faulty_bit = 1;
            run_bist;
            check_faulty_bit = 0; fault_en = 0;
            $display("%0s adder bit %0d at PE(%0d,%0d): activated at %0d captures, %0d checked wrong-bit captures, signature %h (%0s)",
                     label, ADDER_FAULT_BIT, FAULT_ROW, FAULT_COL, activated_captures, wrong_bit_captures, tdf_signature,
                     (tdf_signature !== golden_signature) ? "DETECTED" : "not detected");
            expect_true(activated_captures > 0, "adder fault activated by a real transition");
            expect_true(wrong_bit_captures > 0, "activated type-A capture has exactly the faulty bit wrong");
            expect_true(tdf_signature !== golden_signature && !tdf_pass, "adder fault detected via MISR");
        end
    endtask

    initial begin
`ifndef TDF_INJECT
        $display("FAIL: tb_tdf_array needs +define+TDF_INJECT");
        $finish;
`endif
        if (!$value$plusargs("GOLDEN=%s", golden_file)) begin $display("FAIL: needs +GOLDEN=<file>"); $finish; end
        fd = $fopen(golden_file, "r");
        if (fd == 0) begin $display("FAIL: cannot open %0s", golden_file); $finish; end
        rc = $fscanf(fd, "%h %d %d %d\n", golden_signature, golden_patterns, golden_cycles, golden_checks);
        $fclose(fd);
        golden = golden_signature;

        repeat (3) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);

        // 1. fault-free
        check_captures = 1; measure_toggles = 1;
        run_bist;
        check_captures = 0; measure_toggles = 0;
        $display("toggle ratio %0dx%0d mask=%0d: %0d bit toggles / (%0d cycles x %0d register bits) = %0.2f%%",
                 ROWS, COLS, LOW_POWER_MASK, toggle_bits, tdf_cycle_count, ROWS*COLS*64,
                 100.0 * toggle_bits / (1.0 * tdf_cycle_count * ROWS * COLS * 64));
        if (!LOW_POWER_MASK) begin
            expect_true(capture_checks == golden_checks, "every target capture checked (baseline)");
            if (errors == 0) $display("PASS: tb_tdf_array toggle baseline %0dx%0d", ROWS, COLS);
            else             $display("FAIL: tb_tdf_array toggle baseline errors=%0d", errors);
            $finish;
        end
        if ($value$plusargs("REFERENCE=%s", reference_file)) begin
            fd = $fopen(reference_file, "r");
            rc = $fscanf(fd, "%h", reference_signature);
            $fclose(fd);
            $display("reference gate: signature %h vs reference %h", tdf_signature, reference_signature);
            expect_true(tdf_signature === reference_signature, "signature equals the 2x2 reference");
        end
        $display("fault-free %0dx%0d: signature=%h golden=%h cycles=%0d (model %0d) target captures=%0d (model %0d) intervals=%0d",
                 ROWS, COLS, tdf_signature, golden_signature, tdf_cycle_count, golden_cycles,
                 capture_checks, golden_checks, interval_checks);
        expect_true(tdf_pass === 1'b1,                  "fault-free pass");
        expect_true(tdf_signature === golden_signature, "signature equals model");
        expect_true(tdf_cycle_count == golden_cycles,   "cycle count equals model");
        expect_true(capture_checks == golden_checks,    "every target capture checked");
        expect_true(state_checks > 0,                   "pre/post-launch state checked");
        $display("pre/post-launch state checks: %0d", state_checks);
        first_signature = tdf_signature;

        // 2. reproducible
        run_bist;
        expect_true(tdf_pass === 1'b1 && tdf_signature === first_signature, "rerun identical");

        // 3. both polarities
        adder_fault_run(1'b1, "slow-to-rise");
        adder_fault_run(1'b0, "slow-to-fall");

        // 4. static weight: outside the at-speed domain
        activated_captures = 0;
        fault_en = 1; fault_row = FAULT_ROW; fault_col = FAULT_COL;
        fault_node = TDF_WEIGHT; fault_bit = 0; fault_val = 1;
        run_bist;
        fault_en = 0;
        expect_true(activated_captures == 0 && tdf_pass === 1'b1, "weight TDF neither activated nor detected");

        // 5. stuck-at in the same build
        fault_en = 1; fault_node = `FAULT_NODE_ADDER; fault_bit = 3; fault_val = 1;
        run_bist;
        fault_en = 0;
        expect_true(tdf_pass === 1'b0, "stuck-at fault detected");

        // 6. fault-free again
        run_bist;
        expect_true(tdf_pass === 1'b1 && tdf_signature === first_signature, "pass after faults removed");

        if (errors == 0) $display("PASS: tb_tdf_array %0dx%0d phases=%0d patterns=%0d fast=%0dns slow=%0dns",
                                  ROWS, COLS, NUM_PHASES, NUM_PATTERNS, FAST_PERIOD_NS, SLOW_PERIOD_NS);
        else             $display("FAIL: tb_tdf_array %0dx%0d errors=%0d", ROWS, COLS, errors);
        $finish;
    end
endmodule
