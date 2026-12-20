#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <limits.h>
#include "api.h"
#include "hal.h"
#include "randombytes.h"
#include "poly.h"
#include "polyvec.h"
#include "ntt.h"
#include "indcpa.h"
#include "symmetric.h"

#include "testvectors.inc"


static int test_keygen_vector(void)
{
    uint8_t pk[pqcrystals_kyber768_ref_PUBLICKEYBYTES];
    uint8_t sk[pqcrystals_kyber768_ref_SECRETKEYBYTES];
    int i;

    hal_send_str("\n=== Test 1: Keypair Generation ===\n");

    // Generate keypair with test vector coins
    if(pqcrystals_kyber768_ref_keypair_derand(pk, sk, tv_keypair_coins) != 0) {
        hal_send_str("Keypair generation failed!\n");
        return -1;
    }

    // Compare public key
    for(i = 0; i < pqcrystals_kyber768_ref_PUBLICKEYBYTES; i++) {
        if(pk[i] != tv_expected_pk[i]) {
            hal_send_str("Public key mismatch!\n");
            return -1;
        }
    }

    // Compare secret key
    for(i = 0; i < pqcrystals_kyber768_ref_SECRETKEYBYTES; i++) {
        if(sk[i] != tv_expected_sk[i]) {
            hal_send_str("Secret key mismatch!\n");
            return -1;
        }
    }

    hal_send_str("✓ Keypair generation test vector PASSED\n");
    return 0;
}

static int test_encaps_vector(void)
{
    uint8_t ct[pqcrystals_kyber768_ref_CIPHERTEXTBYTES];
    uint8_t ss[pqcrystals_kyber768_ref_BYTES];
    int i;

    hal_send_str("\n=== Test 2: Encapsulation ===\n");

    // Perform encapsulation with test vector public key and coins
    if(pqcrystals_kyber768_ref_enc_derand(ct, ss, tv_encaps_pk, tv_encaps_coins) != 0) {
        hal_send_str("Encapsulation failed!\n");
        return -1;
    }

    // Compare ciphertext
    for(i = 0; i < pqcrystals_kyber768_ref_CIPHERTEXTBYTES; i++) {
        if(ct[i] != tv_expected_ct[i]) {
            hal_send_str("Ciphertext mismatch!\n");
            return -1;
        }
    }

    // Compare shared secret
    for(i = 0; i < pqcrystals_kyber768_ref_BYTES; i++) {
        if(ss[i] != tv_expected_ss_encaps[i]) {
            hal_send_str("Shared secret mismatch!\n");
            return -1;
        }
    }

    hal_send_str("✓ Encapsulation test vector PASSED\n");
    return 0;
}

static int test_decaps_vector(void)
{
    uint8_t ss[pqcrystals_kyber768_ref_BYTES];
    int i;

    hal_send_str("\n=== Test 3: Decapsulation ===\n");

    // Perform decapsulation with test vector secret key and ciphertext
    if(pqcrystals_kyber768_ref_dec(ss, tv_decaps_ct, tv_decaps_sk) != 0) {
        hal_send_str("Decapsulation failed!\n");
        return -1;
    }

    // Compare shared secret
    for(i = 0; i < pqcrystals_kyber768_ref_BYTES; i++) {
        if(ss[i] != tv_expected_ss_decaps[i]) {
            hal_send_str("Shared secret mismatch!\n");
            return -1;
        }
    }

    hal_send_str("✓ Decapsulation test vector PASSED\n");
    return 0;
}

static int run_test(void)
{
    uint8_t pk[pqcrystals_kyber768_ref_PUBLICKEYBYTES];
    uint8_t sk[pqcrystals_kyber768_ref_SECRETKEYBYTES];
    uint8_t ct[pqcrystals_kyber768_ref_CIPHERTEXTBYTES];
    uint8_t ss1[pqcrystals_kyber768_ref_BYTES];
    uint8_t ss2[pqcrystals_kyber768_ref_BYTES];
    uint8_t coins_keypair[pqcrystals_kyber768_ref_KEYPAIRCOINBYTES];
    uint8_t coins_enc[pqcrystals_kyber768_ref_ENCCOINBYTES];
    int i;


    // Generate deterministic randomness for testing
    for(i = 0; i < pqcrystals_kyber768_ref_KEYPAIRCOINBYTES; i++) {
        coins_keypair[i] = i;
    }
    for(i = 0; i < pqcrystals_kyber768_ref_ENCCOINBYTES; i++) {
        coins_enc[i] = i + 64;
    }

    // Generate keypair
    if(pqcrystals_kyber768_ref_keypair_derand(pk, sk, coins_keypair) != 0) {
        hal_send_str("Keypair generation failed!\n");
        return -1;
    }

    // Encapsulation
    if(pqcrystals_kyber768_ref_enc_derand(ct, ss1, pk, coins_enc) != 0) {
        hal_send_str("Encapsulation failed!\n");
        return -1;
    }

    // Decapsulation
    if(pqcrystals_kyber768_ref_dec(ss2, ct, sk) != 0) {
        hal_send_str("Decapsulation failed!\n");
        return -1;
    }

    // Compare shared secrets
    for(i = 0; i < pqcrystals_kyber768_ref_BYTES; i++) {
        if(ss1[i] != ss2[i]) {
            hal_send_str("Shared secrets don't match!\n");
            return -1;
        }
    }

    hal_send_str("✓ Functional KEM test PASSED\n");
    return 0;
}

