@ Polynomial arithmetic for ML-KEM (Kyber), ARMv7E-M (Cortex-M4) assembly.
@
@ void poly_add(poly *r, const poly *a, const poly *b);   r[i] = a[i] + b[i]
@ void poly_sub(poly *r, const poly *a, const poly *b);   r[i] = a[i] - b[i]
@ void poly_reduce(poly *r);                             r[i] = barrett_reduce(r[i])
@ void polyvec_basemul_acc_montgomery(poly *r, const polyvec *a, const polyvec *b)
@
@   - poly is { int16_t coeffs[256]; } = 512 bytes = 128 words
@   - no modular reduction (same as the C reference in poly.c)
@   - r may be the same pointer as a or b (callers do poly_add(&v, &v, &k)),
@     so each word must be loaded before the result for it is stored

#include "params.h"

    .syntax unified
    .thumb
    .text

@ ---------------------------------------------------------------------------
@ Macros
@ ---------------------------------------------------------------------------

@ TODO (optional): a macro for one step of the loop body, e.g.
@   load words from a and b, combine them two coefficients at a time
@   (sadd16 / ssub16), store to r
@ .macro ...
@ .endm

@ ---------------------------------------------------------------------------
@ void poly_add(poly *r, const poly *a, const poly *b)
@
@ Register map (suggested):
@   r0      : r pointer   (argument 1)
@   r1      : a pointer   (argument 2)
@   r2      : b pointer   (argument 3)
@   r3      : loop counter or end pointer
@   r4-r11  : loaded words / results (callee-saved: pushed below)
@   r12, lr : free scratch
@ ---------------------------------------------------------------------------
    .align 2
    .global KYBER_NAMESPACE(poly_add)
    .type   KYBER_NAMESPACE(poly_add), %function
KYBER_NAMESPACE(poly_add):
    push    {r4-r11, lr}            @ drop registers you don't use from both lists

    mov     r3, #8                  @ 8 iterations x 4 copies x 8 coefficients = 256
1:
    .rept 4
    ldm r1!, {r4 - r7}
    ldm r2!, {r8 - r11}
    sadd16 r4, r4, r8                @ add 4 words from a
    sadd16 r5, r5, r9
    sadd16 r6, r6, r10
    sadd16 r7, r7, r11
    stm r0!, {r4 - r7}               @ store 4 words to
    .endr
    subs    r3, r3, #1
    bne     1b

    pop     {r4-r11, pc}
    .size   KYBER_NAMESPACE(poly_add), . - KYBER_NAMESPACE(poly_add)

@ ---------------------------------------------------------------------------
@ void poly_sub(poly *r, const poly *a, const poly *b)
@
@ Same register map as poly_add.
@ ---------------------------------------------------------------------------
    .align 2
    .global KYBER_NAMESPACE(poly_sub)
    .type   KYBER_NAMESPACE(poly_sub), %function
KYBER_NAMESPACE(poly_sub):
    push    {r4-r11, lr}

    @ TODO: loop over the 128 words
    mov     r3, #8                  @ 8 iterations x 4 copies x 8 coefficients = 256
1:
    .rept 4
    ldm r1!, {r4 - r7}
    ldm r2!, {r8 - r11}
    ssub16 r4, r4, r8                @ sub 4 words from a
    ssub16 r5, r5, r9
    ssub16 r6, r6, r10
    ssub16 r7, r7, r11
    stm r0!, {r4 - r7}               @ store 4 words to
    .endr
    subs    r3, r3, #1
    bne     1b
    
    pop     {r4-r11, pc}
    .size   KYBER_NAMESPACE(poly_sub), . - KYBER_NAMESPACE(poly_sub)

@ ---------------------------------------------------------------------------
@ void poly_reduce(poly *r)
@
@ Barrett reduction of all 256 coefficients, exactly like barrett_reduce() in
@ reduce.c (same result for every int16 input):
@     t = (v*a + 2^25) >> 26,   v = round(2^26 / q) = 20159
@     a = a - t*q                (centered representative, |a| <= (q-1)/2)
@ two coefficients per word: the multiplies take one halfword each
@ (smlabb/smlatb), and ssub16 does both subtractions at once.
@
@   r0      : r pointer, r3: end pointer
@   r1      : v (bottom half) and q (top half)
@   r2      : 2^25, the rounding constant
@   r4-r11  : 8 words (16 coefficients)
@   r12, lr : scratch
@ ---------------------------------------------------------------------------

