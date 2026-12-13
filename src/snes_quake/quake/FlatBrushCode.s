; Install only the color and texture-coordinate replacements used by Flat.
.ifdef PLAYABLE_WORLD_SCREEN_CACHE_FLAT_ONLY
.import FlatBrushDepthMirrorLimit
.endif
.ifdef PLAYABLE_FLAT_BRUSH_DEPTH
.import FlatBrushAnchorSite, BrushArbiterSpanCompose, FlatBrushAdvanceSite
.import FlatBrushAnchorPatch, FlatBrushComposePatch, FlatBrushAdvancePatch, FlatBrushPatchEnd
  .if (BSP_RENDER_SCALE = 2) || ((BSP_RENDER_SCALE = 3) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID)))
.import FlatBrushLoserCacheSite0, FlatBrushLoserCacheSite1
.import FlatBrushDrawSpanTarget, BrushArbiterSpanMayWin, BrushArbiterSpanMayWinDepthOnly
  .endif
  .if ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID)) && ((BSP_RENDER_SCALE = 3) || .defined(PLAYABLE_SWITCHED_LIGHTS) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))
.define FLAT_BRUSH_SPAN_LOAD FlatBrushAnchorPatch
.define FLAT_BRUSH_SPAN_RUN FlatBrushAnchorPatch
  .elseif (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID)
.define FLAT_BRUSH_SPAN_LOAD __GSU_FACE_COLOR_CODE_LOAD__
.define FLAT_BRUSH_SPAN_RUN __GSU_FACE_COLOR_CODE_RUN__
  .else
.define FLAT_BRUSH_SPAN_LOAD __GSUCODE_LOAD__
.define FLAT_BRUSH_SPAN_RUN __GSUCODE_RUN__
  .endif
.endif
.if .defined(PLAYABLE_FLAT_BRUSH_FRAGMENT) || ((BSP_RENDER_SCALE = 3) && .defined(PLAYABLE_FLAT_BRUSH_DEPTH))
.import BrushComputeFragmentCoordinates, FlatBrushFragmentPatch, FlatBrushFragmentPatchEnd
  .if .defined(PLAYABLE_MAP_ID) && ((.defined(PLAYABLE_BRUSH_FRAGMENT_AFFINE) && (BSP_RENDER_SCALE = 2)) || ((BSP_RENDER_SCALE = 3) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))))
.import BrushPrepareFragmentAffine, FlatBrushSkipAffinePatch, FlatBrushSkipAffinePatchEnd
  .endif
  .if .defined(PLAYABLE_FLAT_BRUSH_FRAGMENT_SELECTOR) || ((BSP_RENDER_SCALE = 3) && .defined(PLAYABLE_FLAT_BRUSH_DEPTH))
.define FLAT_BRUSH_FRAGMENT_LOAD __GSUCODE_LOAD__
.define FLAT_BRUSH_FRAGMENT_RUN __GSUCODE_RUN__
  .else
.define FLAT_BRUSH_FRAGMENT_LOAD __GSU_AUX_CODE_LOAD__
.define FLAT_BRUSH_FRAGMENT_RUN __GSU_AUX_CODE_RUN__
  .endif
.endif
.if .defined(PLAYABLE_FLAT_BRUSH_PROJECTIVE_EDGE) && ((BSP_RENDER_SCALE = 2) || ((BSP_RENDER_SCALE = 3) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))))
.import FlatBrushForwardProjectiveEdge, FlatBrushReverseProjectiveEdge
.import TextureIntersectActiveEdgeProjective
.import FlatBrushForwardEdgeTarget, FlatBrushReverseEdgeTarget
  .if (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID)
