; Only a pop changes lo. In descending Z, a threshold at or above
; T[lo>>9] is already on the front side for this entire interval.
@RestoreZCuts:
        sta     z:w_hi
        lda     z:w_lo
        xba
        and     #$001e
        tax
        lda     z:w_z_cuts,x
        sta     z:w_z_high
        lda     z:w_hi
        bra     @SetZHighFromA
; T[next]-padding = low+(8-next)*k. A threshold strictly below it
; cannot cross before the end of this interval.
; Push needs C clear; callers do not rely on X across @RestoreZCuts/@SetZHigh.
@SetZHigh:
        sta     z:w_hi
@SetZHighFromA:
        xba
        and     #$001e
        tax
        lda     z:w_z_cuts+2,x
        sec
        sbc     z:w_z_padding
        sta     z:w_z_low
        clc
        rts
