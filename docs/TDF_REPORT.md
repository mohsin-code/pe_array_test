# Transition-Delay Testing: Launch/Capture Report

Scope: Sections 1–5 cover the verified single-PE / 2x2 reference (`tdf_controller.v`),
kept unchanged as a regression reference. Sections 6–11 cover the generalization to
ROWS x COLS arrays (`tdf_array_controller.v`): verification, area, the row-0 launch timing and
the controller output stage, the last-row observation, the MISR fold and column count, and the
remaining limitations.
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
* **The target's own psum/delta register outputs are not covered.** (2x2 reference only; in the array
  the last row's outputs are observed by the capture-edge sample, Section 9.) They are only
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
`pe.v`, `pe_array.v` and the logic of the stuck-at BIST and the 2x2 reference are unchanged (the two controllers gained elaboration checks only). The 2x2 reference still raises its clock request during CAPTURE, the late protocol of Section 8.4.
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
last row/column (R-1,C-1), last row (R-1,0). Results below are for the final default
configuration (`REGISTER_OUTPUTS=1`, `OBSERVE_LAST_ROW=1`, log run 44); the glitch and
attribution text further down was measured on the combinational controller (log run 37)
and is kept as the record of why the output stage exists.

| Size | Site | Injected | Activated | Detected | Undetected | glitch captures |
|---|---|---|---|---|---|---|
| 4x4 | (0,0) | 242 | 242 | 242 | 0 | 0 |
| 4x4 | (0,1) | 242 | 242 | 242 | 0 | 0 |
| 4x4 | (1,1) | 338 | 338 | 338 | 0 | 0 |
| 4x4 | (3,3) | 338 | 338 | 338 | 0 | 0 |
| 4x4 | (3,0) | 338 | 338 | 338 | 0 | 0 |
| 3x5 | (0,0) | 242 | 242 | 242 | 0 | 0 |
| 3x5 | (0,1) | 242 | 242 | 242 | 0 | 0 |
| 3x5 | (1,1) | 338 | 338 | 338 | 0 | 0 |
| 3x5 | (2,4) | 338 | 338 | 338 | 0 | 0 |
| 3x5 | (2,0) | 338 | 338 | 338 | 0 | 0 |

Classes: target activation (16), multiplier (32), adder (48), comparator (2), mux (48);
upper psum/delta Q (48 + 48) where r > 0; own psum/delta Q (48 + 48) where r < R-1, or on
the last row with `OBSERVE_LAST_ROW=1` (Section 9). Row-0 sites have no upper Q (242);
interior and last-row sites have both (338). The weight negative control was 16 injected,
0 activated, 0 detected at every site. **Timing control** (launch-to-capture 20 ns
> 15 ns delay), 4x4 (1,1): 0 / 338 activated, 0 detected, both for the target phase only
(`run_tdf_campaigns.bat`, regression) and for all four phases (log run 32, matching the
positive run). Evidence: `waveforms/tdf_array_campaign.log` (generated by the committed
`scripts/run_tdf_campaigns.bat`, all 10 sites with per-class lines) and
`waveforms/tdf_array_control_allphases.log`.

**Glitch captures** are captures where the fault effect appears without a real slow
transition. With the output stage (default) there are none at any of the 10 sites. The
combinational controller (`REGISTER_OUTPUTS=0`, kept as a regression control) gave 62 / 71
glitch-seen fault runs at the two row-0 sites in the earlier sweep and 227 glitch captures at
4x4 (0,0) in the current regression. The remainder of this subsection describes that
baseline. It is non-zero only at row-0 sites, only for the adder and mux classes. The bit sampling itself is not racy: the raw bit is read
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

**Per-capture attribution (log run 37).** The fault-free run records a trace:
- every PE's psum/delta registers after each capture edge
- every MISR input word
- the signature after each pattern

Each capture of each faulty run is classed real (slow transition and excited), glitch
(excited, no slow transition) or none, and compared with the trace: faulty value captured
anywhere in the array, this pattern's MISR input changed, signature differs afterwards.
Two testbench shadow MISRs use the `misr.v` update rule. One takes every input and must
equal the RTL signature, which validates it. The other takes only the real captures'
inputs, with glitch and none patterns replaced by the fault-free input. Since the MISR is
linear, a fault is **detected by real activation** exactly when this second shadow differs
from golden. That rules out glitch and real contributions cancelling or substituting
for each other.

