        ; The leaf tag in R2 survives BrushAppendMixedToken. Keep the
        ; complete next link even when this fragment faces away.
        dec     R3
        bmi     BrushTraversalLeafDone
        nop
        from    R3
        add     R3
        add     R0
        iwt     R10, #BRUSH_LINKS
        with    R10
        add     R0
        ldw     (R10)
        inc     R10
        inc     R10
        movew   R5, (R10)
        to      R6
        add     R0                      ; Word 0 bit 14 is BACKFACING.
        bmi     BrushTraversalLeafContinue
        nop
        .assert BRUSH_TOKEN_LEAF_TAG * 2 = BRUSH_TOKEN_FRAGMENT_TAG, error, "Brush token tags changed"
        from    R2
        add     R2
        or      R3
        jal     BrushAppendMixedToken
        lm      R0, (BRUSH_OVERFLOW)
        moves   R0, R0
        bne     BrushTraversalLeafOverflowCold
        nop
BrushTraversalLeafContinue:
        from    R5
        to      R3
        and     R8
        from    R6
        add     R6                      ; Word 0 bit 13 is next[9].
        bpl     BrushTraversalLeafLink
        nop
