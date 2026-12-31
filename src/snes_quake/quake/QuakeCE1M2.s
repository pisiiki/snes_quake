; Authored touch groups advance in the same Q6 time as stock pushers.
.ifdef QC_CASTLE_AUTO_FIRST
.include "quake/QuakeCCastleDoors.s"
.endif
.ifdef QC_CASTLE_LIFT
.include "quake/QuakeCCastleLift.s"
.endif
.ifdef PLAYABLE_MOVER_SLABS
; One-shot machinery uses the regular exit timer word as a mask of groups
; which have reached their final age. QuakeCInit clears it on every restart.
qc_e1m2_settled = qc_exit_wait
        .pushseg
        .segment "RODATA"
QCE1M2TouchSlabs:
        .incbin "Data/PlayableMoverSlabs.bin"
        .assert *-QCE1M2TouchSlabs = 16*4, error, "Mover broad phase needs 16 slab bounds"
        .popseg
.endif

.macro QC_AXIAL_MOVER_POSE
        cmp     f:QCE1M2MoverThreshold1,x
        bcc     :+
        iny
        cmp     f:QCE1M2MoverThreshold2,x
        bcc     :+
        iny
        cmp     f:QCE1M2MoverThreshold3,x
        bcc     :+
        iny
:
.endmacro

.ifdef QC_E1M2_SNAPSHOT_EYE
.pushseg
.segment "CODE"
QCE1M2SampleEye:
.else
QuakeCE1M2Tick:
.endif
        ldx     #4
        lda     f:walk_pending
        beq     @Camera
@Pending:
        lda     f:WalkPendingXYZ,x
        sta     a:qc_exit_eye,x
        dex
        dex
        bpl     @Pending
.ifdef QC_E1M2_SNAPSHOT_EYE
        rtl
.else
        bra     @Key
.endif
@Camera:
        lda     f:camera_x,x
        sta     a:qc_exit_eye,x
        dex
        dex
        bpl     @Camera
.ifdef QC_E1M2_SNAPSHOT_EYE
        rtl
.popseg
QuakeCE1M2Tick:
.endif
@Key:
.ifdef QC_TRAP_WALL
        ; Warp maps resample the eye every mover substep. Test the plate
        ; and advance its cooldown only at the start of the 50 ms step.
        lda     a:qc_mover_steps
        cmp     a:qc_elapsed_units
        bne     :+
        jsl     QCTrapTick
:
.endif
.ifdef PLAYABLE_MOVER_SLABS
        ; Check touch slabs first: outside all slabs the player cannot touch
        ; the silver key or trigger any one-shot group even while doors move.
        lda     a:qc_exit_eye+2
        xba
        and     #$00f0
        lsr
        lsr
        tax
        lda     a:qc_exit_eye
        sec
        sbc     f:QCE1M2TouchSlabs,x
        cmp     f:QCE1M2TouchSlabs+2,x
        bcc     @CheckKey
        beq     @CheckKey
.ifdef QC_CASTLE_PANEL
        lda     a:qc_castle_panel
        dec
        beq     @OutsideActive
.endif
.ifdef QC_CASTLE_SHOT_GROUP
        lda     a:.loword(qc_castle_doors)
        ora     a:.loword(qc_castle_doors)+2
        ora     a:qc_auto_repeat
        ora     a:qc_elsewhere_repeat
        ora     a:qc_silver_repeat
.ifdef QC_CASTLE_LIFT
        ora     a:.loword(qc_lift_phase)
.endif
        bne     @OutsideActive
        lda     a:qc_castle_button
        dec
        cmp     #QC_CASTLE_SHOT_TICKS
        bcc     @OutsideActive
.endif
        ; Always advance moving groups, even after the player leaves.
        lda     a:.loword(quakec_exit_targets)
        cmp     a:qc_e1m2_settled
        bne     @OutsideActive
        stz     a:qc_exit_updated
        rts
@OutsideActive:
.ifdef QC_CASTLE_EMITTERS
        jsr     QCE1M2YieldGroups
.else
        stz     a:qc_exit_updated
.endif
.ifdef QC_CASTLE_AUTO_FIRST
        jsr     QCCastleDoors
.endif
.ifdef QC_CASTLE_PANEL
        jsr     QCCastlePanelTick
.endif
.ifdef QC_CASTLE_LIFT
        jsr     QCCastleLift
