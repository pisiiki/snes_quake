; Parallel 65816 stream prefetcher for X2 world lightmaps, contours, and alias sprites.
; Runs during idle GSU wait windows in FastROM (BSP_CPU_WORLD_PREFETCH),
; snapshotting upcoming BRUSH_TOKENS and trailing alias poses when the GSU is
; stopped and streaming missing MSU-1 lightmaps/contours/sprites directly into
; WRAM caches without touching GSU RAM ($70/$71).

.ifdef PLAYABLE_WORLD_STREAM_PREFETCH

.assert BSP_WORLD_LIGHTMAP_DIRECTORY_RECORD_BYTES = 6, error, "WorldStreamPrefetch expects 6-byte lightmap directory records"
.assert .loword(BSP_ROM_LOAD_BSP_WORLD_LIGHTMAP_DIRECTORY) + BSP_WORLD_LIGHTMAP_DIRECTORY_BYTES <= $10000, lderror, "Lightmap directory crosses FastROM bank"
.assert .loword(BSP_ROM_LOAD_BSP_WORLD_FACES) + BSP_WORLD_FACE_COUNT * 6 <= $10000, lderror, "World face table crosses FastROM bank"
.assert WORLD_LIGHTMAP_SLOTS = 512, error, "WorldStreamPrefetch expects 2-way 512-slot lightmap directory"
.assert WORLD_COORDINATE_SETS = 16, error, "WorldStreamPrefetch expects 16-set coordinate cache"

WORLD_PREFETCH_MAX_TOKENS = 46
WORLD_PREFETCH_SLIDE_BYTES = 48
WORLD_PREFETCH_WC_AHEAD_BORROW_OPEN = 20
WORLD_PREFETCH_WC_AHEAD_BORROW_CLOSED = 8
WORLD_PREFETCH_MAX_ALIASES = 4
WORLD_PREFETCH_MAX_STREAMED_ALIASES = 10
WORLD_PREFETCH_ALIAS_TAG = $2000

.ifdef PLAYABLE_SPRITE_WRAM_RING
  .ifdef PLAYABLE_SPRITE_WRAM_BANK7F
    .ifdef CASTLE_POSE_DIRECTORY_BANK
WORLD_PREFETCH_ENABLE_ALIAS = 1
WORLD_PREFETCH_BASE_SPRITE_DIR = (((BSP_ALIAS_SPRITE_DIRECTORY_BANK) < $40) * ($800000 + (BSP_ALIAS_SPRITE_DIRECTORY_BANK)*$10000 + (BSP_ALIAS_SPRITE_DIRECTORY_ADDRESS)) + ((BSP_ALIAS_SPRITE_DIRECTORY_BANK) >= $40) * ((BSP_ALIAS_SPRITE_DIRECTORY_BANK)*$10000 + (BSP_ALIAS_SPRITE_DIRECTORY_ADDRESS)))
WORLD_PREFETCH_CASTLE_POSE_DIR = (((CASTLE_POSE_DIRECTORY_BANK) < $40) * ($800000 + (CASTLE_POSE_DIRECTORY_BANK)*$10000 + (CASTLE_POSE_DIRECTORY_ADDRESS)) + ((CASTLE_POSE_DIRECTORY_BANK) >= $40) * ((CASTLE_POSE_DIRECTORY_BANK)*$10000 + (CASTLE_POSE_DIRECTORY_ADDRESS)))
    .endif
  .endif
.endif

.segment "PLAYABLE_STREAM_CACHE"
; Keep the 46-token sliding snapshot (92B) at the tail of bank $7E ($7EFFA4..$7EFFFF)
; so no existing WRAM variable moves.
WorldPrefetchBuf:       .res WORLD_PREFETCH_MAX_TOKENS * 2
.assert .bankbyte(*-1) = $7E, lderror, "WorldPrefetchBuf left bank $7E"

.segment "LORAM"
; Compact LORAM state + 5-alias snapshot (86B total; fits within LORAM slack).
WorldPrefetchMode:      .res 2          ; 0=off, 1=Full X2, 2=Flat X2 alias-only
WorldPrefetchStartTok:  .res 2
WorldPrefetchEndTok:    .res 2
WorldPrefetchGsuCur:    .res 2
WorldPrefetchReadOff:   .res 2
WorldPrefetchBufBytes:  .res 2
WorldPrefetchWcAhead:   .res 2
WorldPrefetchDone:      .res 2
WorldPrefetchFace:      .res 2
WorldPrefetchKey:       .res 2
WorldPrefetchCount:     .res 2
WorldPrefetchDest:      .res 2
WorldPrefetchSlot:      .res 2
WorldPrefetchVictimNew: .res 2
WorldPrefetchWcSet:     .res 2
WorldPrefetchWcTag:     .res 2
WorldPrefetchWcVerts:   .res 2
WorldPrefetchAliasCount:.res 2
WorldPrefetchAliasIdx:  .res 2
WorldPrefetchAliasNextTok: .res 2
WorldPrefetchAliasStreamed: .res 2
WorldPrefetchCamX:      .res 2
WorldPrefetchCamY:      .res 2
WorldPrefetchMulA:      .res 2
WorldPrefetchMulB:      .res 2
WorldPrefetchMulSign:   .res 2
WorldPrefetchAliasBuf:  .res WORLD_PREFETCH_MAX_ALIASES * 8
.assert * <= $002000, lderror, "WorldPrefetch LORAM state overflowed $2000"

; Disjoint phase-overlay scratch aliases used exclusively inside WorldPrefetchOneAliasLong.
WorldPrefetchAliasId   = WorldPrefetchFace
WorldPrefetchAliasDx   = WorldPrefetchVictimNew
WorldPrefetchAliasDy   = WorldPrefetchWcSet
WorldPrefetchAliasSin  = WorldPrefetchWcTag
WorldPrefetchAliasCos  = WorldPrefetchWcVerts
WorldPrefetchFwd       = WorldPrefetchCount
WorldPrefetchRight     = WorldPrefetchDest
WorldPrefetchCmpLo     = WorldPrefetchWcTag
WorldPrefetchCmpHi     = WorldPrefetchWcVerts
WorldPrefetchAliasBank = WorldPrefetchVictimNew
WorldPrefetchAliasAddr = WorldPrefetchWcSet
WorldPrefetchAliasWOff = WorldPrefetchWcTag

.segment "BSP_CPU_WORLD_PREFETCH"

; Called from QuakeCJoinRenderer @Done while the GSU is stopped (FX3_R15 == 0).
; Snapshots up to 96 upcoming tokens from $71:BRUSH_TOKENS via DMA Channel 6
; and (once per frame) up to 10 trailing alias poses from GSU_LIVE_POSE_ADDRESS.
WorldStreamPrefetchOnStop:
        RW_assume a16i16
        phb
        pea     $0000
        plb
        plb
        lda     WorldPrefetchMode
        bne     @CheckArmedMode
        jmp     @ColdCheck
@CheckArmedMode:
        dec
        beq     @FullArmed
        ; Mode 2: Flat X2 alias-only prefetch. Stay armed only across sprite stops.
        lda     f:SpriteStreamRequestBank
        bne     @FlatArmedDone
        jmp     @ClearEarly
@FlatArmedDone:
        jmp     @ArmedReturn
@FullArmed:
        ; Fast path while armed in X2 Full BrushRenderMixed.
        lda     f:WorldLightmapStreamBank
        and     #$FFC0
        cmp     #WORLD_LIGHTMAP_REQUEST_TAG
        beq     @ArmedStop
        lda     f:WorldCoordinateStreamRequest
        cmp     #WORLD_COORDINATE_REQUEST_TAG
        beq     @ArmedWc
        lda     f:SpriteStreamRequestBank
        bne     @ArmedSprite
        jmp     @ClearEarly
@ArmedSprite:
        ; In the alias suffix: world window is complete; keep alias prefetch live.
        stz     WorldPrefetchBufBytes
        stz     WorldPrefetchReadOff
        lda     #1
        sta     WorldPrefetchDone
        jmp     @ArmedReturn
@ArmedWc:
        lda     WorldPrefetchWcAhead
        beq     @ArmedStop
        dec     WorldPrefetchWcAhead
