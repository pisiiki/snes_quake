; Cull-first face scan for fan-cached playable builds: check flags and backface
; plane before reading vertex range or writing RAM, keeping WORLD_FACES+6*f in R5.
        move    R2, R0
        move    R0, #WORLD_FACES_ROM_BANK
        romb
        from    R2
        add     R2                       ; 2f
        to      R1
        add     R0                       ; 4f (R0 remains 2f)
        add     R1                       ; 6f
        iwt     R5, #WORLD_FACES_ROM_ADDRESS
        with    R5
        add     R0
        from    R5
        to      R14                      ; gsu-lint: allow-r14-rom-buffer
        add     #5
        ; Compute the plane address during the ROM fetch.
.ifdef PLAYABLE_COMPACT_FACE_PLANES
        sub     R1                       ; 2f
.else
        sub     R2                       ; 5f
.endif
        iwt     R4, #WORLD_FACE_PLANES_ROM_ADDRESS
        with    R4
        add     R0
.assert BSP_QUAKEC_GAMEPLAY, error, "Deferred visibility spill requires BSP_QUAKEC_GAMEPLAY plane dot"
        getb
        move    R6, R0
        and     #3
.ifdef PLAYABLE_AXIAL_FACE_BOUNDS
        beq     PacketScanPlaneCull
        nop
PacketScanFlagged:
        dec     R0
        bne     PacketScanPlaneAcceptedNoBank
        nop
        GSU_ABSOLUTE_GOTO PacketScanNextBitLive
.else
        bne     PacketScanFlagged
        nop
.endif
PacketScanPlaneCull:
        ; R4 already points to the face's plane entry.
        move    R0, #WORLD_FACE_PLANES_ROM_BANK
        romb
.include "quake/PacketFaceCullDot.i"
        with    R12
        sub     R10
        ; Keep coplanar faces: rounded Q6 projection can leave a visible sliver.
        bmi     PacketScanPlaneAccepted
        nop
        bne     PacketScanNextBitLive
        nop
PacketScanPlaneAccepted:
.ifdef PLAYABLE_AXIAL_FACE_BOUNDS
        ; Only tagged axial planes contain a midpoint and conservative
        ; radius. Their original distance and the backface test are intact.
        moves   R6, R6
        beq     @Accept
        nop
        GSU_SET_ROM_BUFFER_ADDRESS R4
        lm      R12, (PACKET_YAW_COS)
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        to      R9
        mult    R12
        lm      R12, (PACKET_YAW_SIN)
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        mult    R12
        with    R9
        add     R0
        ibt     R12, #32
        getb
        mult    R12
        add     R9
        lm      R12, (PACKET_CAMERA_BOUND)
        sub     R12
        bmi     PacketScanNextBitLive   ; Every packed vertex has depth <= 0.
        nop
@Accept:
.endif
        move    R0, #WORLD_FACES_ROM_BANK
        romb
PacketScanPlaneAcceptedNoBank:
.if PACKET_BATCH_SELECTOR
        ; Queue front-facing (face_id, face_first, face_vertices) into idle FACES
        ; RAM so Stage 1 stays 100% cached in PacketScanLoadByte ($C210).
        GSU_SET_ROM_BUFFER_ADDRESS R5
        movew   (R8), R2
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        inc     R8
        inc     R8
        to      R9
        getbh
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        movew   (R8), R9
        inc     R8
        inc     R8
        getb
  .ifdef PLAYABLE_WORLD_AFFINE_UV_DESCRIPTOR_CODE
        ibt     R1, #$1F
        and     R1
  .endif
        movew   (R8), R0
        inc     R8
        inc     R8
        with    R13
        sub     R0
        bmi     @FlushBatch
        nop
        iwt     R1, #PACKET_BATCH_LIMIT
        with    R8
        cmp     R1
        bcc     PacketScanNextBitLive
        nop
@FlushBatch:
        sm      (PACKET_BATCH_WRITE_PTR), R8
        sm      (PACKET_FACE_ID), R2
        sm      (PACKET_VIS_VALUE), R7
        sm      (PACKET_VIS_BITS), R3
        sm      (PACKET_BATCH_RESUME_ID), R2
.ifdef VISIBILITY_STREAM_REMAP
        GSU_ABSOLUTE_GOTO PacketBatchDispatch
.else
        GSU_ABSOLUTE_GOTO PacketBatchProjectBegin
.endif
.else
        ; Spill live visibility state only for accepted faces, interleaved with
        ; the 3 ROM byte reads (first_lo, first_hi, vertex_count) to hide stalls.
        GSU_SET_ROM_BUFFER_ADDRESS R5
        sm      (PACKET_FACE_ID), R2
        with    R8
        sub     R8
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        sm      (PACKET_VIS_VALUE), R7
        to      R9
        getbh
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        sm      (PACKET_VIS_BITS), R3
        with    R13
        sub     R13
        getb
  .ifdef PLAYABLE_WORLD_AFFINE_UV_DESCRIPTOR_CODE
        ibt     R1, #$1F
        to      R12
        and     R1
  .else
        move    R12, R0
  .endif
        sm      (PACKET_FACE_FIRST), R9
        sm      (PACKET_DEPTH_FLAGS), R8
        sm      (PACKET_FACE_VERTICES), R12
        bra     PacketProjectFaceLoopCached
        nop
.endif
.ifndef PLAYABLE_AXIAL_FACE_BOUNDS
PacketScanFlagged:
        dec     R0                      ; 1 -> 0 (culled), 2 -> 1 (always visible)
        beq     PacketScanNextBitLive
        nop
        bra     PacketScanPlaneAcceptedNoBank
        nop
.endif
