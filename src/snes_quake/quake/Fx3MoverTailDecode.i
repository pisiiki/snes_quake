; GSU decode of the fixed-width Q4MT ROM image. R3 is the dense node ID.
; R5/R8/R9/R12 retain the live visit budget, interval and stack.
.if (!.defined(FX3_MOVER_DECODE_PHASE)) || (FX3_MOVER_DECODE_PHASE = 1)
.macro MOVER_ROM_WORD dest
        to      dest
        getb
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
        with    dest
        getbh
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
.endmacro

.macro MOVER_ROM_BYTE dest
        to      dest
        getb
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
.endmacro

.macro MOVER_ROW_ADDRESS id
        from    id
        add     id
        add     R0
        add     R0
        add     R10
.endmacro

.macro MOVER_CHILD source, target
        .local  InGraph
        iwt     R1, #254
        from    source
        cmp     R1
        bcc     InGraph
        nop
        iwt     R1, #$FF00
        with    source
        or      R1
InGraph:
        sm      (target), source
.endmacro

Fx3MoverReadNode:
        MOVER_ROW_ADDRESS R3
        GSU_SET_ROM_BUFFER_ADDRESS R0
        MOVER_ROM_BYTE R6
        MOVER_ROM_BYTE R7
        MOVER_ROM_WORD R0
        sm      (FX3_MOVER_RAW_TAG), R0
        MOVER_ROM_WORD R1
        sm      (FX3_MOVER_PARAM), R1
        MOVER_CHILD R6, FX3_MOVER_FRONT
        MOVER_CHILD R7, FX3_MOVER_BACK
        ; MOVER_CHILD only touches R1 and source; R0 still holds RAW_TAG.
        iwt     R1, #$FFF8
        cmp     R1
        beq     Fx3MoverGuard
        nop
        iwt     R1, #$C000
        cmp     R1
        beq     Fx3MoverGenericJump
        nop
        bcs     Fx3MoverRanked
        nop
        sm      (FX3_MOVER_TOKEN), R0
        iwt     R1, #$6000
        cmp     R1
        bcs     Fx3MoverSemanticReady
        nop
        GSU_ABSOLUTE_GOTO Fx3MoverOblique
Fx3MoverGenericJump:
        GSU_ABSOLUTE_GOTO Fx3MoverGenericAxial
Fx3MoverGuard:
        iwt     R0, #$FFFF
        bra     Fx3MoverSemanticReady
        nop

Fx3MoverRanked:
        lm      R7, (FX3_MOVER_PARAM)
        sm      (FX3_MOVER_TOKEN), R7
        iwt     R7, #$00FF
        and     R7
        iwt     R7, #FX3_MOVER_LIVE
        add     R7
        movew   R6, (R0)
        sm      (FX3_MOVER_PARAM), R6
        lm      R0, (FX3_MOVER_RAW_TAG)
        swap
        and     #3
        move    R1, R0
        dec     R1
Fx3MoverAxisIndex:
        moves   R1, R1
        beq     Fx3MoverAxisX
        nop
        dec     R1
        beq     Fx3MoverAxisY
        nop
        iwt     R0, #$A000
        bra     Fx3MoverSemanticReady
        nop
Fx3MoverAxisY:
        iwt     R0, #$8000
        bra     Fx3MoverSemanticReady
        nop
Fx3MoverAxisX:
        iwt     R0, #$6000
Fx3MoverSemanticReady:
.if !.defined(FX3_MOVER_DECODE_PHASE)
        sm      (FX3_MOVER_SEMANTIC), R0
        GSU_ABSOLUTE_GOTO Fx3RegionClassifyNode
.endif
.endif

.if (!.defined(FX3_MOVER_DECODE_PHASE)) || (FX3_MOVER_DECODE_PHASE = 2)
Fx3MoverGenericAxial:
        lm      R0, (FX3_MOVER_PARAM)
        iwt     R1, #FX3_MOVER_ASSET
        add     R1
        GSU_SET_ROM_BUFFER_ADDRESS R0
        MOVER_ROM_WORD R7
        sm      (FX3_MOVER_TOKEN), R7
        MOVER_ROM_WORD R2
        MOVER_ROM_BYTE R6
        MOVER_ROM_BYTE R1
        iwt     R7, #255
        from    R6
        cmp     R7
        beq     :+
        nop
        iwt     R7, #FX3_MOVER_LIVE
        from    R6
        add     R7
        movew   R6, (R0)
        with    R2
        add     R6
