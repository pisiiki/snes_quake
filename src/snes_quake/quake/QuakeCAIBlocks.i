.ifdef PLAYABLE_E1M1_LINKED_AI_BLOCKS
        .pushseg
        .segment "BSP_QUAKEC"
        RW_assume a16i16
        .include "Data/PlayableQuakeCAINear.i"
.ifdef PLAYABLE_E1M1_LINKED_RANGE_SQUARED
QCOpRangeLength:
QCOpRangeLengthWithReturnPc:
        jml     QCRangeSquaredLength
.endif
        .segment "BSP_CPU_QUAKEC_AI_BLOCKS"
QCAIBlocksStart:
        .include "Data/PlayableQuakeCAIBodies.i"
        .popseg
.endif
