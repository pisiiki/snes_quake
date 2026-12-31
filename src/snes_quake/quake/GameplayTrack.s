; Handle the audio-busy bit asynchronously on real MSU-1 hardware. Selecting
; a PCM track never moves the stream's independent graphics/data seek pointer.
GameplayPlayTrackLong:
        jsr     PowerupSelectTrack
        rtl

PowerupSelectTrack:
.ifdef QC_E1M1_TELEPORT
        stz     a:.loword(teleport_hum_playing)
.endif
.ifdef QC_CASTLE_EMITTERS
        ; Carry volume loss in the high byte until MSU is ready.
        inc     a:.loword(quakec_sounds)
CastleSelectPending:
        stz     a:castle_waiting_voice
        sta     a:.loword(quad_msu_pending)
        and     #$00ff
        sta     a:.loword(nail_msu_track)
.else
.if .defined(QC_NAIL_COUNT) || .defined(QC_CAMPAIGN_ITEMS)
        sta     a:.loword(nail_msu_track)
.endif
        inc     a:.loword(quakec_sounds)
        sta     a:.loword(quad_msu_pending)
.endif
        sta     f:$002004
PowerupServiceTrack:
        lda     a:.loword(quad_msu_pending)
        beq     @Done
        RW      a8
        lda     f:$002000
        bit     #$40
        bne     @Busy
        bit     #$08
.ifdef QC_CASTLE_EMITTERS
        beq     :+
        stz     a:.loword(nail_msu_track) ; A failed select cannot own a loop.
        bra     @Finish
:
        lda     a:.loword(quad_msu_pending)+1
        eor     #$ff
        sta     f:$002006
        lda     a:.loword(quad_msu_pending)
        cmp     #90                     ; Castle ambience loops until displaced.
        lda     #1
        bcc     :+
        lda     #3
:
.else
        bne     @Finish
        lda     #$ff
        sta     f:$002006
        lda     #1
.endif
.ifdef QC_E1M1_TELEPORT
        ldx     a:.loword(quad_msu_pending)
        cpx     #21
        bne     :+
        lda     f:teleport_hum_volume
        sta     f:$002006
        lda     #3                     ; Loop original ambience/hum1.wav.
:
.endif
        sta     f:$002007
@Finish:
        RW      a16
        stz     a:.loword(quad_msu_pending)
        rts
@Busy:  RW_assume a8i16
        RW      a16
@Done:  rts
