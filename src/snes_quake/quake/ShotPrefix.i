; The static hull can reach the mover tail with only a short interval
; still live. A proof for [0, cap] applies when this interval ends at
; or before cap. Recheck that condition even on a cached proof.
TryE1M2ShotPrefix:
        RW_assume a16i16
        lda     a:w_tail_charge
        cmp     #$8000                  ; No group or prefix charged yet.
        beq     @Test
        and     #$ff80                  ; Bits 0..6 are group visit debits.
  .ifdef DOORWAY_CAP
        cmp     #$a000
        bcc     @Fixed
        cmp     #($a000 + (DOORWAY_CAP / 8) * 256 + 1)
        bcs     @Miss                   ; Includes $ffff, the exact retry.
        sec
        sbc     #$a000
        .repeat 5                       ; High byte counts eight Q12 ticks.
        lsr
        .endrepeat
        bra     @CheckInterval
@Fixed:
  .endif
        cmp     #$9400
        beq     @Known
        cmp     #$9800
        beq     @Known
        cmp     #$9a00
        bne     @Miss                   ; Includes $ffff, the exact retry.
@Known:
        and     #$0fff
@CheckInterval:
        cmp     z:w_hi
        bcc     @Miss
        lda     z:w_sp
        cmp     #(SHOT_HULL_STACK_ENTRIES-64)*8+1
        bcs     @Miss
        lda     z:w_limit
        cmp     #129
        bcc     @Miss
        sbc     #128
        jmp     E1M2PrefixComplete
@Miss:
        jml     TryE1M2ShotGroupSkip
@Test:
        lda     z:w_sp
        cmp     #(SHOT_HULL_STACK_ENTRIES-64)*8+1
        bcs     @Miss
        lda     z:w_limit
        cmp     #2049
        bcc     @Miss
        ; Subtract each signed lower bound, then use an unsigned span
        ; test. Both original endpoints are restricted to signed Q3.
.macro E1M2_PREFIX_AXIS point, lo, hi, miss
        lda     a:point
        sec
        sbc     #lo
        cmp     #((hi-lo) & $ffff)
        bcs     miss
.endmacro
.macro E1M2_SHOT_PREFIX cap, x0, x0end, x1, x1end, y0, y0end, y1, y1end, zlo, zhi, z1, z1end
        .local reject
        .assert cap = $0400 || cap = $0800 || cap = $0a00, error, "Unknown shot prefix limit"
        lda     z:w_hi
        cmp     #cap+1
        bcs     reject
  .ifblank z1
        E1M2_CLEAR_AXIS 4, zlo, zhi, reject
  .else
        ; Distinct heights need the ordered endpoints, before sorting.
        E1M2_PREFIX_AXIS w_from+4, zlo, zhi, reject
        E1M2_PREFIX_AXIS w_to+4, z1, z1end, reject
  .endif
        E1M2_PREFIX_AXIS w_from,   x0, x0end, reject
        E1M2_PREFIX_AXIS w_from+2, y0, y0end, reject
        E1M2_PREFIX_AXIS w_to,     x1, x1end, reject
        E1M2_PREFIX_AXIS w_to+2,   y1, y1end, reject
        lda     #($9000 | cap)
        jmp     E1M2PrefixFirst
reject:
.endmacro
        E1M2_SHOT_PREFIXES
  .ifdef DOORWAY_CAP
        jmp     TryE1M2Doorway
  .else
        jml     TryE1M2ShotGroupSkip
  .endif
E1M2PrefixFirst:
        sta     a:w_tail_charge
        lda     z:w_limit
        sec
        sbc     #2048
E1M2PrefixComplete:
        sta     z:w_limit
        lda     #$ffff
        sec
        rtl

