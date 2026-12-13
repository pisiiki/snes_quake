GSU_CACHE_KERNEL_BEGIN PacketPainterNextFrame
PacketPainterNextFrameBody:
        lm      R10, (PACKET_PAINTER_SP)
PacketPainterNextFrameR10:
        iwt     R0, #PACKET_PAINTER_STACK
        from    R10
        cmp     R0
        beq     PacketPainterDone
        nop
        dec     R10
        dec     R10
        movew   R0, (R10)
        moves   R0, R0
        bmi     PacketPainterNextFrameR10
        nop                              ; Negative child encodes a leaf.
        to      R1
        add     R0
        bmi     PacketPainterEmitPhase
        nop
.if .defined(PLAYABLE_MAP_ID) && .defined(PLAYABLE_AXIAL_NODE_RECORDS)
PacketPainterHaveNode:
.else
        sm      (PACKET_PAINTER_SP), R10
.endif
        ; Reject inactive child subtrees before loading their node or plane.
        move    R3, R0
        to      R1
        and     #7
        lsr
        lsr
        lsr
        iwt     R9, #PAINTER_NODE_BITS
        with    R9
        add     R0
        moveb   R0, (R9)
.if BSP_QUAKEC_GAMEPLAY
PacketPainterNodeMaskRead:
        PACKET_LOAD_BIT_MASK
.else
        move    R2, #1
PacketPainterNodeMaskLoop:
        moves   R1, R1
        beq     PacketPainterNodeMaskReady
        nop
        with    R2
        add     R2
        dec     R1
        bra     PacketPainterNodeMaskLoop
        nop
.endif
PacketPainterNodeMaskReady:
        and     R2
.if .defined(PLAYABLE_MAP_ID) && .defined(PLAYABLE_AXIAL_NODE_RECORDS)
        beq     PacketPainterNextFrameR10
        nop
        move    R0, R3
.else
        beq     PacketPainterNextFrameBody
        nop
        move    R0, R3
        sm      (PACKET_PAINTER_NODE), R0
.endif
        bra     PacketLoadPainterNodeBody
        nop
PacketPainterEmitPhase:
.ifdef PLAYABLE_MAP_ID
        dec     R10
        dec     R10
        movew   R5, (R10)
        dec     R10
        dec     R10
        movew   R3, (R10)
  .ifndef PLAYABLE_AXIAL_NODE_RECORDS
        from    R3
        cmp     R5
        beq     PacketPainterNextFrameR10
        nop
        sm      (PACKET_PAINTER_SP), R10
  .endif
        GSU_ABSOLUTE_GOTO PacketPainterEmitNodeBody
.else
        iwt     R2, #$3FFF
        and     R2
        sm      (PACKET_PAINTER_NODE), R0
        ; The visit phase placed this node's face range immediately below its
        ; emit token, avoiding a second 10-byte world-node ROM load.
        dec     R10
        dec     R10
        movew   R1, (R10)
        sm      (PACKET_PAINTER_FACE_END), R1
        dec     R10
        dec     R10
        movew   R1, (R10)
        sm      (PACKET_PAINTER_FACE), R1
        sm      (PACKET_PAINTER_SP), R10
        GSU_ABSOLUTE_GOTO PacketPainterEmitNodeBody
.endif
PacketPainterDone:
.ifdef PLAYABLE_MAP_ID
        GSU_ABSOLUTE_GOTO PacketPainterCopyFace
.else
        GSU_ABSOLUTE_GOTO PacketFinalizeBody
.endif
.if BSP_QUAKEC_GAMEPLAY
        ; Keep the original cache kernel extent for standalone manifests.
        .res $0D - (PacketPainterNodeMaskReady - PacketPainterNodeMaskRead), $01
.endif

; Load the packed 10-byte world node passed in R0 (= PACKET_PAINTER_NODE), then
; fall straight into PacketPainterVisitNodeBody inside the same cache window.
PacketLoadPainterNode:
PacketLoadPainterNodeBody:
        add     R0                       ; 2n
        move    R2, R0
        add     R0                       ; 4n
        add     R0                       ; 8n
        to      R1
        add     R2                       ; 10n
        iwt     R4, #WORLD_NODES_ROM_ADDRESS
        with    R4
        add     R1
        move    R0, #WORLD_NODES_ROM_BANK
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R4
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
.include "quake/PlayablePainterNodeSide.i"
        ; Interleave axial plane-side setup into the 10-byte node ROM load
        ; inside PacketPainterNextFrame's cache window (avoids uncached ViewMatrix call).
