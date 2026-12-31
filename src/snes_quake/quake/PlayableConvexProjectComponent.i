; The alias path also needs the unsaturated signed Q11 value in R3.
; R5 carries the axis pointer through both calls. Leave R2 and R10 live.
        cache
        move    R5, R10
        moves   R0, R1
        bpl     @Magnitude
        nop
        not
        inc     R0
@Magnitude:
        moves   R4, R4
        bne     @Divide
        cmp     R2
        bcc     @Divide
        nop
        iwt     R3, #4096
        bra     @Scale
        nop
@Divide:
        ; Use the same prepared reciprocal as TextureDivideQ12Prepared.
        ; Keep the input magnitude in R0 for the exact residual check.
        lm      R6, (TEXTURE_RECIPROCAL_HIGH)
        to      R6
        lmult
        move    R3, R4
        lm      R6, (TEXTURE_RECIPROCAL_LOW)
        to      R6
        lmult
        with    R6
        rol
        with    R3
        add     R6
        ; For 0 <= magnitude <= $8000 the sign bit changes on subtract
        ; exactly when (low product & $7fff) < magnitude.
        from    R4
        to      R6
        sub     R0
        with    R6
        xor     R4
        bpl     @Scale
        nop
@Correct:
        move    R6, R2
        from    R3
        to      R6
        lmult
        lob
        swap
        add     R0
        add     R0
        add     R0
        add     R0
        sub     R4
        bpl     @Scale
        nop
        dec     R3
@Scale:
.if BSP_RENDER_SCALE = 2
        from    R3
        add     R3
        add     R3
        with    R3
        lsr
.else
        with    R3
        lsr
        from    R3
        add     R3
        add     R0
.endif
        moves   R1, R1
        bpl     @Positive
        not
        with    R3
        not
        inc     R3
        jmp     R11
        inc     R0
@Positive:
        jmp     R11
        not