.import TextureIntersectActiveEdgeShaded, TextureStageLightmapRow, TextureShadeIntersectScaledAttributes
.import FlatBrushProjectiveEdgeEnd
.import FlatBrushPerspectivePatch, FlatBrushPerspectivePatchEnd
.import FlatBrushDepthPatch, FlatBrushDepthPatchEnd
.import FlatProjectCopySTSite
.import FlatBrushCopySkipSTSite, FlatBrushSwapSkipSTSite
.import FlatBrushStageSkipSTSite, FlatBrushLoadSkipSTSite
.importzp FlatBrushLeftSByte
.import BrushArbiterForwardIntersect, BrushArbiterReverseNonNegative
.import FlatBrushForwardIntersectPatch, FlatBrushForwardIntersectPatchEnd
.import FlatBrushReverseIntersectPatch, FlatBrushReverseIntersectPatchEnd
    .if BSP_RENDER_SCALE = 3
.import FlatBrushForwardRegSkipSite, FlatBrushReverseRegSkipSite, FlatBrushX3OrigLmR8
    .elseif BSP_RENDER_SCALE = 2
.import FlatBrushForwardSkipSTSite, FlatBrushReverseSkipSTSite, FlatBrushX2OrigLmS
    .endif
  .endif
.endif
.if .defined(PLAYABLE_FLAT_COMPONENT_PROJECTOR) && (BSP_RENDER_SCALE = 2)
.import FlatProjectComponent
.endif
.if .defined(PLAYABLE_FLAT_BRUSH_DEPTH) && (BSP_RENDER_SCALE = 2)
.import FlatMonotoneCacheSite
.endif

.if .defined(PLAYABLE_FLAT_BRUSH_MATERIAL) && ((BSP_RENDER_SCALE = 2) || (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))
.import BakedReturn, BrushLoadFaceMaterial, BrushArbiterPrepareMaterials
.import FlatBrushCollectMaterialTarget, FlatBrushPrepareMaterialsTarget
.import FlyBrushBuildDepthView, BrushBuildFragmentView, FlatBrushCollectViewTarget
.import FlatBrushRenderSkipMaterialSite, FlatBrushDirectBuildTarget
.import FlatBrushStoreFaceSite, BrushArbiterCandidateSpanPresent
.import FlatBrushStoreFacePatch, FlatBrushCandidateMaterialPatch, FlatBrushMaterialPatchEnd
  .if (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID)
.import FlatBrushRowStageBranchSite, FlatBrushRowStageOrigDisp, FlatBrushRowStageOrigWord
.import FlatBrushDisjointRowTarget, BrushArbiterLoadStagedCandidate, FlatBrushDisjointRowLoop
  .endif
.endif

.if .defined(PLAYABLE_FLAT_MONOTONE_RASTER) && (BSP_RENDER_SCALE = 2)
.import TextureRasterPolygon, FlatMonotoneDispatch, FlatMonotoneDispatchEnd
.import FlatMixedWorldFaceTarget, FlatMixedWorldFace, FlatMixedWorldFaceFullTarget
.elseif .defined(PLAYABLE_FLAT_MONOTONE_RASTER) && (BSP_RENDER_SCALE = 3) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))
.import FlatMixedWorldFaceTarget, FlatMixedWorldFace, FlatMixedWorldFaceFullTarget
.endif

.macro PATCH_FLAT_COMPONENT_PROJECTOR restore
  .if .defined(PLAYABLE_FLAT_COMPONENT_PROJECTOR) && !.defined(PLAYABLE_E1M1_SHADED_PROJECTOR)
    .ifblank restore
        lda     #.loword(FlatProjectComponent)
    .else
        lda     #.loword(ConvexProjectComponent)
    .endif
        sta     f:TextureShadeProjectRightCall+2
        sta     f:TextureShadeProjectUpCall+2
  .endif
.endmacro

.macro COPY_FLAT_BRUSH_PATCH site, patch, next, load, run, restore
  .ifblank restore
        BSP_STATIC_COPY site, BSP_CPU_CODE_ADDRESS(load)+(patch-run), next-patch
  .else
        BSP_STATIC_COPY site, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(site-__GSU_BRUSH_CODE_RUN__), next-patch
  .endif
.endmacro

