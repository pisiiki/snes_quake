; General callers already proved the small-divider bounds. Packed axial
; callers supply 0 <= numerator <= denominator with a nonzero word divisor.
; E1M1 packed callers keep the pending node in Y across all divider routes.
WalkFractionSmallCached:
        POINT_FRACTION_LOOKUP WalkFractionSmallCachedMiss
.if .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and .defined(PLAYABLE_MAP_ID)
WalkFractionSmallCachedReturn:
        ldx     #0
        bit     #$ffff                ; Restore Z for the nonnegative Q12 result.
        clc
        rts
.else
        sta     z:w_fraction
        ldx     #0
        clc
        rts
.endif
WalkFractionSmallCachedMiss:
@Miss:
.if WALK_PACKED_POINT_CACHE
  .ifdef ::PLAYABLE_E1M2_MOVER_GROUPS
        ; Service stopped painters before touching the divider registers.
        QC_YIELD_COORDINATE_STREAM
  .endif
        ; Only the ordinary narrow divider publishes cache entries. Classify
        ; a new packed key once its exact lookup misses.
        lda     z:w_numerator
        beq     @Zero
        cmp     z:w_denominator
        bcs     @One
        lda     z:w_denominator
        cmp     #256
        bcc     @Byte
  .ifdef WALK_TRACE_FOOT_FRACTION
        cmp     #36*8
        beq     @Foot
  .endif
.if !(.defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and .defined(PLAYABLE_MAP_ID) .and (::PLAYABLE_MAP_ID = ::PLAYABLE_E1M1_MAP_ID))
        cmp     #$8001
        bcs     @Wide
.endif
.endif
        phx
.ifdef PLAYABLE_MAP_ID
  .if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT)) .or (::PLAYABLE_MAP_ID = ::PLAYABLE_E1M2_MAP_ID)
    .if (::PLAYABLE_MAP_ID = ::PLAYABLE_E1M1_MAP_ID) .or (::PLAYABLE_MAP_ID = ::PLAYABLE_E1M2_MAP_ID)
        ; Exact hardware M7A/M7B reciprocal divide for all 256 <= d <= 8000.
      .if !WALK_PACKED_POINT_CACHE
        lda     z:w_denominator
      .endif
        cmp     #8001
        bcs     @TryShifted
        jsl     PointFractionRecipDivide
        bra     @Publish
@TryShifted:
      .if WALK_PACKED_POINT_CACHE
        cmp     #$8001
        bcs     @WidePop
      .endif
        ; Hardware WRDIV handles aligned denominators d = 64*D or 128*D (D < 256).
        bit     #$003f
        bne     @Software
        jsl     PointFractionShiftedDivide
        bcs     @Publish
    .else
        ; For d = 256*D, Q12 is floor((n*16)/D). Keep both cache keys intact.
        lda     z:w_denominator
        and     #$00ff
        bne     @Software
        lda     z:w_numerator
        cmp     #$1000
        bcs     @Software
        jsl     PointFractionAlignedDivide
        bra     @Publish
    .endif
@Software:
    .ifdef PLAYABLE_FX3_PLANE_DISTANCE
        lda     a:qc_fx3_plane_foreground
        beq     @CpuSoftware
        jsl     ::WalkFractionTryFx3
        bcs     @Publish
@CpuSoftware:
    .endif
    .if WALK_PACKED_POINT_CACHE
        stz     z:w_fraction
    .endif
  .endif
.endif
        lda     z:w_numerator
        WALK_FRACTION_SMALL_DIGITS @SmallDigit
@Publish:
        plx
        lda     z:w_denominator
        POINT_FRACTION_WORD sta, point_fraction_denominators
        lda     z:w_numerator
        POINT_FRACTION_VALUE sta, point_fraction_numerators
        lda     z:w_fraction
        POINT_FRACTION_VALUE sta, point_fraction_quotients
.if .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and .defined(PLAYABLE_MAP_ID)
        ldx     #0
        bit     #$ffff                ; Restore Z for the nonnegative Q12 result.
        clc
        rts
.else
        ldx     #0
        lda     z:w_fraction
        clc
        rts
.endif

.if WALK_PACKED_POINT_CACHE
@Zero:
        rts
@One:
        lda     #WALK_T_ONE
        rts
@Byte:
  .ifndef WALK_FRACTION_BYTE_DIRECT
        stz     z:w_fraction
  .endif
        jmp     WalkFractionByte
  .ifdef WALK_TRACE_FOOT_FRACTION
@Foot:
        lda     z:w_numerator
        asl
        tax
        lda     f:::ShotHullData+WALK_TRACE_FOOT_FRACTION,x
        rts
  .endif
