; Both raster overlays replay staged rows with R2 holding the logical Y.
.macro TEXTURE_BEGIN_PREPARED_SPAN
        sm      (TEXTURE_SPAN_RETURN), R11
        iwt     R10, #GSU_TEXTURE_COORD_MAP_OFFSET
        with    R10
        add     R2
        moveb   R2, (R10)
        sm      (TEXTURE_PLOT_Y), R2
.endmacro

; Store one edge directly in a raw 16-byte stage record. R2 selects the
; left or right word of each pair. Only the right edge advances the row.
.macro TEXTURE_STAGE_INTERLEAVED_EDGE finish_right
        .local FinishRight
        lm      R10, (TEXTURE_COORD_PTR)
        with    R10
        add     R2
        movew   (R10), R0
        with    R10
        add     #4
        movew   (R10), R8
        with    R10
        add     #4
        movew   (R10), R9
        with    R10
        add     #4
        movew   (R10), R12
        dec     R2
        bpl     FinishRight
        nop
        ret
        nop
FinishRight:
        GSU_ABSOLUTE_GOTO finish_right
.endmacro

.macro TEXTURE_STAGE_X3_EDGE side, stage_row, fallback
        nop                             ; Edge intersection delay slot.
        lm      R1, (TEXTURE_LIGHTMAP_FAST_ROUTINE)
        moves   R1, R1
        bmi     fallback
        nop
        move    R2, #side
        jal     stage_row
        nop
.endmacro

; R10 starts at the left X of a crossed row and ends one record later.
.macro TEXTURE_STAGE_SWAP_PAIRS loop_label
        move    R12, #4
loop_label:
        movew   R0, (R10)
        inc     R10
        inc     R10
        movew   R1, (R10)
        movew   (R10), R0
        dec     R10
        dec     R10
        movew   (R10), R1
        with    R10
        add     #4
        dec     R12
        bne     loop_label
        nop
.endmacro
