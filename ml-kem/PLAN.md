# ML-KEM-768 optimization plan and log

Platform: STM32F407 (Cortex-M4), 24 MHz (`CLOCK_BENCHMARK`, no flash wait states).
Rule for every step: all four QEMU tests pass (keypair, encaps and decaps test
vectors, functional KEM test), then a board run saved under the commit hash
(`results/<hash>.txt`). Every results file has the full profile (`run_profile()`
in test.c), and each assembly function has a C comparison line next to it.

## Status (2026-12-20)

| commit | step | keypair | encaps | decaps | poly_ntt |
|---|---|---|---|---|---|
| bb85a04 | C reference | 1,325,375 | 1,481,013 | 1,741,811 | 35,831 |
| 43bdf61 | NTT by hand + XKCP Keccak (branch improve-b) | 886,426 | 1,055,235 | 1,269,872 | 27,507 |
| 181ed81, 1d3642d, 9f3de49, fff9c66 | NTT iterations on improve-b | 841,858 (fff9c66) | 1,024,311 | 1,218,227 | 21,611 |
| f79978b | packed NTT (2 coefficients per word) + poly_add | 806,715 | 1,009,235 | 1,181,936 | 14,443 |
| 488944c | + poly_sub | 795,614 | 998,134 | 1,169,464 | 14,443 |
| 0b0a4cf | step 1: poly_reduce in asm | 751,761 | 958,511 | 1,111,646 | 10,705 |
| f3f5018 | step 2: polyvec_basemul_acc in asm | 625,083 | 793,530 | 902,351 | 10,705 |
| **868e2d5** | **step 3: invntt in asm** | **625,614** | **650,820** | **723,737** | 10,705 |

Against the C reference: keypair **2.1×**, encaps **2.3×**, decaps **2.4×** faster.
Stack is unchanged throughout: 10,256 / 13,392 / 14,456 B.

### Assembly functions (cycles per call, 868e2d5)

| function | file | asm | C | speedup | code |
|---|---|---|---|---|---|
| ntt | ntt.S | 9,307 | 30,695 | 3.3× | 116 B (limit 1,024 B, zetas excluded) |
| invntt | invntt.S | 9,992 | 45,768 | 4.6× | 852 B (incl. 256 B zeta table) |
| polyvec_basemul_acc_montgomery | poly_asm.S | 6,290 | 53,966 | 8.6× | poly_asm.S total 1,136 B |
| poly_reduce | poly_asm.S | 1,435 | 4,926 | 3.4× | (incl. 256 B zeta table) |
| poly_add | poly_asm.S | 738 | 2,110 | 2.9× | |
| poly_sub | poly_asm.S | 739 | 2,110 | 2.9× | |
| KeccakF1600_StatePermute | keccakf1600.S | XKCP (state of the art, allowed by the hints) | | | 8,096 B |

The C versions stay in the code as `*_ref` (ntt_ref, invntt_ref,
polyvec_basemul_acc_montgomery_ref, poly_reduce_ref, poly_add_ref, poly_sub_ref)
and are only used by the profile's comparison lines. test.c declares them weak,
so the same test.c builds on every commit.

### Minimum requirements

- NTT in assembly: yes (ntt.S), 116 B ≤ 1,024 B.
- At least 2 other polynomial functions in assembly: 5 (invntt, basemul_acc,
  poly_reduce, poly_add, poly_sub).
- Every assembly function faster than its C version: yes, see the table above.

## The profile that set the order (488944c)

Keccak took 44–63% of each operation (mostly gen_matrix), but that is already the
XKCP assembly. Of the rest:

| block | cycles per call | calls kg/enc/dec | share |
|---|---|---|---|
| polyvec_basemul_acc_montgomery | 51,224 | 3/4/5 | 19–22% of every operation |
| poly_invntt_tomont | 45,769 | 0/4/5 | 18–20% of encaps and decaps |
| poly_reduce | 4,926 | 3/4/5 direct, plus one in every poly_ntt | 3.5–5.6% |
| compression / decompression | 3–13k | 0/1/1 | ≤ 2% |

Order chosen: poly_reduce (smallest, reused by the others), then basemul_acc, then
invntt. Compression stays in C: at most about 2% of any operation.

## Step 1: poly_reduce in asm — done, 0b0a4cf

