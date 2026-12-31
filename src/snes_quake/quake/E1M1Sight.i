; E1M1 Q3 static contacts. The generator proves the ray prefix and the
; first solid leaf, including all mover travel. Only unbounded rays arrive.
; On a miss the caller reconstructs w_result and starts the ordinary trace.
.pushseg
.segment "BSP_CPU_QUAKEC_AI_BLOCKS"
.macro E1M1_SIGHT_BOX name
        .repeat 3, Axis
        .word .ident(.sprintf("E1M1_SIGHT_%s_%c_LO", name, 'X'+Axis))
        .word .ident(.sprintf("E1M1_SIGHT_%s_%c_SPAN", name, 'X'+Axis))
        .endrepeat
.endmacro
SightBoxes:
        E1M1_SIGHT_BOX "EAST_FROM"
        E1M1_SIGHT_BOX "EAST_HIT"
        E1M1_SIGHT_BOX "NORTH_FROM"
        E1M1_SIGHT_BOX "NORTH_HIT"
        E1M1_SIGHT_BOX "BEVEL_FROM"
        E1M1_SIGHT_BOX "BEVEL_HIT"
.delmacro E1M1_SIGHT_BOX
.popseg

TryE1M1SightContact:
        RW_assume a16i16
        ldx     #0
        lda     a:w_from
        bpl     @Origin
        ldx     #24
        cmp     #E1M1_SIGHT_NORTH_FROM_X_LO
        bcs     @Origin
        ldx     #48
@Origin:
        .repeat 3, I
        lda     a:w_from+2*I
        sec
        sbc     f:SightBoxes+4*I,x
        cmp     f:SightBoxes+4*I+2,x
        bcs     @Outside
        .endrepeat
        bra     @Inside
@Outside:
        clc
        rts
@Inside:
        txy
        ldx     #4
@Delta:
        lda     a:w_to,x
        sec
        sbc     a:w_from,x
        bvs     @Miss
        clc
        adc     #8192
        cmp     #16385
        bcs     @Miss
        dex
        dex
        bpl     @Delta
        cpy     #48
        beq     @Bevel
        cpy     #0
        bne     @North
        lda     #E1M1_SIGHT_EAST_REF
        sta     a:w_enter
        lda     a:w_from
        sec
        sbc     #E1M1_SIGHT_EAST_HIT_X_LO
        sta     z:w_numerator
        lda     a:w_from
        sec
        sbc     a:w_to
        bra     @Divide
@North:
        lda     #E1M1_SIGHT_NORTH_REF
        sta     a:w_enter
        lda     a:w_from+2
        sec
        sbc     #E1M1_SIGHT_NORTH_HIT_Y_LO
        sta     z:w_numerator
        lda     a:w_from+2
        sec
        sbc     a:w_to+2
@Divide:
        cmp     #8001
        bcs     @Miss
        cmp     #256
        bcc     @Miss
        cmp     z:w_numerator
        bcc     @Miss
        beq     @Miss
        sta     z:w_denominator
        jsl     PointFractionRecipDivide
        lda     z:w_fraction
        jmp     SightContact
@Miss:
        clc
        rts
@Bevel:
        lda     #E1M1_SIGHT_BEVEL_REF
        sta     z:w_plane
        jsr     WalkLoadPlane
        jsr     WalkStartObliqueDistance
        lda     z:w_eval
        sta     z:w_numerator
        lda     z:w_eval_high
        sta     z:w_numerator_high
        jsr     WalkObliqueEndDistance
        lda     z:w_eval_high
        bpl     @Miss
        lda     z:w_numerator
        sec
        sbc     z:w_eval
        sta     z:w_denominator
        lda     z:w_numerator_high
        sbc     z:w_eval_high
        sta     z:w_denominator_high
        lda     #E1M1_SIGHT_BEVEL_REF
        sta     a:w_enter
        jsr     WalkFraction
        ldy     #48
        jmp     SightContact

.pushseg
.segment "BSP_QUAKEC_BYTECODE"
SightContact:
        .assert ^SightContact = ^TryE1M1SightContact, lderror, "Sight contact crosses a bank"
        sta     z:w_lo
        lda     #$fffe
        sta     z:w_node
        phy
        jsr     WalkTraceImpact
        plx
        .repeat 3, I
        lda     a:w_result+2*I
        sec
        sbc     f:SightBoxes+12+4*I,x
        cmp     f:SightBoxes+14+4*I,x
        bcs     @Reject
        .endrepeat
        sec
        rts
@Reject:
        lda     #WALK_T_ONE
        sta     a:w_safe_t
        clc
        rts
.popseg
