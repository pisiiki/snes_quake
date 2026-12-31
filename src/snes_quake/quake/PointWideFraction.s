; Both full operands must match before the division can be bypassed.
; Tagged values retain the high four quotient bits for strict world splits.
.if PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID
POINT_WIDE_FRACTION_SLOTS = 16
.else
POINT_WIDE_FRACTION_SLOTS = 64
.endif
POINT_WIDE_PREFIX_TAG = $8000
POINT_WIDE_PREFIX_BITS = $0F00
.pushseg
.if PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID
.segment "LORAM"
PointWideFractionDenHigh: .res 2 * POINT_WIDE_FRACTION_SLOTS
PointWideFractionDenLow:  .res 2 * POINT_WIDE_FRACTION_SLOTS
PointWideFractionNumHigh: .res 2 * POINT_WIDE_FRACTION_SLOTS
PointWideFractionNumLow:  .res 2 * POINT_WIDE_FRACTION_SLOTS
PointWideFractionValue:   .res 2 * POINT_WIDE_FRACTION_SLOTS
.assert * <= $002000, lderror, "E1M2 wide fractions must fit in low WRAM"
.else
.segment "PLAYABLE_STREAM_CACHE"
PointWideFractionDenHigh: .res 2 * POINT_WIDE_FRACTION_SLOTS
PointWideFractionDenLow:  .res 2 * POINT_WIDE_FRACTION_SLOTS
PointWideFractionNumHigh: .res 2 * POINT_WIDE_FRACTION_SLOTS
PointWideFractionNumLow:  .res 2 * POINT_WIDE_FRACTION_SLOTS
PointWideFractionValue:   .res 2 * POINT_WIDE_FRACTION_SLOTS
.assert PointWideFractionDenHigh = SpriteStreamWramData + SPRITE_WRAM_SLOTS * SPRITE_WRAM_SLOT_BYTES, lderror, "Wide fractions must follow sprite raster storage"
.assert * - PointWideFractionDenHigh <= SPRITE_WRAM_SLOT_BYTES, error, "Wide fractions exceed one sprite slot"
.assert .bankbyte(PointWideFractionDenHigh) = $7E && .bankbyte(*-1) = $7E, lderror, "Wide fractions must fit in bank $7E"
.endif

.segment "BSP_CPU_POINT_WIDE_CACHE"
; A is the nonzero denominator high word. Endpoint evaluation has finished,
; so the distance-cache index can hold this slot until the quotient returns.
PointWideFractionLookup:
        RW_assume a16i16
        eor     z:w_denominator
        eor     z:w_numerator_high
        eor     z:w_numerator
        and     #(POINT_WIDE_FRACTION_SLOTS-1)
        asl
        tax
        stx     z:w_cache_slot
        lda     f:PointWideFractionDenHigh,x
        cmp     z:w_denominator_high
        bne     @Miss
        lda     f:PointWideFractionDenLow,x
        cmp     z:w_denominator
        bne     @Miss
        lda     f:PointWideFractionNumHigh,x
        cmp     z:w_numerator_high
        bne     @Miss
        lda     f:PointWideFractionNumLow,x
        cmp     z:w_numerator
        bne     @Miss
        lda     f:PointWideFractionValue,x
        sta     z:w_fraction
        sec
        rtl
@Miss:
        lda     #0
        sta     f:PointWideFractionDenHigh,x
        lda     z:w_denominator
        sta     f:PointWideFractionDenLow,x
        lda     z:w_numerator_high
        sta     f:PointWideFractionNumHigh,x
        lda     z:w_numerator
        sta     f:PointWideFractionNumLow,x
        clc
        rtl

PointWideFractionInit:
        RW_assume a16i16
        pha
        phx
        lda     #0
        ldx     #2*(POINT_WIDE_FRACTION_SLOTS-1)
:       sta     f:PointWideFractionDenHigh,x
        dex
        dex
        bpl     :-
        plx
        pla
        rtl

PointWideFractionPublish:
        RW_assume a16i16
        ldx     z:w_cache_slot
        sta     f:PointWideFractionValue,x
        lda     z:w_denominator_high
        sta     f:PointWideFractionDenHigh,x
        ldx     #0
        lda     z:w_fraction
        clc
        rtl

; Same unsigned restoring digit as the stock wide trace divider. A holds
; the high remainder, w_numerator holds the low word, and Y is scratch.
.macro POINT_WIDE_RESTORE_DIGITS digit
digit:
        asl     z:w_numerator
        rol
        bcs     :+
        cmp     z:w_denominator_high
        bcc     :+++
        bne     :+
        tay
        lda     z:w_numerator
        cmp     z:w_denominator
        bcs     :++
        tya
        bra     :+++
:       tay
        lda     z:w_numerator
        sec
