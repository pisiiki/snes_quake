; Clip point traces against stock edicts' linked bounds. w_lo supplies
; the current limit. Every distance here is in rebased Q3, time in Q12.
.if .defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(QC_OGRE_FIRST)
GRUNT_RAY_SCREEN = 1
.if .defined(QC_OGRE_FIRST) || (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) && .defined(PLAYABLE_MAP_ID))
GRUNT_RAY_CROSS = 1
GRUNT_RAY_AXES = 3
.else
GRUNT_RAY_AXES = 1
.endif
.pushseg
.segment "ZEROPAGE"
.if .defined(PLAYABLE_E1M1_TRACE_LAYOUT) && .defined(PLAYABLE_MAP_ID)
; Preserve existing E1M1 ZEROPAGE addresses and alias the 3-axis/cross-product
; scratch onto w_z_cuts and w_axial_* (all dead throughout GruntTraceActor).
gr_ray_legacy_pad: .res 4
gr_ray_min        = w_z_cuts
gr_ray_max        = w_z_cuts + 6
gr_dx_s           = w_axial_span
gr_dy_s           = w_axial_span + 1
gr_cross_ok       = w_axial_span + 2
gr_cross_lim16_lo = w_axial_span + 3
gr_cross_lim16_hi = w_axial_span + 5
gr_cross_lim32_lo = w_axial_start
gr_cross_lim32_hi = w_axial_start + 2
gr_p1_lo          = w_axial_start + 3
gr_p1_hi          = w_axial_start + 5
gr_cross_tmp      = w_axial_quarter
.else
; Cache all three ray intervals in the castle so off-elevation actors reject
; before clipping, plus a conservative zero-division 2D cross-product filter.
gr_ray_min: .res 2*GRUNT_RAY_AXES
gr_ray_max: .res 2*GRUNT_RAY_AXES
  .ifdef GRUNT_RAY_CROSS
gr_dx_s: .res 1
gr_dy_s: .res 1
gr_cross_ok: .res 1
gr_cross_lim16_lo: .res 2
gr_cross_lim16_hi: .res 1
gr_cross_lim32_lo: .res 2
gr_cross_lim32_hi: .res 1
gr_p1_lo: .res 2
gr_p1_hi: .res 1
gr_cross_tmp: .res 2
  .endif
.endif
.popseg
.endif

.macro GRUNT_INIT_RAY_CLIP
        stz     a:gr_trace_axis
        stz     a:gr_enter
        stz     a:gr_axis_hit
        lda     z:w_lo
        sta     a:gr_exit
.endmacro

.ifdef GRUNT_RAY_SCREEN
.macro GRUNT_SCREEN_RAY disjoint
        .repeat GRUNT_RAY_AXES, Axis
        ; Test the same inclusive, sign-biased interval as GruntClipAxis.
        lda     a:qce+QC_FIELD_ORIGIN+2*Axis,x
        tay
        clc
        adc     a:qce+QC_FIELD_MAXS+2*Axis,x
        eor     #$8000
        cmp     z:gr_ray_min+2*Axis
        bcc     disjoint
        tya
        clc
        adc     a:qce+QC_FIELD_MINS+2*Axis,x
        eor     #$8000
        cmp     z:gr_ray_max+2*Axis
        bcc     :+
        bne     disjoint
:
        .endrepeat
.endmacro
.endif

GruntTraceActor:
.if QC_GRUNT_COUNT = 0
  .ifdef QC_HUB_CLUE_EDICT
        lda     a:qcg+20                 ; MOVE_NOMONSTERS skips the BBOX.
        bne     @Done
        lda     a:qcg+QC_GLOBAL_SELF
        cmp     #QC_ENTITY_STRIDE
        bne     @Done
        lda     a:qcg+26
        sta     a:gr_trace_passed
        lda     #QC_HUB_CLUE_EDICT
        jsr     GruntTraceCandidate
        lda     a:qcg+QC_GLOBAL_TRACE_ENT
        cmp     #QC_HUB_CLUE_EDICT
        bne     @Done
        jmp     QuakeCHubShootClue
@Done:
  .endif
        rts

.else
        ; MOVE_NOMONSTERS leaves player and grunt out of visibility traces.
        lda     a:qcg+20
        bne     @Done
.ifdef GRUNT_RAY_SCREEN
        jsl     GruntPrepareRayX
.endif
        lda     a:qcg+26                 ; traceline's passedict.
        sta     a:gr_trace_passed
        lda     #QC_ENTITY_STRIDE
        jsr     GruntTraceCandidate
.ifdef GRUNT_RAY_SCREEN
        jsl     GruntTraceRoster
.else
        lda     #QC_GRUNT
