; Self-contained 512-byte bank-$70 RAM-cached T4 edge stepping, intersection,
; perspective factor, Q12 division, and row staging kernel at $703400..$7035FF
; (reusing idle GSU_FACE_COLOR_CODE RAM during Full mode, zero GSU ROM cost).
T4WorldEdgeLoopRAM:
        .assert (GSU_LIGHTMAP_ROW_STAGE_OFFSET & 3) = 0, error, "T4 row stage must be 4-byte aligned for left/right bit-1 return dispatch"
        cache
        lm      R0, (CONVEX_RASTER_Y)
        swap
T4RomRowLoopSwappedY:
        lsr
        move    R1, #64
        add     R1
        lm      R10, (CONVEX_FORWARD_PTR)
        sm      (CONVEX_SAMPLE_Y), R0

        link    #3
        bra     T4RomWalkForward
        nop
        bmi     T4RomForwardAccepted
        nop
        GSU_ABSOLUTE_GOTO T4RomForwardStep
T4RomForwardAccepted:
        iwt     R7, #GSU_TEXTURE_EDGE_DIVIDE_CACHE_OFFSET
        GSU_ABSOLUTE_GOTO T4RomIntersectEdge
T4RomForwardDone:
        ; T4RomIntersectEdge wrote left {X, S, T, depth} at row+0/+4/+8/+12 and returned R10=row+0.
        inc     R10
        inc     R10
        lm      R1, (CONVEX_REVERSE_PTR)
        sm      (TEXTURE_COORD_PTR), R10
        move    R10, R1
        link    #3
        bra     T4RomWalkReverse
        nop
        bmi     T4RomReverseAccepted
        nop
        GSU_ABSOLUTE_GOTO T4RomReverseStep
T4RomReverseAccepted:
        iwt     R7, #GSU_TEXTURE_EDGE_DIVIDE_CACHE_OFFSET+GSU_TEXTURE_EDGE_DIVIDE_CACHE_ENTRY_BYTES
        bra     T4RomIntersectEdge
        nop
T4RomReverseDone:
        ; T4RomIntersectEdge wrote right {X, S, T, depth} at row+2/+6/+10/+14 and returned R0=rightX, R10=row+2.
        dec     R10
        dec     R10
        movew   R1, (R10)
        sub     R1
        bpl     T4RomRightOrdered
        nop
        GSU_ABSOLUTE_GOTO T4RomRightReverse
T4RomRightOrdered:
        lm      R0, (CONVEX_RASTER_Y)
        lm      R1, (CONVEX_TOP_PTR)
        with    R10
        add     #15
        inc     R10
        sm      (TEXTURE_COORD_PTR), R10
T4RomNextRowCmp:
        cmp     R1
        bne     T4RomAdvanceRow
        inc     R0
        GSU_ABSOLUTE_GOTO T4LightmapReplayAvailable
T4RomAdvanceRow:
        sm      (CONVEX_RASTER_Y), R0
        bra     T4RomRowLoopSwappedY
        swap
T4RomNextRow:
        lm      R0, (CONVEX_RASTER_Y)
        lm      R1, (CONVEX_TOP_PTR)
        bra     T4RomNextRowCmp
        nop

T4RomWalkForward:
        to      R9
        from    R10
        add     #TEXTURE_SHADE_SCREEN_RECORD_BYTES
        lm      R0, (CONVEX_SCREEN_END_PTR)
        sub     R9
        bne     T4RomWalkSampleY
        with    R9
        lm      R9, (TEXTURE_EDGE_WALK_SCREEN_START)
        bra     T4RomWalkSampleY
        with    R9

T4RomWalkReverse:
        iwt     R0, #TEXTURE_SCREEN
        move    R9, R10
        sub     R10
        bne     :+
        nop
        lm      R9, (CONVEX_SCREEN_END_PTR)
:       with    R9
        sub     #TEXTURE_SHADE_SCREEN_RECORD_BYTES
        with    R9
T4RomWalkSampleY:
        to      R8                      ; gsu-lint: allow-prefix (pairs with caller WITH R9 as MOVE R8, R9)
        inc     R8
        inc     R8
        movew   R1, (R8)
        lm      R0, (CONVEX_SAMPLE_Y)
        to      R2
        sub     R1
        ret

; Exact T4 shaded edge intersection (R0=sampleY, R2=sampleY-lowerY, R10=upper,
; R9=lower, R7=edge divide cache). Writes {X, S, T, depth} directly to
; (TEXTURE_COORD_PTR)+{0,4,8,12} interleaved with multiplies; returns R0=X, R10=out_ptr.
T4RomIntersectEdge:
        inc     R10
        inc     R10
        move    R1, R10
        movew   R5, (R1)
        sm      (TEXTURE_BASE_T), R9
        to      R8
        sub     R5
        from    R8
        to      R2
        sub     R2
        with    R10
        add     #6
        movew   R5, (R10)
        sm      (TEXTURE_BASE_S), R1
        jal     T4RomEdgeDivCache
