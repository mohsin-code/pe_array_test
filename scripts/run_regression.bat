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

echo === golden models ===
for %%S in ("4 4" "2 3" "3 5" "8 8") do for /f "tokens=1,2" %%A in (%%S) do python tests\bist_model.py %%A %%B 16 || set FAIL=1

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
vsim -c -quiet -work work tb_bist +GOLDEN=%G%\golden_R4_C4_P16.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"
vsim -c -quiet -work work tb_bist -gROWS=8 -gCOLS=8 +GOLDEN=%G%\golden_R8_C8_P16.txt -do "run -all; quit -f" | findstr /R "PASS FAIL"

set RANDOM_INIT=
vsim -c -quiet -do "do scripts/questa/build_sim_lib.do; quit -f" > waveformsbuild.log 2>&1

echo === done: every line above should read PASS ===
endlocal
