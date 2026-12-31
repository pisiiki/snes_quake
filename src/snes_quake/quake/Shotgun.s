; Cartridge host for the stock starting shotgun. Coordinates in the shooting
; callback use rebased Q3; VM time, directions and player scalars stay Q6.
ShotgunService:
.ifdef QC_CASTLE_EMITTERS
        ; NailFlightTick can damage the player before GruntTick.
        lda     a:shot_player+QC_FIELD_HEALTH
        sta     a:gr_old_health
.endif
.if .defined(QC_CAMPAIGN_ITEMS) || .defined(QC_E1M4_LIFTS)
        jsr     PowerupServiceTrack
.endif
        lda     a:shot_clock
        cmp     #BSP_WEAPON_LIVE_TICKS
        bcs     @Ready
.ifdef QC_QUEUED_INPUT
        adc     #QC_INPUT_VBLANKS
        cmp     #BSP_WEAPON_LIVE_TICKS
        bcc     :+
        lda     #BSP_WEAPON_LIVE_TICKS
:
        sta     a:shot_clock
.else
        inc     a:shot_clock
.endif
@Ready:
        lda     f:QC_INPUT_MENU_OPEN
        ora     f:QC_INPUT_RELEASE_GATE
        bne     ShotgunServiceDone
.if .defined(QC_NAIL_COUNT) || .defined(QC_CAMPAIGN_ITEMS)
        lda     a:.loword(nail_active)
        beq     :+
        jsr     NailFlightTick
:
.endif
.if .defined(QC_QUEUED_INPUT) .and .defined(PLAYABLE_RECORDED_TAPE)
        jsl     GameplayApplyRecordedWeapon
.endif
        lda     f:QC_INPUT_BUTTONS
.ifdef QC_QUEUED_INPUT
        ldx     a:.loword(axe_selected)
        beq     :+
        jmp     AxeService
:
.endif
.if .defined(QC_NAIL_COUNT) || .defined(QC_CAMPAIGN_ITEMS)
        ldx     a:shot_player+QC_FIELD_WEAPON
        cpx     #4*64
        bne     :+
        jmp     NailFireTick
:
.endif
        and     #JOY_L
        beq     ShotgunServiceDone
        lda     a:shot_player+QC_FIELD_HEALTH
        beq     ShotgunServiceDone
        bmi     ShotgunServiceDone
        lda     a:shot_player+QC_FIELD_AMMO_SHELLS
.ifdef QC_SSG_SOUND
        bne     :+
        lda     a:shot_player+QC_FIELD_WEAPON
        cmp     #2*64
        bne     ShotgunServiceDone
        jsl     SuperShotgunEmpty
        rts
:
.else
        beq     ShotgunServiceDone
.endif
        lda     a:grunt_clock
        cmp     a:shot_player+QC_FIELD_ATTACK_FINISHED
        bcc     ShotgunServiceDone
        jsr     ShotgunFireBegin
ShotgunFireEnd:
        rts
ShotgunServiceDone:
        rts

.ifdef QC_QUEUED_INPUT
AxeService:
        pha
        lda     a:shot_player+QC_FIELD_HEALTH
        beq     @Dead
        bmi     @Dead
        lda     a:.loword(axe_pending)
        beq     @Attack
        lda     a:shot_clock
        cmp     #12                     ; Third stock pose, 0.2 seconds.
        bcc     @Attack
        stz     a:.loword(axe_pending)
        lda     a:grunt_clock
        sta     a:qcg+QC_GLOBAL_TIME
        lda     #QC_ENTITY_STRIDE
        sta     a:qcg+QC_GLOBAL_SELF
        stz     a:qcg+QC_GLOBAL_OTHER
        lda     f:yaw_index
        and     #CAMERA_ANGLE_MASK
        sta     a:shot_yaw
        lda     f:pitch_level
        and     #CAMERA_ANGLE_MASK
        sta     a:shot_pitch
        lda     #4096
        sta     z:qc_budget
        lda     #QC_AXE_FUNCTION
        jsr     QuakeCInvokeOuter
        jsr     GruntPublishPose
@Attack:
        pla
        and     #JOY_L
        beq     @Done
        lda     a:grunt_clock
        cmp     a:shot_player+QC_FIELD_ATTACK_FINISHED
        bcc     @Done
        clc
        adc     #32                     ; Stock half-second cooldown in Q6.
        sta     a:shot_player+QC_FIELD_ATTACK_FINISHED
        stz     a:shot_clock
        inc     a:.loword(axe_pending)
        inc     a:.loword(axe_swings)
