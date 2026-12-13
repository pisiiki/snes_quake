; Emit accepted painter-ordered faces. On playable builds, the painter walk
; records accepted source face IDs into PACKET_SOURCE_FACES inside its own
; cache window, then runs this entire pass once per frame inside one 512-byte
; cache window via hardware LOOP.
GSU_CACHE_KERNEL_BEGIN PacketPainterCopyFace
.ifdef PLAYABLE_MAP_ID
        lm      R0, (PACKET_SOURCE_FACE_OUTPUT)
        iwt     R1, #PACKET_SOURCE_FACES
        sub     R1
        lsr
        sm      (PACKET_EMITTED_COUNT), R0
        move    R12, R0
        moves   R0, R0
        bne     PacketPainterCopyHasFaces
        nop
        GSU_ABSOLUTE_GOTO PacketFinalizeBody
PacketPainterCopyHasFaces:
        sm      (PACKET_PAINTER_FACE), R1
        iwt     R13, #PacketPainterCopyFaceBody
PacketPainterCopyFaceBody:
        lm      R10, (PACKET_PAINTER_FACE)
        movew   R3, (R10)
        inc     R10
        inc     R10
        sm      (PACKET_PAINTER_FACE), R10
        from    R3
        add     R3
        iwt     R10, #WORLD_VERTEX_REMAP
        with    R10
        add     R0
        movew   R5, (R10)               ; Packet-local first index.
.else
PacketPainterCopyFaceBody:
.endif
        lm      R10, (PACKET_FACE_OUTPUT)
        ; Five-byte packet records alternate first-index alignment; store as
        ; adjacent little-endian bytes while keeping R3 and R10 live.
        moveb   (R10), R5
        inc     R10
        with    R5
        hib
        moveb   (R10), R5
        inc     R10
        ; Source vertex count follows its unused world first-index word.
        from    R3
        add     R3                      ; 2*R3
        to      R1
        add     R0                      ; 4*R3
        with    R1
        add     R0                      ; 6*R3
        with    R1
        add     #2
        iwt     R4, #WORLD_FACES_ROM_ADDRESS
        with    R4
        add     R1
        move    R0, #WORLD_FACES_ROM_BANK
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R4
        BSP_ROM_LOAD_BYTE R0
  .ifdef PLAYABLE_WORLD_AFFINE_UV_DESCRIPTOR_CODE
        ibt     R1, #$1F
        and     R1
  .endif
        moveb   (R10), R0
        inc     R10

PacketShadeFaceBody:
        ; Load signed map-centered centroid xyz and packed family/base light.
        ; R3 (source face index) and R10 (PACKET_FACE_OUTPUT) stay live.
        from    R3
        add     R3                      ; 2*R3
        to      R1
        add     R0                      ; 4*R3
        iwt     R4, #WORLD_SHADING_ROM_ADDRESS
        with    R4
        add     R1
        move    R0, #WORLD_SHADING_ROM_BANK
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R4
        BSP_ROM_LOAD_SIGNED_BYTE R5
        BSP_ROM_LOAD_SIGNED_BYTE R6
        BSP_ROM_LOAD_SIGNED_BYTE R7
        BSP_ROM_LOAD_BYTE R11

        BSP_ABS_CAMERA_DISTANCE R5, PACKET_CAMERA_X
        BSP_ABS_CAMERA_DISTANCE R6, PACKET_CAMERA_Y
        BSP_ABS_CAMERA_DISTANCE R7, PACKET_CAMERA_Z

        ; Sum, maximum, and minimum recover the middle axis without sorting.
        from    R5
        to      R9
        add     R6
        with    R9
        add     R7
        move    R8, R5
        from    R6
        sub     R8
        bmi     PacketShadeMaxYReady
        nop
        move    R8, R6
PacketShadeMaxYReady:
        from    R7
        sub     R8
        bmi     PacketShadeMaxReady
        nop
        move    R8, R7
PacketShadeMaxReady:
        move    R4, R5
        from    R6
        sub     R4
        bpl     PacketShadeMinYReady
        nop
        move    R4, R6
PacketShadeMinYReady:
        from    R7
        sub     R4
        bpl     PacketShadeMinReady
        nop
        move    R4, R7
PacketShadeMinReady:
        ; max + middle/2 + min/4, then clamp to the 128-byte bucket LUT.
        with    R9
        sub     R8
        with    R9
        sub     R4
        with    R9
        lsr
        with    R4
        lsr
        with    R4
        lsr
        with    R8
        add     R9
        with    R8
        add     R4
        iwt     R0, #BSP_VIEW_WIDTH-1
        from    R8
        cmp     R0
        bmi     PacketShadeDistanceReady
        nop
        move    R8, R0
PacketShadeDistanceReady:
        iwt     R4, #WORLD_SHADING_ROM_ADDRESS+BSP_WORLD_SHADING_DISTANCE_LUT_OFFSET
        with    R4
        add     R8
        GSU_SET_ROM_BUFFER_ADDRESS R4
        BSP_ROM_LOAD_BYTE R9

        ; Lookup index = (family*9 + base light)*8 + distance bucket.
        ; Each two-byte result is the packet's existing flat/checker pair.
        from    R11
        add     R11                     ; 2*R11
        add     R0                      ; 4*R11
        add     R0                      ; 8*R11
        to      R1
        add     R0                      ; 16*R11
        from    R9
        add     R9                      ; 2*R9
        with    R1
        add     R0                      ; 16*R11 + 2*R9
        iwt     R4, #WORLD_SHADING_ROM_ADDRESS+BSP_WORLD_SHADING_TABLE_OFFSET
        with    R4
        add     R1
        GSU_SET_ROM_BUFFER_ADDRESS R4
        BSP_ROM_LOAD_BYTE R0
        moveb   (R10), R0
        inc     R10
        BSP_ROM_LOAD_BYTE R0
        moveb   (R10), R0
        inc     R10
        sm      (PACKET_FACE_OUTPUT), R10

PacketPainterCopyPlaneBody:
        ; Copy its aligned five-byte oriented plane. R3 still holds source face.
        from    R3
        add     R3                      ; 2*R3
        add     R0                      ; 4*R3
        to      R1
        add     R3                      ; 5*R3
        iwt     R4, #WORLD_FACE_PLANES_ROM_ADDRESS
        with    R4
        add     R1
        move    R0, #WORLD_FACE_PLANES_ROM_BANK
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R4
        lm      R10, (PACKET_PLANE_OUTPUT)
        .repeat 5
                BSP_ROM_LOAD_BYTE R0
                moveb   (R10), R0
                inc     R10
        .endrepeat
        sm      (PACKET_PLANE_OUTPUT), R10
.ifdef PLAYABLE_MAP_ID
        loop
        nop
        GSU_ABSOLUTE_GOTO PacketFinalizeBody
.else
        lm      R10, (PACKET_SOURCE_FACE_OUTPUT)
        movew   (R10), R3
        inc     R10
        inc     R10
        sm      (PACKET_SOURCE_FACE_OUTPUT), R10
        lm      R0, (PACKET_EMITTED_COUNT)
        inc     R0
        sm      (PACKET_EMITTED_COUNT), R0
        GSU_ABSOLUTE_GOTO PacketPainterNextFace
.endif
GSU_CACHE_KERNEL_END PacketPainterCopyFace
.ifdef PLAYABLE_MAP_ID
.assert * - PacketPainterCopyFace <= GSU_CACHE_BYTES, error, "Deferred painter face copy exceeds one cache window"
.endif