static void run_speed(void)
{
    uint8_t pk[pqcrystals_kyber768_ref_PUBLICKEYBYTES];
    uint8_t sk[pqcrystals_kyber768_ref_SECRETKEYBYTES];
    uint8_t ct[pqcrystals_kyber768_ref_CIPHERTEXTBYTES];
    uint8_t ss[pqcrystals_kyber768_ref_BYTES];
    poly a;
    uint64_t cycles;
    char cycles_str[100];

    hal_send_str("\n=== Benchmarks ===\n");

    // poly_ntt benchmark
    cycles = hal_get_time();
    poly_ntt(&a);
    cycles = hal_get_time() - cycles;
    hal_send_str("cycles for poly_ntt: ");
#ifdef MPS2_AN386
    (void)cycles;
    sprintf(cycles_str, "[cycle counts not meaningful in qemu emulation]\n");
#else
    sprintf(cycles_str, "%llu\n", cycles);
#endif
    hal_send_str(cycles_str);

    // Keypair generation benchmark
    cycles = hal_get_time();
    pqcrystals_kyber768_ref_keypair(pk, sk);
    cycles = hal_get_time() - cycles;
    hal_send_str("cycles for keypair generation: ");
#ifdef MPS2_AN386
    (void)cycles;
    sprintf(cycles_str, "[cycle counts not meaningful in qemu emulation]\n");
#else
    sprintf(cycles_str, "%llu\n", cycles);
#endif
    hal_send_str(cycles_str);

    // Encapsulation benchmark
    cycles = hal_get_time();
    pqcrystals_kyber768_ref_enc(ct, ss, pk);
    cycles = hal_get_time() - cycles;
    hal_send_str("cycles for encapsulation: ");
#ifdef MPS2_AN386
    (void)cycles;
    sprintf(cycles_str, "[cycle counts not meaningful in qemu emulation]\n");
#else
    sprintf(cycles_str, "%llu\n", cycles);
#endif
    hal_send_str(cycles_str);

    // Decapsulation benchmark
    cycles = hal_get_time();
    pqcrystals_kyber768_ref_dec(ss, ct, sk);
    cycles = hal_get_time() - cycles;
    hal_send_str("cycles for decapsulation: ");
#ifdef MPS2_AN386
    (void)cycles;
    sprintf(cycles_str, "[cycle counts not meaningful in qemu emulation]\n");
#else
    sprintf(cycles_str, "%llu\n", cycles);
#endif
    hal_send_str(cycles_str);

    hal_send_str("Benchmarks completed!\n");
}

// ---------------------------------------------------------------------------
// profiling: cycles of each building block (one call each), times how often
// it is called in one keygen / encaps / decaps (counted from indcpa.c and kem.c).
// each line shows the total cost per operation and its share of that operation,
// so the biggest percentages are the bottlenecks.
//
// only "top level" calls are counted, so nothing is counted twice:
// e.g. poly_ntt already contains ntt + poly_reduce, and
// polyvec_basemul_acc already contains 3 poly_basemul + 2 poly_add + 1 poly_reduce.
// lines with calls 0/0/0 are only there to compare asm vs C.
// ---------------------------------------------------------------------------

// the C reference versions (*_ref) only exist in commits where the asm version
// replaced them. weak references: if a commit doesn't have one, its address is
// NULL and that line is skipped, so this test.c works on every commit.
// (the asm label gives the real symbol name; the prof_ name avoids clashing with the headers)
extern void prof_ntt_ref(int16_t r[256])
    __asm__("pqcrystals_kyber768_ref_ntt_ref") __attribute__((weak));
