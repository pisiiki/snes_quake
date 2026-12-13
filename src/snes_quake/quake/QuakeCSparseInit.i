.macro QC_RESTORE_SPARSE_INITIAL
        .local Next, Done
        ldx     #0
Next:   lda     f:QuakeCSparseInitial,x
        bmi     Done
        tay
        lda     f:QuakeCSparseInitial+2,x
        sta     a:qcg,y
        txa
        clc
        adc     #4
        tax
        bra     Next
Done:
.endmacro

.ifdef PLAYABLE_E1M4_INITIAL_SEEK
.pushseg
.segment "CODE"
QCE1M4RestoreInitial:
        RW_assume a16i16
        ldy     #(PLAYABLE_E1M4_INITIAL_SEEK >> 24)
        jsl     PlayableCopyInlineExtended
        .faraddr PLAYABLE_E1M4_INITIAL_SEEK & $FFFFFF
        .faraddr QuakeCSparseInitial
        .word   PLAYABLE_E1M4_INITIAL_BYTES
        lda     f:QuakeCSparseInitial+PLAYABLE_E1M4_INITIAL_BYTES-2
        cmp     #$FFFF
        bne     @Bad
        ldx     #0
@Restore:
        lda     f:QuakeCSparseInitial,x
        cmp     #QC_GLOBAL_BYTES + QC_GRUNT
        bcs     @Bad
        bit     #1
        bne     @Bad
        tay
        lda     f:QuakeCSparseInitial+2,x
        sta     a:qcg,y
        inx
        inx
        inx
        inx
        cpx     #PLAYABLE_E1M4_INITIAL_BYTES-2
        bcc     @Restore
        ; The zeroed edict tail is available as scratch only during initialization.
        ldx     #PLAYABLE_E1M4_INITIAL_BYTES-2
        lda     #0
@ClearWord:
        sta     f:QuakeCSparseInitial,x
        dex
        dex
        bpl     @ClearWord
        rtl
@Bad:
        RW_forced a8i16
        lda     #3
        jml     PlayableArchiveFatal
.popseg
.endif
