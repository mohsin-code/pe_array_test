# Compile all RTL and testbenches into library "work" (run from the repo root).
#   batch:  vsim -c -do "do scripts/questa/build_sim_lib.do; quit -f"
# Optional env vars (cmd: set NAME=1), each rebuilds "work"; unset and rebuild to go back:
#   RANDOM_INIT  start every PE register from random values
#   TDF_INJECT   enable the transition-delay fault model (rtl/verification/tdf_node.v)

set defs {}
if {[info exists ::env(RANDOM_INIT)]} { lappend defs +define+RANDOM_INIT }
if {[info exists ::env(TDF_INJECT)]}  { lappend defs +define+TDF_INJECT }

if {[file exists work]} { vdel -lib work -all }
vlib work

set rtl [concat \
    [lsort [glob rtl/common/*.v]] rtl/verification/tdf_node.v \
    rtl/pe/pe.v rtl/array/pe_array.v \
    rtl/controllers/test_controller.v rtl/controllers/tdf_controller.v rtl/controllers/tdf_array_controller.v \
    rtl/top/pe_array_bist_top.v rtl/top/pe_tdf_cell_top.v rtl/top/pe_tdf_array_top.v]
set tbs [lsort [glob sim/tb_*.v]]

vlog -work work -timescale 1ns/1ps +incdir+rtl/packages {*}$defs {*}$rtl {*}$tbs
