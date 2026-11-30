# PE Array Functional-Path BIST

Verilog-2001 test architecture for a low-power (ThUnderVolt-style) weight-stationary
systolic PE array. Follows Lee, Lee, Kang, *A Robust Test Architecture for Low-Power
AI Accelerators* (IEEE TCAD 2025): test data travels through the functional paths,
and the only DFT control added to the array is one psum clock gate. An on-chip LFSR
generates the patterns and a MISR compacts the responses into a signature.

**Status:** stuck-at test implemented and verified. 41 patterns (802 cycles on 4x4)
detect 774/774 injected stuck-at faults. Transition-delay (launch/capture) test
verified on a single 2x2 cell: 242/242 injected delay faults at the target PE
detected with 64 patterns, 0 when the capture is not at speed. Not yet array-wide.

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
- [docs/VERIFICATION_LOG.md](docs/VERIFICATION_LOG.md): every verification run
