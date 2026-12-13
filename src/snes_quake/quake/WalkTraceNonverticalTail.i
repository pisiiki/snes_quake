; Use an authored mover-empty box for a prefix containing the live interval.
; The inset covers the rounded endpoint and the extra Q12 contact tick.
.define SHOT_MOVER_PREFIX_CHECKED $08
.define SHOT_MOVER_PREFIX_PROVEN $10
.define SHOT_MOVER_PREFIX_USED $20
.define SHOT_MOVER_PREFIX_STRIDE 16

.macro SHOT_MOVER_PREFIX_CHOOSE_CAP cap
        lda     #cap
        cmp     z:w_hi
        bcs     @MoverPrefixCandidate
.endmacro

.macro SHOT_MOVER_PREFIX_INDEX
        xba
        and     #$000f
        .repeat 4
          asl
        .endrepeat
        tax
.endmacro

@MoverPrefixFallback:
        jmp     @MoverTailFallback

@TryNonverticalMoverTail:
        lda     a:w_secret_tail_state
        bit     #SHOT_MOVER_PREFIX_CHECKED
        bne     @MoverPrefixKnown
        ora     #SHOT_MOVER_PREFIX_CHECKED
        sta     a:w_secret_tail_state
        stz     z:w_mover_prefix_proved
        stz     z:w_mover_prefix_rejected
        lda     a:w_from
        cmp     a:w_to
        bne     @MoverPrefixInitialize
        lda     a:w_from+2
        cmp     a:w_to+2
        beq     @MoverPrefixFallback
@MoverPrefixInitialize:
        lda     #WALK_T_ONE+1
        sta     z:w_mover_prefix_rejected
@MoverPrefixKnown:
        lda     z:w_mover_prefix_proved
        beq     @MoverPrefixChoose
        cmp     z:w_hi
        bcs     @MoverPrefixChecked
@MoverPrefixChoose:
        lda     z:w_hi
        cmp     z:w_mover_prefix_rejected
        bcs     @MoverPrefixFallback
        SHOT_MOVER_PREFIX_CHOOSE_CAP $0200
        SHOT_MOVER_PREFIX_CHOOSE_CAP $0400
        SHOT_MOVER_PREFIX_CHOOSE_CAP $0600
        SHOT_MOVER_PREFIX_CHOOSE_CAP $0800
        SHOT_MOVER_PREFIX_CHOOSE_CAP $0c00
        lda     #WALK_T_ONE
@MoverPrefixCandidate:
        cmp     z:w_mover_prefix_rejected
        bcs     @MoverPrefixFallback
        sta     z:w_mover_prefix_candidate
        jsr     @ProveMoverPrefix
        lda     z:w_mover_prefix_candidate
        bcs     :+
        sta     z:w_mover_prefix_rejected
        bra     @MoverPrefixFallback
:       sta     z:w_mover_prefix_proved
@MoverPrefixChecked:
        phx
        lda     a:w_secret_tail_state
        SHOT_MOVER_PREFIX_INDEX
        lda     f:@MoverPrefixBoxes+14,x
        xba
        and     #$00ff
        .repeat 3
          asl
        .endrepeat
        clc
        adc     z:w_sp
        cmp     #WALK_HULL_STACK_ENTRIES*8+1
        bcc     @MoverPrefixStackFits
@MoverPrefixReject:
        plx
        jmp     @MoverPrefixFallback
@MoverPrefixStackFits:
        lda     a:w_secret_tail_state
        bit     #SHOT_MOVER_PREFIX_USED
        bne     @MoverPrefixRepeat
        ; Keep room for subsequent world work before taking a large
        ; conservative charge. A miss can continue at the original node.
        lda     f:@MoverPrefixBoxes+12,x
        sta     z:w_mid
        tya
        sec
        sbc     z:w_mid
        bcc     @MoverPrefixReject
        cmp     #::PLAYABLE_SHOT_MOVER_PREFIX_RESERVE
        bcc     @MoverPrefixReject
        sta     z:w_mid
        lda     #SHOT_MOVER_PREFIX_USED
        tsb     a:w_secret_tail_state
        plx
        lda     z:w_mid
        jmp     @MoverTailCharge
@MoverPrefixRepeat:
        lda     f:@MoverPrefixBoxes+14,x
        and     #$00ff
        sta     z:w_mid
        plx
        tya
        sec
        sbc     z:w_mid
        jmp     @MoverTailCharge

; Every supported fraction uses at most two arithmetic shifts of the
; original delta. Their rounding error is under two Q3 units. A signed
; word delta moves at most eight more units in the extra Q12 contact tick.
.macro SHOT_MOVER_PREFIX_ENDPOINT axis, destination
        lda     a:w_to+axis
        sec
        sbc     a:w_from+axis
        bvs     @MoverPrefixProjectionMiss
        jsr     @ScaleMoverPrefixDelta
        clc
        adc     a:w_from+axis
        bvs     @MoverPrefixProjectionMiss
        sta     z:destination
.endmacro

