.ifndef POINT_SHOT
  .ifdef ::PLAYABLE_E1M1_M7_LATCH_RESTORE
WALK_SHARED_INTERPOLATION = (::PLAYABLE_MAP_ID <> ::PLAYABLE_START_MAP_ID)
  .else
WALK_SHARED_INTERPOLATION = 0
  .endif
.endif
.if .defined(POINT_SHOT) .and ::WALK_SHARED_INTERPOLATION
WalkTraceInterpolate = ::WalkTraceInterpolate
        .assert ^WalkTraceImpact = ^WalkTraceInterpolate, lderror, "Shared interpolation crosses a bank"
        ; The shot skin path enters by fallthrough. The alias above only
        ; resolves direct calls from other tracing code.
        jmp     ::WalkTraceInterpolate
.else
WalkTraceInterpolate:
.ifdef ::PLAYABLE_E1M2_MOVER_GROUPS
        QC_YIELD_COORDINATE_STREAM
.endif
        lda     a:w_safe_t
        bne     @Interpolate
        ldx     #4
@Copy:
        lda     a:w_from,x
        sta     a:w_result,x
        dex
        dex
        bpl     @Copy
        sec
        rts
.if ::WALK_SHARED_INTERPOLATION
; At 0 < t <= 4096 write S = signed(t << 4) once. The high word of
; S * delta gives floor(t * delta / 4096) relative to from for t < 2048,
; or relative to to otherwise. The endpoint correction also works for a
; wrapped signed delta. VBlank restores the interrupted latch from w_mul_a.
@Interpolate:
  .ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        ; Keep the shared nonzero path in the same bank as the trace.
        jmp     @Scaled
.pushseg
.segment "BSP_QUAKEC_BYTECODE"
@Scaled:
        .assert ^@Scaled = ^WalkTraceInterpolate, lderror, "Interpolation crosses a bank"
  .endif
        .repeat 4
        asl
        .endrepeat
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        RW      a16
        ldy     #4
@Axis:
        lda     a:w_to,y
        sec
        sbc     a:w_from,y
        beq     @SameAxis
        ; Split delta into signed low and rounded high digits. Only bit
        ; 7 of the low digit is needed to round. V records high = +128.
        RW      a8
        sta     f:M7B
        asl
        xba
        adc     #0
        tax
        lda     f:MPYH
        sta     z:w_mul_high
        stz     z:w_mul_high+1
        bpl     :+
        dec     z:w_mul_high+1
:       txa
        beq     @Short
        lda     f:MPYM
        sta     z:w_mul_low+1
        txa
        sta     f:M7B
        bvc     @High
        ; Correct the PPU's signed -128 high digit by adding S << 16.
        RW      a16
        lda     z:w_mul_high
        clc
        adc     z:w_mul_a
        sta     z:w_mul_high
        RW      a8
@High:
        lda     f:MPYL
        clc
        adc     z:w_mul_low+1
        RW      a16
        lda     f:MPYM
        adc     z:w_mul_high
        bra     @Endpoint
@Short:
        rep     #$20                    ; Branch from the byte-wide digit path.
        lda     z:w_mul_high
@Endpoint:
        ldx     a:w_safe_t
        cpx     #2048
        bcc     @From
        clc
        adc     a:w_to,y
        bra     @StoreAxis
@SameAxis:
        clc
@From:
        adc     a:w_from,y
@StoreAxis:
        sta     a:w_result,y
        dey
        dey
        bpl     @Axis
        sec
        rts
  .ifdef PLAYABLE_E1M1_TRACE_LAYOUT
.popseg
  .endif
.else
@Interpolate:
        ldy     #4
@Axis:
        lda     a:w_to,y
        sec
        sbc     a:w_from,y
.ifdef QC_QUEUED_INPUT
        beq     @SameAxis
        ; The short signed delta usually fits one PPU product.
        tax
        lda     a:w_safe_t
.else
        ldx     a:w_safe_t
.endif
        jsr     WalkMultiply
        jsr     WalkProductQ12
        clc
        adc     a:w_from,y
.ifdef QC_QUEUED_INPUT
        bra     @StoreAxis
@SameAxis:
        lda     a:w_from,y
@StoreAxis:
.endif
        sta     a:w_result,y
        dey
        dey
        bpl     @Axis
        sec
        rts
.endif
.endif
