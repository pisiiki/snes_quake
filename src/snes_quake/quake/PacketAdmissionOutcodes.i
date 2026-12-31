; X3 has no projected-pair consumer after the fan. Keep the four-bit
; guard code under the new local ID and emit the original four-byte vertex.
        move    R0, #WORLD_VERTICES_ROM_BANK
        romb
        from    R4
        add     R4
        iwt     R2, #.loword(WORLD_VERTICES_ROM_ADDRESS + $20000 - 2*WORLD_VERTEX_REMAP)
        to      R14                     ; gsu-lint: allow-r14-rom-buffer
        add     R2
        from    R1
        add     R1
        add     R0
        move    R2, R0                  ; Four-byte offset in VERTICES.
        iwt     R10, #PROJECTED
        with    R10
        add     R2
        movew   (R10), R8
        with    R8
        and     #15
        add     R0
        add     R0
        or      R8
        stw     (R4)
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        iwt     R10, #VERTICES
        with    R10
        add     R2
        getbh
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        movew   (R10), R0
        inc     R10
        inc     R10
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        movew   (R9), R1
        inc     R9
        inc     R9
        inc     R1
        getbh
        movew   (R10), R0
        loop
        inc     R5
        GSU_ABSOLUTE_GOTO PacketAdmissionCopyDone
