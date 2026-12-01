@echo off
rem Parameter-check regression: every illegal configuration must stop at elaboration
rem with the named check; every legal one must still load.
rem Run from the repo root after a build:  scripts\run_param_checks.bat
setlocal
if defined QUESTA_BIN set PATH=%QUESTA_BIN%;%PATH%
if not exist waveforms mkdir waveforms
set FAIL=0

echo === illegal configurations must be rejected ===
call :expect_error tdf_array_controller "-gFIRST_PHASE=4" first_phase_must_be_0_to_3
call :expect_error tdf_array_controller "-gFIRST_PHASE=-1" first_phase_must_be_0_to_3
call :expect_error tdf_array_controller "-gNUM_PHASES=0" num_phases_must_be_1_to_4
call :expect_error tdf_array_controller "-gNUM_PHASES=5" num_phases_must_be_1_to_4
call :expect_error tdf_array_controller "-gFIRST_PHASE=3 -gNUM_PHASES=4" first_phase_plus_num_phases_exceeds_4
call :expect_error tdf_array_controller "-gFIRST_PHASE=2 -gNUM_PHASES=3" first_phase_plus_num_phases_exceeds_4
call :expect_error tdf_array_controller "-gROWS=0" rows_and_cols_must_be_at_least_1
call :expect_error tdf_array_controller "-gCOLS=0" rows_and_cols_must_be_at_least_1
call :expect_error tdf_array_controller "-gNUM_PATTERNS=1" num_patterns_must_be_2_to_65536
call :expect_error tdf_array_controller "-gNUM_PATTERNS=65537" num_patterns_must_be_2_to_65536
call :expect_error tdf_array_controller "-gPSUM_WIDTH=16" misr_width_must_be_48_psum_width_24
call :expect_error tdf_array_controller "-gACT_WIDTH=17" pattern_fields_exceed_64_bit_lfsr_word
call :expect_error tdf_array_controller "-gLOW_POWER_MASK=2" low_power_mask_must_be_0_or_1
call :expect_error tdf_array_controller "-gCOLS=25" cols_too_many_for_misr_fold_rotation
call :expect_error tdf_array_controller "-gREGISTER_OUTPUTS=2" register_outputs_must_be_0_or_1
call :expect_error pe_tdf_array_top "-gREGISTER_OUTPUTS=-1" register_outputs_must_be_0_or_1
call :expect_error tdf_array_controller "-gOBSERVE_LAST_ROW=2" observe_last_row_must_be_0_or_1
call :expect_error tdf_array_controller "-gALLOW_WIDE_COLS=2" allow_wide_cols_must_be_0_or_1
call :expect_error pe_tdf_array_top "-gCOLS=25" cols_too_many_for_misr_fold_rotation
call :expect_error test_controller "-gCOLS=25" cols_too_many_for_misr_fold_rotation
call :expect_error test_controller "-gALLOW_WIDE_COLS=2" allow_wide_cols_must_be_0_or_1
call :expect_error pe_array_bist_top "-gCOLS=48" cols_too_many_for_misr_fold_rotation
call :expect_error tdf_controller "-gFIRST_PHASE=4" first_phase_must_be_0_to_3
call :expect_error tdf_controller "-gNUM_PHASES=0" num_phases_must_be_1_to_4
call :expect_error tdf_controller "-gNUM_PHASES=2" first_phase_plus_num_phases_exceeds_4
call :expect_error tdf_controller "-gNUM_PATTERNS=1" num_patterns_must_be_2_to_65536
call :expect_error tdf_controller "-gPSUM_WIDTH=16" misr_width_must_be_48_psum_width_24
call :expect_error pe_tdf_array_top "-gFIRST_PHASE=3 -gNUM_PHASES=4" first_phase_plus_num_phases_exceeds_4
call :expect_error tb_tdf_array "-gCOLS=25" cols_too_many_for_misr_fold_rotation

echo === legal configurations must still load ===
call :expect_load tdf_array_controller ""
call :expect_load tdf_array_controller "-gROWS=1 -gCOLS=24"
call :expect_load tdf_array_controller "-gROWS=32 -gCOLS=24"
call :expect_load tdf_array_controller "-gFIRST_PHASE=3 -gNUM_PHASES=1"
call :expect_load tdf_array_controller "-gNUM_PATTERNS=2 -gLOW_POWER_MASK=0"
call :expect_load tdf_array_controller "-gREGISTER_OUTPUTS=0"
call :expect_load tdf_array_controller "-gOBSERVE_LAST_ROW=0"
call :expect_load tdf_array_controller "-gROWS=2 -gCOLS=96 -gALLOW_WIDE_COLS=1"
call :expect_load pe_tdf_array_top "-gROWS=2 -gCOLS=50 -gALLOW_WIDE_COLS=1"
call :expect_load test_controller "-gROWS=2 -gCOLS=24"
call :expect_load test_controller "-gROWS=2 -gCOLS=48 -gALLOW_WIDE_COLS=1"
call :expect_load pe_array_bist_top "-gROWS=8 -gCOLS=8"
call :expect_load tdf_controller ""
call :expect_load tdf_controller "-gNUM_PHASES=4 -gFIRST_PHASE=0"

if %FAIL%==0 (echo === parameter checks: all PASS ===) else (echo === parameter checks: FAIL ===)
endlocal & exit /b %FAIL%

:expect_error
vsim -c -quiet -work work %1 %~2 -do "run -all; quit -f" < nul > waveforms\param_check.log 2>&1
if not errorlevel 1 (echo FAIL: %1 %~2 elaborated, expected %3 & set FAIL=1 & goto :eof)
findstr /C:"config_error_%3" waveforms\param_check.log >nul && (echo PASS: %1 %~2 rejected by %3) || (echo FAIL: %1 %~2 failed without reporting %3 & set FAIL=1)
goto :eof

:expect_load
vsim -c -quiet -work work %1 %~2 -do "quit -f" < nul > waveforms\param_check.log 2>&1
if errorlevel 1 (echo FAIL: %1 %~2 did not load, see waveforms\param_check.log & set FAIL=1 & goto :eof)
findstr /C:"tdf_config_error" waveforms\param_check.log >nul && (echo FAIL: %1 %~2 reported a check & set FAIL=1) || (echo PASS: %1 %~2 loads)
goto :eof
