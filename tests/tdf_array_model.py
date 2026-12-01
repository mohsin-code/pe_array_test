"""Cycle-level fault-free model of the ROWS x COLS transition-delay BIST
(tdf_array_controller). Functional only: says nothing about timing.

Four phases by global parity: phase p targets every PE with r % 2 == p >> 1 and
c % 2 == p & 1. Before launch, target columns hold V2 in target rows and V1 in the
other rows; target rows hold A1 in target columns and A2 in the others. Every
target's capture is checked against the closed form:
  type A: psum = delta = W*A2 + P2      type B: delta = D, psum = P1

Observe last row (OBSERVE=1): the MISR takes one extra sample AT the capture edge, of the bottom row's
psum/delta, which were launched one fast interval earlier. It exercises the register-output -> fold -> MISR
path at speed, the last row's only at-speed observation (interior rows are observed by the PE below).

Usage: python tests/tdf_array_model.py ROWS COLS NUM_PATTERNS NUM_PHASES FIRST_PHASE [out_dir [OBSERVE]]
Writes <out_dir>/tdfa_golden_R<r>_C<c>_N<n>_PH<ph>_F<f>[_O1].txt : "<signature hex> <patterns> <cycles> <checks>"
"""
import os
import sys

from bist_model import ACT_W, WEIGHT_W, PSUM_W, LFSR_SEED, MISR_W, ROTATE_STEP, lfsr_advance, misr_step, rotl

MASK = (1 << PSUM_W) - 1


class Array:
    def __init__(self, rows, cols):
        self.rows, self.cols = rows, cols
        self.w = [[0] * cols for _ in range(rows)]
        self.a = [[0] * cols for _ in range(rows)]
        self.p = [[0] * cols for _ in range(rows)]
        self.d = [[0] * cols for _ in range(rows)]

    def edge(self, wt_en, main_en, psum_en, w_in, a_in, p_in, d_in):
        R, C = self.rows, self.cols
        nxt = [[0] * C for _ in range(R)]
        for r in range(R):
            for c in range(C):
                up_p = self.p[r - 1][c] if r else p_in[c]
                up_d = self.d[r - 1][c] if r else d_in[c]
                mac = (self.w[r][c] * self.a[r][c] + up_p) & MASK
                nxt[r][c] = mac if up_p == up_d else up_d
        new_w = [[self.w[r - 1][c] if r else w_in[c] for c in range(C)] for r in range(R)]
        new_a = [[self.a[r][c - 1] if c else a_in[r] for c in range(C)] for r in range(R)]
        if wt_en:
            self.w = new_w
        if main_en:
            self.a = new_a
            self.d = [row[:] for row in nxt]
            if psum_en:
                self.p = [row[:] for row in nxt]

    def fold(self):
        out = 0
        for c in range(self.cols):
            word = (self.p[self.rows - 1][c] << PSUM_W) | self.d[self.rows - 1][c]
            out ^= rotl(word, c * ROTATE_STEP, MISR_W)
        return out


