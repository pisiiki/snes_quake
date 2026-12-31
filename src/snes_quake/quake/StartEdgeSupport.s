; Carry set certifies support for the vertical 34-unit Q3 friction ray.
; A miss leaves both original endpoints intact for ShotHull::WalkTrace.
StartEdgeSupport:
        RW_assume a16i16
        lda     a:w_from+4
        sec
        sbc     #PLAYABLE_START_FOOTING_Z_MIN
        cmp     #PLAYABLE_START_FOOTING_Z_SPAN
        bcs     @Miss
        bit     #$001c                 ; First four Q3 heights in each 32-step bin.
        bne     @Miss
        .repeat 5
        lsr
        .endrepeat
        tax
        lda     f:StartEdgeDirectory+1,x
        and     #$00ff
        asl
        asl
        sta     z:w_limit
        lda     f:StartEdgeDirectory,x
        and     #$00ff
        asl
        asl
        cmp     z:w_limit
        beq     @Miss
        tax
        RW      a8
        ; High bytes are signed cell coordinates. Unsigned subtraction
        ; handles rectangles crossing zero without a signed comparison.
@Next:  lda     a:w_from+1
        sec
        sbc     f:StartEdgeRows,x
        cmp     f:StartEdgeRows+1,x
        bcs     @Skip
        lda     a:w_from+3
        sec
        sbc     f:StartEdgeRows+2,x
        cmp     f:StartEdgeRows+3,x
        bcs     @Skip
        RW      a16
        QC_YIELD_COORDINATE_STREAM
        sec
        rtl
@Skip:  RW_assume a8i16
        .repeat 4
        inx
        .endrepeat
        cpx     z:w_limit
        bcc     @Next
        RW      a16
@Miss:  clc
        rtl
StartEdgeDirectory:
        .incbin "Data/PlayableStartFooting.bin", 0, PLAYABLE_START_FOOTING_DIRECTORY
StartEdgeRows:
        .incbin "Data/PlayableStartFooting.bin", PLAYABLE_START_FOOTING_DIRECTORY
        .assert *-StartEdgeDirectory = PLAYABLE_START_FOOTING_BYTES, error, "START footing size changed"
        .assert *-StartEdgeRows <= 255*4, error, "START footing row index too large"
        .assert PLAYABLE_START_FOOTING_Z_SPAN - 4 = 32 * (PLAYABLE_START_FOOTING_DIRECTORY - 2), error, "START footing height bins changed"
