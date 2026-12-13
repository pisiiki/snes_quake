.ifdef PLAYABLE_SHARED_STOCK_QUAKEC
        .assert .defined(PLAYABLE_E1M1_LINKED_QC_CODE) = 0, error, "Shared QuakeC requires generic far reads"
        .pushseg
        .segment "BSP_CPU_QUAKEC_STOCK_PROGRAM"
.endif
QuakeCCode:
.ifdef PLAYABLE_E1M1_LINKED_QC_CODE
        .include "Data/PlayableQuakeCCode.i"
        .assert * - QuakeCCode = QC_CODE_BYTES, error, "Linked QuakeC records changed size"
.else
        .incbin "Data/QuakeBSPQuakeCCode.bin"
.endif
.ifdef PLAYABLE_SHARED_STOCK_QUAKEC
        .popseg
.endif
