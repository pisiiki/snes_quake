; Engine movement for the stock grunt's QuakeC walkmove and movetogoal.
; Navigation distances are Q6. Collision sweeps reuse the player's Q4 hull 1.
.ifdef QC_DOG_FIRST
QC_WIDE_FIRST = QC_DOG_FIRST
.elseif .defined(QC_OGRE_FIRST)
QC_WIDE_FIRST = QC_OGRE_FIRST
.endif
GRUNT_STEP = 18*16
GRUNT_NO_DIRECTION = $ffff

; Keep grounded riders attached to the stock secret lift as its
; collision pose changes. Translations are Q4, while edicts use Q3.
GruntRideLift:
.if .defined(QC_BASIC_GAMEPLAY)
        rts

.else
        lda     f:quakec_door_pose
        cmp     a:qc_pose
        bne     :+
        rts
:       asl
        tax
        lda     f:QCDoorTranslations,x
        cmp     #$8000
        ror
        sta     a:gr_lift_delta
        clc
        adc     #.loword((QC_DOOR_MAX_Z-BSP_WORLD_ORIGIN_Z+22)*8)
        sta     a:gr_lift_top
        lda     a:qc_pose
        asl
        tax
        lda     f:QCDoorTranslations,x
        cmp     #$8000
        ror
        sec
        sbc     a:gr_lift_delta
        sta     a:gr_lift_delta
        ldx     #QC_GRUNT
@Rider:
        lda     a:qce+QC_FIELD_ORIGIN+4,x
        sec
        sbc     a:gr_lift_top
        inc
        cmp     #3
        bcs     @Next
        lda     a:qce+QC_FIELD_ORIGIN,x
        sec
        sbc     #.loword((QC_DOOR_MIN_X-BSP_WORLD_ORIGIN_X)*8)
        cmp     #(QC_DOOR_MAX_X-QC_DOOR_MIN_X)*8
        bcs     @Next
        lda     a:qce+QC_FIELD_ORIGIN+2,x
        sec
        sbc     #.loword((QC_DOOR_MIN_Y-BSP_WORLD_ORIGIN_Y)*8)
        cmp     #(QC_DOOR_MAX_Y-QC_DOOR_MIN_Y)*8
        bcs     @Next
        lda     a:qce+QC_FIELD_ORIGIN+4,x
        clc
        adc     a:gr_lift_delta
        sta     a:qce+QC_FIELD_ORIGIN+4,x
        lda     a:qce+QC_FIELD_ABSMIN+4,x
        clc
        adc     a:gr_lift_delta
        sta     a:qce+QC_FIELD_ABSMIN+4,x
        lda     a:qce+QC_FIELD_ABSMAX+4,x
        clc
        adc     a:gr_lift_delta
        sta     a:qce+QC_FIELD_ABSMAX+4,x
@Next:  txa
        clc
        adc     #QC_ENTITY_STRIDE
        tax
        cmp     #QC_GRUNT_DROP
        bcc     @Rider
        rts

.endif
GruntWalkMove:
        lda     a:qcg+14
        sta     a:gr_move_distance
        lda     a:qcg+8
        jsr     GruntTryMove
        lda     #0
        bcc     :+
        lda     #64
:       sta     a:qcg+2
        rts

GruntMoveToGoal:
        ; Keep Y on self through the goal deltas and GruntMoveRandom.
        GRUNT_FIELD lda, QC_FIELD_GOALENTITY
.ifdef QC_PATROL_TOKEN
        bpl     :+
        sta     a:gr_goal_actor
        lda     a:qcg+8
        sta     a:gr_move_distance
        jmp     @Pursue
:
.endif
        beq     @NoGoal
        cmp     #QC_GRUNT_DROP
        bcc     :+
@NoGoal:
        rts
:       sta     a:gr_goal_actor
        tax
        lda     a:qcg+8
        sta     a:gr_move_distance
        lsr
        lsr
        lsr
        clc
        adc     #34*8                  ; Two 16-unit radii and link padding.
.ifdef QC_WIDE_FIRST
        cpx     #QC_ENTITY_STRIDE
        bne     :+
.ifdef QC_SCRAG_FIRST
        cpy     #QC_SCRAG_FIRST
        bcs     :+
.endif
        cpy     #QC_WIDE_FIRST
        bcc     :+
        adc     #(16*8-1)              ; Carry set from CPY; matches GruntClearOfPlayer (48u).
:
.endif
        sta     a:gr_close_xy
        lda     a:qce+QC_FIELD_ORIGIN,x
        sec
        sbc     a:qce+QC_FIELD_ORIGIN,y
        sta     a:gr_goal_x
        bpl     :+
        eor     #$ffff
        inc
:       cmp     a:gr_close_xy
        bcc     :+
        bne     @Pursue
:       lda     a:qce+QC_FIELD_ORIGIN+2,x
        sec
        sbc     a:qce+QC_FIELD_ORIGIN+2,y
        bpl     :+
        eor     #$ffff
        inc
