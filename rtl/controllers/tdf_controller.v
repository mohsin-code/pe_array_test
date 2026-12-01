`include "bist_defs.vh"
// Transition-delay (launch/capture) BIST controller for one 2x2 PE group,
// after the Robust test architecture (Lee et al., TCAD 2025, Figs. 9-14).
//
// One target PE per phase: phase p targets (row p[1], col p[0]); its upper PE
// (or the controller, for row 0) launches psum/delta, its left PE (or the
// controller, for col 0) launches the activation. Non-target columns and rows
// get zeros (four-phase low-switching schedule). NUM_PHASES = 1 tests only
// FIRST_PHASE; NUM_PHASES = 4 rotates the target over the group.
//
// Two LFSR words per pattern give A1, A2, W, P1, P2 and X; D = P1 ^ (X | 1) != P1.
// Patterns alternate between the two comparator transitions:
//   type A (even): upstream psum != delta before launch, == after
//                  (bypass -> MAC). psum and delta both clocked at launch/capture.
//                  Expected capture: T.psum = T.delta = W*A2 + P2.
//   type B (odd) : upstream psum == delta before launch, != after
//                  (MAC -> bypass). psum clock held at launch/capture.
//                  Expected capture: T.delta = D, T.psum = P1 (held).
//
// Sequence per pattern (slow clock unless noted):
//   LOAD_A, LOAD_B  two LFSR words
//   ZERO_W          all weights 0
//   SHIFT_PD        psum = delta = P1 down the target column
//   SHIFT_D         psum clock held; type A sets the upstream delta to D;
//                   activations A1 (target) / A2 (left neighbour) along the target row
//   LOAD_W          target weight = W, upper weight = 0 (weight clock only)
//   LAUNCH          launch edge: upstream registers / controller outputs switch to V2
//   CAPTURE         capture edge, one FAST period after launch (fast_clock_request)
//   SHIFT_OUT       captured data shifted out of the bottom row into the MISR
//
// fast_clock_request is high during CAPTURE: the interval that ends with the
// capture edge must be at-speed. An on-chip clock controller (modelled in the
// testbench) supplies that one fast period; every other interval is slow.
module tdf_controller #(
    parameter WEIGHT_WIDTH       = 8,
    parameter ACT_WIDTH          = 8,
    parameter PSUM_WIDTH         = 24,
    parameter NUM_PATTERNS       = 64,
    parameter NUM_PHASES         = 1,
    parameter FIRST_PHASE        = 3,
    parameter COLUMN_ROTATE_STEP = 11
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
    output                    fast_clock_request,

    output wt_en,
    output main_en,
    output psum_en,
    output [2*WEIGHT_WIDTH-1:0] weight_in,
    output [2*ACT_WIDTH-1:0]    act_in,
    output [2*PSUM_WIDTH-1:0]   psum_in,
    output [2*PSUM_WIDTH-1:0]   delta_in,

    input  [2*PSUM_WIDTH-1:0]   psum_out,
    input  [2*PSUM_WIDTH-1:0]   delta_out
);
    localparam ROWS = 2, COLS = 2;
    localparam MISR_WIDTH = 2 * PSUM_WIDTH;

    // ---------------- parameter checks ----------------
    // An illegal configuration instantiates a module that does not exist, so
    // elaboration stops before time 0 and the error message names the failed check.
    generate
        if (NUM_PATTERNS < 2 || NUM_PATTERNS > 65536)
                                                  tdf_config_error_num_patterns_must_be_2_to_65536 u_check_patterns();
        if (NUM_PHASES < 1 || NUM_PHASES > 4)     tdf_config_error_num_phases_must_be_1_to_4 u_check_num_phases();
        if (FIRST_PHASE < 0 || FIRST_PHASE > 3)   tdf_config_error_first_phase_must_be_0_to_3 u_check_first_phase();
        if (FIRST_PHASE + NUM_PHASES > 4)         tdf_config_error_first_phase_plus_num_phases_exceeds_4 u_check_phase_range();
        if (MISR_WIDTH != 48)                     tdf_config_error_misr_width_must_be_48_psum_width_24 u_check_misr();
        if (2*ACT_WIDTH + WEIGHT_WIDTH + PSUM_WIDTH > 64)
                                                  tdf_config_error_pattern_fields_exceed_64_bit_lfsr_word u_check_lfsr();
    endgenerate

    reg [3:0]  state;
    reg [15:0] cycle_in_state;
    reg [15:0] pattern_index;
    reg [1:0]  phase;

    reg [ACT_WIDTH-1:0]    pat_act1, pat_act2;
    reg [WEIGHT_WIDTH-1:0] pat_weight;
    reg [PSUM_WIDTH-1:0]   pat_psum1, pat_psum2, pat_mask;

    // synthesis translate_off
    initial begin
        state = `TDF_S_IDLE; cycle_in_state = 0; pattern_index = 0; phase = 0;
        busy = 0; done = 0; cycle_count = 0;
        pat_act1 = 0; pat_act2 = 0; pat_weight = 0; pat_psum1 = 0; pat_psum2 = 0; pat_mask = 0;
    end
    // synthesis translate_on

    wire start_now = start && (state == `TDF_S_IDLE || state == `TDF_S_DONE);

    wire [63:0] lfsr_state, lfsr_next;
    lfsr_pattern_gen u_lfsr (
        .clk(clk), .load_seed(start_now),
        .step(state == `TDF_S_LOAD_A || state == `TDF_S_LOAD_B),
        .state(lfsr_state), .next_state(lfsr_next)
    );

    wire is_type_a  = !pattern_index[0];
    wire target_row = phase[1];
    wire target_col = phase[0];
    wire [PSUM_WIDTH-1:0] pat_delta = pat_psum1 ^ (pat_mask | {{(PSUM_WIDTH-1){1'b0}}, 1'b1});

    // Upstream psum/delta before (V1) and after (V2) the launch edge
    wire [PSUM_WIDTH-1:0] v1_psum  = pat_psum1;
    wire [PSUM_WIDTH-1:0] v1_delta = is_type_a ? pat_delta : pat_psum1;
    wire [PSUM_WIDTH-1:0] v2_psum  = is_type_a ? pat_psum2 : pat_psum1;
    wire [PSUM_WIDTH-1:0] v2_delta = is_type_a ? pat_psum2 : pat_delta;

    // ---------------- state timing ----------------
    reg [15:0] state_len;
    always @(*) begin
        case (state)
            `TDF_S_ZERO_W, `TDF_S_SHIFT_PD, `TDF_S_LOAD_W, `TDF_S_SHIFT_OUT: state_len = ROWS;
            `TDF_S_SHIFT_D: state_len = COLS;
            default:        state_len = 1;
        endcase
    end
    wire state_last = (cycle_in_state == state_len - 1);
    wire last_pattern_of_phase = (pattern_index == NUM_PATTERNS - 1);
    wire last_phase = (phase == FIRST_PHASE + NUM_PHASES - 1);

    always @(posedge clk) begin
        if (!rst_n) begin
            state <= `TDF_S_IDLE;
            busy  <= 1'b0;
            done  <= 1'b0;
        end else if (start_now) begin
            state <= `TDF_S_LOAD_A;
            cycle_in_state <= 0;
            pattern_index  <= 0;
            phase <= FIRST_PHASE;
            busy  <= 1'b1;
            done  <= 1'b0;
        end else if (busy) begin
            if (!state_last) begin
                cycle_in_state <= cycle_in_state + 1'b1;
            end else begin
                cycle_in_state <= 0;
                case (state)
                    `TDF_S_LOAD_A: begin
                        pat_act1   <= lfsr_next[ACT_WIDTH-1:0];
                        pat_act2   <= lfsr_next[ACT_WIDTH +: ACT_WIDTH];
                        pat_weight <= lfsr_next[2*ACT_WIDTH +: WEIGHT_WIDTH];
                        pat_psum1  <= lfsr_next[2*ACT_WIDTH+WEIGHT_WIDTH +: PSUM_WIDTH];
                        state <= `TDF_S_LOAD_B;
                    end
                    `TDF_S_LOAD_B: begin
                        pat_mask  <= lfsr_next[PSUM_WIDTH-1:0];
                        pat_psum2 <= lfsr_next[PSUM_WIDTH +: PSUM_WIDTH];
                        state <= `TDF_S_ZERO_W;
                    end
                    `TDF_S_ZERO_W:   state <= `TDF_S_SHIFT_PD;
                    `TDF_S_SHIFT_PD: state <= `TDF_S_SHIFT_D;
                    `TDF_S_SHIFT_D:  state <= `TDF_S_LOAD_W;
                    `TDF_S_LOAD_W:   state <= `TDF_S_LAUNCH;
                    `TDF_S_LAUNCH:   state <= `TDF_S_CAPTURE;
                    `TDF_S_CAPTURE:  state <= `TDF_S_SHIFT_OUT;
                    `TDF_S_SHIFT_OUT: begin
                        if (!last_pattern_of_phase) begin
                            pattern_index <= pattern_index + 1'b1;
                            state <= `TDF_S_LOAD_A;
                        end else if (!last_phase) begin
                            pattern_index <= 0;
                            phase <= phase + 1'b1;
                            state <= `TDF_S_LOAD_A;
                        end else begin
                            state <= `TDF_S_DONE;
                            busy  <= 1'b0;
                            done  <= 1'b1;
                        end
                    end
                    default: state <= `TDF_S_IDLE;
                endcase
            end
        end
    end

    always @(posedge clk) begin
        if (start_now)  cycle_count <= 0;
        else if (busy)  cycle_count <= cycle_count + 1'b1;
    end

    // ---------------- array control / stimulus (Moore) ----------------
    wire s_zero_w   = (state == `TDF_S_ZERO_W);
    wire s_shift_pd = (state == `TDF_S_SHIFT_PD);
    wire s_shift_d  = (state == `TDF_S_SHIFT_D);
    wire s_load_w   = (state == `TDF_S_LOAD_W);
    wire s_launch   = (state == `TDF_S_LAUNCH);
    wire s_capture  = (state == `TDF_S_CAPTURE);
    wire s_out      = (state == `TDF_S_SHIFT_OUT);
    wire first_cycle = (cycle_in_state == 0);

    assign wt_en   = s_zero_w | s_load_w;
    assign main_en = s_shift_pd | s_shift_d | s_launch | s_capture | s_out;
    assign psum_en = s_shift_pd | (is_type_a & (s_launch | s_capture | s_out));
    assign fast_clock_request = s_capture;

    // Target column: psum/delta and weight sequences. Shifting pushes the first
    // value deepest, so the row-1 value goes in first.
    reg [PSUM_WIDTH-1:0]   column_psum, column_delta;
    reg [WEIGHT_WIDTH-1:0] column_weight;
    reg [ACT_WIDTH-1:0]    row_act;
    always @(*) begin
        column_psum   = {PSUM_WIDTH{1'b0}};
        column_delta  = {PSUM_WIDTH{1'b0}};
        column_weight = {WEIGHT_WIDTH{1'b0}};
        row_act       = {ACT_WIDTH{1'b0}};
        if (s_shift_pd) begin
            column_psum  = pat_psum1;
            column_delta = pat_psum1;
        end else if (s_shift_d || s_load_w) begin
            column_psum  = v1_psum;
            column_delta = v1_delta;
        end else if (s_launch) begin
            // row-1 target: the upper PE samples V2 on the launch edge;
            // row-0 target: the controller itself switches to V2 after it
            column_psum  = target_row ? v2_psum  : v1_psum;
            column_delta = target_row ? v2_delta : v1_delta;
        end else if (s_capture || s_out) begin
            column_psum  = v2_psum;
            column_delta = v2_delta;
        end
        if (s_load_w)
            column_weight = (first_cycle == target_row) ? pat_weight : {WEIGHT_WIDTH{1'b0}};
        // activations: target ends with A1, the register feeding it holds A2 at launch
        if (s_shift_d)
            row_act = first_cycle ? (target_col ? pat_act1 : {ACT_WIDTH{1'b0}})
                                  : (target_col ? pat_act2 : pat_act1);
        else if (s_launch && !target_col)
            row_act = pat_act2;
    end

    genvar idx;
    generate
        for (idx = 0; idx < 2; idx = idx + 1) begin : g_bus
            assign psum_in  [idx*PSUM_WIDTH +: PSUM_WIDTH]     = (idx == target_col) ? column_psum   : {PSUM_WIDTH{1'b0}};
            assign delta_in [idx*PSUM_WIDTH +: PSUM_WIDTH]     = (idx == target_col) ? column_delta  : {PSUM_WIDTH{1'b0}};
            assign weight_in[idx*WEIGHT_WIDTH +: WEIGHT_WIDTH] = (idx == target_col) ? column_weight : {WEIGHT_WIDTH{1'b0}};
            assign act_in   [idx*ACT_WIDTH +: ACT_WIDTH]       = (idx == target_row) ? row_act       : {ACT_WIDTH{1'b0}};
        end
    endgenerate

    // ---------------- response compaction (same fold as the stuck-at BIST) ----------------
    reg [MISR_WIDTH-1:0]   fold, column_word;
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