extern void prof_poly_add_ref(poly *r, const poly *a, const poly *b)
    __asm__("pqcrystals_kyber768_ref_poly_add_ref") __attribute__((weak));
extern void prof_poly_sub_ref(poly *r, const poly *a, const poly *b)
    __asm__("pqcrystals_kyber768_ref_poly_sub_ref") __attribute__((weak));
extern void prof_invntt_ref(int16_t r[256])
    __asm__("pqcrystals_kyber768_ref_invntt_ref") __attribute__((weak));
extern void prof_poly_reduce_ref(poly *r)
    __asm__("pqcrystals_kyber768_ref_poly_reduce_ref") __attribute__((weak));
extern void prof_polyvec_basemul_acc_montgomery_ref(poly *r, const polyvec *a, const polyvec *b)
    __asm__("pqcrystals_kyber768_ref_polyvec_basemul_acc_montgomery_ref") __attribute__((weak));

static uint64_t prof_total[3]; // measured cycles of keygen, encaps, decaps
static uint64_t prof_sum[3];   // sum of all profiled blocks per operation

#ifndef MPS2_AN386
// percentage of part in total (0 if total is unknown)
static unsigned percent(uint64_t part, uint64_t total)
{
    return total ? (unsigned)((part * 100) / total) : 0;
}
#endif

// prints one profiling line and adds it to the per-operation sums
static void print_profile(const char *name, uint64_t cycles,
                          unsigned kg, unsigned enc, unsigned dec)
{
    char str[200];
#ifdef MPS2_AN386
    (void)cycles;
    sprintf(str, "%s: [not meaningful in qemu] | calls kg/enc/dec: %u/%u/%u",
            name, kg, enc, dec);
#else
    uint64_t t_kg = cycles * kg, t_enc = cycles * enc, t_dec = cycles * dec;
    prof_sum[0] += t_kg;
    prof_sum[1] += t_enc;
    prof_sum[2] += t_dec;
    sprintf(str, "%s: %llu | calls kg/enc/dec: %u/%u/%u | kg %llu (%u%%) enc %llu (%u%%) dec %llu (%u%%)",
            name, (unsigned long long)cycles, kg, enc, dec,
            (unsigned long long)t_kg, percent(t_kg, prof_total[0]),
            (unsigned long long)t_enc, percent(t_enc, prof_total[1]),
            (unsigned long long)t_dec, percent(t_dec, prof_total[2]));
#endif
    hal_send_str(str);
}

// time one call of CALL, then print it with its call counts
#define PROFILE(NAME, KG, ENC, DEC, CALL)            \
    do {                                             \
        uint64_t prof_t0 = hal_get_time();           \
        CALL;                                        \
        uint64_t prof_t1 = hal_get_time();           \
        print_profile(NAME, prof_t1 - prof_t0, KG, ENC, DEC); \
    } while (0)

// fill a polynomial with random coefficients in [0, q)
static void random_poly(poly *p)
{
    randombytes((uint8_t *)p->coeffs, sizeof(p->coeffs));
    poly_reduce(p);
}

