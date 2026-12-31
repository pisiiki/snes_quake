; Stage 2A entry and Stage 2B (100%-cached fan culling + near-straddler +
; admission pointers) for PACKET_BATCH_SELECTOR.
; Stage 2A (PacketLoadProjectedWorldVertex) pre-projects every unseen world
; vertex across the <=256 front-facing faces, so Stage 2B fits lookup, fan
; bounds, near-straddler, and pointer output into one <=512-byte cache window.

GSU_CACHE_KERNEL_BEGIN PacketBatchProjectBegin
        iwt     R13, #PacketBatchProjReadIndex
.ifdef VISIBILITY_STREAM_REMAP
        bra     PacketBatchDecodeStart
        nop
PacketBatchProjectSingle:
        cache
        ibt     R3, #$FF
        iwt     R13, #PacketBatchProjReadAndClearIndex
PacketBatchDecodeStart:
.endif
        ; Decode once into idle face-plane storage. Store remap addresses,
        ; since admission may replace a projection tag with a local ID.
        iwt     R10, #PACKET_BATCH_BASE
        lm      R7, (PACKET_BATCH_WRITE_PTR)
        iwt     R8, #PACKET_BATCH_REMAPS-2
        iwt     R5, #WORLD_VERTEX_REMAP
        iwt     R6, #WORLD_INDICES_ROM_ADDRESS
        .assert WORLD_INDICES_ROM_ADDRESS = $8000, error, "World index base changed"
        .assert WORLD_INDICES1_ROM_BANK = WORLD_INDICES0_ROM_BANK + 1, error, "Nonconsecutive index banks"
PacketBatchDecodeFace:
        inc     R10
        inc     R10
        movew   R9, (R10)
        from    R8
        add     #2
        movew   (R10), R0
        inc     R10
        inc     R10
        movew   R12, (R10)
        move    R1, #WORLD_INDICES0_ROM_BANK
        from    R9
        add     R9
        bpl     PacketBatchSetBank
        or      R6
        inc     R1
PacketBatchSetBank:
        from    R1
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R0
        inc     R10
.ifdef VISIBILITY_STREAM_REMAP
        jmp     R13
        inc     R10
.else
        inc     R10
.endif
        ; The generator pads each face to stay in one 8192-entry S/T
        ; bank. Its parallel 16-bit index stream therefore also stays in-bank.
        .assert BSP_WORLD_TEXTURE_COORD_RECORD_BYTES = 4 && BSP_WORLD_INDEX_COUNT <= $8000, error, "World index bank layout changed"
.macro PACKET_DECODE_INDEX clear
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        inc     R8
        inc     R8
        getbh
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        add     R0
        add     R5
  .if clear
        ; Decode the entire packet before projection. Duplicate writes are safe.
        movew   (R0), R3
  .endif
        loop
        movew   (R8), R0
.endmacro
PacketBatchProjReadIndex:
        PACKET_DECODE_INDEX 0
.ifdef VISIBILITY_STREAM_REMAP
        bra     PacketBatchDecodeNext
        nop
PacketBatchProjReadAndClearIndex:
        PACKET_DECODE_INDEX 1
.endif
.delmacro PACKET_DECODE_INDEX
PacketBatchDecodeNext:
        from    R10
        cmp     R7
        bne     PacketBatchDecodeFace
        nop
        inc     R8
        inc     R8
        movew   (R8), R12              ; Zero terminates the projection pass.
        iwt     R9, #PACKET_BATCH_REMAPS
        GSU_ABSOLUTE_GOTO PacketLoadProjectedWorldVertex
GSU_CACHE_KERNEL_END PacketBatchProjectBegin

.macro PACKET_BATCH_SIGNED_BRANCH opcode, target
        .byte opcode
        .assert target - (* + 1) >= -128 && target - (* + 1) <= 127, error, "PacketBatch signed branch exceeds its displacement"
        .byte <(target - (* + 1))
.endmacro

GSU_CACHE_KERNEL_BEGIN PacketBatchFanBegin
        iwt     R10, #PACKET_BATCH_LIMIT
        iwt     R8, #PACKET_BATCH_BASE
        bra     PacketBatchFanLoad
        inc     R8
        ; Keep the common three-vertex branch in range.
