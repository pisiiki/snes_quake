.ifdef QC_GIB_TRACK
        dec     a:.loword(quakec_sounds)
        lda     #QC_GIB_TRACK
        jsl     GameplayPlayTrackLong
.else
        lda     #GAMEPLAY_GIB_SAMPLE
        jsl     GameplayPlayMapCueAcknowledged
.endif