.ifdef QC_POWERUP_COUNT
        jsl     PowerupAttack
.endif
        lda     #8
        jmp     GameplayPlaySound
@Dead:
        stz     a:.loword(axe_pending)
        pla
@Done:
        rts
.endif

ShotgunFireBegin:
        sta     a:qcg+QC_GLOBAL_TIME
        lda     #QC_ENTITY_STRIDE
        sta     a:qcg+QC_GLOBAL_SELF
        stz     a:qcg+QC_GLOBAL_OTHER
        lda     #64
        sta     a:shot_player+QC_FIELD_BUTTON0
        lda     f:yaw_index
        and     #CAMERA_ANGLE_MASK
        sta     a:shot_yaw
        lda     f:pitch_level
        and     #CAMERA_ANGLE_MASK
        sta     a:shot_pitch
        lda     #4096
        sta     z:qc_budget
        lda     #QC_WEAPON_FRAME
        jsr     QuakeCInvokeOuter
        stz     a:shot_clock
        jmp     GruntPublishPose

ShotgunBuiltin:
        cmp     #.loword(-1)
        bne     :+
        jmp     ShotgunMakeVectors
:       cmp     #.loword(-7)
        beq     ShotgunRandom
        cmp     #.loword(-9)
        bne     :+
        jmp     GruntNormalize
:
        cmp     #.loword(-16)
        bne     :+
        jmp     ShotgunTrace
:       cmp     #.loword(-44)
        beq     ShotgunAim
        cmp     #.loword(-52)
        beq     ShotgunWriteByte
        cmp     #.loword(-56)
        beq     ShotgunWriteCoord
        jmp     QuakeCTrap

ShotgunRandom:
        lda     a:shot_rng
        bne     :+
        lda     f:QC_RNG_TICK
        ora     #1
:       lsr
        bcc     :+
        eor     #$b400
:       sta     a:shot_rng
        xba
        and     #63
        sta     a:qcg+2
        rts

ShotgunAim:
.ifdef QC_STOCK_AIM
        jsl     PlayerAim
        rts
.endif
ShotgunForward:
        ; Straight or untargeted shots keep the current forward vector.
        ldx     #4
@Copy:
        lda     a:qcg+QC_GLOBAL_FORWARD,x
        sta     a:qcg+2,x
        dex
        dex
        bpl     @Copy
        rts

ShotgunWriteByte:
.ifdef QC_IMPACT_ROW
        jsl     CombatImpactByte
.endif
        ; Consume the stock SVC_TEMPENTITY and TE_GUNSHOT bytes locally.
        inc     a:shot_effect_word
        rts
ShotgunWriteCoord:
.ifdef QC_IMPACT_ROW
        jsl     CombatImpactCoord
.endif
        inc     a:shot_effect_word
        lda     a:shot_effect_word
        cmp     #5
        bne     :+
        lda     a:qcg+QC_GLOBAL_SELF
        cmp     #QC_ENTITY_STRIDE
        bne     :+
.ifdef QC_QUEUED_INPUT
        ldx     a:.loword(axe_selected)
        bne     :+
.endif
        inc     a:.loword(shotgun_impact_events)
:       rts

ShotgunMakeVectors:
        lda     a:qcg+QC_GLOBAL_SELF
        cmp     #QC_GRUNT
        bcc     @Player
        cmp     #QC_GRUNT_DROP
        bcs     @Player
        lda     a:qcg+10
        jsr     GruntAngleIndex
        sta     a:shot_yaw
        lda     a:qcg+8
        beq     :+
        jsr     GruntAngleIndex
        jsr     QCNegate
        and     #CAMERA_ANGLE_MASK
:       sta     a:shot_pitch
@Player:
        ldx     a:shot_yaw
        lda     f:CameraAngleSin,x
        jsr     ShotgunSignedByte
        sta     a:shot_yaw_sin
        sta     a:qcg+QC_GLOBAL_RIGHT
        lda     f:CameraAngleCos,x
        jsr     ShotgunSignedByte
        sta     a:shot_yaw_cos
        jsr     QCNegate
        sta     a:qcg+QC_GLOBAL_RIGHT+2
        stz     a:qcg+QC_GLOBAL_RIGHT+4
        ldx     a:shot_pitch
        lda     f:CameraAngleCos,x
        jsr     ShotgunSignedByte
        sta     a:shot_pitch_cos
        sta     a:qcg+QC_GLOBAL_UP+4
        lda     f:CameraAngleSin,x
        jsr     ShotgunSignedByte
        sta     a:qcg+QC_GLOBAL_FORWARD+4
        jsr     QCNegate
        sta     a:shot_pitch_sin
        bne     @ReadPitchCos
        lda     a:shot_pitch_cos
        cmp     #64
        bne     @ScaleForward
        ; Q6 unity leaves both yaw components unchanged. Keep the UP
        ; multiplies, which also establish the caller's arithmetic scratch.
        lda     a:shot_yaw_cos
        sta     a:qcg+QC_GLOBAL_FORWARD
        lda     a:shot_yaw_sin
        sta     a:qcg+QC_GLOBAL_FORWARD+2
        bra     @ProjectUp
