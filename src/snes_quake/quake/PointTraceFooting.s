; The authored support table bounds every vertical point ray from an entire
; footprint cell, including the full range of each moving plane.
.assert PLAYABLE_SHOT_SUPPORT_MAX_VISITS < 4096, error, "Certified footing exceeds the trace visit budget"
.assert PLAYABLE_SHOT_SUPPORT_MAX_STACK <= SHOT_HULL_STACK_ENTRIES, error, "Certified footing exceeds the trace stack"
.assert PLAYABLE_SHOT_SUPPORT_DIRECTORY_BYTES = 4*PLAYABLE_SHOT_SUPPORT_HEIGHTS+2, error, "Footing row directory size changed"

; The fallback trace owns these scratch words only after this lookup returns.
support_x = w_lo
support_y = w_hi
support_end = w_sp

; Six unused bytes between the stock fields and the first native extension.
; QuakeCInit clears every edict, including this cache, on map initialization.
FOOTING_MEMO_X = 394
.ifdef GR_NEXT_POSE
.assert GR_NEXT_POSE+2 <= FOOTING_MEMO_X, error, "Footing memo overlaps roster links"
.endif
FOOTING_MEMO_Y = FOOTING_MEMO_X+2
FOOTING_MEMO_Z = FOOTING_MEMO_Y+2
FOOTING_FINE_MEMO_VALID = $40
.assert QC_EDICT_FIELD_BYTES <= FOOTING_MEMO_X && FOOTING_MEMO_Z+2 <= QC_PUSHER_FRACTION, error, "Footing memo overlaps an edict field"
.assert ((PLAYABLE_SHOT_SUPPORT_MIN_X | PLAYABLE_SHOT_SUPPORT_MIN_Y | PLAYABLE_SHOT_SUPPORT_MIN_Z) & $7f) = 0, error, "Footing memo needs aligned Q3 cell origins"
.assert QC_GRUNT_DROP-QC_GRUNT = QC_ENTITY_STRIDE*QC_GRUNT_COUNT, error, "Footing memo needs the full actor roster"

.macro FOOTING_CELL minimum, span, outside
        sec
        sbc     #minimum
        cmp     #span
        bcc     :+
        jmp     outside
:
        asl
        xba
        and     #$00ff
.endmacro

; Carry set means the center and corners pass the ordinary support test.
; Carry clear leaves the caller's existing five probes to decide support.
.pushseg
.segment "BSP_CPU_FOOTING_LOOKUP"
ShotSupportCertificate:
        ldx     a:qcg+QC_GLOBAL_SELF
        cpx     #QC_GRUNT
        bcc     @UncachedJump
        cpx     #QC_GRUNT_DROP
        bcs     @UncachedJump
        txa
        bit     #(QC_ENTITY_STRIDE-1)
        beq     @Cached
@UncachedJump:
        jmp     @Uncached
@Cached:
        ; The slot fixes the footprint radius. Its three signed coordinates
        ; identify the entire 128-Q3-unit cell, including out-of-table cells.
        lda     a:gr_move_q3
        eor     a:qce+FOOTING_MEMO_X,x
        and     #$ff80
        bne     @Miss
        lda     a:gr_move_q3+2
        eor     a:qce+FOOTING_MEMO_Y,x
        and     #$ff80
        bne     @Miss
        lda     a:gr_foot_z
        eor     a:qce+FOOTING_MEMO_Z,x
        and     #$ff80
        bne     @Miss
        lda     a:qce+FOOTING_MEMO_Z,x
        and     #3                  ; 0 = invalid, 1 = certified, 2 = test fine mask.
        lsr
        bcs     @Certified
        bne     @Trace
@Miss:
        lda     a:gr_move_q3
        sta     a:qce+FOOTING_MEMO_X,x
        lda     a:gr_move_q3+2
        sta     a:qce+FOOTING_MEMO_Y,x
        jsr     ShotSupportLookup
        ldx     a:qcg+QC_GLOBAL_SELF
        lda     a:gr_foot_z
        and     #$ff80
        bcc     @StoreTrace
        inc
        sta     a:qce+FOOTING_MEMO_Z,x