@ a = barrett(a) for both halfwords of a
.macro doublebarrett a
    smlabb  r12, \a, r1, r2         @ v*a_lo + 2^25
    smlatb  lr,  \a, r1, r2         @ v*a_hi + 2^25
    asr     r12, r12, #26           @ t_lo
    asr     lr,  lr,  #26           @ t_hi
    smulbt  r12, r12, r1            @ t_lo*q
    smulbt  lr,  lr,  r1            @ t_hi*q
    pkhbt   r12, r12, lr, lsl #16   @ (t_lo*q, t_hi*q)
    ssub16  \a, \a, r12             @ a - t*q, both halves
.endm

    .align 2
    .global KYBER_NAMESPACE(poly_reduce)
    .type   KYBER_NAMESPACE(poly_reduce), %function
KYBER_NAMESPACE(poly_reduce):
    push    {r4-r11, lr}
    movw    r1, #20159              @ v = ((1<<26) + q/2) / q
    movt    r1, #KYBER_Q            @ q in the top half
    mov     r2, #(1 << 25)
    add     r3, r0, #512            @ 256 coefficients * 2 bytes
1:
    ldm     r0, {r4-r11}
    doublebarrett r4
    doublebarrett r5
    doublebarrett r6
    doublebarrett r7
    doublebarrett r8
    doublebarrett r9
    doublebarrett r10
    doublebarrett r11
    stm     r0!, {r4-r11}
    cmp     r0, r3
    bne     1b

    pop     {r4-r11, pc}
    .size   KYBER_NAMESPACE(poly_reduce), . - KYBER_NAMESPACE(poly_reduce)

@ ---------------------------------------------------------------------------
@ void polyvec_basemul_acc_montgomery(poly *r, const polyvec *a, const polyvec *b)
@
@ r = reduce( sum over k of basemul(a[k], b[k]) ), in the NTT domain, times 2^-16.
@ Same result as the C version (polyvec_basemul_acc_montgomery_ref in polyvec.c),
@ which reduces every product on its own (fqmul), adds the KYBER_K polynomials and
@ then runs poly_reduce. Here, for every pair (r0, r1) of coefficients with zeta:
@     b1'  = fqmul(b1, zeta)                    (= b1*zeta*2^-16 mod q)
@     acc0 = sum_k a0*b0 + a1*b1'               smlad:  both products in one
@     acc1 = sum_k a0*b1 + a1*b0                smladx: both cross products in one
@     r0 = barrett(montgomery(acc0)), r1 = barrett(montgomery(acc1))
@ so there is one Montgomery reduction per output coefficient instead of one per
@ product. Both are congruent to the C result mod q, and Barrett gives the unique
@ centered representative, so the output is bit-exact.
@ Bounds: inputs |a|, |b| <= 4095 (frombytes) and |b1'| < q give
@ |acc| < KYBER_K * 2 * 4095 * 3329 < 9.1e7 < q * 2^15, the Montgomery input limit.
@
@   r0      : r pointer            r1: a pointer       r2: b pointer
@   r3      : pointer into basemul_zetas (zeta, -zeta) per 4 coefficients
@   r4      : QINV' = -q^-1 mod 2^16 = 3327 (bottom half), q (top half)
@   r5      : v = 20159 (bottom), q (top), for Barrett
@   r6      : 2^25, Barrett rounding
@   r7      : (zeta, -zeta) of these 4 coefficients
@   r8, r9  : acc0, acc1
@   r10,r11 : a word, b word (a0, a1), (b0, b1); Barrett scratch at the end
@   r12, lr : scratch
@   [sp]    : end of r
@ ---------------------------------------------------------------------------

@ montgomery reduction of a 32-bit x: the result is in the top half of x
@   u = (x mod 2^16) * QINV' mod 2^16;  x = x + u*q  (low half becomes 0)
.macro montgomery x
    smulbb  lr, \x, r4
    smlabt  \x, lr, r4, \x
.endm

