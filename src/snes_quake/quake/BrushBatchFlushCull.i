; Stage 2B of batched dynamic-brush link construction:
;   Frustum-cull every staged brush via cached BrushGeometryOutsideFrustumFromClip
;   (which loops all culled brushes inside its 512B cache window) and emit
;   slot/painter/link state for visible brushes in authority order.
BrushFlushCullLoop:
        jal     BrushGeometryOutsideFrustumFromClip
        moves   R0, R0
        bne     @Done
        nop
        lm      R10, (BRUSH_FLUSH_CURSOR)
        movew   R5, (R10)
        inc     R10
        inc     R10
        movew   R0, (R10)
        sm      (BRUSH_CURRENT_SLOT), R0
        inc     R10
        inc     R10
        movew   R0, (R10)
        sm      (BRUSH_CURRENT_ENTITY), R0
        move    R0, #BSP_BRUSH_FRAGMENT_VARIANTS_BANK
        romb
        jal     BrushGeometryVisibleEntry
        lm      R0, (BRUSH_OVERFLOW)
        moves   R0, R0
        bne     @Done
        nop
@Advance:
        lm      R0, (BRUSH_FLUSH_CURSOR)
        add     #6
        sm      (BRUSH_FLUSH_CURSOR), R0
        lm      R0, (BRUSH_FLUSH_REMAINING)
        dec     R0
        sm      (BRUSH_FLUSH_REMAINING), R0
        bne     BrushFlushCullLoop
        nop
@Done:
        GSU_ABSOLUTE_GOTO BrushFlushDone
