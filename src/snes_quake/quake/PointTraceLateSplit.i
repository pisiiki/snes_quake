.macro POINT_FRACTION_WORD operation, table
  .ifdef PLAYABLE_KNIGHT_POINT_FRACTIONS
        operation f:table,x
  .else
        operation a:table,x
  .endif
.endmacro

.macro POINT_FRACTION_VALUE operation, table
  .ifdef PLAYABLE_SPLIT_POINT_FRACTIONS
        operation f:table,x
  .else
        POINT_FRACTION_WORD operation, table
  .endif
.endmacro

.macro POINT_FRACTION_LOOKUP miss, denom_in_a
  .if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) .or .defined(QC_E1M2_Q4_BYTES)) .and .defined(PLAYABLE_MAP_ID)
        ; Only the low byte of the folded key reaches the slot mask.
        .assert POINT_FRACTION_CACHE_SLOTS <= 256, error, "Folded fraction key exceeds one byte"
    .if !.blank(denom_in_a)
        eor     z:w_numerator
        eor     z:w_numerator+1
    .else
        lda     z:w_numerator
        eor     z:w_numerator+1
        eor     z:w_denominator
    .endif
  .else
        lda     z:w_numerator
        xba
        eor     z:w_denominator
        eor     z:w_numerator
  .endif
        and     #(POINT_FRACTION_CACHE_SLOTS-1)
        asl
        tax
        POINT_FRACTION_WORD lda, point_fraction_denominators
        cmp     z:w_denominator
        bne     miss
        POINT_FRACTION_VALUE lda, point_fraction_numerators
        cmp     z:w_numerator
        bne     miss
        POINT_FRACTION_VALUE lda, point_fraction_quotients
.endmacro

.macro POINT_TRACE_LATE_NEAR child
.ifdef POINT_SHOT
        ; A is the numerator. If 2*n >= d and hi < 1/2,
        ; the near child is the only child the interval can reach.
        ldy     z:w_hi
        cpy     #(WALK_T_ONE/2)
        bcs     :+++
        asl
        bcs     :+
        cmp     z:w_denominator
.ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        bcs     :+
        ; Likewise, 4*n >= d places the split beyond any hi under 1/4.
        cpy     #(WALK_T_ONE/4)
        bcs     :++
        asl
        bcs     :+
        cmp     z:w_denominator
        bcs     :+
        lsr                             ; Recover 2*n after a failed quarter test.
        bra     :++
.else
        bcc     :++
.endif
:       lda     f:WalkHullData+child,x
        jmp     @Child
:       lsr                             ; ASL had no carry, so recover n.
:
.endif
.endmacro

.macro POINT_TRACE_PACKED_BOUNDS near_target, far_target, near_child, far_child
.if .defined(POINT_SHOT) .and (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) .or .defined(QC_E1M2_Q4_BYTES)) .and .defined(PLAYABLE_MAP_ID)
        .local @Near, @Far, @LowQuarter, @HighHalf, @Divide, @TryNearEighth
        ; n < ceil(d/4) puts the midpoint strictly below one quarter.
        ; Otherwise, any hi below one quarter proves the near child.
        ; Keep the axis in Y so only a real split publishes its span.
        sta     z:w_numerator
        cmp     a:w_axial_quarter,y
        bcc     @LowQuarter
        lda     z:w_hi
        cmp     #(WALK_T_ONE/4)
        bcc     @Near
        cmp     #(WALK_T_ONE/2)
        bcs     @HighHalf
        lda     z:w_numerator
        asl
        bcs     @Near
        cmp     a:w_axial_span,y
        bcs     @Near
        ; A failed near-half test has lo <= hi < 1/2.
        bra     @Divide
@Near:   ; The midpoint exceeds hi.
  .if WALK_LATE_PACKED_PLANE
        ldy     z:w_limit
        jmp     near_target
  .else
        lda     f:WalkHullData+near_child,x
        jmp     @Child
  .endif