@ one term k of one coefficient pair: offset off into a[k] and b[k],
@ zh = b (first pair: zeta) or t (second pair: -zeta), first = 1 starts the sums
.macro basemul_term off, zh, first, post=0
  .if \post
    ldr     r10, [r1], #4
    ldr     r11, [r2], #4
  .else
    ldr     r10, [r1, #\off]
    ldr     r11, [r2, #\off]
  .endif
    smult\zh r12, r11, r7             @ b1 * (+-zeta)
    montgomery r12                    @ top half: b1' = fqmul(b1, +-zeta)
    pkhbt   r12, r11, r12             @ (b0, b1')
  .if \first
    smuad   r8, r10, r12              @ a0*b0 + a1*b1'
    smuadx  r9, r10, r11              @ a0*b1 + a1*b0
  .else
    smlad   r8, r10, r12, r8
    smladx  r9, r10, r11, r9
  .endif
.endm

@ Barrett reduction of both halfwords of a (as poly_reduce), scratch t1, t2
.macro barrett2 a, t1, t2
    smlabb  \t1, \a, r5, r6
    smlatb  \t2, \a, r5, r6
    asr     \t1, \t1, #26
    asr     \t2, \t2, #26
    smulbt  \t1, \t1, r5
    smulbt  \t2, \t2, r5
    pkhbt   \t1, \t1, \t2, lsl #16
    ssub16  \a, \a, \t1
.endm

@ one coefficient pair (2 output coefficients), all KYBER_K terms
.macro basemul_pair zh
    .set k, 1
    .rept KYBER_K - 1
    basemul_term k * KYBER_N * 2, \zh, (k == 1)   @ poly k is 512 bytes further
    .set k, k + 1
    .endr
    basemul_term 0, \zh, 0, 1        @ k = 0 last: advances the pointers
    montgomery r8
    montgomery r9
    pkhtb   r8, r9, r8, asr #16       @ (r0, r1)
    barrett2 r8, r10, r11
    str     r8, [r0], #4
.endm

    .align 2
    .global KYBER_NAMESPACE(polyvec_basemul_acc_montgomery)
    .type   KYBER_NAMESPACE(polyvec_basemul_acc_montgomery), %function
KYBER_NAMESPACE(polyvec_basemul_acc_montgomery):
    push    {r4-r11, lr}
    add     r12, r0, #512             @ end of r
    push    {r12}
    adr     r3, basemul_zetas
    movw    r4, #3327                 @ QINV' = -QINV
    movt    r4, #KYBER_Q
    movw    r5, #20159                @ Barrett v
    movt    r5, #KYBER_Q
    mov     r6, #(1 << 25)
1:
    ldr     r7, [r3], #4              @ (zeta, -zeta)
    basemul_pair b                    @ r[4i], r[4i+1] with zeta
    basemul_pair t                    @ r[4i+2], r[4i+3] with -zeta
    ldr     r12, [sp]
    cmp     r0, r12
    bne     1b

    add     sp, sp, #4
    pop     {r4-r11, pc}

@ (zetas[64+i], -zetas[64+i]) as (bottom, top) halfwords, i = 0..63
    .align 2
basemul_zetas:
    .word 0x044ffbb1, 0xfe5201ae, 0xfdd5022b, 0xfcb5034b, 0x04e3fb1d, 0xfc990367, 0xf9f2060e, 0xff970069
    .word 0xfe5a01a6, 0xfdb5024b, 0xff4f00b1, 0x00ebff15, 0x0123fedd, 0x01ccfe34, 0xf9da0626, 0xf98b0675
    .word 0x00f6ff0a, 0xfcf6030a, 0xfb790487, 0x0093ff6d, 0x0309fcf7, 0xfa3505cb, 0x025afda6, 0xfba1045f
    .word 0x0636f9ca, 0xfd7c0284, 0x0368fc98, 0xfea3015d, 0xfe5e01a2, 0xfeb70149, 0x009cff64, 0x004bffb5
    .word 0xfccf0331, 0xfbb70449, 0xfda5025b, 0xfd9e0262, 0xfad6052a, 0x0505fafb, 0x05b9fa47, 0xfe800180
    .word 0x04bffb41, 0x0088ff78, 0xfb3e04c2, 0x0537fac9, 0x036afc96, 0xff2400dc, 0x04a3fb5d, 0x067bf985
    .word 0x04a1fb5f, 0x05fafa06, 0x04fefb02, 0xfce6031a, 0x05e6fa1a, 0x0356fcaa, 0x0366fc9a, 0xfe2201de
    .word 0x006cff94, 0x0134fecc, 0xfc1c03e4, 0xfc2103df, 0xfc4203be, 0x05b4fa4c, 0xfa0e05f2, 0xf9a4065c
    .size   KYBER_NAMESPACE(polyvec_basemul_acc_montgomery), . - KYBER_NAMESPACE(polyvec_basemul_acc_montgomery)
