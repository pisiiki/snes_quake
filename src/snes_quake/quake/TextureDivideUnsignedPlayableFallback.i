TextureDivideUnsignedPlayableFallback:
        ; The arbitrary-width dispatcher reaches this path with R13 set
        ; to TextureDivideUnsigned. Restore it before returning.
        move    R2, #0
        move    R3, #0
        move    R13, #16
TextureDivideUnsignedPlayableBit:
        TEXTURE_DIVIDE_UNSIGNED_STEP
        dec     R13
        bne     TextureDivideUnsignedPlayableBit
        nop
        iwt     R13, #TextureDivideUnsigned
        ret