@Scan:
        jsr     GruntTraceCandidate
        lda     a:gr_trace_actor
        clc
        adc     #QC_ENTITY_STRIDE
        cmp     #QC_GRUNT_DROP
        bcc     @Scan
.endif
.ifdef QC_EXPLOBOX
        lda     #QC_EXPLOBOX
        jsr     GruntTraceCandidate
.endif
@Done:
        rts

.endif
GruntTraceCandidate:
        sta     a:gr_trace_actor
        cmp     a:gr_trace_passed
        beq     GruntTraceCandidateDone
        tax
        lda     a:qce+QC_FIELD_SOLID,x
        beq     GruntTraceCandidateDone
.ifdef GRUNT_RAY_SCREEN
        jsl     GruntPrepareRayCandidate
        bcc     GruntTraceCandidateDone
.else
        GRUNT_INIT_RAY_CLIP
.endif
GruntTracePrepared:
.if .defined(GRUNT_RAY_CROSS) .and (QC_GRUNT_COUNT <> 0)
        jsl     GruntClipUncached3AxesFast
        rts
GruntInterpolateLong:
        jsr     ShotHull::WalkTraceInterpolate
        rtl
GruntWalkFractionFallback:
        jsr     ShotHull::WalkFraction
        rtl
.else
@Axis:
        jsr     GruntClipAxis
        bcc     GruntTraceCandidateDone
        lda     a:gr_trace_axis
        inc
        inc
        sta     a:gr_trace_axis
        cmp     #6
        bcc     @Axis
        lda     a:gr_enter
        cmp     z:w_lo
        bcs     GruntTraceCandidateDone
        sta     z:w_lo
        sta     a:w_safe_t
        stz     a:w_normal
        stz     a:w_normal+2
        stz     a:w_normal+4
        lda     a:gr_axis_hit
        beq     :+
        dec
        tax
        lda     a:gr_trace_normal
        sta     a:w_normal,x
:       jsr     ShotHull::WalkTraceInterpolate
        lda     a:gr_trace_actor
        sta     a:qcg+QC_GLOBAL_TRACE_ENT
.endif
GruntTraceCandidateDone:
        rts

.if .defined(GRUNT_RAY_CROSS) .and (QC_GRUNT_COUNT <> 0)
; Live-solid edict cache offsets (only written on SOLID != 0 actors; dead/gibbed
; actors use GIB_RECORDS 400..511 and live Scrags use SCRAG_TICKS 420..433).
GR_SOLID_NEXT = 436
GR_BBOX_MAX   = 438                     ; 3 contiguous words: X, Y, Z
GR_BBOX_MIN   = 444                     ; 3 contiguous words: X, Y, Z
GR_SYM_RAD    = 450
.assert GR_SOLID_NEXT >= 434 && GR_SYM_RAD+2 <= QC_ENTITY_STRIDE, error, "Solid actor cache overlaps edict fields"

GR_ZP_ENTER  = w_d0
GR_ZP_EXIT   = w_d0_high
GR_ZP_MIN    = w_d1
GR_ZP_MAX    = w_d1_high
GR_ZP_START  = w_eval
GR_ZP_END    = w_eval_high
GR_ZP_AXHIT  = w_coeff_a
GR_ZP_NORMAL = w_coeff_b
GR_ZP_TNORM  = w_dist

.pushseg
.segment "BSP_CPU_WALK_RUN"

; Build the live-solid linked list and precomputed biased AABBs once per
; FireBullets burst, culling actors outside [gr_burst_min, gr_burst_max] when valid.
GruntBuildSolidCache:
        RW_assume a16i16
        lda     #$ffff
        sta     a:gr_solid_head
        stz     z:w_eval                ; previous solid edict (0 if none yet)
        ldx     #QC_GRUNT
        lda     a:gr_burst_valid
        bne     @BuildFiltered
@BuildUnfiltered:
        lda     a:qce+QC_FIELD_SOLID,x
        beq     @UnfNext
        .repeat 3, Axis
        lda     a:qce+QC_FIELD_ORIGIN+2*Axis,x
        tay
        clc
        adc     a:qce+QC_FIELD_MAXS+2*Axis,x
        eor     #$8000
        sta     a:qce+GR_BBOX_MAX+2*Axis,x
        tya
        clc
        adc     a:qce+QC_FIELD_MINS+2*Axis,x
        eor     #$8000
        sta     a:qce+GR_BBOX_MIN+2*Axis,x
        .endrepeat
        jsr     GruntLinkAndSym
@UnfNext:
.ifdef GR_NEXT
        lda     a:qce+GR_NEXT,x
.else
        txa
        clc
        adc     #QC_ENTITY_STRIDE
.endif
        tax
        cmp     #QC_GRUNT_DROP
        bcc     @BuildUnfiltered
        rtl

