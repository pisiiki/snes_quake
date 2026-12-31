; Dispatch a previously seen WORLD_VERTEX_REMAP entry (either a tagged
; projection-cache/inline-state entry or a packet-local vertex ID).
.ifdef PLAYABLE_MAP_ID
        ; Direct-tagged behind-near ($8000/$8001) and far ($C000) remaps carry
        ; state inline and skip PROJECTION_CACHE completely.
  .if PACKET_SELECTOR_FAN_CACHE
        ; Bit 15 = non-valid ($800x/$C000) or unseen ($FFxx); bit 14 = valid cache ($4xxx) vs local ($0xxx).
        ; 2*R1 in R2 sets C=bit15, N=bit14 while preserving R0 = 2*source_index for unseen projection.
        from    R1
        to      R2
        add     R1
        bcs     PacketProjectionSeenNonValid
        nop
        bpl     PacketProjectionLoadLocal
        nop
PacketProjectionSeenValidHot:
        iwt     R10, #PROJECTION_CACHE
PacketProjectionLoadPair:
        from    R2
        add     R2
        with    R10
        add     R0
        movew   R6, (R10)
        inc     R10
        inc     R10
        movew   R7, (R10)
PacketProjectionCachedValid:
PacketProjectionApplyValid:
        move    R5, #PACKET_PROJECTION_VALID
.include "quake/PacketFanWalker.sgs"
PacketProjectWorldVertexRestore:
        ; Clear R14 bit 15 so PacketFanNext reloads ROMB/R14 on the next vertex.
        ibt     R14, #0                 ; gsu-lint: allow-r14-rom-buffer
        lm      R8, (PACKET_FAN_ORDINAL)
        lm      R9, (PACKET_INDEX_CURSOR)
        lm      R12, (PACKET_LOCAL_VERTEX)
        lm      R13, (PACKET_FAN_VALID)
        bra     PacketFanClassify
        nop
        .byte   0                       ; Keep PacketBasisDX even-aligned without executing a NOP.
PacketProjectionLoadLocal:
        ; Keep the hot valid packet-local vertex lookup inside the 512B cache window.
        iwt     R10, #VALID
        with    R10
        add     R1
        moveb   R0, (R10)
        dec     R0
        beq     @LocalValid
        nop
        GSU_ABSOLUTE_GOTO PacketProjectionLocalNonValidCold
@LocalValid:
        iwt     R10, #PROJECTED
        bra     PacketProjectionLoadPair
        nop
PacketProjectionSeenNonValid:
        ; N is already bit 14 of R1 ($C000/$FFxx -> N=1, $8000/$8001 behind-near -> N=0).
        bmi     PacketProjectionFarOrUnseen
        nop
PacketProjectionBehindWithFlag:
        ; R2 already holds 2*(R1 & 1) = 0 or 2 (or 2*R6 from cold local-behind).
        from    R2
        add     R2
        or      #2
        lm      R1, (PACKET_DEPTH_FLAGS)
        or      R1
        sm      (PACKET_DEPTH_FLAGS), R0
PacketProjectionApplyFar:
        move    R5, #0
        bra     PacketFanClassify
        nop
PacketProjectionFarOrUnseen:
        ; 4*R1 puts bit 13 into N: $C000 -> 0 (far), $FFxx -> 1 (unseen).
        with    R2
        add     R2
        bpl     PacketProjectionApplyFar
        nop
PacketProjectWorldVertexFromFan:
        ; Spill fan registers inside the 512B window; R11 returns to restore.
        sm      (PACKET_FAN_ORDINAL), R8
        sm      (PACKET_INDEX_CURSOR), R9
        sm      (PACKET_LOCAL_VERTEX), R12
        sm      (PACKET_FAN_VALID), R13
        iwt     R11, #PacketProjectWorldVertexRestore
  .else
        from    R3
        add     R3
        bcs     PacketProjectionSeenNonValid
        nop
PacketProjectionSeenValidHot:
        from    R1
        sub     R3
        add     R0
        add     R0
        iwt     R10, #PROJECTION_CACHE
        with    R10
        add     R0
        movew   R0, (R10)
        sm      (PACKET_PROJ_X), R0
        inc     R10
        inc     R10
        movew   R0, (R10)
        sm      (PACKET_PROJ_Y), R0
PacketProjectionCachedValid:
PacketProjectionApplyValid:
        move    R0, #PACKET_PROJECTION_VALID
        sm      (PACKET_PROJ_VALID), R0
        lm      R0, (PACKET_DEPTH_FLAGS)
        or      #1
        sm      (PACKET_DEPTH_FLAGS), R0
        ret