@ReadPitchCos:
        lda     a:shot_pitch_cos
@ScaleForward:
        sta     z:qc_rhs
        lda     a:shot_yaw_cos
        jsr     QCMulRound
        sta     a:qcg+QC_GLOBAL_FORWARD
        lda     a:shot_yaw_sin
        jsr     QCMulRound
        sta     a:qcg+QC_GLOBAL_FORWARD+2
@ProjectUp:
        lda     a:shot_pitch_sin
        sta     z:qc_rhs
        lda     a:shot_yaw_cos
        jsr     QCMulRound
        sta     a:qcg+QC_GLOBAL_UP
        lda     a:shot_yaw_sin
        jsr     QCMulRound
        sta     a:qcg+QC_GLOBAL_UP+2
        rts
ShotgunSignedByte:
        and     #$ff
        cmp     #$80
        bcc     :+
        ora     #$ff00
:       rts

; E1M1 and E1M2 only trigger shot switches when no actor wins. Find the
; closest actor first, then test the world up to and including that hit.
.if .defined(QC_CASTLE_SHOT_GROUP) .and .defined(PLAYABLE_POINT_SIGHT_CACHE)
SHOT_ACTOR_LIMIT = 1
.elseif .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_LARGE_DISTANCE_CACHE)
SHOT_ACTOR_LIMIT = 1
.endif

ShotgunTrace:
.ifdef QC_SECRET_DOOR_COUNT
        stz     a:qc_sd_source
.endif
        stz     a:shot_effect_word
        lda     a:qcg+QC_GLOBAL_SELF
        cmp     #QC_ENTITY_STRIDE
        bne     @Load
.ifdef QC_QUEUED_INPUT
        ldx     a:.loword(axe_selected)
        bne     @Load
.endif
        inc     a:.loword(shotgun_pellets)
@Load:
        ldx     #4
@Args:
        lda     a:qcg+8,x
        sta     a:w_from,x
        lda     a:qcg+14,x
        sta     a:w_to,x
        dex
        dex
        bpl     @Args
.ifdef SHOT_ACTOR_LIMIT
        lda     #4096
        sta     z:w_lo
        stz     a:qcg+QC_GLOBAL_TRACE_ENT
        jsr     GruntTraceActor
        lda     a:qcg+QC_GLOBAL_TRACE_ENT
        beq     @World
        QC_YIELD_COORDINATE_STREAM
.ifdef PLAYABLE_E1M1_WALK_RESUME_BYTES
        ; Bounded rays bypass the full-ray cache, but still need current
        ; moving-plane ranks when a door changed since the previous trace.
        .include "quake/TraceResultCacheCheck.i"
.endif
.ifdef E1M2_ACTOR_ROOM_COUNT
        jsl     TryE1M2ActorRoom
        bcs     @ActorClear
.endif
        jsr     ShotHull::WalkTraceToActor
        bcs     @WorldResult
@ActorClear:
        jmp     @TakeFraction
@World:
.endif
.ifdef PLAYABLE_POINT_SIGHT_CACHE
        jsr     ShotHull::WalkSightTrace
.else
        jsr     ShotHull::WalkTrace
.endif
@WorldResult:
        stz     a:qcg+QC_GLOBAL_TRACE_ENT
        bcs     :+
        lda     #4096
        sta     z:w_lo
        bra     @Actor
:       lda     z:w_node
.ifdef QC_SECRET_DOOR_COUNT
        sta     a:qc_sd_source
.endif
.ifdef QC_E1M3_GOLD_KEY
        cmp     #QC_E1M3_SHOT_TERMINAL
        bne     :+
        lda     a:qcg+QC_GLOBAL_SELF
        cmp     #QC_ENTITY_STRIDE
        bne     @Actor
        inc     a:qc_e1m3_stair_button_hit
        bra     @Actor
:
.endif
        cmp     #$fffd
        bne     :+
        lda     #QC_DOOR
        bra     @Entity
:       cmp     #$fffc
        bne     @Actor
        lda     #QC_BUTTON
