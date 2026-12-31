; Wiz_StartFast's two short-lived helper edicts share a frozen launch
; center, enemy and horizontal basis. The shots aim separately when due.
SCRAG_TICKS  = 420
SCRAG_ENEMY  = 422
SCRAG_CENTER = 424
SCRAG_RIGHT  = 430
.assert SCRAG_RIGHT+4 <= QC_ENTITY_STRIDE, error, "Scrag volley outside edict"
.ifdef PLAYABLE_ACTOR_FIELD_END
.assert PLAYABLE_ACTOR_FIELD_END <= SCRAG_TICKS, error, "Scrag volley overlaps stock fields"
.endif

ScragFire:
        ldy     a:qcg+QC_GLOBAL_SELF
        lda     #16
        sta     a:qce+SCRAG_TICKS,y
        lda     a:qce+QC_FIELD_ENEMY,y
        sta     a:qce+SCRAG_ENEMY,y
        stz     a:qcg+8
        lda     a:qce+QC_FIELD_ANGLES+2,y
        cmp     #360*64
        bcc     :+
        sbc     #360*64
:       sta     a:qcg+10
        jsr     ShotgunMakeVectors
        ldy     a:qcg+QC_GLOBAL_SELF
        .repeat 2, Axis
        lda     a:qcg+QC_GLOBAL_RIGHT+2*Axis
        sta     a:qce+SCRAG_RIGHT+2*Axis,y
        lda     #14*8
        sta     z:qc_rhs
        lda     a:qcg+QC_GLOBAL_FORWARD+2*Axis
        jsr     QCMulRound
        clc
        adc     a:qce+QC_FIELD_ORIGIN+2*Axis,y
        sta     a:qce+SCRAG_CENTER+2*Axis,y
        .endrepeat
        lda     a:qce+QC_FIELD_ORIGIN+4,y
        clc
        adc     #30*8
        sta     a:qce+SCRAG_CENTER+4,y
ScragCue:
        lda     #QC_SCRAG_TRACK_FIRST+5
        jsl     GameplayPlayTrackLong
        rts

ScragTick:
        lda     a:qce+SCRAG_TICKS,x
        beq     @Done
        dec
        sta     a:qce+SCRAG_TICKS,x
        beq     @Fire
        cmp     #10
        beq     @Fire
@Done:  rts
@Fire:  stx     a:gr_tick_actor
        jsr     MonsterProjectileSlot
        bcc     :+
        ldx     a:gr_tick_actor
        rts
:       stx     a:.loword(nail_slot)
        ldy     a:gr_tick_actor
        tya
        sta     f:nails+NAIL_YAW,x
        lda     a:qce+SCRAG_CENTER+4,y
        sta     f:nails+NAIL_POS+4,x
        ; The 0.3s shot fires from the left, the 0.8s shot from the right.
        .repeat 2, Axis
        lda     a:qce+SCRAG_RIGHT+2*Axis,y
        ldx     a:qce+SCRAG_TICKS,y
        beq     :+
        jsr     QCNegate
:       pha
        ldx     #14*8
        stx     z:qc_rhs
        jsr     QCMulRound
        clc
        adc     a:qce+SCRAG_CENTER+2*Axis,y
        ldx     a:.loword(nail_slot)
        sta     f:nails+NAIL_POS+2*Axis,x
        pla
        ldx     #13*8
        stx     z:qc_rhs
        jsr     QCMulRound
        sta     a:qcg+8+2*Axis
        .endrepeat
        stz     a:qcg+12
        lda     a:qce+SCRAG_ENEMY,y
        tay
        ldx     a:.loword(nail_slot)
        .repeat 3, Axis
        lda     a:qce+QC_FIELD_ORIGIN+2*Axis,y
        sec
        sbc     a:qcg+8+2*Axis
        sec
        sbc     f:nails+NAIL_POS+2*Axis,x
        sta     a:qcg+8+2*Axis
        .endrepeat
        jsr     GruntNormalize
        ldx     a:.loword(nail_slot)
        .repeat 3, Axis
        lda     a:qcg+2+2*Axis
        asl
        asl
        asl
        asl
        sec
        sbc     a:qcg+2+2*Axis          ; 600 units/sec in quarter-Q3 per tick.
        sta     f:nails+NAIL_DELTA+2*Axis,x
        .endrepeat
        lda     #0
        sta     f:nails+NAIL_REMAINDER,x
        lda     #120
        sta     f:nails+NAIL_LIFE,x
        inc     a:.loword(nail_active)
        jsr     ScragCue
        ldx     a:gr_tick_actor
        rts
