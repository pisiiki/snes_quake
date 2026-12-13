        sm      (CONVEX_PREV_RIGHT), R10 ; PREV_PTR = last input record (only needed if edge 0 crosses).
        movew   R1, (R10)
        inc     R10
        inc     R10
        movew   R2, (R10)
        inc     R10
        inc     R10
        movew   R3, (R10)
        ; Encode CONVEX_PLANE (0..3) into R13: bit 15 = axis (0=R,1=U), bit 8 = sub (0=Add,1=Sub), bit 0 = prev_in.
        lm      R6, (CONVEX_PLANE)
        from    R6
        lsr
        to      R5
        xor     R6
        lsr
        ror
        move    R13, R0
        from    R5
        and     #1
        swap
        to      R13
        or      R13
.ifdef PLAYABLE_MAP_ID
        ; Inline initial vertex distance inside ConvexClipPlane's cache window; hold prev_mag in R6.
        from    R3
        to      R4
        asr
        move    R5, R1
        moves   R0, R13
        bpl     @ConvexInitAxisReady
        nop
        move    R5, R2
@ConvexInitAxisReady:
        with    R5
        asr
        hib
        lsr
        bcs     @ConvexInitSub
        nop
        with    R4
        add     R5
        bra     @ConvexInitSigned
        nop
@ConvexInitSub:
        with    R4
        sub     R5
@ConvexInitSigned:
        bmi     @ConvexInitOutside
        nop
        move    R6, R4
        bra     @ConvexInitDone
        inc     R13
@ConvexInitOutside:
        sub     R0
        to      R6
        sub     R4
@ConvexInitDone:
.else
        jal     ConvexComputeDistance
        nop
        move    R6, R0
        with    R13
        or      R1
.endif
        lm      R9, (CONVEX_OUTPUT_PTR)
        lm      R10, (CONVEX_INPUT_PTR)
        lm      R11, (CONVEX_COUNT)
        sub     R0
        move    R12, R0
ConvexClipEdgeLoop:
.ifndef PLAYABLE_MAP_ID
        cache
.endif
        movew   R7, (R10)
        inc     R10
        inc     R10
        movew   R2, (R10)
        inc     R10
        inc     R10
        movew   R3, (R10)
        inc     R10
        inc     R10
        ; Keep R6=PREV_MAG, R9=OUT, R10=CURR+6, R11=EDGES, R12=OUT_CNT, R13=(axis<<15)|(sub<<8)|PREV_IN.
        from    R3
        to      R4
        asr
        move    R5, R7
        moves   R0, R13
        bpl     @ConvexAxisReady
        nop
        move    R5, R2
@ConvexAxisReady:
        with    R5
        asr
        hib
        lsr
        bcs     @ConvexSub
        nop
        with    R4
        add     R5
        bra     @ConvexSigned
        nop
@ConvexSub:
        with    R4
        sub     R5
@ConvexSigned:
        bmi     ConvexClipOutside
        nop
        move    R8, R4
        from    R13
        lsr
        bcc     ConvexClipCrossingIn
        nop
ConvexClipEmitInside:
        movew   (R9), R7
        inc     R9
        inc     R9
        movew   (R9), R2
        inc     R9
        inc     R9
        movew   (R9), R3
        inc     R9
        inc     R9
        inc     R12
        bra     ConvexClipAdvance
        nop
ConvexClipOutside:
        sub     R0
        to      R8
        sub     R4
        from    R13
        lsr
        bcs     ConvexClipCrossingOut
        nop
ConvexClipAdvance:
        move    R6, R8
        dec     R11
        bne     ConvexClipEdgeLoop
        nop
        sm      (CONVEX_OUTPUT_CURSOR), R9
        sm      (CONVEX_OUTPUT_COUNT), R12
        lm      R11, (CONVEX_CLIP_RETURN)
        ret
        nop
ConvexClipCrossingIn:
        ibt     R1, #1
        bra     ConvexClipCrossing
        nop
ConvexClipCrossingOut:
        ibt     R1, #0
ConvexClipCrossing:
        sm      (CONVEX_OUTPUT_CURSOR), R9
        sm      (CONVEX_CURRENT_PTR), R10
        sm      (CONVEX_EDGE_COUNT), R11
        sm      (CONVEX_OUTPUT_COUNT), R12
        sm      (CONVEX_CUR_MAG), R8
        sm      (CONVEX_CUR_INSIDE), R1
        from    R13
        xor     #1
        sm      (CONVEX_PREV_INSIDE), R0
        ; Current vertex is at R10 - 6; previous is at R10 - 12 (or CONVEX_PREV_RIGHT on edge 0).
        with    R10
        sub     #6
        lm      R0, (CONVEX_COUNT)
        from    R11
        cmp     R0
        beq     @ConvexCrossFirstEdge
        nop
        from    R10
        to      R9
        sub     #6
        bra     @ConvexCrossPtrsReady
        nop
@ConvexCrossFirstEdge:
        lm      R9, (CONVEX_PREV_RIGHT)
@ConvexCrossPtrsReady:
        move    R4, R8
        move    R5, R6
        moves   R1, R1
        bne     @ConvexAssignReady
        nop
        move    R0, R10
        move    R10, R9
        move    R9, R0
        move    R0, R4
        move    R4, R5
        move    R5, R0
.ifdef PLAYABLE_MAP_ID
@ConvexAssignReady:
        sm      (CONVEX_IN_RIGHT), R10
        sm      (CONVEX_OUT_RIGHT), R9
        move    R1, R4
        move    R2, R5
ConvexClipInterpolate:
        jal     ConvexInterpolateEdgeKeepCache
        move    R9, R8
        lm      R12, (CONVEX_OUTPUT_COUNT)
        inc     R12
.else
@ConvexAssignReady:
        sm      (CONVEX_INSIDE_MAG), R4
        sm      (CONVEX_OUTSIDE_MAG), R5
  .repeat 3, k
        ldw     (R10)
        sm      (CONVEX_IN_RIGHT + 2*k), R0
        inc     R10
        inc     R10
  .endrepeat
  .repeat 3, k
        ldw     (R9)
        sm      (CONVEX_OUT_RIGHT + 2*k), R0
        inc     R9
        inc     R9
  .endrepeat
ConvexClipInterpolate:
        jal     ConvexInterpolateEdge
        nop
        CONVEX_EMIT_VIEW CONVEX_INTER_RIGHT, CONVEX_INTER_UP, CONVEX_INTER_DEPTH
        lm      R9, (CONVEX_OUTPUT_CURSOR)
        lm      R12, (CONVEX_OUTPUT_COUNT)
.endif
        lm      R10, (CONVEX_CURRENT_PTR)
        lm      R11, (CONVEX_EDGE_COUNT)
        lm      R8, (CONVEX_CUR_MAG)
        lm      R1, (CONVEX_CUR_INSIDE)
        lm      R13, (CONVEX_PREV_INSIDE)
        moves   R1, R1
        beq     @ConvexCrossAdvance
        nop
        from    R10
        to      R4
        sub     #6
        movew   R7, (R4)
        inc     R4
        inc     R4
        movew   R2, (R4)
        inc     R4
        inc     R4
        movew   R3, (R4)
        GSU_ABSOLUTE_GOTO ConvexClipEmitInside
@ConvexCrossAdvance:
        GSU_ABSOLUTE_GOTO ConvexClipAdvance
