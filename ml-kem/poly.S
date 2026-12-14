// polynomial addition and subtraction for ML-KEM (kyber768).
// assembly versions of poly_add() and poly_sub() in poly.c
//
// a polynomial is 256 coefficients of int16 (512 bytes).
// no modular reduction is done here (same as the C reference).
// two int16 coefficients fit in one 32 bit register, so one instruction can handle a pair.
// --------------------------------------------------------------------------------------------
// AI DISCLAIMER: TODO
// --------------------------------------------------------------------------------------------

#include "params.h" // for KYBER_NAMESPACE (.S files go through the C preprocessor)

.syntax unified
.thumb
.text

// KYBER_NAMESPACE(poly_add) expands to pqcrystals_kyber768_ref_poly_add, the name the C code calls.
// rename the C versions in poly.c (e.g. to poly_add_ref / poly_sub_ref) before adding
// this file to the Makefile, otherwise the linker sees two definitions.

.global KYBER_NAMESPACE(poly_add)
.align 2
.thumb_func
.type KYBER_NAMESPACE(poly_add), %function
// void poly_add(poly *r, const poly *a, const poly *b);   r = a + b
KYBER_NAMESPACE(poly_add):

    push {r4-r11, lr} // preserve callee saved registers

// r0 - pointer to the result (r)
// r1 - pointer to the first input (a)
// r2 - pointer to the second input (b)
// r3-r12, lr - working regs

    @ each thing is 16 bits.
    add r5, r1, #512
    loop_start:
    
    ldr r3, [r1], #4 // r3 = a[0]
    ldr r4, [r2], #4 // r4 = b[0]
    sadd16 r3, r3, r4 // r3 = a[0] + b[0]
    str r3, [r0], #4 // store the result and advance the pointer
    cmp r1, r5 // check if we have processed all 256 coefficients (512 bytes)
    bne loop_start // if not done, repeat
    loop_end:
    
@     unsigned int i;
@     for(i=0;i<KYBER_N;i++)
@     r->coeffs[i] = a->coeffs[i] + b->coeffs[i];
    // TODO: loop over the 256 coefficients and add them

    pop {r4-r11, pc}  // recover callee saved registers and return to the C caller

.size KYBER_NAMESPACE(poly_add), .-KYBER_NAMESPACE(poly_add)


.global KYBER_NAMESPACE(poly_sub)
.align 2
.thumb_func
.type KYBER_NAMESPACE(poly_sub), %function
// void poly_sub(poly *r, const poly *a, const poly *b);   r = a - b
KYBER_NAMESPACE(poly_sub):

    push {r4-r11, lr} // preserve callee saved registers

// r0 - pointer to the result (r)
// r1 - pointer to the first input (a)
// r2 - pointer to the second input (b)
// r3-r12, lr - working regs

    // TODO: loop over the 256 coefficients and subtract them
        @ each thing is 16 bits.
    add r5, r1, #512
    sub_loop:
    ldr r3, [r1], #4 // r3 = a[0]
    ldr r4, [r2], #4 // r4 = b[0]
    ssub16 r3, r3, r4 // r3 = a[0] - b[0]
    str r3, [r0], #4 // store the result and advance the pointer
    cmp r1, r5 // check if we have processed all 256 coefficients (512 bytes)
    bne sub_loop // if not done, repeat
    sub_end:


    pop {r4-r11, pc}  // recover callee saved registers and return to the C caller

.size KYBER_NAMESPACE(poly_sub), .-KYBER_NAMESPACE(poly_sub)
