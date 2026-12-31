; A fallen actor can drop one pack. Its class determines the ammunition
; type, so the shared native tail needs only one word for the amount.
PACK_LIFE = 402
PACK_AMMO = 404
PACK_ORIGIN = 406
PACK_VELOCITY = 412

BackpackSpawn:
        ; The stock DropBackpack has computed its payload and random toss
        ; by the time it calls setsize. Its shared VM edict is scratch.
        ldx     a:qcg+QC_GLOBAL_SELF
.ifdef QC_CASTLE_PACK_COUNT
        cpx     #QC_SOLDIER_FIRST
        bcc     @Ignore
        cpx     #QC_FIEND_FIRST
        bcs     @Ignore
        cpx     #QC_OGRE_FIRST
        bcs     @Ogre
        lda     a:qce+QC_GRUNT_DROP+QC_FIELD_AMMO_SHELLS
        bra     @Store
@Ignore:
        rts
@Ogre:  lda     a:qce+QC_GRUNT_DROP+QC_FIELD_AMMO_ROCKETS
@Store: sta     a:qce+PACK_AMMO,x
        lda     #120*64
        sta     a:qce+PACK_LIFE,x
.else
        cpx     #QC_GRUNT
        bcc     @Done
        cpx     #QC_DOG_FIRST
        bcs     @Done
        lda     #120*64
        sta     a:qce+PACK_LIFE,x
        lda     a:qce+QC_GRUNT_DROP+QC_FIELD_AMMO_SHELLS
        sta     a:qce+PACK_AMMO,x
.endif
        .repeat 3, I
        lda     a:qce+QC_FIELD_ORIGIN+2*I,x
          .if I = 2
        sec
        sbc     #24*8
          .endif
        sta     a:qce+PACK_ORIGIN+2*I,x
        lda     a:qce+QC_GRUNT_DROP+QC_FIELD_VELOCITY+2*I
          .repeat 3
        cmp     #$8000
        ror
          .endrepeat
        sta     a:qce+PACK_VELOCITY+2*I,x
        .endrepeat
@Done:  rts

BackpackAdvance:
        sec
.ifdef QC_QUEUED_INPUT
        sbc     a:qc_elapsed_units
.else
        sbc     #1
.endif
        beq     @Expire
        bcs     @Live
@Expire:
        stz     a:qce+PACK_LIFE,x
        rts
@Live:
        sta     a:qce+PACK_LIFE,x
        lda     a:qce+PACK_VELOCITY,x
        ora     a:qce+PACK_VELOCITY+2,x
        ora     a:qce+PACK_VELOCITY+4,x
        beq     @Touch
        jsr     BackpackToss
        ldx     a:gr_tick_actor
@Touch:
        lda     a:shot_player+QC_FIELD_HEALTH
.ifdef QC_CASTLE_PACK_COUNT
        beq     @Blocked
        bpl     :+
@Blocked:
        rts
:
.else
        beq     @Done
        bmi     @Done
.endif
        ; FL_ITEM expands the horizontal extent by 15, and the linked
        ; player has a one-unit margin. The drop's stock box is
        ; (-16,-16,0)..(16,16,56), and the player is 32x32x56.
        .repeat 3, I
        lda     a:shot_player+QC_FIELD_ORIGIN+2*I
        sec
        sbc     a:qce+PACK_ORIGIN+2*I,x
        clc
          .if I = 2
        adc     #33*8
        cmp     #(33+81)*8+1
          .else
        adc     #48*8
        cmp     #96*8+1
          .endif
        bcs     @Done
        .endrepeat
        stz     a:qce+PACK_LIFE,x
.ifdef QC_CASTLE_PACK_COUNT
        cpx     #QC_OGRE_FIRST
        bcc     @Shells
        lda     #NOTICE_ROCKET_PACK
        jsl     PickupNotify
        lda     a:shot_player+QC_FIELD_AMMO_ROCKETS
        clc
        adc     a:qce+PACK_AMMO,x
        cmp     #100*64
        bcc     :+
        lda     #100*64
:       sta     a:shot_player+QC_FIELD_AMMO_ROCKETS
        bra     @Sound
@Shells:
.endif
.ifdef QC_PICKUP_NOTICES
        lda     #NOTICE_BACKPACK
        jsl     PickupNotify
.endif
        lda     a:shot_player+QC_FIELD_AMMO_SHELLS
        clc
        adc     a:qce+PACK_AMMO,x
        cmp     #100*64
        bcc     :+
        lda     #100*64
:       sta     a:shot_player+QC_FIELD_AMMO_SHELLS
        ldx     a:shot_player+QC_FIELD_WEAPON
        cpx     #64
        beq     :+
        cpx     #128
        bne     :++
:       sta     a:shot_player+QC_FIELD_CURRENTAMMO
:
@Sound: inc     a:.loword(quakec_sounds)
        lda     #1
        jsl     GameplayPlaySoundLong
@Done:  rts

