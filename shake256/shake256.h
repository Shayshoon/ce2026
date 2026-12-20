#ifndef SHAKE256_H
#define SHAKE256_H

#include <stddef.h>
#include <stdint.h>

#define SHAKE256_RATE 136

// state: 50 words, bit-interleaved, each word rotated left by keccak_rot[w]
// (keccak_pattern.h), on entry and on return
extern void keccakf1600(uint32_t *state);

// state[25] holds the bit-interleaved, rotated Keccak state between these two calls (see shake256.c)
void shake256_absorb(uint64_t state[25], const uint8_t *input, size_t inlen);

void shake256_squeezeblocks(uint8_t *output, size_t nblocks, uint64_t state[25]);

void shake256(uint8_t *output, size_t outlen, const uint8_t *input, size_t inlen);

void KeccakF1600_StatePermute(uint64_t *state);

#endif
