# Simulation Guide (cmd terminal)

Run everything from the repo root:

```bat
cd /d <path-to-repo>
set PATH=<questa-install>\win64;%PATH%
```

Questa Intel FPGA Edition needs the licence server (`LM_LICENSE_FILE`) reachable.
Python 3 must be on `PATH`.

## 1. Everything at once

```bat
scripts\run_regression.bat
```

Takes about two minutes. Every result line must read `PASS`.

## 2. Step by step

### 2.1 Golden model (writes `data\bist\`)

```bat
python tests\bist_model.py 4 4 16
```

Arguments: `ROWS COLS NUM_MAC_PATTERNS`. Prints the golden signature, pattern count
and cycle count, and writes `golden_R4_C4_P16.txt` and `patterns_P16.txt`.

### 2.2 Compile

```bat
vsim -c -do "do scripts/questa/build_sim_lib.do; quit -f"
```

Look for `Errors: 0`.

### 2.3 Unit tests

```bat
vsim -c -quiet tb_clock_gate -do "run -all; quit -f"
vsim -c -quiet tb_pe -do "run -all; quit -f"
vsim -c -quiet tb_lfsr_misr +PATTERNS=data\bist\patterns_P16.txt -do "run -all; quit -f"
```

### 2.4 Array in normal mode (resizable)

```bat
vsim -c -quiet tb_pe_array_functional -do "run -all; quit -f"
vsim -c -quiet tb_pe_array_functional -gROWS=3 -gCOLS=5 -do "run -all; quit -f"
```

### 2.5 BIST against the golden model (resizable)

```bat
vsim -c -quiet tb_bist +GOLDEN=data\bist\golden_R4_C4_P16.txt -do "run -all; quit -f"

python tests\bist_model.py 8 8 16
vsim -c -quiet tb_bist -gROWS=8 -gCOLS=8 +GOLDEN=data\bist\golden_R8_C8_P16.txt -do "run -all; quit -f"
```

Pass `-gNUM_MAC_PATTERNS=N` and regenerate the golden file with the same `N`.

### 2.6 BIST from random power-up state

```bat
set RANDOM_INIT=1
vsim -c -do "do scripts/questa/build_sim_lib.do; quit -f"
vsim -c -quiet tb_bist +GOLDEN=data\bist\golden_R4_C4_P16.txt -do "run -all; quit -f"
```

This rebuilds `work` with random PE initial state. Run `set RANDOM_INIT=` and
rebuild (2.2) to go back to zero init.

### 2.7 Stuck-at fault campaign

```bat
vsim -c -quiet tb_fault_campaign +GOLDEN=data\bist\golden_R4_C4_P16.txt -do "run -all; quit -f"
```

About 20 s. Prints coverage per node class and any `UNDETECTED:` fault. Coverage
versus pattern count:

```bat
python tests\bist_model.py 4 4 4
vsim -c -quiet tb_fault_campaign -gNUM_MAC_PATTERNS=4 -gMIN_COVERAGE_PERCENT=0 +GOLDEN=data\bist\golden_R4_C4_P4.txt -do "run -all; quit -f"
```

### 2.8 Waveforms

```bat
vsim -c -quiet -voptargs=+acc tb_bist +GOLDEN=data\bist\golden_R4_C4_P16.txt +DUMP -do "run -all; quit -f"
```

Writes `waveforms\tb_bist.vcd` (about 16 MB; open in GTKWave). `-voptargs=+acc` is
required, otherwise the optimiser removes the signals and the file is empty.
Run from the repo root.

### 2.9 Transition-delay tests (TDF_INJECT build)

```bat
set TDF_INJECT=1
vsim -c -do "do scripts/questa/build_sim_lib.do; quit -f"
python tests\tdf_model.py 64 1 3
python tests\tdf_model.py 64 4 0
vsim -c -quiet tb_tdf_node -do "run -all; quit -f"
vsim -c -quiet tb_tdf_cell +GOLDEN=data\bist\tdf_golden_N64_PH1_F3.txt -do "run -all; quit -f"
vsim -c -quiet tb_tdf_cell -gNUM_PHASES=4 -gFIRST_PHASE=0 +GOLDEN=data\bist\tdf_golden_N64_PH4_F0.txt -do "run -all; quit -f"
vsim -c -quiet tb_tdf_campaign +GOLDEN=data\bist\tdf_golden_N64_PH1_F3.txt -do "run -all; quit -f"
vsim -c -quiet tb_tdf_campaign -gFAST_PERIOD_NS=20 -gEXPECT_NO_DETECTION=1 +GOLDEN=data\bist\tdf_golden_N64_PH1_F3.txt -do "run -all; quit -f"
```

`tdf_model.py` arguments: `NUM_PATTERNS NUM_PHASES FIRST_PHASE`. Waveforms and figures:

```bat
vsim -c -quiet -voptargs=+acc tb_tdf_cell +GOLDEN=data\bist\tdf_golden_N64_PH1_F3.txt +WAVE=STR -do "run -all; quit -f"
python tests\plot_tdf_wave.py waveforms\tdf_STR.vcd docs\figures\tdf_STR.png
```

Use `+WAVE=STF` for slow-to-fall. Run `set TDF_INJECT=` and rebuild to go back.

