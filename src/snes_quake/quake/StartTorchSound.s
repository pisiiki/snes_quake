; Combine the authored stationary emitters on START's unused lift voice.
.include "Data/QuakeBSPStartFire.i"
.include "quake/GameplayAuxSound.i"

.pushseg
.segment "LORAM"
start_fire_update: .res 2
start_fire_published: .res 2
start_fire_left: .res 2
start_fire_right: .res 2
start_fire_cursor: .res 2
start_fire_end: .res 2
start_fire_squared: .res 2
start_fire_delta: .res 4
start_fire_gain: .res 2
start_fire_pan: .res 2
start_zombie_best_gain: .res 2

.segment "BSP_CPU_WALK_RUN"
StartTorchSoundInit:
        RW_assume a16i16
        lda     #0
        sta     f:start_fire_update
        sta     f:start_fire_published
        rtl

StartTorchSoundTick:
        RW_assume a16i16
.ifdef PLAYABLE_MAP_ID
        jsr     StartLeafAmbientTick
.endif
        phb
        pea     $0000
        plb
        plb
        inc     a:start_fire_update
        lda     a:start_fire_update
        lsr
        bcs     :+
        plb
        rtl
:       phx
        phy
        stz     a:start_fire_left
        stz     a:start_fire_right
        lda     f:camera_y
        xba
        and     #$00f0
        lsr
        lsr
        lsr
        tax
        lda     f:StartTorchSoundBandOffsets,x
        sta     a:start_fire_cursor
        lda     f:StartTorchSoundBandOffsets+2,x
        sta     a:start_fire_end
@Candidate:
        lda     a:start_fire_cursor
        cmp     a:start_fire_end
        bcc     :+
        jmp     @Publish
:       inc     a:start_fire_cursor
        tax
        lda     f:StartTorchSoundCandidates,x
        and     #$00ff
        tax
        jsr     StartAmbientHalfGain
        bcc     @Candidate
        sta     a:start_fire_gain
        jsr     StartTorchPan
        lda     a:start_fire_gain
        clc
        adc     a:start_fire_pan
        clc
        adc     a:start_fire_left
        cmp     #128
        bcc     :+
        lda     #127
:       sta     a:start_fire_left
        lda     a:start_fire_gain
        sec
        sbc     a:start_fire_pan
        clc
        adc     a:start_fire_right
        cmp     #128
        bcc     :+
        lda     #127
:       sta     a:start_fire_right
        jmp     @Candidate
@Publish:
        lda     a:start_fire_right
        xba
        ora     a:start_fire_left
        cmp     a:start_fire_published
        beq     @Done
        sta     a:start_fire_published
        ; The gain command leaves an inaudible loop running at zero volume.
        RW      a8
        jsr     StartAmbientSoundWait
        lda     #GAMEPLAY_INDUSTRIAL_GAIN
        jsr     StartAmbientSoundSend
        lda     #$40                    ; DSP V4, reserved for the START fire loop.
        jsr     StartAmbientSoundSend
        lda     #GAMEPLAY_START_TORCH_SRCN
        jsr     StartAmbientSoundSend
        lda     #<START_TORCH_PITCH
        jsr     StartAmbientSoundSend
        lda     #>START_TORCH_PITCH
        jsr     StartAmbientSoundSend
        lda     a:start_fire_left
        jsr     StartAmbientSoundSend
        lda     a:start_fire_right
        jsr     StartAmbientSoundSend
        lda     #$10                    ; V4 key-on mask.
        jsr     StartAmbientSoundSend
        RW      a16
@Done:  ply
        plx
        plb
        rtl

; X indexes an authored Q4 origin in the combined fire/zombie position table.
; Carry reports whether the source is audible and A is half-volume gain.
StartAmbientHalfGain:
        RW_assume a16i16
        txy
        stz     a:start_fire_squared
        .repeat 3, Axis
        tyx
        lda     f:StartTorchSoundPositions+2*Axis,x
        sec
        sbc     f:.ident(.sprintf("camera_%c", 120+Axis))
        bvc     :+
        clc
        rts
:
        .if Axis < 2
        sta     a:start_fire_delta+2*Axis
        .endif
        bpl     :+
        neg
:       cmp     #START_TORCH_HEARING_Q4
        bcc     :+
        clc
        rts
:
        clc
        adc     #128
        xba
        and     #$00ff
        asl
        tax
        lda     f:StartTorchAxisSquares,x
        clc
        adc     a:start_fire_squared
        sta     a:start_fire_squared
        .endrepeat
        ldx     #0
@Ring:  cmp     f:StartTorchRingSquares,x
        bcc     @Audible
        inx
        inx
        cpx     #32
        bcc     @Ring
        bra     @Silent