.endif
        lda     a:.loword(quakec_exit_targets)
        eor     a:qc_e1m2_settled
        beq     @OutsideGroupsDone
        ldy     #1
        sty     a:qc_e1m2_group_bit
        ldx     #0
@OutScan:
        lsr
        bcs     @OutHit
        beq     @OutsideGroupsDone
        asl     a:qc_e1m2_group_bit
        inx
        inx
        bra     @OutScan
@OutHit:
        pha
.ifdef QC_CASTLE_EMITTERS
        jsr     QCE1M2YieldGroup
.else
        stx     a:qc_e1m2_group_index
.endif
        jsr     @RunTargetActive
        pla
        beq     @OutsideGroupsDone
        asl     a:qc_e1m2_group_bit
        ldx     a:qc_e1m2_group_index
        inx
        inx
        bra     @OutScan
@OutsideGroupsDone:
        jmp     @AfterGroups
@CheckKey:
.endif
        lda     f:quakec_e1m2_key
        bne     @Groups
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        beq     @Groups
        bmi     @Groups
        ldx     #(QCE1M2KeyBounds-QCE1M2GroupBounds)
        jsr     QCE1M2Touches
        bcc     @Groups
        inc     a:.loword(quakec_e1m2_key)
.ifdef QC_CASTLE_AUTO_FIRST
        lda     #GAMEPLAY_PCM_KEY_PICKUP
        jsl     GameplayPlayTrackLong
.endif
@Groups:
.ifdef QC_CASTLE_EMITTERS
        jsr     QCE1M2YieldGroups
.else
        stz     a:qc_exit_updated
.endif
.ifdef QC_CASTLE_AUTO_FIRST
        jsr     QCCastleDoors
.endif
.ifdef QC_CASTLE_PANEL
        jsr     QCCastlePanelTick
.endif
.ifdef QC_CASTLE_LIFT
        jsr     QCCastleLift
.endif
        lda     #1
        sta     a:qc_e1m2_group_bit
        ldx     #0
@Group:
.ifdef PLAYABLE_MOVER_SLABS
        lda     a:qc_e1m2_group_bit
        bit     a:qc_e1m2_settled
        bne     @NextSettled
.endif
.ifdef QC_CASTLE_EMITTERS
        jsr     QCE1M2YieldGroup
.else
        stx     a:qc_e1m2_group_index
.endif
.ifndef PLAYABLE_MOVER_SLABS
        lda     f:QCE1M2GroupWait,x
        bpl     @CheckTouch
.endif
        lda     a:.loword(quakec_exit_targets)
        bit     a:qc_e1m2_group_bit
        bne     @TargetActive
@CheckTouch:
.ifdef QC_CASTLE_SHOT_GROUP
        cpx     #QC_CASTLE_SHOT_GROUP*2
        beq     @Advance                ; Only button_wait fires t53.
.endif
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        beq     @Advance
        bmi     @Advance
        cpx     #QC_E1M2_SILVER_GROUP*2
        bne     @Bounds
        lda     f:quakec_e1m2_key
        cmp     #1
        bne     @Advance
.ifdef QC_CASTLE_AUTO_FIRST
        lda     a:qc_silver_repeat
        bne     @Advance
.endif
@Bounds:
.ifdef QC_E1M3_GOLD_KEY
        cpx     #QC_E1M3_SHOT_GROUP*2
        bne     :+
        lda     a:qc_e1m3_stair_button_hit
        beq     @Advance
        bra     @Trigger
:
.endif
        lda     f:QCE1M2GroupBoundsOffsets,x
        tax
        jsr     QCE1M2Touches
        ldx     a:qc_e1m2_group_index
        bcc     @Advance
.ifdef QC_ALERT_THINK
        lda     f:QCE1M2ExcludeSkills,x
        bit     a:gr_skill_mask
        bne     @Advance
.ifdef QC_CASTLE_PLATE_GROUP
        cpx     #QC_CASTLE_PLATE_GROUP*2
        beq     @Trigger                ; t65 schedules t73 after the floorplate stops.
.endif
        ; Preserve touches across all Q6 substeps. Dispatch after the shared
        ; combat clock advances, including any clock rebase.
        lda     a:qc_e1m2_group_bit
        tsb     a:qc_alert_uses
