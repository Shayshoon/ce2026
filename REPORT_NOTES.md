# Report notes: SHAKE256 and ML-KEM-768 on the Cortex-M4

Everything needed to write the Overleaf report: setup, what was optimized and how,
benchmarks, challenges and interpretations. All numbers are board measurements
(STM32F407 Discovery, Cortex-M4), in clock cycles, from the files in
`shake256/results/` and `ml-kem/results/` (named by commit hash).

> **Before writing — one gap in the SHAKE256 numbers.**
> The benchmark clock is 24 MHz (`CLOCK_BENCHMARK`, no flash wait states). For
> SHAKE256 the measurements before commit `9a8eaa2` were taken with a faster clock
> (168 MHz) that adds flash wait states. Those numbers are **not** 24 MHz numbers
> and are higher than 24 MHz would give. That affects: the SHAKE256 C reference,
> XKCP, and steps 0–5 of part A (marked † below).
> For a report that is consistently 24 MHz, those commits need one board run each
> with `hal_setup(CLOCK_BENCHMARK)` in test.c: 92ff640 (C reference), b80b98d,
> ead91ec, 93084fd, 54fe4b2, bec4ff6, b519024, 645bfbb, and the XKCP build.
> Until then, use † numbers only as relative improvements between steps
> (the percentages below), never next to 24 MHz numbers.
> All ML-KEM numbers are 24 MHz.

---

## 1. Setup

- **Board:** STM32F407 Discovery, ARM Cortex-M4 (ARMv7E-M: Thumb-2, single-cycle
  32-bit multiply, DSP/SIMD instructions on packed 16-bit halves).
- **Clock:** 24 MHz, so flash needs no wait states and the cycle counts reflect the
  code, not the memory.
- **Toolchain:** arm-none-eabi-gcc 13.2, libopencm3, the course framework
  (`common/`, `hal_get_time()` = cycle counter).
- **Testing:** every change first runs in QEMU (`mps2-an386`) against the official
  test vectors, then on the board. Each board run is saved as
  `results/<commit>.txt` (cycles, stack, code size), so every number in this
  report can be traced to a commit.
- **Workflow script:** `board.sh` cleans, builds, flashes, opens the serial console
  and prints `make size`, in one command.
- **Extra checks written for this project (temporary test programs in QEMU):**
  - SHAKE256 at 91 input/output length combinations (0, 1, 7, 8, 9, 135–137, 143,
    144, 271, 272, 1024 bytes in; 0–300 bytes out) against Python's
    `hashlib.shake_256`.
  - `poly_reduce`: all 65,536 possible 16-bit inputs, asm vs C.
  - `basemul_acc`: 316 random and extreme input vectors, asm vs C, byte for byte.
  - `invntt`: 316 random and extreme polynomials, congruence mod q and bounds.
  - Python model of the lazy-rotation Keccak (`shake256/lazy_rot.py`) checked
    against a plain reference Keccak-f[1600] on random states.

---

## 2. Part A: SHAKE256

### 2.1 Requirements and grading (from the assignment)

- Keccak-f[1600] permutation in assembly.
- Permutation code size ≤ 4,096 B, **no round unrolling**.
- Faster than the C reference.
- Graded on speed over the C reference, while under the size limit.
- Hints: focus on the permutation; bit interleaving; the permutation does not need
  to be in place; avoid unrolling rounds.

### 2.2 Final result (commit d43c351, 24 MHz)

| | cycles | code | stack |
|---|---|---|---|
| keccakf1600 (bare asm permutation) | **11,091** | **1,924 B** | — |
| KeccakF1600_StatePermute (normal state in/out, incl. conversions) | 14,018 | + C wrapper | 328 B |
| SHAKE256, 1,024 B in, 1,024 B out (15 permutations) | **182,487** | shake256.c 1,798 B | 720 B |

- One round per loop iteration, 24 iterations: meets the "no round unrolling" rule.
- 1,924 B is 47% of the 4,096 B limit.
- C reference and XKCP comparison: see the gap note at the top (needs the 24 MHz
  runs). At the faster clock, the C reference took 19,737 (permutation) and
  302,540 (SHAKE256) †; even across that gap, the asm permutation is clearly faster.

