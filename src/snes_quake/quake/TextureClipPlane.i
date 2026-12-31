TextureClipEdgeLoop:
        movew   R7, (R10)
        inc     R10
        inc     R10
        movew   R2, (R10)
        inc     R10
        inc     R10
        movew   R3, (R10)
        inc     R10
        inc     R10
TextureClipComputeDist:
        ; Keep R6=PREV_MAG, R8=OUT, R10=CURR+6, R11=EDGES, R12=OUT_CNT, R13=(axis<<15)|(sub<<8)|PREV_IN.
        from    R3
        to      R4
        asr
        move    R5, R7
        moves   R0, R13
        bpl     @ClipAxisReady
        nop
        move    R5, R2
@ClipAxisReady:
        with    R5
        asr
        hib
        lsr
        bcs     @ClipSub
        with    R4
        add     R5
        bra     @ClipSigned
        nop
@ClipSub:
        sub     R5
@ClipSigned:
        bmi     TextureClipOutside
        nop
        move    R9, R4
        from    R13
        lsr
        bcc     TextureClipTransitionIn
        nop
TextureClipEmitInside:
        ; Batch S/T reads before all five output writes, then interleave
        ; R10/R12 updates between stores with zero byte growth to hide RAM stalls.
        movew   R0, (R10)
        inc     R10
        inc     R10
        movew   R1, (R10)
        movew   (R8), R7
        inc     R8
        inc     R8
        inc     R10
        inc     R10
        movew   (R8), R2
        inc     R8
        inc     R8
        inc     R12
        movew   (R8), R3
.ifdef PLAYABLE_MAP_ID
        .export FlatClipEmitSTSite
FlatClipEmitSTSite:
.endif
        inc     R8
        inc     R8
        movew   (R8), R0
        inc     R8
        inc     R8
        movew   (R8), R1
        inc     R8
        bra     TextureClipAdvance
        inc     R8
TextureClipOutside:
        sub     R0
        to      R9
        sub     R4
        from    R13
        lsr
        bcs     TextureClipTransitionOut
        nop
        with    R10
        add     #4
TextureClipAdvance:
.ifdef PLAYABLE_MAP_ID
        .assert TextureClipAdvance - FlatClipEmitSTSite = 22, error, "Flat clip emit branch changed"
.endif
        move    R6, R9
        dec     R11
        bne     TextureClipEdgeLoop
        nop
TextureClipDone:
        lm      R11, (TEXTURE_CLIP_RETURN)
        sm      (CONVEX_OUTPUT_CURSOR), R8
        sm      (CONVEX_OUTPUT_COUNT), R12
        ret
TextureClipTransitionIn:
        lm      R0, (CONVEX_COUNT)
        cmp     R11
        bcs     TextureClipTransitionInReal
        nop
        with    R10
        add     #4
        bra     TextureClipAdvance
        inc     R13
.ifdef PLAYABLE_MAP_ID
.assert * - TextureClipPlane <= 176, error, "TextureClipPlane all-inside path exceeds 11 cache lines"
.endif
TextureClipTransitionOut:
.ifndef PLAYABLE_MAP_ID
        ibt     R1, #0
        bra     TextureClipTransition
        nop
.endif
TextureClipTransitionInReal:
.ifndef PLAYABLE_MAP_ID
        ibt     R1, #1
.endif
TextureClipTransition:
        lm      R2, (CONVEX_COUNT)
.ifndef PLAYABLE_MAP_ID
        sm      (CONVEX_OUTPUT_CURSOR), R8
.endif
        sm      (CONVEX_EDGE_COUNT), R11
        sm      (CONVEX_OUTPUT_COUNT), R12
        sm      (CONVEX_CUR_MAG), R9
.ifndef PLAYABLE_MAP_ID
        sm      (CONVEX_CUR_INSIDE), R1
.endif
        from    R13
        xor     #1
        sm      (CONVEX_PREV_INSIDE), R0
        with    R10
        sub     #6
        sm      (CONVEX_CURRENT_PTR), R10
        move    R7, R9
        ; Only the first crossing wraps to the last record.
        from    R10
        to      R9
        sub     #10
        from    R11
        sub     R2
        bne     @ClipCrossPtrsReady
        nop
        lm      R9, (CONVEX_PREV_RIGHT)
