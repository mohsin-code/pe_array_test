# Logic depth of the TDF array controller's outputs, from its state registers.
#   vivado -mode batch -source scripts/vivado/launch_timing.tcl -tclargs <repo_root> <out_file> <rows> <cols> [register_outputs]
# Out-of-context synthesis estimate with a 10 ns clock and no placement: it gives logic levels
# and an unplaced delay estimate, not silicon timing. The PE array and the clock gates are absent,
# so output fanout loads are those of the ports only.

set repo [lindex $argv 0]
set out  [lindex $argv 1]
set rows [lindex $argv 2]
set cols [lindex $argv 3]
set top  tdf_array_controller
set register_outputs [expr {[llength $argv] > 4 ? [lindex $argv 4] : 1}]

read_verilog [list $repo/rtl/common/lfsr_pattern_gen.v $repo/rtl/common/misr.v \
    $repo/rtl/controllers/tdf_array_controller.v]
synth_design -top $top -part xc7a100tcsg324-1 -mode out_of_context -include_dirs $repo/rtl/packages \
    -generic ROWS=$rows -generic COLS=$cols -generic REGISTER_OUTPUTS=$register_outputs
create_clock -period 10.0 [get_ports clk]
set_output_delay 0 -clock [get_clocks clk] [all_outputs]

set fh [open $out a]
puts $fh "=== $top ${rows}x${cols} REGISTER_OUTPUTS=$register_outputs ==="
foreach {group pattern} {
    psum_delta_bus {psum_in* delta_in*}
    act_bus        {act_in*}
    weight_bus     {weight_in*}
    clock_enables  {main_en psum_en wt_en}
    fast_request   {fast_clock_request}
} {
    set ports [get_ports $pattern]
    set rpt [report_timing -from [all_registers -clock [get_clocks clk]] -to $ports -max_paths 1 -return_string]
    set levels "?"; set delay "?"; set start "?"
    regexp {Logic Levels:\s+(\d+)} $rpt -> levels
    regexp {Data Path Delay:\s+([0-9.]+)ns} $rpt -> delay
    regexp {Source:\s+(\S+)} $rpt -> start
    puts $fh [format "%-16s logic levels %-3s data path %-7s ns  from %s" $group $levels $delay $start]
}
set rpt [report_timing -from [all_registers -clock [get_clocks clk]] -to [all_registers -clock [get_clocks clk]] -max_paths 1 -return_string]
set levels "?"; set delay "?"; set start "?"; set endp "?"
regexp {Logic Levels:\s+(\d+)} $rpt -> levels
regexp {Data Path Delay:\s+([0-9.]+)ns} $rpt -> delay
regexp {Source:\s+(\S+)} $rpt -> start
regexp {Destination:\s+(\S+)} $rpt -> endp
puts $fh [format "%-16s logic levels %-3s data path %-7s ns  from %s to %s" reg_to_reg $levels $delay $start $endp]
puts $fh "state register cells: [llength [get_cells -hier -filter {NAME =~ state_reg*}]] (4 = binary kept; more = re-encoded)"
close $fh
