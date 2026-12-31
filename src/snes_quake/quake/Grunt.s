.if .defined(GR_NEXT) .and .defined(QC_OGRE_FIRST) .and .defined(PLAYABLE_GRUNT_DP)
GR_CASTLE_ROSTER = 1
.endif
.ifdef QC_FIEND_FIRST
GR_LEAPER_FIRST = QC_FIEND_FIRST
.elseif .defined(QC_DOG_FIRST)
GR_LEAPER_FIRST = QC_DOG_FIRST
.endif
; The existing avatar controller owns movement. Give QuakeC the real body
; pose in the same Q3 space that the point hull and hitscan use. Its
; Z origin already incorporates the 22-unit eye-to-body offset.
GruntSyncPlayer:
        lda     a:shot_player+QC_FIELD_HEALTH
        beq     @Done
        bmi     @Done
        ldx     #4
@Axis:
        lda     a:w_from,x
        cmp     #$8000
        ror
        tay
        sec
        sbc     a:shot_player+QC_FIELD_ORIGIN,x
        pha
        tya
        sta     a:shot_player+QC_FIELD_ORIGIN,x
        pla
        ; A local controller tick moves at most 16 units. Ignore debugger
        ; placement/reset jumps when estimating the stock velocity input.
        clc
.ifdef QC_QUEUED_INPUT
        adc     #384
        cmp     #769
        bcs     @Zero
        sec
        sbc     #384
        asl
        asl
        sta     a:gr_trial
        asl
        asl
        clc
        adc     a:gr_trial
.else
        adc     #128
        cmp     #257
        bcs     @Zero
        sec
        sbc     #128
        asl
        asl
        sta     a:gr_trial
        .repeat 4
        asl
        .endrepeat
        sec
        sbc     a:gr_trial
.endif
        bra     @Velocity
@Zero:
        lda     #0
@Velocity:
        sta     a:shot_player+QC_FIELD_VELOCITY,x
        dex
        dex
        bpl     @Axis
        lda     a:shot_player+QC_FIELD_ORIGIN+4
        sec
        sbc     #25*8
        sta     a:shot_player+QC_FIELD_ABSMIN+4
@Done:  rts

.pushseg
.segment "BSP_CPU_QUAKEC_BOOT"
.ifdef GR_NEXT
; Append the current slot to the previous included actor. Keep slot zero
; as the normal entry even when excluded. It then has no callbacks or model.
; Link once from spawn flags so death, gibs and packs never change the order.
GruntLinkActor:
        ldy     a:gr_render_offset
        lda     a:gr_tick_actor
        sta     a:qce+GR_NEXT,y
        sta     a:gr_render_offset
        xba                             ; edict offset / 256
        sec
        sbc     #(QC_GRUNT / $100)
        asl
        asl
        sta     a:qce+GR_NEXT_POSE,y
        rtl

; Only the first pose upload after a level load or restart has to hide
; unused records. Wait for the usual CPU-owned staging window to do this.
GruntHideRoster:
        ldx     #((QC_GRUNT_COUNT-1)*GSU_GRUNT_POSE_BYTES)
@Hide:
        lda     #GSU_HIDDEN_ACTOR_POSE
        sta     f:GSU_LIVE_POSE_ADDRESS,x
        txa
        sec
        sbc     #GSU_GRUNT_POSE_BYTES
        tax
        bpl     @Hide
        inc     a:gr_render_offset
.if .defined(PLAYABLE_MAP_ID) && (QC_GRUNT_COUNT > 0)
  .if (.defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_E1M1_TRACE_LAYOUT)) .or (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID)
        stz     a:gr_pose_staged_valid
  .endif
.endif
        rtl
.segment "BSP_QUAKEC_BYTECODE"
.endif
GruntInitRoster:
.if QC_GRUNT_COUNT = 0
        rtl

.else
        lda     #QC_GRUNT
        sta     a:gr_tick_actor
.ifdef GR_NEXT
        sta     a:gr_render_offset
.endif
.if .defined(PLAYABLE_MAP_ID) && (QC_GRUNT_COUNT > 0)
  .if (.defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_E1M1_TRACE_LAYOUT)) .or (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID)
        stz     a:gr_pose_staged_valid
  .endif
.endif
.ifdef PLAYABLE_ROSTER_INITIAL_SEEK
@Actor:
        jsl     QuakeCRosterReadWord
        bit     a:gr_skill_mask
        beq     @Include
        ldy     #QC_GRUNT_INIT_WORDS
@Skip:
        jsl     QuakeCRosterReadWord
        dey
        bne     @Skip
        bra     @Next
@Include:
.ifdef GR_NEXT
        jsl     GruntLinkActor
.endif
        ldy     #0
@Field:
        jsl     QuakeCRosterReadWord
        pha
        tyx
        lda     f:QuakeCInitGruntFields,x
        clc
        adc     a:gr_tick_actor
        tax
        pla
        sta     a:qce,x
        iny
        iny
        cpy     #QC_GRUNT_INIT_WORDS*2
        bcc     @Field
.else
        ldx     #QC_GRUNT
@Actor:
        lda     f:QuakeCInitEdicts,x
        inx
        inx
        bit     a:gr_skill_mask
        beq     @Include
        txa
        clc
        adc     #QC_GRUNT_INIT_WORDS*2
        tax
        bra     @Next
@Include:
.ifdef GR_NEXT
        jsl     GruntLinkActor
.endif
        ldy     #0
@Field:
        lda     f:QuakeCInitEdicts,x
        sta     z:qc_tmp
        phx
        tyx
        lda     f:QuakeCInitGruntFields,x
        clc
        adc     a:gr_tick_actor
        tax
        lda     z:qc_tmp
        sta     a:qce,x
        plx
        inx
        inx
        iny
        iny
        cpy     #QC_GRUNT_INIT_WORDS*2
        bcc     @Field
.endif
@Next:
        lda     a:gr_tick_actor
        clc
        adc     #QC_ENTITY_STRIDE
        sta     a:gr_tick_actor
        cmp     #QC_GRUNT_DROP
        bcc     @Actor
.ifdef GR_NEXT
        jsl     GruntLinkActor          ; terminate at the original DROP sentinel
.ifdef GR_BIN_MASK
        lda     #1                      ; Rebuild lazily after spawn or restart.
        sta     f:GrBinDirty
.endif
        stz     a:gr_render_offset
.endif
        rtl

.endif
.popseg
; Separate the combat clock from the local time used by the pushers. Rebase
; active deadlines together before signed Q6 time can overflow.
GruntTick:
.ifdef QC_OGRE_SPRAY
        jsr     OgreEffectsTick
.endif
.ifdef QC_IMPACT_ROW
        jsl     CombatImpactTick
.endif
.ifdef QC_FLUORESCENT_STYLE
        lda     a:qc_fluorescent_phase
