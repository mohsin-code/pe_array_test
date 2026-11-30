"""Independent behavioural model of the PE-array BIST (no RTL structure reused).

Computes, from the test method alone, what a fault-free array must produce:
  * the LFSR pattern words,
  * the captured response of every pattern (identical for all PEs),
  * the MISR signature and the number of clock cycles of the whole run.

Usage:  python tests/bist_model.py ROWS COLS NUM_MAC_PATTERNS [out_dir]
Writes  <out_dir>/golden_R<ROWS>_C<COLS>_P<NUM_MAC>.txt   : "<signature hex> <patterns> <cycles>"
        <out_dir>/patterns_P<NUM_MAC>.txt               : per pattern "<A hex> <W hex> <P hex>"
Defaults match the RTL parameters (8b weight/act, 24b psum).
"""
import os
import sys

ACT_W, WEIGHT_W, PSUM_W = 8, 8, 24
LFSR_W, LFSR_STEPS = 64, 64
LFSR_MASK = (1 << 63) | (1 << 61) | (1 << 60) | 1
LFSR_SEED = 0xACE15EED1234ABCD
MISR_W = 2 * PSUM_W
MISR_MASK = (1 << 47) | (1 << 21) | (1 << 20) | 1
ROTATE_STEP = 11


def lfsr_advance(state):
    for _ in range(LFSR_STEPS):
        msb = (state >> (LFSR_W - 1)) & 1
        state = (state << 1) & ((1 << LFSR_W) - 1)
        if msb:
            state ^= LFSR_MASK
    return state


def rotl(value, amount, width):
    amount %= width
    return ((value << amount) | (value >> (width - amount))) & ((1 << width) - 1)


def fold_columns(psum, delta, cols):
    word = (psum << PSUM_W) | delta
    out = 0
    for c in range(cols):
        out ^= rotl(word, c * ROTATE_STEP, MISR_W)
    return out


def misr_step(sig, data):
    msb = (sig >> (MISR_W - 1)) & 1
    sig = (sig << 1) & ((1 << MISR_W) - 1)
    if msb:
        sig ^= MISR_MASK
    return sig ^ data


def patterns(num_mac):
    """Yield (is_mac, act, weight, psum, delta) for every pattern, in test order."""
    state = LFSR_SEED
    for index in range(num_mac + PSUM_W + 1):
        state = lfsr_advance(state)
        act = state & ((1 << ACT_W) - 1)
        weight = (state >> ACT_W) & ((1 << WEIGHT_W) - 1)
        psum = (state >> (ACT_W + WEIGHT_W)) & ((1 << PSUM_W) - 1)
        if index < num_mac:
            yield True, act, weight, psum, psum
        else:
            bit = index - num_mac
            delta = psum ^ (1 << bit) if bit < PSUM_W else (~psum) & ((1 << PSUM_W) - 1)
            yield False, act, weight, psum, delta


def run(rows, cols, num_mac):
    sig, cycles, count = 0, 0, 0
    shift_max = max(rows, cols)
    mask = (1 << PSUM_W) - 1
    for is_mac, act, weight, psum, delta in patterns(num_mac):
        count += 1
        if is_mac:
            captured = (weight * act + psum) & mask
            bottom_psum, bottom_delta = captured, captured
            cycles += 1 + rows + shift_max + rows + 1 + rows + rows
        else:
            bottom_psum, bottom_delta = psum, delta
            cycles += 1 + rows + rows + rows + 1 + rows
        for _ in range(rows):  # one sample per shift-out edge
            sig = misr_step(sig, fold_columns(bottom_psum, bottom_delta, cols))
    return sig, count, cycles


def main():
    rows, cols, num_mac = (int(x) for x in sys.argv[1:4])
    out_dir = sys.argv[4] if len(sys.argv) > 4 else "data/bist"
    os.makedirs(out_dir, exist_ok=True)
    sig, count, cycles = run(rows, cols, num_mac)
    with open(os.path.join(out_dir, f"golden_R{rows}_C{cols}_P{num_mac}.txt"), "w") as f:
        f.write(f"{sig:012x} {count} {cycles}\n")
    with open(os.path.join(out_dir, f"patterns_P{num_mac}.txt"), "w") as f:
        for _, act, weight, psum, _ in patterns(num_mac):
            f.write(f"{act:02x} {weight:02x} {psum:06x}\n")
    print(f"R{rows} C{cols} P{num_mac}: signature={sig:012x} patterns={count} cycles={cycles}")


if __name__ == "__main__":
    main()