.endif
.if .defined(QC_E1M3_GOLD_KEY) .or .defined(QC_CASTLE_PLATE_GROUP)
@Trigger:
.endif
        lda     a:.loword(quakec_exit_targets)
        ora     a:qc_e1m2_group_bit
        sta     a:.loword(quakec_exit_targets)
.ifdef QC_CASTLE_AUTO_FIRST
        cpx     #QC_E1M2_SILVER_GROUP*2
        bne     @Advance
        inc     a:.loword(quakec_e1m2_key)
        lda     #41
        jsl     GameplayPlayTrackLong
.else
        lda     f:QCE1M2GroupWait,x
        sta     a:.loword(qc_e1m2_group_wait),x
        cpx     #QC_E1M2_SILVER_GROUP*2
        bne     @Advance
        inc     a:.loword(quakec_e1m2_key)
.endif
@Advance:
        lda     a:.loword(quakec_exit_targets)
        bit     a:qc_e1m2_group_bit
.ifdef PLAYABLE_MOVER_SLABS
        beq     @Next
@TargetActive:
        jsr     @RunTargetActive
        bra     @Next
@NextSettled:
        asl     a:qc_e1m2_group_bit
        inx
        inx
        cpx     #QC_E1M2_GROUP_COUNT*2
        bcs     @AfterGroups
        jmp     @Group
.else
        beq     @Close
@TargetActive:
        jsr     @RunTargetActive
        bra     @Next
@Close:
        lda     a:.loword(qc_e1m2_group_age),x
        beq     @Next
        dec     a:.loword(qc_e1m2_group_age),x
        jsr     @UpdateGroup
.endif
@Next:
        asl     a:qc_e1m2_group_bit
        ldx     a:qc_e1m2_group_index
        inx
        inx
        cpx     #QC_E1M2_GROUP_COUNT*2
        bcs     @AfterGroups
        jmp     @Group
@RunTargetActive:
        lda     a:.loword(qc_e1m2_group_age),x
        cmp     f:QCE1M2GroupDuration,x
        bcc     @Open
.ifdef PLAYABLE_MOVER_SLABS
        lda     a:qc_e1m2_group_bit
        tsb     a:qc_e1m2_settled
        rts
.elseif .defined(QC_E1M2_MOTION)
        rts
.else
        lda     a:.loword(qc_e1m2_group_wait),x
        beq     @RunDone
        bmi     @RunDone
        dec     a:.loword(qc_e1m2_group_wait),x
        bne     @RunDone
        lda     a:qc_e1m2_group_bit
        trb     a:.loword(quakec_exit_targets)
@RunDone:
        rts
.endif
@Open:
        inc     a:.loword(qc_e1m2_group_age),x
.ifdef QC_CASTLE_PLATE_GROUP
        cpx     #QC_CASTLE_PLATE_GROUP*2
        bne     @UpdateGroup
        lda     a:.loword(qc_e1m2_group_age),x
        cmp     #QC_CASTLE_RELAY_TICKS
        bne     @UpdateGroup
        lda     a:qc_e1m2_group_bit
        tsb     a:qc_alert_uses
.endif
@UpdateGroup:
        lda     a:.loword(qc_e1m2_group_age),x
        sta     a:qc_exit_age
        lda     f:QCE1M2GroupFirst,x
        clc
        adc     f:QCE1M2GroupCount,x
        asl
        sta     a:qc_e1m2_mover_end
        lda     f:QCE1M2GroupFirst,x
        asl
        tax
@Mover:
.ifdef QC_E1M2_MOTION
  .ifdef QC_CASTLE_EMITTERS
        jsr     QCE1M2YieldMover
  .else
        jsr     QCCastleMove
  .endif
.else
        ldy     #0
        lda     a:qc_exit_age
        sec
        sbc     f:QCE1M2MoverDelay,x
        bcc     @Store
.ifdef QC_E1M3_GOLD_KEY
        jsr     QCE1M3UpdateMover
        bcs     @NextMover
        ldy     #0
.endif
        QC_AXIAL_MOVER_POSE
@Store:
        tya
        cmp     a:qc_exit_poses,x
        beq     @NextMover
        sta     a:qc_exit_poses,x
.ifdef QC_E1M2_TRANSLATION_CACHE
        jsr     QCE1M2StoreMoverOffset
.endif
        inc     a:qc_exit_updated
@NextMover:
.endif
        inx
        inx
        cpx     a:qc_e1m2_mover_end
        bcc     @Mover
        rts