@BuildFiltered:
        lda     a:qce+QC_FIELD_SOLID,x
        beq     @FiltNext
        .repeat 3, Axis
        lda     a:qce+QC_FIELD_ORIGIN+2*Axis,x
        tay
        clc
        adc     a:qce+QC_FIELD_MAXS+2*Axis,x
        eor     #$8000
        cmp     a:gr_burst_min+2*Axis
        bcc     @FiltNext
        sta     a:qce+GR_BBOX_MAX+2*Axis,x
        tya
        clc
        adc     a:qce+QC_FIELD_MINS+2*Axis,x
        eor     #$8000
        cmp     a:gr_burst_max+2*Axis
        bcc     :+
        bne     @FiltNext
:       sta     a:qce+GR_BBOX_MIN+2*Axis,x
        .endrepeat
        jsr     GruntLinkAndSym
@FiltNext:
.ifdef GR_NEXT
        lda     a:qce+GR_NEXT,x
.else
        txa
        clc
        adc     #QC_ENTITY_STRIDE
.endif
        tax
        cmp     #QC_GRUNT_DROP
        bcs     :+
        jmp     @BuildFiltered
:       rtl

GruntLinkAndSym:
        RW_assume a16i16
        ldy     z:w_eval
        beq     @Head
        txa
        sta     a:qce+GR_SOLID_NEXT,y
        bra     @Linked
@Head:
        stx     a:gr_solid_head
@Linked:
        stx     z:w_eval
        stz     a:qce+GR_SOLID_NEXT,x
        stz     a:qce+GR_SYM_RAD,x
        lda     a:qce+QC_FIELD_MAXS,x
        cmp     a:qce+QC_FIELD_MAXS+2,x
        bne     @SymDone
        tay
        clc
        adc     a:qce+QC_FIELD_MINS,x
        bne     @SymDone
        tya
        clc
        adc     a:qce+QC_FIELD_MINS+2,x
        bne     @SymDone
        tya
        cmp     #$0080
        beq     @SymStore
        cmp     #$0100
        bne     @SymDone
@SymStore:
        sta     a:qce+GR_SYM_RAD,x
@SymDone:
        rts

; Direct fast fraction for actor slab clipping (bypasses BSP point-fraction cache
; hash/publish overhead and avoids evicting hot BSP wall splits).
GruntFastFraction:
        RW_assume a16i16
        lda     z:w_numerator
        beq     @Zero
        cmp     z:w_denominator
        bcs     @One
        lda     z:w_denominator
        cmp     #256
        bcc     @Fallback
.if .defined(PLAYABLE_MAP_ID)
  .if (::PLAYABLE_MAP_ID = ::PLAYABLE_E1M1_MAP_ID) .or (::PLAYABLE_MAP_ID = ::PLAYABLE_E1M2_MAP_ID)
        cmp     #8001
        bcs     @TryShifted
        jsl     ShotHull::PointFractionRecipDivide
        lda     z:w_fraction
        rts
@TryShifted:
        cmp     #$8001
        bcs     @Fallback
        bit     #$003f
        bne     @Fallback
        jsl     ShotHull::PointFractionShiftedDivide
        bcc     @Fallback
        lda     z:w_fraction
        rts
  .endif
.endif
@Fallback:
        stz     z:w_denominator_high
        stz     z:w_numerator_high
        jsl     GruntWalkFractionFallback
        rts
@Zero:
        lda     #0
        rts
@One:
        lda     #4096
        rts

.macro GRUNT_CLIP_AXIS_FAST Axis, cached, miss_label
        .scope
  .if Axis > 0
        ldx     a:gr_trace_actor
  .endif
  .if cached
        lda     a:qce+GR_BBOX_MIN+2*Axis,x
        sta     z:GR_ZP_MIN
        lda     a:qce+GR_BBOX_MAX+2*Axis,x
        sta     z:GR_ZP_MAX
  .else
        lda     a:qce+QC_FIELD_ORIGIN+2*Axis,x
        tay
        clc
        adc     a:qce+QC_FIELD_MINS+2*Axis,x
        eor     #$8000
        sta     z:GR_ZP_MIN
        tya
        clc
        adc     a:qce+QC_FIELD_MAXS+2*Axis,x
        eor     #$8000
        sta     z:GR_ZP_MAX
  .endif
        lda     a:w_from+2*Axis
        eor     #$8000
        sta     z:GR_ZP_START
        lda     a:w_to+2*Axis
        eor     #$8000
        sta     z:GR_ZP_END
        cmp     z:GR_ZP_START
        bcs     Increasing
        ; Decreasing ray: reject disjoint, early-skip full interior, else reflect.
        lda     z:GR_ZP_MAX
        cmp     z:GR_ZP_END
        bcc     MissLocal
        lda     z:GR_ZP_START
        cmp     z:GR_ZP_MIN
        bcc     MissLocal
        ; Interior check: min <= end && start <= max -> no clip on this axis.
        lda     z:GR_ZP_MAX
        cmp     z:GR_ZP_START
        bcc     Reflect
        lda     z:GR_ZP_END
        cmp     z:GR_ZP_MIN
        bcc     Reflect
        jmp     AxisDone
