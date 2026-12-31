; The same Q3 boxes prove a hit for an edge ray or every point of
; an actor's footprint within the first half of the 36-unit drop.
.pushseg
.ifdef PLAYABLE_E1M2_FOOTING_Z_SPAN
  .ifdef PLAYABLE_E1M2_SHOT_RESUME
.segment "BSP_CPU_FOOTING_LOOKUP"
  .else
.segment "BSP_CPU_WALK_RUN"
  .endif
E1M2FootingTable:
        .incbin "Data/PlayableE1M2Footing.bin"
E1M2FootingZStart = E1M2FootingTable
E1M2FootingZEnd = E1M2FootingTable + PLAYABLE_E1M2_FOOTING_Z_SPAN
E1M2FootingRows = E1M2FootingTable + PLAYABLE_E1M2_FOOTING_ROWS_OFFSET
E1M2_FOOT_Z = 394
E1M2_FOOT_BOX = 396
.ifdef GR_NEXT_POSE
.assert GR_NEXT_POSE+2 <= E1M2_FOOT_Z, error, "E1M2 footing memo overlaps roster links"
.endif
.ifdef PLAYABLE_ACTOR_FIELD_END
.assert PLAYABLE_ACTOR_FIELD_END <= E1M2_FOOT_Z, error, "E1M2 footing memo overlaps actor fields"
.endif
.assert E1M2_FOOT_BOX+2 <= QC_PUSHER_FRACTION, error, "E1M2 footing memo overlaps pusher fields"
        .assert *-E1M2FootingTable = PLAYABLE_E1M2_FOOTING_BYTES, error, "E1M2 footing length changed"
        .assert (PLAYABLE_E1M2_FOOTING_BYTES - PLAYABLE_E1M2_FOOTING_ROWS_OFFSET) .mod 8 = 0, error, "E1M2 footing needs whole 8-byte rows"
E1M2Corner:
        ; A previous full-footprint hit can certify a corner in the same
        ; height band. Skip the table scan on a miss and trace normally.
        RW_assume a16i16
        stz     z:w_d0
        lda     a:w_from
        sta     z:w_d0_high
        lda     a:w_from+2
        sta     z:w_d1_high
        bra     :+
E1M2Footing:
        RW_assume a16i16
        sta     z:w_d0                  ; Radius in Q3, zero for edge friction.
        ; Rows in each Z band are sorted by x_lo ascending and lie within
        ; [-24576, 24576] Q3, so (w_from - r) - x_lo < 0 terminates the band.
        lda     a:w_from
        sec
        sbc     z:w_d0
        sta     z:w_d0_high
        lda     a:w_from+2
        sec
        sbc     z:w_d0
        sta     z:w_d1_high
        asl     z:w_d0                  ; 2 * radius
        beq     @Lookup
        ; Monster calls pass radius > 0 with Y = qcg+QC_GLOBAL_SELF.
:
        lda     a:w_from+4
        and     #$fff0
        ora     #1
        cmp     a:qce+E1M2_FOOT_Z,y
        bne     @MemoMiss
        ldx     a:qce+E1M2_FOOT_BOX,y
        lda     z:w_d0_high
        sec
        sbc     f:E1M2FootingRows,x
        bmi     @MemoMiss
        clc
        adc     z:w_d0
        cmp     f:E1M2FootingRows+2,x
        bcs     @MemoMiss
        lda     z:w_d1_high
        sec
        sbc     f:E1M2FootingRows+4,x
        bmi     @MemoMiss
        clc
        adc     z:w_d0
        cmp     f:E1M2FootingRows+6,x
        bcs     @MemoMiss
        QC_YIELD_COORDINATE_STREAM
        sec
        rtl
@MemoMiss:
        lda     z:w_d0
        bne     @Lookup
        clc
        rtl
@Lookup:
        lda     a:w_from+4
        and     #$fff0
        sec
        sbc     #.loword(PLAYABLE_E1M2_FOOTING_Z_MIN)
        lsr
        lsr
        lsr                             ; (z_q3 - z_min_q3) / 8 = 2 * z_idx
        cmp     #PLAYABLE_E1M2_FOOTING_Z_SPAN
        bcs     @Miss
        tax
        phb
        phk
        plb
        lda     a:.loword(E1M2FootingZEnd),x
        sta     z:w_d1
        lda     a:.loword(E1M2FootingZStart),x
        cmp     z:w_d1
        bcs     @MissPop
        tax
@Row:
        lda     z:w_d0_high
        sec
        sbc     a:.loword(E1M2FootingRows),x
        bmi     @MissPop
        clc
        adc     z:w_d0
        cmp     a:.loword(E1M2FootingRows)+2,x
        bcs     @Next
        lda     z:w_d1_high
        sec
        sbc     a:.loword(E1M2FootingRows)+4,x
        bmi     @Next
        clc
        adc     z:w_d0
        cmp     a:.loword(E1M2FootingRows)+6,x
        bcs     @Next
        plb
        lda     z:w_d0
        beq     @HitDone
        lda     a:w_from+4
        and     #$fff0
        ora     #1
        sta     a:qce+E1M2_FOOT_Z,y
        txa
        sta     a:qce+E1M2_FOOT_BOX,y
@HitDone:
        QC_YIELD_COORDINATE_STREAM
        sec
        rtl
@Next:
        txa
        clc
        adc     #8
        tax
        cmp     z:w_d1
        bcc     @Row
@MissPop:
        plb
@Miss:
        clc
        rtl
.else
.segment "BSP_CPU_WALK_RUN"
E1M2FootingRows:
        .incbin "Data/PlayableE1M2Footing.bin"
E1M2Footing:
        .assert *-E1M2FootingRows = PLAYABLE_E1M2_FOOTING_BYTES, error, "E1M2 footing length changed"
        .assert PLAYABLE_E1M2_FOOTING_BYTES .mod 10 = 0, error, "E1M2 footing needs whole rows"
        RW_assume a16i16
        sta     z:w_d0                  ; Radius in Q3, zero for edge friction.
        lda     a:w_from+4
        and     #$fff0
        sta     z:w_d1
        ldx     #0
@Row:
        lda     z:w_d1
        cmp     f:E1M2FootingRows,x
        bne     @Next
        .repeat 2, axis
        lda     a:w_from+2*axis
        sec
        sbc     f:E1M2FootingRows+2+4*axis,x
        cmp     z:w_d0
        bcc     @Next
        clc
        adc     z:w_d0
        bcs     @Next                   ; A wrapped negative offset is outside.
        cmp     f:E1M2FootingRows+4+4*axis,x
        bcs     @Next
        .endrepeat
        QC_YIELD_COORDINATE_STREAM
        sec
        rtl
@Next:
        txa
        clc
        adc     #10
        tax
        cmp     #PLAYABLE_E1M2_FOOTING_BYTES
        bcc     @Row
        clc
        rtl
.endif
.popseg