.ifdef DOORWAY_CAP
; Cache the longest safe prefix, including for later disjoint intervals.
; The two heights use the same visit bound and retain the group debit bits.
TryE1M2Doorway:
        RW_assume a16i16
        .assert DOORWAY_CAP <= 752 && DOORWAY_CAP .mod 8 = 0, error, "Doorway cap overlaps retry"
        lda     z:w_hi
        cmp     #DOORWAY_CAP+1
        bcs     @Miss
        lda     z:w_limit
        cmp     #DOORWAY_DEBT+1
        bcc     @Miss
        E1M2_PREFIX_AXIS w_from,   DOORWAY_X0, DOORWAY_X0_END, @Miss
        E1M2_PREFIX_AXIS w_from+2, DOORWAY_Y0, DOORWAY_Y0_END, @Miss
        E1M2_PREFIX_AXIS w_from+4, DOORWAY_Z0, DOORWAY_Z0_END, @Miss
        E1M2_PREFIX_AXIS w_to,     DOORWAY_X1, DOORWAY_X1_END, @Miss
        E1M2_PREFIX_AXIS w_to+2,   DOORWAY_Y1, DOORWAY_Y1_END, @Miss
        E1M2_PREFIX_AXIS w_to+4,   DOORWAY_Z1, DOORWAY_Z1_END, @Miss
        lda     a:w_from+2
        sec
        sbc     a:w_to+2
        beq     @Full
        bpl     @Descending
@Full:
        lda     #DOORWAY_CAP/8
        bra     @Charge
@Miss:
        jml     TryE1M2ShotGroupSkip
@Descending:
        ; Round the positive Y span up to a byte in units of 128 Q3.
        ; In units of eight Q12 ticks the safe cap is at least
        ; floor(4 * (startY - stopY) / ceil(span / 128)).
        .assert ((DOORWAY_Y0_END - DOORWAY_Y1) & $ffff) <= 255*128, error, "Doorway divisor overflows"
        clc
        adc     #127
        asl
        xba
        and     #$00ff
        sta     z:w_d0
        lda     a:w_from+4
        cmp     #DOORWAY_LEVEL_Z0
        bcc     @Steep
        lda     a:w_to+4
        sec
        sbc     #DOORWAY_LEVEL_Z1
        cmp     #((DOORWAY_Z1_END-DOORWAY_LEVEL_Z1) & $ffff)
        bcs     @Steep
        lda     #DOORWAY_LEVEL_STOP
        bra     @Clip
@Steep:
        lda     #DOORWAY_STOP
@Clip:
        sta     z:w_d1
        lda     a:w_from+2
        sec
        sbc     z:w_d1
        asl
        asl
        WALK_DIVIDE_WORD_BY_BYTE w_d0
        cmp     #DOORWAY_CAP/8
        bcs     @Full
        sta     z:w_d1
        asl
        asl
        asl
        cmp     z:w_hi
        bcc     @Miss
        lda     z:w_d1
@Charge:
        xba
        clc
        ; The first charge includes all splits in groups 0..6 and 26..34
        ; even beyond the prefix. Subsequent visits still owe their path.
        adc     #$a005
        sta     a:w_tail_charge
        lda     z:w_limit
        sec
        sbc     #DOORWAY_DEBT
        jmp     E1M2PrefixComplete
.endif

.ifdef E1M2_SHOT_HALF_X_FROM_LO
; Group charge bits account for visits only. Every disjoint interval
; must still end in the certified half of the original shot.
TryE1M2ShotGroupPrefix:
        RW_assume a16i16
        lda     z:w_hi
        cmp     #$0801
        bcs     @Miss
        E1M2_PREFIX_AXIS w_from,   E1M2_SHOT_HALF_X_FROM_LO, E1M2_SHOT_HALF_X_FROM_HI, @Miss
        E1M2_PREFIX_AXIS w_from+2, E1M2_SHOT_HALF_Y_FROM_LO, E1M2_SHOT_HALF_Y_FROM_HI, @Miss
        E1M2_PREFIX_AXIS w_to,     E1M2_SHOT_HALF_X_TO_LO,   E1M2_SHOT_HALF_X_TO_HI,   @Miss
        E1M2_PREFIX_AXIS w_to+2,   E1M2_SHOT_HALF_Y_TO_LO,   E1M2_SHOT_HALF_Y_TO_HI,   @Miss
        sec
        rts
