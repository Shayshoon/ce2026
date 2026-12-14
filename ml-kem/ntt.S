// forward NTT for ML-KEM (kyber768), in place on 256 int16 coefficients.
// assembly version of ntt() in ntt.c
//
// the polynomial is 256 coefficients of int16 (512 bytes).
// there are 7 layers (len = 128, 64, ..., 2). each layer does 128 butterflies:
//     t = zeta * b * 2^-16 mod q   (montgomery multiplication)
//     b = a - t
//     a = a + t
// the zetas are in montgomery form, and the forward NTT starts at zetas[1].
// there is no reduction inside the NTT; poly_ntt() calls poly_reduce() afterwards.
//
// NOTE: code size of this function is graded (limit 1024 bytes, twiddles excluded).
// --------------------------------------------------------------------------------------------
// AI DISCLAIMER: TODO
// --------------------------------------------------------------------------------------------
#include "params.h" // for KYBER_NAMESPACE (.S files go through the C preprocessor)

.syntax unified
.thumb

// q = 3329, qinv = -q^-1 mod 2^16 = 3327

// TODO: macros (montgomery_mul, butterfly, ...) go here

.section .rodata // read-only data: stored in flash next to the code, but not in .text
.align 2
// copy of zetas[128] from ntt.c (twiddle factors, montgomery form)
// access with:
// ldrsh rX, [r1], #2
// this loads the halfword at r1 to rX (sign extended) and moves r1 to the next zeta
zetas:
    .hword -1044, -758, -359, -1517, 1493, 1422, 287, 202
    .hword -171, 622, 1577, 182, 962, -1202, -1474, 1468
    .hword 573, -1325, 264, 383, -829, 1458, -1602, -130
    .hword -681, 1017, 732, 608, -1542, 411, -205, -1571
    .hword 1223, 652, -552, 1015, -1293, 1491, -282, -1544
    .hword 516, -8, -320, -666, -1618, -1162, 126, 1469
    .hword -853, -90, -271, 830, 107, -1421, -247, -951
    .hword -398, 961, -1508, -725, 448, -1065, 677, -1275
    .hword -1103, 430, 555, 843, -1251, 871, 1550, 105
    .hword 422, 587, 177, -235, -291, -460, 1574, 1653
    .hword -246, 778, 1159, -147, -777, 1483, -602, 1119
    .hword -1590, 644, -872, 349, 418, 329, -156, -75
    .hword 817, 1097, 603, 610, 1322, -1285, -1465, 384
    .hword -1215, -136, 1218, -1335, -874, 220, -1187, -1659
    .hword -1185, -1530, -1278, 794, -1510, -854, -870, 478
    .hword -108, -308, 996, 991, 958, -1460, 1522, 1628

// KYBER_NAMESPACE(ntt) expands to pqcrystals_kyber768_ref_ntt, the name the C code calls.
// rename the C ntt() in ntt.c (e.g. to ntt_ref) before adding this file to the Makefile,
// otherwise the linker sees two definitions.
.text // back to the code section
.global KYBER_NAMESPACE(ntt)
.align 2
.thumb_func
.type KYBER_NAMESPACE(ntt), %function
// void ntt(int16_t r[256]);
KYBER_NAMESPACE(ntt):

    push {r4-r11, lr} // preserve callee saved registers
    movw r1, #:lower16:zetas // r1 = address of zetas (the table is in .rodata, so adr cannot reach it;
    movt r1, #:upper16:zetas //   the linker fills in the two 16 bit halves of the address)
    add r1, r1, #2 // skip zetas[0], the forward NTT starts at zetas[1]

// r0 - pointer to the polynomial (r)
// r1 - pointer to the next zeta
// r2-r12, lr - working regs
    
    movw r11, #3329 // r11 = q
    movw r12, #3327
    neg  r12, r12   // r12 = qinv = -3327

    movw r2, #128 // r2 = len
    layer_start:
    
    movw r3, #0 // r3 = start
    block_start:
    ldrsh r5, [r1], #2 // r5 = zeta = zetas[k++]
    
    add r4, r3, r2
    mov r6, r3 // r6 = j = start
    inner_start:

    add r7, r6, r2 // r7 = j + len
    ldrsh r8, [r0, r7, lsl #1] // r8 = r[j + len]
    mul r9, r5, r8 // r9 = zeta * r[j + len]

    mul r10, r9, r12 // r10 = t = (int64_t)(int32_t)a*QINV
    sxth r10, r10
    mls  r10, r10, r11, r9
    asr  r10, r10, #16 // r10 = t = a - (int64_t)t*Q
@   a = zeta * r[j + len]
@   int32_t t = ;

@   t = (int64_t)(int32_t)a*QINV;
@   t = (a - (int64_t)t*Q) >> 32;
@   return t;
    // inner loop body
@         r[j + len] = r[j] - t;
@         r[j] = r[j] + t;
    @ t= r10

    ldrsh r8, [r0, r6, lsl #1] // r8 = r[j]
    sub r8, r8, r10 // r8 = r[j] - t
    strh r8, [r0, r7, lsl #1] // r[j + len] = r8
    
    add r8, r8, r10, lsl #1 // r8 = r[j] + t
    strh r8, [r0, r6, lsl #1] // r[j] = r8

    add r6, r6, #1
    cmp r6, r4
    blt inner_start
    inner_end:
    
    add r3, r2, r6
    cmp r3, #256
    blt block_start
    block_end:
    
    lsr r2, r2, #1
    cmp r2, #2
    bge layer_start
    layer_end:

    
    pop {r4-r11, pc}  // recover callee saved registers and return to the C caller

.size KYBER_NAMESPACE(ntt), .-KYBER_NAMESPACE(ntt)
