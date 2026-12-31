; Keep the first 64 exact walk-distance rows for active monster and gib
; traces. The rest can hold both results overlays until the next map.
.if .defined(PLAYABLE_LARGE_DISTANCE_CACHE) || .defined(QC_INTERMISSION_SINGLE_CACHE)
.ifdef QC_INTERMISSION_SINGLE_CACHE
; Cache one panel format at a time. Both formats fit the same checked extent.
INTER_CACHE_BYTES = $1900
.ifdef SPRITE_RESULTS_SLOTS
INTER_CACHE = SpriteStreamWramData
.assert intermission_digits - INTER_CACHE >= INTER_CACHE_BYTES, error, "Panel overlaps its formatting words"
INTER_CACHE_BANK = $7f
.else
.pushseg
.if .defined(PLAYABLE_MAP_ID) && .defined(PLAYABLE_WEAPON_OBJ)
; Hardware sprites leave room after the relocated frame staging slots.
.segment "HIRAM"
INTER_CACHE_BANK = $7e
.else
; Standalone size probe still stages the larger software frame buffers.
.segment "EXRAM"
INTER_CACHE_BANK = $7f
.endif
IntermissionResultCache: .res INTER_CACHE_BYTES
.assert ^IntermissionResultCache = INTER_CACHE_BANK && ^(IntermissionResultCache + INTER_CACHE_BYTES - 1) = INTER_CACHE_BANK, lderror, "Intermission cache must stay within its WRAM bank"
.popseg
INTER_CACHE = IntermissionResultCache
.endif
.else
INTER_CACHE = $7F0000 + w_distance_cache
INTER_CACHE_HALF = WALK_DISTANCE_CACHE_BYTES/2
INTER_THINKER_CACHE = 1024
INTER_CACHE_BANK = $7f
.endif
.ifdef PLAYABLE_MAP_ID
INTER_SEEK_VAR = playable_archive_seek
.else
INTER_SEEK_VAR = intermission_packet      ; Never accessed by the standalone size probe.
.endif
INTER_PACKET_COUNT = 171               ; One background plus seventeen positions x ten digits.
.ifndef INTERMISSION_SEEK
INTERMISSION_SEEK = 0                  ; Standalone source size probe.
.endif

.pushseg
.segment "BSP_CPU_WALK_RUN"
IntermissionPrepare:
.ifdef SPRITE_RESULTS_SLOTS
        ; The foreground owns WRAM here. Retire all sprite tags before the
        ; first panel write and restart the variable-size ring in the free tail.
        lda     #SPRITE_RESULTS_BYTES
        sta     f:SpriteStreamWramWriteOff
        lda     #0
        sta     f:SpriteStreamWramNext
        sta     f:SpriteStreamWramCount
        sta     f:SpriteStreamWramPrior
.endif
        ldy     #0
        lda     f:intermission_seconds
        ldx     #0
@Minute:cmp     #60
        bcc     @MinuteReady
        sbc     #60
        inx
        bra     @Minute
@MinuteReady:
        pha
        txa
        jsr     IntermissionThree
        pla
        ldx     #0
@Second:cmp     #10
        bcc     @SecondsReady
        sbc     #10
        inx
        bra     @Second
@SecondsReady:
        stx     a:.loword(intermission_digits)+6
        sta     a:.loword(intermission_digits)+8
        ldy     #10
.ifdef QC_TERMINAL_EPISODE_EXIT
        lda     #0
        jsr     IntermissionThree
        lda     #QC_INTERMISSION_TOTAL_SECRETS
.else
        lda     f:quakec_found_secrets
        jsr     IntermissionThree
        lda     #QC_SECRET_COUNT
.endif
        jsr     IntermissionThree
        lda     f:intermission_kills
        jsr     IntermissionThree
        lda     f:intermission_monsters
        jsr     IntermissionThree
.ifndef QC_INTERMISSION_SINGLE_CACHE
        lda     #(INTER_THINKER_CACHE/2)-8
        sta     f:intermission_walk_cache_mask
