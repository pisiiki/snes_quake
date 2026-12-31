.segment "GSU_TEXTURE_TAIL_CODE"

; Preserve the established brush-overlay layout by wrapping its historical
; merge call from the cold tail. On success, tail-call the global alias sort;
; the sort returns directly to BrushBuildMixedTokens.
AliasMergeAndSortPainterTokens:
        sm      (ALIAS_RENDER_SORT_RETURN), R11
        ; JAL owns an implicit NOP delay. Spell out the same six-byte call and
        ; continuation so CACHE occupies that delay, while LINK still returns
        ; to the final NOP. No renderer or overlay address changes.
        link    #4
.ifdef BRUSH_BATCH_FACING
        GSU_ABSOLUTE_GOTO BrushClassifyFreshLinks, shared_delay
.else
        GSU_ABSOLUTE_GOTO BrushMergePainterTokens, shared_delay
.endif
        nop                             ; BrushMergePainterTokens activates CBR $9180 on traversal entry.
        nop
        lm      R0, (BRUSH_OVERFLOW)
        moves   R0, R0
        beq     AliasMergeSortReady
        nop
        lm      R11, (ALIAS_RENDER_SORT_RETURN)
        ret
        nop
AliasMergeSortReady:
        lm      R11, (ALIAS_RENDER_SORT_RETURN)
        GSU_ABSOLUTE_GOTO AliasSortMixedTokenSuffix

; Leaf groups are dead after BrushMergePainterTokens. Reuse their bounded
; arena for {positive depth Q6, original token ordinal} records, stable-sort
; them far-to-near, then rewrite the existing mixed-token alias suffix. QAV2
; visibility remains indexed by the original ordinal stored in each tag.
AliasSortMixedTokenSuffix:
        sm      (ALIAS_RENDER_SORT_RETURN), R11
.if BSP_ALIAS_LIVE_POSES && PACKET_BATCH_SELECTOR
        .assert GSU_GRUNT_POSE_BYTES = 8, error, "Packed pose stride changed"
        .assert (BSP_NEAR_DEPTH << BSP_VIEW_FRACTION_BITS) < 128, error, "Live near test needs IWT"
        ; The mixed list already reserved the complete suffix and checked
        ; overflow. Discard precisely the live poses AliasProjectOrigin and
        ; the pose loader would reject. Never renumber the QAV ordinals.
        lm      R13, (ALIAS_TOKEN_COUNT)
        iwt     R9, #GSU_ALIAS_RENDER_SORT_OFFSET
        ibt     R8, #0
        GSU_ABSOLUTE_GOTO AliasCollectLiveDepths
        ; Leave the following texture helpers at their original addresses.
.ifdef QC_NAIL_COUNT
        .res $51 - (* - AliasSortMixedTokenSuffix), $01
.else
        .res $4A - (* - AliasSortMixedTokenSuffix), $01
.endif
AliasRenderDepthTrim:
        cache
        ; Preserve BRUSH_TOKEN_COUNT - ALIAS_TOKEN_COUNT (suffix base).
        lm      R1, (BRUSH_TOKEN_COUNT)
        with    R1
        sub     R13
        iwt     R0, #GSU_ALIAS_RENDER_SORT_OFFSET
        from    R9
        sub     R0
        lsr
        lsr
        sm      (ALIAS_TOKEN_COUNT), R0
        add     R1
        sm      (BRUSH_TOKEN_COUNT), R0
.else
        move    R0, #0
        sm      (ALIAS_CURRENT_CURSOR), R0
AliasRenderDepthCollectLoop:
        lm      R5, (ALIAS_CURRENT_CURSOR)
        lm      R1, (ALIAS_TOKEN_COUNT)
        with    R5
        cmp     R1
        beq     AliasRenderDepthSort
        ; The sort and rewrite have no calls. The taken branch's R15 selects
        ; their complete cache window; collecting the next token re-enters
        ; the transform's own window before any transform instruction runs.
        cache
        jal     AliasLoadTokenDepthQ6
        nop
        lm      R5, (ALIAS_CURRENT_CURSOR)
        move    R10, R5
        with    R10
        add     R10
        with    R10
        add     R10
        iwt     R0, #GSU_ALIAS_RENDER_SORT_OFFSET
        with    R10
        add     R0
        move    R0, #1
        ramb
        movew   (R10), R4
        inc     R10
        inc     R10
        movew   (R10), R5
        inc     R5
        sm      (ALIAS_CURRENT_CURSOR), R5
        bra     AliasRenderDepthCollectLoop
        nop
.endif

AliasRenderDepthSort:
        ; Stable descending insertion. Shift both words only when the previous
        ; depth is strictly nearer, preserving the later-token-wins tie rule.
        lm      R2, (ALIAS_TOKEN_COUNT)
        moves   R2, R2
        beq     AliasRenderDepthRewrite
        nop
        dec     R2
        beq     AliasRenderDepthRewrite
        nop
        .assert GSU_ALIAS_RENDER_SORT_RECORD_BYTES = 4, error, "Alias sort record changed"
        iwt     R13, #.loword(@Shift)
        iwt     R10, #GSU_ALIAS_RENDER_SORT_OFFSET+4
        ibt     R3, #1