@LowQuarter:
        lda     z:w_lo
        cmp     #(WALK_T_ONE/4)
        bcs     @Far
        ; Here 2*n fits a word. Testing it against ceil(d/4) also
        ; compares the split to 1/8, without storing another threshold.
        cmp     #(WALK_T_ONE/8)
        bcc     @TryNearEighth
        lda     z:w_numerator
        asl
        cmp     a:w_axial_quarter,y
        bcc     @Far
        bra     @Divide
@TryNearEighth:
        lda     z:w_hi
        cmp     #(WALK_T_ONE/8)
        bcs     @Divide
        lda     z:w_numerator
        asl
        cmp     a:w_axial_quarter,y
        bcs     @Near
        bra     @Divide
@Far:    ; The midpoint is strictly below lo.
  .if WALK_LATE_PACKED_PLANE
        ldy     z:w_limit
        jmp     far_target
  .else
        lda     f:WalkHullData+far_child,x
        jmp     @Child
  .endif
@HighHalf:
        lda     z:w_lo
        cmp     #(WALK_T_ONE/2)
        bcc     @Divide
        ; A doubled numerator that would overflow is already past half.
        lda     z:w_numerator
        asl
        bcs     @Divide
        cmp     a:w_axial_span,y
        bcc     @Far
@Divide:
        lda     a:w_axial_span,y
        sta     z:w_denominator
.else
        POINT_TRACE_LATE_NEAR near_child
        sta     z:w_numerator
.endif
.endmacro

.macro POINT_TRACE_PACKED_BOUNDS_DP axis, near_stub, far_stub
        .local @LowQuarter, @HighHalf, @Divide, @TryNearEighth
        sta     z:w_numerator
        cmp     z:w_axial_quarter+axis
        bcc     @LowQuarter
        lda     z:w_hi
        cmp     #(WALK_T_ONE/4)
        bcc     near_stub
        cmp     #(WALK_T_ONE/2)
        bcs     @HighHalf
        lda     z:w_numerator
        asl
        bcs     near_stub
        cmp     z:w_axial_span+axis
        bcs     near_stub
        bra     @Divide
@LowQuarter:
        lda     z:w_lo
        cmp     #(WALK_T_ONE/4)
        bcs     far_stub
        cmp     #(WALK_T_ONE/8)
        bcc     @TryNearEighth
        lda     z:w_numerator
        asl
        cmp     z:w_axial_quarter+axis
        bcc     far_stub
        bra     @Divide
@TryNearEighth:
        lda     z:w_hi
        cmp     #(WALK_T_ONE/8)
        bcs     @Divide
        lda     z:w_numerator
        asl
        cmp     z:w_axial_quarter+axis
        bcs     near_stub
        bra     @Divide
@HighHalf:
        lda     z:w_lo
        cmp     #(WALK_T_ONE/2)
        bcc     @Divide
        lda     z:w_numerator
        asl
        bcs     @Divide
        cmp     z:w_axial_span+axis
        bcc     far_stub
@Divide:
        lda     z:w_axial_span+axis
        sta     z:w_denominator
.endmacro

.macro POINT_TRACE_DP_AXIS_SPLIT axis, label, fallthrough
        .local @NearBack, @NearFront, @GoFront, @GoBack
label:
        sec
        sbc     z:w_axial_start+axis
  .if WALK_Z_CUTS .and (axis = 4)
        .assert fallthrough, error, "Z interval split must precede the fraction lookup"
        bcs     :+
        eor     #$ffff
        inc
        inx
        inx
:       sta     z:w_numerator
        lda     z:w_axial_span+axis
        sta     z:w_denominator
  .elseif fallthrough
        ; Z splits select back ~80% of the time; keep @NearBack fall-through.
        bcs     @NearFront
        eor     #$ffff
        inc
        POINT_TRACE_PACKED_BOUNDS_DP axis, @GoBack, @GoFront
        inx
        inx
        bra     @PackedFar
@GoFront:
        jmp     @FastFront
@GoBack:
        jmp     @FastBack
@NearFront:
        POINT_TRACE_PACKED_BOUNDS_DP axis, @GoFront, @GoBack
  .else
        bcc     @NearBack
        POINT_TRACE_PACKED_BOUNDS_DP axis, @GoFront, @GoBack
        jmp     @PackedFar