.ifdef QC_QUEUED_INPUT
        clc
        adc     a:qc_elapsed_units
.else
        inc
.endif
        cmp     #160
        bcc     :+
        sbc     #160
:       sta     a:qc_fluorescent_phase
.endif
.ifdef QC_QUEUED_INPUT
        lda     a:grunt_clock
        clc
        adc     a:qc_elapsed_units
        sta     a:grunt_clock
.else
        inc     a:grunt_clock
        lda     a:grunt_clock
.endif
        cmp     #$6000
.if QC_GRUNT_COUNT = 0
        bcc     @BasicTime
        sbc     #$4000
        sta     a:grunt_clock
        ldx     #QC_ENTITY_STRIDE
        GruntRebaseField QC_FIELD_ATTACK_FINISHED
        GruntRebaseField QC_FIELD_NEXTTHINK
        lda     a:grunt_clock
@BasicTime:
        sta     a:qcg+QC_GLOBAL_TIME
.ifdef QC_START_LAVA_ROOT
        jsl     StartHazardTick
.endif
        rts
.else
        bcs     :+
        jmp     @Time
:       sbc     #$4000
        sta     a:grunt_clock
        ldx     #QC_GRUNT
@Rebase:
        GruntRebaseField QC_FIELD_NEXTTHINK
        GruntRebaseField QC_FIELD_ATTACK_FINISHED
        GruntRebaseField QC_FIELD_SHOW_HOSTILE
        GruntRebaseField QC_FIELD_PAIN_FINISHED
.ifdef QC_SCRAG_FIRST
        cpx     #QC_SCRAG_FIRST
        bcc     :+
        GruntRebaseField QC_FIELD_WAITMIN
:
.endif
        txa
        clc
        adc     #QC_ENTITY_STRIDE
        tax
        cmp     #QC_GRUNT_DROP
        bcc     @Rebase
.ifdef QC_EXPLOBOX
        ldx     #QC_EXPLOBOX
        GruntRebaseField QC_FIELD_NEXTTHINK
.endif
        ldx     #QC_ENTITY_STRIDE
.ifdef QC_CASTLE_EMITTERS
        GruntRebaseField QC_FIELD_PAIN_FINISHED
.endif
        GruntRebaseField QC_FIELD_ATTACK_FINISHED
        GruntRebaseField QC_FIELD_SHOW_HOSTILE
        GruntRebaseField QC_FIELD_NEXTTHINK
.ifdef QC_POWERUP_COUNT
        GruntRebaseField QC_FIELD_SUPER_DAMAGE_FINISHED
        GruntRebaseField QC_FIELD_RADSUIT_FINISHED
        GruntRebaseField QC_FIELD_SUPER_SOUND
        lda     a:.loword(quad_warn_next)
        jsr     GruntRebaseTime
        sta     a:.loword(quad_warn_next)
        lda     a:.loword(suit_warn_next)
        jsr     GruntRebaseTime
        sta     a:.loword(suit_warn_next)
        lda     a:walk_slime_damage_next
        jsr     GruntRebaseTime
        sta     a:walk_slime_damage_next
.endif
        lda     a:qcg+QC_GLOBAL_SIGHT_ENTITY_TIME
        jsr     GruntRebaseTime
        sta     a:qcg+QC_GLOBAL_SIGHT_ENTITY_TIME
        lda     a:grunt_clock
@Time:
        sta     a:qcg+QC_GLOBAL_TIME
.ifdef PLAYABLE_GRUNT_DP
        sta     z:gr_dp_clock
.endif
.ifdef QC_POWERUP_COUNT
.ifdef QC_INTERMISSION_COUNT
        lda     f:intermission_phase
        cmp     #2
        beq     @SkipPowerup
.endif
        jsl     PowerupTick
@SkipPowerup:
.endif
.ifndef QC_CASTLE_EMITTERS
        lda     a:shot_player+QC_FIELD_HEALTH
        sta     a:gr_old_health
.endif
.ifdef QC_CASTLE_AMBUSH
        jsl     CastleAmbushTick
.endif
.ifdef QC_ALERT_THINK
        lda     a:qc_alert_uses
        ora     a:qc_alert_waiting
        beq     :+
        jsr     QCE1M2DispatchAlerts
:
.endif
.ifdef PLAYABLE_GRUNT_DP
        lda     a:shot_player+QC_FIELD_ORIGIN
        clc
        adc     #1024*8
        sta     z:gr_dp_sight_x
        lda     a:shot_player+QC_FIELD_ORIGIN+2
        clc
        adc     #1024*8
        sta     z:gr_dp_sight_y
.endif
.ifdef PLAYABLE_E1M2_MOVER_GROUPS
        QC_YIELD_COORDINATE_STREAM
.endif
        ldx     #QC_GRUNT
@Thinker:
.if .defined(QC_GIB_FIRST_ROW) .and .defined(QC_BACKPACK_COUNT)
        ; GIB_RECORDS+GIB_ROW and PACK_LIFE share one union word (Gibs.s).
        lda     a:qce+GIB_RECORDS+GIB_ROW,x
        beq     @CheckThink
        bpl     @DoPack
@DoGib: stx     a:gr_tick_actor
        jsr     GibAdvance
        ldx     a:gr_tick_actor
        bra     @Next
@DoPack:
        stx     a:gr_tick_actor
        jsr     BackpackAdvance
        ldx     a:gr_tick_actor
.else
.ifdef QC_GIB_FIRST_ROW
        lda     a:qce+GIB_RECORDS+GIB_ROW,x
        bpl     :+
@DoGib: stx     a:gr_tick_actor
        jsr     GibAdvance
        ldx     a:gr_tick_actor
        bra     @Next
:
.endif
.if .defined(QC_BACKPACK_COUNT) || .defined(QC_CASTLE_PACK_COUNT)
        lda     a:qce+PACK_LIFE,x
        beq     :+
        stx     a:gr_tick_actor
        jsr     BackpackAdvance
        ldx     a:gr_tick_actor
:
.endif
.endif
@CheckThink:
.ifdef GR_CASTLE_ROSTER
        ; Near actors always need the deadline check. For distant actors
        ; first exclude idle, living monsters without touching the timer.
        lda     z:gr_dp_sight_y
        sec
        sbc     a:qce+QC_FIELD_ORIGIN+2,x
        cmp     #2048*8
        bcs     @Outside
        lda     z:gr_dp_sight_x
        sec
        sbc     a:qce+QC_FIELD_ORIGIN,x
        cmp     #2048*8
        bcc     @Due
@Outside:
.ifdef QC_PATROL_TOKEN
        ldy     a:qce+QC_FIELD_MOVETARGET,x
        bmi     @Due
.endif
        ldy     a:qce+QC_FIELD_ENEMY,x
        bne     @Due
        ldy     a:qce+QC_FIELD_HEALTH,x
        bmi     @Due
        bne     @Next
