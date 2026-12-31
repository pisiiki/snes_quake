; Frame-level selection only. The running frame owns its private pipeline and
; its queued presentation callback even if a menu change arrives during work.

InitRenderViewport:
        RW_assume a16i16
        lda     #.loword(FrameMain)
        sta     frame_pipeline_entry
        lda     #2
        sta     active_render_scale
        sta     presented_render_scale
.ifndef PLAYABLE_MAP_ID
        lda     #VIEWPORT_X2
        sta     viewport_mode
.endif
        ; Install the small deferred tracing overlay once before NMI starts.
        jsr     EnsureAliasCode
        rts

RequestRenderViewport:
        RW_assume a16i16
        lda     runtime_menu_draft_scale
        bne     @Three
        lda     #VIEWPORT_X2
        cmp     viewport_mode
        beq     @Done
        sta     viewport_mode
        lda     #.loword(InstallFramePipeline)
        bra     @Publish
@Three:
        lda     #VIEWPORT_X3
        cmp     viewport_mode
        beq     @Done
        sta     viewport_mode
        lda     #.loword(F3_InstallFramePipeline)
@Publish:
        sta     frame_pipeline_entry
        ; A resolution change invalidates image identity, not demo time.
        inc     control_revision
        InvalidateScheduledFrameIdentity
@Done:
        rts

BootRenderViewport:
        RW_forced a16i16
        lda     viewport_mode
        cmp     #VIEWPORT_X3
        beq     BootRenderViewportThree
.ifdef PANEL_CHR_SEEK
        lda     #BSP_VIEW_CENTER_Y
        sta     f:GSU_DATA_BASE+WEAPON_BOB_DELTAS
.endif
        jsr     RenderFrame
        FX3_JOB_JOIN
StartupRendererOutputReady:
        jsr     SnapshotRenderedFrameForStage
.ifndef PLAYABLE_WEAPON_OBJ
        jsr     BlitStagingWeapon
.endif
        jsr     StageExpandedFrame
.ifndef PLAYABLE_WEAPON_OBJ
        jsr     RestoreStagingWorld
.endif
        jmp     InitVideo
BootRenderViewportThree:
        jsr     F3_LoadFramePipelineImage
        jsr     F3_RenderFrame
        FX3_JOB_JOIN
        jsr     F3_SnapshotRenderedFrameForStage
        jsr     F3_StageExpandedFrame
        jsr     F3_InitVideo
        RW_forced a16i16
        lda     #.loword(F3_FrameMain)
        sta     frame_pipeline_entry
        RW_forced a8i16
        rts

; X3 samples every third screen pixel from the same planar tile pool as X2.
; Three copies of a tile and the 3*x mod 8 swizzle expose all eight pixels.
.if BSP_QUAKEC_GAMEPLAY
X3_WORLD_HSCROLL = 3
.else
X3_WORLD_HSCROLL = 0
.endif

F3_UploadPresentDirect:
        RW_forced a8i16
        jsr     SetX3MosaicDisplay
        lda     upload_target
        beq     @PageA
        lda     #bg12nba(VRAM_TEXTURE_TILES_B, 0)
        sta     BG12NBA
        jmp     UploadPresented
@PageA:
        lda     #bg12nba(VRAM_TEXTURE_TILES_A, 0)
        sta     BG12NBA
        jmp     UploadPresented

SetX3MosaicDisplay:
        RW_assume a8i16
        lda     #3
        sta     presented_render_scale
        lda     #$21
        sta     MOSAIC
        lda     #bgsc(VRAM_X3_TILEMAP, SC_SIZE_32X32)
        sta     BG1SC
.if BSP_QUAKEC_GAMEPLAY
        lda     #X3_WORLD_HSCROLL
        sta     BG1HOFS
.else
        stz     BG1HOFS
.endif
        stz     BG1HOFS
        lda     #$FF
        sta     BG1VOFS
        sta     BG1VOFS
        ; The 85 source columns occupy 255 screen columns.
        lda     #$03
        sta     W12SEL
        stz     WH0
        lda     #254
        sta     WH1
        lda     #1
        sta     TMW
        rts

