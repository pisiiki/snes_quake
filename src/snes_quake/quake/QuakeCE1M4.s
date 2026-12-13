; The two stock untargeted lifts start down. Collision follows the baked
; Q6 path while each lift selects one of its four render poses.
QCE1M4PlatformsTick:
        ldx     #0
        jsr     QCE1M4PlatformTick
        ldx     #2
QCE1M4PlatformTick:
        stx     a:qc_e1m4_plat_slot
        lda     a:qc_e1m4_plat_phase,x
        cmp     #1
        beq     @Move
        cmp     #3
        beq     @Move
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        beq     @NoTouch
        bmi     @NoTouch
        lda     f:QCE1M4CenterOffsets,x
        tax
        jsr     QCE1M2Touches
        ldx     a:qc_e1m4_plat_slot
        bcc     @NoTouch
        lda     a:qc_e1m4_plat_phase,x
        bne     @Occupied
        inc     a:qc_e1m4_plat_phase,x
        stz     a:qc_e1m4_plat_age,x
        bra     @Move
@Occupied:
        lda     f:QCE1M4OccupiedWait,x
        sta     a:qc_e1m4_plat_wait,x
@NoTouch:
        lda     a:qc_e1m4_plat_phase,x
        beq     @Return
        dec     a:qc_e1m4_plat_wait,x
        bne     @Return
        inc     a:qc_e1m4_plat_phase,x
        stz     a:qc_e1m4_plat_age,x
@Return:
        rts
@Move:
        lda     a:qc_e1m4_plat_age,x
        inc
        asl
        ldy     a:qc_e1m4_plat_phase,x
        cpy     #1
        bne     @Descending
        clc
        adc     f:QCE1M4AscentOffsets,x
        bra     @Sample
@Descending:
        clc
        adc     f:QCE1M4DescentOffsets,x
@Sample:
        tax
        lda     f:QCE1M4PathQ4,x
        sta     a:qc_e1m4_plat_next
        ldx     a:qc_e1m4_plat_slot
        sec
        sbc     a:qc_e1m2_mover_q4+QC_E1M4_PLATFORM_FIRST*2,x
        sta     a:qc_e1m4_plat_delta
        beq     @SamplePose
        jsr     QCE1M4Carry
        ldx     a:qc_e1m4_plat_slot
        bcc     @Commit
        ; Stock plat_crush deals one point and reverses the lift.
        lda     #64
.if .defined(QC_ARMOR_COUNT) .or .defined(QC_CAMPAIGN_ITEMS)
        jsl     ArmorEnvironmentDamage
.endif
        eor     #$ffff
        sec
        adc     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        sta     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        lda     #4
        sta     a:grunt_damage_flash
        ldx     a:qc_e1m4_plat_slot
        lda     a:qc_e1m4_plat_phase,x
        eor     #2
        sta     a:qc_e1m4_plat_phase,x
        lda     f:QCE1M4Duration,x
        sec
        sbc     a:qc_e1m4_plat_age,x
        cmp     f:QCE1M4Duration,x
        bcc     :+
        dec
:       sta     a:qc_e1m4_plat_age,x
        rts
@Commit:
        lda     a:qc_e1m4_plat_next
        jsr     QCE1M4StoreOffset
        inc     a:qc_exit_updated
@SamplePose:
        inc     a:qc_e1m4_plat_age,x
        lda     a:qc_e1m4_plat_phase,x
        cmp     #1
        beq     @Rising
        lda     f:QCE1M4Duration,x
        sec
        sbc     a:qc_e1m4_plat_age,x
        bra     @Pose
@Rising:
        lda     a:qc_e1m4_plat_age,x
@Pose:  pha
        txa
        clc
        adc     #QC_E1M4_PLATFORM_FIRST*2
        tax
        pla
        ldy     #0
        QC_AXIAL_MOVER_POSE
        tya
        cmp     a:qc_exit_poses,x
        beq     :+
        sta     a:qc_exit_poses,x
        inc     a:qc_exit_updated
:       ldx     a:qc_e1m4_plat_slot
        lda     a:qc_e1m4_plat_age,x
        cmp     f:QCE1M4Duration,x
        bne     @Moving
        lda     a:qc_e1m4_plat_phase,x
        cmp     #1
        bne     @Bottom
        inc     a:qc_e1m4_plat_phase,x
        lda     f:QCE1M4Wait,x
        sta     a:qc_e1m4_plat_wait,x
        rts
