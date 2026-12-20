// keccak-f[1600] on a bit-interleaved state (even word, odd word per lane), in place.
// the round is written with assembler macros (see below); the offsets and rotation amounts
// passed to them were originally computed by python scripts, so none were typed in by hand.
// this avoids human errors which would be difficult to trace, like wrong addresses or registers
// also the code repeates itself alot so some sections are simple to generate with fstrings in python
//
// a lane (x,y) is at state + 8*(x + 5*y). its even word is at +0 and its odd word is at +4.
// lane 1,0 means x=1, y=0.
//
// instead of doing theta, rho, pi and chi as four separate passes over the state in memory,
// we compute the column parities once, and then we build the new state one row at a time.
// each new row loads the lanes that pi moves into it, xors the theta mixing terms,
// rotates (rho), does chi and stores the result in the other buffer.
// --------------------------------------------------------------------------------------------
// AI DISCLAIMER: i used claude to generate the start of the file (mostly only the boilerplate)
// and the c functions that do bit interleaving. other than that:
// I wrote the entire assembly function by hand (with some help of python scripts)
// one of the python scripts was written by claude, and two by me. 
// i tried to comment as much as possible because its easier (for me) to keep track of what
// goes on here.
// ANYWAY, after I finished writing everything I tested the script and found that It had poor
// performance on the board. I got some help from claude with optimization (like the second 
// state that swaps every round).
// also i used ai to proofread the assembly and correct/add comments and it caught some
// mistakes i made.
// sorry for the long disclaimer
// later, claude converted the python-generated round into the assembler macros below
// (parity_row, theta_col, half_row). the parameters were extracted from the old code by a script,
// and the machine code is byte-for-byte identical to the old version.
// --------------------------------------------------------------------------------------------
.syntax unified
.thumb
.text

.align 2
// access with:
// ldr rX, [r2], #4
// this loads word at r2 to rX and increments r1 by 4 bytes (next constant, accounting for bit interleaving)
// each round uses two words: even word, odd word.

round_constants:
    .word 0x00000001, 0x00000000   // round 0
    .word 0x00000000, 0x00000089   // round 1
    .word 0x00000000, 0x8000008b   // round 2
    .word 0x00000000, 0x80008080   // round 3
    .word 0x00000001, 0x0000008b   // round 4
    .word 0x00000001, 0x00008000   // round 5
    .word 0x00000001, 0x80008088   // round 6
    .word 0x00000001, 0x80000082   // round 7
    .word 0x00000000, 0x0000000b   // round 8
    .word 0x00000000, 0x0000000a   // round 9
    .word 0x00000001, 0x00008082   // round 10
    .word 0x00000000, 0x00008003   // round 11
    .word 0x00000001, 0x0000808b   // round 12
    .word 0x00000001, 0x8000000b   // round 13
    .word 0x00000001, 0x8000008a   // round 14
    .word 0x00000001, 0x80000081   // round 15
    .word 0x00000000, 0x80000081   // round 16
    .word 0x00000000, 0x80000008   // round 17
    .word 0x00000000, 0x00000083   // round 18
    .word 0x00000000, 0x80008003   // round 19
    .word 0x00000001, 0x80008088   // round 20
    .word 0x00000000, 0x80000088   // round 21
    .word 0x00000001, 0x00008000   // round 22
    .word 0x00000000, 0x80008082   // round 23

// --------------------------------------------------------------------------------------------
// macros
// a round is: parity_row0 + 4x parity_row (column parities), 5x theta_col (mixing terms),
// then 10x half_row (theta + rho + pi + chi + iota for the even or odd words of one new row).
// --------------------------------------------------------------------------------------------

