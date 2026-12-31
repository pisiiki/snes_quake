; The authored records have an eight-byte stride. The near child is at
; node+2 when the low tag is zero, or node+4 when it is two. The exact
; quotient classification can then read only the required child and plane.
.assert ::PLAYABLE_SHOT_HULL_PLANES .mod 8 = 0, error, "Deferred point children require aligned packed records"
; Translated axial records precede the static axes in E1M2 and follow
; them in E1M1. The low tag in X must also offset the boundary.
.macro POINT_BRANCH_TRANSLATED target, tag
  .if WALK_DEFER_E1M2
        cpx     #(WALK_TRACE_E1M2_COLD_END + tag)
        bcc     target
  .else
        cpx     #(::PLAYABLE_SHOT_HULL_STATIC_Y_END + tag)
        bcs     target
  .endif
.endmacro

@ClassifyFraction:
        cmp     z:w_lo
        bcc     @PackedFarOnly
        beq     @PackedFarBoundary
        cmp     z:w_hi
        beq     @PackedPush
        bcc     @PackedPush
@PackedNearOnly:
        tyx
        lda     f:WalkHullData+2,x
        ldy     z:w_limit
        jmp     @Visit
.if WALK_PACKED_POINT_CACHE .and .defined(PLAYABLE_MAP_ID) .and (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) .or WALK_DEFER_E1M2)
@PackedPointFractionMiss:
        jsr     WalkFractionSmallCachedMiss
        bra     @ClassifyFraction
.endif
@PackedFarBoundary:
        jsr     @LoadPackedImpactPlane
        sta     a:w_enter
@PackedFarOnly:
        tya
        eor     #2
        tax
        lda     f:WalkHullData+2,x
        ldy     z:w_limit
        jmp     @Visit
@PackedPush:
        sta     z:w_mid
.if WALK_DEFER_E1M2
        QC_YIELD_COORDINATE_STREAM
        lda     z:w_mid
.endif
.if WALK_Z_CUTS
        ; The packed push needs only the new lower Z bound. CPY resets carry.
        xba
        and     #$001e
        tax
        lda     z:w_z_cuts+2,x
        sec
        sbc     z:w_z_padding
        sta     z:w_z_low
.endif
        tyx
        ldy     z:w_sp
        cpy     #(WALK_HULL_STACK_ENTRIES - 4 * WALK_SHOT_STATIC_FIRST) * 8
.ifdef PLAYABLE_MAP_ID
        bcs     @PackedPushOverflow
.else
        bcs     @PushOverflow
.endif
        lda     z:w_hi
        sta     a:w_stack+4,y
        lda     z:w_mid
        sta     a:w_stack+2,y
        sta     z:w_hi
        tya
        adc     #8                   ; bcs above not taken guarantees C = 0.
        sta     z:w_sp
        txa
        bit     #2
        bne     @PackedPushBack
        lda     f:WalkHullData+4,x
        sta     a:w_stack,y
        POINT_BRANCH_TRANSLATED @PackedPushFrontTrans, 0
        lda     f:WalkHullData,x
        bra     @PackedPushFinish
@PackedPushFrontTrans:
        lda     f:WalkHullData+6,x
        bra     @PackedPushFinish
@PackedPushBack:
        lda     f:WalkHullData,x
        sta     a:w_stack,y
        POINT_BRANCH_TRANSLATED @PackedPushBackTrans, 2
        lda     f:WalkHullData-2,x
        bra     @PackedPushBackInc
@PackedPushBackTrans:
        lda     f:WalkHullData+4,x
@PackedPushBackInc:
        inc
@PackedPushFinish:
        sta     a:w_stack+6,y
        lda     f:WalkHullData+2,x
        ldy     z:w_limit
        jmp     @Visit
.ifdef PLAYABLE_MAP_ID
@PackedPushOverflow:
        jmp     @PushOverflow
.endif

@LoadPackedImpactPlane:
        tya
        bit     #2
        bne     @LoadPackedBackImpactPlane
        tax
        POINT_BRANCH_TRANSLATED @LoadTranslatedImpactPlane, 0
        lda     f:WalkHullData,x
        bra     @StoreImpactPlane
@LoadTranslatedImpactPlane:
        lda     f:WalkHullData+6,x
@StoreImpactPlane:
        sta     z:w_plane
        rts
@LoadPackedBackImpactPlane:
        ; The index includes the two-byte back-child tag. Offset both
        ; the static range boundary and the ROM reads by that tag.
        tax
        POINT_BRANCH_TRANSLATED @LoadTranslatedBackImpactPlane, 2
        lda     f:WalkHullData-2,x
        bra     @OrientBackImpactPlane
@LoadTranslatedBackImpactPlane:
        lda     f:WalkHullData+4,x
@OrientBackImpactPlane:
        inc
        sta     z:w_plane
        rts
