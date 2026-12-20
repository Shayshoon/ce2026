# SHAKE256: optimization plan (part A)

Starting point (results/5fbbaef.txt, board, CLOCK_FAST):

| | cycles | code | stack |
|---|---|---|---|
| SHAKE256 (1024 B in, 1024 B out) | 288,997 | | 1,128 B |
| KeccakF1600 benchmark | 18,837 | 1,976 B asm + 908 B C | 512 B |
| XKCP (sota.txt) | 13,847 | 8,096 B | 64 B |

Important: the "KeccakF1600" benchmark calls `KeccakF1600_StatePermute`, which
converts all 25 lanes to the interleaved form, runs my asm, and converts all 25
back. So 18,837 includes two full conversions. Every SHAKE256 permutation pays
them too.

Rule for every step: QEMU test vector passes, then a board run saved under the
commit hash (results/<hash>.txt), same as ML-KEM.

## Status (2026-12-20): done, faster than XKCP

| commit | step | asm only | SHAKE256 | SHAKE256 stack | asm code |
|---|---|---|---|---|---|
| ead91ec | 0: measure (start) | 16,408 | 288,997 | 1,128 B | 1,976 B |
| 3097759 | 1: macros | same code | | | |
| 93084fd | 2: interleaved state in SHAKE256 | 16,386 | 259,377 | 688 B | 1,976 B |
| 54fe4b2 | 3a: two rounds per loop | 15,983 | 253,295 | 680 B | 3,648 B |
| bec4ff6 | 3b: lazy rotations in round A | 15,165 | 241,066 | 680 B | 3,464 B |
| b519024 | 5: parities during chi (added, see below) | **12,816** | **205,771** | 704 B | 3,300 B |
| | XKCP | 13,847 | 220,618 | 296 B | 8,096 B |

"asm only" is the bare `keccakf1600` on an interleaved state (added in step 0).
The conversions cost 2,429 cycles per permutation at the start (18,837 vs 16,408).

Overall: SHAKE256 28.8% faster, stack 40% smaller. Against XKCP: permutation
7.4% faster, SHAKE256 6.7% faster, under half the code (XKCP still wins on stack).

Step 4 was skipped: after step 2 the remaining conversions are 17 lanes per
block, about 13.5k of SHAKE256's 205,771 cycles.

---

## Step 0: measure the conversion cost (small) — done, ead91ec

In test.c, also time the bare asm `keccakf1600(interleaved_state)` next to the
existing benchmark. The difference is the C conversion cost. That number tells
us how much step 2 is worth, and it makes the XKCP comparison fair: XKCP's
13,847 doesn't include the same conversions.

## Step 1: macros instead of generated code (same speed) — done, 3097759

Replace the Python-printed blocks with assembler macros:

- `parity` for the column-parity loads and eors
- `theta_terms` for the 10 mixing terms
- `half_row` for one half-row (5 loads, theta eor, rho ror, chi, iota, stores),
  with the lane offsets, mixing-term offsets and rotation amounts as macro arguments.
  A round is then 10 `half_row` lines.

Check: `arm-none-eabi-objdump -d` of the old and new object must be
identical. Then speed and size are unchanged automatically, and the next steps
are much easier to write. About 650 lines down to ~200.

## Step 2: keep the state interleaved inside SHAKE256 (C only, likely the biggest win) — done, 93084fd

`keccak_absorb` and `keccak_squeezeblocks` keep a `uint32_t[50]` interleaved state
and call the asm directly:

- absorb: interleave each 8-byte input word and xor it into the state (17 lanes per block)
- squeeze: de-interleave only the 17 output lanes of each block

That replaces 2 × 25 lane conversions per permutation with 17 per block.
`KeccakF1600_StatePermute` keeps its uint64 interface for the benchmark. This is
the same idea XKCP uses.

Also, in `KeccakF1600_StatePermute`, convert in place inside the caller's 200 B
state instead of a second 200 B buffer: about −200 B of benchmark stack.

