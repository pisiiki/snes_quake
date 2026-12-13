.include "Data/PlayableShotFineSupport.i"
.assert SHOT_FINE_MAX_VISITS < 4096, error, "Fine support exceeds the visit budget"
.assert SHOT_FINE_MAX_STACK <= SHOT_HULL_STACK_ENTRIES, error, "Fine support exceeds the trace stack"
.assert SHOT_FINE_DIRECTORY_BYTES = 4*SHOT_FINE_HEIGHTS+2, error, "Fine support directory size changed"
.assert SHOT_FINE_KEY_BYTES = 2*SHOT_FINE_MASK_BYTES, error, "Fine support key count changed"
.assert PLAYABLE_FINE_FOOTING_BYTES = SHOT_FINE_DIRECTORY_BYTES+SHOT_FINE_KEY_BYTES+SHOT_FINE_MASK_BYTES+1, error, "Fine support image size changed"

ShotFineSupportDirectory = GSU_FLAT_FOOTING_TABLE
ShotFineSupportKeys = ShotFineSupportDirectory + SHOT_FINE_DIRECTORY_BYTES
ShotFineSupportMasks = ShotFineSupportKeys + SHOT_FINE_KEY_BYTES

; Return the whole four-child mask in bits 2–5 of A so the coarse memo can
; retain it even if the actor later crosses a child boundary in this cell.
ShotFineSupportLookup:
        lda     a:gr_foot_z
        FOOTING_CELL SHOT_FINE_MIN_Z, SHOT_FINE_SPAN_Z, @Miss
        ldx     a:qcg+QC_GLOBAL_SELF
        cpx     #QC_DOG_FIRST
        bcc     :+
        clc
        adc     #SHOT_FINE_HEIGHTS
:
        asl
        tax
        lda     f:ShotFineSupportDirectory+2,x
        sta     z:support_y
        lda     f:ShotFineSupportDirectory,x
        cmp     z:support_y
        beq     @Miss
        sta     z:support_x
        lda     a:gr_move_q3
        FOOTING_CELL SHOT_FINE_MIN_X, SHOT_FINE_SPAN_X, @Miss
        xba
        sta     z:support_end
        lda     a:gr_move_q3+2
        FOOTING_CELL SHOT_FINE_MIN_Y, SHOT_FINE_SPAN_Y, @Miss
        ora     z:support_end
        sta     z:support_end
@Search:
        lda     z:support_x
        cmp     z:support_y
        bcs     @Miss
        clc
        adc     z:support_y
        lsr
        and     #$fffe
        tax
        lda     f:ShotFineSupportKeys,x
        cmp     z:support_end
        beq     @Found
        bcc     @Higher
        stx     z:support_y
        bra     @Search
@Higher:
        inx
        inx
        stx     z:support_x
        bra     @Search
@Found:
        txa
        lsr
        tax
        lda     f:ShotFineSupportMasks,x
        and     #$003c
        rts
@Miss:
        lda     #0
        rts

ShotFineSupportMemoChild:
        lda     a:qce+FOOTING_MEMO_Z,x
        bit     #FOOTING_FINE_MEMO_VALID
        bne     ShotFineSupportChild
        jsr     ShotFineSupportLookup
        ora     #FOOTING_FINE_MEMO_VALID
        sta     z:support_x
        ldx     a:qcg+QC_GLOBAL_SELF
        lda     a:qce+FOOTING_MEMO_Z,x
        ora     z:support_x
        sta     a:qce+FOOTING_MEMO_Z,x
ShotFineSupportChild:
        and     #$003c
        beq     @Miss
        sta     z:support_x
        ldx     #0
        lda     a:gr_move_q3+2
        bit     #$0040
        beq     :+
        ldx     #4
:
        lda     a:gr_move_q3
        bit     #$0040
        beq     :+
        inx
        inx
:
        lda     f:ShotFineChildBits,x
        bit     z:support_x
        beq     @Miss
        sec
        rts
@Miss:
        clc
        rts

ShotFineChildBits:
        .word 4, 8, 16, 32
.assert *-ShotFineSupportLookup <= 256, error, "Fine support lookup exceeds its CPU reservation"
