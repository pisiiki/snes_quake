; Cold relocated helpers occupying the unreachable TextureRasterDone ($1B3B) gap.
.if (BSP_RENDER_SCALE = 2) && PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID)
        ; Pad past GSU_T4_REPLAY_BOUNDS_CODE ($70DA80..$70DB08) so relocated X2
        ; cold helpers are never overwritten when T4 overlays are installed.
  .if (* - GSU_SelectVisibility) < $1B0C
        .res $1B0C - (* - GSU_SelectVisibility), $01
  .endif
        .assert .loword(*) >= $DB0C, lderror, "TextureRasterColdHelpers overlaps GSU_T4_REPLAY_BOUNDS_CODE"
; Relocated out of PacketProjectionColdTail.i so inlined X2 ROM reciprocal fits before $0920.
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
        iwt     R2, #PROJECTED
        with    R2
        add     R0
        movew   R6, (R2)
        from    R6
        to      R2
        add     R6
  .if PACKET_BATCH_SELECTOR
        GSU_ABSOLUTE_GOTO PacketBatchFanBehindWithFlag
  .else
        GSU_ABSOLUTE_GOTO PacketProjectionBehindWithFlag
  .endif
.endif