BackpackToss:
        lda     a:qce+PACK_VELOCITY+4,x
        sec
        sbc     #40*8
        sta     a:qce+PACK_VELOCITY+4,x
        .repeat 3, I
        lda     a:qce+PACK_ORIGIN+2*I,x
          .if I = 2
        clc
        adc     #24*8                   ; Stock hull 1 begins 24 below its origin.
          .endif
        asl
        sta     a:w_from+2*I
        lda     a:qce+PACK_VELOCITY+2*I,x
        jsr     DogVelocityStep
        clc
        adc     a:w_from+2*I
        sta     a:w_to+2*I
        .endrepeat
        jsr     WalkTrace
        php
        ldx     a:gr_tick_actor
        .repeat 3, I
        lda     a:w_result+2*I
        inc
        cmp     #$8000
        ror
          .if I = 2
        sec
        sbc     #24*8
          .endif
        sta     a:qce+PACK_ORIGIN+2*I,x
        .endrepeat
        plp
        bcc     @Done
        lda     a:w_normal+4
        bmi     @Wall
        cmp     #WALK_FLOOR_Z
        bcc     @Wall
        stz     a:qce+PACK_VELOCITY,x
        stz     a:qce+PACK_VELOCITY+2,x
        stz     a:qce+PACK_VELOCITY+4,x
@Done:  rts
@Wall:
        stz     a:w_dot
        stz     a:w_dot_high
        .repeat 3, I
        ldx     a:gr_tick_actor
.ifdef QC_CASTLE_PACK_COUNT
        ; Q4 to Q3 rounds up. On a negative face that can put the pack
        ; inside the wall and block all later sweeps down to the floor.
        lda     a:w_normal+2*I
        bpl     :+
        dec     a:qce+PACK_ORIGIN+2*I,x
:
.endif
        lda     a:qce+PACK_VELOCITY+2*I,x
        ldx     a:w_normal+2*I
        jsr     WalkMultiply
        lda     a:w_dot
        clc
        adc     z:w_mul_low
        sta     a:w_dot
        lda     a:w_dot_high
        adc     z:w_mul_high
        sta     a:w_dot_high
        .endrepeat
        lda     a:w_dot
        sta     z:w_mul_low
        lda     a:w_dot_high
        sta     z:w_mul_high
        jsr     WalkProductQ14
        sta     a:w_progress
        .repeat 3, I
        lda     a:w_normal+2*I
        ldx     a:w_progress
        jsr     WalkMultiply
        jsr     WalkProductQ14
        sta     a:w_temp
        ldx     a:gr_tick_actor
        lda     a:qce+PACK_VELOCITY+2*I,x
        sec
        sbc     a:w_temp
        sta     a:qce+PACK_VELOCITY+2*I,x
        .endrepeat
        rts

BackpackStage:
        ldy     #QC_GRUNT
.ifndef QC_CASTLE_PACK_COUNT
        ldx     #(GSU_BACKPACK_FIRST*GSU_GRUNT_POSE_BYTES)
.endif
@Next:
        lda     a:qce+PACK_LIFE,y
.ifdef QC_GIB_FIRST_ROW
        bmi     @Skip
.endif
        beq     @Skip
.ifdef QC_CASTLE_PACK_COUNT
        ; The campaign publishes active missiles first. Keep the hardware
        ; limit even if an external fixture fills all projectile slots.
        cpx     #GSU_ALIAS_TRANSIENT_COUNT*GSU_GRUNT_POSE_BYTES
        bcc     :+
        rts
:
.endif
.ifdef QC_ARMOR_COUNT
        lda     a:.loword(armor_yaw)
.else
        lda     f:live_alias_phase_q32+2
        xba
        and     #$ff
.endif
        ora     #(QC_BACKPACK_ROW<<8)
        sta     f:GSU_LIVE_POSE_ADDRESS,x
        .repeat 3, I
        lda     a:qce+PACK_ORIGIN+2*I,y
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
        txa
        clc
        adc     #GSU_GRUNT_POSE_BYTES
        tax
@Skip:
.ifdef GR_NEXT
        lda     a:qce+GR_NEXT,y
.else
        tya
        clc
        adc     #QC_ENTITY_STRIDE
.endif
        tay
.ifdef QC_CASTLE_PACK_COUNT
        cmp     #QC_FIEND_FIRST
        bcs     :+
        jmp     @Next
:       rts
.else
        cmp     #QC_DOG_FIRST
        bcs     :+
        jmp     @Next
:
.ifdef QC_NAIL_COUNT
        jsl     NailStage
.endif
.ifdef QC_EXPLOBOX
        jsl     ExploboxStage
.endif
.ifdef QC_GIB_FIRST_ROW
        jsr     GibStage
.endif
.ifdef QC_E1M1_TELEPORT
        jsr     TeleportStage
.endif
.ifdef QC_IMPACT_ROW
        jsl     CombatImpactStage
.endif
        txa
        .repeat 3
        lsr
        .endrepeat
        sta     f:GSU_DATA_BASE+GSU_BACKPACK_TOKEN_COUNT
        rts
.endif
