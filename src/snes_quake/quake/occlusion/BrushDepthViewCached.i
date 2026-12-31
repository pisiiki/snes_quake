  .if .defined(PLAYABLE_MAP_ID) && .defined(BRUSH_SINGLE_BANK_STREAMS) && ((BSP_RENDER_SCALE = 3) || (PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_E1M1_SHADED_PROJECTOR)))
BRUSH_DEPTH_VIEW_CACHED = 1
    .if (.defined(PLAYABLE_E1M1_CULL_STREAMED_ALIAS) && (BSP_RENDER_SCALE = 2)) || (.defined(PLAYABLE_E1M1_X3_WORLD_CLIP) && (BSP_RENDER_SCALE = 3))
OCCLUSION_MASK_RAM_BRUSH_SCAN = 1
    .endif
  .endif
  .ifdef BRUSH_DEPTH_VIEW_CACHED
        ; Run single-pass brush depth-view setup uncached (5c/B vs 6c/B cold refill),
        ; then anchor CACHE on the 16-byte-aligned vertex loop so only the loop
        ; refills cache lines while keeping the entire function <= $ED00/$ED16.
    .if .defined(PLAYABLE_FLAT_BRUSH_MATERIAL) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_E1M1_X3_WORLD_CLIP))
        .export BrushBuildDepthView
    .endif
BrushBuildDepthView:
        lm      R3, (BRUSH_FRAGMENT_FIRST_VERTEX_LO)
        lm      R13, (BRUSH_FRAGMENT_VERTEX_COUNT)
        ; Reuse dead low-RAM BRUSH_FRAGMENT_FIRST_VERTEX_LO for R11 so save and
        ; restore assemble as 2-byte SMS/LMS.
        sm      (BRUSH_FRAGMENT_FIRST_VERTEX_LO), R11
        .assert BSP_BRUSH_FRAGMENT_VERTICES_FIRST_BANK < 128, error, "Brush vertex first bank exceeds IBT range"
        ibt     R0, #BSP_BRUSH_FRAGMENT_VERTICES_FIRST_BANK
        romb
        .assert BSP_BRUSH_FRAGMENT_VERTICES_ROM_ADDRESS = $8000, error, "Compact vertex ROM offset requires $8000 base"
        from    R3
        add     R3
        add     R0
        iwt     R4, #BSP_BRUSH_FRAGMENT_VERTICES_ROM_ADDRESS
        to      R14                     ; gsu-lint: allow-r14-rom-buffer
        or      R4
        sm      (CONVEX_OUTPUT_COUNT), R13
        iwt     R9, #TEXTURE_VIEW_A
        iwt     R8, #$0F00
        bra     BrushDepthVertexLoopCached
        nop
        .align  GSU_CACHE_LINE_BYTES, $01
BrushDepthVertexLoopCached:
        cache
BrushDepthVertLoop:
        BSP_ROM_LOAD_WORD_R0 R4
    .if .defined(GSU_PLATFORM_HEIGHTS) && !.defined(QC_E1M2_MOTION)
        BSP_ROM_LOAD_WORD_R0 R7
        moves   R0, R7
        bmi     @DepthVertPlatform
        add     R0
        bpl     @DepthVertPlatformDone
        nop
@DepthVertPlatform:
        jal     BrushResolvePlatformVertex
@DepthVertPlatformDone:
        move    R1, R4
        from    R4
        to      R2
        hib
        move    R3, R7
        with    R7
        hib
    .else
        ; Interleave R4 unpack between R4 and R7 loads to hide ROM-buffer latency.
        move    R1, R4
        from    R4
        to      R2
        hib
        BSP_ROM_LOAD_WORD_R0 R7
    .ifdef QC_E1M2_MOTION
        ; Keep moving-slot vertex loops 100% cached in $EC90..$ED15; only ~11%
        ; of moving-slot vertices carry mover tags ($C000/$8000/$4000).
        moves   R0, R7
        bmi     BrushDepthVertPlatform
        add     R0                      ; Delay slot: shift tag bit 14 into sign.
        bmi     BrushDepthVertPlatform
        nop
BrushDepthVertPlatformDone:
    .endif
        move    R3, R7
        with    R7
        hib
    .endif
        link    #3
        bra     ClipTransformPackedQ2Coordinates
        nop
        stw     (R9)
        move    R1, R0
        inc     R9
        inc     R9
        move    R2, R10
        movew   (R9), R2
        inc     R9
        link    #4
        GSU_ABSOLUTE_GOTO BrushDepthClassifyStorePlanes, shared_delay
        inc     R9
        dec     R13
        bne     BrushDepthVertLoop
        nop
BrushDepthViewDone:
        lm      R11, (BRUSH_FRAGMENT_FIRST_VERTEX_LO)
        from    R8
        lob
        sm      (TEXTURE_CLIP_OUTCODE), R0
        from    R8
        hib
        sm      (TEXTURE_CLIP_AND_OUTCODE), R0
        sm      (CONVEX_OUTPUT_CURSOR), R9
        ret
    .ifdef QC_E1M2_MOTION
BrushDepthVertPlatform:
        lm      R0, (BRUSH_CURRENT_SLOT_MOVING)
        add     R0
        bcc     BrushDepthVertPlatformDone
        nop
        jal     BrushResolvePlatformVertex
        move    R1, R4
        from    R4
        to      R2
        hib
        bra     BrushDepthVertPlatformDone
        nop
        .assert .loword(*) <= $ED16, lderror, "BrushBuildDepthView exceeded $EC90..$ED15 cache slot"
    .else
        .assert .loword(*) <= $ED00, lderror, "BrushBuildDepthView escaped 7-line $EC90..$ECFF cache span"
    .endif
  .elseif .defined(BRUSH_SINGLE_BANK_STREAMS)
        ; Co-locate the single-bank depth-view vertex loop in the remaining
        ; padding before ClipTransformPackedQ2Registers so the full loop,
        ; packed transform, and outcode store stay 100% cached in one window.
        .align  GSU_CACHE_LINE_BYTES, $01
BrushDepthVertexLoopCached:
        cache
@DepthVertLoop:
        BSP_ROM_LOAD_WORD R4
        BSP_ROM_LOAD_WORD R7
    .if .defined(GSU_PLATFORM_HEIGHTS) || .defined(QC_E1M2_MOTION)
        moves   R0, R7
        bmi     @DepthVertPlatform
        add     R0
        bpl     @DepthVertPlatformDone
        nop
@DepthVertPlatform:
        jal     BrushResolvePlatformVertex
@DepthVertPlatformDone:
    .endif
        jal     ClipTransformPackedQ2RegistersNoCache
        jal     BrushDepthClassifyStore
        dec     R13
        bne     @DepthVertLoop
        nop
        GSU_ABSOLUTE_GOTO BrushDepthViewDone
  .endif
