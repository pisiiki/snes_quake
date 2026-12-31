; X is twice the mover index. Each leaf owns its clock, signed Q4 offset,
; Q3 shot-plane offset and independent local render variant.
QCE1M2StoreMoverOffset:
        phx
        lda     f:QCE1M2PathIndex,x
        asl
        tax
        lda     f:QCE1M2Path,x
        plx
QCCastleStore:
        sta     a:qc_e1m2_mover_q4,x
        cmp     #$8000
        ror
        sta     a:qc_e1m2_mover_q3,x
.ifdef QC_E1M2_Q4_BYTES
        txy
        jsr     QCE1M2StoreMoverThresholds
        tyx
.endif
        rts

; The panel has no group clock. A blocked move retries the same stock tick
; without replaying either motor cue or advancing its one-second dwell.
.ifdef QC_CASTLE_PANEL
QCCastlePanelTick:
        lda     a:qc_castle_panel
        dec
        bne     @Done
        ldx     #QC_CASTLE_PANEL*2
        lda     a:qc_exit_ages,x
        inc
        sta     a:qc_exit_age
        jsr     QCCastleMove
        lda     a:qc_exit_ages,x
        cmp     a:qc_exit_age
        bne     @Done
        cmp     #QC_PANEL_STOP
        beq     @Stop
        cmp     #QC_PANEL_RESUME
        beq     @Resume
        cmp     f:QCE1M2Duration,x
        bne     @Done
        inc     a:qc_castle_panel
@Stop:  lda     #64
        bra     @Cue
@Resume:
        lda     #63
@Cue:   jsl     GameplayPlayTrackLong
@Done:  rts
.endif

QCCastleMove:
        lda     a:qc_exit_age
        sec
        sbc     f:QCE1M2MoverDelay,x
        bpl     :+
        lda     #0
:       cmp     f:QCE1M2Duration,x
        bcc     :+
        lda     f:QCE1M2Duration,x
:       cmp     a:qc_exit_ages,x
        bne     @Step
        rts
@Step:
        lda     a:qc_exit_ages,x
        bcc     @Back
        inc
        bra     @Sample
@Back:  dec
@Sample:
        sta     a:qc_castle_time
        clc
        adc     f:QCE1M2PathIndex,x
        stx     a:qc_castle_slot
        tax
        lda     f:QCE1M2PathPoses,x
        and     #$00ff
        sta     a:qc_castle_step
        txa
        asl
        tax
        lda     f:QCE1M2Path,x
        sta     a:qc_castle_next
        ldx     a:qc_castle_slot
        sec
        sbc     a:qc_e1m2_mover_q4,x
        sta     a:qc_castle_delta
        jsr     QCCastleVector
        beq     @Commit
        jsr     QCCastlePush
        ldx     a:qc_castle_slot
        bcs     @Blocked
        lda     a:qc_castle_next
        jsr     QCCastleStore
        jsr     QCCastleCommitXY
        inc     a:qc_exit_updated
@Commit:
        lda     a:qc_castle_time
        sta     a:qc_exit_ages,x
        cmp     f:QCE1M2Duration,x
        bcs     :+
        jsr     QCCastleKeepMoving
        lda     a:qc_castle_time
:
.ifdef QC_CASTLE_SHOT_GROUP
        jsl     CastleMoverSound
.endif
        lda     a:qc_castle_step
        jmp     QCCastlePose
@Blocked:
        lda     a:qc_castle_extra
        beq     @Damage
        ; Trains and secret panels limit crush damage to once per half second.
        lsr
        sec
        sbc     #QC_EXIT_MOVER_COUNT
        tay
        lda     a:qc_castle_crush_cooldown,y
        bne     @Retry
        lda     #32
        sta     a:qc_castle_crush_cooldown,y
@Damage:
        jsr     QCCastleDamage
@Retry:
        jmp     QCCastleKeepMoving

QCCastlePose:
        cmp     a:qc_exit_poses,x
        beq     @Done
        sta     a:qc_exit_poses,x
        ; The two words are a geometry revision. The frame command carries
        ; the actual per-model variants, frozen together with this revision.
        inc     a:.loword(quakec_exit_pose_word)
        bne     @Done
        inc     a:.loword(quakec_exit_pose_word_high)
@Done:  rts

QCCastleDamage:
        lda     f:QCE1M2Damage,x
        beq     @Done
        jsl     ArmorEnvironmentDamage
        eor     #$ffff
        sec
        adc     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        sta     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        lda     #4
        sta     a:grunt_damage_flash
@Done:  rts

; A blocked leaf keeps its own clock. Other leaves and the delayed relay
; advance on time. Hold only the last tick until every leaf has arrived.
QCCastleKeepMoving:
.ifdef QC_CASTLE_PANEL
        cpx     #QC_CASTLE_PANEL*2
        bne     :+
        rts
:
.endif
        ldx     a:qc_e1m2_group_index
        lda     a:qc_exit_age
        cmp     f:QCE1M2GroupDuration,x
        bne     :+
        dec
        sta     a:.loword(qc_e1m2_group_age),x
:       ldx     a:qc_castle_slot
        rts

