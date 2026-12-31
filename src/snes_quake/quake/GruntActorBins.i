; Only the boolean move test may reorder candidates. Leave GR_NEXT
; unchanged for callbacks, traces, and drawing. Rebuild from the live
; roster on the first move after a cell crossing or an origin write.
        lda     f:GrBinDirty
        beq     @Probe
        lda     #0
        sta     f:GrBinDirty
        ldx     #GR_BIN_MASK
@ClearBins:
        sta     f:GrBinHead,x
        dex
        dex
        bpl     @ClearBins
        ldy     #QC_GRUNT
@IndexActor:
        lda     a:qce+QC_FIELD_ORIGIN,y
        xba
        and     #GR_BIN_MASK
        tax
        lda     f:GrBinHead,x
        pha
        tya
        sta     f:GrBinHead,x
        xba                             ; $200-byte edicts give word offsets.
        tax
        pla
        sta     f:GrBinNext-QC_GRUNT/$100,x
        lda     a:qce+GR_NEXT,y
        tay
        cmp     #QC_GRUNT_DROP
        bcc     @IndexActor

@Probe:
        ; The inclusive Q3 interval [x-255,x+255] spans at most two
        ; consecutive 512-unit bins, including across 16-bit wrap.
        lda     z:gr_dp_box_x
        xba
        and     #GR_BIN_MASK
        tax
        phx
        jsr     @CheckBin
        plx
        bcc     @Blocked
        txa
        adc     #1                      ; Carry set advances one word.
        and     #GR_BIN_MASK
        tax
@CheckBin:
        lda     f:GrBinHead,x
        bra     @CheckActor
@NextActor:
        tya
        xba
        tax
        lda     f:GrBinNext-QC_GRUNT/$100,x
@CheckActor:
        tay
        beq     @Clear
        cpy     z:gr_dp_self
        beq     @NextActor
        lda     a:qce+QC_FIELD_ORIGIN,y
        sec
        sbc     z:gr_dp_box_x
        cmp     #(32*16-1)
        bcs     @NextActor
        lda     a:qce+QC_FIELD_SOLID,y
        beq     @NextActor
        lda     a:qce+QC_FIELD_ORIGIN+2,y
        sec
        sbc     z:gr_dp_box_y
        cmp     #(32*16-1)
        bcs     @NextActor
        lda     a:qce+QC_FIELD_ORIGIN+4,y
        sec
        sbc     z:gr_dp_box_z
        cmp     #(64*16-1)
        bcs     @NextActor
@Blocked:
        rts
@Clear: sec
        rts
