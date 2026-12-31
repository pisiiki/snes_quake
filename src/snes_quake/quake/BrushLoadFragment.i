; Shared link, slot and descriptor decode for direct and depth-tested brushes.
BrushLoadCurrentFragment:
        lm      R0, (BRUSH_CURRENT_LINK)
BrushLoadCurrentFragmentR0:             ; renderer passes the published link
        add     R0
        add     R0
        iwt     R10, #BRUSH_LINKS
        with    R10
        add     R0
        movew   R1, (R10)
        moves   R0, R1
        bmi     BrushLoadCheckBackfacing
        add     R0                      ; Delay slot: shift BACK bit 14 into sign.
BrushLoadCurrentFragmentStoreRet:
BrushLoadCurrentFragmentLinked:
.if .defined(PLAYABLE_MAP_ID) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_E1M1_X3_WORLD_CLIP))
        .assert (.loword(BrushLoadCurrentFragmentLinked) & $0F) = 0, lderror, "BrushLoadCurrentFragmentLinked drifted off 16-byte cache line"
.endif
.ifndef BRUSH_SINGLE_BANK_STREAMS
        move    R7, R10
        move    R6, R1
.endif
        inc     R10
        inc     R10
        movew   R0, (R10)
        hib
        lsr
        sm      (BRUSH_CURRENT_SLOT), R0
        umult   #8                      ; 8s (BRUSH_SLOT_COUNT <= 128).
.ifdef BRUSH_SINGLE_BANK_STREAMS
        ; Leave R10 at link+2 and R1 intact for the lazy facing predicate.
        iwt     R2, #BRUSH_SLOT_TABLE+BRUSH_SLOT_ENTITY
        with    R2
        add     R0
        movew   R3, (R2)
        move    R0, #BSP_BRUSH_FRAGMENT_DESCRIPTORS_FIRST_BANK
        romb
        ; Bit 12 is clear by the single-bank proof. Scaling by eight
        ; discards the next-link and facing flags in bits 13..15.
        from    R1
        add     R1
.else
        iwt     R10, #BRUSH_SLOT_TABLE+BRUSH_SLOT_ENTITY
        with    R10
        add     R0
        movew   R3, (R10)
        move    R0, R1
        ; Word0 retains the facing bit for the cheap predicate below. Strip
        ; it from the descriptor bank; the low12 address mask already does so.
        hib
        lsr
        lsr
        lsr
        lsr
.if BSP_BRUSH_TEN_BIT_LINKS
        and     #1                      ; Exclude packed next-high bit13.
.else
        and     #3
.endif
        iwt     R2, #BSP_BRUSH_FRAGMENT_DESCRIPTORS_FIRST_BANK
        add     R2
        romb
        move    R0, R1
        iwt     R1, #$0FFF
        and     R1
        add     R0
.endif
        add     R0
        add     R0
        iwt     R4, #BSP_BRUSH_FRAGMENT_DESCRIPTORS_ROM_ADDRESS
        to      R14                      ; gsu-lint: allow-r14-rom-buffer
        add     R4
        ; Hide RAM stores behind ROM refills. Keep the mover bit for both
        ; vertex builders, and strip it only when sorting accepted faces.
.ifdef BRUSH_SINGLE_BANK_STREAMS
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        sm      (BRUSH_CURRENT_ENTITY), R3
        getbh
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        sm      (BRUSH_CURRENT_PACKED_FACE), R0
.else
        to      R1
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        sm      (BRUSH_CURRENT_ENTITY), R3
        with    R1
        getbh
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        sm      (BRUSH_CURRENT_PACKED_FACE), R1
.endif
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        getbh
.ifdef BRUSH_SINGLE_BANK_STREAMS
        ; Single-bank streams never use the high vertex word; advance straight
        ; from byte 3 to byte 6 (VERTEX_COUNT) in one ROM fetch.
        with    R14                     ; gsu-lint: allow-r14-rom-buffer
        add     #3
        sm      (BRUSH_FRAGMENT_FIRST_VERTEX_LO), R0
.else
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        sm      (BRUSH_FRAGMENT_FIRST_VERTEX_LO), R0
        to      R3
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        with    R3
        getbh
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        sm      (BRUSH_FRAGMENT_FIRST_VERTEX_HI), R3
.endif
        getb
        sm      (BRUSH_FRAGMENT_VERTEX_COUNT), R0
        ; KNOWN implies front facing here. Back faces returned before decode.
.ifdef BRUSH_SINGLE_BANK_STREAMS
        moves   R1, R1
.else
        moves   R6, R6
.endif
        bpl     BrushFaceLazyMiss
        sub     R0
        jmp     R11
        inc     R0
.if .defined(PLAYABLE_MAP_ID) && .defined(BRUSH_SINGLE_BANK_STREAMS) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_E1M1_X3_WORLD_CLIP))
        .assert * - BrushLoadCurrentFragmentLinked <= 64, error, "Single-bank brush loader exceeds four cache lines"
.ifdef BRUSH_BATCH_FACE_ONLY
        .res 64 - (* - BrushLoadCurrentFragmentLinked), $01
BrushBatchFacingNext:
        iwt     R0, #BRUSH_LINKS
        cmp     R10
        beq     BrushBatchFacingDone
        dec     R10
        dec     R10
        ldw     (R10)
        hib
        GSU_ABSOLUTE_GOTO BrushBatchFacing, shared_delay
        lsr                             ; R0 = slot. R10 = current link + 2.
.endif
        .res 80 - (* - BrushLoadCurrentFragmentLinked), $01
.endif
