; Stage 2A of batched dynamic-brush link construction:
;   Transform every staged Q2 brush center via cached BrushFlushTransformBatch
;   (co-resident in ClipTransformVertex's 512B cache window), then hand off to
;   BrushFlushCullLoop.

BrushFlushGeometryBatch:
        lm      R8, (BRUSH_TOKEN_COUNT)
        moves   R8, R8
        bne     @HasBatch
        nop
        ret
        nop
@HasBatch:
        sm      (BRUSH_FLUSH_RETURN), R11
        sm      (BRUSH_FLUSH_REMAINING), R8
        iwt     R9, #BRUSH_TOKENS
        sm      (BRUSH_FLUSH_CURSOR), R9
        jal     BrushFlushTransformBatch
        nop
        GSU_ABSOLUTE_GOTO BrushFlushCullLoop

BrushFlushDone:
        sub     R0
        sm      (BRUSH_TOKEN_COUNT), R0
        iwt     R0, #BRUSH_TOKENS
        sm      (BRUSH_TRAVERSAL_SP), R0
        lm      R11, (BRUSH_FLUSH_RETURN)
        ret
        nop
