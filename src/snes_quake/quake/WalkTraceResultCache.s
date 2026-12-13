; Dirty-flag and invalidation helpers for the shared point_trace_cache.
.pushseg
.segment "BSP_CPU_WALK_RESUME"
.assert .defined(WALK_EXPLOBOX_ROOT), error, "Q4 cache key needs the explobox selector"
.assert !.defined(WALK_IMPACT_CACHE_BYTES), error, "Q4 cache replaces the basic impact path"

.ifdef PLAYABLE_E1M1_WIDE_Q3
.segment "BSP_CPU_POINT_RANKED_SPLIT"
.endif
MarkTraceResultCacheDirty:
        php
        pha
        lda     #1
        sta     a:qc_exit_collision_dirty
        pla
        plp
        rtl
.popseg

.pushseg
.segment "CODE"
InvalidateTraceResultCache:
        .include "quake/TraceResultCacheValidate.i"
        rtl
.popseg
