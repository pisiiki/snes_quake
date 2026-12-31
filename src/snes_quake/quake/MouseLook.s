; Mouse 2 contributes movement buttons and signed fine-angle look deltas.
; One raw count is 1/256 turn. Queued gameplay consumes up to eight counts
; every other tick at both scales. Only unqueued X3 halves the step each tick.
MOUSE_LOOK_STEP = 8
MOUSE_LOOK_LIMIT = MOUSE_LOOK_STEP * 2 - 1

InitMouseLook:
        RW_assume a16i16
        ldx     #MouseLookStateEnd-MouseLookState-2
@Clear:
        stz     MouseLookState,x
        dex
        dex
        bpl     @Clear
        rts

; libSFX has already completed automatic joypad readout. Only consume the
; mouse's remaining 16 serial bits during gameplay with the menu closed. Port 1
; keeps stock joypad polling; no synthetic cursor or mouse fallback is needed.
PollMouseLook:
        RW_assume a16i16
        inc     mouse_look_poll_counter
        stz     mouse_look_status
        stz     mouse_look_raw_x
        RW      a8
        lda     JOY2L
        and     #$0F
        cmp     #$01
        bne     @Done
        sta     mouse_look_status
        lda     JOY2L
        and     #$C0
        sta     mouse_look_buttons
        ldx     #8
@Y:
        lda     JOYB
        lsr
        rol     mouse_look_raw_y
        dex
        bne     @Y
        ldx     #8
@X:
        lda     JOYB
        lsr
        rol     mouse_look_raw_x
        dex
        bne     @X
        lda     mouse_look_raw_x
        bpl     :+
        and     #$7F
        neg
:
        sta     mouse_look_raw_x
        lda     mouse_look_raw_y
        bpl     :+
        and     #$7F
        neg
:
        sta     mouse_look_raw_y
@Done:
        RW      a16
        rts

ReadMouseLookControls:
        RW_assume a16i16
        stz     mouse_look_yaw_step
        stz     mouse_look_pitch_step
        lda     mouse_look_status
        and     #$00FF
        cmp     #$0001
        beq     @Mouse
@Clear:
        stz     mouse_look_dx
        stz     mouse_look_dy
        rts
@Mouse:
        lda     mouse_look_raw_x
        and     #$00FF
        cmp     #$0080
        bcc     :+
        ora     #$FF00
:
        clc
        adc     mouse_look_dx
        jsr     ClampMouseLookDelta
        sta     mouse_look_dx
        lda     mouse_look_raw_y
        and     #$00FF
        cmp     #$0080
        bcc     :+
        ora     #$FF00
:
        clc
        adc     mouse_look_dy
        jsr     ClampMouseLookDelta
        sta     mouse_look_dy
        lda     mouse_look_buttons
        and     #$0040
        beq     :+
        lda     camera_input_buttons
.if BSP_QUAKEC_GAMEPLAY
        ora     #JOY_L                 ; No-demo E1M1: fire without walking.
.else
        ora     #JOY_X
.endif
        sta     camera_input_buttons
:
        lda     mouse_look_buttons
        and     #$0080
        beq     @Motion
        lda     camera_input_buttons
.ifdef QC_QUEUED_INPUT
        ldx     qc_input_replay
        bne     @MouseBack
        ora     #JOY_R                 ; Live mouse secondary jumps.
        bra     @StoreSecondary
@MouseBack:
.endif
        ora     #JOY_B
@StoreSecondary:
        sta     camera_input_buttons
@Motion:
.ifndef QC_QUEUED_INPUT
        lda     viewport_mode
        cmp     #VIEWPORT_X3
        beq     @Consume
.endif
        lda     control_divider
        and     #$0001
        bne     @Done
@Consume:
        lda     mouse_look_dx
        beq     @Vertical
        jsr     ConsumeMouseLookStep
        sta     mouse_look_yaw_step
        lda     mouse_look_dx
        sec
        sbc     mouse_look_yaw_step
        sta     mouse_look_dx
@Vertical:
        lda     mouse_look_dy
        beq     @Done
        jsr     ConsumeMouseLookStep
        sta     mouse_look_pitch_step
        lda     mouse_look_dy
        sec
        sbc     mouse_look_pitch_step
        sta     mouse_look_dy
        lda     mouse_look_pitch_step
        neg
        sta     mouse_look_pitch_step
@Done:
        rts

ConsumeMouseLookStep:
        RW_assume a16i16
        bmi     @Negative
        cmp     LOOK_STEP_OPERAND
        bcc     @Done
        lda     LOOK_STEP_OPERAND
        rts
@Negative:
        neg
        cmp     LOOK_STEP_OPERAND
        bcc     :+
        lda     LOOK_STEP_OPERAND
:
        neg
@Done:
        rts

ClampMouseLookDelta:
        RW_assume a16i16
        bmi     @Negative
        cmp     #MOUSE_LOOK_LIMIT+1
        bcc     @Done
        lda     #MOUSE_LOOK_LIMIT
        rts
@Negative:
        cmp     #.loword(-MOUSE_LOOK_LIMIT)
        bcs     @Done
        lda     #.loword(-MOUSE_LOOK_LIMIT)
@Done:
        rts