:       cmp     a:gr_close_xy
        bcc     :+
        bne     @Pursue
:       lda     a:qce+QC_FIELD_ORIGIN+4,x
        sec
        sbc     a:qce+QC_FIELD_ORIGIN+4,y
        bpl     @Above
        jsr     QCNegate
        cpx     #QC_ENTITY_STRIDE
        bne     @Above
        sec
        sbc     #24*8                  ; Player max Z 32 + grunt min Z 24.
        bra     @CheckZ
@Above:
        sec
        sbc     #32*8                  ; Grunt max Z 40 + player min Z 24.
@CheckZ:
        bmi     @Close
        cmp     a:gr_close_xy
        bcc     @Close
        beq     @Close
@Pursue:
        jsr     GruntMoveRandom
        and     #3
        dec
        beq     @Reroute
        lda     a:qce+QC_FIELD_IDEAL_YAW,y
        jsr     GruntStepIdealDirection
        bcc     @Reroute
@Close: rts
@Reroute:
        ; A failed direct step preserves ideal yaw and origin. Only the
        ; alternate-direction search needs the old octant and goal deltas.
        GRUNT_FIELD lda, QC_FIELD_IDEAL_YAW
        jsr     GruntAngleIndex
        .repeat 5
        lsr
        .endrepeat
        sta     a:gr_old_direction
        eor     #4
        sta     a:gr_reverse

; Try the target diagonal and preferred axes, continue the old heading, then
; scan the other octants. The turnaround is the final choice.
GruntNewChaseDirection:
        ldx     a:gr_goal_actor
.ifdef QC_PATROL_TOKEN
        bpl     :+
        txa
        and     #$7fff
        tax
        lda     f:GruntCorners,x
        sec
        GRUNT_FIELD sbc, QC_FIELD_ORIGIN
        sta     a:gr_goal_x
        lda     f:GruntCorners+2,x
        sec
        GRUNT_FIELD sbc, QC_FIELD_ORIGIN+2
        sta     a:gr_goal_y
        bra     @PatrolGoal
:
.endif
        lda     a:qce+QC_FIELD_ORIGIN+2,x
        sec
        GRUNT_FIELD sbc, QC_FIELD_ORIGIN+2
        sta     a:gr_goal_y
@PatrolGoal:
        lda     a:gr_goal_x
        jsr     GruntChaseAxis
        sta     a:gr_nav_x
        lda     a:gr_goal_y
        jsr     GruntChaseAxis
        bmi     :+
        clc
        adc     #2
:       sta     a:gr_nav_y
        ora     a:gr_nav_x
        bmi     @SingleAxis
        ; NW/SE add one octant to Y. NE/SW subtract one.
        lda     a:gr_nav_x
        eor     a:gr_nav_y
        cmp     #4
        lda     a:gr_nav_y
        bcc     :+
        inc
        bra     @TryDiagonal
:       dec
@TryDiagonal:
        jsr     GruntTryOctant
        bcc     @AxisOrder
        rts
@SingleAxis:
        ; Preserve the axis-order RNG draw. $ffff is neutral under AND.
        jsr     GruntMoveRandom
        lda     a:gr_nav_x
        and     a:gr_nav_y
        bra     @TryLastAxis
@AxisOrder:
        jsr     GruntMoveRandom
        lsr
        bcs     @Swap
        lda     a:gr_goal_y
        jsr     QCAbs
        sta     a:gr_nav_abs_y
        lda     a:gr_goal_x
        jsr     QCAbs
        cmp     a:gr_nav_abs_y
        bcs     @Axes
@Swap:
        ldx     a:gr_nav_x
        lda     a:gr_nav_y
        stx     a:gr_nav_y
        sta     a:gr_nav_x
@Axes:
        lda     a:gr_nav_x
        jsr     GruntTryOctant
        bcs     @Done
        lda     a:gr_nav_y
@TryLastAxis:
        jsr     GruntTryOctant
        bcs     @Done
        lda     a:gr_old_direction
        jsr     GruntTryOctant
        bcs     @Done
        jsr     GruntMoveRandom
        and     #1
        beq     @ScanUp
        lda     #7
        sta     a:gr_nav_scan
@Down:
        lda     a:gr_nav_scan
        jsr     GruntTryOctant
        bcs     @Done
        dec     a:gr_nav_scan
        bpl     @Down
        bra     @Reverse
@ScanUp:
        stz     a:gr_nav_scan
@Up:
        lda     a:gr_nav_scan
        jsr     GruntTryOctant
        bcs     @Done
        inc     a:gr_nav_scan
        lda     a:gr_nav_scan
        cmp     #8
        bcc     @Up
@Reverse:
        lda     a:gr_reverse
        jsr     GruntOctantYaw
        jsr     GruntStepDirection
        bcs     @Done
        lda     a:gr_old_direction
        jsr     GruntOctantYaw
        GRUNT_FIELD sta, QC_FIELD_IDEAL_YAW
