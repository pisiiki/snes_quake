.ifdef PLAYABLE_SHOT_PAIR_INTERVAL_NODE

; The complete proof reduces both Q3 endpoints to the same 19-node path.
; All interval boundaries have a zero low byte, so only read high bytes.
ShotResumePair:
        sep     #$20
        .a8
        ldx     #0
        jsr     ShotPairEndpoint
        bcs     @Root
        ldx     #6
        jsr     ShotPairEndpoint
        bcs     @Root
.ifdef PLAYABLE_SHOT_PAIR_DEEP_NODE
        ; The parent path already established the lower Y and both Z bounds.
        ; These sorted reverse-biased endpoints prove the three tighter edges.
        lda     z:w_biased_from_dp+1
        cmp     #PLAYABLE_SHOT_PAIR_DEEP_X_FROM_MIN
        bcc     @Base
        lda     z:w_biased_to_dp+1
        cmp     #PLAYABLE_SHOT_PAIR_DEEP_X_TO_LIMIT
        bcs     @Base
        lda     z:w_biased_from_dp+3
        cmp     #PLAYABLE_SHOT_PAIR_DEEP_Y_FROM_MIN
        bcc     @Base
        rep     #$20
        .a16
        ldy     #PLAYABLE_SHOT_PAIR_DEEP_VISITS
  .ifdef PLAYABLE_E1M1_SHOT_COMPILED
        jml     ::ShotCompiled::PairDeep
  .else
        lda     #PLAYABLE_SHOT_PAIR_DEEP_NODE
        rtl
  .endif
@Base:
        .a8
.endif
        rep     #$20
        .a16
        ldy     #PLAYABLE_SHOT_PAIR_VISITS
.ifdef PLAYABLE_E1M1_SHOT_COMPILED
        jml     ::ShotCompiled::PairInterval
.else
        lda     #PLAYABLE_SHOT_PAIR_INTERVAL_NODE
        rtl
.endif
@Root:
        rep     #$20
.ifdef PLAYABLE_E1M1_SHOT_COMPILED
        jml     ::ShotCompiled::Root
.else
        lda     #PLAYABLE_SHOT_HULL_ROOT
        rtl
.endif

ShotPairEndpoint:
        .a8
        lda     a:w_from+1,x
        clc
        adc     #.hibyte(-PLAYABLE_SHOT_PAIR_INTERVAL_X_MIN)
        cmp     #.hibyte(PLAYABLE_SHOT_PAIR_INTERVAL_X_MAX-PLAYABLE_SHOT_PAIR_INTERVAL_X_MIN)
        bcs     @Outside
        sta     z:w_mid
        lda     a:w_from+3,x
        ; The successful X bound left carry clear.
        adc     #.hibyte(-PLAYABLE_SHOT_PAIR_INTERVAL_Y_MIN)
        cmp     #.hibyte(PLAYABLE_SHOT_PAIR_INTERVAL_Y_MAX-PLAYABLE_SHOT_PAIR_INTERVAL_Y_MIN)
        bcs     @Outside
        cmp     #.hibyte(PLAYABLE_SHOT_PAIR_INTERVAL_Y_SPLIT-PLAYABLE_SHOT_PAIR_INTERVAL_Y_MIN)
        bcs     @Z
        lda     z:w_mid
        cmp     #.hibyte(PLAYABLE_SHOT_PAIR_INTERVAL_X_MIN_LOW_Y-PLAYABLE_SHOT_PAIR_INTERVAL_X_MIN)
        bcc     @Outside
@Z:
        lda     a:w_from+5,x
        ; Both routes to this check leave carry set.
        adc     #(.hibyte(-PLAYABLE_SHOT_PAIR_INTERVAL_Z_MIN)-1)
        cmp     #.hibyte(PLAYABLE_SHOT_PAIR_INTERVAL_Z_MAX-PLAYABLE_SHOT_PAIR_INTERVAL_Z_MIN)
        bcs     @Outside
        cmp     #.hibyte(PLAYABLE_SHOT_PAIR_INTERVAL_Z_SPLIT-PLAYABLE_SHOT_PAIR_INTERVAL_Z_MIN)
        bcc     @Return
        lda     z:w_mid
        cmp     #.hibyte(PLAYABLE_SHOT_PAIR_INTERVAL_X_MAX_HIGH_Z-PLAYABLE_SHOT_PAIR_INTERVAL_X_MIN)
@Return:
        rts
@Outside:
        sec
        rts
        .a16

.else

.assert PLAYABLE_SHOT_PAIR_X_CELLS = 10, error, "Point prefix X stride changed"
.assert PLAYABLE_SHOT_PAIR_Z_CELLS = 4, error, "Point prefix Z stride changed"

; Called by JML from the original vertical lookup. Keep its JSL return frame,
; and leave the full visit budget in Y until both endpoints are in range.
ShotResumePair:
        ldx     #0
        jsr     ShotPairEndpoint
        bcs     @Root
        beq     @Root
        sta     z:w_d0
        ldx     #6
        jsr     ShotPairEndpoint
        bcs     @Root
        cmp     z:w_d0
        bne     @Root
        tax
        ldy     #PLAYABLE_SHOT_PAIR_VISITS
        lda     f:ShotPairNodes,x
        rtl
@Root:
        lda     #PLAYABLE_SHOT_HULL_ROOT
        rtl

.macro SHOT_PAIR_AXIS offset, minimum, cells, outside
        lda     a:w_from+offset,x
        sec
        sbc     #.loword(minimum * $0800)
        cmp     #(cells * $0800)
        bcs     outside
        xba
        and     #$00f8                 ; Cell number times eight.
.endmacro

ShotPairEndpoint:
        SHOT_PAIR_AXIS 2, PLAYABLE_SHOT_PAIR_Y_MIN, PLAYABLE_SHOT_PAIR_Y_CELLS, @Outside
        sta     z:w_mid
        asl
        asl
        adc     z:w_mid                ; Y cell times 40, with carry clear.
        sta     z:w_mid
        SHOT_PAIR_AXIS 0, PLAYABLE_SHOT_PAIR_X_MIN, PLAYABLE_SHOT_PAIR_X_CELLS, @Outside
        lsr
        adc     z:w_mid                ; Add X cell times four.
        sta     z:w_mid
        SHOT_PAIR_AXIS 4, PLAYABLE_SHOT_PAIR_Z_MIN, PLAYABLE_SHOT_PAIR_Z_CELLS, @Outside
        lsr
        lsr
        lsr
        adc     z:w_mid
        tax
        lda     f:ShotPairCells,x
        and     #$00ff
@Outside:
        rts
.delmacro SHOT_PAIR_AXIS

ShotPairCells:
        .incbin "Data/PlayableShotPair.bin"
        .assert *-ShotPairCells = PLAYABLE_SHOT_PAIR_BYTES, error, "Point prefix asset length changed"
ShotPairNodes = ShotPairCells + PLAYABLE_SHOT_PAIR_CELL_BYTES

.endif
.ifdef PLAYABLE_E1M1_SHOT_COMPILED
        .include "Data/PlayableShotCompiled.i"
.endif