@Entity:
        sta     a:qcg+QC_GLOBAL_TRACE_ENT
@Actor:
.ifndef SHOT_ACTOR_LIMIT
        jsr     GruntTraceActor
.endif
.ifdef QC_CASTLE_SHOT_GROUP
        ; A nearer actor wins even when the point hull found the switch.
        lda     z:w_node
        cmp     #QC_CASTLE_SHOT_TERMINAL
        bne     :+
        lda     a:qcg+QC_GLOBAL_TRACE_ENT
        ora     a:qcg+20
        ora     a:qc_castle_button
        bne     :+
        lda     z:w_lo
        cmp     #4096
        bcs     :+
        lda     a:qcg+QC_GLOBAL_SELF
        cmp     #QC_ENTITY_STRIDE
        bne     :+
        inc     a:qc_castle_button
        lda     #6                      ; buttons/airbut1.wav
        jsl     GameplayPlayTrackLong
:
.endif
.ifdef QC_SECRET_DOOR_COUNT
        jsr     QCSecretDoorShot
.endif
.ifdef QC_CASTLE_PANEL
        lda     z:w_node
        cmp     #QC_CASTLE_PANEL_TERMINAL
        bne     @PanelDone
        lda     a:qcg+QC_GLOBAL_TRACE_ENT
        ora     a:qcg+20
        ora     a:qc_castle_panel
        bne     @PanelDone
        lda     z:w_lo
        cmp     #4096
        bcs     @PanelDone
        lda     a:qcg+QC_GLOBAL_SELF
        cmp     #QC_ENTITY_STRIDE
        beq     @PanelHit
        cmp     #QC_GRUNT_DROP
        bne     @PanelDone
        lda     a:qcg+26
        cmp     #QC_ENTITY_STRIDE
        bne     @PanelDone
@PanelHit:
        inc     a:qc_castle_panel
        lda     #64                     ; latch, then motion on the same channel
        jsl     GameplayPlayTrackLong
        lda     #63
        jsl     GameplayPlayTrackLong
@PanelDone:
.endif
@TakeFraction:
        lda     z:w_lo
        cmp     #4096
        bcs     @Miss
        lda     a:qcg+QC_GLOBAL_SELF
        cmp     #QC_ENTITY_STRIDE
        bne     @Fraction
.ifdef QC_QUEUED_INPUT
        ldx     a:.loword(axe_selected)
        beq     @PelletHit
        ldx     a:qcg+QC_GLOBAL_TRACE_ENT
        beq     @Fraction
        lda     a:qce+QC_FIELD_TAKEDAMAGE,x
        beq     @Fraction
        inc     a:.loword(axe_hits)
        bra     @Fraction
@PelletHit:
.endif
        inc     a:.loword(shotgun_hits)
@Fraction:
        lda     z:w_lo
        .repeat 6
        lsr
        .endrepeat
        cmp     #64
        bcc     @Result
        lda     #63
        bra     @Result
@Miss:
        lda     #64
@Result:
        sta     a:qcg+QC_GLOBAL_TRACE_FRACTION
        ldx     #4
@Vector:
        lda     a:w_result,x
        sta     a:qcg+QC_GLOBAL_TRACE_ENDPOS,x
        lda     a:w_normal,x
        xba
        jsr     ShotgunSignedByte
        sta     a:qcg+QC_GLOBAL_TRACE_NORMAL,x
        dex
        dex
        bpl     @Vector
        rts

ShotgunFired:
        inc     a:.loword(shotgun_shots)
        RW_push set:a8
        lda     #3
        sta     f:shotgun_flash
        RW_pull
.if .defined(QC_NAIL_COUNT) || .defined(QC_CAMPAIGN_ITEMS)
        jmp     NailShotgunSound
.else
        lda     #0
.endif
GameplayPlaySound:
        jsl     GameplayPlaySoundLong
        rts

GameplayPlayBodySound:
        inc     a:.loword(quakec_sounds)
        ; Port 0 sends a body cue. Port 2's read direction echoes its token.
        RW_push set:a8
        pha
.if .defined(PLAYABLE_MAP_ID) && .defined(QC_E1M1_TELEPORT)
        jsl     IndustrialPrepareBody
.endif
        lda     f:SMPIO2
        inc
        and     #GAMEPLAY_BODY_TOKEN
        ora     1,s
        sta     f:SMPIO0
        pla
        RW_pull
        rts

QCOpGreater:
        jsr     QCSignedCompare
        bcc     @False
        beq     @False
        jmp     QCTrue
