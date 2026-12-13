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
        ; Hide the 5-cycle ROM buffer stall behind plane address (5f = 6f - f).
        sub     R2                       ; 5f
        iwt     R4, #WORLD_FACE_PLANES_ROM_ADDRESS
        with    R4
        add     R0
.assert BSP_QUAKEC_GAMEPLAY, error, "Deferred visibility spill requires BSP_QUAKEC_GAMEPLAY plane dot"
        getb
        move    R6, R0
        and     #3
        bne     PacketScanFlagged
        nop
PacketScanPlaneCull:
        ; R4 already holds WORLD_FACE_PLANES_ROM_ADDRESS + 5*f in bank $08.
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
        move    R0, #WORLD_FACES_ROM_BANK
        romb
PacketScanPlaneAcceptedNoBank:
.if PACKET_BATCH_SELECTOR
        ; Queue front-facing (face_id, face_first, face_vertices) into idle FACES
        ; RAM so Stage 1 stays 100% cached in PacketScanLoadByte ($C210).
        GSU_SET_ROM_BUFFER_ADDRESS R5
        lm      R10, (PACKET_BATCH_WRITE_PTR)
        movew   (R10), R2
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        inc     R10
        inc     R10
        to      R9
        getbh
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        movew   (R10), R9
        inc     R10
        inc     R10
        getb
  .ifdef PLAYABLE_WORLD_AFFINE_UV_DESCRIPTOR_CODE
        ibt     R1, #$1F
        and     R1
  .endif
        movew   (R10), R0
        inc     R10
        inc     R10
        sm      (PACKET_BATCH_WRITE_PTR), R10
        iwt     R1, #PACKET_BATCH_LIMIT
        with    R10
        cmp     R1
        bcc     PacketScanNextBitLive
        nop
        sm      (PACKET_FACE_ID), R2
        sm      (PACKET_VIS_VALUE), R7
        sm      (PACKET_VIS_BITS), R3
        sm      (PACKET_BATCH_RESUME_ID), R2
        GSU_ABSOLUTE_GOTO PacketBatchProjectBegin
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
PacketScanFlagged:
        dec     R0                      ; 1 -> 0 (culled), 2 -> 1 (always visible)
        beq     PacketScanNextBitLive
        nop
        bra     PacketScanPlaneAcceptedNoBank
        nop
