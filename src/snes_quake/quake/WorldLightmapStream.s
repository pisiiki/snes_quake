; The renderer waits for checked MSU samples in its existing 512-byte cache.
; Caller owns the renderer wait, and the GSU is stopped in RAM $70.
; Copy A bytes between WRAM at X and stopped FX3 RAM at $71:Y.
; Carry set restores to FX3. Carry clear retains newly checked bytes in WRAM.
.macro PLAYABLE_COPY_CHECKED_CACHE wram_bank
        RW_assume a16i16
        sta     DAS6L
        stx     WMADDL
        sty     A1T6L
        lda     #$8000
        bcc     :+
        ora     #$0080
:
        sta     DMAP6
        RW      a8
        lda     #(wram_bank - $7E)
        sta     WMADDH
        lda     #^GSU_DATA_BASE
        sta     A1B6
        lda     #$40
        sta     MDMAEN
        RW      a16
        rts
.endmacro

.ifdef PLAYABLE_WORLD_LIGHTMAP_STREAM
.import WorldLightmapStreamBank:far, WorldLightmapStreamAddress:far
.import WorldLightmapStreamWidth:far, WorldLightmapStreamHeight:far
.import WorldLightmapStreamResume:far, F3_WorldLightmapStreamResume:far
.import F3_WorldLightmapStreamBank:far, F3_WorldLightmapStreamAddress:far
.import F3_WorldLightmapStreamWidth:far, F3_WorldLightmapStreamHeight:far
.assert .bankbyte(WorldLightmapStreamResume) = $70, lderror, "World lightmap resume must stay in RAM"
.assert WorldLightmapStreamResume = F3_WorldLightmapStreamResume, lderror, "X2 and X3 lightmap resume must use the same address"
.assert WorldLightmapStreamBank = F3_WorldLightmapStreamBank, lderror, "Renderer world lightmap bank differs"
.assert WorldLightmapStreamAddress = F3_WorldLightmapStreamAddress, lderror, "Renderer world lightmap address differs"
.assert WorldLightmapStreamWidth = F3_WorldLightmapStreamWidth, lderror, "Renderer world lightmap width differs"
.assert WorldLightmapStreamHeight = F3_WorldLightmapStreamHeight, lderror, "Renderer world lightmap height differs"

.segment "LORAM"
WorldLightmapCount: .res 2
WorldLightmapSource: .res 2
; Keep downstream live state at the same offsets as packed-grid builds.
        .res 8
WorldLightmapUploads: .res 2

.if .defined(PLAYABLE_WORLD_COORDINATE_STREAM)
PLAYABLE_COORDINATE_CACHE = 1
.if (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID) .or ((PLAYABLE_MAP_ID = PLAYABLE_E1M4_MAP_ID) && .defined(PLAYABLE_WEAPON_OBJ))
; These maps' lightmap working sets leave room for more contour entries.
WORLD_COORDINATE_CACHE_SLOTS = 512
.elseif PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID
  .if .defined(PLAYABLE_LIGHTMAP_REGIONS) && .defined(PLAYABLE_RESIDENT_WORLD_SNAPSHOT)
; Two permanent ways and two in the tail of the released opaque snapshot.
WORLD_COORDINATE_SETS = 16
WORLD_COORDINATE_WAY_BYTES = WORLD_COORDINATE_SETS * 2
WORLD_COORDINATE_CACHE_SLOTS = WORLD_COORDINATE_SETS * 4
WORLD_COORDINATE_BORROW_BYTES = WORLD_COORDINATE_SETS * 2 * 32
  .else
WORLD_COORDINATE_CACHE_SLOTS = 32
  .endif
