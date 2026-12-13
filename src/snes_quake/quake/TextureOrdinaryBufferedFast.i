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
        inc     R10
        moves   R0, R6
        beq     @SinglePixel
        nop
        to      R2
        sub     #9
        bpl     @MultiBlock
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
        bra     TextureLightmapFinalDispatch
        nop
@SinglePixel:
        sm      (GSU_TEXTURE_ENDPOINT_READ_PTR_OFFSET), R10
        move    R6, R4
        lm      R13, (TEXTURE_ERR_T)
        iwt     R7, #TextureLightmapSampleReady
        jmp     R13
        nop
@MultiBlock:
        sm      (TEXTURE_SPAN_S), R5
        sm      (TEXTURE_SPAN_T), R4
        sm      (GSU_TEXTURE_ENDPOINT_READ_PTR_OFFSET), R10
        to      R4
        from    R1
        add     #8
        GSU_ABSOLUTE_GOTO TextureLightmapBlock8CachedSetup
.else
.include "TextureDivideUnsignedPlayableFallback.i"
.endif