@GoFront:
        jmp     @FastFront
@GoBack:
        jmp     @FastBack
@NearBack:
        eor     #$ffff
        inc
        POINT_TRACE_PACKED_BOUNDS_DP axis, @GoBack, @GoFront
        inx
        inx
        jmp     @PackedFar
  .endif
.endmacro

.macro POINT_TRACE_DP_SPLITS
@PackedAxialSplit:
        cpy     #2
        bcc     @SplitX
        beq     @SplitY
  .if WALK_Z_CUTS .and .defined(PLAYABLE_POINT_MOVING_RANK)
        cmp     z:w_z_low
        bcc     @MovingRankFastBack
        cmp     z:w_z_high
        bcs     @MovingRankFastFront
  .endif
        ldy     z:w_limit
        jmp     @FastSplitZ
@SplitY:
        ldy     z:w_limit
        jmp     @FastSplitY
@SplitX:
        ldy     z:w_limit
        bra     @FastSplitX
        POINT_TRACE_DP_AXIS_SPLIT 0, @FastSplitX, 0
        POINT_TRACE_DP_AXIS_SPLIT 2, @FastSplitY, 0
        POINT_TRACE_DP_AXIS_SPLIT 4, @FastSplitZ, 1
.endmacro

.macro POINT_TRACE_FINISH_PACKED prepared, classify, fallthrough
.if (.defined(POINT_SHOT) .and .defined(PLAYABLE_E1M1_TRACE_LAYOUT)) .or WALK_DEFER_E1M2
  .if WALK_PACKED_POINT_CACHE .and .defined(PLAYABLE_MAP_ID) .and !.blank(fallthrough) .and .defined(PLAYABLE_COORDINATE_COOP) .and .defined(PLAYABLE_COORDINATE_YIELD_DP)
        ; Test cooperative yield via X (dead before POINT_FRACTION_LOOKUP) so A
        ; retains z:w_denominator across the 99.9%-taken non-yielding path.
        ; Reload z:w_denominator on the non-zero yield check instead of pha/pla (-34m/c).
        ldx     z:SpriteStreamCoordinateYield
        beq     :++
        lda     f:FX3_R15
        bne     :+
        jsl     SpriteStreamYieldCoordinate
:       lda     z:w_denominator
:
  .else
        QC_YIELD_COORDINATE_STREAM
  .endif
.endif
.if WALK_PACKED_POINT_CACHE
  .if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) .or .defined(QC_E1M2_Q4_BYTES)) .and .defined(PLAYABLE_MAP_ID)
        ; The lookup clobbers X. The E1M1 packed caller keeps the pending
        ; node in Y through both the hit and the exact miss continuation.
@PackedPointFractionProbe:
    .if !.blank(fallthrough)
      .if (!.defined(POINT_SHOT)) || (.defined(PLAYABLE_COORDINATE_COOP) && .defined(PLAYABLE_COORDINATE_YIELD_DP)) || (!.defined(PLAYABLE_COORDINATE_COOP))
        ; Callers enter directly from POINT_TRACE_PACKED_BOUNDS_DP with A = z:w_denominator.
        POINT_FRACTION_LOOKUP @PackedPointFractionMiss, 1
      .else
        POINT_FRACTION_LOOKUP @PackedPointFractionMiss
      .endif
    .else
        POINT_FRACTION_LOOKUP :+
        jmp     classify
:
        jsr     WalkFractionSmallCachedMiss
        jmp     classify
    .endif
  .else
        jsr     WalkFractionSmallCached
        jmp     classify
  .endif
.else
  .ifdef POINT_SHOT
        stz     z:w_denominator_high
        stz     z:w_numerator_high
  .endif
  .if WALK_CACHE_AXIAL_SPLIT
        sec
  .endif
        jmp     prepared
.endif
.endmacro

.macro POINT_TRACE_WORD_FRACTION word_size
        stz     z:w_fraction
.if WALK_CACHE_AXIAL_SPLIT
        ; Carry denotes a packed axial split with zero high words.
        bcc     :+
        lda     z:w_numerator
        cmp     z:w_denominator
        bcc     word_size
:
.endif
.endmacro
