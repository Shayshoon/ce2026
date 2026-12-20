#!/usr/bin/env python3
"""
Model of the deferred ("lazy") rotations in keccakf1600.S, and generator for round B.

Round A (half_row_a) skips the rho rotations: each word goes into chi unrotated, and the
rotation differences go into the free barrel shift of bic/eor. Each output word is
stored still owing a right rotation: pending[offset] = the rho amount of the third chi input.

Round B reads those words and folds the pending rotations into the shifts it already has:
  - parity:  every word is xored in the "frame" of the row-0 word of its column/half,
             i.e. the parity register holds ror^-1(true parity, pending of the row-0 word)
  - theta:   the mixing terms are computed from parities in those frames, and are
             themselves stored in a frame (the frame of their first operand)
  - theta eor + rho: eor a, D, L, ror #(pending(L) - frame(D)), then ror a, #(rho + frame(D))

This script
  1. reads the half_row_a lines and the round constants from keccakf1600.S,
  2. computes every shift amount of round B, and the pre-rotation of round A's constants,
  3. checks the whole permutation (24 rounds, done the way the asm does it) against a
     plain reference Keccak-f[1600] on random states,
  4. prints the round B macro lines to paste into keccakf1600.S.

usage: python3 lazy_rot.py
"""
import random
import re
import sys

M = 0xFFFFFFFF


def ror(x, n):
    n &= 31
    return ((x >> n) | (x << (32 - n))) & M if n else x


# ---------------------------------------------------------------- reference keccak-f[1600]
RC64 = [
    0x0000000000000001, 0x0000000000008082, 0x800000000000808A, 0x8000000080008000,
    0x000000000000808B, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
    0x000000000000008A, 0x0000000000000088, 0x0000000080008009, 0x000000008000000A,
    0x000000008000808B, 0x800000000000008B, 0x8000000000008089, 0x8000000000008003,
    0x8000000000008002, 0x8000000000000080, 0x000000000000800A, 0x800000008000000A,
    0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
]
RHO = [[0, 36, 3, 41, 18], [1, 44, 10, 45, 2], [62, 6, 43, 15, 61],
       [28, 55, 25, 21, 56], [27, 20, 39, 8, 14]]  # RHO[x][y]


def rol64(x, n):
    n %= 64
    return ((x << n) | (x >> (64 - n))) & (2**64 - 1) if n else x


