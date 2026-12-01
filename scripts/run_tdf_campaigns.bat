@echo off
rem Full transition-delay fault campaign sweep for the generalized array (about 25 min), with the default
rem capture-edge sample of the last row (OBSERVE_LAST_ROW=1).
rem Per-capture attribution records: waveforms\tdf_records_R<rows>_C<cols>_S<row>_<col>.csv
rem Run from the repo root after a TDF_INJECT build:
rem   set TDF_INJECT=1
rem   vsim -c -do "do scripts/questa/build_sim_lib.do; quit -f"
rem   scripts\run_tdf_campaigns.bat > waveforms\tdf_array_campaign.log
setlocal
if defined QUESTA_BIN set PATH=%QUESTA_BIN%;%PATH%
set G=data\bist
python tests\tdf_array_model.py 4 4 64 4 0
python tests\tdf_array_model.py 4 4 64 4 0 data\bist 1
python tests\tdf_array_model.py 3 5 64 4 0
python tests\tdf_array_model.py 3 5 64 4 0 data\bist 1
python tests\tdf_array_model.py 4 4 64 1 3
python tests\tdf_array_model.py 4 4 64 1 3 data\bist 1
for %%S in ("4 4 0 0" "4 4 0 1" "4 4 1 1" "4 4 3 3" "4 4 3 0" "3 5 0 0" "3 5 0 1" "3 5 1 1" "3 5 2 4" "3 5 2 0") do for /f "tokens=1-4" %%A in (%%S) do vsim -c -quiet -work work tb_tdf_array_campaign -gROWS=%%A -gCOLS=%%B -gSITE_ROW=%%C -gSITE_COL=%%D -gALL_PHASES=1 +GOLDEN=%G%\tdfa_golden_R%%A_C%%B_N64_PH4_F0_O1.txt +RECORD=waveforms\tdf_records_R%%A_C%%B_S%%C_%%D.csv -do "run -all; quit -f" | findstr /R "class target upper own TOTAL PASS FAIL UNDETECTED attribution glitch"
echo --- timing control ---
vsim -c -quiet -work work tb_tdf_array_campaign -gROWS=4 -gCOLS=4 -gSITE_ROW=1 -gSITE_COL=1 -gFAST_PERIOD_NS=20 -gEXPECT_NO_DETECTION=1 +GOLDEN=%G%\tdfa_golden_R4_C4_N64_PH1_F3_O1.txt -do "run -all; quit -f" | findstr /R "TOTAL PASS FAIL"
endlocal
