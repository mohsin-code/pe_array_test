# Verification Log

Every verification run, newest last. Simulator: Questa Intel FPGA Edition 2021.2,
library `work`. Commands are run from the repo root in cmd unless noted.

| # | Date | What | Command | Result | Notes |
|---|---|---|---|---|---|
| 1 | 2026-11-30 | Stuck-at BIST, first full run (64 MAC patterns) | `vsim ... tb_bist +GOLDEN=data\bist\golden_R4_C4_P64.txt` | PASS | RTL signature `5fd80ce9cccd`, 1858 cycles = Python model on first run |
| 2 | 2026-11-30 | Array normal mode | `tb_pe_array_functional` (4x4, 3x5) | FAIL then PASS | X from controller `busy` before first clock pulsed gated clocks; fixed with sim-only initial values in `test_controller.v` |
| 3 | 2026-11-30 | Stuck-at BIST sizes + random init | `tb_bist` 2x3, 3x5, 8x8; `RANDOM_INIT` 4x4 | PASS | all match Python model |
| 4 | 2026-11-30 | Stuck-at campaign, 64 MAC patterns | `tb_fault_campaign` 4x4 | PASS | 774/774 |
| 5 | 2026-11-30 | Coverage vs MAC pattern count | `tb_fault_campaign -gNUM_MAC_PATTERNS=0,1,2,4,8,16,32` | — | 68.60 / 83.72 / 91.60 / 97.54 / 100 / 100 / 100 % |
| 6 | 2026-11-30 | Full regression, default 16 MAC patterns | `scripts\run_regression.bat` | PASS | 41 patterns, 4x4 = 802 cycles, campaign 774/774 on 4x4 and 3x5 |
| 7 | 2026-11-30 | Regression after moving to library `work` | `scripts\run_regression.bat` | FAIL then PASS | `vmap work work` tried to write the read-only global `modelsim.ini`; removed `vmap` |
| 8 | 2026-11-30 | TDF delay model unit test | `tb_tdf_node` (TDF_INJECT build) | PASS | 15 ns lag in slow direction only; short pulse filtered |
| 9 | 2026-11-30 | TDF cell, single target PE(1,1), 32 patterns | `tb_tdf_cell` | FAIL then PASS | first run: golden path truncated (32-char filename reg); widened. Then RTL = model `abf2e9ccd414`, 448 cycles, 32 captures, 448 intervals |
| 10 | 2026-11-30 | TDF cell, four-phase, 32 patterns | `tb_tdf_cell -gNUM_PHASES=4 -gFIRST_PHASE=0` | PASS | `8b3d9ef77f58`, 1792 cycles, 128 captures |
| 11 | 2026-11-30 | TDF campaign vs pattern count | `tb_tdf_campaign -gNUM_PATTERNS=8,16,32,64` | PASS | detected 187 / 229 / 241 / 242 of 242; at 32 the miss is upper delta bit 4 STR, never activated (random gap; 473 rises in 2000 patterns in Python) |
| 12 | 2026-11-30 | TDF timing controls | `tb_tdf_campaign -gFAST_PERIOD_NS=20` and `=40`, `-gEXPECT_NO_DETECTION=1` | PASS | 0 activated, 0 detected |
| 13 | 2026-11-30 | TDF waveforms | `tb_tdf_cell +WAVE=STR` / `+WAVE=STF` with `-voptargs=+acc`; `tests/plot_tdf_wave.py` | PASS | without `+acc` the adder probe was optimised out of the VCD; first plot picked a type-B capture (masked), changed to first type-A capture |
| 14 | 2026-11-30 | Full regression with TDF section (default 64 TDF patterns) | `scripts\run_regression.bat` | PASS | TDF campaign 242/242; stuck-at signatures and 774/774 unchanged in TDF build |
| 15 | 2026-11-30 | TDF cell from random power-up | `RANDOM_INIT` + `TDF_INJECT` build, `tb_tdf_cell` single and four-phase | PASS | added to regression |
| 16 | 2026-11-30 | Advisor final review: glitch check | `tb_tdf_campaign` with real-transition check (fault-free bit sampled at launch and capture edges) | PASS | glitch-only excitation at capture edges: 0 of 258 faults; 242/242 holds with the stricter activation definition |
| 17 | 2026-11-30 | Full regression after probe change | `scripts\run_regression.bat` | PASS | 0 FAIL lines; includes TDF random-init runs |