.macro COPY_FLAT_BRUSH_PATCHES restore
  .ifdef PLAYABLE_FLAT_BRUSH_DEPTH
        COPY_FLAT_BRUSH_PATCH FlatBrushAnchorSite, FlatBrushAnchorPatch, FlatBrushComposePatch, FLAT_BRUSH_SPAN_LOAD, FLAT_BRUSH_SPAN_RUN, restore
        COPY_FLAT_BRUSH_PATCH BrushArbiterSpanCompose, FlatBrushComposePatch, FlatBrushAdvancePatch, FLAT_BRUSH_SPAN_LOAD, FLAT_BRUSH_SPAN_RUN, restore
        COPY_FLAT_BRUSH_PATCH FlatBrushAdvanceSite, FlatBrushAdvancePatch, FlatBrushPatchEnd, FLAT_BRUSH_SPAN_LOAD, FLAT_BRUSH_SPAN_RUN, restore
  .endif
  .if .defined(PLAYABLE_FLAT_BRUSH_FRAGMENT) || ((BSP_RENDER_SCALE = 3) && .defined(PLAYABLE_FLAT_BRUSH_DEPTH))
        COPY_FLAT_BRUSH_PATCH BrushComputeFragmentCoordinates, FlatBrushFragmentPatch, FlatBrushFragmentPatchEnd, FLAT_BRUSH_FRAGMENT_LOAD, FLAT_BRUSH_FRAGMENT_RUN, restore
    .if .defined(PLAYABLE_MAP_ID) && ((.defined(PLAYABLE_BRUSH_FRAGMENT_AFFINE) && (BSP_RENDER_SCALE = 2)) || ((BSP_RENDER_SCALE = 3) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))))
        COPY_FLAT_BRUSH_PATCH BrushPrepareFragmentAffine, FlatBrushSkipAffinePatch, FlatBrushSkipAffinePatchEnd, FLAT_BRUSH_FRAGMENT_LOAD, FLAT_BRUSH_FRAGMENT_RUN, restore
    .endif
  .endif
  .if .defined(PLAYABLE_FLAT_BRUSH_PROJECTIVE_EDGE) && (BSP_RENDER_SCALE = 2)
    .if (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID)
      .ifblank restore
        lda     #.loword(TextureIntersectActiveEdgeShaded)
        sta     f:FlatBrushForwardEdgeTarget
      .else
        BSP_STATIC_COPY TextureIntersectActiveEdgeShaded, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(TextureIntersectActiveEdgeShaded-__GSUCODE_RUN__), (TextureShadeIntersectScaledAttributes - TextureIntersectActiveEdgeShaded) + $35
        lda     #.loword(TextureIntersectActiveEdgeProjective)
        sta     f:FlatBrushForwardEdgeTarget
      .endif
        sta     f:FlatBrushReverseEdgeTarget
    .else
      .ifblank restore
        lda     #.loword(FlatBrushForwardProjectiveEdge)
        sta     f:FlatBrushForwardEdgeTarget
        lda     #.loword(FlatBrushReverseProjectiveEdge)
      .else
        lda     #.loword(TextureIntersectActiveEdgeProjective)
        sta     f:FlatBrushForwardEdgeTarget
      .endif
        sta     f:FlatBrushReverseEdgeTarget
    .endif
  .elseif .defined(PLAYABLE_FLAT_BRUSH_PROJECTIVE_EDGE) && (BSP_RENDER_SCALE = 3) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))
    .ifnblank restore
        BSP_STATIC_COPY TextureIntersectActiveEdgeShaded, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(TextureIntersectActiveEdgeShaded-__GSUCODE_RUN__), (TextureShadeIntersectScaledAttributes - TextureIntersectActiveEdgeShaded) + $35
    .endif
  .endif
  .if (BSP_RENDER_SCALE = 2) && (!.defined(PLAYABLE_FLAT_MONOTONE_RASTER))
        PATCH_FLAT_COMPONENT_PROJECTOR restore
  .endif
  .if .defined(PLAYABLE_FLAT_BRUSH_DEPTH) && (BSP_RENDER_SCALE = 2)
        RW      a8
    .ifblank restore
        lda     #$02                    ; Super FX CACHE, one byte.
    .else
        lda     #$01                    ; Restore the original NOP.
    .endif
        sta     f:FlatMonotoneCacheSite
        RW      a16
  .endif
  .if .defined(PLAYABLE_FLAT_BRUSH_MATERIAL) && ((BSP_RENDER_SCALE = 2) || (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))
    .ifblank restore
        lda     #.loword(BakedReturn)
        sta     f:FlatBrushCollectMaterialTarget
    .else
        lda     #.loword(BrushLoadFaceMaterial)
        sta     f:FlatBrushCollectMaterialTarget
        lda     #.loword(BrushArbiterPrepareMaterials)
    .endif
        sta     f:FlatBrushPrepareMaterialsTarget
    .ifblank restore
        lda     #.loword(FlyBrushBuildDepthView)
    .else
        lda     #.loword(BrushBuildFragmentView)
    .endif
        sta     f:FlatBrushCollectViewTarget
    .if (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID)
        COPY_FLAT_BRUSH_PATCH FlatBrushStoreFaceSite, FlatBrushStoreFacePatch, FlatBrushCandidateMaterialPatch, FLAT_BRUSH_SPAN_LOAD, FLAT_BRUSH_SPAN_RUN, restore
        COPY_FLAT_BRUSH_PATCH BrushArbiterCandidateSpanPresent, FlatBrushCandidateMaterialPatch, FlatBrushMaterialPatchEnd, FLAT_BRUSH_SPAN_LOAD, FLAT_BRUSH_SPAN_RUN, restore
    .else
        COPY_FLAT_BRUSH_PATCH FlatBrushStoreFaceSite, FlatBrushStoreFacePatch, FlatBrushCandidateMaterialPatch, __GSUCODE_LOAD__, __GSUCODE_RUN__, restore
        COPY_FLAT_BRUSH_PATCH BrushArbiterCandidateSpanPresent, FlatBrushCandidateMaterialPatch, FlatBrushMaterialPatchEnd, __GSUCODE_LOAD__, __GSUCODE_RUN__, restore
    .endif
  .endif
  .if .defined(PLAYABLE_FLAT_MONOTONE_RASTER) && (BSP_RENDER_SCALE = 2)
    .ifblank restore
        jsl     InstallFlatWorldRaster
        BSP_STATIC_COPY TextureRasterPolygon, BSP_CPU_CODE_ADDRESS(__GSU_FLAT_MONOTONE_CODE_LOAD__)+(FlatMonotoneDispatch-__GSU_FLAT_MONOTONE_CODE_RUN__), FlatMonotoneDispatchEnd-FlatMonotoneDispatch
    .else
        jsl     RestoreFullWorldRaster
        BSP_STATIC_COPY TextureRasterPolygon, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(TextureRasterPolygon-__GSUCODE_RUN__), FlatMonotoneDispatchEnd-FlatMonotoneDispatch
    .endif
  .elseif .defined(PLAYABLE_FLAT_MONOTONE_RASTER) && (BSP_RENDER_SCALE = 3) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))
    .ifblank restore
        jsl     InstallFlatBrushX3
    .else
        jsl     RestoreFlatBrushX3
    .endif
  .endif
