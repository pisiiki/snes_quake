; Length and unit vector for stock range, infront, FireBullets and blood
; effects. Scale all components together before squaring to fit 32 bits.
GruntLength:
        jsr     GruntVectorLength
        lda     a:gr_root
        ldx     a:gr_length_shift
        beq     @Return
@Scale:
        asl
        bmi     @Saturate
        dex
        bne     @Scale
@Return:
        sta     a:qcg+2
        rts
@Saturate:
        lda     #$7fff
        bra     @Return

GruntNormalize:
        jsr     GruntVectorLength
.if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(PLAYABLE_E1M2_OBLIQUE_OPT)) && .defined(PLAYABLE_MAP_ID)
        lda     a:gr_root
        beq     @ZeroVec
        sta     z:w_denominator
        cmp     #256
        bcs     @WideRoot
        jsl     GruntNormalizeByteRoot
        rts
@WideRoot:
        ldx     #0
@Axis:
        lda     a:gr_vector,x
        beq     @Store
        jsl     GruntRoundedQ6
        ; GruntRoundedQ6 preserves X and returns nonnegative Q6 in A.
        bit     a:qcg+8,x
        bpl     @Store
        eor     #$ffff
        inc
@Store:
        sta     a:qcg+2,x
        inx
        inx
        cpx     #6
        bcc     @Axis
        rts
@ZeroVec:
        stz     a:qcg+2
        stz     a:qcg+4
        stz     a:qcg+6
        rts
.else
        stz     a:gr_math_axis
        lda     a:gr_root
        sta     z:w_denominator
        stz     z:w_denominator_high
@Axis:
        ldy     a:gr_math_axis
        lda     a:gr_root
        beq     @Store
        lda     a:gr_vector,y
        sta     z:w_numerator
        stz     z:w_numerator_high
@DivideBegin:
        jsr     ShotHull::WalkFraction
        clc
        adc     #32
        .repeat 6
        lsr
        .endrepeat
@DivideEnd:
        ldy     a:gr_math_axis
        pha
        lda     a:qcg+8,y
        bpl     @Positive
        pla
        jsr     QCNegate
        bra     @Store
@Positive:
        pla
@Store:
        sta     a:qcg+2,y
        iny
        iny
        sty     a:gr_math_axis
        cpy     #6
        bcc     @Axis
        rts
.endif

.if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(PLAYABLE_E1M2_OBLIQUE_OPT)) && .defined(PLAYABLE_MAP_ID)
.pushseg
.segment "BSP_CPU_WALK_RUN"
GruntRoundedQ6:
        RW_assume a16i16
        ; A and Z still reflect the numerator loaded by GruntNormalize.
        beq     @Done
        cmp     z:w_denominator
        bcc     @Divide
        lda     #64
@Done:
        clv                             ; The legacy rounding ADC cleared V.
        rtl
@Divide:
        ; The fitted vector has n <= d <= $3fff. Six restoring digits give
        ; floor(64*n/d). The exact remainder decides the old Q12 half-up bit.
        stz     z:w_fraction
        ldy     #2
@Digits:
        .repeat 3
        asl
        cmp     z:w_denominator
        bcc     :+
        sbc     z:w_denominator
:       rol     z:w_fraction
        .endrepeat
        dey
        bne     @Digits
        asl
        cmp     z:w_denominator
        lda     z:w_fraction
        adc     #0
        rtl

; Exact overlapped hardware WRDIV normalize for 1 <= gr_root <= 255.
; Computes floor((64 * |v_i| + floor(d/2)) / d) for all three axes with zero
; wait-loop NOPs (every WRDIVB->RDDIVL window exceeds 16 FastROM cycles).
GruntNormalizeByteRoot:
        RW_assume a16i16
        lsr
        sta     z:w_fraction
        lda     a:gr_vector
        xba
        lsr
        lsr
        clc
        adc     z:w_fraction
        sta     f:WRDIVL
        RW      a8
        lda     z:w_denominator
        sta     f:WRDIVB
        RW      a16
        lda     a:gr_vector+2
        xba
        lsr
        lsr
        clc
        adc     z:w_fraction
        tax
        lda     f:RDDIVL
        tay
        txa
        sta     f:WRDIVL
        RW      a8
        lda     z:w_denominator
        sta     f:WRDIVB
        RW      a16
        tya
        bit     a:qcg+8
        bpl     :+
        eor     #$ffff
        inc
