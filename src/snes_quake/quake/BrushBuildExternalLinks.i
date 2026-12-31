; The command identifies the active external models. External BSP
; entities use their immutable signon poses, but picked-up entities have clear
; bits and therefore cannot be resurrected by free-camera augmentation.
BrushBuildExternalStaticLinks:
        sm      (BRUSH_EXTERNAL_RETURN), R11
        iwt     R8, #.loword(BrushLoadExternalActiveROM)
        jal     BrushCallExternalROM
        moves   R0, R0
        beq     BrushBuildExternalStaticDone
        nop
        move    R0, #0
        sm      (BRUSH_TRANSFORM_CURSOR), R0
BrushExternalStaticLoop:
        iwt     R8, #.loword(BrushFindExternalStaticROM)
        jal     BrushCallExternalROM
        moves   R0, R0
        beq     BrushBuildExternalStaticDone
        nop
        jal     BrushBuildGeometryLinks
        lm      R0, (BRUSH_OVERFLOW)
        moves   R0, R0
        bne     BrushBuildExternalStaticDone
        nop
        GSU_ABSOLUTE_GOTO BrushExternalStaticLoop
BrushBuildExternalStaticDone:
        lm      R11, (BRUSH_EXTERNAL_RETURN)
        ret
        nop