| Site (4x4 and 3x5 alike) | Class | Real captures, MISR input changed | Glitch captures, faulty value captured / MISR input changed | First MISR change from a glitch (faults) | Detected by real captures alone |
|---|---|---|---|---|---|
| (0,0) | adder | 377 | 133 / 133 | 9 | 48 / 48 |
| (0,0) | mux | 787 | 94 / 94 | 5 | 48 / 48 |
| (0,1) | adder | 382 | 125 / 125 | 12 | 48 / 48 |
| (0,1) | mux | 759 | 111 / 111 | 2 | 48 / 48 |
| all other sites | all | — | 0 / 0 | 0 | all |

Over all 10 sites and 84 class rows:
- detected but not by real captures alone: 0
- MISR aliasing (input changed, signature equal at the end): 0
- unexplained (a none capture that changed state or MISR input): 0
- shadow MISR equal to the RTL signature on every fault run

So glitch captures at row 0 **do** latch faulty values and change the MISR, and for 14
faults at each row-0 site they change it first. But every one of the 2612 site/fault detections
also holds with real captures alone. 242/242 and 338/338 are now measured, not argued.

Records: `waveforms/tdf_records_R<r>_C<c>_S<row>_<col>.csv`, one line per excited or
differing capture. Columns: site, fault PE, class, bit, polarity, phase, pattern, type,
capture class, slow transition, excited, faulty value captured, MISR input changed,
signature differs after.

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
- **The last row has no PE below.** Its own psum/delta outputs were not observed at speed
  by anything and were left out of the fault list. The capture-edge MISR sample of Section 9
  now observes them; last-row sites include them (338 faults, not 242).
- A campaign that runs only the target phase understates coverage; the 290 figure is
  a per-phase number, not a PE number.

## 7. Area and complexity

Out-of-context synthesis, Vivado, Artix-7 xc7a100tcsg324-1, default synthesis settings,
one Vivado process per design (`scripts/vivado/run_area.sh`, output `analysis/area.txt`).
21 configurations: the controller sizes, the output-stage and observe variants, and the no-fault PE/array runs added after review. DSP = 0 is read from the utilization table (the multiplier maps to LUTs); the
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
| `tdf_array_controller` 2x2 (default) | 528 | 354 | 0 |
| `tdf_array_controller` 4x4 (default) | 500 | 354 | 0 |
| `tdf_array_controller` 8x8 (default) | 492 | 354 | 0 |
| `tdf_array_controller` 16x16 (default) | 584 | 354 | 0 |
| `tdf_array_controller` 32x24 (default) | 632 | 354 | 0 |
| same, `REGISTER_OUTPUTS=0` (combinational) 2x2 / 4x4 / 8x8 / 16x16 / 32x24 | 492 / 443 / 493 / 585 / 635 | 279 | 0 |
| same, `OBSERVE_LAST_ROW=0` 4x4 / 8x8 | 498 / 492 | 353 | 0 |

"default" is `REGISTER_OUTPUTS=1`, `OBSERVE_LAST_ROW=1`. 21 designs; the controllers contain no PEs.

Controller overhead relative to the **no-fault** array (default controllers):

| Size | Ratio | TDF controller | Stuck-at controller | Both |
|---|---|---|---|---|
| 4x4 | LUT | 500 / 1700 = 29.4 % | 291 / 1700 = 17.1 % | 791 / 1700 = 46.5 % |
| 4x4 | FF | 354 / 1027 = 34.5 % | 247 / 1027 = 24.1 % | 601 / 1027 = 58.5 % |
| 8x8 | LUT | 492 / 6788 = 7.2 % | 340 / 6788 = 5.0 % | 832 / 6788 = 12.3 % |
| 8x8 | FF | 354 / 4099 = 8.6 % | 247 / 4099 = 6.0 % | 601 / 4099 = 14.7 % |