### 2.3 History

Before this project's optimization phase:

| commit | version | KeccakF1600 | SHAKE256 | stack |
|---|---|---|---|---|
| 92ff640 | C reference | 19,737 † | 302,540 † | 904 B |
| b80b98d | my first working asm (by hand) | 23,545 † | 359,632 † | 916 B |
| bb85a04 / ead91ec | first optimized asm (bit-interleaved) | 18,837 † | 288,997 † | 1,128 B |

My first hand-written version was *slower* than the C reference (+19% on
SHAKE256): a direct translation of Keccak with 64-bit lanes as register pairs
does far more work than the compiler's code. The bit-interleaved rewrite
(bb85a04) was the first version faster than C.

Optimization steps (asm-only = bare `keccakf1600` on an interleaved state):

| commit | step | asm only | SHAKE256 | code | stack |
|---|---|---|---|---|---|
| ead91ec | 0: start, measure conversion cost | 16,408 † | 288,997 † | 1,976 B | 1,128 B |
| 93084fd | 2: keep state interleaved in SHAKE256 | 16,386 † | 259,377 † (−10.2%) | 1,976 B | 688 B |
| 54fe4b2 | 3a: two rounds per loop | 15,983 † (−2.5%) | 253,295 † | 3,648 B | 680 B |
| bec4ff6 | 3b: lazy rotations in round A | 15,165 † (−5.1%) | 241,066 † | 3,464 B | 680 B |
| b519024 | 5: column parities during chi | 12,816 † (−15.5%) | 205,771 † | 3,300 B | 704 B |
| 645bfbb | back to one round per loop (rule) | 14,263 † | 227,495 † | 2,080 B | 704 B |
| 9a8eaa2 | same code, measured at 24 MHz | **12,048** | **194,124** | 2,080 B | 704 B |
| c58bc15 | 8: lazy rotations in one round | **11,477** (−4.7%) | **185,559** | 2,680 B | 704 B |
| (reverted) | load pipelining attempt | 11,645 (+1.5%) | 188,078 | 2,692 B | |
| **d43c351** | **8b: state kept in rotated form** | **11,091** (−3.4%) | **182,487** | **1,924 B** | 720 B |

From the start of the optimization phase (same code at 24 MHz would be needed for
an exact total; see gap note): from 645bfbb/9a8eaa2 on, all 24 MHz:
permutation 12,048 → 11,091 (−7.9%), SHAKE256 194,124 → 182,487 (−6.0%).

### 2.4 The optimizations in detail

**Bit interleaving (the base design).**
A 64-bit Keccak lane is stored as two 32-bit words: one with the even-indexed bits,
one with the odd-indexed bits. A 64-bit rotation by 2k becomes two 32-bit rotations
by k; by 2k+1 it becomes a swap of the halves plus rotations by k+1 and k. So every
64-bit rotation costs at most two 32-bit rotations, and on the M4 a rotation is free
when it is the shifted operand of another instruction (barrel shifter). State:
`uint32_t s[50]`, lane i = (s[2i] even, s[2i+1] odd).

**Not in place (ping-pong buffers).** Each round reads the state from one buffer and
writes the new state to the other (the caller's state and a 200 B stack buffer).
This avoids keeping old values alive while overwriting, and pi (the lane
permutation) becomes free: it is just which address each output is stored to.
24 rounds is even, so the result ends in the caller's buffer.

**Round structure.** A round = column parities → 10 mixing terms D (theta), stored on
the stack → 10 "half rows". A half row computes the 5 even (or odd) words of one
output row: 5 loads, theta xor, rho rotation, chi (`bic` = and-not, one instruction),
iota on row 0, 5 stores. Written as assembler macros with the lane offsets,
mixing-term offsets and rotation amounts as arguments.

**Step 0: measure the conversion cost.** Added a benchmark of the bare asm
permutation. KeccakF1600_StatePermute (18,837 †) minus bare asm (16,408 †) = 2,429
cycles of C conversion (interleave all 25 lanes in, de-interleave out) per
permutation. SHAKE256 paid this 15 times.

**Step 2: keep the state interleaved inside SHAKE256.** `keccak_absorb` and
`keccak_squeezeblocks` keep the `uint32_t[50]` interleaved state between
permutations and only convert the 17 rate lanes they absorb or squeeze per block
(instead of 2 × 25 lanes per permutation). The public API keeps its
`uint64_t[25]` signatures (same 200 bytes). Conversion uses bit-twiddling
(`unzip32`/`zip32`, 4 delta-swap steps). Result: SHAKE256 −10.2%, and stack
1,128 → 688 B because the second state copy is gone.

**Steps 3a/3b: two rounds per loop and lazy rotations.** 3a unrolled two rounds (fixed
buffer roles, half the loop overhead): −2.5%. 3b removed all `ror` instructions from
round A by folding rho into chi's barrel shifts:

    out_j = a_j' xor (a_{j+2}' and not a_{j+1}')     (a' = a rotated by its rho r)
    bic t, a_{j+2}, a_{j+1}, ror #(r_{j+1} - r_{j+2})
    eor t, t, a_j,  ror #(r_j - r_{j+2})

