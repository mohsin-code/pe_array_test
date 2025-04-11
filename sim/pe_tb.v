`timescale 1ns/1ps

module pe_tb;
    reg clk;
    reg gated_clk;
    reg rst;
    
    reg [7:0] weight_in;
    reg [7:0] iact_in;
    reg [23:0] psum_in;
    
    wire [7:0] weight_out;
    wire [7:0] iact_out;
    wire [23:0] psum_out;
    wire [23:0] delta_out;
    
    pe dut (
        .clk(clk),
        .rst(rst),
        .gated_clk(gated_clk),
        .weight_in(weight_in),
        .iact_in(iact_in),
        .psum_in(psum_in),
        .weight_out(weight_out),
        .iact_out(iact_out),
        .psum_out(psum_out),
        .delta_out(delta_out)
    );
    
    reg gate_en = 1;

    always #5 clk = ~clk;
    always @(clk) begin
        gated_clk = clk & gate_en;
    end        
    
    initial begin
        clk = 0;
        gated_clk = 0;
        rst = 1;
        weight_in = 0;
        iact_in = 0;
        psum_in = 0;
        gate_en = 1; // Clock enabled
        
        #20 rst = 0;
        
        
        // Test case 1: Normal operation
        #20;
        weight_in = 8'd5;
        iact_in = 8'd4;
        psum_in = 24'd10;

        #20
        // 5*4 + 10 = 30, Delta = 0
        $display("Time: %0t | %d x %d + %d = %d | Delta: %d", $time, iact_in, weight_in, psum_in, psum_out, delta_out);

        
        // Test case 2: Accumulation
        weight_in = 8'd6;
        iact_in = 8'd3;
        psum_in = 24'd5;

        #20
        // 6*3 + 5 = 23, Delta = 30
        $display("Time: %0t | %d x %d + %d = %d | Delta: %d", $time, iact_in, weight_in, psum_in, psum_out, delta_out);


        // Test case 3: Test timing error detection (bypass activation)
        weight_in = 8'd7;
        iact_in = 8'd2;
        psum_in = 24'd8;
        
        #10;
        // Force different values in psum_reg and delta_reg by disabling the gated clock
        gate_en = 0; // Disable clock to psum_reg
        
        #10;
        // 7*2 + 8 = Error(23), Delta = 23
        $display("Time: %0t | %d x %d + %d = %d | Delta: %d", $time, iact_in, weight_in, psum_in, psum_out, delta_out);
        
        // Test case 4: Re-enable clock
        gate_en = 1; 
        weight_in = 8'd2;
        iact_in = 8'd9;
        psum_in = 24'd3;

        #30
        // 2*9 + 3 = 21, Delta = 23
        $display("Time: %0t | %d x %d + %d = %d | Delta: %d", $time, iact_in, weight_in, psum_in, psum_out, delta_out);

        #20 $finish;
    end
endmodule
