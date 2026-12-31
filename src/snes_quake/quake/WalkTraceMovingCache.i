.ifdef PLAYABLE_E1M1_WALK_RESUME_BYTES
        ; Each hull has 32 non-aliasing threshold words. The tag is $C000
        ; plus the byte offset. Zero always misses, even for a real zero.
        .assert POINT_MOVING_CACHE_BYTES = 128, error, "Moving cache size changed"
        .assert point_moving_cache >= $c000, lderror, "Moving cache below tag base"
  .ifdef POINT_SHOT
        .assert WALK_LATE_PACKED_PLANE, error, "Point split requires late plane recovery"
@moving_base = point_moving_cache + 64 - $c000
  .else
@moving_base = point_moving_cache - $c000
  .endif
        tay
        lda     a:@moving_base,y
        beq     @MovingMiss
        ldx     #4
        cpy     #$c028
        bcc     @MovingRank
        ldx     #0
        cpy     #$c034
        bcc     @MovingRank
        ldx     #2
@MovingRank:
        cmp     z:w_biased_from_dp,x
        bcs     :+
        jmp     @Back
:       cmp     z:w_biased_to_dp,x
        bcc     :+
        jmp     @Front
:       txy
        ldx     z:w_node
  .ifndef POINT_SHOT
        sta     z:w_d0
        lda     f:WalkHullData+6,x
        sta     z:w_plane
  .endif
        jmp     @PackedAxialSplit
@MovingMiss:
        phy
        lda     f:WalkHullData+6,x
        sta     z:w_plane
        jsr     WalkLoadMovingAxial
        ply
        ldx     z:w_axis_a
        lda     z:w_dist
        eor     #$7fff
        sta     a:@moving_base,y
        bra     @MovingRank
.elseif .defined(POINT_SHOT) .and .defined(PLAYABLE_LARGE_DISTANCE_CACHE)
        ; These translated axial thresholds are valid until a mover changes.
        ; Callers enter @Moving with A = z:w_plane.
  .if .defined(PLAYABLE_E1M1_TRACE_LAYOUT)
    .ifndef PLAYABLE_E1M1_MOVING_PLANE_ADD
        asl
    .endif
        ; E1M1 plane records already have the eight-byte cache slot stride.
        and     #(POINT_MOVING_CACHE_BYTES-8)
        tay
        lda     a:point_moving_cache,y
        cmp     z:w_plane
        bne     @MovingMiss
        ldx     a:point_moving_cache+2,y
        lda     a:point_moving_cache+4,y
@MovingRank:
        cmp     z:w_biased_from_dp,x
        bcs     :+
        jmp     @Back
:       cmp     z:w_biased_to_dp,x
        bcc     :+
        jmp     @Front
:       txy
    .if !WALK_LATE_PACKED_PLANE
        sta     z:w_d0
    .endif
        ldx     z:w_node
        jmp     @PackedAxialSplit
@MovingMiss:
        phy
    .if WALK_FAST_EXIT_AXIAL
        jsr     WalkLoadMovingAxial
    .else
        jsr     WalkLoadPlane
    .endif
        ply
        lda     z:w_plane
        sta     a:point_moving_cache,y
        ldx     z:w_axis_a
        txa
        sta     a:point_moving_cache+2,y
        lda     z:w_dist
        eor     #$7fff
        sta     a:point_moving_cache+4,y
        bra     @MovingRank
  .else
    .ifndef PLAYABLE_E1M1_MOVING_PLANE_ADD
        asl
    .endif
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
  .endif
.elseif (!.defined(POINT_SHOT)) .and .defined(PLAYABLE_E1M1_WIDE_Q3) .and .defined(PLAYABLE_LARGE_DISTANCE_CACHE)
        ; Share point_moving_cache with ShotHull using odd plane tags (w_plane+1).
        ; WalkHull planes are 8-byte aligned (even), and empty slots are 0.
        ; Callers enter @Moving with A = z:w_plane.
  .if .defined(PLAYABLE_E1M1_TRACE_LAYOUT)
        and     #(POINT_MOVING_CACHE_BYTES-8)
        tay
        lda     a:point_moving_cache,y
        dec
        cmp     z:w_plane
        bne     @WalkMovingMiss
        ldx     a:point_moving_cache+2,y
        lda     a:point_moving_cache+4,y
@WalkMovingRank:
        cmp     z:w_biased_from_dp,x
        bcs     :+
        jmp     @Back
:       cmp     z:w_biased_to_dp,x
        bcc     :+
        jmp     @Front
:       txy
    .if !WALK_LATE_PACKED_PLANE
        sta     z:w_d0
    .endif
        ldx     z:w_node
        jmp     @PackedAxialSplit
@WalkMovingMiss:
        phy
        jsr     WalkLoadMovingAxial
        ply
        lda     z:w_plane
        inc
        sta     a:point_moving_cache,y
        ldx     z:w_axis_a
        txa
        sta     a:point_moving_cache+2,y
        lda     z:w_dist
        eor     #$7fff
        sta     a:point_moving_cache+4,y
        bra     @WalkMovingRank
  .else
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
  .endif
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
