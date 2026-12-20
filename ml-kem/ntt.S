@ Forward NTT for ML-KEM (Kyber), ARMv7E-M (Cortex-M4) assembly.
@
@ void ntt(int16_t r[256]);
@   - in-place, input in standard order, output in bit-reversed order
@   - must produce values congruent mod q to the C reference (ntt_ref);
@     poly_ntt() runs poly_reduce() afterwards
@   - code size limit: 1024 bytes of .text (twiddles in C .rodata do not count)
@
@ AI note: written by me; claude (claude code) helped with small rewrites, reviews
@ and comments. see the AI statement in the report.

#include "params.h"

    .syntax unified
    .thumb
    .text

@ ---------------------------------------------------------------------------
@ Constants
@ ---------------------------------------------------------------------------
.equ Q,     KYBER_Q             @ 3329
.equ QINV,  3327                @ -q^-1 mod 2^16  (q * 3327 == -1 mod 2^16)

@ ---------------------------------------------------------------------------
@ Macros
@ ---------------------------------------------------------------------------

@ montgomery_mul  res, a, b, qq, tmp [, op]
@   res.top16 = a.bottom16 * b.<half>16 * 2^-16 mod q   (bottom 16 bits of res = 0)
@   op picks the halves of the first product: smulbb (default) uses b.bottom,
@   smulbt uses b.top.
@   qq: register holding Q in the bottom half and QINV in the top half
@   tmp must differ from res and qq.
.macro montgomery_mul res, a, b, qq, tmp, op=smulbb
    \op    \res, \a, \b             @ t = a * b                      (32-bit)
    smultb \tmp, \qq, \res          @ m = QINV * t   (low 16 bits used)
    smlabb \res, \tmp, \qq, \res    @ res = m*Q + t  -> low 16 bits are 0
.endm

@ butterfly  A, B, zeta, t0, t1, tmp, qq
@   Two packed Cooley-Tukey butterflies at once:
@     A = (a0, a1) = (r[j], r[j+1]),  B = (b0, b1) = (r[j+len], r[j+len+1])
@     t_i = zeta * b_i * 2^-16 ;  b_i' = a_i - t_i ;  a_i' = a_i + t_i
@   Overwrites A and B with the results; t0, t1, tmp are scratch.
.macro butterfly A, B, zeta, t0, t1, tmp, qq
    montgomery_mul \t0, \zeta, \B, \qq, \tmp          @ t0.top = zeta*b0
    montgomery_mul \t1, \zeta, \B, \qq, \tmp, smulbt  @ t1.top = zeta*b1
    pkhtb   \t0, \t1, \t0, asr #16                    @ t0 = (t0.top, t1.top) packed
    ssub16  \B, \A, \t0                               @ B = (a0-t0, a1-t1)
    sadd16  \A, \A, \t0                               @ A = (a0+t0, a1+t1)
.endm

@ ---------------------------------------------------------------------------
@ void ntt(int16_t r[256])
@
@ One generic loop body handles all 7 layers (len = 128 .. 2): for len >= 2,
@ r[j] and r[j+1] share the same zeta, so every 32-bit word holds two
@ coefficients that go through the same butterfly.
@
@ Register map:
@   r0      : pointer to r[]                (argument)
@   r1      : pointer into zetas[]          (starts at &zetas[1])
@   r2      : len in bytes (len * 2): 256, 128, ..., 4
@   r3      : start of the current block
@   r4      : end of the polynomial (r + 512 bytes)
@   r5      : zeta for the current block
@   r6, r7  : A = (r[j], r[j+1]),  B = (r[j+len], r[j+len+1])
@   r8-r10  : butterfly scratch
@   r11     : end of the current block's first half (start + len)
@   r12     : constants  (QINV << 16) | Q
@   lr      : j pointer (inner loop)
@ ---------------------------------------------------------------------------
    .align 2
    .global KYBER_NAMESPACE(ntt)
    .type   KYBER_NAMESPACE(ntt), %function
KYBER_NAMESPACE(ntt):
    push    {r4-r11, lr}

    @ constants: bottom half = Q, top half = QINV (movw/movt avoids a literal pool)
    movw    r12, #Q
    movt    r12, #QINV

    @ twiddle pointer: zetas[1] (zetas[0] is unused by the forward NTT)
    ldr     r1, =KYBER_NAMESPACE(zetas)
    adds    r1, #2

    add     r4, r0, #512            @ end of polynomial
    mov     r2, #256                @ len = 128 coefficients = 256 bytes

ntt_layer:                          @ for len = 128 .. 2
    mov     r3, r0                  @ start = 0

ntt_block:                          @ for start = 0; start < 256; start += 2*len
    ldrsh   r5, [r1], #2            @ zeta = zetas[k++]
    add     r11, r3, r2             @ block's first half ends at start + len
    mov     lr, r3                  @ j = start

ntt_inner:                          @ for j = start; j < start + len; j += 2
    ldr     r6, [lr]                @ A = (r[j], r[j+1])
    ldr     r7, [lr, r2]            @ B = (r[j+len], r[j+len+1])
    butterfly r6, r7, r5, r8, r9, r10, r12
    str     r7, [lr, r2]
    str     r6, [lr], #4            @ j += 2
    cmp     lr, r11
    bne     ntt_inner

    add     r3, r3, r2, lsl #1      @ start += 2*len
    cmp     r3, r4
    bne     ntt_block

    lsr     r2, r2, #1              @ len >>= 1
    cmp     r2, #2                  @ stop after len = 2 (4 bytes)
    bne     ntt_layer

    pop     {r4-r11, pc}

    .ltorg                      @ literal pool for "ldr =zetas" (counts toward .text)
    .size   KYBER_NAMESPACE(ntt), . - KYBER_NAMESPACE(ntt)
