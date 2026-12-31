; Native intermission. The game freezes stats once. During entry the foreground
; owns the MSU cursor and waits for guarded NMI transfers, leaving the animated
; world on BG1. The shared HUD/weapon region is reloaded on the next map boot.
.ifdef QC_INTERMISSION_SINGLE_CACHE
PANEL_MAP = INTER_CACHE
.assert PANEL_META_BYTES <= INTER_CACHE_BYTES, error, "Intermission data exceeds cache"
.else
PANEL_MAP = INTER_CACHE + INTER_THINKER_CACHE
.assert PANEL_META_BYTES + INTER_THINKER_CACHE <= INTER_CACHE_HALF, error, "Intermission overlaps thinker cache"
.endif
; Each producer slot has one additional tile row in the idle results cache.
PANEL_TAIL = PANEL_MAP + PANEL_META_BYTES
PANEL_CODE = PANEL_TAIL + $800
.ifdef QC_INTERMISSION_SINGLE_CACHE
.assert PANEL_META_BYTES + $800 + PANEL_CODE_BYTES <= INTER_CACHE_BYTES, error, "Intermission tile rows exceed cache"
.else
.assert INTER_THINKER_CACHE + PANEL_META_BYTES + $800 + PANEL_CODE_BYTES <= INTER_CACHE_HALF, error, "Intermission tile rows exceed cache"
.endif
PANEL_OAM = PANEL_MAP + 2048
PANEL_GLYPHS = PANEL_OAM + 544
PANEL_INDICES = PANEL_GLYPHS + 10*32
PANEL_OFFSETS = PANEL_INDICES + 24
.assert PANEL_META_BYTES = 2048+544+10*32+48, error, "Unexpected panel descriptor layout"
.assert PANEL_CHR_BYTES >= $5800 && PANEL_CHR_BYTES <= $5C00, error, "Panel graphics exceed VRAM"
; The label column leaves one digit for secrets, three for elapsed minutes
; and kills, and two for the monster total. Verify the map at assembly time.
.ifdef QC_TERMINAL_EPISODE_EXIT
.assert QC_INTERMISSION_TOTAL_SECRETS < 10, error, "Panel needs another secret digit"
.else
.assert QC_SECRET_COUNT < 10, error, "Panel needs another secret digit"
.endif
.repeat 4,I
.assert .ident(.sprintf("QC_INTERMISSION_%u_MONSTERS",I)) < 100, error, "Panel needs another monster total digit"
.endrepeat
; Zero while formatting, byte offset into PanelTransfers during the upload,
; then $ff waiting for the first extended flip and $fe for a complete panel.
PanelCursor = intermission_slot

PanelPrepare:
        RW_assume a16i16
        ; A live step can enter the panel after the current world was frozen.
        lda     #2
        sta     f:staging_death_view
        ldy     #(INTERMISSION_SEEK >> 24)
        jsl     PlayableCopyInlineExtended
        .faraddr INTERMISSION_SEEK & $FFFFFF
        .faraddr PANEL_MAP
        .word   PANEL_META_BYTES
        ldy     #(PANEL_CODE_SEEK >> 24)
        jsl     PlayableCopyInlineExtended
        .faraddr PANEL_CODE_SEEK & $FFFFFF
        .faraddr PANEL_CODE
        .word   PANEL_CODE_BYTES
        phb
        pea     INTER_CACHE_BANK * $0101
        plb
        plb
        ldx     #0
@Digit: ; The descriptor omits only the guaranteed leading blanks.
        phx
        lda     f:PANEL_INDICES,x
        tax
        lda     f:intermission_digits,x
        plx
        cmp     #$FFFF
        beq     @Hide
        phx
        .repeat 5
        asl
        .endrepeat
        pha
        lda     f:PANEL_OFFSETS,x
        tay
        plx
        .repeat 9,I
        lda     f:PANEL_GLYPHS+2*I,x
        sta     a:.loword(PANEL_MAP)+64*(I/3)+2*(I .mod 3),y
        .endrepeat
        ply
        tya
        pha
        asl
        asl
        asl
        tay
        .repeat 4,I
        lda     f:PANEL_GLYPHS+18+2*I,x
        sta     a:.loword(PANEL_OAM)+2+4*I,y
        .endrepeat
        plx
        bra     @Next
@Hide:  txa
        asl
        asl
        asl
        tay
        lda     #$E000
        .repeat 4,I
        sta     a:.loword(PANEL_OAM)+4*I,y
        .endrepeat
@Next:  inx
        inx
        cpx     #24
        bcs     :+
        jmp     @Digit
:       plb
        ; A queued pose may need the same MSU port. No new slot can be
        ; published until this simulation step returns.
@Drain: lda     f:upload_active
        ora     f:frame_ready
        bne     @Drain
        phb
        pea     $0000
        plb
        plb
        lda     #.loword(PANEL_CHR_SEEK)
        sta     playable_archive_seek
        lda     #.hiword(PANEL_CHR_SEEK)
        sta     playable_archive_seek+2
        jsl     PlayableSeekExclusiveLong
        RW      a8
        stz     status_hud_obj_blanked
        lda     page_flip_counter
        sta     f:PanelCursor+1
        lda     #4
        sta     f:PanelCursor
@Wait:  wai
        lda     f:PanelCursor
        bpl     @Wait
        stz     playable_archive_busy
        plb
        RW      a16
        rtl

