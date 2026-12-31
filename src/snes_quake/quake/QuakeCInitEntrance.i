.ifdef PLAYABLE_ROSTER_INITIAL_SEEK
        jsl     QuakeCRosterOpenMsu
.endif
        jsl     GruntInitRoster
.ifdef PLAYABLE_PACKED_ENTRANCE_EDICTS
; Recreate the entire entrance template, including zero words, on restart.
        ldx     #QC_ENTRANCE_INIT_BYTES-2
@ClearEntrance:
        stz     a:qce+QC_ENTRANCE_INIT_TARGET,x
        dex
        dex
        bpl     @ClearEntrance
.ifdef PLAYABLE_ROSTER_INITIAL_SEEK
@SparseEntrance:
        jsl     QuakeCRosterReadWord
        bmi     @EntranceInitialized
        tay
        jsl     QuakeCRosterReadWord
        sta     a:qce+QC_ENTRANCE_INIT_TARGET,y
        bra     @SparseEntrance
.else
        ldx     #0
@SparseEntrance:
        lda     f:QuakeCPackedEntranceEdicts,x
        bmi     @EntranceInitialized
        tay
        lda     f:QuakeCPackedEntranceEdicts+2,x
        sta     a:qce+QC_ENTRANCE_INIT_TARGET,y
        inx
        inx
        inx
        inx
        bra     @SparseEntrance
.endif
@EntranceInitialized:
.elseif QC_ENTRANCE_INIT_BYTES > 0
        ldx     #0
@EntranceEdicts:
  .ifdef PLAYABLE_ROSTER_INITIAL_SEEK
        jsl     QuakeCRosterReadWord
  .else
        lda     f:QuakeCInitEdicts+QC_ENTRANCE_INIT_OFFSET,x
  .endif
        sta     a:qce+QC_ENTRANCE_INIT_TARGET,x
        inx
        inx
        cpx     #QC_ENTRANCE_INIT_BYTES
        bcc     @EntranceEdicts
.endif
.ifdef PLAYABLE_ROSTER_INITIAL_SEEK
        jsl     QuakeCRosterCloseMsu
.endif