Generalized array (`tdf_array_model.py` arguments: `ROWS COLS NUM_PATTERNS NUM_PHASES FIRST_PHASE [out_dir [OBSERVE]]`;
`OBSERVE=1` writes the goldens of the default last-row capture-edge sample, with the suffix `_O1`):

```bat
python tests\tdf_array_model.py 4 4 64 4 0 data\bist 1
python tests\tdf_array_model.py 4 4 64 4 0
vsim -c -quiet tb_tdf_array -gROWS=4 -gCOLS=4 +GOLDEN=data\bist\tdfa_golden_R4_C4_N64_PH4_F0_O1.txt -do "run -all; quit -f"
vsim -c -quiet tb_tdf_array -gROWS=2 -gCOLS=2 -gOBSERVE_LAST_ROW=0 +GOLDEN=data\bist\tdfa_golden_R2_C2_N64_PH4_F0.txt +REFERENCE=data\bist\tdf_golden_N64_PH4_F0.txt -do "run -all; quit -f"
vsim -c -quiet tb_tdf_array -gROWS=4 -gCOLS=4 -gREGISTER_OUTPUTS=0 +GOLDEN=data\bist\tdfa_golden_R4_C4_N64_PH4_F0_O1.txt -do "run -all; quit -f"
vsim -c -quiet tb_tdf_array_campaign -gROWS=4 -gCOLS=4 -gSITE_ROW=3 -gSITE_COL=3 -gALL_PHASES=1 +GOLDEN=data\bist\tdfa_golden_R4_C4_N64_PH4_F0_O1.txt -do "run -all; quit -f"
scripts\run_tdf_campaigns.bat > waveforms\tdf_array_campaign.log
```

Design options of `tdf_array_controller` / `pe_tdf_array_top` (all testbenches accept the same `-g` names):

| Parameter | Default | Meaning |
|---|---|---|
| `REGISTER_OUTPUTS` | 1 | 1: one flop stage on every array-facing control (row-0 launch from a flop); 0: combinational decode (earlier baseline). Signatures and cycle counts are identical |
| `OBSERVE_LAST_ROW` | 1 | 1: extra MISR sample at the capture edge, the only at-speed observation of the last row's psum/delta outputs; 0: earlier signatures (goldens without `_O1`) |
| `ALLOW_WIDE_COLS` | 0 | 1: skip the `COLS <= 24` fold check (TDF single-PE fault model only; the stuck-at BIST misses faults at 48 and 96 columns) |
| `LOW_POWER_MASK` | 1 | 0: no zeroing of non-target lanes (toggle baseline) |

Lockstep equivalence of the output stage, the fold analysis and the area/timing scripts:

```bat
vsim -c -quiet tb_tdf_launch_lockstep -gROWS=3 -gCOLS=5 -do "run -all; quit -f"
python tests\fold_masking.py 4 24 25 48 50 96
sh scripts/vivado/run_area.sh
vivado -mode batch -source scripts/vivado/launch_timing.tcl -tclargs <repo> <out> 4 4 1
vivado -mode batch -source scripts/vivado/pe_timing.tcl -tclargs <repo> <out>
```

Control runs of the campaign testbench: `-gOBSERVE_LAST_ROW=0 -gFORCE_LAST_ROW_Q=1 -gEXPECT_UNDETECTED=96`
(last-row output faults must stay undetected without the sample), `-gFAST_PERIOD_NS=20 -gEXPECT_NO_DETECTION=1`
(nothing detected without an at-speed interval), `-gEXPECT_NO_GLITCH=1`, `+RECORD=<csv>` (one line per
excited or differing capture).

### 2.10 Parameter checks (any build)

Illegal TDF and stuck-at controller parameters stop elaboration; the error names the check
(`Module 'tdf_config_error_<check>' is not defined`, `bist_config_error_<check>` for the stuck-at
controller). The script runs 29 illegal and 14
legal configurations and prints PASS/FAIL per case:

```bat
scripts\run_param_checks.bat
```

## 3. Testbench overrides

| Option | Meaning |
|---|---|
| `-gROWS=<n> -gCOLS=<n>` | array size |
| `-gNUM_MAC_PATTERNS=<n>` | MAC-path patterns (bypass patterns are always 25) |
| `-gMIN_COVERAGE_PERCENT=<n>` | pass bar of `tb_fault_campaign` |
| `+GOLDEN=<file>` | golden signature/cycles from `bist_model.py` or `tdf_model.py` |
| `+PATTERNS=<file>` | LFSR pattern list for `tb_lfsr_misr` |
| `+DUMP` | write `waveforms\tb_bist.vcd` |
| `-gNUM_PATTERNS` `-gNUM_PHASES` `-gFIRST_PHASE` | TDF: patterns per phase, 1 or 4 phases, first target (3 = PE(1,1)) |
| `-gFAST_PERIOD_NS` `-gSLOW_PERIOD_NS` | TDF: launch-to-capture and shift clock periods |
| `-gEXPECT_NO_DETECTION=1` | TDF campaign timing control: fail on any detection |
| `+WAVE=STR` / `+WAVE=STF` | `tb_tdf_cell`: one adder-fault run dumped to `waveforms\tdf_STR.vcd` / `tdf_STF.vcd` |