PacketBatchFanApplyFar:
        ibt     R2, #21                 ; Keep pending-behind and validity bits 0 and 2.
        with    R13
        and     R2
        bra     PacketBatchFanNext
        nop
.ifndef PACKET_FAN_OUTCODES
PacketBatchFanFarOrUnseen:
        with    R2
        add     R2
        bpl     PacketBatchFanApplyFar
        nop
        ; Only the overflow fallback needs the original remap address in R4.
        from    R9
        sub     #2
        movew   R4, (R0)
        GSU_ABSOLUTE_GOTO PacketBatchFanUnseenCold
.endif
PacketBatchFanLoad:
        inc     R8                      ; First increment was in the branch delay slot.
        movew   R9, (R8)
        inc     R8
        inc     R8
        movew   R12, (R8)               ; Keep the count address through fan tests.
        ibt     R13, #8                 ; 8 = initial, 16 = behind with no valid vertex yet.
PacketBatchFanReadIndex:
.ifdef PACKET_FAN_OUTCODES
        ; Every unseen vertex publishes a tag during projection. Local and
        ; nonlocal tags retain exactly the same low nibble across batches.
        ldw     (R9)
        inc     R9
        ldw     (R0)
        inc     R9
        to      R6
        and     #15
        from    R6
        sub     #12
        bcs     PacketBatchFanNonValid
        nop
.else
        ; R3/R1 retain the preceding fan vertex. Each path advances R9
        ; a second time after testing the doubled tag's sign.
        ldw     (R9)
        inc     R9
        ldw     (R0)
        to      R2
        add     R0
        bcs     PacketBatchFanNonValid
        nop
        bpl     PacketBatchFanLoadLocal
        inc     R9
PacketBatchFanLoadPair:
        movew   R6, (R2)
        inc     R2
        inc     R2
        movew   R7, (R2)
.endif
PacketBatchFanClassify:
        ; Values 0..7 track fan validity. 7 forms a triangle. A valid
        ; vertex after a behind vertex (16) always straddles the near plane.
        from    R13
        sub     #7
        beq     PacketBatchFanThreeValid
        nop
        bpl     PacketBatchFanFirst
        dec     R0                      ; Initial 8 gives zero. Pending 16 gives eight.
PacketBatchFanSecond:
PacketBatchFanAdvancePrev:
        move    R3, R6
        with    R13
        or      #6
.ifndef PACKET_FAN_OUTCODES
        move    R1, R7
.endif
        dec     R12
        bne     PacketBatchFanReadIndex
        nop
        bra     PacketBatchFanOffscreen
        nop
PacketBatchFanFirst:
        bne     PacketBatchFanAccept
        dec     R12                     ; Dead on acceptance.
        ; Every polygon has >=3 vertices, so vertex 0 never finishes the loop.
        ; Keep FAN_X0 in R5 and FAN_Y0 in R11 across the face loop (zero RAM traffic).
        move    R5, R6
        ibt     R13, #1
.ifndef PACKET_FAN_OUTCODES
        move    R11, R7
.endif
        bra     PacketBatchFanReadIndex
        nop
PacketBatchFanNonValid:
.ifdef PACKET_FAN_OUTCODES
        sub     #2
        beq     PacketBatchFanApplyFar
        nop
        ; Double here and again below to put the positive-near flag in bit 2.
        from    R6
        to      R2
        add     R6
.else
        bmi     PacketBatchFanFarOrUnseen
        inc     R9
.endif
PacketBatchFanBehindWithFlag:
        from    R2
        add     R2
        ; Bit 2 is positive-near. Bit 0 or 2 in R13 means a valid
        ; vertex was already seen. Neither condition can be undone.
        or      R13
        and     #5
        bne     PacketBatchFanAccept
        nop
        ibt     R13, #16
PacketBatchFanNext:
        dec     R12
        bne     PacketBatchFanReadIndex
        nop
        bra     PacketBatchFanOffscreen
        nop
.ifndef PACKET_FAN_OUTCODES
PacketBatchFanLoadLocal:
        GSU_ABSOLUTE_GOTO PacketBatchFanLoadLocalCold
