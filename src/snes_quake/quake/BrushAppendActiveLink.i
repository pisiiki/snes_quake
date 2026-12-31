; Append active brush fragment link(s) to the per-leaf linked list.
.if .defined(PLAYABLE_MAP_ID) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_E1M1_X3_WORLD_CLIP))
  .ifdef BRUSH_SHARED_LINK_CACHE
BrushAppendActiveLink:
  .else
        .align  GSU_CACHE_LINE_BYTES, $01
BrushAppendActiveLink:
        cache
  .endif
        lm      R12, (BRUSH_CURRENT_FRAGMENT_COUNT)
        moves   R12, R12
        beq     BrushAppendActiveLinkDone
        nop
        lm      R3, (BRUSH_LINK_COUNT)
        move    R0, R3
        add     R0
        add     R0
        iwt     R10, #BRUSH_LINKS
        with    R10
        add     R0
        lm      R0, (BRUSH_CURRENT_LEAF)
        add     R0
        iwt     R4, #BRUSH_LEAF_HEADS
        with    R4
        add     R0
        movew   R1, (R4)                ; Prior one-based head.
        lm      R0, (BRUSH_CURRENT_SLOT)
  .if BSP_BRUSH_TEN_BIT_LINKS
        swap
        add     R0
  .else
    .repeat 9
        add     R0
    .endrepeat
  .endif
        move    R6, R0
        lm      R5, (BRUSH_CURRENT_FRAGMENT)
        iwt     R7, #GSU_BRUSH_LINK_CAPACITY
  .if BSP_BRUSH_TEN_BIT_LINKS
        iwt     R8, #$0200
        iwt     R9, #$01FF
  .endif
        iwt     R13, #BrushAppendBucketLoop
BrushAppendBucketLoop:
        from    R3
        cmp     R7
        bcs     BrushAppendBucketOverflow
        nop
  .if BSP_BRUSH_TEN_BIT_LINKS
        from    R1
        and     R8
    .repeat 4
        add     R0
    .endrepeat
        or      R5
        movew   (R10), R0
        inc     R10
        inc     R10
        from    R1
        and     R9
  .else
        movew   (R10), R5
        inc     R10
        inc     R10
        move    R0, R1
  .endif
        or      R6
        movew   (R10), R0
        inc     R10
        inc     R10
        inc     R3
        move    R1, R3
        loop
        inc     R5
        movew   (R4), R1
        sm      (BRUSH_LINK_COUNT), R3
BrushAppendActiveLinkDone:
        ret
        nop
BrushAppendBucketOverflow:
        movew   (R4), R1
        sm      (BRUSH_LINK_COUNT), R3
        lm      R0, (BRUSH_OVERFLOW)
        or      #BRUSH_OVERFLOW_LINKS
        sm      (BRUSH_OVERFLOW), R0
        ret
        nop
.else
BrushAppendActiveLink:
        sm      (BRUSH_LOAD_RETURN), R11
        lm      R0, (BRUSH_LINK_COUNT)
        iwt     R1, #GSU_BRUSH_LINK_CAPACITY
        cmp     R1
        bcc     BrushLinkCapacityReady
        nop
        lm      R0, (BRUSH_OVERFLOW)
        or      #BRUSH_OVERFLOW_LINKS
        sm      (BRUSH_OVERFLOW), R0
        GSU_ABSOLUTE_GOTO BrushAppendActiveLinkDone
BrushLinkCapacityReady:
        move    R3, R0                   ; Zero-based link index.
        add     R0
        add     R0
        iwt     R10, #BRUSH_LINKS
        with    R10
        add     R0
        lm      R0, (BRUSH_CURRENT_FRAGMENT)
  .if BSP_BRUSH_TEN_BIT_LINKS
        move    R2, R0                  ; Raw descriptor ID, before memo flags.
  .else
        movew   (R10), R0
        inc     R10
        inc     R10
  .endif

        lm      R0, (BRUSH_CURRENT_LEAF)
        add     R0
        iwt     R4, #BRUSH_LEAF_HEADS
        with    R4
        add     R0
        movew   R1, (R4)                ; Prior one-based head.
  .if BSP_BRUSH_TEN_BIT_LINKS
        iwt     R0, #$0200
        and     R1
    .repeat 4
        add     R0                      ; Previous ALU resets both prefixes.
    .endrepeat                          ; next bit9 becomes word0 bit13.
        or      R2
        movew   (R10), R0
        inc     R10
        inc     R10
        iwt     R2, #$01FF
        with    R1
        and     R2                      ; Never contaminate slot bit0.
  .endif
        lm      R0, (BRUSH_CURRENT_SLOT)
  .if BSP_BRUSH_TEN_BIT_LINKS
        ; Slots are 0..127: byte-swap reaches exactly the old eighth shift.
        ; Keep the final WITH/ADD pair so the complete writer stays size-neutral.
        swap
        add     R0
  .else
    .repeat 9
        add     R0
    .endrepeat
  .endif
        or      R1
        movew   (R10), R0
        inc     R3
        movew   (R4), R3
        sm      (BRUSH_LINK_COUNT), R3
BrushAppendActiveLinkDone:
        lm      R11, (BRUSH_LOAD_RETURN)
        ret
        nop
.endif