Against the fault-ports-live array (the first version of this table) the LUT ratios were
about half as large. Those figures were wrong and are withdrawn. The stuck-at injection logic
costs about 145 LUT per PE (251 - 106), which is 58 % of the PE LUTs when left live.

The FF ratios do not change with the denominator, since the injection logic is combinational.
The controllers are a large fraction of a 4x4 array and a small one from 8x8 upward. With a
fixed FF count and LUTs growing O(ROWS + COLS), the ratio falls roughly as 1 / (ROWS x COLS).

- **PE overhead: zero.** The TDF test adds no PE logic. The one psum clock gate per array
  already exists for the stuck-at BIST.
- **FF are constant in the array size**: 354 in the default controller from 2x2 to 32x24 (FSM,
  counters, pattern registers, LFSR, MISR, and the output stage). Without the output stage 279.
- **LUT grows slowly**: 500 at 4x4 to 632 at 32x24 (492 at 8x8), from the per-lane bus masks and
  the MISR fold, O(ROWS + COLS). At the same size (2x2) the default array controller is
  528 - 396 = +132 LUT and +75 FF over the 2x2 reference.
- **Cost of the output stage** (Section 8): +74 FF (279 to 353). LUTs change by no more than
  3 except one outlier at 4x4 (443 to 498); there is no trend with size.
- **Cost of the capture-edge sample** (Section 9): +1 FF and 0 to +2 LUT (4x4: 498 to 500 LUT,
  353 to 354 FF; 8x8: 492 LUT unchanged, 353 to 354 FF).
- The stuck-at controller's new column check adds no logic (291 and 340 LUT, 247 FF, unchanged).
- The "both" column assumes the two controllers stay separate. The LFSR, MISR and fold
  could be shared, but no merged controller was built or measured.
- **Test time:** `4 phases x patterns x (5*ROWS + max(ROWS, COLS) + 4)` slow cycles plus
  one fast interval per pattern; 4x4: 7168 cycles, 8x8: 13312 cycles at 64 patterns. The
  output stage and the capture-edge sample add no cycles. Deferred, not done: skip ZERO_W
  after the first pattern, shorten SHIFT_D.

**What these numbers are and are not.** They are LUT/FF counts from out-of-context
FPGA synthesis, used only as a relative yardstick between designs. They are not:
- post-place-and-route results (no placement, routing, timing closure or I/O)
- ASIC cell area (no standard-cell library, no gate-equivalent conversion)
- timing results: no fmax or path delay was reported or checked, so nothing here says
  the 10 ns at-speed period is achievable
- power: the latch-based ICG clock gates map to FPGA LUT/FF logic, not real gated clocks

The `tdf_node` delay model is a plain wire without `TDF_INJECT`, so it adds nothing in any
row. The stuck-at injection logic is included in the "fault ports live" rows only.

## 8. Row-0 launch timing and the controller output stage

### 8.1 The concern

Originally every array-facing control was a combinational decode of the 4-bit `state` register: the
clock-gate enables (`wt_en`, `main_en`, `psum_en`), the fast-clock request, and the psum, delta,
weight and activation buses (a case on state, then static per-lane parity masks). For an interior
target the upstream is a PE register. For a **row-0 target the upstream is the controller bus**: after
the launch edge the value passes state clk-to-Q, the decode, the fan-out to all lanes, the PE
comparator, mux and adder, and must reach the capture register within one fast interval.

### 8.2 What was measured

Out-of-context Vivado synthesis (Artix-7), 10 ns clock, **no placement**
(`scripts/vivado/launch_timing.tcl`, `scripts/vivado/pe_timing.tcl`, `analysis/launch_timing.txt`).
These are logic levels and unplaced delay estimates in FPGA fabric. They are not silicon timing.

| Path | Combinational outputs | Registered outputs (`REGISTER_OUTPUTS=1`) |
|---|---|---|
| controller psum/delta bus, from state/phase flops | 7 levels, 6.08 ns (4x4; 32x24 combinational was measured once in log run 39, not kept in `analysis/launch_timing.txt`) | 1 level, 2.32 ns |
| controller clock enables | 1 level, 2.69 ns | 0 levels, 1.45 ns (from flops) |
| controller fast-clock request | 1 level, 2.58 ns | 0 levels, 1.45 ns |
| controller worst register-to-register | 4.7 ns | 5.7 ns |
| PE upstream path (`psum_in`/`delta_in` to the PE registers) | 8 levels, 3.18 ns | same |
| PE product path (`act_reg` to the PE registers), the PE's own critical path | 11 levels, 8.34 ns | same |

