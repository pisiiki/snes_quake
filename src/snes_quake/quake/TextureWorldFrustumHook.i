; First test the cached ordinary outcode in the existing RAM code window.
; An inside vertex disproves a common outside plane without any ROM jump.
.if BSP_RENDER_SCALE = 2
TextureBeginWorldCoordinates:
        lm      R10, (CONVEX_INDEX_PTR)
        movew   R0, (R10)
        add     R0
        add     R0
        add     R0
        iwt     R4, #PACKET_VIEW_CACHE+6
        with    R4
        add     R0
        movew   R0, (R4)
        moves   R0, R0
        bne     TextureWorldFrustumProbeROM
        nop
.ifdef PLAYABLE_WORLD_AFFINE_UV
        GSU_ABSOLUTE_GOTO TextureBeginAffineWorldCoordinates
.else
        GSU_ABSOLUTE_GOTO TextureBeginCoordinateStream
.endif
TextureWorldFrustumProbeROM:
        iwt     R1, #.loword(TextureWorldFrustumROM)
        move    R12, #BSP_GSU_ROM3_BANK
        from    R1
        ljmp    R12
        nop
.ifdef PLAYABLE_WORLD_AFFINE_UV
TextureBeginAffineWorldCoordinates:
        iwt     R0, #.loword(TextureLookupAffineWorldCoordinatesROM)
        move    R12, #BSP_GSU_ROM3_BANK
        from    R0
        ljmp    R12
        nop
.endif
.endif

.macro BEGIN_TEXTURE_SHADED_COORDINATES entry, continuation
  .if (BSP_RENDER_SCALE = 2) && .xmatch({entry}, {TextureRenderConvexFaceShaded})
        jal     TextureBeginWorldCoordinates
  .elseif .defined(PLAYABLE_E1M1_X3_WORLD_CLIP) && (BSP_RENDER_SCALE = 3) && .defined(PLAYABLE_WORLD_AFFINE_UV)
        ; The ROM3 lookup returns to the active image through R11.
        iwt     R11, #continuation
        iwt     R0, #.loword(TextureLookupAffineWorldCoordinatesROM)
        ibt     R12, #BSP_GSU_ROM3_BANK
        from    R0
        ljmp    R12
  .else
        jal     TextureBeginCoordinateStream
  .endif
        nop
.endmacro

.macro COPY_TEXTURE_X3_SHADED_CONTOUR entry, continuation
entry:
        iwt     R13, #continuation
  .ifdef PLAYABLE_WORLD_AFFINE_UV
        ; Affine and descriptor faces jump straight from ROM3 into their cached
        ; contour kernels; only raw ROM and checked streams return here (R6=0).
        .assert .bankbyte(TextureLookupAffineWorldCoordinatesROM) = ($80+BSP_GSU_ROM3_BANK), lderror, "Shared coordinate lookup left ROM3"
        .assert .bankbyte(TextureLoadShadedAffineContourROM) = ($80+BSP_GSU_ROM3_BANK), lderror, "Shared affine contour left ROM3"
  .endif
.export TextureCopyX3ShadedContourCall
TextureCopyX3ShadedContourCall:
        GSU_ABSOLUTE_GOTO TextureCopyX3ShadedContour
.assert * - TextureCopyX3ShadedContourCall = 4, error, "X3 shaded contour copy goto contract changed"
.endmacro
