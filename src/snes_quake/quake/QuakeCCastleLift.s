; The lift has a center trigger, not a one-shot target. Its phase is
; 0 bottom, 1 rising, 2 waiting at the top, 3 descending.
QC_LIFT_SLOT = QC_CASTLE_LIFT * 2

QCCastleLift:
        lda     a:.loword(qc_lift_phase)
        lsr
        bcs     @Move
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        beq     @Wait
        bmi     @Wait
        ldx     #(QCCastleLiftCenter-QCE1M2GroupBounds)
        jsr     QCE1M2Touches
        bcc     @Wait
        lda     a:.loword(qc_lift_phase)
        bne     @Occupied
        lda     #1
        jsr     QCCastleLiftStart
        bra     @Move
@Occupied:
        lda     #QC_LIFT_OCCUPIED
        sta     a:.loword(qc_lift_wait)
@Wait:
        lda     a:.loword(qc_lift_phase)
        beq     @Idle
        dec     a:.loword(qc_lift_wait)
        bne     @Idle
        lda     #3
        jmp     QCCastleLiftStart
@Idle:  rts

@Move:
        ; A 150-unit/s stroke advances exactly 75 Q5 units per tick. Keep
        ; the half Q4 unit through a reversal. Only publish rounded planes.
        ldx     #QC_LIFT_SLOT
        stx     a:qc_castle_slot
        lda     a:.loword(qc_lift_height_q5)
        ldy     a:.loword(qc_lift_phase)
        cpy     #1
        bne     @Lower
        clc
        adc     #QC_LIFT_STEP_Q5
        cmp     #(-2*QC_LIFT_BOTTOM_Q4)
        bcc     @Try
        lda     #(-2*QC_LIFT_BOTTOM_Q4)
        bra     @Try
@Lower:
        sec
        sbc     #QC_LIFT_STEP_Q5
        bcs     @Try
        lda     #0
@Try:
        sta     a:qc_castle_time
        lsr
        bcc     :+
        inc                             ; half ties to the even Q4 sample
        and     #$fffe
:       clc
        adc     #.loword(QC_LIFT_BOTTOM_Q4)
        sta     a:qc_castle_next
        sec
        sbc     a:qc_e1m2_mover_q4,x
        sta     a:qc_castle_delta
        jsr     QCCastleVector
        jsr     QCCastlePush
        ldx     #QC_LIFT_SLOT
        bcc     @Commit
        ; plat_crush rolls back the pusher and rider before reversing.
        jsr     QCCastleDamage
        lda     a:.loword(qc_lift_phase)
        eor     #2
        bra     QCCastleLiftStart
@Commit:
        lda     a:qc_castle_time
        sta     a:.loword(qc_lift_height_q5)
        lda     a:qc_castle_next
        jsr     QCCastleStore
        inc     a:qc_exit_updated
        inc     a:qc_exit_ages,x
        lda     a:qc_castle_next
        clc
        adc     #(31-QC_LIFT_BOTTOM_Q4)
.repeat 6
        lsr
.endrepeat
        jsr     QCCastlePose
        lda     a:qc_castle_next
        bne     @CheckBottom
        lda     #QC_LIFT_WAIT
        sta     a:.loword(qc_lift_wait)
        lda     #2
        bra     @Stop
@CheckBottom:
        cmp     #.loword(QC_LIFT_BOTTOM_Q4)
        bne     @Return
        lda     #0
@Stop:
        sta     a:.loword(qc_lift_phase)
        stz     a:qc_exit_ages+QC_LIFT_SLOT
        lda     #62
        jsl     GameplayPlayTrackLong
@Return:
        rts

QCCastleLiftStart:
        sta     a:.loword(qc_lift_phase)
        stz     a:qc_exit_ages+QC_LIFT_SLOT
        lda     #61
        jsl     GameplayPlayTrackLong
        rts
