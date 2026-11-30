`timescale 1ns/1ps
// LFSR vs the Python pattern list (+PATTERNS=<file>), and MISR properties:
// linearity, and detection of every single-bit error injected at a random time.
module tb_lfsr_misr;
    localparam MISR_WIDTH = 48;
    localparam TRIALS = 2000, SEQ_LEN = 40;

    reg clk = 0;
    always #5 clk = ~clk;
    integer errors = 0;

    // ---------------- LFSR ----------------
    reg load_seed = 0, step = 0;
    wire [63:0] lfsr_state, lfsr_next;
    lfsr_pattern_gen u_lfsr (.clk(clk), .load_seed(load_seed), .step(step), .state(lfsr_state), .next_state(lfsr_next));

    // ---------------- MISR ----------------
    reg clear = 0, sample_en = 0;
    reg [MISR_WIDTH-1:0] data_in = 0;
    wire [MISR_WIDTH-1:0] signature;
    misr u_misr (.clk(clk), .clear(clear), .sample_en(sample_en), .data_in(data_in), .signature(signature));

    reg [MISR_WIDTH-1:0] stream_a [0:SEQ_LEN-1];
    reg [MISR_WIDTH-1:0] stream_b [0:SEQ_LEN-1];
    reg [MISR_WIDTH-1:0] sig_a, sig_b, sig_xor;
    integer k, pat_count, trial, err_pos, err_bit, fd, rc;
    reg [255:0] pattern_file;
    reg [7:0]  exp_a, exp_w;
    reg [23:0] exp_p;

    task run_stream;           // returns final signature in signature_result
        input integer which;   // 0: a, 1: b, 2: a^b, 3: a with injected error
        output [MISR_WIDTH-1:0] signature_result;
        integer i;
        begin
            @(negedge clk); clear = 1; @(negedge clk); clear = 0; sample_en = 1;
            for (i = 0; i < SEQ_LEN; i = i + 1) begin
                case (which)
                    0: data_in = stream_a[i];
                    1: data_in = stream_b[i];
                    2: data_in = stream_a[i] ^ stream_b[i];
                    default: data_in = stream_a[i] ^ ((i == err_pos) ? (48'd1 << err_bit) : 48'd0);
                endcase
                @(negedge clk);
            end
            sample_en = 0;
            @(negedge clk);
            signature_result = signature;
        end
    endtask

    initial begin
        // ---- LFSR against the Python model ----
        if (!$value$plusargs("PATTERNS=%s", pattern_file)) begin
            $display("FAIL: tb_lfsr_misr needs +PATTERNS=<file>");
            $finish;
        end
        fd = $fopen(pattern_file, "r");
        if (fd == 0) begin $display("FAIL: cannot open pattern file"); $finish; end
        @(negedge clk); load_seed = 1; @(negedge clk); load_seed = 0;
        k = 0;
        while (!$feof(fd)) begin
            rc = $fscanf(fd, "%h %h %h\n", exp_a, exp_w, exp_p);
            if (rc == 3) begin
                if (lfsr_next[7:0] !== exp_a || lfsr_next[15:8] !== exp_w || lfsr_next[39:16] !== exp_p) begin
                    errors = errors + 1;
                    $display("FAIL: LFSR pattern %0d got %h %h %h want %h %h %h", k,
                             lfsr_next[7:0], lfsr_next[15:8], lfsr_next[39:16], exp_a, exp_w, exp_p);
                end
                step = 1; @(negedge clk); step = 0;
                k = k + 1;
            end
        end
        $fclose(fd);
        pat_count = k;
        if (k == 0) begin errors = errors + 1; $display("FAIL: no patterns read"); end

        // ---- MISR properties ----
        for (trial = 0; trial < TRIALS; trial = trial + 1) begin
            for (k = 0; k < SEQ_LEN; k = k + 1) begin
                stream_a[k] = {$random, $random};
                stream_b[k] = {$random, $random};
            end
            err_pos = $random & 32'h7fff_ffff; err_pos = err_pos % SEQ_LEN;
            err_bit = $random & 32'h7fff_ffff; err_bit = err_bit % MISR_WIDTH;
            run_stream(0, sig_a);
            run_stream(1, sig_b);
            run_stream(2, sig_xor);
            if ((sig_a ^ sig_b) !== sig_xor) begin
                errors = errors + 1; $display("FAIL: MISR not linear (trial %0d)", trial);
            end
            run_stream(3, sig_b);
            if (sig_b === sig_a) begin
                errors = errors + 1; $display("FAIL: single-bit error aliased (trial %0d pos %0d bit %0d)", trial, err_pos, err_bit);
            end
        end

        if (errors == 0) $display("PASS: tb_lfsr_misr (%0d patterns, %0d MISR trials)", pat_count, TRIALS);
        else             $display("FAIL: tb_lfsr_misr errors=%0d", errors);
        $finish;
    end
endmodule