:       sbc     z:w_denominator
        sta     z:w_numerator
        tya
        sbc     z:w_denominator_high
        sec
:       rol     z:w_fraction
        dex
        bne     digit
.endmacro

; When den_high < $8000 and 0 <= rem < den, 2*rem < 2^32 so ROL never sets
; carry, and every accepted subtraction leaves C = 1 automatically.
.macro POINT_WIDE_FAST_DIGIT
        .local @Sub, @DoSub, @Next
        asl     z:w_numerator
        rol
        cmp     z:w_denominator_high
        bcc     @Next
        bne     @Sub
        tay
        lda     z:w_numerator
        cmp     z:w_denominator
        bcs     @DoSub
        tya
        bra     @Next
@Sub:   tay
        lda     z:w_numerator
        sec
@DoSub: sbc     z:w_denominator
        sta     z:w_numerator
        tya
        sbc     z:w_denominator_high
@Next:  rol     z:w_fraction
.endmacro

; A8 holds the known four bits. Equal high bytes can include an exact
; interval boundary, so only a different high byte admits a strict child.
.macro POINT_WIDE_TEST_PREFIX strict, unresolved
        cmp     z:w_lo+1
        bcc     strict
        cmp     z:w_hi+1
        beq     unresolved
        bcs     strict
.endmacro

; Called on a cache miss (C clear) or tagged hit (C set). The original
; split JSR return is beneath this JSL's three-byte stack frame.
PointWideFractionResolve:
        RW_assume a16i16
        bcc     @Miss
        lda     4,s
        cmp     #.loword(PointWideSplitReturn-1)
        beq     @TaggedSplit
        cmp     #.loword(WalkWideSplitReturn-1)
        bne     @Exact
@TaggedSplit:
        RW      a8
        lda     z:w_fraction+1
        and     #.hibyte(POINT_WIDE_PREFIX_BITS)
        POINT_WIDE_TEST_PREFIX @TaggedStrict, @TaggedOverlap
@TaggedOverlap:
        RW      a16
@Exact:
        stz     z:w_fraction
        phy
        lda     z:w_denominator_high
        bmi     @ExactSlow
        lda     z:w_numerator_high
        jsr     PointWideFast4
        bra     @FastRemaining
@ExactSlow:
        ldx     #12
        lda     z:w_numerator_high
        brl     @Remaining
@TaggedStrict:
        RW_assume a8i16
        RW      a16
        lda     z:w_fraction
        and     #POINT_WIDE_PREFIX_BITS
        sta     z:w_fraction
        ldx     #0
        clc
        rtl
@Miss:
        lda     4,s
        cmp     #.loword(PointWideSplitReturn-1)
        beq     @MissSplit
        cmp     #.loword(WalkWideSplitReturn-1)
        bne     @Exact
@MissSplit:
        phy
        lda     z:w_denominator_high
        bmi     @MissSplitSlow
        lda     z:w_numerator_high
        jsr     PointWideFast4
        tay
        RW      a8
        lda     z:w_fraction
        cmp     z:w_lo+1
        bcc     @GoPublishStrict
        cmp     z:w_hi+1
        beq     @FastFullOverlap
        bcc     @FastFullOverlap
@GoPublishStrict:
        brl     @PublishStrict
@FastFullOverlap:
        RW      a16
        tya
@FastRemaining:
        jsr     PointWideFast4
        jsr     PointWideFast4
        sta     z:w_numerator_high
        ply
        lda     z:w_fraction
        jmp     .loword(PointWideFractionPublish)
@MissSplitSlow:
        ldx     #4
        lda     z:w_numerator_high
        POINT_WIDE_RESTORE_DIGITS @FirstFour
        tay
        RW      a8
        lda     z:w_fraction
        POINT_WIDE_TEST_PREFIX @PublishStrict, @FullOverlap
@FullOverlap:
        RW      a16
        tya
        ldx     #8
        POINT_WIDE_RESTORE_DIGITS @Remaining
        sta     z:w_numerator_high
        ply
        lda     z:w_fraction
        jmp     .loword(PointWideFractionPublish)
@PublishStrict:
        RW_assume a8i16
        RW      a16
        ply
        lda     z:w_fraction
        xba
        sta     z:w_fraction
        ora     #POINT_WIDE_PREFIX_TAG
        jmp     .loword(PointWideFractionPublish)

PointWideFast4:
        .repeat 4
        POINT_WIDE_FAST_DIGIT
        .endrepeat
        rts

.delmacro POINT_WIDE_RESTORE_DIGITS
.delmacro POINT_WIDE_FAST_DIGIT
.delmacro POINT_WIDE_TEST_PREFIX
.assert * - PointWideFractionLookup <= $200, error, "Wide fraction code exceeds the CPU tail"
.popseg
