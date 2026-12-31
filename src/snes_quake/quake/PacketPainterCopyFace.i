; Emit accepted painter-ordered faces. On playable builds, the painter walk
; records accepted source face IDs into PACKET_SOURCE_FACES inside its own
; cache window, then runs this entire pass once per frame inside one 512-byte
; cache window via hardware LOOP.
.macro PACKET_LOAD_DRAW_FACE count_reg
        ldw     (R10)
        inc     R10
        inc     R10
        movew   count_reg, (R10)
.endmacro

.macro PACKET_LOAD_FLAT_FACE
  .if PACKET_DRAW_FACE_BYTES = 4
        lm      R10, (BRUSH_WORLD_FACE_POINTER)
        PACKET_LOAD_DRAW_FACE R12
        inc     R10
        inc     R10
        sm      (BRUSH_WORLD_FACE_POINTER), R10
        move    R10, R0
  .else
        lm      R10, (BRUSH_WORLD_FACE_POINTER)
        moveb   R6, (R10)
        inc     R10
        moveb   R0, (R10)
        swap
        or      R6
        inc     R10
        moveb   R12, (R10)
        with    R10
        add     #(BSP_FACE_RECORD_BYTES - 2)
        sm      (BRUSH_WORLD_FACE_POINTER), R10
        add     R0
        iwt     R1, #INDICES
        to      R10
        add     R1
  .endif
.endmacro

.macro PACKET_LOAD_TEXTURE_FACE
  .if PACKET_DRAW_FACE_BYTES = 4
        lm      R10, (FACE_POINTER)
        PACKET_LOAD_DRAW_FACE R1
        sm      (CONVEX_FACE_VERTICES), R1
        sm      (CONVEX_INDEX_PTR), R0
  .else
        lm      R10, (FACE_POINTER)
        jal     LoadPacketFaceFirstIndex
        move    R1, #0
        moveb   R1, (R10)
        sm      (CONVEX_FACE_VERTICES), R1
        add     R0
        iwt     R10, #INDICES
        with    R10
        add     R0
        sm      (CONVEX_INDEX_PTR), R10
  .endif
.endmacro

; Physical plane expansion is retained for standalone diagnostics. In
; the mixed painter each admitted face already keeps a stable reference
; to its immutable plane via its source ID in PACKET_SIDECARS.
PACKET_PLANE_REFERENCES = GSU_REUSE_PAINTER_FACES && (PACKET_DRAW_FACE_BYTES = 4)
GSU_CACHE_KERNEL_BEGIN PacketPainterCopyFace
.ifdef PLAYABLE_MAP_ID
        lm      R0, (PACKET_SOURCE_FACE_OUTPUT)
        iwt     R1, #PACKET_SOURCE_FACES
        sub     R1
        lsr
        sm      (PACKET_EMITTED_COUNT), R0
        move    R12, R0
.if GSU_REUSE_PAINTER_FACES
        iwt     R11, #PACKET_SIDECARS
.endif
        moves   R0, R0
        bne     PacketPainterCopyHasFaces
        nop
.if GSU_REUSE_PAINTER_FACES
        GSU_ABSOLUTE_GOTO PacketPainterListDone
.else
        GSU_ABSOLUTE_GOTO PacketFinalizeBody
.endif
PacketPainterCopyHasFaces:
        lm      R2, (PACKET_FACE_OUTPUT)
.if PACKET_PLANE_REFERENCES
        move    R0, #WORLD_FACES_ROM_BANK
        romb
.else
        lm      R10, (PACKET_PLANE_OUTPUT)
.endif
.if GSU_REUSE_PAINTER_FACES
        move    R7, R1
.else
        sm      (PACKET_PAINTER_FACE), R1
.endif
        iwt     R13, #PacketPainterCopyFaceBody
PacketPainterCopyFaceBody:
.if GSU_REUSE_PAINTER_FACES
        ; Admission pairs have retired. Preserve the order across brush builds
        ; and packet reuse, including frames that draw no world faces.
        movew   R3, (R7)
        inc     R7
        inc     R7
        movew   (R11), R3
        inc     R11
        inc     R11
.else
        lm      R4, (PACKET_PAINTER_FACE)
        movew   R3, (R4)
        inc     R4
        inc     R4
        sm      (PACKET_PAINTER_FACE), R4
.endif
        ; Keep 2*face in R0 across the remap lookup to form the 6-byte
        ; source offset. Fetch the count while storing the index.
.if !PACKET_PLANE_REFERENCES
        move    R0, #WORLD_FACES_ROM_BANK
        romb