Barrett reduction on two coefficients per word, 8 instructions per word:

    smlabb / smlatb   v*a + 2^25 for each half   (v = 20159, q in the same register)
    asr #26           t for each half
    smulbt            t*q for each half
    pkhbt             pack both products
    ssub16            a - t*q, both halves at once

16 coefficients per loop iteration (ldm/stm of 8 registers). Bit-exact with
`barrett_reduce`: checked for all 65,536 int16 inputs in QEMU.

**Result:** 4,927 → **1,434** cycles. poly_ntt 14,443 → 10,705 (it calls poly_reduce).
keypair −5.5%, encaps −4.0%, decaps −4.9%.

## Step 2: polyvec_basemul_acc_montgomery in asm — done, f3f5018

The C does 3 × poly_basemul (a Montgomery reduction per product), 2 × poly_add and a
poly_reduce. The asm does one pass over the coefficients. For each pair (r0, r1):

    b1'  = fqmul(b1, ±zeta)                     3 instructions (smultb/t + Montgomery)
    acc0 = Σ_k a0*b0 + a1*b1'                   smlad:  both products in one instruction
    acc1 = Σ_k a0*b1 + a1*b0                    smladx: both cross products in one
    r0, r1 = Barrett(Montgomery(acc))           one Montgomery reduction per output

- 32-bit accumulation over the 3 polynomials: one reduction per output coefficient
  instead of one per product (the pqm4 approach).
- Bound: inputs up to ±4095 (frombytes) give |acc| < 3·2·4095·3329 < 9.1·10⁷,
  below the Montgomery limit q·2¹⁵ ≈ 1.09·10⁸.
- (zeta, −zeta) pairs in a 256 B table next to the code.
- Bit-exact with the C (the final Barrett gives the unique centered value): checked
  on 316 random and extreme input vectors.

**Result:** 47,732 → **6,291** cycles (pure C reference: 53,966).
keypair −16.9%, encaps −17.2%, decaps −18.8%.

## Step 3: invntt in asm — done, 868e2d5

Packed Gentleman–Sande butterflies (two per word), the layout of ntt.S run backwards:
a' = a + b, b' = zeta·(b − a)·2⁻¹⁶.

- **Lazy reduction:** b' is a Montgomery product, so |b'| < q. The sums double each
  layer: 2q, 4q, 8q = 26,632 < 2¹⁵. So Barrett runs only after layers 3 and 6
  (the C reduces after all 7).
- **Scaling folded into layer 7:** a' = fqmul(a + b, f), b' = fqmul(fqmul(zeta, f), b − a),
  f = 1441. The C's separate pass over all 256 coefficients is gone.
- Each layer unrolled with a constant length, so offsets are immediates; zetas stored
  in the order the layers use them.
- Not bit-exact (the Barrett steps are at different points), but congruent mod q with
  |r| < q. Every caller adds and reduces afterwards. Checked on 316 random and extreme
  polynomials: all congruent, all within bounds.

**Result:** 45,768 → **9,992** cycles. encaps −18.0%, decaps −19.8% (keygen has no invntt).

## Where the cycles go now (868e2d5)

| | keypair | encaps | decaps |
|---|---|---|---|
| Keccak (gen_matrix, noise, hashes) | 80% | 79% | 71% |
| of which gen_matrix | 52% | 50% | 45% |
| polynomial arithmetic (NTT, invntt, basemul, tomont, reduce, add/sub) | 17% | 16% | 22% |
| packing, compression, messages | 3% | 5% | 7% |

## Ideas left (not done)

- **Keccak dominates** and is already state of the art. Possible: batch the
  gen_matrix sampling, but that is a large change for the XKCP code.
- **poly_tomont** (5,183 cycles, 3 calls in keypair, 2%): same pattern as poly_reduce
  (a Montgomery multiplication by a constant per coefficient), about −11k for keypair.
- **Compression / decompression** (polyvec_compress 13,009, ≤ 2%): the hint names it,
  but the profile says the gain is small.
- **NTT layer merging**: ntt and invntt load and store the polynomial once per layer
  (7 times). Merging 2–3 layers per pass, as pqm4 does, would cut memory traffic;
  maybe −3k to −4k per call, but ntt.S must stay under 1,024 B.
