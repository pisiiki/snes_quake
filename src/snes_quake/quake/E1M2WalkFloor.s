; Certified Q4 flat-floor rectangles prove an empty horizontal sweep and
; an immediate upward floor normal on the stock 18-unit drop for E1M2 actors.
.pushseg
.segment "BSP_CPU_FOOTING_LOOKUP"
E1M2WalkFloorTable:
        .incbin "Data/PlayableE1M2WalkFloor.bin"
E1M2WalkFloorZ = E1M2WalkFloorTable
E1M2WalkFloorRows = E1M2WalkFloorTable + PLAYABLE_E1M2_WALK_FLOOR_Z_BYTES
E1M2_FLOOR_BOX = 398
.ifdef E1M2_FOOT_BOX
.assert E1M2_FOOT_BOX+2 <= E1M2_FLOOR_BOX, error, "E1M2 floor memo overlaps footing memo"
.endif
.assert E1M2_FLOOR_BOX+2 <= QC_PUSHER_FRACTION, error, "E1M2 floor memo overlaps pusher fields"

E1M2WalkFloor:
        .assert *-E1M2WalkFloorTable = PLAYABLE_E1M2_WALK_FLOOR_BYTES, error, "E1M2 walk floor length changed"
        .assert (PLAYABLE_E1M2_WALK_FLOOR_BYTES - PLAYABLE_E1M2_WALK_FLOOR_Z_BYTES) .mod 10 = 0, error, "E1M2 walk floor needs whole 10-byte rows"
        .assert PLAYABLE_E1M2_WALK_FLOOR_Z_BYTES .mod 6 = 0, error, "E1M2 walk floor Z directory needs whole 6-byte entries"
        .assert GRUNT_STEP = 18*16, error, "Floor certificate requires the stock drop"
        RW_assume a16i16
        ldy     a:qcg+QC_GLOBAL_SELF
E1M2WalkFloorForY:
        ldx     a:qce+E1M2_FLOOR_BOX,y
        lda     a:gr_move_base+4
        cmp     f:E1M2WalkFloorRows,x
        bne     @FindZ
        .repeat 2, axis
          .repeat 2, endpoint
            .if endpoint = 0
              lda a:gr_move_base+2*axis
            .else
              lda a:gr_move_target+2*axis
            .endif
            sec
            sbc f:E1M2WalkFloorRows+2+4*axis,x
            cmp f:E1M2WalkFloorRows+4+4*axis,x
            bcs @FindZ
          .endrepeat
        .endrepeat
@Hit:
        QC_YIELD_COORDINATE_STREAM
        lda     a:gr_move_base+4
        sta     a:gr_move_target+4
        inc     a:w_impacts
        sec
        rtl
@FindZ:
        lda     a:gr_move_base+4
        ldx     #0
@ZLoop:
        cmp     f:E1M2WalkFloorZ,x
        beq     @ZFound
        bcc     @Miss
        txa
        adc     #5                      ; C=1 from CMP; adds 6.
        tax
        lda     a:gr_move_base+4
        cpx     #PLAYABLE_E1M2_WALK_FLOOR_Z_BYTES
        bcc     @ZLoop
@Miss:
        clc
        rtl
@ZFound:
        lda     f:E1M2WalkFloorZ+4,x
        sta     z:w_d1
        lda     f:E1M2WalkFloorZ+2,x
        tax
@Row:
        .repeat 2, axis
          .repeat 2, endpoint
            .if endpoint = 0
              lda a:gr_move_base+2*axis
            .else
              lda a:gr_move_target+2*axis
            .endif
            sec
            sbc f:E1M2WalkFloorRows+2+4*axis,x
            cmp f:E1M2WalkFloorRows+4+4*axis,x
            bcs @NextRow
          .endrepeat
        .endrepeat
        txa
        sta     a:qce+E1M2_FLOOR_BOX,y
        bra     @Hit
@NextRow:
        txa
        clc
        adc     #10
        tax
        cmp     z:w_d1
        bcc     @Row
        clc
        rtl
.popseg
