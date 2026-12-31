; Self-contained 512-byte bank-$70 RAM-cached edge-major T4 world edge
; stepper, exact Q12 screen DDA, perspective divide, and row staging kernel
; at $703400..$7035FF (reuses idle GSU_FACE_COLOR_CODE RAM during Full mode,
; zero GSU ROM cost).
;
; Walks the entire forward chain (Pass 1, row+0/+4/+8/+12) then the entire
; reverse chain (Pass 2, row+2/+6/+10/+14), precomputing per-edge invariants
; and stepping the screen Q12 quotient with an exact 32-bit DDA (+128/row)
; while keeping (R1=dda_lo, R12=dda_hi, R5=z0, R7=dz, R9=row_ptr) live in
; registers across all scanlines of an edge with zero RAM write stalls.

; Dead low-RAM (<$0200, 3-byte lms/sms) scratch owned during edge staging.
T4E_END_PTR     = TEXTURE_PREV_S
T4E_END_Y       = TEXTURE_PREV_T
T4E_X0          = TEXTURE_CUR_S
T4E_DX          = TEXTURE_CUR_T
T4E_S0          = TEXTURE_IN_S
T4E_DS          = TEXTURE_IN_T
T4E_T0          = TEXTURE_OUT_S
T4E_DT          = TEXTURE_OUT_T
T4E_DY          = TEXTURE_BASE_S
T4E_N           = TEXTURE_BASE_T
T4E_N_LIMIT     = TEXTURE_DELTA_S
T4E_STEP_HI     = TEXTURE_DELTA_T
T4E_STEP_LO     = TEXTURE_INTER_S
T4E_Y_FIRST_Q7  = TEXTURE_INTER_T
T4E_UPPER_PTR   = TEXTURE_EDGE_S
T4E_LOWER_PTR   = TEXTURE_EDGE_T
T4E_SAVE_R1     = TEXTURE_LEFT_S
T4E_SAVE_R2     = TEXTURE_LEFT_T

T4WorldEdgeLoopRAM:
        .assert (GSU_LIGHTMAP_ROW_STAGE_OFFSET & 3) = 0, error, "T4 row stage must be 4-byte aligned for pass bit-1 dispatch"
        cache
        lm      R10, (CONVEX_FORWARD_PTR)
T4RomNextEdge:
        lm      R0, (T4E_END_PTR)
        from    R9
        sub     R0
        bpl     T4RomChainDoneJump
        nop
        iwt     R0, #GSU_LIGHTMAP_ROW_STAGE_OFFSET
        from    R9
        sub     R0
        lsr
        lsr
        lsr
        lsr
        swap
        lsr
        lm      R3, (T4E_Y_FIRST_Q7)
        with    R3
        add     R0
        lm      R8, (CONVEX_SCREEN_COUNT)
        move    R12, R10
@Advance:
        move    R10, R12
        from    R9
        and     #2
        bne     @StepRev
        nop
        with    R12
        add     #TEXTURE_SHADE_SCREEN_RECORD_BYTES
        lm      R0, (CONVEX_SCREEN_END_PTR)
        sub     R12
        bne     @CheckY
        nop
        lm      R12, (TEXTURE_EDGE_WALK_SCREEN_START)
        bra     @CheckY
        nop
@StepRev:
        lm      R0, (TEXTURE_EDGE_WALK_SCREEN_START)
        sub     R12
        bne     @RevSub
        nop
        lm      R12, (CONVEX_SCREEN_END_PTR)
@RevSub:
        with    R12
        sub     #TEXTURE_SHADE_SCREEN_RECORD_BYTES
@CheckY:
        from    R12
        to      R4
        add     #2
        movew   R7, (R4)
        from    R7
        sub     R3
        bpl     T4RomEdgeSetup
        dec     R8
        bne     @Advance
        nop
        GSU_ABSOLUTE_GOTO T4RomChainExhaustedCold

T4RomChainDoneJump:
        GSU_ABSOLUTE_GOTO T4RomChainDoneCold

T4RomOrderLoop:
        movew   R1, (R10)
        inc     R10
        inc     R10
        movew   R0, (R10)
        sub     R1
        bmi     T4RomSwapJump
        with    R10
        add     R2
T4RomOrderAfterSwap:
        loop
        inc     R10
T4RomAllDone:
        GSU_ABSOLUTE_GOTO T4LightmapReplayAvailable
T4RomSwapJump:
        GSU_ABSOLUTE_GOTO T4RomSwapRowCold

T4RomEdgeSetup:
        sm      (T4E_UPPER_PTR), R10
        sm      (T4E_LOWER_PTR), R12
        move    R11, R12
        movew   R0, (R10)
        movew   R1, (R11)
        with    R1
        sub     R0
        sm      (T4E_X0), R0
        sm      (T4E_DX), R1
        inc     R10
        inc     R10
        movew   R4, (R10)
        dec     R3
        from    R3
        to      R8
        sub     R4
        from    R7
        to      R2
        sub     R4
        sm      (T4E_DY), R2
        sm      (T4E_N), R8
        lm      R0, (T4E_END_Y)
        from    R7
        cmp     R0
        bpl     @EndClip
        nop
        move    R0, R7
