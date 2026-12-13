; These masks start at the existing first exit-mover guard. A set bit
; proves the whole 128-unit cell empty for every authored mover position.
WALK_TAIL_COLUMNS_BYTES = 280
WalkTailColumns:
        .incbin "Data/PlayableWalkTail.bin"
        .assert *-WalkTailColumns = PLAYABLE_E1M1_WALK_TAIL_BYTES, error, "Walk-tail data size changed"
WalkTailHeightBits:
        .byte 1, 2, 4, 8, 16, 32, 64, 128, 0

; Y is the byte offset of the point from w_from. Preserve X and Y.
WalkTailPoint:
        RW_assume a16i16
        jsr     WalkTailCell
        rtl

WalkTailCell:
        lda     a:w_from+4,y
        clc
        adc     #$2000
        cmp     #$4000
        bcs     @Outside
        xba
        and     #$0038
        lsr
        lsr
        lsr
        phx
        tax
        lda     f:WalkTailHeightBits,x
        and     #$00FF
        pha

        lda     a:w_from+2,y
        clc
        adc     #$7000
        cmp     #$E000
        bcs     @RestoreOutside
        xba
        and     #$00F8
        lsr                             ; 4 * biased Y cell
        pha
        asl
        asl
        clc
        adc     1,s                     ; 20 columns per row
        tax
        pla

        lda     a:w_from,y
        clc
        adc     #$5000
        cmp     #$A000
        bcs     @RestoreOutside
        xba
        and     #$00F8
        lsr
        lsr
        lsr
        phx
        clc
        adc     1,s
        plx
        lsr                             ; Carry selects the odd column nibble.
        tax
        lda     f:WalkTailColumns,x
        bcc     :+
        lsr
        lsr
        lsr
        lsr
:       and     #$000F
        tax
        lda     f:WalkTailColumns+WALK_TAIL_COLUMNS_BYTES,x
        and     1,s
        cmp     #1
        bra     @Restore
@RestoreOutside:
        clc
@Restore:
        pla
        plx
        rts
@Outside:
        clc
        rts

; Skip only at the outer interval. A clear trace publishes the requested end
; and zero normal. Charge enough visits for the original tail and its splits.
WalkTailSweep:
        RW_assume a16i16
        .assert PLAYABLE_E1M1_WALK_TAIL_STACK <= WALK_HULL_STACK_ENTRIES, error, "Walk tail exceeds available stack"
        cpy     #PLAYABLE_E1M1_WALK_TAIL_DEBT+2
        bcc     @Fallback
        lda     z:w_sp
        bne     @Fallback
        lda     a:w_from+4
        cmp     a:w_to+4
        bne     @Fallback
        lda     a:w_from
        eor     a:w_to
        and     #$F800
        bne     @Fallback
        lda     a:w_from+2
        eor     a:w_to+2
        and     #$F800
        bne     @Fallback
        phy
        ldy     #0
        jsr     WalkTailCell
        ply
        bcc     @Fallback
        tya
        sbc     #PLAYABLE_E1M1_WALK_TAIL_DEBT
        tay
        rtl
@Fallback:
        clc
        rtl