@Done:  rts

GruntChaseAxis:
        bmi     @Negative
        cmp     #10*8+1
        bcc     @None
        lda     #0
        rts
@Negative:
        cmp     #.loword(-10*8)
        bcs     @None
        lda     #4
        rts
@None:  lda     #GRUNT_NO_DIRECTION
        rts

GruntTryOctant:
        cmp     #GRUNT_NO_DIRECTION
        beq     @Skip
        cmp     a:gr_reverse
        beq     @Skip
        jsr     GruntOctantYaw
        bra     GruntStepDirection
@Skip:  clc
        rts

GruntOctantYaw:
        asl
        tax
        lda     f:GruntChaseHeadings,x
        rts

.ifdef PLAYABLE_E1M1_STATEMENT_BATCH
        .pushseg
        .segment "RODATA"
.endif
GruntChaseHeadings:
        .word 0, 45*64, 90*64, 135*64, 180*64, 225*64, 270*64, 315*64
.ifdef PLAYABLE_E1M1_STATEMENT_BATCH
        .popseg
.endif

GruntMoveRandom:
        lda     a:gr_nav_random
        bne     :+
        lda     f:QC_RNG_TICK
        ora     #1
:       lsr
        bcc     :+
        eor     #$b400
:       sta     a:gr_nav_random
        xba
        rts

GruntStepDirection:
        GRUNT_FIELD sta, QC_FIELD_IDEAL_YAW
GruntStepIdealDirection:
        cmp     #360*64
        bcs     :+
        cmp     a:qce+QC_FIELD_ANGLES+2,y
        bne     :+
        stz     a:gr_turn_only
        bra     GruntSweepKnownSelf
:       jsr     GruntChangeYawKnown
        sec
        sbc     a:qce+QC_FIELD_IDEAL_YAW,y
        bpl     :+
        clc
        adc     #360*64
:       ; Turn only for an unsigned yaw difference strictly inside (45,315).
        sec
        sbc     #(45*64+1)
        cmp     #(315*64-45*64-1)
        lda     #0
        bcs     @Try
        inc
@Try:   sta     a:gr_turn_only
        lda     a:qce+QC_FIELD_IDEAL_YAW,y
        bra     GruntSweepKnownSelf

GruntTryMove:
        stz     a:gr_turn_only
GruntSweepMove:
        ldy     a:qcg+QC_GLOBAL_SELF
GruntSweepKnownSelf:
        pha
        lda     a:qce+QC_FIELD_FLAGS,y
        bit     #513                    ; FL_ONGROUND or FL_FLY
        bne     :+
        pla
        clc
        rts
:       pla
        ; Stock callers may pass yaw minus 90 or yaw plus 180. The
        ; positive range can cross the 16-bit sign bit, up to 540 degrees.
        cmp     #540*64
        bcc     :+
        adc     #360*64-1
:
        cmp     #360*64
        bcc     :+
        sbc     #360*64
:
.if .defined(PLAYABLE_GRUNT_DP) .and .defined(PLAYABLE_MAP_ID) .and (QC_GRUNT_COUNT > 0)
        sta     f:WRDIVL
        RW      a8
        lda     #90
        sta     f:WRDIVB
        RW      a16
        ; Y still indexes self from the flags check.
        .repeat 3, I
        lda     a:qce+QC_FIELD_ORIGIN+2*I,y
        asl
        sta     a:gr_move_base+2*I
.ifndef PLAYABLE_E1M2_WALK_FLOOR_BYTES
        sta     a:w_from+2*I
.endif
        .endrepeat
        lda     f:RDDIVL
.ifndef PLAYABLE_E1M1_M7_LATCH_RESTORE
        sta     a:gr_move_angle
.endif
        tax
.else
        jsr     GruntAngleIndex
        sta     a:gr_move_angle
        ldy     a:qcg+QC_GLOBAL_SELF
        .repeat 3, I
        lda     a:qce+QC_FIELD_ORIGIN+2*I,y
        asl
        sta     a:gr_move_base+2*I
        sta     a:w_from+2*I
        .endrepeat
        ldx     a:gr_move_angle
.endif
.ifdef PLAYABLE_E1M1_M7_LATCH_RESTORE
        ; Keep the signed Q6 distance in M7A for both axes. NMI restores
        ; the shared write latch from w_mul_a between the two stores.
        phy
        lda     a:gr_move_distance
        tay
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
.endif
        lda     f:CameraAngleCos,x
        jsr     GruntMoveComponent
        RW_assume a16i16
        clc
        adc     a:gr_move_base
        and     #$fffe
        sta     a:gr_move_target
.ifdef PLAYABLE_E1M1_M7_LATCH_RESTORE
        RW      a8
.else
        ldx     a:gr_move_angle
.endif
        lda     f:CameraAngleSin,x
        jsr     GruntMoveComponent
        RW_assume a16i16
        clc
        adc     a:gr_move_base+2
        and     #$fffe
        sta     a:gr_move_target+2