.endmacro

EnsureFlatBrushCode:
        RW_assume a16i16
        lda     texture_renderer_code_variant
        cmp     #FLAT_BRUSH_CODE_VARIANT
        bne     @Install
        rts
@Install:
        jsr     EnsureGeneralTextureRendererCode
        COPY_FLAT_BRUSH_PATCHES
        lda     #FLAT_BRUSH_CODE_VARIANT
        sta     texture_renderer_code_variant
        jmp     InvalidateFlatBrushCodeCache

RestoreFlatBrushCode:
        RW_assume a16i16
        COPY_FLAT_BRUSH_PATCHES restore
        stz     texture_renderer_code_variant
InvalidateFlatBrushCodeCache:
.ifdef PLAYABLE_RESIDENT_WORLD
        ; Identical geometry has different opaque pixels in Full and Flat.
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
.endif
        RW      a8
        lda     #$70
        sta     FX3_PBR
        RW      a16
        rts

.if .defined(PLAYABLE_FLAT_MONOTONE_RASTER) && (BSP_RENDER_SCALE = 2)
.pushseg
.segment "BSP_QUAKEC"
InstallFlatWorldRaster:
        RW_assume a16i16
.ifdef PLAYABLE_MAP_ID
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_PACKET_VIEW_CACHE_VALID_OFFSET
.endif
        lda     #.loword(FlatMixedWorldFace)
        sta     f:FlatMixedWorldFaceTarget
        PATCH_FLAT_COMPONENT_PROJECTOR
  .if .defined(PLAYABLE_FLAT_BRUSH_MATERIAL) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))
        lda     #.loword(FlatBrushDisjointRowLoop)
        sta     f:FlatBrushDisjointRowTarget
        lda     #$0101
        sta     f:FlatBrushRowStageBranchSite
  .endif
  .if .defined(PLAYABLE_FLAT_BRUSH_PROJECTIVE_EDGE) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))
        jml     InstallFlatBrushEdgeCache
  .else
        rtl
  .endif
