BrushTraversalNext:
        .assert .loword(BrushTraversalNext) = $9180, lderror, "Painter traversal cache target moved"
        lm      R10, (BRUSH_TRAVERSAL_SP)
BrushTraversalNextR10:
        iwt     R0, #BRUSH_TRAVERSAL_STACK
        sub     R10
        bne     BrushTraversalPresent
        dec     R10                      ; Alias append no longer needs the stack.
        GSU_ABSOLUTE_GOTO BrushMergePainterAppendAliases
BrushTraversalPresent:
        dec     R10
        movew   R0, (R10)
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
BrushTraversalHaveToken:
        ; Doubling leaves the leaf flag in carry and the emit flag in sign.
        .assert BRUSH_TRAVERSAL_EMIT_TAG = $4000, error, "Emit tag must occupy bit 14"
        to      R1
        add     R0
        bcs     BrushTraversalLeaf
        nop
        bmi     BrushTraversalEmitNode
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
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
        ; Keep R0 = node and R1 = twice the node while testing its visibility bit.
        to      R9
        and     #7
        iwt     R2, #GSU_PACKET_BIT_MASK_OFFSET
        with    R9
        add     R2
        moveb   R2, (R9)
        lsr
        lsr
        lsr
        iwt     R9, #PAINTER_NODE_BITS
        with    R9
        add     R0
        moveb   R0, (R9)
        and     R2
        beq     BrushTraversalNextR10
        nop
BrushTraversalVisitNodeActive:
        move    R0, #WORLD_NODES_ROM_BANK
        romb
        from    R1
        add     R1
        bra     BrushLoadCurrentNode
        add     R0                       ; 8n, with 2n still available for long records.
BrushTraversalLeaf:
        ; R1 = 2 * (-1 - leaf). Only occupied leaves need the unsigned index.
        iwt     R4, #BRUSH_LEAF_HEADS-2
        with    R4
        sub     R1
        movew   R3, (R4)
        moves   R3, R3
        beq     BrushTraversalNextR10
        not
        move    R5, R0
        GSU_ABSOLUTE_GOTO BrushTraversalLeafNonEmpty
.else
        move    R3, R0
        jal     BrushPainterNodeBit
        nop
        and     R2
        bne     BrushTraversalVisitNodeActive
        nop
        GSU_ABSOLUTE_GOTO BrushTraversalNext
BrushTraversalVisitNodeActive:
        move    R0, R3
        jal     BrushLoadCurrentNode
        nop
        jal     BrushPushPainterNode
        nop
        GSU_ABSOLUTE_GOTO BrushTraversalNext

BrushTraversalLeaf:
        GSU_ABSOLUTE_GOTO BrushTraversalLeafCold
.endif

BrushTraversalEmitNode:
        ; The visit push leaves the near child below the node's face range.
.ifndef PLAYABLE_AXIAL_NODE_RECORDS
        lm      R10, (BRUSH_TRAVERSAL_SP)
.endif
.if GSU_REUSE_PAINTER_FACES
        ; R0 is the tagged exclusive end. The node macro leaves the same
        ; $4000 in R13 for every visit, including ordinary plane calls.
        to      R5
        sub     R13
.else
        dec     R10
        dec     R10
        movew   R5, (R10)
.endif
        dec     R10
        dec     R10
.if GSU_REUSE_PAINTER_FACES
        ; Same camera and far/node/near order as packet emission. Brush-only
        ; subtrees may add visits, but own no entries in the world list.
        movew   R6, (R10)               ; First inclusive, R5 end exclusive.
        lm      R8, (BRUSH_PAINTER_CURSOR)
        movew   R3, (R8)
        from    R3
        sub     R6
        bcc     BrushTraversalNextR10
        from    R3
        sub     R5
        bcs     BrushTraversalNextR10
        nop
        ; R10 remains the live stack pointer. Publish the token count once
        ; per face range, including the accepted prefix on either overflow.
        lm      R7, (BRUSH_TOKEN_COUNT)
        iwt     R4, #BRUSH_TOKENS-1
        from    R7
        add     R7
        with    R4
        add     R0
        iwt     R1, #GSU_BRUSH_MIXED_TOKEN_CAPACITY
        lm      R9, (BRUSH_OVERFLOW)
