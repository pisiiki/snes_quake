; Tight buffered replay loop for fixed-T4 world rows when READ_PTR is non-zero.
; Entered once per face/chunk with R10 = #TEXTURE_REPLAY_BOUNDS. Empty rows stay
; register-resident (R10=cursor, R2=Y, R4=remaining) with zero RAM writes; drawn
; rows publish state once and reuse R2 without reloading CONVEX_RASTER_Y.
T4ReplayBufferedRows:
.if .defined(PLAYABLE_PAIRED_WORLD_CODE) && ((BSP_RENDER_SCALE = 2) || ((BSP_RENDER_SCALE = 3) && .defined(PLAYABLE_E1M1_SHADED_PROJECTOR))) && .defined(PLAYABLE_PAIRED_CACHED_SHORT_SPANS) && .defined(PLAYABLE_PAIRED_TEXEL_REUSE) && (BSP_COMPOSED_CACHE_SELECTED_FACE_COUNT = 0) && .defined(PLAYABLE_SHORT_LIGHTMAP_CARRY) && .defined(PLAYABLE_PAIRED_FAST_INTERPOLATION) && .defined(BSP_WORLD_LIGHTMAP_CLOSED_GRID_PROVEN) && (BSP_WORLD_LIGHTMAP_CLOSED_GRID_PROVEN <> 0)
        iwt     R0, #T4ReplayBufferedNext
        sm      (TEXTURE_SPAN_RETURN), R0
  .ifdef PLAYABLE_EMPTY_COMPOSED
        lm      R2, (CONVEX_RASTER_Y)
        lm      R4, (TEXTURE_LIGHTMAP_FAST_ROUTINE)
        lm      R5, (TEXTURE_SIGN_SHADE)
        lm      R0, (TEXTURE_ROM_BANK)
        romb
        moves   R5, R5
        bpl     @NotRejected
        nop
        GSU_ABSOLUTE_GOTO T4ReplayOrdinaryEnter
@NotRejected:
        beq     T4ReplayBufferedScan
        nop
        GSU_ABSOLUTE_GOTO T4ReplayPairedFirstRow
  .else
        lm      R2, (CONVEX_RASTER_Y)
        lm      R4, (TEXTURE_LIGHTMAP_FAST_ROUTINE)
  .endif
.else
        lm      R2, (CONVEX_RASTER_Y)
        lm      R4, (TEXTURE_LIGHTMAP_FAST_ROUTINE)
.endif
T4ReplayBufferedScan:
        movew   R1, (R10)
        inc     R10
        inc     R10
        movew   R3, (R10)
        inc     R10
        from    R3
        to      R6
        sub     R1
        bmi     T4ReplayBufferedEmpty
        inc     R10
.if .defined(PLAYABLE_PAIRED_WORLD_CODE) && ((BSP_RENDER_SCALE = 2) || ((BSP_RENDER_SCALE = 3) && .defined(PLAYABLE_E1M1_SHADED_PROJECTOR))) && .defined(PLAYABLE_PAIRED_CACHED_SHORT_SPANS) && .defined(PLAYABLE_PAIRED_TEXEL_REUSE) && (BSP_COMPOSED_CACHE_SELECTED_FACE_COUNT = 0) && .defined(PLAYABLE_SHORT_LIGHTMAP_CARRY) && .defined(PLAYABLE_PAIRED_FAST_INTERPOLATION) && .defined(BSP_WORLD_LIGHTMAP_CLOSED_GRID_PROVEN) && (BSP_WORLD_LIGHTMAP_CLOSED_GRID_PROVEN <> 0)
        ; Preload TEXTURE_PLOT_Y before the sm burst to avoid sm->moveb stalls.
        iwt     R5, #GSU_TEXTURE_COORD_MAP_OFFSET
        with    R5
        add     R2
        moveb   R0, (R5)
        sm      (CONVEX_FORWARD_PTR), R10
        sm      (CONVEX_RASTER_Y), R2
        sm      (TEXTURE_LIGHTMAP_FAST_ROUTINE), R4
T4ReplayBufferedDraw:
        sm      (TEXTURE_SPAN_X), R1
        sm      (TEXTURE_SPAN_END_X), R3
        sm      (TEXTURE_PLOT_Y), R0
  .ifdef PLAYABLE_EMPTY_COMPOSED
        ; TEXTURE_SIGN_SHADE == 0 on untried faces (rejected/paired hoisted to chunk entry).
    .ifdef PLAYABLE_PAIRED_CARRY_TABLE
        ; Multi-row chunks (>= 2 rows left) amortize WorldPairedPrepareROM on
        ; their first non-empty row, eliminating apex-row uncached ordinary setup
        ; and TexturePrimeLightmapCache evictions. Test R4 first (~90% taken).
        from    R4
        sub     #2
        bcs     WorldPairedPrepare
        nop
    .endif
        from    R6
    .if BSP_RENDER_SCALE = 3
        sub     #4
    .else
        sub     #(PLAYABLE_PAIRED_MIN_SPAN_WIDTH - 1)
    .endif
        bcs     WorldPairedPrepare
        nop
@Ordinary:
        GSU_ABSOLUTE_GOTO TextureOrdinaryBufferedFast
  .else
        GSU_ABSOLUTE_GOTO WorldPairedSpanAdmitProvenR6
  .endif
.else
        sm      (CONVEX_FORWARD_PTR), R10
        sm      (CONVEX_RASTER_Y), R2
        sm      (TEXTURE_LIGHTMAP_FAST_ROUTINE), R4
T4ReplayBufferedDraw:
  .if !(.defined(BSP_WORLD_LIGHTMAP_CLOSED_GRID_PROVEN) && (BSP_WORLD_LIGHTMAP_CLOSED_GRID_PROVEN <> 0))
        move    R0, #0
        sm      (LIGHTMAP_BLOCK_FAST), R0
  .endif
        sm      (TEXTURE_SPAN_X), R1
        sm      (TEXTURE_SPAN_END_X), R3
        jal     TextureDrawSpanLightmappedPrepared
.endif
T4ReplayBufferedNext:
        lm      R2, (CONVEX_RASTER_Y)
        lm      R10, (CONVEX_FORWARD_PTR)
        lm      R4, (TEXTURE_LIGHTMAP_FAST_ROUTINE)
T4ReplayBufferedEmpty:
        dec     R4
        bne     T4ReplayBufferedScan
        inc     R2
T4ReplayBufferedExit:
        sm      (CONVEX_RASTER_Y), R2
