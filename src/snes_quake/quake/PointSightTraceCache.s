; Cache full world traces only. The caller still clips actors and publishes
; QuakeC trace globals. Moving collision planes invalidate every row.
WalkSightTrace:
        lda     a:qcg+20
        cmp     #64                     ; MOVE_NOMONSTERS in QuakeC Q6.
.ifdef SHOT_ACTOR_LIMIT
        bne     @PlayerRay
.else
        bne     @Uncached
.endif
        lda     a:qcg+QC_GLOBAL_SELF
        sec
        sbc     #QC_GRUNT
        cmp     #(QC_GRUNT_COUNT*QC_ENTITY_STRIDE)
        bcs     @Uncached
        bit     #(QC_ENTITY_STRIDE-1)
        beq     @Lookup
@Uncached:
        jmp     WalkTrace
.ifdef SHOT_ACTOR_LIMIT
@PlayerRay:
        cmp     #0
        bne     @Uncached
        lda     a:qcg+QC_GLOBAL_SELF
        cmp     #QC_ENTITY_STRIDE
        bne     @Uncached
        ; Quantized spread can send several pellets along the same ray.
        ; Mix high endpoint bytes into a monster row index. All six words
        ; must still match. Actor-limited sweeps bypass this entry entirely.
        .assert QC_GRUNT_COUNT >= 32, error, "Player traces require 32 shared sight rows"
        lda     a:w_to+4
        asl
        eor     a:w_to
        asl
        asl
        eor     a:w_to+2
        asl                             ; Scale the five-bit index like an edict.
        and     #(31 * QC_ENTITY_STRIDE)
.endif
@Lookup:
        .repeat 4
        lsr
        .endrepeat
        tax
        QC_YIELD_COORDINATE_STREAM
        lda     f:SightTraceCache,x
        beq     @Miss
        .repeat 6, word
        lda     a:w_from+2*word
        cmp     f:SightTraceCache+2+2*word,x
        bne     @Miss
        .endrepeat
        .repeat 6, word
        lda     f:SightTraceCache+14+2*word,x
        sta     a:w_result+2*word
        .endrepeat
        lda     f:SightTraceCache+26,x
        sta     z:w_lo
        lda     f:SightTraceCache+28,x
        sta     z:w_node
        lda     f:SightTraceCache,x
        cmp     #2                      ; 1 = clear, 2 = impact.
        rts
@Miss:
.if .defined(::PLAYABLE_E1M2_SHOT_STATIC_FIRST) .and .defined(POINT_SHOT)
WalkSightMissStart:
        phx
        lda     a:.loword(shotgun_trace_fault)
        pha
        stz     a:w_sf_sight_bool
        lda     a:qcg+20
        cmp     #64
        bne     @DoTrace
        lda     #$55aa
        sta     a:w_sf_sight_bool
        ; A blocked sight ray in the upper gallery can end at its floor
        ; without walking either the empty prefix or the mover chain.
        ; Use the normal Q12 divider and impact interpolation.
        jsl     WalkSightGallery
        bcc     @DoTrace
        sta     a:w_enter
        lda     z:w_fraction
        sta     z:w_lo
        lda     #$fffe
        sta     z:w_node
        jsr     WalkTraceImpact
        bra     @AfterTrace
@DoTrace:
        jsr     WalkSightTraceBody
@AfterTrace:
        stz     a:w_sf_sight_bool
        lda     #1
        adc     #0
        tay
        pla
        plx
        cmp     a:.loword(shotgun_trace_fault)
        bne     @Return
        phy
        phx
        ldy     #0
@StoreLoop:
        lda     a:w_from,y
        sta     f:SightTraceCache+2,x
        lda     a:w_result,y
        sta     f:SightTraceCache+14,x
        inx
        inx
        iny
        iny
        cpy     #12
        bcc     @StoreLoop
        plx
        ply
        lda     z:w_lo
        sta     f:SightTraceCache+26,x
        lda     z:w_node
        sta     f:SightTraceCache+28,x
        tya
        sta     f:SightTraceCache,x
@Return:
        cpy     #2
        rts
