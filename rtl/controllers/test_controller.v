`include "bist_defs.vh"
// Functional-path BIST controller (Robust test architecture + LFSR/MISR).
//
// Each pattern is one LFSR word split into {psum P, weight W, activation A}.
// The same value is shifted into every PE, so the fault-free response is
// identical for all PEs and the shift-out is compacted into one MISR.
//
//  MAC-path pattern (psum == delta, comparator selects the MAC):
//    ZERO_W1  shift 0 into weights (so the MAC passes psum through unchanged)
//    SHIFT_PD shift A (rows), P into psum and delta (columns)
//    LOAD_W   shift W into weights (only the weight clock runs)
//    CAPTURE  one functional clock: psum = delta = W*A + P
//    ZERO_W2  shift 0 into weights again (only the weight clock runs)
//    SHIFT_OUT shift the captured psum/delta out of the bottom row into the MISR
//
//  Bypass-path pattern (psum != delta, comparator selects the bypass mux):
//    ZERO_W1  shift 0 into weights
//    SHIFT_PD shift P into psum and delta
//    SHIFT_D  gate psum_clk off; shift D into delta only (D = P ^ one-hot bit,
//             or ~P for the last pattern). The bypass mux moves D down the column.
//    CAPTURE  one delta-only clock
//    SHIFT_OUT shift delta (and the held psum) out into the MISR
//
// The one-hot D patterns toggle every comparator XOR in isolation (PSUM_WIDTH
// of them), plus one all-bits-different pattern.
//
// Control outputs are Moore outputs of `state`: values present before a clock
// edge are what the array samples on that edge.
module test_controller #(
    parameter ROWS              = 4,
    parameter COLS              = 4,
    parameter WEIGHT_WIDTH      = 8,
    parameter ACT_WIDTH         = 8,
    parameter PSUM_WIDTH        = 24,
    parameter NUM_MAC_PATTERNS  = 16,
    parameter COLUMN_ROTATE_STEP = 11,
    parameter ALLOW_WIDE_COLS   = 0     // 1: skip the COLS <= 24 fold check (measured to miss faults at 48 columns)
)(
    input clk,
    input rst_n,
    input start,

    output reg busy,
    output reg done,
    output     pass,
    output [2*PSUM_WIDTH-1:0] signature,
    input  [2*PSUM_WIDTH-1:0] golden_signature,
    output reg [31:0]         cycle_count,

    // Array control and stimulus
    output wt_en,
    output main_en,
    output psum_en,
    output [COLS*WEIGHT_WIDTH-1:0] weight_in,
    output [ROWS*ACT_WIDTH-1:0]    act_in,
    output [COLS*PSUM_WIDTH-1:0]   psum_in,
    output [COLS*PSUM_WIDTH-1:0]   delta_in,

    // Array response
    input  [COLS*PSUM_WIDTH-1:0]   psum_out,
    input  [COLS*PSUM_WIDTH-1:0]   delta_out
);
    localparam TOTAL_PATTERNS = NUM_MAC_PATTERNS + PSUM_WIDTH + 1;
    localparam MISR_WIDTH     = 2 * PSUM_WIDTH;
    localparam SHIFT_LEN_MAX  = (ROWS > COLS) ? ROWS : COLS;

    // ---------------- parameter check ----------------
    // An illegal configuration instantiates a module that does not exist, so elaboration stops
    // before time 0 and the error message names the failed check.
    // Columns whose fold rotations are equal modulo PSUM_WIDTH let identical errors cancel in the MISR.
    // A stuck-at on a first-column activation register corrupts every column to its right with the same
    // error: measured, 16 such faults escape at 48 columns (docs/TDF_REPORT.md, section 8).
    function fold_rotations_distinct;
        input integer num_cols;
        integer first_col, second_col;
        begin
            fold_rotations_distinct = (num_cols <= PSUM_WIDTH);
            for (first_col = 0; first_col < num_cols && fold_rotations_distinct; first_col = first_col + 1)
                for (second_col = first_col + 1; second_col < num_cols; second_col = second_col + 1)
                    if ((first_col * COLUMN_ROTATE_STEP) % PSUM_WIDTH == (second_col * COLUMN_ROTATE_STEP) % PSUM_WIDTH)
                        fold_rotations_distinct = 0;
        end
    endfunction

    generate
        if (ALLOW_WIDE_COLS != 0 && ALLOW_WIDE_COLS != 1)
                                                  bist_config_error_allow_wide_cols_must_be_0_or_1 u_check_wide();
        if (!ALLOW_WIDE_COLS && !fold_rotations_distinct(COLS))
                                                  bist_config_error_cols_too_many_for_misr_fold_rotation u_check_fold();
    endgenerate

    reg [3:0]  state;
    reg [15:0] cycle_in_state;
    reg [15:0] pattern_index;

    reg                    is_mac_pattern;
    reg [ACT_WIDTH-1:0]    pat_act;
    reg [WEIGHT_WIDTH-1:0] pat_weight;
    reg [PSUM_WIDTH-1:0]   pat_psum;
    reg [PSUM_WIDTH-1:0]   pat_delta;

    // synthesis translate_off
    initial begin
        state = `BIST_S_IDLE; cycle_in_state = 0; pattern_index = 0; busy = 0; done = 0;
        is_mac_pattern = 0; pat_act = 0; pat_weight = 0; pat_psum = 0; pat_delta = 0; cycle_count = 0;
    end
    // synthesis translate_on

    wire in_idle_or_done = (state == `BIST_S_IDLE) || (state == `BIST_S_DONE);
    wire start_now       = start && in_idle_or_done;

    // ---------------- pattern source ----------------
    wire [63:0] lfsr_state, lfsr_next;
    lfsr_pattern_gen u_lfsr (
        .clk(clk), .load_seed(start_now), .step(state == `BIST_S_LOAD_PAT),
        .state(lfsr_state), .next_state(lfsr_next)
    );

    wire [15:0] bypass_bit = pattern_index - NUM_MAC_PATTERNS;
    wire [PSUM_WIDTH-1:0] next_psum = lfsr_next[ACT_WIDTH+WEIGHT_WIDTH +: PSUM_WIDTH];

    // ---------------- state timing ----------------
    reg [15:0] state_len;
    always @(*) begin
        case (state)
            `BIST_S_ZERO_W1:   state_len = ROWS;
            `BIST_S_SHIFT_PD:  state_len = is_mac_pattern ? SHIFT_LEN_MAX : ROWS;
            `BIST_S_SHIFT_D:   state_len = ROWS;
            `BIST_S_LOAD_W:    state_len = ROWS;
            `BIST_S_CAPTURE:   state_len = 1;
            `BIST_S_ZERO_W2:   state_len = ROWS;
            `BIST_S_SHIFT_OUT: state_len = ROWS;
            default:           state_len = 1;
        endcase
    end
    wire state_last = (cycle_in_state == state_len - 1);

    always @(posedge clk) begin
        if (!rst_n) begin
            state <= `BIST_S_IDLE;
            cycle_in_state <= 0;
            pattern_index  <= 0;
            busy <= 1'b0;
            done <= 1'b0;
        end else if (start_now) begin
            state <= `BIST_S_LOAD_PAT;
            cycle_in_state <= 0;
            pattern_index  <= 0;
            busy <= 1'b1;
            done <= 1'b0;
        end else begin
            case (state)
                `BIST_S_LOAD_PAT: begin
                    is_mac_pattern <= (pattern_index < NUM_MAC_PATTERNS);
                    pat_act        <= lfsr_next[ACT_WIDTH-1:0];
                    pat_weight     <= lfsr_next[ACT_WIDTH +: WEIGHT_WIDTH];
                    pat_psum       <= next_psum;
                    pat_delta      <= (pattern_index < NUM_MAC_PATTERNS) ? next_psum
                                    : (bypass_bit < PSUM_WIDTH) ? (next_psum ^ ({{(PSUM_WIDTH-1){1'b0}}, 1'b1} << bypass_bit))
                                    : ~next_psum;
                    state <= `BIST_S_ZERO_W1;
                    cycle_in_state <= 0;
                end
                `BIST_S_ZERO_W1, `BIST_S_SHIFT_PD, `BIST_S_SHIFT_D, `BIST_S_LOAD_W,
                `BIST_S_CAPTURE, `BIST_S_ZERO_W2, `BIST_S_SHIFT_OUT: begin
                    if (state_last) begin
                        cycle_in_state <= 0;
                        case (state)
                            `BIST_S_ZERO_W1:  state <= `BIST_S_SHIFT_PD;
                            `BIST_S_SHIFT_PD: state <= is_mac_pattern ? `BIST_S_LOAD_W : `BIST_S_SHIFT_D;
                            `BIST_S_SHIFT_D:  state <= `BIST_S_CAPTURE;
                            `BIST_S_LOAD_W:   state <= `BIST_S_CAPTURE;
                            `BIST_S_CAPTURE:  state <= is_mac_pattern ? `BIST_S_ZERO_W2 : `BIST_S_SHIFT_OUT;
                            `BIST_S_ZERO_W2:  state <= `BIST_S_SHIFT_OUT;
                            default: begin
                                pattern_index <= pattern_index + 1'b1;
                                if (pattern_index == TOTAL_PATTERNS - 1) begin
                                    state <= `BIST_S_DONE;
                                    busy  <= 1'b0;
                                    done  <= 1'b1;
                                end else begin
                                    state <= `BIST_S_LOAD_PAT;
                                end
                            end
                        endcase
                    end else begin
                        cycle_in_state <= cycle_in_state + 1'b1;
                    end
                end
                default: ;
            endcase
        end
    end

    always @(posedge clk) begin
        if (start_now)  cycle_count <= 0;
        else if (busy)  cycle_count <= cycle_count + 1'b1;
    end

    // ---------------- array control / stimulus (Moore) ----------------
    wire s_zero_w = (state == `BIST_S_ZERO_W1) || (state == `BIST_S_ZERO_W2);
    wire s_load_w = (state == `BIST_S_LOAD_W);
    wire s_shift_pd = (state == `BIST_S_SHIFT_PD);
    wire s_shift_d  = (state == `BIST_S_SHIFT_D);
    wire s_capture  = (state == `BIST_S_CAPTURE);
    wire s_out      = (state == `BIST_S_SHIFT_OUT);

    assign wt_en   = s_zero_w | s_load_w;
    assign main_en = s_shift_pd | s_shift_d | s_capture | s_out;
    // psum_clk runs for every main-clock state except the delta-only ones of a bypass pattern.
    assign psum_en = is_mac_pattern | s_shift_pd;

    wire [WEIGHT_WIDTH-1:0] weight_value = s_load_w ? pat_weight : {WEIGHT_WIDTH{1'b0}};
    wire [ACT_WIDTH-1:0]    act_value    = is_mac_pattern ? pat_act : {ACT_WIDTH{1'b0}};
    // delta top input differs from psum only where a bypass pattern needs it
    wire delta_differs = !is_mac_pattern && (s_shift_d || s_capture || s_out);

    assign weight_in = {COLS{weight_value}};
    assign act_in    = {ROWS{act_value}};
    assign psum_in   = {COLS{pat_psum}};
    assign delta_in  = {COLS{delta_differs ? pat_delta : pat_psum}};

    // ---------------- response compaction ----------------
    // Each column contributes {psum, delta}; columns are rotated by a different
    // amount before XOR-folding so identical columns do not cancel.
    reg [MISR_WIDTH-1:0] fold;
    reg [MISR_WIDTH-1:0] column_word;
    reg [2*MISR_WIDTH-1:0] doubled;
    integer col;
    always @(*) begin
        fold = {MISR_WIDTH{1'b0}};
        for (col = 0; col < COLS; col = col + 1) begin
            column_word = {psum_out[col*PSUM_WIDTH +: PSUM_WIDTH], delta_out[col*PSUM_WIDTH +: PSUM_WIDTH]};
            doubled     = {column_word, column_word} << ((col * COLUMN_ROTATE_STEP) % MISR_WIDTH);
            fold        = fold ^ doubled[2*MISR_WIDTH-1:MISR_WIDTH];
        end
    end

    misr #(.MISR_WIDTH(MISR_WIDTH)) u_misr (
        .clk(clk), .clear(start_now), .sample_en(s_out), .data_in(fold), .signature(signature)
    );

    assign pass = done && (signature == golden_signature);
endmodule
