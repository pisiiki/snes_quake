; Original START's point contents and three misc_fireball entities.
.assert QC_GRUNT_COUNT = 0, error, "START hazards use the basic-map clock"
.assert QC_START_FIREBALL_EMITTERS = 3, error, "START has three authored emitters"

start_lava_point = .loword(StartLavaPoint)
start_lava_dot = .loword(StartLavaDot)
start_lava_eye = .loword(StartLavaEye)
start_lava_probe = .loword(StartLavaProbeLevel)
start_fireball_walk_save = .loword(StartFireballWalkSave)
start_fireball_emitters = .loword(StartFireballEmitters)
start_fireballs = .loword(StartFireballs)

; Keep the hull and multiply entry points in their existing code bank.
StartHazardMultiply:
        jsr     WalkMultiply
        rtl

StartFireballTrace:
        stz     a:qcg+QC_GLOBAL_TRACE_ENT
.ifdef PLAYABLE_START_CLEAR_BYTES
        ; Both live endpoints must lie in one certified empty Q3 volume.
        ; Unsigned subtraction rejects values on either side of the interval.
        ldx     #PLAYABLE_START_CLEAR_BYTES-12
@Box:
        ; Y separates the channels, then Z distinguishes the two heights.
        .macro START_CHECK_AXIS Axis
        lda     a:w_from+2*Axis
        sec
        sbc     f:StartFireballClear+4*Axis,x
        cmp     f:StartFireballClear+4*Axis+2,x
        bcs     @NextBox
        lda     a:w_to+2*Axis
        sec
        sbc     f:StartFireballClear+4*Axis,x
        cmp     f:StartFireballClear+4*Axis+2,x
        bcs     @NextBox
        .endmacro
        START_CHECK_AXIS 1
        START_CHECK_AXIS 2
        START_CHECK_AXIS 0
        .delmacro START_CHECK_AXIS
        QC_YIELD_COORDINATE_STREAM
        .repeat 3, Axis
        lda     a:w_to+2*Axis
        sta     a:w_result+2*Axis
        stz     a:w_normal+2*Axis
        .endrepeat
        bra     @Clear
@NextBox:
        txa
        ; Every failed comparison leaves carry set.
        sbc     #12
        tax
        bmi     @World
        jmp     @Box
@World:
.endif
        jsr     ShotHull::WalkTrace
        bcs     @Player
@Clear:
        lda     #4096
        sta     z:w_lo
@Player:
        lda     a:shot_player+QC_FIELD_HEALTH
        beq     @Done
        bmi     @Done
        stz     a:gr_trace_passed
        lda     #QC_ENTITY_STRIDE
        jsr     GruntTraceCandidate
@Done:  rtl

.ifdef PLAYABLE_START_CLEAR_BYTES
StartFireballClear:
        .incbin "Data/PlayableStartClear.bin"
.assert *-StartFireballClear = PLAYABLE_START_CLEAR_BYTES, error, "START clear volumes changed size"
.assert PLAYABLE_START_CLEAR_BYTES .mod 12 = 0, error, "START clear volume record is incomplete"
.endif

.pushseg
.segment "BSP_CPU_START_HAZARDS"
.include "quake/GameplayTrack.s"

StartHazardInit:
        lda     #$5a61                 ; Private RNG. START hazards never perturb QuakeC.
        sta     a:start_fireball_rng
        ldy     #0
@Emitter:
        jsr     StartFireballRandomDelay
        inc
        sta     a:start_fireball_emitters,y
        iny
        iny
        cpy     #2*QC_START_FIREBALL_EMITTERS
        bcc     @Emitter
        rtl

.ifdef BSP_START_FIREBALL_SPRITE
; The S-CPU freezes these six slots alongside the other render commands.
StartFireballPose:
        phb
        pea     $7f7f
        plb
        plb
        ldx     #0
        ldy     #0
@Pose:  lda     a:start_fireballs+START_FIREBALL_LIFE,y
        bne     @Live
        lda     #$FFFF
        sta     f:GSU_DATA_BASE+GSU_START_FIREBALL_POSES,x
        bra     @Next
@Live:  lda     #BSP_START_FIREBALL_SPRITE
        sta     f:GSU_DATA_BASE+GSU_START_FIREBALL_POSES,x
        .repeat 3, Axis
        lda     a:start_fireballs+2*Axis,y
        clc
        adc     #32
        .repeat 6
        cmp     #$8000
        ror
        .endrepeat
        sta     f:GSU_DATA_BASE+GSU_START_FIREBALL_POSES+2+2*Axis,x
        .endrepeat
