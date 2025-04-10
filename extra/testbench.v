// Testbench for Zero-Overhead Test Method
// Based on the paper "A New Zero-Overhead Test Method for Low-Power AI Accelerators"

`timescale 1ns/1ps

module testbench;
    // Parameters
    parameter M = 4; // Number of rows
    parameter N = 4; // Number of columns
    
    // Clock generation
    reg clk;
    initial begin
        clk = 0;
        forever #5 clk = ~clk; // 100MHz clock
    end
    
    // Test control signals
    reg test_start;
    reg test_mode; // 0: MAC test, 1: Comparator test
    wire reset, partial_sum_reset;
    wire test_done;
    wire [7:0] pattern_count;
    wire [3:0] state;
    
    // Test patterns
    wire [7:0] weight_pattern [0:M-1];
    wire [7:0] activation_pattern [0:N-1];
    wire [23:0] partial_sum_pattern [0:M-1];
    
    // Systolic array I/O
    wire [7:0] weight_out [0:M-1];
    wire [7:0] activation_out [0:N-1];
    wire [23:0] partial_sum_out [0:M-1];
    wire [23:0] delta_out [0:M-1][0:N-1];
    
    // Fault injection (simplified)
    reg inject_fault;
    reg [1:0] fault_type; // 0: stuck-at-0, 1: stuck-at-1, 2: bit-flip
    reg [3:0] fault_row;
    reg [3:0] fault_col;
    reg [3:0] fault_bit;
    
    // Instantiate test controller
    test_controller #(
        .M(M),
        .N(N),
        .TEST_PATTERNS(68),
        .MAC_PATTERNS(43),
        .COMP_PATTERNS(25)
    ) controller (
        .clk(clk),
        .test_start(test_start),
        .test_mode(test_mode),
        .reset(reset),
        .partial_sum_reset(partial_sum_reset),
        .weight_pattern(weight_pattern),
        .activation_pattern(activation_pattern),
        .partial_sum_pattern(partial_sum_pattern),
        .test_done(test_done),
        .pattern_count(pattern_count),
        .state(state)
    );
    
    // Instantiate systolic array
    systolic_array #(
        .M(M),
        .N(N)
    ) dut (
        .clk(clk),
        .reset(reset),
        .partial_sum_reset(partial_sum_reset),
        .weight_in(weight_pattern),
        .activation_in(activation_pattern),
        .partial_sum_in(partial_sum_pattern),
        .weight_out(weight_out),
        .activation_out(activation_out),
        .partial_sum_out(partial_sum_out),
        .delta_out(delta_out)
    );
    
    // Monitor test results
    always @(posedge clk) begin
        if (state == 4'd7) begin // SHIFT_OUT state
            $display("Test Pattern %d - Cycle %d", pattern_count, controller.cycle_count);
            
            for (integer i = 0; i < M; i = i + 1) begin
                $display("Row %d: PS Out = %h", i, partial_sum_out[i]);
            end
        end
        
        // Check for test completion
        if (test_done) begin
            if (test_mode == 0)
                $display("MAC Test Completed");
            else
                $display("Comparator Test Completed");
        end
    end
    
    // Test sequence
    initial begin
        // Initialize
        test_start = 0;
        test_mode = 0;
        inject_fault = 0;
        
        // Wait for stabilization
        #20;
        
        // Run MAC Test
        $display("Starting MAC Test");
        test_mode = 0;
        test_start = 1;
        #20;
        test_start = 0;
        
        // Wait for MAC test completion
        wait(test_done);
        #100;
        
        // Run Comparator Test
        $display("Starting Comparator Test");
        test_mode = 1;
        test_start = 1;
        #20;
        test_start = 0;
        
        // Wait for Comparator test completion
        wait(test_done);
        #100;
        
        // Inject fault and run test again (optional)
        $display("Injecting fault and running test again");
        inject_fault = 1;
        fault_type = 1; // stuck-at-1
        fault_row = 2;
        fault_col = 2;
        fault_bit = 5;
        
        test_mode = 0;
        test_start = 1;
        #20;
        test_start = 0;
        
        // Wait for test completion with fault
        wait(test_done);
        #100;
        
        $display("All tests completed");
        $finish;
    end
    
    // For waveform generation (Cadence SimVision)
    initial begin
        $shm_open("waves.shm");
        $shm_probe(testbench, "AC");
    end

endmodule