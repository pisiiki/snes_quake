; The authored records have an eight-byte stride. The near child is at
; node+2 when the low tag is zero, or node+4 when it is two. The exact
; quotient classification can then read only the required child and plane.
.assert ::PLAYABLE_SHOT_HULL_PLANES .mod 8 = 0, error, "Deferred point children require aligned packed records"
@ClassifyFraction:
        cmp     z:w_lo
        bcc     @PackedFarOnly
        beq     @PackedFarBoundary
        cmp     z:w_hi
        beq     @PackedPush
        bcs     @PackedNearOnly
@PackedPush:
        sta     z:w_mid
        tyx
        ldy     z:w_sp
        cpy     #WALK_HULL_STACK_ENTRIES*8
.ifdef PLAYABLE_MAP_ID
        bcs     @PackedPushOverflow
.else
        bcs     @PushOverflow
.endif
        lda     z:w_hi
        sta     a:w_stack+4,y
        lda     z:w_mid
        sta     a:w_stack+2,y
.if WALK_Z_CUTS
        jsr     @SetZHigh
.else
        sta     z:w_hi
.endif
        tya
        adc     #8                   ; bcs above not taken guarantees C = 0.
        sta     z:w_sp
        txa
        bit     #2
        bne     @PackedPushBack
        lda     f:WalkHullData+4,x
        sta     a:w_stack,y
        cpx     #::PLAYABLE_SHOT_HULL_STATIC_Y_END
        bcs     @PackedPushFrontTrans
        lda     f:WalkHullData,x
        bra     @PackedPushFinish
@PackedPushFrontTrans:
        lda     f:WalkHullData+6,x
        bra     @PackedPushFinish
@PackedPushBack:
        lda     f:WalkHullData,x
        sta     a:w_stack,y
        cpx     #(::PLAYABLE_SHOT_HULL_STATIC_Y_END + 2)
        bcs     @PackedPushBackTrans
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
.if WALK_PACKED_POINT_CACHE .and .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and .defined(PLAYABLE_MAP_ID)
@PackedPointFractionMiss:
        jsr     WalkFractionSmallCachedMiss
        bra     @ClassifyFraction
.endif
@PackedNearOnly:
        tyx
        lda     f:WalkHullData+2,x
        ldy     z:w_limit
        jmp     @Visit
.ifdef PLAYABLE_MAP_ID
@PackedPushOverflow:
        jmp     @PushOverflow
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

@LoadPackedImpactPlane:
        tya
        bit     #2
        bne     @LoadPackedBackImpactPlane
        tax
        cpx     #::PLAYABLE_SHOT_HULL_STATIC_Y_END
        bcs     @LoadTranslatedImpactPlane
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
        cpx     #(::PLAYABLE_SHOT_HULL_STATIC_Y_END + 2)
        bcs     @LoadTranslatedBackImpactPlane
        lda     f:WalkHullData-2,x
        bra     @OrientBackImpactPlane
@LoadTranslatedBackImpactPlane:
        lda     f:WalkHullData+4,x
@OrientBackImpactPlane:
        inc
        sta     z:w_plane
        rts
