/* Based on the public domain implementation in
 * crypto_hash/keccakc512/simple/ from http://bench.cr.yp.to/supercop.html
 * by Ronny Van Keer
 * and the public domain "TweetFips202" implementation
 * from https://twitter.com/tweetfips202
 * by Gilles Van Assche, Daniel J. Bernstein, and Peter Schwabe */

#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "shake256.h"
#include "keccak_pattern.h"

/*
 * The Keccak state is kept bit-interleaved: lane i is stored as two 32-bit words,
 * s[2i] holding its even bits and s[2i+1] its odd bits, which is the form the asm
 * keccakf1600 works on. SHAKE256 keeps the state in this form between permutations
 * and only converts the 17 rate lanes it absorbs or squeezes per block, instead of
 * converting all 25 lanes in and out around every permutation.
 *
 * On top of that, every word w is kept rotated left by keccak_rot[w] (keccak_pattern.h):
 * the asm leaves the rho rotations pending instead of doing them, in a pattern that is
 * the same every round, and takes and returns the state in that form. So the words
 * SHAKE256 absorbs or squeezes are rotated here, as part of the conversion.
 *
 * The uint64_t state[25] of the public API is the same 200 bytes, used as uint32_t[50].
 */

static inline uint32_t rol32(uint32_t x, unsigned n) {
    return (x << (n & 31)) | (x >> ((32 - n) & 31));
}

static inline uint32_t ror32(uint32_t x, unsigned n) {
    return (x >> (n & 31)) | (x << ((32 - n) & 31));
}

#define RATE_LANES (SHAKE256_RATE / 8)

// gather the even bits of x into the low half and the odd bits into the high half
static inline uint32_t unzip32(uint32_t x) {
    uint32_t t;
    t = (x ^ (x >> 1)) & 0x22222222UL; x ^= t ^ (t << 1);
    t = (x ^ (x >> 2)) & 0x0C0C0C0CUL; x ^= t ^ (t << 2);
    t = (x ^ (x >> 4)) & 0x00F000F0UL; x ^= t ^ (t << 4);
    t = (x ^ (x >> 8)) & 0x0000FF00UL; x ^= t ^ (t << 8);
    return x;
}

// inverse of unzip32
static inline uint32_t zip32(uint32_t x) {
    uint32_t t;
    t = (x ^ (x >> 8)) & 0x0000FF00UL; x ^= t ^ (t << 8);
    t = (x ^ (x >> 4)) & 0x00F000F0UL; x ^= t ^ (t << 4);
    t = (x ^ (x >> 2)) & 0x0C0C0C0CUL; x ^= t ^ (t << 2);
    t = (x ^ (x >> 1)) & 0x22222222UL; x ^= t ^ (t << 1);
    return x;
}

// 64-bit lane (lo, hi) -> interleaved words (even, odd)
static inline void interleave(uint32_t lo, uint32_t hi, uint32_t *even, uint32_t *odd) {
    lo = unzip32(lo);
    hi = unzip32(hi);
    *even = (lo & 0x0000FFFFUL) | (hi << 16);
    *odd  = (lo >> 16) | (hi & 0xFFFF0000UL);
}

// interleaved words (even, odd) -> 64-bit lane (lo, hi)
static inline void deinterleave(uint32_t even, uint32_t odd, uint32_t *lo, uint32_t *hi) {
    *lo = zip32((even & 0x0000FFFFUL) | (odd << 16));
    *hi = zip32((even >> 16) | (odd & 0xFFFF0000UL));
}

// xor 8 little-endian input bytes into lane i (interleaved, rotated into the pattern)
static inline void xor_lane(uint32_t *s, size_t i, const uint8_t *in) {
    uint32_t lo, hi, even, odd;
    memcpy(&lo, in, 4);
    memcpy(&hi, in + 4, 4);
    interleave(lo, hi, &even, &odd);
    s[2 * i] ^= rol32(even, keccak_rot[2 * i]);
    s[2 * i + 1] ^= rol32(odd, keccak_rot[2 * i + 1]);
}

// write lane i as 8 little-endian bytes
static inline void store_lane(uint8_t *out, const uint32_t *s, size_t i) {
    uint32_t lo, hi;
    deinterleave(ror32(s[2 * i], keccak_rot[2 * i]),
                 ror32(s[2 * i + 1], keccak_rot[2 * i + 1]), &lo, &hi);
    memcpy(out, &lo, 4);
    memcpy(out + 4, &hi, 4);
}

/*************************************************
 * Name:        KeccakF1600_StatePermute
 *
 * Description: The Keccak F1600 Permutation on a normal (non-interleaved) state.
 *              Converts in place (interleave, rotate into the pattern), runs the
 *              asm permutation, converts back.
 *              SHAKE256 itself does not use this; it is kept for the benchmark.
 *
 * Arguments:   - uint64_t *state: pointer to input/output Keccak state
 **************************************************/