@ArmedStop:
        lda     f:GSU_DATA_BASE+GSU_BRUSH_TOKEN_CURSOR_OFFSET
        tax                                     ; X = tcur
        cpx     WorldPrefetchGsuCur
        bcs     @SameOrder
        jmp     @ResetFrame
@SameOrder:
        stx     WorldPrefetchGsuCur
        txa
        inc                                     ; A = tcur + 1
        cmp     WorldPrefetchEndTok
        bcs     @CheckEndRefill
        cmp     WorldPrefetchStartTok
        bcc     @CheckSlide
        sec
        sbc     WorldPrefetchStartTok
        asl
        cmp     WorldPrefetchReadOff
        bcc     @CheckSlide
        sta     WorldPrefetchReadOff
@CheckSlide:
        lda     WorldPrefetchDone
        bne     @FastDone
        ; Keep >= 32 tokens ahead before refilling the 96-token window.
        lda     WorldPrefetchReadOff
        cmp     #WORLD_PREFETCH_SLIDE_BYTES
        bcc     @FastDone
        stz     WorldPrefetchWcAhead
        lsr
        clc
        adc     WorldPrefetchStartTok
        bra     @RefillFromA
@FastDone:
        jmp     @ArmedReturn
@CheckEndRefill:
        lda     WorldPrefetchDone
        beq     :+
        jmp     @Empty
:
        stz     WorldPrefetchWcAhead
        txa
        inc                                     ; A = tcur + 1
@RefillFromA:
        sta     WorldPrefetchSlot
        lda     f:GSU_DATA_BASE+GSU_BRUSH_TOKEN_COUNT_OFFSET
        tay
        jmp     @HaveStart
@ColdCheck:
        lda     active_render_scale
        cmp     #2
        bne     @ClearEarly
        lda     render_camera+10
        and     #$00FF
        cmp     #BSP_TECHNIQUE_TEXTURED_LIGHTMAP
        beq     @ColdFull
.ifdef WORLD_PREFETCH_ENABLE_ALIAS
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        bne     @ClearEarly
        lda     f:SpriteStreamRequestBank
        beq     @ClearEarly
@ColdSpriteOnly:
        jsl     CheckBrushRenderMixedReturn
        bne     @ClearEarly
        ; Arm alias-only prefetch for remaining aliases after stop #0.
        lda     #2
        sta     WorldPrefetchMode
        stz     WorldPrefetchStartTok
        stz     WorldPrefetchEndTok
        stz     WorldPrefetchBufBytes
        stz     WorldPrefetchReadOff
        stz     WorldPrefetchWcAhead
        lda     #1
        sta     WorldPrefetchDone
        lda     f:GSU_DATA_BASE+GSU_BRUSH_TOKEN_CURSOR_OFFSET
        inc
        sta     WorldPrefetchGsuCur
        lda     f:GSU_DATA_BASE+GSU_BRUSH_TOKEN_COUNT_OFFSET
        tay
        jsr     WorldPrefetchSnapshotAliases
        plb
        rtl
.else
        bra     @ClearEarly
.endif
@ColdFull:
        ; Arm during world lightmap or coordinate stream stops (or sprite-only if
        ; all world streams hit cache before the first alias stop).
        lda     f:WorldLightmapStreamBank
        and     #$FFC0
        cmp     #WORLD_LIGHTMAP_REQUEST_TAG
        beq     @ColdStreamStop
        lda     f:WorldCoordinateStreamRequest
        cmp     #WORLD_COORDINATE_REQUEST_TAG
        beq     @ColdStreamStop
.ifdef WORLD_PREFETCH_ENABLE_ALIAS
        lda     f:SpriteStreamRequestBank
        bne     @ColdSpriteOnly
.endif
        bra     @ClearEarly
@ColdStreamStop:
        jsl     CheckBrushRenderMixedReturn
        beq     @MixedActive
@ClearEarly:
        stz     WorldPrefetchMode
        stz     WorldPrefetchStartTok
        stz     WorldPrefetchEndTok
        stz     WorldPrefetchBufBytes
        stz     WorldPrefetchReadOff
        stz     WorldPrefetchWcAhead
        stz     WorldPrefetchDone
        stz     WorldPrefetchAliasCount
        stz     WorldPrefetchAliasIdx
        stz     WorldPrefetchAliasStreamed
        lda     #$FFFF
        sta     WorldPrefetchAliasNextTok
        plb
        rtl
@ResetFrame:
        stz     WorldPrefetchStartTok
        stz     WorldPrefetchEndTok
        stz     WorldPrefetchBufBytes
        stz     WorldPrefetchReadOff
        stz     WorldPrefetchWcAhead
        stz     WorldPrefetchDone
        stx     WorldPrefetchGsuCur
        lda     f:GSU_DATA_BASE+GSU_BRUSH_TOKEN_COUNT_OFFSET
        tay
.ifdef WORLD_PREFETCH_ENABLE_ALIAS
        jsr     WorldPrefetchSnapshotAliases
.endif
        lda     WorldPrefetchGsuCur
        inc
        sta     WorldPrefetchSlot
        bra     @HaveStart
@MixedActive:
        lda     #1
        sta     WorldPrefetchMode
        lda     f:GSU_DATA_BASE+GSU_BRUSH_TOKEN_CURSOR_OFFSET
        tax
        stx     WorldPrefetchGsuCur
        stz     WorldPrefetchWcAhead
        stz     WorldPrefetchDone
        lda     f:GSU_DATA_BASE+GSU_BRUSH_TOKEN_COUNT_OFFSET
        tay
.ifdef WORLD_PREFETCH_ENABLE_ALIAS
        jsr     WorldPrefetchSnapshotAliases
.endif
        lda     WorldPrefetchGsuCur
        inc                                     ; A = tcur + 1
        sta     WorldPrefetchSlot
@HaveStart:
        ; WorldPrefetchSlot = start token index, Y = tcnt.
        tya
        sec
        sbc     WorldPrefetchSlot               ; remaining = tcnt - start
        beq     @EmptyDone
        bcc     @EmptyDone
        cmp     #WORLD_PREFETCH_MAX_TOKENS+1
        bcc     @FinalSlice
        stz     WorldPrefetchDone
        lda     #WORLD_PREFETCH_MAX_TOKENS
        bra     @HaveCount
@FinalSlice:
        ldx     #1
        stx     WorldPrefetchDone
@HaveCount:
        tay                                     ; Y = count (1..96)
        lda     WorldPrefetchSlot
        sta     WorldPrefetchStartTok
        tya
        clc
        adc     WorldPrefetchSlot
        sta     WorldPrefetchEndTok
        tya
        asl                                     ; bytes = count * 2 (<= 192)
        sta     WorldPrefetchBufBytes
        sta     DAS6L
        stz     WorldPrefetchReadOff
        lda     WorldPrefetchSlot
        asl
        clc
        adc     #GSU_BRUSH_MIXED_TOKENS_OFFSET
        sta     A1T6L
        lda     #.loword(WorldPrefetchBuf)
        sta     WMADDL
        lda     #$8000                          ; CPU->WMDATA (GSU RAM -> LORAM $7E)
        sta     DMAP6
        RW      a8
        stz     WMADDH                          ; Bank $7E ($0000..$1FFF = LORAM)
        lda     #^GSU_DATA_BASE                 ; Bank $71
        sta     A1B6
        lda     #$40                            ; Channel 6
        sta     MDMAEN
        RW      a16
@Done:
        bra     @ArmedReturn
@EmptyDone:
        lda     #1
        sta     WorldPrefetchDone
@Empty:
        stz     WorldPrefetchBufBytes
        stz     WorldPrefetchReadOff
@ArmedReturn:
.ifdef WORLD_PREFETCH_ENABLE_ALIAS
        lda     WorldPrefetchAliasNextTok
        cmp     #$FFFF
        beq     @ArmedRetDone
        lda     WorldPrefetchAliasIdx
        cmp     WorldPrefetchAliasCount
        bcc     @ArmedRetDone
        lda     f:GSU_DATA_BASE+GSU_BRUSH_TOKEN_COUNT_OFFSET
        tay
        jsr     WorldPrefetchSnapshotAliasesNext
@ArmedRetDone:
.endif
        plb
        rtl


