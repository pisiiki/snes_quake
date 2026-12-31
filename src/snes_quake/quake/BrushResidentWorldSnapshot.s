; Briefly stop the mixed renderer to retain or restore the opaque pixels.
.import AliasResidentWorldSaveResume:far, BrushResidentWorldRestoreResume:far
.assert .bankbyte(AliasResidentWorldSaveResume) = $70, lderror, "Alias snapshot resume must stay in FX RAM"
.assert .bankbyte(BrushResidentWorldRestoreResume) = $70, lderror, "Opaque restore resume must stay in FX RAM"
.if .defined(PLAYABLE_RESIDENT_WORLD_X3) && .defined(PLAYABLE_MAP_ID)
.import F3_AliasResidentWorldSaveResume:far, F3_BrushResidentWorldRestoreResume:far
.assert .bankbyte(F3_AliasResidentWorldSaveResume) = $70, lderror, "X3 alias snapshot resume must stay in FX RAM"
.assert .bankbyte(F3_BrushResidentWorldRestoreResume) = $70, lderror, "X3 opaque restore resume must stay in FX RAM"
.assert BSP_PLAYABLE_X3_STAGE_BYTES .mod RESIDENT_WORLD_DMA_BYTES = 0, error, "X3 resident world DMA requires full tile rows"
.assert BSP_PLAYABLE_X3_STAGE_BYTES <= BSP_PLAYABLE_X2_STAGE_BYTES, error, "X3 snapshot exceeds X2 snapshot buffer"
.endif

RESIDENT_WORLD_DMA_BYTES = $0400
.assert BSP_PLAYABLE_X2_STAGE_BYTES .mod RESIDENT_WORLD_DMA_BYTES = 0, error, "Resident world DMA requires full tile rows"

.pushseg
.if .defined(PLAYABLE_WORLD_LIGHTMAP_STREAM) && .defined(PLAYABLE_MAP_ID) && (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID)
RESIDENT_SNAPSHOT_BORROW_LIGHTMAP = 1
BrushResidentWorldSnapshot = WorldLightmapCacheData
.assert .bankbyte(BrushResidentWorldSnapshot) = $7F && .bankbyte(BrushResidentWorldSnapshot + BSP_PLAYABLE_X2_STAGE_BYTES - 1) = $7F, lderror, "Borrowed lightmap snapshot must fit in WRAM bank $7F"
.assert BSP_PLAYABLE_X2_STAGE_BYTES <= WORLD_LIGHTMAP_CACHE_BYTES, error, "Opaque snapshot exceeds START lightmap cache"
.segment "BSS"
resident_world_snapshot_held: .res 2
.elseif .defined(PLAYABLE_MAP_ID) && (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID)
RESIDENT_SNAPSHOT_BORROW_E1M1 = 1
RESIDENT_E1M1_BORROW_SPRITE_SLOTS = 6
BrushResidentWorldSnapshot = WorldCoordinateCacheTags
.assert .bankbyte(BrushResidentWorldSnapshot) = $7E && .bankbyte(BrushResidentWorldSnapshot + BSP_PLAYABLE_X2_STAGE_BYTES - 1) = $7E, lderror, "E1M1 borrowed snapshot must fit in WRAM bank $7E"
.assert WorldCoordinateCacheData = WorldCoordinateCacheTags + WORLD_COORDINATE_CACHE_SLOTS * 4, lderror, "E1M1 coordinate tags and data must be contiguous"
.assert SpriteStreamWramData = WorldCoordinateCacheData + WORLD_COORDINATE_CACHE_SLOTS * 32, lderror, "E1M1 coordinate cache and sprite cache must be contiguous"
.assert BrushResidentWorldSnapshot + BSP_PLAYABLE_X3_STAGE_BYTES = SpriteStreamWramData, lderror, "E1M1 X3 snapshot must fit inside WorldCoordinateCache"
.assert BrushResidentWorldSnapshot + BSP_PLAYABLE_X2_STAGE_BYTES <= SpriteStreamWramData + RESIDENT_E1M1_BORROW_SPRITE_SLOTS * SPRITE_WRAM_SLOT_BYTES, lderror, "E1M1 X2 snapshot exceeds borrowed sprite slots"
.segment "BSS"
resident_world_snapshot_held: .res 2
.else
.segment "HIRAM"
BrushResidentWorldSnapshot:
.ifdef WORLD_COORDINATE_SETS
        .res BSP_PLAYABLE_X2_STAGE_BYTES - WORLD_COORDINATE_BORROW_BYTES