@Bottom:
        stz     a:qc_e1m4_plat_phase,x
@Moving:
        rts

QCE1M4StoreOffset:
        sta     a:qc_e1m2_mover_q4+QC_E1M4_PLATFORM_FIRST*2,x
        cmp     #$8000
        ror
        sta     a:qc_e1m2_mover_q3+QC_E1M4_PLATFORM_FIRST*2,x
.ifdef QC_E1M2_Q4_BYTES
        txa
        clc
        adc     #QC_E1M4_PLATFORM_FIRST*2
        tay
        jsr     QCE1M2StoreMoverThresholds
        ldx     a:qc_e1m4_plat_slot
.endif
        rts

QCE1M4Carry:
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        beq     @Skip
        bpl     @Bounds
@Skip:  clc
        rts
@Bounds:
        txa
        asl
        asl
        tax
.repeat 2, axis
        lda     a:qc_exit_eye+axis*2
        sec
        sbc     f:QCE1M4RiderBounds+axis*4,x
        cmp     f:QCE1M4RiderBounds+axis*4+2,x
        bcs     @Skip
.endrepeat
        stz     a:qc_e1m4_plat_supported
        ldx     #4
@From:
        lda     a:qc_exit_eye,x
        sta     a:w_from,x
        dex
        dex
        bpl     @From
        jsr     QCE1M4InvalidateImpacts
        ldx     a:qc_e1m4_plat_slot
        lda     a:w_grounded
        beq     @Contact
        lda     a:qc_exit_eye+4
        sec
        sbc     a:qc_e1m2_mover_q4+QC_E1M4_PLATFORM_FIRST*2,x
        sec
        sbc     f:QCE1M4RiderFloor,x
        clc
        adc     #4
        cmp     #9
        bcs     @Contact
        inc     a:qc_e1m4_plat_supported
        lda     #.loword(-5)
        bra     @Trace
@Contact:
        ; Sweep back relative to the old lift to include airborne contacts.
        lda     a:qc_e1m4_plat_delta
        eor     #$ffff
        inc
@Trace:
        jsr     WalkTraceVertical
        bcc     @NoRider
        lda     a:w_enter
        sta     z:w_plane
        and     #$e004
        cmp     #$a004
        bne     @NoRider
        WALK_LOAD_PLANE_OFFSET WALK_TRACE_EXTENDED_PLANES
        lda     f:WalkHullData+WALK_TRACE_PLANES,x
        dec
        sec
        sbc     #QC_E1M4_PLATFORM_FIRST
        asl
        cmp     a:qc_e1m4_plat_slot
        beq     @Carry
@NoRider:
        clc
        rts
@Carry:
        lda     a:qc_e1m4_plat_delta
        bpl     @Sweep
        lda     a:qc_e1m4_plat_supported
        beq     @Sweep
        ldx     a:qc_e1m4_plat_slot
        lda     a:qc_e1m4_plat_next
        jsr     QCE1M4StoreOffset
        jsr     QCE1M4InvalidateImpacts
@Sweep:
        lda     a:qc_e1m4_plat_delta
        jsr     WalkTraceVertical
        bcc     @Publish
        ldx     a:qc_e1m4_plat_slot
        lda     a:qc_e1m4_plat_next
        sec
        sbc     a:qc_e1m4_plat_delta
        jsr     QCE1M4StoreOffset
        jsr     QCE1M4InvalidateImpacts
        sec
        rts
@Publish:
        ldx     #4
@Axis:
        lda     a:w_to,x
        sta     a:w_from,x
        sta     a:w_pending_xyz,x
        dex
        dex
        bpl     @Axis
        lda     #1
        sta     a:w_pending
        clc
        rts

QCE1M4InvalidateImpacts:
.ifdef WALK_IMPACT_CACHE_BYTES
.repeat WALK_IMPACT_CACHE_BYTES / WALK_IMPACT_CACHE_STRIDE, slot
        stz     a:w_impact_cache+slot*WALK_IMPACT_CACHE_STRIDE+26
.endrepeat
.endif
        rts
