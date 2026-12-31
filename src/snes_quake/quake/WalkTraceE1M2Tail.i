; Only the first inline root enters here. Both endpoints must lie in
; the same proven cell. Pending intervals resume through the normal pop,
; which restores the entering plane, fraction bounds and remaining visits.
        .assert WALK_HULL_STACK_ENTRIES >= 64, error, "Insufficient inline stack"
@TestTail:
        lda     a:w_tail_charge
        bmi     @TailMiss
        bne     @TailAgain
        cpy     #2049
        bcc     @TailMiss
        bra     @TailSegment
@TailAgain:
        cpy     #129
        bcc     @TailMiss
        tya
        sbc     #128
.if (.defined(POINT_SHOT) .and .defined(::PLAYABLE_CASTLE_CLEAR_BOXES)) .or (!.defined(POINT_SHOT) .and .defined(::PLAYABLE_CASTLE_WALK_BOXES))
        jmp     @TailBudget
.else
        bra     @TailBudget
.endif
@TailReject:
.if .defined(POINT_SHOT) .and .defined(::PLAYABLE_CASTLE_CLEAR_BOXES)
        ; A longer point trace may still fit a certified multi-cell box.
        jsl     ::TryE1M2PointBoxes
        bcc     :+
        jmp     @TailCertified
:
.elseif (!.defined(POINT_SHOT)) .and .defined(::PLAYABLE_CASTLE_WALK_BOXES)
        ; A walk step crossing a cell boundary may still fit a certified 3D box.
        jsl     ::TryE1M2WalkBoxes
        bcc     :+
        jmp     @TailCertified
:
.endif
.ifdef ::PLAYABLE_E1M2_MOVER_GROUPS
        lda     #$8000
        sta     a:w_tail_charge         ; Whole-tail disabled; group skips remain active.
@TailMiss:
        ldx     #E1M2_TAIL_ROOT
  .ifdef POINT_SHOT
    .ifdef ::PLAYABLE_CASTLE_CLEAR_BOXES
        jsl     ::TryE1M2ShotPrefix
    .else
        jsl     ::TryE1M2ShotGroupSkip
    .endif
  .else
        jsl     ::TryE1M2WalkGroupSkip
  .endif
        bcc     :+
        jmp     @GroupSkipTarget
:       lda     f:WalkHullData,x
        and     #$fbff
        jmp     @LoadMover
.else
        dec     a:w_tail_charge         ; Unchecked (0) becomes disabled (-1).
@TailMiss:
        ldx     #E1M2_TAIL_ROOT
  .ifdef ::PLAYABLE_E1M2_INDEXED_MOVERS
        lda     f:WalkHullData,x
  .endif
        jmp     @LoadMover
.endif
@TailSegment:
        lda     a:w_from
        eor     a:w_to
        sta     z:w_d0
        lda     a:w_from+2
        eor     a:w_to+2
        ora     z:w_d0
        and     #($ffff << (8+E1M2_CELL_SHIFT)) & $ffff
        bne     @TailReject
        lda     a:w_from+4
        eor     a:w_to+4
        and     #($ffff << (7+E1M2_CELL_SHIFT)) & $ffff
        bne     @TailReject

        ; Eight Z slabs from -512 to +512. X and Y span [-2048,2048).
        lda     a:w_from+4
        clc
        adc     #(512 << E1M2_CELL_SHIFT)
        cmp     #(1024 << E1M2_CELL_SHIFT)
        bcs     @TailReject
        xba
        and     #$00ff
        .repeat E1M2_CELL_SHIFT-1
        lsr
        .endrepeat
        tax
        lda     f:::E1M2TailBits,x
        and     #$00ff
        sta     z:w_d0
        .repeat 2, I
        lda     a:w_from+2-2*I
  .ifdef POINT_SHOT
        clc
        adc     #$4000
        bmi     @TailReject
        asl
  .endif
        xba
        and     #$00f0
  .if I = 0
        sta     z:w_d1
  .else
        .repeat 4
        lsr
        .endrepeat
        ora     z:w_d1
  .endif
        .endrepeat
.ifdef POINT_SHOT
        eor     #$0088                  ; Remove the two Q3 range biases.
.endif
        tax
        lda     f:::E1M2TailColumns,x
        and     z:w_d0
        bne     @TailCertified
        jmp     @TailReject
        ; The first charge covers all possible splits for the entire
        ; segment. Later disjoint intervals pay only the longest path
        ; through each model. The root visit already pays for EMPTY.
@TailCertified:
        tya
        sec
        sbc     #2048
@TailBudget:
        ldx     z:w_sp
        cpx     #(WALK_HULL_STACK_ENTRIES-64)*8+1
        bcc     :+
        jmp     @TailMiss
:       tay
        sta     a:w_tail_charge         ; Positive means proved and charged.
        jmp     @Empty
.ifdef ::PLAYABLE_E1M2_MOVER_GROUPS
@MoverGroupGate:
  .ifdef POINT_SHOT
        jsl     ::TryE1M2ShotGroupSkip
  .else
        jsl     ::TryE1M2WalkGroupSkip
  .endif
        bcs     @GroupSkipTarget
        lda     f:WalkHullData,x
        and     #$fbff
        tay
        jmp     @MoverZ
@GroupSkipTarget:
        ldy     z:w_limit
        cmp     #$ffff
        bne     :+
        jmp     @Empty
:       jmp     @Visit
.endif
