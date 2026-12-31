; Unrolled first-word prefilter for the 6-slot walk impact cache avoids
; per-slot index arithmetic and validity loads on the common miss path.
.if (WALK_IMPACT_CACHE_BYTES = 6 * WALK_IMPACT_CACHE_STRIDE) .and .defined(PLAYABLE_E1M2_OBLIQUE_OPT)
        lda     a:w_from
        .repeat 6, slot
        cmp     a:w_impact_cache+slot*WALK_IMPACT_CACHE_STRIDE
        beq     .ident(.sprintf("@MatchImpact%d", slot))
        .endrepeat
        jmp     @Uncached
        .repeat 5, slot
.ident(.sprintf("@MatchImpact%d", slot)):
        ldx     #slot*WALK_IMPACT_CACHE_STRIDE
        bra     @FindImpact
        .endrepeat
@MatchImpact5:
        ldx     #5*WALK_IMPACT_CACHE_STRIDE
@FindImpact:
        lda     a:w_impact_cache+26,x
        beq     @Uncached
        .repeat 5, word
          lda   a:w_from+2*(word+1)
          cmp   a:w_impact_cache+2*(word+1),x
          bne   @NextImpact
        .endrepeat
        .repeat 6, word
          lda   a:w_impact_cache+12+2*word,x
          sta   a:w_result+2*word
        .endrepeat
        lda     a:w_impact_cache+24,x
        sta     a:w_enter
        inc     a:w_impacts
        cmp     #WALK_NO_PLANE
        bne     :+
        inc     a:w_startsolid
:       sec
        rts
@NextImpact:
        txa
        clc
        adc     #WALK_IMPACT_CACHE_STRIDE
        tax
        cpx     #WALK_IMPACT_CACHE_BYTES
        bcs     @Uncached
        lda     a:w_from
@ScanImpactRest:
        cmp     a:w_impact_cache,x
        beq     @FindImpact
        txa
        clc
        adc     #WALK_IMPACT_CACHE_STRIDE
        tax
        cpx     #WALK_IMPACT_CACHE_BYTES
        bcc     @ScanImpactRest
.else
        ldx     #0
@FindImpact:
        lda     a:w_impact_cache+26,x
        beq     @Uncached
        .repeat 6, word
          lda   a:w_from+2*word
          cmp   a:w_impact_cache+2*word,x
          bne   @NextImpact
        .endrepeat
        .repeat 6, word
          lda   a:w_impact_cache+12+2*word,x
          sta   a:w_result+2*word
        .endrepeat
        lda     a:w_impact_cache+24,x
        sta     a:w_enter
        inc     a:w_impacts
        cmp     #WALK_NO_PLANE
        bne     :+
        inc     a:w_startsolid
:       sec
        rts
@NextImpact:
        txa
        clc
        adc     #WALK_IMPACT_CACHE_STRIDE
        tax
        cpx     #WALK_IMPACT_CACHE_BYTES
        bcc     @FindImpact
.endif
