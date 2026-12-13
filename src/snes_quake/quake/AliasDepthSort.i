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
        GSU_ABSOLUTE_GOTO BrushMergePainterTokens, shared_delay
        cache                           ; Target R15 selects CBR $9180.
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

AliasRenderDepthSort:
        lm      R8, (ALIAS_TOKEN_COUNT)
        moves   R8, R8
        beq     AliasRenderDepthRewrite
        nop
        dec     R8
        beq     AliasRenderDepthRewrite
        nop
AliasRenderDepthSortPass:
        move    R7, R8
        move    R9, #0
        iwt     R10, #GSU_ALIAS_RENDER_SORT_OFFSET
AliasRenderDepthSortPair:
        movew   R4, (R10)
        move    R6, R10
        with    R6
        add     #GSU_ALIAS_RENDER_SORT_RECORD_BYTES
        movew   R5, (R6)
        ; Swap only when the left depth is strictly nearer. Equal-depth
        ; records retain ascending original ordinal and therefore preserve
        ; the established later-token-wins tie after painting.
        with    R4
        cmp     R5
        bcc     AliasRenderDepthSortSwap
        nop
        bra     AliasRenderDepthSortNext
        nop
AliasRenderDepthSortSwap:
        movew   (R10), R5
        movew   (R6), R4
        move    R1, R10
        with    R1
        add     #2
        move    R2, R6
        with    R2
        add     #2
        movew   R4, (R1)
        movew   R5, (R2)
        movew   (R1), R5
        movew   (R2), R4
        move    R9, #1
AliasRenderDepthSortNext:
        with    R10
        add     #GSU_ALIAS_RENDER_SORT_RECORD_BYTES
        dec     R7
        bne     AliasRenderDepthSortPair
        nop
        moves   R9, R9
        beq     AliasRenderDepthRewrite
        nop
        dec     R8
        bne     AliasRenderDepthSortPass
        nop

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

.segment "GSU_BRUSH_CODE"
