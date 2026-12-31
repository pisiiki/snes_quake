; Four immutable trigger volumes, in BSP order. Only the two short activation
; windows and their four fog events need storage. Worldspawn's native extension
; is independent of the actor tails used for packs, gibs and projectiles.
AM_DEATH   = qce + QC_CASTLE_AMBUSH
AM_SHOT    = AM_DEATH+2
AM_RELAY   = AM_DEATH+4
AM_OWNER   = AM_DEATH+6
AM_LIFE    = AM_OWNER+2
AM_SOURCE  = AM_OWNER+4
AM_ROW     = AM_OWNER+40
AM_INDEX   = AM_ROW+2
AM_LOW     = AM_INDEX+2
AM_HIGH    = AM_LOW+6
.assert AM_HIGH+6-qce <= QC_ENTITY_STRIDE, error, "Ambush events outside worldspawn"
.ifdef PLAYABLE_ACTOR_FIELD_END
.assert PLAYABLE_ACTOR_FIELD_END <= QC_CASTLE_AMBUSH, error, "Ambush events overlap stock fields"
.endif

; The portal service and pose writer share a separate FastROM bank.
; Only these short adapters need the VM's program bank.
AmbushCallQCMonsterUse:
        jsr     QCMonsterUse
        rtl
AmbushCallShotgunRandom:
        jsr     ShotgunRandom
        rtl
AmbushCallGruntStoreOrigin:
        jsr     GruntStoreOrigin
        rtl
AmbushCallQuakeCInvokeOuter:
        jsr     QuakeCInvokeOuter
        rtl

.pushseg
.segment "BSP_CPU_QUAKEC_BOOT"
.ifdef QC_CASTLE_FLAME_BASE
.include "quake/CastleScenery.s"
.endif
; A is a positive relative Q6 timer. Saturate at zero across service steps.
CastleAmbushDecay:
.ifdef QC_QUEUED_INPUT
        sec
        sbc     a:qc_elapsed_units
        bcs     :+
        lda     #0
:       rts
.else
        dec
        rts
.endif

CastleAmbushTick:
        lda     a:AM_SHOT
        beq     :+
        jsr     CastleAmbushDecay
        sta     a:AM_SHOT
:       lda     a:AM_RELAY
        beq     :+
        jsr     CastleAmbushDecay
        sta     a:AM_RELAY
:       lda     a:qc_alert_uses
        bit     #1 << QC_CASTLE_SHOT_GROUP
        beq     :+
        lda     #13                     ; teleport_use opens for 0.2 s.
        sta     a:AM_SHOT
:       lda     a:gr_skill_mask
        bit     #$400
        beq     @Scan
        lda     a:AM_DEATH
        bne     @Scan
        lda     a:qce+QC_AMBUSH_RELAY+QC_FIELD_HEALTH
        beq     @Death
        bpl     @Scan
@Death:
        inc     a:AM_DEATH
        lda     #13
        sta     a:AM_RELAY
        ; Killed stores the actual attacker as the dying monster's enemy.
        ; The BSP's t143 recipients are ordered #508 before #509.
        .repeat 2,I
        lda     f:CastlePortal_actor+6-2*I
        tay
        ldx     a:qce+QC_AMBUSH_RELAY+QC_FIELD_ENEMY
        jsl     AmbushCallQCMonsterUse
        .endrepeat
@Scan:
        lda     a:AM_SHOT
        ora     a:AM_RELAY
        .repeat 4,I
        ora     a:AM_LIFE+10*I
        .endrepeat
        bne     :+
        rtl
:       stz     a:AM_ROW
        stz     a:AM_INDEX
@Portal:
        ldy     a:AM_ROW
        lda     a:AM_LIFE,y
        beq     @Ready
        pha
        jsr     CastleAmbushDecay
        sta     a:AM_LIFE,y
        pla
        cmp     #10
        bcc     @Next
        lda     a:AM_LIFE,y
        cmp     #10
        bcs     @Touch
        ; Both spawn_tfog callbacks play at 0.2 s.
        jsr     CastleAmbushSound
        jsr     CastleAmbushSound
        bra     @Next
@Ready:
        lda     a:AM_INDEX
        and     #4
        lsr
        tax
        lda     a:AM_SHOT,x
        beq     @Next
        jsr     CastleAmbushEnter
        bcc     @Next
@Touch:
        jsr     CastleAmbushDeathTouch
