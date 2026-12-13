BrushTraversalNext:
        lm      R10, (BRUSH_TRAVERSAL_SP)
BrushTraversalNextR10:
        iwt     R0, #BRUSH_TRAVERSAL_STACK
        with    R10
        cmp     R0
        bne     BrushTraversalPresent
        nop
        GSU_ABSOLUTE_GOTO BrushMergePainterAppendAliases
BrushTraversalPresent:
        dec     R10
        dec     R10
        movew   R0, (R10)
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
BrushTraversalHaveToken:
        moves   R0, R0
        bmi     BrushTraversalLeaf
        nop
        ; Bit 15 is clear; doubling into R1 shifts BRUSH_TRAVERSAL_EMIT_TAG ($4000) to sign without clobbering R0.
        .assert BRUSH_TRAVERSAL_EMIT_TAG = $4000, error, "Emit tag must occupy bit 14"
        to      R1
        add     R0
        bpl     BrushTraversalVisitNode
        nop
        bra     BrushTraversalEmitNode
        nop
.else
        sm      (BRUSH_TRAVERSAL_SP), R10
        moves   R0, R0
        bmi     BrushTraversalLeaf
        nop
        move    R1, R0
        iwt     R2, #BRUSH_TRAVERSAL_EMIT_TAG
        with    R1
        and     R2
        beq     BrushTraversalVisitNode
        nop
        GSU_ABSOLUTE_GOTO BrushTraversalEmitNode
.endif
BrushTraversalVisitNode:
        move    R3, R0
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
        ; Use R9 for bitset lookup so R10 keeps BRUSH_TRAVERSAL_SP live on inactive nodes.
        iwt     R9, #GSU_PACKET_BIT_MASK_OFFSET
        from    R3
        and     #7
        with    R9
        add     R0
        moveb   R2, (R9)
        from    R3
        lsr
        lsr
        lsr
        iwt     R9, #PAINTER_NODE_BITS
        with    R9
        add     R0
        moveb   R0, (R9)
.else
        jal     BrushPainterNodeBit
        nop
.endif
        and     R2
        bne     BrushTraversalVisitNodeActive
        nop
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
        bra     BrushTraversalNextR10
        nop
.else
        GSU_ABSOLUTE_GOTO BrushTraversalNext
.endif
BrushTraversalVisitNodeActive:
        move    R0, R3
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
        ; R10 keeps BRUSH_TRAVERSAL_SP live into PLAYABLE_LOAD_NODE_AND_PAINTER_SIDE (move R12, R10).
        bra     BrushLoadCurrentNode
        nop
.else
        jal     BrushLoadCurrentNode
        nop
        jal     BrushPushPainterNode
        nop
        GSU_ABSOLUTE_GOTO BrushTraversalNext
.endif

BrushTraversalLeaf:
        GSU_ABSOLUTE_GOTO BrushTraversalLeafCold

BrushTraversalEmitNode:
        ; The visit push stores this node's range immediately below its emit
        ; token. Consume those words too, leaving the near child on the stack.
.ifndef PLAYABLE_AXIAL_NODE_RECORDS
        lm      R10, (BRUSH_TRAVERSAL_SP)
.endif
        dec     R10
        dec     R10
        movew   R5, (R10)
        dec     R10
        dec     R10
        movew   R0, (R10)
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
        cmp     R5
        beq     BrushTraversalNextR10
        nop
.endif
        sm      (BRUSH_TRAVERSAL_SP), R10

        ; Walk the node's selected-face bits sequentially. Carrying the range
        ; on the traversal stack removes the second node ROM load; retaining
        ; the bitset contract avoids coupling this merge to packet ordering.
        move    R3, R0
        to      R1
        and     #7
  .repeat 3
        lsr
  .endrepeat
        iwt     R9, #SELECTED_FACE_BITS
        with    R9
        add     R0
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
        iwt     R10, #GSU_PACKET_BIT_MASK_OFFSET
        with    R10
        add     R1
        moveb   R2, (R10)
        move    R4, #8
        with    R4
        sub     R1
        moveb   R7, (R9)
.else
        move    R2, #1
        move    R4, #8
        with    R4
        sub     R1
BrushTraversalFaceMaskAlign:
        moves   R1, R1
        beq     BrushTraversalWorldFace
        nop
        with    R2
        add     R2
        dec     R1
        bra     BrushTraversalFaceMaskAlign
        nop
.endif
BrushTraversalWorldFace:
.ifndef PLAYABLE_AXIAL_NODE_RECORDS
        from    R3
        cmp     R5
        bne     BrushTraversalWorldFacePresent
        nop
        GSU_ABSOLUTE_GOTO BrushTraversalNext
.endif
BrushTraversalWorldFacePresent:
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
        from    R7
.else
        moveb   R0, (R9)
.endif
        and     R2
        beq     BrushTraversalWorldFaceAdvance
        nop
        move    R0, R3
        jal     BrushAppendMixedToken
        nop
        lm      R0, (BRUSH_OVERFLOW)
        moves   R0, R0
        beq     BrushTraversalWorldFaceAdvance
        nop
        GSU_ABSOLUTE_GOTO BrushMergePainterDone
BrushTraversalWorldFaceAdvance:
        inc     R3
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
        from    R3
        cmp     R5
        bne     @FaceMore
        nop
        GSU_ABSOLUTE_GOTO BrushTraversalNext
