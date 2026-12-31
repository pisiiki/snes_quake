; Stage 2B+2C of batched dynamic-brush link construction:
;   Run BrushGeometryOutsideFrustumFromClip once to cull every staged brush
;   and compact visible 6-byte (variant_addr, slot, entity) records at
;   BRUSH_TOKENS..BRUSH_TRAVERSAL_SP, then emit slot/painter/link state in
;   authority order while BrushGeometryVisibleEntry stays cached.
BrushFlushCullLoop:
        jal     BrushGeometryOutsideFrustumFromClip
        lm      R1, (BRUSH_TRAVERSAL_SP)
        iwt     R0, #BRUSH_TOKENS
        cmp     R1
        beq     @Done
        nop
        sm      (BRUSH_FLUSH_REMAINING), R1
@EmitLoop:
        sm      (BRUSH_FLUSH_CURSOR), R0
        move    R10, R0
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
.ifdef BRUSH_SHARED_LINK_CACHE
        link    #4
        GSU_ABSOLUTE_GOTO BrushGeometryVisibleEntry, shared_delay
        cache
.else
        jal     BrushGeometryVisibleEntry
.endif
        lm      R0, (BRUSH_OVERFLOW)
        moves   R0, R0
        bne     @Done
        nop
        lm      R0, (BRUSH_FLUSH_CURSOR)
        add     #6
        lm      R1, (BRUSH_FLUSH_REMAINING)
        cmp     R1
        bne     @EmitLoop
        nop
@Done:
        GSU_ABSOLUTE_GOTO BrushFlushDone
