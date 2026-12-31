.ifdef PLAYABLE_EMPTY_COMPOSED
; Fast buffered ordinary span setup when WORLD_PROOF != 0 guarantees READ_PTR != 0
; and CBR is already on TexturePrimeLightmapCache. Entered from WorldPairedSpanAdmit
; with R1 = TEXTURE_SPAN_X, R3 = TEXTURE_SPAN_END_X, R6 = R3 - R1 (width - 1 >= 0).
TextureOrdinaryBufferedFast:
        lm      R10, (GSU_TEXTURE_ENDPOINT_READ_PTR_OFFSET)
        movew   R5, (R10)
        inc     R10
        inc     R10
        movew   R4, (R10)
        inc     R10
        moves   R0, R6
        beq     TextureOrdinarySinglePixel
        inc     R10
        to      R2
        sub     #9
        bpl     TextureOrdinaryMultiBlock
        nop
        ; Single-block final span (width 1..8): read closing endpoint before
        ; any RAM stores to eliminate sm->movew stalls.
        move    R7, R5
        movew   R5, (R10)
        inc     R10
        inc     R10
        movew   R6, (R10)
        inc     R10
        inc     R10
        sm      (TEXTURE_SPAN_S), R7
        sm      (TEXTURE_SPAN_T), R4
        sm      (GSU_TEXTURE_ENDPOINT_READ_PTR_OFFSET), R10
        sm      (TEXTURE_BLOCK_END_T), R6
        ; R2 = width - 9 is negative (-8..-1), acting as the final-block sentinel.
        sm      (TEXTURE_SIGN_S), R2
TextureLightmapFinalDispatch:
        sm      (TEXTURE_SPAN_DEN), R0
        to      R1
        sub     #3
        bmi     TextureLightmapOneOrTwo
        nop
        with    R1
        sub     #5
        beq     TextureLightmapFinalBlock8
        nop
TextureLightmapLongerBlockSetup:
        GSU_ABSOLUTE_GOTO TextureLightmapShortCarrySetup
TextureLightmapFinalBlock8:
        move    R10, R6
        GSU_ABSOLUTE_GOTO TextureLightmapBlock8Setup
TextureLightmapOneOrTwo:
        GSU_ABSOLUTE_GOTO TextureLightmapBlockOneOrTwo
TextureOrdinarySinglePixel:
        lm      R13, (TEXTURE_ERR_T)
        sm      (GSU_TEXTURE_ENDPOINT_READ_PTR_OFFSET), R10
        move    R6, R4
        iwt     R7, #TextureLightmapSampleReady
        jmp     R13
        nop
TextureOrdinaryMultiBlock:
        sm      (TEXTURE_SPAN_S), R5
        sm      (TEXTURE_SPAN_T), R4
        sm      (GSU_TEXTURE_ENDPOINT_READ_PTR_OFFSET), R10
        to      R4
        from    R1
        add     #8
        GSU_ABSOLUTE_GOTO TextureLightmapBlock8CachedSetup
.else
TextureLightmapFinalDispatch:
        sm      (TEXTURE_SPAN_DEN), R0
        to      R1
        sub     #3
        bmi     TextureLightmapOneOrTwo
        nop
        with    R1
        sub     #5
        beq     TextureLightmapFinalBlock8
        nop
TextureLightmapLongerBlockSetup:
        GSU_ABSOLUTE_GOTO TextureLightmapShortCarrySetup
TextureLightmapFinalBlock8:
        move    R10, R6
        GSU_ABSOLUTE_GOTO TextureLightmapBlock8Setup
TextureLightmapOneOrTwo:
        GSU_ABSOLUTE_GOTO TextureLightmapBlockOneOrTwo
.include "TextureDivideUnsignedPlayableFallback.i"
.endif
