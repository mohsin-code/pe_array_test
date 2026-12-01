# Transition-Delay Test for ROWS x COLS Arrays — Architecture Proposal

Status: proposal (Phase 1), reviewed, then implemented. Section 3 was corrected after review; section 8 lists
the later changes (output stage, last-row observation, column-count limits). The verified 2x2 implementation (`tdf_controller.v`,
`pe_tdf_cell_top.v`, `tdf_model.py`) is kept unchanged as the regression reference.
The generalized version is new code: `tdf_array_controller.v`, `pe_tdf_array_top.v`,
`tdf_array_model.py`. `pe.v` and `pe_array.v` do not change.

## 1. 2x2-only assumptions in the current code

| Where | Assumption |
|---|---|
| `tdf_controller.v` `localparam ROWS = 2, COLS = 2` | fixed size; buses have 2 slices |
| `target_row = phase[1]`, `target_col = phase[0]` | one target per phase; group row = array row |
| LAUNCH: `target_row ? V2 : V1` | the controller is the upper neighbour of every row-0 target, and a row-1 target's upper PE is fed by the controller |
| SHIFT_PD / SHIFT_D: the same psum/delta value on every row | one upstream PE per column; nothing below the target needs a different value |
| activation sequence `s0 = tc ? A1 : 0`, `s1 = tc ? A2 : A1` | rows have exactly 2 columns |
| LOAD_W `(first_cycle == target_row) ? W : 0` | columns have exactly 2 rows |
| no ZERO_W2 before SHIFT_OUT | the target is the last W != 0 PE that the captured data passes |
| bus selection `idx == target_col` / `target_row` | one target column, one target row |
| MISR fold over 2 columns; testbench paths to 4 named PEs | fixed size |

## 2. The three review issues

### 2.1 Launch source by group row instead of array row

In an array, phase `p = (pr, pc)` targets every PE with `r % 2 == pr` and
`c % 2 == pc` (Fig. 14: the same position in every 2x2 group). The controller is the
upstream neighbour of **array row 0 only**. Every other target's upper PE `U = (r-1, c)` is a
real PE. U must hold V1 before the launch edge and V2 after it. U samples its own
upstream on the launch edge, and that upstream is either the controller (`r-1 == 0`)
or the target above it (`r-2`).

Rule, by **global** row parity:

* **Before launch**, in every target column: target rows hold **V2**, all other rows hold **V1**.
  A target's registers are overwritten at launch anyway, so pre-loading them with V2 makes
  them the V2 source for the upper PE of the next target down.
* **Controller output on the LAUNCH edge** = V1 if row 0 is a target (`pr == 0`), else V2,
  because row 0 is then an upper PE that must load V2. CAPTURE and SHIFT_OUT: V2.

Worked check (type A, `pr = 1`, rows 0..3): pre-launch rows = (V1, V2, V1, V2) = ((P1,D), (P2,P2), (P1,D), (P2,P2)).
On the launch edge, U0 loads the controller's V2 and U2 loads T1's (P2,P2) through MAC with W=0. Both
now hold (P2,P2). T1 and T3 load the bypass value D. On the capture edge, T1 and T3 both see
(P2,P2) upstream and capture `W*A2 + P2`. Type B: V1 = (P1,P1), V2 = (P1,D). With psum held, U
loads D through bypass from T's (P1,D), and every target captures D.

Columns, the same way: in target rows, target columns hold **A1** and the other columns hold
**A2** (the left feeder of the next target to the right). On the launch edge the controller
drives A2 if column 0 is a target (`pc == 0`), else 0.

### 2.2 Weight zeroing before shift-out

It was dropped in the 2x2 only because the target is the bottom row there. In an array, captured data
shifts down through lower targets with `W != 0` and non-zero activations:

* type A (psum and delta clocked): an equal pair takes the MAC path and adds `W*act`.
* type B (delta only): when the shifted delta equals the held psum, the MAC path is taken.

**Restore ZERO_W2** (ROWS cycles, weight clock only) before every SHIFT_OUT. With all
`W = 0`, `next = up.delta` in every PE regardless of the comparator, so shift-out is
faithful. Cost: ROWS cycles per pattern.

### 2.3 Global bus selection

The 2x2 driver puts data on one column and one row. Generalized, per shift cycle `k` of a
chain of length `L` padded to `K` cycles, the value injected is the one destined for
position `K-1-k` (dropped if `>= L`). That value is computed from the **parity** of the position:

| Bus | Target-parity lanes | Other lanes |
|---|---|---|
| psum_in / delta_in (column `c % 2 == pc`) | per-row V1/V2 sequence (2.1) | 0 |
| weight_in (column `c % 2 == pc`) | W at target rows, 0 at upper rows | 0 |
| act_in (row `r % 2 == pr`) | per-column A1/A2 sequence | 0 |

All target lanes of one kind carry the same sequence, so the driver is one sequence
generator per bus kind plus a parity mask per lane: O(ROWS + COLS) muxes, not O(ROWS x COLS).

## 3. Loading arbitrary per-row psum and delta

The key fact: **with W = 0 every PE computes `next = up.delta`.** The MAC path is
taken only when `up.psum == up.delta`, and then gives `0*a + up.psum = up.delta`; the bypass
path gives `up.delta` directly. So whatever is clocked loads the upstream **delta**:

