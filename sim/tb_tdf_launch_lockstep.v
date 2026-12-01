`timescale 1ns/1ps
// Lockstep equivalence of tdf_array_controller with REGISTER_OUTPUTS = 1 against the
// combinational baseline (REGISTER_OUTPUTS = 0). Both run from the same clock and start.
// Every array-facing output of the registered controller must equal the baseline's
// output one cycle earlier, on every cycle of two back-to-back runs: bus values, enables,
// busy, done, fast_clock_request, array_state, and the MISR signature (fed array outputs
// that are themselves delayed one cycle for the registered controller). Both runs must
// end with the same cycle_count.
module tb_tdf_launch_lockstep #(
    parameter ROWS           = 4,
    parameter COLS           = 4,
    parameter NUM_PATTERNS   = 64,
    parameter NUM_PHASES     = 4,
    parameter FIRST_PHASE    = 0,
    parameter LOW_POWER_MASK = 1,
    parameter OBSERVE_LAST_ROW = 1
);
    localparam WEIGHT_WIDTH = 8, ACT_WIDTH = 8, PSUM_WIDTH = 24, SIG_WIDTH = 2*PSUM_WIDTH;

    reg clk = 0, rst_n = 0, start = 0;
    always #5 clk = ~clk;

    // pseudo-random array response; the registered controller sees it one cycle later
    reg [63:0] noise = 64'h1234_5678_9abc_def1, noise_delayed = 0;
    always @(posedge clk) begin
        noise         <= {noise[62:0], noise[63] ^ noise[62] ^ noise[60] ^ noise[59]};
        noise_delayed <= noise;
    end
    reg [COLS*PSUM_WIDTH-1:0] psum_out_now, delta_out_now, psum_out_late, delta_out_late;
    integer lane;
    always @(*) begin
        for (lane = 0; lane < COLS; lane = lane + 1) begin
            psum_out_now [lane*PSUM_WIDTH +: PSUM_WIDTH] = noise[(lane*7) % 40 +: PSUM_WIDTH];
            delta_out_now[lane*PSUM_WIDTH +: PSUM_WIDTH] = noise[(lane*5 + 3) % 40 +: PSUM_WIDTH];
            psum_out_late [lane*PSUM_WIDTH +: PSUM_WIDTH] = noise_delayed[(lane*7) % 40 +: PSUM_WIDTH];
            delta_out_late[lane*PSUM_WIDTH +: PSUM_WIDTH] = noise_delayed[(lane*5 + 3) % 40 +: PSUM_WIDTH];
        end
    end

    wire busy0, done0, pass0, fast0, wt_en0, main_en0, psum_en0;
    wire busy1, done1, pass1, fast1, wt_en1, main_en1, psum_en1;
    wire [SIG_WIDTH-1:0] sig0, sig1;
    wire [31:0] cycles0, cycles1;
    wire [COLS*WEIGHT_WIDTH-1:0] weight_in0, weight_in1;
    wire [ROWS*ACT_WIDTH-1:0]    act_in0, act_in1;
    wire [COLS*PSUM_WIDTH-1:0]   psum_in0, delta_in0, psum_in1, delta_in1;

    tdf_array_controller #(.ROWS(ROWS), .COLS(COLS), .NUM_PATTERNS(NUM_PATTERNS), .NUM_PHASES(NUM_PHASES),
                           .FIRST_PHASE(FIRST_PHASE), .LOW_POWER_MASK(LOW_POWER_MASK), .REGISTER_OUTPUTS(0), .OBSERVE_LAST_ROW(OBSERVE_LAST_ROW)) dut0 (
        .clk(clk), .rst_n(rst_n), .start(start), .busy(busy0), .done(done0), .pass(pass0),
        .signature(sig0), .golden_signature({SIG_WIDTH{1'b0}}), .cycle_count(cycles0), .fast_clock_request(fast0),
        .wt_en(wt_en0), .main_en(main_en0), .psum_en(psum_en0),
        .weight_in(weight_in0), .act_in(act_in0), .psum_in(psum_in0), .delta_in(delta_in0),
        .psum_out(psum_out_now), .delta_out(delta_out_now));
    tdf_array_controller #(.ROWS(ROWS), .COLS(COLS), .NUM_PATTERNS(NUM_PATTERNS), .NUM_PHASES(NUM_PHASES),
                           .FIRST_PHASE(FIRST_PHASE), .LOW_POWER_MASK(LOW_POWER_MASK), .REGISTER_OUTPUTS(1), .OBSERVE_LAST_ROW(OBSERVE_LAST_ROW)) dut1 (
        .clk(clk), .rst_n(rst_n), .start(start), .busy(busy1), .done(done1), .pass(pass1),
        .signature(sig1), .golden_signature({SIG_WIDTH{1'b0}}), .cycle_count(cycles1), .fast_clock_request(fast1),
        .wt_en(wt_en1), .main_en(main_en1), .psum_en(psum_en1),
        .weight_in(weight_in1), .act_in(act_in1), .psum_in(psum_in1), .delta_in(delta_in1),
        .psum_out(psum_out_late), .delta_out(delta_out_late));

    reg [COLS*PSUM_WIDTH-1:0]   previous_psum_in, previous_delta_in;
    reg [COLS*WEIGHT_WIDTH-1:0] previous_weight_in;
    reg [ROWS*ACT_WIDTH-1:0]    previous_act_in;
    reg [SIG_WIDTH-1:0]         previous_sig;
    reg [3:0]                   previous_state;
    reg [6:0]                   previous_flags;   // wt_en main_en psum_en busy done fast (+ spare)
    wire [6:0] flags0 = {1'b0, wt_en0, main_en0, psum_en0, busy0, done0, fast0};
    wire [6:0] flags1 = {1'b0, wt_en1, main_en1, psum_en1, busy1, done1, fast1};
    integer errors = 0, compared = 0, fast_intervals = 0, runs_done = 0;

    task report_mismatch;
        input [8*12-1:0] field;
        begin
            errors = errors + 1;
            if (errors < 6) $display("FAIL: cycle %0d field %0s: registered differs from baseline one cycle earlier", compared, field);
        end
    endtask

    always @(negedge clk) begin
        if (rst_n) begin
            compared = compared + 1;
            if (psum_in1   !== previous_psum_in)   report_mismatch("psum_in");
            if (delta_in1  !== previous_delta_in)  report_mismatch("delta_in");
            if (weight_in1 !== previous_weight_in) report_mismatch("weight_in");
            if (act_in1    !== previous_act_in)    report_mismatch("act_in");
            if (flags1     !== previous_flags)     report_mismatch("flags");
            if (sig1       !== previous_sig)       report_mismatch("signature");
            if (dut1.array_state !== previous_state) report_mismatch("array_state");
            if (fast1) fast_intervals = fast_intervals + 1;
        end
        previous_psum_in = psum_in0; previous_delta_in = delta_in0; previous_weight_in = weight_in0;
        previous_act_in = act_in0; previous_flags = flags0; previous_sig = sig0; previous_state = dut0.array_state;
    end

    task run_once;
        integer watchdog;
        begin
            @(negedge clk); start = 1;
            @(negedge clk); start = 0;
            repeat (3) @(negedge clk);   // registered busy/done lag the start by one cycle
            watchdog = 0;
            while (!done1 && watchdog < 4000000) begin @(negedge clk); watchdog = watchdog + 1; end
            if (!done1) begin errors = errors + 1; $display("FAIL: registered controller never finished"); end
            if (cycles1 !== cycles0) begin
                errors = errors + 1; $display("FAIL: cycle_count %0d (registered) vs %0d (baseline)", cycles1, cycles0);
            end
            if (sig1 !== sig0) begin errors = errors + 1; $display("FAIL: final signature %h vs %h", sig1, sig0); end
            runs_done = runs_done + 1;
            repeat (3) @(negedge clk);
        end
    endtask

    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);
        run_once;
        run_once;
        if (compared == 0 || fast_intervals != 2 * NUM_PHASES * NUM_PATTERNS) begin
            errors = errors + 1;
            $display("FAIL: %0d fast requests, expected %0d", fast_intervals, 2 * NUM_PHASES * NUM_PATTERNS);
        end
        if (errors == 0)
            $display("PASS: tb_tdf_launch_lockstep %0dx%0d phases=%0d patterns=%0d mask=%0d observe=%0d (%0d cycles compared, 2 runs, %0d fast requests)",
                     ROWS, COLS, NUM_PHASES, NUM_PATTERNS, LOW_POWER_MASK, OBSERVE_LAST_ROW, compared, fast_intervals);
        else
            $display("FAIL: tb_tdf_launch_lockstep errors=%0d", errors);
        $finish;
    end
endmodule
