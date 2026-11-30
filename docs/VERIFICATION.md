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

* Transition-delay faults beyond the single 2x2 cell (see [TDF_REPORT.md](TDF_REPORT.md) section 5).
* Gate-level coverage, and any area/power/timing number (no synthesis run).
* Faults in PEs other than the 3 sites, and multiple simultaneous faults.
* Timing-error behaviour of the delta path (zero-delay RTL).
* Arrays larger than 8x8, and data widths other than 8/8/24 (the parameters exist;
  only the 8/8/24 widths were run).