.else
WORLD_COORDINATE_CACHE_SLOTS = 256
.endif
.ifndef WORLD_COORDINATE_SETS
WORLD_COORDINATE_CACHE_BYTES = WORLD_COORDINATE_CACHE_SLOTS * (4 + 32)
.endif
.else
WORLD_COORDINATE_CACHE_BYTES = 0
.endif
.ifdef QC_KNIGHT_ROSTER
; In bank $7F the roster, expanded VM scratch and alias colormap shadow
; share the streamed lightmap arena.
WORLD_KNIGHT_RAM_BYTES = QC_GRUNT_COUNT*QC_ENTITY_STRIDE + SPRITE_STREAM_CACHE_BYTES + $0180
.else
WORLD_KNIGHT_RAM_BYTES = 0
.endif
; E1M2 trades the full per-face directory for a 2-way set-associative tagged
; index (256 sets x 2 ways = 512 slots). Each way is a nonzero WRAM pointer
; followed by the complete face number.
.if .defined(PLAYABLE_LIGHTMAP_REGIONS) && (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID)
WORLD_LIGHTMAP_SLOTS = 512
WORLD_LIGHTMAP_SETS = WORLD_LIGHTMAP_SLOTS / 2
.assert (WORLD_LIGHTMAP_SETS & (WORLD_LIGHTMAP_SETS-1)) = 0, error, "Lightmap set mask requires a power of two"
WORLD_LIGHTMAP_INDEX_BYTES = 8 * WORLD_LIGHTMAP_SETS
WorldLightmapFace: .res 2
WorldLightmapCacheVictim: .res 2
.ifdef PLAYABLE_RESIDENT_WORLD_SNAPSHOT
; The snapshot and the second lightmap directory are mutually exclusive.
; A zero cursor forbids reads until the directory has been cleared.
WORLD_LIGHTMAP_BORROW = 1
WorldLightmapBorrowNext: .res 2
.endif
.else
WORLD_LIGHTMAP_INDEX_BYTES = 2 * BSP_WORLD_FACE_COUNT
.endif
.if PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID
; Keep the stock mover and monster state beside the streamed cache.
WORLD_LIGHTMAP_CACHE_BYTES = $6200
.elseif PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID
; Moving start's 1.5 KiB SpriteStreamColormapShadow to bank $7E expands the
; bank $7F lightmap cache by $0600 bytes.
WORLD_LIGHTMAP_CACHE_BYTES = $B9F0 - WORLD_COORDINATE_CACHE_BYTES
.elseif PLAYABLE_MAP_ID = PLAYABLE_E1M3_MAP_ID
; Leave room in bank $7F for the shared axe and campaign weapon globals.
WORLD_LIGHTMAP_CACHE_BYTES = $9F00 - WORLD_COORDINATE_CACHE_BYTES
.elseif PLAYABLE_MAP_ID = PLAYABLE_E1M4_MAP_ID
  .ifdef PLAYABLE_WEAPON_OBJ
WORLD_LIGHTMAP_CACHE_BYTES = $9000 - WORLD_COORDINATE_CACHE_BYTES - WORLD_KNIGHT_RAM_BYTES
  .else
; Software weapons use the larger frame slots. Reserve the results cache in $7F.
WORLD_LIGHTMAP_CACHE_BYTES = $9000 - WORLD_COORDINATE_CACHE_BYTES - WORLD_KNIGHT_RAM_BYTES - $1900
  .endif
.else
; The 8-region FIFO cache shares bank $7F with actor edicts, VM globals,
; the packed 11 KiB sprite ring and the castle's multi-axis collision state.
; Moving SpriteStreamColormapShadow (3.5 KiB) to bank $7E and sizing the
; packed sprite ring to 11 KiB (-1 KiB vs 12 KiB) adds 4.5 KiB here,
; reserving 48 bytes for the lift and panel, their poses and collision state.
WORLD_LIGHTMAP_CACHE_BYTES = $C080 - $30 - QC_EDICT_BYTES - QC_GLOBAL_BYTES
.endif
WorldLightmapCacheKey: .res 2
WorldLightmapCacheUsed: .res 2
.if RENDERER_TELEMETRY
WorldLightmapCacheHits: .res 2
.endif
WorldLightmapCacheResets: .res 2
.ifdef PLAYABLE_LIGHTMAP_REGIONS
WORLD_LIGHTMAP_REGION_COUNT = 8
WORLD_LIGHTMAP_REGION_BYTES = WORLD_LIGHTMAP_CACHE_BYTES / WORLD_LIGHTMAP_REGION_COUNT
.assert WORLD_LIGHTMAP_REGION_BYTES >= GSU_LIGHTMAP_CACHE_BYTES + 4, error, "Region cannot hold the largest grid"
WorldLightmapActiveRegion: .res 2
WorldLightmapRegionHead: .res WORLD_LIGHTMAP_REGION_COUNT * 2
.endif