:       sta     a:qcg+2
        lda     a:gr_vector+4
        xba
        lsr
        lsr
        clc
        adc     z:w_fraction
        tax
        lda     f:RDDIVL
        tay
        txa
        sta     f:WRDIVL
        RW      a8
        lda     z:w_denominator
        sta     f:WRDIVB
        RW      a16
        tya
        bit     a:qcg+10
        bpl     :+
        eor     #$ffff
        inc
:       sta     a:qcg+4
        lda     f:RDDIVL
        bit     a:qcg+12
        bpl     :+
        eor     #$ffff
        inc
:       sta     a:qcg+6
        rtl
.popseg
.endif

GruntVectorLength:
.ifdef PLAYABLE_E1M1_LINKED_RANGE_SQUARED
        jsr     GruntFitAndSquareVector
        jmp     GruntVectorRoot
GruntFitAndSquareVector:
.endif
        ldx     #4
        stz     a:gr_length_shift
@Abs:
        lda     a:qcg+8,x
        bpl     :+
        eor     #$ffff
        inc
:       sta     a:gr_vector,x
        dex
        dex
        bpl     @Abs
@Fit:
        lda     a:gr_vector
        ora     a:gr_vector+2
        ora     a:gr_vector+4
        cmp     #$2000
.ifdef PLAYABLE_E1M1_LINKED_RANGE_SQUARED
  .if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(PLAYABLE_E1M2_OBLIQUE_OPT)) && .defined(PLAYABLE_MAP_ID)
        bcc     GruntVectorSquaresFitted
  .else
        bcc     GruntVectorSquares
  .endif
.else
        bcc     GruntVectorSum
.endif
        lsr     a:gr_vector
        lsr     a:gr_vector+2
        lsr     a:gr_vector+4
        inc     a:gr_length_shift
        bra     @Fit
GruntVectorSum:
.ifdef PLAYABLE_E1M1_LINKED_RANGE_SQUARED
        jsr     GruntVectorSquares
        jmp     GruntVectorRoot
GruntVectorSquaresFitted:
  .if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(PLAYABLE_E1M2_OBLIQUE_OPT)) && .defined(PLAYABLE_MAP_ID)
        jsl     GruntSquareAllThreeFitted
        rts
  .endif
GruntVectorSquares:
.endif
.if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(PLAYABLE_E1M2_OBLIQUE_OPT)) && .defined(PLAYABLE_MAP_ID)
        jsl     GruntSquareAllThree
        bcc     @SquaresDone
.endif
        stz     a:gr_sum_lo
        stz     a:gr_sum_hi
        ldy     #4
@Square:
        lda     a:gr_vector,y
        tax
        jsr     WalkMultiply
        lda     z:w_mul_low
        clc
        adc     a:gr_sum_lo
        sta     a:gr_sum_lo
        lda     z:w_mul_high
        adc     a:gr_sum_hi
        sta     a:gr_sum_hi
@NextSquare:
        dey
        dey
        bpl     @Square
@SquaresDone:
.ifdef PLAYABLE_E1M1_LINKED_RANGE_SQUARED
        rts

GruntRangeSquareSum:
        jsr     GruntFitAndSquareVector
        lda     a:gr_length_shift
        ; A fitted shift implies a component of at least $2000 in the
        ; original units. Every linked range threshold is below this.
        cmp     #1
        rtl
GruntVectorRoot:
.endif
        ; The old fourteen trial bits capped the root at $3fff.
        lda     a:gr_sum_hi
.if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(PLAYABLE_E1M2_OBLIQUE_OPT)) && .defined(PLAYABLE_MAP_ID)
        bne     :+
        jsl     GruntRoot16Fast
        jmp     @RootDone
:
.endif
        cmp     #$1000
        bcc     @RootSetup
        lda     #$3fff
        jmp     @RootDone
@RootSetup:
.if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(PLAYABLE_E1M2_OBLIQUE_OPT)) && .defined(PLAYABLE_MAP_ID)
        cmp     #$0400
        bcs     @SeedPrefix
        asl
        asl
        jsl     GruntSeedRoot
        bra     @RootLow
@SeedPrefix:
        clc
        jsl     GruntSeedRoot
.else
        ; The upper twelve bits contain six digits. The lower word feeds
        ; the next eight, with the same partial root and remainder.
        .repeat 4
        asl
        .endrepeat
        sta     z:w_mul_high
        ldx     #6
        ldy     #0
        tya
