// Test Controller Module for Zero-Overhead Test Method
// Based on the paper "A New Zero-Overhead Test Method for Low-Power AI Accelerators"

module test_controller #(
    parameter M = 4, // Number of rows
    parameter N = 4, // Number of columns
    parameter TEST_PATTERNS = 68, // Total number of test patterns
    parameter MAC_PATTERNS = 43,  // Number of MAC test patterns
    parameter COMP_PATTERNS = 25  // Number of comparator test patterns
)(
    input wire clk,
    input wire test_start,
    input wire test_mode, // 0: MAC test, 1: Comparator test
    
    // Control signals
    output reg reset,
    output reg partial_sum_reset,
    
    // Test pattern outputs
    output reg [7:0] weight_pattern [0:M-1],
    output reg [7:0] activation_pattern [0:N-1],
    output reg [23:0] partial_sum_pattern [0:M-1],
    
    // Test status
    output reg test_done,
    output reg [7:0] pattern_count,
    output reg [3:0] state
);

    // Define states
    localparam IDLE = 4'd0;
    localparam GLOBAL_RESET = 4'd1;
    localparam LOAD_ZERO_WEIGHTS = 4'd2;
    localparam LOAD_TEST_PATTERNS = 4'd3;
    localparam LOAD_WEIGHT_PATTERNS = 4'd4;
    localparam CAPTURE = 4'd5;
    localparam RESET_WEIGHTS = 4'd6;
    localparam SHIFT_OUT = 4'd7;
    localparam PATTERN_COMPLETE = 4'd8;
    localparam TEST_COMPLETE = 4'd9;
    localparam PARTIAL_SUM_RESET = 4'd10;
    
    reg [7:0] cycle_count;
    reg [7:0] pattern_index;
    
    // Test pattern memory (simplified - in real implementation would be larger)
    reg [7:0] weight_test_patterns [0:TEST_PATTERNS-1][0:M-1];
    reg [7:0] activation_test_patterns [0:TEST_PATTERNS-1][0:N-1];
    reg [23:0] partial_sum_test_patterns [0:TEST_PATTERNS-1][0:M-1];
    
    // Initialize test patterns (in a real implementation, these would be loaded from memory)
    integer i, j;
    initial begin
        // Example initialization with some test patterns
        for (i = 0; i < TEST_PATTERNS; i = i + 1) begin
            for (j = 0; j < M; j = j + 1) begin
                weight_test_patterns[i][j] = i + j; // Simple pattern generation
                partial_sum_test_patterns[i][j] = (i * 100) + j; // Simple pattern
            end
            
            for (j = 0; j < N; j = j + 1) begin
                activation_test_patterns[i][j] = i ^ j; // Simple pattern generation
            end
        end
    end
    
    // State machine for test control
    always @(posedge clk) begin
        if (test_start && state == IDLE) begin
            state <= GLOBAL_RESET;
            pattern_count <= 8'd0;
            pattern_index <= 8'd0;
            cycle_count <= 8'd0;
            test_done <= 1'b0;
        end else begin
            case (state)
                IDLE: begin
                    reset <= 1'b0;
                    partial_sum_reset <= 1'b0;
                    // Wait for test_start
                end
                
                GLOBAL_RESET: begin
                    reset <= 1'b1;
                    cycle_count <= cycle_count + 1;
                    if (cycle_count >= 3) begin
                        reset <= 1'b0;
                        state <= LOAD_ZERO_WEIGHTS;
                        cycle_count <= 8'd0;
                    end
                end
                
                LOAD_ZERO_WEIGHTS: begin
                    // Load zero values to all weight registers
                    for (i = 0; i < M; i = i + 1) begin
                        weight_pattern[i] <= 8'd0;
                    end
                    
                    cycle_count <= cycle_count + 1;
                    if (cycle_count >= M) begin
                        state <= LOAD_TEST_PATTERNS;
                        cycle_count <= 8'd0;
                    end
                end
                
                LOAD_TEST_PATTERNS: begin
                    // Load test patterns to activation, partial sum registers
                    for (i = 0; i < N; i = i + 1) begin
                        activation_pattern[i] <= activation_test_patterns[pattern_index][i];
                    end
                    
                    for (i = 0; i < M; i = i + 1) begin
                        partial_sum_pattern[i] <= partial_sum_test_patterns[pattern_index][i];
                    end
                    
                    cycle_count <= cycle_count + 1;
                    if (cycle_count >= (M > N ? M : N)) begin
                        cycle_count <= 8'd0;
                        
                        if (test_mode == 1'b1) begin
                            // For comparator test, reset partial sum registers
                            state <= PARTIAL_SUM_RESET;
                        end else begin
                            // For MAC test, continue to load weight patterns
                            state <= LOAD_WEIGHT_PATTERNS;
                        end
                    end
                end
                
                PARTIAL_SUM_RESET: begin
                    partial_sum_reset <= 1'b1;
                    cycle_count <= cycle_count + 1;
                    
                    if (cycle_count >= 2) begin
                        partial_sum_reset <= 1'b0;
                        state <= LOAD_WEIGHT_PATTERNS;
                        cycle_count <= 8'd0;
                    end
                end
                
                LOAD_WEIGHT_PATTERNS: begin
                    // Load test patterns to weight registers
                    for (i = 0; i < M; i = i + 1) begin
                        weight_pattern[i] <= weight_test_patterns[pattern_index][i];
                    end
                    
                    cycle_count <= cycle_count + 1;
                    if (cycle_count >= N) begin
                        state <= CAPTURE;
                        cycle_count <= 8'd0;
                    end
                end
                
                CAPTURE: begin
                    // Let the circuit process the test patterns
                    cycle_count <= cycle_count + 1;
                    if (cycle_count >= 2) begin
                        state <= RESET_WEIGHTS;
                        cycle_count <= 8'd0;
                    end
                end
                
                RESET_WEIGHTS: begin
                    // Reset weights to 0 to enable shifting out of results
                    for (i = 0; i < M; i = i + 1) begin
                        weight_pattern[i] <= 8'd0;
                    end
                    
                    cycle_count <= cycle_count + 1;
                    if (cycle_count >= M) begin
                        state <= SHIFT_OUT;
                        cycle_count <= 8'd0;
                    end
                end
                
                SHIFT_OUT: begin
                    // Allow time for results to shift out
                    cycle_count <= cycle_count + 1;
                    if (cycle_count >= (2*M)) begin
                        state <= PATTERN_COMPLETE;
                        cycle_count <= 8'd0;
                    end
                end
                
                PATTERN_COMPLETE: begin
                    pattern_count <= pattern_count + 1;
                    pattern_index <= pattern_index + 1;
                    
                    // Check if all patterns are complete
                    if ((test_mode == 1'b0 && pattern_count >= MAC_PATTERNS - 1) ||
                        (test_mode == 1'b1 && pattern_count >= COMP_PATTERNS - 1)) begin
                        state <= TEST_COMPLETE;
                    end else begin
                        state <= LOAD_ZERO_WEIGHTS;
                    end
                end
                
                TEST_COMPLETE: begin
                    test_done <= 1'b1;
                    state <= IDLE;
                end
                
                default: state <= IDLE;
            endcase
        end
    end

endmodule