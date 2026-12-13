; Stage 2A entry and Stage 2B (100%-cached fan culling + near-straddler +
; in-place admit compaction) for PACKET_BATCH_SELECTOR.
; Stage 2A (PacketLoadProjectedWorldVertex) pre-projects every unseen world
; vertex across the <=256 front-facing faces, so Stage 2B fits lookup, fan
; bounds, near-straddler, and batch compaction into one <=512-byte cache window.

PacketBatchProjectBegin:
        iwt     R10, #PACKET_BATCH_BASE
        sm      (PACKET_BATCH_READ_PTR), R10
        GSU_ABSOLUTE_GOTO PacketLoadProjectedWorldVertex

.macro PACKET_BATCH_SIGNED_BRANCH opcode, target
        .byte opcode
        .assert target - (* + 1) >= -128 && target - (* + 1) <= 127, error, "PacketBatch signed branch exceeds its displacement"
        .byte <(target - (* + 1))
.endmacro

GSU_CACHE_KERNEL_BEGIN PacketBatchFanBegin
        iwt     R3, #WORLD_VERTEX_REMAP
        iwt     R10, #PACKET_BATCH_BASE
        sm      (PACKET_BATCH_READ_PTR), R10
        sm      (PACKET_ADMIT_WRITE_PTR), R10
PacketBatchFanLoadR10:
        inc     R10
        inc     R10                     ; Skip face_id; Stage 2B only needs first/vertices.
        movew   R9, (R10)               ; R9 = face_first
        inc     R10
        inc     R10
        movew   R12, (R10)              ; R12 = face_vertices
        sub     R0
        move    R8, R0                  ; R8[7:0]=ordinal, R8[15:8]=depth_flags
        move    R13, R0
PacketBatchFanLoadBank:
        move    R1, #WORLD_INDICES0_ROM_BANK
        iwt     R4, #WORLD_INDICES_ROM_ADDRESS
        from    R9
        add     R9
        bpl     PacketBatchFanBankReady
        or      R4
        inc     R1
PacketBatchFanBankReady:
        from    R1
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R0
PacketBatchFanReadIndex:
        getb
PacketBatchFanReadIndexHi:
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        inc     R9                      ; Advance index cursor in ROM-fetch shadow.
        getbh
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        add     R0                      ; R0 = 2 * source_index
        to      R4
        add     R3
        movew   R1, (R4)
        from    R1
        to      R2
        add     R1
        bcs     PacketBatchFanNonValid
        nop
        bpl     PacketBatchFanLoadLocal
        nop
        iwt     R10, #PROJECTION_CACHE
PacketBatchFanLoadPair:
        from    R2
        add     R2
        with    R10
        add     R0
        movew   R6, (R10)
        inc     R10
        inc     R10
        movew   R7, (R10)
PacketBatchFanClassify:
        ; Only valid vertices reach Classify; non-valid vertices jump straight
        ; to PacketBatchFanApplyFar and skip FAN_X1/FAN_Y1 RAM writes.
        from    R8
        lob
        beq     PacketBatchFanFirst
        nop
        from    R13
        sub     #7
        beq     PacketBatchFanThreeValidJump
        nop
PacketBatchFanSecond:
PacketBatchFanAdvancePrev:
        ; Overlap FAN_X1's RAM write with R13 update and loop counter before FAN_Y1.
        ; When R12 reaches 0, PacketBatchFanOffscreen never reads FAN_Y1.
        sm      (PACKET_FAN_X1), R6
        with    R13
        or      #6
        dec     R12
        beq     PacketBatchFanOffscreen
        inc     R8
        sm      (PACKET_FAN_Y1), R7
        bra     PacketBatchFanStepROM
        nop
PacketBatchFanThreeValidJump:
        GSU_ABSOLUTE_GOTO PacketBatchFanThreeValid
PacketBatchFanFirst:
        ; Every polygon has >=3 vertices, so vertex 0 never finishes the loop.
        ; Keep FAN_X0 in R5 and FAN_Y0 in R11 across the face loop (zero RAM traffic).
        move    R5, R6
        ibt     R13, #1
        dec     R12
        inc     R8
        move    R11, R7
        bra     PacketBatchFanStepROM
        nop
PacketBatchFanNonValid:
        bmi     PacketBatchFanFarOrUnseen
        nop
PacketBatchFanBehindWithFlag:
        from    R2
        add     R2
        or      #2
        swap
        to      R8
        or      R8
PacketBatchFanApplyFar:
        with    R13
        and     #5
