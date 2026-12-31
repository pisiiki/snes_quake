BrushPushPainterOverflowCold:
        sm      (BRUSH_TRAVERSAL_SP), R10
        lm      R0, (BRUSH_OVERFLOW)
        or      #BRUSH_OVERFLOW_STACK
        sm      (BRUSH_OVERFLOW), R0
        GSU_ABSOLUTE_GOTO BrushTraversalNext
BrushAppendMixedTokenOverflowCold:
        lm      R0, (BRUSH_OVERFLOW)
        or      #BRUSH_OVERFLOW_TOKENS
        sm      (BRUSH_OVERFLOW), R0
        GSU_ABSOLUTE_GOTO BrushAppendMixedTokenDone