@Audible:
        txa
        eor     #30
        inc
        inc
        asl
        sec
        rts
@Silent:clc
        rts

; One V7 onset per service. Prefer the closest audible actor if several roll
; successfully. These gain cells are cleared before the subsequent fire mix.
StartQueueZombieSound:
        RW_assume a16i16
        phx
        phy
        phb
        pea     $0000
        plb
        plb
        txa
        asl
        clc
        adc     4,s
        adc     #(StartZombieSoundPositions-StartTorchSoundPositions)
        tax
        jsr     StartAmbientHalfGain
        bcc     @Done
        cmp     a:start_zombie_best_gain
        beq     @Done
        bcc     @Done
        sta     a:start_zombie_best_gain
        asl
        sta     a:start_fire_gain
        jsr     StartTorchPan
        lda     a:start_fire_gain
        clc
        adc     a:start_fire_pan
        jsr     StartAmbientClamp
        sta     a:start_fire_left
        lda     a:start_fire_gain
        sec
        sbc     a:start_fire_pan
        jsr     StartAmbientClamp
        sta     a:start_fire_right
@Done:  plb
        ply
        plx
        rts

StartAmbientClamp:
        cmp     #128
        bcc     :+
        lda     #127
:       rts

StartPlayQueuedZombieSound:
        RW_assume a16i16
        lda     f:start_zombie_best_gain
        beq     @Done
        RW      a8
        jsr     StartAmbientSoundWait
        lda     #GAMEPLAY_INDUSTRIAL_GAIN
        jsr     StartAmbientSoundSend
        lda     #$70                    ; DSP V7 volume register base.
        jsr     StartAmbientSoundSend
        lda     #GAMEPLAY_START_ZOMBIE_SAMPLE
        jsr     StartAmbientSoundSend
        lda     #0
        jsr     StartAmbientSoundSend
        lda     #2                     ; 4 kHz BRR at a 32 kHz DSP rate.
        jsr     StartAmbientSoundSend
        lda     f:start_fire_left
        jsr     StartAmbientSoundSend
        lda     f:start_fire_right
        jsr     StartAmbientSoundSend
        lda     #$80                   ; V7 key-on mask and one-shot strobe.
        jsr     StartAmbientSoundSend
        RW      a16
@Done:  rts

StartAmbientSoundWait:
        RW_assume a8i16
        lda     f:shotgun_sound_token
:       cmp     f:SMPIO3
        bne     :-
        rts

StartAmbientSoundSend:
        RW_assume a8i16
        sta     f:SMPIO2
        lda     f:shotgun_sound_token
        inc
        sta     f:shotgun_sound_token
        sta     f:SMPIO3
:       cmp     f:SMPIO3
        bne     :-
        rts

StartTorchPan:
        RW_assume a16i16
        ; Use the same eight azimuths and three-quarter diagonal pan as the
        ; industrial mixer. Source distance only controls the master gain.
        ldx     #0
        lda     a:start_fire_delta
        bpl     :+
        neg
        ldx     #4
:       sta     a:start_fire_pan
        ldy     #2
        lda     a:start_fire_delta+2
        bpl     :+
        neg
        ldy     #6
:       sta     a:start_fire_squared
        ora     a:start_fire_pan
        beq     @Center
        lda     a:start_fire_squared
        asl
        cmp     a:start_fire_pan
        bcc     @Angle
        lda     a:start_fire_pan
        asl
        cmp     a:start_fire_squared
        bcs     @Diagonal
        tyx
        bra     @Angle
@Diagonal:
        cpy     #2
        bne     @South
        txa
        lsr
        inc
        tax
        bra     @Angle
@South: txa
        lsr
        eor     #7
        tax
@Angle: lda     f:yaw_index
        clc
        adc     #16
        .repeat 5
        lsr
        .endrepeat
        sta     a:start_fire_pan
        txa
        sec
        sbc     a:start_fire_pan
        and     #7
        beq     @Center
        cmp     #4
        beq     @Center
        tay
        and     #1
        beq     @Side
        lda     a:start_fire_gain
        lsr
        lsr
        sec
        sbc     a:start_fire_gain
        neg
        bra     @Sign
@Side:  lda     a:start_fire_gain
@Sign:  cpy     #4
        bcc     @Store
        neg
@Store: sta     a:start_fire_pan
        rts
@Center:stz     a:start_fire_pan
        rts

StartTorchAxisSquares:
        .repeat 22, Axis
        .word Axis*Axis
        .endrepeat
StartTorchRingSquares:
        .repeat 16, Ring
        .word ((1000*(Ring+1))*(1000*(Ring+1))+768*768-1)/(768*768)
        .endrepeat
START_TORCH_SOUND_TABLES
.popseg