.endif
.if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(PLAYABLE_E1M2_OBLIQUE_OPT)) && .defined(PLAYABLE_MAP_ID)
.macro GRUNT_ROOT_STEP
        asl     z:w_mul_high
        rol
        asl     z:w_mul_high
        rol
        tax
        tya
        asl
        tay
        asl
        inc
        sta     z:w_mul_b
        txa
        cmp     z:w_mul_b
        bcc     :+
        sbc     z:w_mul_b
        iny
:
.endmacro
@SeedReady:
        GRUNT_ROOT_STEP
@RootLow:
        pha
        lda     a:gr_sum_lo
        sta     z:w_mul_high
        pla
        .repeat 8
        GRUNT_ROOT_STEP
        .endrepeat
        tya
@RootDone:
        sta     a:gr_root
        ora     #1                     ; Keep the last legacy trial value.
        sta     a:gr_trial
        tax
        ldy     #$fffe
        stz     a:gr_bit
        lda     #0
        sec
        rts
.else
@SeedReady:
        jsr     @RootDigits
@RootLow:
        pha
        lda     a:gr_sum_lo
        sta     z:w_mul_high
        pla
        ldx     #8
        jsr     @RootDigits
        tya
@RootDone:
        sta     a:gr_root
        ora     #1                     ; Keep the last legacy trial value.
        sta     a:gr_trial
        tax
        ldy     #$fffe
        stz     a:gr_bit
        lda     #0
        sec
        rts
@RootDigits:
        ; A holds the remainder and Y the partial root. Before the last
        ; digit, root <= 8191, so 4*remainder+3 <= 65531 fits a word.
        asl     z:w_mul_high
        rol
        asl     z:w_mul_high
        rol
        sta     z:w_mul_a
        tya
        asl
        tay
        asl
        inc
        sta     z:w_mul_b
        lda     z:w_mul_a
        sec
        sbc     z:w_mul_b
        bcs     @RootAccept
        adc     z:w_mul_b              ; Restore the remainder with carry clear.
        bra     @RootNext
@RootAccept:
        iny
@RootNext:
        dex
        bne     @RootDigits
        rts
.endif

.if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(PLAYABLE_E1M2_OBLIQUE_OPT)) && .defined(PLAYABLE_MAP_ID)
.pushseg
.if ::PLAYABLE_MAP_ID = ::PLAYABLE_E1M1_MAP_ID
.segment "BSP_CPU_FOOTING_LOOKUP"
.elseif ::PLAYABLE_MAP_ID = ::PLAYABLE_E1M2_MAP_ID
.segment "BSP_CPU_WALK_RUN"
.else
.segment "BSP_CPU_WALK_RESUME"
.endif
GruntSeedRoot:
        RW_assume a16i16
        ; Keep high-word bits 1:0 as the final high digit. The next
        ; sixteen bits are loaded separately by the restoring loop.
        ror
        ror
        tax
        ror
        sta     z:w_mul_high
        txa
        and     #7
        sta     z:w_mul_a
        txa
        .repeat 3
        lsr
        .endrepeat
        and     #$007f
        tax
        ; Each byte holds the root at the end of an eight-value group
        ; and the distance in groups back to the square of that root.
        lda     f:GruntRootPrefix,x
        tax
        and     #31
        tay
        txa
        and     #$00e0
        lsr
        lsr
        ora     z:w_mul_a
        sta     z:w_mul_a
        tya
        and     #3
        tax
        lda     z:w_mul_a
        RW      a8
        sec
        sbc     f:GruntRootSquareModulo,x
        bpl     @Ready
@ReduceRoot:
        ; The first group can cross two squares. All later groups cross
        ; at most one. Subtracting a smaller square adds 2*newRoot+1.
        sta     z:w_mul_a
        dey
        tya
        asl
        inc
        adc     z:w_mul_a
        bmi     @ReduceRoot
@Ready:
        ; The remainder is in [0, 62], with its upper byte still zero.
        RW      a16
        ldx     #1
        rtl

.if ::PLAYABLE_MAP_ID = ::PLAYABLE_E1M1_MAP_ID
.segment "BSP_CPU_WALK_RESUME"
.endif
GruntRootPrefix:
        .repeat 128, Group
          .repeat 32, Root
            .if Root*Root <= Group*8+7 .and (Root+1)*(Root+1) > Group*8+7
              .byte Root | ((Group - (Root*Root / 8)) << 5)
            .endif
          .endrepeat
        .endrepeat
GruntRootSquareModulo:
        .byte 0, 1, 4, 1
.assert GruntRootSquareModulo-GruntRootPrefix = 128, error, "Root prefix must contain 128 groups"