## Step 3: two rounds per loop iteration + folded rotations — done, 54fe4b2 (3a), bec4ff6 (3b)

**3a. Unroll 2 rounds.** Round A reads the state and writes the stack buffer;
round B reads the buffer and writes the state. The buffers no longer swap, so
r0/r1 are fixed, there are no pointer-swap movs, and the loop check runs 12
times instead of 24. Keep the round-constant pointer in a register if one is
free. Code about 2×, ~3.9 KB, still well under XKCP.

**3b. Lazy rotations in round A.** Round A does no `ror` at all:

- Each lane goes into χ unrotated, and the rotation differences go into the free
  barrel shift of the second operand:
  `bic t, a2, a1, ror #(r1-r2)` then `eor out, t, a0, ror #(r0-r2)`.
- The output lane is stored with a pending rotation (here r2), known at
  assembly time. The iota constant for round A is stored pre-rotated.
- Round B folds those pending rotations into its own eors: the parity eors
  (`eor p, p, lane, ror #k`), the mixing terms, and the theta eor. Its ρ ror
  becomes `ror #(rho + pending)`, still one ror per lane. So round B is as
  long as today.

This removes round A's rors: about half of the 47 rors per round, so ~560
cycles (~3%). Macro arithmetic computes the amounts (`ror #((r1-r2)&31)`), with
an `.if` to skip a shift of 0, which isn't encodable.

Use a small Python model of the pending offsets to check the amounts before
writing asm.

## Step 4 (optional): conversions in assembly — skipped

Only if step 0 shows the conversions are still significant after step 2. Each
delta-swap step is `eor t, x, x, lsr #k; and t, t, m; eor x, x, t; eor x, x, t, lsl #k`,
with the masks kept in registers.

## Step 5 (added): column parities during chi — done, b519024

