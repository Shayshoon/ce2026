@ Polynomial arithmetic for ML-KEM (Kyber), ARMv7E-M (Cortex-M4) assembly.
@
@ void poly_add(poly *r, const poly *a, const poly *b);   r[i] = a[i] + b[i]
@ void poly_sub(poly *r, const poly *a, const poly *b);   r[i] = a[i] - b[i]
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