.pushseg
.segment "BSP_CPU_WALK_RUN"
; Q3 sight corridors into the lower hall. In the first corridor the
; descent crosses the gallery floor before the far lip. In the second
; the wall between the rooms blocks an ascending Y sweep.
WalkSightGallery:
        .assert WALK_TAGGED_NORMAL, error, "sight shortcuts require tagged axial normals"
        .assert E1M2_SIGHT_UPPER_Z = 0, error, "gallery Z range starts at zero"
        RW_assume a16i16
        lda     a:w_to
        sec
        sbc     #E1M2_SIGHT_HALL_X
        cmp     #E1M2_SIGHT_HALL_X_SIZE
        bcs     @Miss
        lda     a:w_to+2
        sec
        sbc     #E1M2_SIGHT_HALL_Y
        cmp     #E1M2_SIGHT_HALL_Y_SIZE
        bcs     @Miss
        lda     a:w_to+4
        sec
        sbc     #E1M2_SIGHT_HALL_Z
        cmp     #E1M2_SIGHT_HALL_Z_SIZE
        bcs     @Miss
        lda     a:w_from+4
        bmi     @Wall
        cmp     #E1M2_SIGHT_UPPER_Z_SIZE
        bcs     @Miss
        lda     a:w_from+2
        sec
        sbc     #E1M2_SIGHT_UPPER_Y
        cmp     #E1M2_SIGHT_UPPER_Y_SIZE
        bcs     @Miss
        lda     a:w_from
        sec
        sbc     #E1M2_SIGHT_WEST
        cmp     #E1M2_SIGHT_WEST_SIZE
        bcc     @Floor
        sbc     #(E1M2_SIGHT_EAST-E1M2_SIGHT_WEST) ; Carry set by west range miss.
        cmp     #E1M2_SIGHT_EAST_SIZE
        bcs     @Miss
@Floor:
        lda     a:w_from+4
        clc
        adc     #E1M2_SIGHT_FLOOR
        sta     z:w_numerator
        lda     a:w_from+4
        sec
        sbc     a:w_to+4
        sta     z:w_denominator
        jsl     PointFractionRecipDivide
        lda     z:w_fraction
        cmp     #E1M2_SIGHT_LIMIT
        bcs     @Miss
        lda     #E1M2_SIGHT_FLOOR_REF   ; +Z at -304
        bra     @Contact
@Miss:
        clc
        rtl
@Wall:
        sec
        sbc     #E1M2_SIGHT_SIDE_Z
        cmp     #E1M2_SIGHT_SIDE_Z_SIZE
        bcs     @Miss
        lda     a:w_from
        sec
        sbc     #E1M2_SIGHT_SIDE_X
        cmp     #E1M2_SIGHT_SIDE_X_SIZE
        bcs     @Miss
        lda     a:w_from+2
        sec
        sbc     #E1M2_SIGHT_SIDE_Y
        cmp     #E1M2_SIGHT_SIDE_Y_SIZE
        bcs     @Miss
        lda     #E1M2_SIGHT_WALL
        sec
        sbc     a:w_from+2
        sta     z:w_numerator
        lda     a:w_to+2
        sec
        sbc     a:w_from+2
        sta     z:w_denominator
        jsl     PointFractionRecipDivide
        lda     #E1M2_SIGHT_WALL_REF    ; -Y at -6976
@Contact:
        sec
        rtl
.popseg
        .res    127 - (* - WalkSightMissStart), $EA
.assert * - WalkSightMissStart = 127, error, "PointSightTraceCache @Miss footprint shifted"
.else
        phx
        lda     a:.loword(shotgun_trace_fault)
        pha
        jsr     WalkSightTraceBody
        lda     #1
        adc     #0
        tay
        pla
        plx
        cmp     a:.loword(shotgun_trace_fault)
        bne     @Return
        .repeat 6, word
        lda     a:w_from+2*word
        sta     f:SightTraceCache+2+2*word,x
        lda     a:w_result+2*word
        sta     f:SightTraceCache+14+2*word,x
        .endrepeat
        lda     z:w_lo
        sta     f:SightTraceCache+26,x
        lda     z:w_node
        sta     f:SightTraceCache+28,x
        tya
        sta     f:SightTraceCache,x
@Return:
        cpy     #2
        rts
.endif

; The table lives outside the ordinary QuakeC RAM clear. Invalidate the
; status word for each row on map initialization and when a mover changes.
WalkSightCacheInvalidate:
        ldx     #(QC_GRUNT_COUNT-1)*SIGHT_TRACE_ROW_BYTES
@Clear:
        lda     #0
        sta     f:SightTraceCache,x
        txa
        sec
        sbc     #SIGHT_TRACE_ROW_BYTES
        tax
        bpl     @Clear
        rts

.assert (QC_ENTITY_STRIDE = 512) && (SIGHT_TRACE_ROW_BYTES = 32), error, "Sight cache index assumes 512-byte entities and 32-byte rows"
.assert w_to = w_from+6, error, "Sight cache requires contiguous endpoints"
.assert w_normal = w_result+6, error, "Sight cache requires contiguous outputs"