Each round started by reloading all 50 words just to compute the column
parities, alternating ldr and eor (so the loads couldn't pipeline). Now each
round xors its chi outputs into 5 accumulators (r8-r12) while storing them.
Even half-rows first, then the even parities go to the stack, then the odd
half-rows; the odd parities stay in registers for the next round's theta.
Round A's outputs owe rotations, so they are accumulated with a free shift.
One parity pass runs before the loop. lazy_rot.py generates both round macros
(`python3 lazy_rot.py --write`) and checks them against a reference Keccak-f.
Saved 2,349 cycles per permutation, about twice the estimate.

## Ideas left

- Lazy rotations in round B too (~576 cycles): only if the pending rotations
  come back to the same pattern after two rounds. Search with lazy_rot.py first.
- Clock diagnostic: run once at CLOCK_BENCHMARK (no flash wait states) to see
  whether instruction fetch still costs cycles.
- C conversions: ~13.5k cycles per SHAKE256 call outside the permutation.

## Not doing

- In-place processing (4-round unroll): bigger change, ~4× code.
- Lane complementing: no gain on the M4, since bic is already and-not.
- Full lazy rotations across all rounds: needs code per round pattern, XKCP territory.

## Part 2 (2026-12-20): single round, code density

The instructions say "no round unrolling" for the permutation, so the
two-round loop (b519024, 12,816 cycles) was replaced by one round per
iteration (645bfbb): **14,263 cycles**, SHAKE256 227,495, code 2,080 B.
XKCP: 13,847 / 220,618.

### Finding: the loop is limited by instruction fetch from flash

At CLOCK_FAST (168 MHz, 5 flash wait states) the flash delivers 16 bytes per
6 cycles, ~2.67 B/cycle. Both versions run at almost exactly that:

| | loop code | cycles | bytes/cycle |
|---|---|---|---|
| single round (645bfbb) | 1,520 B per round | 594 per round | 2.56 |
| two rounds (b519024) | 2,744 B per iteration | 1,068 per iteration | 2.57 |

The loop is also larger than the 1 KB ART instruction cache, so it streams
from flash every round. So what matters now is **code bytes per round**, not
instruction count: each byte removed saves ~0.4 cycles per round, ~9 cycles
per permutation. (This also explains why 3b and step 5 beat their estimates.)

Per round now: 432 instructions, 1,520 B; 47 ror (32-bit only), 82 eor and
50 bic that are 32-bit (high registers or shifts), 78 ldr/str that are 32-bit.

### Step 6: confirm with a clock check (one board run, not committed)

Run once with `hal_setup(CLOCK_BENCHMARK)` (24 MHz, 0 wait states). If the
permutation drops to roughly instruction-bound (~11-12k cycles), the finding
holds. Official numbers stay at CLOCK_FAST.

**Result:** at 0 wait states the permutation takes **12,048** cycles (SHAKE256
194,124), against 14,263 at CLOCK_FAST. So 2,215 cycles (15.5%) are fetch
stalls, ~92 per round. The other limit is the instructions themselves:
502 cycles per round for 432 instructions (CPI 1.16).
The loop sits between the two limits: ~569 cycles per round if purely
fetch-bound (1,520 B / 2.67), 502 if not at all; measured 594. So cutting bytes
helps until the round gets near the instruction limit, and cutting instructions
lowers that limit. Steps 7 and 8 together do both. Fitting in the cache (step 9)
would remove the stalls entirely: about −2,200 cycles on its own.

### Step 7: 16-bit encodings (small change, likely big)

Outside an IT block, the 16-bit eor/bic/mov forms are the flag-setting ones
(`eors rd, rm`, `bics rd, rm`), and they need rd == rn and low registers. 70 of
the round's eor are already low-register and can become `eors` just by writing
them that way (operands swapped where needed): −140 B per round. Flags don't
matter anywhere except the loop's own cmp/bne.
Estimate: −30 to −55 cycles per round, ~−700 to −1,300 per permutation
(less once the round nears the instruction limit).

### Step 8: lazy rotations in a single round (fixed pattern)

With one round body, the pending rotations must be the same pattern every round.
That works if the mixing terms D are brought to frame 0 (true values) in theta:
at most 10 ror per round, fewer where a frame is already 0. Then:

- theta eor takes the incoming pending rotation in its free shift:
  `eor a, D, L, ror #P[L]`, so a is the true, unrotated word
- chi folds rho into its shifts (as round A did), so output word w is stored
  owing P[w] = rho of its third chi input, the same in every round
- parity accumulation takes P[w] in its free shift
- round constants are stored pre-rotated (P of lane 0,0's two words)
- entering the pattern: the parity pass before the loop already loads every
  word: add a ror and a str back. Leaving: one pass after the loop (ldr, ror, str)

Removes 47 ror and adds <=10: about −148 B and −37 instructions per round,
minus ~250 cycles for the two passes. Estimate ~−1,100 cycles per permutation.
Check every amount with a Python model first (bring back lazy_rot.py, adapted).

### Step 9: get the loop under 1 KB (stretch)

After steps 7 and 8 the loop is ~1,230 B. Under ~1 KB it would run from the
instruction cache after the first round, at 0 wait states, which would be a
large jump. Candidates: register assignment so more chi and parity ops are
low-register (the accumulators r8-r12 force 32-bit eor), ldr/str offsets
<= 124 for 16-bit encodings (a second base pointer for rows 3-4), and the loop
bookkeeping (round constant pointer reloaded and stored twice per round, end
pointer load, 3 movs). Measure bytes with objdump at every change.

### Step 10: the C side

SHAKE256 spends 227,495 − 15 × 14,263 ≈ 13.5k cycles outside the permutation
(6%), mostly the 17 lane conversions per block. Asm versions of xor_lane and
store_lane, or tighter C. Estimate −4 to −6k cycles per SHAKE256 call.

Order: 6 → 7 → 8 → 9 → 10. Each step: QEMU test vector, board run, results file.

## After this

Update the Part A slides (keccak-results, keccak-plan) with the new numbers.
Then ML-KEM: basemul_acc first, then invntt (see the plan slide).
