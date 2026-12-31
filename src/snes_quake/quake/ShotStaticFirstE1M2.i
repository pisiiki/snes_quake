; Static-first point trace with independent O(M) all-poses AABB-culled movers.
; Eliminates O(M * 2^K) exponential mover-chain splitting while keeping exact
; Q12 fraction ordering and tie-breaking (mover wins ties on <= against static;
; earlier mover wins ties on < against later movers).
.if !WALK_E1M2_SHOT_STATIC_FIRST
.pushseg
.segment "BSP_CPU_QUAKEC_AI_BLOCKS"
.endif
.macro SHOT_SF_JUMP target
  .if WALK_E1M2_SHOT_STATIC_FIRST
        jmp     target
  .else
        jml     target
  .endif
.endmacro
.if WALK_E1M2_SHOT_STATIC_FIRST
@TestTail:
        lda     a:w_sf_phase
        beq     @StaticSawEmpty
@MoverGroupGate:
        lda     f:WalkHullData,x
        jmp     @LoadMover
@StaticSawEmpty:
        lda     #1
        sta     a:w_sf_saw_empty
        ldy     z:w_limit
        jmp     @Empty
.else
@CertifiedMoverTail:
        iny
        lda     a:w_secret_tail_state
        bit     #2
        bne     :+
        lda     #1
        sta     a:w_sf_saw_empty
:       SHOT_SF_JUMP @Empty
.endif
@StaticOrMoverImpact:
        lda     a:w_sf_phase
        bne     @MoverHit
        lda     a:w_sf_saw_empty
        bne     @StaticHitWithMovers
@ImmediateImpact:
        SHOT_SF_JUMP WalkTraceImpact
@StaticHitWithMovers:
.if WALK_E1M2_SHOT_STATIC_FIRST
        ; Sight callers need only a blocked ray. The world already hit.
        lda     a:w_sf_sight_bool
        cmp     #$55aa
        beq     @ImmediateImpact
.endif
        lda     z:w_lo
        sta     a:w_sf_best_lo
        lda     a:w_enter
        sta     a:w_sf_best_enter
        lda     z:w_node
        sta     a:w_sf_best_node
        bra     @StartMoverPhase
@MoverHit:
        lda     a:w_sf_best_is_mov
        beq     @CheckStaticTie
        lda     z:w_lo
        cmp     a:w_sf_best_lo
        bcs     @NextMover
        bra     @AcceptMover
@CheckStaticTie:
        lda     z:w_lo
        cmp     a:w_sf_best_lo
        beq     @AcceptMover
        bcs     @NextMover
@AcceptMover:
        sta     a:w_sf_best_lo
        lda     a:w_enter
        sta     a:w_sf_best_enter
        lda     z:w_node
        sta     a:w_sf_best_node
        lda     #1
        sta     a:w_sf_best_is_mov
        lda     a:w_sf_best_lo
        beq     @FinishMoverPhase
        bra     @NextMover
@StaticOrMoverEmpty:
        lda     a:w_sf_phase
        bne     @NextMover
        lda     a:w_sf_saw_empty
        bne     @StartMoverPhase
        SHOT_SF_JUMP @ActualClear
@StartMoverPhase:
        jsl     ::ShotStaticFirstPrepareClip
.if WALK_E1M2_SHOT_STATIC_FIRST
        inc     a:w_sf_phase           ; Entered only from the static phase.
.else
        lda     #1
        sta     a:w_sf_phase
.endif
@NextMover:
        jsl     ::ShotStaticFirstNextMover
        bcc     @FinishMoverPhase
        stz     z:w_sp
        stz     z:w_lo
.if WALK_Z_CUTS
        pha
        lda     z:w_z_cuts
        sta     z:w_z_high
        lda     a:w_sf_best_lo
        sta     z:w_hi
        xba
        and     #$001e
        tax
        lda     z:w_z_cuts+2,x
        sec
        sbc     z:w_z_padding
        sta     z:w_z_low
        pla
.else
        ldx     a:w_sf_best_lo
        stx     z:w_hi
.endif
        ldx     #WALK_NO_PLANE
        stx     a:w_enter
        ldy     #WALK_MAX_NODES_PER_TRACE
        SHOT_SF_JUMP @Visit
@FinishMoverPhase:
        lda     a:w_sf_best_node
        cmp     #$ffff
        bne     :+
        SHOT_SF_JUMP @ActualClear
:       sta     z:w_node
        lda     a:w_sf_best_lo
        sta     z:w_lo
        lda     a:w_sf_best_enter
        sta     a:w_enter
        SHOT_SF_JUMP WalkTraceImpact
.delmacro SHOT_SF_JUMP
.if !WALK_E1M2_SHOT_STATIC_FIRST
.popseg
.endif
