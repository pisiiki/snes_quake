.if .defined(PLAYABLE_MAP_ID) && .defined(BRUSH_SINGLE_BANK_STREAMS)
; Cold brush direct-safe group check relocated into the $364B GSUCODE NOP gap.
BrushTryDirectSafeGroup:
        lm      R0, (BRUSH_DIRECT_SAFE)
        moves   R0, R0
        bne     BrushDirectSafeGroup
        nop
        ret
BrushDirectSafeGroup:
        lm      R0, (BRUSH_ARB_TOKEN_START)
        sm      (BRUSH_TOKEN_CURSOR), R0
        GSU_ABSOLUTE_GOTO BrushArbiterDirectGroup
.endif
