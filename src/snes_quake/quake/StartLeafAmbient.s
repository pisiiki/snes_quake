; Water and wind follow the raw world leaf and keep independent loop phases.
.pushseg
.segment "LORAM"
start_leaf_ambient_mask: .res 1
start_leaf_water_gain:   .res 1
start_leaf_wind_gain:    .res 1

.segment "BSP_CPU_WALK_RUN"
StartLeafAmbientInit:
        RW_assume a16i16
        RW_push set:a8i16
        lda     #START_LEAF_AMBIENT_SPAWN
        sta     f:start_leaf_ambient_mask
        lda     #0
        sta     f:start_leaf_water_gain
        sta     f:start_leaf_wind_gain
        RW_pull
        rtl

; The selector has stopped and A is the source leaf index.
StartLeafAmbientSelect:
        RW_assume a16i16
        pha
        phx
        phy
        cmp     #START_LEAF_AMBIENT_COUNT
        bcs     @Silent
        tax
        and     #3
        tay
        txa
        lsr
        lsr
        tax
        lda     f:StartLeafAmbientMasks,x
        cpy     #0
        beq     @Mask
@Shift: lsr
        lsr
        dey
        bne     @Shift
@Mask:  and     #3
        bra     @Store
@Silent:
        lda     #0
@Store: RW      a8
        sta     f:start_leaf_ambient_mask
        RW      a16
        ply
        plx
        pla
        rtl

; Quake's nominal fade is 100 gain units/s. The gameplay clock is 20 Hz.
.macro StartAmbientFade Mask, Gain, Voice, Sample, Pitch, KeyOn
        .local fadeOut, change, steady
        lda     f:start_leaf_ambient_mask
        and     #Mask
        beq     fadeOut
        lda     f:Gain
        cmp     #START_LEAF_AMBIENT_GAIN
        beq     steady
        clc
        adc     #5
        cmp     #START_LEAF_AMBIENT_GAIN
        bcc     change
        lda     #START_LEAF_AMBIENT_GAIN
        bra     change
fadeOut:
        lda     f:Gain
        beq     steady
        sec
        sbc     #5
        bcs     change
        lda     #0
change:
        sta     f:Gain
        jsr     StartAmbientSoundWait
        lda     #GAMEPLAY_INDUSTRIAL_GAIN
        jsr     StartAmbientSoundSend
        lda     #Voice
        jsr     StartAmbientSoundSend
        lda     #Sample
        jsr     StartAmbientSoundSend
        lda     #<Pitch
        jsr     StartAmbientSoundSend
        lda     #>Pitch
        jsr     StartAmbientSoundSend
        lda     f:Gain
        lsr                             ; Translate 0..255 to DSP 0..127.
        jsr     StartAmbientSoundSend
        lda     f:Gain
        lsr
        jsr     StartAmbientSoundSend
        lda     #KeyOn
        jsr     StartAmbientSoundSend
steady:
.endmacro

StartLeafAmbientTick:
        RW_assume a16i16
        RW_push set:a8i16
        StartAmbientFade 1, start_leaf_water_gain, $30, GAMEPLAY_START_WATER_SRCN, START_WATER_PITCH, $08
        StartAmbientFade 2, start_leaf_wind_gain, $60, GAMEPLAY_START_WIND_SRCN, START_WIND_PITCH, $40
        RW_pull
        rts

StartLeafAmbientMasks:
        .incbin "Data/QuakeBSPStartLeafAudio.bin"
.assert *-StartLeafAmbientMasks = (START_LEAF_AMBIENT_COUNT+3)/4+1, error, "START leaf audio mask size changed"
.popseg