MissLocal:
        jmp     miss_label
Reflect:
        lda     #$4000
        sta     z:GR_ZP_NORMAL
        lda     z:GR_ZP_MIN
        eor     #$ffff
        tay
        lda     z:GR_ZP_MAX
        eor     #$ffff
        sta     z:GR_ZP_MIN
        sty     z:GR_ZP_MAX
        lda     z:GR_ZP_START
        eor     #$ffff
        sta     z:GR_ZP_START
        lda     z:GR_ZP_END
        eor     #$ffff
        sta     z:GR_ZP_END
        bra     Divide
Increasing:
        lda     #$c000
        sta     z:GR_ZP_NORMAL
        lda     z:GR_ZP_START
        cmp     z:GR_ZP_MAX
        bcc     :+
        beq     :+
        jmp     miss_label
:       lda     z:GR_ZP_END
        cmp     z:GR_ZP_MIN
        bcc     MissLocal
        ; Interior check: min <= start && end <= max -> no clip on this axis.
        lda     z:GR_ZP_START
        cmp     z:GR_ZP_MIN
        bcc     Divide
        lda     z:GR_ZP_MAX
        cmp     z:GR_ZP_END
        bcs     AxisDone
Divide:
        lda     z:GR_ZP_END
        sec
        sbc     z:GR_ZP_START
        sta     z:w_denominator
        lda     z:GR_ZP_MIN
        cmp     z:GR_ZP_START
        bcc     Leave
        beq     Leave
        sec
        sbc     z:GR_ZP_START
        sta     z:w_numerator
        jsr     GruntFastFraction
        cmp     z:GR_ZP_ENTER
        bcc     Leave
        sta     z:GR_ZP_ENTER
        cmp     z:w_lo
        beq     :+
        bcs     MissLocal
:       cmp     z:GR_ZP_EXIT
        beq     :+
        bcs     MissLocal
:       lda     #(2*Axis + 1)
        sta     z:GR_ZP_AXHIT
        lda     z:GR_ZP_NORMAL
        sta     z:GR_ZP_TNORM
Leave:
        lda     z:GR_ZP_MAX
        cmp     z:GR_ZP_END
        bcs     AxisDone
        sec
        sbc     z:GR_ZP_START
        sta     z:w_numerator
        jsr     GruntFastFraction
        cmp     z:GR_ZP_EXIT
        bcs     AxisDone
        sta     z:GR_ZP_EXIT
        cmp     z:GR_ZP_ENTER
        bcs     AxisDone
        jmp     miss_label
AxisDone:
        .endscope
.endmacro

; Entry: a16i16, DB=$7F, a:gr_trace_actor set, X = gr_trace_actor.
GruntClipCached3AxesFast:
        RW_assume a16i16
        stz     z:GR_ZP_ENTER
        stz     z:GR_ZP_AXHIT
        lda     z:w_lo
        sta     z:GR_ZP_EXIT
        GRUNT_CLIP_AXIS_FAST 0, 1, GruntClipCachedMiss
        GRUNT_CLIP_AXIS_FAST 1, 1, GruntClipCachedMiss
        GRUNT_CLIP_AXIS_FAST 2, 1, GruntClipCachedMiss
        jmp     GruntClipAcceptFast
GruntClipCachedMiss:
        rtl

GruntClipUncached3AxesFast:
        RW_assume a16i16
        ldx     a:gr_trace_actor
        stz     z:GR_ZP_ENTER
        stz     z:GR_ZP_AXHIT
        lda     z:w_lo
        sta     z:GR_ZP_EXIT
        GRUNT_CLIP_AXIS_FAST 0, 0, GruntClipUncachedMiss
        GRUNT_CLIP_AXIS_FAST 1, 0, GruntClipUncachedMiss
        GRUNT_CLIP_AXIS_FAST 2, 0, GruntClipUncachedMiss
GruntClipAcceptFast:
        lda     z:GR_ZP_ENTER
        cmp     z:w_lo
        bcc     @Accept
        bne     GruntClipUncachedMiss
        lda     a:gr_trace_actor
        cmp     a:qcg+QC_GLOBAL_TRACE_ENT
        bcs     GruntClipUncachedMiss
        lda     z:GR_ZP_ENTER
@Accept:
        sta     z:w_lo
        sta     a:w_safe_t
        stz     a:w_normal
        stz     a:w_normal+2
        stz     a:w_normal+4
        lda     z:GR_ZP_AXHIT
        beq     :+
        dec     a
        tax
        lda     z:GR_ZP_TNORM
        sta     a:w_normal,x