.endif
PacketBatchFanAccept:
        movew   (R10), R8
        inc     R10
        inc     R10
PacketBatchFanOffscreen:
PacketBatchFanReject:
        inc     R8
        inc     R8
        lm      R1, (PACKET_BATCH_WRITE_PTR)
        from    R8
        cmp     R1
        bne     PacketBatchFanLoad
        inc     R8                      ; Dead when the batch ends.
PacketBatchFanDone:
        sub     R0
        stw     (R10)
        GSU_ABSOLUTE_GOTO PacketBatchFanFinish
PacketBatchFanThreeValid:
.ifdef PACKET_FAN_OUTCODES
        ; Reject only if all three points are outside the same half-space.
        from    R5
        and     R3
        and     R6
        beq     PacketBatchFanAccept
        nop
        move    R3, R6
        bra     PacketBatchFanNext
        nop
.else
        from    R5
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
        from    R3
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
        from    R3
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
        from    R11
        add     #BSP_VIEW_SCREEN_ADMISSION_GUARD
        ibt     R2, #BSP_VIEW_HEIGHT + 2*BSP_VIEW_SCREEN_ADMISSION_GUARD
        cmp     R2
        bcc     PacketBatchFanAccept
        nop
        moves   R0, R0
        bpl     PacketBatchFanHasNonnegY
        nop
        ibt     R2, #($100 - BSP_VIEW_SCREEN_ADMISSION_GUARD)
        from    R1
        cmp     R2
        PACKET_BATCH_SIGNED_BRANCH $06, PacketBatchFanAccept
        nop
        from    R7
        cmp     R2
        PACKET_BATCH_SIGNED_BRANCH $06, PacketBatchFanAccept
        nop
        bra     PacketBatchFanAdvanceThreeValid
        nop
PacketBatchFanHasNonnegY:
        with    R2
        sub     #BSP_VIEW_SCREEN_ADMISSION_GUARD
        from    R1
        cmp     R2
        PACKET_BATCH_SIGNED_BRANCH $07, PacketBatchFanAccept
        nop
        from    R7
        cmp     R2
        PACKET_BATCH_SIGNED_BRANCH $07, PacketBatchFanAccept
        nop
PacketBatchFanAdvanceThreeValid:
        move    R3, R6
        dec     R12
        bne     @ThreeValidStoreY1
        nop
        GSU_ABSOLUTE_GOTO PacketBatchFanOffscreen
@ThreeValidStoreY1:
        move    R1, R7
        GSU_ABSOLUTE_GOTO PacketBatchFanReadIndex
.endif
GSU_CACHE_KERNEL_END PacketBatchFanBegin
.delmacro PACKET_BATCH_SIGNED_BRANCH

PacketBatchFanFinish:
        iwt     R1, #PACKET_BATCH_LIMIT
        from    R10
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
        iwt     R13, #PACKET_BATCH_WORDS-BSP_WORLD_MAX_FACE_VERTICES
        GSU_ABSOLUTE_GOTO PacketScanNextBitPrime
PacketBatchAllDone:
        GSU_ABSOLUTE_GOTO PacketBuildFaceLookup
.ifndef PACKET_FAN_OUTCODES
PacketBatchFanLoadLocalCold:
        from    R2
        lsr
        iwt     R4, #VALID
        with    R4
        add     R0
        moveb   R0, (R4)
        dec     R0
        beq     @BatchLocalValid
        nop
        GSU_ABSOLUTE_GOTO PacketProjectionLocalNonValidCold
@BatchLocalValid:
        iwt     R4, #PROJECTED
        with    R2                      ; Double the local index a second time.
        add     R2
        with    R2
        add     R4
        GSU_ABSOLUTE_GOTO PacketBatchFanLoadPair
.endif
.ifndef PLAYABLE_AXIAL_FACE_BOUNDS
.include "quake/PacketBatchFallback.i"
.endif
.ifdef PACKET_FAN_OUTCODES
.include "quake/BrushPainterOverflow.i"
        .res $13B - (* - PacketBatchFanBegin), $01  ; Preserve the reciprocal entry.
.endif