.ifdef WORLD_PREFETCH_ENABLE_ALIAS
; Scan trailing alias tokens NEAR-TO-FAR (from tcnt - 1 down to WorldPrefetchGsuCur)
; in chunks of WORLD_PREFETCH_MAX_ALIASES, skipping hidden ($FFFF) actors and
; ROM-resident $FE particles so nearby streamed monster sprites prefetch first
; without wrapping the 11KB SpriteStreamWramData ring buffer.
; Input: Y = tcnt, WorldPrefetchGsuCur = min_idx. Preserves Y.
WorldPrefetchSnapshotAliases:
        RW_assume a16i16
        phy
        stz     WorldPrefetchAliasCount
        stz     WorldPrefetchAliasIdx
        stz     WorldPrefetchAliasStreamed
        lda     #$FFFF
        sta     WorldPrefetchAliasNextTok
        tya
        bne     :+
        jmp     WorldPrefetchSnapDone
:
        dec                                     ; A = tcnt - 1 (nearest alias first!)
        sta     WorldPrefetchAliasNextTok
        lda     f:GSU_DATA_BASE+GSU_PLAYABLE_CAMERA_Q2_X
        sta     f:WorldPrefetchCamX
        lda     f:GSU_DATA_BASE+GSU_PLAYABLE_CAMERA_Q2_Y
        sta     f:WorldPrefetchCamY
        ply
        ; Fall through into WorldPrefetchSnapshotAliasesNext (Y = tcnt).
WorldPrefetchSnapshotAliasesNext:
        RW_assume a16i16
        phy
        stz     WorldPrefetchAliasCount
        stz     WorldPrefetchAliasIdx
        stz     WorldPrefetchDest               ; dest offset into WorldPrefetchAliasBuf (0, 8, ...)
        lda     WorldPrefetchAliasStreamed
        cmp     #WORLD_PREFETCH_MAX_STREAMED_ALIASES
        bcc     @CopyLoop
@CopyExhaustedTop:
        jmp     @CopyExhausted
@CopyLoop:
        lda     WorldPrefetchAliasNextTok
        cmp     #$FFFF
        beq     @CopyExhaustedTop
        cmp     WorldPrefetchGsuCur
        bcc     @CopyExhaustedTop
        asl
        tax
        lda     f:GSU_DATA_BASE+GSU_BRUSH_MIXED_TOKENS_OFFSET,x
        tay
        and     #$E000
        cmp     #WORLD_PREFETCH_ALIAS_TAG
        bne     @CopyExhaustedTop
        lda     WorldPrefetchAliasNextTok
        beq     @AtTokZero
        dec
        bra     @StorePrevTok
@AtTokZero:
        lda     #$FFFF
@StorePrevTok:
        sta     WorldPrefetchAliasNextTok
        tya
        and     #$1FFF
        pha                                     ; stack: [alias_idx, tcnt]
        asl
        asl
        asl
        tax                                     ; X = alias_idx * 8
        lda     f:GSU_LIVE_POSE_ADDRESS,x
        cmp     #$FFFF
        beq     @SkipAliasPop
        ; Fast-skip ROM-resident $FE particles without consuming a snapshot slot.
        tay                                     ; Y = pose
        and     #$FF00
        cmp     #$FE00
        bne     @CopyLive
        phx                                     ; save alias_idx * 8
        tya
        and     #$00FF
        clc
        adc     #(QC_CASTLE_FOG_ROW * 8)
        asl
        sta     WorldPrefetchSlot               ; 2n
        asl
        asl
        asl                                     ; 16n
        sec
        sbc     WorldPrefetchSlot               ; 14n
        tax
        lda     f:WORLD_PREFETCH_BASE_SPRITE_DIR,x
        plx                                     ; restore alias_idx * 8
        and     #$00FF
        sec
        sbc     #$0080
        beq     @SkipAliasPop
        cmp     #SPRITE_STREAM_BANK_COUNT
        bcc     @CopyLive
@SkipAliasPop:
        pla                                     ; drop alias_idx
        jmp     @CopyLoop
@CopyLive:
        phy                                     ; stack: [pose, alias_idx, tcnt]
        lda     f:GSU_LIVE_POSE_ADDRESS+2,x
        tay                                     ; ox
        lda     f:GSU_LIVE_POSE_ADDRESS+4,x     ; oy
        ldx     WorldPrefetchDest
        sta     f:WorldPrefetchAliasBuf+6,x
        tya
        sta     f:WorldPrefetchAliasBuf+4,x
        pla                                     ; pose
        sta     f:WorldPrefetchAliasBuf+2,x
        pla                                     ; alias_idx
        sta     f:WorldPrefetchAliasBuf,x
        txa
        clc
        adc     #8
        sta     WorldPrefetchDest
        cmp     #(WORLD_PREFETCH_MAX_ALIASES * 8)
        bcs     @CopyPublish
        jmp     @CopyLoop
@CopyExhausted:
        lda     #$FFFF
        sta     WorldPrefetchAliasNextTok
@CopyPublish:
        lda     WorldPrefetchDest
        lsr
        lsr
        lsr
        sta     WorldPrefetchAliasCount
WorldPrefetchSnapDone:
        ply
        rts
.endif


; Called from QuakeCJoinRenderer @Wait when FX3_R15 != 0.
; Returns C=1 when FX3_R15 == 0 (GSU stopped), C=0 when a gameplay tick is due.
; While neither is true, prefetches upcoming missing world contours, lightmaps,
; and alias sprites into WRAM caches directly from MSU-1, aborting within <= 8 bytes
; if FX3_R15 clears.
WorldStreamPrefetchWait:
        RW_assume a16i16
        phb
        pea     $0000
        plb
        plb
@Loop:
        ldx     FX3_R15
        beq     @Stopped
        lda     f:QC_INPUT_TICK
        cmp     f:quakec_last_tick
        bne     @TickDue
        lda     WorldPrefetchReadOff
        cmp     WorldPrefetchBufBytes
        bcs     @CheckAliases
        jsr     WorldPrefetchOneToken
        bra     @Loop
@CheckAliases:
.ifdef WORLD_PREFETCH_ENABLE_ALIAS
        lda     WorldPrefetchMode
        beq     @IdleSpin
        lda     WorldPrefetchAliasIdx
        cmp     WorldPrefetchAliasCount
        bcs     @IdleSpin
        jsl     WorldPrefetchOneAliasLong
        bra     @Loop
.endif
@IdleSpin:
        ldx     FX3_R15
        beq     @Stopped
        lda     f:QC_INPUT_TICK
        cmp     f:quakec_last_tick
        beq     @IdleSpin
@TickDue:
        plb
        clc
        rtl
@Stopped:
        plb
        sec
        rtl


; Inspect WorldPrefetchBuf[WorldPrefetchReadOff]: prefetch missing WC (if within
; lookahead cap) then missing LM; advance ReadOff only once both are handled
; (or if not a valid world face). If FX3_R15 drops mid-stream, abort cleanly
; without publishing or advancing ReadOff.
WorldPrefetchOneToken:
        RW_assume a16i16
        ldx     WorldPrefetchReadOff
        lda     f:WorldPrefetchBuf,x
        cmp     #BSP_WORLD_FACE_COUNT
        bcs     @Advance                        ; Brush ($4xxx), alias ($2xxx), sky.
        sta     WorldPrefetchFace
        ; 1. Try contour prefetch first (tiny 12-32B stream), avoiding 2-way self-eviction.
        lda     WorldLightmapBorrowNext
        beq     @WcCapClosed
        lda     #WORLD_PREFETCH_WC_AHEAD_BORROW_OPEN
        bra     @WcCapCheck
@WcCapClosed:
        lda     #WORLD_PREFETCH_WC_AHEAD_BORROW_CLOSED
@WcCapCheck:
        cmp     WorldPrefetchWcAhead
        bcc     @TryLightmap
        beq     @TryLightmap
        jsr     WorldPrefetchTryContour
        bcs     @Return                         ; Did WC work or aborted -> recheck R15/tick!
@TryLightmap:
        jsr     WorldPrefetchTryLightmap
        bcs     @Return                         ; Aborted mid-LM -> recheck R15/tick!
