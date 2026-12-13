; Private to the corner certificate. Each row contains count followed by
; [first X cell, last X cell, support bits] runs in ascending X order.
; A set bit certifies the 64 x 64 x 32 subcell for every live mover pose.
FootingBandLookup:
        lda     a:w_from+4
        sec
        sbc     #.loword(FOOTING_BAND_MIN_Z * 128)
        cmp     #(FOOTING_BAND_Z_CELLS * 128)
        bcc     :+
        jmp     @Miss
:       pha
        and     #$0060
        lsr
        lsr
        lsr
        sta     z:support_x             ; Four XY bits per Z subcell.
        pla
        asl
        xba
        and     #$00ff
        asl
        tax
        lda     f:FootingBandData,x
        bne     :+
        jmp     @Miss
:       pha
        lda     a:w_from+2
        sec
        sbc     #.loword(FOOTING_BAND_MIN_Y * 128)
        cmp     #(FOOTING_BAND_Y_CELLS * 128)
        bcc     :+
        jmp     @MissStack
:       bit     #$0040
        beq     :+
        inc     z:support_x
        inc     z:support_x
:       asl
        xba
        and     #$00ff
        asl
        clc
        adc     1,s
        tax
        pla
        lda     f:FootingBandData,x
        beq     @Miss
        pha
        lda     a:w_from
        sec
        sbc     #.loword(FOOTING_BAND_MIN_X * 128)
        cmp     #$8000
        bcs     @MissStack
        bit     #$0040
        beq     :+
        inc     z:support_x
:       asl
        xba
        and     #$00ff
        sta     z:support_y             ; X coarse cell in this row.
        plx
        lda     f:FootingBandData,x
        and     #$00ff
        tay
        inx
@Run:
        lda     f:FootingBandData,x
        and     #$00ff
        cmp     z:support_y
        beq     @Found
        bcs     @Miss
        lda     f:FootingBandData,x
        xba
        and     #$00ff
        cmp     z:support_y
        bcs     @Found
        inx
        inx
        inx
        inx
        dey
        bne     @Run
        bra     @Miss
@Found:
        lda     f:FootingBandData+2,x
        pha
        lda     z:support_x
        asl
        tax
        pla
        and     f:FootingBandBits,x
        beq     @Miss
        QC_YIELD_COORDINATE_STREAM
        sec
        rtl
@MissStack:
        pla
@Miss:
        clc
        rtl

FootingBandBits:
.repeat 16, I
        .word 1 << I
.endrepeat