def run(rows, cols, num_patterns, num_phases, first_phase, observe=False, stats=None):
    arr = Array(rows, cols)
    shift_d_len = max(rows, cols)
    lfsr, sig, cycles, checks = LFSR_SEED, 0, 0, 0
    for phase in range(first_phase, first_phase + num_phases):
        pr, pc = phase >> 1, phase & 1
        target_col = [c % 2 == pc for c in range(cols)]
        target_row = [r % 2 == pr for r in range(rows)]
        for index in range(num_patterns):
            type_a = index % 2 == 0
            lfsr = lfsr_advance(lfsr)
            a1, a2 = lfsr & 0xFF, (lfsr >> ACT_W) & 0xFF
            w = (lfsr >> 2 * ACT_W) & 0xFF
            p1 = (lfsr >> (2 * ACT_W + WEIGHT_W)) & MASK
            lfsr = lfsr_advance(lfsr)
            x, p2 = lfsr & MASK, (lfsr >> PSUM_W) & MASK
            dval = p1 ^ (x | 1)
            v1 = (p1, dval) if type_a else (p1, p1)
            v2 = (p2, p2) if type_a else (p1, dval)
            cycles += 2  # LOAD_A, LOAD_B

            def cols_bus(value):
                return [value if target_col[c] else 0 for c in range(cols)]

            def rows_bus(value):
                return [value if target_row[r] else 0 for r in range(rows)]

            def pos(length, k):  # chain position the value injected at cycle k ends in
                return length - 1 - k

            zc, zr = [0] * cols, [0] * rows
            for _ in range(rows):  # ZERO_W
                arr.edge(1, 0, 0, zc, zr, zc, zc)
            for k in range(rows):  # SHIFT_PD: psum = delta = per-row psum value
                r = pos(rows, k)
                val = (v2 if target_row[r] else v1)[0]
                arr.edge(0, 1, 1, zc, zr, cols_bus(val), cols_bus(val))
            for k in range(shift_d_len):  # SHIFT_D: delta per row, activations per column
                r, c = pos(shift_d_len, k), pos(shift_d_len, k)
                dv = ((v2 if target_row[r] else v1)[1]) if r < rows else 0
                av = ((a1 if target_col[c] else a2)) if c < cols else 0
                arr.edge(0, 1, 0, zc, rows_bus(av), cols_bus(dv), cols_bus(dv))
            for k in range(rows):  # LOAD_W
                r = pos(rows, k)
                arr.edge(1, 0, 0, cols_bus(w if target_row[r] else 0), zr, cols_bus(v1[0]), cols_bus(v1[1]))
            launch = v1 if target_row[0] else v2
            before = [(arr.p[rows - 1][c], arr.d[rows - 1][c]) for c in range(cols)]
            arr.edge(0, 1, int(type_a), zc, rows_bus(a2 if target_col[0] else 0),
                     cols_bus(launch[0]), cols_bus(launch[1]))
            if stats is not None:  # bottom-row register bit transitions at the LAUNCH edge (what the sample observes)
                for c in range(cols):
                    if target_row[rows - 1] and target_col[c]:
                        for kind, old, new in (("psum", before[c][0], arr.p[rows - 1][c]), ("delta", before[c][1], arr.d[rows - 1][c])):
                            for b in range(PSUM_W):
                                ob, nb = (old >> b) & 1, (new >> b) & 1
                                if ob != nb:
                                    key = (kind, b, "rise" if nb else "fall")
                                    stats[key] = stats.get(key, 0) + 1
            if observe:  # OBSERVE: the MISR samples the bottom row at the capture edge, before the capture update
                sig = misr_step(sig, arr.fold())
            arr.edge(0, 1, int(type_a), zc, zr, cols_bus(v2[0]), cols_bus(v2[1]))  # CAPTURE
            want_p = ((w * a2 + p2) & MASK) if type_a else p1
            want_d = ((w * a2 + p2) & MASK) if type_a else dval
            for r in range(rows):
                for c in range(cols):
                    if target_row[r] and target_col[c]:
                        got = (arr.p[r][c], arr.d[r][c])
                        assert got == (want_p, want_d), (rows, cols, phase, index, r, c, got, (want_p, want_d))
                        checks += 1
            for _ in range(rows):  # ZERO_W2
                arr.edge(1, 0, 0, zc, zr, cols_bus(v2[0]), cols_bus(v2[1]))
            for _ in range(rows):  # SHIFT_OUT
                sig = misr_step(sig, arr.fold())
                arr.edge(0, 1, int(type_a), zc, zr, cols_bus(v2[0]), cols_bus(v2[1]))
            cycles += 5 * rows + shift_d_len + 2
    return sig, num_patterns * num_phases, cycles, checks


def main():
    rows, cols, num_patterns, num_phases, first_phase = (int(v) for v in sys.argv[1:6])
    out_dir = sys.argv[6] if len(sys.argv) > 6 else "data/bist"
    observe = len(sys.argv) > 7 and int(sys.argv[7]) != 0
    os.makedirs(out_dir, exist_ok=True)
    sig, count, cycles, checks = run(rows, cols, num_patterns, num_phases, first_phase, observe)
    name = f"tdfa_golden_R{rows}_C{cols}_N{num_patterns}_PH{num_phases}_F{first_phase}{'_O1' if observe else ''}.txt"
    with open(os.path.join(out_dir, name), "w") as f:
        f.write(f"{sig:012x} {count} {cycles} {checks}\n")
    print(f"TDF array R{rows} C{cols} N{num_patterns} PH{num_phases} F{first_phase}: "
          f"signature={sig:012x} patterns={count} cycles={cycles} target_capture_checks={checks}")


if __name__ == "__main__":
    main()
