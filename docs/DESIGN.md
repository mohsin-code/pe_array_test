# Functional-Path BIST for a Low-Power Systolic PE Array

Implements the test architecture of Lee, Lee, Kang, *A Robust Test Architecture
for Low-Power AI Accelerators* (IEEE TCAD 44(4), 2025), extended with an on-chip
LFSR pattern source and MISR response compactor. Plain Verilog-2001.

Status: stuck-at test implemented and verified array-wide. Transition-delay
(launch/capture) test implemented and verified for ROWS x COLS arrays in simulation; see
[TDF_REPORT.md](TDF_REPORT.md) and [TDF_ARRAY_ARCHITECTURE.md](TDF_ARRAY_ARCHITECTURE.md).

## 1. Layout

```
rtl/
  packages/bist_defs.vh          fault-node and FSM state constants
  common/clock_gate.v            latch-based glitch-free clock gate
  common/lfsr_pattern_gen.v      64-bit Galois LFSR, one fresh word per step
  common/misr.v                  48-bit Galois MISR
  pe/pe.v                        low-power PE (delta register + comparator + bypass mux)
  array/pe_array.v               ROWS x COLS array, three gated clocks
  controllers/test_controller.v  BIST FSM, pattern source, MISR, signature compare
  controllers/tdf_controller.v   transition-delay launch/capture FSM for a 2x2 cell (regression reference)
  controllers/tdf_array_controller.v  the same test for ROWS x COLS: four phases by global parity,
                                 output stage, last-row observation, parameter checks
  verification/tdf_node.v        sim-only transition-delay fault model
  top/pe_array_bist_top.v        array + controller + normal/test muxing
  top/pe_tdf_cell_top.v          2x2 array + TDF controller
  top/pe_tdf_array_top.v         ROWS x COLS array + TDF array controller
sim/        tb_<module>.v        self-checking testbenches
scripts/    run_regression.bat   whole regression from cmd;  questa/build_sim_lib.do
tests/      bist_model.py        independent Python golden model
data/bist/  golden_*.txt         generated golden signature / cycle count / patterns
docs/       DESIGN.md  VERIFICATION.md  SIMULATION.md
```

The earlier root-level prototype (`pe.v`, `pe_array.v`, `top.v`, `controller.v`,
`test_compression.v`, `testbench.v`, `extra/`, old `sim/pe*_tb.v`) was removed. It stays
in git history (last commit `9884aef`; the staged edits to `controller.v` and
`test_compression.v` are still in the index). The dataflow differs from it: the
prototype shifted activations down the column, the paper shifts them along the row.

## 2. Design

### 2.1 The PE and the array (what is tested)

Low-power ThUnderVolt-style PE:

```
inputs_match = (psum_in == delta_in)
next_value   = inputs_match ? weight*act + psum_in      // MAC path
                            : delta_in                  // bypass path
psum_reg  <= next_value  on psum_clk
delta_reg <= next_value  on main_clk
```

In silicon `delta_reg` samples the same value on a delayed clock so a mismatch
flags a timing error. In zero-delay RTL it is a same-edge copy; the comparator
and bypass mux are exercised structurally, timing-error detection itself is not
modelled.

