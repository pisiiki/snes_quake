; Only the trigger is shared. Each leaf can reverse independently when
; obstructed. Phase 0 closed, 1 opening, 2 waiting, 3 closing.
QC_AUTO = QC_CASTLE_AUTO_FIRST*2
qc_auto_phase = .loword(qc_castle_doors) - QC_AUTO
qc_auto_wait = qc_auto_phase + 4
qc_auto_repeat = .loword(qc_castle_doors) + 8
qc_elsewhere_repeat = qc_auto_repeat + 2
qc_silver_repeat = qc_auto_repeat + 4

QCCastleDoors:
.repeat 3, I
        lda     a:qc_auto_repeat+2*I
        beq     :+
        dec     a:qc_auto_repeat+2*I
:
.endrepeat
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        beq     @Advance
        bmi     @Advance
        lda     a:qc_auto_repeat
        bne     @CheckHints
        ldx     #(QCCastleAutomatic-QCE1M2GroupBounds)
        jsr     QCE1M2Touches
        bcc     @CheckHints
        lda     #QC_CASTLE_AUTO_REPEAT
        sta     a:qc_auto_repeat
        ldx     #QC_AUTO
@Touch:
        lda     a:qc_auto_phase,x
        cmp     #2
        bne     :+
        lda     #QC_CASTLE_AUTO_WAIT
        sta     a:qc_auto_wait,x
        bra     @Next
:       cmp     #1
        beq     @Next
        lda     #1
        jsr     QCCastleAutoStart
@Next:
        inx
        inx
        cpx     #QC_AUTO+4
        bcc     @Touch
        bra     @Advance
@CheckHints:
        lda     f:quakec_e1m2_key
        bne     @Advance
        jsr     QCCastleLocked
@Advance:
        ldx     #QC_AUTO
        jsr     QCCastleLeaf
        ldx     #QC_AUTO+2
QCCastleLeaf:
        lda     a:qc_auto_phase,x
        beq     @Return
        cmp     #2
        bne     @Moving
        dec     a:qc_auto_wait,x
        bne     @Return
        lda     #3
        jmp     QCCastleAutoStart
@Return:
        rts
@Moving:
        stx     a:qc_castle_slot
        ; Integrate the current magnitude and clamp only the last step.
        lda     a:qc_e1m2_mover_q4,x
        bpl     :+
        eor     #$ffff
        inc
:       ldy     a:qc_auto_phase,x
        cpy     #1
        bne     @Closing
        clc
        adc     #25                     ; 100 units/s at 64 Hz in Q4
        cmp     #896
        bcc     @Position
        lda     #896
        bra     @Position
@Closing:
        sec
        sbc     #25
        bcs     @Position
        lda     #0
@Position:
        pha
        cpx     #QC_AUTO
        beq     :+
        eor     #$ffff
        inc
:       sta     a:qc_castle_next
        sec
        sbc     a:qc_e1m2_mover_q4,x
        sta     a:qc_castle_delta
        jsr     QCCastleVector
        beq     @Store
        jsr     QCCastlePush
        ldx     a:qc_castle_slot
        bcc     @Store
        pla
        jsr     QCCastleDamage
        ldx     a:qc_castle_slot
        lda     a:qc_auto_phase,x
        eor     #2
        bra     QCCastleAutoStart
@Store:
        lda     a:qc_castle_next
        jsr     QCCastleStore
        inc     a:qc_exit_updated
        inc     a:qc_exit_ages,x
        pla
        pha
        clc
        adc     #31                     ; nearest four units, ties toward rest
.repeat 6
        lsr
.endrepeat
        jsr     QCCastlePose
        pla
        beq     @Stop
        cmp     #896
        bne     @ReturnMoving
        lda     #QC_CASTLE_AUTO_WAIT
        sta     a:qc_auto_wait,x
        lda     #2
@Stop:
        sta     a:qc_auto_phase,x
        stz     a:qc_exit_ages,x
        lda     #43
        bra     QCCastleAutoSound
@ReturnMoving:
        rts

QCCastleAutoStart:
        sta     a:qc_auto_phase,x
        stz     a:qc_exit_ages,x
        lda     #42
QCCastleAutoSound:
        cpx     #QC_AUTO                ; second leaf has misc/null.wav
        bne     :+
        phx
        jsl     GameplayPlayTrackLong
        plx
:       rts

QCCastleLocked:
        lda     a:qc_elsewhere_repeat
        bne     @Silver
        ldx     #(QCCastleShortcut-QCE1M2GroupBounds)
        jsr     QCE1M2Touches
        bcc     @Silver
        lda     #QC_HUB_WARNING_Q6
        sta     a:qc_elsewhere_repeat
        lda     #QC_CASTLE_DOOR_GATE
        jsr     @Message
        inc     a:.loword(quakec_sounds)
        lda     #10
        jmp     GameplayPlaySound
@Silver:
        lda     a:qc_silver_repeat
        bne     @Done
        ldx     #QC_E1M2_SILVER_GROUP*12
        jsr     QCE1M2Touches
        bcc     @Done
        lda     #QC_HUB_WARNING_Q6
        sta     a:qc_silver_repeat
        lda     #QC_CASTLE_DOOR_GATE+1
        jsr     @Message
        lda     #40
        jsl     GameplayPlayTrackLong
@Done:  rts
@Message:
        sta     a:.loword(hub_warning_gate)
        inc     a:.loword(hub_warning_events)
        lda     #QC_HUB_WARNING_Q6
        sta     a:.loword(hub_warning_ticks)
        rts