RestoreFullWorldRaster:
        RW_assume a16i16
.ifdef PLAYABLE_MAP_ID
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_PACKET_VIEW_CACHE_VALID_OFFSET
.endif
        lda     #.loword(FlatMixedWorldFaceFullTarget)
        sta     f:FlatMixedWorldFaceTarget
        PATCH_FLAT_COMPONENT_PROJECTOR restore
  .if .defined(PLAYABLE_FLAT_BRUSH_MATERIAL) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))
        lda     #.loword(BrushArbiterLoadStagedCandidate)
        sta     f:FlatBrushDisjointRowTarget
        lda     #.loword(FlatBrushRowStageOrigWord)
        sta     f:FlatBrushRowStageBranchSite
  .endif
  .if .defined(PLAYABLE_FLAT_BRUSH_PROJECTIVE_EDGE) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))
        jml     RestoreFlatBrushEdgeCache
  .else
    .if .defined(PLAYABLE_FLAT_BRUSH_DEPTH) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))
        RW      a8
        lda     #$02                    ; Restore loser CACHE for lightmapped spans.
        sta     f:FlatBrushLoserCacheSite0
        sta     f:FlatBrushLoserCacheSite1
        RW      a16
    .endif
        rtl
  .endif
.popseg
  .if .defined(PLAYABLE_FLAT_BRUSH_PROJECTIVE_EDGE) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))
.pushseg
    .if PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID
.segment "BSP_CPU_WALK_RUN"
    .else
.segment "BSP_QUAKEC"
    .endif
