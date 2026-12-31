; Poll only at foreground boundaries with a dead accumulator. The long
; refill helper preserves X, Y, DB and processor width across the call.
.macro QC_YIELD_COORDINATE_STREAM
  .ifdef PLAYABLE_COORDINATE_COOP
    .if .defined(::PLAYABLE_COORDINATE_YIELD_DP) .and .defined(::PLAYABLE_E1M2_MOVER_GROUPS)
        ; Most polls have pending data while the renderer still owns RAM.
        lda     f:FX3_R15
        bne     :+
        lda     z:SpriteStreamCoordinateYield
        beq     :+
    .else
      .ifdef PLAYABLE_COORDINATE_YIELD_DP
        lda     z:SpriteStreamCoordinateYield
      .else
        lda     f:SpriteStreamCoordinateYield
      .endif
        beq     :+
        lda     f:FX3_R15
        bne     :+
    .endif
        jsl     SpriteStreamYieldCoordinate
:
  .endif
.endmacro
