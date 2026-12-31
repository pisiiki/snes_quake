PacketBatchFanUnseenCold:
        ; Rare fallback when PROJECTION_CACHE overflowed during Stage 2A.
        ; R9 (index cursor) is preserved across PacketProjectWorldVertex.
        sm      (PACKET_FAN_X0), R5
        sm      (PACKET_FAN_Y0), R11
        sm      (PACKET_FAN_X1), R3
        sm      (PACKET_FAN_Y1), R1
        sm      (PACKET_FAN_ORDINAL), R8
        sm      (PACKET_LOCAL_VERTEX), R12
        sm      (PACKET_FAN_VALID), R13
        sm      (PACKET_ADMIT_WRITE_PTR), R10
        iwt     R0, #WORLD_VERTEX_REMAP
        from    R4
        sub     R0
        jal     PacketProjectWorldVertex
        nop
        lm      R8, (PACKET_FAN_ORDINAL)
        lm      R12, (PACKET_LOCAL_VERTEX)
        lm      R13, (PACKET_FAN_VALID)
        lm      R10, (PACKET_ADMIT_WRITE_PTR)
        lm      R11, (PACKET_FAN_Y0)
        lm      R3, (PACKET_FAN_X1)
        lm      R1, (PACKET_FAN_Y1)
        move    R0, R5
        lm      R5, (PACKET_FAN_X0)
        moves   R0, R0
        bne     @BatchUnseenValid
        nop
        GSU_ABSOLUTE_GOTO PacketBatchFanApplyFar
@BatchUnseenValid:
        GSU_ABSOLUTE_GOTO PacketBatchFanClassify
