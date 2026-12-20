@ Polynomial arithmetic for ML-KEM (Kyber), ARMv7E-M (Cortex-M4) assembly.
@
@ void poly_add(poly *r, const poly *a, const poly *b);   r[i] = a[i] + b[i]
@ void poly_sub(poly *r, const poly *a, const poly *b);   r[i] = a[i] - b[i]
@ void poly_reduce(poly *r);                             r[i] = barrett_reduce(r[i])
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