; Skip centerprint, the redirected page B world row and the BG2 map.
PanelTransfers:
        .word   0,0
        .word   $8000/2,$1000, $9000/2,$1000, $A000/2,$1000
        .word   $B000/2,$0800, $C000/2,$1000, $D000/2,$0400
        .word   $E800/2,$0800, $D800/2,PANEL_CHR_BYTES-$5400
PanelMapTransfer:
        .word   $E000/2,$0800

PanelVBlank:
        RW_assume a8i16
        lda     f:PanelCursor
        bmi     @Ready
        beq     @Pending
        ldx     #232
        jsl     WeaponObjCheckScanline
        bcs     @Pending
        lda     #$80
        sta     VMAINC
        stz     A1B7
        ldx     #$1809
        stx     DMAP7
        ldx     #$2001
        stx     A1T7L
        RW      a16
        lda     f:PanelCursor
        and     #$FF
        tax
        lda     f:PanelTransfers,x
        sta     VMADDL
        lda     f:PanelTransfers+2,x
        sta     DAS7L
        RW      a8
        cpx     #PanelMapTransfer-PanelTransfers
        beq     @Map
        lda     #$80
        sta     MDMAEN
        txa
        clc
        adc     #4
        sta     f:PanelCursor
@Pending:
        lda     #HUD_OBJ_HDMA
        ldx     #.loword(StatusHudWindowX3)
        rtl
@Map:   ldx     #$1801
        stx     DMAP7
        ldx     #.loword(PANEL_MAP)
        stx     A1T7L
        lda     #INTER_CACHE_BANK
        sta     A1B7
        lda     #$80
        sta     MDMAEN
        lda     #$FF
        sta     f:PanelCursor
        bra     @Oam
@Ready: lda     status_hud_obj_blanked
        bne     @Layers
@Oam:   ldx     #0
        stx     OAMADDL
        ldx     #$0400
        stx     DMAP7
        ldx     #.loword(PANEL_OAM)
        stx     A1T7L
        ldx     #544
        stx     DAS7L
        lda     #INTER_CACHE_BANK
        sta     A1B7
        lda     #$80
        sta     MDMAEN
        lda     #objsel($8000, OBJ_8x8_16x16, $2000)
        sta     OBJSEL
        inc     status_hud_obj_blanked
@Layers:
        lda     #bgsc($E000, SC_SIZE_32X32)
        sta     BG2SC
        lda     upload_target
        beq     :+
        lda     #bg12nba(VRAM_TEXTURE_TILES_A, $8000)
        bra     :++
:       lda     #bg12nba(VRAM_TEXTURE_TILES_B, $8000)
:       sta     BG12NBA
        stz     BG2HOFS
        stz     BG2HOFS
        ; Line 1 is the first visible PPU row. The 32-row map wraps
        ; every 256 pixels, so only the low byte of VOFS affects BG2.
        lda     #.lobyte(-1-PANEL_Y_OFFSET)
        sta     BG2VOFS
        sta     BG2VOFS
        stz     CGADSUB
        jml     PANEL_ENTRY(PanelShowLayers)

.pushseg
.segment "BSP_CPU_PANEL"
PanelShowLayers:
        ; Mask uninitialized rows until the first extended page has flipped.
        lda     f:PanelCursor
        cmp     #$FF
        bne     @Full
        lda     page_flip_counter
        cmp     f:PanelCursor+1
        bne     @First
        ldx     #.loword(PanelLoadingLayers)
        lda     #HUD_OBJ_HDMA
        rtl
@First: lda     #$FE
        sta     f:PanelCursor
@Full:  lda     upload_target
        bne     @Plain
        lda     presented_render_scale
        cmp     #2
        bne     @Plain
        ; Page B's last tile row would collide with the highlighted menu
        ; font at $7400. Redirect only its last 16 lines to $D400.
        lda     #$0B
        sta     BBAD3
        ldx     #.loword(PanelBottomB)
        stx     A1T3L
        lda     #HUD_OBJ_HDMA | HUD_WINDOW_HDMA
        bra     @Show
@Plain: lda     #HUD_OBJ_HDMA
@Show:  ldx     #.loword(PanelLayers)
        rtl
        RW_forced a16i16

; Reserve an entire VBlank for the extra row before the ordinary upload.
; A late NMI leaves the slot, target page and negative upload tag intact.
PanelTailVBlank:
        RW_assume a8i16
        ldx     #245
        jsl     WeaponObjCheckScanline
        bcs     @Done
        ldx     #$1801
        stx     DMAP7
        lda     #$80
        sta     VMAINC
        lda     #INTER_CACHE_BANK
        sta     A1B7
        ldx     #.loword(PANEL_TAIL)
        lda     upload_slot
        beq     :+
        ldx     #.loword(PANEL_TAIL)+$400
:       stx     A1T7L
        lda     upload_format
        cmp     #BSP_UPLOAD_FORMAT_TEXTURE_X3
        beq     @X3
        ldx     #$400
        stx     DAS7L
        ldx     #$3400/2
        lda     upload_target
        beq     @Start
        ldx     #$D400/2
        bra     @Start
@X3:    ldx     #BSP_X3_SPARSE_ROW_BYTES
        stx     DAS7L
        ldx     #$2400/2
        lda     upload_target
        beq     @Start
        ldx     #$6400/2
@Start: stx     VMADDL
        lda     #$80
        sta     MDMAEN
        stz     upload_metadata_only
@Done:  rtl
        RW_forced a16i16
.popseg