def keccak_ref(a):  # a[x + 5y]
    a = list(a)
    for rnd in range(24):
        c = [a[x] ^ a[x + 5] ^ a[x + 10] ^ a[x + 15] ^ a[x + 20] for x in range(5)]
        d = [c[(x - 1) % 5] ^ rol64(c[(x + 1) % 5], 1) for x in range(5)]
        a = [a[i] ^ d[i % 5] for i in range(25)]
        b = [0] * 25
        for x in range(5):
            for y in range(5):
                b[y + 5 * ((2 * x + 3 * y) % 5)] = rol64(a[x + 5 * y], RHO[x][y])
        a = [b[i] ^ (~b[(i % 5 + 1) % 5 + 5 * (i // 5)] & b[(i % 5 + 2) % 5 + 5 * (i // 5)])
             for i in range(25)]
        a[0] ^= RC64[rnd]
    return a


def interleave(lane):
    e = o = 0
    for i in range(32):
        e |= ((lane >> (2 * i)) & 1) << i
        o |= ((lane >> (2 * i + 1)) & 1) << i
    return e, o


def to_words(lanes):
    w = []
    for lane in lanes:
        w += interleave(lane)
    return w


# ---------------------------------------------------------------- read the asm
def read_asm(path):
    text = open(path).read()
    rows = []
    for m in re.finditer(r'^\s*half_row_a\s+\\src,\s*([0-9, ]+)$', text, re.M):
        v = [int(t) for t in m.group(1).split(',')]
        iota = v[16] if len(v) > 16 else 0
        rows.append(dict(dst=v[0], l=v[1:6], d=v[6:11], rot=v[11:16], iota=iota))
    assert len(rows) == 10, f"expected 10 half_row_a lines, found {len(rows)}"
    rc = re.search(r'round_constants:(.*?)\n\n', text, re.S).group(1)
    rc = [int(t, 16) for t in re.findall(r'0x[0-9a-fA-F]+', rc)]
    assert len(rc) == 48
    return rows, rc


# ---------------------------------------------------------------- the frames
def compute(rows):
    # pending right rotation of every word round A stores (byte offset in the buffer)
    pend = {}
    for r in rows:
        for j in range(5):
            pend[r['dst'] + 8 * j] = r['rot'][(j + 2) % 5] & 31
    assert sorted(pend) == list(range(0, 200, 4))

    # parity registers of round B: frame = pending of the row-0 word of that column/half
    fe = [pend[8 * x] for x in range(5)]      # even parity of column x
    fo = [pend[8 * x + 4] for x in range(5)]  # odd parity of column x

    # parity shifts: word at offset off goes into the parity of its column/half
    def pshift(off):
        return (pend[off] - pend[off % 40]) & 31

    # mixing terms: even D_x = Pe(x-1) ^ rotl1(Po(x+1)), odd D_x = Po(x-1) ^ Pe(x+1)
    theta = []
    fd = {}
    for x in range(5):
        ke = (fo[(x + 1) % 5] + 31 - fe[(x - 1) % 5]) & 31
        ko = (fe[(x + 1) % 5] - fo[(x - 1) % 5]) & 31
        theta.append((ke, ko))
        fd[200 + 4 * x] = fe[(x - 1) % 5]
        fd[220 + 4 * x] = fo[(x - 1) % 5]

    # half rows of round B: theta shift and adjusted rho for each of the 5 words
    hb = []
    for r in rows:
        k = [(pend[l] - fd[d]) & 31 for l, d in zip(r['l'], r['d'])]
        rot = [(rt + fd[d]) & 31 for rt, d in zip(r['rot'], r['d'])]
        hb.append(dict(r, k=k, rotb=rot))
    return pend, pshift, theta, fd, hb


# ---------------------------------------------------------------- simulate the asm
def simulate(words, rows, rc, pend, pshift, theta, fd, hb):
    s = list(words)
    rcp = 0
    for _ in range(12):
        # ---- round A: true state in s, writes buf with pending rotations
        pe = [s[8 * x // 4] ^ s[(8 * x + 40) // 4] ^ s[(8 * x + 80) // 4] ^ s[(8 * x + 120) // 4]
              ^ s[(8 * x + 160) // 4] for x in range(5)]
        po = [s[(8 * x + 4) // 4] ^ s[(8 * x + 44) // 4] ^ s[(8 * x + 84) // 4]
              ^ s[(8 * x + 124) // 4] ^ s[(8 * x + 164) // 4] for x in range(5)]
        stk = {}
        for x in range(5):
            stk[200 + 4 * x] = pe[(x - 1) % 5] ^ ror(po[(x + 1) % 5], 31)
            stk[220 + 4 * x] = po[(x - 1) % 5] ^ pe[(x + 1) % 5]
        buf = [0] * 50
        for r in rows:
            a = [s[l // 4] ^ stk[d] for l, d in zip(r['l'], r['d'])]
            rt = r['rot']
            lr = rc[rcp] if r['iota'] else 0
            if r['iota']:
                rcp += 1
            for j in range(5):
                a0, a1, a2 = a[j], a[(j + 1) % 5], a[(j + 2) % 5]
                r0, r1, r2 = rt[j], rt[(j + 1) % 5], rt[(j + 2) % 5]
                t = a2 & ~ror(a1, r1 - r2) & M          # bic t, a2, a1, ror #(r1-r2)
                t ^= ror(a0, r0 - r2)                   # eor t, t, a0, ror #(r0-r2)
                if j == 0 and r['iota']:
                    t ^= ror(lr, -pend[r['dst']])       # pre-rotated round constant
                buf[(r['dst'] + 8 * j) // 4] = t
        # ---- round B: buf (pending rotations) -> true state in s
        pe = [buf[2 * x] for x in range(5)]
        po = [buf[2 * x + 1] for x in range(5)]
        for row in range(1, 5):
            for x in range(5):
                off = 40 * row + 8 * x
                pe[x] ^= ror(buf[off // 4], pshift(off))
                po[x] ^= ror(buf[(off + 4) // 4], pshift(off + 4))
        stk = {}
        for x in range(5):
            ke, ko = theta[x]
            stk[200 + 4 * x] = pe[(x - 1) % 5] ^ ror(po[(x + 1) % 5], ke)
            stk[220 + 4 * x] = po[(x - 1) % 5] ^ ror(pe[(x + 1) % 5], ko)
        new = [0] * 50
        for r in hb:
            a = [ror(stk[d] ^ ror(buf[l // 4], k), rb)
                 for l, d, k, rb in zip(r['l'], r['d'], r['k'], r['rotb'])]
            lr = rc[rcp] if r['iota'] else 0
            if r['iota']:
                rcp += 1
            for j in range(5):
                t = a[j] ^ (a[(j + 2) % 5] & ~a[(j + 1) % 5] & M)
                if j == 0:
                    t ^= lr
                new[(r['dst'] + 8 * j) // 4] = t
        s = new
    return s


def check(rows, rc, model):
    rng = random.Random(1)
    for _ in range(20):
        lanes = [rng.getrandbits(64) for _ in range(25)]
        if simulate(to_words(lanes), rows, rc, *model) != to_words(keccak_ref(lanes)):
            return False
    return True


# ---------------------------------------------------------------- print round B
def emit(pend, pshift, theta, fd, hb):
    out = []
    out.append("        // column parities, each word xored in the frame of its row-0 word")
    out.append("        parity_row0 \\src")
    prev = 0
    for row in range(1, 5):
        base = 40 * row
        offs = [base + o for o in (0, 8, 16, 24, 32, 4, 12, 20, 28, 36)]
        ks = [pshift(o) for o in offs]
        first = ", 1" if row == 1 else ""
        out.append(f"        parity_row_b \\src, {base}, {prev}, {', '.join(map(str, ks))}{first}")
        prev = ks[-1]
    out.append(f"        eor_sh r12, r12, lr, {prev}")
    out.append("")
    out.append("        // mixing terms, with the frame differences in the shifts")
    regs = [("r7", "r9", "r12", "r4"), ("r3", "r10", "r8", "r5"), ("r4", "r11", "r9", "r6"),
            ("r5", "r12", "r10", "r7"), ("r6", "r8", "r11", "r3")]
    for x in range(5):
        a, b, c, d = regs[x]
        ke, ko = theta[x]
        out.append(f"        theta_col {x}, {a}, {b:<3}, {c:<3}, {d}, {ke}, {ko}")
    out.append("")
    out.append("        // half_row_b src, dst, dst offset, 5 source offsets, 5 mixing-term offsets,")
    out.append("        //            5 theta shifts, 5 word rotations [, iota]")
    for r in hb:
        args = [r['dst']] + r['l'] + r['d'] + r['k'] + r['rotb']
        tail = ", 1" if r['iota'] else ""
        out.append(f"        half_row_b \\src, \\dst, {', '.join(map(str, args))}{tail}")
    return "\n".join(out)


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "keccakf1600.S"
    rows, rc = read_asm(path)
    model = compute(rows)
    pend = model[0]
    print(f"// round A constant pre-rotation: even word rotl {pend[0]}, odd word rotl {pend[4]}")
    print("// model check against reference keccak-f[1600]: ", end="")
    ok = check(rows, rc, model)
    print("OK" if ok else "FAILED")
    print(emit(*model))
    if not ok:
        sys.exit(1)


if __name__ == "__main__":
    main()
