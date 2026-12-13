; The two-axis point path has already saved its starting distance in w_d0.
; Combine the existing wrapped component deltas if their signed sum fits.
; Until it fits, X remains the original first delta for the fallback.
PointObliqueEndPair:
        stx     z:w_cache_coord_a
        bra     PointObliqueEndPairMatchSecond
PointObliqueEndPairDoubleFirst:
        stx     z:w_cache_coord_a
        txa
        clc
        adc     z:w_cache_coord_a
        bvs     PointObliqueEndPairFallback
        sta     z:w_cache_coord_a
        lda     #7327
PointObliqueEndPairMatchSecond:
        cmp     z:w_coeff_b
        beq     @Add
        eor     #$ffff
        inc
        cmp     z:w_coeff_b
        bne     PointObliqueEndPairFallback
        ldy     z:w_axis_b
        lda     a:w_to,y
        sec
        sbc     a:w_from,y
        sta     z:w_cache_coord_b
        lda     z:w_cache_coord_a
        sec
        sbc     z:w_cache_coord_b
        bra     @Combined
@Add:
        ldy     z:w_axis_b
        lda     a:w_to,y
        sec
        sbc     a:w_from,y
        clc
        adc     z:w_cache_coord_a
@Combined:
        bvs     PointObliqueEndPairFallback
        tax
        lda     z:w_coeff_a
        cmp     #11585
        bne     @Ratio
        jsr     ::WalkProduct11585Signed
        bra     @RestoreBase
@Ratio:
        jsr     ::WalkProduct7327Signed
@RestoreBase:
        clc
        adc     z:w_d0
        sta     z:w_eval
        lda     z:w_eval_high
        adc     z:w_d0_high
        sta     z:w_eval_high
        rts

PointObliqueEndPairFallback:
        lda     z:w_coeff_a
        jmp     PointObliqueEndFirstProduct
