.assert PACKET_BATCH_WORDS >= BSP_WORLD_MAX_FACE_VERTICES && PACKET_BATCH_WORDS < $8000, error, "No room for batch remap pointers"
.assert GSU_BRUSH_MIXED_TOKENS_END = GSU_FACE_PLANES_OFFSET, error, "Live poses in plane scratch"
.assert WORLD_VERTEX_REMAP > 0 && WORLD_VERTEX_REMAP + BSP_WORLD_VERTEX_COUNT * 2 <= $10000, error, "Remap pointer collides with zero terminator"
; Stage 2A walks the contiguous remap pointers. Projection preserves R9.
PacketProjectFaceLoopCached = PacketLoadProjectedWorldVertex
PacketLoadProjectedWorldVertexBody:
        ; Projection preserves R11 and the cache base across the batch.
        iwt     R11, #PacketBatchProjectPointer
PacketBatchProjectPointer:
        ldw     (R9)
        moves   R4, R0
        bne     PacketBatchCheckTag
        inc     R9
PacketBatchProjectDone:
        GSU_ABSOLUTE_GOTO PacketBatchFanBegin, shared_delay
        inc     R9                      ; Consume the complete terminator word.
        .res 9, $01                     ; Keep reject branches in range and PacketBasisDX even-aligned.
.if PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID)
PacketProjectDepthBehindNear:
        GSU_ABSOLUTE_GOTO PacketProjectBehindNear
PacketProjectDepthTooFar:
        GSU_ABSOLUTE_GOTO PacketProjectTooFar
.endif
PacketBatchCheckTag:
        ldw     (R4)
        not
        hib                             ; Only tags $FF00..$FFFF need projection.
        bne     PacketBatchProjectPointer
        inc     R9
        iwt     R0, #WORLD_VERTEX_REMAP
        from    R4
        sub     R0                      ; Fall through with twice the vertex index.
