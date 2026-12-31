; Certified Q4 flat-floor rectangles prove an empty horizontal sweep and
; an immediate upward floor normal on the stock 18-unit drop for E1M1 actors.
.pushseg
.segment "BSP_CPU_FOOTING_LOOKUP"
E1M1WalkFloorTable:
        .incbin "Data/PlayableE1M1WalkFloor.bin"
E1M1WalkFloorZ = E1M1WalkFloorTable
E1M1WalkFloorRows = E1M1WalkFloorTable + PLAYABLE_E1M1_WALK_FLOOR_Z_BYTES
; Share only the post-death gib lifetime word (offset 400) on living actors.
; Living actors never enter GibAdvance (gated by GIB_ROW bit 15 at offset 402),
; ThrowHead overwrites offset 400 unconditionally, and Backpacks start at 402.
E1M1_FLOOR_BOX = 400
.ifdef FOOTING_MEMO_Z
.assert FOOTING_MEMO_Z+2 <= E1M1_FLOOR_BOX, error, "E1M1 floor memo overlaps footing memo"
.endif
.ifdef PACK_LIFE
.assert E1M1_FLOOR_BOX+2 <= PACK_LIFE, error, "E1M1 floor memo overlaps backpack life"
.endif
.ifdef GIB_RECORDS
.assert E1M1_FLOOR_BOX = GIB_RECORDS, error, "E1M1 floor memo must stay on the post-death gib lifetime word"
.endif

E1M1WalkFloor:
        .assert *-E1M1WalkFloorTable = PLAYABLE_E1M1_WALK_FLOOR_BYTES, error, "E1M1 walk floor length changed"
        .assert (PLAYABLE_E1M1_WALK_FLOOR_BYTES - PLAYABLE_E1M1_WALK_FLOOR_Z_BYTES) .mod 10 = 0, error, "E1M1 walk floor needs whole 10-byte rows"
        .assert PLAYABLE_E1M1_WALK_FLOOR_Z_BYTES .mod 6 = 0, error, "E1M1 walk floor Z directory needs whole 6-byte entries"
        .assert GRUNT_STEP = 18*16, error, "Floor certificate requires the stock drop"
        RW_assume a16i16
        ldy     a:qcg+QC_GLOBAL_SELF
E1M1WalkFloorForY:
        ldx     a:qce+E1M1_FLOOR_BOX,y
        lda     a:gr_move_base+4
        cmp     f:E1M1WalkFloorRows,x
        bne     @FindZ
        .repeat 2, axis
          .repeat 2, endpoint
            .if endpoint = 0
              lda a:gr_move_base+2*axis
            .else
              lda a:gr_move_target+2*axis
            .endif
            sec
            sbc f:E1M1WalkFloorRows+2+4*axis,x
            cmp f:E1M1WalkFloorRows+4+4*axis,x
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
        cmp     f:E1M1WalkFloorZ,x
        beq     @ZFound
        bcc     @Miss
        txa
        adc     #5                      ; C=1 from CMP; adds 6.
        tax
        lda     a:gr_move_base+4
        cpx     #PLAYABLE_E1M1_WALK_FLOOR_Z_BYTES
        bcc     @ZLoop
@Miss:
        clc
        rtl
@ZFound:
        lda     f:E1M1WalkFloorZ+4,x
        sta     z:w_d1
        lda     f:E1M1WalkFloorZ+2,x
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
            sbc f:E1M1WalkFloorRows+2+4*axis,x
            cmp f:E1M1WalkFloorRows+4+4*axis,x
            bcs @NextRow
          .endrepeat
        .endrepeat
        txa
        sta     a:qce+E1M1_FLOOR_BOX,y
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
