.ifdef PLAYABLE_E1M1_LINKED_AI_BLOCKS
        .pushseg
        .segment "BSP_QUAKEC"
        RW_assume a16i16
        .include "Data/PlayableQuakeCAINear.i"
.ifdef PLAYABLE_E1M1_LINKED_RANGE_SQUARED
  .ifndef PLAYABLE_E1M2_CASTLE_RANGE
QCOpRangeLength:
QCOpRangeLengthWithReturnPc:
        jml     QCRangeSquaredLength
  .endif
.endif
        .segment "BSP_CPU_QUAKEC_AI_BLOCKS"
QCAIBlocksStart:
        .include "Data/PlayableQuakeCAIBodies.i"
        .include "quake/FireBulletsFast.s"
        .popseg
.endif
.ifdef PLAYABLE_E1M2_CASTLE_RANGE
        .pushseg
        .segment "BSP_QUAKEC_BYTECODE"
        RW_assume a16i16
QCOpRangeLength:
QCOpRangeLengthWithReturnPc:
        .assert ^QCOpRangeLength = ^QuakeCDispatch, lderror, "Range shortcut escaped VM bank"
        .include "Data/PlayableQuakeCCastleRange.i"
        .popseg
.elseif .defined(PLAYABLE_E1M1_LINKED_RANGE_SQUARED) && !.defined(PLAYABLE_E1M1_LINKED_AI_BLOCKS)
        .pushseg
        .segment "BSP_QUAKEC_BYTECODE"
        RW_assume a16i16
QCOpRangeLength:
QCOpRangeLengthWithReturnPc:
        .assert ^QCOpRangeLength = ^QuakeCDispatch, lderror, "Range shortcut escaped VM bank"
        .include "Data/PlayableQuakeCCastleRange.i"
        .popseg
.endif