Row-0 launch path, estimated as controller bus plus PE upstream path: **about 9.3 ns combinational**
(93 % of the 10 ns window) against 8.3 ns for the worst interior path (83 %), and **about 5.5 ns
registered**, below the interior worst. Not in these numbers: the lane fan-out wire across COLS
columns (it grows with array width), clock-gate insertion delay, clock skew and placement.
Vivado also re-encoded `state` into 6 flops, so a transient analysis of the binary 0111 to 1000
change (LAUNCH to CAPTURE) describes the RTL, not the netlist.

### 8.3 The five questions

1. **Can the state decode settle before the launch edge?** The pre-launch value does, with a whole
   slow interval (40 ns). The binding check is the post-launch value reaching the capture register
   before the capture edge, and the controller decode sits on that path.
2. **Can the clock-gate enable meet setup?** Probably, comfortably: it is a 1-level decode, and
   `main_en` and `psum_en` have the same value in LAUNCH and CAPTURE and `wt_en` is 0 in both, so
   nothing really switches in the fast interval, only hazards settle. The physical check also loses
   the insertion delay of the gated subtree below the ICG, which is **not analysed**. With
   registered outputs the enables come straight from flops.
3. **Is the clock glitch-free?** By the ICG protocol yes: the latch is transparent only while `clk`
   is low, so enable glitches settled before the rising edge are harmless. If setup were missed at
   the capture edge: a spurious `wt_en` loads zeros (benign, ZERO_W2 re-zeroes the weights); a
   dropped `main_en` loses the capture (yield loss, and it masks detection); a spurious `psum_en` in
   type B makes psum capture D instead of holding P1 (fails a good chip). The behavioural
   `clock_gate.v` is fine for simulation. For an ASIC it should map to a library ICG cell behind the
   same wrapper; on an FPGA a latch and AND on a clock net is not acceptable (use BUFGCE or
   clock enables). Not done.
4. **Is there enough margin?** The row-0 target is tested with less slack than the interior
   (9.3 against 8.3 ns, estimated). The transition is still launched and captured, so the
   campaign counts do not change, but in silicon this means either false fails at row 0 or a
   relaxed test period for every PE, which lowers small-delay sensitivity everywhere. Registered,
   row 0 is no longer the longest at-speed path.
5. **Can the launch control be registered without changing the sequence?** Yes: one output
   pipeline stage, proven by lockstep below.

### 8.4 Implementation (`REGISTER_OUTPUTS`, default 1)

- The enables, the four pre-mask bus values and the fast-clock request pass through one flop
  stage; the per-lane parity masks are applied after the flops with a delayed copy of the phase.
- The array therefore sees the FSM one cycle late. `busy`, `done`, the MISR sample enable and the
  MISR clear are delayed to match; `array_state` and `array_phase` expose the delayed view to
  testbenches. `start` is ignored while `busy` is high.
- `fast_clock_request` is raised **one interval before** the fast interval (in the LAUNCH state in
  the combinational mode), so a clock controller can see it ahead of the launch edge. Earlier the
  request was a decode of the state after the launch edge, which a real clock controller could not
  have used.
- `REGISTER_OUTPUTS=0` keeps the combinational decode. `tdf_controller.v` (the 2x2 reference) is
  unchanged.
- Invariants: signatures, cycle counts, intervals and the four-phase sequence are identical in both
  modes. Legitimately changed: the testbench clock model (the request seen before an edge picks the
  next interval) and the testbench probes (`array_state`).
- Cost: see Section 7, +74 flops (279 to 353), LUT change within about 3 except the 2x2 (492 to 528) and 4x4 (443 to 498) points.

### 8.5 Evidence

