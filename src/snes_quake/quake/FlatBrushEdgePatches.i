; Templates for Flat projective brush edges copied into TextureCacheActiveEdgeShaded
; ($DE00) by FlatBrushCode.s so flat-mode dynamic brushes run 100% cached.
.if .defined(PLAYABLE_FLAT_BRUSH_PROJECTIVE_EDGE) && (BSP_RENDER_SCALE = 2)
.export FlatBrushPerspectivePatch, FlatBrushPerspectivePatchEnd
.export FlatBrushDepthPatch, FlatBrushDepthPatchEnd, FlatBrushX2OrigLmS

FlatBrushPerspectivePatch:
        iwt     R13, #TextureEdgePerspectiveLookupPrepared
        jal     TexturePerspectiveFactorQ12Products
        move    R6, R3
        GSU_ABSOLUTE_GOTO TextureShadeIntersectScaleFactor
FlatBrushPerspectivePatchEnd:
.assert FlatBrushPerspectivePatchEnd - FlatBrushPerspectivePatch <= 32, error, "FlatBrushPerspectivePatch exceeds TextureStageLightmapRow slot"

FlatBrushDepthPatch:
        ; TextureShadeIntersectScaledDepth already stored TEXTURE_EDGE_SHADE;
        ; Flat brushes never consume S or T, so jump straight to screen X.
        GSU_ABSOLUTE_GOTO TextureShadeIntersectScreenX
FlatBrushConstantEdgeCached:
        ; Both endpoint deltas are zero. Flat X2 skips TEXTURE_EDGE_S/T via
        ; FlatBrushForward/ReverseSkipSTSite, so stay 100% inside the cache.
        sm      (TEXTURE_EDGE_SHADE), R1
        move    R0, R4
        ret
        nop
FlatBrushDepthPatchEnd:
.assert FlatBrushConstantEdgeCached - FlatBrushDepthPatch = 4, error, "FlatBrushConstantEdgeCached offset changed"
.assert FlatBrushDepthPatchEnd - FlatBrushDepthPatch <= $35, error, "FlatBrushDepthPatch exceeds TextureShadeIntersectScaledAttributes slot"
FlatBrushX2OrigLmS:
        lm      R2, (TEXTURE_EDGE_S)
.endif
