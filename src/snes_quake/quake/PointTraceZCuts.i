; Only a pop changes lo. T[lo>>9] is at most lo*span/4096.
@RestoreZCuts:
        pha
        lda     z:w_lo
        xba
        and     #$001e
        tax
        lda     z:w_z_cuts,x
        sta     z:w_z_low
        pla
; The next cut plus the full division remainder bounds (hi+1)*span/4096
; from above, capped at span for hi=4096. Push needs X intact and C clear.
@SetZHigh:
        sta     z:w_hi
        phx
        xba
        and     #$001e
        tax
        lda     z:w_z_cuts+2,x
        clc
        adc     #7
        sta     z:w_z_high
        plx
        rts