@Due:
        lda     z:gr_dp_clock
        cmp     a:qce+QC_FIELD_NEXTTHINK,x
        bcc     @Next
        lda     a:qce+QC_FIELD_THINK,x
        beq     @Next
.else
.ifdef PLAYABLE_GRUNT_DP
        lda     z:gr_dp_clock
.else
        lda     a:grunt_clock
.endif
        cmp     a:qce+QC_FIELD_NEXTTHINK,x
        bcc     @NextC0
        lda     a:qce+QC_FIELD_THINK,x
        beq     @Next
        ldy     a:qce+QC_FIELD_ENEMY,x
        bne     @Invoke
        ldy     a:qce+QC_FIELD_HEALTH,x
        bmi     @Invoke
        beq     @Invoke
.ifdef QC_PATROL_TOKEN
        ldy     a:qce+QC_FIELD_MOVETARGET,x
        bmi     @Invoke
.endif
        ; Idle actors outside stock sight range can defer their callbacks.
        ; Carry is already set from the NEXTTHINK compare above.
.ifdef PLAYABLE_GRUNT_DP
        lda     z:gr_dp_sight_x
        sbc     a:qce+QC_FIELD_ORIGIN,x
        cmp     #2048*8
        bcs     @Next
        lda     z:gr_dp_sight_y
        sec
        sbc     a:qce+QC_FIELD_ORIGIN+2,x
        cmp     #2048*8
        bcs     @Next
.else
        .repeat 2, I
        lda     a:shot_player+QC_FIELD_ORIGIN+2*I
        sec
        sbc     a:qce+QC_FIELD_ORIGIN+2*I,x
        clc
        adc     #1024*8
        cmp     #2048*8
        bcs     @Next
        .endrepeat
.endif
        lda     a:qce+QC_FIELD_THINK,x
.endif
@Invoke:
        stx     a:gr_tick_actor
        stx     a:qcg+QC_GLOBAL_SELF
        stz     a:qcg+QC_GLOBAL_OTHER
        ldx     #4096
        stx     z:qc_budget
        jsr     QuakeCInvokeOuter
        ldx     a:gr_tick_actor
@Next:
.ifdef GR_NEXT
@NextC0:
        lda     a:qce+GR_NEXT,x
.else
        clc
@NextC0:
        txa
        adc     #QC_ENTITY_STRIDE
.endif
        tax
.ifdef GR_LEAPER_FIRST
        cmp     #GR_LEAPER_FIRST
        bcc     @Thinker
        cmp     #QC_GRUNT_DROP
        bcs     @ThinkDone
@DogThinker:
  .ifdef QC_GIB_FIRST_ROW
        lda     a:qce+GIB_RECORDS+GIB_ROW,x
        bpl     :+
        jmp     @DoGib
:
  .endif
  .ifdef QC_SCRAG_FIRST
        cpx     #QC_SCRAG_FIRST
        bcc     @Fall
        lda     a:qce+QC_FIELD_HEALTH,x
        beq     @Cancel
        bmi     @Cancel
        jsr     ScragTick
        jmp     @CheckThink
@Cancel:
        stz     a:qce+SCRAG_TICKS,x
@Fall:
  .endif
  .if .defined(PLAYABLE_GRUNT_DP) .and .defined(PLAYABLE_MAP_ID)
        lda     a:qce+QC_FIELD_FLAGS,x
        bit     #512
        beq     :+
        jmp     @CheckThink
:
  .endif
        stx     a:gr_tick_actor
        jsr     DogAdvance
        ldx     a:gr_tick_actor
        jmp     @CheckThink
@ThinkDone:
.else
        cmp     #QC_GRUNT_DROP
        bcc     @Thinker
.endif
.ifdef QC_EXPLOBOX
        jsr     ExploboxTick
.endif
        lda     a:shot_player+QC_FIELD_HEALTH
        eor     #$8000
        sta     a:gr_trial
        lda     a:gr_old_health
        eor     #$8000
        cmp     a:gr_trial
        bcc     :+
        beq     :+
        lda     #4
        sta     a:grunt_damage_flash
.ifdef QC_CASTLE_EMITTERS
        jsl     CastlePlayerHit
.endif
:
.ifdef QC_CASTLE_EMITTERS
        jsr     CastleAmbientTick
.endif
.endif
GruntPublishPose:
.if QC_GRUNT_COUNT = 0
        rts

.else
        lda     a:grunt+QC_FIELD_FRAME
        .repeat 6
        lsr
        .endrepeat
        sta     a:grunt_frame
        lda     a:grunt+QC_FIELD_ANGLES+2
        jsr     GruntAngleIndex
        sta     a:grunt_yaw
        rts

.endif
GruntRebaseTime:
        sec
        sbc     #$4000
        bcs     :+
        lda     #0
:       rts

GruntCounterIndex:
        sec
        sbc     #QC_GRUNT
        xba
        and     #$ff
        tax
        rts

GruntBuiltin:
.ifdef QC_RADIUS_COUNT
        cmp     #.loword(-22)
        bne     :+
        jmp     QCFindRadius
:
.endif
.ifdef QC_EXPLOBOX
        cmp     #.loword(-15)
        bne     :+
        jmp     ExploboxRemove
:
.endif
        cmp     #.loword(-13)           ; vectoyaw
        bne     :+
        jmp     GruntVectorYaw
:       cmp     #.loword(-17)           ; checkclient (one local player)
        beq     @CheckClient
        cmp     #.loword(-38)           ; ceil
        beq     @Ceil
.ifdef GR_LEAPER_FIRST
        cmp     #.loword(-40)           ; checkbottom(entity)
        bne     :+
        jmp     DogCheckBottom
:
.endif
        cmp     #.loword(-49)           ; ChangeYaw
        bne     :+
        jmp     GruntChangeYaw
:       cmp     #.loword(-32)           ; walkmove
        bne     :+
        jmp     GruntWalkMove
:       cmp     #.loword(-67)           ; movetogoal
        bne     :+
        jmp     GruntMoveToGoal
:
        cmp     #.loword(-48)           ; particle effect message
        bne     :+
        jmp     QCParticleBuiltin
:
        cmp     #.loword(-14)           ; spawn: bounded, unpresented death drop
        beq     @Spawn
        cmp     #.loword(-3)            ; setmodel (death drop)
        beq     @SetModel
        cmp     #.loword(-4)            ; setsize (death drop)
.if .defined(QC_BACKPACK_COUNT) || .defined(QC_CASTLE_PACK_COUNT)
        bne     @OtherBuiltin
.ifdef QC_GIB_FIRST_ROW
        ldx     a:qcg+8
        lda     a:qce+QC_FIELD_MODEL,x
        cmp     #QC_BACKPACK_MODEL
        beq     :+
        jmp     GibSetSize