.macro SHOT_MOVER_PREFIX_PROJECTED axis, endpoint, outside
        lda     z:endpoint
        sec
        sbc     f:@MoverPrefixBoxes+axis,x
        cmp     f:@MoverPrefixBoxes+6+axis,x
        bcs     outside
.endmacro

.macro SHOT_MOVER_PREFIX_CHECK axis, endpoint
        lda     a:w_from+axis
        sec
        sbc     f:@MoverPrefixBoxes+axis,x
        cmp     f:@MoverPrefixBoxes+6+axis,x
        bcs     @MoverPrefixNextBox
        SHOT_MOVER_PREFIX_PROJECTED axis, endpoint, @MoverPrefixNextBox
.endmacro

; Keep one box for the entire ray so the first visit charge also covers
; every later certified interval. A wider prefix rechecks only that box.
@ProveMoverPrefix:
        phx
        ldx     z:w_mover_prefix_candidate
        SHOT_MOVER_PREFIX_ENDPOINT 4, w_mid
        SHOT_MOVER_PREFIX_ENDPOINT 0, w_d0
        SHOT_MOVER_PREFIX_ENDPOINT 2, w_d1
        lda     a:w_secret_tail_state
        bit     #SHOT_MOVER_PREFIX_PROVEN
        beq     @MoverPrefixScan
        SHOT_MOVER_PREFIX_INDEX
        SHOT_MOVER_PREFIX_PROJECTED 4, w_mid, @MoverPrefixProjectionMiss
        SHOT_MOVER_PREFIX_PROJECTED 0, w_d0, @MoverPrefixProjectionMiss
        SHOT_MOVER_PREFIX_PROJECTED 2, w_d1, @MoverPrefixProjectionMiss
        sec
        plx
        rts
@MoverPrefixProjectionMiss:
        clc
        plx
        rts
@MoverPrefixScan:
        jsr     @FindMoverPrefixBox
        plx
        rts

@ScaleMoverPrefixDelta:
        cpx     #WALK_T_ONE
        beq     @MoverPrefixScaleDone
        cmp     #$8000
        ror
        cpx     #$0800
        beq     @MoverPrefixScaleDone
        sta     z:w_numerator
        cmp     #$8000
        ror
        cpx     #$0400
        beq     @MoverPrefixScaleDone
        cpx     #$0c00
        beq     @MoverPrefixScaleAdd
        cpx     #$0200
        bne     @MoverPrefixScaleThreeEighths
        cmp     #$8000
        ror
        rts
@MoverPrefixScaleThreeEighths:
        ; floor(delta/4) + floor(delta/8) stays within the Q3 inset.
        sta     z:w_numerator
        cmp     #$8000
        ror
@MoverPrefixScaleAdd:
        clc
        adc     z:w_numerator
@MoverPrefixScaleDone:
        rts

; The scan preserves the active interval and the remaining visits in Y.
@FindMoverPrefixBox:
        ldx     #0
@MoverPrefixLook:
        SHOT_MOVER_PREFIX_CHECK 4, w_mid
        SHOT_MOVER_PREFIX_CHECK 0, w_d0
        SHOT_MOVER_PREFIX_CHECK 2, w_d1
        tya
        sec
        sbc     #::PLAYABLE_SHOT_MOVER_PREFIX_RESERVE
        bcc     @MoverPrefixNextBox
        cmp     f:@MoverPrefixBoxes+12,x
        bcc     @MoverPrefixNextBox
        txa
        ; Cache the record index in bits 8..11, keeping bit 15 for retry.
        .repeat 4
          asl
        .endrepeat
        ora     #SHOT_MOVER_PREFIX_PROVEN
        tsb     a:w_secret_tail_state
        sec
        rts
@MoverPrefixNextBox:
        txa
        clc
        adc     #SHOT_MOVER_PREFIX_STRIDE
        tax
        cpx     #::PLAYABLE_SHOT_MOVER_PREFIX_BOXES*SHOT_MOVER_PREFIX_STRIDE
        bcc     @MoverPrefixLook
        clc
        rts
@MoverPrefixBoxes:
        .incbin "Data/PlayableShotMoverPrefixes.bin"
.assert *-@MoverPrefixBoxes = ::PLAYABLE_SHOT_MOVER_PREFIX_BOXES*SHOT_MOVER_PREFIX_STRIDE, error, "Point mover prefix table size changed"
.assert *-@MoverPrefixBoxes <= $100, error, "Point mover prefix offset must fit in one byte"

.delmacro SHOT_MOVER_PREFIX_CHOOSE_CAP
.delmacro SHOT_MOVER_PREFIX_INDEX
.delmacro SHOT_MOVER_PREFIX_CHECK
.delmacro SHOT_MOVER_PREFIX_ENDPOINT
.delmacro SHOT_MOVER_PREFIX_PROJECTED
.undefine SHOT_MOVER_PREFIX_CHECKED
.undefine SHOT_MOVER_PREFIX_PROVEN
.undefine SHOT_MOVER_PREFIX_USED
.undefine SHOT_MOVER_PREFIX_STRIDE
