"""Plot the launch/capture window of a TDF waveform dump (tb_tdf_cell +WAVE=STR|STF).

Usage: python tests/plot_tdf_wave.py waveforms/tdf_STR.vcd docs/figures/tdf_STR.png
Finds the first type-A capture edge (MAC path selected) at which the injected
adder fault is excited, and
plots the clock, controller state, adder bit 0 (fault-free vs delayed), the
excitation flag and the target PE's captured psum around it.
"""
import sys

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

CAPTURE_STATE = 8
WANTED = {
    "clk": "tb_tdf_cell.clk",
    "fast": "tb_tdf_cell.fast_clock_request",
    "state": "u_tdf_controller.state",
    "adder_raw": "u_tdf_adder.value_in[0]",
    "adder_late": "u_tdf_adder.value_out[0]",
    "excited": "u_tdf_adder.excited",
    "type_a": "u_tdf_controller.is_type_a",
    "psum": "g_col[1].u_pe.psum_reg",
}


def parse_vcd(path):
    ids, scope, changes, time = {}, [], {}, 0
    with open(path) as f:
        for line in f:
            tok = line.split()
            if not tok:
                continue
            if tok[0] == "$scope":
                scope.append(tok[2])
            elif tok[0] == "$upscope":
                scope.pop()
            elif tok[0] == "$var":
                name = tok[4] + (tok[5] if tok[5].startswith("[") and ":" not in tok[5] else "")
                ids.setdefault(tok[3], []).append(".".join(scope + [name]))
            elif tok[0].startswith("#"):
                time = int(tok[0][1:])
            elif tok[0][0] in "01xz" and len(tok) == 1:
                changes.setdefault(tok[0][1:], []).append((time, tok[0][0]))
            elif tok[0][0] == "b":
                changes.setdefault(tok[1], []).append((time, tok[0][1:]))
    series = {}
    for key, suffix in WANTED.items():
        for code, names in ids.items():
            if any(n.endswith(suffix) for n in names):
                series[key] = changes.get(code, [])
                break
    return series


def value_at(trace, t):
    v = "x"
    for when, val in trace:
        if when > t:
            break
        v = val
    return v


def to_int(v):
    try:
        return int(v, 2)
    except ValueError:
        return None


def main():
    vcd, out = sys.argv[1], sys.argv[2]
    s = parse_vcd(vcd)
    scale = 1000  # VCD time unit is ps (1ns/1ps timescale)
    edges = [t for t, v in s["clk"] if v == "1"]
    capture = None
    for t in edges:
        st = to_int(value_at(s["state"], t - 1))
        exc = value_at(s["excited"], t - 1)
        if st == CAPTURE_STATE and exc == "1" and value_at(s["type_a"], t - 1) == "1":
            capture = t
            break
    if capture is None:
        sys.exit("no excited capture edge found")
    lo, hi = capture - 70 * scale, capture + 50 * scale

    def bit0(trace):
        return [(t, int(v == "1")) for t, v in trace]

    rows = [
        ("clk", [(t, int(v == "1")) for t, v in s["clk"]]),
        ("fast_clock_request", [(t, int(v == "1")) for t, v in s["fast"]]),
        ("adder bit0 (fault-free)", bit0(s["adder_raw"])),
        ("adder bit0 (with TDF)", bit0(s["adder_late"])),
        ("fault excited", [(t, int(v == "1")) for t, v in s["excited"]]),
    ]
    fig, axes = plt.subplots(len(rows) + 2, 1, figsize=(10, 7), sharex=True)
    for ax, (name, trace) in zip(axes, rows):
        pts = [(lo, value_at([(t, v) for t, v in trace], lo))] + [(t, v) for t, v in trace if lo < t < hi]
        xs = [(t - capture) / scale for t, _ in pts] + [(hi - capture) / scale]
        ys = [v for _, v in pts] + [pts[-1][1]]
        ax.step(xs, ys, where="post", color="#1f4e79")
        ax.set_ylim(-0.3, 1.3)
        ax.set_yticks([])
        ax.set_ylabel(name, rotation=0, ha="right", va="center", fontsize=9)
    for ax, key, label in ((axes[-2], "state", "controller state"), (axes[-1], "psum", "target psum_reg")):
        trace = [(t, v) for t, v in s[key] if lo < t < hi]
        start = (lo, value_at(s[key], lo))
        for (t0, v), (t1, _) in zip([start] + trace, trace + [(hi, None)]):
            ax.axvspan((t0 - capture) / scale, (t1 - capture) / scale, fill=False, edgecolor="#1f4e79")
            iv = to_int(v)
            txt = (str(iv) if key == "state" else f"{iv:06x}") if iv is not None else v
            ax.text(((t0 + t1) / 2 - capture) / scale, 0.5, txt, ha="center", va="center", fontsize=8)
        ax.set_yticks([])
        ax.set_ylabel(label, rotation=0, ha="right", va="center", fontsize=9)
    for ax in axes:
        ax.axvline(0, color="#c00000", lw=0.8, ls="--")
        ax.axvline(-10, color="#7f7f7f", lw=0.8, ls=":")
    axes[-1].set_xlabel("time relative to capture edge (ns); grey = launch edge, red = capture edge")
    fig.suptitle(f"{vcd}: state 7 = LAUNCH, 8 = CAPTURE, 9 = SHIFT_OUT", fontsize=10)
    fig.tight_layout()
    fig.savefig(out, dpi=120)
    print(f"{out}: capture edge at {capture / scale:.0f} ns")


if __name__ == "__main__":
    main()
