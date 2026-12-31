; Cached outcode classification and PACKET_VIEW_CACHE store loop.
; ClipTransformVertex leaves CLIP_DEPTH in R12 and preserves R8/R9/R13.
; Under PLAYABLE_MAP_ID it also returns R0=CLIP_RIGHT and R10=CLIP_UP.
.macro BUILD_PACKET_VIEW_CACHE_LOOP loop_label
        .local Next, Body, Transform
.ifdef PLAYABLE_MAP_ID
loop_label:
        jal     ClipTransformVertex
        iwt     R13, #VERTICES + 4
        bra     Body
        nop
Next:
.ifdef PACKET_FAN_OUTCODES
        ; Admission preserved the tag at PROJECTED + 4*id. Consume it
        ; once before raster work reuses the selector's projection arena.
        iwt     R4, #.loword(PROJECTED + $10000 - VERTICES)
        from    R13
        to      R4
        add     R4
        ldw     (R4)
        .repeat 4
        lsr
        .endrepeat
        iwt     R5, #$401
        cmp     R5
        bcc     Transform
        nop
        movew   (R4), R5                ; $0401 >> 4 cannot name a live slot.
        move    R5, R0
        add     R0
        add     R5
        add     R0
        iwt     R4, #PROJECTION_CACHE - $1800
        with    R4
        add     R0
        ldw     (R4)
        inc     R4
        inc     R4
        movew   R10, (R4)
        inc     R4
        inc     R4
        movew   R12, (R4)
        with    R13
        add     #4
        bra     Body
        nop
Transform:
.endif
        move    R10, R13
        with    R13
        add     #4
        jal     ClipTransformVertexPtr
Body:
        ; Start with 10+ ALU cycles so ClipTransformQ2Deltas' trailing
        ; sm (CLIP_RIGHT) drains before the first store, then interleave ALU
        ; work between every PACKET_VIEW_CACHE store with zero LM reloads.
        move    R1, R0
        sub     R0
        from    R12
        to      R4
        asr
        from    R10
        to      R2
        asr
        from    R1
        to      R3
        asr
        movew   (R8), R1
        inc     R8
        inc     R8
        from    R4
        to      R5
        sub     R3
        from    R4
        to      R7
        add     R3
        to      R6
        from    R4
        add     R2
        with    R6
        rol
        rol
        movew   (R8), R10
        inc     R8
        inc     R8
        to      R6
        from    R4
        sub     R2
        with    R6
        rol
        rol
        with    R5
        rol
        rol
        movew   (R8), R12
        inc     R8
        inc     R8
        with    R7
        rol
        rol
        movew   (R8), R0
        inc     R8
        dec     R9
        bne     Next
        inc     R8
.else
loop_label:
        jal     ClipTransformVertex
        bra     Body
        nop
Next:
        move    R0, R13
        jal     ClipTransformVertexR0
Body:
        ; Start with ALU work so ClipTransformQ2Deltas' trailing sm (CLIP_DEPTH)
        ; finishes draining before the paired LM reads, then batch both LM reads
        ; before any store and interleave 10+ ALU cycles between every store.
        sub     R0
        from    R12
        to      R4
        asr
        lm      R1, (CLIP_RIGHT)
        lm      R2, (CLIP_UP)
        movew   (R8), R1
        inc     R8
        inc     R8
        with    R1
        asr
        from    R4
        to      R5
        sub     R1
        from    R4
        to      R7
        add     R1
        movew   (R8), R2
        inc     R8
        inc     R8
        with    R2
        asr
        ; Branchless ROL outcode collection matches ClipOutcode bit order (3..0).
        to      R6
        from    R4
        add     R2
        with    R6
        rol
        rol
        to      R6
        from    R4
        sub     R2
        with    R6
        rol
        rol
        movew   (R8), R12
        inc     R8
        inc     R8
        with    R5
        rol
        rol
        with    R7
        rol
        rol
        inc     R13
        movew   (R8), R0
        inc     R8
        dec     R9
        bne     Next
        inc     R8
.endif
.endmacro
