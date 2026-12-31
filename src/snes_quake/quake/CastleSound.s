; E1M2 positional audio. Coordinates use the same rebased Q3 space as combat.
; The distance routines borrow the VM's vector scratch between builtin calls.
; gr_trial holds loss in its high byte and a clear track byte on return.
CastleActorGain:
        phx                             ; Sound emitter, not necessarily self.
        phy                             ; Clip distance (500 or 1000 units).
        ldy     #4
@Axis:
        tya
        clc
        adc     3,s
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
        bvs     @Silent
        sec
        sbc     a:shot_player+QC_FIELD_VIEW_OFS,y
        bvs     @Silent
        jsr     QCAbs
        cmp     1,s
        bcs     @Silent
        sta     a:gr_vector,y
        dey
        dey
        bpl     @Axis
        jsr     GruntVectorSum
        lda     a:gr_root
        cmp     1,s
        bcs     @Silent
        ply
        plx
        cpy     #500*8
        bne     CastleDistanceGain
        asl
        bra     CastleDistanceGain
@Silent:
        ply
        plx
        sec
        rts

; A = distance * attenuation in Q3. Eight fractional bits of d / 8000.
; Never touch the CPU math registers during the QuakeC step.
CastleDistanceGain:
        stz     a:gr_trial
        ldy     #8
@Digit: asl
        cmp     #8000
        bcc     :+
        sbc     #8000
:       rol     a:gr_trial
        dey
        bne     @Digit
        lda     a:gr_trial
        xba
        sta     a:gr_trial
        cmp     #$ff00
        rts

; Called for track requests already counted by the VM. While playing, a
; foreground sound owns the transport until a new foreground event arrives.
CastlePatrolTrack:
        pha
        jsr     CastleBackgroundFree
        pla
        bcs     CastleAudioReturn
CastleActorTrack:
        ; Hitscan can wake a monster inside QuakeCInvokeOuter, before
        ; ShotgunFireBegin resets shot_clock. Check the clock after it returns.
        ora     a:gr_trial
        ldx     a:.loword(nail_msu_track)
        cpx     #10
        beq     @Defer
        cpx     #22
        bne     @Play
@Defer: sta     a:castle_waiting_voice
        rts
@Play:
        dec     a:.loword(quakec_sounds)
        jmp     PowerupSelectTrack
CastleAudioReturn:
        rts

CastleBackgroundFree:
        RW_assume a16i16
        lda     a:.loword(nail_msu_track)
        cmp     #90
        bcs     @Free
        lda     a:.loword(quad_msu_pending)
        bne     @Busy
        RW      a8
        lda     f:$002000
        and     #$50
        RW      a16
        bne     @Busy
@Free:  clc
        rts
@Busy:  sec
        rts

; Keep the explicitly counted corner drag even if it is inaudible.
CastleCornerSound:
        inc     a:.loword(quakec_sounds)
        tyx
        ldy     #500*8
        jsr     CastleActorGain
        bcs     CastleAudioReturn
        lda     #39
        bra     CastlePatrolTrack

CastleSpatialSample:
        jsl     CastleSendSample
        rts

.pushseg
.segment "BSP_QUAKEC_FUNCTIONS"
; Carry set for an idle track that foreground sounds may replace.
CastleInterruptible:
        lda     a:.loword(nail_msu_track)
        cmp     #90
        bcs     @Yes
        cmp     #QC_FIEND_TRACK_FIRST+1
        beq     @Yes
        cmp     #QC_SCRAG_TRACK_FIRST+1
        beq     @Yes
        cmp     #QC_SCRAG_TRACK_FIRST+2
        beq     @Yes
        cmp     #39
        beq     @Yes
        cmp     #45
        beq     @Yes
        cmp     #QC_KNIGHT_IDLE_TRACK
        beq     @Yes
        cmp     #72
        beq     @Yes
        clc
@Yes:   rtl

; The resident SPC driver accepts one-shot pitch and stereo gain packets on
; voices 0 (4 kHz soldier) and 7 (2 kHz knight and Ogre). Each byte is echoed.
CastleSendSample:
        RW_assume a16i16
        pha
        ; Match the driver's $50 centered gain. Scale the 8-bit loss by 5/16.
        lda     a:gr_trial
        xba
        sta     a:gr_root
        asl
        asl
        adc     a:gr_root
        .repeat 4
        lsr
        .endrepeat
        sta     a:gr_root
        lda     #80
        sec
        sbc     a:gr_root
        sta     a:gr_root
        RW      a8
        lda     f:shotgun_sound_token