:       jsl     GruntInterpolateLong
        lda     a:gr_trace_actor
        sta     a:qcg+QC_GLOBAL_TRACE_ENT
        cmp     #QC_GRUNT
        bcc     :+
        cmp     #QC_GRUNT_DROP
        bcs     :+
        sta     a:gr_last_hit_actor
:       jml     GruntShrinkRayBox
GruntClipUncachedMiss:
        rtl

.popseg
.endif

.if .defined(GRUNT_RAY_SCREEN) .and (QC_GRUNT_COUNT <> 0) .and !.defined(GRUNT_RAY_CROSS)
GruntTracePreparedLong:
        jsr     GruntTracePrepared
        ldx     a:gr_trace_actor
        rtl
.endif

.if !(.defined(GRUNT_RAY_CROSS) .and (QC_GRUNT_COUNT <> 0))
GruntClipAxis:
        ldx     a:gr_trace_actor
        ldy     a:gr_trace_axis
        txa
        clc
        adc     a:gr_trace_axis
        tax
        lda     a:qce+QC_FIELD_ORIGIN,x
        clc
        adc     a:qce+QC_FIELD_MINS,x
        eor     #$8000
        sta     a:gr_min
        lda     a:qce+QC_FIELD_ORIGIN,x
        clc
        adc     a:qce+QC_FIELD_MAXS,x
        eor     #$8000
        sta     a:gr_max
        lda     a:w_from,y
        eor     #$8000
        sta     a:gr_start
        lda     a:w_to,y
        eor     #$8000
        sta     a:gr_end
        cmp     a:gr_start
        bcs     @Increasing
        ; Reject disjoint decreasing rays in their original frame of reference.
        lda     a:gr_max
        cmp     a:gr_end
        bcc     @DecreasingMiss
        lda     a:gr_start
        cmp     a:gr_min
        bcc     @DecreasingMiss
        ; Reflect decreasing rays so both paths use the same slab math.
        lda     #$4000
        sta     a:gr_normal
        lda     a:gr_min
        eor     #$ffff
        pha
        lda     a:gr_max
        eor     #$ffff
        sta     a:gr_min
        pla
        sta     a:gr_max
        lda     a:gr_start
        eor     #$ffff
        sta     a:gr_start
        lda     a:gr_end
        eor     #$ffff
        sta     a:gr_end
        bra     @Divide
@DecreasingMiss:
        rts
@Increasing:
        lda     #$c000
        sta     a:gr_normal
        lda     a:gr_start
        cmp     a:gr_max
        bcc     :+
        beq     :+
        clc
        rts
:       lda     a:gr_end
        cmp     a:gr_min
        bcc     @Miss
@Divide:
        sec
        sbc     a:gr_start
        sta     z:w_denominator
        stz     z:w_denominator_high
        stz     z:w_numerator_high
        lda     a:gr_min
        cmp     a:gr_start
        bcc     @Leave
        beq     @Leave
        sec
        sbc     a:gr_start
        sta     z:w_numerator
        jsr     ShotHull::WalkFraction
        cmp     a:gr_enter
        bcc     @Leave
        sta     a:gr_enter
.ifdef GRUNT_RAY_CROSS
        cmp     z:w_lo
        beq     :+
        bcs     @Miss
:       cmp     a:gr_exit
        beq     :+
        bcs     @Miss
:
.endif
        lda     a:gr_trace_axis
        inc
        sta     a:gr_axis_hit
        lda     a:gr_normal
        sta     a:gr_trace_normal
@Leave:
        lda     a:gr_max
        cmp     a:gr_end
        bcs     @Check
        sec
        sbc     a:gr_start
        sta     z:w_numerator
        stz     z:w_numerator_high
        jsr     ShotHull::WalkFraction
        cmp     a:gr_exit
        bcs     @Check
        sta     a:gr_exit
@Check:
        lda     a:gr_exit
        cmp     a:gr_enter
        rts
@Miss:
        clc
        rts
.endif

.ifdef GRUNT_RAY_SCREEN
.pushseg
.ifdef QC_OGRE_FIRST
.segment "BSP_CPU_QUAKEC_AI_BLOCKS"
.elseif .defined(GRUNT_RAY_CROSS)
.segment "BSP_CPU_WALK_RUN"
.else
.segment "BSP_CPU_FOOTING_LOOKUP"
.endif
GruntPrepareRayX:
        .repeat GRUNT_RAY_AXES, Axis
        lda     a:w_from+2*Axis
        eor     #$8000
        sta     z:gr_ray_min+2*Axis
        lda     a:w_to+2*Axis
        eor     #$8000
        cmp     z:gr_ray_min+2*Axis
        bcs     :+
        ldy     z:gr_ray_min+2*Axis
        sta     z:gr_ray_min+2*Axis
        tya
