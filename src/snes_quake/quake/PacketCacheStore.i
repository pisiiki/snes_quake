PacketCacheStoreValid:
        ; Fast path from PacketProjectInRange: R6=X, R7=Y (fan-cached playable) or R7=X, R5=Y.
.if !PACKET_BATCH_SELECTOR
        iwt     R2, #PACKET_REMAP_PROJECTABLE
.endif
PacketCacheStoreTagged:
.ifdef PACKET_FAN_OUTCODES
        ; X3 draws from the separate Q7 screen cache. Admission needs only
        ; the guard-box half-spaces, even after the vertex gets a local ID.
        ; Append the signs of x+g, w+g-1-x, y+g and h+g-1-y to the tag.
        .assert BSP_VIEW_WIDTH + BSP_VIEW_SCREEN_ADMISSION_GUARD <= 128, error, "X bound exceeds IBT"
        .assert BSP_VIEW_HEIGHT + BSP_VIEW_SCREEN_ADMISSION_GUARD <= 128, error, "Y bound exceeds IBT"
        ; A tag stores a six-byte Q6 record number above its outcode.
        ; Reserve slot zero for misses and exhausted storage. Raw packet
        ; vertices are still emitted and remain authoritative on a miss.
        .assert GSU_PROJECTION_CACHE_BYTES / 6 <= $400, error, "View slot crosses remap class"
        lm      R1, (PACKET_PROJECTION_COUNT)
        iwt     R10, #($400 + GSU_PROJECTION_CACHE_BYTES / 6)
        from    R1
        cmp     R10
        bcc     @Slot
        nop
        iwt     R1, #$400
        bra     @Address
        nop
@Slot:
        inc     R1
        sm      (PACKET_PROJECTION_COUNT), R1
        dec     R1
@Address:
        from    R1
        add     R1
        add     R1
        add     R0
        iwt     R10, #PROJECTION_CACHE - $1800
        with    R10
        add     R0
        movew   (R10), R2
        inc     R10
        inc     R10
        from    R6
        add     #BSP_VIEW_SCREEN_ADMISSION_GUARD
        rol
        with    R1
        rol
        ibt     R0, #BSP_VIEW_WIDTH+BSP_VIEW_SCREEN_ADMISSION_GUARD-1
        sub     R6
        rol
        with    R1
        rol
        movew   (R10), R3
        inc     R10
        inc     R10
        from    R7
        add     #BSP_VIEW_SCREEN_ADMISSION_GUARD
        rol
        with    R1
        rol
        ibt     R0, #BSP_VIEW_HEIGHT+BSP_VIEW_SCREEN_ADMISSION_GUARD-1
        sub     R7
        rol
        with    R1
        rol
        movew   (R10), R12
        move    R10, R13
        movew   (R10), R1
        ibt     R5, #PACKET_PROJECTION_VALID
        ret
.elseif PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID)
.if PACKET_BATCH_SELECTOR
        ; A projectable tag is half the X address. Doubling classifies
        ; $4000..$7fff and gives the address without a separate lookup.
.assert PROJECTION_CACHE >= $8000 && (PROJECTION_CACHE & 1) = 0, error, "Batch tag needs an even high address"
.assert PROJECTION_CACHE + 4 * GSU_PROJECTION_CACHE_ENTRIES < $10000, error, "Batch slot limit wraps"
.assert (PACKET_PROJ_X & 1) = 0, error, "Transient projection must be word-aligned"
        lm      R1, (PACKET_PROJECTION_COUNT)
        iwt     R3, #(PROJECTION_CACHE / 2 + 2 * GSU_PROJECTION_CACHE_ENTRIES)
        from    R1
        cmp     R3
        bcs     PacketProjectionCacheOverflow
        nop
        from    R1
        add     #2
        sm      (PACKET_PROJECTION_COUNT), R0
        move    R10, R13
        movew   (R10), R1
        from    R1
        to      R10
        add     R1
