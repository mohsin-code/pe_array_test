# Verification

Simulator: Questa Intel FPGA Edition 2021.2. Python 3.12 for the golden model.
Commands to reproduce everything: [SIMULATION.md](SIMULATION.md).

## 1. Strategy

Three independent sources of truth, so no single model can agree with itself:

1. **Unit tests with hand-computed expectations** (`tb_pe`, `tb_clock_gate`).
2. **Independent Python model** (`tests/bist_model.py`) computes patterns,
   expected responses, the MISR signature and the cycle count from the *test method
   alone* (no RTL structure reused). RTL must match it exactly.
3. **Fault injection**: the RTL must *fail* when a stuck-at is injected, which
   shows the test is sensitive and not just self-consistent.

## 2. Testbench inventory

| Testbench | Checks | Result |
|---|---|---|
| `tb_clock_gate` | no pulse when enabled mid-high-phase; pulse not truncated when disabled mid-pulse; enable takes effect on the next edge | PASS |
| `tb_pe` | MAC path, bypass path, independent weight clock, independent psum clock (delta moves, psum holds), comparator/adder/mux stuck-at injection, faults-off | PASS |
| `tb_lfsr_misr` | LFSR words equal the Python list (41 patterns); MISR is linear; 2000 random streams each with one single-bit error injected at a random time and bit: never aliased | PASS |
| `tb_pe_array_functional` | Normal mode: weight load + skewed activation stream gives `y_c = sum_r W[r][c] v_r` at every edge and column; `delta == psum` throughout. Sizes 4x4, 3x5, 8x2 (200/250/104 checks) | PASS |
| `tb_bist` | Fault-free run: `pass`, signature and cycle count equal the Python model; rerun repeatable; wrong golden makes `pass` drop; one stuck-at in each of the 8 node classes is detected; passes again after the fault is removed. Sizes 4x4, 2x3, 3x5, 8x8 | PASS |
| `tb_bist` with `RANDOM_INIT` | same, every PE register starts from `$random`: the test does not depend on power-up state. 4x4 and 8x8 | PASS |
| `tb_fault_campaign` | exhaustive single stuck-at campaign (below) | PASS |

Golden values (16 MAC + 25 bypass patterns = 41 patterns):

| Array | Signature | Cycles |
|---|---|---|
| 4x4 | `7649dbbb6f63` | 802 |
| 2x3 | `53676076fb47` | 458 |
| 3x5 | `a557af7cf18d` | 654 |
| 8x8 | `448bcdcd7686` | 1522 |

RTL signature and cycle count match the model for every size above.

### Transition-delay testbenches (TDF_INJECT build)