@Advance:
        lda     WorldPrefetchReadOff
        inc
        inc
        sta     WorldPrefetchReadOff
@Return:
        rts


; Returns C=1 if a contour was streamed (or aborted on GSU stop) so caller rechecks
; FX3_R15/QC_INPUT_TICK before continuing; C=0 if no contour needed (proceed to LM).
WorldPrefetchTryContour:
        RW_assume a16i16
        lda     WorldPrefetchFace
        asl
        sta     WorldPrefetchSlot               ; 2f
        asl
        clc
        adc     WorldPrefetchSlot               ; 6f (< 30000)
        tax
        ; Check flags byte (+5): bits 7:6 nonzero => inline affine.
        lda     f:BSP_ROM_LOAD_BSP_WORLD_FACES+4,x
        bit     #$C000
        bne     @NoContourEarly
        ; Check byte +2 (bits 7:5) and byte +3 (bits 7:4): nonzero => descriptor/raw ROM.
        lda     f:BSP_ROM_LOAD_BSP_WORLD_FACES+2,x
        bit     #$F0E0
        bne     @NoContourEarly
        and     #$001F                          ; vcnt = byte[+2] & $1F
        beq     @NoContourEarly
        cmp     #9                              ; cache holds <= 8 verts (32 bytes)
        bcs     @NoContourEarly
        sta     WorldPrefetchWcVerts
        asl
        asl
        sta     WorldPrefetchCount              ; bytes = vcnt * 4
        lda     f:BSP_ROM_LOAD_BSP_WORLD_FACES,x ; widx
        sta     WorldPrefetchSlot               ; save raw widx
        ; Compute 4-way cache lookup (identical to WorldCoordinateRestoreCached).
        inc
        sta     WorldPrefetchKey
        xba
        eor     WorldPrefetchKey
        and     #WORLD_COORDINATE_SETS-1
        asl
        tax
        stx     WorldPrefetchWcSet
        lda     WorldPrefetchKey
        and     #$FFF0
        ora     WorldPrefetchWcVerts
        sta     WorldPrefetchWcTag
        cmp     f:WorldCoordinateCacheTags,x
        beq     @NoContourEarly
        cmp     f:WorldCoordinateCacheTags+WORLD_COORDINATE_WAY_BYTES,x
        beq     @NoContourEarly
        cmp     f:WorldCoordinateCacheTags+WORLD_COORDINATE_WAY_BYTES*2,x
        beq     @NoContourEarly
        cmp     f:WorldCoordinateCacheTags+WORLD_COORDINATE_WAY_BYTES*3,x
        bne     @WcMiss
@NoContourEarly:
        clc
        rts
@WcMiss:
        ; Confirmed contour cache miss! Compute MSU seek (exact bounds check).
        lda     WorldPrefetchSlot               ; raw widx
        xba
        and     #$00E0
        .repeat 4
        lsr
        .endrepeat
        tax
        cpx     #2*WORLD_COORDINATE_CHUNK_COUNT
        bcs     @NoContourEarly
        lda     WorldPrefetchSlot
        and     #$1FFF
        asl
        asl
        pha
        clc
        adc     WorldPrefetchCount
        cmp     f:WorldCoordinateSizeTable,x
        bcc     @WcSeek
        beq     @WcSeek
        pla
        clc
        rts
@WcSeek:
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
        ; Compute victim way & destination pointer in Bank $7E without mutating victim yet.
        ldx     WorldPrefetchWcSet
        lda     WorldCoordinateVictim,x
        clc
        adc     #WORLD_COORDINATE_WAY_BYTES
        and     #WORLD_COORDINATE_WAY_BYTES*3
        ldy     WorldLightmapBorrowNext
        bne     :+
        ora     #WORLD_COORDINATE_WAY_BYTES*2
:
        sta     WorldPrefetchVictimNew
        txa
        ora     WorldPrefetchVictimNew
        asl                                     ; slot = 4 * ordinal
        sta     WorldPrefetchSlot
        asl
        asl
        asl
        clc
        adc     #.loword(WorldCoordinateCacheData)
        sta     WorldPrefetchDest
        ; Check archive ready/idle and GSU still running before starting MSU-1 seek.
        ldx     FX3_R15
        bne     :+
        sec
        rts
:
        RW      a8
        lda     playable_archive_ready
        beq     @WcSkipA8
        lda     playable_archive_busy
        beq     @WcDoSeek
@WcSkipA8:
        RW_forced a16i16
        clc
        rts
@WcDoSeek:
        RW_assume a8i16
        inc     playable_archive_busy
        ldy     playable_archive_seek
        sty     a:$2000
        ldy     playable_archive_seek+2
        sty     a:$2002
@WcWaitSeek:
        lda     f:$002000
        bmi     @WcWaitSeek
        ; Stream vcnt*4 checked bytes directly into $7E:WorldPrefetchDest!
        phd
        pea     $2000
        pld
        cld
        RW      a16
        ldy     a:WorldPrefetchWcVerts
        ldx     a:WorldPrefetchDest
        RW      a8
        phb
        lda     #$7E
        pha
        plb
@WcVertLoop:
        sec
        .repeat 4
        lda     z:$01
        sta     a:0,x
        adc     z:$01
        bne     @WcBadPair
        inx
        .endrepeat
        dey
        beq     @WcStreamOk
        lda     f:FX3_R15
        ora     f:FX3_R15+1
        bne     @WcVertLoop
        bra     @WcBadPair
@WcStreamOk:
        plb
        pld
        stz     playable_archive_busy
        RW      a16
        ; Commit victim & publish tag into WorldCoordinateCacheTags.
        ldx     WorldPrefetchWcSet
        lda     WorldPrefetchVictimNew
        sta     WorldCoordinateVictim,x
        lda     WorldPrefetchSlot
        lsr
        tax
        lda     WorldPrefetchWcTag
        sta     f:WorldCoordinateCacheTags,x
        inc     WorldPrefetchWcAhead
        sec
        rts
@WcBadPair:
        plb
        pld
        stz     playable_archive_busy
        RW_forced a16i16
        ; The victim slot payload in WorldCoordinateCacheData was partially overwritten;
        ; clear its stale tag so a later demand lookup cannot read a torn contour.
        lda     WorldPrefetchSlot
        lsr
        tax
        lda     #0
        sta     f:WorldCoordinateCacheTags,x
        sec
        rts


; Returns C=1 if aborted mid-stream due to FX3_R15 == 0 (do NOT advance ReadOff);
; C=0 if lightmap was not streamed, already cached, skipped, or fully prefetched.
WorldPrefetchTryLightmap:
        RW_assume a16i16
        lda     WorldPrefetchFace
        asl
        sta     WorldPrefetchSlot               ; 2f
        asl
        clc
        adc     WorldPrefetchSlot               ; 6f (< 30000)
        tax
        ; Read bank byte (+0). Bit 7 set => resident or $FF unlit; skip.
        lda     f:BSP_ROM_LOAD_BSP_WORLD_LIGHTMAP_DIRECTORY,x
        and     #$00FF
        sec
        sbc     #WORLD_LIGHTMAP_FIRST_BANK
        cmp     #WORLD_LIGHTMAP_CHUNK_COUNT
        bcs     @LmSkipEarly
        asl
        tay                                     ; Y = chunk_idx * 2
        ; Check if face is already in 2-way WorldLightmapCache.
        lda     WorldPrefetchFace
        and     #(2*WORLD_LIGHTMAP_SETS-1)
        asl
        asl
        asl                                     ; C clear
        bit     #WORLD_LIGHTMAP_INDEX_BYTES
        beq     @LmPrimaryIdx
        lda     WorldLightmapBorrowNext
        beq     @LmSkipEarly                    ; Borrow arena closed while snapshot active.
        lda     WorldPrefetchFace
        and     #(WORLD_LIGHTMAP_SETS-1)
        asl
        asl
        asl
        clc
        adc     #.loword(BrushResidentWorldSnapshot)
        bra     @LmCheckWays
@LmPrimaryIdx:
        adc     #.loword(WorldLightmapCacheIndex)