Dataflow (matches the paper's TPU-style array): weights shift down a column,
activations left to right along a row, psum and delta down a column. The old
root-level prototype shifted activations down the column; that was changed so
the paper's M-cycle / N-cycle shift counts hold.

Three gated clocks (`pe_array.v`): `wt_clk` (weights), `main_clk` (activation +
delta), `psum_clk` (psum, enable `main_en & psum_en`). `wt_clk` and `main_clk`
controls already exist in a weight-stationary array. The **only** DFT-added
control is `psum_en`: holding it low freezes psum while delta keeps shifting.
That single gate is what lets psum and delta hold different values.

### 2.2 Test principle

No scan, no PE changes. Test data is shifted through the functional paths:

* **Weights = 0** turns the MAC into a pass-through (`0*a + psum_in`), so psum and
  delta shift down a column unchanged.
* **psum == delta everywhere** keeps the comparator on the MAC path.
* **Gate psum off and shift delta only**: psum != delta, the comparator selects
  the bypass mux, and delta moves down through the bypass path. This is how the
  comparator and the bypass mux are tested without a reset or extra mux.
* Every PE gets the **same** test value, so the fault-free response is identical in
  all PEs and the shift-out can be compacted.

### 2.3 Pattern types (`test_controller.v`)

One LFSR word per pattern, split into `A` (8b), `W` (8b), `P` (24b).

| | MAC-path pattern | Bypass-path pattern |
|---|---|---|
| count | `NUM_MAC_PATTERNS` (default 16) | `PSUM_WIDTH + 1` = 25 |
| delta | `D = P` | `D = P ^ (1<<j)` for j = 0..23, then `D = ~P` |
| purpose | multiplier, adder, psum/delta/act/weight registers, mux MAC leg | comparator XORs (each toggled alone), bypass leg, delta path |

States and cycle costs (R = rows, C = cols, K = max(R,C)):

| State | MAC pattern | Bypass pattern | Clocks running |
|---|---|---|---|
| LOAD_PAT | 1 | 1 | none (LFSR step) |
| ZERO_W1 | R | R | weight |
| SHIFT_PD | K (act A, psum=delta=P) | R (psum=delta=P) | main + psum |
| SHIFT_D | - | R (delta=D, psum held) | main only |
| LOAD_W | R | - | weight |
| CAPTURE | 1 (psum=delta=W*A+P) | 1 (delta only) | main (+psum for MAC) |
| ZERO_W2 | R | - | weight |
| SHIFT_OUT | R (sample MISR) | R (sample MISR) | main (+psum for MAC) |
| total | 4R + K + 2 | 4R + 2 | |

`cycles = N_mac*(4R+K+2) + 25*(4R+2)`. For 4x4 and 16 MAC patterns: 802 cycles.
Shift-out of pattern n is not overlapped with shift-in of pattern n+1 (the paper
overlaps them; it is a test-time optimisation left out here).

### 2.4 LFSR and MISR

* **Pattern source**: 64-bit Galois LFSR, x^64+x^63+x^61+x^60+1, advanced 64 steps
  per pattern (one combinational unrolled step function) so consecutive patterns
  are decorrelated. Fixed seed, restarted on every `bist_start`.
* **MISR**: 48-bit Galois, x^48+x^47+x^21+x^20+1. Input per cycle is the
  bottom-row `{psum, delta}` of each column, rotated left by `11*col` bits and
  XOR-folded across columns. The rotation stops identical columns from
  cancelling at small column counts (a plain XOR of 4 equal columns is 0); it
  does not at 48 or more columns, where rotations repeat (limitation 4).
* **Pass criterion**: final signature == `golden_signature` input. The golden value
  comes from the fault-free model (`tests/bist_model.py`) and is constant for a
  given `(ROWS, COLS, NUM_MAC_PATTERNS)`.

### 2.5 Clock gate

`clock_gate.v` latches the enable while `clk` is low, then ANDs. A bare
`clk & enable` glitches when the enable (a registered output) changes right after
the rising edge; the latch prevents that. All gated clocks are exactly one
continuous-assign deep from `clk`, so zero-delay simulation has no inter-clock
race.

### 2.6 Normal mode vs BIST mode (`pe_array_bist_top.v`)

`bist_busy` selects the source. Normal mode: `func_*` stimulus and enables,
`psum_en` = 1, `delta_in` = `psum_in`. BIST mode: controller drives everything
and `delta_in` separately. The delta top-of-column input is the only extra
primary port (N slices); nothing is added inside any PE. Without it the top
row's comparator could never see psum != delta.

### 2.7 Fault injection hook (simulation only)

`pe.v` has `fault_en/node/bit/val` inputs forcing a stuck-at on one bit of one
node of one PE (`fault_row/col` in the array). Nodes: weight reg, act reg, psum
reg, delta reg, multiplier output, adder output, comparator result, mux output.
Tie to 0 in silicon; synthesis removes the logic. Register faults are applied at
the Q net, so they also corrupt the value shifted onward.

## 3. Limitations

1. **Transition-delay test limits**: simulation with a gross-delay fault model, node-level
   faults, sampled campaign sites, no placed timing; see [TDF_REPORT.md](TDF_REPORT.md)
   sections 5 and 11.
2. **Fault model is node-level**, not gate-level. Stuck-at on the 8 named nodes of a
   PE, not inside the multiplier/adder netlist. Gate-level coverage needs
   synthesis + ATPG fault simulation (the paper uses Design Compiler + TetraMAX,
   SAED 32/28nm). Not done.
3. **Three PE sites** per run (top-left, centre, bottom-right). All PEs run the same
   data, so this is representative, but it is not exhaustive.
4. **MISR aliasing** is about 2^-48 per random error. The column fold never cancels an error
   confined to one column, but identical errors in several columns of one cycle can cancel;
   a stuck-at on a first-column activation register does exactly that, and at 48 and 96
   columns it escapes (measured). Both controllers therefore reject COLS > 24 unless
   `ALLOW_WIDE_COLS=1`; see [TDF_REPORT.md](TDF_REPORT.md) section 10.
5. **Timing errors not modelled** (see 2.1). The delta path is functionally
   exercised only.
6. **Power not measured; area only estimated.** Controller area is a Vivado
   out-of-context FPGA estimate (`analysis/area.txt`), not ASIC or placed area.