- `tb_tdf_launch_lockstep`: two controllers run together; every array-facing output of the
  registered one equals the combinational one's output one cycle earlier, on every cycle of two
  back-to-back runs, including `busy`, `done`, the clock request, the delayed state and the MISR
  signature; final cycle counts equal. 12 configurations (2x2, 4x4, 3x5, 5x3, 8x8, no low-power mask,
  one phase, 1x3, 3x1, 2x8, and two with the last-row sample off).
- `tb_tdf_array` in both modes against the same goldens, nine sizes plus 1x3 and 3x1 (not 2x26 / 2x50): identical signatures and cycles.
- Row-0 campaign site (0,0), 4x4: glitch captures 227 (combinational) to 0 (registered); real captures,
  MISR-input changes and 242/242 detection identical. The sweep shows 0 glitch captures at all 10 sites.
- The simulation result is not a silicon claim: it removes a zero-delay hazard of the model.
  In silicon, hazard-induced excitations can exist on every row.

### 8.6 What is still not done

- Placed timing, clock-tree insertion delay, library ICG cells, hold checks on the short
  flop-to-flop paths into `act_reg`/`delta_reg`, and replication of the bus flops: each drives
  COLS lanes, a long net at 24 to 32 columns.
- The new flops should sit in the same clock-skew group as the PE gated leaves, so row-0
  launches see the same clock latency as interior launches.
- All controller paths are timed at the fast period when one clock serves both (worst estimate
  5.7 ns); a real flow needs those constraints reviewed.
- The on-chip clock controller itself is still a testbench model.

## 9. Last-row observation

### 9.1 The gap

An own psum/delta output fault (register Q node) of a PE in row r < ROWS-1 is observed at speed by
the PE below, which captures one fast interval later. For the **last row there is no PE below**:
the outputs go to the controller fold and the MISR, which was sampled only during SHIFT_OUT, after
ZERO_W2, many slow cycles later. A 15 ns delay had long settled. These faults (psum 48, delta 48
per last-row site) were outside the campaign and the report said so.

### 9.2 Options considered

- A second fast interval after the capture edge with a sample at its end: rejected. It needs three
  consecutive at-speed edges, a second request interval, and a different activation definition.
- A virtual extra row, or reordering ZERO_W2 after SHIFT_OUT: rejected (hardware; shifting with
  W != 0 corrupts the values).
- **Chosen: one extra MISR sample at the capture edge** (`OBSERVE_LAST_ROW`, default 1). The bottom
  row's psum/delta were launched one fast interval earlier, so the MISR plays the part of the PE
  below. No new state, no cycle, no change to the clock request; the existing activation definition
  (raw bit before launch and at capture, fault effect present at capture) applies unchanged.

### 9.3 Evidence

- Model and RTL agree in both output modes at 2x2, 2x4, 4x2, 4x4, 3x5, 5x3, 2x8, 8x2, 8x8 and,
  newly in RTL, 1x3 and 3x1 (they were checked in the model only before).
  `OBSERVE_LAST_ROW=0` reproduces the earlier signatures bit for bit; the 2x2 reference gate runs
  with it at 0.
- Every one of the 24 psum and delta bits of a bottom-row target makes both a rising and a falling
  transition at the launch edge, in the 64 patterns (bit-transition counts from `tests/tdf_array_model.py` stats; psum only in type A), and the campaigns activate all 96 output faults at the four last-row sites (48/48 + 48/48).
- Last-row site (3,3), 4x4, all four phases:

  | Run | Injected | Activated | Detected | Undetected |
  |---|---|---|---|---|
  | sample on (default) | 338 (242 + 96 output faults) | 338 | 338 | 0 |
  | control: sample off, classes forced in | 338 | 338 | 242 | 96 |
  | control: launch-to-capture 20 ns | 338 | 0 | 0 | 338 |

  With the sample off all 96 output faults are activated but not detected: the sample is the cause.
  At 20 ns nothing is activated or detected: detection comes from the at-speed interval.
- Final sweep (log run 44): last-row sites 4x4 (3,3), (3,0) and 3x5 (2,4), (2,0): 338 injected,
  338 activated, 338 detected, 0 undetected, 0 glitch captures. Row-0 sites stay at 242/242.