:
        sta     z:gr_ray_max+2*Axis
        .endrepeat
.ifdef GRUNT_RAY_CROSS
        ; Defer 2D cross-product setup until an actor actually passes the 3D AABB.
        RW      a8
        lda     #$ff
        sta     z:gr_cross_ok
        RW      a16
        rtl

.pushseg
.segment "BSP_CPU_WALK_RUN"
; Lazily compute rounded 8-bit ray direction (dx_s, dy_s) and conservative
; 24-bit 2D cross-product rejection bounds for rx=ry in {128, 256}.
; Preserves X. Returns C=1 when cross bounds are active, C=0 if disabled.
GruntBuildCrossBounds:
        RW_assume a16i16
        phx
        lda     a:w_to
        sec
        sbc     a:w_from
        bvs     @DisableCross
        sta     z:w_mul_low             ; dx
        bpl     :+
        eor     #$ffff
        inc
:       sta     z:w_mul_high            ; adx
        lda     a:w_to+2
        sec
        sbc     a:w_from+2
        bvs     @DisableCross
        sta     z:w_mul_b               ; dy
        bpl     :+
        eor     #$ffff
        inc
:       sta     z:gr_cross_tmp          ; ady
        cmp     z:w_mul_high
        bcs     :+
        lda     z:w_mul_high
:       cmp     #32512
        bcs     @DisableCross
        ; Pick smallest shift s in {0, 4, 6, 7, 8} keeping |dx_s|,|dy_s| <= 127.
        cmp     #128
        bcc     @Shift0
        cmp     #2032
        bcc     @Shift4
        cmp     #8128
        bcc     @Shift6
        cmp     #16256
        bcc     @Shift7
        ; s = 8: round(v / 256) = (v + 128) >> 8
        lda     z:w_mul_low
        clc
        adc     #128
        xba
        RW      a8
        sta     z:gr_dx_s
        RW      a16
        lda     z:w_mul_b
        clc
        adc     #128
        xba
        bra     @StoreDyS
@DisableCross:
        RW      a8
        stz     z:gr_cross_ok
        RW      a16
        plx
        clc
        rtl
@Shift0:
        RW      a8
        lda     z:w_mul_low
        sta     z:gr_dx_s
        lda     z:w_mul_b
        sta     z:gr_dy_s
        RW      a16
        stz     z:w_mul_low             ; s == 0 has zero rounding error term
        bra     @FinishCrossBounds
@Shift4:
        lda     z:w_mul_low
        clc
        adc     #8
        .repeat 4
        asl
        .endrepeat
        xba
        RW      a8
        sta     z:gr_dx_s
        RW      a16
        lda     z:w_mul_b
        clc
        adc     #8
        .repeat 4
        asl
        .endrepeat
        xba
        bra     @StoreDyS
@Shift6:
        lda     z:w_mul_low
        clc
        adc     #32
        asl
        asl
        xba
        RW      a8
        sta     z:gr_dx_s
        RW      a16
        lda     z:w_mul_b
        clc
        adc     #32
        asl
        asl
        xba
        bra     @StoreDyS
@Shift7:
        lda     z:w_mul_low
        clc
        adc     #64
        asl
        xba
        RW      a8
        sta     z:gr_dx_s
        RW      a16
        lda     z:w_mul_b
        clc
        adc     #64
        asl
        xba
@StoreDyS:
        RW      a8
        sta     z:gr_dy_s
        RW      a16
        ; Conservative rounding error bound for s > 0: (adx>>1) + (ady>>1) + 1.
        lda     z:w_mul_high
        lsr
        sta     z:w_mul_low
        lda     z:gr_cross_tmp
        lsr
        sec
        adc     z:w_mul_low
        sta     z:w_mul_low
@FinishCrossBounds:
        ; Add Q12 floor-rounding margin ((adx>>1)+(ady>>1)+1)>>4 + 16.
        lda     z:w_mul_high
        lsr
        sta     z:gr_p1_lo
        lda     z:gr_cross_tmp
        lsr
        sec
        adc     z:gr_p1_lo
        lsr
        lsr
        lsr
        lsr
        clc
        adc     #16
        clc
        adc     z:w_mul_low
        sta     z:w_mul_low             ; base_err (<= 34,600)
        ; sum_ds = |dx_s| + |dy_s| (0..254)
        RW      a8
        lda     z:gr_dx_s
        bpl     :+
        eor     #$ff
        inc
:       sta     z:gr_p1_lo
        lda     z:gr_dy_s
        bpl     :+
        eor     #$ff
        inc
