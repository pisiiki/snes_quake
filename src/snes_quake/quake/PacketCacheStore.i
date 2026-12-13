PacketCacheStoreValid:
        ; Fast path from PacketProjectInRange: R6=X, R7=Y (fan-cached playable) or R7=X, R5=Y.
        iwt     R2, #PACKET_REMAP_PROJECTABLE
PacketCacheStoreTagged:
.if PACKET_SELECTOR_FAN_CACHE && .defined(PLAYABLE_MAP_ID)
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
        iwt     R1, #PACKET_REMAP_BEHIND_NEAR
        lm      R0, (PACKET_DEPTH_FLAGS)
        or      #2
        dec     R8                      ; Signed depth < 64; <= 0 becomes < 0.
        bmi     PacketProjectBehindCamera
        nop
        inc     R1                       ; Bit 0 carries positive-near ($8001).
        or      #4
PacketProjectBehindCamera:
        sm      (PACKET_DEPTH_FLAGS), R0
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
        iwt     R1, #PACKET_REMAP_UNPROJECTABLE
        move    R10, R13
        movew   (R10), R1
        ret
.endif
