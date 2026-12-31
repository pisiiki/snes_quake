.ifdef WALK_TRACE_SECRET_BOUNDS
.assert WALK_HULL_STACK_ENTRIES > WALK_TRACE_SECRET_STACK, error, "Secret tail exceeds trace stack capacity"
  .ifdef WALK_TRACE_MOVER_TAIL_GUARD
        .assert ::PLAYABLE_SHOT_TAIL_STACK_ENTRIES < WALK_HULL_STACK_ENTRIES, error, "Point mover tail exceeds trace stack"
        .assert ::PLAYABLE_SHOT_TAIL_FIRST_DEBT < WALK_MAX_NODES_PER_TRACE, error, "Point mover tail exceeds visit budget"
; Keep the existing bucket reader in the VM bank. Its carry result and the
; resident trace continuations cross banks through long calls and jumps.
@SecretBucketFar:
        jsr     ::ShotHull::WalkSecretBucketPossible
        rtl
.pushseg
.segment "BSP_CPU_WALK_RUN"
; The generated cell admits only vertical rays whose entire mover tail is
; empty. Keep the current outer interval and stack intact. The normal EMPTY
; path restores the next world interval exactly as the original tail does.
@CertifiedMoverTail:
        iny                            ; The new guard itself is synthetic.
        lda     a:w_secret_tail_state
        bmi     @MoverTailFallback
        bit     #2
    .if .defined(::PLAYABLE_SHOT_MOVER_PREFIX_BOXES)
        bne     :+
        jmp     @TryNonverticalMoverTail
:
    .else
        beq     @MoverTailFallback
    .endif
        lda     z:w_sp
        cmp     #(WALK_HULL_STACK_ENTRIES-::PLAYABLE_SHOT_TAIL_STACK_ENTRIES)*8+1
        bcs     @MoverTailFallback
        lda     a:w_secret_tail_state
        bit     #4
        bne     @MoverTailRepeat
        ora     #4
        sta     a:w_secret_tail_state
        tya
        sec
        sbc     #::PLAYABLE_SHOT_TAIL_FIRST_DEBT
        bra     @MoverTailCharge
@MoverTailRepeat:
        tya
        sec
        sbc     #::PLAYABLE_SHOT_TAIL_MORE_DEBT
@MoverTailCharge:
        bcc     @TailRetry
        beq     @TailRetry
        tay
        QC_YIELD_COORDINATE_STREAM
        lda     #$FFFF
        jml     @Visit
@MoverTailFallback:
        jml     @FastFront               ; The front pointer names the original first node.
  .endif

@TrySecretTail:
        lda     a:w_secret_tail_state
        bmi     @SecretTailUnproven
        lda     z:w_sp
        cmp     #(WALK_HULL_STACK_ENTRIES-WALK_TRACE_SECRET_STACK)*8+1
        bcs     @SecretTailUnproven
  .ifdef WALK_TRACE_MOVER_TAIL_GUARD
        jsl     @SecretBucketFar
  .elseif .defined(POINT_SHOT)
        jsr     ::ShotHull::WalkSecretBucketPossible
  .else
        jsr     WalkSecretBucketPossible
  .endif
        bcs     @SecretTailUnproven

        ; Reserve visits for omitted work and retain one ordinary EMPTY visit.
  .ifdef WALK_TRACE_MOVER_TAIL_GUARD
        lda     a:w_secret_tail_state
        bit     #1
        bne     @SecretTailRepeat
        ora     #1
        sta     a:w_secret_tail_state
        tya
        sec
        sbc     #WALK_TRACE_SECRET_FIRST
        bra     @SecretTailCharge
@SecretTailRepeat:
        tya
        sec
  .else
        tya
        sec
        ldx     a:w_secret_tail_state
        bne     @SecretTailRepeat
        inc     a:w_secret_tail_state
        sbc     #WALK_TRACE_SECRET_FIRST
        bra     @SecretTailCharge
@SecretTailRepeat:
  .endif
        sbc     #WALK_TRACE_SECRET_MORE