@Certified:
        QC_YIELD_COORDINATE_STREAM
        sec
        rtl
@StoreTrace:
        ora     #2
        sta     a:qce+FOOTING_MEMO_Z,x
@Trace:
.ifdef PLAYABLE_E1M1_CORNER_SUPPORT
        ; Flat can spend the saved trace time on more presentations. For the
        ; other techniques keep the coarse lookup and ordinary support route.
        lda     z:flat_footing_resident
        beq     @Fallback
        lda     f:technique
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        bne     @Fallback
        jsr     ShotFineSupportMemoChild
        bcs     @Certified
@Fallback:
.endif
        clc
        rtl
@Uncached:
        jsr     ShotSupportLookup
        bcs     @Certified
.ifdef PLAYABLE_E1M1_CORNER_SUPPORT
        lda     z:flat_footing_resident
        beq     @Fallback
        lda     f:technique
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        bne     @Fallback
        jsr     ShotFineSupportLookup
        jsr     ShotFineSupportChild
        bcs     @Certified
.endif
        rtl

ShotSupportLookup:
        lda     a:gr_foot_z
        FOOTING_CELL PLAYABLE_SHOT_SUPPORT_MIN_Z, PLAYABLE_SHOT_SUPPORT_SPAN_Z, @Trace
        ldx     a:qcg+QC_GLOBAL_SELF
        cpx     #QC_DOG_FIRST
        bcc     :+
        clc
        adc     #PLAYABLE_SHOT_SUPPORT_HEIGHTS
:
        asl
        tax
        lda     f:ShotSupportDirectory+2,x
        sta     z:support_end
        lda     f:ShotSupportDirectory,x
        cmp     z:support_end
        beq     @Trace
        tay
        lda     a:gr_move_q3
        FOOTING_CELL PLAYABLE_SHOT_SUPPORT_MIN_X, PLAYABLE_SHOT_SUPPORT_SPAN_X, @Trace
        sta     z:support_x
        lda     a:gr_move_q3+2
        FOOTING_CELL PLAYABLE_SHOT_SUPPORT_MIN_Y, PLAYABLE_SHOT_SUPPORT_SPAN_Y, @Trace
        sta     z:support_y
        tyx
        RW      a8
@Rectangle:
        lda     f:ShotSupportRectangles,x
        cmp     z:support_x
        beq     :+
        bcs     @Trace8                 ; Left edges are sorted within a bucket.
:
        lda     f:ShotSupportRectangles+1,x
        cmp     z:support_x
        bcc     @Next
        lda     f:ShotSupportRectangles+2,x
        cmp     z:support_y
        beq     :+
        bcs     @Next
:
        lda     f:ShotSupportRectangles+3,x
        cmp     z:support_y
        bcc     @Next
        RW      a16
@Certified:
        sec
        rts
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
        clc
        rts
.ifdef PLAYABLE_E1M1_CORNER_SUPPORT
.assert *-ShotSupportCertificate <= 336, error, "Footing lookup exceeds its CPU reservation"
.else
.assert *-ShotSupportCertificate <= 288, error, "Footing lookup exceeds its CPU reservation"
.endif
ShotSupportDirectory:
        .incbin "Data/PlayableShotSupport.bin", 0, PLAYABLE_SHOT_SUPPORT_DIRECTORY_BYTES
.assert *-ShotSupportDirectory = PLAYABLE_SHOT_SUPPORT_DIRECTORY_BYTES, error, "Footing directory length changed"
.ifdef PLAYABLE_E1M1_CORNER_SUPPORT
.include "quake/PointTraceCornerSupport.s"
.include "quake/PointTraceFineSupport.s"
.endif
.delmacro FOOTING_CELL

ShotSupportRectangles:
        .incbin "Data/PlayableShotSupport.bin", PLAYABLE_SHOT_SUPPORT_DIRECTORY_BYTES
.assert *-ShotSupportRectangles = PLAYABLE_SHOT_SUPPORT_BYTES - PLAYABLE_SHOT_SUPPORT_DIRECTORY_BYTES, error, "Footing rectangle length changed"
.popseg