:
.endif
        jmp     BackpackSpawn
.else
        beq     @NoOutput
.endif
@OtherBuiltin:
        jmp     ShotgunBuiltin
@CheckClient:
        lda     a:shot_player+QC_FIELD_HEALTH
        beq     @Blocked
        bmi     @Blocked
        lda     #QC_ENTITY_STRIDE
        bra     @Return
@Ceil:
        lda     a:qcg+8
        clc
        adc     #63
        and     #$ffc0
        bra     @Return
@Spawn:
        lda     #QC_GRUNT_DROP
        bra     @Return
@SetModel:
        ldx     a:qcg+8
.ifdef QC_EXPLOBOX
        cpx     #QC_EXPLOBOX
        bne     :+
        jsr     ExploboxInvalidate
        bra     @Model
:
.endif
        cpx     #QC_GRUNT_DROP
.ifdef QC_GIB_FIRST_ROW
        beq     :+
        cpx     a:qcg+QC_GLOBAL_SELF
        bne     @BadEdict
        lda     a:qcg+14
        cmp     #QC_GIB_MODEL_0
        beq     :+
        cmp     #QC_GIB_MODEL_1
.ifdef QC_GIB_HEADS
        .repeat QC_GIB_HEADS-2, I
        beq     :+
        cmp     #.ident(.sprintf("QC_GIB_MODEL_%d", I+2))
        .endrepeat
.endif
        bne     @BadEdict
:
.else
        bne     @BadEdict
.endif
@Model: lda     a:qcg+14
        sta     a:qce+QC_FIELD_MODEL,x
@NoOutput:
        rts
@Blocked:
        lda     #0
@Return:
        sta     a:qcg+2
        rts
@BadEdict:
        jmp     QuakeCTrap

.ifdef PLAYABLE_E1M1_LINKED_BUILTINS
QCCheckClientBuiltin = @CheckClient
.endif

QCParticleBuiltin:
.ifdef QC_EXPLOBOX
        jmp     ExploboxParticles
.elseif .defined(QC_IMPACT_ROW)
        lda     a:qcg+20
        cmp     #73*64
        bne     :+
        jsl     CombatImpactBlood
:       rts
.else
        rts
.endif
.ifdef QC_FIEND_FIRST
GruntCastleSounds:
        .repeat 6, I
        .word .ident(.sprintf("QC_FIEND_SOUND_%d", I))
        .endrepeat
.ifdef QC_SCRAG_FIRST
        .assert QC_SCRAG_TRACK_FIRST = QC_FIEND_TRACK_FIRST + 6, error, "Castle cue order"
        .repeat 7, I
        .word .ident(.sprintf("QC_SCRAG_SOUND_%d", I))
        .endrepeat
.endif
GruntCastleSoundsEnd:
.endif
GruntSound:
.ifdef QC_CASTLE_EMITTERS
        ; Shot counters describe gameplay even outside the audible radius.
        cmp     #QC_GRUNT_SOUND_1
        bne     :+
        inc     a:grunt_shots
        lda     a:qcg+8
        jsr     GruntCounterIndex
        inc     a:gr_actor_shots,x
:       ldx     a:qcg+8
        ldy     #1000*8
        lda     a:qcg+32
        cmp     #2*64
        bne     :+
        ldy     #500*8
:       jsr     CastleActorGain
        bcc     :+
        rts
:       lda     a:qcg+20
.endif
.ifdef QC_FIEND_FIRST
        ldx     #0
@Castle:
        cmp     f:GruntCastleSounds,x
        beq     @CastleCue
        inx
        inx
        cpx     #GruntCastleSoundsEnd-GruntCastleSounds
        bcc     @Castle
        bra     @Other
@CastleCue:
        txa
        lsr
        adc     #QC_FIEND_TRACK_FIRST   ; Even table offset leaves carry clear.
@Track:
.ifdef QC_CASTLE_EMITTERS
        ldx     a:qcg+32
        cpx     #2*64
        bne     :+
        jmp     CastlePatrolTrack
:       jmp     CastleActorTrack
.else
        dec     a:.loword(quakec_sounds)
        jsl     GameplayPlayTrackLong
        rts
.endif
@Other:
.ifdef QC_KNIGHT_IDLE_TRACK
        cmp     #QC_KNIGHT_SOUND_5
        bne     :+
        lda     #QC_KNIGHT_IDLE_TRACK
        bra     @Track
:
.endif
.ifdef QC_OGRE_PATROL_39
        cmp     #QC_OGRE_PATROL_39
        bne     :+
        lda     #39
        bra     @Track
:       cmp     #QC_OGRE_PATROL_45
        bne     :+
        lda     #45
        bra     @Track
:
.ifdef QC_OGRE_PATROL_71
        cmp     #QC_OGRE_PATROL_71
        bne     :+
        lda     #71
        bra     @Track
:       cmp     #QC_OGRE_PATROL_72
        bne     :+
        lda     #72
        bra     @Track
:
.endif
.endif
.endif
.ifdef QC_OGRE_FIRE
        ; Castle audio overlays unused platform, door and gib samples.
        cmp     #QC_OGRE_SOUND_0
        bne     :+
        lda     #GAMEPLAY_PLAT_MOVE
        jmp     CastleSpatialSample
:       cmp     #QC_OGRE_SOUND_1
        bne     :+
        lda     #GAMEPLAY_KNIGHT_SAMPLE_FIRST+5
        jmp     CastleSpatialSample
:       cmp     #QC_OGRE_SOUND_2
        bne     :+
        lda     #GAMEPLAY_GIB_SAMPLE
        jmp     CastleSpatialSample
:
.endif
        ldx     #0
@Sample:
        cmp     f:GruntSoundIds,x
        beq     @Play
        inx
        inx
        cpx     #GruntSoundIdsEnd-GruntSoundIds
        bcc     @Sample
        rts
@Play:
.ifndef QC_CASTLE_EMITTERS
        cpx     #2                      ; Stock attack sample on grunt shot.
        bne     :+
        inc     a:grunt_shots
        phx
        lda     a:qcg+8                 ; Stock sound emitter.
        jsr     GruntCounterIndex
        inc     a:gr_actor_shots,x
        plx
:
.endif
        txa
        lsr
.ifdef QC_DOG_FIRST
        cmp     #6
        bcc     :+
        clc
        adc     #GAMEPLAY_DOG_SAMPLE_FIRST-6
        jmp     GameplayPlaySound
:
.elseif .defined(QC_KNIGHT_ROSTER)
        cmp     #6
        bcc     :+
        clc
        adc     #GAMEPLAY_KNIGHT_SAMPLE_FIRST-6
.ifdef QC_CASTLE_EMITTERS
        jmp     CastleSpatialSample
.else
        jmp     GameplayPlaySound
.endif
:
.endif
        inc
        inc
