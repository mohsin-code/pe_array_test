# Transition-Delay Testing: Single-PE Launch/Capture Report

Scope: one target PE in a 2x2 group, plus the four-phase target rotation over
that group. Array-wide integration has **not** been done yet.
Results are simulation results on an RTL model with an injected delay fault model.
They are not gate-level or silicon timing results.

## 1. What the paper does (Lee et al., TCAD 2025, Section III-B/C, Figs. 9–14)

Note: Figs. 7–8 of the paper are the *additional stuck-at* (bypass) test. The
transition-delay test is Figs. 9–13, and the low-power four-phase schedule is Fig. 14.

* **At-speed domain.** Weights are loaded on their own clock and stay static, so
  weight paths are outside the at-speed domain. The tested paths run from the
  activation, psum and delta registers to the target PE's psum/delta registers.
* **Launch/capture.** Patterns are shifted in slowly. Then two at-speed clocks:
  the **launch** edge switches the source registers (the target's activation,
  the upper PE's psum/delta), and the **capture** edge, one functional period later,
  stores the result in the target PE. A path slower than one period captures the
  old value.
* **Three PEs together.** The target, its upper PE (psum/delta source) and its
  left PE (activation source).
* **Independent psum/delta control** is only the gated psum clock (control
  signal C in Fig. 3, one AND gate for the whole array):
  * Type A, Fig. 10 (comparator mismatch -> match): psum and delta differ before
    launch, become equal after it. C = 1 at launch and capture; the result lands
    in both psum and delta.
  * Type B, Figs. 12–13 (match -> mismatch): psum and delta equal before launch,
    different after it. C = 0 at launch and capture, so only delta is clocked and
    the result lands in delta.
* **Four-phase low-power test (Fig. 14).** PEs are grouped 2x2, and one position
  per group is the target in each phase. Non-target paths get zeros to cut toggling.

## 2. Why the existing delta register cannot detect timing errors

In a ThUnderVolt/Razor PE the delta register samples the *same* D input as psum on a
*delayed* clock. A transition that arrives late is missed by psum and caught by
delta, so psum != delta, and the next PE's comparator drops that MAC.

In this RTL, `delta_reg` and `psum_reg` both load `next_value` on the **same rising
edge** (`main_clk` and `psum_clk` are both one clock-gate away from `clk`). With
any delay, faulty or not, both registers capture the same value at the same instant,
so they can never disagree because of timing. Consequences:

1. The in-field timing-error detection and drop is **not modelled**. In our
   simulation a delay fault corrupts psum and delta identically and the comparator
   never fires on it.
2. The test does not need it. The paper detects delay faults by comparing the
   captured data with the expected data, not with the Razor comparator. Here that
   comparison is the MISR signature.
3. Not evaluated: with a real delayed delta clock, a late path could be captured
   correctly by delta and wrongly by psum during the test. That flips the next PE's
   comparator and changes the response. Modelling this needs a skewed delta clock
   and a matching golden model.

## 3. Implementation

| File | Change |
|---|---|
| `rtl/verification/tdf_node.v` | **new**, sim-only. Per-bit inertial delay `#(15,0)` (slow-to-rise) or `#(0,15)` (slow-to-fall) on the selected bit of one node. All other bits are raw. `excited` = fault effect present. A plain wire without `TDF_INJECT`. |
| `rtl/pe/pe.v` | 8 nodes (weight, act, psum, delta Q, multiplier, adder, comparator, mux) routed through `tdf_node`. **No port change**: `fault_node` 8–15 selects a TDF on node 0–7, and `fault_val` 1/0 = slow-to-rise/fall. The stuck-at path is unchanged. |
| `rtl/controllers/tdf_controller.v` | **new**. Launch/capture sequence, type A/B patterns, four-phase target rotation, `fast_clock_request`, and the same 48-bit MISR and column fold as the stuck-at BIST. |
| `rtl/top/pe_tdf_cell_top.v` | **new**. The existing `pe_array` (2x2, unmodified) driven by `tdf_controller`. |
| `rtl/packages/bist_defs.vh` | TDF node codes, `TDF_DELAY_NS` (15), controller states. |
| `scripts/questa/build_sim_lib.do` | `TDF_INJECT` option, `-timescale 1ns/1ps`, the new files. |

The stuck-at controller, the stuck-at top and the array are untouched.

### 3.1 Sequence per pattern (target T, upper U, left L)

| State | Clocks | Target column / row stimulus |
|---|---|---|
| LOAD_A, LOAD_B | none | two LFSR words: A1, A2, W, P1, P2, X; D = P1 ^ (X\|1), so D != P1 |
| ZERO_W (2) | weight | all weights 0 (MAC passes psum through) |
| SHIFT_PD (2) | main + psum | psum = delta = P1 |
| SHIFT_D (2) | main only | type A: upstream delta = D. Activations shifted so T.act = A1 and the register feeding T holds A2 |
| LOAD_W (2) | weight | T.weight = W, U.weight = 0 |
| LAUNCH | main (+psum in type A) | upstream registers / controller switch from V1 to V2 |
| CAPTURE | same | **at-speed**: one FAST period after launch |
| SHIFT_OUT (2) | main (+psum in A) | bottom row into the MISR |

V1 -> V2 of the upstream psum/delta: type A (P1, D) -> (P2, P2), type B (P1, P1) -> (P1, D).
Expected capture: type A `T.psum = T.delta = W*A2 + P2`, type B `T.delta = D`, `T.psum = P1`.
For a row-0 or column-0 target, the controller's own outputs take the role of the
upper or left PE. They switch at the launch edge (psum/delta) or hold A2 before it
(activation). Even patterns are type A and odd patterns type B. 14 cycles per pattern.

### 3.2 At-speed clocking

`fast_clock_request` is high in CAPTURE. The testbench models the on-chip clock
controller: the interval that ends at the capture edge is FAST (10 ns) and all
others are SLOW (40 ns). The injected delay (15 ns) lies between them, so shifting
works and only the launch->capture interval exposes the fault. The testbench
asserts the length of **every** interval.

## 4. Verification

All runs: Questa 2021.2. Commands: [SIMULATION.md](SIMULATION.md). Log: [VERIFICATION_LOG.md](VERIFICATION_LOG.md).

### 4.1 Directed and functional checks (all PASS)

* `tb_tdf_node`: the selected bit lags exactly 15 ns in the slow direction only;
  the other direction, other bits and the inactive case are immediate; a pulse
  shorter than 15 ns is swallowed.
* `tb_tdf_cell`, single target PE(1,1), 64 patterns:
  * all 896 clock intervals correct (FAST only before capture edges)
  * all 64 captures equal the closed form
  * signature `33d0de18316c` and 896 cycles = `tests/tdf_model.py`; the rerun is identical
  * slow-to-rise and slow-to-fall on adder bit 0: activated (10 and 8 captures),
    every activated type-A capture has **exactly** that bit wrong, detected through the MISR
  * TDF on the static weight register: never activated, not detected (negative control)
  * one stuck-at fault is detected in the same build
* `tb_tdf_cell`, four-phase (each of the 4 PEs is the target once), 256 patterns:
  all 256 captures correct, non-target columns and rows are zero on every cycle,
  signature `dd5269bb582b` and 3584 cycles = model.
* Both of the above also pass from random power-up register values.
* Python model cross-check: `tdf_model.py` asserts its own simulated capture equals
  the closed form for all 64 / 256 patterns, independently of the testbench check.

### 4.2 Fault campaign (`tb_tdf_campaign`, target PE(1,1), 64 patterns)

Activated = the fault-free value of the faulty bit made the slow transition
between the launch and capture edges (0->1 for slow-to-rise, 1->0 for slow-to-fall)
**and** the fault effect was present on the node at the capture edge.
Excitation without such a transition (a delta-cycle glitch) is counted separately:
it was seen 0 times for all 258 faults. Detected = signature differs from golden.
Detected-without-real-activation is an error check and never occurred.

This is a **gross-delay** model: the delay (15 ns) is 1.5x the at-speed period, so
every activated transition that propagates is caught. 100% detection of activated
faults is therefore expected, not a strength of the method.

| Fault class | Injected | Activated | in type A | in type B | Detected | Activated, not detected | Never activated |
|---|---|---|---|---|---|---|---|
| target activation reg | 16 | 16 | 16 | 16 | 16 | 0 | 0 |
| target multiplier | 32 | 32 | 32 | 32 | 32 | 0 | 0 |
| target adder | 48 | 48 | 48 | 38 | 48 | 0 | 0 |
| target comparator | 2 | 2 | 1 | 1 | 2 | 0 | 0 |
| target mux output | 48 | 48 | 48 | 48 | 48 | 0 | 0 |
| upper PE psum reg | 48 | 48 | 48 | 0 | 48 | 0 | 0 |
| upper PE delta reg | 48 | 48 | 48 | 48 | 48 | 0 | 0 |
| **total** | **242** | **242** | | | **242** | **0** | **0** |
| control: target weight | 16 | 0 | 0 | 0 | 0 | 0 | 16 |

* The comparator's slow-to-rise is activated only in type A and its slow-to-fall only
  in type B, as designed. Without type B the comparator falling transition would be untested.
* Upper psum is never activated in type B because psum is held there, again as designed.
* Many type-B activations in the multiplier/adder are masked by the bypass mux.
  They are detected anyway through type-A patterns.

**Pattern count** (same campaign):

| Patterns | 8 | 16 | 32 | 64 |
|---|---|---|---|---|
| activated / 242 | 206 | 231 | 241 | 242 |
| detected / 242 | 187 | 229 | 241 | 242 |

At 32 patterns one fault (upper delta bit 4, slow-to-rise) was never activated.
Checked bit by bit in Python: that rising transition does not occur in any of the
first 32 pattern pairs. It is not structurally impossible (473 occurrences in 2000
patterns), but whether its absence is chance (~1e-4 for this bit, ~1–2 % for some
bit among ~120 sites) or a short-range LFSR artefact is **not established**.
64 patterns is the default.

**Timing controls.** With the launch->capture interval at 20 ns or 40 ns (longer
than the 15 ns delay): 0 / 242 activated, 0 / 242 detected. Detection therefore
comes from the at-speed interval, not from a functional difference.

**Existing tests in the TDF build.** `tb_pe`, `tb_pe_array_functional`, `tb_bist`
(4x4, 8x8) and the stuck-at campaign (774/774) pass with `TDF_INJECT` defined.
The stuck-at signatures are bit-identical to the normal build.

### 4.3 Waveform evidence

`waveforms/tdf_STR.vcd`, `waveforms/tdf_STF.vcd`, plotted by `tests/plot_tdf_wave.py`
at the first excited type-A capture:

![slow-to-rise](figures/tdf_STR.png)

Slow-to-rise, adder bit 0: the fault-free bit rises at the launch edge (−10 ns),
but the faulty bit only rises at +5 ns, after the capture edge. psum captures
`321d18` instead of `321d19`.

![slow-to-fall](figures/tdf_STF.png)

Slow-to-fall, adder bit 0: the bit should fall at launch but is still high at capture.
psum captures `902d31` instead of `902d30`.

The short `excited` spike at −50 ns in the slow-to-rise plot is a zero-width delta-cycle
glitch on a slow edge. It is not at a capture edge, and the campaign's real-transition
check (4.2) shows no glitch-only excitation at any capture edge.

## 5. What is **not** claimed

* **Not PE coverage.** The fault list is the target's at-speed launch-to-capture
  paths, at node level (one bit of 7 named nodes plus the upper PE's register
  outputs), not gate level.
* **The target's own psum/delta register outputs are not covered.** They are only
  observable at speed by a PE below, and there is none in a 2x2 group with a row-1
  target. They become "upper PE" faults when the row below is the target.
* **Only PE(1,1) is in the campaign.** The other three targets were verified
  functionally in the four-phase run, but not fault-simulated.
* **No power claim.** In a 2x2 group the upper and left PEs are themselves the other
  phases' targets, so there is no real non-target population. The zero-on-non-target
  schedule is checked as a property; toggle reduction needs a 4x4 or larger array.
* **One fixed fault size (15 ns) and ideal clocks.** No small-delay or path-delay
  analysis, no clock skew, and no Razor delayed-delta clock (Section 2).
* **No real clock controller.** The fast pulse comes from the testbench, not from
  synthesizable logic.
* **The comparator is one node.** Its 24 per-bit XOR paths get no individual at-speed
  transition test: D comes from a random mask, unlike the one-hot differences of the
  stuck-at test.
* **Delays sit at node outputs.** Long carry chains and partial-product paths inside
  the adder and multiplier, the paths that fail first in silicon, are not targeted
  individually.
* **Controller-driven launches.** For row-0 and column-0 targets (three of the four
  phase targets) the launch comes from zero-delay controller outputs. In silicon that
  is a controller-to-PE path, not the paper's upper-PE or left-PE path.
* **No per-pattern diagnosis.** Detection is one end-of-run MISR comparison; the MISR
  aliasing caveat of the stuck-at BIST applies.
* **Simulator-dependent glitch behaviour.** The real-transition check guards the
  counts in this Questa run; delta-cycle ordering can differ in other simulators.

## 6. Next step (not started) and what must change first

Array-wide: tile 2x2 groups over ROWS x COLS, merge with the stuck-at controller
behind one top, rerun the campaign for row-0/col-0 targets with their own fault
lists, and measure toggles on 4x4 or larger. Known issues to fix first (from review):

1. **Launch source is chosen by group row, not array row.** `target_row ? V2 : V1`
   assumes group row 0 is fed by the controller. Array-wide, only array row 0 is; a
   group-row-0 target in a lower group has a real upper PE (in the group above) that
   must hold W = 0 and launch V2. The same applies to columns.
2. **ZERO_W2 was dropped because of the 2x2.** Captured data shifting down passes
   through lower groups' targets, which hold W != 0. In type A (and in type B when the
   shifted delta equals the held psum) those PEs take the MAC path and add W*act. So
   either zero the weights before SHIFT_OUT, or prove act = 0 in every PE on the path.
3. **Bus selection** (`idx == target_col` / `target_row`) must become a per-group
   pattern over the whole array.
4. Rerun the real-transition (glitch) check on the larger array.
