// Systolic Array Module for Low-Power AI Accelerator
// Based on the paper "A New Zero-Overhead Test Method for Low-Power AI Accelerators"

module systolic_array #(
    parameter M = 4,
    parameter N = 4
)(
    input clk, rst, psum_rst,
    
    input [7:0] weight_in [0:M-1],
    input [7:0] iact_in [0:N-1],
    input [23:0] psum_in [0:M-1],
    
    output [7:0] weight_out [0:M-1],
    output [7:0] iact_out [0:N-1],
    output [23:0] psum_out [0:M-1],
    
    output [23:0] delta_out [0:M-1][0:N-1]
);
    wire [7:0] weight_connections [0:M-1][0:N];
    wire [7:0] activation_connections [0:M][0:N-1];
    wire [23:0] partial_sum_connections [0:M][0:N-1];
    
    // Map input ports to the first column of connections
    genvar i, j;
    generate
        for (i = 0; i < M; i = i + 1) begin: weight_input_map
            assign weight_connections[i][0] = weight_in[i];
        end
        
        for (j = 0; j < N; j = j + 1) begin: activation_input_map
            assign activation_connections[0][j] = activation_in[j];
        end
        
        for (i = 0; i < M; i = i + 1) begin: partial_sum_input_map
            assign partial_sum_connections[i][0] = partial_sum_in[i];
        end
    endgenerate
    
    // Instantiate PE array (M x N)
    generate
        for (i = 0; i < M; i = i + 1) begin: pe_row
            for (j = 0; j < N; j = j + 1) begin: pe_col
                pe pe_inst (
                    .clk(clk),
                    .reset(reset),
                    .partial_sum_reset(partial_sum_reset),
                    
                    // Inputs
                    .weight_in(weight_connections[i][j]),
                    .activation_in(activation_connections[i][j]),
                    .partial_sum_in(partial_sum_connections[i][j]),
                    
                    // Outputs
                    .weight_out(weight_connections[i][j+1]),
                    .activation_out(activation_connections[i+1][j]),
                    .partial_sum_out(partial_sum_connections[i+1][j]),
                    
                    // Test output
                    .delta_out(delta_out[i][j])
                );
            end
        end
    endgenerate
    
    // Map the output ports from the last column/row of connections
    generate
        for (i = 0; i < M; i = i + 1) begin: weight_output_map
            assign weight_out[i] = weight_connections[i][N];
        end
        
        for (j = 0; j < N; j = j + 1) begin: activation_output_map
            assign activation_out[j] = activation_connections[M][j];
        end
        
        for (i = 0; i < M; i = i + 1) begin: partial_sum_output_map
            assign partial_sum_out[i] = partial_sum_connections[i][N-1];
        end
    endgenerate

endmodule