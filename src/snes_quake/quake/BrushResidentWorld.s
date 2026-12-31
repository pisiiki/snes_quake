; The CPU only touches the resident state on either side of the GSU job.
; The mixed walker advances command 1 to 2 when it actually owns the draw.
.pushseg
.if (!BSP_ALIAS_LIVE_POSES) && (!.defined(PLAYABLE_PACKET_VIEW_REUSE))
.segment "BSS"
resident_world_brush_visual: .res 2
resident_world_camera_flags: .res 2
resident_world_brush_active: .res 2
.endif
.if .defined(QC_SECRET_DOOR_COUNT) || .defined(PLAYABLE_RESIDENT_WORLD_X3)
.segment "BSP_QUAKEC_FUNCTIONS"
.else
.segment "BSP_QUAKEC"
.endif
PrepareResidentWorldCommand:
        RW_assume a16i16
        lda     #0
.if !BSP_ALIAS_LIVE_POSES
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_COMMAND
.endif
        cpx     #.loword(GSU_T4_BrushTextureLightmapCode)
        beq     @Eligible
.if !((BSP_RENDER_SCALE = 3) && .defined(PLAYABLE_RESIDENT_WORLD_SNAPSHOT) && .defined(QC_CASTLE_FLAME_BASE))
        lda     texture_renderer_code_variant
        eor     #FLAT_BRUSH_CODE_VARIANT
        beq     @Eligible
.endif
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
.if BSP_ALIAS_LIVE_POSES
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_COMMAND
.endif
.if .defined(PLAYABLE_RESIDENT_WORLD_X3) && .defined(PLAYABLE_MAP_ID) && BSP_QUAKEC_GAMEPLAY && (BSP_RENDER_SCALE = 3)
        cpx     #.loword(GSU_BrushTextureCode)
        beq     :+
        cpx     #.loword(GSU_BrushTextureLightmapCode)
        beq     :+
        lda     render_camera+10
        and     #$00FF
        cmp     #BSP_TECHNIQUE_TEXTURED_LIGHTMAP
        beq     @ClearNonResidentX3
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        bne     :+
@ClearNonResidentX3:
        stx     FX3_R9
        ldx     #.loword(ClearFreshX3World)
:
.endif
        rtl
@Eligible:
.if BSP_ALIAS_LIVE_POSES
        lda     #1
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_COMMAND
        rtl
.else
        lda     f:GSU_DATA_BASE+WEAPON_OBJ_CORE_FLAG
        cmp     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_MASK
        beq     :+
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_MASK
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
:
  .ifndef PLAYABLE_PACKET_VIEW_REUSE
        lda     render_brush_visual_state
        cmp     resident_world_brush_visual
        bne     @InvalidateKey
        lda     f:GSU_DATA_BASE+GSU_COMMAND_OFFSET+10
        cmp     resident_world_camera_flags
        bne     @InvalidateKey
        lda     f:GSU_DATA_BASE+GSU_COMMAND_OFFSET+14
        cmp     resident_world_brush_active
        beq     @Arm
@InvalidateKey:
        lda     render_brush_visual_state
        sta     resident_world_brush_visual
        lda     f:GSU_DATA_BASE+GSU_COMMAND_OFFSET+10
        sta     resident_world_camera_flags
        lda     f:GSU_DATA_BASE+GSU_COMMAND_OFFSET+14
        sta     resident_world_brush_active
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
  .endif
@Arm:
        lda     #1
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_COMMAND
        rtl
.endif

.if BSP_RENDER_SCALE = 2
FinishResidentWorldCommand:
        RW_assume a16i16
        lda     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_COMMAND
        cmp     #2
        bne     @Invalidate
        lda     f:GSU_TELEMETRY
        cmp     #$B529
        bne     @Invalidate
        lda     f:GSU_DATA_BASE+GSU_TURBULENCE_PRESENT_OFFSET
        bne     @Invalidate
        lda     f:GSU_DATA_BASE+GSU_SKY_FLAGS_OFFSET
        bit     #BSP_SKY_FLAG_PRESENTED
        bne     @Invalidate
        rtl
@Invalidate:
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
        rtl
.endif
.popseg
