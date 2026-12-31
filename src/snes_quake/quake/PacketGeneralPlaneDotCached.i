; Cached general face-plane dot helper inside PacketScanLoadByte's 512B cache
; window (eliminates uncached PacketAxialFaceFlags fetches across all 8 modes).
.ifdef PLAYABLE_AXIAL_FACE_FLAGS
  .ifdef PLAYABLE_MAP_ID
    .if (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID)
PacketGeneralFacePlaneDot:
        GSU_SET_ROM_BUFFER_ADDRESS R4
.include "quake/PacketFacePlaneDot.i"
        ret
        nop
    .endif
  .endif
.endif
