; The foreground owns this scratch until the next simulation transaction.
PICKUP_DRY_SPACED = (SHOT_HULL_STACK_ENTRIES * 8 >= 1280) .or (WALK_HULL_STACK_ENTRIES * 8 >= 1280)
PickupDryRed = WalkTraceStack
.if PICKUP_DRY_SPACED
PickupDryBlue = PickupDryRed + 64
PickupDryMask = PickupDryBlue + 128
PickupDryGreen = WalkTraceStack + 256
.else
PickupDryGreen = PickupDryRed + 64
PickupDryBlue = PickupDryGreen + 64
PickupDryMask = PickupDryBlue + 64
.assert SHOT_HULL_STACK_ENTRIES * 8 >= 196 .or WALK_HULL_STACK_ENTRIES * 8 >= 196, error, "Pickup channels exceed trace scratch"
.endif

.macro PICKUP_EXPAND_CHANNEL source, destination, shift, stride
        .local color
        lda     f:source+1,x
        sta     z:w_mul_low
        lda     f:source+3,x
        sta     z:w_mul_high
        lda     f:source,x
        and     #31
        .repeat shift
        asl
        .endrepeat
  .if stride = 2
        ldy     #0
color:  sta     a:.loword(destination),y
        lsr     z:w_mul_high
        ror     z:w_mul_low
        bcc     :+
        adc     #((1 << shift) - 1)    ; Carry includes the unit increment.
:       iny
        iny
        cpy     #64
        bne     color
  .elseif stride = 4
        ldy     #0
color:  sta     a:.loword(destination),y
        lsr     z:w_mul_high
        ror     z:w_mul_low
        bcc     :+
        adc     #((1 << shift) - 1)    ; Carry includes the unit increment.
:       iny
        iny
        iny
        iny
        cpy     #128
        bne     color
  .else
        phx
        ldy     #0
color:  sta     a:.loword(destination),y
        lsr     z:w_mul_high
        ror     z:w_mul_low
        bcc     :+
        adc     #((1 << shift) - 1)    ; Carry includes the unit increment.
:       tax
        tya
        clc
        adc     #stride
        tay
        txa
        cpy     #(32 * stride)
        bne     color
        plx
  .endif
.endmacro

.pushseg
.segment "BSP_CPU_PICKUP_PALETTE"
PickupBuildDryColors:
        RW_assume a16i16
        phb
        phy
        pea     $7f7f
        plb
        plb
        lda     f:pickup_palette_phase
.ifdef PICKUP_BLEND_PACKED
        .repeat 5
        lsr
        .endrepeat
        pha
        asl
        asl
        clc
        adc     1,s
        plx
        tax
        PICKUP_EXPAND_CHANNEL PICKUP_BLEND, PickupDryRed, 0, 2
.if PICKUP_DRY_SPACED
        PICKUP_EXPAND_CHANNEL PICKUP_BLEND+90*5, PickupDryGreen, 5, 32
        PICKUP_EXPAND_CHANNEL PICKUP_BLEND+2*90*5, PickupDryBlue, 10, 4
.else
        PICKUP_EXPAND_CHANNEL PICKUP_BLEND+90*5, PickupDryGreen, 5, 2
        PICKUP_EXPAND_CHANNEL PICKUP_BLEND+2*90*5, PickupDryBlue, 10, 2
.endif
.else
        ; Unpacked PICKUP_BLEND stores 32 one-byte channel entries per phase.
        ; Pre-shift all three 32-entry slices into bank-$7F scratch once.
        tax
        ldy     #0
@UnpackedChan:
        lda     f:PICKUP_BLEND,x
        and     #31
        sta     a:.loword(PickupDryRed),y
.if PICKUP_DRY_SPACED
        lda     f:PICKUP_BLEND+90*32,x
        and     #31
        .repeat 5
        asl
        .endrepeat
        phx
        pha
        tya
        .repeat 4
        asl
        .endrepeat
        tax
        pla
        sta     a:.loword(PickupDryGreen),x
        plx
        lda     f:PICKUP_BLEND+2*90*32,x
        and     #31
        xba
        asl
        asl
        phx
        pha
        tya
        asl
        tax
        pla
        sta     a:.loword(PickupDryBlue),x
        plx
.else
        lda     f:PICKUP_BLEND+90*32,x
        and     #31
        .repeat 5
        asl
        .endrepeat
        sta     a:.loword(PickupDryGreen),y
        lda     f:PICKUP_BLEND+2*90*32,x
        and     #31
        xba
        asl
        asl
        sta     a:.loword(PickupDryBlue),y
.endif
        inx
        iny
        iny
        cpy     #64
        bne     @UnpackedChan
.endif
.if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(PLAYABLE_E1M2_OBLIQUE_OPT)) && .defined(PLAYABLE_MAP_ID)
        ; Palette work runs between gameplay transactions, as does the
        ; trace-stack channel scratch above. Keep DB on the output bank.
        .assert w_mul_b = w_mul_a+2, error, "Palette source pointer needs three consecutive bytes"
        ply
        sty     z:w_mul_a
        RW      a8
        lda     1,s                     ; Source bank saved by PHB.
        sta     z:w_mul_b
        RW      a16
        ldy     #0
@Color:
        tya
        and     #14
        bne     @ColorNoYield
        QC_YIELD_COORDINATE_STREAM
@ColorNoYield:
        .repeat 2, lane
        lda     [w_mul_a],y
        sta     z:w_mul_low
        and     #31
        asl
        tax
        lda     a:.loword(PickupDryRed),x
        sta     z:w_mul_high
        lda     z:w_mul_low
.if PICKUP_DRY_SPACED
        and     #$03e0
.else
        .repeat 4
        lsr
        .endrepeat
        and     #62
.endif
        tax
        lda     a:.loword(PickupDryGreen),x
        tsb     z:w_mul_high
        lda     z:w_mul_low+1
.if PICKUP_DRY_SPACED
        and     #$007c
.else
        lsr
        and     #62
.endif
        tax
        lda     a:.loword(PickupDryBlue),x
        ora     z:w_mul_high
        sta     a:.loword(PickupPalettePixels),y
        iny
        iny
        .endrepeat
        cpy     #512
        bne     @Color
        plb
.else
        ply
        plb

        ldx     #0
@Color:
        txa
        and     #14
        bne     @FallbackNoYield
        QC_YIELD_COORDINATE_STREAM
@FallbackNoYield:
        phx
        lda     a:$0000,y
        and     #31
        asl
        tax
        lda     f:PickupDryRed,x
        sta     f:pickup_palette_rg
        lda     a:$0000,y
.if PICKUP_DRY_SPACED
        and     #$03e0
.else
        .repeat 4
        lsr
        .endrepeat
        and     #62
.endif
        tax
        lda     f:PickupDryGreen,x
        ora     f:pickup_palette_rg
        sta     f:pickup_palette_rg
        lda     a:$0000,y
        xba
.if PICKUP_DRY_SPACED
        and     #$007c
.else
        lsr
        and     #62
.endif
        tax
        lda     f:PickupDryBlue,x
        ora     f:pickup_palette_rg
        plx
        sta     f:PickupPalettePixels,x
        iny
        iny
        inx
        inx
        cpx     #512
        bne     @Color
.endif
        rtl
.popseg
.delmacro PICKUP_EXPAND_CHANNEL
