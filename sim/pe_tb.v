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
    
    pe uut (
        .clk(clk),
        .gated_clk(gated_clk),
        .rst(rst),
        .weight_in(weight_in),
        .iact_in(iact_in),
        .psum_in(psum_in),
        .weight_out(weight_out),
        .iact_out(iact_out),
        .psum_out(psum_out),
        .delta_out(delta_out)
    );
    
    always #5 clk = ~clk;
    always #10 gated_clk = ~gated_clk;
    
    initial begin
        clk = 0;
        gated_clk = 0;
        rst = 1;
        weight_in = 8'b0;
        iact_in = 8'b0;
        psum_in = 24'b0;
        
        #10 rst = 0;
        
        // Test case 1: Apply some random values
        #10 weight_in = 8'h12;
        iact_in = 8'h34;
        psum_in = 24'h000001;
        if (psum_out == 24'h000001 && delta_out == 24'h000000) begin
            $display("Test case 1: PASSED");
        end else begin
            $display("Test case 1: FAILED");
        end
        $display("Time: %0t | weight_in: %h | iact_in: %h | psum_in: %h | psum_out: %h | delta_out: %h", $time, weight_in, iact_in, psum_in, psum_out, delta_out);

        // Test case 2: Apply another set of values
        #20 weight_in = 8'hFF;
        iact_in = 8'h01;
        psum_in = 24'hFFFFFF;
        if (psum_out == 24'h0003a7 && delta_out == 24'h0003a9) begin
            $display("Test case 2: PASSED");
        end else begin
            $display("Test case 2: FAILED");
        end
        $display("Time: %0t | weight_in: %h | iact_in: %h | psum_in: %h | psum_out: %h | delta_out: %h", $time, weight_in, iact_in, psum_in, psum_out, delta_out);

        // Test case 3: Apply reset again to check the behavior
        #30 rst = 1;
        #10 rst = 0;
        if (psum_out == 24'h000000 && delta_out == 24'h000000) begin
            $display("Test case 3: PASSED");
        end else begin
            $display("Test case 3: FAILED");
        end
        $display("Time: %0t | weight_in: %h | iact_in: %h | psum_in: %h | psum_out: %h | delta_out: %h", $time, weight_in, iact_in, psum_in, psum_out, delta_out);

        // Test case 4: Check if the delta value is set correctly
        #20 weight_in = 8'h05;
        iact_in = 8'h03;
        psum_in = 24'h100000;
        if (psum_out == 24'h1000FF && delta_out == 24'h0000FE) begin
            $display("Test case 4: PASSED");
        end else begin
            $display("Test case 4: FAILED");
        end
        $display("Time: %0t | weight_in: %h | iact_in: %h | psum_in: %h | psum_out: %h | delta_out: %h", $time, weight_in, iact_in, psum_in, psum_out, delta_out);
        
        // Test case 5: Check behavior with a larger value for psum_in
        #20 weight_in = 8'h20;
        iact_in = 8'h30;
        psum_in = 24'h200000;
        if (psum_out == 24'h20000F && delta_out == 24'h10000F) begin
            $display("Test case 5: PASSED");
        end else begin
            $display("Test case 5: FAILED");
        end
        $display("Time: %0t | weight_in: %h | iact_in: %h | psum_in: %h | psum_out: %h | delta_out: %h", $time, weight_in, iact_in, psum_in, psum_out, delta_out);

        #100 $finish;
    end
endmodule