@Next:  txa
        clc
        adc     #8
        tax
        tya
        clc
        adc     #START_FIREBALL_RECORD
        tay
        cpx     #8*START_FIREBALL_CAPACITY
        bcs     :+
        jmp     @Pose
:
        plb
        rtl
.endif

StartHazardTick:
        jsr     PowerupServiceTrack
@Sample:
        lda     f:video_tick
        sta     a:start_lava_sample_tick
        lda     a:w_pending
        beq     @Live
        .repeat 3, Axis
        lda     a:w_pending_xyz+2*Axis
        sta     a:start_lava_point+2*Axis
        .endrepeat
        bra     @Stable
@Live:  lda     f:camera_x
        sta     a:start_lava_point
        lda     f:camera_y
        sta     a:start_lava_point+2
        lda     f:camera_z
        sta     a:start_lava_point+4
@Stable:
        lda     f:video_tick
        cmp     a:start_lava_sample_tick
        bne     @Sample
        lda     a:start_lava_point+4
        pha
        jsr     StartLavaEffects
.ifndef QC_QUEUED_INPUT
        lda     a:start_fireball_phase
        clc
        adc     #20
        cmp     #64
        bcc     @StorePhase
        sbc     #64
        sta     a:start_fireball_phase
.endif
        jsr     StartFireballStep
.ifndef QC_QUEUED_INPUT
        bra     @View
@StorePhase:
        sta     a:start_fireball_phase
@View:
.endif
        pla
.ifdef PLAYABLE_MAP_ID
        ldx     a:shot_player+QC_FIELD_HEALTH
        beq     @Lower
        bpl     @Store
@Lower: jsl     DeathViewLowerEye
@Store:
.endif
        sta     a:start_lava_point+4
        jsr     StartLavaViewTint
        rtl

StartLavaAtWalkEye:
        .repeat 3, Axis
        lda     a:w_from+2*Axis
        sta     a:start_lava_point+2*Axis
        .endrepeat
        jsr     StartLavaProbe
        rtl

; View contents only test the eye. Feet in lava can hurt without tinting
; the view, and the eye can still be submerged once the player is dead.
StartLavaViewTint:
        jsr     StartLavaCheckColumn
        bcs     @Dry
        lda     a:start_lava_point+4
        jsr     StartLavaPointContents
        bcc     @Dry
        lda     #START_LAVA_VIEW_TINT
        bra     @Store
@Dry:   lda     #0
@Store: sta     a:.loword(StartViewLavaPalette)
        rts

StartLavaProbe:
        stz     a:start_lava_probe
        jsr     StartLavaCheckColumn
        bcs     @Result
        lda     a:start_lava_point+4
        sta     a:start_lava_eye
        sec
        sbc     #45*16
        jsr     StartLavaPointContents
        bcc     @Result
        inc     a:start_lava_probe
        lda     a:start_lava_eye
        sec
        sbc     #18*16
        jsr     StartLavaPointContents
        bcc     @Result
        inc     a:start_lava_probe
        lda     a:start_lava_eye
        jsr     StartLavaPointContents
        bcc     @Result
        inc     a:start_lava_probe
@Result:
        lda     a:start_lava_probe
        rts

StartLavaCheckColumn:
        lda     a:start_lava_point
        sec
        sbc     #.loword(QC_START_LAVA_X_MIN)
        cmp     #QC_START_LAVA_X_SPAN
        bcs     @Outside
        lda     a:start_lava_point+2
        sec
        sbc     #.loword(QC_START_LAVA_Y_MIN)
        cmp     #QC_START_LAVA_Y_SPAN
@Outside:rts

StartLavaPointContents:
        sta     a:start_lava_point+4
        sec
        sbc     #.loword(QC_START_LAVA_Z_MIN)
        cmp     #QC_START_LAVA_Z_SPAN
        bcs     @Dry
        ldx     #QC_START_LAVA_ROOT
@Node:  lda     f:StartHazardData+4,x
        cmp     #6
        beq     @Oblique
        tay
        lda     a:start_lava_point,y
        eor     #$8000
        cmp     f:StartHazardData+12,x
        bcs     @Front
@Back:  lda     f:StartHazardData+2,x
        bra     @Follow
