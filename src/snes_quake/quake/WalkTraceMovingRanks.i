; A holds the packed rank and axis. X and Y are the node and visit budget.
.pushseg
.segment "CODE"
.assert .loword(WalkMovingRanks) >= $C300, lderror, "WalkMovingRanks below tag base"
.macro WALK_RANKED_SIDE axis
        stx     z:w_node
        tax
        lda     f:WalkMovingRanks - ($C100 + axis * 128),x
        ldx     z:w_node
        cmp     z:w_biased_to_dp+axis
        bcs     @RankedFront
        cmp     z:w_biased_from_dp+axis
        bcc     @RankedBack
        sty     z:w_limit
        ldy     #axis
        bra     @RankedSplit
.endmacro

@RankedMover:
        cmp     #$C200
        bcc     @RankedX
        cmp     #$C300
        bcc     @RankedY
@RankedZ:
        WALK_RANKED_SIDE 4
@RankedY:
        WALK_RANKED_SIDE 2
@RankedX:
        WALK_RANKED_SIDE 0
@RankedFront:
        jml     @FastFront
@RankedBack:
        jml     @FastBack
@RankedSplit:
        sta     z:w_d0
        lda     f:WalkHullData+6,x
        sta     z:w_plane
        jml     @PackedAxialSplit
.delmacro WALK_RANKED_SIDE
.popseg
