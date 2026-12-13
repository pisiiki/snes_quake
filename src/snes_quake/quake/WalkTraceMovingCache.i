.if .defined(POINT_SHOT) .and .defined(PLAYABLE_LARGE_DISTANCE_CACHE)
        ; These translated axial thresholds are valid until a mover changes.
        lda     z:w_plane
    .ifndef PLAYABLE_E1M1_MOVING_PLANE_ADD
        asl
    .endif
        ; E1M1 plane records already have the eight-byte cache slot stride.
        and     #(POINT_MOVING_CACHE_BYTES-8)
        tax
        lda     a:point_moving_cache,x
        cmp     z:w_plane
        bne     @MovingMiss
        ldy     a:point_moving_cache+2,x
        lda     a:point_moving_cache+4,x
        bra     @MovingRank
@MovingMiss:
        phx
    .if WALK_FAST_EXIT_AXIAL
        jsr     WalkLoadMovingAxial
    .else
        jsr     WalkLoadPlane
    .endif
        plx
        lda     z:w_plane
        sta     a:point_moving_cache,x
        ldy     z:w_axis_a
        tya
        sta     a:point_moving_cache+2,x
        lda     z:w_dist
        eor     #$7fff
        sta     a:point_moving_cache+4,x
@MovingRank:
.elseif (!.defined(POINT_SHOT)) .and .defined(PLAYABLE_E1M1_WIDE_Q3) .and .defined(PLAYABLE_LARGE_DISTANCE_CACHE)
        ; Share point_moving_cache with ShotHull using odd plane tags (w_plane+1).
        ; WalkHull planes are 8-byte aligned (even), and empty slots are 0.
        lda     z:w_plane
        and     #(POINT_MOVING_CACHE_BYTES-8)
        tax
        lda     a:point_moving_cache,x
        dec
        cmp     z:w_plane
        bne     @WalkMovingMiss
        ldy     a:point_moving_cache+2,x
        lda     a:point_moving_cache+4,x
        bra     @WalkMovingRank
@WalkMovingMiss:
        phx
        jsr     WalkLoadMovingAxial
        plx
        lda     z:w_plane
        inc
        sta     a:point_moving_cache,x
        ldy     z:w_axis_a
        tya
        sta     a:point_moving_cache+2,x
        lda     z:w_dist
        eor     #$7fff
        sta     a:point_moving_cache+4,x
@WalkMovingRank:
.else
  .if WALK_FAST_EXIT_AXIAL
        jsr     WalkLoadMovingAxial
  .else
        jsr     WalkLoadPlane
  .endif
        ldy     z:w_axis_a
        lda     z:w_dist
        eor     #$7fff
.endif
