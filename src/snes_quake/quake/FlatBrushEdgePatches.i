; Templates for Flat projective brush edges copied into TextureCacheActiveEdgeShaded
; ($DE00) by FlatBrushCode.s so flat-mode dynamic brushes run 100% cached.
.if .defined(PLAYABLE_FLAT_BRUSH_PROJECTIVE_EDGE) && (BSP_RENDER_SCALE = 2)
  .ifdef PLAYABLE_MAP_ID
    .if (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID)
.pushseg
.segment "RODATA"
.export FlatBrushPerspectivePatch, FlatBrushPerspectivePatchEnd

FlatBrushPerspectivePatch:
        ; Disjoint Flat brush staging sets TEXTURE_BLOCK_END_S=2 (vs 0 when depth is needed);
        ; dec R0 leaves sign=0 for 2 and sign=1 for 0, saving 1 byte and 1 cycle per edge.
        lm      R0, (TEXTURE_BLOCK_END_S)
        dec     R0
        bpl     @SkipDepth
        nop
        iwt     R13, #TextureEdgePerspectiveLookupPrepared
        jal     TexturePerspectiveFactorQ12Products
        move    R6, R3
@ScaleBra:
        .byte   $05, <((TextureShadeIntersectScaleFactor - TextureStageLightmapRow) - (@ScaleBra - FlatBrushPerspectivePatch) - 2)
        nop
.assert ((TextureShadeIntersectScaleFactor - TextureStageLightmapRow) - (@ScaleBra - FlatBrushPerspectivePatch) - 2) >= -128 && ((TextureShadeIntersectScaleFactor - TextureStageLightmapRow) - (@ScaleBra - FlatBrushPerspectivePatch) - 2) <= 127, error, "FlatBrushPerspectivePatch scale branch out of range"
@SkipDepth:
@ScreenBra:
        .byte   $05, <((TextureShadeIntersectScreenX - TextureStageLightmapRow) - (@ScreenBra - FlatBrushPerspectivePatch) - 2)
        nop
.assert ((TextureShadeIntersectScreenX - TextureStageLightmapRow) - (@ScreenBra - FlatBrushPerspectivePatch) - 2) >= -128 && ((TextureShadeIntersectScreenX - TextureStageLightmapRow) - (@ScreenBra - FlatBrushPerspectivePatch) - 2) <= 127, error, "FlatBrushPerspectivePatch screen branch out of range"
FlatBrushReverseBranchCached:
@BplXOrder:
        .byte   $0A, <((TextureShadeIntersectScaledAttributes + 11 - TextureStageLightmapRow) - (@BplXOrder - FlatBrushPerspectivePatch) - 2)
        nop
.assert ((TextureShadeIntersectScaledAttributes + 11 - TextureStageLightmapRow) - (@BplXOrder - FlatBrushPerspectivePatch) - 2) >= -128 && ((TextureShadeIntersectScaledAttributes + 11 - TextureStageLightmapRow) - (@BplXOrder - FlatBrushPerspectivePatch) - 2) <= 127, error, "FlatBrushReverseBranchCached XOrder branch out of range"
        GSU_ABSOLUTE_GOTO BrushArbiterReverseSwap
FlatBrushPerspectivePatchEnd:
.assert FlatBrushReverseBranchCached - FlatBrushPerspectivePatch = 23, error, "FlatBrushReverseBranchCached offset changed"
.assert FlatBrushPerspectivePatchEnd - FlatBrushPerspectivePatch <= 32, error, "FlatBrushPerspectivePatch exceeds TextureStageLightmapRow slot"
.popseg
.pushseg
.segment "GSU_LIGHTMAP_UNPACK_ROM_CODE"
.export FlatBrushDepthPatch, FlatBrushDepthPatchEnd, FlatBrushX2OrigLmS, FlatBrushXOrderGoto

FlatBrushDepthPatch:
        ; TextureShadeIntersectScaledDepth already stored TEXTURE_EDGE_SHADE;
        ; pass depth live in R12 for FlatBrushForward/ReverseIntersectCached.
        move    R12, R5
@DepthScreenBra:
        .byte   $05, <((TextureShadeIntersectScreenX - TextureShadeIntersectScaledAttributes) - (@DepthScreenBra - FlatBrushDepthPatch) - 2)
        nop
.assert ((TextureShadeIntersectScreenX - TextureShadeIntersectScaledAttributes) - (@DepthScreenBra - FlatBrushDepthPatch) - 2) >= -128 && ((TextureShadeIntersectScreenX - TextureShadeIntersectScaledAttributes) - (@DepthScreenBra - FlatBrushDepthPatch) - 2) <= 127, error, "FlatBrushDepthPatch screen branch out of range"
FlatBrushConstantEdgeCached:
        move    R12, R1
        move    R0, R4
        ret
FlatBrushXOrderCached:
        lm      R11, (BRUSH_ARB_SPAN_RETURN)
        ibt     R0, #59
        add     R6
        bpl     @FirstPos
        add     R0
        sub     R0
@FirstPos:
        to      R1
        hib
        ibt     R0, #60
        from    R7
        sub     R0
        bmi     @NoSpan
        add     R0
        to      R3
        hib
        ibt     R0, #BSP_VIEW_WIDTH-1
        sub     R3
        bpl     @LastReady
        nop
        ibt     R3, #BSP_VIEW_WIDTH-1
@LastReady:
        from    R3
        sub     R1
        bmi     @NoSpan
        nop
        jmp     R11
        inc     R0
@NoSpan:
        jmp     R11
        sub     R0
FlatBrushDepthPatchEnd:
.assert FlatBrushConstantEdgeCached - FlatBrushDepthPatch = 5, error, "FlatBrushConstantEdgeCached offset changed"
.assert FlatBrushXOrderCached - FlatBrushDepthPatch = 11, error, "FlatBrushXOrderCached offset changed"
.assert FlatBrushDepthPatchEnd - FlatBrushDepthPatch <= $35, error, "FlatBrushDepthPatch exceeds TextureShadeIntersectScaledAttributes slot"
FlatBrushXOrderGoto:
        GSU_ABSOLUTE_GOTO TextureShadeIntersectScaledAttributes + (FlatBrushXOrderCached - FlatBrushDepthPatch)
FlatBrushX2OrigLmS:
        lm      R2, (TEXTURE_EDGE_S)
.popseg
    .endif
  .endif
.endif
