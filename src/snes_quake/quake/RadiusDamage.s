; findradius builds the original reversed edict chain. Each map has
; one explosion class, with a stock search of damage + 40 world units.
.ifdef QC_EXPLOBOX
QC_RADIUS_SOURCE = QC_EXPLOBOX
QC_RADIUS_UNITS = 200
.else
QC_RADIUS_SOURCE = QC_GRUNT_DROP
QC_RADIUS_UNITS = 80
.endif

QCFindRadius:
        RW_assume a16i16
        lda     a:qcg+14
        cmp     #QC_RADIUS_UNITS*64
        beq     :+
        jmp     QuakeCTrap
:       stz     a:qcg+2
        ldx     #0
@Next:
        phx
        lda     f:QCRadiusEdicts,x
        tax
        lda     a:qce+QC_FIELD_SOLID,x
        bne     :+
        jmp     @Skip
:       phx
        .repeat 3, Axis
        lda     a:qce+QC_FIELD_MINS+Axis*2,x
        clc
        adc     a:qce+QC_FIELD_MAXS+Axis*2,x
        cmp     #$8000
        ror
        clc
        adc     a:qce+QC_FIELD_ORIGIN+Axis*2,x
        sec
        sbc     a:qcg+8+Axis*2
        jsr     QCAbs
        cmp     #QC_RADIUS_UNITS*8+1
        bcs     @Outside
        sta     a:gr_vector+Axis*2
        .endrepeat
        jsr     GruntVectorSum
        lda     a:gr_sum_hi
        cmp     #.hiword(QC_RADIUS_UNITS*8*QC_RADIUS_UNITS*8)
        bcc     @Link
        bne     @Outside
        lda     a:gr_sum_lo
        cmp     #.loword(QC_RADIUS_UNITS*8*QC_RADIUS_UNITS*8)+1
        bcs     @Outside
@Link:  plx
        lda     a:qcg+2
        sta     a:qce+QC_FIELD_CHAIN,x
        stx     a:qcg+2
        bra     @Skip
@Outside:
        plx
@Skip:  plx
        inx
        inx
        cpx     #QC_RADIUS_COUNT*2
        bcs     :+
        jmp     @Next
:       rts
QCRadiusEdicts:
        .repeat QC_RADIUS_COUNT, I
        .word   .ident(.sprintf("QC_RADIUS_EDICT_%d", I))
        .endrepeat

; Only vectors from the radius query reach this vlen. Scaling before the
; square preserves fractional damage without overflowing the 32-bit sum.
QCRadiusLength:
        ldx     #4
@Axis:  lda     a:qcg+8,x
        jsr     QCAbs
        asl
        asl
        asl
        sta     a:gr_vector,x
        dex
        dex
        bpl     @Axis
        jsr     GruntVectorSum
        lda     a:gr_root
        sta     a:qcg+2
        rts
