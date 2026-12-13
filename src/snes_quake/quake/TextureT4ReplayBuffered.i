; Tight buffered replay loop for fixed-T4 world rows when READ_PTR is non-zero.
; Entered once per face/chunk with R10 = #TEXTURE_REPLAY_BOUNDS. Empty rows stay
; register-resident (R10=cursor, R2=Y, R4=remaining) with zero RAM writes; drawn
; rows publish state once and reuse R2 without reloading CONVEX_RASTER_Y.
T4ReplayBufferedRows:
.if .defined(PLAYABLE_PAIRED_WORLD_CODE) && ((BSP_RENDER_SCALE = 2) || ((BSP_RENDER_SCALE = 3) && .defined(PLAYABLE_E1M1_SHADED_PROJECTOR))) && .defined(PLAYABLE_PAIRED_CACHED_SHORT_SPANS) && .defined(PLAYABLE_PAIRED_TEXEL_REUSE) && (BSP_COMPOSED_CACHE_SELECTED_FACE_COUNT = 0) && .defined(PLAYABLE_SHORT_LIGHTMAP_CARRY) && .defined(PLAYABLE_PAIRED_FAST_INTERPOLATION) && .defined(BSP_WORLD_LIGHTMAP_CLOSED_GRID_PROVEN) && (BSP_WORLD_LIGHTMAP_CLOSED_GRID_PROVEN <> 0)
        iwt     R0, #T4ReplayBufferedNext
        sm      (TEXTURE_SPAN_RETURN), R0
  .ifdef PLAYABLE_EMPTY_COMPOSED
        lm      R0, (TEXTURE_ROM_BANK)
        romb
  .endif
.endif
        lm      R2, (CONVEX_RASTER_Y)
        lm      R4, (TEXTURE_LIGHTMAP_FAST_ROUTINE)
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
.if .defined(PLAYABLE_PAIRED_WORLD_CODE) && ((BSP_RENDER_SCALE = 2) || ((BSP_RENDER_SCALE = 3) && .defined(PLAYABLE_E1M1_SHADED_PROJECTOR))) && .defined(PLAYABLE_PAIRED_CACHED_SHORT_SPANS) && .defined(PLAYABLE_PAIRED_TEXEL_REUSE) && (BSP_COMPOSED_CACHE_SELECTED_FACE_COUNT = 0) && .defined(PLAYABLE_SHORT_LIGHTMAP_CARRY) && .defined(PLAYABLE_PAIRED_FAST_INTERPOLATION) && .defined(BSP_WORLD_LIGHTMAP_CLOSED_GRID_PROVEN) && (BSP_WORLD_LIGHTMAP_CLOSED_GRID_PROVEN <> 0)
        iwt     R10, #GSU_TEXTURE_COORD_MAP_OFFSET
        with    R10
        add     R2
        moveb   R0, (R10)
        sm      (TEXTURE_PLOT_Y), R0
        GSU_ABSOLUTE_GOTO WorldPairedSpanAdmitProvenR6
.else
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