@FaceMore:
.endif
        with    R2
        add     R2
        dec     R4
        bne     BrushTraversalWorldFace
        nop
        move    R2, #1
        move    R4, #8
        inc     R9
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
        moveb   R7, (R9)
.endif
        bra     BrushTraversalWorldFace
        nop

BrushLoadCurrentNode:
        add     R0                       ; 2n
        move    R2, R0
        add     R0                       ; 4n
        add     R0                       ; 8n
        add     R2                       ; 10n
        iwt     R4, #WORLD_NODES_ROM_ADDRESS
        with    R4
        add     R0
        move    R0, #WORLD_NODES_ROM_BANK
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R4
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
        ; Interleave axial plane-side setup into the 10-byte node ROM load
        ; inside the $9180..$937F cache window (avoids uncached ViewMatrix call).
BrushPushPainterNode:
        PLAYABLE_LOAD_NODE_AND_PAINTER_SIDE BRUSH_TRAVERSAL_SP, 0, BRUSH_NODE_FIRST_FACE, BRUSH_NODE_FACE_END, BrushPainterCameraBack, BrushPainterChildrenReady
        move    R10, R12
        movew   (R10), R1                ; Near, processed last.
        inc     R10
        inc     R10
        from    R7
        cmp     R8
        beq     BrushPushNoFaces
        nop
        movew   (R10), R7                ; First face.
        inc     R10
        inc     R10
        movew   (R10), R8                ; Face end.
        inc     R10
        inc     R10
        movew   (R10), R13               ; Emit tag (preloaded in R13).
        inc     R10
        inc     R10
BrushPushNoFaces:
        iwt     R0, #BRUSH_TRAVERSAL_STACK_END+1
        from    R10
        cmp     R0
        bcc     BrushPushPainterDone
        nop
        GSU_ABSOLUTE_GOTO BrushPushPainterOverflowCold
BrushPushPainterDone:
        move    R0, R2                   ; Far child processed immediately without stack round-trip.
        GSU_ABSOLUTE_GOTO BrushTraversalHaveToken
.else
        BSP_ROM_LOAD_WORD R0
        sm      (BRUSH_NODE_PLANE), R0
        BSP_ROM_LOAD_WORD R0
        sm      (BRUSH_NODE_FRONT), R0
        BSP_ROM_LOAD_WORD R0
        sm      (BRUSH_NODE_BACK), R0
        BSP_ROM_LOAD_WORD R0
        sm      (BRUSH_NODE_FIRST_FACE), R0
        BSP_ROM_LOAD_WORD R1
        with    R1
        add     R0
        sm      (BRUSH_NODE_FACE_END), R1
        ret
        nop

BrushPushPainterNode:
        lm      R0, (BRUSH_NODE_PLANE)
        move    R1, R0
        with    R1
        add     R1
        with    R1
        add     R1
        with    R1
        add     R0                       ; 5p
        iwt     R4, #WORLD_PLANES_ROM_ADDRESS
        with    R4
        add     R1
        move    R0, #WORLD_PLANES_ROM_BANK
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R4
        BSP_ROM_LOAD_SIGNED_BYTE R7
        BSP_ROM_LOAD_SIGNED_BYTE R8
        BSP_ROM_LOAD_SIGNED_BYTE R9
        BSP_ROM_LOAD_WORD R10
.if BSP_QUAKEC_GAMEPLAY
        move    R5, R11
        jal     PlayableCameraPlaneSide
        nop
        move    R11, R5
        moves   R0, R0
.else
        lm      R0, (CAMERA_X)
        move    R6, R0
        with    R6
        mult    R7
        lm      R0, (CAMERA_Y)
        move    R1, R0
        with    R1
        mult    R8
        with    R6
        add     R1
        lm      R0, (CAMERA_Z)
        move    R1, R0
        with    R1
        mult    R9
        with    R6
        add     R1
        with    R6
        sub     R10
.endif
        bmi     BrushPainterCameraBack
        nop
        lm      R7, (BRUSH_NODE_FRONT)   ; Near.
        lm      R8, (BRUSH_NODE_BACK)    ; Far.
        bra     BrushPainterChildrenReady
        nop
BrushPainterCameraBack:
        lm      R7, (BRUSH_NODE_BACK)
        lm      R8, (BRUSH_NODE_FRONT)
BrushPainterChildrenReady:
        lm      R10, (BRUSH_TRAVERSAL_SP)
        movew   (R10), R7                ; Near, processed last.
        inc     R10
        inc     R10
        lm      R0, (BRUSH_NODE_FIRST_FACE)
        movew   (R10), R0
        inc     R10
        inc     R10
        lm      R0, (BRUSH_NODE_FACE_END)
        movew   (R10), R0
        inc     R10
        inc     R10
        iwt     R0, #BRUSH_TRAVERSAL_EMIT_TAG
        movew   (R10), R0
        inc     R10
        inc     R10
        movew   (R10), R8                ; Far, processed next.
        inc     R10
        inc     R10
        sm      (BRUSH_TRAVERSAL_SP), R10
        iwt     R0, #BRUSH_TRAVERSAL_STACK_END+1
        move    R1, R10
        with    R1
        cmp     R0
        bcc     BrushPushPainterDone
        nop
        lm      R0, (BRUSH_OVERFLOW)
        or      #BRUSH_OVERFLOW_STACK
        sm      (BRUSH_OVERFLOW), R0
BrushPushPainterDone:
        ret
        nop
.endif