.else
        lm      R0, (PACKET_PROJECTION_COUNT)
        iwt     R3, #GSU_PROJECTION_CACHE_ENTRIES
        cmp     R3
        bcs     PacketProjectionCacheOverflow
        inc     R0
        sm      (PACKET_PROJECTION_COUNT), R0
        dec     R0
        to      R1
        or      R2
        move    R10, R13
        movew   (R10), R1
        add     R0
        add     R0
        iwt     R10, #PROJECTION_CACHE
        with    R10
        add     R0
.endif
        movew   (R10), R6
        inc     R10
        inc     R10
        move    R5, #PACKET_PROJECTION_VALID
        movew   (R10), R7
        ret
.else
        lm      R1, (PACKET_PROJECTION_COUNT)
        iwt     R3, #GSU_PROJECTION_CACHE_ENTRIES
        with    R1
        cmp     R3
        bcs     PacketProjectionCacheOverflow
        nop

        from    R1
        add     R1
        add     R0
        iwt     R10, #PROJECTION_CACHE
        with    R10
        add     R0
        movew   (R10), R7
        inc     R10
        inc     R10
        movew   (R10), R5

        inc     R1
        sm      (PACKET_PROJECTION_COUNT), R1
        dec     R1
        with    R1
        or      R2
        move    R10, R13
        movew   (R10), R1
        ret
.endif
.if PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID)
.if ((BSP_RENDER_SCALE = 3) || .defined(PLAYABLE_E1M1_SHADED_PROJECTOR)) && (* - PacketLoadProjectedWorldVertex > GSU_CACHE_BYTES)
.error .sprintf("Unified projection+cache-store window uses %u bytes (max 512)", * - PacketLoadProjectedWorldVertex)
.endif
.endif
.if PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID)
.include "quake/PacketProjectionColdTail.i"
.else
PacketProjectionCacheOverflow:
        ; Keep the source remap unseen. R2 already carries the state tag.
        iwt     R1, #PACKET_TRANSIENT_PROJECTION
        with    R1
        or      R2
        ret
.endif
.ifdef PACKET_DEPTH_INLINE_UP
  .if BSP_RENDER_SCALE = 2
.include "quake/TextureYTracker.sgs"
  .endif
PacketProjectBehindNear:
.if PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID)
        move    R5, #0
.else
        sub     R0
        sm      (PACKET_PROJ_VALID), R0
.endif
  .ifdef PACKET_FAN_OUTCODES
        ; 12/13/14 cannot represent any valid point (both X bits set).
        iwt     R1, #PACKET_REMAP_PROJECTABLE+12
  .else
        iwt     R1, #PACKET_REMAP_BEHIND_NEAR
  .endif
.if !PACKET_BATCH_SELECTOR
        lm      R0, (PACKET_DEPTH_FLAGS)
        or      #2
.endif
        dec     R8                      ; Signed depth < 64; <= 0 becomes < 0.
        bmi     PacketProjectBehindCamera
        nop
        inc     R1                       ; Bit 0 carries positive-near ($8001).
.if PACKET_BATCH_SELECTOR
        ; The batch fan derives both depth flags directly from the remap tag.
PacketProjectBehindCamera:
.else
        or      #4
PacketProjectBehindCamera:
        sm      (PACKET_DEPTH_FLAGS), R0
.endif
        move    R10, R13
        movew   (R10), R1
        ret
PacketProjectTooFar:
.if PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID)
        move    R5, #0
.else
        sub     R0
        sm      (PACKET_PROJ_VALID), R0
.endif
  .ifdef PACKET_FAN_OUTCODES
        iwt     R1, #PACKET_REMAP_PROJECTABLE+14
  .else
        iwt     R1, #PACKET_REMAP_UNPROJECTABLE
  .endif
        move    R10, R13
        movew   (R10), R1
        ret
.endif
