# Compile all RTL and testbenches into library "work" (run from the repo root).
#   batch:  vsim -c -do "do scripts/questa/build_sim_lib.do; quit -f"
# Set the RANDOM_INIT env var (cmd: set RANDOM_INIT=1) to start every PE register
# from random values. This rebuilds "work"; unset it and rebuild to go back.

set defs {}
if {[info exists ::env(RANDOM_INIT)]} { set defs +define+RANDOM_INIT }

if {[file exists work]} { vdel -lib work -all }
vlib work

set rtl [concat     [lsort [glob rtl/common/*.v]]     rtl/pe/pe.v rtl/array/pe_array.v     rtl/controllers/test_controller.v rtl/top/pe_array_bist_top.v]
set tbs [lsort [glob sim/tb_*.v]]

vlog -work work +incdir+rtl/packages {*}$defs {*}$rtl {*}$tbs