.ifdef PLAYABLE_E1M1_M7_LATCH_RESTORE
        ply
        ; ScragSweep needs Z in A and sets its own trace origin.
        lda     a:gr_move_base+4
.else
        lda     a:gr_move_base+4
        sta     a:w_from+4
.endif
.ifdef QC_SCRAG_FIRST
  .ifndef PLAYABLE_E1M1_M7_LATCH_RESTORE
        ldy     a:qcg+QC_GLOBAL_SELF
  .endif
        cpy     #QC_SCRAG_FIRST
        bcc     :+
        jmp     ScragSweep
:
.endif
.if .defined(PLAYABLE_E1M1_WALK_FLOOR_BYTES)
        jsl     E1M1WalkFloor
        bcs     @Grounded
.elseif .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and .defined(PLAYABLE_MAP_ID)
        jsr     GruntFlatFloor
        bcs     @Grounded
.elseif .defined(PLAYABLE_E1M2_WALK_FLOOR_BYTES)
        jsl     E1M2WalkFloor
        bcs     @Grounded
        ; Only the full trace needs the original XYZ copied to w_from.
        .repeat 3, I
        lda     a:gr_move_base+2*I
        sta     a:w_from+2*I
        .endrepeat
.endif
        jsr     GruntSweepAcross
        bcc     @Drop
        ; Rise at the old XY before sweeping across a step. A low ceiling
        ; limits the rise; the across sweep still must be entirely clear.
        lda     a:gr_move_base
        sta     a:w_to
        lda     a:gr_move_base+2
        sta     a:w_to+2
        lda     a:gr_move_base+4
        clc
        adc     #GRUNT_STEP
        sta     a:w_to+4
        jsr     WalkTrace
        lda     a:w_result+4
        cmp     a:gr_move_base+4
        beq     @Blocked
        sta     a:w_from+4
        jsr     GruntSweepAcross
        bcs     @Blocked
@Drop:
        lda     a:gr_move_target
        sta     a:w_from
        lda     a:gr_move_target+2
        sta     a:w_from+2
        lda     a:gr_move_base+4
        sec
        sbc     #GRUNT_STEP
        sta     a:w_to+4
        jsr     WalkTrace
        bcc     @Unsupported
        lda     a:w_normal+4
        bmi     @Unsupported
        cmp     #WALK_FLOOR_Z
        bcc     @Unsupported
        lda     a:w_result+4
        sta     a:gr_move_target+4
@Grounded:
        jsr     GruntClearOfPlayer
        bcc     @Blocked
        jsr     GruntCheckBottom
        bcc     @Unsupported
        jsr     GruntClearOfActors
        bcc     @Blocked
        lda     a:gr_turn_only
        bne     @Accepted
        jsr     GruntCommitMove
@Accepted:
        sec
        rts
@Unsupported:
        inc     a:grunt_unsupported_moves
@Blocked:
        inc     a:grunt_blocked_moves
        clc
        rts

.if .defined(PLAYABLE_E1M1_M7_LATCH_RESTORE) .and .defined(PLAYABLE_E1M1_VM_PBR_DISPATCH)
        ; Share the VM bank's bytecode slack without a long call.
        .pushseg
        .segment "BSP_QUAKEC_BYTECODE"
        .assert ^GruntMoveComponent = ^GruntSweepMove, lderror, "Movement multiply crosses a bank"
.endif
GruntMoveComponent:
.ifdef PLAYABLE_E1M1_M7_LATCH_RESTORE
        RW_assume a8i16
        ; A8 signed trig in [-64,64], Y16 distance, X16 angle unchanged.
        ; The wide Q6 path treats abs(-32768) as a signed multiplicand.
        cpy     #$8000
        bne     :+
        eor     #$ff
        inc
:       sta     f:M7B
        ; Two rounds (nearest Q6 away from zero, then +2 and ASR twice)
        ; reduce to (product + 159 + [product >= 0]) >> 8.
        lda     f:MPYH
        eor     #$80
        asl
        lda     f:MPYL
        adc     #159
        RW      a16
        lda     f:MPYM
        adc     #0
        cmp     #$2000                  ; Preserve the signed Q6 wrap at +32768.
        bne     :+
        lda     #$e000
:       rts
.else
        jsr     ShotgunSignedByte
        ldx     a:gr_move_distance
        stx     z:qc_rhs
        jsr     QCMulRound
        clc
        adc     #2
        cmp     #$8000
        ror
        cmp     #$8000
        ror
        rts
.endif

.if .defined(PLAYABLE_E1M1_M7_LATCH_RESTORE) .and .defined(PLAYABLE_E1M1_VM_PBR_DISPATCH)
        .popseg
.endif

GruntSweepAcross:
        lda     a:gr_move_target
        sta     a:w_to
        lda     a:gr_move_target+2
        sta     a:w_to+2
        lda     a:w_from+4
        sta     a:w_to+4
        jmp     WalkTrace