@Front: lda     f:StartHazardData,x
@Follow:
        tax
        bpl     @Node
        cmp     #.loword(-1)            ; Carry clear for -5, set for dry.
        bcc     @Wet
@Dry:   clc
        rts
@Wet:   sec
        rts
@Oblique:
        stz     a:start_lava_dot
        stz     a:start_lava_dot+2
        .repeat 3, Axis
        lda     f:StartHazardData+6+2*Axis,x
        beq     :+
        phx
        tax
        lda     a:start_lava_point+2*Axis
        jsl     StartHazardMultiply
        plx
        lda     z:w_mul_low
        clc
        adc     a:start_lava_dot
        sta     a:start_lava_dot
        lda     z:w_mul_high
        adc     a:start_lava_dot+2
        sta     a:start_lava_dot+2
:       .endrepeat
        lda     a:start_lava_dot
        cmp     f:StartHazardData+12,x
        lda     a:start_lava_dot+2
        sbc     f:StartHazardData+14,x
        bpl     :+
        jmp     @Back
:       jmp     @Front

StartLavaEffects:
        lda     a:shot_player+QC_FIELD_HEALTH
        beq     @Done
        bmi     @Done
        jsr     StartLavaProbe
        sta     a:start_lava_level
        lda     a:start_lava_wait
        sec
.ifdef QC_QUEUED_INPUT
        sbc     a:qc_elapsed_units
.else
        sbc     #1
.endif
        bcc     @Elapsed
        sta     a:start_lava_wait
        bra     @Entry
@Elapsed:
        stz     a:start_lava_wait
        lda     a:start_lava_level
        beq     @Entry
        lda     a:shot_player+QC_FIELD_RADSUIT_FINISHED
        cmp     a:grunt_clock
        bcc     @Normal
        beq     @Normal
        lda     #64
        bra     @Damage
@Normal:
        lda     #12                     ; Strictly past 12.8 Q6 units starts at elapsed 13.
@Damage:
        sta     a:start_lava_wait
        inc     a:start_lava_damage_events
        lda     a:start_lava_level
        .repeat 7
        asl
        .endrepeat
        sta     a:start_fireball_delay   ; 2 points per level × Q6
        asl
        asl
        clc
        adc     a:start_fireball_delay   ; 10 points per level × Q6
        jsr     StartHazardHurtPlayer
@Entry: lda     a:start_lava_level
        beq     @Outside
        lda     a:start_lava_wet
        bne     @Done
        inc     a:start_lava_wet
        stz     a:start_lava_wait        ; WaterMove clears dmgtime after first entry.
        lda     #25                     ; player/inlava.wav
        bra     @Sound
@Outside:
        lda     a:start_lava_wet
        beq     @Done
        stz     a:start_lava_wet
        lda     #13                     ; misc/outwater.wav
@Sound: jsl     GameplayPlayTrackLong
@Done:  rts

StartHazardHurtPlayer:
        ; START has no armor source or carry-in, matching its other hazards.
        eor     #$ffff
        sec
        adc     a:shot_player+QC_FIELD_HEALTH
        sta     a:shot_player+QC_FIELD_HEALTH
        lda     #4
        sta     a:grunt_damage_flash
        rts

StartFireballStep:
        ; The shot hull borrows the movement vectors. Keep the accepted walk
        ; pose available for later foreground service and diagnostics.
        ldx     #4
@Save:  lda     a:w_from,x
        sta     a:start_fireball_walk_save,x
        lda     a:w_to,x
        sta     a:start_fireball_walk_save+6,x
        dex
        dex
        bpl     @Save
        ldx     #0
@Flight:
        lda     a:start_fireballs+START_FIREBALL_LIFE,x
        bne     :+
        jmp     @NextSlot
:
        dec     a:start_fireballs+START_FIREBALL_LIFE,x
        bne     @Advance
        inc     a:start_fireball_expired
        jmp     @NextSlot
@Advance:
        stx     a:start_fireball_slot
        lda     a:start_fireballs+10,x
        sec
        sbc     #32                     ; 800 units/s² at 20 Hz in Q4.
        sta     a:start_fireballs+10,x
        .repeat 3, Axis
        lda     a:start_fireballs+2*Axis,x
        .if Axis = 2
        clc
        adc     #22*16                  ; Point hull uses the body-space Z origin.
        .endif
        pha
        cmp     #$8000
        ror
        sta     a:w_from+2*Axis
        pla
        clc
        adc     a:start_fireballs+6+2*Axis,x
        cmp     #$8000
        ror
        sta     a:w_to+2*Axis
        .endrepeat
        jsl     StartFireballTrace
        ldx     a:start_fireball_slot
        lda     a:qcg+QC_GLOBAL_TRACE_ENT
        beq     @World
        inc     a:start_fireball_player_hits
        lda     #20*64
        jsr     StartHazardHurtPlayer
        ldx     a:start_fireball_slot
        bra     @Remove
