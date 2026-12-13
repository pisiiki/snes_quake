; The prepared divide and its correction preserve R1. Keep the signed
; component there and divide its unsigned magnitude in R0.
        moves   R0, R1
        bpl     ConvexProjectMagnitudeReady
        nop
        not
        inc     R0
ConvexProjectMagnitudeReady:
        moves   R4, R4
        bne     ConvexProjectDivide
        nop
        cmp     R2
        bcc     ConvexProjectDivide
        nop
        iwt     R3, #2048
        bra     ConvexProjectSignedQuotient
        nop
ConvexProjectDivide:
        move    R7, R11
        move    R5, R10
        jal     TextureDivideQ12Prepared
        nop
        move    R10, R5
        move    R11, R7
        with    R3
        lsr
ConvexProjectSignedQuotient:
        moves   R1, R1
        bpl     ConvexProjectScale
        nop
        with    R3
        not
        inc     R3
ConvexProjectScale:
        ; Keep the legacy signed Q11 quotient in R3 and return 4*q in
        ; both R0 and R1. The final ADD has identical operands and flags.
        from    R3
        add     R3
        add     R0
        move    R1, R0
ConvexProjectComponentDone:
        ret
        nop