.if (.defined(PLAYABLE_E1M1_WALK_FLOOR_BYTES) = 0) .and .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and .defined(PLAYABLE_MAP_ID)
; Each row proves an empty horizontal segment and an immediate upward
; floor normal for the drop. Keep footprint, player and actor tests live.
.pushseg
.segment "BSP_QUAKEC_BYTECODE"
GruntFloorRows:
        .incbin "Data/PlayableGruntFloor.bin"
GruntFlatFloor:
        .assert GruntFlatFloor - GruntFloorRows = 4*10, error, "Expected four Q4 floor boxes"
        .assert ^GruntFlatFloor = ^GruntSweepMove, lderror, "Floor test crosses a bank"
        .assert GRUNT_STEP = 18*16, error, "Floor certificate requires the stock drop"
        RW_assume a16i16
        ldx     #0
@Row:
        lda     a:gr_move_base+4
        cmp     f:GruntFloorRows,x
        bne     @Next
        .repeat 2, axis
          .repeat 2, endpoint
            .if endpoint = 0
              lda  a:gr_move_base+2*axis
            .else
              lda  a:gr_move_target+2*axis
            .endif
            sec
            sbc   f:GruntFloorRows+2+4*axis,x
            cmp   f:GruntFloorRows+4+4*axis,x
            bcs   @Next
          .endrepeat
        .endrepeat
        QC_YIELD_COORDINATE_STREAM
        lda     a:gr_move_base+4
        sta     a:gr_move_target+4
        inc     a:w_impacts
        sec
        rts
@Next:
        txa
        clc
        adc     #10
        tax
        cpx     #4*10
        bcc     @Row
        clc
        rts
.popseg
.endif

GruntClearOfPlayer:
        lda     a:shot_player+QC_FIELD_SOLID
        beq     @Clear
        ldx     #2
@Axis:
        ; Bias the open Q4 interval to start at zero. Outside the widest
        ; hull no class lookup is needed. The comparison also handles -32768.
        lda     a:shot_player+QC_FIELD_ORIGIN,x
        asl
        sec
        sbc     a:gr_move_target,x
        clc
.ifdef QC_WIDE_FIRST
        adc     #(48*16-1)
        cmp     #(2*48*16-1)
        bcs     @Clear
        ldy     a:qcg+QC_GLOBAL_SELF
.ifdef QC_SCRAG_FIRST
        cpy     #QC_SCRAG_FIRST
        bcs     @Narrow
.endif
        cpy     #QC_WIDE_FIRST
        bcs     @Inside
@Narrow:
        sec
        sbc     #((48-32)*16)
.else
        adc     #(32*16-1)
.endif
        cmp     #(2*32*16-1)
        bcs     @Clear
@Inside:
        dex
        dex
        bpl     @Axis
        lda     a:shot_player+QC_FIELD_ORIGIN+4
        asl
        sec
        sbc     a:gr_move_target+4
        clc
        adc     #(56*16-1)
        cmp     #((56+64)*16-1)
        rts
@Clear: sec
        rts

GruntClearOfActors:
.if QC_GRUNT_COUNT = 0
        sec
        rts

.elseif .defined(PLAYABLE_E1M1_ACTOR_BOUNDS) && .defined(PLAYABLE_GRUNT_DP)
        ; Precompute mod-65536 lower bounds in DP and reject on X first.
        lda     a:gr_move_q3
        sec
  .if .defined(GR_NEXT) && !.defined(GR_BIN_MASK)
        sbc     #(32*8)                 ; Pre-decremented by 1 for C=0 loop invariant.
  .else
        sbc     #(32*8-1)
  .endif
        sta     z:gr_dp_box_x
        lda     a:gr_move_q3+2
        sec
        sbc     #(32*8-1)
        sta     z:gr_dp_box_y
        lda     a:gr_move_q3+4
        sec
        sbc     #(64*8-1)
        sta     z:gr_dp_box_z
        lda     a:qcg+QC_GLOBAL_SELF
        sta     z:gr_dp_self
  .if (QC_GRUNT_COUNT >= 4) && (.defined(GR_NEXT) = 0)
        .assert QC_GRUNT >= 4*QC_ENTITY_STRIDE, error, "Grunt unroll step underflows"
        ldx     #(QC_GRUNT_DROP - 4*QC_ENTITY_STRIDE)
        sec
@Check4:
        lda     a:qce+QC_FIELD_ORIGIN,x
        sbc     z:gr_dp_box_x
        cmp     #(32*16-1)
        bcc     @Hit0
@Next1:
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_ORIGIN,x
        sbc     z:gr_dp_box_x
        cmp     #(32*16-1)
        bcc     @Hit1
@Next2:
        lda     a:qce+2*QC_ENTITY_STRIDE+QC_FIELD_ORIGIN,x
        sbc     z:gr_dp_box_x
        cmp     #(32*16-1)
        bcc     @Hit2
