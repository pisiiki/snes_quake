; A real center hit cannot exceed the shared start height. A corner
; certified to hit within half the 36-unit trace always meets that bound.
.include "Data/PlayableShotCornerSupport.i"
.assert SHOT_CORNER_MAX_VISITS < 4096, error, "Corner support exceeds the visit budget"
.assert SHOT_CORNER_MAX_STACK <= SHOT_HULL_STACK_ENTRIES, error, "Corner support exceeds the trace stack"
.assert SHOT_CORNER_DIRECTORY_BYTES = SHOT_CORNER_SPAN_Z / 128 + 1, error, "Corner support directory size changed"
.assert SHOT_CORNER_RECTANGLE_BYTES < 1024, error, "Corner support row offsets exceed a byte"

ShotCornerSupportCertificate:
        lda     a:w_from+4
        FOOTING_CELL SHOT_CORNER_MIN_Z, SHOT_CORNER_SPAN_Z, @Trace
        tax
        lda     f:ShotCornerSupportDirectory+1,x
        and     #$00ff
        asl
        asl
        sta     z:support_end
        lda     f:ShotCornerSupportDirectory,x
        and     #$00ff
        asl
        asl
        cmp     z:support_end
        beq     @Trace
        tay
        lda     a:w_from
        FOOTING_CELL SHOT_CORNER_MIN_X, SHOT_CORNER_SPAN_X, @Trace
        sta     z:support_x
        lda     a:w_from+2
        FOOTING_CELL SHOT_CORNER_MIN_Y, SHOT_CORNER_SPAN_Y, @Trace
        sta     z:support_y
        tyx
        RW      a8
@Rectangle:
        lda     f:ShotCornerSupportRectangles,x
        cmp     z:support_x
        beq     :+
        bcs     @Trace8
:
        lda     f:ShotCornerSupportRectangles+1,x
        cmp     z:support_x
        bcc     @Next
        lda     f:ShotCornerSupportRectangles+2,x
        cmp     z:support_y
        beq     :+
        bcs     @Next
:
        lda     f:ShotCornerSupportRectangles+3,x
        cmp     z:support_y
        bcc     @Next
        RW      a16
        QC_YIELD_COORDINATE_STREAM
        sec
        rtl
@Next:
        RW_assume a8
        .repeat 4
        inx
        .endrepeat
        cpx     z:support_end
        bcc     @Rectangle
@Trace8:
        RW_assume a8
        RW      a16
@Trace:
  .ifdef PLAYABLE_E1M1_FOOTING_BAND
        jml     FootingBandLookup
  .else
        clc
        rtl
  .endif

.assert *-ShotCornerSupportCertificate <= 172, error, "Corner support lookup exceeds its CPU reservation"
ShotCornerSupportDirectory:
        .incbin "Data/PlayableShotCornerSupport.bin", 0, SHOT_CORNER_DIRECTORY_BYTES
ShotCornerSupportRectangles:
        .incbin "Data/PlayableShotCornerSupport.bin", SHOT_CORNER_DIRECTORY_BYTES
.assert *-ShotCornerSupportRectangles = SHOT_CORNER_RECTANGLE_BYTES, error, "Corner support rectangle size changed"

.ifdef PLAYABLE_E1M1_FOOTING_BAND
.pushseg
.segment "BSP_CPU_FOOTING_BAND"
.include "Data/PlayableFootingBand.i"
.include "quake/FootingBandLookup.i"
.assert *-FootingBandLookup <= FOOTING_BAND_CODE_BYTES, error, "Footing band lookup exceeds its CPU reservation"
        .res FOOTING_BAND_CODE_BYTES - (* - FootingBandLookup), $ff
FootingBandData:
        .incbin "Data/PlayableFootingBand.bin"
.assert *-FootingBandData = FOOTING_BAND_DATA_BYTES, error, "Footing band data size changed"
.popseg
.endif
