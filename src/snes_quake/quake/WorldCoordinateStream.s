; One world face's packed S/T contour is consumed before clipping uses buffer B.
.ifdef PLAYABLE_WORLD_COORDINATE_STREAM
.import WorldCoordinateStreamIndex:far, WorldCoordinateStreamCount:far
.import WorldCoordinateStreamBuffer:far, WorldCoordinateStreamRequest:far
.import WorldCoordinateStreamResume:far, F3_WorldCoordinateStreamResume:far
.import F3_WorldCoordinateStreamBuffer:far
.assert WorldCoordinateStreamBuffer = F3_WorldCoordinateStreamBuffer, lderror, "X2 and X3 coordinate scratch differ"
.assert .bankbyte(WorldCoordinateStreamResume) = $70, lderror, "World coordinate resume must stay in RAM"
.assert WorldCoordinateStreamResume = F3_WorldCoordinateStreamResume, lderror, "X2 and X3 coordinate resume must use the same address"
.assert .bankbyte(WorldCoordinateStreamBuffer) = ^GSU_DATA_BASE, lderror, "World coordinate cache DMA requires bank $71"

.if (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID)
.if PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID
PLAYABLE_COORDINATE_CACHE = 1
; E1M1's ROM contours leave a smaller checked WRAM working set.
WORLD_COORDINATE_CACHE_SLOTS = 256
WORLD_COORDINATE_CACHE_BYTES = WORLD_COORDINATE_CACHE_SLOTS * (4 + 32)
.endif
WORLD_COORDINATE_CACHE_BANK = $7E
.segment "CODE"
PlayableCopyCheckedCache7e:
        PLAYABLE_COPY_CHECKED_CACHE $7E
WorldCoordinateCopyCheckedCache = PlayableCopyCheckedCache7e
.elseif .defined(PLAYABLE_COORDINATE_CACHE)
WORLD_COORDINATE_CACHE_BANK = $7F
WorldCoordinateCopyCheckedCache = WorldCopyCheckedCache
  .if .defined(PLAYABLE_SPRITE_STREAM) && (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID)
.segment "CODE"
PlayableCopyCheckedCache7e:
        PLAYABLE_COPY_CHECKED_CACHE $7E
  .endif
.endif

.ifdef PLAYABLE_COORDINATE_CACHE
.segment "LORAM"
WorldCoordinateCacheKey: .res 2
WorldCoordinateCacheSlot: .res 2
.if RENDERER_TELEMETRY
WorldCoordinateCacheHits: .res 2
.endif
.ifdef WORLD_COORDINATE_SETS
WorldCoordinateVictim: .res WORLD_COORDINATE_WAY_BYTES
.endif

.if WORLD_COORDINATE_CACHE_BANK = $7E
.segment "PLAYABLE_STREAM_CACHE"
.else
.segment "WORLD_LIGHTMAP_CACHE"
.endif
.ifdef WORLD_COORDINATE_SETS
; The payload straddles the opaque snapshot boundary in HIRAM.
WorldCoordinateCacheTags: .res WORLD_COORDINATE_CACHE_SLOTS * 2
.assert WORLD_COORDINATE_SETS = 16, error, "Packed contour tag requires four implicit key bits"
.else
WorldCoordinateCacheTags: .res WORLD_COORDINATE_CACHE_SLOTS * 4
WorldCoordinateCacheData: .res WORLD_COORDINATE_CACHE_SLOTS * 32
WorldCoordinateCacheEnd:
.assert WorldCoordinateCacheEnd-WorldCoordinateCacheTags = WORLD_COORDINATE_CACHE_BYTES, error, "Coordinate cache size changed"
.endif
.assert .bankbyte(WorldCoordinateCacheTags) = WORLD_COORDINATE_CACHE_BANK, lderror, "Coordinate cache starts outside its WRAM bank"
.assert .bankbyte(WorldCoordinateCacheEnd-1) = WORLD_COORDINATE_CACHE_BANK, lderror, "Coordinate cache crosses its WRAM bank"
.endif

.segment "RODATA"
WorldCoordinateSizeTable:
        WORLD_COORDINATE_CHUNKS
WorldCoordinateSeekTable:
        WORLD_COORDINATE_SEEKS

.segment "CODE"
WorldCoordinateStreamFill:
        RW_assume a16i16
        lda     f:WorldCoordinateStreamCount
        beq     WorldCoordinateBadRequest
        cmp     #BSP_WORLD_MAX_FACE_VERTICES+1
        bcc     WorldCoordinateValidCount