| Testbench | Checks | Result |
|---|---|---|
| `tb_tdf_node` | delay model: 15 ns lag in the slow direction only, other bits/direction immediate, short pulse filtered | PASS |
| `tb_tdf_cell` | single target PE(1,1) and four-phase: interval assertions, capture vs closed form, signature/cycles vs `tdf_model.py`, reproducible, STR/STF adder faults detected with exactly the faulty bit wrong, static-weight control, zeros on non-target paths, random init | PASS |
| `tb_tdf_campaign` | 242 TDFs at PE(1,1): 242 activated, 242 detected; 0 at 20/40 ns launch-to-capture | PASS |
| `tb_tdf_array` | 1x3, 3x1, 2x2 (= 2x2 reference signature with `OBSERVE_LAST_ROW=0`), 2x4, 4x2, 4x4, 3x5, 5x3, 2x8, 8x2, 8x8, and 2x26 / 2x50 with `ALLOW_WIDE_COLS=1` (default mode only), both `REGISTER_OUTPUTS` modes at 2x2, 4x4, 3x5, 8x8 in the regression (nine sizes plus 1x3/3x1 in log run 43): intervals, non-target lanes zero, every target capture vs closed form, pre/post-launch state, signature/cycles vs `tdf_array_model.py` (default goldens `_O1`; the earlier goldens are kept and run with `OBSERVE_LAST_ROW=0`), STR/STF detection, weight control, stuck-at sanity, toggle ratio, random init (4x4, 3x5) | PASS |
| `tb_tdf_launch_lockstep` | the output stage (`REGISTER_OUTPUTS=1`) against the combinational controller: every array-facing output, `busy`, `done`, the clock request, delayed state and MISR signature equal the baseline one cycle earlier on every cycle of two back-to-back runs; 12 configurations incl. 1x3, 3x1, no mask, one phase, `OBSERVE_LAST_ROW=0` | PASS |
| `tb_tdf_array_campaign` | all four phases, 4x4 and 3x5 sites (0,0) (0,1) (1,1) (R-1,C-1) (R-1,0): 242/242 at row-0 sites, 338/338 at interior and last-row sites (the last row's 96 output faults are observed by the capture-edge sample); 2x26 site (1,13): 338/338; 0 glitch captures at every site; controls: 0/338 at 20 ns, last-row sample off leaves exactly 96 undetected. Per-capture attribution against a fault-free trace (real/glitch/none, faulty value captured, MISR input changed), shadow MISR on real captures only; `+RECORD=<csv>` | PASS |
| `scripts\run_param_checks.bat` | 29 illegal configurations (phase range, FIRST_PHASE, NUM_PHASES, dimensions, NUM_PATTERNS, MISR width, LFSR fields, LOW_POWER_MASK, REGISTER_OUTPUTS, OBSERVE_LAST_ROW, ALLOW_WIDE_COLS, COLS > 24 in the TDF and stuck-at controllers) stop at elaboration with the named check; 14 legal ones load (including 96 columns with `ALLOW_WIDE_COLS=1`) | PASS |
| `tests/fold_masking.py` | analysis only: which identical-column errors the MISR fold cancels, by column count (`analysis/fold_masking.txt`) | — |
| stuck-at campaign at wide arrays (`analysis/stuckat_wide_columns.log`, not in the regression) | ROWS=2, site (0,0), COLS 24 / 26 / 32 / 50: 258/258; COLS 48 and 96: 242/258, the 16 activation-register faults escape | measured limit |

Full details: [TDF_REPORT.md](TDF_REPORT.md).

## 3. Stuck-at fault campaign

`tb_fault_campaign`: for 3 PE sites (top-left, centre, bottom-right) every bit of
every node class is stuck at 0 and at 1; one full BIST run per fault; detected =
signature differs from golden.

4x4 array, 16 MAC patterns, 774 faults:

| Node | Detected |
|---|---|
| weight reg (8b) | 48 / 48 |
| activation reg (8b) | 48 / 48 |
| psum reg (24b) | 144 / 144 |
| delta reg (24b) | 144 / 144 |
| multiplier output (16b) | 96 / 96 |
| adder output (24b) | 144 / 144 |
| comparator result | 6 / 6 |
| mux output (24b) | 144 / 144 |
| **Total** | **774 / 774 = 100.00%** |

Also 100.00% (774/774) on 3x5.

### Coverage versus number of MAC patterns (4x4, 774 faults, all 25 bypass patterns kept)

| MAC patterns | 0 | 1 | 2 | 4 | 8 | 16 (default) |
|---|---|---|---|---|---|---|
| Coverage | 68.60% | 83.72% | 91.60% | 97.54% | 100.00% | 100.00% |

(32 and 64 also reach 100%.) 8 MAC patterns already suffice for this fault set; the default of 16
is a 2x margin. With 0 MAC patterns the weight/act registers are never
exercised (0/48 each), which confirms the campaign can fail and the MAC patterns
are doing real work. Total minimum test: 8 + 25 = 33 patterns.

## 4. Issues found while verifying (simulation)

| Issue | Cause | Fix |
|---|---|---|
| X on every output in the array functional test | BIST `busy` was X before the first clock, so the mux and the gated clocks pulsed X into PE registers | simulation-only (`translate_off`) initial values on controller state; the PE already had them |

## 5. Not verified / not claimed

* Transition-delay faults at sites other than those sampled in the array campaigns (4x4 and 3x5: five sites each; 2x26: one; no 8x8, no 1xN/Nx1 campaign), and multi-fault or small-delay behaviour (see [TDF_REPORT.md](TDF_REPORT.md) sections 5 and 11).
* Gate-level coverage, power, and placed/post-layout timing. Area and logic depth are Vivado out-of-context estimates only (`analysis/area.txt`, `analysis/launch_timing.txt`).
* Faults in PEs other than the 3 sites, and multiple simultaneous faults.
* Timing-error behaviour of the delta path (zero-delay RTL).
* Arrays larger than 8x8 beyond the 2x26 / 2x50 functional runs and the 2x26 campaign (32x24 only synthesized), and data widths other than 8/8/24 (the parameters exist;
  only the 8/8/24 widths were run).