@False:
        jmp     QCFalse
QCOpLessEqual:
        jsr     QCSignedCompare
        bcc     @True
        beq     @True
        jmp     QCFalse
@True:
        jmp     QCTrue
QCOpBitOr:
        jsr     QCOperands
        ora     a:qcg,y
        and     #$ffc0
        jmp     QCStoreResult
QCOpSub:
        jsr     QCOperands
        sec
        sbc     a:qcg,y
        jmp     QCStoreResult
QCOpAddVector:
        QC_LOAD_AB_XY 1
.ifdef PLAYABLE_E1M1_LAZY_QC_OPERANDS
        sty     z:qc_b
.endif
        .repeat 3, I
        lda     a:qcg+I*2,x
        clc
        adc     a:qcg+I*2,y
        ldy     z:qc_c
        sta     a:qcg+I*2,y
        ldy     z:qc_b
        .endrepeat
        jmp     QuakeCDispatch
QCOpState:
.ifdef PLAYABLE_E1M1_LAZY_QC_OPERANDS
        QC_LOAD_AB_XY 0
        sty     z:qc_b
        txy
        ldx     a:qcg+QC_GLOBAL_SELF
.else
        ldx     a:qcg+QC_GLOBAL_SELF
        ldy     z:qc_a
.endif
        lda     a:qcg,y
        sta     a:qce+QC_FIELD_FRAME,x
        lda     a:qcg+QC_GLOBAL_TIME
        clc
        adc     #6                      ; 0.1 seconds in Q6.
        sta     a:qce+QC_FIELD_NEXTTHINK,x
        ldy     z:qc_b
        lda     a:qcg,y
        sta     a:qce+QC_FIELD_THINK,x
        jmp     QuakeCDispatch
QCOpMul:
        jsr     QCOperands
        pha
        lda     a:qcg,y
        sta     z:qc_rhs
        pla
        jsr     QCMulRound
        jmp     QCStoreResult

QCMulRound:
.if .defined(PLAYABLE_MAP_ID) .and .defined(PLAYABLE_E1M1_LAZY_QC_OPERANDS) .and .defined(PLAYABLE_E1M1_M7_LATCH_RESTORE)
        ; Fast PPU Mode 7 signed 16x8 multiply (zero wait states). Preserves Y
        ; and z:qc_rhs. Stores M7A operand in z:w_mul_a for NMI latch restore.
        tax
        beq     @ZeroRet
        lda     z:qc_rhs
        beq     @ZeroRet
        clc
        adc     #$007f
        cmp     #$00ff
        bcs     @TryWideM7
        txa
        clc
        adc     #$007f
        cmp     #$00ff
        bcs     @TryWideM7
        stx     z:w_mul_a
        RW      a8
        txa
        sta     f:M7A
        lda     z:w_mul_a+1
        sta     f:M7A
        lda     z:qc_rhs
        sta     f:M7B
        RW      a16
        lda     f:MPYL
        bmi     @Neg8
        clc
        adc     #$0020
        asl
        asl
        xba
        and     #$00ff
        rts
@Neg8:
        clc
        adc     #$001f
        bpl     @ZeroRet8
        asl
        asl
        xba
        ora     #$ff00
        rts
@ZeroRet8:
        lda     #0
@ZeroRet:
        rts
@TryWideM7:
        jsl     QCMulWideM7
        bcs     @ZeroRet
        ; Rare fallback: both |lhs| and |rhs| outside [-128, +127]. X still holds lhs.
        txa
        eor     z:qc_rhs
        sta     z:qc_sign
        lda     z:qc_rhs
        bpl     :+
        eor     #$ffff
        inc
:       sta     z:qc_factor
        txa
        bpl     :+
        eor     #$ffff
        inc
:       ldx     z:qc_factor
        jsr     WalkMultiply
        .assert w_mul_high = w_mul_low+2, error, "Walk product must be contiguous"
        lda     z:w_mul_low+1
        asl
        asl
        sta     z:qc_prod_lo
        lda     z:w_mul_low
        and     #$00ff
        .repeat 6
        lsr
        .endrepeat
        adc     z:qc_prod_lo
        ldx     z:qc_sign
        bpl     @WideDone
        eor     #$ffff
        inc
@WideDone:
        rts

.ifndef PLAYABLE_E1M1_LINKED_AI_BLOCKS
QCMulRoundFar:
        jsr     QCMulRound
        rtl
.endif
.elseif .defined(PLAYABLE_MAP_ID) .and .defined(PLAYABLE_E1M1_LAZY_QC_OPERANDS)
        cmp     #0
        bne     :+