- Per-capture attribution covers the extra sample (R+1 samples per pattern). For these faults
  "faulty value captured in a register" is 0 by construction (the register is correct, its output
  net is late); the MISR input changes instead.

### 9.4 Limits

- The path bottom-row Q, wire to the controller, XOR fold tree, MISR flop is now a **functional-speed
  path**. In silicon a slow path there fails a good chip; nothing in zero-delay simulation checks it
  and it is not analysed here.
- The sample reads the whole bottom row, all columns, every pattern. Faults elsewhere that reach
  the bottom row's post-launch values also change it; the attribution tables count those.
- The shift-out remains a slow observation of the captured values.
- Cost: +1 flop and 0 to +2 LUT (Section 7).

## 10. MISR fold and column count

### 10.1 What the fold guarantees

The fold of one MISR cycle is the XOR over columns c of the 48-bit word {psum, delta} rotated left
by `11*c mod 48`.

- **An error confined to one column word is never cancelled, at any column count**, because a
  rotation is a bijection. Every single-PE fault of the TDF fault list is of this kind: the late
  value is latched into the faulty PE's own column; the one case that reaches the next column, a
  late activation, is consumed only after ZERO_W2 has zeroed the weights. So the per-PE TDF
  coverage claims do not depend on COLS (campaign at 2x26; model/RTL signature agreement at 2x50, below).
- **The same error in several columns of one cycle can cancel.** That is what a shared control
  fault, or a stuck-at on a first-column activation register in the stuck-at BIST (it corrupts
  every column to its right with the same error), produces. Neither campaign injects a shared
  control fault.

### 10.2 How much can cancel (`tests/fold_masking.py`, `analysis/fold_masking.txt`)

Kernel dimension of the common-mode error map (0 = nothing cancels) and the smallest cancelling
word weight found (searching up to 3 free bits; `-` = none found). Worst case over the column sets
that occur: the target columns of a phase, all columns, and every suffix c..C-1.

| COLS | TDF targets | all columns | suffix | note |
|---|---|---|---|---|
| 4 | 2 / - | 3 / - | 3 / - | cancelling patterns exist but need many set bits |
| 24 | 22 / - | 23 / - | 23 / - | no cancelling pattern of weight <= 3 |
| 32 | 16 / 3 | 16 / 3 | 23 / 3 | weight-3 patterns cancel |
| 48 | 46 / 2 | 47 / 2 | 47 / 2 | every rotation used once: even-weight errors cancel |
| 96 | 48 / 1 | 48 / 1 | 48 / 1 | every rotation twice: **every identical error cancels** |

(general 48-bit errors; the psum == delta subspace of type-A words and the delta-only subspace of
type-B words are in the file.) **The 24-column bound comes from the type-A subspace**, not from
the general row: there the kernel is 22 (targets) / 23 (all) with smallest cancelling weight 4
(a 2-free-bit common-mode error cancels), and 24 is where the rotations stay distinct modulo
24 (the `fold_rotations_distinct` check). The "no pattern of weight <= 3" entry holds for
general words only. Rotation amounts repeat every 48 columns, and type-A words repeat
every 24.

### 10.3 Measured

Stuck-at campaign (`tb_fault_campaign`, ROWS=2, site PE(0,0), 258 faults), `analysis/stuckat_wide_columns.log`:

| COLS | 24 | 26 | 32 | 48 | 50 | 96 |
|---|---|---|---|---|---|---|
| detected | 258 | 258 | 258 | **242** | 258 | **242** |

At 48 and 96 columns exactly the 16 activation-register faults (node 1, 8 bits x 2 polarities) escape:
0 of 16 detected; every other node is 100 %. At 50 columns the same faults are detected, but a fault
at column 2 (48 columns to its right) is predicted to escape by the suffix analysis; that site was
not run.

TDF array at 2x26 and 2x50 with `ALLOW_WIDE_COLS=1`: model and RTL agree (signatures `c12c24915686`
and `7313ab049944` without the last-row sample). Campaign at 2x26, site PE(1,13), all four phases: injected 338, activated 338, detected 338, undetected 0, 0 glitch captures (log run 46).