@EmitWorld:
        from    R7
        sub     R1
        bcs     @Full
        inc     R4
        movew   (R4), R3
        inc     R4
        inc     R7
        moves   R9, R9
        bne     @Overflow
        inc     R8
        inc     R8
        movew   R3, (R8)
        from    R3
        sub     R6
        bcc     @NodeDone
        from    R3
        sub     R5
        bcc     @EmitWorld
        nop
@NodeDone:
        sm      (BRUSH_TOKEN_COUNT), R7
        sm      (BRUSH_PAINTER_CURSOR), R8
        GSU_ABSOLUTE_GOTO BrushTraversalNextR10
@Full:
        with    R9
        or      #BRUSH_OVERFLOW_TOKENS
        sm      (BRUSH_OVERFLOW), R9
@Overflow:
        sm      (BRUSH_TOKEN_COUNT), R7
        sm      (BRUSH_TRAVERSAL_SP), R10
        GSU_ABSOLUTE_GOTO BrushMergePainterDone
.else
        movew   R0, (R10)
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
        from    R2
        add     R2
        to      R2
        lob
        bne     BrushTraversalWorldFace
        nop
        move    R2, #1
        inc     R9
        moveb   R7, (R9)
        bra     BrushTraversalWorldFace
        nop
.else
        with    R2
        add     R2
        dec     R4
        bne     BrushTraversalWorldFace
        nop
        move    R2, #1
        move    R4, #8
        inc     R9
        bra     BrushTraversalWorldFace
        nop
.endif
.endif

BrushLoadCurrentNode:
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
  .ifndef PLAYABLE_COMPACT_NODES
        add     R1                       ; 10n
  .endif
        iwt     R4, #WORLD_NODES_ROM_ADDRESS
        to      R14                      ; gsu-lint: allow-r14-rom-buffer
        add     R4
.else
.ifdef PLAYABLE_COMPACT_NODES
        add     R0
        add     R0
        add     R0                       ; 8n
.else
        add     R0                       ; 2n
        move    R2, R0
        add     R0                       ; 4n
        add     R0                       ; 8n
        add     R2                       ; 10n
.endif
        iwt     R4, #WORLD_NODES_ROM_ADDRESS
        with    R4
        add     R0
        move    R0, #WORLD_NODES_ROM_BANK
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R4
.endif
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
        ; Interleave axial plane-side setup into the node ROM load
        ; inside the $9180..$937F cache window (avoids uncached ViewMatrix call).
BrushPushPainterNode:
.ifdef PLAYABLE_MAP_ID
  .if (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID)
        PLAYABLE_LOAD_NODE_AND_PAINTER_SIDE BRUSH_TRAVERSAL_SP, 0, BRUSH_NODE_FIRST_FACE, BRUSH_NODE_FACE_END, BrushPainterCameraBack, BrushPainterChildrenReady, , BrushPlayableCameraOrdinaryNode
  .else
        PLAYABLE_LOAD_NODE_AND_PAINTER_SIDE BRUSH_TRAVERSAL_SP, 0, BRUSH_NODE_FIRST_FACE, BRUSH_NODE_FACE_END, BrushPainterCameraBack, BrushPainterChildrenReady
  .endif
.else
        PLAYABLE_LOAD_NODE_AND_PAINTER_SIDE BRUSH_TRAVERSAL_SP, 0, BRUSH_NODE_FIRST_FACE, BRUSH_NODE_FACE_END, BrushPainterCameraBack, BrushPainterChildrenReady
.endif
        move    R10, R12
        movew   (R10), R1                ; Near, processed last.
        inc     R10
        from    R7
        sub     R8
        beq     BrushPushNoFaces
        inc     R10
        movew   (R10), R7                ; First face.
        inc     R10
        inc     R10
.if GSU_REUSE_PAINTER_FACES
        with    R8
        or      R13                      ; Fold the emit tag into the face end.
        movew   (R10), R8
.else
        movew   (R10), R8                ; Face end.
        inc     R10
        inc     R10
        movew   (R10), R13               ; Emit tag (preloaded in R13).
.endif
        inc     R10
        inc     R10
BrushPushNoFaces:
        iwt     R0, #BRUSH_TRAVERSAL_STACK_END
        sub     R10
        bcs     BrushPushPainterDone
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
