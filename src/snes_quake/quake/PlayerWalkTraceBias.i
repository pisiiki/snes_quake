; X holds the node and Y holds the remaining visits. The packed threshold
; is already reverse-biased, so same-side nodes need no plane-table lookup.
.if !.defined(POINT_SHOT)
.macro WALK_STATIC_AXIAL axis, front, back, split, check_owner
  .if check_owner
        bit     #6                    ; Entrance owner needs live translation.
        bne     @SpillNode
  .endif
        lda     f:WalkHullData+6,x
  ; E1M1 point X and Y nodes commonly select the front child.
  .if (.defined(WALK_TRACE_AXIS_X_END) .and (((axis = 0) .and !.defined(POINT_SHOT)) .or (axis = 2))) .or (WALK_LATE_PACKED_PLANE .and (axis = 0))
        cmp     w_biased_to_fast+axis      ; Unsigned maximum endpoint.
        bcs     front
        cmp     w_biased_from_fast+axis    ; Unsigned minimum endpoint.
        bcc     back
  .else
        cmp     w_biased_from_fast+axis    ; Unsigned minimum endpoint.
        bcc     back
        cmp     w_biased_to_fast+axis      ; Unsigned maximum endpoint.
        bcs     front
  .endif
  .if !(WALK_LATE_PACKED_PLANE .and .defined(PLAYABLE_MAP_ID))
        sty     z:w_limit
        ldy     #axis
  .endif
  .if (.defined(WALK_TRACE_MOVER_TAIL_GUARD) .and (axis = 4)) .or (WALK_LATE_PACKED_PLANE .and .defined(PLAYABLE_MAP_ID))
        jmp     split                 ; The Q3 mover dispatch or per-axis DP split widens the branch.
  .else
        bra     split
  .endif
.endmacro
.macro WALK_MOVING_CLASSIFY_AXIAL back, front
  .ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        tyx
        cmp     z:w_biased_from_dp,x
        bcs     :+
        jmp     back
:       cmp     z:w_biased_to_dp,x
        bcc     :+
        jmp     front
:
  .else
        cmp     a:w_biased_from,y
        bcs     :+
        jmp     back
:       cmp     a:w_biased_to,y
        bcc     :+
        jmp     front
:
  .endif
.endmacro
.endif
.if !.definedmacro(WALK_PACKED_AXIAL_DENOMINATOR)
.macro WALK_PACKED_AXIAL_DENOMINATOR
  .ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        tyx
        lda     z:w_biased_to_dp,x
        sec
        sbc     z:w_biased_from_dp,x
  .else
        lda     a:w_biased_to,y
        sec
        sbc     a:w_biased_from,y
  .endif
        sta     z:w_denominator
.endmacro
.macro WALK_PACKED_AXIAL_FRONT_NUM back_label
  .ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        lda     a:w_from,x
        eor     #$7fff
        cmp     z:w_biased_from_dp,x
        bne     back_label
        lda     z:w_d0
        sec
        sbc     z:w_biased_from_dp,x
        ldx     z:w_node
  .else
        lda     a:w_from,y
        eor     #$7fff
        cmp     a:w_biased_from,y
        bne     back_label
        lda     z:w_d0
        sec
        sbc     a:w_biased_from,y
  .endif
.endmacro
.macro WALK_PACKED_AXIAL_BACK_NUM
  .ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        lda     z:w_biased_to_dp,x
        sec
        sbc     z:w_d0
        ldx     z:w_node
  .else
        lda     a:w_biased_to,y
        sec
        sbc     z:w_d0
  .endif
.endmacro
.endif

.if WALK_UNROLL_BIAS
.macro WALK_BIAS_AXIS axis, first
        .local @Ordered, @BiasNext
        ; Sort once per sweep. A split still uses the original endpoints.
        lda     a:w_from+axis
        eor     #$7fff
.if WALK_CACHE_AXIAL_SPLIT
  .ifdef PLAYABLE_MAP_ID
        sta     z:w_axial_start+axis
  .else
        sta     a:w_axial_start+axis
  .endif
.elseif !.defined(PLAYABLE_E1M1_TRACE_LAYOUT)
        sta     a:w_biased_from+axis
.endif
  .ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        sta     z:w_biased_from_dp+axis
  .endif
        tay
        lda     a:w_to+axis
        eor     #$7fff
        cmp     w_biased_from_fast+axis
        bcs     @Ordered
.if !WALK_CACHE_AXIAL_SPLIT .and !.defined(PLAYABLE_E1M1_TRACE_LAYOUT)
        sta     a:w_biased_from+axis
.endif
  .ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        sta     z:w_biased_from_dp+axis
  .endif
        tya
.if WALK_CACHE_AXIAL_SPLIT .or (.defined(WALK_TRACE_EXIT_GUARD) .and WALK_TRACE_OBLIQUE_BOUND)
        sec
.endif
@Ordered:
.if !WALK_CACHE_AXIAL_SPLIT .and !.defined(PLAYABLE_E1M1_TRACE_LAYOUT)
        sta     a:w_biased_to+axis
.endif
  .ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        sta     z:w_biased_to_dp+axis
  .endif
.if WALK_CACHE_AXIAL_SPLIT .or (.defined(WALK_TRACE_EXIT_GUARD) .and WALK_TRACE_OBLIQUE_BOUND)
        ; Reverse bias preserves the unsigned gap between signed endpoints.
        sbc     w_biased_from_fast+axis
  .if WALK_CACHE_AXIAL_SPLIT
    .ifdef PLAYABLE_MAP_ID
        sta     z:w_axial_span+axis
    .else
        sta     a:w_axial_span+axis
    .endif
  .endif