:       RW      a16
        and     #$00ff
        sta     z:gr_cross_tmp
        lda     z:gr_p1_lo
        and     #$00ff
        clc
        adc     z:gr_cross_tmp          ; A = sum_ds (0..254)
        tay
        ; lim16 = (sum_ds << 7) + base_err + 256 (24-bit, hi in {0, 1})
        xba
        lsr
        clc
        adc     #256
        clc
        adc     z:w_mul_low
        sta     z:gr_cross_lim16_lo
        RW      a8
        lda     #0
        adc     #0
        sta     z:gr_cross_lim16_hi
        RW      a16
        ; lim32 = (sum_ds << 8) + base_err + 512 (24-bit, hi in {0, 1})
        tya
        xba
        clc
        adc     #512
        sta     z:gr_cross_lim32_lo
        RW      a8
        lda     #0
        adc     #0
        sta     z:gr_cross_lim32_hi
        RW      a16
        lda     z:gr_cross_lim32_lo
        clc
        adc     z:w_mul_low
        sta     z:gr_cross_lim32_lo
        RW      a8
        lda     z:gr_cross_lim32_hi
        adc     #0
        sta     z:gr_cross_lim32_hi
        lda     #1
        sta     z:gr_cross_ok
        RW      a16
        plx
        sec
        rtl
.popseg
.else
        rtl
.endif

.ifdef GRUNT_RAY_CROSS
; Shrink the 3-axis ray screen box after an actor hit at w_result (+-2 Q3 margin).
GruntShrinkRayBox:
        .repeat GRUNT_RAY_AXES, Axis
        lda     a:w_from+2*Axis
        eor     #$8000
        sta     z:gr_cross_tmp
        lda     a:w_result+2*Axis
        eor     #$8000
        cmp     z:gr_cross_tmp
        bcs     :+
        ldy     z:gr_cross_tmp
        sta     z:gr_cross_tmp
        tya
:       clc
        adc     #2
        bcc     :+
        lda     #$ffff
:       sta     z:gr_ray_max+2*Axis
        lda     z:gr_cross_tmp
        sec
        sbc     #2
        bcs     :+
        lda     #0
:       sta     z:gr_ray_min+2*Axis
        .endrepeat
        rtl
.endif

GruntPrepareRayCandidate:
        GRUNT_SCREEN_RAY @Disjoint
        GRUNT_INIT_RAY_CLIP
        sec
        rtl
@Disjoint:
        clc
        rtl

.if QC_GRUNT_COUNT <> 0
.ifdef GRUNT_RAY_CROSS
.macro GRUNT_SCREEN_CACHED disjoint
        .repeat 3, Axis
        lda     a:qce+GR_BBOX_MAX+2*Axis,x
        cmp     z:gr_ray_min+2*Axis
        bcc     disjoint
        lda     a:qce+GR_BBOX_MIN+2*Axis,x
        cmp     z:gr_ray_max+2*Axis
        bcc     :+
        bne     disjoint
:
        .endrepeat
.endmacro
.endif

GruntTraceRoster:
.ifdef GRUNT_RAY_CROSS
        stz     a:gr_last_hit_done
        ; Pre-check last-hit actor first to shrink gr_ray_min/max immediately.
        ldx     a:gr_last_hit_actor
        beq     @AfterLastHit
        cpx     a:gr_trace_passed
        beq     @AfterLastHit
        lda     a:qce+QC_FIELD_SOLID,x
        beq     @AfterLastHit
        stx     a:gr_last_hit_done
        GRUNT_SCREEN_RAY @AfterLastHit
        stx     a:gr_trace_actor
        jsl     GruntClipUncached3AxesFast
@AfterLastHit:
        lda     a:gr_solid_burst
        beq     @RosterStart
        lda     a:gr_solid_head
        bne     @BurstHaveCache
        jsl     GruntBuildSolidCache
        lda     a:gr_solid_head
@BurstHaveCache:
        bmi     @BurstExit              ; $FFFF => zero solid actors
        tax
@BurstScan:
        GRUNT_SCREEN_CACHED @BurstNext
        cpx     a:gr_last_hit_done
        beq     @BurstNext
        cpx     a:gr_trace_passed
        beq     @BurstNext
        jsr     GruntCrossScreenCached
        bcc     @BurstNext
        stx     a:gr_trace_actor
        jsl     GruntClipCached3AxesFast
        ldx     a:gr_trace_actor
@BurstNext:
        lda     a:qce+GR_SOLID_NEXT,x
        tax
        bne     @BurstScan
@BurstExit:
        rtl
@RosterStart:
.endif
        ldx     #QC_GRUNT
@Scan:
        lda     a:qce+QC_FIELD_SOLID,x
        beq     @Next
        cpx     a:gr_trace_passed
        beq     @Next