.endif
.ifdef PANEL_CHR_SEEK
        jmp     PanelPrepare
.elseif .defined(QC_INTERMISSION_SINGLE_CACHE)
        lda     f:active_render_scale
        jsr     IntermissionFormatScale
.else
        stz     a:.loword(intermission_stream_base)
        lda     #INTER_THINKER_CACHE
        sta     a:.loword(intermission_cache_end)
        jsr     IntermissionFormat
        lda     #INTER_PACKET_COUNT
        sta     a:.loword(intermission_stream_base)
        lda     #INTER_CACHE_HALF
        sta     a:.loword(intermission_cache_end)
        jsr     IntermissionFormat
.endif
        rtl

.if .defined(QC_INTERMISSION_SINGLE_CACHE) .and !.defined(PANEL_CHR_SEEK)
; A holds the scale of the frame producer requesting the panel.
IntermissionFormatScale:
        sta     a:.loword(intermission_cached_scale)
        cmp     #3
        lda     #0
        bcc     :+
        lda     #INTER_PACKET_COUNT
:       sta     a:.loword(intermission_stream_base)
        stz     a:.loword(intermission_cache_end)
        jmp     IntermissionFormat
.endif

; Original three-place Sbar numbers are right-aligned and discard excess leading digits.
IntermissionThree:
        cmp     #1000
        bcc     @Hundreds
        sbc     #1000
        bra     IntermissionThree
@Hundreds:
        ldx     #$ffff
        cmp     #100
        bcc     @StoreHundreds
        ldx     #0
@Hundred:inx
        sbc     #100
        cmp     #100
        bcs     @Hundred
@StoreHundreds:
        pha
        txa
        sta     a:.loword(intermission_digits),y
        iny
        iny
        pla
        cpx     #0
        bpl     @PadTens
        cmp     #10
        bcc     @StoreTens
@PadTens:
        ldx     #0
        cmp     #10
        bcc     @StoreTens
@Ten:   inx
        sbc     #10
        cmp     #10
        bcs     @Ten
@StoreTens:
        pha
        txa
        sta     a:.loword(intermission_digits),y
        iny
        iny
        pla
        sta     a:.loword(intermission_digits),y
        iny
        iny
        rts

.ifdef PANEL_CHR_SEEK
.include "quake/IntermissionPanel.i"
.else
IntermissionFormat:
.ifdef PLAYABLE_MAP_ID
        ; A queued weapon upload can seek the same MSU data port in VBlank.
        ; Hold its normal foreground lock through the last paired byte.
        RW      a8
        lda     f:playable_archive_busy
        beq     :+
        jmp     IntermissionBad
:       inc
        sta     f:playable_archive_busy
        RW      a16
.endif
        lda     a:.loword(intermission_stream_base)
        jsr     IntermissionCachePacket
        lda     a:.loword(intermission_stream_base)
        inc
        sta     a:.loword(intermission_packet)
        ldy     #0
@Digit: lda     a:.loword(intermission_digits),y
        bmi     @Next
        clc
        adc     a:.loword(intermission_packet)
        phy
        jsr     IntermissionCachePacket
        ply
@Next:  lda     a:.loword(intermission_packet)
        clc
        adc     #10
        sta     a:.loword(intermission_packet)
        iny
        iny
        cpy     #34
        bcc     @Digit
        ldx     a:.loword(intermission_cache_end)
        lda     #$ffff
        sta     f:INTER_CACHE,x
.ifdef PLAYABLE_MAP_ID
        RW      a8
        lda     #0
        sta     f:playable_archive_busy
        RW      a16
.endif
        rts

IntermissionCachePacket:
        ; Directory entries hold 32-bit logical offsets into the paired MSU stream.
        asl
        asl
        jsr     IntermissionSeekOffset
        jsr     IntermissionReadWord
        pha
        jsr     IntermissionReadWord
        beq     :+
        jmp     IntermissionBad
:       pla
        jsr     IntermissionSeekOffset
        jsr     IntermissionReadWord
        beq     @Done
        tay
        ldx     a:.loword(intermission_cache_end)