WorldCoordinateCacheData:
        .res WORLD_COORDINATE_BORROW_BYTES
.else
        .res BSP_PLAYABLE_X2_STAGE_BYTES
.endif
.assert .bankbyte(BrushResidentWorldSnapshot) = $7E && .bankbyte(*-1) = $7E, lderror, "Opaque snapshot must fit in WRAM bank $7E"
.ifdef WORLD_COORDINATE_SETS
        ; The upper two ways remain usable even during a live snapshot.
        .res WORLD_COORDINATE_BORROW_BYTES
WorldCoordinateCacheEnd:
.assert WorldCoordinateCacheEnd-WorldCoordinateCacheData = WORLD_COORDINATE_CACHE_SLOTS * 32, error, "Contour payload size changed"
.endif
.endif

.ifdef PLAYABLE_RESIDENT_WORLD_X3
.segment "BSP_QUAKEC_FUNCTIONS"
.else
.segment "BSP_QUAKEC"
.endif
; On a snapshot request, service it and resume the stopped renderer.
; Otherwise return the normal lightmap request in A with carry clear.
; DMA6 and the WRAM port are owned by the foreground job throughout the copy.
ServiceBrushResidentWorldSnapshot:
        RW_assume a16i16
        lda     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_COMMAND
        cmp     #RESIDENT_WORLD_RESTORE
        beq     @Restore
        cmp     #RESIDENT_WORLD_SAVE
        beq     @Save
.ifdef PLAYABLE_WORLD_LIGHTMAP_STREAM
        lda     f:WorldLightmapStreamBank
.endif
        clc
        rtl
@Save:
.ifdef RESIDENT_SNAPSHOT_BORROW_E1M1
        lda     #RESIDENT_SAVED
        sta     f:resident_world_snapshot_held
        lda     active_render_scale
        cmp     #3
        beq     @E1M1SkipSpriteBorrow
        ldx     #RESIDENT_E1M1_BORROW_SPRITE_SLOTS * 8 - 8
@E1M1DropSpriteTags:
        stz     SpriteStreamWramTags,x
        txa
        sec
        sbc     #8
        tax
        bpl     @E1M1DropSpriteTags
        lda     SpriteStreamWramNext
        cmp     #RESIDENT_E1M1_BORROW_SPRITE_SLOTS * 8
        bcs     @E1M1SkipSpriteBorrow
        lda     #RESIDENT_E1M1_BORROW_SPRITE_SLOTS * 8
        sta     SpriteStreamWramNext
@E1M1SkipSpriteBorrow:
.endif
.ifdef RESIDENT_SNAPSHOT_BORROW_LIGHTMAP
        lda     #RESIDENT_SAVED
        sta     f:resident_world_snapshot_held
        lda     WorldLightmapCacheUsed
        ora     WorldLightmapActiveRegion
        beq     @SkipLightmapPurge
        lda     #0
        sta     f:WorldLightmapCacheIndex
        lda     #WORLD_LIGHTMAP_INDEX_BYTES - 2
        ldx     #.loword(WorldLightmapCacheIndex)
        ldy     #.loword(WorldLightmapCacheIndex) + 1
        phb
        mvn     #$7F, #$7F
        plb
        stz     WorldLightmapCacheUsed
        stz     WorldLightmapActiveRegion
  .ifdef PLAYABLE_LIGHTMAP_REGIONS
        ldx     #WORLD_LIGHTMAP_REGION_COUNT * 2 - 2