.if (::PLAYABLE_MAP_ID = ::PLAYABLE_E1M1_MAP_ID) || (::PLAYABLE_MAP_ID = ::PLAYABLE_E1M2_MAP_ID)
.segment "BSP_CPU_WALK_RUN"
.else
.segment "BSP_CPU_FOOTING_LOOKUP"
.endif
GruntSquareTable256:
        .repeat 256, I
        .word   I * I
        .endrepeat
GruntSqrtHi256:
        .repeat 256, H
          .scope
            T = H * 256 + 255
            R0 = ((128 * 128 <= T) * 128)
            R1 = R0 + (((R0 + 64) * (R0 + 64) <= T) * 64)
            R2 = R1 + (((R1 + 32) * (R1 + 32) <= T) * 32)
            R3 = R2 + (((R2 + 16) * (R2 + 16) <= T) * 16)
            R4 = R3 + (((R3 + 8) * (R3 + 8) <= T) * 8)
            R5 = R4 + (((R4 + 4) * (R4 + 4) <= T) * 4)
            R6 = R5 + (((R5 + 2) * (R5 + 2) <= T) * 2)
            R7 = R6 + (((R6 + 1) * (R6 + 1) <= T) * 1)
            .byte R7
          .endscope
        .endrepeat
; Exact integer square root for 16-bit gr_sum_lo (when gr_sum_hi == 0) using
; GruntSqrtHi256 upper bound and existing GruntSquareTable256 (0..2 steps for sum >= 4096).
GruntRoot16Fast:
        RW_assume a16i16
        lda     a:gr_sum_lo
        beq     @Done
        sta     z:w_mul_a
        xba
        and     #$00ff
        tax
        lda     f:GruntSqrtHi256,x
        and     #$00ff
        asl
        tax
@Step:
        lda     f:GruntSquareTable256,x
        cmp     z:w_mul_a
        beq     @Found
        bcc     @Found
        dex
        dex
        bra     @Step
@Found:
        txa
        lsr
@Done:
        rtl
; Square all three nonnegative gr_vector components (< $2000) via table + single
; positive 2*h*l PPU product (h < 32 -> 2*h <= 62, zero sign extension, zero PPU
; work for v < 256). Returns C=0 on completion, C=1 to request the wide fallback.
GruntSquareAllThree:
        RW_assume a16i16
        lda     a:gr_vector
        ora     a:gr_vector+2
        ora     a:gr_vector+4
        cmp     #$2000
        bcc     GruntSquareAllThreeFitted
        sec
        rtl
.macro GRUNT_SQUARE_AXIS off
        .local @ByteSquare, @ZeroLow, @Done
        lda     a:gr_vector+off
        beq     @Done
        cmp     #256
        bcc     @ByteSquare
        tay                             ; Y = v = 256*h + l (1 <= h <= 31)
        and     #$00ff                  ; A = l (0..255)
        beq     @ZeroLow
        sta     z:w_mul_a               ; High byte is 0; VBlank restores M7A from here.
        asl
        tax                             ; X = 2*l
        lda     f:GruntSquareTable256,x ; A = l^2
        clc
        adc     z:w_mul_low
        sta     z:w_mul_low
        bcc     :+
        inc     z:w_mul_high
:       tya
        xba
        and     #$00ff
        asl
        tax                             ; X = 2*h (2..62)
        lda     f:GruntSquareTable256,x ; A = h^2
        clc
        adc     z:w_mul_high
        sta     z:w_mul_high
        RW      a8
        lda     z:w_mul_a
        sta     f:M7A
        lda     #0
        sta     f:M7A
        txa
        sta     f:M7B                   ; M7B = 2*h (positive signed byte <= 62)
        RW      a16
        lda     f:MPYL                  ; Exact 2*h*l (0..15810)
        clc
        adc     z:w_mul_low+1
        sta     z:w_mul_low+1
        bcc     @Done
        lda     z:w_mul_high
        adc     #$00ff                  ; C=1 -> +$0100 carry into byte 3
        sta     z:w_mul_high
        bra     @Done
@ZeroLow:
        tya
        xba
        asl
        tax
        lda     f:GruntSquareTable256,x ; A = h^2
        clc
        adc     z:w_mul_high
        sta     z:w_mul_high
        bra     @Done
@ByteSquare:
        asl
        tax
        lda     f:GruntSquareTable256,x ; A = v^2 (1..65025)
        clc
        adc     z:w_mul_low
        sta     z:w_mul_low
        bcc     @Done
        inc     z:w_mul_high
