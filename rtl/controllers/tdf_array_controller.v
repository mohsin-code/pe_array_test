`include "bist_defs.vh"
// Transition-delay (launch/capture) BIST controller for a ROWS x COLS PE array.
// Generalization of tdf_controller.v (2x2, kept as the reference); see
// docs/TDF_ARRAY_ARCHITECTURE.md.
//
// Four-phase schedule by global parity: phase p targets every PE with
// r % 2 == p[1] and c % 2 == p[0] (the same position in every 2x2 group).
// Target columns/rows carry patterns, all other lanes carry zeros
// (LOW_POWER_MASK = 0 disables the masking, for toggle comparison only).
//
// Before launch, in every target column, target rows hold V2 and all other
// rows hold V1, so each upper PE loads V2 from the target above it (or from the
// controller, for row 0) on the launch edge. In every target row, target
// columns hold A1 and the other columns A2 (the left feeder of the next target).
// The controller drives V1 on the launch edge only when row 0 is a target, and
// A2 only when column 0 is a target.
//
// Per pattern: LOAD_A, LOAD_B | ZERO_W (R) | SHIFT_PD (R): per-row psum, psum = delta |
// SHIFT_D (max(R,C)): per-row delta with psum held, per-column activations |
// LOAD_W (R) | LAUNCH | CAPTURE (fast) | ZERO_W2 (R) | SHIFT_OUT (R) -> MISR.
// With every weight 0, each PE computes next = upstream delta, so delta-only
// shifting and shift-out are faithful.
//
// REGISTER_OUTPUTS = 1: every array-facing control (clock-gate enables, the four
// pre-mask bus values) passes through one flop stage, so a row-0 launch comes from
// a flop like a PE-to-PE launch and the clock-gate enables come straight from
// flops. The array then sees the FSM one cycle late; array_state / array_phase are
// that delayed view, MISR sampling, busy and done are delayed to match, and
// fast_clock_request is raised one interval before the fast (capture) interval.
// REGISTER_OUTPUTS = 0 keeps the combinational decode (verified baseline); there
// fast_clock_request is high in the LAUNCH state, which is also one interval early.
//
// OBSERVE_LAST_ROW = 1: the MISR takes one extra sample AT the capture edge, of the bottom
// row's psum/delta, which were launched one fast interval earlier. This is for the last
// row what the PE below is for every other row: the only at-speed observation of the last
// row's own psum/delta outputs. It adds no cycle and no clock request.
// OBSERVE_LAST_ROW = 0 keeps the earlier signatures.
module tdf_array_controller #(
    parameter ROWS               = 4,
    parameter COLS               = 4,
    parameter WEIGHT_WIDTH       = 8,
    parameter ACT_WIDTH          = 8,
    parameter PSUM_WIDTH         = 24,
    parameter NUM_PATTERNS       = 64,
    parameter NUM_PHASES         = 4,
    parameter FIRST_PHASE        = 0,
    parameter LOW_POWER_MASK     = 1,   // 0: non-target lanes get the same data (toggle baseline only)
    parameter REGISTER_OUTPUTS   = 1,   // 1: flop stage on all array-facing controls; 0: combinational decode
    parameter ALLOW_WIDE_COLS    = 0,   // 1: skip the COLS <= 24 fold check (single-PE fault model only; see docs/TDF_REPORT.md)
    parameter OBSERVE_LAST_ROW   = 1,   // 1: extra MISR sample at the capture edge (observes the last row's outputs at speed); 0: none
    parameter COLUMN_ROTATE_STEP = 11
)(
    input clk,
    input rst_n,
    input start,

    output     busy,
    output     done,
    output     pass,
    output [2*PSUM_WIDTH-1:0] signature,
    input  [2*PSUM_WIDTH-1:0] golden_signature,
    output reg [31:0]         cycle_count,
    output                    fast_clock_request,

    output wt_en,
    output main_en,
    output psum_en,
    output [COLS*WEIGHT_WIDTH-1:0] weight_in,
    output [ROWS*ACT_WIDTH-1:0]    act_in,
    output [COLS*PSUM_WIDTH-1:0]   psum_in,
    output [COLS*PSUM_WIDTH-1:0]   delta_in,

    input  [COLS*PSUM_WIDTH-1:0]   psum_out,
    input  [COLS*PSUM_WIDTH-1:0]   delta_out
);
    localparam MISR_WIDTH   = 2 * PSUM_WIDTH;
    localparam SHIFT_D_LEN  = (ROWS > COLS) ? ROWS : COLS;

    // ---------------- parameter checks ----------------
    // An illegal configuration instantiates a module that does not exist, so
    // elaboration (simulation or synthesis) stops before time 0 and the error
    // message names the failed check.
    // Type-A response words have psum == delta, so two columns whose fold rotations
    // are equal modulo PSUM_WIDTH cancel in the MISR when they carry the SAME error. A single-PE fault
    // corrupts one column word only and is never cancelled, so ALLOW_WIDE_COLS = 1 lifts this check.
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
        if (ROWS < 1 || COLS < 1)                 tdf_config_error_rows_and_cols_must_be_at_least_1 u_check_dims();
        if (ROWS > 65535 || COLS > 65535)         tdf_config_error_rows_and_cols_exceed_16_bit_state_counter u_check_dims_max();
        if (NUM_PATTERNS < 2 || NUM_PATTERNS > 65536)
                                                  tdf_config_error_num_patterns_must_be_2_to_65536 u_check_patterns();
        if (NUM_PHASES < 1 || NUM_PHASES > 4)     tdf_config_error_num_phases_must_be_1_to_4 u_check_num_phases();
        if (FIRST_PHASE < 0 || FIRST_PHASE > 3)   tdf_config_error_first_phase_must_be_0_to_3 u_check_first_phase();
        if (FIRST_PHASE + NUM_PHASES > 4)         tdf_config_error_first_phase_plus_num_phases_exceeds_4 u_check_phase_range();
        if (MISR_WIDTH != 48)                     tdf_config_error_misr_width_must_be_48_psum_width_24 u_check_misr();
        if (2*ACT_WIDTH + WEIGHT_WIDTH + PSUM_WIDTH > 64)
                                                  tdf_config_error_pattern_fields_exceed_64_bit_lfsr_word u_check_lfsr();
        if (LOW_POWER_MASK != 0 && LOW_POWER_MASK != 1)
                                                  tdf_config_error_low_power_mask_must_be_0_or_1 u_check_mask();
        if (REGISTER_OUTPUTS != 0 && REGISTER_OUTPUTS != 1)
                                                  tdf_config_error_register_outputs_must_be_0_or_1 u_check_register_outputs();
        if (OBSERVE_LAST_ROW != 0 && OBSERVE_LAST_ROW != 1)
                                                  tdf_config_error_observe_last_row_must_be_0_or_1 u_check_observe();
        if (ALLOW_WIDE_COLS != 0 && ALLOW_WIDE_COLS != 1)
                                                  tdf_config_error_allow_wide_cols_must_be_0_or_1 u_check_wide();
        if (!ALLOW_WIDE_COLS && !fold_rotations_distinct(COLS))
                                                  tdf_config_error_cols_too_many_for_misr_fold_rotation u_check_fold();
    endgenerate

    reg [3:0]  state;
    reg [15:0] cycle_in_state;
    reg [15:0] pattern_index;
    reg [1:0]  phase;
    reg        busy_fsm, done_fsm;

    reg [ACT_WIDTH-1:0]    pat_act1, pat_act2;
    reg [WEIGHT_WIDTH-1:0] pat_weight;
    reg [PSUM_WIDTH-1:0]   pat_psum1, pat_psum2, pat_mask;

    // synthesis translate_off
    initial begin
        state = `TDF_S_IDLE; cycle_in_state = 0; pattern_index = 0; phase = 0;
        busy_fsm = 0; done_fsm = 0; cycle_count = 0;
        pat_act1 = 0; pat_act2 = 0; pat_weight = 0; pat_psum1 = 0; pat_psum2 = 0; pat_mask = 0;
    end
    // synthesis translate_on

    wire start_now = start && !busy && (state == `TDF_S_IDLE || state == `TDF_S_DONE);

    wire [63:0] lfsr_state, lfsr_next;
    lfsr_pattern_gen u_lfsr (
        .clk(clk), .load_seed(start_now),
        .step(state == `TDF_S_LOAD_A || state == `TDF_S_LOAD_B),
        .state(lfsr_state), .next_state(lfsr_next)
    );

    wire is_type_a        = !pattern_index[0];
    wire target_row_parity = phase[1];
    wire target_col_parity = phase[0];
    wire [PSUM_WIDTH-1:0] pat_delta = pat_psum1 ^ (pat_mask | {{(PSUM_WIDTH-1){1'b0}}, 1'b1});

    wire [PSUM_WIDTH-1:0] v1_psum  = pat_psum1;
    wire [PSUM_WIDTH-1:0] v1_delta = is_type_a ? pat_delta : pat_psum1;
    wire [PSUM_WIDTH-1:0] v2_psum  = is_type_a ? pat_psum2 : pat_psum1;
    wire [PSUM_WIDTH-1:0] v2_delta = is_type_a ? pat_psum2 : pat_delta;

    // ---------------- state timing ----------------
    reg [15:0] state_len;
    always @(*) begin
        case (state)
            `TDF_S_ZERO_W, `TDF_S_SHIFT_PD, `TDF_S_LOAD_W,
            `TDF_S_ZERO_W2, `TDF_S_SHIFT_OUT: state_len = ROWS;
            `TDF_S_SHIFT_D:                   state_len = SHIFT_D_LEN;
            default:                          state_len = 1;
        endcase
    end
    wire state_last = (cycle_in_state == state_len - 1);
    wire last_pattern_of_phase = (pattern_index == NUM_PATTERNS - 1);
    wire last_phase = (phase == FIRST_PHASE + NUM_PHASES - 1);

    always @(posedge clk) begin
        if (!rst_n) begin
            state <= `TDF_S_IDLE;
            busy_fsm <= 1'b0;
            done_fsm <= 1'b0;
        end else if (start_now) begin
            state <= `TDF_S_LOAD_A;
            cycle_in_state <= 0;
            pattern_index  <= 0;
            phase <= FIRST_PHASE;
            busy_fsm <= 1'b1;
            done_fsm <= 1'b0;
        end else if (busy_fsm) begin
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
                    `TDF_S_CAPTURE:  state <= `TDF_S_ZERO_W2;
                    `TDF_S_ZERO_W2:  state <= `TDF_S_SHIFT_OUT;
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
                            busy_fsm <= 1'b0;
                            done_fsm <= 1'b1;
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

    // ---------------- array control (Moore) ----------------
    wire s_zero_w   = (state == `TDF_S_ZERO_W) || (state == `TDF_S_ZERO_W2);
    wire s_shift_pd = (state == `TDF_S_SHIFT_PD);
    wire s_shift_d  = (state == `TDF_S_SHIFT_D);
    wire s_load_w   = (state == `TDF_S_LOAD_W);
    wire s_launch   = (state == `TDF_S_LAUNCH);
    wire s_capture  = (state == `TDF_S_CAPTURE);
    wire s_out      = (state == `TDF_S_SHIFT_OUT);
    // the capture interval: its end edge also samples the bottom row into the MISR
    wire s_obs      = OBSERVE_LAST_ROW && s_capture;

    wire fast_request_comb = s_launch;
    wire wt_en_comb   = s_zero_w | s_load_w;
    wire main_en_comb = s_shift_pd | s_shift_d | s_launch | s_capture | s_out;
    wire psum_en_comb = s_shift_pd | (is_type_a & (s_launch | s_capture | s_out));

    // Chain position that the value injected this cycle ends in (first value goes deepest).
    wire [15:0] chain_position = state_len - 1 - cycle_in_state;
    wire        position_is_target_row = (chain_position[0] == target_row_parity);
    wire        position_is_target_col = (chain_position[0] == target_col_parity);

    // One value per bus kind; per-lane parity masks below.
    reg [PSUM_WIDTH-1:0]   column_psum, column_delta;
    reg [WEIGHT_WIDTH-1:0] column_weight;
    reg [ACT_WIDTH-1:0]    row_act;
    always @(*) begin
        column_psum   = {PSUM_WIDTH{1'b0}};
        column_delta  = {PSUM_WIDTH{1'b0}};
        column_weight = {WEIGHT_WIDTH{1'b0}};
        row_act       = {ACT_WIDTH{1'b0}};
        if (s_shift_pd) begin
            column_psum  = position_is_target_row ? v2_psum : v1_psum;
            column_delta = column_psum;
        end else if (s_shift_d) begin
            if (chain_position < ROWS) begin
                column_delta = position_is_target_row ? v2_delta : v1_delta;
                column_psum  = column_delta;
            end
            if (chain_position < COLS)
                row_act = position_is_target_col ? pat_act1 : pat_act2;
        end else if (s_load_w) begin
            column_psum   = v1_psum;
            column_delta  = v1_delta;
            column_weight = position_is_target_row ? pat_weight : {WEIGHT_WIDTH{1'b0}};
        end else if (s_launch) begin
            // row 0 is a target: controller is its upstream, switch to V2 after launch;
            // otherwise row 0 is an upper PE that loads V2 on the launch edge
            column_psum  = target_row_parity ? v2_psum  : v1_psum;
            column_delta = target_row_parity ? v2_delta : v1_delta;
            row_act      = target_col_parity ? {ACT_WIDTH{1'b0}} : pat_act2;
        end else if (s_capture || s_out || state == `TDF_S_ZERO_W2) begin
            column_psum  = v2_psum;
            column_delta = v2_delta;
        end
    end

    // ---------------- array-facing output stage ----------------
    reg                    wt_en_q, main_en_q, psum_en_q, fast_request_q, s_out_q, s_obs_q, busy_q, done_q, start_now_q;
    reg [3:0]              state_q;
    reg [1:0]              phase_q;
    reg [PSUM_WIDTH-1:0]   column_psum_q, column_delta_q;
    reg [WEIGHT_WIDTH-1:0] column_weight_q;
    reg [ACT_WIDTH-1:0]    row_act_q;

    // synthesis translate_off
    initial begin
        wt_en_q = 0; main_en_q = 0; psum_en_q = 0; fast_request_q = 0; s_out_q = 0; s_obs_q = 0; busy_q = 0; done_q = 0; start_now_q = 0;
        state_q = 0; phase_q = 0; column_psum_q = 0; column_delta_q = 0; column_weight_q = 0; row_act_q = 0;
    end
    // synthesis translate_on

    always @(posedge clk) begin
        if (!rst_n) begin
            wt_en_q <= 1'b0; main_en_q <= 1'b0; psum_en_q <= 1'b0; fast_request_q <= 1'b0;
            s_out_q <= 1'b0; s_obs_q <= 1'b0; busy_q <= 1'b0; done_q <= 1'b0;
        end else begin
            wt_en_q <= wt_en_comb; main_en_q <= main_en_comb; psum_en_q <= psum_en_comb;
            fast_request_q <= fast_request_comb;
            s_out_q <= s_out; s_obs_q <= s_obs; busy_q <= busy_fsm; done_q <= done_fsm;
        end
        start_now_q <= start_now;
        state_q <= state;
        phase_q <= phase;
        column_psum_q   <= column_psum;
        column_delta_q  <= column_delta;
        column_weight_q <= column_weight;
        row_act_q       <= row_act;
    end

    // array_state / array_phase: the FSM state and phase as the array sees them
    wire [3:0] array_state = REGISTER_OUTPUTS ? state_q : state;
    wire [1:0] array_phase = REGISTER_OUTPUTS ? phase_q : phase;
    wire       array_s_out = REGISTER_OUTPUTS ? s_out_q : s_out;
    wire       array_s_obs = REGISTER_OUTPUTS ? s_obs_q : s_obs;
    wire       array_clear = REGISTER_OUTPUTS ? start_now_q : start_now;

    assign wt_en   = REGISTER_OUTPUTS ? wt_en_q   : wt_en_comb;
    assign main_en = REGISTER_OUTPUTS ? main_en_q : main_en_comb;
    assign psum_en = REGISTER_OUTPUTS ? psum_en_q : psum_en_comb;
    assign busy    = REGISTER_OUTPUTS ? busy_q    : busy_fsm;
    assign done    = REGISTER_OUTPUTS ? done_q    : done_fsm;
    // high one interval before the fast (capture) interval, so a clock controller can see it early
    assign fast_clock_request = REGISTER_OUTPUTS ? fast_request_q : fast_request_comb;

    wire [PSUM_WIDTH-1:0]   bus_psum   = REGISTER_OUTPUTS ? column_psum_q   : column_psum;
    wire [PSUM_WIDTH-1:0]   bus_delta  = REGISTER_OUTPUTS ? column_delta_q  : column_delta;
    wire [WEIGHT_WIDTH-1:0] bus_weight = REGISTER_OUTPUTS ? column_weight_q : column_weight;
    wire [ACT_WIDTH-1:0]    bus_act    = REGISTER_OUTPUTS ? row_act_q       : row_act;

    genvar lane;
    generate
        for (lane = 0; lane < COLS; lane = lane + 1) begin : g_col_bus
            wire is_target_col = !LOW_POWER_MASK || ((lane % 2) == array_phase[0]);
            assign psum_in  [lane*PSUM_WIDTH +: PSUM_WIDTH]     = is_target_col ? bus_psum   : {PSUM_WIDTH{1'b0}};
            assign delta_in [lane*PSUM_WIDTH +: PSUM_WIDTH]     = is_target_col ? bus_delta  : {PSUM_WIDTH{1'b0}};
            assign weight_in[lane*WEIGHT_WIDTH +: WEIGHT_WIDTH] = is_target_col ? bus_weight : {WEIGHT_WIDTH{1'b0}};
        end
        for (lane = 0; lane < ROWS; lane = lane + 1) begin : g_row_bus
            wire is_target_row = !LOW_POWER_MASK || ((lane % 2) == array_phase[1]);
            assign act_in[lane*ACT_WIDTH +: ACT_WIDTH] = is_target_row ? bus_act : {ACT_WIDTH{1'b0}};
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
        .clk(clk), .clear(array_clear), .sample_en(array_s_out | array_s_obs), .data_in(fold), .signature(signature)
    );

    assign pass = done && (signature == golden_signature);
endmodule