@Next3:
        lda     a:qce+3*QC_ENTITY_STRIDE+QC_FIELD_ORIGIN,x
        sbc     z:gr_dp_box_x
        cmp     #(32*16-1)
        bcc     @Hit3
@Step4:
        txa
        sbc     #(4*QC_ENTITY_STRIDE)
        tax
        cmp     #(QC_GRUNT + (QC_GRUNT_COUNT .mod 4)*QC_ENTITY_STRIDE)
        bcs     @Check4
    .if (QC_GRUNT_COUNT .mod 4) > 0
        ldx     #(QC_GRUNT + ((QC_GRUNT_COUNT .mod 4) - 1)*QC_ENTITY_STRIDE)
        sec
@Tail:
        lda     a:qce+QC_FIELD_ORIGIN,x
        sbc     z:gr_dp_box_x
        cmp     #(32*16-1)
        bcs     @TailNext
        txy
        jsr     @VerifyY
        bcs     @TailNext
        rts
@TailNext:
        txa
        sbc     #QC_ENTITY_STRIDE
        tax
        cmp     #QC_GRUNT
        bcs     @Tail
    .endif
        sec
        rts
@Hit0:  txy
        jsr     @VerifyY
        bcs     @Next1
        rts
@Hit1:  txa
        adc     #QC_ENTITY_STRIDE
        tay
        jsr     @VerifyY
        bcs     @Next2
        rts
@Hit2:  txa
        adc     #(2*QC_ENTITY_STRIDE)
        tay
        jsr     @VerifyY
        bcs     @Next3
        rts
@Hit3:  txa
        adc     #(3*QC_ENTITY_STRIDE)
        tay
        jsr     @VerifyY
        bcs     @Step4
        rts
@VerifyY:
        lda     a:qce+QC_FIELD_SOLID,y
        beq     @ClearY
        cpy     z:gr_dp_self
        beq     @ClearY
        lda     a:qce+QC_FIELD_ORIGIN+2,y
        sec
        sbc     z:gr_dp_box_y
        cmp     #(32*16-1)
        bcs     @ClearY
        lda     a:qce+QC_FIELD_ORIGIN+4,y
        sec
        sbc     z:gr_dp_box_z
        cmp     #(64*16-1)
        bcs     @ClearY
        clc
        rts
@ClearY:
        sec
        rts
  .elseif .defined(GR_BIN_MASK)
        .include "quake/GruntActorBins.i"
  .elseif .defined(GR_NEXT)
        ; 2x X/Y ping-pong walk with C=0 invariant (cpy/cpx < QC_GRUNT_DROP leaves C=0).
        ldx     #QC_GRUNT
        clc
@Check:
        lda     a:qce+QC_FIELD_ORIGIN,x
        sbc     z:gr_dp_box_x
        cmp     #(32*16-1)
        bcc     @HitX
@NextX:
        ldy     a:qce+GR_NEXT,x
        cpy     #QC_GRUNT_DROP
        bcs     @Done
@CheckY:
        lda     a:qce+QC_FIELD_ORIGIN,y
        sbc     z:gr_dp_box_x
        cmp     #(32*16-1)
        bcc     @HitY
@NextY:
        ldx     a:qce+GR_NEXT,y
        cpx     #QC_GRUNT_DROP
        bcc     @Check
@Done:
        rts
@HitX:
        lda     a:qce+QC_FIELD_SOLID,x
        beq     @NextX
        cpx     z:gr_dp_self
        beq     @NextX
        lda     a:qce+QC_FIELD_ORIGIN+2,x
        sec
        sbc     z:gr_dp_box_y
        cmp     #(32*16-1)
        bcs     @NextX
        lda     a:qce+QC_FIELD_ORIGIN+4,x
        sec
        sbc     z:gr_dp_box_z
        cmp     #(64*16-1)
        bcs     @NextX
        clc
        rts
@HitY:
        lda     a:qce+QC_FIELD_SOLID,y
        beq     @NextY
        cpy     z:gr_dp_self
        beq     @NextY
        lda     a:qce+QC_FIELD_ORIGIN+2,y
        sec
        sbc     z:gr_dp_box_y
        cmp     #(32*16-1)
        bcs     @NextY
        lda     a:qce+QC_FIELD_ORIGIN+4,y
        sec
        sbc     z:gr_dp_box_z
        cmp     #(64*16-1)
        bcs     @NextY
        clc
        rts
  .else
        ldx     #QC_GRUNT
@Check:
        lda     a:qce+QC_FIELD_ORIGIN,x
        sec
        sbc     z:gr_dp_box_x
        cmp     #(32*16-1)
        bcs     @NextCarry
        lda     a:qce+QC_FIELD_SOLID,x
        beq     @Next
        cpx     z:gr_dp_self
        beq     @Next
        lda     a:qce+QC_FIELD_ORIGIN+2,x
        sec
        sbc     z:gr_dp_box_y
        cmp     #(32*16-1)
        bcs     @NextCarry
        lda     a:qce+QC_FIELD_ORIGIN+4,x
        sec
        sbc     z:gr_dp_box_z
        cmp     #(64*16-1)
        bcs     @NextCarry
        clc
        rts