PacketProjectionSeenNonValid:
        bne     PacketProjectionApplyFar
        nop
        with    R1
        and     #1
        bra     PacketProjectionBehindWithFlag
        nop

PacketProjectionLoadLocal:
        ; An untagged value is a packet-local ID whose projection survives
        ; renderer reuse until a changed camera rebuilds the packet.
        from    R1
        add     R1
        add     R0
        iwt     R10, #PROJECTED
        with    R10
        add     R0
        movew   R0, (R10)
        sm      (PACKET_PROJ_X), R0
        inc     R10
        inc     R10
        movew   R0, (R10)
        sm      (PACKET_PROJ_Y), R0
        iwt     R10, #VALID
        with    R10
        add     R1
        moveb   R0, (R10)
        sex

PacketProjectionApplyState:
        dec     R0
        beq     PacketProjectionCachedValid
        nop
        dec     R0
        beq     PacketProjectionCachedBehind
        nop
PacketProjectionApplyFar:
        sub     R0
        sm      (PACKET_PROJ_VALID), R0
        ret
PacketProjectionCachedBehind:
PacketProjectionApplyBehind:
        lm      R1, (PACKET_PROJ_X)
PacketProjectionBehindWithFlag:
        sub     R0
        sm      (PACKET_PROJ_VALID), R0
        lm      R0, (PACKET_DEPTH_FLAGS)
        or      #2
        moves   R1, R1
        beq     PacketProjectionBehindFlagsReady
        nop
        or      #4
PacketProjectionBehindFlagsReady:
        sm      (PACKET_DEPTH_FLAGS), R0
        ret
  .endif
.else
        ; A tagged remap contains a four-byte cache slot plus depth state.
        ; R3 retains the state mask across the slot read; derive slot = R1 - R3
        ; and dispatch the nonzero 2-bit tag via R3+R3 (C=0:$4000, Z=1:$8000, else $C000).
        from    R1
        sub     R3
        add     R0
        add     R0
        iwt     R10, #PROJECTION_CACHE
        with    R10
        add     R0
        movew   R0, (R10)
        sm      (PACKET_PROJ_X), R0
        inc     R10
        inc     R10
        movew   R0, (R10)
        sm      (PACKET_PROJ_Y), R0

        from    R3
        add     R3
        bcc     PacketProjectionCachedValid
        nop
        beq     PacketProjectionCachedBehind
        nop
        bra     PacketProjectionApplyFar
        nop

PacketProjectionLoadLocal:
        ; An untagged value is a packet-local ID whose projection survives
        ; renderer reuse until a changed camera rebuilds the packet.
        from    R1
        add     R1
        add     R0
        iwt     R10, #PROJECTED
        with    R10
        add     R0
        movew   R0, (R10)
        sm      (PACKET_PROJ_X), R0
        inc     R10
        inc     R10
        movew   R0, (R10)
        sm      (PACKET_PROJ_Y), R0
        iwt     R10, #VALID
        with    R10
        add     R1
        moveb   R0, (R10)
        sex

PacketProjectionApplyState:
        dec     R0
        beq     PacketProjectionCachedValid
        nop
        dec     R0
        beq     PacketProjectionCachedBehind
        nop
PacketProjectionApplyFar:
        move    R0, #PACKET_PROJECTION_FAR
        sm      (PACKET_PROJ_STATE), R0
        sm      (PACKET_PROJ_VALID), R0
        ret
PacketProjectionCachedValid:
PacketProjectionApplyValid:
        move    R0, #PACKET_PROJECTION_VALID
        sm      (PACKET_PROJ_STATE), R0
        sm      (PACKET_PROJ_VALID), R0
        lm      R0, (PACKET_DEPTH_FLAGS)
        or      #1
        sm      (PACKET_DEPTH_FLAGS), R0
        ret
PacketProjectionCachedBehind:
PacketProjectionApplyBehind:
        move    R0, #PACKET_PROJECTION_BEHIND
        sm      (PACKET_PROJ_STATE), R0
        move    R1, #0
        sm      (PACKET_PROJ_VALID), R1
        lm      R0, (PACKET_DEPTH_FLAGS)
        or      #2
        lm      R1, (PACKET_PROJ_X)
        moves   R1, R1
        beq     PacketProjectionBehindFlagsReady
        nop
        or      #4
PacketProjectionBehindFlagsReady:
        sm      (PACKET_DEPTH_FLAGS), R0
        ret
.endif