@ClipCrossPtrsReady:
.ifdef PLAYABLE_MAP_ID
        ; Bit 0 is the previous side. Set up IN (R10,R1), OUT (R5,R2)
        ; directly in crossing order. Save the output cursor in the spilled edge counter.
        from    R13
        lsr
        bcs     @Leaving
        nop
        move    R5, R9
        move    R1, R7
        move    R2, R6
        bra     @Ordered
        nop
@Leaving:
        move    R5, R10
        move    R10, R9
        move    R1, R6
        move    R2, R7
@Ordered:
        move    R11, R8
TextureClipInterpScale:
        from    R1
        add     R2
        bcs     TextureClipInterpScaleDown
        nop
        bmi     TextureClipInterpScaleDown
        nop
TextureClipInterpDivideReady:
        move    R8, R1
        move    R9, R0
.ifdef PLAYABLE_WORLD_SCREEN_CACHE_FLAT_ONLY
        .export FlatBrushClipMirrorLimit
FlatBrushClipMirrorLimit = * + 1
        iwt     R4, #GSU_DIVIDE_Q12_HOT_MIRROR_FULL_ENTRIES+1
.else
        iwt     R4, #GSU_DIVIDE_Q12_HOT_MIRROR_LOOKUP_ENTRIES+1
.endif
        ; The unmodified sum is still in R0 after saving it to R9.
        cmp     R4
        bcs     TextureClipInterpSlowStub
        nop
        add     R9
        add     R0
        iwt     R4, #GSU_DIVIDE_Q12_HOT_MIRROR_OFFSET-GSU_DIVIDE_Q12_RECIPROCAL_ENTRY_BYTES
        with    R4
        add     R0
        sub     R0
        ramb
        movew   R6, (R4)
        inc     R4
        inc     R4
        movew   R13, (R4)
        inc     R0
        ramb
        from    R8
        lmult
        move    R3, R4
        move    R6, R13
        from    R8
        lmult
        rol                             ; LMULT already exposes bit 15 in carry.
        with    R3
        add     R0
        ; Compare the low 15 bits with the scaled numerator (< 32768).
        from    R4
        sub     R8
        xor     R4
        bmi     TextureClipInterpSlowStub
        nop
TextureClipInterpQuotientReady:
        iwt     R1, #2048
        move    R0, R3
        cmp     R1
        bcc     TextureClipInterpInsideBase
        nop
        iwt     R0, #4096
        sub     R3
        move    R9, R5
        bra     TextureClipInterpComponents
        nop
TextureClipInterpSlowStub:
        GSU_ABSOLUTE_GOTO TextureClipInterpSlowDivide
TextureClipInterpScaleDown:
        with    R1
        lsr
        with    R2
        lsr
        bne     TextureClipInterpScaleBack
        nop
        move    R2, #1
TextureClipInterpScaleBack:
        bra     TextureClipInterpScale
        nop
TextureClipInterpInsideBase:
        move    R9, R10
        move    R10, R5
TextureClipInterpComponents:
        add     R0
        add     R0
        to      R6
        add     R0
        .export FlatClipComponentCount, FlatClipOutputStep
FlatClipComponentCount = * + 1
  .if BSP_RENDER_SCALE = 2
        move    R12, #5
        iwt     R8, #$4000
        iwt     R13, #TextureClipInterpCompLoop
TextureClipInterpCompLoop:
        movew   R5, (R9)
        inc     R9
        inc     R9
        movew   R7, (R10)
        inc     R10
        inc     R10
        with    R7
        sub     R5
        from    R12
        .export FlatClipSTThreshold
FlatClipSTThreshold:
        sub     #3                      ; Flat uses #1 so all three positions round.
        bmi     TextureClipInterpST
        nop
        BSP_SIGNED_MUL_SCALED8_SHIFT_NEAREST12 R7
        bra     TextureClipInterpStore
        nop
TextureClipInterpST:
        BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12 R7
TextureClipInterpStore:
        add     R5
        movew   (R11), R0
        inc     R11
        loop
        inc     R11
  .else
        move    R12, #5
        iwt     R13, #TextureClipInterpCompLoop
TextureClipInterpCompLoop:
        movew   R5, (R9)
        inc     R9
        inc     R9
        movew   R7, (R10)
        inc     R10
        inc     R10
        with    R7
        sub     R5
        BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12 R7
        add     R5
        movew   (R11), R0
        inc     R11
        loop
        inc     R11
  .endif
        from    R11
        to      R8