@ZeroRet:
        rts
:
        ; Inline QCAbsOperands + QCApplySign with |lhs| in X (zero WRAM qc_lo)
        ; and WRMPY wait overlapped with qc_sign load. Preserves Y.
        tax
        eor     z:qc_rhs
        sta     z:qc_sign
        lda     z:qc_rhs
        beq     @ZeroRet
        bpl     :+
        eor     #$ffff
        inc
:       sta     z:qc_factor
        txa
        bpl     :+
        eor     #$ffff
        inc
        tax
:       ora     z:qc_factor
        cmp     #256
        bcs     @WideFast
        RW      a8
        txa
        sta     f:WRMPYA
        lda     z:qc_factor
        sta     f:WRMPYB
        RW      a16
        ldx     z:qc_sign               ; 4c + 3c rep + 2c nop = 9c >= 8c WRMPY latency.
        nop
        lda     f:RDMPYL
        .repeat 6
        lsr
        .endrepeat
        adc     #0
        cpx     #0
        bpl     @ZeroRet
        eor     #$ffff
        inc
        rts
@WideFast:
        txa
        ldx     z:qc_factor
        jsr     WalkMultiply
        ; Q6 rounded product modulo 65536. Bring bits 8..21 into place
        ; together and add bits 6..7 plus the rounding carry from bit 5.
        .assert w_mul_high = w_mul_low+2, error, "Walk product must be contiguous"
        lda     z:w_mul_low+1
        asl
        asl
        sta     z:qc_prod_lo
        lda     z:w_mul_low
        and     #$00ff
        .repeat 6
        lsr
        .endrepeat
        adc     z:qc_prod_lo
        ldx     z:qc_sign
        bpl     @WideDone
        eor     #$ffff
        inc
@WideDone:
        rts
.else
        cmp     #0
        bne     :+
@ZeroRet:
        rts
:
        jsr     QCAbsOperands
        lda     a:qc_lo
        ora     z:qc_factor
        cmp     #256
        bcs     @Wide
        ; The common small scalar case needs one hardware product.
.if .defined(PLAYABLE_E1M1_TRACE_LAYOUT)
        ; Playable VBlank leaves the S-CPU ALU to foreground gameplay.
        RW      a8
        lda     a:qc_lo
        sta     f:WRMPYA
        lda     z:qc_factor
        sta     f:WRMPYB
        RW      a16
        nop
        nop
        nop
        lda     f:RDMPYL
.else
@Retry:
        lda     f:video_tick
        sta     a:qc_hi
        RW      a8
        lda     a:qc_lo
        sta     f:WRMPYA
        lda     z:qc_factor
        sta     f:WRMPYB
        RW      a16
        nop
        nop
        nop
        lda     f:RDMPYL
        sta     z:qc_prod_lo
        lda     f:video_tick
        cmp     a:qc_hi
        bne     @Retry
        lda     z:qc_prod_lo
.endif
        .repeat 6
        lsr
        .endrepeat
        bra     @RoundCarry
@Wide:
        lda     a:qc_lo
        ldx     z:qc_factor
        jsr     WalkMultiply
        lda     z:w_mul_high
        sta     z:qc_prod_hi
        lda     z:w_mul_low
        .repeat 6
        lsr     z:qc_prod_hi
        ror
        .endrepeat
@RoundCarry:
        adc     #0                      ; The last shift leaves the rounding bit in carry.
        jmp     QCApplySign
.endif

QCOpDivide:
.ifdef PLAYABLE_E1M1_LAZY_QC_OPERANDS
        QC_LOAD_AB_XY 1
        lda     a:qcg,y
.else
        ldx     z:qc_b
        lda     a:qcg,x
.endif
        bne     :+
        jmp     QuakeCTrap
:       sta     z:qc_rhs
.ifndef PLAYABLE_E1M1_LAZY_QC_OPERANDS
        ldx     z:qc_a
.endif
        lda     a:qcg,x
        jsr     QCAbsOperands
.if .defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(PLAYABLE_E1M1_LINKED_AI_BLOCKS)
        lda     z:qc_factor
        cmp     #256
        bcs     @General
        jsl     QCOpDivideByteFast
        bcs     @Divided
@General:
        ; Fast DP + A register 16-iteration shift-subtract loop (zero WRAM RMW).
        lda     a:qc_lo
        sta     z:qc_prod_lo
        xba
        and     #$00ff
        lsr
        lsr
        .repeat 6
        asl     z:qc_prod_lo
        .endrepeat
        ldx     #16
