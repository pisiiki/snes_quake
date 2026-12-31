; The built-in spike pool already sweeps against the world and every live actor.
; A player nail carries byte yaw. Trap spikes add $100 (normal) or $200
; (super). Monster missiles use the owning edict offset starting at QC_OGRE_FIRST.
.assert QC_OGRE_FIRST >= $300, error, "Spike tags overlap monster owners"
.assert QC_SIMULATION_HZ = 20, error, "Spike flight and cooldown require 50 ms steps"
.ifdef CASTLE_LIGHT_STRIDE
; Freeze the map switch in the same stopped command as camera and poses.
; Full uses the bank offset. Flat can reuse Full's idle lightmap scratch.
.pushseg
.segment "CODE"
CastleStageLights:
        RW_assume a16i16
        ldx     #.loword(CASTLE_FLAT_COLORS)
        lda     f:qc_spike_lamps
        beq     @Dark
        lda     #0
        bra     @Stage
@Dark:  ldx     #.loword(CASTLE_FLAT_COLORS+CASTLE_COLOR_BYTES)
        lda     #CASTLE_LIGHT_STRIDE
@Stage: sta     f:GSU_DATA_BASE+GSU_SWITCHED_GRID_MASK_OFFSET
        lda     render_camera+10
        and     #$00ff
        cmp     #3
        bne     @Done
        phb
        ldy     #GSU_LIGHTMAP_CACHE_OFFSET
        lda     #CASTLE_COLOR_BYTES-1
        mvn     #^CASTLE_FLAT_COLORS, #^GSU_DATA_BASE
        plb
@Done:  rts
.popseg
.endif

.pushseg
.segment "BSP_QUAKEC_MOVER_PATHS"
QCTrapTick:
        RW_assume a16i16
        lda     a:.loword(qc_spike_reset)
        beq     @Ready
        dec     a:.loword(qc_spike_reset)
@Ready: lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        beq     @Done
        bmi     @Done
        lda     f:quake_skill_active
        cmp     #2
        bcc     @Plate
        lda     a:.loword(qc_spike_lamps)
        bne     @Plate
        ldx     #12
        jsr     QCTrapTouches
        bcc     @Plate
        inc     a:.loword(qc_spike_lamps)
@Plate: lda     a:.loword(qc_spike_reset)
        bne     @Done
        ldx     #0
        jsr     QCTrapTouches
        bcc     @Done
        lda     #QC_TRAP_WAIT
        sta     a:.loword(qc_spike_reset)
        inc     a:.loword(qc_spike_volleys)
        lda     f:quake_skill_active
        ldx     #0
        cmp     #2
        bcc     :+
        ldx     #2*14
:       ldy     #0
@Spawn: phb
        pea     $7e7e
        plb
        plb
@Find:  cpy     #NAIL_CAPACITY*NAIL_RECORD
        bcs     @Full
        lda     a:.loword(NailProjectiles)+NAIL_LIFE,y
        beq     @Free
        tya
        clc
        adc     #NAIL_RECORD
        tay
        bra     @Find
@Full:  plb
@Done:  rtl
@Free:  lda     #120
        sta     a:.loword(NailProjectiles)+NAIL_LIFE,y
        lda     #0
        sta     a:.loword(NailProjectiles)+NAIL_REMAINDER,y
        .repeat 6, I
        lda     f:QCTrapSpikes+I*2,x
        sta     a:.loword(NailProjectiles)+NAIL_POS+I*2,y
        .endrepeat
        lda     f:QCTrapSpikes+12,x
        sta     a:.loword(NailProjectiles)+NAIL_YAW,y
        plb
        inc     a:.loword(nail_active)
        phx
        phy
        lda     #QC_TRAP_TRACK
        jsl     GameplayPlayTrackLong
        ply
        plx
        txa
        clc
        adc     #14
        tax
        cpx     #2*14
        beq     @Done
        cpx     #5*14
        bne     @Spawn
        rtl

QCTrapTouches:
        .repeat 3, Axis
        lda     a:qc_exit_eye+Axis*2
        eor     #$8000
        cmp     f:QCTrapBounds+Axis*4,x
        bcc     @Outside
        cmp     f:QCTrapBounds+Axis*4+2,x
        bcc     :+
        bne     @Outside
:
        .endrepeat
        sec
        rts
@Outside:
        clc
        rts

QCSpikeDamage:
        lda     f:nails+NAIL_YAW,x
        sec
        sbc     #$200
        cmp     #$100
        lda     #9*64
        bcs     :+
        asl
:       rtl
.popseg