@SecretTailCharge:
        bcc     @TailRetry
        beq     @TailRetry
        tay
        lda     #$FFFF
  .ifdef WALK_TRACE_MOVER_TAIL_GUARD
        jml     @Visit
@SecretTailUnproven:
        jml     @FastBack
  .else
        jmp     @Visit
@SecretTailUnproven:
        jmp     @FastBack
  .endif

@TraceFaultCheck:
        lda     a:w_secret_tail_state
  .ifdef WALK_TRACE_MOVER_TAIL_GUARD
        bmi     @MoverTailFault
    .if .defined(::PLAYABLE_SHOT_MOVER_PREFIX_BOXES)
        bit     #$25                  ; Any certified skip can exhaust the conservative budget.
    .else
        bit     #5
    .endif
        beq     @MoverTailFault
  .else
        cmp     #1
        bne     WalkTraceFault
  .endif
@TailRetry:
        ; A conservative charge can reach the cap early. Retry once before
        ; publishing the hit or consuming any fault counter.
        lda     #$FFFF
        sta     a:w_secret_tail_state
  .ifdef WALK_TRACE_MOVER_TAIL_GUARD
        jml     @TraceInit
@MoverTailFault:
        jml     WalkTraceFault
    .if .defined(::PLAYABLE_SHOT_MOVER_PREFIX_BOXES)
        .include "quake/WalkTraceNonverticalTail.i"
    .endif
.popseg
  .else
        jmp     @TraceInit
  .endif
.endif

.if .defined(PLAYABLE_FX3_MOVER_TAIL) .and !.defined(POINT_SHOT)
.pushseg
.segment "BSP_CPU_FX3_MOVER_TAIL"
:       ; Segment origin for the fixed-size reservation in CollisionFx3MoverTail.
@TryFx3MoverTail:
        cpx     #PLAYABLE_WALK_HULL_MOVER_TAIL_ROOT
.if .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_WALK_MOVING_RANK_BYTES)
        bne     @TailCached
.else
        bne     @MoverTailCpu
.endif
        jsl     WalkTryFx3MoverTail
        bcc     @ReloadMoverTag
        bpl     @Fx3ResumePop
        jml     @Leaf                  ; A/X hold the native EMPTY or SOLID head.
@Fx3ResumePop:
        lda     z:w_sp                 ; Pop owns the pending row and next visit debit.
        jml     @Pop
@ReloadMoverTag:
        lda     f:WalkHullData,x        ; The FX3 probe may have clobbered A.
@MoverTailCpu:
        sty     z:w_limit
        stx     z:w_node
        jml     @Moving
.if .defined(PLAYABLE_E1M1_WALK_RESUME_BYTES) .and .defined(PLAYABLE_WALK_MOVING_RANK_BYTES)
        ; Non-root tags use the same live thresholds as WalkTraceMovingCache.
        ; Keep the visit budget in Y on hits. Misses and straddling segments
        ; take the original path for threshold generation or plane recovery.
@TailCached:
        stx     z:w_node
        tax
        lda     a:point_moving_cache-$c000,x
        beq     @TailSlow
        cpx     #$c028
        bcc     @TailZ
        cpx     #$c034
        bcc     @TailX
.macro WALK_TAIL_CACHED_SIDE axis
        cmp     z:w_biased_to_dp+axis
        bcs     @TailFront
        cmp     z:w_biased_from_dp+axis
        bcc     @TailBack
        bra     @TailSlow
.endmacro
        WALK_TAIL_CACHED_SIDE 2
@TailX: WALK_TAIL_CACHED_SIDE 0
@TailZ: WALK_TAIL_CACHED_SIDE 4
.delmacro WALK_TAIL_CACHED_SIDE
@TailFront:
        ldx     z:w_node
        jml     @FastFront
@TailBack:
        ldx     z:w_node
        jml     @FastBack
@TailSlow:
        txa
        ldx     z:w_node
        bra     @MoverTailCpu
.endif
.if .defined(PLAYABLE_E1M1_WIDE_Q3)
::WalkWideSplitReturn = @WalkWideSplit
.endif
WalkFx3MoverCpuSegmentStart = :-
.popseg
.endif