:       cmp     f:SMPIO3
        bne     :-
        lda     #GAMEPLAY_INDUSTRIAL_GAIN
        jsr     @Send
        lda     1,s
        cmp     #GAMEPLAY_KNIGHT_SAMPLE_FIRST
        lda     #0
        bcc     :+
        lda     #$70
:       jsr     @Send
        lda     1,s
        jsr     @Send
        lda     #0
        jsr     @Send
        lda     1,s
        cmp     #GAMEPLAY_KNIGHT_SAMPLE_FIRST
        lda     #1
        bcs     :+
        inc
:       jsr     @Send
        .repeat 2
        lda     a:gr_root
        jsr     @Send
        .endrepeat
        pla
        cmp     #GAMEPLAY_KNIGHT_SAMPLE_FIRST
        lda     #$80
        bcs     :+
        inc
:       jsr     @Send
        pla
        RW      a16
        rtl
@Send:  sta     f:SMPIO2
        lda     f:shotgun_sound_token
        inc
        sta     f:shotgun_sound_token
        sta     f:SMPIO3
:       cmp     f:SMPIO3
        bne     :-
        rts
.popseg

; A long entry for routines outside the VM bank. X is the attenuation.
CastleRange:
        phx
        jsr     GruntVectorSum
        plx
        lda     a:gr_root
        cpx     #3
        bne     :+
        asl
        clc
        adc     a:gr_root
:       cmp     #8000
        bcs     :+
        jsr     CastleDistanceGain
:       rtl

CastleAmbientTick:
        QC_YIELD_COORDINATE_STREAM
        lda     a:castle_waiting_voice
        beq     @Ambient
        ldx     a:shot_clock
        cpx     #18                     ; Protect the first 0.3 s of the shot.
        bcc     @Done
        jmp     CastleSelectPending     ; The VM counted the original event.
@Ambient:
        jsr     CastleBackgroundFree
        bcs     @Done
        jsl     CastleNearestEmitter
        beq     @Stop
        cmp     a:.loword(nail_msu_track)
        bne     @Start
        ldx     a:.loword(quad_msu_pending)
        beq     @Volume
        ora     a:gr_trial
        sta     a:.loword(quad_msu_pending)
        rts
@Volume:
        RW      a8
        lda     a:gr_trial+1
        eor     #$ff
        sta     f:$002006
        RW      a16
@Done:  rts
@Start: ora     a:gr_trial
        jmp     CastleSelectPending     ; Loop updates are not VM sound events.
@Stop:  lda     a:.loword(nail_msu_track)
        cmp     #90
        bcc     @Done
        stz     a:.loword(nail_msu_track)
        stz     a:.loword(quad_msu_pending)
        RW      a8
        lda     #0
        sta     f:$002007
        RW      a16
        rts

.pushseg
.segment "BSP_QUAKEC_FUNCTIONS"
CastleEmitters:
        .incbin "Data/QuakeBSPCastleAmbience.bin"
CastleEmittersEnd:
        .assert CastleEmittersEnd-CastleEmitters = 8*QC_CASTLE_EMITTERS, error, "Castle emitter table"

; Quake's static sources have half gain and triple attenuation. The single
; MSU transport follows the strongest one, keeping its phase across updates.
; Fast path keeps FastROM DBR + DP player origin and skips zero X/Y view_ofs.
CastleNearestEmitter:
        lda     a:shot_player+QC_FIELD_ORIGIN
        sta     z:gr_dp_box_x
        lda     a:shot_player+QC_FIELD_ORIGIN+2
        sta     z:gr_dp_box_y
        lda     a:shot_player+QC_FIELD_ORIGIN+4
        sta     z:gr_dp_box_z
        lda     a:shot_player+QC_FIELD_VIEW_OFS
        ora     a:shot_player+QC_FIELD_VIEW_OFS+2
        sta     z:w_mul_high            ; Nonzero only if X/Y view_ofs is nonzero.
        lda     a:shot_player+QC_FIELD_VIEW_OFS+4
        sta     z:w_mul_a
        lda     #0
        pha                             ; Best track (3,s)
        lda     #$ff00
        pha                             ; Lowest loss (1,s)
        ldx     #QC_CASTLE_EMITTERS*8-8
        lda     z:w_mul_high
        beq     @FastXY
        jmp     @SourceSlow