@World: lda     z:w_lo
        cmp     #4096
        bcs     @Move
        inc     a:start_fireball_world_hits
@Remove:
        stz     a:start_fireballs+START_FIREBALL_LIFE,x
        bra     @NextSlot
@Move:  .repeat 3, Axis
        lda     a:start_fireballs+2*Axis,x
        clc
        adc     a:start_fireballs+6+2*Axis,x
        sta     a:start_fireballs+2*Axis,x
        .endrepeat
@NextSlot:
        txa
        clc
        adc     #START_FIREBALL_RECORD
        tax
        cpx     #START_FIREBALL_RECORD*START_FIREBALL_CAPACITY
        bcs     @Emitters
        jmp     @Flight
@Emitters:
        ldx     #4
@Restore:
        lda     a:start_fireball_walk_save,x
        sta     a:w_from,x
        lda     a:start_fireball_walk_save+6,x
        sta     a:w_to,x
        dex
        dex
        bpl     @Restore
        ldy     #0
@Emitter:
        lda     a:start_fireball_emitters,y
        dec
        sta     a:start_fireball_emitters,y
        bne     @NextEmitter
        jsr     StartFireballSpawn
@NextEmitter:
        iny
        iny
        cpy     #2*QC_START_FIREBALL_EMITTERS
        bcc     @Emitter
        rts

StartFireballSpawn:
        sty     a:start_fireball_emitter
        tya
        tax
        lda     f:StartFireballSlots,x
        tax
        lda     a:start_fireballs+START_FIREBALL_LIFE,x
        beq     @Slot
        txa
        clc
        adc     #START_FIREBALL_RECORD ; At most two balls live per emitter.
        tax
@Slot:  txy
        lda     a:start_fireball_emitter
        asl
        asl
        tax
        .repeat 3, Axis
        lda     f:StartHazardData+QC_START_FIREBALL_ORIGINS+2*Axis,x
        sta     a:start_fireballs+2*Axis,y
        .endrepeat
        .repeat 2, Axis
        jsr     StartFireballRandomTimes5
        .repeat 4
        lsr
        .endrepeat
        sec
        sbc     #40
        sta     a:start_fireballs+6+2*Axis,y
        .endrepeat
        jsr     StartFireballRandomTimes5
        lsr
        lsr
        lsr
        clc
        adc     f:StartHazardData+QC_START_FIREBALL_ORIGINS+6,x
        sta     a:start_fireballs+10,y
        lda     #100                    ; Five seconds, in 20 Hz steps.
        sta     a:start_fireballs+START_FIREBALL_LIFE,y
        inc     a:start_fireball_spawned
        jsr     StartFireballRandomDelay
        clc
        adc     #60                     ; 3 seconds + random() × 5 seconds.
        ldy     a:start_fireball_emitter
        sta     a:start_fireball_emitters,y
        rts

; LFSR byte r is uniform on [0,255]. The power-of-two divisors quantize
; random()*100 ticks and the stock speed ranges into native units.
StartFireballRandomDelay:
        jsr     StartFireballRandomTimes5
        sta     a:start_fireball_delay
        asl
        asl
        clc
        adc     a:start_fireball_delay
        .repeat 6
        lsr
        .endrepeat
        rts

StartFireballRandomTimes5:
        lda     a:start_fireball_rng
        lsr
        bcc     :+
        eor     #$b400
:       sta     a:start_fireball_rng
        and     #$00ff
        sta     a:start_fireball_delay
        asl
        asl
        clc
        adc     a:start_fireball_delay
        rts

StartFireballSlots:
        .repeat QC_START_FIREBALL_EMITTERS, Emitter
        .word Emitter*2*START_FIREBALL_RECORD
        .endrepeat
StartHazardData:
        .incbin "Data/QuakeBSPStartHazards.bin"
.assert *-StartHazardData = QC_START_HAZARD_BYTES, error, "START hazard table size changed"
.popseg
