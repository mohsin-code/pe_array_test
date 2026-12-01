# PE Array Functional-Path BIST

Verilog-2001 test architecture for a low-power (ThUnderVolt-style) weight-stationary
systolic PE array. Follows Lee, Lee, Kang, *A Robust Test Architecture for Low-Power
AI Accelerators* (IEEE TCAD 2025): test data travels through the functional paths,
and the only DFT control added to the array is one psum clock gate. An on-chip LFSR
generates the patterns and a MISR compacts the responses into a signature.

**Status:** stuck-at test implemented and verified. 41 patterns (802 cycles on 4x4)
detect 774/774 injected stuck-at faults. The transition-delay (launch/capture) test
works for ROWS x COLS arrays (checked from 1x3 to 8x8 against an independent model, and at
2x26 / 2x50). In fault campaigns on 4x4 and 3x5 arrays every injected delay fault is activated
and detected with 64 patterns per phase (excluding the 16 weight-register faults per site, which are
injected as a negative control and never activated), and none is detected when the capture is not at
speed. These are simulation results with an injected gross-delay model, not gate-level or
silicon timing results; limits are in [docs/TDF_REPORT.md](docs/TDF_REPORT.md).

## Layout

```
rtl/       design (packages, common, pe, array, controllers, top)
sim/       self-checking testbenches  tb_<module>.v
tests/     bist_model.py — independent Python golden model
scripts/   run_regression.bat, questa/build_sim_lib.do
data/bist/ generated golden signatures and pattern lists
docs/      DESIGN.md, VERIFICATION.md, SIMULATION.md
waveforms/ build logs and VCD dumps (not tracked)
```

## Requirements

- Questa Intel FPGA Edition 2021.2 (or any Questa/ModelSim with Verilog-2001)
- Python 3

## Quick start (cmd)

```bat
cd /d <path-to-repo>
set QUESTA_BIN=<questa-install>\win64
scripts\run_regression.bat
```

This compiles into the Questa library `work`, generates the golden files, and runs
every testbench. Every result line should read `PASS`.

## Documentation

- [docs/DESIGN.md](docs/DESIGN.md): architecture, test sequence, LFSR/MISR, limitations
- [docs/VERIFICATION.md](docs/VERIFICATION.md): testbenches, results, fault coverage
- [docs/SIMULATION.md](docs/SIMULATION.md): individual commands and options
- [docs/TDF_REPORT.md](docs/TDF_REPORT.md): transition-delay launch/capture report
- [docs/TDF_ARRAY_ARCHITECTURE.md](docs/TDF_ARRAY_ARCHITECTURE.md): how the test generalizes to ROWS x COLS
- [docs/VERIFICATION_LOG.md](docs/VERIFICATION_LOG.md): every verification run