@FastXY:
        .assert .bankbyte(CastleEmitters) = .bankbyte(CastleNearestEmitter), lderror, "CastleEmitters bank differs from CastleNearestEmitter"
        phb
        phk
        plb
        ; Stack inside @SourceFast: 1,s=saved DBR (1B), 2,s=loss (2B), 4,s=track (2B).
@SourceFast:
        txa
        and     #24
        bne     @NoYieldFast
        QC_YIELD_COORDINATE_STREAM
@NoYieldFast:
        lda     a:.loword(CastleEmitters),x
        sec
        sbc     z:gr_dp_box_x
        bvs     @NextFast
        bpl     :+
        eor     #$ffff
        inc
:       cmp     #2667
        bcs     @NextFast
        sta     z:w_mul_low
        lda     a:.loword(CastleEmitters)+2,x
        sec
        sbc     z:gr_dp_box_y
        bvs     @NextFast
        bpl     :+
        eor     #$ffff
        inc
:       cmp     #2667
        bcs     @NextFast
        sta     z:w_mul_b
        lda     a:.loword(CastleEmitters)+4,x
        sec
        sbc     z:gr_dp_box_z
        bvs     @NextFast
        sec
        sbc     z:w_mul_a
        bvs     @NextFast
        bpl     :+
        eor     #$ffff
        inc
:       cmp     #2667
        bcs     @NextFast
        tay                             ; Y = |dz|
        plb                             ; Restore caller DBR for gr_vector/CastleRange.
        sty     a:gr_vector+4
        lda     z:w_mul_low
        sta     a:gr_vector
        lda     z:w_mul_b
        sta     a:gr_vector+2
        phx
        ldx     #3
        jsl     CastleRange
        plx
        bcs     @ReenterFast
        lda     a:gr_trial
        lsr
        and     #$ff00
        ora     #$8000
        cmp     1,s
        bcs     @ReenterFast
        sta     1,s
        lda     f:CastleEmitters+6,x
        sta     3,s
@ReenterFast:
        phb
        phk
        plb
@NextFast:
        txa
        sec
        sbc     #8
        tax
        bmi     :+
        jmp     @SourceFast
:       plb
@Return:
        pla
        sta     a:gr_trial
        pla
        rtl
@SourceSlow:
        QC_YIELD_COORDINATE_STREAM
        .repeat 3, Axis
        lda     f:CastleEmitters+2*Axis,x
        sec
        sbc     a:shot_player+QC_FIELD_ORIGIN+2*Axis
        bvs     @NextSlow
        sec
        sbc     a:shot_player+QC_FIELD_VIEW_OFS+2*Axis
        bvs     @NextSlow
        bpl     :+
        eor     #$ffff
        inc
:       cmp     #2667
        bcs     @NextSlow
        sta     a:gr_vector+2*Axis
        .endrepeat
        phx
        ldx     #3
        jsl     CastleRange
        plx
        bcs     @NextSlow
        lda     a:gr_trial
        lsr
        and     #$ff00
        ora     #$8000
        cmp     1,s
        bcs     @NextSlow
        sta     1,s
        lda     f:CastleEmitters+6,x
        sta     3,s
@NextSlow:
        txa
        sec
        sbc     #8
        tax
        bpl     :+
        jmp     @Return
:       jmp     @SourceSlow

; Use a cosmetic variation of the clock and current seed. Audio must never
; advance the combat random sequence. Death takes precedence over debounce.
CastlePlayerHit:
        lda     a:gr_old_health
        beq     @Done
        bmi     @Done
        lda     a:shot_player+QC_FIELD_HEALTH
        beq     @Death
        bmi     @Negative
        lda     a:grunt_clock
        cmp     a:shot_player+QC_FIELD_ATTACK_FINISHED
        bcc     @Done
        cmp     a:shot_player+QC_FIELD_PAIN_FINISHED
        bcc     @Done
        clc
        adc     #32
        sta     a:shot_player+QC_FIELD_PAIN_FINISHED
        jsr     @Variant
        and     #63
        sta     a:gr_trial
        asl
        asl
        adc     a:gr_trial
        adc     #32
        .repeat 6
        lsr
        .endrepeat
        clc
        adc     #74
        bra     @Play