@WidePop:
        plx
@Wide:
        stz     z:w_denominator_high
        stz     z:w_numerator_high
        sec
        jmp     WalkFractionWithWidth
.endif

.ifdef PLAYABLE_MAP_ID
  .if .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .or (::PLAYABLE_MAP_ID = ::PLAYABLE_E1M2_MAP_ID)
.pushseg
.if (::PLAYABLE_MAP_ID = ::PLAYABLE_E1M1_MAP_ID) .or (::PLAYABLE_MAP_ID = ::PLAYABLE_E1M2_MAP_ID)
.segment "BSP_CPU_WALK_RUN"
; Exact Q12 floor(n*4096/d) for aligned denominators d = 64*D (8064..16320) or
; 128*D (16384..32640) with D < 256 using PPU Mode-7 M7A/M7B and the existing
; PointFractionRecipTable[4*D - 257] = ceil(2^21 / D). Preserves Y.
PointFractionShiftedDivide:
        RW_assume a16i16
        cmp     #16384
.if ::PLAYABLE_MAP_ID = ::PLAYABLE_E1M2_MAP_ID
        bne     :+
        ; Cardinal 2048-unit shots have an exact Q12 scale of 1/4.
        lda     z:w_numerator
        lsr
        lsr
        sta     z:w_fraction
        sec
        rtl
:
.endif
        bcs     @CheckQ7
        lsr
        lsr
        lsr
        lsr
        jsr     PointFractionMulRecip32
        lda     z:w_mul_low
        asl
        lda     z:w_mul_high
        rol
        sta     z:w_fraction
        lda     z:w_mul_low
        and     #$7fff
        cmp     z:w_numerator
        bcc     @CheckExact64
        sec
        rtl
@CheckQ7:
        bit     #$007f
        bne     @Miss
        cmp     #32768
        bcs     @Miss
        .repeat 5
        lsr
        .endrepeat
        jsr     PointFractionMulRecip32
        lda     z:w_mul_high
        sta     z:w_fraction
        lda     z:w_mul_low
        cmp     z:w_numerator
        bcc     @CheckExact128
        sec
        rtl
@Miss:
        clc
        rtl
@CheckExact64:
        jsr     @MulQuotByDPrime
        lda     z:w_mul_low+1
        cmp     z:w_numerator
        bcc     @ExactDoneShifted
        bne     @DecShifted
        lda     z:w_mul_low
        and     #$00ff
        beq     @ExactDoneShifted
@DecShifted:
        dec     z:w_fraction
@ExactDoneShifted:
        sec
        rtl
@CheckExact128:
        jsr     @MulQuotByDPrime
        ; Compare P_check = q * d' against (n << 7): shift P_check left by 1
        ; and compare its high 24 bits against (n << 8).
        lda     z:w_mul_low
        asl
        sta     z:w_mul_low
        lda     z:w_mul_high
        rol
        sta     z:w_mul_high
        lda     z:w_mul_low+1
        cmp     z:w_numerator
        bcc     @ExactDoneShifted
        bne     @DecShifted
        lda     z:w_mul_low
        and     #$00ff
        beq     @ExactDoneShifted
        bra     @DecShifted
; Computes exact unsigned 24-bit (z:w_fraction * z:w_mul_b) into w_mul_low..w_mul_high.
@MulQuotByDPrime:
        lda     z:w_mul_b
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        lda     z:w_fraction
        sta     f:M7B
        asl
        lda     z:w_fraction+1
        adc     #0
        tax
        lda     f:MPYL
        sta     z:w_mul_low
        lda     f:MPYM
        sta     z:w_mul_low+1
        lda     f:MPYH
        sta     z:w_mul_high
        txa
        beq     @MulQDone
        sta     f:M7B
        RW      a16
        lda     f:MPYL
        clc
        adc     z:w_mul_low+1
        sta     z:w_mul_low+1
        rts
@MulQDone:
        RW_assume a8
        RW      a16
        rts

