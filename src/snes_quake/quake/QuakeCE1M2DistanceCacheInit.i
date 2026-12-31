; Clear the E1M2 LORAM oblique plane distance caches on map load/restart.
; Entry: A = 0 from the preceding point-fraction cache clear.
        ldx     #POINT_DISTANCE_CACHE_BYTES-2
@ClearShotDistance:
        sta     f:shotgun_distance_cache,x
        dex
        dex
        bpl     @ClearShotDistance
        ldx     #WALK_DISTANCE_CACHE_BYTES-2
@ClearWalkDistance:
        sta     f:w_distance_cache,x
        dex
        dex
        bpl     @ClearWalkDistance
