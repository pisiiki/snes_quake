; Cold vertex-projection continuations relocated outside the 512-byte
; PacketLoadProjectedWorldVertex cache window into the trailing selector gap.
PacketProjectionRomReciprocalCold:
        iwt     R5, #GSU_RECIPROCAL_OFFSET
        from    R10
        to      R5
        sub     R5
        iwt     R0, #(GSU_RECIPROCAL_ENTRIES * 2)
        from    R5
        cmp     R0
        bcc     @RomRecipInBounds
        nop
        dec     R5
        dec     R5                      ; Only rounded 1024 can exceed the table.
@RomRecipInBounds:
  .if BSP_RENDER_SCALE = 2
        GSU_ABSOLUTE_GOTO PacketProjectionRomReciprocal
  .else
        GSU_ABSOLUTE_GOTO PacketX3ProjectionRomReciprocal
  .endif
  .if BSP_RENDER_SCALE = 3
PacketProjectionUnityReciprocalCold:
        ibt     R5, #BSP_VIEW_CENTER_X
        with    R5
        add     R2
        move    R0, R3
        bra     PacketProjectionYCenter
        nop
  .elseif .defined(PLAYABLE_E1M1_SHADED_PROJECTOR)
PacketProjectionX2LargeRecipCold:
        sm      (PACKET_VIEW_RIGHT), R2
        sm      (PACKET_VIEW_UP), R3
        ibt     R12, #BSP_GSU_ROM2_BANK
        iwt     R0, #.loword(PacketProjectionX2LargeRecipROM)
        ljmp    R12
        nop
  .endif
PacketProjectionCacheOverflow:
        ; Keep the source remap unseen. R2 already carries the state tag.
        sm      (PACKET_PROJ_X), R6
        sm      (PACKET_PROJ_Y), R7
        iwt     R1, #PACKET_TRANSIENT_PROJECTION
        with    R1
        or      R2
        move    R5, #PACKET_PROJECTION_VALID
        ret
; Cold non-valid local-vertex tail (VALID[R1] != 1: rare behind-near or far).
PacketProjectionLocalNonValidCold:
        dec     R0
        beq     PacketProjectionCachedBehind
        nop
.if PACKET_BATCH_SELECTOR
        GSU_ABSOLUTE_GOTO PacketBatchFanApplyFar
.else
        GSU_ABSOLUTE_GOTO PacketProjectionApplyFar
.endif
PacketProjectionCachedBehind:
        from    R2
        add     R2
        iwt     R10, #PROJECTED
        with    R10
        add     R0
        movew   R6, (R10)
        from    R6
        to      R2
        add     R6
.if PACKET_BATCH_SELECTOR
        GSU_ABSOLUTE_GOTO PacketBatchFanBehindWithFlag
.else
        GSU_ABSOLUTE_GOTO PacketProjectionBehindWithFlag
.endif