PacketBatchFanNext:
        dec     R12
        beq     PacketBatchFanOffscreen
        inc     R8
PacketBatchFanStepROM:
        moves   R0, R14
        bmi     PacketBatchFanReadIndexHi
        getb
        bra     PacketBatchFanLoadBank
        nop
PacketBatchFanFarOrUnseen:
        with    R2
        add     R2
        bpl     PacketBatchFanApplyFar
        nop
        GSU_ABSOLUTE_GOTO PacketBatchFanUnseenCold
PacketBatchFanLoadLocal:
        GSU_ABSOLUTE_GOTO PacketBatchFanLoadLocalCold
PacketBatchFanOffscreen:
        ; Inline PacketNearStraddler in the same 512B cache window.
        from    R8
        hib
        to      R1
        and     #2
        beq     PacketBatchFanReject
        nop
        or      R13
        and     #5
        bne     PacketBatchFanAccept
        nop
PacketBatchFanReject:
        lm      R10, (PACKET_BATCH_READ_PTR)
        with    R10
        add     #6
        bra     PacketBatchFanAdvanceR10
        nop
PacketBatchFanAccept:
        lm      R10, (PACKET_BATCH_READ_PTR)
        lm      R4, (PACKET_ADMIT_WRITE_PTR)
        from    R4
        cmp     R10
        beq     PacketBatchFanAcceptInPlace
        nop
        ; Batch all 3 reads before all 3 writes to avoid stw->ldw RAM stalls.
        movew   R0, (R10)
        inc     R10
        inc     R10
        movew   R1, (R10)
        inc     R10
        inc     R10
        movew   R2, (R10)
        inc     R10
        inc     R10
        movew   (R4), R0
        inc     R4
        inc     R4
        movew   (R4), R1
        inc     R4
        inc     R4
        movew   (R4), R2
        inc     R4
        inc     R4
        bra     PacketBatchFanAcceptStore
        nop
PacketBatchFanAcceptInPlace:
        with    R10
        add     #6
        move    R4, R10
PacketBatchFanAcceptStore:
        sm      (PACKET_ADMIT_WRITE_PTR), R4
PacketBatchFanAdvanceR10:
        lm      R1, (PACKET_BATCH_WRITE_PTR)
        from    R10
        cmp     R1
        beq     PacketBatchFanDone
        nop
        sm      (PACKET_BATCH_READ_PTR), R10
        GSU_ABSOLUTE_GOTO PacketBatchFanLoadR10
PacketBatchFanDone:
        GSU_ABSOLUTE_GOTO PacketBatchFanFinish
PacketBatchFanThreeValid:
        move    R0, R5
        add     #BSP_VIEW_SCREEN_ADMISSION_GUARD
.if (BSP_VIEW_WIDTH + 2*BSP_VIEW_SCREEN_ADMISSION_GUARD) <= 127
        ibt     R2, #BSP_VIEW_WIDTH + 2*BSP_VIEW_SCREEN_ADMISSION_GUARD
.else
        iwt     R2, #BSP_VIEW_WIDTH + 2*BSP_VIEW_SCREEN_ADMISSION_GUARD
.endif
        cmp     R2
        bcc     PacketBatchFanXIntersects
        nop
        moves   R0, R0
        bmi     PacketBatchFanX0Left
        nop
        with    R2
        sub     #BSP_VIEW_SCREEN_ADMISSION_GUARD
        lm      R4, (PACKET_FAN_X1)
        from    R4
        sub     R2
        bmi     PacketBatchFanXIntersects
        nop
        from    R6
        sub     R2
        bmi     PacketBatchFanXIntersects
        nop
        bra     PacketBatchFanAdvanceThreeValid
        nop
PacketBatchFanX0Left:
        lm      R4, (PACKET_FAN_X1)
        from    R4
        add     #BSP_VIEW_SCREEN_ADMISSION_GUARD
        bpl     PacketBatchFanXIntersects
        nop
        from    R6
        add     #BSP_VIEW_SCREEN_ADMISSION_GUARD
        bpl     PacketBatchFanXIntersects
        nop
        bra     PacketBatchFanAdvanceThreeValid
        nop
