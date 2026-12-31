; Unsigned 32-bit ratio with an inclusive 1.0, returned in Q12.
WalkFraction:
.if WALK_CACHE_AXIAL_SPLIT
        clc
.endif
WalkFractionWithWidth:
        POINT_TRACE_WORD_FRACTION @WordSize
.if .defined(POINT_SHOT) .and (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) .or .defined(PLAYABLE_E1M2_OBLIQUE_OPT)) .and .defined(PLAYABLE_MAP_ID)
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
.elseif (.defined(POINT_SHOT) = 0) .and .defined(PLAYABLE_MAP_ID) .and .defined(PLAYABLE_E1M1_TRACE_LAYOUT)
        ; The cache keys are exact numerator/denominator words. Their
        ; quotient is independent of the hull's coordinate scale.
        jsr     ShotHull::WalkFractionSmallCached
        sta     z:w_fraction
.elseif (.defined(POINT_SHOT) = 0) .and .defined(PLAYABLE_MAP_ID)
  .if ::PLAYABLE_MAP_ID = ::PLAYABLE_E1M2_MAP_ID
        jsr     ShotHull::WalkFractionSmallCached
        sta     z:w_fraction
  .else
        WALK_FRACTION_SMALL_DIGITS @SmallDigit
        lda     z:w_fraction
  .endif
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

.if .defined(POINT_SHOT) .and .defined(SHOT_ACTOR_LIMIT) .and WALK_CACHE_AXIAL_SPLIT .and .defined(PLAYABLE_MAP_ID) .and .defined(::WALK_BIAS_DP)
.pushseg
.segment "BSP_CPU_WALK_RUN"
; Tighten reverse-biased bounds toward the actor hit (+/- 18 Q3) on every
; non-wrapping axis while preserving original w_axial_start/span/quarter.
; Returns with Carry clear so WALK_Z_CUTS selects k=0 for clipped intervals.
ShotClipActorBounds:
        RW_assume a16i16
        ldx     #4
@Axis:
.ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        lda     z:w_axial_span,x
.else
        lda     a:w_axial_span,x
.endif
        bmi     @Next
        lda     a:w_result,x
        eor     #$7fff
        tay
.ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        lda     z:w_axial_start,x
.else
        lda     a:w_axial_start,x
.endif
        cmp     z:w_biased_from_dp,x
        bne     @DecRev
        tya
        clc
        adc     #18
        bcs     @Next
        cmp     z:w_biased_to_dp,x
        bcs     @Next
        sta     z:w_biased_to_dp,x
        bra     @Next
@DecRev:
        tya
        sec
        sbc     #18
        bcc     @Next
        cmp     z:w_biased_from_dp,x
        bcc     @Next
        beq     @Next
        sta     z:w_biased_from_dp,x
@Next:
        dex
        dex
        bpl     @Axis
.if (.defined(WALK_TRACE_EXIT_GUARD) .or .defined(PLAYABLE_E1M2_OBLIQUE_OPT)) .and WALK_TRACE_OBLIQUE_BOUND
        ; Tighten oblique safe-side bounds from the clipped reverse-biased span.
        ; w_from remains an endpoint of the clipped box, so |p - w_from| <= M.
        stz     z:w_oblique_negative_bound
        ldx     #4
@ObliqueSpanAxis:
        lda     z:w_biased_to_dp,x
        sec
        sbc     z:w_biased_from_dp,x
        bcc     @SkipObliqueTighten
        cmp     z:w_oblique_negative_bound
        bcc     @ObliqueSpanNext
        sta     z:w_oblique_negative_bound
@ObliqueSpanNext:
        dex
        dex
        bpl     @ObliqueSpanAxis
        lda     z:w_oblique_negative_bound
        cmp     #$5553
        bcs     @DisableObliqueTighten
        asl
        adc     z:w_oblique_negative_bound
        adc     #7
        .repeat 3
        lsr
        .endrepeat
        sta     z:w_oblique_front_bound
        eor     #$ffff
        clc
        adc     #$8001
        sta     z:w_oblique_negative_bound
        bra     @SkipObliqueTighten
@DisableObliqueTighten:
        lda     #$8000
        sta     z:w_oblique_front_bound
        stz     z:w_oblique_negative_bound
@SkipObliqueTighten:
.endif
        clc
        rtl
.if .defined(PLAYABLE_LARGE_DISTANCE_CACHE) .or .defined(::PLAYABLE_E1M2_SHOT_STATIC_FIRST)
; Prepare an adaptive progressive probe (t <= 512, 1024, 2048, or full 4096)
; for long full-range combat rays (non-wrapping 16-bit deltas with max(|delta|)
; >= $2000 Q3 = 1024 units). Same-tick/same-origin volleys reuse the last
; converged stage so multi-pellet spreads avoid repeating doomed short probes.
ShotPrepareShortStage:
        RW_assume a16i16
        ldy     #0
        ldx     #4
