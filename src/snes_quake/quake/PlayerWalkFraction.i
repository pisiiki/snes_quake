; Unsigned 32-bit ratio with an inclusive 1.0, returned in Q12.
WalkFraction:
.if WALK_CACHE_AXIAL_SPLIT
        clc
.endif
WalkFractionWithWidth:
        POINT_TRACE_WORD_FRACTION @WordSize
.if .defined(POINT_SHOT) .and .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and .defined(PLAYABLE_MAP_ID)
        ; The low compare supplies the borrow for the unsigned high word.
        lda     z:w_numerator
        cmp     z:w_denominator
        lda     z:w_numerator_high
        sbc     z:w_denominator_high
        bcc     @Begin
.else
        lda     z:w_numerator_high
        cmp     z:w_denominator_high
        bcc     @Begin
        bne     @One
        lda     z:w_numerator
        cmp     z:w_denominator
        bcc     @Begin
@One:
.endif
        lda     #WALK_T_ONE
        rts
@Begin:
.if WALK_REGISTER_TRACE .or (.defined(WALK_IMPACT_CACHE_BYTES) .and !.defined(POINT_SHOT)) .or (.defined(QC_QUEUED_INPUT) .and .defined(POINT_SHOT))
        ; With a small denominator the doubled remainder cannot overflow a
        ; word. Keep it in A and shift the compare carry into the Q12 result.
        lda     z:w_denominator_high
.if .defined(PLAYABLE_E1M1_WIDE_Q3)
        bne     @WideCached
.else
        bne     @Wide
.endif
@WordSize:
        lda     z:w_denominator
        cmp     #$8001
        bcs     @Wide
.ifdef QC_QUEUED_INPUT
        cmp     #256
        bcs     @SoftwareSmall
        lda     z:w_numerator
        beq     @SmallDone
        jmp     WalkFractionByte
@SoftwareSmall:
  .ifdef WALK_TRACE_FOOT_FRACTION
        cmp     #36*8
        beq     @FootFraction
  .endif
.endif
        lda     z:w_numerator
        beq     @SmallDone
.if .defined(POINT_SHOT) .and (.defined(PLAYABLE_LARGE_DISTANCE_CACHE) .or .defined(PLAYABLE_KNIGHT_POINT_FRACTIONS))
        jmp     WalkFractionSmallCached
.elseif (.defined(POINT_SHOT) = 0) .and .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and .defined(PLAYABLE_MAP_ID)
        ; The cache keys are exact numerator/denominator words. Their
        ; quotient is independent of the hull's coordinate scale.
        jsr     ShotHull::WalkFractionSmallCached
        sta     z:w_fraction
.else
        WALK_FRACTION_SMALL_DIGITS @SmallDigit
        lda     z:w_fraction
.endif
@SmallDone:
        rts
  .ifdef WALK_TRACE_FOOT_FRACTION
@FootFraction:
        ; The exact table serves both the Q3 footing and Q4 step sweeps.
        lda     z:w_numerator
        asl
        tax
        lda     f:::ShotHullData+WALK_TRACE_FOOT_FRACTION,x
        rts
  .endif
.if .defined(PLAYABLE_E1M1_WIDE_Q3)
@WideCached:
        jsl     ::PointWideFractionLookup
        bcc     @WideResolve
        bpl     @WideHit              ; Only a tagged prefix has bit 15 set.
@WideResolve:
        jsl     ::PointWideFractionResolve
        rts
@WideHit:
        ldx     #0
        lda     z:w_fraction
        clc
        rts
.endif
@Wide:
.endif
.ifdef QC_QUEUED_INPUT
        ; Keep the high remainder in A and append each quotient bit from
        ; carry. The split consumes only the returned Q12 value.
        phy
        ldx     #12
        lda     z:w_numerator_high
@Digit:
        asl     z:w_numerator
        rol
        bcs     @Subtract
        cmp     z:w_denominator_high
        bcc     @Next
        bne     @Subtract
        tay
        lda     z:w_numerator
        cmp     z:w_denominator
        tya
        bcc     @Next
@Subtract:
        tay
        lda     z:w_numerator
        sec
        sbc     z:w_denominator
        sta     z:w_numerator
        tya
        sbc     z:w_denominator_high
        sec
@Next:
        rol     z:w_fraction
        dex
        bne     @Digit
        sta     z:w_numerator_high
        ply
        lda     z:w_fraction
        rts
.else
        ldx     #12
@Digit:
        asl     z:w_fraction
        asl     z:w_numerator
        rol     z:w_numerator_high
        bcs     @Subtract
        lda     z:w_numerator_high
        cmp     z:w_denominator_high
        bcc     @Next
        bne     @Subtract
        lda     z:w_numerator
        cmp     z:w_denominator
        bcc     @Next
@Subtract:
        lda     z:w_numerator
        sec
        sbc     z:w_denominator
        sta     z:w_numerator
        lda     z:w_numerator_high
        sbc     z:w_denominator_high
        sta     z:w_numerator_high
        inc     z:w_fraction
@Next:
        dex
        bne     @Digit
        lda     z:w_fraction
        rts
.endif