@Next:  txa
        clc
        adc     #QC_ENTITY_STRIDE
        tax
        cmp     #QC_GRUNT_DROP
        bcc     @Check
        sec
        rts
@NextCarry:
        txa
        adc     #(QC_ENTITY_STRIDE-1)
        tax
        cmp     #QC_GRUNT_DROP
        bcc     @Check
        sec
        rts
  .endif

.else
        ldx     #QC_GRUNT
@Check:
        lda     a:qce+QC_FIELD_SOLID,x
        beq     @Next
        cpx     a:qcg+QC_GLOBAL_SELF
        beq     @Next
        .repeat 3, I
        lda     a:qce+QC_FIELD_ORIGIN+2*I,x
        sec
        sbc     a:gr_move_q3+2*I
.ifdef PLAYABLE_E1M1_ACTOR_BOUNDS
        ; Bias the strict signed interval into one unsigned comparison.
        clc
        adc     #((32+32*(I=2))*8-1)
        cmp     #((32+32*(I=2))*16-1)
.else
        jsr     QCAbs
        cmp     #((32+32*(I=2))*8)
.endif
        bcs     @Next
        .endrepeat
        clc
        rts
@Next:  txa
        clc
        adc     #QC_ENTITY_STRIDE
        tax
        cmp     #QC_GRUNT_DROP
        bcc     @Check
        sec
        rts

.endif
; Check the stock center and footprint corners against the point BSP.
; All corners must find ground within 18 units below the center's support.
.ifdef QC_SCRAG_FIRST
; SV_movestep tries the enemy-relative altitude first. If the hull or
; another actor blocks the move, sweep again horizontally at the old Z.
ScragSweep:
        sta     a:gr_move_target+4
        ldx     a:qce+QC_FIELD_ENEMY,y
        beq     @Try
        lda     a:qce+QC_FIELD_ORIGIN+4,y
        sec
        sbc     a:qce+QC_FIELD_ORIGIN+4,x
        bmi     @Rise
        cmp     #30*8
        bcc     @Rise
        cmp     #40*8+1
        bcc     @Try
        lda     a:gr_move_base+4
        sbc     #8*16
        bra     @Target
@Rise:  lda     a:gr_move_base+4
        clc
        adc     #8*16
@Target:
        sta     a:gr_move_target+4
@Try:   ldx     #4
@Axis:  lda     a:gr_move_base,x
        sta     a:w_from,x
        lda     a:gr_move_target,x
        sta     a:w_to,x
        dex
        dex
        bpl     @Axis
        jsr     WalkTrace
        bcs     @Retry
        jsr     GruntClearOfPlayer
        bcc     @Retry
        jsr     GruntMoveQ3
        jsr     GruntClearOfActors
        bcc     @Retry
        lda     a:gr_turn_only
        bne     @Done
        jsr     GruntCommitMove
@Done:  sec
        rts
@Retry: lda     a:gr_move_base+4
        cmp     a:gr_move_target+4
        bne     @Target
        inc     a:grunt_blocked_moves
        clc
        rts
GruntMoveQ3:
.else
GruntCheckBottom:
.endif
.ifdef PLAYABLE_E1M2_FOOTING_BYTES
        .repeat 3, I
        lda     a:gr_move_target+2*I
        inc
        cmp     #$8000
        ror
        sta     a:gr_move_q3+2*I
        .endrepeat
.else
        ldx     #4
@Convert:
        lda     a:gr_move_target,x
        inc
        cmp     #$8000
        ror
        sta     a:gr_move_q3,x
        dex
        dex
        bpl     @Convert
.endif
.ifdef QC_SCRAG_FIRST
        rts
GruntCheckBottom:
        jsr     GruntMoveQ3
.endif
        lda     a:gr_move_q3+4
        sec
        sbc     #24*8
        sta     a:gr_foot_z
.ifdef PLAYABLE_E1M1_FOOTING
        stz     a:gr_foot_index
        jsl     ShotSupportCertificate
        bcc     @Foot
        rts
.elseif .defined(PLAYABLE_E1M2_FOOTING_BYTES)
        sta     a:w_from+4
        lda     a:gr_move_q3
        sta     a:w_from
        lda     a:gr_move_q3+2
        sta     a:w_from+2
        ldy     a:qcg+QC_GLOBAL_SELF
        lda     #128
  .ifdef QC_WIDE_FIRST
        cpy     #QC_WIDE_FIRST
        bcc     :+
        asl
:
  .endif
        jsl     E1M2Footing
        bcc     @MissFooting
        rts
@MissFooting:
        stz     a:gr_foot_index
        lda     a:w_from
        sta     a:w_to
        lda     a:w_from+2
        sta     a:w_to+2
        lda     a:gr_foot_z
        sec
        sbc     #36*8
        sta     a:w_to+4
        bra     @Trace
