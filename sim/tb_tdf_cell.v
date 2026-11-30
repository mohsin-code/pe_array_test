`timescale 1ns/1ps
`include "bist_defs.vh"
// Launch/capture transition-delay BIST on one 2x2 PE group (build with +define+TDF_INJECT).
//
// Clock: models an on-chip clock controller. Every interval is SLOW_PERIOD_NS
// except the one ending at the capture edge, which is FAST_PERIOD_NS.
//
// Checks
//   - every launch->capture interval is FAST, every other interval SLOW
//   - non-target columns/rows receive only zeros (four-phase low-switching schedule)
//   - every target capture equals the closed form (A: W*A2+P2, B: delta=D, psum=P1)
//   - signature and cycle count equal tests/tdf_model.py (+GOLDEN=<file>); rerun identical
//   - slow-to-rise and slow-to-fall on an adder bit of the target: activated, captured
//     value has exactly that bit wrong, signature differs
//   - TDF on the (static) weight register: never activated, never detected
//   - with no TDF the stuck-at path still works: one stuck-at is detected
// +WAVE=STR|STF : instead, one run with that adder fault, dumped to waveforms/tdf_<STR|STF>.vcd
module tb_tdf_cell #(
    parameter NUM_PATTERNS   = 64,
    parameter NUM_PHASES     = 1,
    parameter FIRST_PHASE    = 3,
    parameter SLOW_PERIOD_NS = 40,
    parameter FAST_PERIOD_NS = 10,
    parameter ADDER_FAULT_BIT = 0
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
    wire [SIG_WIDTH-1:0] psum_out, delta_out;

    pe_tdf_cell_top #(.NUM_PATTERNS(NUM_PATTERNS), .NUM_PHASES(NUM_PHASES), .FIRST_PHASE(FIRST_PHASE)) dut (
        .clk(clk), .rst_n(rst_n),
        .tdf_start(tdf_start), .tdf_busy(tdf_busy), .tdf_done(tdf_done), .tdf_pass(tdf_pass),
        .tdf_signature(tdf_signature), .tdf_golden_signature(golden), .tdf_cycle_count(tdf_cycle_count),
        .fast_clock_request(fast_clock_request),
        .psum_out(psum_out), .delta_out(delta_out),
        .fault_en(fault_en), .fault_row(fault_row), .fault_col(fault_col),
        .fault_node(fault_node), .fault_bit(fault_bit), .fault_val(fault_val)
    );

    // ---------------- clock controller model ----------------
    // After each rising edge (once the controller has updated), pick the length
    // of the interval that ends at the next rising edge.
    always begin
        clk = 1'b1;
        #1;
        if (fast_clock_request) begin #(FAST_PERIOD_NS/2 - 1); clk = 1'b0; #(FAST_PERIOD_NS/2); end
        else                    begin #(SLOW_PERIOD_NS/2 - 1); clk = 1'b0; #(SLOW_PERIOD_NS/2); end
    end

    // ---------------- monitors ----------------
    `define CTRL dut.u_tdf_controller
    integer errors = 0;
    integer interval_checks = 0, capture_checks = 0, schedule_checks = 0;
    integer activated_captures = 0, wrong_bit_captures = 0;
    realtime last_edge = 0;
    reg check_captures = 0;          // fault-free runs only
    reg check_faulty_bit = 0;        // adder-fault runs: captured value must differ in exactly that bit
    reg [3:0]  state_at_edge;
    reg [1:0]  phase_at_edge;
    reg        type_a_at_edge, excited_at_edge;
    reg [PSUM_WIDTH-1:0] want_psum, want_delta, got_psum, got_delta;

    function [PSUM_WIDTH-1:0] target_psum;
        input [1:0] phase;
        case (phase)
            2'd0: target_psum = dut.u_pe_array.g_row[0].g_col[0].u_pe.psum_reg;
            2'd1: target_psum = dut.u_pe_array.g_row[0].g_col[1].u_pe.psum_reg;
            2'd2: target_psum = dut.u_pe_array.g_row[1].g_col[0].u_pe.psum_reg;
            default: target_psum = dut.u_pe_array.g_row[1].g_col[1].u_pe.psum_reg;
        endcase
    endfunction
    function [PSUM_WIDTH-1:0] target_delta;
        input [1:0] phase;
        case (phase)
            2'd0: target_delta = dut.u_pe_array.g_row[0].g_col[0].u_pe.delta_reg;
            2'd1: target_delta = dut.u_pe_array.g_row[0].g_col[1].u_pe.delta_reg;
            2'd2: target_delta = dut.u_pe_array.g_row[1].g_col[0].u_pe.delta_reg;
            default: target_delta = dut.u_pe_array.g_row[1].g_col[1].u_pe.delta_reg;
        endcase
    endfunction

    wire any_excited = dut.u_pe_array.g_row[0].g_col[0].u_pe.tdf_excited
                     | dut.u_pe_array.g_row[0].g_col[1].u_pe.tdf_excited
                     | dut.u_pe_array.g_row[1].g_col[0].u_pe.tdf_excited
                     | dut.u_pe_array.g_row[1].g_col[1].u_pe.tdf_excited;

    always @(posedge clk) begin
        // sampled in the active region: pre-edge values
        state_at_edge   = `CTRL.state;
        phase_at_edge   = `CTRL.phase;
        type_a_at_edge  = `CTRL.is_type_a;
        excited_at_edge = (any_excited === 1'b1);

        if (tdf_busy && last_edge > 0) begin
            interval_checks = interval_checks + 1;
            if (($realtime - last_edge) != ((state_at_edge == `TDF_S_CAPTURE) ? FAST_PERIOD_NS : SLOW_PERIOD_NS)) begin
                errors = errors + 1;
                $display("FAIL: interval %0t before edge in state %0d", $realtime - last_edge, state_at_edge);
            end
            // four-phase schedule: non-target column and row carry only zeros
            schedule_checks = schedule_checks + 1;
            if (`CTRL.psum_in[(1-phase_at_edge[0])*PSUM_WIDTH +: PSUM_WIDTH] !== 0 ||
                `CTRL.delta_in[(1-phase_at_edge[0])*PSUM_WIDTH +: PSUM_WIDTH] !== 0 ||
                `CTRL.weight_in[(1-phase_at_edge[0])*8 +: 8] !== 0 ||
                `CTRL.act_in[(1-phase_at_edge[1])*8 +: 8] !== 0) begin
                errors = errors + 1;
                $display("FAIL: non-target path not zero (phase %0d state %0d)", phase_at_edge, state_at_edge);
            end
        end
        last_edge = $realtime;

        if (tdf_busy && state_at_edge == `TDF_S_CAPTURE) begin
            want_psum  = type_a_at_edge ? (`CTRL.pat_weight * `CTRL.pat_act2 + `CTRL.pat_psum2) : `CTRL.pat_psum1;
            want_delta = type_a_at_edge ? want_psum : `CTRL.pat_delta;
            if (excited_at_edge) activated_captures = activated_captures + 1;
            #1;  // after the capture edge
            got_psum  = target_psum(phase_at_edge);
            got_delta = target_delta(phase_at_edge);
            if (check_captures) begin
                capture_checks = capture_checks + 1;
                if (got_psum !== want_psum || got_delta !== want_delta) begin
                    errors = errors + 1;
                    $display("FAIL: phase %0d capture psum=%h delta=%h want %h %h", phase_at_edge, got_psum, got_delta, want_psum, want_delta);
                end
            end
            if (check_faulty_bit && excited_at_edge && type_a_at_edge) begin
                if (got_psum !== (want_psum ^ (24'd1 << ADDER_FAULT_BIT))) begin
                    errors = errors + 1;
                    $display("FAIL: activated adder fault: capture %h, want %h (bit %0d flipped)", got_psum, want_psum ^ (24'd1 << ADDER_FAULT_BIT), ADDER_FAULT_BIT);
                end else
                    wrong_bit_captures = wrong_bit_captures + 1;
            end
        end
    end

    // ---------------- runs ----------------
    integer fd, rc, golden_patterns, golden_cycles, watchdog;
    reg [8*128-1:0] golden_file;
    reg [8*8-1:0] wave_mode;
    reg [SIG_WIDTH-1:0] golden_signature, first_signature;

    task run_bist;
        begin
            @(negedge clk); tdf_start = 1;
            @(negedge clk); tdf_start = 0;
            watchdog = 0;
            while (!tdf_done && watchdog < 200000) begin @(negedge clk); watchdog = watchdog + 1; end
            if (watchdog >= 200000) begin errors = errors + 1; $display("FAIL: timeout"); end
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

    task adder_fault_run;
        input slow_to_rise;
        input [255:0] label;
        begin
            activated_captures = 0; wrong_bit_captures = 0;
            fault_en = 1; fault_row = FIRST_PHASE >> 1; fault_col = FIRST_PHASE & 1;
            fault_node = TDF_ADDER; fault_bit = ADDER_FAULT_BIT; fault_val = slow_to_rise;
            check_faulty_bit = 1;
            run_bist;
            check_faulty_bit = 0; fault_en = 0;
            $display("%0s adder bit %0d: activated at %0d captures, signature %h (%0s)", label, ADDER_FAULT_BIT,
                     activated_captures, tdf_signature, (tdf_signature !== golden_signature) ? "DETECTED" : "not detected");
            expect_true(activated_captures > 0, "adder fault activated");
            expect_true(wrong_bit_captures > 0, "activated type-A capture has exactly the faulty bit wrong");
            expect_true(tdf_signature !== golden_signature && !tdf_pass, "adder fault detected via MISR");
        end
    endtask

    initial begin
`ifndef TDF_INJECT
        $display("FAIL: tb_tdf_cell needs +define+TDF_INJECT");
        $finish;
`endif
        if (!$value$plusargs("GOLDEN=%s", golden_file)) begin $display("FAIL: needs +GOLDEN=<file>"); $finish; end
        fd = $fopen(golden_file, "r");
        if (fd == 0) begin $display("FAIL: cannot open %0s", golden_file); $finish; end
        rc = $fscanf(fd, "%h %d %d\n", golden_signature, golden_patterns, golden_cycles);
        $fclose(fd);
        golden = golden_signature;

        repeat (3) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);

        if ($value$plusargs("WAVE=%s", wave_mode)) begin
            $dumpfile(wave_mode == "STR" ? "waveforms/tdf_STR.vcd" : "waveforms/tdf_STF.vcd");
            $dumpvars(0, tb_tdf_cell.clk, tb_tdf_cell.fast_clock_request, tb_tdf_cell.dut.u_tdf_controller.state,
                      tb_tdf_cell.dut.u_tdf_controller.is_type_a, tb_tdf_cell.dut.u_tdf_controller.signature);
            $dumpvars(1, tb_tdf_cell.dut.u_pe_array.g_row[1].g_col[1].u_pe);
            $dumpvars(1, tb_tdf_cell.dut.u_pe_array.g_row[1].g_col[1].u_pe.u_tdf_adder);
            adder_fault_run(wave_mode == "STR", wave_mode == "STR" ? "WAVE slow-to-rise" : "WAVE slow-to-fall");
            $dumpflush;
            if (errors == 0) $display("PASS: tb_tdf_cell waveform run");
            else             $display("FAIL: tb_tdf_cell waveform run errors=%0d", errors);
            $finish;
        end

        // 1. fault-free
        check_captures = 1;
        run_bist;
        check_captures = 0;
        $display("fault-free: signature=%h golden=%h cycles=%0d (model %0d) captures checked=%0d intervals=%0d",
                 tdf_signature, golden_signature, tdf_cycle_count, golden_cycles, capture_checks, interval_checks);
        expect_true(tdf_pass === 1'b1,                     "fault-free pass");
        expect_true(tdf_signature === golden_signature,    "signature equals model");
        expect_true(tdf_cycle_count == golden_cycles,      "cycle count equals model");
        expect_true(capture_checks == NUM_PATTERNS * NUM_PHASES, "every capture checked");
        first_signature = tdf_signature;

        // 2. reproducible
        run_bist;
        expect_true(tdf_pass === 1'b1 && tdf_signature === first_signature, "rerun identical");

        // 3. positive controls: slow-to-rise / slow-to-fall on a target adder bit
        adder_fault_run(1'b1, "slow-to-rise");
        adder_fault_run(1'b0, "slow-to-fall");

        // 4. negative control: weight register is static (not in the at-speed domain)
        activated_captures = 0;
        fault_en = 1; fault_row = FIRST_PHASE >> 1; fault_col = FIRST_PHASE & 1;
        fault_node = TDF_WEIGHT; fault_bit = 0; fault_val = 1;
        run_bist;
        fault_en = 0;
        expect_true(activated_captures == 0 && tdf_pass === 1'b1, "weight TDF neither activated nor detected");

        // 5. stuck-at injection still works in this build
        fault_en = 1; fault_node = `FAULT_NODE_ADDER; fault_bit = 3; fault_val = 1;
        run_bist;
        fault_en = 0;
        expect_true(tdf_pass === 1'b0, "stuck-at fault detected");

        // 6. fault-free again
        run_bist;
        expect_true(tdf_pass === 1'b1 && tdf_signature === first_signature, "pass after faults removed");

        if (errors == 0) $display("PASS: tb_tdf_cell phases=%0d first=%0d patterns=%0d fast=%0dns slow=%0dns",
                                  NUM_PHASES, FIRST_PHASE, NUM_PATTERNS, FAST_PERIOD_NS, SLOW_PERIOD_NS);
        else             $display("FAIL: tb_tdf_cell errors=%0d", errors);
        $finish;
    end
endmodule
