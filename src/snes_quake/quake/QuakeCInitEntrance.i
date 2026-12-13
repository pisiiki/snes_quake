; Recreate the entire entrance template, including zero words, on restart.
        ldx     #QC_ENTRANCE_INIT_BYTES-2
@ClearEntrance:
        stz     a:qce+QC_ENTRANCE_INIT_TARGET,x
        dex
        dex
        bpl     @ClearEntrance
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
@EntranceInitialized:
