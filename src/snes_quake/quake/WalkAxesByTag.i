; Keep the word pair at its encoded tag-byte offset in CPU-only ROM.
.pushseg
.ifdef PLAYABLE_E1M2_OBLIQUE_OPT
.segment "BSP_QUAKEC_INIT"
.else
.segment "BSP_QUAKEC_BYTECODE"
.endif
.macro WALK_AXES_BY_TAG axis_a, axis_b
        .word axis_a, axis_b
        .res 28, 0
.endmacro
WalkAxesByTag:
        WALK_AXES_BY_TAG 0, 2
        WALK_AXES_BY_TAG 0, 4
        WALK_AXES_BY_TAG 2, 4
        WALK_AXES_BY_TAG 0, 0
        WALK_AXES_BY_TAG 2, 0
        WALK_AXES_BY_TAG 4, 0
        WALK_AXES_BY_TAG 4, 0
        .word 0, 0
.delmacro WALK_AXES_BY_TAG
        .assert * - WalkAxesByTag = $E4, error, "Encoded plane axis table has the wrong extent"
.popseg