.ifdef QC_CASTLE_EMITTERS
        jmp     CastleSpatialSample
.elseif .defined(PLAYABLE_MAP_ID) && .defined(QC_E1M1_TELEPORT)
        jsl     E1M1PlayGruntSound
        rts

E1M1PlayGruntSound:
.ifdef QC_OGRE_FIRE
        ; Castle audio overlays unused platform, door and gib samples.
        cmp     #QC_OGRE_SOUND_0
        bne     :+
        lda     #GAMEPLAY_PLAT_MOVE
        jmp     GameplayPlaySound
:       cmp     #QC_OGRE_SOUND_1
        bne     :+
        lda     #GAMEPLAY_KNIGHT_SAMPLE_FIRST+5
        jmp     GameplayPlaySound
:       cmp     #QC_OGRE_SOUND_2
        bne     :+
        lda     #GAMEPLAY_GIB_SAMPLE
        jmp     GameplayPlaySound
:
.endif
        RW_assume a16i16
        pha                             ; SPC sample selector.
        ldy     #1000*8                  ; Quake's normal attenuation, in Q3.
        lda     a:qcg+32                 ; Idle voices use twice the attenuation.
        cmp     #2*64
        bne     :+
        ldy     #500*8
:       phy
        ldy     #4
@Axis:
        tya
        clc
        adc     a:qcg+8                  ; Emitting edict from sound().
        tax
        lda     a:qce+QC_FIELD_MINS,x
        clc
        adc     a:qce+QC_FIELD_MAXS,x
        cmp     #$8000
        ror
        clc
        adc     a:qce+QC_FIELD_ORIGIN,x
        sec
        sbc     a:shot_player+QC_FIELD_ORIGIN,y
        bvs     E1M1GruntSoundSilent
        sec
        sbc     a:shot_player+QC_FIELD_VIEW_OFS,y
        bvs     E1M1GruntSoundSilent
        jsr     QCAbs
        cmp     1,s
        bcs     E1M1GruntSoundSilent
        sta     a:gr_vector,y
        dey
        dey
        bpl     @Axis
        jsr     GruntVectorSum
        lda     a:gr_root
        cmp     1,s
        bcc     E1M1GruntSoundAudible
E1M1GruntSoundSilent:
        ply
        pla
        rtl
E1M1GruntSoundAudible:
        ply
        jml     E1M1SendGruntSound
.else
        jmp     GameplayPlaySound
.endif

        .pushseg
.ifdef QC_E1M2_MOTION
        ; Long reads leave the castle VM bank free for dispatch and bytecode.
        .segment "BSP_QUAKEC_MOVER_PATHS"
.endif
GruntSoundIds:
        .repeat 6, I
        .word .ident(.sprintf("QC_GRUNT_SOUND_%d", I))
        .endrepeat
.ifdef QC_DOG_FIRST
        .repeat 5, I
        .word .ident(.sprintf("QC_DOG_SOUND_%d", I))
        .endrepeat
.elseif .defined(QC_KNIGHT_ROSTER)
        .repeat 6, I
        .word .ident(.sprintf("QC_KNIGHT_SOUND_%d", I))
        .endrepeat
.endif
GruntSoundIdsEnd:
GruntFrameRows:
.if QC_GRUNT_COUNT = 0 && .defined(QC_CAMPAIGN_ITEMS)
        .word 0                         ; The key and live nails share row zero.
.elseif .defined(CASTLE_POSE_DIRECTORY_BANK)
        .incbin "Data/PlayableCastlePoseRows.bin"
.else
        .incbin "Data/QuakeBSPGruntFrames.bin"
.endif
        .popseg

; Freeze every live edict before issuing the FX3 job. The simulation can
; continue updating WRAM while the renderer reads this cartridge RAM copy.
GruntStageRoster:
.if !BSP_ALIAS_LIVE_POSES
        rtl

.else
        phb
        pea     $7f7f
        plb
        plb
.if QC_GRUNT_COUNT > 0
.ifdef GR_NEXT
        lda     a:gr_render_offset
        bne     :+
        jsl     GruntHideRoster
:
.endif
.if .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and .defined(PLAYABLE_MAP_ID)
        lda     a:gr_pose_staged_valid
        beq     :+
        plb
        rtl
:       inc
        sta     a:gr_pose_staged_valid
        jsl     GruntStageRosterE1M1
.else
  .if .defined(GR_CASTLE_ROSTER) .and .defined(PLAYABLE_MAP_ID)
    .if PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID
GR_STAGE_E1M2 = 1
    .endif
  .endif
  .ifdef GR_STAGE_E1M2
        jsl     GruntStageRosterE1M2
  .else
        stz     a:gr_render_offset
        ldy     #QC_GRUNT
@Actor:
        lda     a:qce+QC_FIELD_MODEL,y
        bne     @Visible
        lda     #GSU_HIDDEN_ACTOR_POSE                  ; No model in this immutable pose.
.ifdef PLAYABLE_GRUNT_DP
        ldx     a:gr_render_offset
        sta     f:GSU_LIVE_POSE_ADDRESS,x
        jmp     @NextActor
.else
        bra     @Store
.endif
@Visible:
.ifdef QC_GIB_FIRST_ROW
        lda     a:qce+GIB_RECORDS+GIB_ROW,y
        bpl     :+
        and     #$00ff
        bra     @Angle
:
.endif
.ifndef GR_CASTLE_ROSTER
        cpy     #QC_GRUNT
        bne     @Live
        lda     a:grunt_frame
        tax
        lda     f:GruntFrameRows,x
        and     #$ff
        xba
        ora     a:grunt_yaw
        bra     @Store
.endif
@Live:
        lda     a:qce+QC_FIELD_FRAME,y
        asl
        asl
        xba
        and     #$03ff
.ifdef QC_DOG_FIRST
        cpy     #QC_DOG_FIRST
        bcc     :+
        clc
        adc     #QC_DOG_FRAME_MAP_OFFSET
:
.elseif .defined(QC_OGRE_FIRST)
.ifdef QC_SCRAG_FIRST
        cpy     #QC_SCRAG_FIRST
        bcc     :+
        clc
        adc     #QC_SCRAG_FRAME_OFFSET
        bra     @FrameRow
:
.endif
.ifdef QC_FIEND_FIRST
        cpy     #QC_FIEND_FIRST
        bcc     :+
        clc
        adc     #QC_FIEND_FRAME_OFFSET
        bra     @FrameRow
:
.endif
        cpy     #QC_OGRE_FIRST
        bcc     :+
        clc
        adc     #QC_OGRE_FRAME_OFFSET
        bra     :++
:       cpy     #QC_SOLDIER_FIRST
        bcc     :+
        clc
        adc     #QC_SOLDIER_FRAME_OFFSET
:
@FrameRow:
.endif
        tax
        lda     f:GruntFrameRows,x
        and     #$ff
