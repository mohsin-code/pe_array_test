# Reference PE datapath depths for the row-0 launch comparison (interior-row paths).
#   vivado -mode batch -source scripts/vivado/pe_timing.tcl -tclargs <repo_root> <out_file>
# One PE with the stuck-at fault ports tied to 0 (area_wrappers.v), 10 ns on all three clocks.
# Out-of-context FPGA synthesis estimate, no placement: logic levels and unplaced delay only.
# Paths into the registers:
#   upstream  : psum_in / delta_in ports (the upper PE's register, or the controller) -> psum_reg / delta_reg
#   product   : act_reg -> multiplier -> adder -> mux -> psum_reg / delta_reg (the target's own launch)

set repo [lindex $argv 0]
set out  [lindex $argv 1]

read_verilog [list $repo/rtl/verification/tdf_node.v $repo/rtl/pe/pe.v $repo/scripts/vivado/area_wrappers.v]
synth_design -top pe_nofault -part xc7a100tcsg324-1 -mode out_of_context -include_dirs $repo/rtl/packages
foreach clock_port {wt_clk main_clk psum_clk} { create_clock -period 10.0 -name $clock_port [get_ports $clock_port] }
set_input_delay 0 -clock [get_clocks main_clk] [get_ports {psum_in* delta_in* act_in* weight_in*}]

set fh [open $out a]
puts $fh "=== pe_nofault ==="
set act_regs  [get_cells -hier -filter {NAME =~ *act_reg_reg*}]
set psum_regs [get_cells -hier -filter {NAME =~ *psum_reg_reg*}]
set delta_regs [get_cells -hier -filter {NAME =~ *delta_reg_reg*}]
foreach {label from_objs} [list upstream_ports [get_ports {psum_in* delta_in*}] product_from_act_reg $act_regs] {
    set rpt [report_timing -from $from_objs -to [concat $psum_regs $delta_regs] -max_paths 1 -return_string]
    set levels "?"; set delay "?"; set start "?"; set endp "?"
    regexp {Logic Levels:\s+(\d+)} $rpt -> levels
    regexp {Data Path Delay:\s+([0-9.]+)ns} $rpt -> delay
    regexp {Source:\s+(\S+)} $rpt -> start
    regexp {Destination:\s+(\S+)} $rpt -> endp
    puts $fh [format "%-20s logic levels %-3s data path %-7s ns  %s -> %s" $label $levels $delay $start $endp]
}
close $fh
