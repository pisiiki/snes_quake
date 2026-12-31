; Castle effects live in the unused tails of two non-actor pickup edicts.
; Their independent pools cannot consume projectile or pickup slots.
OGRE_SPRAYS = 4*QC_ENTITY_STRIDE+GIB_RECORDS
OGRE_BURSTS = 5*QC_ENTITY_STRIDE+GIB_RECORDS
OGRE_BURST_BYTES = 8
.assert OGRE_SPRAYS+QC_OGRE_SPRAYS*GIB_BYTES <= 5*QC_ENTITY_STRIDE, error, "Sprays overlap next edict"
.assert OGRE_BURSTS+QC_OGRE_BURSTS*OGRE_BURST_BYTES <= 6*QC_ENTITY_STRIDE, error, "Bursts overlap next edict"

; Stock SpawnMeatSpray receives origin in Q3 and velocity in Q6.
; Always consume its random vertical impulse, even at capacity.
OgreSpray:
        jsr     ShotgunRandom
        ldx     #OGRE_SPRAYS
@Find:  lda     a:qce,x
        beq     @Free
        txa
        clc
        adc     #GIB_BYTES
        tax
        cmp     #OGRE_SPRAYS+QC_OGRE_SPRAYS*GIB_BYTES
        bcc     @Find
        jmp     @Done
@Free:  lda     #64
        sta     a:qce,x
        lda     #QC_OGRE_SPRAY_ROW
        sta     a:qce+GIB_ROW,x
        .repeat 3, Axis
        lda     a:qcg+8+2*Axis
        sta     a:qce+GIB_ORIGIN+2*Axis,x
        stz     a:qce+GIB_ANGLES+2*Axis,x
        lda     a:qcg+14+2*Axis
        .repeat 3
        cmp     #$8000
        ror
        .endrepeat
        sta     a:qce+GIB_VELOCITY+2*Axis,x
        .endrepeat
        lda     #3000*8
        sta     a:qce+GIB_SPIN,x
        lda     #1000*8
        sta     a:qce+GIB_SPIN+2,x
        lda     #2000*8
        sta     a:qce+GIB_SPIN+4,x
        ; random() is a Q6 fraction. Floor(50*random*8) = 6r + floor(r/4).
        lda     a:qcg+2
        lsr
        lsr
        sta     a:w_temp
        lda     a:qcg+2
        asl
        clc
        adc     a:qcg+2
        asl
        adc     a:w_temp
        adc     #250*8
        adc     a:qce+GIB_VELOCITY+4,x
        sta     a:qce+GIB_VELOCITY+4,x
@Done:  stz     a:qcg+2
        stz     a:qcg+4
        stz     a:qcg+6
        rts

OgreBurst:
        phx
        ldx     #OGRE_BURSTS
@Find:  lda     a:qce,x
        beq     @Free
        txa
        clc
        adc     #OGRE_BURST_BYTES
        tax
        cmp     #OGRE_BURSTS+QC_OGRE_BURSTS*OGRE_BURST_BYTES
        bcc     @Find
        bra     @Done
@Free:  lda     #QC_OGRE_BURST_PHASES*2
        sta     a:qce,x
        .repeat 3, Axis
        lda     a:qce+QC_GRUNT_DROP+QC_FIELD_ORIGIN+2*Axis
        sta     a:qce+2+2*Axis,x
        .endrepeat
@Done:  plx
        rts

OgreEffectsTick:
        ldx     #OGRE_BURSTS
@Age:   lda     a:qce,x
        beq     :+
        dec     a:qce,x
:       txa
        clc
        adc     #OGRE_BURST_BYTES
        tax
        cmp     #OGRE_BURSTS+QC_OGRE_BURSTS*OGRE_BURST_BYTES
        bcc     @Age
        ldx     #OGRE_SPRAYS
@Next:  lda     a:qce,x
        beq     @Skip
        sec
.ifdef QC_QUEUED_INPUT
        sbc     a:qc_elapsed_units
.else
        sbc     #1
.endif
        bcs     :+
        lda     #0
:       sta     a:qce,x
        beq     @Skip
        stx     a:gib_cursor
        stz     a:gib_remaining          ; point trace, independent of any monster
        jsr     GibToss
        ldx     a:gib_cursor
