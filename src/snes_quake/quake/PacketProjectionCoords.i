; Reciprocal lookup and Q12 screen coordinate projection for PacketProjectInRange.
PacketProjectionDepthReady:
.ifdef PACKET_FAN_OUTCODES
PACKET_FIRST_CACHE_SLOT = $401
        move    R12, R8                 ; Preserve Q6 depth before loading the reciprocal.
.else
PACKET_FIRST_CACHE_SLOT = PROJECTION_CACHE / 2
.endif
.if PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID) && ((BSP_RENDER_SCALE = 3) || .defined(PLAYABLE_E1M1_SHADED_PROJECTOR))
        add     R0                      ; 2 * depth_index.
        ; Keep the byte index intact on a ROM hit. Only RAM needs a pointer.
        iwt     R4, #GSU_TEXTURE_COLORMAP_OFFSET - GSU_RECIPROCAL_OFFSET
        cmp     R4
        bcs     PacketProjectionRomReciprocalCold
        nop
        iwt     R10, #GSU_RECIPROCAL_OFFSET
        with    R10
        add     R0
.else
        to      R5
        add     R0                      ; R5 = 2 * depth_index for RAM and ROM reciprocal lookups.
        iwt     R10, #GSU_RECIPROCAL_OFFSET
        with    R10
        add     R5
        ; Both viewport images install only the prefix below the colormap.
        iwt     R0, #GSU_TEXTURE_COLORMAP_OFFSET
        from    R10
        cmp     R0
        bcc     PacketProjectionRamReciprocal
        nop
  .if BSP_RENDER_SCALE = 2
        GSU_ABSOLUTE_GOTO PacketProjectionRomReciprocal
  .else
        GSU_ABSOLUTE_GOTO PacketX3ProjectionRomReciprocal
  .endif
.endif
PacketProjectionRamReciprocal:
        movew   R8, (R10)
PacketProjectionReciprocalReady:
  .if BSP_RENDER_SCALE = 3
        .assert (BSP_VIEW_RECIPROCAL_NUMERATOR = 16384) && (BSP_NEAR_DEPTH = 1), error, "X3 reciprocal must max out at Q12 unity"
        from    R8
        add     R8
        add     R0
        to      R6
        add     R0
        ; Depth index four gives unity, the only factor that sets bit 15.
    .if PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID)
        bmi     PacketProjectionUnityReciprocalCold
        nop
        BSP_SIGNED_MUL_SCALED8_SHIFT12 R2
        ibt     R5, #BSP_VIEW_CENTER_X
        with    R5
        add     R0
        BSP_SIGNED_MUL_SCALED8_SHIFT12 R3
PacketProjectionYCenter:
    .else
        bmi     PacketProjectionUnityReciprocal
        nop
        BSP_SIGNED_MUL_SCALED8_SHIFT12 R2
        move    R4, R0
        BSP_SIGNED_MUL_SCALED8_SHIFT12 R3
        bra     PacketProjectionCenter
        nop
PacketProjectionUnityReciprocal:
        move    R4, R2
        move    R0, R3
PacketProjectionCenter:
        move    R1, #BSP_VIEW_CENTER_X
        with    R4
        add     R1
        sm      (PACKET_PROJ_X), R4
        move    R7, R4
    .endif
  .else
    .ifdef PLAYABLE_E1M1_SHADED_PROJECTOR
      .if PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID)
        .assert (BSP_VIEW_RECIPROCAL_NUMERATOR = 24576) && (BSP_NEAR_DEPTH = 1), error, "X2 reciprocal must stay below 8192"
        ; R8 < 4096 iff R8*8 is positive signed 16-bit (max X2 R8 = 6144 < 8192).
        from    R8
        add     R8
        add     R0
        to      R6
        add     R0
        bmi     PacketProjectionX2LargeRecipCold
        nop
@FastX2Recip:
        BSP_SIGNED_MUL_SCALED8_SHIFT12 R2
        ibt     R5, #BSP_VIEW_CENTER_X
        with    R5
        add     R0
        BSP_SIGNED_MUL_SCALED8_SHIFT12 R3
PacketProjectionX2YReady:
      .else
        ; For R8 < 4096 (depth > 6, ~98% of vertices), R8*8 fits positive signed
        ; 16-bit and FMULT+ROL gives the exact Q12 floor in 3 instructions each.
        iwt     R0, #4096
        from    R8
        cmp     R0
        bcc     @FastX2Recip
        nop
        sm      (PACKET_VIEW_RIGHT), R2
        sm      (PACKET_VIEW_UP), R3
        ibt     R12, #BSP_GSU_ROM2_BANK
        iwt     R0, #.loword(PacketProjectionX2LargeRecipROM)
        ljmp    R12
        nop
@FastX2Recip:
        from    R8
        add     R8
        add     R0
        to      R6
        add     R0
        BSP_SIGNED_MUL_SCALED8_SHIFT12 R2
        move    R1, #BSP_VIEW_CENTER_X
        add     R1
        sm      (PACKET_PROJ_X), R0
        move    R7, R0
        BSP_SIGNED_MUL_SCALED8_SHIFT12 R3
PacketProjectionX2YReady:
      .endif
    .else
        BSP_SIGNED_MUL_SHIFT12 R0, R2, R8
        move    R1, #BSP_VIEW_CENTER_X
        add     R1
        sm      (PACKET_PROJ_X), R0
      .if PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID)
        move    R5, R0
      .else
        move    R7, R0
      .endif
        BSP_SIGNED_MUL_SHIFT12 R0, R3, R8
    .endif
  .endif
.ifdef PANEL_CHR_SEEK
.export PanelPacketY
PanelPacketY = * + 1
.endif
.if PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID)
        ibt     R7, #BSP_VIEW_CENTER_Y
        with    R7
        sub     R0
        move    R6, R5
.else
        move    R1, #BSP_VIEW_CENTER_Y
        with    R1
        sub     R0
        sm      (PACKET_PROJ_Y), R1
        move    R5, R1
.endif