@CheckAxis:
        lda     a:w_to,x
        sec
        sbc     a:w_from,x
        bvs     ShotSkipShortStage
        bpl     @Pos
        eor     #$ffff
        inc
@Pos:
        cmp     #$2000
        bcc     @CheckNext
        iny
@CheckNext:
        dex
        dex
        bpl     @CheckAxis
        tya
        beq     ShotSkipShortStage
        lda     a:w_from
        cmp     f:::shot_volley_x
        bne     ShotNewVolley
        lda     a:::grunt_clock
        cmp     f:::shot_volley_tick
        bne     ShotNewVolley
        lda     f:::shot_volley_stage
        bne     ShotBuildShortStage
ShotSkipShortStage:
        clc
        rtl
ShotNewVolley:
        lda     a:w_from
        sta     f:::shot_volley_x
        lda     a:::grunt_clock
        sta     f:::shot_volley_tick
        lda     #3
        sta     f:::shot_volley_stage
.if .defined(::PLAYABLE_E1M2_SHOT_STATIC_FIRST) .and .defined(::E1M2_ACTOR_ROOM_COUNT)
        ; Keep short probes in tight quarters. If the first eighth lies
        ; inside a certified clear room, try half range straight away.
        ; Every probe still traces from the original shot origin.
        jsl     ShotBuildShortStage
        jsl     ::TryE1M2ActorRoom
        bcs     :+
        sec
        rtl
:       lda     #1
        sta     f:::shot_volley_stage
.endif
ShotBuildShortStage:
        ; A = shift count in {3 (t=512), 2 (t=1024), 1 (t=2048)}.
        pha
        asl
        tax
        lda     f:ShotSafeTTable-2,x
        sta     a:w_safe_t
        ldx     #4
@ShiftAxis:
        lda     1,s
        tay
        lda     a:w_to,x
        sec
        sbc     a:w_from,x
@ShiftLoop:
        cmp     #$8000
        ror
        dey
        bne     @ShiftLoop
        clc
        adc     a:w_from,x
        sta     a:w_result,x
        dex
        dex
        bpl     @ShiftAxis
        pla
        sec
        rtl
ShotAdvanceShortStage:
        RW_assume a16i16
        lda     f:::shot_volley_stage
        dec
        sta     f:::shot_volley_stage
        bne     ShotBuildShortStage
        bra     ShotSkipShortStage
ShotSafeTTable:
        .word   2048, 1024, 512
.endif
.ifdef ::E1M1_ACTOR_ROOM_COUNT
; Test whether both w_from and w_result lie inside a certified clear E1M1
; combat volume (world + all movers) with non-wrapping signed deltas.
TryE1M1ActorRoom:
        RW_assume a16i16
.ifdef ::E1M1_SIGHT_OPEN_X_LO
        ; Whole ray clear through the paired doors, including actor-limited
        ; traces. Test the original endpoint so the actor result stays intact.
        lda     a:w_from+0
        sec
        sbc     #E1M1_SIGHT_OPEN_X_LO
        cmp     #E1M1_SIGHT_OPEN_X_SPAN
        bcs     @General
        lda     a:w_from+2
        sec
        sbc     #E1M1_SIGHT_OPEN_Y_LO
        cmp     #E1M1_SIGHT_OPEN_Y_SPAN
        bcs     @General
        lda     a:w_from+4
        sec
        sbc     #E1M1_SIGHT_OPEN_Z_LO
        cmp     #E1M1_SIGHT_OPEN_Z_SPAN
        bcs     @General
        lda     a:w_to+0
        sec
        sbc     #E1M1_SIGHT_OPEN_X_LO
        cmp     #E1M1_SIGHT_OPEN_X_SPAN
        bcs     @General
        lda     a:w_to+2
        sec
        sbc     #E1M1_SIGHT_OPEN_Y_LO
        cmp     #E1M1_SIGHT_OPEN_Y_SPAN
        bcs     @General
        lda     a:w_to+4
        sec
        sbc     #E1M1_SIGHT_OPEN_Z_LO
        cmp     #E1M1_SIGHT_OPEN_Z_SPAN
        bcs     @General
        lda     f:qc_exit_active_q4
        cmp     #E1M1_SIGHT_DOOR_0_Q4
        bne     @General
        lda     f:qc_exit_active_q4+2
        cmp     #E1M1_SIGHT_DOOR_1_Q4
        bne     @General
        sec
        rtl