InstallFlatBrushEdgeCache:
        RW_assume a16i16
        phb
        lda     #(FlatBrushProjectiveEdgeEnd - FlatBrushForwardProjectiveEdge) - 1
        ldx     #.loword(FlatBrushForwardProjectiveEdge)
        ldy     #.loword(TextureIntersectActiveEdgeShaded)
        mvn     #$70, #$70
        lda     #(FlatBrushPerspectivePatchEnd - FlatBrushPerspectivePatch) - 1
        ldx     #.loword(FlatBrushPerspectivePatch)
        ldy     #.loword(TextureStageLightmapRow)
        mvn     #$70, #$70
        lda     #(FlatBrushDepthPatchEnd - FlatBrushDepthPatch) - 1
        ldx     #.loword(FlatBrushDepthPatch)
        ldy     #.loword(TextureShadeIntersectScaledAttributes)
        mvn     #$70, #$70
        lda     #(FlatBrushForwardIntersectPatchEnd - FlatBrushForwardIntersectPatch) - 1
        ldx     #.loword(FlatBrushForwardIntersectPatch)
        ldy     #.loword(BrushArbiterForwardIntersect)
        mvn     #^FlatBrushForwardIntersectPatch, #$70
        lda     #(FlatBrushReverseIntersectPatchEnd - FlatBrushReverseIntersectPatch) - 1
        ldx     #.loword(FlatBrushReverseIntersectPatch)
        ldy     #.loword(BrushArbiterReverseNonNegative)
        mvn     #^FlatBrushReverseIntersectPatch, #$70
        lda     #0
        ldx     #.loword(FlatBrushPatchTable)
        jsl     SharedFlatPatchRun
        ; DBR is still #$70 from MVN; use 3-byte absolute writes to bank $70.
    .ifdef PLAYABLE_WORLD_SCREEN_CACHE_FLAT_ONLY
        lda     #GSU_DIVIDE_Q12_HOT_MIRROR_LOOKUP_ENTRIES+1
        sta     a:.loword(FlatBrushDepthMirrorLimit)
    .endif
    .ifdef PLAYABLE_FLAT_BRUSH_DEPTH
        lda     #.loword(BrushArbiterSpanMayWinDepthOnly)
        sta     a:.loword(FlatBrushDrawSpanTarget)
    .endif
    .ifdef PLAYABLE_FLAT_BRUSH_DEPTH
        RW      a8
        lda     #$01
        ; FlatBrushAnchorPatch keeps CBR=$A600 across the entire Flat span ($A609..$A790).
        ; Replacing loser CACHE ($02) with NOP ($01) eliminates $A600<->$A6A0 cache thrash.
        sta     a:.loword(FlatBrushLoserCacheSite0)
        sta     a:.loword(FlatBrushLoserCacheSite1)
        RW      a16
    .endif
        plb
        rtl
FLAT_BRUSH_ORIG_FWD = BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__) + (BrushArbiterForwardIntersect - __GSU_BRUSH_CODE_RUN__)
FLAT_BRUSH_ORIG_REV = BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__) + (BrushArbiterReverseNonNegative - __GSU_BRUSH_CODE_RUN__)
RestoreFlatBrushEdgeCache:
        RW_assume a16i16
        phb
        lda     #(FlatBrushForwardIntersectPatchEnd - FlatBrushForwardIntersectPatch) - 1
        ldx     #.loword(FLAT_BRUSH_ORIG_FWD)
        ldy     #.loword(BrushArbiterForwardIntersect)
        mvn     #^FLAT_BRUSH_ORIG_FWD, #$70
        lda     #(FlatBrushReverseIntersectPatchEnd - FlatBrushReverseIntersectPatch) - 1
        ldx     #.loword(FLAT_BRUSH_ORIG_REV)
        ldy     #.loword(BrushArbiterReverseNonNegative)
        mvn     #^FLAT_BRUSH_ORIG_REV, #$70
        lda     #2
        ldx     #.loword(FlatBrushPatchTable)
        jsl     SharedFlatPatchRun
    .ifdef PLAYABLE_WORLD_SCREEN_CACHE_FLAT_ONLY
        lda     #GSU_DIVIDE_Q12_HOT_MIRROR_FULL_ENTRIES+1
        sta     a:.loword(FlatBrushDepthMirrorLimit)
    .endif
    .ifdef PLAYABLE_FLAT_BRUSH_DEPTH
        lda     #.loword(BrushArbiterSpanMayWin)
        sta     a:.loword(FlatBrushDrawSpanTarget)
        RW      a8
        lda     #$02                    ; Restore loser CACHE for lightmapped spans.
        sta     a:.loword(FlatBrushLoserCacheSite0)
        sta     a:.loword(FlatBrushLoserCacheSite1)
        RW      a16
    .endif
        plb
        rtl