1. **SHIFT_PD** (psum + delta clocked, ROWS cycles): both registers of row r load the delta of
   row r-1 (or the injected value), so injecting `x_r` with `psum_in = delta_in = x_r` leaves
   row r with psum = delta = `x_r` = the row's psum value.
2. **SHIFT_D** (psum held, `max(ROWS, COLS)` cycles): only delta is clocked and it shifts the
   same way while psum stays. The activations shift on the same main clock in the same state.

This holds only while every non-target weight is 0 from SHIFT_PD through SHIFT_OUT, which the
testbench asserts before every launch edge.

Then LOAD_W (ROWS cycles), LAUNCH, CAPTURE at speed, ZERO_W2, SHIFT_OUT. Cycles per pattern:
`2 + 5*ROWS + max(ROWS, COLS) + 2`; 2x2 = 16 (reference: 14).

### 3.1 Observability (what the MISR sees)

* The MISR samples only the **bottom row** each SHIFT_OUT cycle, plus one sample at the capture edge
  (section 8.2). During shift-out every PE loads
  `up.delta` (W = 0), so the **delta** of every row reaches the MISR; the **psum** of rows other
  than the bottom one is not observed (type A: overwritten by up.delta; type B: held). A target's
  psum capture is checked by testbench probes, not by the signature.
* In target columns the non-target rows hold the upper PEs' at-speed captures, not zeros, and
  these also enter the MISR. The golden model therefore simulates the whole array cycle by cycle.
* The fold rotates column c by `11*c mod 48`. A rotation is a bijection, so an error confined to one
  column is never cancelled at any column count; identical errors in several columns can cancel
  (column 24 swaps the psum and delta halves, so in type A it matches column 0). Both controllers
  reject COLS > 24 unless `ALLOW_WIDE_COLS=1`; see section 8.3 and TDF_REPORT section 10.
* One signature per run: no per-phase or per-pattern diagnosis.

## 4. Odd dimensions

Parity selection works for any size: groups at the right or bottom edge are partial. A target in the
last row of an odd-ROWS array has no PE below it, so its own psum/delta Q are not exercised at speed
there (they are in other phases if the next row exists). A target in the last column has
no target to its right; its left feeder still exists. No special cases in the RTL.
With ROWS = 1 (or COLS = 1) two of the four phases have no targets; they still run (patterns
shift through) but test nothing. The model handles this (1x3 and 3x1 checked in Python).

Deferred test-time optimisations (not done; the review noted both are safe):
skip ZERO_W after the first pattern (ZERO_W2 already leaves W = 0), and shorten SHIFT_D to
`max(ROWS, COLS - ROWS)` because the activations also shift during SHIFT_PD.

## 5. What stays the same

`pe.v`, `pe_array.v`, `clock_gate.v`, LFSR, MISR and fold, the pattern fields, type A/B
alternation, the four phases and their order, the expected capture (`W*A2+P2` / `D, P1`),
the at-speed clock request, and the stuck-at BIST.

## 6. Verification plan

| Check | Sizes |
|---|---|
| `tb_tdf_array`: every interval, every target capture each pattern vs closed form (all targets of the phase), zeros on non-target lanes, signature/cycles vs `tdf_array_model.py`, rerun, STR+STF detected, weight control, stuck-at sanity | 2x2, 2x4, 4x2, 4x4, 3x5, 8x8 |
| `tb_tdf_array` random init | 4x4, 3x5 |
| `tb_tdf_array_campaign`: sites corner (0,0), interior (1,1), last row/col (R-1,C-1), (R-1,0); classes target act/mult/adder/comparator/mux, upper psum/delta Q (r>0), own psum/delta Q (r<R-1), weight control; activated (real transition) / detected / glitch | 4x4, 3x5 |
| Timing control FAST = 20 ns | 4x4 |
| Existing regression unchanged, including the 2x2 reference | all |

## 7. Area and complexity (expected, to be measured)

PE: zero added (one shared psum gate per array, as before). Controller: the state machine and
pattern registers are fixed size; the stimulus driver grows O(ROWS + COLS); the MISR fold grows
O(COLS). Test time grows linearly: `4 phases x patterns x (5R + max(R,C) + 4)`. Measured with Vivado
out-of-context synthesis: TDF_REPORT section 7.

## 8. Later changes

### 8.1 Controller output stage (`REGISTER_OUTPUTS`, default 1)

The enables, the four pre-mask bus values and the fast-clock request pass through one flop stage, so
a row-0 launch comes from a flop like a PE-to-PE launch. The array sees the FSM one cycle late;
`busy`, `done`, the MISR sample enable and the MISR clear are delayed to match. The four-phase sequence,
signatures and cycle counts do not change (lockstep testbench). The fast-clock request now goes high one
interval before the fast interval. Reason, measurements and limits: TDF_REPORT section 8.

### 8.2 Last-row observation (`OBSERVE_LAST_ROW`, default 1)

One extra MISR sample at the capture edge, of the bottom row's psum/delta (launched one fast interval
earlier). The last row has no PE below; this sample is its observer. No new state or cycle. With the
parameter at 0 the earlier signatures are reproduced. TDF_REPORT section 9.

### 8.3 Column count

Single-PE faults are never cancelled by the fold at any COLS. Identical errors in several columns can
cancel (measured in the stuck-at BIST at 48 and 96 columns), so `COLS <= 24` is enforced at elaboration
in both controllers; `ALLOW_WIDE_COLS=1` lifts it. TDF_REPORT section 10.
