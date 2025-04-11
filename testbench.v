// Testbench for Robust Test Architecture
// Based on "A Robust Test Architecture for Low-Power AI Accelerators"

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
    reg test_enable;
    reg test_start;
    reg [1:0] test_type; // 00: Stuck-at-0, 01: Stuck-at-1, 10: Transition 0->1, 11: Transition 1->0
    reg ext_reset;
    wire test_done;
    wire [7:0] test_pattern_count;
    wire [1:0] test_phase;
    
    // Normal mode signals
    reg normal_mode;
    reg [7:0] weight_data_in [0:M-1];
    reg [7:0] activation_data_in [0:N-1];
    reg [23:0] partial_sum_data_in [0:M-1];
    
    // Outputs
    wire [23:0] result_out [0:M-1];
    
    // Fault injection (simplified)
    reg inject_fault;
    reg [1:0] fault_type; // 0: stuck-at-0, 1: stuck-at-1, 2: bit-flip
    reg [3:0] fault_row;
    reg [3:0] fault_col;
    reg [3:0] fault_bit;
    
    // Instantiate top module
    top #(
        .M(M),
        .N(N)
    ) dut (
        .clk(clk),
        .ext_reset(ext_reset),
        
        // Test interface
        .test_enable(test_enable),
        .test_type(test_type),
        .test_start(test_start),
        .test_done(test_done),
        .test_pattern_count(test_pattern_count),
        .test_phase(test_phase),
        
        // Normal operation interface
        .normal_mode(normal_mode),
        .weight_data_in(weight_data_in),
        .activation_data_in(activation_data_in),
        .partial_sum_data_in(partial_sum_data_in),
        
        // Outputs
        .result_out(result_out)
    );
    
    // Monitor test results
    always @(posedge clk) begin
        if (test_done) begin
            $display("Test Completed: Type=%d, Phase=%d", test_type, test_phase);
        end
        
        // Monitor phase transitions
        if (test_enable && test_phase == 0) begin
            $display("Starting test phase 0");
        end
        else if (test_enable && $changed(test_phase)) begin
            $display("Moving to test phase %d", test_phase);
        end
    end
    
    // Initialize normal mode data
    integer i, j;
    initial begin
        for (i = 0; i < M; i = i + 1) begin
            weight_data_in[i] = i+1;
            partial_sum_data_in[i] = i*10;
        end
        
        for (j = 0; j < N; j = j + 1) begin
            activation_data_in[j] = j+1;
        end
    end
    
    // Test sequence
    initial begin
        // Initialize
        test_enable = 0;
        test_start = 0;
        test_type = 2'b00;
        ext_reset = 0;
        normal_mode = 0;
        inject_fault = 0;
        
        // Apply reset
        #10 ext_reset = 1;
        #20 ext_reset = 0;
        #10;
        
        // Run Stuck-at-0 Test
        $display("Starting Stuck-at-0 Test");
        test_enable = 1;
        test_type = 2'b00;
        test_start = 1;
        #20;
        test_start = 0;
        
        // Wait for test completion
        wait(test_done);
        #100;
        
        // Run Stuck-at-1 Test
        $display("Starting Stuck-at-1 Test");
        test_type = 2'b01;
        test_start = 1;
        #20;
        test_start = 0;
        
        // Wait for test completion
        wait(test_done);
        #100;
        
        // Run Transition 0->1 Test
        $display("Starting Transition 0->1 Test");
        test_type = 2'b10;
        test_start = 1;
        #20;
        test_start = 0;
        
        // Wait for test completion
        wait(test_done);
        #100;
        
        // Run Transition 1->0 Test
        $display("Starting Transition 1->0 Test");
        test_type = 2'b11;
        test_start = 1;
        #20;
        test_start = 0;
        
        // Wait for test completion
        wait(test_done);
        #100;
        
        // Inject fault and run test again
        $display("Injecting fault and running test again");
        inject_fault = 1;
        fault_type = 1; // stuck-at-1
        fault_row = 2;
        fault_col = 2;
        fault_bit = 5;
        
        test_type = 2'b00;
        test_start = 1;
        #20;
        test_start = 0;
        
        // Wait for test completion
        wait(test_done);
        #100;
        
        // Test normal operation mode
        test_enable = 0;
        normal_mode = 1;
        ext_reset = 1;
        #20;
        ext_reset = 0;
        #100;
        
        $display("All tests completed");
        $finish;
    end
    
    // For waveform generation
    initial begin
        $dumpfile("test.vcd");
        $dumpvars(0, testbench);
    end

endmodule