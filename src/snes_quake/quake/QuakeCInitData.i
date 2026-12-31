.if .defined(QC_DOG_FIRST) || .defined(QC_KNIGHT_ROSTER)
.segment "BSP_QUAKEC_INIT"
.endif
.if .defined(QC_SECRET_DOOR_COUNT) || .defined(QC_CAMPAIGN_ITEMS) || .defined(PLAYABLE_PACKED_E1M4_INITIAL)
  .ifdef PLAYABLE_PACKED_E1M4_INITIAL
        .assert QuakeCEdicts = QuakeCGlobals + QC_GLOBAL_BYTES, lderror, "E1M4 sparse initializer requires contiguous VM globals and edicts"
QuakeCSparseInitial = QuakeCEdicts + QC_EDICT_BYTES - PLAYABLE_E1M4_INITIAL_BYTES
        .assert QuakeCSparseInitial >= QuakeCEdicts + QC_GRUNT, lderror, "E1M4 sparse scratch overlaps the initialized edicts"
        .assert PLAYABLE_E1M4_INITIAL_BYTES > 2 .and (PLAYABLE_E1M4_INITIAL_BYTES - 2) .mod 4 = 0, error, "E1M4 sparse initializer has an invalid extent"
  .else
QuakeCSparseInitial:
        .incbin "Data/QuakeBSPQuakeCInitSparse.bin"
  .endif
.ifndef PLAYABLE_ROSTER_INITIAL_SEEK
QuakeCInitEdicts = * - QC_GRUNT
  .ifdef PLAYABLE_PACKED_ENTRANCE_EDICTS
        .incbin "Data/QuakeBSPQuakeCEdicts.bin", QC_GRUNT, QC_ENTRANCE_INIT_OFFSET-QC_GRUNT
QuakeCPackedEntranceEdicts:
        .incbin "Data/PlayableEntranceEdicts.bin"
QuakeCPackedEntranceEdictsEnd:
  .else
        .incbin "Data/QuakeBSPQuakeCEdicts.bin", QC_GRUNT
  .endif
.endif
.else
QuakeCInitGlobals:
        .incbin "Data/QuakeBSPQuakeCGlobals.bin"
QuakeCInitEdicts:
        .incbin "Data/QuakeBSPQuakeCEdicts.bin"
.endif
QuakeCInitGruntFields:
        .incbin "Data/QuakeBSPQuakeCGruntFields.bin"
