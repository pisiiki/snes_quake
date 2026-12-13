        ; The node address already identifies static thresholds and the cold range.
        cpx     #WALK_TRACE_AXIS_X_END
        bcs     @UpperAxes
        cpx     #PLAYABLE_WALK_HULL_AXIS_COLD_END
        bcs     @FastX
        lda     f:WalkHullData,x
        bpl     @SpillNode
.if .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_WALK_MOVING_RANK_BYTES)
        cmp     #$C000
        bne     @NotUnrankedMover
.ifdef PLAYABLE_FX3_MOVER_TAIL
        jml     @TryFx3MoverTail
.else
        lda     f:WalkHullData+6,x
        sty     z:w_limit
        stx     z:w_node
        sta     z:w_plane
        jmp     @Moving
.endif
@NotUnrankedMover:
        cmp     #WALK_TRACE_EXIT_GUARD
        beq     @ExitTail
        jml     @RankedMover
.else
        cmp     #WALK_TRACE_EXIT_GUARD
        beq     @ExitTail
.ifdef PLAYABLE_FX3_MOVER_TAIL
        jml     @TryFx3MoverTail
.else
        lda     f:WalkHullData+6,x
        sty     z:w_limit
        stx     z:w_node
        sta     z:w_plane
        jmp     @Moving
.endif
.endif
@FastX:
        WALK_STATIC_AXIAL 0, @FastFront, @FastBack, @FastSplit, 0
@UpperAxes:
        cpx     #PLAYABLE_WALK_HULL_AXIS_Z_END
        bcs     @FastY
        WALK_STATIC_AXIAL 4, @FastFront, @FastBack, @FastSplit, 0
@FastY:
        WALK_STATIC_AXIAL 2, @FastFront, @FastBack, @FastSplit, 0

.if .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_WALK_MOVING_RANK_BYTES)
        .include "quake/WalkTraceMovingRanks.i"
.endif
