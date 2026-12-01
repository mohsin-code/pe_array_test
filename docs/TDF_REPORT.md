# Transition-Delay Testing: Launch/Capture Report

Scope: Sections 1–5 cover the verified single-PE / 2x2 reference (`tdf_controller.v`),
kept unchanged as a regression reference. Sections 6–8 cover the generalization to
ROWS x COLS arrays (`tdf_array_controller.v`), its verification, and its area.
Results are simulation results on an RTL model with an injected delay fault model,
plus out-of-context FPGA synthesis counts. They are not gate-level, post-layout or
silicon timing results.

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

## 6. Array generalization (ROWS x COLS)

Design: [TDF_ARRAY_ARCHITECTURE.md](TDF_ARRAY_ARCHITECTURE.md). The three review issues
that used to be listed here were fixed as follows:

1. **Launch source by global row/column parity.** Before launch, target rows hold V2 and
   other rows V1 in target columns; in target rows, target columns hold A1 and others A2.
   The controller drives V1 on the launch edge only if row 0 is a target, and A2 only if
   column 0 is a target. Every non-row-0 target is launched by a real upper PE.
2. **ZERO_W2 restored** (ROWS weight-clock cycles) before every SHIFT_OUT. With W = 0
   every PE computes `next = up.delta`, so shift-out is faithful.
3. **Per-lane parity masks** on the flattened buses: one sequence generator per bus kind
   plus a parity mask per lane, O(ROWS + COLS).

New files: `rtl/controllers/tdf_array_controller.v`, `rtl/top/pe_tdf_array_top.v`,
`tests/tdf_array_model.py`, `sim/tb_tdf_array.v`, `sim/tb_tdf_array_campaign.v`.
`pe.v`, `pe_array.v`, the stuck-at BIST and the 2x2 reference are unchanged.
Cycles per pattern: `5*ROWS + max(ROWS, COLS) + 4` (2x2: 16, against 14 in the reference).

### 6.1 Functional verification (`tb_tdf_array`, 64 patterns x 4 phases)

Per run the testbench checks:
- every clock interval (FAST only before capture edges)
- zeros on non-target lanes every cycle
- every target capture of every phase against the closed form
- a pre-launch state assertion (weights, activations, psum, delta per the parity rule)
  and a post-launch V2 check on upper PEs
- signature, cycles and captures against `tdf_array_model.py`; the rerun is identical
- slow-to-rise and slow-to-fall adder faults detected with the exact bit wrong
- a weight-register negative control and one stuck-at fault in the same build

| Size | Signature | Result |
|---|---|---|
| 2x2 | `dd5269bb582b` | PASS, equal to the 2x2 reference signature (`+REFERENCE` gate) |
| 2x4 | `3c3790f77a75` | PASS |
| 4x2 | `b29b765a40ee` | PASS |
| 4x4 | `df692e3e437a` | PASS, 7168 cycles, 1024 target captures |
| 3x5 | `f4071a333e06` | PASS |
| 5x3 | `75c3d2f5fb88` | PASS |
| 2x8 | `75a5ff887b23` | PASS |
| 8x2 | `eca52b378fce` | PASS |
| 8x8 | `2a7d870a89dd` | PASS, 13312 cycles, 4096 target captures |

All sizes matched the model on the first RTL run. Random power-up init passes on 4x4,
3x5 (regression) and 8x8 (log run 23).

**Register toggle ratio** during the test (masked `LOW_POWER_MASK=1` vs unmasked
baseline `LOW_POWER_MASK=0`): 4x4 5.06 % vs 10.05 %, 8x8 4.65 % vs 9.27 %,
3x5 5.59 % vs 11.08 %. This is a register-toggle count in RTL simulation, not a power
estimate.

### 6.2 Fault campaigns (`tb_tdf_array_campaign`, all four phases, 64 patterns)