@General:
.endif
.ifdef ::E1M1_SIGHT_BAND_COUNT
        ; One range of candidate rows per 32 world units of start height.
        ; All six coordinate tests remain mandatory within the band.
        lda     a:w_from+4
        sec
        sbc     #E1M1_SIGHT_BAND_BASE
        cmp     #E1M1_SIGHT_BAND_COUNT * 256
        bcc     :+
        clc
        rtl
:       xba
        and     #$00ff
        asl
        phx
        tax
        lda     f:E1M1RoomBands,x
        pha
        xba
        and     #$00ff
        tax
        cmp     1,s
        bcs     @Miss
.else
        phx
        ldx     #0
.endif
@RoomLoop:
        lda     a:w_from
        sec
        sbc     f:E1M1ActorRoomTable,x
        cmp     f:E1M1ActorRoomTable+2,x
        bcs     @NextRoom
        lda     a:w_from+2
        sec
        sbc     f:E1M1ActorRoomTable+4,x
        cmp     f:E1M1ActorRoomTable+6,x
        bcs     @NextRoom
        lda     a:w_from+4
        sec
        sbc     f:E1M1ActorRoomTable+8,x
        cmp     f:E1M1ActorRoomTable+10,x
        bcs     @NextRoom
.ifdef ::E1M1_SIGHT_HALL_FROM_X_LO
        ; The final corridor has different bounds at the far endpoint.
        cpx     #::E1M1_ACTOR_ROOM_COUNT * 12
        bne     :+
        ldx     #(::E1M1_ACTOR_ROOM_COUNT+1) * 12
:
.endif
        lda     a:w_result
        sec
        sbc     f:E1M1ActorRoomTable,x
        cmp     f:E1M1ActorRoomTable+2,x
        bcs     @NextRoom
        lda     a:w_result+2
        sec
        sbc     f:E1M1ActorRoomTable+4,x
        cmp     f:E1M1ActorRoomTable+6,x
        bcs     @NextRoom
        lda     a:w_result+4
        sec
        sbc     f:E1M1ActorRoomTable+8,x
        cmp     f:E1M1ActorRoomTable+10,x
        bcc     @CheckDelta
@NextRoom:
        txa
        clc
        adc     #12
        tax
.ifdef ::E1M1_SIGHT_BAND_COUNT
        RW      a8
        cmp     1,s
        RW      a16
.else
        cpx     #::E1M1_ACTOR_ROOM_COUNT * 12
.endif
        bcc     @RoomLoop
@Miss:
.ifdef ::E1M1_SIGHT_BAND_COUNT
        pla
.endif
        plx
        clc
        rtl
@CheckDelta:
        .repeat 3, J
        lda     a:w_to+2*J
        sec
        sbc     a:w_from+2*J
        bvs     @Miss
        .endrepeat
.ifdef ::E1M1_SIGHT_BAND_COUNT
        pla
.endif
        plx
        sec
        rtl
.ifdef ::E1M1_SIGHT_BAND_COUNT
.pushseg
.segment "BSP_CPU_QUAKEC_AI_BLOCKS"
E1M1RoomBands:
        .repeat ::E1M1_SIGHT_BAND_COUNT, I
        .word .ident(.sprintf("E1M1_SIGHT_BAND_%d", I))
        .endrepeat
.popseg
.endif
E1M1ActorRoomTable:
        .repeat ::E1M1_ACTOR_ROOM_COUNT, I
        .repeat 3, Axis
.ifdef ::E1M1_SIGHT_BAND_COUNT
        .word .ident(.sprintf("E1M1_SIGHT_ROOM_%d_%c_LO", I, 'X'+Axis))
        .word .ident(.sprintf("E1M1_SIGHT_ROOM_%d_%c_SPAN", I, 'X'+Axis))
.else
        .word .ident(.sprintf("E1M1_ACTOR_ROOM_%d_%c_LO", I, 'X'+Axis))
        .word .ident(.sprintf("E1M1_ACTOR_ROOM_%d_%c_SPAN", I, 'X'+Axis))
.endif
        .endrepeat
        .endrepeat
.ifdef ::E1M1_SIGHT_HALL_FROM_X_LO
        .repeat 3, Axis
        .word .ident(.sprintf("E1M1_SIGHT_HALL_FROM_%c_LO", 'X'+Axis))
        .word .ident(.sprintf("E1M1_SIGHT_HALL_FROM_%c_SPAN", 'X'+Axis))
        .endrepeat
        .repeat 3, Axis
        .word .ident(.sprintf("E1M1_SIGHT_HALL_TO_%c_LO", 'X'+Axis))
        .word .ident(.sprintf("E1M1_SIGHT_HALL_TO_%c_SPAN", 'X'+Axis))
        .endrepeat
.endif
.endif
.popseg
.endif