@LmCheckWays:
        sta     WorldPrefetchKey
        phx                                     ; save 6f directory offset
        tax
        lda     WorldPrefetchFace
        cmp     f:WORLD_LIGHTMAP_DIRECTORY+2,x
        beq     @LmWay0
        cmp     f:WORLD_LIGHTMAP_DIRECTORY+6,x
        bne     @LmMiss
        lda     f:WORLD_LIGHTMAP_DIRECTORY+4,x
        bne     @LmHitPop
        bra     @LmMiss
@LmWay0:
        lda     f:WORLD_LIGHTMAP_DIRECTORY,x
        beq     @LmMiss
@LmHitPop:
        plx
@LmSkipEarly:
        clc
        rts
@LmMiss:
        plx                                     ; X = 6f directory offset, Y = chunk*2
        ; Decode dims (+3): w = (lo nibble)+2, h = (hi nibble)+2, count = w*h.
        RW      a8
        lda     f:BSP_ROM_LOAD_BSP_WORLD_LIGHTMAP_DIRECTORY+3,x
        pha
        and     #$0F
        clc
        adc     #2
        sta     a:.loword(WRMPYA)
        pla
        lsr
        lsr
        lsr
        lsr
        clc
        adc     #2
        sta     a:.loword(WRMPYB)
        RW      a16
        ; Read bank-local packed offset (+1..+2) during 8-cycle multiply.
        lda     f:BSP_ROM_LOAD_BSP_WORLD_LIGHTMAP_DIRECTORY+1,x
        bpl     @LmSkipEarly
        and     #$7FFF
        sta     WorldPrefetchSlot               ; packed source offset
        lda     a:.loword(RDMPYL)
        beq     @LmSkipEarly
        cmp     #GSU_LIGHTMAP_CACHE_BYTES+1
        bcs     @LmSkipEarly
        sta     WorldPrefetchCount
        ; Divide packed offset by 3 for 4-sample group index.
        lda     WorldPrefetchSlot
        sta     a:.loword(WRDIVL)
        RW      a8
        lda     #3
        sta     a:.loword(WRDIVB)
        RW      a16
        ; Bounds check: ceil(6 * count / 8) + source <= WorldLightmapSizeTable[Y].
        lda     WorldPrefetchCount
        asl
        adc     WorldPrefetchCount
        adc     #3
        lsr
        lsr
        clc
        adc     WorldPrefetchSlot
        tyx
        cmp     f:WorldLightmapSizeTable,x
        bcc     @LmBounded
        bne     @LmSkipMid
@LmBounded:
        lda     a:.loword(RDMPYL)
        bne     @LmSkipMid
        txa
        asl
        tax
        lda     a:.loword(RDDIVL)
        asl
        asl
        adc     f:WorldLightmapBaseTable,x
        sta     playable_archive_seek
        lda     f:WorldLightmapBaseTable+2,x
        adc     #0
        asl     playable_archive_seek
        rol
        sta     playable_archive_seek+2
        ; Check GSU still running & archive idle before choosing/purging destination.
        ldx     FX3_R15
        beq     @LmAbortMidEarly
        RW      a8
        lda     playable_archive_ready
        beq     @LmSkipMidA8
        lda     playable_archive_busy
        bne     @LmSkipMidA8
        RW      a16
        ; Determine destination bank ($7E borrowed vs $7F primary) and address.
        lda     WorldPrefetchKey
        bmi     @LmAllocPrimary
        ; Borrowed ($7E): skip if insufficient space (let demand path reset cleanly).
        lda     WorldLightmapBorrowNext
        beq     @LmSkipMid
        sta     WorldPrefetchDest
        clc
        adc     WorldPrefetchCount
        cmp     #WORLD_LIGHTMAP_BORROW_END-1
        bcs     @LmSkipMid
        lda     #$007E
        bra     @LmBeginStream
@LmSkipMidA8:
        RW_forced a16i16
@LmSkipMid:
        clc
        rts
@LmAbortMidEarly:
        sec
        rts
@LmAllocPrimary:
.ifdef RESIDENT_SNAPSHOT_BORROW_LIGHTMAP
        lda     f:resident_world_snapshot_held
        bne     @LmSkipMid
.endif
        ; Primary ($7F): ensure room in active FIFO region, advancing/purging if needed.
        lda     WorldLightmapCacheUsed
        clc
        adc     WorldPrefetchCount
        adc     #4
        ldx     WorldLightmapActiveRegion
        cmp     f:WorldLightmapRegionLimit,x
        bcc     @LmPrimaryReady
        jsr     WorldPrefetchAdvanceRegion
@LmPrimaryReady:
        lda     WorldLightmapCacheUsed
        clc
        adc     #.loword(WorldLightmapCacheData)
        sta     WorldPrefetchDest
        lda     #$007F
@LmBeginStream:
        ; A = destination WRAM bank ($7E or $7F), WorldPrefetchDest = entry header offset.
        pha                                     ; save dest bank on stack
        ldx     FX3_R15
        bne     :+
        pla
        sec
        rts
:
        RW      a8
        inc     playable_archive_busy
        ldy     playable_archive_seek
        sty     a:$2000
        ldy     playable_archive_seek+2
        sty     a:$2002
@LmWaitSeek:
        lda     f:$002000
        bmi     @LmWaitSeek
        RW      a16
        lda     WorldPrefetchDest
        inc
        inc
        tax                                     ; X = dest + 2 (sample payload start)
        lda     WorldPrefetchCount
        pha                                     ; stack: [count, dest_bank]
        lsr
        lsr
        lsr
        tay                                     ; Y = full 8-byte blocks
        phd
        pea     $2000
        pld
        RW      a8
        phb
        ; Load dest_bank (at stack: 1=DBR, 2..3=D, 4..5=count, 6=dest_bank)
        lda     6,s
        pha
        plb
        cpy     #0
        beq     @LmTail
@LmBlock:
        sec
        .repeat 8, I
        lda     z:$01
        sta     a:I,x
        adc     z:$01
        bne     @LmBadBlockNear
        .endrepeat
        RW      a16
        lda     f:FX3_R15
        beq     @LmAbortBlockNear
        txa
        adc     #7                              ; Carry still set from last checked pair!
        tax
        RW      a8
        dey
        bne     @LmBlock
@LmTail:
        RW      a16
        lda     4,s                             ; saved count
        and     #7
        tay
        RW      a8
        beq     @LmStreamDone
        sec
@LmByte:
        lda     z:$01
        sta     a:0,x
        adc     z:$01
        bne     @LmBadBlockNear
        inx
        dey
        bne     @LmByte
        bra     @LmStreamDone
@LmBadBlockNear:
        RW_assume a8i16
        plb
        pld
        stz     playable_archive_busy
        RW_forced a16i16
        pla
        pla
        clc
        rts
@LmAbortBlockNear:
        RW_assume a16i16
        plb
        pld
        RW      a8
        stz     playable_archive_busy
        RW      a16
        pla
        pla
        sec
        rts
@LmStreamDone:
        RW_forced a8i16
        plb
        pld
        stz     playable_archive_busy
        RW      a16
        pla                                     ; discard saved count
        pla                                     ; A = dest_bank ($7E or $7F)
        ; Write header count and commit into cache directory.
        cmp     #$007E
        beq     @LmCommitBorrow
        ; Commit Primary ($7F): header, choose way, trailing key, CacheUsed, directory.
        ldx     WorldPrefetchDest
        lda     WorldPrefetchCount
        sta     f:$7F0000,x
        jsr     WorldPrefetchChooseLmSlot
        ; Trailing slot offset for FIFO region purge at dest + 2 + count.
        lda     WorldLightmapCacheUsed
        clc
        adc     WorldPrefetchCount
        inc
        inc
        tax
        lda     WorldPrefetchKey
        sta     f:WorldLightmapCacheData,x
        inx
        inx
        stx     WorldLightmapCacheUsed
        bra     @LmPublishDir
@LmCommitBorrow:
        ldx     WorldPrefetchDest
        lda     WorldPrefetchCount
        sta     f:$7E0000,x
        txa
        clc
        adc     WorldPrefetchCount
        inc
        inc
        sta     WorldLightmapBorrowNext
        jsr     WorldPrefetchChooseLmSlot
