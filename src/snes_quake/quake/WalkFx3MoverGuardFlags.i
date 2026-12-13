; Supply the immutable geometry part of the original exit guard. The FX3
; tests the live visit budget, pending depth and secret retry state itself.
WalkFx3MoverGuardFlags:
        phy
        ldy     #0
        lda     a:w_from+4
        cmp     a:w_to+4
        bne     @Exit
        lda     a:w_from
        eor     a:w_to
        and     #$F800
        bne     @Exit
        lda     a:w_from+2
        eor     a:w_to+2
        and     #$F800
        bne     @Exit
        jsl     WalkTailPoint
        bcc     @Exit
        iny
@Exit:
        lda     #PLAYABLE_FX3_MOVER_GUARD
        cmp     w_biased_from_fast+2
        bcc     @Secret
        jsl     WalkFx3ExitBucket
        bcc     @Secret
        iny
        iny
        bra     @Ready
@Secret:
        jsl     WalkFx3SecretBucket
        bcs     @Ready
        tya
        ora     #4
        tay
@Ready:
        tya
        ply
        rtl
