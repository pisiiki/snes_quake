; Point occupancy and whole-ray collision bounds.
.if !.defined(POINT_SHOT)
.if !.defined(QC_BASIC_GAMEPLAY)
; Foreground only. A=candidate pose, X=entrance leaf byte offset (0 or2).
; Copy the effective player eye and query only that original model's hull.
; Does not mutate published poses. Clobbers A/X/Y and common walk scratch.
WalkEntranceContainsPlayer:
        stz     a:w_entrance_probe_owner
        cmp     #QC_ENTRANCE_STEPS+1
        bcc     :+
        clc
        rts
:       sta     a:w_entrance_probe_pose
        cpx     #0
        beq     @First
        cpx     #2
        beq     @Second
        clc
        rts
@First:
        lda     #2
        sta     a:w_entrance_probe_owner
  .ifdef WALK_TRACE_AXIS_X_END
        lda     #PLAYABLE_WALK_HULL_ENTRANCE_0_NODE_BEGIN
  .else
        lda     #WALK_ENTRANCE_0_NODE_BEGIN/6*WALK_NODE_BYTES
  .endif
        sta     z:w_lo
  .ifdef WALK_TRACE_AXIS_X_END
        lda     #PLAYABLE_WALK_HULL_ENTRANCE_0_NODE_END
  .else
        lda     #WALK_ENTRANCE_0_NODE_END/6*WALK_NODE_BYTES
  .endif
        sta     z:w_hi
  .ifdef WALK_TRACE_AXIS_X_END
        lda     #PLAYABLE_WALK_HULL_ENTRANCE_0_ROOT
  .else
        lda     #WALK_ENTRANCE_0_ROOT/6*WALK_NODE_BYTES
  .endif
        bra     @CopyPoint
@Second:
        lda     #4
        sta     a:w_entrance_probe_owner
  .ifdef WALK_TRACE_AXIS_X_END
        lda     #PLAYABLE_WALK_HULL_ENTRANCE_1_NODE_BEGIN
  .else
        lda     #WALK_ENTRANCE_1_NODE_BEGIN/6*WALK_NODE_BYTES
  .endif
        sta     z:w_lo
  .ifdef WALK_TRACE_AXIS_X_END
        lda     #PLAYABLE_WALK_HULL_ENTRANCE_1_NODE_END
  .else
        lda     #WALK_ENTRANCE_1_NODE_END/6*WALK_NODE_BYTES
  .endif
        sta     z:w_hi
  .ifdef WALK_TRACE_AXIS_X_END
        lda     #PLAYABLE_WALK_HULL_ENTRANCE_1_ROOT
  .else
        lda     #WALK_ENTRANCE_1_ROOT/6*WALK_NODE_BYTES
  .endif
@CopyPoint:
        sta     z:w_node
        lda     #WALK_MAX_NODES_PER_TRACE
        sta     z:w_limit
        ldx     #4
        lda     a:w_pending
        beq     @Live
@Pending:
        lda     a:w_pending_xyz,x
        sta     a:w_result,x
        dex
        dex
        bpl     @Pending
        bra     @Query
@Live:
        lda     f:camera_x,x
        sta     a:w_result,x
        dex
        dex
        bpl     @Live
@Query:
        ldx     z:w_node
        jmp     WalkPointSolidVisit
.endif
WalkPointSolid:
.ifdef PLAYABLE_E1M1_WALK_HALFSPACE
        jml     WalkHalfspaceGate
WalkHalfspaceDistance:
        jsr     WalkObliqueDistanceCoordB
        rtl
        .byte   $FF                    ; Keep the original point gate's width.
WalkPointSolidFallback:
.elseif .defined(PLAYABLE_E1M1_WALK_EMPTY_ATLAS)
        jsl     WalkEmptyPointLookup
        bcc     :+
        jmp     WalkPointSolidOutside
:
.elseif .defined(PLAYABLE_E1M2_WALK_CLEAR_GRID)
        jsl     ::WalkCompiled::PointClear
        bcc     :+
        jmp     WalkPointSolidOutside
:
.endif
.if !.defined(QC_BASIC_GAMEPLAY)
        stz     a:w_entrance_probe_owner
.endif
.ifdef ::PLAYABLE_E1M2_INDEXED_MOVERS
        QC_YIELD_COORDINATE_STREAM
        ; Impact backoff has finished the segment trace. Reuse its scratch
        ; for the point in reverse signed order throughout this descent.
        .repeat 3, Axis
        lda     a:w_result+2*Axis
        eor     #$7fff
        sta     z:w_biased_from_dp+2*Axis
        .endrepeat
.endif
        ldx     #WALK_TRACE_ROOT
.if .defined(WALK_EXPLOBOX_ROOT) .and !.defined(POINT_SHOT)
        lda     a:qce+QC_EXPLOBOX+QC_FIELD_SOLID
        beq     :+
  .ifdef WALK_TRACE_AXIS_X_END
        ldx     #PLAYABLE_WALK_HULL_EXPLOBOX_ROOT
  .else
        ldx     #WALK_EXPLOBOX_ROOT/6*WALK_NODE_BYTES
  .endif
:
.endif
WalkPointSolidVisit:
        txa
        bpl     WalkPointSolidPositive
        jmp     WalkPointSolidTerminal
WalkPointSolidPositive:
.ifdef ::PLAYABLE_E1M2_INDEXED_MOVERS
        .assert WALK_REGISTER_TRACE && !WALK_CHECK_AXIAL_OWNER, error, "Indexed Q4 point layout"
        .assert qc_e1m2_threshold_q4 >= $8200, lderror, "Q4 cache page underflow"
        ; Static nodes are ordered X, Z, Y. Only the cold prefix has
        ; oblique planes or live mover thresholds.
        cpx     #WALK_TRACE_E1M2_COLD_END
        bcc     @Cold
        lda     f:WalkHullData+6,x
        cpx     #WALK_TRACE_E1M2_X_END
        bcc     @X
        cpx     #WALK_TRACE_E1M2_Z_END
        bcc     @Z
        bra     @Y
@Cold:
        lda     f:WalkHullData,x
        bpl     @PointOblique
        and     #$fbff                  ; Group skip applies only to sweeps.
        tay
        cmp     #$8200
        bcs     @MoverZ
        cmp     #$8100
        bcc     @MoverX
        lda     a:qc_e1m2_threshold_q4-$8100,y
@Y:
        cmp     z:w_biased_from_dp+2
        bra     @Choose
@MoverX:
        lda     a:qc_e1m2_threshold_q4-$8000,y
@X:
        cmp     z:w_biased_from_dp
        bra     @Choose
@MoverZ:
        lda     a:qc_e1m2_threshold_q4-$8200,y
@Z:
        cmp     z:w_biased_from_dp+4
@Choose:
        bcs     @PointFront             ; Equality belongs to the front child.
        lda     f:WalkHullData+4,x
        tax
        bpl     WalkPointSolidPositive
        jmp     WalkPointSolidTerminal
@PointFront:
        lda     f:WalkHullData+2,x
        tax
        bpl     WalkPointSolidPositive
        jmp     WalkPointSolidTerminal
.else
.if !.defined(QC_BASIC_GAMEPLAY)
        lda     a:w_entrance_probe_owner
        beq     @Unbounded
        dec     z:w_limit
        bne     :+
        jmp     WalkPointSolidInside
:       txa
        cmp     z:w_lo
        bcs     :+
        jmp     WalkPointSolidOutside
:       cmp     z:w_hi
        bcc     @Unbounded
        jmp     WalkPointSolidOutside
@Unbounded:
.endif
.if WALK_REGISTER_TRACE
  .if .defined(PLAYABLE_MAP_ID) .and .defined(WALK_TRACE_AXIS_X_END)
    .if !WALK_CHECK_AXIAL_OWNER
        cpx     #PLAYABLE_WALK_HULL_AXIS_COLD_END
        bcc     @ColdPointNode
        ldy     #2
        cpx     #PLAYABLE_WALK_HULL_AXIS_Z_END
        bcs     @StaticAxial
        ldy     #4
        cpx     #WALK_TRACE_AXIS_X_END
        bcs     @StaticAxial
        ldy     #0
        bra     @StaticAxial
@ColdPointNode:
    .endif
  .endif
.endif
        lda     f:WalkHullData,x
.if WALK_REGISTER_TRACE
  .if WALK_CHECK_AXIAL_OWNER
        bit     #6
        bne     @LoadPlane
  .endif
        cmp     #$6000
  .if WALK_LAZY_STATIC_OBLIQUE .and (.defined(PLAYABLE_LARGE_DISTANCE_CACHE) .or .defined(PLAYABLE_E1M2_OBLIQUE_OPT))
        bcc     @PointOblique
  .else
        bcc     @LoadPlane
  .endif
  .ifdef WALK_TRACE_EXIT_GUARD
        cmp     #$c000
        bcc     :+
        cmp     #WALK_TRACE_EXIT_GUARD
        beq     @ExitTail
        lda     f:WalkHullData+6,x
        bra     @LoadPlane
:
  .else
        cmp     #$c000
    .ifdef QC_E1M2_GROUP_COUNT
        bcc     :+
        cmp     #$e000
        bne     @LoadPlane
        lda     f:WalkHullData+6,x
        bra     @LoadPlane
:
    .else
        bcs     @LoadPlane
    .endif
  .endif
        ldy     #0
        cmp     #$8000
        bcc     @StaticAxial
        ldy     #2
        cmp     #$a000
        bcc     @StaticAxial
        ldy     #4
@StaticAxial:
        ; The packed threshold uses reverse signed order. Equality belongs
        ; to the front child, as it does in the full plane evaluator.
        lda     a:w_result,y
        eor     #$7fff
        cmp     f:WalkHullData+6,x
  .if .defined(PLAYABLE_MAP_ID) .and .defined(WALK_TRACE_AXIS_X_END)
        bcc     @StaticFront
        beq     @StaticFront
        lda     f:WalkHullData+4,x
        tax
        bpl     WalkPointSolidPositive
        jmp     WalkPointSolidTerminal
@StaticFront:
        lda     f:WalkHullData+2,x
        tax
        bpl     WalkPointSolidPositive
        jmp     WalkPointSolidTerminal
  .else
        bcc     @Front
        beq     @Front
        bra     @Back
  .endif
  .ifdef WALK_TRACE_EXIT_GUARD
@ExitTail:
    .if .defined(PLAYABLE_E1M1_WALK_TAIL_BYTES) && !.defined(POINT_SHOT)
        lda     a:w_entrance_probe_owner
        bne     :+
        ldy     #(w_result-w_from)
        jsl     WalkTailPoint
        bcs     WalkPointSolidOutside
:
    .endif
        ldy     #2
        bra     @StaticAxial
  .endif
.endif
.endif
.if WALK_REGISTER_TRACE
  .if WALK_LAZY_STATIC_OBLIQUE .and (.defined(PLAYABLE_LARGE_DISTANCE_CACHE) .or .defined(PLAYABLE_E1M2_OBLIQUE_OPT))
@PointOblique:
        bit     #6
        bne     @LoadPlane
        stx     z:w_node
        sta     z:w_plane
        WALK_LOAD_STATIC_OBLIQUE_AXES
        ldy     z:w_axis_a
        lda     a:w_result,y
        sta     z:w_cache_coord_a
        ldy     z:w_axis_b
        lda     a:w_result,y
        jsr     WalkObliqueDistanceCoordB
        bra     @PointSide
  .endif
@LoadPlane:
.endif
        stx     z:w_node
        sta     z:w_plane
        jsr     WalkLoadPlane
        ldy     #12
        jsr     WalkPlaneDistance
@PointSide:
        ldx     z:w_node
        lda     z:w_eval_high
        bmi     @Back
.if WALK_REGISTER_TRACE .and !(.defined(PLAYABLE_MAP_ID) .and .defined(WALK_TRACE_AXIS_X_END))
@Front:
.endif
        lda     f:WalkHullData+2,x
        tax
        jmp     WalkPointSolidVisit
@Back:
        lda     f:WalkHullData+4,x
        tax
        jmp     WalkPointSolidVisit
WalkPointSolidTerminal:
        cmp     #$fffe
        bne     WalkPointSolidOutside
WalkPointSolidInside:
.if !.defined(QC_BASIC_GAMEPLAY)
        stz     a:w_entrance_probe_owner
.endif
        sec
        rts
WalkPointSolidOutside:
.if !.defined(QC_BASIC_GAMEPLAY)
        stz     a:w_entrance_probe_owner
.endif
        clc
        rts

.ifdef PLAYABLE_E1M1_WALK_HALFSPACE
.pushseg
.segment "BSP_CPU_WALK_HALFSPACE_0"
.include "Data/PlayableWalkHalfspace.i"
WalkHalfspaceStorage0:
.assert WalkHalfspaceStorage0 = WALK_HALFSPACE_STORAGE_0, lderror, "Halfspace bank 0 moved"
.assert w_eval_high = w_eval + 2, error, "Halfspace lookup needs adjacent pointer words"
.include "quake/WalkImpactHalfspaceLookup.i"
.assert * - WalkHalfspaceStorage0 <= WALK_HALFSPACE_CODE_BYTES, error, "Halfspace lookup exceeds its reservation"
        .res WALK_HALFSPACE_CODE_BYTES - (* - WalkHalfspaceStorage0), $FF
WalkHalfspaceDirectory:
        .incbin "Data/PlayableWalkHalfspace0.bin"
.segment "BSP_CPU_WALK_HALFSPACE_1"
WalkHalfspaceStorage1:
.assert WalkHalfspaceStorage1 = WALK_HALFSPACE_STORAGE_1, lderror, "Halfspace bank 1 moved"
        .incbin "Data/PlayableWalkHalfspace1.bin"
.popseg
.endif

.ifdef PLAYABLE_E1M1_WALK_EMPTY_ATLAS
.pushseg
.segment "BSP_CPU_WALK_EMPTY_INDEX"
.include "Data/PlayableWalkEmpty.i"
.assert w_eval_high = w_eval + 2, error, "Empty point long pointer needs adjacent scratch words"
.include "quake/WalkEmptyPointLookup.i"
.assert * - WalkEmptyPointLookup <= WALK_EMPTY_CODE_BYTES, error, "Empty point lookup exceeds its ROM reservation"
        .res WALK_EMPTY_CODE_BYTES - (* - WalkEmptyPointLookup), $ff
WalkEmptyDirectory:
        .incbin "Data/PlayableWalkEmptyDirectory.bin"
.assert * - WalkEmptyDirectory = WALK_EMPTY_DIRECTORY_BYTES, error, "Empty point height index length changed"
.segment "BSP_CPU_WALK_EMPTY_0"
WalkEmptyRows0:
        .incbin "Data/PlayableWalkEmptyRows0.bin"
.assert WalkEmptyRows0 = $F40000, lderror, "Empty point rows moved from CPU bank F4"
.segment "BSP_CPU_WALK_EMPTY_1"
WalkEmptyRows1:
        .incbin "Data/PlayableWalkEmptyRows1.bin"
.assert WalkEmptyRows1 = $F30000, lderror, "Empty point rows moved from CPU bank F3"
.segment "BSP_CPU_WALK_EMPTY_2"
WalkEmptyRows2:
        .incbin "Data/PlayableWalkEmptyRows2.bin"
.assert WalkEmptyRows2 = $F20000, lderror, "Empty point rows moved from CPU bank F2"
.popseg
.endif
.endif

.ifdef WALK_TRACE_EXIT_GUARD
; A trace within one Y band can miss every exit hull on X alone. Crossing
; bands keeps the original traversal. Keep X and Y for the caller.
.macro WALK_X_BUCKET_POSSIBLE bounds, mask, shifts
        .local Possible, Inside, Outside
        lda     a:w_from+2
        eor     a:w_to+2
        and     #mask
        bne     Possible
        phx
        lda     a:w_from+2
        xba
        and     #(mask >> 8)
        .repeat shifts
        lsr
        .endrepeat
        tax
        lda     f:WalkHullData+bounds,x
        cmp     w_biased_from_fast
        bcc     Outside
        lda     f:WalkHullData+bounds+2,x
        cmp     w_biased_to_fast
        beq     Inside
        bcs     Outside
Inside:
        plx
Possible:
        sec
        rts
Outside:
        plx
        clc
        rts
.endmacro

WalkExitBucketPossible:
  .ifdef POINT_SHOT
        WALK_X_BUCKET_POSSIBLE WALK_TRACE_EXIT_BOUNDS, WALK_TRACE_EXIT_BUCKET_MASK, 0
  .else
        WALK_X_BUCKET_POSSIBLE WALK_TRACE_EXIT_BOUNDS, WALK_TRACE_EXIT_BUCKET_MASK, 1
  .endif

  .ifdef WALK_TRACE_SECRET_BOUNDS
WalkSecretBucketPossible:
    .ifdef POINT_SHOT
        WALK_X_BUCKET_POSSIBLE WALK_TRACE_SECRET_BOUNDS, $F800, 1
    .else
        WALK_X_BUCKET_POSSIBLE WALK_TRACE_SECRET_BOUNDS, $F000, 2
    .endif
  .endif
.delmacro WALK_X_BUCKET_POSSIBLE
.endif

.if .defined(PLAYABLE_FX3_MOVER_TAIL) .and !.defined(POINT_SHOT)
WalkFx3ExitBucket:
        jsr     WalkExitBucketPossible
        rtl
WalkFx3SecretBucket:
        jsr     WalkSecretBucketPossible
        rtl
.endif