@ZeroLightmapRegions:
        stz     WorldLightmapRegionHead,x
        dex
        dex
        bpl     @ZeroLightmapRegions
  .endif
@SkipLightmapPurge:
.endif
.ifdef WORLD_LIGHTMAP_BORROW
        stz     WorldLightmapBorrowNext
.ifdef WORLD_COORDINATE_SETS
        ; Revoke both borrowed ways before DMA overwrites any payload.
        lda     #0
        ldx     #WORLD_COORDINATE_WAY_BYTES*2-2
@DropBorrowed:
        sta     f:WorldCoordinateCacheTags,x
        dex
        dex
        bpl     @DropBorrowed
.endif
.endif
.if .defined(PLAYABLE_RESIDENT_WORLD_X3) && .defined(PLAYABLE_MAP_ID)
        ldx     #.loword(AliasResidentWorldSaveResume)
        lda     active_render_scale
        cmp     #3
        bne     :+
        ldx     #.loword(F3_AliasResidentWorldSaveResume)
:
.else
        ldx     #.loword(AliasResidentWorldSaveResume)
.endif
        lda     #$8000
        bra     @Configure
@Restore:
.if .defined(PLAYABLE_RESIDENT_WORLD_X3) && .defined(PLAYABLE_MAP_ID)
        ldx     #.loword(BrushResidentWorldRestoreResume)
        lda     active_render_scale
        cmp     #3
        bne     :+
        ldx     #.loword(F3_BrushResidentWorldRestoreResume)
:
.else
        ldx     #.loword(BrushResidentWorldRestoreResume)
.endif
        lda     #$8080
@Configure:
        sta     DMAP6
        stz     A1T6L
        lda     #.loword(BrushResidentWorldSnapshot)
        sta     WMADDL
        RW      a8
        lda     #(.bankbyte(BrushResidentWorldSnapshot) & 1)
        sta     WMADDH
        lda     #$70
        sta     A1B6
.if .defined(PLAYABLE_RESIDENT_WORLD_X3) && .defined(PLAYABLE_MAP_ID)
        ldy     #BSP_PLAYABLE_X2_STAGE_BYTES / RESIDENT_WORLD_DMA_BYTES
        lda     active_render_scale
        cmp     #3
        bne     :+
        ldy     #BSP_PLAYABLE_X3_STAGE_BYTES / RESIDENT_WORLD_DMA_BYTES
:
.else
        ldy     #BSP_PLAYABLE_X2_STAGE_BYTES / RESIDENT_WORLD_DMA_BYTES
.endif
@WaitChunk:
        ; A 1 KiB DMA takes six scanlines. Keep input and video NMI enabled,
        ; and defer each chunk only in the band that could cross its boundary.
        lda     STAT78
        lda     SLHV
        lda     OPVCT
        pha
        lda     OPVCT
        and     #$01
        xba
        pla
        RW      a16
        cmp     #216
        bcc     @Copy
        cmp     #228
        bcs     @Copy
        RW      a8
        bra     @WaitChunk
@Copy:
        RW_forced a16i16
        lda     #RESIDENT_WORLD_DMA_BYTES
        sta     DAS6L
        RW      a8
        lda     #$40
        sta     MDMAEN
        dey
        bne     @WaitChunk
        RW      a16
        lda     #2
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_COMMAND
        stx     FX3_R15
        sec
        rtl
.ifdef RESIDENT_SNAPSHOT_BORROW_E1M1
ReleaseE1M1ResidentSnapshotLong:
        RW_assume a16i16
        phx
        phy
        lda     #0
        sta     f:resident_world_snapshot_held
        sta     f:WorldCoordinateCacheTags
        lda     #(WORLD_COORDINATE_CACHE_SLOTS * 4) - 2
        ldx     #.loword(WorldCoordinateCacheTags)
        ldy     #.loword(WorldCoordinateCacheTags) + 1
        phb
        mvn     #$7E, #$7E
        plb
        ply
        plx
        rtl
.endif
.popseg
