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

---

## Step 0: measure the conversion cost (small)

In test.c, also time the bare asm `keccakf1600(interleaved_state)` next to the
existing benchmark. The difference is the C conversion cost. That number tells
us how much step 2 is worth, and it makes the XKCP comparison fair: XKCP's
13,847 doesn't include the same conversions.

## Step 1: macros instead of generated code (same speed)

Replace the Python-printed blocks with assembler macros:

- `parity` for the column-parity loads and eors
- `theta_terms` for the 10 mixing terms
- `half_row` for one half-row (5 loads, theta eor, rho ror, chi, iota, stores),
  with the lane offsets, mixing-term offsets and rotation amounts as macro arguments.
  A round is then 10 `half_row` lines.

Check: `arm-none-eabi-objdump -d` of the old and new object must be
identical. Then speed and size are unchanged automatically, and the next steps
are much easier to write. About 650 lines down to ~200.

## Step 2: keep the state interleaved inside SHAKE256 (C only, likely the biggest win)

`keccak_absorb` and `keccak_squeezeblocks` keep a `uint32_t[50]` interleaved state
and call the asm directly:

- absorb: interleave each 8-byte input word and xor it into the state (17 lanes per block)
- squeeze: de-interleave only the 17 output lanes of each block

That replaces 2 × 25 lane conversions per permutation with 17 per block.
`KeccakF1600_StatePermute` keeps its uint64 interface for the benchmark. This is
the same idea XKCP uses.

Also, in `KeccakF1600_StatePermute`, convert in place inside the caller's 200 B
state instead of a second 200 B buffer: about −200 B of benchmark stack.

## Step 3: two rounds per loop iteration + folded rotations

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

## Step 4 (optional): conversions in assembly

Only if step 0 shows the conversions are still significant after step 2. Each
delta-swap step is `eor t, x, x, lsr #k; and t, t, m; eor x, x, t; eor x, x, t, lsl #k`,
with the masks kept in registers.

## Not doing

- In-place processing (4-round unroll): bigger change, ~4× code.
- Lane complementing: no gain on the M4, since bic is already and-not.
- Full lazy rotations across all rounds: needs code per round pattern, XKCP territory.

## After this

Update the Part A slides (keccak-results, keccak-plan) with the new numbers.
Then ML-KEM: basemul_acc first, then invntt (see the plan slide).
