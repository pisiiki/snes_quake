; Shared cache-resident component projector with live R12:R13 reciprocal across
; X and Y, inlined divider (zero JAL/RET overhead), and inline R1-only exact
; signed-residual correction preserving R12:R13.
.ifndef __X3_PROJECTION_BODY_I__
__X3_PROJECTION_BODY_I__ = 1
.macro DEFINE_CACHED_COMPONENT_PROJECTOR entry, divide_loaded, divide_ready, scale, align_entry
        .local Magnitude, Divide, Saturate, Correction, Sign, Done
  .if align_entry
        ; The overlay starts seven bytes before the next cache line. Keep
        ; saturation here so ordinary components need only three lines.
Saturate:
    .if scale = 2
        iwt     R0, #12288
    .else
        iwt     R0, #8192
    .endif
        bra     Sign
        nop
        nop
  .endif
entry:
        ; Caller keeps vertex depth live in R9 across both X and Y calls.
        ; R1 is preserved across the entire routine, leaving R2 free for callers.
        moves   R0, R1
        bpl     Magnitude
        nop
        not
        inc     R0
Magnitude:
        cmp     R9
        bcs     Saturate
  .if align_entry
        with    R12                      ; Begin MOVE in the branch delay slot.
  .else
        nop
  .endif
Divide:
        ; R0 stays the magnitude. LMULT reads its multiplier before
        ; replacing R6 with the high half, leaving R8 for the caller.
divide_loaded:
  .if align_entry
        to      R6
  .else
        move    R6, R12
  .endif
        to      R6
        lmult
        move    R3, R4
        move    R6, R13
        to      R6
        lmult
        with    R6
        rol
        with    R3
        add     R6
        from    R4
  .if align_entry
        ; The common path no longer needs the magnitude after this test.
        sub     R0
  .else
        to      R6
        sub     R0
        with    R6
  .endif
        xor     R4
        bmi     Correction
divide_ready:
        from    R3                       ; The correction path selects its own source.
  .if scale = 2
        add     R3
        add     R3
  .else
        lsr
        add     R0
        add     R0
  .endif
Sign:
        moves   R1, R1
        bpl     Done
  .if !align_entry
        nop
  .endif
        not
        jmp     R11
        inc     R0
Done:
  .if align_entry
        jmp     R11
        not                              ; Undo the BPL delay slot on positive values.
        .assert * - entry <= 48, error, "Component projector exceeds three cache lines"
  .else
        ret
Saturate:
    .if scale = 2
        iwt     R0, #12288
    .else
        iwt     R0, #8192
    .endif
        bra     Sign
        nop
  .endif
Correction:
  .if align_entry
        ; Undo the residual test before LMULT replaces R4. These word
        ; operations recover the magnitude even if the subtraction wrapped.
        with    R0
        xor     R4
        from    R4
        sub     R0
  .endif
        move    R6, R9
        from    R3
        to      R6
        lmult
        lob
        swap
        add     R0
        add     R0
        add     R0
        add     R0
        sub     R4
        bpl     divide_ready
        nop
        dec     R3
        bra     divide_ready
        nop
.endmacro
.endif