@Angle: xba
.ifdef GR_CASTLE_ROSTER
        ; Convert all three coordinates during the foreground divider's
        ; 16-cycle latency. Attack callbacks can turn past 360 degrees.
        ; For presentation the quotient wraps once per full turn.
        sta     z:gr_dp_box_y
        lda     a:qce+QC_FIELD_ANGLES+2,y
        sta     f:WRDIVL
        RW      a8
        lda     #90
        sta     f:WRDIVB
        RW      a16
        ldx     a:gr_render_offset
.else
        pha
        lda     a:qce+QC_FIELD_ANGLES+2,y
        jsr     GruntAngleIndex
        ora     1,s
        plx
@Store:
        ldx     a:gr_render_offset
        sta     f:GSU_LIVE_POSE_ADDRESS,x
.endif
        .repeat 3, I
        lda     a:qce+QC_FIELD_ORIGIN+2*I,y
        clc
        .if I = 2
        adc     #$7f60                          ; (z - 22*8 + 16) ^ $8000 for unsigned >> 5.
        .else
        adc     #$8010                          ; (coord + 16) ^ $8000 for unsigned >> 5.
        .endif
        lsr
        lsr
        lsr
        lsr
        lsr
        sec
        sbc     #$0400
        sta     f:GSU_LIVE_POSE_ADDRESS+2+2*I,x
        .endrepeat
.ifdef GR_CASTLE_ROSTER
        lda     f:RDDIVL
        and     #$00ff
        ora     z:gr_dp_box_y
        sta     f:GSU_LIVE_POSE_ADDRESS,x
.endif
@NextActor:
.ifdef GR_NEXT
        lda     a:qce+GR_NEXT_POSE,y
        sta     a:gr_render_offset
        lda     a:qce+GR_NEXT,y
.else
        txa
        clc
        adc     #GSU_GRUNT_POSE_BYTES
        sta     a:gr_render_offset
        tya
        clc
        adc     #QC_ENTITY_STRIDE
.endif
        tay
        cmp     #QC_GRUNT_DROP
        bcs     :+
        jmp     @Actor
:
  .endif
.endif
.endif
.ifdef QC_ARMOR_COUNT
        .repeat QC_ARMOR_COUNT, I
        .scope
        base = (QC_GRUNT_COUNT+I)*GSU_GRUNT_POSE_BYTES
        lda     f:QuakeCArmorMask
        bit     #(1 << I)
        beq     hidden
        ; Stock EF_ROTATE turns at 100 degrees per game second.
        lda     a:.loword(armor_yaw)
        ora     #(.ident(.sprintf("QC_ARMOR_%d_SPRITEROW", I)) << 8)
        bra     store
hidden: lda     #GSU_HIDDEN_ACTOR_POSE
store:  sta     f:GSU_LIVE_POSE_ADDRESS+base
        .repeat 3, J
        lda     #.loword(.ident(.sprintf("QC_ARMOR_%d_%c", I, 88+J)))
        sta     f:GSU_LIVE_POSE_ADDRESS+2+base+2*J
        .endrepeat
        .endscope
        .endrepeat
.endif
.ifdef QC_NAIL_COUNT
        base = (GSU_BACKPACK_FIRST-1-.defined(QC_SSG_ROW))*GSU_GRUNT_POSE_BYTES
        lda     f:QuakeCNailMask
        bit     #(1 << QC_NAIL_COUNT)
        beq     :+
        lda     a:.loword(armor_yaw)
        ora     #(QC_NAILGUN_ROW << 8)
        bra     :++
:       lda     #GSU_HIDDEN_ACTOR_POSE
:       sta     f:GSU_LIVE_POSE_ADDRESS+base
        .repeat 3, Axis
        lda     #.loword(.ident(.sprintf("QC_NAILGUN_%c", 88+Axis)))
        sta     f:GSU_LIVE_POSE_ADDRESS+2+base+2*Axis
        .endrepeat
.endif
.ifdef QC_SSG_ROW
        jsl     SuperShotgunStage
.endif
.ifdef QC_POWERUP_COUNT
        jsl     PowerupStage
.endif
.ifdef QC_BACKPACK_COUNT
        jsr     BackpackStage
.endif
.ifdef QC_KNIGHT_KEY_ROW
        ; The pickup shares the live depth sort. Hide only its own slot.
        lda     a:.loword(quakec_e1m2_key)
        beq     :+
        lda     #GSU_HIDDEN_ACTOR_POSE
        bra     :++
:       lda     #(QC_KNIGHT_KEY_ROW << 8) | QC_KNIGHT_KEY_YAW
:       sta     f:GSU_LIVE_POSE_ADDRESS+GSU_KNIGHT_KEY_SLOT*GSU_GRUNT_POSE_BYTES
        lda     #.loword(QC_KNIGHT_KEY_X)
        sta     f:GSU_LIVE_POSE_ADDRESS+2+GSU_KNIGHT_KEY_SLOT*GSU_GRUNT_POSE_BYTES
        lda     #.loword(QC_KNIGHT_KEY_Y)
        sta     f:GSU_LIVE_POSE_ADDRESS+2+GSU_KNIGHT_KEY_SLOT*GSU_GRUNT_POSE_BYTES+2
        lda     #.loword(QC_KNIGHT_KEY_Z)
        sta     f:GSU_LIVE_POSE_ADDRESS+2+GSU_KNIGHT_KEY_SLOT*GSU_GRUNT_POSE_BYTES+4
.ifdef QC_CAMPAIGN_ITEMS
        ldx     #((GSU_KNIGHT_KEY_SLOT+1)*GSU_GRUNT_POSE_BYTES)
        jsl     NailStage
.ifdef QC_CASTLE_PACK_COUNT
        jsr     BackpackStage
.endif
.ifdef QC_CASTLE_AMBUSH
        jsl     CastleAmbushStage
.endif
.ifdef QC_OGRE_SPRAY
        jsr     GibStage
        jsr     OgreEffectsStage
.endif
.ifdef QC_IMPACT_ROW
        jsl     CombatImpactStage
.endif
.ifdef QC_CASTLE_FLAME_BASE
        jsl     CastleStageScenery
.endif
        txa
        lsr
        lsr
        lsr
        sta     f:GSU_DATA_BASE+GSU_CAMPAIGN_POSE_COUNT
.endif
.endif
        plb
        rtl

.if .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and .defined(PLAYABLE_MAP_ID)
.pushseg
.segment "BSP_CPU_WALK_RESUME"
; Complete E1M1 actor pose stager with unrolled actor 0, split grunt/dog frame
; table lookup, DP scratch, and inline WRDIVL/90 overlapped with Q3->Q2 origin.
GruntStageRosterE1M1:
        RW_assume a16i16
        ldy     #QC_GRUNT
        stz     z:gr_dp_box_x
        lda     a:qce+QC_FIELD_MODEL,y
        bne     @Actor0Visible
        lda     #GSU_HIDDEN_ACTOR_POSE
        sta     f:GSU_LIVE_POSE_ADDRESS
        bra     @Actor0Done