@Divide:
        asl     z:qc_prod_lo
        rol
        bcs     @Subtract
        cmp     z:qc_factor
        bcc     @Next
@Subtract:
        sec
        sbc     z:qc_factor
        inc     z:qc_prod_lo
@Next:
        dex
        bne     @Divide
        asl
        cmp     z:qc_factor
        lda     z:qc_prod_lo
        adc     #0
@Divided:
.else
        stz     a:qc_hi
        .repeat 6
        asl     a:qc_lo
        rol     a:qc_hi
        .endrepeat
        ldx     #16
@Divide:
        asl     a:qc_lo
        rol     a:qc_hi
        bcs     @Subtract
        lda     a:qc_hi
        cmp     z:qc_factor
        bcc     @Next
@Subtract:
        lda     a:qc_hi
        sec
        sbc     z:qc_factor
        sta     a:qc_hi
        inc     a:qc_lo
@Next:
        dex
        bne     @Divide
        lda     a:qc_hi
        asl
        cmp     z:qc_factor
        bcc     :+
        inc     a:qc_lo
:       lda     a:qc_lo
.endif
        jsr     QCApplySign
        jmp     QCStoreResult

.if .defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(PLAYABLE_E1M1_LINKED_AI_BLOCKS)
.pushseg
.segment "BSP_CPU_QUAKEC_AI_BLOCKS"
; Hardware WRDIV fast paths for exact Q6 unsigned division when d = z:qc_factor < 256.
; Returns C=1 and quotient in A, or C=0 when (lo >> 10) >= d to fall back to @General.
; Playable VBlank leaves the S-CPU hardware divider to foreground gameplay.
QCOpDivideByteFast:
        RW_assume a16i16
        lda     a:qc_lo
        cmp     #1024
        bcs     @TwoStep
        ; Fast path 1: lo < 1024 -> (lo << 6) fits in 16-bit WRDIVL.
        stz     z:qc_prod_hi
        .repeat 6
        asl
        .endrepeat
        bra     @FinishDiv
@TwoStep:
        ; Fast path 2: lo >= 1024 and (lo >> 10) < d (no 16-bit quotient overflow).
        xba
        and     #$00ff
        lsr
        lsr
        cmp     z:qc_factor
        bcs     @Overflow
        lda     a:qc_lo
        lsr
        lsr
        sta     f:WRDIVL
        RW      a8
        lda     z:qc_factor
        sta     f:WRDIVB
        RW      a16
        ; Compute ((lo & 3) << 6) during the 16-cycle WRDIV latency.
        lda     a:qc_lo
        and     #$0003
        .repeat 6
        asl
        .endrepeat
        sta     z:qc_prod_lo
        lda     f:RDDIVL
        xba
        sta     z:qc_prod_hi
        lda     f:RDMPYL
        xba
        ora     z:qc_prod_lo
@FinishDiv:
        sta     f:WRDIVL
        RW      a8
        lda     z:qc_factor
        sta     f:WRDIVB
        RW      a16
        .repeat 7                       ; At least 16 CPU cycles including REP.
        nop
        .endrepeat
        lda     f:RDMPYL
        asl
        cmp     z:qc_factor
        lda     f:RDDIVL
        adc     z:qc_prod_hi
        sec
        rtl
@Overflow:
        clc
        rtl
.popseg
.endif

.if .defined(PLAYABLE_MAP_ID) .and .defined(PLAYABLE_E1M1_LAZY_QC_OPERANDS) .and .defined(PLAYABLE_E1M1_M7_LATCH_RESTORE)
QC_SCALE_VECTOR_M7_DIRECT = 1
.pushseg
.segment "BSP_CPU_WALK_RUN"
; Exact Q6 rounded signed multiply via one PPU M7A/M7B product when either
; X (lhs) or z:qc_rhs (rhs) fits in [-128, +127]. Returns C=1 with result in A,
; or C=0 preserving X when both operands lie outside [-128, +127]. Preserves Y.
QCMulWideM7:
        RW_assume a16i16
        lda     z:qc_rhs
        clc
        adc     #$0080
        bit     #$ff00
        bne     @TryLhs8
        stx     z:w_mul_a
        RW      a8
        txa
        sta     f:M7A
        lda     z:w_mul_a+1
        sta     f:M7A
        lda     z:qc_rhs
        sta     f:M7B
        jsr     QCMulFinish24A8
        RW_assume a16i16
        sec
        rtl
@TryLhs8:
        txa
        clc
        adc     #$0080
        bit     #$ff00
        bne     @BothWide
        lda     z:qc_rhs
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        txa
        sta     f:M7B
        jsr     QCMulFinish24A8
        RW_assume a16i16
        sec
        rtl
