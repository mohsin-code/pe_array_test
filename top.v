// Top Module for AI Accelerator with Robust Test Architecture
// Based on "A Robust Test Architecture for Low-Power AI Accelerators"

module top #(
    parameter M = 4, // Number of rows
    parameter N = 4  // Number of columns
)(
    input wire clk,
    input wire ext_reset,
    
    // Test interface
    input wire test_enable,
    input wire [1:0] test_type, // 00: Stuck-at-0, 01: Stuck-at-1, 10: Transition 0->1, 11: Transition 1->0
    input wire test_start,
    output wire test_done,
    output wire [7:0] test_pattern_count,
    output wire [1:0] test_phase,
    
    // Normal operation interface (simplified)
    input wire normal_mode,
    input wire [7:0] weight_data_in [0:M-1],
    input wire [7:0] activation_data_in [0:N-1],
    input wire [23:0] partial_sum_data_in [0:M-1],
    
    // Outputs
    output wire [23:0] result_out [0:M-1]
);

    // Control signals
    wire reset;
    wire clk_gate_en;
    
    // Test pattern outputs from controller
    wire [7:0] weight_pattern [0:M-1];
    wire [7:0] activation_pattern [0:N-1];
    wire [23:0] partial_sum_pattern [0:M-1];
    
    // Controller state
    wire [3:0] test_state;
    
    // Systolic array I/O
    wire [7:0] weight_out [0:M-1];
    wire [7:0] activation_out [0:N-1];
    wire [23:0] partial_sum_out [0:M-1];
    wire [23:0] delta_out [0:M-1][0:N-1];
    
    // Mux for selecting between test and normal operation
    wire [7:0] weight_to_array [0:M-1];
    wire [7:0] activation_to_array [0:N-1];
    wire [23:0] partial_sum_to_array [0:M-1];
    
    // Clock gating control
    wire final_clk_gate_en;
    assign final_clk_gate_en = test_enable ? clk_gate_en : 1'b1;
    
    // Select inputs based on mode
    genvar i, j;
    generate
        for (i = 0; i < M; i = i + 1) begin: weight_mux
            assign weight_to_array[i] = test_enable ? weight_pattern[i] : weight_data_in[i];
        end
        
        for (j = 0; j < N; j = j + 1) begin: activation_mux
            assign activation_to_array[j] = test_enable ? activation_pattern[j] : activation_data_in[j];
        end
        
        for (i = 0; i < M; i = i + 1) begin: partial_sum_mux
            assign partial_sum_to_array[i] = test_enable ? partial_sum_pattern[i] : partial_sum_data_in[i];
        end
    endgenerate
    
    // Connect outputs
    generate
        for (i = 0; i < M; i = i + 1) begin: output_map
            assign result_out[i] = partial_sum_out[i];
        end
    endgenerate
    
    // Instantiate test controller with compression (only active when test_enable is high)
    test_controller #(
        .M(M),
        .N(N),
        .TEST_PATTERNS(32),
        .STUCK_AT_PATTERNS(16),
        .TRANSITION_PATTERNS(16),
        .NUM_PHASES(4)
    ) controller (
        .clk(clk),
        .test_start(test_start & test_enable),
        .test_type(test_type),
        .reset(reset),
        .clk_gate_en(clk_gate_en),
        .weight_pattern(weight_pattern),
        .activation_pattern(activation_pattern),
        .partial_sum_pattern(partial_sum_pattern),
        .test_done(test_done),
        .pattern_count(test_pattern_count),
        .state(test_state),
        .current_phase(test_phase)
    );
    
    // Instantiate systolic array (main DUT)
    systolic_array #(
        .M(M),
        .N(N)
    ) systolic_array_inst (
        .clk(clk),
        .clk_gate_en(final_clk_gate_en),
        .reset(test_enable ? reset : ext_reset),
        .weight_in(weight_to_array),
        .activation_in(activation_to_array),
        .partial_sum_in(partial_sum_to_array),
        .weight_out(weight_out),
        .activation_out(activation_out),
        .partial_sum_out(partial_sum_out),
        .delta_out(delta_out)
    );

endmodule