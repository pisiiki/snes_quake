ConvexInterpolateDivideReady:
.ifdef PLAYABLE_MAP_ID
        move    R8, R1
        to      R9
        from    R1
        add     R2
        iwt     R4, #GSU_DIVIDE_Q12_HOT_MIRROR_LOOKUP_ENTRIES+1
        from    R9
        cmp     R4
        bcs     ConvexInterpolateSlowDivide
        nop
        from    R9
        add     R9
        add     R0
        iwt     R4, #GSU_DIVIDE_Q12_HOT_MIRROR_OFFSET-GSU_DIVIDE_Q12_RECIPROCAL_ENTRY_BYTES
        with    R4
        add     R0
        sub     R0
        ramb
        movew   R12, (R4)
        inc     R4
        inc     R4
        movew   R13, (R4)
        inc     R0
        ramb
        move    R6, R12
        from    R8
        lmult
        move    R3, R4
        move    R6, R13
        from    R8
        lmult
        with    R4
        add     R4
        rol
        with    R3
        add     R0
        from    R4
        lsr
        cmp     R8
        bcc     ConvexInterpolateSlowDivide
        nop
.else
        move    R0, R1                   ; Remainder/numerator.
        to      R1
        add     R2                       ; Positive denominator.
        move    R3, #0
        move    R12, #12
        iwt     R13, #ConvexInterpolateDivideLoop
ConvexInterpolateDivideLoop:
        add     R0
        with    R3
        add     R3
        to      R2
        sub     R1
        bcc     ConvexInterpolateDivideNext
        nop
        move    R0, R2
        inc     R3
ConvexInterpolateDivideNext:
        loop
        nop
.endif
ConvexInterpolateQuotientReady:
        .assert CONVEX_IN_UP = CONVEX_IN_RIGHT + 2 && CONVEX_IN_DEPTH = CONVEX_IN_RIGHT + 4, error, "Convex IN layout changed"
        .assert CONVEX_OUT_UP = CONVEX_OUT_RIGHT + 2 && CONVEX_OUT_DEPTH = CONVEX_OUT_RIGHT + 4, error, "Convex OUT layout changed"
        .assert CONVEX_INTER_UP = CONVEX_INTER_RIGHT + 2 && CONVEX_INTER_DEPTH = CONVEX_INTER_RIGHT + 4, error, "Convex INTER layout changed"
        iwt     R1, #2048
        move    R0, R3
        cmp     R1
        bcc     ConvexInterpolateInsideBase
        nop
        iwt     R0, #4096
        sub     R3
.ifdef PLAYABLE_MAP_ID
        lm      R9, (CONVEX_OUT_RIGHT)
        lm      R10, (CONVEX_IN_RIGHT)
.else
        iwt     R9, #CONVEX_OUT_RIGHT
        iwt     R10, #CONVEX_IN_RIGHT
.endif
        bra     ConvexInterpolateComponents
        nop
ConvexInterpolateInsideBase:
.ifdef PLAYABLE_MAP_ID
        lm      R9, (CONVEX_IN_RIGHT)
        lm      R10, (CONVEX_OUT_RIGHT)
.else
        iwt     R9, #CONVEX_IN_RIGHT
        iwt     R10, #CONVEX_OUT_RIGHT
.endif
ConvexInterpolateComponents:
        ; R0 = factor in [0,2048]; keep R6 = factor*8 across component loop & S/T tail.
.ifndef PLAYABLE_MAP_ID
        sm      (CONVEX_FACTOR), R0
.endif
        add     R0
        add     R0
        to      R6
        add     R0
.ifdef PLAYABLE_MAP_ID
        lm      R11, (CONVEX_OUTPUT_CURSOR)
.else
        iwt     R11, #CONVEX_INTER_RIGHT
.endif
        move    R12, #3
  .if BSP_RENDER_SCALE = 2
        iwt     R8, #$4000
  .endif
        iwt     R13, #ConvexInterpolateComponentLoop
ConvexInterpolateComponentLoop:
        movew   R5, (R9)
        inc     R9
        inc     R9
        movew   R7, (R10)
        inc     R10
        inc     R10
        with    R7
        sub     R5
  .if BSP_RENDER_SCALE = 2
        BSP_SIGNED_MUL_SCALED8_SHIFT_NEAREST12 R7
  .else
        BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12 R7
  .endif
        add     R5
        movew   (R11), R0
        inc     R11
        loop
        inc     R11
.ifdef PLAYABLE_MAP_ID
        move    R8, R11
        lm      R11, (CONVEX_INTERPOLATE_RETURN)
        ret
ConvexClipInterpolateEnd:
.assert .loword(ConvexClipInterpolateEnd) <= ((.loword(ConvexClipPlane) & $FFF0) + GSU_CACHE_BYTES), lderror, "ConvexInterpolateEdgeKeepCache escaped ConvexClipPlane cache"
ConvexInterpolateSlowDivide:
        move    R0, R8                   ; Remainder/numerator.
        move    R1, R9                   ; Positive denominator.
        move    R3, #0
        move    R12, #12
        iwt     R13, #ConvexInterpolateDivideLoop
ConvexInterpolateDivideLoop:
        add     R0
        with    R3
        add     R3
        to      R2
        sub     R1
        bcc     ConvexInterpolateDivideNext
        nop
        move    R0, R2
        inc     R3
ConvexInterpolateDivideNext:
        loop
        nop
        bra     ConvexInterpolateQuotientReady
        nop
; Keep textured S/T interpolation inside ConvexInterpolateEdge's 512B CACHE window.
TextureInterpolateEdgeCached:
        sm      (TEXTURE_INTERPOLATE_RETURN), R11
        jal     ConvexInterpolateEdge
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
        movew   (R8), R0
        inc     R8
        inc     R8
        movew   R5, (R9)
        movew   R7, (R10)
        with    R7
        sub     R5
        BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12 R7
        add     R5
        movew   (R8), R0
        inc     R8
        inc     R8
        lm      R11, (TEXTURE_INTERPOLATE_RETURN)
        ret
.assert .loword(*) <= ((.loword(ConvexInterpolateEdge) & $FFF0) + GSU_CACHE_BYTES), lderror, "TextureInterpolateEdgeCached escaped ConvexInterpolateEdge cache"
.else
        lm      R11, (CONVEX_INTERPOLATE_RETURN)
        ret
        nop
.endif
