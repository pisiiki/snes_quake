.import __BSP_WALK_HULL_LOAD__, __BSP_WALK_HULL_RUN__
.assert __BSP_WALK_HULL_RUN__ = BSP_CPU_CODE_ADDRESS(__BSP_WALK_HULL_LOAD__), lderror, "Player hull needs the S-CPU ROM mirror"
.segment "BSP_WALK_HULL"
WalkHullData:
.ifdef PLAYABLE_REGISTER_WALK_TRACE
  .ifdef PLAYABLE_WALK_HULL_SPLIT_THIRD
        .incbin "Data/PlayableWalkHull.bin", 0, PLAYABLE_WALK_HULL_THIRD
.assert *-WalkHullData = PLAYABLE_WALK_HULL_THIRD, error, "Playable walk node/plane length changed"
  .else
        .incbin "Data/PlayableWalkHull.bin"
.assert *-WalkHullData = PLAYABLE_WALK_HULL_BYTES, error, "Playable hull asset length changed"
  .endif
.else
        .incbin "Data/QuakeBSPWalkHull.bin"
.assert *-WalkHullData = WALK_HULL_BYTES, error, "Player hull asset length changed"
.endif
.ifdef QC_LIQUID_ROOT
  .ifdef QC_E1M4_LIFTS
        ; The liquid reader uses long addresses. Leave room in the near walk hull bank.
        .pushseg
        .segment "BSP_QUAKEC_MOVER_PATHS"
  .endif
WalkLiquidNodes:
        .incbin "Data/QuakeBSPLiquids.bin"
  .ifdef QC_E1M4_LIFTS
        .popseg
  .endif
.endif
.ifdef QC_HUB_SWIM_OFFSET
WalkSwimData:
        .incbin "Data/QuakeBSPHubGameplay.bin", QC_HUB_SWIM_OFFSET, QC_HUB_SWIM_END-QC_HUB_SWIM_OFFSET
.assert QC_HUB_SWIM_END = QC_HUB_BYTES, error, "Pool table must be last in the hub asset"
.endif
.ifdef PLAYABLE_E1M1_WALK_TAIL_BYTES
        .include "quake/WalkTailCertificate.s"
        .assert * - WalkHullData <= $8000, error, "Walk-tail certificate exceeds the hull half-bank"
.endif
.import __BSP_SHOT_HULL_LOAD__, __BSP_SHOT_HULL_RUN__
.assert __BSP_SHOT_HULL_RUN__ = BSP_CPU_CODE_ADDRESS(__BSP_SHOT_HULL_LOAD__), lderror, "Shot hull needs the S-CPU ROM mirror"
.segment "BSP_SHOT_HULL"
ShotHullData:
.ifdef PLAYABLE_SHOT_HULL_BYTES
        .incbin "Data/PlayableShotHull.bin"
.assert *-ShotHullData = PLAYABLE_SHOT_HULL_BYTES, error, "Playable shot hull asset length changed"
  .ifdef PLAYABLE_SHOT_RESUME_BYTES
ShotResumeGrid:
        .incbin "Data/PlayableShotResume.bin"
        .assert *-ShotResumeGrid = PLAYABLE_SHOT_RESUME_BYTES, error, "Point-hull resume asset length changed"
    .ifdef PLAYABLE_SHOT_TAIL_MASK_BYTES
        .pushseg
        .segment "BSP_CPU_SHOT_TAIL_MASK"
ShotTailColumnMasks:
      .ifdef PLAYABLE_SHOT_TAIL_PACKED_BYTES
        .assert PLAYABLE_SHOT_TAIL_PACKED_BYTES * 2 = PLAYABLE_SHOT_TAIL_MASK_BYTES, error, "Point-tail column count changed"
        .incbin "Data/PlayableShotTailMask.bin", 0, PLAYABLE_SHOT_TAIL_PACKED_BYTES
ShotTailMaskDictionary:
        .incbin "Data/PlayableShotTailMask.bin", PLAYABLE_SHOT_TAIL_PACKED_BYTES
        .assert *-ShotTailMaskDictionary = PLAYABLE_SHOT_TAIL_DICTIONARY_BYTES, error, "Point-tail mask dictionary length changed"
      .else
        .incbin "Data/PlayableShotTailMask.bin"
        .assert *-ShotTailColumnMasks = PLAYABLE_SHOT_TAIL_MASK_BYTES, error, "Point-tail certificate asset length changed"
      .endif
        .popseg
    .endif
    .ifdef PLAYABLE_E1M1_POINT_OBLIQUE
        .assert *-ShotHullData <= $8000, error, "E1M1 point hull and resume grid exceed one halfbank"
        .pushseg
        .segment "BSP_WALK_HULL"
        ; Both helpers use far dispatch and long table reads. Keep the larger
        ; point hull contiguous and use the remaining player hull bank space.
        .include "quake/PointTraceVerticalResume.s"
        .include "quake/PointTraceObliqueBounds.s"
        .assert *-WalkHullData <= $8000, error, "E1M1 player hull and point helpers exceed one halfbank"
      .ifdef PLAYABLE_SHOT_PAIR_VISITS
        .segment "BSP_CPU_SHOT_PAIR"
        .include "quake/PointTracePairResume.s"
      .endif
        .popseg
    .endif
  .endif
.else
        .incbin "Data/QuakeBSPShotHull.bin"
.assert *-ShotHullData = SHOT_HULL_BYTES, error, "Shot hull asset length changed"
.endif
.ifdef PLAYABLE_WALK_HULL_SPLIT_THIRD
WalkHullThirdData:
        .incbin "Data/PlayableWalkHull.bin", PLAYABLE_WALK_HULL_THIRD, PLAYABLE_WALK_HULL_BYTES-PLAYABLE_WALK_HULL_THIRD
.assert *-ShotHullData <= $8000, error, "Shot hull and walk coefficients exceed a halfbank"
.endif