@AfterGroups:
.ifdef QC_E1M3_GOLD_KEY
        jsr     QCE1M3PlatformTick
.elseif .defined(QC_E1M4_LIFTS)
        jsr     QCE1M4PlatformsTick
.endif
.ifdef QC_CASTLE_SHOT_GROUP
        ; Stock runs the firing button after both doors for this tick.
        ; Its zero-length trip still schedules a 0.1 second callback.
        lda     a:qc_castle_button
        beq     :+
        cmp     #QC_CASTLE_SHOT_TICKS+1
        bcs     :+
        inc     a:qc_castle_button
        cmp     #QC_CASTLE_SHOT_TICKS
        bne     :+
        lda     #1 << QC_CASTLE_SHOT_GROUP
        tsb     a:.loword(quakec_exit_targets)
.ifdef QC_CASTLE_AMBUSH
        tsb     a:qc_alert_uses
.endif
:
.endif
        lda     a:qc_exit_updated
        beq     @Done
.ifdef PLAYABLE_POINT_SIGHT_CACHE
        jsr     ShotHull::WalkSightCacheInvalidate
.endif
        stz     a:w_support_valid
.ifdef WALK_IMPACT_CACHE_BYTES
.repeat WALK_IMPACT_CACHE_BYTES / WALK_IMPACT_CACHE_STRIDE, slot
        stz     a:w_impact_cache+slot*WALK_IMPACT_CACHE_STRIDE+26
.endrepeat
.endif
.ifndef QC_E1M2_MOTION
.repeat 2, part
        lda     #0
.repeat 8, I
        asl
        asl
  .ifdef QC_E1M3_PACKED_MOVER_0
        ora     a:qc_exit_poses+.ident(.sprintf("QC_E1M3_PACKED_MOVER_%d", part*8+7-I))*2
  .else
        ora     a:qc_exit_poses+(part*8+7-I)*2
  .endif
.endrepeat
        sta     a:.loword(quakec_exit_pose_word)+part*2
.endrepeat
.endif
@Done:  rts

.if .defined(QC_E1M2_TRANSLATION_CACHE) && !.defined(QC_E1M2_MOTION)
; X is the mover word index and Y its sampled pose. Keep both
; quantizations exactly as authored, including nonzero pose-zero offsets.
QCE1M2StoreMoverOffset:
        phy
        tya
        asl
        sta     z:qc_tmp
        txa
        txy
        asl
        asl
        ora     z:qc_tmp
        tax
        lda     f:QCE1M2MoverPositionsQ4,x
        sta     a:qc_e1m2_mover_q4,y
        lda     f:QCE1M2MoverPositionsQ3,x
        sta     a:qc_e1m2_mover_q3,y
  .ifdef QC_E1M2_Q4_BYTES
        jsr     QCE1M2StoreMoverThresholds
  .endif
        tyx
        ply
        rts
.endif

.ifdef QC_E1M2_Q4_BYTES
.pushseg
.ifdef QC_E1M2_MOTION
; Both table readers use long addresses, so leave the near VM bank for code.
.segment "BSP_QUAKEC_MOVER_PATHS"
.else
.segment "BSP_QUAKEC_BYTECODE"
.endif
QCE1M2MoverWalkPlanes:
        .incbin "Data/PlayableE1M2MoverWalk.bin"
        .assert * - QCE1M2MoverWalkPlanes = QC_E1M2_Q4_TABLE_BYTES, error, "Invalid E1M2 walk plane table size"
QCE1M2MoverShotPlanes:
        .incbin "Data/PlayableE1M2MoverShot.bin"
        .assert * - QCE1M2MoverShotPlanes = QC_E1M2_Q3_TABLE_BYTES, error, "Invalid E1M2 shot plane table size"
.popseg

; Indexed variable-length lists of (cache offset, threshold), terminated by -1.
.macro QC_CACHE_MOVER_PLANES source, delta, dest
        .local loop
        lda     a:delta,y
        sta     z:qc_tmp
        tyx
        lda     f:source,x
        tax
        lda     f:source,x
loop:
        tay
        lda     f:source+2,x
        clc
        adc     z:qc_tmp
  .ifndef QC_E1M4_LIFTS
        eor     #$7fff                  ; Compare directly against reversed endpoint bounds.
  .endif
        sta     a:dest,y
        inx
        inx
        inx
        inx
        lda     f:source,x
        bpl     loop