@LmPublishDir:
        ldx     WorldPrefetchKey
        lda     WorldPrefetchFace
        sta     f:WORLD_LIGHTMAP_DIRECTORY+2,x
        lda     WorldPrefetchDest
        sta     f:WORLD_LIGHTMAP_DIRECTORY,x
        clc
        rts


WorldPrefetchChooseLmSlot:
        RW_assume a16i16
        ldx     WorldPrefetchKey
        lda     f:WORLD_LIGHTMAP_DIRECTORY,x
        beq     @Chosen
        lda     f:WORLD_LIGHTMAP_DIRECTORY+4,x
        beq     @UseWay1
        lda     WorldLightmapCacheVictim
        eor     #4
        sta     WorldLightmapCacheVictim
        beq     @Chosen
@UseWay1:
        txa
        clc
        adc     #4
        sta     WorldPrefetchKey
@Chosen:
        rts


WorldPrefetchAdvanceRegion:
        RW_assume a16i16
        ldx     WorldLightmapActiveRegion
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
        sta     WorldPrefetchSlot               ; purge limit
        lda     f:WorldLightmapRegionBase,x
        sta     WorldLightmapCacheUsed
        clc
        adc     #.loword(WorldLightmapCacheData)
        tax
@Purge:
        cpx     WorldPrefetchSlot
        bcs     @Ready
        txy
        txa
        clc
        adc     f:$7F0000,x
        adc     #2
        tax
        phx
        lda     f:$7F0000,x
        tax
        tya
        cmp     f:WORLD_LIGHTMAP_DIRECTORY,x
        bne     :+
        lda     #0
        sta     f:WORLD_LIGHTMAP_DIRECTORY,x
:       plx
        inx
        inx
        bra     @Purge
@Ready:
        inc     WorldLightmapCacheResets
        rts


.ifdef WORLD_PREFETCH_ENABLE_ALIAS
.segment "BSP_CPU_ALIAS_PREFETCH"
; Resolve one snapshotted alias sprite (matching AliasResolveDirectionalSpriteROM
; and AliasLoadSpriteDirectoryROM / AliasLoadCastlePose) and stream it directly
; into bank-$7F SpriteStreamWramData if missing. Aborts within <= 8 bytes if
; FX3_R15 clears; advances WorldPrefetchAliasIdx only when skipped, already
; cached, or completely streamed.
WorldPrefetchOneAliasLong:
        RW_assume a16i16
        lda     WorldPrefetchAliasStreamed
        cmp     #WORLD_PREFETCH_MAX_STREAMED_ALIASES
        bcc     :+
        lda     WorldPrefetchAliasCount
        sta     WorldPrefetchAliasIdx
        rtl
:
        lda     WorldPrefetchAliasIdx
        asl
        asl
        asl
        tax
        lda     f:WorldPrefetchAliasBuf,x
        sta     WorldPrefetchAliasId            ; alias token ordinal (0..N-1)
        lda     f:WorldPrefetchAliasBuf+2,x     ; packed pose: hi=row, lo=sin_idx
        cmp     #$FFFF
        bne     @AliasVisible
        jmp     @AliasAdvance
@AliasVisible:
        pha                                     ; save pose on stack
        and     #$FF00
        cmp     #$FE00
        bne     @AliasDirectional
        ; Single-view fog / explosion / impact sprite ($FE sentinel).
        pla
        and     #$00FF
        clc
        adc     #(QC_CASTLE_FOG_ROW * 8)
        jmp     @AliasBaseDir
@AliasDirectional:
        ; Compute dx = ox - cam_x, dy = oy - cam_y (exact Q2 signed).
        lda     f:WorldPrefetchAliasBuf+4,x
        sec
        sbc     f:WorldPrefetchCamX
        sta     f:WorldPrefetchAliasDx
        lda     f:WorldPrefetchAliasBuf+6,x
        sec
        sbc     f:WorldPrefetchCamY
        sta     f:WorldPrefetchAliasDy
        ; Load signed 8-bit sin/cos for pose low byte.
        lda     1,s                             ; pose
        and     #$00FF
        tax
        RW      a8
        lda     f:CameraAngleSin,x
        sta     f:WorldPrefetchAliasSin
        lda     f:CameraAngleCos,x
        sta     f:WorldPrefetchAliasCos
        RW      a16
        ldx     FX3_R15
        bne     :+
        pla
        rtl
:
        ; fwd = -(mul_s2(dx, cos) + mul_s2(dy, sin))
        lda     f:WorldPrefetchAliasCos
        tay
        lda     f:WorldPrefetchAliasDx
        jsr     WorldPrefetchMulShift2
        sta     WorldPrefetchFwd
        lda     f:WorldPrefetchAliasSin
        tay
        lda     f:WorldPrefetchAliasDy
        jsr     WorldPrefetchMulShift2
        clc
        adc     WorldPrefetchFwd
        eor     #$FFFF
        inc
        sta     WorldPrefetchFwd
        ; right = -(mul_s2(dy, cos) - mul_s2(dx, sin))
        lda     f:WorldPrefetchAliasCos
        tay
        lda     f:WorldPrefetchAliasDy
        jsr     WorldPrefetchMulShift2
        sta     WorldPrefetchRight
        lda     f:WorldPrefetchAliasSin
        tay
        lda     f:WorldPrefetchAliasDx
        jsr     WorldPrefetchMulShift2
        sta     WorldPrefetchSlot
        lda     WorldPrefetchRight
        sec
        sbc     WorldPrefetchSlot
        eor     #$FFFF
        inc
        sta     WorldPrefetchRight
        ldx     FX3_R15
        bne     :+
        pla
        rtl
:
        ; R9 (WorldPrefetchKey): bit1 = fwd < 0, bit0 = right < 0.
        stz     WorldPrefetchKey
        lda     WorldPrefetchFwd
        bpl     @FwdPos
        lda     #2
        sta     WorldPrefetchKey
        lda     #0
        sec
        sbc     WorldPrefetchFwd
        bpl     :+
        lda     #$7FFF
:       sta     WorldPrefetchFwd
@FwdPos:
        lda     WorldPrefetchRight
        bpl     @RightPos
        inc     WorldPrefetchKey
        lda     #0
        sec
        sbc     WorldPrefetchRight
        bpl     :+
        lda     #$7FFF
:       sta     WorldPrefetchRight
@RightPos:
        lda     WorldPrefetchFwd
        ora     WorldPrefetchRight
        bne     @NonZeroVec
        lda     #0                              ; view = 0
        jmp     @HaveView
@NonZeroVec:
        ; Check if right > fwd (right_major -> WorldPrefetchSlot = 1).
        lda     WorldPrefetchFwd
        cmp     WorldPrefetchRight
        bcs     @FwdMajor
        lda     #1
        sta     WorldPrefetchSlot
        ; minor = fwd, major = right
        lda     WorldPrefetchFwd
        ldx     #1393
        jsr     WorldPrefetchMulU16
        lda     WorldPrefetchCmpLo
        pha
        lda     WorldPrefetchCmpHi
        pha
        lda     WorldPrefetchRight
        bra     @CmpMajor
@FwdMajor:
        stz     WorldPrefetchSlot
        ; minor = right, major = fwd
        lda     WorldPrefetchRight
        ldx     #1393
        jsr     WorldPrefetchMulU16
        lda     WorldPrefetchCmpLo
        pha
        lda     WorldPrefetchCmpHi
        pha
        lda     WorldPrefetchFwd
@CmpMajor:
        ldx     #577
        jsr     WorldPrefetchMulU16
        ; Compare stack [minor*1393 hi, lo] >= [WorldPrefetchCmpHi, WorldPrefetchCmpLo].
        pla                                     ; minor*1393 hi
        cmp     WorldPrefetchCmpHi
        bcc     @IsCardinalPop
        bne     @IsDiagonalPop
        pla                                     ; minor*1393 lo
        cmp     WorldPrefetchCmpLo
        bcc     @IsCardinal
        bra     @IsDiagonal
@IsCardinalPop:
        pla
@IsCardinal:
        lda     WorldPrefetchSlot
        bne     @CardRight
        lda     WorldPrefetchKey
        and     #2
        asl                                     ; 0 or 4
        bra     @HaveView
@CardRight:
        lda     WorldPrefetchKey
        and     #1
        asl
        inc
        asl                                     ; 2 or 6
        bra     @HaveView