@Skip:  txa
        clc
        adc     #GIB_BYTES
        tax
        cmp     #OGRE_SPRAYS+QC_OGRE_SPRAYS*GIB_BYTES
        bcc     @Next
        rts

OgreBurstRows:
        .repeat QC_OGRE_BURST_PHASES+1, I
        .byte (.ident(.sprintf("QC_OGRE_BURST_%d", I)) - QC_CASTLE_FOG_ROW)
        .endrepeat

; Stage existing objects first. If the live-pose buffer fills, skip remaining
; particle tiles without disturbing the VM, lifetimes or collision traces.
OgreEffectsStage:
        ldy     #OGRE_SPRAYS
@Spray: lda     a:qce,y
        beq     @Skip
        cpx     #(GSU_ALIAS_TRANSIENT_COUNT*GSU_GRUNT_POSE_BYTES)
        bcc     :+
        rts
:       phx
        lda     a:qce+GIB_ANGLES+2,y
        jsr     GruntAngleIndex
        plx
        ora     #(QC_OGRE_SPRAY_ROW << 8)
        iny
        iny
        jsr     OgreStageTile
        dey
        dey
@Skip:  tya
        clc
        adc     #GIB_BYTES
        tay
        cmp     #OGRE_SPRAYS+QC_OGRE_SPRAYS*GIB_BYTES
        bcc     @Spray
        ldy     #OGRE_BURSTS
@Burst: lda     a:qce,y
        beq     @Next
        eor     #$ffff
        clc
        adc     #(QC_OGRE_BURST_PHASES*2+1)
        lsr
        phx
        tax
        lda     f:OgreBurstRows,x
        plx
        pha
        xba
        and     #$00ff
        ora     #$fe00
        sta     a:gr_sum_lo
        pla
        and     #$00ff
        ora     #$fe00
.ifdef PLAYABLE_GRUNT_DP
        pha
        jsr     OgreComputeBurstCoords
        pla
@Tile:  cpx     #(GSU_ALIAS_TRANSIENT_COUNT*GSU_GRUNT_POSE_BYTES)
        bcc     :+
        rts
:       sta     f:GSU_LIVE_POSE_ADDRESS,x
        pha
        lda     z:gr_dp_box_x
        sta     f:GSU_LIVE_POSE_ADDRESS+2,x
        lda     z:gr_dp_box_y
        sta     f:GSU_LIVE_POSE_ADDRESS+4,x
        lda     z:gr_dp_box_z
        sta     f:GSU_LIVE_POSE_ADDRESS+6,x
        txa
        clc
        adc     #GSU_GRUNT_POSE_BYTES
        tax
        pla
        inc
        cmp     a:gr_sum_lo
        bcc     @Tile
.else
@Tile:  cpx     #(GSU_ALIAS_TRANSIENT_COUNT*GSU_GRUNT_POSE_BYTES)
        bcc     :+
        rts
:       pha
        jsr     OgreStageTile
        pla
        inc
        cmp     a:gr_sum_lo
        bcc     @Tile
.endif
@Next:  tya
        clc
        adc     #OGRE_BURST_BYTES
        tay
        cmp     #OGRE_BURSTS+QC_OGRE_BURSTS*OGRE_BURST_BYTES
        bcc     @Burst
        rts

.ifdef PLAYABLE_GRUNT_DP
OgreComputeBurstCoords:
        .repeat 3, Axis
        lda     a:qce+2+2*Axis,y
        clc
        .if Axis = 2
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
        .if Axis = 0
        sta     z:gr_dp_box_x
        .elseif Axis = 1
        sta     z:gr_dp_box_y
        .else
        sta     z:gr_dp_box_z
        .endif
        .endrepeat
        rts
.endif

OgreStageTile:
        sta     f:GSU_LIVE_POSE_ADDRESS,x
        .repeat 3, Axis
        lda     a:qce+2+2*Axis,y
        clc
        .if Axis = 2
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
        sta     f:GSU_LIVE_POSE_ADDRESS+2+2*Axis,x
        .endrepeat
        txa
        clc
        adc     #GSU_GRUNT_POSE_BYTES
        tax
        rts
