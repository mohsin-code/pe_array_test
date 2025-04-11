// Novel Test Pattern Compression Module for Systolic Arrays
// This implements a specialized test compression technique for AI accelerators

module test_compression #(
    parameter M = 4,        // Number of rows
    parameter N = 4,        // Number of columns
    parameter WEIGHT_WIDTH = 8,
    parameter ACT_WIDTH = 8,
    parameter SUM_WIDTH = 24,
    parameter SEED = 16'hACE1  // Configurable seed for pattern generation
)(
    input wire clk,
    input wire reset,
    input wire enable,
    
    // Test configuration inputs
    input wire [3:0] mode,               // Test mode selection
    input wire [7:0] pattern_index,      // Compressed pattern index
    input wire [3:0] phase_select,       // For four-phase testing
    
    // Compressed control signals
    input wire [3:0] control_code,       // Compressed control code
    
    // Expanded outputs
    output reg [WEIGHT_WIDTH-1:0] weight_patterns [0:M-1],
    output reg [ACT_WIDTH-1:0] activation_patterns [0:N-1],
    output reg [SUM_WIDTH-1:0] partial_sum_patterns [0:M-1],
    output reg clk_gate_en,              // Clock gating control
    output reg [1:0] current_phase       // Current test phase
);

    // Internal registers
    reg [31:0] lfsr_state;               // LFSR for pseudo-random pattern generation
    reg [3:0] pattern_stage;             // Multi-cycle pattern generation state
    
    // ======= NOVEL TEST COMPRESSION TECHNIQUE =======
    // 1. Pattern template selection based on pattern_index
    // 2. LFSR-based expansion for efficient test pattern generation
    // 3. Spatial compression exploiting systolic array symmetry
    // 4. Phase-aware pattern generation for four-phase testing
    
    // Pattern templates (could be loaded from ROM in a real implementation)
    reg [3:0] template_type;
    reg [7:0] template_params [0:3];
    
    // Pattern generation - LFSR for pseudo-random sequence
    function [31:0] next_lfsr;
        input [31:0] current;
        begin
            next_lfsr = {current[30:0], current[31] ^ current[21] ^ current[1] ^ current[0]};
        end
    endfunction
    
    // Determine which PEs are active based on phase
    function [M*N-1:0] active_pe_mask;
        input [3:0] phase;
        reg [M*N-1:0] mask;
        integer i, j, idx;
        begin
            mask = 0;
            for (i = 0; i < M; i = i + 1) begin
                for (j = 0; j < N; j = j + 1) begin
                    idx = i*N + j;
                    
                    // Phase-based PE selection (checkerboard pattern)
                    case (phase)
                        4'd0: mask[idx] = ((i % 2) == 0) && ((j % 2) == 0);
                        4'd1: mask[idx] = ((i % 2) == 0) && ((j % 2) == 1);
                        4'd2: mask[idx] = ((i % 2) == 1) && ((j % 2) == 0);
                        4'd3: mask[idx] = ((i % 2) == 1) && ((j % 2) == 1);
                        default: mask[idx] = 1; // Test all PEs
                    endcase
                end
            end
            active_pe_mask = mask;
        end
    endfunction
    
    // Decode control code
    wire test_launch;
    wire test_capture;
    wire init_weights;
    wire shift_results;
    
    assign test_launch = control_code[0];
    assign test_capture = control_code[1];
    assign init_weights = control_code[2];
    assign shift_results = control_code[3];
    
    // Pattern generation state machine
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            lfsr_state <= SEED;
            pattern_stage <= 4'd0;
            current_phase <= 2'd0;
            clk_gate_en <= 1'b1;         // Default: clock enabled
        end
        else if (enable) begin
            // Update LFSR state
            lfsr_state <= next_lfsr(lfsr_state);
            
            // Decode template type from pattern index
            template_type <= pattern_index[7:4];
            
            // Set up template parameters
            template_params[0] <= pattern_index[3:0] + 8'd1;
            template_params[1] <= pattern_index[7:4] + 8'd1;
            template_params[2] <= pattern_index[3:0] ^ pattern_index[7:4];
            template_params[3] <= pattern_index;
            
            // Phase control
            if (pattern_stage == 4'd0) begin
                current_phase <= phase_select[1:0];
            end
            
            // State machine for multi-cycle pattern generation
            case (pattern_stage)
                4'd0: begin // Set up base patterns
                    pattern_stage <= 4'd1;
                    // Initialize with template values
                    generate_base_patterns(template_type);
                end
                
                4'd1: begin // Modify based on mode
                    pattern_stage <= 4'd2;
                    // Modify patterns based on test mode
                    modify_patterns_for_mode(mode);
                end
                
                4'd2: begin // Apply phase mask
                    pattern_stage <= 4'd3;
                    // Apply phase-specific mask
                    apply_phase_mask(phase_select);
                end
                
                4'd3: begin // Final adjustments
                    pattern_stage <= 4'd0;
                    // Clock gating control based on test mode
                    if (mode[3:2] == 2'b01) begin
                        // Comparator test mode - gate clock
                        clk_gate_en <= ~test_launch;
                    end
                    else begin
                        // Normal mode - clock enabled
                        clk_gate_en <= 1'b1;
                    end
                end
            endcase
        end
    end
    
    // Pattern generation tasks
    task generate_base_patterns;
        input [3:0] template;
        integer i;
        begin
            // Generate patterns based on template
            case (template)
                4'd0: begin // All zeros
                    for (i = 0; i < M; i = i + 1) begin
                        weight_patterns[i] <= 0;
                        partial_sum_patterns[i] <= 0;
                    end
                    for (i = 0; i < N; i = i + 1) begin
                        activation_patterns[i] <= 0;
                    end
                end
                
                4'd1: begin // All ones
                    for (i = 0; i < M; i = i + 1) begin
                        weight_patterns[i] <= {WEIGHT_WIDTH{1'b1}};
                        partial_sum_patterns[i] <= {SUM_WIDTH{1'b1}};
                    end
                    for (i = 0; i < N; i = i + 1) begin
                        activation_patterns[i] <= {ACT_WIDTH{1'b1}};
                    end
                end
                
                4'd2: begin // Checkerboard
                    for (i = 0; i < M; i = i + 1) begin
                        weight_patterns[i] <= (i % 2) ? {WEIGHT_WIDTH{1'b1}} : 0;
                        partial_sum_patterns[i] <= (i % 2) ? {SUM_WIDTH{1'b1}} : 0;
                    end
                    for (i = 0; i < N; i = i + 1) begin
                        activation_patterns[i] <= (i % 2) ? {ACT_WIDTH{1'b1}} : 0;
                    end
                end
                
                4'd3: begin // Walking ones
                    for (i = 0; i < M; i = i + 1) begin
                        weight_patterns[i] <= (1 << (template_params[0] % WEIGHT_WIDTH));
                        partial_sum_patterns[i] <= (1 << (template_params[0] % SUM_WIDTH));
                    end
                    for (i = 0; i < N; i = i + 1) begin
                        activation_patterns[i] <= (1 << (template_params[0] % ACT_WIDTH));
                    end
                end
                
                4'd4: begin // Incrementing values
                    for (i = 0; i < M; i = i + 1) begin
                        weight_patterns[i] <= i + template_params[0];
                        partial_sum_patterns[i] <= (i * template_params[1]) << 8;
                    end
                    for (i = 0; i < N; i = i + 1) begin
                        activation_patterns[i] <= i + template_params[2];
                    end
                end
                
                4'd5: begin // LFSR-based patterns
                    for (i = 0; i < M; i = i + 1) begin
                        weight_patterns[i] <= lfsr_state[WEIGHT_WIDTH-1:0] ^ (i * template_params[0]);
                        partial_sum_patterns[i] <= {lfsr_state[15:0], lfsr_state[7:0]};
                    end
                    for (i = 0; i < N; i = i + 1) begin
                        activation_patterns[i] <= lfsr_state[ACT_WIDTH+7:8] ^ (i * template_params[2]);
                    end
                end
                
                default: begin // Random pattern
                    for (i = 0; i < M; i = i + 1) begin
                        weight_patterns[i] <= lfsr_state[WEIGHT_WIDTH-1:0] + i;
                        partial_sum_patterns[i] <= lfsr_state[SUM_WIDTH-1:0] + (i << 2);
                    end
                    for (i = 0; i < N; i = i + 1) begin
                        activation_patterns[i] <= lfsr_state[ACT_WIDTH+15:16] + i;
                    end
                end
            endcase
        end
    endtask
    
    task modify_patterns_for_mode;
        input [3:0] test_mode;
        integer i;
        begin
            case (test_mode)
                4'd0: begin // Stuck-at-0 test
                    // No modification needed
                end
                
                4'd1: begin // Stuck-at-1 test
                    // No modification needed
                end
                
                4'd2: begin // Transition test (0->1)
                    // For launch phase patterns
                    if (test_launch) begin
                        for (i = 0; i < M; i = i + 1) begin
                            partial_sum_patterns[i] <= 0;
                        end
                    end
                end
                
                4'd3: begin // Transition test (1->0)
                    // For launch phase patterns
                    if (test_launch) begin
                        for (i = 0; i < M; i = i + 1) begin
                            partial_sum_patterns[i] <= {SUM_WIDTH{1'b1}};
                        end
                    end
                end
                
                4'd4: begin // Comparator test (0)
                    for (i = 0; i < M; i = i + 1) begin
                        partial_sum_patterns[i] <= partial_sum_patterns[i];
                    end
                end
                
                4'd5: begin // Comparator test (1)
                    for (i = 0; i < M; i = i + 1) begin
                        // Create different values for partial sum and delta regs
                        partial_sum_patterns[i] <= ~partial_sum_patterns[i];
                    end
                end
                
                default: begin
                    // No modification
                end
            endcase
        end
    endtask
    
    task apply_phase_mask;
        input [3:0] phase;
        reg [M*N-1:0] mask;
        integer i, j, idx;
        begin
            mask = active_pe_mask(phase);
            
            // Apply mask to relevant test patterns
            for (i = 0; i < M; i = i + 1) begin
                for (j = 0; j < N; j = j + 1) begin
                    idx = i*N + j;
                    if (!mask[idx]) begin
                        // This PE is not active in this phase
                        // Clear weight patterns to reduce toggle activity
                        if (i == j) begin
                            weight_patterns[i] <= 0;
                        end
                    end
                end
            end
        end
    endtask

endmodule