static void run_profile(void)
{
    static polyvec mat[KYBER_K];
    static polyvec va, vb;
    static poly a, b, r;
    static uint8_t seed[KYBER_SYMBYTES];
    static uint8_t pk[pqcrystals_kyber768_ref_PUBLICKEYBYTES];
    static uint8_t sk[pqcrystals_kyber768_ref_SECRETKEYBYTES];
    static uint8_t ct[pqcrystals_kyber768_ref_CIPHERTEXTBYTES];
    static uint8_t ss[pqcrystals_kyber768_ref_BYTES];
    static uint8_t buf[KYBER_POLYVECBYTES];
    static uint8_t msg[KYBER_INDCPA_MSGBYTES];
    static uint8_t out[64];
    unsigned int i;
    uint64_t t0;
    char str[200];

    hal_send_str("\n=== Profiling (cycles per call | calls | total per operation (% of it)) ===\n");

    // totals of the three operations, used for the percentages
    t0 = hal_get_time();
    pqcrystals_kyber768_ref_keypair(pk, sk);
    prof_total[0] = hal_get_time() - t0;
    t0 = hal_get_time();
    pqcrystals_kyber768_ref_enc(ct, ss, pk);
    prof_total[1] = hal_get_time() - t0;
    t0 = hal_get_time();
    pqcrystals_kyber768_ref_dec(ss, ct, sk);
    prof_total[2] = hal_get_time() - t0;
    prof_sum[0] = prof_sum[1] = prof_sum[2] = 0;

    randombytes(seed, sizeof(seed));
    randombytes(msg, sizeof(msg));
    random_poly(&a);
    random_poly(&b);
    for (i = 0; i < KYBER_K; i++) {
        random_poly(&va.vec[i]);
        random_poly(&vb.vec[i]);
    }

    //                                                    kg enc dec
    hal_send_str("-- keccak (hashing / sampling) --");
    PROFILE("gen_matrix (9 polys, shake128)",              1, 1, 1, gen_matrix(mat, seed, 0));
    PROFILE("poly_getnoise_eta1 (shake256 + cbd)",         6, 3, 3, poly_getnoise_eta1(&r, seed, 0));
    PROFILE("poly_getnoise_eta2 (shake256 + cbd)",         0, 4, 4, poly_getnoise_eta2(&r, seed, 0));
    PROFILE("hash_h (sha3-256 of pk)",                     1, 1, 0, hash_h(out, pk, sizeof(pk)));
    PROFILE("hash_g (sha3-512, 64 bytes)",                 1, 1, 1, hash_g(out, out, 2 * KYBER_SYMBYTES));
    PROFILE("rkprf (shake256 of ct)",                      0, 0, 1, rkprf(out, seed, ct));

    hal_send_str("-- ntt / multiplication --");
    r = a; PROFILE("poly_ntt (ntt + reduce)",              6, 3, 6, poly_ntt(&r));
    r = a; PROFILE("  ntt (current, inside poly_ntt)",     0, 0, 0, ntt(r.coeffs));
    if (prof_ntt_ref) {
        r = a; PROFILE("  ntt_ref (C, comparison)",        0, 0, 0, prof_ntt_ref(r.coeffs));
    } else {
        hal_send_str("  ntt_ref (C, comparison): not in this commit");
    }
    r = a; PROFILE("poly_invntt_tomont (current)",         0, 4, 5, poly_invntt_tomont(&r));
    if (prof_invntt_ref) {
        r = a; PROFILE("  invntt_ref (C, comparison)",     0, 0, 0, prof_invntt_ref(r.coeffs));
    } else {
        hal_send_str("  invntt_ref (C, comparison): not in this commit");
    }
    PROFILE("polyvec_basemul_acc_montgomery (current)",    3, 4, 5, polyvec_basemul_acc_montgomery(&r, &va, &vb));
    if (prof_polyvec_basemul_acc_montgomery_ref) {
        PROFILE("  polyvec_basemul_acc_montgomery_ref (C, comparison)", 0, 0, 0, prof_polyvec_basemul_acc_montgomery_ref(&r, &va, &vb));
        PROFILE("  poly_basemul_montgomery (C, inside the ref)", 0, 0, 0, poly_basemul_montgomery(&r, &a, &b));
    } else {
        hal_send_str("  polyvec_basemul_acc_montgomery_ref (C, comparison): not in this commit");
        PROFILE("  poly_basemul_montgomery (inside acc)",  0, 0, 0, poly_basemul_montgomery(&r, &a, &b));
    }
    r = a; PROFILE("poly_tomont",                          3, 0, 0, poly_tomont(&r));
    r = a; PROFILE("poly_reduce (current, direct calls)",  3, 4, 5, poly_reduce(&r));
    if (prof_poly_reduce_ref) {
        r = a; PROFILE("  poly_reduce_ref (C, comparison)", 0, 0, 0, prof_poly_reduce_ref(&r));
    } else {
        hal_send_str("  poly_reduce_ref (C, comparison): not in this commit");
    }

    hal_send_str("-- add / sub --");
    PROFILE("poly_add (current, direct calls)",            3, 5, 5, poly_add(&r, &a, &b));
    if (prof_poly_add_ref) {
        PROFILE("  poly_add_ref (C, comparison)",          0, 0, 0, prof_poly_add_ref(&r, &a, &b));
    } else {
        hal_send_str("  poly_add_ref (C, comparison): not in this commit");
    }
    PROFILE("poly_sub (current)",                          0, 0, 1, poly_sub(&r, &a, &b));
    if (prof_poly_sub_ref) {
        PROFILE("  poly_sub_ref (C, comparison)",          0, 0, 0, prof_poly_sub_ref(&r, &a, &b));
    } else {
        hal_send_str("  poly_sub_ref (C, comparison): not in this commit");
    }

    hal_send_str("-- (de)serialization / compression --");
    PROFILE("polyvec_compress (10 bit)",                   0, 1, 1, polyvec_compress(ct, &va));
    PROFILE("poly_compress (4 bit)",                       0, 1, 1, poly_compress(ct, &a));
    PROFILE("polyvec_decompress (10 bit)",                 0, 0, 1, polyvec_decompress(&vb, ct));
    PROFILE("poly_decompress (4 bit)",                     0, 0, 1, poly_decompress(&r, ct));
    PROFILE("polyvec_tobytes",                             2, 0, 0, polyvec_tobytes(buf, &va));
    PROFILE("polyvec_frombytes",                           0, 1, 2, polyvec_frombytes(&vb, buf));
    PROFILE("poly_frommsg",                                0, 1, 1, poly_frommsg(&r, msg));
    PROFILE("poly_tomsg",                                  0, 0, 1, poly_tomsg(msg, &a));

#ifdef MPS2_AN386
    (void)str;
#else
    // what the profiled blocks cover; the rest is packing, memcpy, verify, ...
    sprintf(str, "profiled total: kg %llu of %llu (%u%%) | enc %llu of %llu (%u%%) | dec %llu of %llu (%u%%)",
            (unsigned long long)prof_sum[0], (unsigned long long)prof_total[0], percent(prof_sum[0], prof_total[0]),
            (unsigned long long)prof_sum[1], (unsigned long long)prof_total[1], percent(prof_sum[1], prof_total[1]),
            (unsigned long long)prof_sum[2], (unsigned long long)prof_total[2], percent(prof_sum[2], prof_total[2]));
    hal_send_str(str);
#endif

    hal_send_str("Profiling completed!\n");
}

