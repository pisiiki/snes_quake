; Each height entry gives a bank-local plane and its CPU bank. A plane
; stores its first Y cell, the span, then byte row IDs and word offsets.
; Rows store sorted, disjoint inclusive X ranges. A zero ID is unknown.
; The two distance scratch words form one long pointer. The original
; point evaluator reloads them before any fallback distance calculation.
WalkEmptyPointLookup:
        lda     a:w_result+4
        sec
        sbc     #.loword(WALK_EMPTY_MIN_Z * 32)
        cmp     #(WALK_EMPTY_Z_CELLS * 32)
        bcc     :+
        jmp     @Miss
:       lsr
        lsr
        lsr
        and     #$fffc
        tax
        lda     f:WalkEmptyDirectory+2,x
        and     #$00ff
        beq     @Miss
        sta     z:w_eval_high
        lda     f:WalkEmptyDirectory,x
        sta     z:w_eval

        lda     a:w_result+2
        sec
        sbc     #.loword(WALK_EMPTY_MIN_Y * 128)
        cmp     #(WALK_EMPTY_Y_CELLS * 128)
        bcs     @Miss
        xba
        asl
        and     #$01fe
        adc     #0
        ldy     #0
        sec
        sbc     [w_eval],y
        bcc     @Miss
        ldy     #2
        cmp     [w_eval],y
        bcs     @Miss
        clc
        adc     #4
        tay
        lda     [w_eval],y
        and     #$00ff
        beq     @Miss
        asl
        ldy     #2
        adc     [w_eval],y
        adc     #4
        tay
        lda     [w_eval],y
        sta     z:w_eval

        lda     a:w_result
        sec
        sbc     #.loword(WALK_EMPTY_MIN_X * 128)
        cmp     #(WALK_EMPTY_X_CELLS * 128)
        bcs     @Miss
        xba
        asl
        and     #$01fe
        adc     #0
        sta     z:w_cache_coord_a
        ldy     #0
        lda     [w_eval],y
        tax
        iny
        iny
@Range:
        lda     [w_eval],y
        cmp     z:w_cache_coord_a
        beq     @Hit
        bcs     @Miss
        iny
        iny
        lda     [w_eval],y
        cmp     z:w_cache_coord_a
        bcs     @Hit
        iny
        iny
        dex
        bne     @Range
@Miss:  clc
        rtl
@Hit:   sec
        rtl