@Done:
.endmacro

GruntSquareAllThreeFitted:
        RW_assume a16i16
        stz     z:w_mul_low
        stz     z:w_mul_high
        GRUNT_SQUARE_AXIS 0
        GRUNT_SQUARE_AXIS 2
        GRUNT_SQUARE_AXIS 4
        lda     z:w_mul_low
        sta     a:gr_sum_lo
        lda     z:w_mul_high
        sta     a:gr_sum_hi
        clc
        rtl
.assert gr_sum_hi = gr_sum_lo+2, error, "Squared sum words must be contiguous"
.assert w_mul_high = w_mul_low+2, error, "DP multiply words must be contiguous"
.popseg
.endif

GruntVectorYaw:
        lda     a:qcg+8
        ora     a:qcg+10
        beq     @Return
        lda     a:qcg+8
        jsr     QCAbs
        sta     z:w_denominator
        lda     a:qcg+10
        jsr     QCAbs
        sta     z:w_numerator
        cmp     z:w_denominator
        bcc     @Divide
        ldx     z:w_denominator
        sta     z:w_denominator
        stx     z:w_numerator
        lda     #1
        bra     @Flag
@Divide:
        lda     #0
@Flag:
        pha
        stz     z:w_numerator_high
        stz     z:w_denominator_high
        jsr     ShotHull::WalkFraction
        clc
        adc     #32
        .repeat 5
        lsr
        .endrepeat
        and     #$fffe
        tax
        pla
        beq     @Shallow
        lda     #90*64
        sec
        sbc     f:GruntAtan,x
        bra     @Quadrant
@Shallow:
        lda     f:GruntAtan,x
@Quadrant:
        ldx     a:qcg+8
        bpl     @Half
        sta     a:gr_trial
        lda     #180*64
        sec
        sbc     a:gr_trial
@Half:
        ldx     a:qcg+10
        bpl     @Return
        beq     @Return
        cmp     #0
        beq     @Return
        sta     a:gr_trial
        lda     #360*64
        sec
        sbc     a:gr_trial
@Return:
        sta     a:qcg+2
        rts

GruntChangeYaw:
        GRUNT_FIELD lda, QC_FIELD_IDEAL_YAW
GruntChangeYawKnown:
        ; A is ideal yaw. Keep self in Y through the sweep entry.
        sec
        sbc     a:qce+QC_FIELD_ANGLES+2,y
        bmi     @Left
        cmp     #180*64+1
        bcc     @Clamp
        sbc     #360*64
        bra     @Clamp
@Left:
        cmp     #.loword(-180*64)
        bcs     @Clamp
        clc
        adc     #360*64
@Clamp:
        cmp     #0                      ; The wrap comparisons left their own sign.
        bmi     @ClampLeft
        cmp     a:qce+QC_FIELD_YAW_SPEED,y
        bcc     @Turn
        lda     a:qce+QC_FIELD_YAW_SPEED,y
        bra     @Turn
@ClampLeft:
        pha
        lda     a:qce+QC_FIELD_YAW_SPEED,y
        eor     #$ffff
        inc
        sta     a:gr_trial
        pla
        cmp     a:gr_trial
        bcs     @Turn
        lda     a:gr_trial
@Turn:
        clc
        adc     a:qce+QC_FIELD_ANGLES+2,y
        bpl     :+
        clc
        adc     #360*64
        bra     @Save
:       cmp     #360*64
        bcc     @Save
        sbc     #360*64
@Save:
        sta     a:qce+QC_FIELD_ANGLES+2,y
        rts

QCOpDot:
.ifdef PLAYABLE_E1M1_LAZY_QC_OPERANDS
        jsr     QCReadOperands
.endif
        stz     a:gr_sum_lo
        .repeat 3, I
        ldx     z:qc_a
        lda     a:qcg+2*I,x
        pha
        ldx     z:qc_b
        lda     a:qcg+2*I,x
        sta     z:qc_rhs
        pla
        jsr     QCMulRound
        clc
        adc     a:gr_sum_lo
        sta     a:gr_sum_lo
        .endrepeat
        jmp     QCStoreResult

        .pushseg
.ifdef QC_E1M2_MOTION
        ; Long reads leave the castle VM bank free for dispatch and bytecode.
        .segment "BSP_QUAKEC_MOVER_PATHS"
.endif
GruntAtan:
        .incbin "Data/QuakeBSPGruntAtan.bin"
        .popseg