.if .defined(PLAYABLE_LIGHTMAP_REGIONS) && (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID)
.segment "PLAYABLE_STREAM_CACHE"
WorldLightmapCacheIndex: .res WORLD_LIGHTMAP_INDEX_BYTES
.assert .bankbyte(WorldLightmapCacheIndex) = $7E, lderror, "E1M2 lightmap index must stay in bank $7E"
.ifdef WORLD_LIGHTMAP_BORROW
WORLD_LIGHTMAP_DIRECTORY = $7E0000
WORLD_LIGHTMAP_BORROW_START = .loword(BrushResidentWorldSnapshot) + WORLD_LIGHTMAP_INDEX_BYTES
.ifdef WORLD_COORDINATE_SETS
WORLD_LIGHTMAP_BORROW_END = .loword(WorldCoordinateCacheData)
.else
WORLD_LIGHTMAP_BORROW_END = .loword(BrushResidentWorldSnapshot) + BSP_PLAYABLE_X2_STAGE_BYTES
.endif
.assert WORLD_LIGHTMAP_BORROW_END - WORLD_LIGHTMAP_BORROW_START >= GSU_LIGHTMAP_CACHE_BYTES + 2, lderror, "Borrowed lightmap space too small"
.assert WORLD_LIGHTMAP_BORROW_END < $8000, lderror, "Borrowed pointers must have bit 15 clear"
.assert .loword(WorldLightmapCacheIndex) >= $8000, lderror, "Primary directory must have bit 15 set"
.assert .loword(WorldLightmapCacheData) >= $8000, lderror, "Primary pointers must have bit 15 set"
.else
WORLD_LIGHTMAP_DIRECTORY = WorldLightmapCacheIndex
.endif
.segment "WORLD_LIGHTMAP_CACHE"
  .ifdef PLAYABLE_SPRITE_STREAM
; Place E1M2's 11 KiB sprite ring immediately before WorldLightmapCacheData so
; Flat mode (which streams zero lightmaps) can expand the ring contiguously to
; 23.1 KiB without moving IntermissionOverlay's first-8 KiB reservation.
SPRITE_WRAM_BYTES = $2C00
SpriteStreamWramData: .res SPRITE_WRAM_BYTES
.assert .bankbyte(SpriteStreamWramData) = $7F && .bankbyte(*-1) = $7F, lderror, "Sprite cache data must fit in bank $7F"
  .endif
WorldLightmapCacheData: .res WORLD_LIGHTMAP_CACHE_BYTES
  .ifdef PLAYABLE_SPRITE_STREAM
.assert WorldLightmapCacheData = SpriteStreamWramData + SPRITE_WRAM_BYTES, lderror, "E1M2 Flat sprite ring requires contiguous lightmap arena"
  .endif
.else
.segment "WORLD_LIGHTMAP_CACHE"
WorldLightmapCacheIndex: .res WORLD_LIGHTMAP_INDEX_BYTES
WorldLightmapCacheData: .res WORLD_LIGHTMAP_CACHE_BYTES
.assert .bankbyte(WorldLightmapCacheIndex) = $7F, lderror, "World lightmap index must be in WRAM"
.endif
WorldLightmapCacheEnd:
.assert .loword(WorldLightmapCacheData) <> 0, lderror, "World lightmap index uses zero for missing entries"
.assert .bankbyte(WorldLightmapCacheEnd-1) = $7F, lderror, "World lightmap cache exceeds WRAM bank"

.segment "RODATA"
WorldLightmapSizeTable:
        WORLD_LIGHTMAP_CHUNK_SIZES
WorldLightmapBaseTable:
        WORLD_LIGHTMAP_CHUNK_BASES
.ifdef PLAYABLE_LIGHTMAP_REGIONS
WorldLightmapRegionBase:
        .repeat WORLD_LIGHTMAP_REGION_COUNT, I
        .word   I * WORLD_LIGHTMAP_REGION_BYTES
        .endrepeat
WorldLightmapRegionLimit:
        .repeat WORLD_LIGHTMAP_REGION_COUNT, I
        .word   (I + 1) * WORLD_LIGHTMAP_REGION_BYTES + 1
        .endrepeat
.endif