### 10.4 Decision

- **Kept the rotation fold.** The structural alternative (weight column c by `x^c` modulo the MISR
  polynomial, which is irreducible) removes every cancelling pattern up to the 3 and 4 column sets
  searched, but costs 2.6x the fold XORs at 24 columns and 9x at 48 as direct multiplies; a radix-2
  tree is cheaper but was not built. The fold now sits on the at-speed observation path, so depth
  matters too.
- **Both controllers reject COLS > 24 at elaboration** (`COLS` where two columns share a rotation
  modulo 24 for psum == delta words). `ALLOW_WIDE_COLS=1` lifts the check. For the **TDF** controller
  that is justified for the single-PE fault model; for the **stuck-at BIST** the measured escape at 48
  and 96 columns means it should not be used beyond 24 columns, and the check, which the stuck-at
  controller did not have, was added.
- Not claimed: arbitrary-width stuck-at coverage, any coverage of shared-control faults (clock gate
  enables, row buses), any column count above 24 without `ALLOW_WIDE_COLS`.

## 11. Remaining limitations

Section 5 still applies to the single-PE / 2x2 reference. For the array:

**What the simulations are**
- Simulation of an RTL model with an injected gross-delay fault (one size, 15 ns, 1.5x the at-speed
  period) at node outputs, ideal clocks. Not gate-level, not post-layout, not silicon. No
  small-delay or path-delay analysis, no Razor delayed-delta clock (Section 2).
- A golden model matching the RTL shows functional consistency only, not timing.
- The on-chip clock controller is still a testbench model. The request is now raised one interval
  early, which a real controller can use, but no synthesizable controller was built.

**Coverage claims**
- Campaign sites are sampled: on 4x4 and 3x5 the corner (0,0), row-0 (0,1), interior (1,1),
  last row and column; one wide site (2x26, (1,13)). No 8x8 campaign, no interior column-0 site above the last
  row and no last-column interior site.
- Phases depend on each other: an own-psum fault of a target is masked in its own phase and
  detected in the phase where the PE below is the target (Section 6.3). Dropping or reordering
  phases loses faults.
- Weight registers are outside the at-speed domain by design (control class: never activated).
- Detection is one end-of-run signature comparison: no per-pattern or per-fault diagnosis.
- Shared-control faults (clock-gate enables, row buses) produce identical errors in many columns;
  neither campaign injects them (Section 10).

**Timing (not analysed)**
- Placed timing, clock-tree insertion delay, library ICG cells, hold checks, fan-out of the registered
  bus flops to COLS lanes (Section 8.6).
- The last-row observation adds a functional-speed path (bottom-row register, wire to the controller, XOR
  fold, MISR flop). Nothing in zero-delay simulation checks it (Section 9.4).
- Row-0 and column-0 targets are launched by controller flops, not by a PE register; the path is
  now a flop-to-PE path like an interior launch but through the controller's lane fan-out.
- A hazard that is a zero-delay artefact of the model was removed (Section 8.5); hazard-induced
  excitations exist in silicon on every row.

**Column count and the MISR fold (Section 10)**
- The fold never cancels an error confined to one column word, so single-PE TDF coverage does not
  depend on COLS (campaign at 2x26; model/RTL agreement at 2x50). Identical errors in several columns can cancel; the
  stuck-at BIST misses its 16 activation-register faults at 48 and 96 columns (measured).
- Both controllers reject COLS > 24 unless `ALLOW_WIDE_COLS=1`, which is only justified for the
  single-PE TDF fault model. A fault at column 2 of a 50-column stuck-at array is predicted to
  escape (48 columns to its right); not run.
- Not built: a fold that weights columns by powers of x modulo the MISR polynomial (removes every
  cancelling pattern searched, at 2.6x the fold XORs for 24 columns as direct multiplies).

**Other**
- ROWS = 1 and COLS = 1 arrays pass the array testbench (1x3, 3x1) but have no fault campaign.
- No merged top with the stuck-at controller; the two controllers keep separate LFSR/MISR copies.
- Test-time optimisations (skip the per-pattern ZERO_W, shorten SHIFT_D) are not done.