Same definitions as 4.2. Sites per size: corner (0,0), row-0 (0,1), interior (1,1),
last row/column (R-1,C-1), last row (R-1,0).

| Size | Site | Injected | Activated | Detected | Undetected | glitch-seen |
|---|---|---|---|---|---|---|
| 4x4 | (0,0) | 242 | 242 | 242 | 0 | 62 |
| 4x4 | (0,1) | 242 | 242 | 242 | 0 | 71 |
| 4x4 | (1,1) | 338 | 338 | 338 | 0 | 0 |
| 4x4 | (3,3) | 242 | 242 | 242 | 0 | 0 |
| 4x4 | (3,0) | 242 | 242 | 242 | 0 | 0 |
| 3x5 | (0,0) | 242 | 242 | 242 | 0 | 62 |
| 3x5 | (0,1) | 242 | 242 | 242 | 0 | 71 |
| 3x5 | (1,1) | 338 | 338 | 338 | 0 | 0 |
| 3x5 | (2,4) | 242 | 242 | 242 | 0 | 0 |
| 3x5 | (2,0) | 242 | 242 | 242 | 0 | 0 |

Classes: target activation (16), multiplier (32), adder (48), comparator (2), mux (48);
upper psum/delta Q (48 + 48) where r > 0; own psum/delta Q (48 + 48) where r < R-1.
Interior sites have both, hence 338. The weight negative control was 16 injected,
0 activated, 0 detected at every site. **Timing control** (launch-to-capture 20 ns
> 15 ns delay), 4x4 (1,1): 0 / 338 activated, 0 detected, both for the target phase only
(`run_tdf_campaigns.bat`, regression) and for all four phases (log run 32, matching the
positive run). Evidence: `waveforms/tdf_array_campaign.log` (generated by the committed
`scripts/run_tdf_campaigns.bat`, all 10 sites with per-class lines) and
`waveforms/tdf_array_control_allphases.log`.

**glitch-seen** counts fault runs in which at least one capture edge saw the fault
effect without a real slow transition. It is non-zero only at row-0 sites, only for
the adder and mux classes. The bit sampling itself is not racy: the raw bit is read
before each edge, after a stable interval of at least 10 ns. The mechanism (from the
independent review) is a **zero-width hazard at the launch edge**:
- At row 0 the target's psum_in comes from the controller: state register, state
  decode, the combinational bus logic, the lane mask. The product comes from act_reg
  through the multiplier. These are different numbers of delta cycles deep, so the
  adder output briefly holds a mix of old and new operands.
- `tdf_node`'s asymmetric delay (`#(15,0)` / `#(0,15)`) passes the fast edge at once
  and delays the slow one, so a zero-width pulse in the slow direction becomes a 15 ns
  excitation that is still present at the capture edge 10 ns later.

At interior rows both adder operands come from PE registers, and there are no hazards.

Is 242/242 at row-0 sites trustworthy? Every adder and mux fault there was activated
by a real transition in a type-A pattern (in A = 48). In type A, the capture register
takes the faulty value, the MAC path is selected, psum and delta both carry the
error, and shift-out with W = 0 is faithful. So a real type-A activation is enough
for detection, apart from MISR aliasing. This is an **argument, not a measurement**:
the detected-without-activation check (0 occurrences) is per fault run over all
patterns, not per capture. It cannot show which capture caused the signature
difference. Per-capture attribution (compare each target capture with the closed form,
and count wrong captures without a real transition separately) is not implemented.

This is an artefact of the zero-delay RTL plus the fault model, not an RTL bug. But it
points to a real silicon risk: the row-0 launch goes through combinational state
decode. LAUNCH (`4'd7`) to CAPTURE (`4'd8`) flips all four state bits, and the decoded
value fans out across the array width (Section 8).

### 6.3 Masking finding

With only the target phase run (4x4 site (1,1)), detection was **290 / 338**:
all 48 own-psum-Q faults were activated but none was detected.