so the output is stored still owing a rotation of r_{j+2} ("pending rotation"),
which round B absorbed into its own shifts. −5.1%. These were later dropped for
the no-unrolling rule, but the idea came back in step 8.

**Step 5: column parities during chi.** Every round started by reloading all 50 words
only to compute the 10 column parities. Instead, each round now xors its chi outputs
into 5 accumulator registers while it stores them: even half rows first, save the
even parities to the stack, then the odd half rows, whose parities stay in registers
for the next round's theta. One parity pass runs before the loop. This removes the
50 reloads per round (the parity xors move into chi, next to values already in
registers): −15.5%, about twice the estimate.

**Back to one round per loop.** The assignment says "no round unrolling", so the
two-round version (b519024) was replaced by a single round body (645bfbb) and step 3's
round-specific tricks were removed. Slower (+11% †), but within the rules and
2,080 B instead of 3,300 B.

**Step 8: lazy rotations in a single round (c58bc15).** With one round body, the
pending rotations must be the **same pattern every round**. That works if the mixing
terms D are made true (unrotated) values in theta:

- theta: `eor a, D, L, ror #P[L]` takes each word's pending rotation P for free, so
  chi's inputs are true values;
- chi folds rho into its shifts (as above), so output word w owes
  P[w] = rho of its third chi input: depends only on the position, not the round;
- the parity accumulators take the frame differences in their free shifts; each D
  gets one `ror` to frame 0, and only 8 of 10 need it (the generator picks the
  arrangement with the fewest);
- round constants are stored pre-rotated;
- one pass before the loop rotates the state into the pattern, one after rotates it
  back.

Per round: 432 → **393 instructions**, `ror` 47 → **8**. Result 12,048 → 11,477
(−4.7%), close to the estimate (~11,400). `lazy_rot.py` computes all amounts,
checks the full 24-round permutation against a reference Keccak-f on random states,
and writes the round macros into the asm (running it twice gives the same file).

**Step 8b: keep the state in the rotated form (d43c351).** The passes into and out of
the pattern cost ~400 cycles per permutation. Since SHAKE256 already converts the
words it absorbs and squeezes, it now also rotates them (table of the 50 rotation
amounts in `keccak_pattern.h`, generated with the asm), and the permutation takes
and returns the state already rotated. Only the 17 rate lanes are ever rotated; the
capacity never needs it. Result: 11,477 → 11,091 (−3.4%), SHAKE256 −1.7%, and
keccakf1600.S 2,680 → **1,924 B** (smallest version so far). Caveat for the report:
the bare-asm number no longer includes entering the pattern, so SHAKE256 end to end
is the fair comparison. The KeccakF1600_StatePermute wrapper got 67 cycles slower
(it rotates all 25 lanes in C) but SHAKE256 doesn't use it.

### 2.5 Tried and rejected / not done

- **Load pipelining (reverted).** On the M4 consecutive loads pipeline, so the first
  half row of each pass was changed to issue all 10 loads (+ round constant) back to
  back. Measured **slower**: 11,477 → 11,645 (+168). The simple cycle model was
  wrong for this case (possibly the load of the round-constant pointer followed by a
  load through it, or code alignment). Reverted; kept as a lesson that the board, not
  the model, decides.