PacketPainterVisitNode:
PacketPainterVisitNodeBody:
        .assert .defined(PLAYABLE_MAP_ID), error, "PLAYABLE_AXIAL_NODE_RECORDS requires PLAYABLE_MAP_ID"
        PLAYABLE_LOAD_NODE_AND_PAINTER_SIDE PACKET_PAINTER_SP, 2, PACKET_PAINTER_FACE, PACKET_PAINTER_FACE_END, PacketPainterCameraBack, PacketPainterChildrenReady, 1
        move    R10, R12
        moves   R1, R1
        bmi     PacketPainterSkipNear
        nop
        movew   (R10), R1
        inc     R10
        inc     R10
PacketPainterSkipNear:
        from    R7
        cmp     R8
        beq     PacketPainterSkipFaces
        nop
        movew   (R10), R7
        inc     R10
        inc     R10
        movew   (R10), R8
        inc     R10
        inc     R10
        movew   (R10), R13
        inc     R10
        inc     R10
PacketPainterSkipFaces:
        iwt     R0, #PACKET_PAINTER_STACK_END+1
        from    R10
        cmp     R0
        bcs     PacketPainterStackError
        nop
        moves   R0, R2
        bpl     PacketPainterDispatchFar
        nop
        GSU_ABSOLUTE_GOTO PacketPainterNextFrameR10
PacketPainterDispatchFar:
        GSU_ABSOLUTE_GOTO PacketPainterHaveNode
.else
        BSP_ROM_LOAD_WORD R0
        sm      (PACKET_NODE_PLANE), R0
        BSP_ROM_LOAD_WORD R0
        sm      (PACKET_NODE_FRONT), R0
        BSP_ROM_LOAD_WORD R0
        sm      (PACKET_NODE_BACK), R0
        BSP_ROM_LOAD_WORD R0
        sm      (PACKET_PAINTER_FACE), R0
        BSP_ROM_LOAD_WORD R1
        with    R1
        add     R0
        sm      (PACKET_PAINTER_FACE_END), R1

; Push near, face start/end, emit-phase, far. LIFO processing therefore matches
; the oracle's recursive far/node/near traversal while carrying the node face
; range into the emit phase without another ROM read.
PacketPainterVisitNode:
PacketPainterVisitNodeBody:
        lm      R0, (PACKET_NODE_PLANE)
        move    R1, R0
        with    R1
        add     R1                       ; 2p
        with    R1
        add     R1                       ; 4p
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
        jal     PlayableCameraPlaneSide
        nop
.else
        lm      R0, (PACKET_CAMERA_X)
        to      R6
        mult    R7
        lm      R0, (PACKET_CAMERA_Y)
        to      R1
        mult    R8
        with    R6
        add     R1
        lm      R0, (PACKET_CAMERA_Z)
        to      R1
        mult    R9
        with    R6
        add     R1
        with    R6
        sub     R10
.endif
        bmi     PacketPainterCameraBack
        nop
        lm      R7, (PACKET_NODE_FRONT)  ; near
        lm      R8, (PACKET_NODE_BACK)   ; far
        bra     PacketPainterChildrenReady
        nop
PacketPainterCameraBack:
        lm      R7, (PACKET_NODE_BACK)   ; near
        lm      R8, (PACKET_NODE_FRONT)  ; far
PacketPainterChildrenReady:
        lm      R10, (PACKET_PAINTER_SP)
        movew   (R10), R7                ; near: processed last
        inc     R10
        inc     R10
        lm      R0, (PACKET_PAINTER_FACE)
        movew   (R10), R0
        inc     R10
        inc     R10
        lm      R0, (PACKET_PAINTER_FACE_END)
        movew   (R10), R0
        inc     R10
        inc     R10
        lm      R0, (PACKET_PAINTER_NODE)
        iwt     R1, #$4000
        or      R1
        movew   (R10), R0                ; emit this node after far subtree
        inc     R10
        inc     R10
        movew   (R10), R8                ; far: processed next
        inc     R10
        inc     R10
        sm      (PACKET_PAINTER_SP), R10
        iwt     R0, #PACKET_PAINTER_STACK_END+1
        from    R10
        cmp     R0
        bcs     PacketPainterStackError
        nop
        GSU_ABSOLUTE_GOTO PacketPainterNextFrameR10