@EndClip:
        sub     R4
        sm      (T4E_N_LIMIT), R0
        inc     R10
        inc     R10
        with    R11
        add     #4
        movew   R0, (R10)
        movew   R1, (R11)
        with    R1
        sub     R0
        sm      (T4E_S0), R0
        sm      (T4E_DS), R1
        inc     R10
        inc     R10
        inc     R11
        inc     R11
        movew   R0, (R10)
        movew   R1, (R11)
        with    R1
        sub     R0
        sm      (T4E_T0), R0
        sm      (T4E_DT), R1
        inc     R10
        inc     R10
        inc     R11
        inc     R11
        movew   R5, (R10)
        movew   R7, (R11)
        with    R7
        sub     R5
        iwt     R10, #T4RomEdgeDivLoaded
        GSU_ABSOLUTE_GOTO T4RomPerspLookup

T4RomEdgeDivLoaded:
        ; Exact Q12 DDA step (+128): step_hi=(hi<<7)+(lo>>8), step_lo=(lo<<8).
        ; Used only when dy > 128, where recip_hi = floor(4096/dy) <= 31 < 256.
        from    R6
        swap
        to      R10
        lsr
        from    R13
        hib
        add     R10
        sm      (T4E_STEP_HI), R0
        from    R13
        lob
        swap
        sm      (T4E_STEP_LO), R0
        from    R8
        lmult
        move    R12, R4
        move    R6, R13
        from    R8
        lmult
        with    R4
        add     R4
        rol
        with    R12
        add     R0
        move    R1, R4

; Inner scanline loop: (R1=dda_lo, R12=dda_hi, R5=z0, R7=dz, R9=row_ptr) stay live.
T4RomEdgeRowLoop:
        from    R12
        and     #3
        bne     T4RomMaskQ10
        from    R1
        lsr
        lm      R8, (T4E_N)
        sub     R8
        bcs     T4RomMaskQ10
        sub     R0
        GSU_ABSOLUTE_GOTO T4RomDDASlowCold
T4RomMaskQ10:
        from    R12
        sub     R0
        add     R0
        add     R0
        to      R6
        add     R0
        lm      R2, (T4E_DX)
        lm      R3, (T4E_X0)
        BSP_SIGNED_MUL_SCALED8_SHIFT12 R2
        add     R3
        movew   (R9), R0
        from    R5
        lmult
        to      R8
        rol
        move    R2, R5
        moves   R7, R7
        beq     T4RomPerspDivide
        nop
        BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12 R7
        from    R5
        sub     R0
        to      R2
        add     R7
        from    R8
        sub     R2
        beq     T4RomUnityJump
        nop
T4RomPerspDivide:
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
        GSU_ABSOLUTE_GOTO T4RomMirrorMissCold
T4RomUnityJump:
        GSU_ABSOLUTE_GOTO T4RomUnityOutputsCold
T4RomDivLoaded:
        from    R8
        lmult
        move    R3, R4
        move    R6, R13
        from    R8
        lmult
        rol
        with    R3
        add     R0
        from    R4
        sub     R8
        xor     R4
        bpl     T4RomDivReady
        nop
        move    R6, R2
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
        from    R3
        add     R3
        add     R0
        to      R6
        add     R0
        BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12 R7
        to      R2
        add     R5
@ScaledST:
        lm      R8, (T4E_DS)
        lm      R3, (T4E_S0)
        with    R9
        add     #12
        movew   (R9), R2
        BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12 R8
        to      R2
        add     R3
        lm      R8, (T4E_DT)
        lm      R3, (T4E_T0)
        with    R9
        sub     #8
        movew   (R9), R2
        BSP_SIGNED_MUL_SCALED8_SHIFT_TRUNC12 R8
        add     R3
        with    R9
        add     #4
        movew   (R9), R0
T4RomAfterRowStores:
        with    R9
        add     #8
        ibt     R2, #$80
        lm      R8, (T4E_N)
        lm      R0, (T4E_N_LIMIT)
        with    R8
        sub     R2
        from    R8
        sub     R0
        bpl     @EdgeFinished
        nop
        lm      R4, (T4E_STEP_LO)
        lm      R10, (T4E_STEP_HI)
        sm      (T4E_N), R8
        with    R1
        add     R4
        with    R12
        adc     R10
        GSU_ABSOLUTE_GOTO T4RomEdgeRowLoop
@EdgeFinished:
        lm      R10, (T4E_LOWER_PTR)
        GSU_ABSOLUTE_GOTO T4RomNextEdge
T4WorldEdgeLoopHotEnd:
.assert T4WorldEdgeLoopHotEnd - T4WorldEdgeLoopRAM <= GSU_CACHE_BYTES, error, "T4WorldEdgeLoopRAM hot window exceeds 512-byte GSU cache"
.res GSU_CACHE_BYTES - (* - T4WorldEdgeLoopRAM), $01