.endif
.if .defined(WALK_TRACE_EXIT_GUARD) .and WALK_TRACE_OBLIQUE_BOUND
  .if first
        sta     z:w_oblique_negative_bound
  .else
        cmp     z:w_oblique_negative_bound
        bcc     @BiasNext
        sta     z:w_oblique_negative_bound
@BiasNext:
  .endif
.endif
.if .defined(POINT_SHOT) .and .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and .defined(PLAYABLE_MAP_ID)
        ; A already holds w_axial_span+axis across the oblique-bound update.
        ; ceil(span / 4) without overflowing for spans at the word limit.
        ; A zero span has no packed split, so its threshold is unused.
        dec
        lsr
        lsr
        inc
        sta     z:w_axial_quarter+axis
.endif
.endmacro
@Bias:
        WALK_BIAS_AXIS 4, 1
        WALK_BIAS_AXIS 2, 0
        WALK_BIAS_AXIS 0, 0
.delmacro WALK_BIAS_AXIS
.else
        ldx     #4
@Bias:
.if WALK_REGISTER_TRACE
        ; Sort once per sweep. A split still uses the original endpoints.
        lda     a:w_from,x
        eor     #$7fff
.if WALK_CACHE_AXIAL_SPLIT
  .ifdef PLAYABLE_MAP_ID
        sta     z:w_axial_start,x
  .else
        sta     a:w_axial_start,x
  .endif
.elseif !.defined(PLAYABLE_E1M1_TRACE_LAYOUT)
        sta     a:w_biased_from,x
.endif
  .ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        sta     z:w_biased_from_dp,x
  .endif
        lda     a:w_to,x
        eor     #$7fff
        cmp     w_biased_from_fast,x
        bcs     :+
        ldy     w_biased_from_fast,x
.if !WALK_CACHE_AXIAL_SPLIT .and !.defined(PLAYABLE_E1M1_TRACE_LAYOUT)
        sta     a:w_biased_from,x
.endif
  .ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        sta     z:w_biased_from_dp,x
  .endif
        tya
.if WALK_CACHE_AXIAL_SPLIT .or (.defined(WALK_TRACE_EXIT_GUARD) .and WALK_TRACE_OBLIQUE_BOUND)
        sec
.endif
:
.if !WALK_CACHE_AXIAL_SPLIT .and !.defined(PLAYABLE_E1M1_TRACE_LAYOUT)
        sta     a:w_biased_to,x
.endif
  .ifdef PLAYABLE_E1M1_TRACE_LAYOUT
        sta     z:w_biased_to_dp,x
  .endif
.if WALK_CACHE_AXIAL_SPLIT .or (.defined(WALK_TRACE_EXIT_GUARD) .and WALK_TRACE_OBLIQUE_BOUND)
        ; Reverse bias preserves the unsigned gap between signed endpoints.
        sbc     w_biased_from_fast,x
  .if WALK_CACHE_AXIAL_SPLIT
    .ifdef PLAYABLE_MAP_ID
        sta     z:w_axial_span,x
    .else
        sta     a:w_axial_span,x
    .endif
  .endif
.endif
.if .defined(WALK_TRACE_EXIT_GUARD) .and WALK_TRACE_OBLIQUE_BOUND
        cmp     z:w_oblique_negative_bound
        bcc     @BiasNext
        sta     z:w_oblique_negative_bound
@BiasNext:
.endif
.if .defined(POINT_SHOT) .and .defined(PLAYABLE_E1M1_TRACE_LAYOUT) .and .defined(PLAYABLE_MAP_ID)
        ; A already holds w_axial_span,x across the oblique-bound update.
        ; ceil(span / 4) without overflowing for spans at the word limit.
        ; A zero span has no packed split, so its threshold is unused.
        dec
        lsr
        lsr
        inc
        sta     z:w_axial_quarter,x
.endif
.else
        lda     a:w_from,x
        eor     #$8000
        sta     a:w_biased_from,x
        lda     a:w_to,x
        eor     #$8000
        sta     a:w_biased_to,x
.endif
        dex
        dex
        bpl     @Bias
.endif
.if .defined(WALK_TRACE_EXIT_GUARD) .and WALK_TRACE_OBLIQUE_BOUND
        lda     z:w_oblique_negative_bound
        cmp     #$5553                 ; 3*M+7 fits a word through $5552.
        bcs     @DisableObliqueBound    ; Also excludes signed delta wrapping.
        asl                            ; <= $5552 leaves carry clear.
        adc     z:w_oblique_negative_bound
        adc     #7                     ; First sum has no carry by the guard.
        .repeat 3
        lsr
        .endrepeat
        sta     z:w_oblique_front_bound
        eor     #$ffff                 ; Negative biased threshold for CMP.
        clc
        adc     #$8001
        bra     @SaveObliqueBound
@DisableObliqueBound:
        lda     #$8000                 ; Neither comparison can qualify.
        sta     z:w_oblique_front_bound
        lda     #0
@SaveObliqueBound:
        sta     z:w_oblique_negative_bound
.endif

.if WALK_Z_CUTS
        ; T[i] = min(i,8)*floor(span/8). No addition carries, even at $ffff.
        .assert WALK_T_ONE = 4096, error, "Z cuts need Q12 trace intervals"
        lda     z:w_axial_span+4
        lsr
        lsr
        lsr
        stz     z:w_z_cuts
        sta     z:w_z_cuts+2
        clc
        .repeat 7, I
        adc     z:w_z_cuts+2
        sta     z:w_z_cuts+4+2*I
        .endrepeat
        sta     z:w_z_cuts+18
        stz     z:w_z_low
        lda     #$ffff
        sta     z:w_z_high
.endif
