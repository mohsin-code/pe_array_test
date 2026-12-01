@echo off
rem Full BIST regression. Run from the repo root in cmd:  scripts\run_regression.bat
rem Needs Questa on PATH (vsim/vlog/vlib) and Python 3.
rem   set QUESTA_BIN=C:\intelFPGA_pro\21.1\questa_fe\win64   (optional, prepended to PATH)
setlocal
if defined QUESTA_BIN set PATH=%QUESTA_BIN%;%PATH%
if not exist waveforms mkdir waveforms
set FAIL=0
set RUN=vsim -c -quiet -work work
set G=data\bist
set RANDOM_INIT=
set TDF_INJECT=

echo === golden models ===
for %%S in ("4 4" "2 3" "3 5" "8 8") do for /f "tokens=1,2" %%A in (%%S) do python tests\bist_model.py %%A %%B 16 || set FAIL=1
python tests\tdf_model.py 64 1 3 || set FAIL=1
python tests\tdf_model.py 64 4 0 || set FAIL=1
for %%S in ("2 2" "2 4" "4 2" "4 4" "3 5" "5 3" "2 8" "8 2" "8 8") do for /f "tokens=1,2" %%A in (%%S) do python tests\tdf_array_model.py %%A %%B 64 4 0 || set FAIL=1
python tests\tdf_array_model.py 4 4 64 1 3 || set FAIL=1

echo === compile (normal init) ===
vsim -c -quiet -do "do scripts/questa/build_sim_lib.do; quit -f" > waveforms\build.log 2>&1
findstr /C:"Errors: 0" waveforms\build.log >nul || (echo COMPILE FAILED, see waveforms\build.log & exit /b 1)

echo === unit tests ===
%RUN% tb_clock_gate -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_pe -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_lfsr_misr +PATTERNS=%G%\patterns_P16.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"

echo === array functional (normal mode), several sizes ===
%RUN% tb_pe_array_functional -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_pe_array_functional -gROWS=3 -gCOLS=5 -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_pe_array_functional -gROWS=8 -gCOLS=2 -do "run -all; quit -f" | findstr /R "PASS FAIL"

echo === BIST vs golden model, several sizes ===
%RUN% tb_bist +GOLDEN=%G%\golden_R4_C4_P16.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_bist -gROWS=2 -gCOLS=3 +GOLDEN=%G%\golden_R2_C3_P16.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_bist -gROWS=3 -gCOLS=5 +GOLDEN=%G%\golden_R3_C5_P16.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_bist -gROWS=8 -gCOLS=8 +GOLDEN=%G%\golden_R8_C8_P16.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"

echo === stuck-at fault campaign ===
%RUN% tb_fault_campaign +GOLDEN=%G%\golden_R4_C4_P16.txt -do "run -all; quit -f" | findstr /R "node TOTAL PASS FAIL UNDETECTED"
%RUN% tb_fault_campaign -gROWS=3 -gCOLS=5 +GOLDEN=%G%\golden_R3_C5_P16.txt -do "run -all; quit -f" | findstr /R "node TOTAL PASS FAIL UNDETECTED"

echo === BIST from random power-up state ===
set RANDOM_INIT=1
vsim -c -quiet -do "do scripts/questa/build_sim_lib.do; quit -f" > waveforms\build_rand.log 2>&1
%RUN% tb_bist +GOLDEN=%G%\golden_R4_C4_P16.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_bist -gROWS=8 -gCOLS=8 +GOLDEN=%G%\golden_R8_C8_P16.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
set RANDOM_INIT=