.endif
        from    R3
        add     R3
        iwt     R4, #WORLD_VERTEX_REMAP
        with    R4
        add     R0
        movew   R5, (R4)
        to      R1
        add     R0
        add     R1
        iwt     R4, #WORLD_FACES_ROM_ADDRESS+2
        to      R14                     ; gsu-lint: allow-r14-rom-buffer
        add     R4
  .if PACKET_DRAW_FACE_BYTES = 4
        movew   (R2), R5
        inc     R2
        inc     R2
  .else
        moveb   (R2), R5
        inc     R2
        with    R5
        hib
        moveb   (R2), R5
        inc     R2
  .endif
        getb
  .if !PACKET_PLANE_REFERENCES && (.defined(PLAYABLE_AXIAL_FACE_BOUNDS) || .defined(PLAYABLE_COMPACT_FACE_PLANES))
        with    R14                     ; gsu-lint: allow-r14-rom-buffer
        add     #3                      ; From the count to the axial tag.
  .endif
  .ifdef PLAYABLE_WORLD_AFFINE_UV_DESCRIPTOR_CODE
        ibt     R1, #$1F
        and     R1
  .endif
  .if PACKET_DRAW_FACE_BYTES = 4
        stw     (R2)
        inc     R2
    .if PACKET_PLANE_REFERENCES
        loop
    .endif
        inc     R2
  .else
        moveb   (R2), R0
        with    R2
        add     #3
  .endif
.else
PacketPainterCopyFaceBody:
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
.endif

PacketShadeFaceBody:
.if .defined(PLAYABLE_AXIAL_FACE_BOUNDS) || .defined(PLAYABLE_COMPACT_FACE_PLANES)
.ifndef PLAYABLE_MAP_ID
        with    R14                     ; gsu-lint: allow-r14-rom-buffer
        add     #2
.endif
        ibt     R6, #$1C
        getb
        to      R6
        and     R6
.endif
.ifndef PLAYABLE_MAP_ID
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
.endif

.if !PACKET_PLANE_REFERENCES
PacketPainterCopyPlaneBody:
        ; R3 holds the source face. Expand every plane to five packet bytes.
        from    R3
.ifndef PLAYABLE_COMPACT_FACE_PLANES
        add     R3                      ; 2*R3
        add     R0                      ; 4*R3
.endif
        to      R1
        add     R3
        iwt     R4, #WORLD_FACE_PLANES_ROM_ADDRESS
        with    R4
        add     R1
        move    R0, #WORLD_FACE_PLANES_ROM_BANK
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R4
.ifndef PLAYABLE_MAP_ID
        lm      R10, (PACKET_PLANE_OUTPUT)
.endif
.if .defined(PLAYABLE_AXIAL_FACE_BOUNDS) || .defined(PLAYABLE_COMPACT_FACE_PLANES)
        moves   R0, R6
        beq     @Ordinary
        lsr
        lsr
        ibt     R8, #32
        sub     #4
        bcc     @Positive
        nop
        ibt     R8, #$E0
        bra     @Axis
        nop
@Positive:
        add     #3
@Axis:
        to      R9
        add     R10
.ifndef PLAYABLE_COMPACT_FACE_PLANES
        with    R14                     ; gsu-lint: allow-r14-rom-buffer
        add     #3
.endif
        sub     R0
        .repeat 3
                moveb   (R10), R0
                inc     R10
        .endrepeat
        moveb   (R9), R8
        bra     @Distance
        nop
@Ordinary:
.ifdef PLAYABLE_COMPACT_FACE_PLANES
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        getbh
        to      R14                     ; gsu-lint: allow-r14-rom-buffer
        add     R4
.endif
.endif
        .repeat 3
                BSP_ROM_LOAD_BYTE R0
                moveb   (R10), R0
                inc     R10
        .endrepeat
@Distance:
        .repeat 2
                BSP_ROM_LOAD_BYTE R0
                moveb   (R10), R0
                inc     R10
        .endrepeat
.ifdef PLAYABLE_MAP_ID
        loop
        nop
.endif
        sm      (PACKET_PLANE_OUTPUT), R10
.endif
.ifdef PLAYABLE_MAP_ID
        sm      (PACKET_FACE_OUTPUT), R2
.if GSU_REUSE_PAINTER_FACES
PacketPainterListDone:
  .if PACKET_PLANE_REFERENCES
        sm      (PACKET_PLANE_OUTPUT), R11
  .endif
        ibt     R0, #$FF                ; Sign-extended $FFFF exceeds every node range.
        stw     (R11)
.endif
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
