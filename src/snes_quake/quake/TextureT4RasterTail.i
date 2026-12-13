; Fixed-T4 register-output reverse edge walk, tight NextRow loop, and cold
; edge-advancement tails. Keeping cold advancement after NextRow lets the hot
; path fall straight through ReverseAdvance and branch back to the loop with a
; two-byte BRA + SWAP delay slot instead of an uncached absolute jump.
.macro DEFINE_T4_RASTER_TAIL edge_intersect, stage_row, forward_advance, forward_accepted, forward_step, reverse_advance, done_label
        .local ReverseStep, ReverseRetryWork, ReverseNonNegative, ForwardRetry
        bpl     ReverseStep
        nop
ReverseNonNegative:
        iwt     R13, #GSU_TEXTURE_EDGE_DIVIDE_CACHE_OFFSET+GSU_TEXTURE_EDGE_DIVIDE_CACHE_ENTRY_BYTES
        jal     edge_intersect
        move    R2, #2
        ; Right-stage completion tail-calls NextRow and never returns here.
        GSU_ABSOLUTE_GOTO stage_row
T4TextureRasterNextRow:
        lm      R0, (CONVEX_RASTER_Y)
        lm      R1, (CONVEX_TOP_PTR)
        cmp     R1
        beq     done_label
        inc     R0
        sm      (CONVEX_RASTER_Y), R0
        ; R0 is the Y just published; overlap SWAP in the branch delay slot.
        bra     T4LightmapRasterRowLoopSwappedY
        swap
forward_step:
    .ifdef PLAYABLE_T4_DEFER_EDGE_ADVANCE
        lm      R12, (CONVEX_SCREEN_COUNT)
ForwardRetry:
        move    R10, R9
        dec     R12
        beq     done_label
        nop
        jal     TextureEdgeWalkForward
        bpl     ForwardRetry
        nop
        sm      (CONVEX_FORWARD_PTR), R10
        bra     forward_accepted
        nop
    .else
        move    R10, R9
        dec     R12
        bne     forward_advance
        nop
        bra     done_label
        nop
    .endif
ReverseStep:
    .ifdef PLAYABLE_T4_DEFER_EDGE_ADVANCE
        lm      R12, (CONVEX_SCREEN_COUNT)
ReverseRetryWork:
        move    R10, R9
        dec     R12
        beq     done_label
        nop
        iwt     R0, #TEXTURE_SCREEN
        jal     TextureEdgeWalkReverse
        bpl     ReverseRetryWork
        nop
        sm      (CONVEX_REVERSE_PTR), R10
        bra     ReverseNonNegative
        nop
    .else
        move    R10, R9
        dec     R12
        bne     reverse_advance
        nop
    .endif
.endmacro