Cause: the own psum Q output of a target is observed only through the PE below,
which is a non-target with W = 0 in that phase. With W = 0 the PE below computes
`0*act + psum_in` on the MAC path and `delta_in` on the bypass path. After a type-A
launch psum_in == delta_in, so both paths give the same value and a late psum bit
cannot change the PE below's capture. In type B psum is held, so there is no transition.

These faults are detected in the phase where the PE below is the target: there it is
an "upper psum Q" fault, observed through a W != 0 MAC. With all four phases run,
338 / 338.

Implications:
- **Per-phase coverage is not additive by PE.** A PE's full fault list needs its own
  phase and the phase of the PE below. Dropping or reordering phases (e.g. to save test
  time) would lose own-psum-Q faults.
- **The last row has no PE below.** Own psum/delta Q of last-row PEs feed only the
  MISR through shift-out, not an at-speed path, so they are outside this fault list
  (the (R-1, *) sites above list upper Q, not own Q).
- A campaign that runs only the target phase understates coverage; the 290 figure is
  a per-phase number, not a PE number.

## 7. Area and complexity

Out-of-context synthesis, Vivado, Artix-7 xc7a100tcsg324-1, default synthesis settings,
one Vivado process per design (`scripts/vivado/run_area.sh`, output `analysis/area.txt`).
14 configurations: the 11 originally planned plus 3 no-fault PE/array runs added after
review. DSP = 0 is read from the utilization table (the multiplier maps to LUTs); the
script now stops with an error if the DSP row is missing instead of defaulting to 0.

`pe.v` and `pe_array.v` contain the stuck-at `inject()` muxes and the row/column fault
decode. These are simulation-only but are not under an `ifdef`. With the `fault_*` pins as
live top-level ports they cannot be removed in synthesis. The **no-fault** rows synthesize
through `scripts/vivado/area_wrappers.v`, which ties `fault_*` to 0 as in silicon. They are
the correct denominator for overhead.

| Design | LUT | FF | DSP |
|---|---|---|---|
| one PE, no-fault | 106 | 64 | 0 |
| `pe_array` 4x4, no-fault | 1700 | 1027 | 0 |
| `pe_array` 8x8, no-fault | 6788 | 4099 | 0 |
| one PE, fault ports live | 251 | 64 | 0 |
| `pe_array` 4x4, fault ports live | 3628 | 1027 | 0 |
| `pe_array` 8x8, fault ports live | 16677 | 4099 | 0 |
| stuck-at `test_controller` 4x4 | 291 | 247 | 0 |
| stuck-at `test_controller` 8x8 | 340 | 247 | 0 |
| `tdf_controller` 2x2 reference | 396 | 279 | 0 |
| `tdf_array_controller` 2x2 | 491 | 279 | 0 |
| `tdf_array_controller` 4x4 | 444 | 279 | 0 |
| `tdf_array_controller` 8x8 | 494 | 279 | 0 |
| `tdf_array_controller` 16x16 | 586 | 279 | 0 |
| `tdf_array_controller` 32x24 | 636 | 279 | 0 |

Controller overhead relative to the **no-fault** array:

| Size | Ratio | TDF controller | Stuck-at controller | Both |
|---|---|---|---|---|
| 4x4 | LUT | 444 / 1700 = 26.1 % | 291 / 1700 = 17.1 % | 735 / 1700 = 43.2 % |
| 4x4 | FF | 279 / 1027 = 27.2 % | 247 / 1027 = 24.1 % | 526 / 1027 = 51.2 % |
| 8x8 | LUT | 494 / 6788 = 7.3 % | 340 / 6788 = 5.0 % | 834 / 6788 = 12.3 % |
| 8x8 | FF | 279 / 4099 = 6.8 % | 247 / 4099 = 6.0 % | 526 / 4099 = 12.8 % |

