; ROM templates for cached X3 Flat projective brush edges (copied into
; TextureCacheActiveEdgeShaded ($DE00) via MVN by InstallFlatBrushX3).
.ifdef FLAT_BRUSH_X3_CACHED_EDGE
.pushseg
.segment "GSU_SKY_ROM_CODE"
        DEFINE_FLAT_BRUSH_PROJECTIVE_EDGE
.export FlatBrushPerspectivePatch, FlatBrushPerspectivePatchEnd
.export FlatBrushDepthPatch, FlatBrushDepthPatchEnd, FlatBrushXOrderGoto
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
.assert ((TextureShadeIntersectScaleFactor - TextureStageLightmapRow) - (@ScaleBra - FlatBrushPerspectivePatch) - 2) >= -128 && ((TextureShadeIntersectScaleFactor - TextureStageLightmapRow) - (@ScaleBra - FlatBrushPerspectivePatch) - 2) <= 127, error, "X3 FlatBrushPerspectivePatch scale branch out of range"
@SkipDepth:
@ScreenBra:
        .byte   $05, <((TextureShadeIntersectScreenX - TextureStageLightmapRow) - (@ScreenBra - FlatBrushPerspectivePatch) - 2)
        nop
.assert ((TextureShadeIntersectScreenX - TextureStageLightmapRow) - (@ScreenBra - FlatBrushPerspectivePatch) - 2) >= -128 && ((TextureShadeIntersectScreenX - TextureStageLightmapRow) - (@ScreenBra - FlatBrushPerspectivePatch) - 2) <= 127, error, "X3 FlatBrushPerspectivePatch screen branch out of range"
  .ifdef PLAYABLE_E1M1_X3_WORLD_CLIP
FlatBrushReverseBranchCached:
@BplXOrder:
        .byte   $0A, <((TextureShadeIntersectScaledAttributes + 9 - TextureStageLightmapRow) - (@BplXOrder - FlatBrushPerspectivePatch) - 2)
        nop
.assert ((TextureShadeIntersectScaledAttributes + 9 - TextureStageLightmapRow) - (@BplXOrder - FlatBrushPerspectivePatch) - 2) >= -128 && ((TextureShadeIntersectScaledAttributes + 9 - TextureStageLightmapRow) - (@BplXOrder - FlatBrushPerspectivePatch) - 2) <= 127, error, "X3 FlatBrushReverseBranchCached XOrder branch out of range"
        GSU_ABSOLUTE_GOTO BrushArbiterReverseSwap
.assert FlatBrushReverseBranchCached - FlatBrushPerspectivePatch = 23, error, "FlatBrushReverseBranchCached offset changed"
  .endif
FlatBrushPerspectivePatchEnd:
.assert FlatBrushPerspectivePatchEnd - FlatBrushPerspectivePatch <= 32, error, "FlatBrushPerspectivePatch exceeds TextureStageLightmapRow slot"
FlatBrushDepthPatch:
  .ifndef PLAYABLE_E1M1_X3_WORLD_CLIP
        sub     R0
        sm      (TEXTURE_EDGE_S), R0
        sm      (TEXTURE_EDGE_T), R0
        GSU_ABSOLUTE_GOTO TextureShadeIntersectScreenX
  .else
@DepthScreenBra:
        .byte   $05, <((TextureShadeIntersectScreenX - TextureShadeIntersectScaledAttributes) - (@DepthScreenBra - FlatBrushDepthPatch) - 2)
        nop
.assert ((TextureShadeIntersectScreenX - TextureShadeIntersectScaledAttributes) - (@DepthScreenBra - FlatBrushDepthPatch) - 2) >= -128 && ((TextureShadeIntersectScreenX - TextureShadeIntersectScaledAttributes) - (@DepthScreenBra - FlatBrushDepthPatch) - 2) <= 127, error, "X3 FlatBrushDepthPatch screen branch out of range"
  .endif
FlatBrushConstantEdgeCached:
  .ifdef PLAYABLE_E1M1_X3_WORLD_CLIP
        move    R12, R1
        move    R0, R4
        ret
  .else
        sub     R0
        sm      (TEXTURE_EDGE_S), R0
        sm      (TEXTURE_EDGE_T), R0
        sm      (TEXTURE_EDGE_SHADE), R1
        move    R0, R4
        ret
        nop
  .endif
  .ifdef PLAYABLE_E1M1_X3_WORLD_CLIP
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
  .endif
FlatBrushDepthPatchEnd:
  .ifdef PLAYABLE_E1M1_X3_WORLD_CLIP
.assert FlatBrushXOrderCached - FlatBrushDepthPatch = 9, error, "X3 FlatBrushXOrderCached offset changed"
  .endif
.assert FlatBrushDepthPatchEnd - FlatBrushDepthPatch <= $35, error, "FlatBrushDepthPatch exceeds TextureShadeIntersectScaledAttributes slot"
  .ifdef PLAYABLE_E1M1_X3_WORLD_CLIP
FlatBrushXOrderGoto:
        GSU_ABSOLUTE_GOTO TextureShadeIntersectScaledAttributes + (FlatBrushXOrderCached - FlatBrushDepthPatch)
.export FlatBrushX3OrigLmR8
FlatBrushX3OrigLmR8:
        lm      R8, (TEXTURE_EDGE_S)
.assert * - FlatBrushX3OrigLmR8 = 3, error, "Expected 3-byte LMS encoding for lm R8, (TEXTURE_EDGE_S)"
  .endif
.popseg
.endif