@Next:
        lda     a:AM_ROW
        clc
        adc     #10
        sta     a:AM_ROW
        inc     a:AM_INDEX
        inc     a:AM_INDEX
        lda     a:AM_INDEX
        cmp     #8
        bcc     @Portal
        rtl

CastleAmbushSound:
        jsl     AmbushCallShotgunRandom
        sta     a:gr_trial
        asl
        asl
        clc
        adc     a:gr_trial
        .repeat 6
        lsr
        .endrepeat
        clc
        adc     #GAMEPLAY_PCM_TELEPORT_FIRST
        jsl     GameplayPlayTrackLong
        rts

; Relink living slideboxes inside an armed volume. Do not teleport an absent,
; already dead or displaced recipient merely because it has the targetname.
CastleAmbushEnter:
        ldx     a:AM_INDEX
        ldy     #QC_GRUNT
@Find:
        lda     a:qce+QC_FIELD_HEALTH,y
        beq     @Skip
        bmi     @Skip
        lda     a:qce+QC_FIELD_SOLID,y
        cmp     #3*64
        bne     @Skip
        .repeat 3,I
        lda     f:.ident(.sprintf("CastlePortal_maxQ3%c",88+I)),x
        sec
        sbc     a:qce+QC_FIELD_ABSMIN+2*I,y
        bmi     @Skip
        lda     a:qce+QC_FIELD_ABSMAX+2*I,y
        sec
        sbc     f:.ident(.sprintf("CastlePortal_minQ3%c",88+I)),x
        bmi     @Skip
        .endrepeat
        bra     @Arrive
@Skip:
        tya
        clc
        adc     #QC_ENTITY_STRIDE
        tay
        cmp     #QC_GRUNT_DROP
        bcc     @Find
        clc
        rts
@Arrive:
        sty     a:qcg+QC_GLOBAL_SELF
        tya
        ldy     a:AM_ROW
        sta     a:AM_OWNER,y
        lda     #22
        sta     a:AM_LIFE,y
        .repeat 3,I
        ldx     a:qcg+QC_GLOBAL_SELF
        lda     a:qce+QC_FIELD_ORIGIN+2*I,x
        sta     a:AM_SOURCE+2*I,y
        stz     a:qce+QC_FIELD_ANGLES+2*I,x
        ldx     a:AM_INDEX
        lda     f:.ident(.sprintf("CastlePortal_originQ3%c",88+I)),x
        sta     a:gr_move_q3+2*I
        .endrepeat
        ldy     a:qcg+QC_GLOBAL_SELF
        lda     f:CastlePortal_yaw,x
        sta     a:qce+QC_FIELD_ANGLES+2,y
        lda     a:qce+QC_FIELD_FLAGS,y
        and     #$fdff
        sta     a:qce+QC_FIELD_FLAGS,y
        jsl     AmbushCallGruntStoreOrigin
        sec
        rts

; spawn_tdeath expands the owner's box by one. SV_LinkEdict pads both boxes
; by one more unit. The effect stays at the destination as the owner moves.
CastleAmbushDeathTouch:
        ldx     a:AM_INDEX
        ldy     a:AM_ROW
        lda     a:AM_OWNER,y
        tay
        .repeat 3,I
        lda     f:.ident(.sprintf("CastlePortal_originQ3%c",88+I)),x
        clc
        adc     a:qce+QC_FIELD_MINS+2*I,y
        sec
        sbc     #3*8
        sta     a:AM_LOW+2*I
        lda     f:.ident(.sprintf("CastlePortal_originQ3%c",88+I)),x
        clc
        adc     a:qce+QC_FIELD_MAXS+2*I,y
        clc
        adc     #3*8
        sta     a:AM_HIGH+2*I
        .endrepeat
        lda     a:shot_player+QC_FIELD_HEALTH
        beq     @Others
        bmi     @Others
        lda     a:shot_player+QC_FIELD_TAKEDAMAGE
        beq     @Others
        .repeat 3,I
        lda     a:shot_player+QC_FIELD_ORIGIN+2*I
        clc
        adc     #(16+16*(I=2))*8
        sec
        sbc     a:AM_LOW+2*I
        bmi     @Others
        lda     a:AM_HIGH+2*I
        clc
        adc     #(16+8*(I=2))*8
        sec
        sbc     a:shot_player+QC_FIELD_ORIGIN+2*I
        bmi     @Others
        .endrepeat
        tyx                             ; tdeath_touch protects the player.
        jsr     CastleAmbushKill
@Others:
        ldx     #QC_GRUNT