// load the even words of row 0 into r3-r7 and the odd words into r8-r12.
// these are the starting values of the column parities.
.macro parity_row0 src
        ldr r3, [\src, #0]
        ldr r4, [\src, #8]
        ldr r5, [\src, #16]
        ldr r6, [\src, #24]
        ldr r7, [\src, #32]
        ldr r8, [\src, #4]
        ldr r9, [\src, #12]
        ldr r10, [\src, #20]
        ldr r11, [\src, #28]
        ldr r12, [\src, #36]
.endm

// xor the 10 words of the row at byte offset \base into the parities.
// r2 and lr take turns as the load register, so each eor uses the word loaded one step earlier
// and the load has time to finish. the last word of a row (odd word of column 4, in lr)
// is xored at the start of the next row; \first = 1 for the first row, which has nothing pending.
// after the last row, one more "eor r12, r12, lr" finishes it.
.macro parity_row src, base, first=0
        ldr r2, [\src, #\base+0]
    .if \first == 0
        eor r12, r12, lr
    .endif
        ldr lr, [\src, #\base+8]
        eor r3, r3, r2
        ldr r2, [\src, #\base+16]
        eor r4, r4, lr
        ldr lr, [\src, #\base+24]
        eor r5, r5, r2
        ldr r2, [\src, #\base+32]
        eor r6, r6, lr
        ldr lr, [\src, #\base+4]
        eor r7, r7, r2
        ldr r2, [\src, #\base+12]
        eor r8, r8, lr
        ldr lr, [\src, #\base+20]
        eor r9, r9, r2
        ldr r2, [\src, #\base+28]
        eor r10, r10, lr
        ldr lr, [\src, #\base+36]
        eor r11, r11, r2
.endm


// mixing terms of column \x, saved on the stack (even at sp+200+4x, odd at sp+220+4x):
//   even term = even parity of column x-1 xor (odd parity of column x+1 rotated by 1)
//   odd term  = odd parity of column x-1  xor even parity of column x+1
// (a 64-bit rotation by 1 on interleaved words: the old odd word, rotated by 1, becomes the even word)
// \ke, \ko: shifts of the second operands (31 and 0 for the plain mixing terms).
.macro theta_col x, e_prev, o_next, o_prev, e_next, ke=31, ko=0
        eor_sh r2, \e_prev, \o_next, \ke
        str r2, [sp, #200+4*\x]
        eor_sh lr, \o_prev, \e_next, \ko
        str lr, [sp, #220+4*\x]
.endm

// \d = \a xor (\b rotated right by \k), plain eor if k is 0 (rotating by 0 can't be encoded)
.macro eor_sh d, a, b, k
    .if \k != 0
        eor \d, \a, \b, ror #\k
    .else
        eor \d, \a, \b
    .endif
.endm

// \d = \a and not (\b rotated right by \k)
.macro bic_sh d, a, b, k
    .if \k != 0
        bic \d, \a, \b, ror #\k
    .else
        bic \d, \a, \b
    .endif
.endm

// rotate a word right by \n, or do nothing if n is 0 (rotating by 0 can't be encoded)
.macro rotr reg, n
    .if \n != 0
        ror \reg, \reg, #\n
    .endif
.endm

// ---- half rows
// a half row is the even (or odd) words of one new row: the 5 lanes pi moves into it.
// chi only mixes even words with even words and odd with odd, so each half is done on its own.
// registers in a half row:
//   r3-r7    the 5 words (a0-a4)
//   r8-r12   parity accumulators of the new state, one per column. all even half rows of a
//            round are done first, then the odd ones, so 5 accumulators are enough. the
//            first half row of each pass (row 0, init = 1) sets them instead of xoring.
//   r2, lr   temporaries (mixing terms, chi outputs, the round constant)
// arguments:
//   \src, \dstreg   registers holding the source and destination state (r0 or sp)
//   \dst            byte offset in the destination of the row's first word
//   \l0-\l4         byte offsets in the source of the 5 words (pi decides which lanes)
//   \d0-\d4         stack offsets of the mixing term for each word (theta)
//   \iota           1 for row 0: load the next round constant and xor it into the first word

// load the 5 words and xor in their mixing terms (theta), two temporaries taking turns.
// \k0-\k4: optional shift of each word before the xor (0 here).
.macro load_theta src, l0, l1, l2, l3, l4, d0, d1, d2, d3, d4, k0, k1, k2, k3, k4
        ldr r3, [\src, #\l0]
        ldr r4, [\src, #\l1]
        ldr r5, [\src, #\l2]
        ldr r6, [\src, #\l3]
        ldr r7, [\src, #\l4]
        ldr r2, [sp, #\d0]
        ldr lr, [sp, #\d1]
        eor_sh r3, r2, r3, \k0
        eor_sh r4, lr, r4, \k1
        ldr r2, [sp, #\d2]
        ldr lr, [sp, #\d3]
        eor_sh r5, r2, r5, \k2
        eor_sh r6, lr, r6, \k3
        ldr r2, [sp, #\d4]
        eor_sh r7, r2, r7, \k4
.endm

// one chi output: out = (a ror sa) xor (c and not (b ror sb)), stored at \dstreg+\dst and
// xored into the parity accumulator \acc, shifted by \p (the accumulator's frame).
// with \init, the output is computed straight into \acc. with \iota, the round constant
// (in lr) is xored in too.
.macro chi_acc acc, a, b, c, sa, sb, dstreg, dst, p, init, iota=0
    .if \init
        bic_sh \acc, \c, \b, \sb
        eor_sh \acc, \acc, \a, \sa
      .if \iota
        eor \acc, \acc, lr
      .endif
        str \acc, [\dstreg, #\dst]
    .else
        bic_sh r2, \c, \b, \sb
        eor_sh r2, r2, \a, \sa
      .if \iota
        eor r2, r2, lr
      .endif
        str r2, [\dstreg, #\dst]
        eor_sh \acc, \acc, r2, \p
    .endif
.endm

// one half row: theta, rho, chi, iota, and the parities of the new state.
//   \rot0-\rot4     rho amount of each word (32-bit rotation on the interleaved halves)
//   \init           1 for the first half row of a pass (row 0): sets the accumulators
.macro half_row dst, l0, l1, l2, l3, l4, d0, d1, d2, d3, d4, rot0, rot1, rot2, rot3, rot4, init, iota
        load_theta r0, \l0, \l1, \l2, \l3, \l4, \d0, \d1, \d2, \d3, \d4, 0, 0, 0, 0, 0
    .if \iota
        ldr r2, [sp, #260]      // round constant pointer (r2 is free: the init row
        ldr lr, [r2], #4        // computes straight into the accumulators)
        str r2, [sp, #260]
    .endif
        // rho
        rotr r3, \rot0
        rotr r4, \rot1
        rotr r5, \rot2
        rotr r6, \rot3
        rotr r7, \rot4
        // chi (and iota on the first word of row 0), and the parities
        chi_acc r8,  r3, r4, r5, 0, 0, r1, \dst+0,  0, \init, \iota
        chi_acc r9,  r4, r5, r6, 0, 0, r1, \dst+8,  0, \init
        chi_acc r10, r5, r6, r7, 0, 0, r1, \dst+16, 0, \init
        chi_acc r11, r6, r7, r3, 0, 0, r1, \dst+24, 0, \init
        chi_acc r12, r7, r3, r4, 0, 0, r1, \dst+32, 0, \init
.endm

// ---- the round
// mixing terms from the parities the previous round left (even ones at sp+240, odd ones in
// r8-r12), then the 5 even half rows, save their parities, then the 5 odd half rows.
// reads the state at r0, writes the new state at r1.
.macro round
        // mixing terms: even parities from the stack, odd parities still in r8-r12
        ldr r3, [sp, #240]
        ldr r4, [sp, #244]
        ldr r5, [sp, #248]
        ldr r6, [sp, #252]
        ldr r7, [sp, #256]
        // (x, even parity of x-1, odd parity of x+1, odd parity of x-1, even parity of x+1)
        theta_col 0, r7, r9,  r12, r4
        theta_col 1, r3, r10, r8,  r5
        theta_col 2, r4, r11, r9,  r6
        theta_col 3, r5, r12, r10, r7
        theta_col 4, r6, r8,  r11, r3

        // pi moves lane (x,y) to lane (y, 2x+3y), so new row Y comes from lanes (x+3Y, x), x = 0..4.
        // a lane rotated by an odd amount swaps its even and odd words, which is why some
        // "even" half-rows load odd words.
        // half_row dst offset, 5 source offsets, 5 mixing-term offsets, 5 rho amounts, init, iota
        // row 0, even words, from lanes 0,0(even) 1,1(even) 2,2(odd) 3,3(odd) 4,4(even); rho by 0, 44, 43, 21, 14
        half_row 0, 0, 48, 100, 148, 192, 200, 204, 228, 232, 216, 0, 10, 10, 21, 25, 1, 1
        // row 1, even words, from lanes 3,0(even) 4,1(even) 0,2(odd) 1,3(odd) 2,4(odd); rho by 28, 20, 3, 45, 61
        half_row 40, 24, 72, 84, 132, 180, 212, 216, 220, 224, 228, 18, 22, 30, 9, 1, 0, 0
        // row 2, even words, from lanes 1,0(odd) 2,1(even) 3,2(odd) 4,3(even) 0,4(even); rho by 1, 6, 25, 8, 18
        half_row 80, 12, 56, 108, 152, 160, 224, 208, 232, 216, 200, 31, 29, 19, 28, 23, 0, 0
        // row 3, even words, from lanes 4,0(odd) 0,1(even) 1,2(even) 2,3(odd) 3,4(even); rho by 27, 36, 10, 15, 56
        half_row 120, 36, 40, 88, 140, 184, 236, 200, 204, 228, 212, 18, 14, 27, 24, 4, 0, 0
        // row 4, even words, from lanes 2,0(even) 3,1(odd) 4,2(odd) 0,3(odd) 1,4(even); rho by 62, 55, 39, 41, 2
        half_row 160, 16, 68, 116, 124, 168, 208, 232, 236, 220, 204, 1, 4, 12, 11, 31, 0, 0
        // even parities of the new state to the stack, r8-r12 are reused for the odd ones
        str r8, [sp, #240]
        str r9, [sp, #244]
        str r10, [sp, #248]
        str r11, [sp, #252]
        str r12, [sp, #256]
        // row 0, odd words, from lanes 0,0(odd) 1,1(odd) 2,2(even) 3,3(even) 4,4(odd); rho by 0, 44, 43, 21, 14
        half_row 4, 4, 52, 96, 144, 196, 220, 224, 208, 212, 236, 0, 10, 11, 22, 25, 1, 1
        // row 1, odd words, from lanes 3,0(odd) 4,1(odd) 0,2(even) 1,3(even) 2,4(even); rho by 28, 20, 3, 45, 61
        half_row 44, 28, 76, 80, 128, 176, 232, 236, 200, 204, 208, 18, 22, 31, 10, 2, 0, 0
        // row 2, odd words, from lanes 1,0(even) 2,1(odd) 3,2(even) 4,3(odd) 0,4(odd); rho by 1, 6, 25, 8, 18
        half_row 84, 8, 60, 104, 156, 164, 204, 228, 212, 236, 220, 0, 29, 20, 28, 23, 0, 0
        // row 3, odd words, from lanes 4,0(even) 0,1(odd) 1,2(odd) 2,3(even) 3,4(odd); rho by 27, 36, 10, 15, 56
        half_row 124, 32, 44, 92, 136, 188, 216, 220, 224, 208, 232, 19, 14, 27, 25, 4, 0, 0
        // row 4, odd words, from lanes 2,0(odd) 3,1(even) 4,2(even) 0,3(even) 1,4(odd); rho by 62, 55, 39, 41, 2
        half_row 164, 20, 64, 112, 120, 172, 228, 212, 216, 200, 224, 1, 5, 13, 12, 31, 0, 0
.endm

.global keccakf1600
.align 2
.thumb_func
.type keccakf1600, %function
// void keccakf1600(uint32_t *state);
keccakf1600:

    push {r4-r11, lr} // preserve callee saved registers
    sub sp, sp, #268 // second state buffer at sp+0, mixing terms at sp+200,
                     // even parities at sp+240, round constant pointer at sp+260, end at sp+264
    mov r1, sp
    adr r2, round_constants
    str r2, [sp, #260]
    add r2, r2, #192 // 24 rounds * 2 words * 4 bytes
    str r2, [sp, #264]

// r0 - source state (the caller's state in the first round)
// r1 - destination state (the stack buffer in the first round)
// r2-r12, lr - working regs

    // column parities of the input state, once. after that every round computes the
    // parities for the next one while it stores its chi outputs.
    // even parities in r3-r7, odd parities in r8-r12
    parity_row0 r0
    parity_row r0, 40, 1
    parity_row r0, 80
    parity_row r0, 120
    parity_row r0, 160
    eor r12, r12, lr
    str r3, [sp, #240]
    str r4, [sp, #244]
    str r5, [sp, #248]
    str r6, [sp, #252]
    str r7, [sp, #256]

// one round per iteration (no unrolling). the destination becomes the source of the next round.
.align 2
round_start:
        round

        ldr r2, [sp, #260]
        ldr r3, [sp, #264]
        cmp r2, r3 // did we use all the round constants?
        mov r4, r0 // swap the buffers (mov leaves the flags alone)
        mov r0, r1
        mov r1, r4
        bne round_start
round_end:

    // 24 rounds is an even number, so the final state is back in the caller's buffer
    add sp, sp, #268 // remove the second state buffer
    pop {r4-r11, pc}  // recover callee saved registers and return to the C caller

.size keccakf1600, .-keccakf1600