.ifdef GRUNT_RAY_CROSS
        cpx     a:gr_last_hit_done
        beq     @Next
.endif
        GRUNT_SCREEN_RAY @Next
.ifdef GRUNT_RAY_CROSS
        jsr     GruntCrossScreen
        bcc     @Next
        stx     a:gr_trace_actor
        jsl     GruntClipUncached3AxesFast
        ldx     a:gr_trace_actor
.else
        stx     a:gr_trace_actor
        GRUNT_INIT_RAY_CLIP
        jsl     GruntTracePreparedLong
.endif
@Next:
.ifdef GR_NEXT
        lda     a:qce+GR_NEXT,x
.else
        txa
        clc
        adc     #QC_ENTITY_STRIDE
.endif
        tax
        cmp     #QC_GRUNT_DROP
        bcs     :+
        jmp     @Scan
:       rtl
.ifdef GRUNT_RAY_CROSS
GruntCrossScreenCached:
        RW_assume a16i16
        lda     z:gr_cross_ok
        and     #$00ff
        beq     GruntCrossKeepEarly
        bit     #$0080
        beq     :+
        jsl     GruntBuildCrossBounds
        bcc     GruntCrossKeepEarly
:       ldy     a:qce+GR_SYM_RAD,x
        bne     GruntCrossSymOk
        sec
        rts
; Conservative zero-division 2D cross-product filter via PPU Mode-7 M7A/M7B.
; Entry: X = actor edict offset, DB = $7F, a16i16.
; Returns: C=1 to proceed to exact slab clip, C=0 if guaranteed disjoint.
GruntCrossScreen:
        RW_assume a16i16
        lda     z:gr_cross_ok
        and     #$00ff
        beq     GruntCrossKeepEarly
        bit     #$0080
        beq     :+
        jsl     GruntBuildCrossBounds
        bcc     GruntCrossKeepEarly
:       lda     a:qce+QC_FIELD_MAXS,x
        cmp     a:qce+QC_FIELD_MAXS+2,x
        bne     GruntCrossKeepEarly
        tay
        clc
        adc     a:qce+QC_FIELD_MINS,x
        bne     GruntCrossKeepEarly
        tya
        clc
        adc     a:qce+QC_FIELD_MINS+2,x
        bne     GruntCrossKeepEarly
        cpy     #$0080
        beq     GruntCrossSymOk
        cpy     #$0100
        beq     GruntCrossSymOk
GruntCrossKeepEarly:
        sec
        rts
GruntCrossSymOk:
        lda     a:qce+QC_FIELD_ORIGIN,x
        sec
        sbc     a:w_from
        bvs     GruntCrossKeepEarly
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        lda     z:gr_dy_s
        sta     f:M7B
        lda     f:MPYH
        sta     z:gr_p1_hi
        RW      a16
        lda     f:MPYL
        sta     z:gr_p1_lo
        lda     a:qce+QC_FIELD_ORIGIN+2,x
        sec
        sbc     a:w_from+2
        bvs     GruntCrossKeepEarly
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        lda     z:gr_dx_s
        sta     f:M7B
        lda     f:MPYH
        sta     z:gr_cross_tmp
        RW      a16
        lda     z:gr_p1_lo
        sec
        sbc     f:MPYL
        sta     z:gr_p1_lo
        RW      a8
        lda     z:gr_p1_hi
        sbc     z:gr_cross_tmp
        bpl     @Pos24
        pha
        RW      a16
        lda     #0
        sec
        sbc     z:gr_p1_lo
        sta     z:gr_p1_lo
        RW      a8
        pla
        eor     #$ff
        adc     #0
@Pos24:
        cpy     #$0080
        bne     @Cmp32
        cmp     z:gr_cross_lim16_hi
        bcc     @KeepA8
        bne     @RejectA8
        RW      a16
        lda     z:gr_p1_lo
        cmp     z:gr_cross_lim16_lo
        beq     @Keep
        bcs     @Reject
        sec
        rts
@Cmp32:
        RW_assume a8
        cmp     z:gr_cross_lim32_hi
        bcc     @KeepA8
        bne     @RejectA8
        RW      a16
        lda     z:gr_p1_lo
        cmp     z:gr_cross_lim32_lo
        beq     @Keep
        bcs     @Reject
@Keep:
        sec
        rts
@Reject:
        clc
        rts
@RejectA8:
        RW_assume a8
        RW      a16
        clc
        rts
@KeepA8:
        RW_assume a8
        RW      a16
        sec
        rts
.endif
.endif
.if .defined(PLAYABLE_E1M1_TRACE_LAYOUT) && !.defined(GRUNT_RAY_CROSS)
.assert * - GruntPrepareRayX <= $B0, error, "Actor ray filter exceeds its ROM reservation"
.endif
.popseg
.endif
