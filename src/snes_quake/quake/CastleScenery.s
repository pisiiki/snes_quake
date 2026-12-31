; Called in 16-bit mode with DB=$7f. Keep fog positions in the unused
; worldspawn tail alongside the monster ambushes, in their eye-relative Q3.
AM_PLAYER_FROM = AM_HIGH+6
AM_PLAYER_TO   = AM_PLAYER_FROM+6
.assert AM_PLAYER_TO+6-qce <= QC_ENTITY_STRIDE, error, "Player fog outside worldspawn"
.ifdef PLAYABLE_E1M2_MOVER_GROUPS
AM_FLAME_X = AM_PLAYER_TO+6
.assert AM_FLAME_X+2-qce <= QC_ENTITY_STRIDE, error, "Flame cursor outside worldspawn"
.endif
CastlePlayerFogSetup:
        .repeat 3,I
        lda     f:hub_point+2*I
        cmp     #$8000
        ror
        sta     a:AM_PLAYER_FROM+2*I
        lda     a:w_pending_xyz+2*I
        cmp     #$8000
        ror
        sta     a:AM_PLAYER_TO+2*I
        .endrepeat
        lda     f:walk_pending_yaw
        cmp     #192
        lda     #32*8
        bcc     :+
        lda     #.loword(-32*8)
:       clc
        adc     a:AM_PLAYER_TO+2
        sta     a:AM_PLAYER_TO+2
        rtl

; MSU has one PCM voice. Select the local arrival cue, which supersedes
; the simultaneous distant departure in the mix. Preserve the VM count.
CastlePlayerCue:
        lda     f:hub_teleports
        asl
        inc
@Variant:
        cmp     #5
        bcc     :+
        sbc     #5
        bra     @Variant
:       adc     #16
        dec     a:.loword(quakec_sounds)
        jml     GameplayPlayTrackLong

CastleStageScenery:
        lda     f:hub_teleport_cooldown
        cmp     #24
        bcc     @Materials
        sbc     #24
        phx
        tax
        lda     f:CastleAmbushFrames,x
        plx
        and     #$00ff
        ora     #$fe00
        sta     a:gr_trial
        .repeat 2,End
        .repeat 3,I
        lda     a:AM_PLAYER_FROM+6*End+2*I
        sta     a:gr_vector+2*I
        .endrepeat
        jsr     CastlePlayerFogCloud
        .endrepeat
@Materials:
        phx
.ifdef CASTLE_SELECTOR_ROSTER
        lda     f:castle_staged_clock
.else
        lda     f:castle_visual_clock
        sta     f:castle_staged_clock
.endif
        ; Derive a single 5 Hz material phase from the staged video tick.
        ldx     #0
@Next:
        cmp     #12
        bcc     @Phase
        sbc     #12
        inx
        bra     @Next
@Phase: txa
        and     #3
        tax
        ; Finalize the three independent latches before comparing the
        ; material key. Unchanged images remain eligible for reuse.
        .repeat 5,I
        lda     f:CastleMaterials+4*I,x
        and     #$ff
        .if I = 0
        ; The same material on the two world faces never latches.
        sta     f:GSU_DATA_BASE+GSU_CASTLE_TEXTURES+10
        pha
        lda     f:qc_exit_ages_wram+4
        cmp     f:QCE1M2Duration+4
        pla
        bcc     :+
        lda     #47
:
        .elseif I = 1
        pha
        lda     f:qc_exit_ages_wram+16
        cmp     f:QCE1M2Duration+16
        pla
        bcc     :+
        lda     #51
:
        .elseif I = 2
        pha
        lda     f:quakec_exit_targets
        bit     #(1 << QC_CASTLE_SHOT_GROUP)
        beq     :+
        pla
        lda     #55
        bra     :++
:       pla
:
        .endif
.ifdef PLAYABLE_RESIDENT_WORLD
        cmp     f:GSU_DATA_BASE+GSU_CASTLE_TEXTURES+2*I
        beq     :+
        jsr     CastleCheckResident
:
.endif
        sta     f:GSU_DATA_BASE+GSU_CASTLE_TEXTURES+2*I
        .endrepeat
        plx
        ; Each flame family has six 100 ms frames. Keep the roster
        ; independent of the key and of the transient pose cursor.
        lda     f:castle_staged_clock
@Wrap:  cmp     #36
        bcc     @Frame
        sbc     #36
        bra     @Wrap
@Frame: ldy     #0
@Find:  cmp     #6
        bcc     @Found
        sbc     #6
        iny
        bra     @Find
@Found: sty     a:gr_trial
.ifdef PLAYABLE_E1M2_MOVER_GROUPS
        ; Flames are the last poses staged. All earlier writes end before X.
        ; At the same nonzero cursor the 24 immutable origins survive. A map
        ; load or restart clears worldspawn. Never reuse a truncated suffix.
        cpx     #(GSU_ALIAS_LIVE_COUNT*GSU_GRUNT_POSE_BYTES-24*8+1)
        bcc     :+
        stz     a:AM_FLAME_X
        bra     @Full
:       cpx     a:AM_FLAME_X
        bne     @Record
        ; The same six-frame phase is added to every pose word.
        lda     f:CastleFlamePoses
        clc
        adc     a:gr_trial
        cmp     f:GSU_LIVE_POSE_ADDRESS,x
        bne     @UpdateFrames
        txa
        clc
        adc     #24*8
        tax
        tya
        ldy     #24*8
        rtl
@UpdateFrames:
        phy
        phb
        phk
        plb
        ldy     #0
@Words: .repeat 4,I
        lda     a:.loword(CastleFlamePoses)+8*I,y
        clc
        adc     2,s
        sta     f:GSU_LIVE_POSE_ADDRESS+8*I,x
        .endrepeat
        txa
        clc
        adc     #4*8
        tax
        tya
        clc
        adc     #4*8
        tay
        cpy     #24*8
        bcc     @Words
        plb
        pla
        rtl
@Record:
        stx     a:AM_FLAME_X
@Full:
.endif
        ; Keep the frame on the stack and read all four words through Y.
        ; The flame table follows this routine in the same boot bank.
        .assert ^CastleStageScenery = ^CastleFlamePoses, lderror, "Flame table bank changed"
        phy
        phb
        phk
        plb
        ldy     #0
@Pose:  cpx     #(GSU_ALIAS_LIVE_COUNT*GSU_GRUNT_POSE_BYTES)
        bcs     @Done
        .repeat 4,I
        lda     a:.loword(CastleFlamePoses)+2*I,y
        .if I = 0
        clc
        adc     2,s
        .endif
        sta     f:GSU_LIVE_POSE_ADDRESS+2*I,x
        .endrepeat
        txa
        clc
        adc     #8
        tax
        tya
        clc
        adc     #8
        tay
        cpy     #24*8
        bcc     @Pose
@Done:  plb
        pla
        rtl

.ifdef PLAYABLE_RESIDENT_WORLD
; MED25 advances on every phase, so its comparison also covers the
; non-latching world button. The GSU sets this flag only on actual draws.
CastleCheckResident:
        pha
        lda     f:GSU_DATA_BASE+GSU_CASTLE_TEXTURES+12
        beq     :+
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
        sta     f:GSU_DATA_BASE+GSU_CASTLE_TEXTURES+12
:       pla
        rts
.endif

CastleMaterials:
        .byte 26,38,45,46, 48,40,49,50, 44,52,53,54
        .byte 58,60,58,60, 59,61,62,63
CastleFlamePoses:
        .incbin "Data/QuakeBSPCastleFlamePoses.bin"
.assert *-CastleFlamePoses = 24*8, error, "Castle flame pose count changed"