; Extra lanes precede the primary axis in vector order. The trains use X,Y
; with primary Z, and the secret panel uses X with primary Y.
QCCastleVector:
        stz     a:qc_castle_vector
        stz     a:qc_castle_vector+2
        stz     a:qc_castle_vector+4
        lda     f:QCE1M2MoverAxis,x
        asl
        sta     a:qc_castle_axis
        tay
        lda     a:qc_castle_delta
        sta     a:qc_castle_vector,y
        lda     f:QCE1M2ExtraOffset,x
        sta     a:qc_castle_extra
        beq     @Done
        tax
        lsr
        sec
        sbc     #QC_EXIT_MOVER_COUNT
        tay
        lda     a:qc_castle_crush_cooldown,y
        beq     :+
        dec
        sta     a:qc_castle_crush_cooldown,y
:
        ldy     #0
@Lane:
        phx
        lda     f:QCE1M2PathIndex,x
        clc
        adc     a:qc_castle_time
        asl
        tax
        lda     f:QCE1M2Path,x
        plx
        sec
        sbc     a:qc_e1m2_mover_q4,x
        sta     a:qc_castle_vector,y
        inx
        inx
        iny
        iny
        cpy     a:qc_castle_axis
        bcc     @Lane
        ldx     a:qc_castle_slot
@Done:
        lda     a:qc_castle_vector
        ora     a:qc_castle_vector+2
        ora     a:qc_castle_vector+4
        rts

QCCastleCommitXY:
        ldx     a:qc_castle_extra
        beq     @Done
.repeat 2, I
        .if I = 1
        lda     a:qc_castle_axis
        cmp     #4
        bne     @Done
        .endif
        lda     a:qc_e1m2_mover_q4,x
        clc
        adc     a:qc_castle_vector+I*2
        jsr     QCCastleStore
        inx
        inx
.endrepeat
@Done:
        ldx     a:qc_castle_slot
        rts

; Test contact against the old hull in the pusher's reference frame.
; A descending support must move out of the way before tracing its rider.
QCCastlePush:
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        beq     @Miss
        bmi     @Miss
        txa
        asl
        clc
        adc     a:qc_castle_slot
        asl
        clc
        adc     #(QCE1M2Sweep-QCE1M2GroupBounds)
        tax
        jsr     QCE1M2Touches
        bcc     @Miss
        jsr     QCCastleFlushTraces
        ldx     #4
@From:
        lda     a:qc_exit_eye,x
        sta     a:w_from,x
        sta     a:w_to,x
        dex
        dex
        bpl     @From
        lda     a:w_grounded
        beq     @Contact
        ldx     a:qc_castle_axis
        cpx     #4
        bne     @Contact
        ldx     a:qc_castle_slot
        lda     a:qc_exit_eye+4
        sec
        sbc     a:qc_e1m2_mover_q4,x
        sec
        sbc     f:QCE1M2Floor,x
        clc
        adc     #4
        cmp     #9
        bcs     @Contact
        lda     #.loword(-5)
        jsr     WalkTraceVertical
        jsr     QCCastleOwnPlane
        bcc     @Miss
        lda     a:qc_castle_delta
        bpl     @Push
        ldx     a:qc_castle_slot
        lda     a:qc_castle_next
        jsr     QCCastleStore
        jsr     QCCastleFlushTraces
        bra     @Push
@Miss:  clc
        rts
@Contact:
        ldx     #4
@Relative:
        lda     a:w_from,x
        sec
        sbc     a:qc_castle_vector,x
        sta     a:w_to,x
        dex
        dex
        bpl     @Relative
        jsr     WalkTrace
        jsr     QCCastleOwnPlane
        bcc     @Miss
@Push:
        ldx     #4
@Destination:
        lda     a:w_from,x
        clc
        adc     a:qc_castle_vector,x
        sta     a:w_to,x
        dex
        dex
        bpl     @Destination
        jsr     WalkTrace
        bcc     @Publish
        ldx     a:qc_castle_slot
        lda     a:qc_castle_next
        sec
        sbc     a:qc_castle_delta
        jsr     QCCastleStore
        jsr     QCCastleFlushTraces
        sec
        rts
@Publish:
        ldx     #4
@Axis:
        lda     a:w_to,x
        sta     a:w_from,x
        sta     a:w_pending_xyz,x
        sta     a:qc_exit_eye,x
        dex
        dex
        bpl     @Axis
        lda     #1
        sta     a:w_pending
        clc
        rts

QCCastleOwnPlane:
        bcc     @Miss
        lda     a:w_enter
        sta     z:w_plane
        bit     #4
        beq     @Miss
        cmp     #$6000
        bcc     @Miss
        WALK_LOAD_PLANE_OFFSET WALK_TRACE_EXTENDED_PLANES
        lda     f:WalkHullData+WALK_TRACE_PLANES,x
        dec
        asl
        tax
        lda     f:QCE1M2LaneOwner,x
        cmp     a:qc_castle_slot
        beq     @Done
@Miss:  clc
@Done:  rts

QCCastleFlushTraces:
.ifdef WALK_IMPACT_CACHE_BYTES
.repeat WALK_IMPACT_CACHE_BYTES / WALK_IMPACT_CACHE_STRIDE, slot
        stz     a:w_impact_cache+slot*WALK_IMPACT_CACHE_STRIDE+26
.endrepeat
.endif
        rts