echo === transition-delay build (TDF_INJECT) ===
set TDF_INJECT=1
vsim -c -quiet -do "do scripts/questa/build_sim_lib.do; quit -f" > waveforms\build_tdf.log 2>&1
findstr /C:"Errors: 0" waveforms\build_tdf.log >nul || (echo TDF COMPILE FAILED, see waveforms\build_tdf.log & exit /b 1)
%RUN% tb_tdf_node -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_tdf_cell +GOLDEN=%G%\tdf_golden_N64_PH1_F3.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_tdf_cell -gNUM_PHASES=4 -gFIRST_PHASE=0 +GOLDEN=%G%\tdf_golden_N64_PH4_F0.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_tdf_campaign +GOLDEN=%G%\tdf_golden_N64_PH1_F3.txt -do "run -all; quit -f" | findstr /R "class target upper TOTAL PASS FAIL UNDETECTED"
echo --- timing control: launch-to-capture 20 ns, longer than the 15 ns fault delay: nothing may be detected ---
%RUN% tb_tdf_campaign -gFAST_PERIOD_NS=20 -gEXPECT_NO_DETECTION=1 +GOLDEN=%G%\tdf_golden_N64_PH1_F3.txt -do "run -all; quit -f" | findstr /R "TOTAL PASS FAIL"
echo --- generalized array TDF: 2x2 must equal the 2x2 reference signature ---
%RUN% tb_tdf_array -gROWS=2 -gCOLS=2 +GOLDEN=%G%\tdfa_golden_R2_C2_N64_PH4_F0.txt +REFERENCE=%G%\tdf_golden_N64_PH4_F0.txt -do "run -all; quit -f" | findstr /R "reference PASS FAIL"
for %%S in ("2 4" "4 2" "4 4" "3 5" "5 3" "2 8" "8 2" "8 8") do for /f "tokens=1,2" %%A in (%%S) do %RUN% tb_tdf_array -gROWS=%%A -gCOLS=%%B +GOLDEN=%G%\tdfa_golden_R%%A_C%%B_N64_PH4_F0.txt -do "run -all; quit -f" | findstr /R "toggle PASS FAIL"
%RUN% tb_tdf_array -gROWS=4 -gCOLS=4 -gLOW_POWER_MASK=0 +GOLDEN=%G%\tdfa_golden_R4_C4_N64_PH4_F0.txt -do "run -all; quit -f" | findstr /R "toggle PASS FAIL"
%RUN% tb_tdf_array_campaign -gROWS=4 -gCOLS=4 -gSITE_ROW=1 -gSITE_COL=1 -gALL_PHASES=1 +GOLDEN=%G%\tdfa_golden_R4_C4_N64_PH4_F0.txt -do "run -all; quit -f" | findstr /R "TOTAL PASS FAIL UNDETECTED"
%RUN% tb_tdf_array_campaign -gROWS=4 -gCOLS=4 -gSITE_ROW=1 -gSITE_COL=1 -gFAST_PERIOD_NS=20 -gEXPECT_NO_DETECTION=1 +GOLDEN=%G%\tdfa_golden_R4_C4_N64_PH1_F3.txt -do "run -all; quit -f" | findstr /R "TOTAL PASS FAIL"
echo --- stuck-at and normal mode in the TDF build: signatures must be unchanged ---
%RUN% tb_pe -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_pe_array_functional -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_bist +GOLDEN=%G%\golden_R4_C4_P16.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_bist -gROWS=8 -gCOLS=8 +GOLDEN=%G%\golden_R8_C8_P16.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_fault_campaign +GOLDEN=%G%\golden_R4_C4_P16.txt -do "run -all; quit -f" | findstr /R "TOTAL PASS FAIL"
echo --- TDF test from random power-up state ---
set RANDOM_INIT=1
vsim -c -quiet -do "do scripts/questa/build_sim_lib.do; quit -f" > waveforms\build_tdf_rand.log 2>&1
%RUN% tb_tdf_cell +GOLDEN=%G%\tdf_golden_N64_PH1_F3.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_tdf_cell -gNUM_PHASES=4 -gFIRST_PHASE=0 +GOLDEN=%G%\tdf_golden_N64_PH4_F0.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_tdf_array -gROWS=4 -gCOLS=4 +GOLDEN=%G%\tdfa_golden_R4_C4_N64_PH4_F0.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
%RUN% tb_tdf_array -gROWS=3 -gCOLS=5 +GOLDEN=%G%\tdfa_golden_R3_C5_N64_PH4_F0.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
set RANDOM_INIT=
set TDF_INJECT=

echo === restore normal build ===
vsim -c -quiet -do "do scripts/questa/build_sim_lib.do; quit -f" > waveforms\build.log 2>&1

echo === done: every line above should read PASS ===
endlocal
