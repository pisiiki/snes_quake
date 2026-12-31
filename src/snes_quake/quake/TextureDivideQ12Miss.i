TextureDivideQ12HotMirrorMiss:
.ifdef PLAYABLE_COMPACT_Q12_RECIPROCALS
        iwt     R4, #GSU_DIVIDE_Q12_RECIPROCAL_ENTRIES_PER_BANK
        from    R1
        sub     R4
        bcs     TextureDivideQ12PackedTailJump
        nop
TextureDivideQ12BankReady:
        move    R0, #GSU_DIVIDE_Q12_RECIPROCAL_FIRST_ROM_BANK
        romb
        from    R1
        add     R1
        add     R0
        iwt     R4, #GSU_DIVIDE_Q12_RECIPROCAL_ROM_ADDRESS + 2
        to      R14                     ; gsu-lint: allow-r14-rom-buffer
        add     R4
        ; Hot mirror covers >= 2048 entries: high limb is 0 for d >= 4097 (R1 >= 4096)
        ; and 1 for 2049 <= d <= 4096. Compute R12 in the ROM fetch shadow (skip 2 ROM reads).
        move    R12, #0
  .if GSU_DIVIDE_Q12_HOT_MIRROR_LOOKUP_ENTRIES < 4096
        add     R0
        bmi     :+
        getb
        inc     R12
:
  .else
        getb
  .endif
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        to      R13
        getbh
        jmp     R10
        nop
TextureDivideQ12PackedTailJump:
        move    R1, R0
        move    R0, #GSU_DIVIDE_Q12_RECIPROCAL_FIRST_ROM_BANK
        move    R12, #0
        GSU_ABSOLUTE_GOTO TextureDivideQ12PackedTail
.else
        move    R0, #GSU_DIVIDE_Q12_RECIPROCAL_FIRST_ROM_BANK
        iwt     R4, #GSU_DIVIDE_Q12_RECIPROCAL_ENTRIES_PER_BANK
TextureDivideQ12SelectBank:
        with    R1
        cmp     R4
        bcc     TextureDivideQ12BankReady
        nop
        move    R12, #0
        QuakeNextQ12Bank TextureDivideQ12SelectBank, TextureDivideQ12PackedTail
TextureDivideQ12BankReady:
        romb
        from    R1
        add     R1
        add     R0
        iwt     R4, #GSU_DIVIDE_Q12_RECIPROCAL_ROM_ADDRESS
        to      R14                     ; gsu-lint: allow-r14-rom-buffer
        add     R4
        BSP_ROM_LOAD_WORD R12           ; high base-2^15 limb
        getb                            ; low base-2^15 limb (drop dead trailing inc R14)
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        to      R13
        getbh
        jmp     R10
        nop
.endif
