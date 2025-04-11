`timescale 1ns/1ps

module pe_array_tb();
    reg clk, clk_gate_en, rst;
    
    reg [7:0] weight_in_0, weight_in_1, weight_in_2, weight_in_3;
    reg [7:0] iact_in_0, iact_in_1, iact_in_2, iact_in_3;
    reg [23:0] psum_in_0, psum_in_1, psum_in_2, psum_in_3;
    
    wire [7:0] weight_out_0, weight_out_1, weight_out_2, weight_out_3;
    wire [7:0] iact_out_0, iact_out_1, iact_out_2, iact_out_3;
    wire [23:0] psum_out_0, psum_out_1, psum_out_2, psum_out_3;
    
    wire [23:0] delta_out_0_0, delta_out_0_1, delta_out_0_2, delta_out_0_3;
    wire [23:0] delta_out_1_0, delta_out_1_1, delta_out_1_2, delta_out_1_3;
    wire [23:0] delta_out_2_0, delta_out_2_1, delta_out_2_2, delta_out_2_3;
    wire [23:0] delta_out_3_0, delta_out_3_1, delta_out_3_2, delta_out_3_3;
    
    pe_array dut (
        .clk(clk),
        .clk_gate_en(clk_gate_en),
        .rst(rst),
        
        .weight_in_0(weight_in_0), .weight_in_1(weight_in_1), 
        .weight_in_2(weight_in_2), .weight_in_3(weight_in_3),
        
        .iact_in_0(iact_in_0), .iact_in_1(iact_in_1), 
        .iact_in_2(iact_in_2), .iact_in_3(iact_in_3),
        
        .psum_in_0(psum_in_0), .psum_in_1(psum_in_1), 
        .psum_in_2(psum_in_2), .psum_in_3(psum_in_3),
        
        .weight_out_0(weight_out_0), .weight_out_1(weight_out_1), 
        .weight_out_2(weight_out_2), .weight_out_3(weight_out_3),
        
        .iact_out_0(iact_out_0), .iact_out_1(iact_out_1), 
        .iact_out_2(iact_out_2), .iact_out_3(iact_out_3),
        
        .psum_out_0(psum_out_0), .psum_out_1(psum_out_1), 
        .psum_out_2(psum_out_2), .psum_out_3(psum_out_3),
        
        .delta_out_0_0(delta_out_0_0), .delta_out_0_1(delta_out_0_1), 
        .delta_out_0_2(delta_out_0_2), .delta_out_0_3(delta_out_0_3),
        
        .delta_out_1_0(delta_out_1_0), .delta_out_1_1(delta_out_1_1), 
        .delta_out_1_2(delta_out_1_2), .delta_out_1_3(delta_out_1_3),
        
        .delta_out_2_0(delta_out_2_0), .delta_out_2_1(delta_out_2_1), 
        .delta_out_2_2(delta_out_2_2), .delta_out_2_3(delta_out_2_3),
        
        .delta_out_3_0(delta_out_3_0), .delta_out_3_1(delta_out_3_1), 
        .delta_out_3_2(delta_out_3_2), .delta_out_3_3(delta_out_3_3)
    );
    
    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end
    
    initial begin
        rst = 1;
        clk_gate_en = 1;
        weight_in_0 = 0; weight_in_1 = 0; weight_in_2 = 0; weight_in_3 = 0;
        iact_in_0 = 0; iact_in_1 = 0; iact_in_2 = 0; iact_in_3 = 0;
        psum_in_0 = 0; psum_in_1 = 0; psum_in_2 = 0; psum_in_3 = 0;
        
        // Apply reset
        #20;
        rst = 0;
        #10;
        
        $display("Test 1: Normal operation with clock gate enabled");
        weight_in_0 = 8'd1; weight_in_1 = 8'd2; weight_in_2 = 8'd3; weight_in_3 = 8'd4;
        
        repeat (10) begin
            iact_in_0 = $random & 8'hFF;
            iact_in_1 = $random & 8'hFF;
            iact_in_2 = $random & 8'hFF;
            iact_in_3 = $random & 8'hFF;
            
            psum_in_0 = 0;
            psum_in_1 = 0;
            psum_in_2 = 0;
            psum_in_3 = 0;
            
            #10; // Wait for one clock cycle
            
            $display("Cycle: %0d", $time/10);
            $display("Activation inputs: %d, %d, %d, %d", 
                     iact_in_0, iact_in_1, iact_in_2, iact_in_3);
            $display("Partial sum outputs: %d, %d, %d, %d", 
                     psum_out_0, psum_out_1, psum_out_2, psum_out_3);
        end
        
        // Test 2: Test clock gating functionality
        $display("\nTest 2: Test clock gating functionality");
        
        // Reset values for clarity
        #20;
        rst = 1;
        #20;
        rst = 0;
        #10;
        
        // Set known values for weights
        weight_in_0 = 8'd5; weight_in_1 = 8'd6; weight_in_2 = 8'd7; weight_in_3 = 8'd8;
        
        // Apply input values
        iact_in_0 = 8'd10; iact_in_1 = 8'd11; iact_in_2 = 8'd12; iact_in_3 = 8'd13;
        psum_in_0 = 0; psum_in_1 = 0; psum_in_2 = 0; psum_in_3 = 0;
        
        // Let values propagate for a few cycles
        #30;
        
        // Capture values before gating
        $display("Values before gating:");
        $display("PE(0,0) - psum_reg: %d, delta_reg: %d", 
                 dut.pe_0_0.psum_reg, dut.pe_0_0.delta_reg);
        $display("PE(1,1) - psum_reg: %d, delta_reg: %d", 
                 dut.pe_1_1.psum_reg, dut.pe_1_1.delta_reg);
        
        // Disable clock gating for partial sum registers
        clk_gate_en = 0;
        $display("\nClock gating disabled");
        
        // Apply new values that should NOT update partial sum registers
        iact_in_0 = 8'd20; iact_in_1 = 8'd21; iact_in_2 = 8'd22; iact_in_3 = 8'd23;
        
        // Let a few cycles pass with gating disabled
        #30;
        
        // Check that partial sum registers haven't changed
        $display("Values after gating:");
        $display("PE(0,0) - psum_reg: %d, delta_reg: %d", 
                 dut.pe_0_0.psum_reg, dut.pe_0_0.delta_reg);
        $display("PE(1,1) - psum_reg: %d, delta_reg: %d", 
                 dut.pe_1_1.psum_reg, dut.pe_1_1.delta_reg);
        
        // Re-enable clock gating to verify registers start updating again
        clk_gate_en = 1;
        $display("\nClock gating re-enabled");
        
        // Let values propagate again
        #30;
        
        // Check that partial sum registers have now updated
        $display("Values after re-enabling gating:");
        $display("PE(0,0) - psum_reg: %d, delta_reg: %d", 
                 dut.pe_0_0.psum_reg, dut.pe_0_0.delta_reg);
        $display("PE(1,1) - psum_reg: %d, delta_reg: %d", 
                 dut.pe_1_1.psum_reg, dut.pe_1_1.delta_reg);
        
        // Test 3: Timing error detection (Razor flip-flop functionality)
        $display("\nTest 3: Timing error detection simulation");
        
        // Reset values
        #20;
        rst = 1;
        #20;
        rst = 0;
        clk_gate_en = 1;
        #10;
        
        // Set known values
        weight_in_0 = 8'd1; weight_in_1 = 8'd1; weight_in_2 = 8'd1; weight_in_3 = 8'd1;
        iact_in_0 = 8'd1; iact_in_1 = 8'd1; iact_in_2 = 8'd1; iact_in_3 = 8'd1;
        psum_in_0 = 0; psum_in_1 = 0; psum_in_2 = 0; psum_in_3 = 0;
        
        // Let values propagate
        #30;
        
        // Artificially force a timing error condition by directly modifying registers
        // (This simulates what would happen with a timing error)
        force dut.pe_0_0.psum_reg = 24'd100;  // Different from delta_reg
        force dut.pe_0_0.delta_reg = 24'd200;
        
        #10;
        
        // Check comparator output and bypass path
        $display("Simulated timing error condition:");
        $display("PE(0,0) - psum_reg: %d, delta_reg: %d", 
                 dut.pe_0_0.psum_reg, dut.pe_0_0.delta_reg);
        $display("PE(0,0) - comp_result: %d", dut.pe_0_0.comp_result);
        $display("PE(0,0) - psum_out: %d (should be delta_reg value if bypass active)", 
                 dut.pe_0_0.psum_out);
        
        // Release the forced values
        release dut.pe_0_0.psum_reg;
        release dut.pe_0_0.delta_reg;
        
        #50;
        $finish;
    end
endmodule