@Negative:
        cmp     #.loword(-40*64)
        bcc     @Gib
@Death: lda     a:walk_water_level
        cmp     #3
        beq     @Drown
        jsr     @Variant
        and     #7
        inc
        lsr
        clc
        adc     #80
        bra     @Play
@Gib:   jsr     @Variant
        and     #1
        beq     :+
        lda     #QC_GIB_TRACK
        bra     @Play
:       lda     #86
        bra     @Play
@Drown: lda     #85
@Play:  jsl     GameplayPlayTrackLong
@Done:  rtl
@Variant:
        lda     a:shot_rng
        xba
        eor     a:grunt_clock
        rts

CastleBounce:
        phx
        ldy     #0
@Axis:
        lda     f:nails+NAIL_POS,x
        sec
        sbc     a:shot_player+QC_FIELD_ORIGIN,y
        bvs     @Done
        sec
        sbc     a:shot_player+QC_FIELD_VIEW_OFS,y
        bvs     @Done
        bpl     :+
        eor     #$ffff
        inc
:       cmp     #8000
        bcs     @Done
        sta     a:gr_vector,y
        inx
        inx
        iny
        iny
        cpy     #6
        bcc     @Axis
        ldx     #1
        jsl     CastleRange
        bcs     @Done
        lda     a:gr_trial
        ora     #73
        dec     a:.loword(quakec_sounds)
        jsl     GameplayPlayTrackLong
@Done:  plx
        rtl
.popseg

.pushseg
.segment "BSP_QUAKEC_FUNCTIONS"
CastleMoverCues:
        .incbin "Data/QuakeBSPCastleMoverAudio.bin"

; Emit on committed starts, train corners and stops. Group activation
; precedes some actual starts by several seconds, and a blocked tick retries.
CastleMoverSound:
        phx
        cmp     #1
        beq     @Begin
        cmp     f:QCE1M2Duration,x
        beq     @Stop
        ; Both trains restart the motor when turning the corner.
        cmp     #125
        bne     @Return
        cpx     #18*2                   ; *17 and *18 are the two train slots.
        beq     @Begin
        cpx     #19*2
        beq     @Begin
@Return: plx
        rtl
@Stop:  txa
        asl
        asl
        tax
        lda     f:CastleMoverCues+6,x
        xba
        bra     @Cue
@Begin: txa
        asl
        asl
        tax
        lda     f:CastleMoverCues+6,x
@Cue:   and     #$ff
        beq     @Return
        inc     a:.loword(quakec_sounds)
        pha
        ldy     #0
@Axis:
        lda     f:CastleMoverCues,x
        cpy     a:qc_castle_axis
        beq     @Primary
        cpy     #4
        beq     @Position
        phx
        ldx     a:qc_castle_extra
        beq     @Restore
        cpy     #2
        bne     @Offset
        inx
        inx
        bra     @Offset
@Primary:
        phx
        ldx     a:qc_castle_slot
@Offset:
        clc
        adc     a:qc_e1m2_mover_q3,x
@Restore:
        plx
@Position:
        sec
        sbc     a:shot_player+QC_FIELD_ORIGIN,y
        bvs     @Silent
        sec
        sbc     a:shot_player+QC_FIELD_VIEW_OFS,y
        bvs     @Silent
        bpl     :+
        eor     #$ffff
        inc
:       cmp     #8000
        bcs     @Silent
        sta     a:gr_vector,y
        inx
        inx
        iny
        iny
        cpy     #6
        bcc     @Axis
        ldx     #1
        jsl     CastleRange
        bcs     @Silent
        pla
        cmp     #255
        bne     @Motor
        lda     #GAMEPLAY_AUX_BUTTON
        jsl     GameplayPlayAuxSound
        bra     @Done
@Motor: ora     a:gr_trial
        dec     a:.loword(quakec_sounds)
        jsl     GameplayPlayTrackLong
        bra     @Done
@Silent:
        pla
@Done:  plx
        rtl
.popseg
