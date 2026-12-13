; Form the signed-word screen numerator and denominator. The edge walker
; leaves sampleY-lowerY in R2, so the lower record's Y need not be read again.
.macro TEXTURE_SHADE_EDGE_DIVISOR
        to      R1
        sub     R5
        from    R1
        to      R2
        sub     R2
.endmacro

; R10 and R9 name upper and lower 10-byte {X,Y,S,T,depth} screen records.
; Return Q7 X in R0 and signed Q4 S/T through the selected edge output ABI.
TextureIntersectActiveEdgeShaded:
.if .defined(PLAYABLE_E1M1_X3_WORLD_CLIP)
        lm      R0, (CONVEX_SAMPLE_Y)
; Both world walkers already returned sampleY in R0. The public entry still
; reloads it for callers whose dispatch consumes that register.
TextureIntersectActiveEdgeShadedSampleY:
        .assert * - TextureIntersectActiveEdgeShaded = 3, error, "Shaded edge reload changed size"
.endif
.if .defined(PLAYABLE_E1M1_X3_WORLD_CLIP)
        ; Batch all nine movew reads from R10/R9 before the seven sm stores
        ; to eliminate all five sm->movew RAM write-buffer stalls (~40c/edge).
        movew   R4, (R10)
        inc     R10
        inc     R10
        movew   R5, (R10)
        TEXTURE_SHADE_EDGE_DIVISOR
        inc     R10
        inc     R10
        movew   R8, (R10)
        inc     R10
        inc     R10
        movew   R12, (R10)
        inc     R10
        inc     R10
        movew   R5, (R10)              ; Upper Y is dead. Keep base depth in R5; R10 now dead.

        movew   R6, (R9)
        ; Skip the lower Y word. S, T and depth do not modify live R1/R2/R13.
        with    R9
        add     #4
        movew   R3, (R9)               ; Lower S.
        inc     R9
        inc     R9
        movew   R10, (R9)              ; Lower T.
        inc     R9
        inc     R9
        movew   R0, (R9)               ; Lower depth.

        sm      (TEXTURE_EDGE_RETURN), R11
        sub     R5
        sm      (TEXTURE_DELTA_DEPTH), R0
        from    R3
        sub     R8
        sm      (TEXTURE_DELTA_S), R0
        from    R10
        sub     R12
        sm      (TEXTURE_DELTA_T), R0
        sm      (TEXTURE_BASE_S), R8
        sm      (TEXTURE_BASE_T), R12
        sm      (CONVEX_BASE_RIGHT), R4
        from    R6
        sub     R4
        sm      (CONVEX_DELTA_RIGHT), R0
        move    R0, R1
        jal     TextureDivideQ12EdgeCachedWindow
TextureScreenEdgeQuotientReady:
        ; Drop the low two bits to preserve the original promoted Q10 result.
        ibt     R1, #$FC
        with    R3
        and     R1
        sm      (CONVEX_FACTOR), R3
        bra     TextureShadeIntersectModeDispatch
        nop
.else
        ; Batch CONVEX_SAMPLE_Y and all nine movew reads from R10/R9 before the
        ; eight sm stores to eliminate every sm->movew/lm RAM write-buffer stall.
        lm      R0, (CONVEX_SAMPLE_Y)
        movew   R4, (R10)
        inc     R10
        inc     R10
        movew   R5, (R10)
        TEXTURE_SHADE_EDGE_DIVISOR
        inc     R10
        inc     R10
        movew   R8, (R10)
        inc     R10
        inc     R10
        movew   R12, (R10)
        inc     R10
        inc     R10
        movew   R5, (R10)              ; Upper Y is dead. Keep base depth in R5; R10 now dead.

        movew   R6, (R9)
        ; Skip the lower Y word. S, T and depth do not modify live R1/R2/R13.
        with    R9
        add     #4
        movew   R3, (R9)               ; Lower S.
        inc     R9
        inc     R9
        movew   R10, (R9)              ; Lower T.
        inc     R9
        inc     R9
        movew   R0, (R9)               ; Lower depth.

        sm      (TEXTURE_EDGE_RETURN), R11
        sub     R5
        sm      (TEXTURE_DELTA_DEPTH), R0
        from    R3
        sub     R8
        sm      (TEXTURE_DELTA_S), R0
        from    R10
        sub     R12
        sm      (TEXTURE_DELTA_T), R0
        sm      (TEXTURE_BASE_S), R8
        sm      (TEXTURE_BASE_T), R12
        sm      (CONVEX_BASE_RIGHT), R4
        from    R6
        sub     R4
        sm      (CONVEX_DELTA_RIGHT), R0
        move    R0, R1
        jal     TextureDivideQ12EdgeCachedWindow
TextureScreenEdgeQuotientReady:
        ; Drop the low two bits to preserve the original promoted Q10 result.
        ibt     R1, #$FC
        with    R3
        and     R1
        sm      (CONVEX_FACTOR), R3
        bra     TextureShadeIntersectModeDispatch
        nop
.endif
