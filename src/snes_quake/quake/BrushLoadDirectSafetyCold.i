.if .defined(PLAYABLE_MAP_ID) && .defined(BRUSH_SINGLE_BANK_STREAMS)
; Cold brush direct-safety ROM jump relocated into the $2A20 GSUCODE NOP gap.
BrushLoadDirectSafety:
        sm      (BRUSH_DIRECT_RETURN), R11
        move    R9, #BSP_GSU_ROM2_BANK
        iwt     R8, #.loword(BrushLoadDirectSafetyROM)
        from    R8
        ljmp    R9
        nop
.endif