.popseg
.pushseg
.segment "BSP_CPU_WALK_RUN"
FlatBrushPatchTable:
        .word   .loword(FlatProjectCopySTSite)
        .word   .loword(FlatBrushCopySkipSTSite)
        .word   .loword(FlatBrushStageSkipSTSite)
        .word   .loword(FlatBrushLoadSkipSTSite)
        .word   .loword(FlatBrushSwapSkipSTSite)
        .word   .loword(FlatBrushRenderSkipMaterialSite)
        .word   .loword(BrushLoadFaceMaterial)
        .word   .loword(FlatBrushDirectBuildTarget)
        .word   .loword(FlyBrushBuildDepthView)
        .word   .loword(BrushBuildFragmentView)
.popseg
  .endif
.elseif .defined(PLAYABLE_FLAT_MONOTONE_RASTER) && (BSP_RENDER_SCALE = 3) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID))
.pushseg
.segment "BSP_CPU_WALK_RUN"
InstallFlatBrushX3:
        RW_assume a16i16
.ifdef PLAYABLE_MAP_ID
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_PACKET_VIEW_CACHE_VALID_OFFSET
.endif
        lda     #.loword(FlatMixedWorldFace)
        sta     f:FlatMixedWorldFaceTarget
  .ifdef PLAYABLE_FLAT_BRUSH_PROJECTIVE_EDGE
        phb
        lda     #(FlatBrushProjectiveEdgeEnd - FlatBrushForwardProjectiveEdge) - 1
        ldx     #.loword(FlatBrushForwardProjectiveEdge)
        ldy     #.loword(TextureIntersectActiveEdgeShaded)
        mvn     #^FlatBrushForwardProjectiveEdge, #$70
        lda     #(FlatBrushPerspectivePatchEnd - FlatBrushPerspectivePatch) - 1
        ldx     #.loword(FlatBrushPerspectivePatch)
        ldy     #.loword(TextureStageLightmapRow)
        mvn     #^FlatBrushPerspectivePatch, #$70
        lda     #(FlatBrushDepthPatchEnd - FlatBrushDepthPatch) - 1
        ldx     #.loword(FlatBrushDepthPatch)
        ldy     #.loword(TextureShadeIntersectScaledAttributes)
        mvn     #^FlatBrushDepthPatch, #$70
        lda     #(FlatBrushForwardIntersectPatchEnd - FlatBrushForwardIntersectPatch) - 1
        ldx     #.loword(FlatBrushForwardIntersectPatch)
        ldy     #.loword(BrushArbiterForwardIntersect)
        mvn     #^FlatBrushForwardIntersectPatch, #$70
        lda     #(FlatBrushReverseIntersectPatchEnd - FlatBrushReverseIntersectPatch) - 1
        ldx     #.loword(FlatBrushReverseIntersectPatch)
        ldy     #.loword(BrushArbiterReverseNonNegative)
        mvn     #^FlatBrushReverseIntersectPatch, #$70
        lda     #0
        ldx     #.loword(FlatBrushPatchTableX3)
        jsl     SharedFlatPatchRun
  .ifdef PLAYABLE_FLAT_BRUSH_DEPTH
        lda     #.loword(BrushArbiterSpanMayWinDepthOnly)
        sta     a:.loword(FlatBrushDrawSpanTarget)
  .endif
  .ifdef PLAYABLE_FLAT_BRUSH_MATERIAL
        lda     #.loword(FlatBrushDisjointRowLoop)
        sta     a:.loword(FlatBrushDisjointRowTarget)
  .endif
        RW      a8
  .ifdef PLAYABLE_FLAT_BRUSH_MATERIAL
        stz     a:.loword(FlatBrushRowStageBranchSite+1)
  .endif
  .ifdef PLAYABLE_FLAT_BRUSH_DEPTH
        lda     #$01
        sta     a:.loword(FlatBrushLoserCacheSite0)
        sta     a:.loword(FlatBrushLoserCacheSite1)
  .endif
        RW      a16
        plb
  .else
    .ifdef PLAYABLE_FLAT_BRUSH_DEPTH
        lda     #.loword(BrushArbiterSpanMayWinDepthOnly)
        sta     f:FlatBrushDrawSpanTarget
        RW      a8
        lda     #$01
        sta     f:FlatBrushLoserCacheSite0
        sta     f:FlatBrushLoserCacheSite1
        RW      a16
    .endif
  .endif
        rtl