T4RomScreenQuotientReady:
        ; Inline perspective factor (R3=screen factor, R5=base depth).
        ; Mask R3 to Q10 promoted to Q12 and scale by 8 into R6/CONVEX_FACTOR.
        ibt     R0, #$FC
        and     R3
        add     R0
        add     R0
        to      R6
        add     R0
        sm      (CONVEX_FACTOR), R6
        bpl     T4RomPerspScaled
        nop
T4RomUnityJump:
        GSU_ABSOLUTE_GOTO T4RomUnityOutputsCold
T4RomPerspScaled:
        from    R5
        lmult
        rol
        move    R8, R0
        lm      R10, (TEXTURE_BASE_T)
        with    R10
        add     #8
        movew   R7, (R10)
        with    R7
        sub     R5
        beq     T4RomConstDepth
        nop
        BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12 R7
        move    R1, R0
        from    R5
        add     R7
        to      R2
        sub     R1
        from    R8
        sub     R2
        beq     T4RomUnityJump
        nop
T4RomPerspDivide:
        move    R9, R2
        jal     T4RomPerspLookupLoaded
        from    R3
        add     R3
        add     R0
        to      R6
        add     R0
T4RomScaledAttributes:
        BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12 R7
        to      R12
        add     R5
        bra     T4RomScaledST
        nop
; Constant-depth edges (DELTA_DEPTH=0): R12=R5, and floor(4096*q/R5) = R3 - ceil(r/R5),
; so r=0 -> R6 unchanged, r>0 and R5>=4096 -> R6-=8, else exact divide.
T4RomConstDepth:
        move    R12, R5
        with    R4
        add     R4
        beq     T4RomScaledST
        nop
        with    R6
        sub     #8
        iwt     R0, #$F000
        and     R5
        bne     T4RomScaledST
        nop
        move    R2, R5
        bra     T4RomPerspDivide
        nop
T4RomScaledST:
        lm      R8, (TEXTURE_BASE_S)
        lm      R9, (TEXTURE_BASE_T)
        lm      R10, (TEXTURE_COORD_PTR)
        inc     R8
        inc     R8
        movew   R5, (R8)
        with    R9
        add     #4
        movew   R7, (R9)
        with    R7
        sub     R5
        with    R10
        add     #12
        movew   (R10), R12
        BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12 R7
        to      R12
        add     R5

        inc     R8
        inc     R8
        movew   R5, (R8)
        inc     R9
        inc     R9
        movew   R7, (R9)
        with    R7
        sub     R5
        with    R10
        sub     #8
        movew   (R10), R12
        BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12 R7
        to      R12
        add     R5

        with    R8
        sub     #6
        movew   R5, (R8)
        with    R9
        sub     #6
        movew   R7, (R9)
        with    R7
        sub     R5
        lm      R6, (CONVEX_FACTOR)
        with    R10
        add     #4
        movew   (R10), R12
        BSP_SIGNED_MUL_SCALED8_SHIFT12 R7
        add     R5
        with    R10
        sub     #8
        movew   (R10), R0
T4RomReturnDispatch:
        from    R10
        to      R1
        and     #2
        bne     T4RomReturnRight
        nop
        GSU_ABSOLUTE_GOTO T4RomForwardDone
T4RomReturnRight:
        GSU_ABSOLUTE_GOTO T4RomReverseDone

T4RomPerspLookupLoaded:
        iwt     R10, #T4RomDivLoaded
T4RomPerspLookup:
        iwt     R4, #GSU_DIVIDE_Q12_HOT_MIRROR_FULL_ENTRIES+1
        from    R2
        sub     R4
        bcs     T4RomMirrorMissJump
        from    R2
        add     R2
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
        jmp     R10
        nop
T4RomMirrorMissJump:
        GSU_ABSOLUTE_GOTO TextureEndpointDivideHotMirrorMissCold

T4RomEdgeDivCache:
        move    R9, R2
        movew   R1, (R7)
        from    R9
        sub     R1
        bne     T4RomEdgeDivCacheMissJump
        nop
        inc     R7
        inc     R7
        movew   R6, (R7)
        inc     R7
        inc     R7
        movew   R13, (R7)
T4RomDivLoaded:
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
        sub     R8
        bcs     T4RomDivReady
        nop
        ; Inline exact one-high correction (4096*R8 - R3*R9 in [-R9, R9-1]) inside cache.
        move    R6, R9
        from    R3
        lmult
        from    R8
        lob
        swap
        add     R0
        add     R0
        add     R0
        add     R0
        sub     R4
        bpl     T4RomDivReady
        nop
        dec     R3
T4RomDivReady:
        ret
T4RomEdgeDivCacheMissJump:
        GSU_ABSOLUTE_GOTO T4RomEdgeDivCacheMiss

T4WorldEdgeLoopHotEnd:
.assert T4WorldEdgeLoopHotEnd - T4WorldEdgeLoopRAM <= GSU_CACHE_BYTES, error, "T4WorldEdgeLoopRAM hot window exceeds 512-byte GSU cache"
.res GSU_CACHE_BYTES - (* - T4WorldEdgeLoopRAM), $01
