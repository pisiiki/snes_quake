; Fast 45-degree (11585) and 2:1 (7327/14654) bevel dot products using shared
; ROM lookup tables when the combined signed coordinate fits a 16-bit word.
        lda     z:w_coeff_a
        cmp     #11585
        bne     @TryRatioPair
        lda     z:w_plane
        bit     #6
        beq     :+
        jmp     @ProductPair           ; Keep translated planes on the ordinary path.
:
        lda     z:w_coeff_b
        cmp     #11585
        beq     @PairSum
        cmp     #.loword(-11585)
        beq     :+
        jmp     @ProductPair
:       lda     z:w_cache_coord_a
        sec
        sbc     z:w_cache_coord_b
        bra     @PairCombined
@PairSum:
        lda     z:w_cache_coord_a
        clc
        adc     z:w_cache_coord_b
@PairCombined:
        bvc     :+
        jmp     @ProductPair           ; Full signed inputs remain supported.
:
        tax
        QC_YIELD_COORDINATE_STREAM     ; X holds the combined coordinate.
        jsr     ::WalkProduct11585Signed
        jmp     @SubtractDistance
@TryRatioPair:
        ; The stock 2:1 bevels have a common factor of 7327. Only take
        ; this path when the doubled coordinate and final word both fit.
        cmp     #14654
        beq     @RatioDoubleA
        lda     z:w_coeff_b
        cmp     #14654
        bne     @ProductPair
        lda     z:w_coeff_a
        cmp     #7327
        beq     @RatioDoubleBAdd
        cmp     #.loword(-7327)
        bne     @ProductPair
        lda     z:w_cache_coord_b
        clc
        adc     z:w_cache_coord_b
        bvs     @ProductPair
        sec
        sbc     z:w_cache_coord_a
        bra     @RatioCombined
@RatioDoubleBAdd:
        lda     z:w_cache_coord_b
        clc
        adc     z:w_cache_coord_b
        bvs     @ProductPair
        clc
        adc     z:w_cache_coord_a
        bra     @RatioCombined
@RatioDoubleA:
        lda     z:w_coeff_b
        cmp     #7327
        beq     @RatioDoubleAAdd
        cmp     #.loword(-7327)
        bne     @ProductPair
        lda     z:w_cache_coord_a
        clc
        adc     z:w_cache_coord_a
        bvs     @ProductPair
        sec
        sbc     z:w_cache_coord_b
        bra     @RatioCombined
@RatioDoubleAAdd:
        lda     z:w_cache_coord_a
        clc
        adc     z:w_cache_coord_a
        bvs     @ProductPair
        clc
        adc     z:w_cache_coord_b
@RatioCombined:
        bvs     @ProductPair
        tay
        lda     z:w_plane
        bit     #6
        bne     @ProductPair
        tyx
        QC_YIELD_COORDINATE_STREAM
        jsr     ::WalkProduct7327Signed
        bra     @SubtractDistance
@ProductPair:
