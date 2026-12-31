.if .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and !.defined(POINT_SHOT)
; Q4 walk sweeps rarely repeat exact 6-word endpoints during active movement
; (~1.9% hit rate), while filling shared point_trace_cache evicts point-hull
; sight rows. Run WalkTrace directly without probing or polluting the cache.
WalkTraceUncached:
.endif
.if .defined(POINT_SHOT) .and .defined(PLAYABLE_POINT_SIGHT_CACHE)
.assert !.defined(PLAYABLE_LARGE_DISTANCE_CACHE), error, "Sight cache expects the uncached point trace entry"
WalkSightTraceBody:
.endif
.if .defined(POINT_SHOT) .and .defined(PLAYABLE_LARGE_DISTANCE_CACHE)
        jmp     WalkPointTraceCached
WalkTraceUncached:
.endif

.if .defined(POINT_SHOT) .and .defined(SHOT_ACTOR_LIMIT)
  .if (.defined(PLAYABLE_LARGE_DISTANCE_CACHE) .or .defined(::PLAYABLE_E1M2_SHOT_STATIC_FIRST)) .and WALK_CACHE_AXIAL_SPLIT .and .defined(PLAYABLE_MAP_ID) .and .defined(::WALK_BIAS_DP)
        lda     a:qcg+20                ; Never two-stage MOVE_NOMONSTERS sight traces.
        bne     @FullRay
        lda     a:w_from                ; Ground/foot probes have no horizontal travel.
        cmp     a:w_to
        bne     @TryShort
        lda     a:w_from+2
        cmp     a:w_to+2
        beq     @FullRay
@TryShort:
        jsl     ShotPrepareShortStage
        bcc     @FullRay
@ShortLoop:
        jsr     WalkTraceToActor
        bcs     @ShortHit
        jsl     ShotAdvanceShortStage
        bcs     @ShortLoop
        bra     @FullRay
@ShortHit:
        rts
@FullRay:
  .endif
        ; Preserve the original endpoints for every split and retry. A hit
        ; from GruntTraceActor already has its Q12 entry time in w_safe_t.
        lda     #WALK_T_ONE
        sta     a:w_safe_t
WalkTraceToActor:
  .ifdef ::E1M2_ACTOR_ROOM_COUNT
        ; An unbounded sight line can use the same clear-room proof as
        ; an actor hit. Never overwrite an earlier actor intersection.
        ; Ground probes have no X travel. Let the usual trace handle them.
        lda     a:w_from
        cmp     a:w_to
        beq     :+
        lda     a:w_safe_t
        cmp     #WALK_T_ONE
        bne     :+
        .repeat 3, I
        lda     a:w_to+2*I
        sta     a:w_result+2*I
        .endrepeat
        jsl     ::TryE1M2ActorRoom
        bcc     :+
        lda     #$ffff
        sta     z:w_node
        lda     #WALK_T_ONE
        sta     z:w_lo
.if WALK_E1M2_SHOT_STATIC_FIRST
        jmp     @ActualClear
.else
        jmp     @Clear
.endif
:
  .endif
  .ifdef ::E1M1_ACTOR_ROOM_COUNT
        lda     a:w_safe_t
        cmp     #WALK_T_ONE
        bcc     @E1M1BoundedRoom
        lda     a:w_from
        cmp     a:w_to
        beq     @E1M1RoomMiss
.if .defined(PLAYABLE_MAP_ID) .and .defined(::E1M1_SIGHT_EAST_REF)
        jsr     TryE1M1SightContact
        bcc     :+
        rts
:
.endif
        .repeat 3, I
        lda     a:w_to+2*I
        sta     a:w_result+2*I
        .endrepeat
        jsl     TryE1M1ActorRoom
        bcc     @E1M1RoomMiss
        lda     #$ffff
        sta     z:w_node
        lda     #WALK_T_ONE
        sta     z:w_lo
.if WALK_SHOT_STATIC_FIRST
        jmp     @ActualClear
.else
        jmp     @Clear
.endif
@E1M1BoundedRoom:
        jsl     TryE1M1ActorRoom
        bcc     @E1M1RoomMiss
.if WALK_SHOT_STATIC_FIRST
        jmp     @ActualClear
.else
        jmp     @Clear
.endif
@E1M1RoomMiss:
  .endif
.endif
