; Signed Q12 geometry rounded to nearest, with half ties toward +infinity.
; The fourth LSR leaves product bit11 in Carry. Round the low nibble before
; combining it with high<<4; ADD propagates a rounded nibble of16 correctly.
.macro BSP_SIGNED_MUL_SHIFT_NEAREST12 dest, source, multiplier
        move    R6, multiplier
        from    source
        lmult
        with    R4
        hib
  .repeat 4
        with    R4
        lsr
  .endrepeat
        with    R4
        adc     #0
        move    R6, R4
  .repeat 4
        add     R0
  .endrepeat
        add     R6
        move    dest, R0
.endmacro

; Fast exact nearest12 for a proven interpolation factor in [0,2048] with
; R6 = factor * 8 (<= 16384) and R8 = $4000 preloaded. Clobbers R0 and R4.
.macro BSP_SIGNED_MUL_SCALED8_SHIFT_NEAREST12 source
        from    source
        lmult
        with    R4
        add     R8
        adc     #0
        with    R4
        add     R4
        rol
.endmacro

; Fast exact toward-zero Q12 for factor in [0,4095] with R6 = factor * 8.
.if !.definedmacro(BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12)
.macro BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12 source
        .local Done
        from    source
        lmult
        rol
        bpl     Done
        nop
        with    R4
        add     R4
        with    R4
        sub     #1
        adc     #0
Done:
.endmacro
.endif

; Geometry precision changes only in ordinary 2x; F3 retains its established ABI.
.macro BSP_CLIP_MUL_VIEW12 dest, source, multiplier
  .if BSP_RENDER_SCALE = 2
        BSP_SIGNED_MUL_SHIFT_NEAREST12 dest, source, multiplier
  .else
        BSP_SIGNED_MUL_SHIFT_TRUNC12 dest, source, multiplier
  .endif
.endmacro