FLAT_BRUSH_X3_ORIG_FWD = BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__) + (BrushArbiterForwardIntersect - __GSU_BRUSH_CODE_RUN__)
FLAT_BRUSH_X3_ORIG_REV = BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__) + (BrushArbiterReverseNonNegative - __GSU_BRUSH_CODE_RUN__)
RestoreFlatBrushX3:
        RW_assume a16i16
.ifdef PLAYABLE_MAP_ID
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_PACKET_VIEW_CACHE_VALID_OFFSET
.endif
        lda     #.loword(FlatMixedWorldFaceFullTarget)
        sta     f:FlatMixedWorldFaceTarget
  .ifdef PLAYABLE_FLAT_BRUSH_PROJECTIVE_EDGE
        phb
        lda     #(FlatBrushForwardIntersectPatchEnd - FlatBrushForwardIntersectPatch) - 1
        ldx     #.loword(FLAT_BRUSH_X3_ORIG_FWD)
        ldy     #.loword(BrushArbiterForwardIntersect)
        mvn     #^FLAT_BRUSH_X3_ORIG_FWD, #$70
        lda     #(FlatBrushReverseIntersectPatchEnd - FlatBrushReverseIntersectPatch) - 1
        ldx     #.loword(FLAT_BRUSH_X3_ORIG_REV)
        ldy     #.loword(BrushArbiterReverseNonNegative)
        mvn     #^FLAT_BRUSH_X3_ORIG_REV, #$70
        lda     #2
        ldx     #.loword(FlatBrushPatchTableX3)
        jsl     SharedFlatPatchRun
    .ifdef PLAYABLE_FLAT_BRUSH_DEPTH
        lda     #.loword(BrushArbiterSpanMayWin)
        sta     a:.loword(FlatBrushDrawSpanTarget)
      .ifdef PLAYABLE_FLAT_BRUSH_MATERIAL
        lda     #.loword(BrushArbiterLoadStagedCandidate)
        sta     a:.loword(FlatBrushDisjointRowTarget)
      .endif
        RW      a8
      .ifdef PLAYABLE_FLAT_BRUSH_MATERIAL
        lda     #<FlatBrushRowStageOrigDisp
        sta     a:.loword(FlatBrushRowStageBranchSite+1)
      .endif
        lda     #$02
        sta     a:.loword(FlatBrushLoserCacheSite0)
        sta     a:.loword(FlatBrushLoserCacheSite1)
        RW      a16
    .endif
        plb
  .else
    .ifdef PLAYABLE_FLAT_BRUSH_DEPTH
        lda     #.loword(BrushArbiterSpanMayWin)
        sta     f:FlatBrushDrawSpanTarget
        RW      a8
        lda     #$02
        sta     f:FlatBrushLoserCacheSite0
        sta     f:FlatBrushLoserCacheSite1
        RW      a16
    .endif
  .endif
        rtl
FlatBrushPatchTableX3:
        .word   .loword(FlatProjectCopySTSite)
        .word   .loword(FlatBrushCopySkipSTSite)
        .word   .loword(FlatBrushStageSkipSTSite)
        .word   .loword(FlatBrushLoadSkipSTSite)
        .word   .loword(FlatBrushSwapSkipSTSite)
        .word   .loword(FlatBrushRenderSkipMaterialSite)
        .word   .loword(BrushLoadFaceMaterial)
        .word   .loword(FlatBrushDirectBuildTarget)
        .word   .loword(FlyBrushBuildDepthView)
        .word   .loword(BrushBuildFragmentView)
.popseg
.endif