@IsDiagonalPop:
        pla
@IsDiagonal:
        lda     WorldPrefetchKey
        lsr
        bcc     @DiagPos
        asl                                     ; 0 or 2
        sta     WorldPrefetchSlot
        lda     #6
        sec
        sbc     WorldPrefetchSlot               ; 6 or 4
        inc                                     ; 7 or 5
        bra     @HaveView
@DiagPos:
        asl                                     ; 0 or 2
        inc                                     ; 1 or 3
@HaveView:
        sta     WorldPrefetchSlot               ; view (0..7)
        pla                                     ; saved pose
        xba
        and     #$00FF                          ; row (0..255)
        asl
        asl
        asl
        clc
        adc     WorldPrefetchSlot               ; sprite_id = row*8 + view
        cmp     #$0400
        bcc     @AliasBaseDir
        ; Castle pose packed directory (>= $0400).
        sec
        sbc     #$0400
        sta     WorldPrefetchSlot               ; r2 = sprite_id - $0400
        ldx     WorldPrefetchAliasId
        lda     f:WORLD_PREFETCH_CASTLE_POSE_DIR,x
        and     #$00FF
        asl
        asl
        asl
        clc
        adc     WorldPrefetchSlot               ; entry = base_row*8 + r2
        asl
        sta     WorldPrefetchSlot               ; 2*entry
        asl
        clc
        adc     WorldPrefetchSlot               ; 6*entry
        tax
        lda     f:WORLD_PREFETCH_CASTLE_POSE_DIR+QC_GRUNT_COUNT+256,x
        pha                                     ; w0
        xba
        and     #$00FF
        lsr
        clc
        adc     #$0080
        sta     WorldPrefetchAliasBank
        pla
        and     #$01FF
        .repeat 6
        asl
        .endrepeat
        sta     WorldPrefetchAliasAddr
        lda     f:WORLD_PREFETCH_CASTLE_POSE_DIR+QC_GRUNT_COUNT+256+2,x
        pha
        and     #$00FF
        tax
        RW      a8
        lda     f:WORLD_PREFETCH_CASTLE_POSE_DIR+QC_GRUNT_COUNT,x
        sta     a:.loword(WRMPYA)
        RW      a16
        pla
        xba
        and     #$00FF
        tax
        RW      a8
        lda     f:WORLD_PREFETCH_CASTLE_POSE_DIR+QC_GRUNT_COUNT,x
        sta     a:.loword(WRMPYB)
        RW      a16
        nop
        nop
        lda     a:.loword(RDMPYL)
        bra     @AliasHaveMeta
@AliasBaseDir:
        ; Base 14-byte sprite directory: 14*n = 16*n - 2*n.
        asl
        sta     WorldPrefetchSlot               ; 2n
        asl
        asl
        asl                                     ; 16n
        sec
        sbc     WorldPrefetchSlot               ; 14n
        tax
        lda     f:WORLD_PREFETCH_BASE_SPRITE_DIR,x
        and     #$00FF
        sta     WorldPrefetchAliasBank
        lda     f:WORLD_PREFETCH_BASE_SPRITE_DIR+2,x
        sta     WorldPrefetchAliasAddr
        RW      a8
        lda     f:WORLD_PREFETCH_BASE_SPRITE_DIR+4,x
        sta     a:.loword(WRMPYA)
        lda     f:WORLD_PREFETCH_BASE_SPRITE_DIR+5,x
        sta     a:.loword(WRMPYB)
        RW      a16
        nop
        nop
        lda     a:.loword(RDMPYL)
@AliasHaveMeta:
        ; Validate bytes, bank, and address bounds identically to SpriteStreamFillRequest.
        beq     @AliasSkipTop
.ifdef SPRITE_WRAM_PREFETCH_BYTES
        cmp     #SPRITE_WRAM_PREFETCH_BYTES+1
.else
        cmp     #SPRITE_WRAM_ADMISSION_BYTES+1
.endif
        bcs     @AliasSkipTop
        sta     WorldPrefetchCount
        lda     WorldPrefetchAliasBank
        sec
        sbc     #$0080
        beq     @AliasSkipTop
        cmp     #SPRITE_STREAM_BANK_COUNT
        bcs     @AliasSkipTop
        asl
        asl
        tax
        lda     WorldPrefetchAliasAddr
        bmi     @AliasSkipTop
        clc
        adc     WorldPrefetchCount
        cmp     #$8001
        bcc     @AliasAddrOk
@AliasSkipTop:
        jmp     @AliasAdvance
@AliasAddrOk:
        ; Compute 32-bit MSU archive seek.
        lda     WorldPrefetchAliasAddr
        asl
        clc
        adc     f:SpriteStreamBankTable,x
        sta     playable_archive_seek
        lda     f:SpriteStreamBankTable+2,x
        adc     #0
        sta     playable_archive_seek+2
        ; Check if already present in SpriteStreamWramTags (exact match to SpriteStreamRestoreWram).
        ldy     SpriteStreamWramCount
        beq     @AliasMiss
        ldx     SpriteStreamWramNext
@AliasFind:
        txa
        sec
        sbc     #8
        bpl     :+
        lda     #(SPRITE_WRAM_TAG_SLOTS-1)*8
:
        tax
        lda     f:SpriteStreamWramTags,x
        cmp     WorldPrefetchCount
        bne     @AliasFindNext
        lda     f:SpriteStreamWramTags+2,x
        cmp     playable_archive_seek
        bne     @AliasFindNext
        lda     f:SpriteStreamWramTags+4,x
        cmp     playable_archive_seek+2
        beq     @AliasTagMatch
@AliasFindNext:
        dey
        bne     @AliasFind
        bra     @AliasMiss
@AliasTagMatch:
        lda     f:SpriteStreamWramTags+6,x
        dey
        cpy     SpriteStreamWramPrior
        bcs     @AliasSkipNear                  ; Live hit in current pass!
        cmp     SpriteStreamWramWriteOff
        bcs     @AliasSkipNear                  ; Live hit in surviving prior pass!
        bra     @AliasMiss
@AliasSkipNear:
        jmp     @AliasAdvance
@AliasMiss:
        ; Check GSU running and archive ready/idle before reserving ring space.
        ldx     FX3_R15
        bne     :+
        rtl
:
        RW      a8
        lda     playable_archive_ready
        beq     @AliasSkipA8Near
        lda     playable_archive_busy
        beq     @AliasArchiveIdle
@AliasSkipA8Near:
        RW_forced a16i16
        jmp     @AliasAdvance
@AliasArchiveIdle:
        RW_forced a16i16
        ; Atomically reserve [old_WriteOff .. old_WriteOff + count) in bank-$7F
        ; SpriteStreamWramData BEFORE streaming so mid-stream abort can never
        ; corrupt any live prior-pass tag.
        lda     SpriteStreamWramWriteOff
        sta     WorldPrefetchAliasWOff
        clc
        adc     WorldPrefetchCount
        cmp     SpriteStreamWramLimit
        bcc     @AliasFits
        ; Allow at most one ring wrap at the start of the frame; once we have
        ; streamed >= 1 near alias, stop rather than evicting earlier prefetches.
        lda     WorldPrefetchAliasStreamed
        beq     @AliasTryWrap
        lda     WorldPrefetchAliasCount
        sta     WorldPrefetchAliasIdx
        lda     #$FFFF
        sta     WorldPrefetchAliasNextTok
        rtl
@AliasTryWrap:
.ifdef SPRITE_RESULTS_SLOTS
        lda     f:intermission_phase
        cmp     #2
        lda     #0
        bcc     :+
        lda     #SPRITE_RESULTS_BYTES
:
.else
        lda     #0
.endif
        tay
        clc
        adc     WorldPrefetchCount
        cmp     SpriteStreamWramLimit
        bcs     @AliasSkipNear
        sty     WorldPrefetchAliasWOff
        pha
        lda     SpriteStreamWramCount
        sec
        sbc     SpriteStreamWramPrior
        sta     SpriteStreamWramCount
        sta     SpriteStreamWramPrior
        pla