WorldCoordinateBadRequest:
        RW_forced a8i16
        lda     #8
        jmp     PlayableArchiveFatal
WorldCoordinateValidCount:
        RW_forced a16i16
        asl
        asl
        sta     playable_copy_remaining
.ifdef PLAYABLE_COORDINATE_CACHE
        jsr     WorldCoordinateRestoreCached
        bcc     :+
WorldCoordinateCacheHit:
        rts
:
.endif
        lda     f:WorldCoordinateStreamIndex
        xba
        and     #$00e0
        .repeat 4
        lsr
        .endrepeat
        tax
        cpx     #2*WORLD_COORDINATE_CHUNK_COUNT
        bcs     WorldCoordinateBadRequest
        lda     f:WorldCoordinateStreamIndex
        and     #$1fff
        asl
        asl
        pha
        clc
        adc     playable_copy_remaining
        cmp     f:WorldCoordinateSizeTable,x
        bcc     @Seek
        bne     WorldCoordinateBadRequest
@Seek:
        txa
        asl
        tax
        pla
        asl
        clc
        adc     f:WorldCoordinateSeekTable,x
        sta     playable_archive_seek
        lda     f:WorldCoordinateSeekTable+2,x
        adc     #0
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
        ldx     #0
        ; Use DP=$2000 for MSU-1 data port and DBR=^WorldCoordinateStreamBuffer
        ; so each checked byte uses 14 cycles (with Carry kept set by ADC).
        phy
        phd
        pea     $2000
        pld
        cld
        RW      a16
        lda     a:playable_copy_remaining
        lsr
        lsr
        tay
        RW      a8
        phb
        lda     #^WorldCoordinateStreamBuffer
        pha
        plb
        sec
@Copy:
        ; Each contour vertex is four bytes, so count down vertices in Y.
        .repeat 4
        lda     z:$01
        sta     a:.loword(WorldCoordinateStreamBuffer),x
        adc     z:$01
        bne     @BadPair
        inx
        .endrepeat
        dey
        bne     @Copy
        plb
        pld
        ply
        stz     playable_archive_busy
        RW      a16
.ifdef PLAYABLE_COORDINATE_CACHE
        jsr     WorldCoordinateRemember
.endif
        rts
@BadPair:
        plb
        pld
        ply
        RW_forced a8i16
        lda     #3
        jmp     PlayableArchiveFatal

.ifdef PLAYABLE_COORDINATE_CACHE
; The map's boot clears WRAM, so zero is an invalid key. Publish only after
; all MSU pairs pass validation. Both first index and length must match.
WorldCoordinateRestoreCached:
        RW_assume a16i16
        ldx     #$FFFF
        stx     WorldCoordinateCacheSlot
        cmp     #33
.ifdef WORLD_COORDINATE_SETS
        bcc     :+
        clc
        rts
:
        ; Set = key[3:0] XOR key[11:8]. The tag retains key[15:4],
        ; so the set recovers the omitted nibble. A count of 1..8
        ; distinguishes lengths and keeps zero reserved for empty.
        lda     f:WorldCoordinateStreamIndex
        inc
        sta     WorldCoordinateCacheKey
        xba
        eor     WorldCoordinateCacheKey
        and     #WORLD_COORDINATE_SETS-1
        asl
        tax
        lda     WorldCoordinateCacheKey
        and     #$fff0
        ora     f:WorldCoordinateStreamCount
        sta     WorldCoordinateCacheKey
        cmp     f:WorldCoordinateCacheTags,x
        beq     @Way0
        cmp     f:WorldCoordinateCacheTags+WORLD_COORDINATE_WAY_BYTES,x
        beq     @Way1
        cmp     f:WorldCoordinateCacheTags+WORLD_COORDINATE_WAY_BYTES*2,x
        beq     @Way2
        cmp     f:WorldCoordinateCacheTags+WORLD_COORDINATE_WAY_BYTES*3,x
        bne     @Choose
        txa
        ora     #WORLD_COORDINATE_WAY_BYTES*3
        bra     @Found
@Way2:
        txa
        ora     #WORLD_COORDINATE_WAY_BYTES*2
        bra     @Found
@Way1:
        txa
        ora     #WORLD_COORDINATE_WAY_BYTES
        bra     @Found
@Way0:
        txa
@Found:
        asl                             ; Keep slot = four times ordinal.
        tax
        stx     WorldCoordinateCacheSlot
