.ifdef PLAYABLE_AXIAL_FACE_FLAGS
        ibt     R1, #$1C
        from    R6
        and     R1
        bne     PacketScanAxialFacePlane
        lsr                             ; 4 * tag becomes a word offset.
        jal     PacketGeneralFacePlaneDot
  .ifdef PLAYABLE_AXIAL_FACE_BOUNDS
        with    R6                      ; No bound in a general plane.
        sub     R6
  .endif
        bra     PacketScanCompareFacePlane
        nop
PacketScanAxialFacePlane:
        ; Start the ROM distance fetch before loading the cached camera word to
        ; hide both 5-cycle SuperFX ROM buffer stalls.
.ifdef PLAYABLE_COMPACT_FACE_PLANES
        GSU_SET_ROM_BUFFER_ADDRESS R4
.else
        to      R14                     ; gsu-lint: allow-r14-rom-buffer
        from    R4
        add     #3
.endif
        iwt     R9, #GSU_PACKET_FACE_CAMERA_POSITIVE-2
        with    R9
        add     R0
        getb
        inc     R14                     ; gsu-lint: allow-r14-rom-buffer
        movew   R12, (R9)
        to      R10
        getbh
PacketScanCompareFacePlane:
.else
        GSU_SET_ROM_BUFFER_ADDRESS R4
.include "quake/PacketFacePlaneDot.i"
.endif
