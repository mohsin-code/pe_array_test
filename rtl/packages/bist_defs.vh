// Shared constants for the PE-array functional-path BIST.
`ifndef BIST_DEFS_VH
`define BIST_DEFS_VH

// Fault-injection node selectors (simulation only, see pe.v)
`define FAULT_NODE_WEIGHT_REG  4'd0
`define FAULT_NODE_ACT_REG     4'd1
`define FAULT_NODE_PSUM_REG    4'd2
`define FAULT_NODE_DELTA_REG   4'd3
`define FAULT_NODE_PRODUCT     4'd4
`define FAULT_NODE_ADDER       4'd5
`define FAULT_NODE_COMPARATOR  4'd6
`define FAULT_NODE_MUX_OUT     4'd7
`define FAULT_NODE_COUNT       8

// Test controller states
`define BIST_S_IDLE       4'd0
`define BIST_S_LOAD_PAT   4'd1
`define BIST_S_ZERO_W1    4'd2
`define BIST_S_SHIFT_PD   4'd3
`define BIST_S_SHIFT_D    4'd4
`define BIST_S_LOAD_W     4'd5
`define BIST_S_CAPTURE    4'd6
`define BIST_S_ZERO_W2    4'd7
`define BIST_S_SHIFT_OUT  4'd8
`define BIST_S_DONE       4'd9

`endif