@BothWide:
        clc
        rtl

; Entry: a8i16, M7A/M7B written with exact signed 24-bit product in MPYL..MPYH.
; Returns: a16i16, exact round-half-away-from-zero (P / 64) mod 65536 in A.
; Preserves X, Y, and z:qc_rhs.
QCMulFinish24A8:
        RW_assume a8i16
        lda     f:MPYH
        eor     #$80
        asl
        lda     f:MPYL
        adc     #$1f
        sta     z:qc_prod_lo+1
        RW      a16
        lda     f:MPYM
        adc     #0
        asl     z:qc_prod_lo
        rol
        asl     z:qc_prod_lo
        rol
        rts

; Single-M7A-latch 3-axis Q6 vector scaler: dst[0..2] = QCMulRound(src[0..2], A).
; Entry: a16i16, A = scalar, X = src offset in qcg, Y = dst offset in qcg.
; Preserves exact component order I = 0, 1, 2 for overlapping src/dst.
.ifdef PLAYABLE_E1M1_LINKED_AI_BLOCKS
QCCfgScaleVector:
.endif
QCScaleVectorM7:
        RW_assume a16i16
        sta     z:qc_rhs
        beq     @ZeroVec
        sta     z:w_mul_a
        clc
        adc     #$007f
        cmp     #$00ff
        bcc     @NarrowScalar
        jmp     QCScaleWideScalar
@ZeroVec:
        lda     #0
        sta     a:qcg,y
        sta     a:qcg+2,y
        sta     a:qcg+4,y
        rtl
@NarrowScalar:
        lda     z:qc_rhs
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        RW      a16
        .repeat 3, I
        .scope
        lda     a:qcg+2*I,x
        beq     Store
        .if I > 0
        clc
        .endif
        adc     #$007f
        cmp     #$00ff
        bcc     InRange
        jmp     .ident(.sprintf("QCScaleWideAxis%u", I))
InRange:
        RW      a8
        lda     a:qcg+2*I,x
        sta     f:M7B
        RW      a16
        lda     f:MPYL
        bmi     Neg
        adc     #$0020
        asl
        asl
        xba
        and     #$00ff
        bra     Store
Neg:
        adc     #$001f
        bpl     Zero
        asl
        asl
        xba
        ora     #$ff00
        bra     Store
Zero:
        lda     #0
Store:
        sta     a:qcg+2*I,y
        .endscope
        .endrepeat
        rtl
        ; Wide vector axis with |scalar| <= 127: run remaining axes via 16x8 M7A=v_i, M7B=qc_rhs.
QCScaleWideAxis0:
        lda     a:qcg,x
        jsr     QCScaleMul16x8ByRhs
        sta     a:qcg,y
QCScaleWideAxis1:
        lda     a:qcg+2,x
        jsr     QCScaleMul16x8ByRhs
        sta     a:qcg+2,y
QCScaleWideAxis2:
        lda     a:qcg+4,x
        jsr     QCScaleMul16x8ByRhs
        sta     a:qcg+4,y
        rtl
QCScaleMul16x8ByRhs:
        cmp     #0
        beq     @Mul16x8Zero
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        lda     z:qc_rhs
        sta     f:M7B
        jmp     QCMulFinish24A8
@Mul16x8Zero:
        RW_assume a16i16
        rts
QCScaleWideScalar:
        RW_assume a16i16
        ; |scalar| >= 128: latch scalar in M7A once; axes in [-128, +127] use one M7B write.
        jsr     QCScaleLatchRhsM7A
        .repeat 3, I
        .scope
        lda     a:qcg+2*I,x
        beq     WStore
        clc
        adc     #$0080
        bit     #$ff00
        bne     Both
        RW      a8
        lda     a:qcg+2*I,x
        sta     f:M7B
        jsr     QCMulFinish24A8
        RW_assume a16i16
        bra     WStore
Both:
        lda     a:qcg+2*I,x
        stx     z:qc_a
.ifdef PLAYABLE_E1M1_LINKED_AI_BLOCKS
        jsl     QCCfgMulRound
.else
        jsl     QCMulRoundFar
.endif
        ldx     z:qc_a
        .if I < 2
        pha
        jsr     QCScaleLatchRhsM7A
        pla
        .endif
WStore:
        sta     a:qcg+2*I,y
        .endscope
        .endrepeat
        rtl
QCScaleLatchRhsM7A:
        lda     z:qc_rhs
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        RW      a16
        rts
.popseg
.endif