.else
        bcs     @Miss
.if .defined(PLAYABLE_RESIDENT_WORLD_SNAPSHOT) && .defined(PLAYABLE_MAP_ID) && (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID)
        lda     f:resident_world_snapshot_held
        bne     @Miss
.endif
        lda     f:WorldCoordinateStreamIndex
        inc
        sta     WorldCoordinateCacheKey
.if WORLD_COORDINATE_CACHE_SLOTS = 512
        ; Fold the upper seven bits into the low nine without aliasing
        ; slot bit 8 to bit 0 as a widened byte swap would.
        lsr
        xba
        and     #$007F
.else
        xba
.endif
        eor     WorldCoordinateCacheKey
        and     #WORLD_COORDINATE_CACHE_SLOTS-1
        asl
        asl
        tax
        stx     WorldCoordinateCacheSlot
        lda     f:WorldCoordinateCacheTags,x
        cmp     WorldCoordinateCacheKey
        bne     @Miss
        lda     f:WorldCoordinateCacheTags+2,x
        cmp     playable_copy_remaining
        bne     @Miss
.endif
        jsr     WorldCoordinateCachePointer
        tax
        lda     playable_copy_remaining
        cmp     #16
        bcc     @Short
        ldy     #.loword(WorldCoordinateStreamBuffer)
        sec
        jsr     WorldCoordinateCopyCheckedCache
        bra     @Hit
@Short:
        ldy     #.loword(WorldCoordinateStreamBuffer)
        dec
        phb
        mvn     #WORLD_COORDINATE_CACHE_BANK, #$71
        plb
@Hit:
.if RENDERER_TELEMETRY
        inc     WorldCoordinateCacheHits
.endif
        sec
        rts
.ifdef WORLD_COORDINATE_SETS
@Choose:
        ; FIFO within each set. The lightmap cursor is nonzero only
        ; after the renderer releases the snapshot and until the next save.
        lda     WorldCoordinateVictim,x
        clc
        adc     #WORLD_COORDINATE_WAY_BYTES
        and     #WORLD_COORDINATE_WAY_BYTES*3
        ldy     WorldLightmapBorrowNext
        bne     :+
        ora     #WORLD_COORDINATE_WAY_BYTES*2
:
        sta     WorldCoordinateVictim,x
        txa
        ora     WorldCoordinateVictim,x
        asl
        sta     WorldCoordinateCacheSlot
.endif
@Miss:
        clc
        rts

WorldCoordinateRemember:
        RW_assume a16i16
.if .defined(PLAYABLE_RESIDENT_WORLD_SNAPSHOT) && .defined(PLAYABLE_MAP_ID) && (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID)
        lda     f:resident_world_snapshot_held
        bne     @Done
.endif
        ldx     WorldCoordinateCacheSlot
        bmi     @Done
        jsr     WorldCoordinateCachePointer
        tay
        lda     playable_copy_remaining
        cmp     #16
        bcc     @Short
        tyx
        ldy     #.loword(WorldCoordinateStreamBuffer)
        clc
        jsr     WorldCoordinateCopyCheckedCache
        bra     @Publish
@Short:
        ldx     #.loword(WorldCoordinateStreamBuffer)
        dec
        phb
        mvn     #$71, #WORLD_COORDINATE_CACHE_BANK
        plb
@Publish:
.ifdef WORLD_COORDINATE_SETS
        lda     WorldCoordinateCacheSlot
        lsr
        tax
.else
        ldx     WorldCoordinateCacheSlot
        lda     playable_copy_remaining
        sta     f:WorldCoordinateCacheTags+2,x
.endif
        lda     WorldCoordinateCacheKey
        sta     f:WorldCoordinateCacheTags,x
@Done:
        rts

WorldCoordinateCachePointer:
        RW_assume a16i16
        txa
        asl
        asl
        asl
        clc
        adc     #.loword(WorldCoordinateCacheData)
        rts
.endif
.endif

.ifdef PLAYABLE_MAP_ID
  .if .defined(PLAYABLE_WORLD_LIGHTMAP_STREAM) && .defined(PLAYABLE_WORLD_COORDINATE_STREAM) && .defined(WORLD_LIGHTMAP_SLOTS) && .defined(WORLD_COORDINATE_SETS)
    .if PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID
PLAYABLE_WORLD_STREAM_PREFETCH = 1
    .endif
  .endif
.endif
