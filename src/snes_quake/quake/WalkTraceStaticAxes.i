; Walk hulls have just two terminal values, $FFFE and $FFFF. Below X_END
; the child is a node. At or above Z_END only a leaf sets N after CPX.
.assert WALK_TIGHT_VISIT && WALK_FRONT_FALLTHROUGH, error, "Packed walk entry changed"
.assert WALK_PACKED_Z_END <= $7ffe, error, "Walk leaves require a negative CPX result"
        cpx     #WALK_PACKED_X_END
        bcc     @LowAxes
@UpperAxes:
        cpx     #WALK_PACKED_Z_END
        bcc     @FastZ
        bmi     @Leaf
@FastY:
        WALK_STATIC_AXIAL 2, @FastFront, @FastBack, @FastSplit, 0
@FastZ:
        WALK_STATIC_AXIAL 4, @FastFront, @FastBack, @FastSplit, 0
.if WALK_BACK_FIRST
@FastFront:
        lda     f:WalkHullData+2,x
.else
@FastBack:
        lda     f:WalkHullData+4,x
.endif
        dey
        beq     @FastChildFault
        tax
        cpx     #WALK_PACKED_X_END
        bcs     @UpperAxes
@LowAxes:
.ifdef WALK_TRACE_E1M2_X_END
        .include "quake/WalkTraceE1M2StaticAxes.i"
.else
        cpx     #PLAYABLE_WALK_HULL_AXIS_COLD_END
        bcs     @FastX
        lda     f:WalkHullData,x
        bpl     @SpillNode
.if .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_WALK_MOVING_RANK_BYTES)
        cmp     #$C100                 ; $C000..$C03E are live cache offsets.
        bcs     @NotUnrankedMover
.ifdef PLAYABLE_FX3_MOVER_TAIL
        jml     @TryFx3MoverTail
.else
        sty     z:w_limit
        stx     z:w_node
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
.endif
@FastChildFault:
        jmp     @VisitFault

.if .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_WALK_MOVING_RANK_BYTES)
        .include "quake/WalkTraceMovingRanks.i"
.endif
