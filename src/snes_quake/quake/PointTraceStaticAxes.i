.assert .defined(WALK_TRACE_EXIT_GUARD) .and !WALK_CHECK_AXIAL_OWNER, error, "Point axis ranges require packed E1M1 movers"
.if WALK_POINT_AXES
.assert WALK_TRACE_STATIC_Z_END <= ::PLAYABLE_SHOT_HULL_STATIC_X_END, error, "Point X range precedes Z"
.assert ::PLAYABLE_SHOT_HULL_STATIC_X_END <= ::PLAYABLE_SHOT_HULL_STATIC_Y_END, error, "Point Y range precedes X"
        ; Z is the most common static axis; keep it fall-through.
        cpx     #WALK_TRACE_STATIC_Z_END
        bcs     @NotPointZ
@FastPointZ:
  .if WALK_Z_CUTS
        lda     f:WalkHullData+6,x
        cmp     z:w_z_low
        bcc     @FastBack
        cmp     z:w_z_high
        bcs     @FastFront
        jmp     @FastSplitZ
  .elseif WALK_LATE_PACKED_PLANE .and .defined(PLAYABLE_MAP_ID)
        WALK_STATIC_AXIAL 4, @FastFront, @FastBack, @FastSplitZ, 0
  .else
        WALK_STATIC_AXIAL 4, @FastFront, @FastBack, @FastSplit, 0
  .endif
@NotPointZ:
        cpx     #::PLAYABLE_SHOT_HULL_STATIC_Y_END
        bcs     @PointCold
        cpx     #::PLAYABLE_SHOT_HULL_STATIC_X_END
        bcs     @FastY
@FastPointX:
  .if WALK_LATE_PACKED_PLANE .and .defined(PLAYABLE_MAP_ID)
        WALK_STATIC_AXIAL 0, @FastFront, @FastBack, @FastSplitX, 0
@FastY:
        WALK_STATIC_AXIAL 2, @FastFront, @FastBack, @FastSplitY, 0
@FastFront:
        lda     f:WalkHullData+2,x
        dey
        beq     @FastChildFault
        tax
        bpl     @Node
        jmp     @Leaf
@FastChildFault:
        jmp     @VisitFault
@PointCold:
        lda     f:WalkHullData,x
        bpl     @SpillNode
  .else
        WALK_STATIC_AXIAL 0, @FastFront, @FastBack, @FastSplit, 0
@PointCold:
        lda     f:WalkHullData,x
        bpl     @SpillNode
  .endif
.else
        cpx     #WALK_TRACE_STATIC_Z_END
        bcs     @ReadTraceTag
        WALK_STATIC_AXIAL 4, @FastFront, @FastBack, @FastSplit, 0
@ReadTraceTag:
        lda     f:WalkHullData,x
        bpl     @LowTag
        cmp     #$A000
        bcc     @FastY
.endif