.segment "CODE"
.macro WORLD_LIGHTMAP_LOOKUP miss
        lda     f:GSU_DATA_BASE+GSU_RENDER_SOURCE_INDEX_OFFSET
        cmp     #BSP_WORLD_FACE_COUNT
.ifdef WORLD_LIGHTMAP_BORROW
        bcc     :+
        jmp     WorldLightmapBadRequest
:
.else
        bcs     WorldLightmapBadRequest
.endif
.ifdef WORLD_LIGHTMAP_SLOTS
        tay                             ; Publish the key only on a miss.
.ifdef WORLD_LIGHTMAP_BORROW
        ; Both two-way directories use absolute offsets within bank $7E.
        ; Face bit 8 spreads consecutive groups across the two arenas.
        and     #(2*WORLD_LIGHTMAP_SETS-1)
        asl
        asl
        asl                             ; C clear.
        bit     #WORLD_LIGHTMAP_INDEX_BYTES
        beq     :+
        ldx     WorldLightmapBorrowNext
        bne     @BorrowReady
        jmp     miss
@BorrowReady:
        adc     #.loword(BrushResidentWorldSnapshot)-WORLD_LIGHTMAP_INDEX_BYTES
        bra     :++
:       adc     #.loword(WorldLightmapCacheIndex)
:
.else
        and     #(WORLD_LIGHTMAP_SETS-1)
        asl
        asl
        asl
.endif
        tax
        tya
        cmp     f:WORLD_LIGHTMAP_DIRECTORY+2,x
        beq     :+
        cmp     f:WORLD_LIGHTMAP_DIRECTORY+6,x
        bne     miss
        lda     f:WORLD_LIGHTMAP_DIRECTORY+4,x
        beq     miss
        bra     :++
:       lda     f:WORLD_LIGHTMAP_DIRECTORY,x
        beq     miss
:
.else
        asl
        tax
        lda     f:WorldLightmapCacheIndex,x
        beq     miss
.endif
.endmacro

; The world directory is immutable for the lifetime of the map. The stopped
; shader's source-face index identifies its grid, independently of packet order.
; BootVector clears WRAM on every module load. A live restart of the same map
; can reuse checked bytes from that same archive.
WorldLightmapStreamFill:
        RW_assume a16i16
        WORLD_LIGHTMAP_LOOKUP WorldLightmapRestoreMiss
WorldLightmapRestoreHit:
        tax
.ifdef WORLD_LIGHTMAP_BORROW
        bmi     :+
        lda     f:$7E0000,x
        inx
        inx
        ldy     #GSU_LIGHTMAP_CACHE_OFFSET
        sec
        jsr     PlayableCopyCheckedCache7e
        bra     @Hit
:
.endif
        lda     f:$7F0000,x             ; Entry header is the decoded byte count.
        inx
        inx
        ldy     #GSU_LIGHTMAP_CACHE_OFFSET
.ifndef WORLD_LIGHTMAP_BORROW
        cmp     #16
        bcc     @Short
.endif
        sec
        jsr     WorldCopyCheckedCache
.ifndef WORLD_LIGHTMAP_BORROW
        bra     @Hit
@Short:
        dec
        phb
        mvn     #$7F, #$71
        plb
.endif
@Hit:
.if RENDERER_TELEMETRY
        inc     WorldLightmapCacheHits
.endif
WorldLightmapCacheHit:
        rts

.if .defined(PLAYABLE_COORDINATE_COOP) && ((PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID) .or (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID) .or (PLAYABLE_MAP_ID = PLAYABLE_E1M3_MAP_ID) .or (PLAYABLE_MAP_ID = PLAYABLE_E1M4_MAP_ID))
PLAYABLE_LIGHTMAP_COOP = 1
.endif
.if .defined(PLAYABLE_LIGHTMAP_COOP) && (PLAYABLE_MAP_ID = PLAYABLE_E1M4_MAP_ID)
PLAYABLE_LIGHTMAP_HIT_COOP = 1
; Gameplay can refill a cache hit without starting a synchronous archive read.
; Leave the stopped request for the normal join if the decoded grid is absent.
WorldLightmapTryCached:
        RW_assume a16i16
        WORLD_LIGHTMAP_LOOKUP @Miss
        jsr     WorldLightmapRestoreHit
        sec
        rts
@Miss:
        clc
        rts
.endif

WorldLightmapBadRequest:
        RW_forced a8i16
        lda     #10
        jmp     PlayableArchiveFatal

