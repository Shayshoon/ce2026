@ Inverse NTT for ML-KEM (Kyber), ARMv7E-M (Cortex-M4) assembly.
@
@ void invntt(int16_t r[256]);
@   - in place, input in bit-reversed order, output in standard order, times the
@     Montgomery factor 2^16 (like invntt_ref in ntt.c, which poly_invntt_tomont used)
@   - result congruent mod q to invntt_ref, with |r[i]| < q; not bit-exact, because
@     the Barrett reductions happen at different points. every caller adds and then
@     reduces the result (poly_reduce), so congruence and the bound are what matter.
@
@ Gentleman-Sande butterflies, two at a time (one 32-bit word = two coefficients that
@ share a zeta), the same layout as ntt.S run backwards:
@     a' = a + b,   b' = zeta * (b - a) * 2^-16
@ Bounds (input |r| < q):  b' is a Montgomery product, |b'| < q.  a' doubles each
@ layer: 2q, 4q, 8q = 26632 < 2^15, so only the sums of layers 3 and 6 are reduced
@ (Barrett, |a| <= q). layer 7 has |a + b| < 2q and folds in the final scaling:
@     a' = fqmul(a + b, f),  b' = fqmul(fqmul(zeta, f), b - a),   f = 1441 = mont^2/128
@ so there is no separate scaling pass.
@ Barrett here is the plain one, t = (v*a) >> 26, result in [-q, q).
@
@ AI note: written by me; claude (claude code) helped with small rewrites, reviews
@ and comments. see the AI statement in the report.

#include "params.h"

    .syntax unified
    .thumb
    .text

.equ Q,     KYBER_Q             @ 3329
.equ QINV,  3327                @ -q^-1 mod 2^16
.equ F,     1441                @ mont^2 / 128

@ res.top16 = a.<half> * b.<half> * 2^-16 mod q (op picks the halves, as in ntt.S)
@ r12 = (QINV << 16) | Q
.macro montgomery_mul res, a, b, tmp, op=smulbb
    \op    \res, \a, \b
    smultb \tmp, r12, \res
    smlabb \res, \tmp, r12, \res
.endm

@ two GS butterflies: A = (a0, a1), B = (b0, b1), zeta in the bottom half of r5
@ scratch r8-r10
.macro gs_butterfly
    ssub16  r8, r7, r6                          @ d = b - a
    sadd16  r6, r6, r7                          @ a + b
    montgomery_mul r9, r5, r8, r10              @ r9.top = zeta*d0
    montgomery_mul r7, r5, r8, r10, smulbt      @ r7.top = zeta*d1
    pkhtb   r7, r7, r9, asr #16
.endm

@ Barrett of both halves of r6, r4 = (Q << 16) | v, scratch r8, r9
.macro barrett2
    smulbb  r8, r6, r4
    smultb  r9, r6, r4
    asr     r8, r8, #26
    asr     r9, r9, #26
    smulbt  r8, r8, r4
    smulbt  r9, r9, r4
    pkhbt   r8, r8, r9, lsl #16
    ssub16  r6, r6, r8
.endm

@ one layer; len in bytes (2 * len coefficients), reduce = Barrett on the sums
.macro gs_layer len, reduce
    mov     r3, r0                  @ start = 0
1:
    ldrsh   r5, [r1], #2            @ zeta
    add     r11, r3, #\len          @ end of the block's first half
2:
    ldr     r6, [r3]                @ A = (r[j], r[j+1])
    ldr     r7, [r3, #\len]         @ B = (r[j+len], r[j+len+1])
    gs_butterfly
  .if \reduce
    barrett2
  .endif
    str     r7, [r3, #\len]
    str     r6, [r3], #4
    cmp     r3, r11
    bne     2b
    add     r3, r3, #\len           @ next block
    cmp     r3, lr
    bne     1b
.endm

    .align 2
    .global KYBER_NAMESPACE(invntt)
    .type   KYBER_NAMESPACE(invntt), %function
KYBER_NAMESPACE(invntt):
    push    {r4-r11, lr}
    movw    r12, #Q
    movt    r12, #QINV
    movw    r4, #20159              @ Barrett v = round(2^26 / q)
    movt    r4, #Q
    adr     r1, invntt_zetas
    add     lr, r0, #512            @ end of r

    gs_layer 4, 0                   @ len 2
    gs_layer 8, 0                   @ len 4
    gs_layer 16, 1                  @ len 8, |a| reaches 8q: reduce
    gs_layer 32, 0                  @ len 16
    gs_layer 64, 0                  @ len 32
    gs_layer 128, 1                 @ len 64, reduce

    @ layer 7 (len 128), with the scaling by f folded in
    ldr     r5, [r1]                @ (fqmul(zeta, f), f)
    mov     r3, r0
    add     r11, r0, #256           @ end of the first half
3:
    ldr     r6, [r3]
    ldr     r7, [r3, #256]
    ssub16  r8, r7, r6                          @ d = b - a
    sadd16  r6, r6, r7                          @ a + b
    montgomery_mul r9, r5, r8, r10              @ zeta*f*d0
    montgomery_mul r7, r5, r8, r10, smulbt      @ zeta*f*d1
    pkhtb   r7, r7, r9, asr #16
    montgomery_mul r8, r5, r6, r10, smultb      @ f*(a0+b0)
    montgomery_mul r9, r5, r6, r10, smultt      @ f*(a1+b1)
    pkhtb   r6, r9, r8, asr #16
    str     r7, [r3, #256]
    str     r6, [r3], #4
    cmp     r3, r11
    bne     3b

    pop     {r4-r11, pc}

@ zetas in the order the layers use them: zetas[127], zetas[126], ..., zetas[2],
@ then (fqmul(zetas[1], f), f) for layer 7
    .align 2
invntt_zetas:
    .hword 1628, 1522, -1460, 958, 991, 996, -308, -108, 478
    .hword -870, -854, -1510, 794, -1278, -1530, -1185, -1659, -1187
    .hword 220, -874, -1335, 1218, -136, -1215, 384, -1465, -1285
    .hword 1322, 610, 603, 1097, 817, -75, -156, 329, 418
    .hword 349, -872, 644, -1590, 1119, -602, 1483, -777, -147
    .hword 1159, 778, -246, 1653, 1574, -460, -291, -235, 177
    .hword 587, 422, 105, 1550, 871, -1251, 843, 555, 430
    .hword -1103, -1275, 677, -1065, 448, -725, -1508, 961, -398
    .hword -951, -247, -1421, 107, 830, -271, -90, -853, 1469
    .hword 126, -1162, -1618, -666, -320, -8, 516, -1544, -282
    .hword 1491, -1293, 1015, -552, 652, 1223, -1571, -205, 411
    .hword -1542, 608, 732, 1017, -681, -130, -1602, 1458, -829
    .hword 383, 264, -1325, 573, 1468, -1474, -1202, 962, 182
    .hword 1577, 622, -171, 202, 287, 1422, 1493, -1517, -359
    .hword 1397, F
    .size   KYBER_NAMESPACE(invntt), . - KYBER_NAMESPACE(invntt)