@AliasFits:
        sta     SpriteStreamWramWriteOff
        lda     WorldPrefetchAliasWOff
        clc
        adc     #.loword(SpriteStreamWramData)
        sta     WorldPrefetchDest
        ; Begin abort-checked MSU-1 stream directly into $7F:WorldPrefetchDest!
        RW      a8
        inc     playable_archive_busy
        ldy     playable_archive_seek
        sty     a:$2000
        ldy     playable_archive_seek+2
        sty     a:$2002
@AliasWaitSeek:
        lda     f:$002000
        bmi     @AliasWaitSeek
        RW      a16
        ldx     WorldPrefetchDest
        lda     WorldPrefetchCount
        pha                                     ; stack: [count]
        lsr
        lsr
        lsr
        tay                                     ; Y = full 8-byte blocks
        phd
        pea     $2000
        pld
        RW      a8
        phb
        lda     #$7F
        pha
        plb
        cpy     #0
        beq     @AliasTail
@AliasBlock:
        sec
        .repeat 8, I
        lda     z:$01
        sta     a:I,x
        adc     z:$01
        bne     @AliasBadPair
        .endrepeat
        RW      a16
        lda     f:FX3_R15
        beq     @AliasAborted
        txa
        adc     #7                              ; Carry still set from last checked pair!
        tax
        RW      a8
        dey
        bne     @AliasBlock
@AliasTail:
        RW      a16
        lda     4,s                             ; saved count (1=DBR, 2..3=D, 4..5=count)
        and     #7
        tay
        RW      a8
        beq     @AliasStreamOk
        sec
@AliasTailByte:
        lda     z:$01
        sta     a:0,x
        adc     z:$01
        bne     @AliasBadPair
        inx
        dey
        bne     @AliasTailByte
        bra     @AliasStreamOk
@AliasSkipA8:
        RW_forced a16i16
        jmp     @AliasAdvance
@AliasAbortEarly:
        rtl
@AliasBadPair:
        RW_assume a8i16
        plb
        pld
        stz     playable_archive_busy
        RW_forced a16i16
        pla
        jmp     @AliasAdvance
@AliasAborted:
        RW_assume a16i16
        plb
        pld
        RW      a8
        stz     playable_archive_busy
        RW      a16
        pla
        rtl                                     ; Do NOT advance AliasIdx; retry next idle window.
@AliasStreamOk:
        RW_forced a8i16
        plb
        pld
        stz     playable_archive_busy
        RW      a16
        pla                                     ; discard saved count
        ; Publish validated tag into SpriteStreamWramTags (identical to SpriteStreamRememberWram).
        lda     SpriteStreamWramCount
        cmp     #SPRITE_WRAM_TAG_SLOTS
        bcs     @AliasReplace
        inc     SpriteStreamWramCount
        bra     @AliasTagAdv
@AliasReplace:
        lda     SpriteStreamWramPrior
        beq     @AliasTagAdv
        dec     SpriteStreamWramPrior
@AliasTagAdv:
        ldx     SpriteStreamWramNext
        txa
        clc
        adc     #8
        cmp     #SPRITE_WRAM_TAG_SLOTS*8
        bcc     :+
        lda     #0
:
        sta     SpriteStreamWramNext
        lda     playable_archive_seek
        sta     f:SpriteStreamWramTags+2,x
        lda     playable_archive_seek+2
        sta     f:SpriteStreamWramTags+4,x
        lda     WorldPrefetchAliasWOff
        sta     f:SpriteStreamWramTags+6,x
        lda     WorldPrefetchCount
        sta     f:SpriteStreamWramTags,x
        inc     WorldPrefetchAliasStreamed
@AliasAdvance:
        inc     WorldPrefetchAliasIdx
        rtl


; Exact signed 16x8 multiply arithmetic-right-shifted by 2: (int16(A) * int8(Y_lo)) >> 2.
; Matches GSU BSP_SIGNED_MUL_SHIFT ..., 2 bit-for-bit.
WorldPrefetchMulShift2:
        RW_assume a16i16
        stz     WorldPrefetchMulSign
        cmp     #0
        bpl     @APos
        inc     WorldPrefetchMulSign
        eor     #$FFFF
        inc
@APos:
        sta     WorldPrefetchMulA
        tya
        and     #$00FF
        bit     #$0080
        beq     @BPos
        inc     WorldPrefetchMulSign
        eor     #$00FF
        inc
        and     #$00FF
@BPos:
        sta     WorldPrefetchMulB               ; 0..128
        ; Hardware 8x8 unsigned: lo = A_lo * B, hi = A_hi * B.
        RW      a8
        sta     a:.loword(WRMPYA)
        lda     WorldPrefetchMulA
        sta     a:.loword(WRMPYB)
        nop
        nop
        nop
        RW      a16
        lda     a:.loword(RDMPYL)
        pha                                     ; lo16
        RW      a8
        lda     WorldPrefetchMulB
        sta     a:.loword(WRMPYA)
        lda     WorldPrefetchMulA+1
        sta     a:.loword(WRMPYB)
        nop
        nop
        nop
        RW      a16
        lda     a:.loword(RDMPYL)               ; hi16 (shifted << 8 in 24-bit prod)
        xba
        pha
        and     #$FF00
        clc
        adc     3,s                             ; prod_lo16 = (hi_lo << 8) + lo16
        sta     3,s
        pla
        and     #$00FF
        adc     #0                              ; prod_hi8
        ; Now 24-bit unsigned prod = (A << 16) | 1,s.
        tax                                     ; X = prod_hi8
        lda     WorldPrefetchMulSign
        and     #1
        bne     @NegShift
        ; Positive: floor(prod / 4) = prod >> 2.
        txa
        lsr
        pla
        ror
        pha
        txa
        lsr
        lsr
        pla
        ror
        rts
@NegShift:
        ; Negative: floor(-prod / 4) = -ceil(prod / 4) = -((prod + 3) >> 2).
        pla
        clc
        adc     #3
        pha
        txa
        adc     #0
        tax
        lsr
        pla
        ror
        pha
        txa
        lsr
        lsr
        pla
        ror
        eor     #$FFFF
        inc
        rts


; Exact unsigned 16x16 -> 32 multiply: A (16-bit) * X (16-bit) -> WorldPrefetchCmpHi:Lo.
WorldPrefetchMulU16:
        RW_assume a16i16
        sta     WorldPrefetchMulA
        stx     WorldPrefetchMulB
        ; p0 = A_lo * B_lo
        RW      a8
        lda     WorldPrefetchMulA
        sta     a:.loword(WRMPYA)
        lda     WorldPrefetchMulB
        sta     a:.loword(WRMPYB)
        nop
        nop
        nop
        RW      a16
        lda     a:.loword(RDMPYL)
        sta     WorldPrefetchCmpLo
        stz     WorldPrefetchCmpHi
        ; p1 = A_hi * B_lo (<< 8)
        RW      a8
        lda     WorldPrefetchMulA+1
        sta     a:.loword(WRMPYA)
        lda     WorldPrefetchMulB
        sta     a:.loword(WRMPYB)
        nop
        nop
        nop
        RW      a16
        lda     a:.loword(RDMPYL)
        jsr     @AddMid8
        ; p2 = A_lo * B_hi (<< 8)
        RW      a8
        lda     WorldPrefetchMulA
        sta     a:.loword(WRMPYA)
        lda     WorldPrefetchMulB+1
        sta     a:.loword(WRMPYB)
        nop
        nop
        nop
        RW      a16
        lda     a:.loword(RDMPYL)
        jsr     @AddMid8
        ; p3 = A_hi * B_hi (<< 16)
        RW      a8
        lda     WorldPrefetchMulA+1
        sta     a:.loword(WRMPYA)
        lda     WorldPrefetchMulB+1
        sta     a:.loword(WRMPYB)
        nop
        nop
        nop
        RW      a16
        lda     a:.loword(RDMPYL)
        clc
        adc     WorldPrefetchCmpHi
        sta     WorldPrefetchCmpHi
        rts
@AddMid8:
        pha
        xba
        and     #$FF00
        clc
        adc     WorldPrefetchCmpLo
        sta     WorldPrefetchCmpLo
        pla
        xba
        and     #$00FF
        adc     WorldPrefetchCmpHi
        sta     WorldPrefetchCmpHi
        rts
.endif

.endif