Against the fault-ports-live array (the first version of this table) the LUT ratios were
about half as large (TDF 12.2 % at 4x4, 3.0 % at 8x8). Those figures were wrong and
are withdrawn. The stuck-at injection logic costs about 145 LUT per PE (251 - 106),
which is 58 % of the PE LUTs when left live.

The FF ratios do not change, since the injection logic is combinational. The controllers
are a large fraction of a 4x4 array and a small one from 8x8 upward. With a fixed FF count
and LUTs growing O(ROWS + COLS), the ratio falls roughly as 1 / (ROWS x COLS).

- **PE overhead: zero.** The TDF test adds no PE logic. The one psum clock gate per array
  already exists for the stuck-at BIST.
- **FF constant (279)** from 2x2 to 32x24: FSM, counters, pattern registers, LFSR and MISR
  do not depend on array size.
- **LUT grows slowly** (444 to 636 from 4x4 to 32x24) from the per-lane bus muxes and the
  MISR fold, O(ROWS + COLS) as predicted. At the same size (2x2), generalizing costs
  491 - 396 = +95 LUT (+24 %) over the reference; FF are equal. The 2x2 instance (491)
  is larger than 4x4 (444); this was not investigated.
- The "both" column assumes the two controllers stay separate. The LFSR, MISR and fold
  could be shared, but no merged controller was built or measured.
- **Test time:** `4 phases x patterns x (5*ROWS + max(ROWS, COLS) + 4)` slow cycles plus
  one fast interval per pattern; 4x4: 7168 cycles, 8x8: 13312 cycles at 64 patterns.
  Deferred, not done: skip ZERO_W after the first pattern, shorten SHIFT_D.

**What these numbers are and are not.** They are LUT/FF counts from out-of-context
FPGA synthesis, used only as a relative yardstick between designs. They are not:
- post-place-and-route results (no placement, routing, timing closure or I/O)
- ASIC cell area (no standard-cell library, no gate-equivalent conversion)
- timing results: no fmax or path delay was reported or checked, so nothing here says
  the 10 ns at-speed period is achievable
- power: the latch-based ICG clock gates map to FPGA LUT/FF logic, not real gated clocks

The `tdf_node` delay model is a plain wire without `TDF_INJECT`, so it adds nothing in any
row. The stuck-at injection logic is included in the "fault ports live" rows only.

## 8. Remaining limitations (array)

Section 5 still applies. In addition:
- **Campaigns sample sites.** 5 sites on 4x4 and on 3x5, not every PE, and not 8x8.
  No column-0 site above the last row ((1,0)) and no last-column interior site ((1,C-1)).
- **Row-0 detection rests on an argument** (6.2): glitch attribution is per fault run,
  not per capture.
- **Row-0 launch path in silicon** goes through combinational state decode (all four
  state bits flip from LAUNCH to CAPTURE) and a COLS-wide fanout. The ICG enables for
  the capture edge are also decoded from state and lie on the at-speed path. Neither
  is analysed. Follow-up (not done): register the four bus values, decoded one cycle
  ahead, so row-0 launches come from a register like the PE-to-PE launches.
- **No parameter guards.** FIRST_PHASE + NUM_PHASES must be <= 4 (`phase` is 2 bits;
  otherwise the run never ends); NUM_PATTERNS >= 2 for any type-B pattern (the
  comparator 1->0 case); the pattern counter is 16 bits.
- **ROWS = 1 or COLS = 1** checked in the Python model only, not in RTL simulation.
- **Last-row own psum/delta Q** are not on an at-speed path (6.3).
- **Row-0 and column-0 targets** are launched by zero-delay controller outputs, not by
  a PE-to-PE path.
- **MISR fold** rotates column c by `11*c mod 48`; at COLS >= 25 column 24 swaps the psum
  and delta halves and can cancel in type A. Area was measured up to 32x24, simulation
  up to 8x8.
- **No merged top** with the stuck-at controller, and no synthesizable at-speed clock
  controller.
- The golden model matching the RTL shows functional consistency only, not timing.