.endif
PacketPainterStackError:
        move    R0, #1
        sm      (GSU_TELEMETRY_ERROR), R0
        GSU_ABSOLUTE_GOTO PacketFinalizeBody

PacketPainterEmitNode:
PacketPainterEmitNodeBody:
.ifdef PLAYABLE_MAP_ID
        ; Entry from PacketPainterEmitPhase: R3 = face_start < R5 = face_end.
        ; Keep face cursor, end, output pointer, and bitset byte/mask in registers.
        from    R3
        to      R1
        and     #7
        lm      R6, (PACKET_SOURCE_FACE_OUTPUT)
        from    R3
        lsr
        lsr
        lsr
        iwt     R9, #SELECTED_FACE_BITS
        with    R9
        add     R0
        iwt     R4, #GSU_PACKET_BIT_MASK_OFFSET
        with    R4
        add     R1
        moveb   R2, (R4)
        ibt     R4, #8
        with    R4
        sub     R1
        moveb   R7, (R9)
PacketPainterFaceLoop:
        from    R7
        and     R2
        beq     PacketPainterNextFace
        nop
        movew   (R6), R3
        inc     R6
        inc     R6
PacketPainterNextFace:
        inc     R3
        from    R3
        cmp     R5
        beq     PacketPainterNodeDone
        nop
        with    R2
        add     R2
        dec     R4
        bne     PacketPainterFaceLoop
        nop
        ibt     R2, #1
        ibt     R4, #8
        inc     R9
        moveb   R7, (R9)
        bra     PacketPainterFaceLoop
        nop
PacketPainterNodeDone:
        sm      (PACKET_SOURCE_FACE_OUTPUT), R6
.ifdef PLAYABLE_AXIAL_NODE_RECORDS
        GSU_ABSOLUTE_GOTO PacketPainterNextFrameR10
.else
        GSU_ABSOLUTE_GOTO PacketPainterNextFrameBody
.endif
.else
        lm      R0, (PACKET_PAINTER_FACE)
        lm      R1, (PACKET_PAINTER_FACE_END)
        cmp     R1
        beq     PacketPainterNodeDone
        nop
PacketPainterFaceLoop:
        ; Test this source face in the accepted-face bitset.
        lm      R3, (PACKET_PAINTER_FACE)
        move    R0, R3
        to      R1
        and     #7
        lsr
        lsr
        lsr
        iwt     R10, #SELECTED_FACE_BITS
        with    R10
        add     R0
        moveb   R0, (R10)
.if BSP_QUAKEC_GAMEPLAY
PacketPainterTestRead:
        PACKET_LOAD_BIT_MASK
.else
        move    R2, #1
PacketPainterTestMask:
        moves   R1, R1
        beq     PacketPainterTestReady
        nop
        with    R2
        add     R2
        dec     R1
        bra     PacketPainterTestMask
        nop
.endif
PacketPainterTestReady:
        and     R2
        beq     PacketPainterNextFace
        nop
        move    R0, R3
        add     R0
        iwt     R10, #WORLD_VERTEX_REMAP
        with    R10
        add     R0
        movew   R5, (R10)               ; Packet-local first index.
        GSU_ABSOLUTE_GOTO PacketPainterCopyFaceBody
PacketPainterNextFace:
        lm      R0, (PACKET_PAINTER_FACE)
        inc     R0
        sm      (PACKET_PAINTER_FACE), R0
        lm      R1, (PACKET_PAINTER_FACE_END)
        cmp     R1
        bne     PacketPainterFaceLoop
        nop
PacketPainterNodeDone:
        GSU_ABSOLUTE_GOTO PacketPainterNextFrameBody
.if BSP_QUAKEC_GAMEPLAY
        .res $0D - (PacketPainterTestReady - PacketPainterTestRead), $01
.endif
.endif
GSU_CACHE_KERNEL_END PacketPainterNextFrame
.assert * - PacketPainterNextFrame <= GSU_CACHE_BYTES, error, "Painter traversal loop exceeds one cache window"