@Record:RW      a8
        .repeat 11
        jsr     IntermissionReadByte
        sta     f:INTER_CACHE,x
        inx
        .endrepeat
        RW      a16
        dey
        bne     @Record
        stx     a:.loword(intermission_cache_end)
@Done:  rts

IntermissionSeekOffset:
        asl
        pha
        lda     #.hiword(INTERMISSION_SEEK)
        adc     #0
        sta     f:INTER_SEEK_VAR+2
        pla
        clc
        adc     #.loword(INTERMISSION_SEEK)
        sta     f:INTER_SEEK_VAR
        bcc     :+
        lda     f:INTER_SEEK_VAR+2
        inc
        sta     f:INTER_SEEK_VAR+2
:       jsl     IntermissionSeekLong
        rts

IntermissionReadWord:
        RW      a8
        jsr     IntermissionReadByte
        pha
        jsr     IntermissionReadByte
        xba
        pla
        RW      a16
        rts

IntermissionReadByte:
        RW_assume a8i16
        lda     f:$002001
        sta     a:.loword(intermission_byte)
        eor     f:$002001
        cmp     #$ff
        bne     IntermissionBad
        lda     a:.loword(intermission_byte)
        rts
IntermissionBad:
        RW_forced a8i16
        lda     #8
.ifdef PLAYABLE_MAP_ID
        jml     PlayableArchiveFatal
.else
        stp
        .res    3,$ea
.endif

; Composite the original palette indices on the completed producer slot. The
; immutable GSU world and both distance caches used during gameplay are separate.
IntermissionStage:
        RW_assume a16i16
.ifdef QC_INTERMISSION_SINGLE_CACHE
        cmp     f:intermission_cached_scale
        beq     @FormatReady
        ; After a menu scale change the producer has completed its GSU work.
        ; Reload the other format before composing the new frame.
        phb
        pea     $7f7f
        plb
        plb
        jsr     IntermissionFormatScale
        plb
@FormatReady:
.endif
        phb
        pea     INTER_CACHE_BANK * $0101
        plb
        plb
.ifdef QC_INTERMISSION_SINGLE_CACHE
        ldy     #0
.else
        ldy     #INTER_THINKER_CACHE
        cmp     #3
        bne     :+
        ldy     #INTER_CACHE_HALF
:
.endif
        lda     f:producer_slot
        beq     :+
        lda     #.loword(StagedFrame1)
        bra     :++
:       lda     #.loword(StagedFrame0)
:
.if INTER_CACHE_BANK = $7e
        sta     f:intermission_slot
.else
        sta     a:.loword(intermission_slot)
.endif
@Cell:  lda     a:.loword(INTER_CACHE),y
        bpl     :+
        plb
        rtl
:       clc
.if INTER_CACHE_BANK = $7e
        adc     f:intermission_slot
.else
        adc     a:.loword(intermission_slot)
.endif
        tax
        iny
        iny
        RW      a8
        lda     a:.loword(INTER_CACHE),y
        eor     #$ff
.if INTER_CACHE_BANK = $7e
        sta     f:intermission_byte
.else
        sta     a:.loword(intermission_byte)
.endif
        iny
        .repeat 8,I
        lda     f:$7E0000+((I/2)*16)+(I .mod 2),x
.if INTER_CACHE_BANK = $7e
        and     f:intermission_byte
.else
        and     a:.loword(intermission_byte)
.endif
        ora     a:.loword(INTER_CACHE),y
        sta     f:$7E0000+((I/2)*16)+(I .mod 2),x
        iny
        .endrepeat
        RW      a16
        jmp     @Cell

.pushseg
.segment "CODE"
IntermissionSeekLong:
        phb
        phk
        plb
        RW      a8
.ifdef PLAYABLE_MAP_ID
        jsr     PlayableEnsureArchive
        jsr     PlayableSeekArchive
.else
        .res    6,$ea
.endif
        RW      a16
        plb
        rtl
.popseg
.endif
.popseg
.endif