WorldLightmapRestoreMiss:
        RW_assume a16i16
.ifdef WORLD_LIGHTMAP_SLOTS
        sty     WorldLightmapFace
.endif
        stx     WorldLightmapCacheKey
        lda     f:WorldLightmapStreamBank
        sec
        sbc     #WORLD_LIGHTMAP_REQUEST_TAG + WORLD_LIGHTMAP_FIRST_BANK
        cmp     #WORLD_LIGHTMAP_CHUNK_COUNT
        bcs     WorldLightmapBadRequest
        asl
        tay                             ; Two-byte chunk-size table index.
        lda     f:WorldLightmapStreamWidth
        beq     WorldLightmapBadRequest
        cmp     #$0100
        bcs     WorldLightmapBadRequest
        RW      a8
        sta     a:.loword(WRMPYA)
        RW      a16
        lda     f:WorldLightmapStreamHeight
        beq     WorldLightmapBadRequest
        cmp     #$0100
        bcs     WorldLightmapBadRequest
        RW      a8
        sta     a:.loword(WRMPYB)
        ; Check the bank-local address during the eight multiply cycles.
        RW      a16
        lda     f:WorldLightmapStreamAddress
        bpl     WorldLightmapBadRequest
        and     #$7fff
        sta     WorldLightmapSource
        lda     a:.loword(RDMPYL)
        cmp     #GSU_LIGHTMAP_CACHE_BYTES + 1
        bcs     WorldLightmapBadRequest
        sta     WorldLightmapCount
        ; Canonical offsets name groups of four samples packed in three
        ; bytes. Divide in parallel with checking the original bank extent.
        lda     WorldLightmapSource
        sta     a:.loword(WRDIVL)
        RW      a8
        lda     #3
        sta     a:.loword(WRDIVB)
        RW      a16
        lda     WorldLightmapCount
        asl                             ; Count <= 512 so C clear.
        adc     WorldLightmapCount
        adc     #3
        lsr
        lsr
        ; A = ceil(6 * sample_count / 8).
        clc
        adc     WorldLightmapSource
        tyx
        cmp     f:WorldLightmapSizeTable,x
        bcc     @Bounded
        bne     @Invalid
@Bounded:
        lda     a:.loword(RDMPYL)         ; Packed starts must be group aligned.
        beq     :+
@Invalid:
        jmp     WorldLightmapBadRequest
:
        txa
        asl
        tax
        lda     a:.loword(RDDIVL)
        asl
        asl                             ; <= 43688, C clear.
        adc     f:WorldLightmapBaseTable,x
        sta     playable_archive_seek
        lda     f:WorldLightmapBaseTable+2,x
        adc     #0
        ; Apply pairing to the full 32-bit source (including half the
        ; header). Expanded samples can span more than 64 KiB of pairs.
        asl     playable_archive_seek
        rol
        sta     playable_archive_seek+2
        RW      a8
        lda     playable_archive_busy
        beq     :+
        lda     #5
        jmp     PlayableArchiveFatal
:
        inc     playable_archive_busy
        jsr     PlayableEnsureArchive
        jsr     PlayableSeekArchive
        phd
        pea     $2000
        pld
WorldLightmapReadByte:
        ; Read complete blocks first. Save the exact tail count on the
        ; stack while DBR points at the stopped GSU's sample cache.
        phb
        lda     #^GSU_DATA_BASE
        pha
        plb
        ldx     #GSU_LIGHTMAP_CACHE_OFFSET
        RW      a16
        lda     f:WorldLightmapCount
        pha
        lsr
        lsr
        lsr
        tay
        RW      a8
        beq     @Tail
        ; Only complementary bytes add to zero with C=1, preserving C.
        ; The GSU is stopped. Nothing is published until all pairs pass.
@Block:
        sec
        .repeat 8, I
        lda     z:$01
        sta     a:I,x
        adc     z:$01
        bne     @BadBlock
        .endrepeat
        RW      a16
        txa
        adc     #7                      ; Last checked pair left C set.
        tax
        RW      a8
        dey
        bne     @Block
@Tail:
        RW      a16
        pla
        and     #7
        tay
        RW      a8
        beq     @Done
        sec