FlatClipOutputStep = * + 1
        add     #0                      ; Flat skips both unused texture words.
        lm      R11, (CONVEX_EDGE_COUNT)
        lm      R12, (CONVEX_OUTPUT_COUNT)
        inc     R12
.else

        moves   R1, R1
        bne     @ClipAssignReady
        nop
        move    R0, R10
        move    R10, R9
        move    R9, R0
        move    R0, R7
        move    R7, R6
        move    R6, R0
@ClipAssignReady:
        sm      (CONVEX_INSIDE_MAG), R7
        sm      (CONVEX_OUTSIDE_MAG), R6
  .repeat 3, k
        ldw     (R10)
        sm      (CONVEX_IN_RIGHT + 2*k), R0
        inc     R10
        inc     R10
  .endrepeat
        ldw     (R10)
        sm      (TEXTURE_IN_S), R0
        inc     R10
        inc     R10
        ldw     (R10)
        sm      (TEXTURE_IN_T), R0
  .repeat 3, k
        ldw     (R9)
        sm      (CONVEX_OUT_RIGHT + 2*k), R0
        inc     R9
        inc     R9
  .endrepeat
        ldw     (R9)
        sm      (TEXTURE_OUT_S), R0
        inc     R9
        inc     R9
        ldw     (R9)
        sm      (TEXTURE_OUT_T), R0
        jal     TextureInterpolateEdge
        TEXTURE_EMIT_VIEW CONVEX_INTER_RIGHT, CONVEX_INTER_UP, CONVEX_INTER_DEPTH, TEXTURE_INTER_S, TEXTURE_INTER_T
        lm      R8, (CONVEX_OUTPUT_CURSOR)
        lm      R11, (CONVEX_EDGE_COUNT)
        lm      R12, (CONVEX_OUTPUT_COUNT)
.endif
        lm      R13, (CONVEX_PREV_INSIDE)
        lm      R9, (CONVEX_CUR_MAG)
        lm      R10, (CONVEX_CURRENT_PTR)
.ifdef PLAYABLE_MAP_ID
        from    R13                     ; Restored side already toggled for this crossing.
        lsr
        bcc     @ClipCrossingOutside
        nop
.else
        lm      R1, (CONVEX_CUR_INSIDE)
        moves   R1, R1
        beq     @ClipCrossingOutside
        nop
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
.ifdef PLAYABLE_MAP_ID
        GSU_ABSOLUTE_GOTO TextureClipEmitInside
@ClipCrossingOutside:
        with    R10
        add     #10
        GSU_ABSOLUTE_GOTO TextureClipAdvance
.assert .loword(*) <= ((.loword(TextureClipPlane) & $FFF0) + GSU_CACHE_BYTES), lderror, "TextureClipPlane inline interpolation escaped cache window"
; Test both Y planes and, when R6 is set, the remaining X plane. Use
; the same signed half-terms as TextureClipComputeDist. LOOP clears sign.
TextureClipTestBounds:
        .assert TEXTURE_VIEW_RECORD_BYTES = 10, error, "Clip vertex stride changed"
        iwt     R13, #@Vertex
@Vertex:
        ldw     (R2)
        to      R4
        asr
        inc     R2
        inc     R2
        ldw     (R2)
        to      R1
        asr
        inc     R2
        inc     R2
        ldw     (R2)
        asr
        to      R3
        add     R1
        to      R5
        sub     R1
        sub     R4
        and     R6
        or      R5
        or      R3
        bmi     @Done
        nop
        with    R2
        add     #6
        loop
        nop
@Done:
        ret
.assert .loword(*) <= ((.loword(TextureClipPlane) & $FFF0) + GSU_CACHE_BYTES), lderror, "Clip bounds check escaped cache window"
TextureClipInterpSlowDivide:
        move    R0, R8
        move    R1, R9
        move    R3, #0
        move    R12, #12
        iwt     R13, #TextureClipInterpDivLoop
TextureClipInterpDivLoop:
        add     R0
        with    R3
        add     R3
        to      R2
        sub     R1
        bcc     TextureClipInterpDivNext
        nop
        move    R0, R2
        inc     R3
TextureClipInterpDivNext:
        loop
        nop
        GSU_ABSOLUTE_GOTO TextureClipInterpQuotientReady
.else
        GSU_ABSOLUTE_GOTO TextureClipReprimeEmit
@ClipCrossingOutside:
        with    R10
        add     #10
        GSU_ABSOLUTE_GOTO TextureClipReprimeAdvance
.endif