.endmacro

QCE1M2StoreMoverThresholds:
        phy
        QC_CACHE_MOVER_PLANES QCE1M2MoverWalkPlanes, qc_e1m2_mover_q4, qc_e1m2_threshold_q4
        ply
        phy
        QC_CACHE_MOVER_PLANES QCE1M2MoverShotPlanes, qc_e1m2_mover_q3, qc_e1m2_threshold_q3
        ply
        rts
.endif

QCE1M2Touches:
.repeat 3, I
        lda     a:qc_exit_eye+I*2
        eor     #$8000
        cmp     f:QCE1M2GroupBounds+I*4,x
        bcc     @Outside
        cmp     f:QCE1M2GroupBounds+I*4+2,x
        bcc     :+
        bne     @Outside
:
.endrepeat
        sec
        rts
@Outside:
        clc
        rts

.ifdef QC_ALERT_THINK
; The normal thinker chain is grouped by sprite class. Run the delayed
; FoundTarget calls in target order first, so the last shared sight entity
; and sounds agree with the map even for a mixed group.
QCE1M2DispatchAlerts:
        stz     a:qc_alert_waiting
        ldx     #0
@Recipient:
        lda     f:QCE1M2Alerts+2,x
        tay
        lda     f:QCE1M2Alerts,x
        bit     a:qc_alert_uses
        beq     @Pending
        ; Only player touches can activate these trigger_once volumes.
        phx
        ldx     #QC_ENTITY_STRIDE
        jsr     QCMonsterUse
        plx
@Pending:
        lda     a:qce+QC_FIELD_THINK,y
        cmp     #QC_ALERT_THINK
        bne     @Next
        lda     a:grunt_clock
        cmp     a:qce+QC_FIELD_NEXTTHINK,y
        bcs     @Found
        inc     a:qc_alert_waiting
        bra     @Next
@Found:
        phx
        sty     a:gr_tick_actor
        sty     a:qcg+QC_GLOBAL_SELF
        stz     a:qcg+QC_GLOBAL_OTHER
        lda     #4096
        sta     z:qc_budget
        lda     #QC_ALERT_THINK
        jsr     QuakeCInvokeOuter
        plx
@Next:
        inx
        inx
        inx
        inx
        cpx     #(QCE1M2AlertsEnd-QCE1M2Alerts)
        bcc     @Recipient
        stz     a:qc_alert_uses
        rts

; Stock monster_use. X = activator, Y = recipient. Excluded slots have
; zero health. Do not disturb an engaged actor or turn before FoundTarget.
QCMonsterUse:
        cpx     #QC_ENTITY_STRIDE
        bne     @Ignore
        lda     a:qce+QC_FIELD_ENEMY,y
        bne     @Ignore
        lda     a:qce+QC_FIELD_HEALTH,y
        beq     @Ignore
        bmi     @Ignore
        lda     a:qce+QC_FIELD_FLAGS,x
        bit     #128                    ; FL_NOTARGET
        bne     @Ignore
        lda     f:QuakeCItemsHigh
        bit     #8                      ; IT_INVISIBILITY >> 16
        bne     @Ignore
        txa
        sta     a:qce+QC_FIELD_ENEMY,y
        lda     a:grunt_clock
        clc
        adc     #6                      ; 0.1 s in the VM's Q6 clock
        sta     a:qce+QC_FIELD_NEXTTHINK,y
        lda     #QC_ALERT_THINK
        sta     a:qce+QC_FIELD_THINK,y
@Ignore:
        rts
.endif

        .pushseg
.ifdef QC_E1M2_MOTION
        ; Long reads leave the castle VM bank free for dispatch and bytecode.
        .segment "BSP_QUAKEC_MOVER_PATHS"
.endif
.include "Data/QuakeBSPE1M2Machinery.i"
.assert QCE1M2GroupWait-QCE1M2GroupBounds = QC_E1M2_GROUP_COUNT*12, error, "E1M2 touch-box stride changed"
QCE1M2GroupBoundsOffsets:
.repeat QC_E1M2_GROUP_COUNT, group
        .word   group*12
.endrepeat
        .popseg

.ifdef QC_CASTLE_AMBUSH
.include "quake/QuakeCCastleAmbush.s"
.endif