@Byte:
        lda     z:$01
        sta     a:0,x
        adc     z:$01
        bne     @Bad
        inx
        dey
        bne     @Byte
@Done:
        plb
        pld
        stz     playable_archive_busy
        RW_forced a16i16
        inc     WorldLightmapUploads
        jsr     WorldLightmapRemember
        rts
@BadBlock:
        RW_assume a8i16
        ply
@Bad:
        plb
        pld
WorldLightmapBadPair:
        RW_assume a8i16
        lda     #3
        jmp     PlayableArchiveFatal

WorldCopyCheckedCache:
        PLAYABLE_COPY_CHECKED_CACHE $7F

; Publish the index entry only after the checked grid has been copied in full.
; Every entry begins with its decoded byte count. In region mode the
; index byte offset follows the sample bytes, leaving the hit path unchanged.
WorldLightmapRemember:
        RW_assume a16i16
.ifdef WORLD_LIGHTMAP_BORROW
        lda     WorldLightmapFace
        bit     #WORLD_LIGHTMAP_SETS
        beq     :+
        jsr     WorldLightmapBorrow
        bcc     @Uncached
        pha
        jmp     @ChooseSlot
@Uncached:
        rts
:
.endif
        lda     WorldLightmapCacheUsed
        clc
        adc     WorldLightmapCount
.ifdef PLAYABLE_LIGHTMAP_REGIONS
        adc     #4
        ldx     WorldLightmapActiveRegion
        cmp     f:WorldLightmapRegionLimit,x
        bcc     @Append

        ; Advance one slot in the 8-region FIFO ring so 7/8 of the cache stays live.
        lda     WorldLightmapCacheUsed
        sta     WorldLightmapRegionHead,x
        txa
        inc
        inc
        and     #(WORLD_LIGHTMAP_REGION_COUNT * 2 - 2)
        tax
        stx     WorldLightmapActiveRegion
        lda     WorldLightmapRegionHead,x
        clc
        adc     #.loword(WorldLightmapCacheData)
        sta     WorldLightmapSource
        lda     f:WorldLightmapRegionBase,x
        sta     WorldLightmapCacheUsed
        clc
        adc     #.loword(WorldLightmapCacheData)
        tax
@PurgeRegion:
        cpx     WorldLightmapSource
        bcs     @RegionReady
.ifdef WORLD_LIGHTMAP_SLOTS
        txy                             ; This entry owns its slot only while the pointer matches.
.endif
        txa
        clc
        adc     f:$7F0000,x              ; Skip decoded byte count and samples.
        adc     #2
        tax
.ifdef WORLD_LIGHTMAP_SLOTS
        phx
        lda     f:$7F0000,x
        tax
        tya
        cmp     f:WORLD_LIGHTMAP_DIRECTORY,x
        bne     :+                      ; Leave a newer colliding entry intact.
        lda     #0
        sta     f:WORLD_LIGHTMAP_DIRECTORY,x
:       plx
.else
        txy
        lda     f:$7F0000,x              ; Doubled face index stored at the end.
        tax
        lda     #0
        sta     f:WorldLightmapCacheIndex,x
        tyx
.endif
        inx
        inx
        bra     @PurgeRegion
@RegionReady:
.else
        adc     #2
        cmp     #WORLD_LIGHTMAP_CACHE_BYTES + 1
        bcc     @Append
        lda     #0
        sta     f:WorldLightmapCacheIndex
        lda     #WORLD_LIGHTMAP_INDEX_BYTES - 2
        ldx     #.loword(WorldLightmapCacheIndex)
        ldy     #.loword(WorldLightmapCacheIndex) + 1
        phb
        mvn     #$7F, #$7F
        plb
        stz     WorldLightmapCacheUsed
.endif
        inc     WorldLightmapCacheResets
@Append:
        ldx     WorldLightmapCacheUsed
        lda     WorldLightmapCount
        sta     f:WorldLightmapCacheData,x
        txa
        clc
        adc     #.loword(WorldLightmapCacheData)
        pha
        tay
        iny
        iny
        lda     WorldLightmapCount
        cmp     #16
        bcc     @CopyShort
        tyx
        ldy     #GSU_LIGHTMAP_CACHE_OFFSET
        clc
        jsr     WorldCopyCheckedCache
        lda     WorldLightmapCacheUsed
        clc
        adc     WorldLightmapCount
        adc     #2
        bra     @Copied
