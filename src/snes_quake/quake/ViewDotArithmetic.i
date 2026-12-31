.ifndef __QUAKE_VIEW_DOT_ARITHMETIC_I__
__QUAKE_VIEW_DOT_ARITHMETIC_I__ = 1

.macro BSP_VIEW_LOAD_COEFFICIENT coefficient, site
  .ifblank site
        lm R6, (coefficient)
  .else
    .if .defined(VISIBILITY_STREAM_REMAP) && PACKET_BATCH_SELECTOR
        .assert (.loword(site + 1) & 1) = 0, lderror, "Unaligned view coefficient"
        iwt R6, #0
    .else
        lm R6, (coefficient)
    .endif
  .endif
.endmacro

.macro BSP_VIEW_DOT_FIRST axis, coefficient, site
        ; LMULT can write the high word straight to the accumulator.
        BSP_VIEW_LOAD_COEFFICIENT coefficient, site
        from axis
        to R7
        lmult
        move R12, R4
.endmacro
.macro BSP_VIEW_DOT_SAVE
        move R12, R4
        move R7, R0
.endmacro
.macro BSP_VIEW_DOT_PRODUCT axis, coefficient, site
        BSP_VIEW_LOAD_COEFFICIENT coefficient, site
        from axis
        lmult
.endmacro
.macro BSP_VIEW_DOT_ADD
        with R4
        add R12
        adc R7
.endmacro
.macro BSP_VIEW_DOT_ACCUM
        with R12
        add R4
        with R7
        adc R0
.endmacro
.macro BSP_VIEW_DOT_ROUND_STORE shift, address
  .repeat shift
        asr
        with R4
        ror
  .endrepeat
        from R4
        adc #0
        sm (address), R0
.endmacro
; Extract bits 8..23 without MERGE, which is an FX3 command port.
; Testing bit 15 of swapped R4 (original bit 7) saves 1B and ~1.5c per axis.
; R4 and R5 are volatile; R8 stays untouched.
.macro BSP_VIEW_DOT_ROUND_STORE8 address
        .local NoRound
        lob
        to R5
        swap
        from R4
        swap
        bpl NoRound
        lob
        inc R0
NoRound:
        add R5
        sm (address), R0
.endmacro

.macro BSP_VIEW_DOT_RIGHT output
    lm R6,(GSU_VIEW_MATRIX_CY)
    from R2
    lmult
    BSP_VIEW_DOT_SAVE
    lm R6,(GSU_VIEW_MATRIX_SY)
    from R1
    lmult
    from R12
    to R4
    sub R4
    from R7
    sbc R0
    BSP_VIEW_DOT_ROUND_STORE 2,output
.endmacro

.macro BSP_VIEW_DOT_AXIS3 coef_x, coef_y, coef_z, output, skip_zero_z
    BSP_VIEW_DOT_PRODUCT R1,coef_x
    BSP_VIEW_DOT_SAVE
    BSP_VIEW_DOT_PRODUCT R2,coef_y
    BSP_VIEW_DOT_ACCUM
    BSP_VIEW_DOT_PRODUCT R3,coef_z
    BSP_VIEW_DOT_ADD
    BSP_VIEW_DOT_ROUND_STORE8 output
.endmacro

.endif