static void run_stack(void)
{
    uint8_t pk[pqcrystals_kyber768_ref_PUBLICKEYBYTES];
    uint8_t sk[pqcrystals_kyber768_ref_SECRETKEYBYTES];
    uint8_t ct[pqcrystals_kyber768_ref_CIPHERTEXTBYTES];
    uint8_t ss[pqcrystals_kyber768_ref_BYTES];
    size_t stack_usage;
    char outstr[128];

    hal_send_str("\n=== Stack Usage Measurements ===\n");

    // Measure stack usage for keypair generation
    hal_send_str("Measuring keypair generation stack usage...\n");
    hal_spraystack();
    pqcrystals_kyber768_ref_keypair(pk, sk);
    stack_usage = hal_checkstack();
    sprintf(outstr, "stack usage for keypair generation: %lu bytes", (unsigned long)stack_usage);
    hal_send_str(outstr);

    // Measure stack usage for encapsulation
    hal_send_str("Measuring encapsulation stack usage...\n");
    hal_spraystack();
    pqcrystals_kyber768_ref_enc(ct, ss, pk);
    stack_usage = hal_checkstack();
    sprintf(outstr, "stack usage for encapsulation: %lu bytes", (unsigned long)stack_usage);
    hal_send_str(outstr);

    // Measure stack usage for decapsulation
    hal_send_str("Measuring decapsulation stack usage...\n");
    hal_spraystack();
    pqcrystals_kyber768_ref_dec(ss, ct, sk);
    stack_usage = hal_checkstack();
    sprintf(outstr, "stack usage for decapsulation: %lu bytes", (unsigned long)stack_usage);
    hal_send_str(outstr);

    hal_send_str("Stack measurements completed!\n");
}

int main(void)
{
    hal_setup(CLOCK_BENCHMARK);

    // First test: verify keypair generation test vectors
    int test_result = test_keygen_vector();
    if(test_result != 0) {
        hal_send_str("\n*** TEST FAILED ***\n");
        return -1;
    }

    // Second test: verify encapsulation test vectors
    test_result = test_encaps_vector();
    if(test_result != 0) {
        hal_send_str("\n*** TEST FAILED ***\n");
        return -1;
    }

    // Third test: verify decapsulation test vectors
    test_result = test_decaps_vector();
    if(test_result != 0) {
        hal_send_str("\n*** TEST FAILED ***\n");
        return -1;
    }

    // Fourth test: functional test
    hal_send_str("\n=== Test 4: Functional KEM Test ===\n");
    test_result = run_test();

    run_speed();
    run_profile();
    run_stack();

    if(test_result != 0) {
        hal_send_str("\n*** TEST FAILED ***\n");
        return -1;
    }

    hal_send_str("\n*** ALL GOOD ***\n");
    return 0;
}