@Insert:
        move    R12, R3                 ; Number of sorted predecessors.
        movew   R4, (R10)
        move    R9, R10
        inc     R10
        inc     R10
        movew   R5, (R10)
        inc     R10
@Shift:
        from    R9
        to      R8
        sub     #4
        ldw     (R8)
        cmp     R4
        bcs     @Place
        inc     R8
        stw     (R9)
        inc     R8
        inc     R9
        inc     R9
        ldw     (R8)
        stw     (R9)
        dec     R8
        dec     R8
        move    R9, R8
        loop
        nop
@Place:
        movew   (R9), R4
        inc     R9
        inc     R9
        movew   (R9), R5
        inc     R3
        dec     R2
        bne     @Insert
        inc     R10
        .res $4E - (* - AliasRenderDepthSort), $01

AliasRenderDepthRewrite:
        lm      R8, (ALIAS_TOKEN_COUNT)
        lm      R9, (BRUSH_TOKEN_COUNT)
        with    R9
        sub     R8
        with    R9
        add     R9
        iwt     R10, #BRUSH_TOKENS
        with    R10
        add     R9
        iwt     R6, #GSU_ALIAS_RENDER_SORT_OFFSET
AliasRenderDepthRewriteLoop:
        moves   R8, R8
        beq     AliasRenderDepthDone
        nop
        move    R5, R6
        with    R5
        add     #2
        movew   R0, (R5)
        iwt     R1, #BRUSH_TOKEN_ALIAS_TAG
        or      R1
        movew   (R10), R0
        with    R6
        add     #GSU_ALIAS_RENDER_SORT_RECORD_BYTES
        inc     R10
        inc     R10
        dec     R8
        bra     AliasRenderDepthRewriteLoop
        nop
AliasRenderDepthDone:
        lm      R11, (ALIAS_RENDER_SORT_RETURN)
        ret
        nop

.if !(BSP_ALIAS_LIVE_POSES && PACKET_BATCH_SELECTOR)
; Return one flattened token's clamped entity-origin depth Q6 in R4. The
; shared suffix is the sole transform/sort authority; dynamic opaque-depth
; ranks reverse-copy those records instead of recomputing them.
AliasLoadTokenDepthQ6:
        sm      (ALIAS_RENDER_DEPTH_RETURN), R11
.if BSP_ALIAS_LIVE_POSES
        move    R2, #GSU_GRUNT_POSE_BYTES
        move    R0, R5
        umult   R2
.ifdef QC_NAIL_COUNT
        iwt     R10, #GSU_LIVE_POSE_OFFSET+2
        with    R10
        add     R0
        jal     NailReadOrigin
        nop
.else
        iwt     R10, #GSU_GRUNT_ORIGIN_OFFSET
        with    R10
        add     R0
        movew   R1, (R10)
        inc     R10
        inc     R10
        movew   R2, (R10)
        inc     R10
        inc     R10
        movew   R3, (R10)
.endif
.else
        iwt     R10, #GSU_ALIAS_TOKENS_OFFSET
        with    R10
        add     R5
        move    R0, #0
        moveb   R0, (R10)
        move    R1, R0
        with    R1
        swap
        move    R2, #$007F
        and     R2
        move    R2, #BSP_ALIAS_STATE_RECORD_BYTES
        umult   R2
        moves   R1, R1
        bpl     AliasRenderDepthDynamicState
        nop
        iwt     R4, #BSP_ALIAS_STATIC_STATES_ADDRESS
        with    R4
        add     R0
        move    R0, #BSP_ALIAS_STATIC_STATES_BANK
        bra     AliasRenderDepthStateReady
        nop
AliasRenderDepthDynamicState:
        .include "quake/StartFireballDepthDispatch.i"
AliasRenderDepthStateReady:
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R4
        BSP_ROM_LOAD_WORD R0            ; Sprite identity is irrelevant here.
        BSP_ROM_LOAD_WORD R1
        BSP_ROM_LOAD_WORD R2
        BSP_ROM_LOAD_WORD R3
.endif
AliasDepthProjectOrigin:
        ; One-shot origin depth transform: avoid evicting caller CBR.
.if .defined(PLAYABLE_MAP_ID) && BSP_QUAKEC_GAMEPLAY && PACKET_BATCH_SELECTOR
        jal     ClipTransformQ2DepthCoordinates
.else
        jal     ClipTransformQ2Coordinates
.endif
.ifdef PLAYABLE_MAP_ID
        moves   R4, R12
.else
        nop
        lm      R4, (CLIP_DEPTH)
        moves   R4, R4
.endif
        bpl     AliasRenderDepthReady
        nop
        move    R4, #0
AliasRenderDepthReady:
        lm      R11, (ALIAS_RENDER_DEPTH_RETURN)
        ret
        nop
.endif

.segment "GSU_BRUSH_CODE"