@Miss:
        clc
        rts
.endif

.ifdef E1M2_ACTOR_ROOM_COUNT
; w_result is the nearest actor hit, or the endpoint for a sight line.
; Only the segment through that point (inclusive) has to be clear.
TryE1M2ActorRoom:
        RW_assume a16i16
        ; The same three tests apply to the origin and result. Use X
        ; as the endpoint offset so adding a room costs one set of tests.
        .assert w_result = w_from + 12, error, "Trace endpoint layout changed"
        phx
  .if E1M2_ACTOR_ROOM_COUNT = 4
        ; Split on the origin's X sign only when all four proofs succeeded.
        .assert E1M2_ACTOR_ROOM_0_X_END >= $8000 && E1M2_ACTOR_ROOM_1_X_END >= $8000, error, "Expected western rooms"
        .assert E1M2_ACTOR_ROOM_2_X_LO < $8000 && E1M2_ACTOR_ROOM_3_X_LO < $8000, error, "Expected eastern rooms"
        lda     a:w_from
        bpl     E1M2East
  .endif
        .repeat E1M2_ACTOR_ROOM_COUNT, I
  .if E1M2_ACTOR_ROOM_COUNT = 4 && I = 2
        bra     TryE1M2ActorCorner
E1M2East:
  .endif
        .scope
        ldx     #0
point:
        .repeat 3, J
        E1M2_PREFIX_AXIS {w_from+2*J,x}, .ident(.sprintf("E1M2_ACTOR_ROOM_%d_%c_LO", I, 88+J)), .ident(.sprintf("E1M2_ACTOR_ROOM_%d_%c_END", I, 88+J)), nextRoom
        .endrepeat
        txa
        bne     clear
        ldx     #(w_result-w_from)
        bra     point
clear:
        jmp     ::E1M2ActorDelta
nextRoom:
        .endscope
        .endrepeat
TryE1M2ActorCorner:
  .ifdef E1M2_ACTOR_ENTRY_X_LO
; The oblique wall between the entry and the hall rules out testing
; their bounding rectangle. Both padded volumes and every segment
; joining them are clear for all mover poses.
        E1M2_PREFIX_AXIS w_from+2, E1M2_ACTOR_ENTRY_Y_LO, E1M2_ACTOR_ENTRY_Y_END, E1M2ActorMiss
        E1M2_PREFIX_AXIS w_result+2, E1M2_ACTOR_HALL_Y_LO, E1M2_ACTOR_HALL_Y_END, E1M2ActorMiss
        E1M2_PREFIX_AXIS w_from+0, E1M2_ACTOR_ENTRY_X_LO, E1M2_ACTOR_ENTRY_X_END, E1M2ActorMiss
        E1M2_PREFIX_AXIS w_result+0, E1M2_ACTOR_HALL_X_LO, E1M2_ACTOR_HALL_X_END, E1M2ActorMiss
        E1M2_PREFIX_AXIS w_from+4, E1M2_ACTOR_ENTRY_Z_LO, E1M2_ACTOR_ENTRY_Z_END, E1M2ActorMiss
        E1M2_PREFIX_AXIS w_result+4, E1M2_ACTOR_HALL_Z_LO, E1M2_ACTOR_HALL_Z_END, E1M2ActorMiss
  .else
        bra     E1M2ActorMiss
  .endif
E1M2ActorDelta:
        ; Interpolation uses the signed difference. A distant endpoint
        ; can still have a valid delta and an actor hit inside the room.
        .repeat 3, J
        lda     a:w_to+2*J
        sec
        sbc     a:w_from+2*J
        bvs     E1M2ActorMiss
        .endrepeat
        plx
        sec
        rtl
E1M2ActorMiss:
        plx
        clc
        rtl
.endif
.delmacro E1M2_SHOT_PREFIX
.delmacro E1M2_PREFIX_AXIS
.delmacro E1M2_SHOT_PREFIXES
