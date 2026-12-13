.if .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and !.defined(POINT_SHOT)
; Q4 walk sweeps rarely repeat exact 6-word endpoints during active movement
; (~1.9% hit rate), while filling shared point_trace_cache evicts point-hull
; sight rows. Run WalkTrace directly without probing or polluting the cache.
WalkTraceUncached:
.endif
