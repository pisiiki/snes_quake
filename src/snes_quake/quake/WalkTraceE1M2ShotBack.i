  .if .defined(POINT_SHOT) .and .defined(PLAYABLE_E1M2_SHOT_COMPILED)
.assert ::PLAYABLE_SHOT_HULL_ROOT = 0, error, "E1M2 ShotCompiled assumes root 0"
        bne     :+
        ldy     z:w_limit
        jsl     ::ShotCompiled::BackRoot
        jmp     @Visit
:
  .endif