- **Loop bookkeeping** (round-constant pointer kept on the stack): ~4–5 cycles per
  round, 100–150 per permutation: too small to be worth the risk.
- **Lane complementing** (XKCP trick): no gain on the M4, `bic` is already and-not.
- **Unrolling / in-place 4-round schemes:** against the rules and much more code.
- **Conversions in asm:** the C side of SHAKE256 is now ~16k cycles per call
  (182,487 − 15 × 11,091); possible future work.

### 2.6 Interpretations (part A)

- **Memory traffic, not arithmetic, was the biggest cost.** The largest single gains
  (step 2: −10% SHAKE256; step 5: −15.5% permutation) came from removing loads,
  stores and conversions, not from cheaper arithmetic. On the M4 a load costs 2
  cycles unless pipelined, while xor/bic/ror cost 1.
- **The barrel shifter makes rotations free if they can ride on another
  instruction.** Lazy rotations turn 39 of 47 rotations per round into free shifts.
  Bit interleaving is what makes this possible: with 64-bit lanes in register pairs,
  rotations would need several instructions each.
- **Rules shape the design.** The fastest version (two rounds per loop) broke the
  "no unrolling" rule. Rethinking the trick for a single round (a fixed rotation
  pattern) recovered most of the loss within the rules, and with less code.
- **Moving work to where it is already being done.** Step 8b moved the rotations into
  the C conversions SHAKE256 does anyway, so they cost almost nothing there.
- **Code size vs speed.** The final asm (1,924 B) is both smaller and faster than the
  two-round versions (3,300–3,648 B).

---

## 3. Part B: ML-KEM-768

### 3.1 Requirements and grading (from the assignment)

- NTT in assembly, NTT code ≤ 1,024 B (twiddle factors excluded).
- At least two other polynomial functions in assembly.
- Every assembly function faster than its C reference.
- Graded on: NTT size + speed; speed of the other functions.
- Hints: NTT and Keccak matter most; polynomial multiplication and add/sub;
  compression; profile; a fast Keccak from the literature is allowed (no size limit).

### 3.2 Final result (commit 868e2d5, 24 MHz)

| operation | C reference (bb85a04) | final | speedup |
|---|---|---|---|
| keypair | 1,325,375 | **625,614** | **2.12×** |
| encapsulation | 1,481,013 | **650,820** | **2.28×** |
| decapsulation | 1,741,811 | **723,737** | **2.41×** |

Stack: 10,256 / 13,392 / 14,456 B (reference: 10,464 / 13,600 / 14,664 B).

Assembly functions, cycles per call:

| function | file | asm | C reference | speedup | code |
|---|---|---|---|---|---|
| ntt | ntt.S | **9,307** | 30,695 | **3.3×** | **116 B** (limit 1,024) |
| invntt (poly_invntt_tomont) | invntt.S | **9,992** | 45,768 | **4.6×** | 852 B incl. 256 B zetas |
| polyvec_basemul_acc_montgomery | poly_asm.S | **6,290** | 53,966 | **8.6×** | |
| poly_reduce | poly_asm.S | **1,435** | 4,926 | **3.4×** | |
| poly_add | poly_asm.S | **738** | 2,110 | **2.9×** | |
| poly_sub | poly_asm.S | **739** | 2,110 | **2.9×** | |
| | poly_asm.S total | | | | 1,136 B incl. 256 B zetas |
| Keccak-f[1600] | keccakf1600.S | XKCP (literature, allowed) | | | 8,096 B |

Minimum requirements: NTT in asm, 116 B ≤ 1,024 B ✓ · 5 other polynomial functions
in asm (≥ 2 required) ✓ · each faster than C ✓ (the profile prints the C comparison
next to each).

### 3.3 History

