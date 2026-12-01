"""Which errors can the MISR column fold cancel?  (analysis of the XOR-of-rotations fold, no RTL involved)

The fold of one MISR cycle is  XOR over columns c of rotl({psum, delta}, 11*c mod 48).
A rotation is a bijection, so an error confined to ONE column word is never cancelled, at any column
count. Cancellation needs the SAME-shaped error in several columns of one cycle ("common mode"), as a
shared-control fault or a stuck-at on a first-column activation register (it corrupts every column to
its right) would produce. This script tabulates, for the column sets that actually occur:

  kernel dim   dimension of the set of common-mode error vectors the fold maps to zero
               (0 = none; k = 2^k - 1 nonzero cancelling vectors)
  min weight   smallest Hamming weight of a cancelling 48-bit word found, searching error vectors that have
               at most MAX_FREE_BITS set bits (reported as '>N' when none exists up to that size)

Error subspaces:  general  any 48-bit error      A  psum error == delta error (MAC / type-A words)
                  B        delta-only error (psum held, bypass / type-B words)
Column sets:      TDF      the target columns of one phase (c % 2 == parity), worst parity
                  all      every column (no low-power mask, or the stuck-at BIST)
                  suffix   columns c..C-1 for the worst c (a stuck-at on an activation register at column c)

Usage: python tests/fold_masking.py [COLS ...]        (default: 4 8 16 24 25 32 48 49 50 96)
"""
import itertools
import sys

WIDTH, HALF, STEP = 48, 24, 11
MASK = (1 << WIDTH) - 1
MAX_FREE_BITS = 3


def rotl(v, a):
    a %= WIDTH
    return ((v << a) | (v >> (WIDTH - a))) & MASK


def odd_rotations(columns):
    """Rotation amounts used an odd number of times (equal rotations cancel pairwise)."""
    parity = {}
    for c in columns:
        r = (c * STEP) % WIDTH
        parity[r] = parity.get(r, 0) ^ 1
    return [r for r, odd in parity.items() if odd]


def fold(e, rotations):
    out = 0
    for r in rotations:
        out ^= rotl(e, r)
    return out


def rank(vectors):
    basis = {}
    for v in vectors:
        while v:
            top = v.bit_length() - 1
            if top in basis:
                v ^= basis[top]
            else:
                basis[top] = v
                break
    return len(basis)


SUBSPACES = {
    "general": ([1 << i for i in range(WIDTH)], lambda bits: bits),
    "A": ([(1 << i) | (1 << (i + HALF)) for i in range(HALF)], None),
    "B": ([1 << i for i in range(HALF)], None),
}


def kernel_dim(rotations, basis):
    return len(basis) - rank([fold(b, rotations) for b in basis])


def min_cancelling_weight(rotations, basis):
    """Smallest word weight of a nonzero cancelling error built from <= MAX_FREE_BITS basis vectors."""
    best = None
    for size in range(1, MAX_FREE_BITS + 1):
        for combo in itertools.combinations(range(len(basis)), size):
            e = 0
            for i in combo:
                e ^= basis[i]
            if e and fold(e, rotations) == 0:
                w = bin(e).count("1")
                best = w if best is None else min(best, w)
        if best is not None:
            return best
    return None


def worst_over(sets, basis):
    worst_k, worst_w = 0, None
    for columns in sets:
        rot = odd_rotations(columns)
        k = kernel_dim(rot, basis) if rot else len(basis)
        if k > worst_k:
            worst_k = k
        if k > 0:
            w = min_cancelling_weight(rot, basis)
            if w is not None and (worst_w is None or w < worst_w):
                worst_w = w
    return worst_k, worst_w


def main():
    cols_list = [int(v) for v in sys.argv[1:]] or [4, 8, 16, 24, 25, 32, 48, 49, 50, 96]
    print(f"single-column errors: never cancelled (rotation is a bijection) at any column count")
    print(f"common-mode errors, kernel dimension / smallest cancelling word weight found (<= {MAX_FREE_BITS} free bits; '-' = none found)")
    for sub_name, (basis, _) in SUBSPACES.items():
        print(f"\nsubspace {sub_name}  ({len(basis)}-dim)")
        print(f"{'COLS':>5} | {'TDF targets':>13} | {'all columns':>13} | {'suffix c..C-1':>14}")
        for cols in cols_list:
            tdf = [[c for c in range(cols) if c % 2 == p] for p in (0, 1)]
            tdf = [t for t in tdf if t]
            allc = [list(range(cols))]
            suffix = [list(range(c0, cols)) for c0 in range(cols)]
            row = []
            for sets in (tdf, allc, suffix):
                k, w = worst_over(sets, basis)
                row.append(f"{k:>3} / {('-' if w is None else str(w)):>3}")
            print(f"{cols:>5} | {row[0]:>13} | {row[1]:>13} | {row[2]:>14}")
    print("\nrotation amounts repeat every 48 columns (11 is coprime to 48); a column set in which every rotation")
    print("occurs an even number of times (e.g. all of 96 columns) cancels EVERY identical error.")


if __name__ == "__main__":
    main()
