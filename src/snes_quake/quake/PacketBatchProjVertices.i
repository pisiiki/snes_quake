; Stage 2A: pre-project every unseen world vertex across the current batch of
; front-facing faces while PacketProjectWorldVertex stays 100% cached.
; CACHE at PacketLoadProjectedWorldVertex is a 1-cycle no-op unless a rare
; LJMP reciprocal miss changed CBR, in which case it restores CBR cleanly.
PacketProjectFaceLoopCached = PacketLoadProjectedWorldVertex
PacketLoadProjectedWorldVertexBody:
        lm      R10, (PACKET_BATCH_READ_PTR)
        lm      R1, (PACKET_BATCH_WRITE_PTR)
        from    R10
        cmp     R1
        beq     PacketBatchProjectDone
        nop
        inc     R10
        inc     R10                     ; Skip face_id.
        movew   R9, (R10)               ; R9 = face_first
        inc     R10
        inc     R10
        movew   R12, (R10)              ; R12 = face_vertices
        inc     R10
        inc     R10
        sm      (PACKET_BATCH_READ_PTR), R10
PacketBatchProjLoadBank:
        .assert WORLD_INDICES_ROM_ADDRESS = $8000, error, "Compact index bank select requires $8000 base"
        .assert WORLD_INDICES1_ROM_BANK = WORLD_INDICES0_ROM_BANK + 1, error, "World indices banks must be consecutive"
        move    R1, #WORLD_INDICES0_ROM_BANK
        iwt     R4, #WORLD_INDICES_ROM_ADDRESS
        from    R9
        add     R9
        bpl     PacketBatchProjBankReady
        or      R4
        inc     R1
PacketBatchProjBankReady:
        from    R1
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R0
        ; Load remap high-byte base and $00FF sentinel in the ROM-fetch shadow.
        iwt     R5, #WORLD_VERTEX_REMAP + 1
        iwt     R6, #$00FF
PacketBatchProjReadIndex:
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
PacketBatchProjReadIndexHi:
        inc     R9                      ; Advance index cursor in ROM-fetch shadow.
        getbh
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        add     R0                      ; R0 = 2 * source_index
        to      R4
        add     R5                      ; R4 = &WORLD_VERTEX_REMAP[idx].hi
        moveb   R1, (R4)                ; 1-byte RAM read: UNSEEN has high byte $FF.
        with    R1
        cmp     R6
        bne     PacketBatchProjNextVertex
        dec     R4                      ; Delay slot: restore word ptr (R4 dead on seen).
        ; R9 (index cursor) is preserved across PacketProjectWorldVertex.
        dec     R12
        beq     PacketBatchProjLastUnseen
        nop
        sm      (PACKET_LOCAL_VERTEX), R12
        link    #3
        bra     PacketProjectWorldVertex
        nop
        lm      R12, (PACKET_LOCAL_VERTEX)
        bra     PacketBatchProjLoadBank
        nop
PacketBatchProjLastUnseen:
        iwt     R11, #PacketLoadProjectedWorldVertex
        bra     PacketProjectWorldVertex
        nop
PacketBatchProjNextVertex:
        dec     R12
        beq     PacketLoadProjectedWorldVertex
        getb                            ; Prefetch next low byte (harmless if beq taken).
        moves   R1, R14
        bmi     PacketBatchProjReadIndexHi
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        bra     PacketBatchProjLoadBank
        nop
PacketBatchProjectDone:
        GSU_ABSOLUTE_GOTO PacketBatchFanBegin
.if PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID)
PacketProjectDepthBehindNear:
        GSU_ABSOLUTE_GOTO PacketProjectBehindNear
PacketProjectDepthTooFar:
        GSU_ABSOLUTE_GOTO PacketProjectTooFar
.endif
