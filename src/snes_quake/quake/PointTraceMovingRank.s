; Refresh derived thresholds after loading a map or invalidating point traces.
.assert PLAYABLE_SHOT_MOVING_RANK_BYTES .mod 4 = 0, error, "Invalid point rank row size"
SHOT_MOVING_RANK_BYTES = PLAYABLE_SHOT_MOVING_RANK_BYTES / 2
.assert SHOT_MOVING_RANK_BYTES <= POINT_MOVING_RANK_BYTES, error, "Point rank table exceeds WRAM"
WALK_MOVING_RANKS = .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_WALK_MOVING_RANK_BYTES)

.pushseg
.if WALK_MOVING_RANKS
.assert PLAYABLE_WALK_MOVING_RANK_BYTES .mod 2 = 0, error, "Invalid walk rank row size"
.assert PLAYABLE_WALK_MOVING_RANK_BYTES <= 128, error, "Walk rank table exceeds its WRAM window"
.segment "PLAYABLE_STREAM_CACHE"
WalkMovingRanks: .res PLAYABLE_WALK_MOVING_RANK_BYTES
.endif
.segment "BSP_CPU_WALK_RUN"
ShotRefreshMovingRanks:
        RW_assume a16i16
        phx
        phy
        ldx     #0
@Next:
        lda     f:ShotMovingRankRows,x
        tay
        lda     a:.loword(qc_sd_offsets),y
        cmp     #$8000
        ror                             ; The original point loader rounds Q4 down.
        clc
        adc     f:ShotMovingRankRows+SHOT_MOVING_RANK_BYTES,x
        eor     #$7fff                  ; Match the reverse-biased endpoint order.
        sta     a:point_moving_ranks,x
        inx
        inx
        cpx     #SHOT_MOVING_RANK_BYTES
        bcc     @Next
.if WALK_MOVING_RANKS
        jml     WalkRefreshMovingRanks
.else
        ply
        plx
        rtl
.endif

ShotMovingRankRows:
        .incbin "Data/PlayableShotMovingRanks.bin"
.assert *-ShotMovingRankRows = PLAYABLE_SHOT_MOVING_RANK_BYTES, error, "Point rank ROM extent changed"
.if WALK_MOVING_RANKS
.segment "CODE"
WalkRefreshMovingRanks:
        ldx     #0
@Next:
        lda     f:WalkMovingRankRows,x
        phx
        tax
        lda     f:WalkHullData+PLAYABLE_WALK_HULL_PLANES,x
        tay
        lda     a:.loword(qc_sd_offsets),y
        clc
        adc     f:WalkHullData+PLAYABLE_WALK_HULL_PLANES+4,x
        plx
        eor     #$7fff
        sta     f:WalkMovingRanks,x
        inx
        inx
        cpx     #PLAYABLE_WALK_MOVING_RANK_BYTES
        bcc     @Next
        ply
        plx
        rtl

WalkMovingRankRows:
        .incbin "Data/PlayableWalkMovingRanks.bin"
.assert *-WalkMovingRankRows = PLAYABLE_WALK_MOVING_RANK_BYTES, error, "Walk rank ROM extent changed"
.endif
.popseg