.segment "VIEWPORT_DATA"
.if BSP_QUAKEC_GAMEPLAY
; Keep every playable map's viewport table byte-identical so the playable
; layout shares one 3,036 B copy across all five maps.
X3_RECIPROCAL_TABLE_ENTRIES = (GSU_TEXTURE_COLORMAP_OFFSET - $BD20) / 2
.else
X3_RECIPROCAL_TABLE_ENTRIES = GSU_RECIPROCAL_RAM_ENTRIES
.endif
.assert GSU_RECIPROCAL_RAM_ENTRIES <= X3_RECIPROCAL_TABLE_ENTRIES, error, "X3 reciprocal table shorter than RAM prefix"
.if .defined(PLAYABLE_PAIRED_CARRY_TABLE) || BSP_QUAKEC_GAMEPLAY
; Positive then negative carry prefixes for 8, 3, 5, 6, 7 transitions.
; Two and four reuse eighths. The final word pads the existing table.
PairedCarryWords:
        .word   $0000, $4000, $4040, $4410, $4444, $5144, $5454, $5554
        .word   $0000, $0001, $0101, $0411, $1111, $1145, $1515, $1555
        .word   $0000, $0010, $0014, $0015, $0000, $0001, $0005, $0000
        .word   $0100, $0110, $0144, $0154, $0155, $0000, $0001, $0011
        .word   $0045, $0055, $0000, $0400, $0410, $0444, $0514, $0554
        .word   $0001, $0041, $0111, $0145, $0155, $0555, $0000, $1000
        .word   $1040, $1110, $1444, $1514, $1554, $1555, $0000, $0001
        .word   $0041, $0111, $0445, $0515, $0555, $0000
.assert *-PairedCarryWords = 124, error, "Paired carry word table size changed"
.endif
X3Reciprocal:
  .repeat X3_RECIPROCAL_TABLE_ENTRIES, depth
    .if depth < 4
        .word 0
    .else
        .word (16384 + depth / 2) / depth
    .endif
  .endrepeat
X3CoordinateMap:
  .repeat 128, coordinate
        .byte (coordinate & $F8) | ((coordinate * 3) & 7)
  .endrepeat
X3Tilemap:
.if !(.defined(PLAYABLE_MAP_ID) && .defined(PLAYABLE_WEAPON_OBJ))
  .repeat 32, row
    .repeat 32, column
      .if BSP_QUAKEC_GAMEPLAY
        ; At sample 3*x+3, H flip selects the swizzled column 84-x.
        ; The first partial source tile occupies map columns 0 and 1.
        .word $4000 | ((row / 3) * 16 + 10 - (column + 1) / 3)
      .else
        .word (row / 3) * 16 + column / 3
      .endif
    .endrepeat
  .endrepeat
.assert * - X3Tilemap = $0800, error, "X3 mosaic tilemap must be 32x32"
.else
; Forced-blank procedural writer identical to the 2 KiB playable X3Tilemap:
; $4000 | ((row / 3) * 16 + 10 - (column + 1) / 3) for 32x32 entries.
; Shared in VIEWPORT_DATA across all playable maps to reclaim ~2 KiB FastROM.
BuildPlayableX3Tilemap:
        RW_forced a8i16
        lda     #$80
        sta     f:VMAINC
        RW      a16
        lda     #VRAM_X3_TILEMAP/2
        sta     f:VMADDL
        lda     #($4000 + 10)
        ldx     #32
        pha
        lda     #3
        pha
@Row:   lda     3,s
        sta     f:VMDATAL
        sta     f:VMDATAL
        ldy     #10
@Tri:   dec
        sta     f:VMDATAL
        sta     f:VMDATAL
        sta     f:VMDATAL
        dey
        bne     @Tri
        pla
        dec
        bne     @SameBand
        pla
        clc
        adc     #16
        pha
        lda     #3
@SameBand:
        pha
        dex
        bne     @Row
        pla
        pla
        RW      a8
        rtl
.endif
.segment "CODE"