.else
        ldx     #0
        stx     a:gr_foot_index
.endif
@Foot:
        ldx     a:gr_foot_index
        lda     f:GruntFootOffsets,x
.ifdef QC_WIDE_FIRST
        ldy     a:qcg+QC_GLOBAL_SELF
        cpy     #QC_WIDE_FIRST
        bcc     :+
        asl
:
.endif
        clc
        adc     a:gr_move_q3
        sta     a:w_from
        sta     a:w_to
        lda     f:GruntFootOffsets+2,x
.ifdef QC_WIDE_FIRST
        cpy     #QC_WIDE_FIRST
        bcc     :+
        asl
:
.endif
        clc
        adc     a:gr_move_q3+2
        sta     a:w_from+2
        sta     a:w_to+2
        lda     a:gr_foot_z
        sta     a:w_from+4
        sec
        sbc     #36*8
        sta     a:w_to+4
.ifdef PLAYABLE_E1M1_CORNER_SUPPORT
        lda     a:gr_foot_index
        beq     :+
        jsl     ShotCornerSupportCertificate
        bcs     @Next
:
.elseif .defined(PLAYABLE_E1M2_FOOTING_Z_SPAN)
        ; Only corners reach this lookup. A hit within 18 units of
        ; the feet satisfies the drop limit for any supported center.
  .ifndef QC_WIDE_FIRST
        ldy     a:qcg+QC_GLOBAL_SELF
  .endif
        jsl     E1M2Corner
        bcs     @Next
.endif
@Trace:
        jsr     ShotHull::WalkTrace
        bcc     @Unsupported
        lda     a:gr_foot_index
        bne     @Corner
        lda     a:w_result+4
        sec
        sbc     #18*8
        sta     a:gr_min_support
        bra     @Next
@Corner:
        lda     a:w_result+4
        sec
        sbc     a:gr_min_support
        bmi     @Unsupported
@Next:
        lda     a:gr_foot_index
        clc
        adc     #4
        sta     a:gr_foot_index
        cmp     #20
        bcc     @Foot
        sec
        rts
@Unsupported:
        clc
        rts

.if .defined(PLAYABLE_E1M1_CORNER_SUPPORT) .or .defined(PLAYABLE_E1M1_TRACE_LAYOUT)
        .pushseg
        .segment "BSP_CPU_FOOTING_LOOKUP"
.elseif .defined(PLAYABLE_E1M2_SHOT_STATIC_FIRST)
        .pushseg
        .segment "BSP_CPU_SHOT_COMPILED"
.endif
GruntFootOffsets:
        .word 0, 0, .loword(-128), .loword(-128), .loword(-128), 128
        .word 128, .loword(-128), 128, 128
.if .defined(PLAYABLE_E1M1_CORNER_SUPPORT) .or .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .or .defined(PLAYABLE_E1M2_SHOT_STATIC_FIRST)
        .popseg
.endif

.ifdef PLAYABLE_E1M1_WALK_FLOOR_BYTES
        .include "quake/E1M1WalkFloor.s"
.endif
.ifdef PLAYABLE_E1M2_FOOTING_BYTES
        .include "quake/E1M2Footing.s"
.endif
.ifdef PLAYABLE_E1M2_WALK_FLOOR_BYTES
        .include "quake/E1M2WalkFloor.s"
.endif

GruntCommitMove:
        inc     a:grunt_moves
        lda     a:qcg+QC_GLOBAL_SELF
        jsr     GruntCounterIndex
        inc     a:gr_actor_moves,x
        lda     a:gr_move_target+4
        sec
        sbc     a:gr_move_base+4
        cmp     #16
        bcc     :+
        bmi     :+
        inc     a:grunt_steps_up
:
GruntStoreOrigin:
        ldy     a:qcg+QC_GLOBAL_SELF
.ifdef GR_BIN_MASK
        lda     a:gr_move_q3
        eor     a:qce+QC_FIELD_ORIGIN,y
        and     #(GR_BIN_MASK << 8)
        beq     :+
        sta     f:GrBinDirty
:
.endif
        .repeat 3, I
        lda     a:gr_move_q3+2*I
        tax
        sta     a:qce+QC_FIELD_ORIGIN+2*I,y
        clc
        adc     a:qce+QC_FIELD_MINS+2*I,y
        sec
        sbc     #8
        sta     a:qce+QC_FIELD_ABSMIN+2*I,y
        txa
        clc
        adc     a:qce+QC_FIELD_MAXS+2*I,y
        clc
        adc     #8
        sta     a:qce+QC_FIELD_ABSMAX+2*I,y
        .endrepeat
.ifdef QC_PATROL_TOKEN
        lda     a:qce+QC_FIELD_ENEMY,y
        bne     @Done
        lda     a:qce+QC_FIELD_MOVETARGET,y
        bpl     @Done
        jmp     GruntTouchCorner
@Done:
.endif
        rts

.ifdef QC_PATROL_TOKEN
.include "quake/GruntPatrol.s"
.endif
