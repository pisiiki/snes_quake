BrushFragmentVertexLoop:
.if .defined(BRUSH_SINGLE_BANK_STREAMS) && .defined(BRUSH_VERTEX_TWO_PASS_ACTIVE)
        ; Interleave R4 unpack between R4 and R7 ROM loads to hide ROM-buffer latency.
        BSP_ROM_LOAD_WORD_R0 R4
        move    R1, R4
        with    R1
        mult    #4
        from    R4
        to      R2
        hib
        with    R2
        mult    #4
        BSP_ROM_LOAD_WORD_R0 R7
  .if .defined(GSU_PLATFORM_HEIGHTS) || .defined(QC_E1M2_MOTION)
        moves   R0, R7
        bmi     BrushFragmentResolvePlatform
        add     R0                      ; Delay slot: shift tag bit 14 into sign.
        bmi     BrushFragmentResolvePlatform
        nop
BrushFragmentPlatformDone:
  .endif
.else
        BSP_ROM_LOAD_WORD R4
        BSP_ROM_LOAD_WORD R7
        move    R1, R4 ; INC R14 leaves Z set only on $0000 wrap.
  .ifndef BRUSH_SINGLE_BANK_STREAMS
        bne     BrushFragmentVertexAddressReady
        nop
        inc     R13
        move    R0, R13
        romb
        iwt     R0, #BSP_BRUSH_FRAGMENT_VERTICES_ROM_ADDRESS
        GSU_SET_ROM_BUFFER_ADDRESS R0
BrushFragmentVertexAddressReady:
  .endif
  .if .defined(GSU_PLATFORM_HEIGHTS) || .defined(QC_E1M2_MOTION)
    .if .defined(QC_E1M2_MOTION) && .defined(BRUSH_SINGLE_BANK_STREAMS)
        moves   R0, R13
        bpl     BrushFragmentPlatformDone
        nop
    .endif
        moves   R0, R7
        bmi     BrushFragmentResolvePlatform
        add     R0
        bpl     BrushFragmentPlatformDone
        nop
BrushFragmentResolvePlatform:
        jal     BrushResolvePlatformVertex
BrushFragmentPlatformDone:
  .endif
.endif
; Decode signed-byte bases + 2 residual bits per axis.
.if (.defined(PLAYABLE_MAP_ID) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_E1M1_X3_WORLD_CLIP))) || .defined(GSU_PLATFORM_HEIGHTS)
        ; Immediate signed multiply reads the low byte and emits signed Q2.
  .ifdef BRUSH_VERTEX_TWO_PASS_ACTIVE
        move    R11, R9
  .endif
  .if !(.defined(BRUSH_SINGLE_BANK_STREAMS) && .defined(BRUSH_VERTEX_TWO_PASS_ACTIVE))
        with    R1
        mult    #4
        from    R4
        to      R2
        hib
        with    R2
        mult    #4
  .endif
        from    R7
        to      R3
        mult    #4
        with    R7
        hib
        from    R7
        and     #3
        with    R1
        add     R0
  .ifdef BRUSH_VERTEX_TWO_PASS_ACTIVE
        movew   (R9), R1
        inc     R9
        inc     R9
  .endif
        from    R7
        lsr
        lsr
        move    R7, R0
        and     #3
        with    R2
        add     R0
  .ifdef BRUSH_VERTEX_TWO_PASS_ACTIVE
        movew   (R9), R2
        inc     R9
        inc     R9
  .endif
        from    R7
        lsr
        lsr
        and     #3
        with    R3
        add     R0
  .ifdef BRUSH_VERTEX_TWO_PASS_ACTIVE
        movew   (R9), R3
        inc     R9
        inc     R9
  .endif
.else
        with    R1
        sex
        move    R2, R4
        with    R2
        hib
        with    R2
        sex
        move    R3, R7
        with    R3
        sex
        with    R7
        hib
        with    R1
        add     R1
        with    R1
        add     R1
        move    R0, R7
        and     #3
        with    R1
        add     R0
        with    R2
        add     R2
        with    R2
        add     R2
        move    R0, R7
  .repeat 2
        lsr
  .endrepeat
        and     #3
        with    R2
        add     R0
        with    R3
        add     R3
        with    R3
        add     R3
        move    R0, R7
  .repeat 4
        lsr
  .endrepeat
        and     #3
        with    R3
        add     R0
.endif
.ifdef BRUSH_VERTEX_TWO_PASS_ACTIVE
        ; Inline S/T affine evaluation in registers (R6=(T_meta<<8)|S_meta,
        ; R10=S_bias, R8=T_bias, R12=vertex countdown) to eliminate BRUSH_VERTEX_*,
        ; TEXTURE_CUR_*, BRUSH_AFFINE_*, CONVEX_EDGE_COUNT RAM traffic and the
        ; BrushComputeFragmentCoordinates cache-line jump.
        move    R5, R6
        from    R5
        and     #6
        to      R4
        add     R11
        ibt     R6, #64
        from    R5
        sex
        bpl     @AffineSPos
        ldw     (R4)                    ; Delay slot (1B): R0 = vertex[S_off].
        ibt     R6, #$C0
@AffineSPos:
        lmult
        from    R4
        add     R10
        stw     (R9)
        inc     R9
        inc     R9
        from    R5
        to      R1
        hib
        from    R1
        and     #6
        to      R4
        add     R11
        ibt     R6, #64
        from    R1
        sex
        bpl     @AffineTPos
        ldw     (R4)                    ; Delay slot (1B): R0 = vertex[T_off].
        ibt     R6, #$C0
@AffineTPos:
        lmult
        from    R4
        add     R8
        stw     (R9)
        inc     R9
        move    R6, R5
        dec     R12
  .if .defined(BRUSH_SINGLE_BANK_STREAMS) && .defined(BRUSH_VERTEX_TWO_PASS_ACTIVE)
        bne     BrushFragmentVertexLoop
        inc     R9                      ; Delay slot (1B): complete +2 advance.
  .else
        beq     BrushFragmentTransformPass
        inc     R9                      ; Delay slot (1B): complete +2 advance.
        GSU_ABSOLUTE_GOTO BrushFragmentVertexLoop
  .endif
.endif
