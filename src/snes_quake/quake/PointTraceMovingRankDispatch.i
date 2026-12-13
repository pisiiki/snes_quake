; The packed node names a reverse-biased exact threshold for this live pose.
; Preserve the node in X. Only a split needs the full original plane state.
.pushseg
.if !WALK_LATE_PACKED_PLANE
.segment "BSP_CPU_WALK_RUN"
.endif
.macro SHOT_MOVING_RANK_JUMP destination
  .if WALK_LATE_PACKED_PLANE
        jmp     destination
  .else
        jml     destination
  .endif
.endmacro
.macro SHOT_MOVING_RANK_SIDE axis
  .if WALK_LATE_PACKED_PLANE .and .defined(PLAYABLE_MAP_ID)
        ; Tags are $C100 + axis*128 + offset; subtract tag base directly from
        ; point_moving_ranks (>= $C300 in WRAM) to eliminate `and #$00ff`.
        .assert point_moving_ranks >= $c300, lderror, "point_moving_ranks below tag base"
        sty     z:w_limit
        tay
        lda     a:point_moving_ranks - ($c100 + axis * 128),y
    .if axis = 4
        ; Ranked Z selects front ~61% of the time; test w_biased_to_fast first.
        cmp     w_biased_to_fast+axis
        bcs     @MovingRankFastFront
        cmp     w_biased_from_fast+axis
        bcc     @MovingRankFastBack
    .else
        ; Ranked X/Y select back ~2.5-3x more often than front; test w_biased_from_fast first.
        cmp     w_biased_from_fast+axis
        bcc     @MovingRankFastBack
        cmp     w_biased_to_fast+axis
        bcs     @MovingRankFastFront
    .endif
        ldy     z:w_limit
    .if axis = 0
        jmp     @FastSplitX
    .elseif axis = 2
        jmp     @FastSplitY
    .else
        jmp     @FastSplitZ
    .endif
  .else
        and     #$00ff
    .if !.defined(PLAYABLE_MAP_ID)
        sty     z:w_limit
    .endif
        tay
        lda     a:point_moving_ranks,y
        cmp     w_biased_to_fast+axis
        bcs     @MovingRankFastFront
        cmp     w_biased_from_fast+axis
        bcc     @MovingRankFastBack
    .ifdef PLAYABLE_MAP_ID
        ldy     #axis
    .endif
    .if axis <> 4
        bra     @MovingRankFastSplit
    .endif
  .endif
.endmacro
@MovingRankFast:
.if .defined(PLAYABLE_MAP_ID) .and (!WALK_LATE_PACKED_PLANE)
        ; Every ranked axis temporarily uses Y to index the thresholds.
        sty     z:w_limit
.endif
.if WALK_LATE_PACKED_PLANE .and .defined(PLAYABLE_MAP_ID)
        ; >= $C200 (55%) and >= $C300 Z (65% of YZ, 82.5% ordinary) fall through.
        cmp     #$c200
        bcc     @MovingRankX
        cmp     #$c300
        bcc     @MovingRankY
@MovingRankZ:
  .ifdef WALK_TRACE_MOVER_TAIL_GUARD
        .assert WALK_TRACE_EXIT_GUARD >= $c300, error, "Point exit tail must pass the ranked Z dispatch"
        .assert WALK_TRACE_MOVER_TAIL_GUARD < WALK_TRACE_EXIT_GUARD, error, "Ranked Z guard order changed"
        cmp     #WALK_TRACE_MOVER_TAIL_GUARD
        bcs     @MovingRankZGuard
  .endif
@MovingRankZOrdinary:
        SHOT_MOVING_RANK_SIDE 4
@MovingRankY:
        SHOT_MOVING_RANK_SIDE 2
@MovingRankX:
        ; The unranked sentinel shares the lower tag range with ranked X.
        cmp     #$c000
        beq     @MovingRankFallbackLong
        SHOT_MOVING_RANK_SIDE 0
  .ifdef WALK_TRACE_MOVER_TAIL_GUARD
@MovingRankZGuard:
        bne     :+
        jml     @CertifiedMoverTail
:       cmp     #WALK_TRACE_EXIT_GUARD
        bne     @MovingRankZOrdinary
        SHOT_MOVING_RANK_JUMP @ExitTail
  .endif
.else
        ; Ranked X (~45%) falls through; Y (~19%) and Z (~36%) branch once.
        cmp     #$c200
        bcs     @MovingRankYZ
        ; The unranked sentinel shares the lower tag range with ranked X.
        cmp     #$c000
        beq     @MovingRankFallbackLong
        SHOT_MOVING_RANK_SIDE 0
@MovingRankYZ:
        cmp     #$c300
        bcs     @MovingRankZ
        SHOT_MOVING_RANK_SIDE 2
@MovingRankZ:
  .ifdef WALK_TRACE_MOVER_TAIL_GUARD
        .assert WALK_TRACE_EXIT_GUARD >= $c300, error, "Point exit tail must pass the ranked Z dispatch"
        .assert WALK_TRACE_MOVER_TAIL_GUARD < WALK_TRACE_EXIT_GUARD, error, "Ranked Z guard order changed"
        cmp     #WALK_TRACE_MOVER_TAIL_GUARD
        bcc     @MovingRankZOrdinary
    .if WALK_LATE_PACKED_PLANE
        bne     :+
        jml     @CertifiedMoverTail
:
    .else
        beq     @CertifiedMoverTail
    .endif
        cmp     #WALK_TRACE_EXIT_GUARD
        bne     @MovingRankZOrdinary
        SHOT_MOVING_RANK_JUMP @ExitTail
@MovingRankZOrdinary:
  .endif
        SHOT_MOVING_RANK_SIDE 4
.endif
@MovingRankFastSplit:
.ifdef PLAYABLE_MAP_ID
  .if WALK_LATE_PACKED_PLANE
        jmp     @PackedAxialSplit
  .else
        jml     @MovingRankSplit
  .endif
.else
        ldy     z:w_limit
.endif
@MovingRankFallbackLong:
        SHOT_MOVING_RANK_JUMP @MovingRankFallback
@MovingRankFastFront:
        ldy     z:w_limit
        SHOT_MOVING_RANK_JUMP @FastFront
@MovingRankFastBack:
        ldy     z:w_limit
        SHOT_MOVING_RANK_JUMP @FastBack
.if .defined(PLAYABLE_MAP_ID) && !WALK_LATE_PACKED_PLANE
.segment "BSP_CPU_POINT_RANKED_SPLIT"
@MovingRankSplit:
        ; The rank has already proved the translated threshold crosses the ray.
        ; Y holds the packed rank's axis. Retain the original impact reference.
        sta     z:w_d0
        stx     z:w_node
        lda     f:WalkHullData+6,x
        sta     z:w_plane
        jml     @PackedAxialSplit
.assert * - @MovingRankSplit <= 32, error, "Ranked point split exceeds its bank-local tail"
.endif
.delmacro SHOT_MOVING_RANK_JUMP
.delmacro SHOT_MOVING_RANK_SIDE
.popseg