@Actor0Visible:
.ifdef QC_GIB_FIRST_ROW
        lda     a:qce+GIB_RECORDS+GIB_ROW,y
        bpl     :+
        and     #$00ff
        xba
        bra     @AngleOrigin
:
.endif
        lda     a:grunt_frame
        tax
        lda     f:GruntFrameRows,x
        and     #$00ff
        xba
        ora     a:grunt_yaw
        sta     f:GSU_LIVE_POSE_ADDRESS
        .repeat 3, I
        lda     a:qce+QC_FIELD_ORIGIN+2*I,y
        clc
        .if I = 2
        adc     #$7f60
        .else
        adc     #$8010
        .endif
        lsr
        lsr
        lsr
        lsr
        lsr
        sec
        sbc     #$0400
        sta     f:GSU_LIVE_POSE_ADDRESS+2+2*I
        .endrepeat
@Actor0Done:
        ldx     #0
        brl     @NextActor
@GruntLoop:
        lda     a:qce+QC_FIELD_MODEL,y
        bne     :+
        jmp     @Hidden
:
.ifdef QC_GIB_FIRST_ROW
        lda     a:qce+GIB_RECORDS+GIB_ROW,y
        bpl     :+
        jmp     @GibRow
:
.endif
        lda     a:qce+QC_FIELD_FRAME,y
        asl
        asl
        xba
        and     #$03ff
        tax
        lda     f:GruntFrameRows,x
        and     #$00ff
        xba
@AngleOrigin:
        sta     z:gr_dp_box_y
        ldx     z:gr_dp_box_x
        lda     a:qce+QC_FIELD_ANGLES+2,y
        cmp     #90*256
        bcc     :+
        jmp     @Saturated
:       sta     f:WRDIVL
        RW      a8
        lda     #90
        sta     f:WRDIVB
        RW      a16
        .repeat 3, I
        lda     a:qce+QC_FIELD_ORIGIN+2*I,y
        clc
        .if I = 2
        adc     #$7f60
        .else
        adc     #$8010
        .endif
        lsr
        lsr
        lsr
        lsr
        lsr
        sec
        sbc     #$0400
        sta     f:GSU_LIVE_POSE_ADDRESS+2+2*I,x
        .endrepeat
        lda     f:RDDIVL
        ora     z:gr_dp_box_y
        sta     f:GSU_LIVE_POSE_ADDRESS,x
@NextActor:
.ifdef GR_NEXT
        lda     a:qce+GR_NEXT_POSE,y
        sta     z:gr_dp_box_x
        lda     a:qce+GR_NEXT,y
.else
        txa
        clc
        adc     #GSU_GRUNT_POSE_BYTES
        sta     z:gr_dp_box_x
        tya
        clc
        adc     #QC_ENTITY_STRIDE
.endif
        tay
.ifdef QC_DOG_FIRST
        cmp     #QC_DOG_FIRST
        bcs     :+
        jmp     @GruntLoop
:       cmp     #QC_GRUNT_DROP
        bcc     @DogLoop
.else
        cmp     #QC_GRUNT_DROP
        bcs     :+
        jmp     @GruntLoop
:
.endif
        rtl
@Hidden:
        ldx     z:gr_dp_box_x
        lda     #GSU_HIDDEN_ACTOR_POSE
        sta     f:GSU_LIVE_POSE_ADDRESS,x
        bra     @NextActor
.ifdef QC_GIB_FIRST_ROW
@GibRow:
        and     #$00ff
        xba
        jmp     @AngleOrigin
.endif
.ifdef QC_DOG_FIRST
@DogLoop:
        lda     a:qce+QC_FIELD_MODEL,y
        beq     @Hidden
  .ifdef QC_GIB_FIRST_ROW
        lda     a:qce+GIB_RECORDS+GIB_ROW,y
        bmi     @GibRow
  .endif
        lda     a:qce+QC_FIELD_FRAME,y
        asl
        asl
        xba
        and     #$03ff
        tax
        lda     f:GruntFrameRows+QC_DOG_FRAME_MAP_OFFSET,x
        and     #$00ff
        xba
        jmp     @AngleOrigin
.endif
@Saturated:
        lda     #255
        ora     z:gr_dp_box_y
        sta     f:GSU_LIVE_POSE_ADDRESS,x
        .repeat 3, I
        lda     a:qce+QC_FIELD_ORIGIN+2*I,y
        clc
        .if I = 2
        adc     #$7f60
        .else
        adc     #$8010
        .endif
        lsr
        lsr
        lsr
        lsr
        lsr
        sec
        sbc     #$0400
        sta     f:GSU_LIVE_POSE_ADDRESS+2+2*I,x
        .endrepeat
        jmp     @NextActor
.popseg
.endif

.ifdef GR_STAGE_E1M2
.pushseg
.segment "PLAYABLE_STREAM_CACHE"
GrPoseShadow: .res QC_GRUNT_COUNT * GSU_GRUNT_POSE_BYTES
.segment "BSP_CPU_WALK_RUN"
; E1M2 delta-staged actor pose uploader. Splits species loops to skip per-actor
; range checks, caches raw Q3 origin + Q6 yaw in GrPoseShadow (indexed by pose
; offset X), and skips WRDIVL/90 and Q3->Q2 shifts for unchanged monsters.
; GruntHideRoster fills GSU_LIVE_POSE_ADDRESS with GSU_HIDDEN_ACTOR_POSE on
; every load/restart, which forces @FullStage on first visible upload.
.assert QC_GRUNT < QC_SOLDIER_FIRST && QC_SOLDIER_FIRST < QC_OGRE_FIRST && QC_OGRE_FIRST < QC_FIEND_FIRST && QC_FIEND_FIRST < QC_SCRAG_FIRST && QC_SCRAG_FIRST < QC_GRUNT_DROP, error, "E1M2 roster species order changed"
.macro GRUNT_E1M2_SPECIES_LOOP label, frame_offset
label:
        lda     a:qce+QC_FIELD_MODEL,y
        bne     :+
        jmp     @Hidden
:
  .ifdef QC_GIB_FIRST_ROW
        lda     a:qce+GIB_RECORDS+GIB_ROW,y
        bpl     :+
        jmp     @GibRow
:
  .endif
        lda     a:qce+QC_FIELD_FRAME,y
        asl
        asl
        xba
        and     #$03ff
        tax
        lda     f:GruntFrameRows+frame_offset,x
        and     #$00ff
        xba
        jmp     @StageRow
.endmacro
GruntStageRosterE1M2:
        RW_assume a16i16
        lda     a:gr_pose_staged_valid
        beq     :+
        rtl