| commit | step | keypair | encaps | decaps | ntt (per call) |
|---|---|---|---|---|---|
| bb85a04 | C reference | 1,325,375 | 1,481,013 | 1,741,811 | 30,695 |
| 43bdf61 | my NTT by hand + XKCP Keccak | 886,426 | 1,055,235 | 1,269,872 | 22,371 |
| 181ed81 | NTT tuning, poly 2 coeffs/iteration | 872,172 | 1,039,241 | 1,248,540 | 21,602 |
| 9f3de49 | 3-instruction Montgomery, asr folded | 831,140 | 1,018,972 | 1,207,510 | 14,683 |
| fff9c66 | address arithmetic instead of indexes | 841,858 | 1,024,311 | 1,218,227 | 16,475 |
| f79978b | packed NTT (2 coeffs/word, from 288ec46) + poly_add | 806,715 | 1,009,235 | 1,181,936 | 9,307 |
| 488944c | + poly_sub | 795,614 | 998,134 | 1,169,464 | 9,307 |
| 0b0a4cf | poly_reduce in asm | 751,761 | 958,511 | 1,111,646 | 9,307 |
| f3f5018 | basemul_acc in asm | 625,083 | 793,530 | 902,351 | 9,307 |
| **868e2d5** | **invntt in asm** | **625,614** | **650,820** | **723,737** | 9,307 |

(43bdf61–fff9c66 are on branch `improve-b`, my own NTT iterations; fff9c66 was
slightly slower than 9f3de49.)

### 3.4 Profiling (how the order was chosen)