void KeccakF1600_StatePermute(uint64_t *state) {
    uint32_t *s = (uint32_t *)state;   // little-endian: s[2i] = low half of lane i

    for (int i = 0; i < 25; i++) {
        interleave(s[2 * i], s[2 * i + 1], &s[2 * i], &s[2 * i + 1]);
        s[2 * i] = rol32(s[2 * i], keccak_rot[2 * i]);
        s[2 * i + 1] = rol32(s[2 * i + 1], keccak_rot[2 * i + 1]);
    }
    keccakf1600(s);
    for (int i = 0; i < 25; i++) {
        deinterleave(ror32(s[2 * i], keccak_rot[2 * i]),
                     ror32(s[2 * i + 1], keccak_rot[2 * i + 1]), &s[2 * i], &s[2 * i + 1]);
    }
}

/*************************************************
 * Name:        keccak_absorb
 *
 * Description: Absorb step of Keccak for rate SHAKE256_RATE;
 *              non-incremental, starts by zeroeing the state.
 *              The state is left interleaved, with the padded last block
 *              absorbed but not yet permuted.
 *
 * Arguments:   - uint32_t *s: pointer to (uninitialized) interleaved state
 *              - const uint8_t *m: pointer to input to be absorbed into s
 *              - size_t mlen: length of input in bytes
 *              - uint8_t p: domain-separation byte for different
 *                                 Keccak-derived functions
 **************************************************/
static void keccak_absorb(uint32_t *s, const uint8_t *m, size_t mlen, uint8_t p) {
    size_t i;
    uint8_t t[8] = {0};

    for (i = 0; i < 50; ++i) {
        s[i] = 0;
    }

    while (mlen >= SHAKE256_RATE) {
        for (i = 0; i < RATE_LANES; ++i) {
            xor_lane(s, i, m + 8 * i);
        }
        keccakf1600(s);
        mlen -= SHAKE256_RATE;
        m += SHAKE256_RATE;
    }

    // last block: whole lanes, then the partial lane with the domain byte
    for (i = 0; i < mlen / 8; ++i) {
        xor_lane(s, i, m + 8 * i);
    }
    memcpy(t, m + 8 * i, mlen % 8);
    t[mlen % 8] = p;
    xor_lane(s, i, t);

    // final padding bit: bit 63 of the last rate lane, an odd bit -> top bit of its odd word
    s[2 * (RATE_LANES - 1) + 1] ^= rol32(0x80000000UL, keccak_rot[2 * (RATE_LANES - 1) + 1]);
}

/*************************************************
 * Name:        keccak_squeezeblocks
 *
 * Description: Squeeze step of Keccak. Squeezes full blocks of SHAKE256_RATE
 *              bytes each. Modifies the state. Can be called multiple times
 *              to keep squeezing, i.e., is incremental.
 *
 * Arguments:   - uint8_t *h: pointer to output blocks
 *              - size_t nblocks: number of blocks to be
 *                                                squeezed (written to h)
 *              - uint32_t *s: pointer to input/output interleaved state
 **************************************************/
static void keccak_squeezeblocks(uint8_t *h, size_t nblocks, uint32_t *s) {
    while (nblocks > 0) {
        keccakf1600(s);
        for (size_t i = 0; i < RATE_LANES; i++) {
            store_lane(h + 8 * i, s, i);
        }
        h += SHAKE256_RATE;
        nblocks--;
    }
}


/*************************************************
 * Name:        shake256_absorb
 *
 * Description: Absorb step of the SHAKE256 XOF.
 *              non-incremental, starts by zeroeing the state.
 *
 * Arguments:   - uint64_t *state: pointer to (uninitialized) output Keccak state
 *              - const uint8_t *input: pointer to input to be absorbed
 *                                            into s
 *              - size_t inlen: length of input in bytes
 **************************************************/
void shake256_absorb(uint64_t state[25], const uint8_t *input, size_t inlen) {
    keccak_absorb((uint32_t *)state, input, inlen, 0x1F);
}

/*************************************************
 * Name:        shake256_squeezeblocks
 *
 * Description: Squeeze step of SHAKE256 XOF. Squeezes full blocks of
 *              SHAKE256_RATE bytes each. Modifies the state. Can be called
 *              multiple times to keep squeezing, i.e., is incremental.
 *
 * Arguments:   - uint8_t *output: pointer to output blocks
 *              - size_t nblocks: number of blocks to be squeezed
 *                                (written to output)
 *              - uint64_t *state: pointer to input/output Keccak state
 **************************************************/
void shake256_squeezeblocks(uint8_t *output, size_t nblocks, uint64_t state[25]) {
    keccak_squeezeblocks(output, nblocks, (uint32_t *)state);
}

/*************************************************
 * Name:        shake256
 *
 * Description: SHAKE256 XOF with non-incremental API
 *
 * Arguments:   - uint8_t *output: pointer to output
 *              - size_t outlen: requested output length in bytes
 *              - const uint8_t *input: pointer to input
 *              - size_t inlen: length of input in bytes
 **************************************************/
void shake256(uint8_t *output, size_t outlen,
              const uint8_t *input, size_t inlen) {
    size_t nblocks = outlen / SHAKE256_RATE;
    uint8_t t[SHAKE256_RATE];
    uint64_t s[25];

    shake256_absorb(s, input, inlen);
    shake256_squeezeblocks(output, nblocks, s);

    output += nblocks * SHAKE256_RATE;
    outlen -= nblocks * SHAKE256_RATE;

    if (outlen) {
        shake256_squeezeblocks(t, 1, s);
        for (size_t i = 0; i < outlen; ++i) {
            output[i] = t[i];
        }
    }
}
