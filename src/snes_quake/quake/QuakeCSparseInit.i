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
.if PLAYABLE_MAP_ID = PLAYABLE_E1M4_MAP_ID
.segment "CODE"
.else
.segment "BSP_QUAKEC_INIT"
.endif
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

.ifdef PLAYABLE_ROSTER_INITIAL_SEEK
.pushseg
.segment "BSP_QUAKEC_INIT"
QuakeCRosterOpenMsu:
        RW_assume a16i16
        RW      a8
        lda     f:playable_archive_busy
        beq     :+
        lda     #5
        jml     PlayableArchiveFatal
:       lda     #1
        sta     f:playable_archive_busy
        RW      a16
        lda     #.loword(PLAYABLE_ROSTER_INITIAL_SEEK)
        sta     f:$002000
        lda     #.hiword(PLAYABLE_ROSTER_INITIAL_SEEK)
        sta     f:$002002
        RW      a8
        ldy     #$FFFF
@Busy:  lda     f:$002000
        bpl     @Ready
        dey
        bne     @Busy
        lda     #4
        jml     PlayableArchiveFatal
@Ready: RW      a16
        rtl

QuakeCRosterReadWord:
        RW_assume a16i16
        RW      a8
        lda     f:$002001
        sta     z:qc_tmp
        eor     f:$002001
        inc
        bne     @Bad
        lda     f:$002001
        sta     z:qc_tmp+1
        eor     f:$002001
        inc
        bne     @Bad
        RW      a16
        lda     z:qc_tmp
        rtl
@Bad:   lda     #3
        jml     PlayableArchiveFatal

QuakeCRosterCloseMsu:
        RW_assume a16i16
        RW      a8
        lda     #0
        sta     f:playable_archive_busy
        RW      a16
        rtl
.popseg
.endif