PacketBatchFanXIntersects:
        move    R0, R11
        add     #BSP_VIEW_SCREEN_ADMISSION_GUARD
        ibt     R2, #BSP_VIEW_HEIGHT + 2*BSP_VIEW_SCREEN_ADMISSION_GUARD
        cmp     R2
        bcc     PacketBatchFanYIntersects
        nop
        moves   R0, R0
        bpl     PacketBatchFanHasNonnegY
        nop
        ibt     R1, #($100 - BSP_VIEW_SCREEN_ADMISSION_GUARD)
        lm      R4, (PACKET_FAN_Y1)
        from    R4
        cmp     R1
        PACKET_BATCH_SIGNED_BRANCH $06, PacketBatchFanYIntersects
        nop
        from    R7
        cmp     R1
        PACKET_BATCH_SIGNED_BRANCH $06, PacketBatchFanYIntersects
        nop
        bra     PacketBatchFanAdvanceThreeValid
        nop
PacketBatchFanHasNonnegY:
        with    R2
        sub     #BSP_VIEW_SCREEN_ADMISSION_GUARD
        lm      R4, (PACKET_FAN_Y1)
        from    R4
        cmp     R2
        PACKET_BATCH_SIGNED_BRANCH $07, PacketBatchFanYIntersects
        nop
        from    R7
        cmp     R2
        PACKET_BATCH_SIGNED_BRANCH $07, PacketBatchFanYIntersects
        nop
PacketBatchFanAdvanceThreeValid:
        sm      (PACKET_FAN_X1), R6
        dec     R12
        bne     @ThreeValidStoreY1
        inc     R8
        GSU_ABSOLUTE_GOTO PacketBatchFanOffscreen
@ThreeValidStoreY1:
        sm      (PACKET_FAN_Y1), R7
        GSU_ABSOLUTE_GOTO PacketBatchFanStepROM
PacketBatchFanYIntersects:
        ; Stage 2A already pre-projected every vertex of this face — accept immediately.
        GSU_ABSOLUTE_GOTO PacketBatchFanAccept
GSU_CACHE_KERNEL_END PacketBatchFanBegin
.delmacro PACKET_BATCH_SIGNED_BRANCH

PacketBatchFanFinish:
        lm      R0, (PACKET_ADMIT_WRITE_PTR)
        iwt     R1, #PACKET_BATCH_BASE
        cmp     R1
        beq     PacketBatchCheckResume
        nop
        sm      (PACKET_BATCH_READ_PTR), R1
        GSU_ABSOLUTE_GOTO PacketBatchAdmitNext
PacketBatchCheckResume:
        lm      R0, (PACKET_BATCH_RESUME_ID)
        iwt     R1, #BSP_WORLD_FACE_COUNT
        cmp     R1
        beq     PacketBatchAllDone
        nop
        sm      (PACKET_FACE_ID), R0
        iwt     R0, #PACKET_BATCH_BASE
        sm      (PACKET_BATCH_WRITE_PTR), R0
        GSU_ABSOLUTE_GOTO PacketScanNextBitPrime
PacketBatchAllDone:
        GSU_ABSOLUTE_GOTO PacketBuildFaceLookup
PacketBatchFanLoadLocalCold:
        iwt     R10, #VALID
        with    R10
        add     R1
        moveb   R0, (R10)
        dec     R0
        beq     @BatchLocalValid
        nop
        GSU_ABSOLUTE_GOTO PacketProjectionLocalNonValidCold
@BatchLocalValid:
        iwt     R10, #PROJECTED
        GSU_ABSOLUTE_GOTO PacketBatchFanLoadPair
PacketBatchFanUnseenCold:
        ; Rare fallback when PROJECTION_CACHE overflowed during Stage 2A.
        ; R9 (index cursor) is preserved across PacketProjectWorldVertex.
        sm      (PACKET_FAN_X0), R5
        sm      (PACKET_FAN_Y0), R11
        sm      (PACKET_FAN_ORDINAL), R8
        sm      (PACKET_LOCAL_VERTEX), R12
        sm      (PACKET_FAN_VALID), R13
        jal     PacketProjectWorldVertex
        nop
        iwt     R3, #WORLD_VERTEX_REMAP
        ibt     R14, #0                 ; gsu-lint: allow-r14-rom-buffer
        lm      R8, (PACKET_FAN_ORDINAL)
        lm      R12, (PACKET_LOCAL_VERTEX)
        lm      R13, (PACKET_FAN_VALID)
        lm      R11, (PACKET_FAN_Y0)
        move    R0, R5
        lm      R5, (PACKET_FAN_X0)
        moves   R0, R0
        bne     @BatchUnseenValid
        nop
        GSU_ABSOLUTE_GOTO PacketBatchFanApplyFar
@BatchUnseenValid:
        GSU_ABSOLUTE_GOTO PacketBatchFanClassify
