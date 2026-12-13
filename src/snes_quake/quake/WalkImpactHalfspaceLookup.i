; The live entering plane selects one of its two certified spatial tables.
; All stored intervals are inclusive and use unsigned, biased cell coordinates.
WalkHalfspaceGate:
        jsl     WalkEmptyPointLookup
        bcs     @Clear
        lda     a:w_entrance_probe_owner
        bne     @Stock
        jsr     WalkHalfspaceLookup
        bcc     @Stock
        lda     a:w_enter
        and     #$FFFE
        sta     z:w_plane
        WALK_LOAD_STATIC_OBLIQUE_AXES
        ldy     z:w_axis_a
        lda     a:w_result,y
        sta     z:w_cache_coord_a
        ldy     z:w_axis_b
        lda     a:w_result,y
        jsl     WalkHalfspaceDistance
        lda     a:w_enter
        lsr
        lda     z:w_eval_high
        bcc     @Front
        bmi     @Clear
@Stock: jml     WalkPointSolidFallback
@Front: bmi     @Stock
@Clear: jml     WalkPointSolidOutside

WalkHalfspaceLookup:
        lda     a:w_enter
        cmp     #$6000                 ; Only two-axis planes can be indexed.
        bcs     @Miss
        bit     #6                     ; Entrance and exit translations use stock.
        bne     @Miss
        lsr                            ; Carry selects the original entering side.
        and     #$0FFC
        bcc     :+
        inc
        inc
:       tax
        cpx     #WALK_HALFSPACE_INDEX_BYTES
        bcs     @Miss
        lda     f:WalkHalfspaceDirectory,x
        beq     @Miss
        bmi     @SecondBank
        clc
        adc     #.loword(WalkHalfspaceStorage0)
        sta     z:w_eval
        lda     #.bankbyte(WalkHalfspaceStorage0)
        bra     @Pointer
@SecondBank:
        and     #$7FFF
        clc
        adc     #.loword(WalkHalfspaceStorage1)
        sta     z:w_eval
        lda     #.bankbyte(WalkHalfspaceStorage1)
@Pointer:
        sta     z:w_eval_high
        lda     #1
        sta     z:w_cache_coord_b     ; Z and Y records include a child word.

        lda     a:w_result+4
        eor     #$8000
        .repeat 5
        lsr
        .endrepeat
        jsr     WalkHalfspaceFind
        bcc     @Miss
        lda     a:w_result+2
        jsr     WalkHalfspaceHorizontalCell
        jsr     WalkHalfspaceFind
        bcc     @Miss
        stz     z:w_cache_coord_b     ; X rows contain only the two bounds.
        lda     a:w_result
        jsr     WalkHalfspaceHorizontalCell
        bra     WalkHalfspaceFind
@Miss:  clc
        rts

WalkHalfspaceHorizontalCell:
        eor     #$8000
        xba
        asl
        and     #$01FE
        adc     #0
        rts

; A is a cell coordinate. Z and Y matches retain the bank and select a child.
WalkHalfspaceFind:
        sta     z:w_cache_coord_a
        ldy     #0
        lda     [w_eval],y
        tax
        iny
        iny
@Range:
        lda     z:w_cache_coord_a
        cmp     [w_eval],y
        bcc     @Miss
        iny
        iny
        cmp     [w_eval],y
        beq     @Hit
        bcc     @Hit
        iny
        iny
        lda     z:w_cache_coord_b
        beq     :+
        iny
        iny
:       dex
        bne     @Range
@Miss:  clc
        rts
@Hit:   lda     z:w_cache_coord_b
        beq     @Return
        iny
        iny
        lda     [w_eval],y
        sta     z:w_eval
@Return:
        sec
        rts
