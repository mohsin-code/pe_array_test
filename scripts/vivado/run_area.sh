#!/bin/sh
# Area table: one out-of-context Vivado synthesis per design (about 1 min each).
#   sh scripts/vivado/run_area.sh            (from the repo root, Git Bash)
# tdf_array_controller_*: REGISTER_OUTPUTS=1 (default); *_comb: REGISTER_OUTPUTS=0 (combinational decode); *_noobserve: OBSERVE_LAST_ROW=0 (no capture-edge sample).
# *_nofault: stuck-at fault ports tied to 0 (scripts/vivado/area_wrappers.v), as in silicon.
# Writes analysis/area.txt. Vivado scratch files go to analysis/vivado_tmp/.
repo=$(pwd)
out=$repo/analysis/area.txt
mkdir -p analysis/vivado_tmp
printf "%-34s %8s %8s %8s\n" design LUT FF DSP > "$out"
run() { (cd analysis/vivado_tmp && vivado -mode batch -nojournal -nolog -source "$repo/scripts/vivado/area.tcl" -tclargs "$repo" "$out" "$@" > "$2.log" 2>&1 || echo "FAILED: $2" >> "$out"); }
run pe "pe_one_PE"
run pe_array "pe_array_4x4" ROWS 4 COLS 4
run pe_array "pe_array_8x8" ROWS 8 COLS 8
run pe_nofault "pe_one_PE_nofault"
run pe_array_nofault "pe_array_4x4_nofault" ROWS 4 COLS 4
run pe_array_nofault "pe_array_8x8_nofault" ROWS 8 COLS 8
run test_controller "stuck-at_test_controller_4x4" ROWS 4 COLS 4
run test_controller "stuck-at_test_controller_8x8" ROWS 8 COLS 8
run tdf_controller "tdf_controller_2x2_reference"
run tdf_array_controller "tdf_array_controller_2x2" ROWS 2 COLS 2
run tdf_array_controller "tdf_array_controller_2x2_comb" ROWS 2 COLS 2 REGISTER_OUTPUTS 0
run tdf_array_controller "tdf_array_controller_4x4" ROWS 4 COLS 4
run tdf_array_controller "tdf_array_controller_4x4_comb" ROWS 4 COLS 4 REGISTER_OUTPUTS 0
run tdf_array_controller "tdf_array_controller_4x4_noobserve" ROWS 4 COLS 4 OBSERVE_LAST_ROW 0
run tdf_array_controller "tdf_array_controller_8x8" ROWS 8 COLS 8
run tdf_array_controller "tdf_array_controller_8x8_comb" ROWS 8 COLS 8 REGISTER_OUTPUTS 0
run tdf_array_controller "tdf_array_controller_8x8_noobserve" ROWS 8 COLS 8 OBSERVE_LAST_ROW 0
run tdf_array_controller "tdf_array_controller_16x16" ROWS 16 COLS 16
run tdf_array_controller "tdf_array_controller_16x16_comb" ROWS 16 COLS 16 REGISTER_OUTPUTS 0
run tdf_array_controller "tdf_array_controller_32x24" ROWS 32 COLS 24
run tdf_array_controller "tdf_array_controller_32x24_comb" ROWS 32 COLS 24 REGISTER_OUTPUTS 0
cat "$out"