; Entry: A = d' in [257, 8000]. Saves d' in z:w_mul_b and computes exact
; unsigned 32-bit P = w_numerator * PointFractionRecipTable[d'-257] into
; z:w_mul_low..z:w_mul_high+1. Preserves Y.
PointFractionMulRecip32:
        RW_assume a16i16
        sta     z:w_mul_b
        sec
        sbc     #257
        asl
        tax
        lda     f:PointFractionRecipTable,x
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        lda     z:w_numerator
        sta     f:M7B
        asl
        lda     z:w_numerator+1
        adc     #0
        tax
        lda     f:MPYL
        sta     z:w_mul_low
        lda     f:MPYM
        sta     z:w_mul_low+1
        lda     f:MPYH
        sta     z:w_mul_high
        stz     z:w_mul_high+1
        bpl     :+
        dec     z:w_mul_high+1
:       txa
        beq     @SingleByte32
        sta     f:M7B
        RW      a16
        lda     f:MPYL
        clc
        adc     z:w_mul_low+1
        sta     z:w_mul_low+1
        RW      a8
        lda     f:MPYH
        adc     z:w_mul_high+1
        sta     z:w_mul_high+1
@SingleByte32:
        RW_assume a8
        RW      a16
        rts

; Exact Q12 floor(n*4096/d) for 256 <= d <= 8192, 0 < n < d using PPU Mode 7
; 16x8 signed multiplier (M7A/M7B) and R[d] = ceil(2^23 / d).
; Preserves Y, w_numerator, w_denominator. Stores M7A operand in w_mul_a for
; PLAYABLE_E1M1_M7_LATCH_RESTORE NMI atomicity. Returns quotient in w_fraction.
PointFractionRecipDivide:
        RW_assume a16i16
        sec
        sbc     #257
        bcs     @TableLookup
        lda     z:w_numerator
        asl
        asl
        asl
        asl
        sta     z:w_fraction
        rtl
@TableLookup:
        asl
        tax
        lda     f:PointFractionRecipTable,x
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        lda     z:w_numerator
        sta     f:M7B
        asl
        lda     z:w_numerator+1
        adc     #0
        beq     @SingleByte
        tax
        lda     f:MPYL
        sta     z:w_mul_low
        stz     z:w_mul_low+1
        lda     f:MPYM
        sta     z:w_mul_high
        lda     f:MPYH
        sta     z:w_mul_high+1
        txa
        sta     f:M7B
        RW      a16
        lda     f:MPYL
        clc
        adc     z:w_mul_high
@HavePhi:
        tax
        lsr
        lsr
        lsr
        sta     z:w_fraction
        txa
        and     #7
        xba
        ora     z:w_mul_low
        cmp     z:w_numerator
        bcc     @CheckExact
        rtl
@SingleByte:
        RW_assume a8i16
        lda     f:MPYL
        sta     z:w_mul_low
        stz     z:w_mul_low+1
        RW      a16
        lda     f:MPYM
        bra     @HavePhi
@CheckExact:
        lda     z:w_denominator
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        lda     z:w_fraction
        sta     f:M7B
        lda     f:MPYL
        sta     z:w_mul_low
        lda     f:MPYM
        sta     z:w_mul_low+1
        lda     z:w_fraction
        asl
        lda     z:w_fraction+1
        adc     #0
        beq     @HaveProdA8
        sta     f:M7B
        lda     f:MPYL
        clc
        adc     z:w_mul_low+1
        sta     z:w_mul_low+1
@HaveProdA8:
        stz     z:w_mul_high
        lda     z:w_numerator
        asl
        asl
        asl
        asl
        sta     z:w_mul_high+1
        RW      a16
        lda     z:w_mul_low
        sec
        sbc     z:w_mul_high
        beq     @ExactDone
        bmi     @ExactDone
@ExactLoop:
        dec     z:w_fraction
        sec
        sbc     z:w_denominator
        beq     @ExactDone
        bpl     @ExactLoop
@ExactDone:
        rtl

.segment "BSP_CPU_POINT_ALIGNED_DIVIDE"
PointFractionRecipTable:
        .repeat 7744, i
        .word   (8388608 + (257 + i) - 1) / (257 + i)
        .endrepeat
.else
.segment "BSP_CPU_POINT_ALIGNED_DIVIDE"
PointFractionAlignedDivide:
        RW_assume a16i16
        ; E1M1's interrupt handlers leave the S-CPU arithmetic registers alone.
@Retry:
        lda     f:video_tick
        sta     z:w_mul_nmi
        lda     z:w_numerator
        .repeat 4
        asl
        .endrepeat
        WALK_DIVIDE_WORD_BY_BYTE w_denominator+1
        sta     z:w_fraction
        ; NMI may use the same arithmetic registers as the existing divider.
        lda     f:video_tick
        cmp     z:w_mul_nmi
        bne     @Retry
        rtl
.assert * - PointFractionAlignedDivide <= 48, error, "Aligned point divide exceeds its CPU tail"
.endif
.popseg
  .endif
.endif

.delmacro POINT_FRACTION_WORD
.delmacro POINT_FRACTION_VALUE
.delmacro POINT_FRACTION_LOOKUP
