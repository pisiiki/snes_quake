; Clip point traces against stock edicts' linked bounds after the world
; and pusher trace. Every distance here is in rebased Q3, time in Q12.
.ifdef PLAYABLE_E1M1_TRACE_LAYOUT
.pushseg
.segment "ZEROPAGE"
gr_ray_x_min: .res 2
gr_ray_x_max: .res 2
.popseg
.endif

.macro GRUNT_INIT_RAY_CLIP
        stz     a:gr_trace_axis
        stz     a:gr_enter
        stz     a:gr_axis_hit
        lda     z:w_lo
        sta     a:gr_exit
.endmacro

.ifdef PLAYABLE_E1M1_TRACE_LAYOUT
.macro GRUNT_SCREEN_RAY_X disjoint
        ; Test the same inclusive, sign-biased X interval as GruntClipAxis.
        lda     a:qce+QC_FIELD_ORIGIN,x
        tay
        clc
        adc     a:qce+QC_FIELD_MAXS,x
        eor     #$8000
        cmp     z:gr_ray_x_min
        bcc     disjoint
        tya
        clc
        adc     a:qce+QC_FIELD_MINS,x
        eor     #$8000
        cmp     z:gr_ray_x_max
        bcc     :+
        bne     disjoint
:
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
.ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        jsl     GruntPrepareRayX
.endif
        lda     a:qcg+26                 ; traceline's passedict.
        sta     a:gr_trace_passed
        lda     #QC_ENTITY_STRIDE
        jsr     GruntTraceCandidate
.ifdef PLAYABLE_E1M1_TRACE_LAYOUT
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
.ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        jsl     GruntPrepareRayCandidate
        bcc     GruntTraceCandidateDone
.else
        GRUNT_INIT_RAY_CLIP
.endif
GruntTracePrepared:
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
GruntTraceCandidateDone:
        rts

.if .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and (QC_GRUNT_COUNT <> 0)
GruntTracePreparedLong:
        jsr     GruntTracePrepared
        ldx     a:gr_trace_actor
        rtl
.endif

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

.ifdef PLAYABLE_E1M1_TRACE_LAYOUT
.pushseg
.segment "BSP_CPU_FOOTING_LOOKUP"
GruntPrepareRayX:
        lda     a:w_from
        eor     #$8000
        sta     z:gr_ray_x_min
        lda     a:w_to
        eor     #$8000
        cmp     z:gr_ray_x_min
        bcs     @Maximum
        ldy     z:gr_ray_x_min
        sta     z:gr_ray_x_min
        tya
@Maximum:
        sta     z:gr_ray_x_max
        rtl

GruntPrepareRayCandidate:
        GRUNT_SCREEN_RAY_X @Disjoint
        GRUNT_INIT_RAY_CLIP
        sec
        rtl
@Disjoint:
        clc
        rtl

.if QC_GRUNT_COUNT <> 0
GruntTraceRoster:
        ldx     #QC_GRUNT
@Scan:
        lda     a:qce+QC_FIELD_SOLID,x
        beq     @Next
        cpx     a:gr_trace_passed
        beq     @Next
        GRUNT_SCREEN_RAY_X @Next
        stx     a:gr_trace_actor
        GRUNT_INIT_RAY_CLIP
        jsl     GruntTracePreparedLong
@Next:
        txa
        clc
        adc     #QC_ENTITY_STRIDE
        tax
        cmp     #QC_GRUNT_DROP
        bcc     @Scan
        rtl
.endif
.assert * - GruntPrepareRayX <= $B0, error, "Actor ray filter exceeds its ROM reservation"
.popseg
.endif
