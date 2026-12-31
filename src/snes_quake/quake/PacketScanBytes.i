PacketScanByteLoop:
        cmp     R1
        bcc     PacketScanHasFaces      ; An empty partial tail can pass the count.
        nop
        GSU_ABSOLUTE_GOTO PacketScanDone
PacketScanHasFaces:
        moveb   R7, (R10)
        moves   R7, R7
        bne     PacketScanByteNonzero
        inc     R10
        add     #8
  .if PACKET_BATCH_SELECTOR
        bra     PacketScanByteLoop
        nop
  .else
        bra     PacketScanEmptyBytePrime
        nop
  .endif
PacketScanByteNonzero:
        sm      (PACKET_VIS_POINTER), R10
        move    R3, #8
.if PACKET_BATCH_SELECTOR && (BSP_WORLD_FACE_COUNT .mod 8)
        ; Clamp the last visibility byte once, before the first face or any
        ; batch spill. The inner loop can then stop on the last set bit.
        iwt     R1, #(BSP_WORLD_FACE_COUNT & $FFF8)
        cmp     R1
        bne     PacketScanFastBitLoop
        nop
        ibt     R1, #((1 << (BSP_WORLD_FACE_COUNT .mod 8)) - 1)
        with    R7
        and     R1
        beq     PacketScanByteExhausted
        nop
.endif
        bra     PacketScanFastBitLoop
        nop