`run_profile()` in test.c times each building block once on the board with the cycle
counter, multiplies by how often keygen/encaps/decaps call it (counted from indcpa.c
and kem.c), and prints cycles per call, calls, total per operation and % of it.
Profiled blocks cover 99% of every operation. The C comparison functions are
declared `weak`, so the same test.c builds on every commit (lines say "not in this
commit" where a `_ref` doesn't exist yet).

Profile of the C reference (bb85a04), share of each operation:

| block | per call | calls kg/enc/dec | kg | enc | dec |
|---|---|---|---|---|---|
| gen_matrix (SHAKE128) | 555,768 | 1/1/1 | 41% | 37% | 31% |
| hash_h / rkprf (SHA3/SHAKE) | 172,914 / 193,947 | | 13% | 11% | 11% |
| poly_ntt (ntt + reduce) | 35,832 | 6/3/6 | 16% | 7% | 12% |
| polyvec_basemul_acc | 53,966 | 3/4/5 | 12% | 14% | 15% |
| poly_invntt_tomont | 45,769 | 0/4/5 | 0% | 12% | 13% |

So Keccak and the NTT came first (43bdf61). After those, the profile (488944c) said:
basemul_acc 19–21%, invntt 18–19%, poly_reduce 1–2% direct plus one inside every
poly_ntt, compression ≤ 1%. Chosen order: poly_reduce (smallest, reused inside the
others), basemul_acc, invntt. Compression stayed in C.

### 3.5 The optimizations in detail

**Keccak: XKCP (43bdf61).** The hint allows a fast Keccak from the literature, so
ML-KEM uses the XKCP ARMv7-M assembly (8,096 B, no size limit here). gen_matrix
555,768 → 323,250 cycles per call (−42%), hash_h 172,914 → 93,003 (−46%). Together
with the first hand-written NTT in the same commit, keypair went −33%: the largest
single step of part B.

**NTT (ntt.S, 116 B).** In place, 7 layers of Cooley–Tukey butterflies with Montgomery
multiplication by the twiddle factors (zetas, kept in C .rodata, not counted).
Iterations:

- by hand (43bdf61): 22,371 cycles;
- 3-instruction Montgomery multiplication (`smulbb`/`smultb`/`smlabb`, with
  q and −q⁻¹ mod 2¹⁶ packed in one register) and the shift folded into the
  add/sub: 14,683;
- packed (288ec46, first measured in f79978b): every 32-bit word holds two coefficients that share a zeta
  (true for all layers with len ≥ 2), so one loop body does two butterflies with
  `ssub16`/`sadd16` and one `pkhtb`: **9,307 cycles**;
- one generic loop body for all 7 layers (len in a register), so the whole NTT is
  **116 B**, 11% of the limit.

**poly_add / poly_sub.** `sadd16`/`ssub16` on two coefficients per word, `ldm`/`stm` of
4 words from each input: 738 cycles vs 2,110. Correct when the output aliases an input
(each word is loaded before its result is stored).

**poly_reduce (0b0a4cf).** Barrett reduction of two coefficients per word, 8
instructions per word:

    smlabb / smlatb   v·a + 2²⁵ for each half      (v = 20159 = round(2²⁶/q); v and q share a register)
    asr #26           t for each half
    smulbt            t·q for each half
    pkhbt             pack both products into one word
    ssub16            a − t·q for both halves at once

16 coefficients per loop iteration (`ldm`/`stm` of 8 registers). Bit-exact with the C
`barrett_reduce` for all 65,536 inputs. 4,926 → 1,435 cycles; poly_ntt 14,443 →
10,705 (it calls poly_reduce); operations −4 to −5.5%.

**polyvec_basemul_acc_montgomery (f3f5018).** Multiplication in the NTT domain:
256 coefficients = 64 groups of degree-1 polynomials mod (X² − ζ). The C does 3 ×
poly_basemul (one Montgomery reduction per product), 2 × poly_add and a poly_reduce.
The asm does one pass. For each pair (r₀, r₁):

    b₁' = fqmul(b₁, ±ζ)                     3 instructions
    acc₀ = Σₖ a₀b₀ + a₁b₁'                  smlad:  both products and the sum in one instruction
    acc₁ = Σₖ a₀b₁ + a₁b₀                   smladx: both cross products in one
    r₀, r₁ = Barrett(Montgomery(acc))       one reduction per output, not per product

Accumulating the K = 3 products in 32 bits (the pqm4 approach) is safe: with inputs up
to ±4095, |acc| < 3·2·4095·3329 < 9.1·10⁷, below the Montgomery input limit
q·2¹⁵ ≈ 1.09·10⁸. The (ζ, −ζ) pairs come from a 256 B table. Bit-exact with the C.
53,966 (pure C) → **6,290** cycles; operations −17 to −19%.

**invntt (868e2d5).** Gentleman–Sande butterflies, two per word: a' = a + b,
b' = ζ(b − a)·2⁻¹⁶.

- *Lazy reduction:* b' is a Montgomery product, so |b'| < q. The sums double each
  layer: 2q, 4q, 8q = 26,632 < 2¹⁵. So Barrett runs only after layers 3 and 6; the C
  reduces after all 7.
- *Scaling folded into the last layer:* a' = fqmul(a + b, f) and
  b' = fqmul(fqmul(ζ, f), b − a), with f = 1441 = mont²/128. The C's separate
  scaling pass over all 256 coefficients is gone.
- Each layer unrolled with its length as a constant (immediate offsets); zetas stored
  in the order used.
- Not bit-exact with the C (Barrett happens at different points) but congruent mod q
  with |r| < q, which is all the callers need (they add and reduce afterwards).

45,768 → **9,992** cycles (close to the forward NTT); encaps −18%, decaps −20%.

### 3.6 Where the cycles go now (868e2d5)

| | keypair | encaps | decaps |
|---|---|---|---|
| Keccak (gen_matrix, noise, hashes) | 80% | 79% | 71% |
| of which gen_matrix alone | 52% | 50% | 45% |
| polynomial arithmetic (NTT, invntt, basemul, tomont, reduce, add/sub) | 17% | 16% | 22% |
| packing, compression, messages | 3% | 5% | 7% |

### 3.7 Not done

- **Compression/decompression** (named in the hints): polyvec_compress 13,009 cycles,
  ≤ 2% of any operation. The profile said the gain would be small.
- **poly_tomont** (5,183 cycles, 3 calls in keypair, 2%): same pattern as poly_reduce;
  ~−11k cycles for keypair.
- **NTT layer merging:** ntt and invntt load and store the polynomial 7 times. Merging
  2–3 layers per pass (pqm4) would cut memory traffic, maybe −3k to −4k per call, but
  costs code size, and the NTT is graded on size.
- **Keccak** is now the bulk (71–80%) and is already state of the art.

### 3.8 Interpretations (part B)

- **Amdahl's law in practice.** After XKCP, Keccak is still 71–80% of each operation;
  the polynomial arithmetic, even sped up 3–9×, is only 16–22%. Further polynomial
  work has a hard ceiling.
- **SIMD on 16-bit coefficients is the key on the M4.** Every function packs two
  coefficients per register (`sadd16`, `ssub16`, `smlad`, `smladx`, `pkhbt/pkhtb`), which
  roughly halves the instruction count before any other trick.
- **Fewer reductions, not faster reductions.** The biggest wins in basemul (8.6×) and
  invntt (4.6×) came from proving bounds so that reductions could be skipped or merged
  (one Montgomery per output instead of per product; Barrett on 2 of 7 layers instead
  of all 7; scaling folded into the last layer).
- **Size vs speed for the NTT.** The grading rewards a compact NTT; one generic loop
  (116 B) keeps it at 11% of the limit and still 3.3× faster than C. Unrolling or
  layer merging would be faster but bigger.
- **Bit-exact vs congruent.** basemul_acc and poly_reduce are bit-exact with the C;
  invntt is only congruent with the same bound. Knowing what the callers require
  (they reduce afterwards) allowed the faster design, but needed its own test
  (congruence + bounds instead of equality).
- **Profile first.** The hints suggested compression; the profile showed it was ≤ 2%,
  while basemul and invntt were ~20% each. Following the profile gave −21 to −38% in
  three steps.

---

## 4. Challenges (both parts)

- **My first SHAKE256 asm was slower than C** (359,632 vs 302,540 †). Translating
  Keccak directly with 64-bit lanes was worse than the compiler; bit interleaving and
  not-in-place processing were needed to beat it.
- **The no-unrolling rule vs the fastest design.** The best two-round version had to
  be replaced by a single round (11% slower †), and the lazy rotations had to be
  re-invented as a fixed pattern that repeats every round.
- **Getting rotation amounts right.** Lazy rotations need hundreds of shift amounts
  (pending rotations, frame differences, pre-rotated constants). Doing this by hand is
  error-prone, so a Python model (`lazy_rot.py`) computes them, verifies the whole
  permutation against a reference Keccak, and generates the assembly.
- **Assembly encoding limits.** A shift of 0 cannot be encoded as `ror #0` in a shifted
  operand, so the macros use `.if` to emit the plain instruction; immediate `ror` has
  no 16-bit encoding; the M4 has only 14 usable registers, which shaped every register
  map (e.g. v and q share a register in Barrett, q and QINV in Montgomery).
- **Performance intuition can be wrong.** The load-pipelining change was expected to
  save ~240 cycles and cost 168 instead. Every change was measured on the board.
- **Testing beyond the given vectors.** The official SHAKE256 vector only covers one
  length (1 KB in/out), so extra tests checked 91 length combinations against
  hashlib. For ML-KEM, exhaustive or randomized asm-vs-C tests checked each function
  separately before the full test vectors.
- **Proving bounds for lazy reduction.** Skipping reductions in invntt and basemul
  needed worst-case bounds (8q < 2¹⁵, |acc| < q·2¹⁵), checked with extreme inputs.
- **Tooling:** the serial adapter (passed from Windows to WSL) sometimes replayed old
  output and had to be replugged; the board's libc `sprintf` does not print `%x`, so
  test programs printed hex by hand. `board.sh` automated build/flash/console/size.

---

## 5. Suggested report structure

1. Introduction: platform, the two tasks, methodology (QEMU + board, results per
   commit, profiling).
2. Part A — SHAKE256: requirements; bit interleaving and round structure; steps 2, 5,
   8, 8b (with the history table); rejected ideas; final result vs C reference;
   interpretations.
3. Part B — ML-KEM: requirements; profile of the reference; Keccak (XKCP); NTT
   iterations and the 116 B design; poly_add/sub, poly_reduce, basemul_acc, invntt;
   final profile; not done; interpretations.
4. Challenges.
5. Conclusion: SHAKE256 permutation 11,091 cycles in 1,924 B with one round per loop;
   ML-KEM 2.1–2.4× faster than the reference, NTT 116 B, 6 polynomial functions in asm.

Useful figures: SHAKE256 step chart (24 MHz part), ML-KEM operation totals per commit
(bar chart), stacked profile bars before/after (bb85a04, 488944c, 868e2d5), the
asm-vs-C table, a diagram of one bit-interleaved lane, the packed butterfly.
