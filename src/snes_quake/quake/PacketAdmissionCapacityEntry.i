; Batched world-screen renderers never consume the two shade bytes.
; Keep the five-byte allocation (shared with admission) and compact only
; the emitted painter records to a ready index pointer and vertex count.
.if PACKET_BATCH_SELECTOR && .defined(PLAYABLE_WORLD_SCREEN_CACHE) && .defined(PLAYABLE_EMPTY_COMPOSED) && !.defined(QUAKE_MSU_WORLD_KEEP) && !GSU_RENDERER_TELEMETRY
PACKET_DRAW_FACE_BYTES = 4
.assert ((FACES | INDICES) & 1) = 0, error, "Painter words require even addresses"
.assert PACKET_DRAW_FACE_BYTES <= BSP_FACE_RECORD_BYTES, error, "Painter faces exceed packet allocation"
.else
PACKET_DRAW_FACE_BYTES = BSP_FACE_RECORD_BYTES
.endif

.if PACKET_BATCH_SELECTOR
.macro PACKET_EMIT_LOCAL_INDEX
  .ifdef PACKET_FAN_OUTCODES
        from    R8
        .repeat 4
        lsr
        .endrepeat
        stw     (R9)
  .else
        movew   (R9), R8
  .endif
.endmacro
PacketAdmissionFastEntry:
        ; Committed face. R0 holds the first index, R8 the face ID.
        ; Keep the next local vertex in R1 until the copy completes.
        iwt     R13, #PacketAdmissionCopyLoopCached
        lm      R10, (PACKET_SIDECAR_POINTER)
        movew   (R10), R8
        inc     R10
        inc     R10
  .if PACKET_DRAW_FACE_BYTES = 4
        ; Publish the live pointer once for the painter and both renderers.
        lm      R9, (PACKET_INDEX_POINTER)
        movew   (R10), R9
  .else
        movew   (R10), R0
  .endif
        add     R12
        sm      (PACKET_INDEX_COUNT), R0
        inc     R10
        inc     R10
        sm      (PACKET_SIDECAR_POINTER), R10
  .if PACKET_DRAW_FACE_BYTES <> 4
        lm      R9, (PACKET_INDEX_POINTER)
  .endif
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
.if PACKET_BATCH_SELECTOR
        movew   R4, (R5)
        inc     R5                      ; Common emit paths do the second increment.
.elseif .defined(PLAYABLE_MAP_ID)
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
.if PACKET_SELECTOR_FAN_CACHE
        ; A reused index stays on this ROM stream and preserves R2.
        ; A new vertex always returns through the bank setup above.
        iwt     R2, #$E000
.endif
PacketAdmissionReadNextIndex:
        getb
PacketAdmissionReadNextIndexHi:
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
.if PACKET_SELECTOR_FAN_CACHE
        iwt     R4, #WORLD_VERTEX_REMAP
.endif
        getbh
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
.else
        ; Inline world-index decode on both X2 and X3 so PacketAdmissionCopyLoop
        ; keeps CBR=$CA60 hot through CopyNewVertex, AdmissionFinish, and
        ; MarkPainterAncestors instead of evicting via PacketLoadWorldIndex ($C920).
        BSP_PACKET_DECODE_WORLD_INDEX
.endif
