; ROM templates for cached X3 Flat projective brush edges (copied into
; TextureCacheActiveEdgeShaded ($DE00) via MVN by InstallFlatBrushX3).
.ifdef FLAT_BRUSH_X3_CACHED_EDGE
.pushseg
.segment "GSU_SKY_ROM_CODE"
        DEFINE_FLAT_BRUSH_PROJECTIVE_EDGE
.export FlatBrushPerspectivePatch, FlatBrushPerspectivePatchEnd
.export FlatBrushDepthPatch, FlatBrushDepthPatchEnd
FlatBrushPerspectivePatch:
        iwt     R13, #TextureEdgePerspectiveLookupPrepared
        jal     TexturePerspectiveFactorQ12Products
        move    R6, R3
        GSU_ABSOLUTE_GOTO TextureShadeIntersectScaleFactor
FlatBrushPerspectivePatchEnd:
.assert FlatBrushPerspectivePatchEnd - FlatBrushPerspectivePatch <= 32, error, "FlatBrushPerspectivePatch exceeds TextureStageLightmapRow slot"
FlatBrushDepthPatch:
  .ifndef PLAYABLE_E1M1_X3_WORLD_CLIP
        sub     R0
        sm      (TEXTURE_EDGE_S), R0
        sm      (TEXTURE_EDGE_T), R0
  .endif
        GSU_ABSOLUTE_GOTO TextureShadeIntersectScreenX
FlatBrushConstantEdgeCached:
  .ifdef PLAYABLE_E1M1_X3_WORLD_CLIP
        move    R12, R1
  .else
        sub     R0
        sm      (TEXTURE_EDGE_S), R0
        sm      (TEXTURE_EDGE_T), R0
        sm      (TEXTURE_EDGE_SHADE), R1
  .endif
        move    R0, R4
        ret
        nop
FlatBrushDepthPatchEnd:
.assert FlatBrushDepthPatchEnd - FlatBrushDepthPatch <= $35, error, "FlatBrushDepthPatch exceeds TextureShadeIntersectScaledAttributes slot"
  .ifdef PLAYABLE_E1M1_X3_WORLD_CLIP
.export FlatBrushX3OrigLmR8
FlatBrushX3OrigLmR8:
        lm      R8, (TEXTURE_EDGE_S)
.assert * - FlatBrushX3OrigLmR8 = 3, error, "Expected 3-byte LMS encoding for lm R8, (TEXTURE_EDGE_S)"
  .endif
.popseg
.endif
