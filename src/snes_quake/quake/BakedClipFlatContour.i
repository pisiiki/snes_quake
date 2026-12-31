; Clip six-byte XYZ records, then restore ten-byte XYZ/S/T records for projection.
.macro BAKED_CLIP_FLAT_CONTOUR plane_loop, expand_contour, expand_vertex
plane_loop:
        jal     ConvexClipPlane
        nop
        lm      R12, (CONVEX_OUTPUT_COUNT)
        from    R12
        sub     #3
        bcs     :+
        nop
        GSU_ABSOLUTE_GOTO TextureFaceDone
:       sm      (CONVEX_COUNT), R12
        lm      R10, (CONVEX_OUTPUT_PTR)
        lm      R8, (CONVEX_INPUT_PTR)
        sm      (CONVEX_INPUT_PTR), R10
        sm      (CONVEX_OUTPUT_PTR), R8
        lm      R0, (CONVEX_PLANE)
        inc     R0
        sm      (CONVEX_PLANE), R0
        sub     #4
        bne     plane_loop
        nop
expand_contour:
        ; TextureClipFaceProject immediately re-primes CBR via TextureShadeProjectLoopCache.
        cache
        sm      (CONVEX_INPUT_PTR), R8
        iwt     R13, #expand_vertex
expand_vertex:
        ldw     (R10)
        inc     R10
        inc     R10
        movew   R2, (R10)
        inc     R10
        inc     R10
        movew   R3, (R10)
        stw     (R8)
        inc     R8
        inc     R8
        movew   (R8), R2
        inc     R8
        inc     R8
        movew   (R8), R3
  .if .defined(PLAYABLE_FLAT_BRUSH_PROJECTIVE_EDGE) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID))
        with    R8
        add     #6
  .else
        move    R1, #0
        inc     R8
        inc     R8
        movew   (R8), R1
        inc     R8
        inc     R8
        movew   (R8), R1
        inc     R8
        inc     R8
  .endif
        inc     R10
        loop
        inc     R10
        GSU_ABSOLUTE_GOTO TextureClipFaceProject
.endmacro