@Actor:
        ldy     a:AM_ROW
        txa
        cmp     a:AM_OWNER,y
        beq     @Skip
        lda     a:qce+QC_FIELD_HEALTH,x
        beq     @Skip
        bmi     @Skip
        lda     a:qce+QC_FIELD_TAKEDAMAGE,x
        beq     @Skip
        .repeat 3,I
        lda     a:qce+QC_FIELD_ORIGIN+2*I,x
        clc
        adc     a:qce+QC_FIELD_MAXS+2*I,x
        sec
        sbc     a:AM_LOW+2*I
        bmi     @Skip
        lda     a:qce+QC_FIELD_ORIGIN+2*I,x
        clc
        adc     a:qce+QC_FIELD_MINS+2*I,x
        sec
        sbc     a:AM_HIGH+2*I
        beq     :+
        bpl     @Skip
:
        .endrepeat
        phx
        jsr     CastleAmbushKill
        plx
@Skip:
        txa
        clc
        adc     #QC_ENTITY_STRIDE
        tax
        cmp     #QC_GRUNT_DROP
        bcs     :+
        jmp     @Actor
:       rts

CastleAmbushKill:
        lda     a:qce+QC_FIELD_HEALTH,x
        beq     @Done
        bmi     @Done
        lda     #.loword(-99*64)         ; Killed clamps stock 50000 damage.
        sta     a:qce+QC_FIELD_HEALTH,x
        stx     a:qcg+8
        stx     a:qcg+QC_GLOBAL_OTHER
        lda     #QC_GRUNT_DROP
        sta     a:qcg+14
        sta     a:qcg+QC_GLOBAL_SELF
        lda     a:grunt_clock
        sta     a:qcg+QC_GLOBAL_TIME
        lda     #4096
        sta     z:qc_budget
        lda     #QC_AMBUSH_KILLED
        jsl     AmbushCallQuakeCInvokeOuter
@Done:  rts

; Reuse the stock single-view TE_TELEPORT raster. Like missiles and packs,
; effects occupy only the remaining live alias entries of this rendered frame.
CastleAmbushStage:
        stz     a:AM_INDEX
        stz     a:AM_ROW
@Event:
        ldy     a:AM_ROW
        lda     a:AM_LIFE,y
        beq     @Next
        phx
        tax
        lda     f:CastleAmbushFrames-1,x
        plx
        and     #$00ff
        ora     #$fe00
        sta     a:gr_trial
        ldy     a:AM_ROW
        .repeat 3,I
        lda     a:AM_SOURCE+2*I,y
        sta     a:gr_vector+2*I
        .endrepeat
        jsr     CastleAmbushCloud
        phx
        ldx     a:AM_INDEX
        .repeat 3,I
        lda     f:.ident(.sprintf("CastlePortal_fogQ3%c",88+I)),x
        sta     a:gr_vector+2*I
        .endrepeat
        plx
        jsr     CastleAmbushCloud
@Next:
        lda     a:AM_ROW
        clc
        adc     #10
        sta     a:AM_ROW
        inc     a:AM_INDEX
        inc     a:AM_INDEX
        lda     a:AM_INDEX
        cmp     #8
        bcc     @Event
        rtl

CastlePlayerFogCloud:
        ldy     #0
@Strip:
        cpx     #(128*GSU_GRUNT_POSE_BYTES)
        bcs     @Done
        jsr     CastleAmbushCloudPose
        cpy     #3
        bcc     @Strip
@Done:  rts

CastleAmbushCloud:
        ldy     #0
@Strip:
        cpx     #(GSU_ALIAS_TRANSIENT_COUNT*GSU_GRUNT_POSE_BYTES)
        bcs     @Done
        jsr     CastleAmbushCloudPose
        cpy     #3
        bcc     @Strip
@Done:  rts

CastleAmbushCloudPose:
        tya
        clc
        adc     a:gr_trial
        sta     f:GSU_LIVE_POSE_ADDRESS,x
        .repeat 3,I
        lda     a:gr_vector+2*I
        clc
        adc     #$8010-176*(I=2)
        .repeat 5
        lsr
        .endrepeat
        sec
        sbc     #$0400
        sta     f:GSU_LIVE_POSE_ADDRESS+2+2*I,x
        .endrepeat
        txa
        clc
        adc     #GSU_GRUNT_POSE_BYTES
        tax
        iny
        rts

CastleAmbushFrames:
        .repeat 22, I
        .byte 3*(((21-I)*20+16)/64)
        .endrepeat
.popseg
