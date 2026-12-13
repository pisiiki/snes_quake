; Append only live slots before the normal visibility and depth passes. Their
; marked token bytes cannot alias the BSP's ROM-resident QBA1 state ordinals.
        lm      R3, (ALIAS_TOKEN_COUNT)
        iwt     R10, #GSU_ALIAS_TOKENS_OFFSET
        with    R10
        add     R3
        iwt     R4, #GSU_START_FIREBALL_POSES
        iwt     R5, #GSU_START_FIREBALL_TOKEN
        move    R12, #6
        iwt     R13, #.loword(StartFireballNextToken)
StartFireballNextToken:
        movew   R0, (R4)
        moves   R0, R0
        bmi     StartFireballSkipToken
        nop
        moveb   (R10), R5
        inc     R10
        inc     R3
StartFireballSkipToken:
        with    R4
        add     #8
        loop
        inc     R5
        sm      (ALIAS_TOKEN_COUNT), R3