:
        iwt     R7, #$7FFF
        from    R2
        xor     R7
        sm      (FX3_MOVER_PARAM), R0
        GSU_ABSOLUTE_GOTO Fx3MoverAxisIndex
.endif

.if (!.defined(FX3_MOVER_DECODE_PHASE)) || (FX3_MOVER_DECODE_PHASE = 3)
Fx3MoverOblique:
        lm      R0, (FX3_MOVER_PARAM)
        iwt     R1, #FX3_MOVER_ASSET
        add     R1
        GSU_SET_ROM_BUFFER_ADDRESS R0
        MOVER_ROM_WORD R1
        sm      (FX3_REGION_COEFF_A), R1
        MOVER_ROM_WORD R1
        sm      (FX3_REGION_COEFF_B), R1
        MOVER_ROM_WORD R1
        sm      (FX3_REGION_DISTANCE), R1
        MOVER_ROM_WORD R1
        sm      (FX3_REGION_DISTANCE+2), R1
        MOVER_ROM_BYTE R6
        MOVER_ROM_BYTE R1
        iwt     R7, #255
        from    R6
        cmp     R7
        beq     Fx3MoverObliqueTag
        nop
        iwt     R7, #FX3_MOVER_LIVE
        from    R6
        add     R7
        movew   R6, (R0)
        dec     R1
        beq     Fx3MoverObliqueTranslate
        nop
        dec     R1
        beq     Fx3MoverObliqueMultiplyA
        nop
        lm      R0, (FX3_REGION_COEFF_B)
        bra     Fx3MoverObliqueProduct
        nop
Fx3MoverObliqueMultiplyA:
        lm      R0, (FX3_REGION_COEFF_A)
Fx3MoverObliqueProduct:
        lmult
        bra     Fx3MoverObliqueApply
        nop
Fx3MoverObliqueTranslate:
        move    R4, R6
        move    R0, #0
        moves   R6, R6
        bpl     Fx3MoverObliqueApply
        nop
        iwt     R0, #$FFFF
Fx3MoverObliqueApply:
        lm      R1, (FX3_REGION_DISTANCE)
        lm      R2, (FX3_REGION_DISTANCE+2)
        with    R4
        add     R1
        with    R0
        adc     R2
        sm      (FX3_REGION_DISTANCE), R4
        sm      (FX3_REGION_DISTANCE+2), R0
Fx3MoverObliqueTag:
        lm      R0, (FX3_MOVER_RAW_TAG)
        iwt     R1, #$E000
        and     R1
        GSU_ABSOLUTE_GOTO Fx3MoverSemanticReady

.macro MOVER_ORIGINAL selector, output
        .local  Original
        lm      R7, (selector)
        moves   R7, R7
        bmi     Original
        nop
        MOVER_ROW_ADDRESS R7
        add     #6
        GSU_SET_ROM_BUFFER_ADDRESS R0
        MOVER_ROM_WORD R7
Original:
        sm      (output), R7
.endmacro

Fx3MoverOriginalChildren:
        MOVER_ORIGINAL FX3_MOVER_FRONT, FX3_REGION_FRONT_CPU
        MOVER_ORIGINAL FX3_MOVER_BACK, FX3_REGION_BACK_CPU
        lm      R7, (FX3_MOVER_TOKEN)
        sm      (FX3_REGION_PLANE), R7
        GSU_ABSOLUTE_GOTO Fx3RegionSplitWithOriginals

.delmacro MOVER_ORIGINAL
.delmacro MOVER_CHILD
.delmacro MOVER_ROW_ADDRESS
.delmacro MOVER_ROM_BYTE
.delmacro MOVER_ROM_WORD
.endif
