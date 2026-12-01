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
    output [COLS*WEIGHT_WIDTH-1:0] weight_in,
    output [ROWS*ACT_WIDTH-1:0]    act_in,
    output [COLS*PSUM_WIDTH-1:0]   psum_in,
    output [COLS*PSUM_WIDTH-1:0]   delta_in,

    input  [COLS*PSUM_WIDTH-1:0]   psum_out,
    input  [COLS*PSUM_WIDTH-1:0]   delta_out
);
    localparam MISR_WIDTH   = 2 * PSUM_WIDTH;
    localparam SHIFT_D_LEN  = (ROWS > COLS) ? ROWS : COLS;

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

    // ---------------- array control (Moore) ----------------
    wire s_zero_w   = (state == `TDF_S_ZERO_W) || (state == `TDF_S_ZERO_W2);
    wire s_shift_pd = (state == `TDF_S_SHIFT_PD);
    wire s_shift_d  = (state == `TDF_S_SHIFT_D);
    wire s_load_w   = (state == `TDF_S_LOAD_W);
    wire s_launch   = (state == `TDF_S_LAUNCH);
    wire s_capture  = (state == `TDF_S_CAPTURE);
    wire s_out      = (state == `TDF_S_SHIFT_OUT);

    assign wt_en   = s_zero_w | s_load_w;
    assign main_en = s_shift_pd | s_shift_d | s_launch | s_capture | s_out;
    assign psum_en = s_shift_pd | (is_type_a & (s_launch | s_capture | s_out));
    assign fast_clock_request = s_capture;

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

    genvar lane;
    generate
        for (lane = 0; lane < COLS; lane = lane + 1) begin : g_col_bus
            wire is_target_col = !LOW_POWER_MASK || ((lane % 2) == target_col_parity);
            assign psum_in  [lane*PSUM_WIDTH +: PSUM_WIDTH]     = is_target_col ? column_psum   : {PSUM_WIDTH{1'b0}};
            assign delta_in [lane*PSUM_WIDTH +: PSUM_WIDTH]     = is_target_col ? column_delta  : {PSUM_WIDTH{1'b0}};
            assign weight_in[lane*WEIGHT_WIDTH +: WEIGHT_WIDTH] = is_target_col ? column_weight : {WEIGHT_WIDTH{1'b0}};
        end
        for (lane = 0; lane < ROWS; lane = lane + 1) begin : g_row_bus
            wire is_target_row = !LOW_POWER_MASK || ((lane % 2) == target_row_parity);
            assign act_in[lane*ACT_WIDTH +: ACT_WIDTH] = is_target_row ? row_act : {ACT_WIDTH{1'b0}};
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
