.if PACKET_BATCH_SELECTOR
PacketAdmissionFastEntry:
        lm      R10, (PACKET_SIDECAR_POINTER)
        lm      R0, (PACKET_FACE_ID)
        movew   (R10), R0
        inc     R10
        inc     R10
        lm      R0, (PACKET_INDEX_COUNT)
        movew   (R10), R0
        inc     R10
        inc     R10
        sm      (PACKET_SIDECAR_POINTER), R10
        lm      R9, (PACKET_INDEX_POINTER)
.else
        ; Sidecars remain ascending because candidate enumeration is ascending.
        ; Keep capacity-ready setup inside the unified admission cache window
        ; so fan-cached faces never execute it uncached before CopyLoop.
        lm      R10, (PACKET_SIDECAR_POINTER)
        lm      R0, (PACKET_FACE_ID)
        movew   (R10), R0
        inc     R10
        inc     R10
        lm      R0, (PACKET_INDEX_COUNT)
        movew   (R10), R0
        inc     R10
        inc     R10
        sm      (PACKET_SIDECAR_POINTER), R10
.ifdef PLAYABLE_MAP_ID
        lm      R5, (PACKET_FACE_FIRST)
        lm      R9, (PACKET_INDEX_POINTER)
        lm      R12, (PACKET_FACE_VERTICES)
.else
        lm      R0, (PACKET_FACE_FIRST)
        sm      (PACKET_INDEX_CURSOR), R0
        move    R0, #0
        sm      (PACKET_FAN_ORDINAL), R0
.endif
.endif
PacketAdmissionCopyLoop:
PacketAdmissionCopyLoopCached:
.ifdef PLAYABLE_MAP_ID
        ; Keep R5 = PACKET_INDEX_CURSOR, R9 = PACKET_INDEX_POINTER, and
        ; R12 = remaining face vertices live across the entire admission loop.
        ; 2*R5 puts the $4000 bank split in bit 15 and already forms $8000+2*(R5-$4000).
        move    R1, #WORLD_INDICES0_ROM_BANK
        from    R5
        add     R5
        bmi     @AdmissionBank1
        nop
        iwt     R4, #WORLD_INDICES_ROM_ADDRESS
        bra     @AdmissionBankReady
        add     R4
@AdmissionBank1:
        inc     R1
@AdmissionBankReady:
        from    R1
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R0
PacketAdmissionReadNextIndex:
        getb
PacketAdmissionReadNextIndexHi:
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        getbh
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
.else
        ; Inline world-index decode on both X2 and X3 so PacketAdmissionCopyLoop
        ; keeps CBR=$CA60 hot through CopyNewVertex, AdmissionFinish, and
        ; MarkPainterAncestors instead of evicting via PacketLoadWorldIndex ($C920).
        BSP_PACKET_DECODE_WORLD_INDEX
.endif