:       inc
        sta     a:gr_pose_staged_valid
        stz     z:gr_dp_box_x
        ldy     #QC_GRUNT
        GRUNT_E1M2_SPECIES_LOOP @KnightLoop, 0
        GRUNT_E1M2_SPECIES_LOOP @SoldierLoop, QC_SOLDIER_FRAME_OFFSET
        GRUNT_E1M2_SPECIES_LOOP @OgreLoop, QC_OGRE_FRAME_OFFSET
        GRUNT_E1M2_SPECIES_LOOP @FiendLoop, QC_FIEND_FRAME_OFFSET
        GRUNT_E1M2_SPECIES_LOOP @ScragLoop, QC_SCRAG_FRAME_OFFSET
.ifdef QC_GIB_FIRST_ROW
@GibRow:
        and     #$00ff
        xba
.endif
@StageRow:
        sta     z:gr_dp_box_y
        ldx     z:gr_dp_box_x
        lda     f:GSU_LIVE_POSE_ADDRESS,x
        cmp     #GSU_HIDDEN_ACTOR_POSE
        bne     :+
        jmp     @FullStage
:       sta     z:gr_dp_box_z
        lda     a:qce+QC_FIELD_ANGLES+2,y
        cmp     f:GrPoseShadow+6,x
        beq     :+
        jmp     @AngleChanged
:       lda     z:gr_dp_box_z
        and     #$ff00
        cmp     z:gr_dp_box_y
        beq     @CheckOrigin
        lda     z:gr_dp_box_z
        and     #$00ff
        ora     z:gr_dp_box_y
        sta     f:GSU_LIVE_POSE_ADDRESS,x
@CheckOrigin:
        .repeat 3, I
        lda     a:qce+QC_FIELD_ORIGIN+2*I,y
        cmp     f:GrPoseShadow+2*I,x
        beq     :+
        sta     f:GrPoseShadow+2*I,x
        clc
        .if I = 2
        adc     #$7f60
        .else
        adc     #$8010
        .endif
        lsr
        lsr
        lsr
        lsr
        lsr
        sec
        sbc     #$0400
        sta     f:GSU_LIVE_POSE_ADDRESS+2+2*I,x
:
        .endrepeat
@NextActor:
        lda     a:qce+GR_NEXT_POSE,y
        sta     z:gr_dp_box_x
        lda     a:qce+GR_NEXT,y
        tay
        cmp     #QC_OGRE_FIRST
        bcs     @UpperSpecies
        cmp     #QC_SOLDIER_FIRST
        bcs     :+
        jmp     @KnightLoop
:       jmp     @SoldierLoop
@UpperSpecies:
        cmp     #QC_FIEND_FIRST
        bcs     :+
        jmp     @OgreLoop
:       cmp     #QC_SCRAG_FIRST
        bcs     :+
        jmp     @FiendLoop
:       cmp     #QC_GRUNT_DROP
        bcs     :+
        jmp     @ScragLoop
:       rtl
@Hidden:
        ldx     z:gr_dp_box_x
        lda     #GSU_HIDDEN_ACTOR_POSE
        sta     f:GSU_LIVE_POSE_ADDRESS,x
        bra     @NextActor
@AngleChanged:
        sta     f:GrPoseShadow+6,x
        sta     f:WRDIVL
        RW      a8
        lda     #90
        sta     f:WRDIVB
        RW      a16
        ; Overlap 16-cycle WRDIVL latency with delta origin checks (>= 39 cycles).
        .repeat 3, I
        lda     a:qce+QC_FIELD_ORIGIN+2*I,y
        cmp     f:GrPoseShadow+2*I,x
        beq     :+
        sta     f:GrPoseShadow+2*I,x
        clc
        .if I = 2
        adc     #$7f60
        .else
        adc     #$8010
        .endif
        lsr
        lsr
        lsr
        lsr
        lsr
        sec
        sbc     #$0400
        sta     f:GSU_LIVE_POSE_ADDRESS+2+2*I,x
:
        .endrepeat
        lda     f:RDDIVL
        and     #$00ff
        ora     z:gr_dp_box_y
        sta     f:GSU_LIVE_POSE_ADDRESS,x
        brl     @NextActor
@FullStage:
        lda     a:qce+QC_FIELD_ANGLES+2,y
        sta     f:GrPoseShadow+6,x
        sta     f:WRDIVL
        RW      a8
        lda     #90
        sta     f:WRDIVB
        RW      a16
        .repeat 3, I
        lda     a:qce+QC_FIELD_ORIGIN+2*I,y
        sta     f:GrPoseShadow+2*I,x
        clc
        .if I = 2
        adc     #$7f60
        .else
        adc     #$8010
        .endif
        lsr
        lsr
        lsr
        lsr
        lsr
        sec
        sbc     #$0400
        sta     f:GSU_LIVE_POSE_ADDRESS+2+2*I,x
        .endrepeat
        lda     f:RDDIVL
        and     #$00ff
        ora     z:gr_dp_box_y
        sta     f:GSU_LIVE_POSE_ADDRESS,x
        brl     @NextActor
.popseg
.endif

.endif
; Entity angles remain Q6 degrees in the VM, while presentation and sine
; tables use a byte per turn. One byte-angle step is exactly 90 Q6 units.
GruntAngleIndex:
.if .defined(PLAYABLE_GRUNT_DP) .and .defined(PLAYABLE_MAP_ID)
.assert .defined(QC_QUEUED_INPUT), error, "Angle divide requires foreground gameplay"
        cmp     #90*256
        bcs     @Saturated
        ; The playable VBlank handler leaves the S-CPU ALU to foreground.
        sta     f:WRDIVL
        RW      a8
        lda     #90
        sta     f:WRDIVB
        RW      a16
        .repeat 7                    ; At least 16 CPU cycles including REP.
        nop
        .endrepeat
        lda     f:RDDIVL
        tax
        beq     @Flags               ; The old loop did not store on a zero quotient.
        lda     f:RDMPYL
        sta     a:gr_trial
        clv                          ; All in-range word subtractions were nonnegative.
        txa
@Flags: lsr                          ; The last trial retained the low quotient bit in C.
        txa
        rts
@Saturated:
        ; All eight trials accepted. Preserve the final subtraction's flags.
        sbc     #90*254
        sbc     #90
        sta     a:gr_trial
        lda     #255
        tax
        rts
.else
        ldx     #0
        .repeat 8, I
        cmp     #(90 << (7-I))
        bcc     :+
        sbc     #(90 << (7-I))
        sta     a:gr_trial
        txa
        ora     #(1 << (7-I))
        tax
        ; Preserve the remainder between compare steps.
        lda     a:gr_trial
:       .endrepeat
        txa
        rts
.endif

.ifdef QC_CASTLE_EMITTERS
.include "quake/CastleSound.s"
.endif
