; Cold vertex-projection continuations relocated outside the 512-byte
; PacketLoadProjectedWorldVertex cache window into the trailing selector gap.
  .if BSP_RENDER_SCALE = 3
PacketProjectionUnityReciprocalCold:
        ibt     R5, #BSP_VIEW_CENTER_X
        with    R5
        add     R2
        move    R0, R3
        bra     PacketProjectionYCenter
        nop
  .endif
PacketProjectionRomReciprocalCold:
        .assert GSU_RECIPROCAL_ENTRIES * 2 = $0800, error, "Reciprocal byte limit changed"
        move    R5, R0
        hib
        sub     #8
        bcc     @RomRecipInBounds
        nop
        dec     R5
        dec     R5                      ; Only rounded 1024 can exceed the table.
@RomRecipInBounds:
  .if BSP_RENDER_SCALE = 2
    .ifndef BSP_PROJECTION_RECIPROCAL_ROM_BANK
      BSP_PROJECTION_RECIPROCAL_ROM_BANK = $01
    .endif
        ; Inline ROM reciprocal inside PacketLoadProjectedWorldVertex's $C370..$C570
        ; cache window to eliminate uncached PacketProjectionRomReciprocal fetches.
        move    R0, #BSP_PROJECTION_RECIPROCAL_ROM_BANK
        romb
        iwt     R4, #.loword(QuakeBSPReciprocal)
        from    R5
        to      R14                     ; gsu-lint: allow-r14-rom-buffer
        add     R4
        to      R8
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        with    R8
        getbh
        GSU_ABSOLUTE_GOTO PacketProjectionReciprocalReady
  .else
        ; Inline X3 ROM reciprocal inside PacketLoadProjectedWorldVertex's $C370..$C570
        ; cache window to eliminate uncached PacketX3ProjectionRomReciprocal fetches.
        .assert GSU_RECIPROCAL_RAM_BYTES >= 34, error, "X3 ROM reciprocal byte load requires d >= 17"
        move    R0, #GSU_DIVIDE_Q12_RECIPROCAL_FIRST_ROM_BANK
        romb
        from    R5
        add     R5
        iwt     R4, #GSU_DIVIDE_Q12_RECIPROCAL_ROM_ADDRESS-4
        to      R14                     ; gsu-lint: allow-r14-rom-buffer
        add     R4
        move    R10, #16                ; Hides ROM fetch of hi_lo.
        to      R8
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        with    R8
        add     R8                      ; Hides ROM fetch of lo_hi.
        with    R8
        add     R8
        getb                            ; Only bits 8..14 of the low limb matter.
        add     R10
        add     R0
        add     R0
        add     R0
        hib
        to      R8
        add     R8
        GSU_ABSOLUTE_GOTO PacketProjectionReciprocalReady
  .endif
  .if (BSP_RENDER_SCALE = 3) || .defined(PLAYABLE_E1M1_SHADED_PROJECTOR)
        .assert .loword(*) <= (.loword(PacketLoadProjectedWorldVertex) & $FFF0) + GSU_CACHE_BYTES, lderror, "Inlined ROM reciprocal left PacketLoadProjectedWorldVertex cache window"
  .endif
  .if (BSP_RENDER_SCALE = 2) && .defined(PLAYABLE_E1M1_SHADED_PROJECTOR)
PacketProjectionX2LargeRecipCold:
    .if PACKET_BATCH_SELECTOR
        ; R6 = 8*reciprocal - 65536. FMULT/ROL thus subtracts exactly
        ; twice the component. Restore it without leaving this cache.
        BSP_SIGNED_MUL_SCALED8_SHIFT12 R2
        add     R2
        add     R2
        ibt     R5, #BSP_VIEW_CENTER_X
        with    R5
        add     R0
        BSP_SIGNED_MUL_SCALED8_SHIFT12 R3
        add     R3
        bra     PacketProjectionX2YReady
        add     R3
    .else
        sm      (PACKET_VIEW_RIGHT), R2
        sm      (PACKET_VIEW_UP), R3
        ibt     R12, #BSP_GSU_ROM2_BANK
        iwt     R0, #.loword(PacketProjectionX2LargeRecipROM)
        ljmp    R12
        nop
    .endif
  .endif
PacketProjectionCacheOverflow:
        ; The temporary pair must leave the source remap unseen.
        sm      (PACKET_PROJ_X), R6
        sm      (PACKET_PROJ_Y), R7
.if PACKET_BATCH_SELECTOR
        ; Returned directly to admission. This low tag never enters the remap.
        iwt     R1, #(PACKET_PROJ_X / 2)
.else
        iwt     R1, #PACKET_TRANSIENT_PROJECTION
        with    R1
        or      R2
.endif
        move    R5, #PACKET_PROJECTION_VALID
        ret
