.ifdef BRUSH_SINGLE_BANK_STREAMS
  .if (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID)
    ; Word 0 bit 12 is free for one-bank descriptors. Once traversal has
    ; emitted all tokens, word 1's low byte no longer holds a live link.
BRUSH_LINK_MIN_DEPTH = $1000
.assert BSP_BRUSH_FRAGMENT_COUNT <= BRUSH_LINK_MIN_DEPTH, error, "Min depth overlaps descriptor"
  .endif
.endif

.macro BrushRejectBehindAlias
  .ifdef BRUSH_LINK_MIN_DEPTH
        .local load
        ; R1 is the raw link at R7. Only a strictly smaller alias high
        ; byte proves separation. Signed-negative aliases always fall through.
        iwt     R2, #BRUSH_LINK_MIN_DEPTH
        from    R1
        and     R2
        beq     load
        nop
        from    R7
        to      R10
        add     #2
        moveb   R2, (R10)
        lm      R0, (OCCLUSION_MASK_DEPTH)
        hib
        cmp     R2
        bcs     load
        nop
        GSU_ABSOLUTE_GOTO BrushMaskReject
load:
  .endif
.endmacro
