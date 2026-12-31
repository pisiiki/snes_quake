; Same-side pairs keep the node in X and never spill the node or plane.
  .ifdef ::PLAYABLE_E1M2_INDEXED_MOVERS
        ; The node marker is now an unsigned index into an axis-specific
        ; page. The real plane at +6 stays available for split handling.
        tay
        cmp     #$8100
        bcc     @MoverX
        cmp     #$8200
        bcc     @MoverY
    .ifdef ::PLAYABLE_E1M2_MOVER_GROUPS
        cmp     #$8300
        bcc     @MoverZ
        jmp     @MoverGroupGate
    .endif
@MoverZ:
  .else
        bpl     @MoverX
        cmp     #$a000
        bcc     @MoverY
  .endif
.repeat 3, I
  .if I = 1
@MoverY:
  .elseif I = 2
@MoverX:
  .endif
  .ifdef ::PLAYABLE_E1M2_INDEXED_MOVERS
    .ifdef POINT_SHOT
        .assert qc_e1m2_threshold_q3 >= $8200, lderror, "Q3 indexed load crosses DB"
        lda     a:qc_e1m2_threshold_q3-$8200+I*$100,y
    .else
        .assert qc_e1m2_threshold_q4 >= $8200, lderror, "Q4 indexed load crosses DB"
        lda     a:qc_e1m2_threshold_q4-$8200+I*$100,y
    .endif
  .else
        ; Convert the original eight-byte plane offset to a cached word.
        and     #WALK_PLANE_OFFSET
        lsr
        lsr
        tay
    .ifdef POINT_SHOT
        lda     a:qc_e1m2_threshold_q3-QC_E1M2_Q3_FIRST,y
    .else
        lda     a:qc_e1m2_threshold_q4-QC_E1M2_Q4_FIRST,y
    .endif
  .endif
        cmp     w_biased_from_fast+4-2*I
        bcc     @MoverBack
        cmp     w_biased_to_fast+4-2*I
        bcs     @MoverFront
        ldy     #(4-2*I)
  .if I <> 2
        bra     @MoverSplit
  .endif
.endrepeat
@MoverSplit:
        .assert WALK_DIRECT_AXIAL_SPLIT, error, "Mover split requires packed axial distances"
  .if !WALK_DEFER_E1M2
        stx     z:w_node
        sta     z:w_d0
        lda     f:WalkHullData+6,x
        sta     z:w_plane
  .endif
        jmp     @PackedAxialSplit
@MoverBack:
        ldy     z:w_limit
        jmp     @FastBack
@MoverFront:
        ldy     z:w_limit
        jmp     @FastFront