@CopyShort:
        ldx     #GSU_LIGHTMAP_CACHE_OFFSET
        dec
        phb
        mvn     #$71, #$7F
        plb
        tya
        sec
        sbc     #.loword(WorldLightmapCacheData)
@Copied:
.ifdef PLAYABLE_LIGHTMAP_REGIONS
        tay
  .ifdef WORLD_LIGHTMAP_SLOTS
@ChooseSlot:
        ldx     WorldLightmapCacheKey
        lda     f:WORLD_LIGHTMAP_DIRECTORY,x
        beq     @SlotChosen
        lda     f:WORLD_LIGHTMAP_DIRECTORY+4,x
        beq     @UseWay1
        lda     WorldLightmapCacheVictim
        eor     #4
        sta     WorldLightmapCacheVictim
        beq     @SlotChosen
@UseWay1:
        txa
        clc
        adc     #4
        sta     WorldLightmapCacheKey
@SlotChosen:
    .ifdef WORLD_LIGHTMAP_BORROW
        ; Only the primary FIFO stores a trailing slot for region eviction.
        lda     WorldLightmapCacheKey
        bpl     @Publish
    .endif
  .endif
        tyx
        lda     WorldLightmapCacheKey
        sta     f:WorldLightmapCacheData,x
        inx
        inx
        stx     WorldLightmapCacheUsed
.else
        sta     WorldLightmapCacheUsed
.endif
@Publish:
        pla
        ldx     WorldLightmapCacheKey
.ifdef WORLD_LIGHTMAP_SLOTS
        tay
        lda     WorldLightmapFace
        sta     f:WORLD_LIGHTMAP_DIRECTORY+2,x
        tya
        sta     f:WORLD_LIGHTMAP_DIRECTORY,x
.else
        sta     f:WorldLightmapCacheIndex,x
.endif
        rts
.ifdef WORLD_LIGHTMAP_BORROW
; A save discards the directory before writing the opaque page. Start a
; fresh pass only once the renderer releases it. X3 never owns a snapshot.
WorldLightmapBorrow:
        RW_assume a16i16
        ldx     WorldLightmapBorrowNext
        bne     @Space
.ifndef PLAYABLE_RESIDENT_WORLD_X3
        lda     active_render_scale
        cmp     #2
        bne     @Begin
.endif
        lda     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
        bit     #RESIDENT_SAVED
        beq     @Begin
        clc
        rts
@Space:
        txa
        clc
        adc     WorldLightmapCount
        cmp     #WORLD_LIGHTMAP_BORROW_END-1
        bcc     @Copy
@Begin:
        jsl     WorldLightmapBorrowBegin
@Copy:
        phx
        lda     WorldLightmapCount
        sta     f:$7E0000,x
        inx
        inx
        ldy     #GSU_LIGHTMAP_CACHE_OFFSET
        clc
        jsr     PlayableCopyCheckedCache7e
        txa
        clc
        adc     WorldLightmapCount
        sta     WorldLightmapBorrowNext
        pla
        sec
        rts

.pushseg
.segment "BSP_QUAKEC_BYTECODE"
WorldLightmapBorrowBegin:
        RW_assume a16i16
        lda     #.loword(BrushResidentWorldSnapshot)
        sta     a:WMADDL
        lda     #.loword(WorldLightmapZeroByte)
        sta     a:A1T6L
        lda     #WORLD_LIGHTMAP_INDEX_BYTES
        sta     a:DAS6L
        lda     #$8008                  ; Fixed source CPU -> WMDATA ($2180).
        sta     a:DMAP6
        RW      a8
        stz     a:WMADDH
        lda     #^WorldLightmapZeroByte
        sta     a:A1B6
        lda     #$40
        sta     a:MDMAEN
        RW      a16
        ; A disabled directory skipped the lookup, so rebuild its key.
        lda     WorldLightmapFace
        and     #(WORLD_LIGHTMAP_SETS-1)
        asl
        asl
        asl
        adc     #.loword(BrushResidentWorldSnapshot)
        sta     WorldLightmapCacheKey
        ldx     #WORLD_LIGHTMAP_BORROW_START
        rtl
WorldLightmapZeroByte:
        .byte   0
        .align  2
.popseg
.endif
.endif
