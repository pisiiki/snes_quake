        ; Node address identifies static X/Z/Y axial nodes without reading tags.
        ; Yield polling happens at @PackedPush and fraction misses instead of
        ; every straight-line axial descent step.
.if !WALK_PACKED_AXES
        cpx     #WALK_TRACE_E1M2_X_END
        bcs     @UpperAxes
.endif
        cpx     #WALK_TRACE_E1M2_COLD_END
        bcs     @FastX
        lda     f:WalkHullData,x
  .ifdef ::PLAYABLE_E1M2_INDEXED_MOVERS
        .assert WALK_CACHED_MOVER_AXES, error, "Indexed movers need the live threshold cache"
        bpl     @SpillNode
  .else
        cmp     #$E000
        bne     @SpillNode
  .endif
  .ifndef ::PLAYABLE_WALK_HULL_E1M2_TAIL_ROOT
        lda     f:WalkHullData+6,x
  .endif
        sty     z:w_limit
  .if !WALK_CACHED_MOVER_AXES
        stx     z:w_node
        sta     z:w_plane
  .endif
        jmp     @Moving
@FastX:
        WALK_STATIC_AXIAL 0, @FastFront, @FastBack, @FastSplit, 0
.if !WALK_PACKED_AXES
@UpperAxes:
        cpx     #WALK_TRACE_E1M2_Z_END
        bcs     @FastY
        WALK_STATIC_AXIAL 4, @FastFront, @FastBack, @FastSplit, 0
@FastY:
        WALK_STATIC_AXIAL 2, @FastFront, @FastBack, @FastSplit, 0
.endif
