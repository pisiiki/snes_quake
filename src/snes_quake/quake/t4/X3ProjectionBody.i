; Shared cache-resident component projector with live R12:R13 reciprocal across
; X and Y, inlined divider (zero JAL/RET overhead), and inline R1-only exact
; signed-residual correction preserving R12:R13.
.ifndef __X3_PROJECTION_BODY_I__
__X3_PROJECTION_BODY_I__ = 1
.macro DEFINE_CACHED_COMPONENT_PROJECTOR entry, divide_loaded, divide_ready, scale
        .local Magnitude, Divide, Saturate, Correction, Sign, Done
entry:
        ; Caller keeps vertex depth live in R9 across both X and Y calls.
        ; Keep the 97.6%-taken fast path compact ($D9C9..$D9FD, 4 cache lines)
        ; by placing rare saturation and residual correction after Done: ret.
        ; R1 is preserved across the entire routine, leaving R2 free for callers.
        moves   R0, R1
        bpl     Magnitude
        nop
        not
        inc     R0
Magnitude:
        cmp     R9
        bcs     Saturate
        nop
Divide:
        move    R8, R0
divide_loaded:
        move    R6, R12
        from    R8
        lmult
        move    R3, R4
        move    R6, R13
        from    R8
        lmult
        with    R4
        add     R4
        rol
        with    R3
        add     R0
        from    R4
        lsr
        sub     R8
        bcc     Correction
        nop
divide_ready:
  .if scale = 2
        from    R3
        add     R3
        add     R3
  .else
        from    R3
        lsr
        add     R0
        add     R0
  .endif
Sign:
        moves   R1, R1
        bpl     Done
        nop
        not
        jmp     R11
        inc     R0
Done:
        ret
Saturate:
  .if scale = 2
        iwt     R0, #12288
  .else
        iwt     R0, #8192
  .endif
        bra     Sign
        nop
Correction:
        ; Exact signed-residual correction preserving R12/R13 across X and Y.
        move    R6, R9
        from    R3
        lmult
        from    R8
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
