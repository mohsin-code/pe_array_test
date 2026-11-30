"""Cycle-level fault-free model of the 2x2 transition-delay BIST (tdf_controller).

Simulates the four PEs edge by edge from the PE equations and the controller
schedule, compacts the shift-out into the MISR, and checks every target capture
against the closed-form expectation:
  type A: psum = delta = W*A2 + P2      type B: delta = D, psum = P1

This is a functional model only: it says nothing about timing.

Usage: python tests/tdf_model.py NUM_PATTERNS NUM_PHASES FIRST_PHASE [out_dir]
Writes <out_dir>/tdf_golden_N<n>_PH<phases>_F<first>.txt : "<signature hex> <patterns> <cycles>"
"""
import os
import sys

from bist_model import ACT_W, WEIGHT_W, PSUM_W, LFSR_SEED, MISR_W, ROTATE_STEP, lfsr_advance, misr_step, rotl

ROWS = COLS = 2
MASK = (1 << PSUM_W) - 1


def fold(psum_bottom, delta_bottom):
    out = 0
    for c in range(COLS):
        out ^= rotl((psum_bottom[c] << PSUM_W) | delta_bottom[c], c * ROTATE_STEP, MISR_W)
    return out


class Array:
    def __init__(self):
        self.w = [[0] * COLS for _ in range(ROWS)]
        self.a = [[0] * COLS for _ in range(ROWS)]
        self.p = [[0] * COLS for _ in range(ROWS)]
        self.d = [[0] * COLS for _ in range(ROWS)]

    def edge(self, wt_en, main_en, psum_en, w_in, a_in, p_in, d_in):
        nxt = [[0] * COLS for _ in range(ROWS)]
        for r in range(ROWS):
            for c in range(COLS):
                up_p = self.p[r - 1][c] if r else p_in[c]
                up_d = self.d[r - 1][c] if r else d_in[c]
                mac = (self.w[r][c] * self.a[r][c] + up_p) & MASK
                nxt[r][c] = mac if up_p == up_d else up_d
        new_w = [[self.w[r - 1][c] if r else w_in[c] for c in range(COLS)] for r in range(ROWS)]
        new_a = [[self.a[r][c - 1] if c else a_in[r] for c in range(COLS)] for r in range(ROWS)]
        if wt_en:
            self.w = new_w
        if main_en:
            self.a = new_a
            self.d = [row[:] for row in nxt]
            if psum_en:
                self.p = [row[:] for row in nxt]


def run(num_patterns, num_phases, first_phase):
    arr = Array()
    lfsr = LFSR_SEED
    sig = 0
    cycles = 0
    checks = 0
    for phase in range(first_phase, first_phase + num_phases):
        tr, tc = phase >> 1, phase & 1
        for index in range(num_patterns):
            type_a = index % 2 == 0
            lfsr = lfsr_advance(lfsr)
            a1 = lfsr & 0xFF
            a2 = (lfsr >> ACT_W) & 0xFF
            w = (lfsr >> 2 * ACT_W) & 0xFF
            p1 = (lfsr >> (2 * ACT_W + WEIGHT_W)) & MASK
            lfsr = lfsr_advance(lfsr)
            x = lfsr & MASK
            p2 = (lfsr >> PSUM_W) & MASK
            dval = p1 ^ (x | 1)
            v1 = (p1, dval) if type_a else (p1, p1)
            v2 = (p2, p2) if type_a else (p1, dval)
            cycles += 2  # LOAD_A, LOAD_B (no array clocks)

            def column(value):
                return [value if c == tc else 0 for c in range(COLS)]

            def row(value):
                return [value if r == tr else 0 for r in range(ROWS)]

            zeros_c, zeros_r = [0] * COLS, [0] * ROWS
            for _ in range(ROWS):  # ZERO_W
                arr.edge(1, 0, 0, zeros_c, zeros_r, zeros_c, zeros_c)
            for _ in range(ROWS):  # SHIFT_PD
                arr.edge(0, 1, 1, zeros_c, zeros_r, column(p1), column(p1))
            for k in range(COLS):  # SHIFT_D
                act = (a1 if tc else 0) if k == 0 else (a2 if tc else a1)
                arr.edge(0, 1, 0, zeros_c, row(act), column(v1[0]), column(v1[1]))
            for k in range(ROWS):  # LOAD_W
                weight = w if (k == 0) == (tr == 1) else 0
                arr.edge(1, 0, 0, column(weight), zeros_r, column(v1[0]), column(v1[1]))
            launch = v2 if tr else v1
            arr.edge(0, 1, int(type_a), zeros_c, row(a2 if tc == 0 else 0), column(launch[0]), column(launch[1]))
            arr.edge(0, 1, int(type_a), zeros_c, zeros_r, column(v2[0]), column(v2[1]))  # CAPTURE
            want_p = ((w * a2 + p2) & MASK) if type_a else p1
            want_d = ((w * a2 + p2) & MASK) if type_a else dval
            got_p, got_d = arr.p[tr][tc], arr.d[tr][tc]
            assert (got_p, got_d) == (want_p, want_d), (phase, index, got_p, got_d, want_p, want_d)
            checks += 1
            for _ in range(ROWS):  # SHIFT_OUT
                sig = misr_step(sig, fold([arr.p[1][c] for c in range(COLS)], [arr.d[1][c] for c in range(COLS)]))
                arr.edge(0, 1, int(type_a), zeros_c, zeros_r, column(v2[0]), column(v2[1]))
            cycles += 2 * ROWS + COLS + ROWS + 2 + ROWS
    return sig, num_patterns * num_phases, cycles, checks


def main():
    num_patterns, num_phases, first_phase = (int(x) for x in sys.argv[1:4])
    out_dir = sys.argv[4] if len(sys.argv) > 4 else "data/bist"
    os.makedirs(out_dir, exist_ok=True)
    sig, count, cycles, checks = run(num_patterns, num_phases, first_phase)
    name = f"tdf_golden_N{num_patterns}_PH{num_phases}_F{first_phase}.txt"
    with open(os.path.join(out_dir, name), "w") as f:
        f.write(f"{sig:012x} {count} {cycles}\n")
    print(f"TDF N{num_patterns} PH{num_phases} F{first_phase}: signature={sig:012x} "
          f"patterns={count} cycles={cycles} capture_checks={checks}")


if __name__ == "__main__":
    main()
