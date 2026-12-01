# Out-of-context synthesis of one design for area measurement (no optimisation work).
#   vivado -mode batch -source scripts/vivado/area.tcl -tclargs <repo_root> <out_file> <top> <label> [NAME VALUE ...]
# Generics are passed as separate NAME VALUE words: vivado.bat on Windows splits NAME=VALUE at "=".
# Appends "label LUT FF DSP" to <out_file>. scripts/vivado/run_area.sh runs the whole table.
# Artix-7 xc7a100t is used only as a common LUT/FF yardstick.

set repo  [lindex $argv 0]
set out   [lindex $argv 1]
set top   [lindex $argv 2]
set label [lindex $argv 3]
set part  xc7a100tcsg324-1

set gargs {}
foreach {name value} [lrange $argv 4 end] { lappend gargs -generic $name=$value }

read_verilog [list \
    $repo/rtl/common/clock_gate.v $repo/rtl/common/lfsr_pattern_gen.v $repo/rtl/common/misr.v \
    $repo/rtl/verification/tdf_node.v $repo/rtl/pe/pe.v $repo/rtl/array/pe_array.v \
    $repo/rtl/controllers/test_controller.v $repo/rtl/controllers/tdf_controller.v \
    $repo/rtl/controllers/tdf_array_controller.v $repo/scripts/vivado/area_wrappers.v]
synth_design -top $top -part $part -mode out_of_context -include_dirs $repo/rtl/packages {*}$gargs

set util [report_utilization -return_string]
puts $util
regexp {Slice LUTs\*?\s*\|\s*(\d+)} $util -> luts
regexp {Slice Registers\s*\|\s*(\d+)} $util -> ffs
if {![regexp {\|\s*DSPs\s*\|\s*(\d+)} $util -> dsps]} { error "DSP row not found in utilization report" }
set fh [open $out a]
puts $fh [format "%-34s %8s %8s %8s" $label $luts $ffs $dsps]
close $fh
