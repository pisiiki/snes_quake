.if BSP_RENDER_SCALE = 2 || BSP_QUAKEC_GAMEPLAY
PACKET_CAPACITY_MASK = PACKET_PAINTER_STACK
PACKET_CAPACITY_STATE = PACKET_CAPACITY_MASK + ((BSP_WORLD_FACE_BITSET_BYTES+1)&$FFFE)
PACKET_CAPACITY_RETURN = PACKET_CAPACITY_STATE + 16
.assert PACKET_CAPACITY_RETURN+2 <= PACKET_PAINTER_STACK_END, error, "Retry mask exceeds idle painter stack"
.endif

; PacketBegin's existing pointer initialization is moved, not duplicated.
.macro BSP_PACKET_CAPACITY_BEGIN
  .if BSP_RENDER_SCALE = 2 || BSP_QUAKEC_GAMEPLAY
        iwt     R0, #WORLD_VISIBILITY
        sm      (PACKET_VIS_POINTER), R0
PacketCapacityBeginCommon:
  .endif
.endmacro

.macro BSP_PACKET_CAPACITY_ORIGINAL_POINTER
  .if BSP_RENDER_SCALE <> 2 && !BSP_QUAKEC_GAMEPLAY
        iwt     R0, #WORLD_VISIBILITY
        sm      (PACKET_VIS_POINTER), R0
  .endif
.endmacro

.macro BSP_PACKET_CAPACITY_REJECT counter
  .if BSP_RENDER_SCALE = 2 || BSP_QUAKEC_GAMEPLAY
        .assert (counter <= $01FE) && ((counter & 1) = 0), error, "Capacity rejection slot no longer short"
        iwt     R7, #counter
        GSU_ABSOLUTE_GOTO PacketCapacityEnter
        .res 4, $01
  .else
        lm      R0, (counter)
        inc     R0
        sm      (counter), R0
        GSU_ABSOLUTE_GOTO PacketScanNextBit
  .endif
.endmacro

; The original decoder body is used unchanged in X2 and generated F3.
; Input R0=source vertex ordinal; output exact signed Q2 deltas R1/R2/R3.
.macro BSP_PACKET_LOAD_WORLD_VIEW_DELTAS doubled_index
  .ifnblank doubled_index
        add     R0                       ; 4v from caller's 2v
        iwt     R4, #WORLD_VERTICES_ROM_ADDRESS
        with    R4
        add     R0
  .else
        move    R1, R0
        with    R1
        add     R1                       ; 2v
        with    R1
        add     R1                       ; 4v
        iwt     R4, #WORLD_VERTICES_ROM_ADDRESS
        with    R4
        add     R1
  .endif
        move    R0, #WORLD_VERTICES_ROM_BANK
        romb
        GSU_SET_ROM_BUFFER_ADDRESS R4
        ; Interleave the 4 ROM vertex byte loads with camera loads and mult #4
        ; to hide the 5-cycle SuperFX ROM buffer fetch latency on every byte.
        lm      R5, (PACKET_CAMERA_Q2_X)
        to      R1
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        with    R1
        mult    #4
        with    R1
        sub     R5
        lm      R5, (PACKET_CAMERA_Q2_Y)
        to      R2
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        with    R2
        mult    #4
        with    R2
        sub     R5
        lm      R5, (PACKET_CAMERA_Q2_Z)
        to      R3
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        with    R3
        mult    #4
        with    R3
        sub     R5
        getb
        ; Add the packed two-bit Q2 residuals: (base*4 - cam) + rem == (base*4 + rem) - cam.
        ibt     R4, #3
        to      R5
        and     R4
        with    R1
        add     R5
        lsr
        lsr
        to      R5
        and     R4
        with    R2
        add     R5
        lsr
        lsr
        and     R4
        with    R3
        add     R0
.endmacro
