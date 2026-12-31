; CPU-side renderer selection and phase-overlay lifetime management.

.ifdef PLAYABLE_MAP_ID
  .if ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M3_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M4_MAP_ID)) && BSP_QUAKEC_GAMEPLAY && ((BSP_RENDER_SCALE = 2) || ((BSP_RENDER_SCALE = 3) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID))))
PLAYABLE_LIGHTMAPPED_T4 = 1
  .endif
.endif
.if .defined(PLAYABLE_E1M1_FINAL_TOKEN_HOLD) && (BSP_RENDER_SCALE = 2)
.import BrushRenderMixedReturned:far
.import SkyOwnerReturn:far
.endif

RenderStartRenderer:
SelectorStageRendererBegin:
        RW_forced a16i16
.if .defined(PLAYABLE_WEAPON_OBJ) && BSP_RENDER_SCALE = 2
        lda     video_active
        beq     :+
        jsr     WeaponObjPrepareWorld
:
.endif
.ifdef QC_HEALTH_COUNT
  .if .defined(X3_SELECTOR_YIELD_ARMED) && BSP_RENDER_SCALE = 3
        lda     overlap_selector_active
        cmp     #X3_PAINTER_PRELAUNCHED
        beq     :+
  .endif
  .if !(.defined(PLAYABLE_MAP_ID) && BSP_QUAKEC_GAMEPLAY && (BSP_RENDER_SCALE = 2))
        ldy     #BSP_VIEW_STAGE_BYTES-3
  .endif
        jsr     QuakeCClearCollectedHealthPixels
  .if .defined(X3_SELECTOR_YIELD_ARMED) && BSP_RENDER_SCALE = 3
:
  .endif
.endif
        inc     gsu_job_counter
.if RENDERER_TELEMETRY
        lda     render_coverage_mode
        beq     RenderProductionRenderer
        dec                             ; Diagnostic modes 1/2 select phases 0/1.
        sta     FX3_R0
        ldx     #.loword(GSU_CoverageCode)
        jmp     RenderRendererReady
.endif
RenderProductionRenderer:
.if (BSP_START_LARGE_PACKET && BSP_QUAKEC_GAMEPLAY && ((BSP_RENDER_SCALE = 2) || (BSP_RENDER_SCALE = 3))) || .defined(PLAYABLE_LIGHTMAPPED_T4)
RenderSpecializedLightmap:
        lda     render_camera+10
        and     #$00FF
        cmp     #BSP_TECHNIQUE_TEXTURED_LIGHTMAP
        bne     @GeneralTextureCode
        lda     technique4_specialized_path
        beq     @GeneralTextureCode
        jsr     EnsureTechnique4RendererCode
.if BSP_RENDER_SCALE = 2
  .if .defined(PLAYABLE_LIGHTMAPPED_T4) && !.defined(PLAYABLE_WEAPON_OBJ)
        lda     #.loword(WorldLightmapRasterTarget)
  .else
        ; Choose one raster call for this job while FX3 is stopped. The
        ; published OBJ mask stays frozen for the whole world pass.
    .ifdef PLAYABLE_WEAPON_OBJ
        lda     f:GSU_DATA_BASE+WEAPON_OBJ_CORE_FLAG
    .else
        lda     render_weapon_frame
        and     #$00FF
    .endif
        beq     @WorldUnmasked
        lda     #.loword(WeaponCullCoveredFace)
        bra     @SetRasterCall
@WorldUnmasked:
        lda     #.loword(WorldLightmapRasterTarget)
@SetRasterCall:
  .endif
        sta     f:WorldLightmapRasterCall+2
.endif
        jsr     SyncTextureColormap
        lda     render_camera+10
.if BSP_RENDER_SCALE = 3
        and     #$7FFF
.endif
        cmp     #$0100
        bcc     @Technique4WorldRenderer
        ldx     #.loword(GSU_T4_BrushTextureLightmapCode)
        jmp     RenderTextureRenderer
@Technique4WorldRenderer:
        ldx     #.loword(GSU_T4_TextureLightmapCode)
        jmp     RenderTextureRenderer
@GeneralTextureCode:
.endif
.if .defined(PLAYABLE_FLAT_BRUSH_CODE) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_FLAT_X3_CODE))
        lda     render_camera+10
  .if BSP_RENDER_SCALE = 3
        and     #$7FFF
  .endif
        cmp     #$0100
        bcc     @GeneralCodeReady
        and     #$00FF
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        bne     @GeneralCodeReady
        jsr     EnsureFlatBrushCode
        jsr     SyncTextureColormap
        ldx     #.loword(GSU_BrushTextureCode)
        jmp     RenderTextureRenderer
@GeneralCodeReady:
.endif
        jsr     EnsureGeneralTextureRendererCode
        jsr     SyncTextureColormap
        lda     render_camera+10
.if BSP_RENDER_SCALE = 3
        and     #$7FFF
.endif
        cmp     #$0100
        bcc     @WorldOnlyRenderer
        and     #$00FF
        cmp     #RUNTIME_MENU_TECHNIQUE_TEXTURED_NONE
        beq     @BrushAlbedoRenderer
.ifdef PLAYABLE_MAP_ID
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        beq     @BrushAlbedoRenderer
.endif
@BrushLightmapRenderer:
        ldx     #.loword(GSU_BrushTextureLightmapCode)
        bra     RenderTextureRenderer
@BrushAlbedoRenderer:
        ldx     #.loword(GSU_BrushTextureCode)
        bra     RenderTextureRenderer
@WorldOnlyRenderer:
        cmp     #RUNTIME_MENU_TECHNIQUE_TEXTURED_NONE
        beq     @WorldAlbedoRenderer
.ifdef PLAYABLE_MAP_ID
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        beq     @WorldAlbedoRenderer
.endif
        ldx     #.loword(GSU_TextureLightmapCode)
        bra     RenderTextureRenderer
@WorldAlbedoRenderer:
        ldx     #.loword(GSU_TextureCode)
RenderTextureRenderer:
.if .defined(QUAKE_MSU_CACHE) .and (BSP_RENDER_SCALE = 2)
        phx
        jsr     MsuCacheUpdate
MsuCacheUpdateDone:
        plx
.endif
 .if .defined(PLAYABLE_SPRITE_STREAM) .or .defined(PLAYABLE_WORLD_COORDINATE_STREAM)
        jsr     SpriteStreamPrepareRenderer
 .endif
.if .defined(PLAYABLE_RESIDENT_WORLD) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_RESIDENT_WORLD_X3))
        jsl     PrepareResidentWorldCommand
.endif
        RW_forced a8i16
.if .defined(PLAYABLE_MAP_ID) && BSP_QUAKEC_GAMEPLAY && (BSP_RENDER_SCALE = 2)
        jsr     ArmGsuClearOutputX2
.elseif .defined(PLAYABLE_MAP_ID) && BSP_QUAKEC_GAMEPLAY && (BSP_RENDER_SCALE = 3) && !(.defined(PLAYABLE_RESIDENT_WORLD) && .defined(PLAYABLE_RESIDENT_WORLD_X3))
        ; Stream resumes enter their saved GSU PC without clearing a partially drawn world.
        ; Flat and Full draws can both leave pixels outside the admitted faces.
        lda     render_camera+10
        cmp     #BSP_TECHNIQUE_TEXTURED_LIGHTMAP
        beq     @ClearFreshWorld
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        bne     :+
@ClearFreshWorld:
        stx     FX3_R9
        ldx     #.loword(ClearFreshX3World)
:
.endif
        stz     FX3_SCBR
        FX3_JOB_START FX3_SCMR_128X128_8BPP_ROM, x, set
.ifdef X3_SELECTOR_YIELD_ARMED
        RW_forced a16i16
        lda     overlap_selector_active
        cmp     #X3_PAINTER_PRELAUNCHED
        bne     RenderTextureJoin
        rts
RenderTextureJoin:
        RW_forced a8i16
.endif
.if .defined(PLAYABLE_SPRITE_STREAM) .or .defined(PLAYABLE_WORLD_LIGHTMAP_STREAM) .or .defined(PLAYABLE_WORLD_COORDINATE_STREAM)
        jsr     SpriteStreamJoinRenderer
.elseif BSP_QUAKEC_GAMEPLAY && (BSP_RENDER_SCALE = 2)
        jsr     QuakeCJoinRenderer
.else
        BSP_SOUND_FX3_JOB_JOIN BSP_RENDER_SCALE
.endif
        stz     FX3_SCMR
        RW_forced a16i16
.if .defined(PLAYABLE_RESIDENT_WORLD) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_RESIDENT_WORLD_X3))
        jsl     FinishResidentWorldCommand
.endif
        inc     render_counter
.if .defined(PLAYABLE_FX3_PLANE_DISTANCE) && (BSP_RENDER_SCALE = 2)
        jsl     ServiceBakedFrameGameplay
.endif
        rts

.if .defined(PLAYABLE_RESIDENT_WORLD) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_RESIDENT_WORLD_X3))
.include "quake/BrushResidentWorld.s"
.endif

.ifdef PLAYABLE_MAP_ID
  .if PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID
R6_TAIL_HOLD = 1
  .endif
.endif

.if BSP_QUAKEC_GAMEPLAY && (BSP_RENDER_SCALE = 2)
QuakeCJoinRenderer:
        php
        RW_forced a16i16
        pha
        phy
@Wait:
        ldx     FX3_R15
        beq     @Done
.ifdef PLAYABLE_WORLD_STREAM_PREFETCH
        jsl     WorldStreamPrefetchWait
        bcs     @Done
.elseif .defined(QC_QUEUED_INPUT)
        ; Avoid entering the long-call wrapper on idle polls. The wrapper
        ; still rechecks R15 and the admitted tick before it starts a step.
        lda     f:QC_INPUT_TICK
        cmp     f:quakec_last_tick
        beq     @Wait
.endif
.ifdef PLAYABLE_E1M1_FINAL_TOKEN_HOLD
        lda     render_camera+10
        bit     #$0100
        beq     :+
        jsl     CheckBrushRenderMixedReturn
        bne     :+
        lda     f:GSU_DATA_BASE+GSU_BRUSH_TOKEN_COUNT_OFFSET
        beq     :+
.ifdef R6_TAIL_HOLD
        sec
        sbc     f:GSU_DATA_BASE+GSU_BRUSH_TOKEN_CURSOR_OFFSET
        cmp     #25
        bcs     :+
.else
        dec
        cmp     f:GSU_DATA_BASE+GSU_BRUSH_TOKEN_CURSOR_OFFSET
        bne     :+
.endif
        jsr     WaitForFinalMixedPainter
        bcs     @Done
:
.endif
        jsl     QuakeCServiceFX3
        bra     @Wait
.ifdef PLAYABLE_E1M1_FINAL_TOKEN_HOLD
        ; Keep CODE symbols after QuakeCJoinRenderer (BSPVBlank, UploadPresentDirect)
        ; pinned at identical addresses for checkpoint replay compatibility.
        .res    3, $EA
.endif
@Done:
.ifdef PLAYABLE_WORLD_STREAM_PREFETCH
        jsl     WorldStreamPrefetchOnStop
.endif
        ply
        pla
        plp
        rts

.ifdef PLAYABLE_E1M1_FINAL_TOKEN_HOLD
.pushseg
.segment "BSP_CPU_WALK_RUN"
; Returns Z=1 when BrushRenderMixedTokens owns the current GSU pass,
; including while SkyRenderer hooks BRUSH_RASTER_RETURN to SkyOwnerReturn.
CheckBrushRenderMixedReturn:
        RW_assume a16i16
        lda     f:GSU_DATA_BASE+GSU_BRUSH_RASTER_RETURN_OFFSET
        cmp     #.loword(BrushRenderMixedReturned)
        beq     @Yes
        cmp     #.loword(SkyOwnerReturn)
        bne     @No
        lda     f:GSU_DATA_BASE+GSU_SKY_BRUSH_RETURN_OFFSET
        cmp     #.loword(BrushRenderMixedReturned)
@Yes:
@No:
        rtl
.popseg
.macro FINAL_MIXED_PENDING
        lda     f:runtime_menu_open
.if RENDERER_TELEMETRY
        ora     f:render_coverage_mode
.endif
        ora     f:runtime_menu_release_gate
        ora     f:playable_switch_pending
        ora     f:quake_restart_pending
        ora     f:quakec_fault
        ora     f:qc_sample_actions
        ora     f:qc_sample_weapon
.endmacro

.macro FINAL_MIXED_OR_PENDING_SLOT
        ora     f:frame_ready
.ifdef PLAYABLE_WEAPON_OBJ
        ora     f:weapon_obj_menu_pending
.endif
        ora     f:deferred_live_input_tick
.endmacro

; Give the last mixed token one bounded wait per real painter launch.
; A STOP still returns to the ordinary join, including internal refills.
WaitForFinalMixedPainter:
        RW_assume a16i16
.ifdef R6_TAIL_HOLD
        tax
.endif
        lda     f:render_camera+10
        dec
        and     #$00FE
        cmp     #(RUNTIME_MENU_TECHNIQUE_FACE_COLORS-1)
        beq     :+
        jmp     @Service
:       lda     f:video_tick
        tay
        FINAL_MIXED_PENDING
        bne     @Service
        lda     f:render_camera+10
        and     #$00FF
        cmp     #BSP_TECHNIQUE_TEXTURED_LIGHTMAP
        bne     @FlatScale
        lda     f:active_render_scale
.ifdef R6_TAIL_HOLD
        cmp     #2
        beq     @FullX2
        dex
        bne     @Service
        cmp     #3
        beq     @CheckSlot
        bra     @ShortWait
@FlatScale:
        dex
        bne     @Service
.else
        cmp     #3
        beq     @CheckSlot
        cmp     #2
        bne     @ShortWait
        jmp     @FullX2
@FlatScale:
.endif
        lda     f:active_render_scale
        cmp     #2
        bne     @ShortWait
@CheckSlot:
        lda     f:final_mixed_wait_used
        FINAL_MIXED_OR_PENDING_SLOT
        bne     @ShortWait
        lda     #1
        sta     f:final_mixed_wait_used
        tya
        ; The video epoch bounds the hold even if the painter stalls.
        ldy     #3072
@LongPoll:
        ldx     FX3_R15
        beq     @Stopped
        cmp     f:video_tick
        bne     @Service
        dey
        bne     @LongPoll
        bra     @Service
@ShortWait:
        ldy     #192
@Poll:
        ldx     FX3_R15
        beq     @Stopped
        dey
        bne     @Poll
@Service:
        clc
        rts
@Stopped:
        sec
        rts

@FullX2:
.ifdef R6_TAIL_HOLD
        lda     #0
        FINAL_MIXED_OR_PENDING_SLOT
        bne     @ShortWait
        lda     f:final_mixed_wait_used
        bne     @FullX2CheckDeadline
        ; First hold in this painter launch: bound total tail wait to 2 VBlanks
        ; across any trailing coordinate/lightmap refills.
        tya
        clc
        adc     #2
        bne     :+
        inc
:       sta     f:final_mixed_wait_used
        bra     @FullX2HaveDeadline
@FullX2CheckDeadline:
        sec
        sbc     f:video_tick
        beq     @ShortWait
        bmi     @ShortWait
        cmp     #4
        bcs     @ShortWait
        lda     f:final_mixed_wait_used
@FullX2HaveDeadline:
        tax                             ; Save first forbidden video epoch.
        lda     f:camera_input_buttons
        pha
        txa
        pha                             ; First forbidden video epoch.
        tya
        ldy     #3072
@FullX2Poll:
        ldx     FX3_R15
        beq     @FullX2Stopped
        cmp     f:video_tick
        bne     @FullX2VBlank
        dey
        bne     @FullX2Poll
@FullX2Abort:
        pla
        pla
        clc
        rts
@FullX2Stopped:
        pla
        pla
        sec
        rts

@FullX2VBlank:
        ; A missed or forbidden epoch leaves the hold. Keep the launch's input
        ; sample on the stack so allowed epochs compare against it.
        inc
        cmp     f:video_tick
        bne     @FullX2Abort
        cmp     1,s
        beq     @FullX2Abort
        pha
        lda     f:camera_input_buttons
        cmp     5,s
        bne     @FullX2DropEpoch
        FINAL_MIXED_PENDING
        FINAL_MIXED_OR_PENDING_SLOT
        bne     @FullX2DropEpoch
        pla
        cmp     f:video_tick
        bne     @FullX2Abort
        dey
        bne     :+
        jmp     @FullX2Abort
:       jmp     @FullX2Poll
@FullX2DropEpoch:
        pla
        jmp     @FullX2Abort
        .res    8, $ea                  ; Retain EnsureBrushCode ROM0 layout across maps.
.else
        lda     f:final_mixed_wait_used
        FINAL_MIXED_OR_PENDING_SLOT
        bne     @ShortWait
        ; A nonzero sample still marks this launch's hold as used.
        txa
        sta     f:final_mixed_wait_used
        lda     f:camera_input_buttons
        pha
        tya
        clc
        adc     #3
        pha                             ; First forbidden video epoch.
        tya
        ldy     #3072
@FullX2Poll:
        ldx     FX3_R15
        beq     @FullX2Stopped
        cmp     f:video_tick
        bne     @FullX2VBlank
        dey
        bne     @FullX2Poll
@FullX2Abort:
        pla
        pla
        clc
        rts
@FullX2Stopped:
        pla
        pla
        sec
        rts

@FullX2VBlank:
        ; A missed or third epoch leaves the hold. Keep the launch's input
        ; sample on the stack so both allowed epochs compare against it.
        inc
        cmp     f:video_tick
        bne     @FullX2Abort
        cmp     1,s
        beq     @FullX2Abort
        pha
        lda     f:camera_input_buttons
        cmp     5,s
        bne     @FullX2DropEpoch
        FINAL_MIXED_PENDING
        FINAL_MIXED_OR_PENDING_SLOT
        bne     @FullX2DropEpoch
        ; R15 was sampled by the poll. A repeated PC is a conservative
        ; reason to stop waiting. The CPU has not issued another FX3 job.
        txa
        cmp     f:final_mixed_wait_used
        beq     @FullX2DropEpoch
        sta     f:final_mixed_wait_used
        pla
        cmp     f:video_tick
        bne     @FullX2Abort
        inc
        cmp     1,s
        bne     @FullX2Resume
        ; The second boundary can extend the original budget once when
        ; there is no urgent action, mouse motion or page upload in progress.
        pha
        lda     f:camera_input_buttons
        and     #(JOY_L | JOY_R)
        ora     f:qc_sample_yaw
        ora     f:qc_sample_pitch
        ora     f:upload_active
        bne     @FullX2DropEpoch
        tya
        clc
        adc     #1536
        tay
        pla
@FullX2Resume:
        dec
        dey
        bne     :+
        jmp     @FullX2Abort
:       jmp     @FullX2Poll
@FullX2DropEpoch:
        pla
        jmp     @FullX2Abort
.endif

.delmacro FINAL_MIXED_OR_PENDING_SLOT
.delmacro FINAL_MIXED_PENDING
.endif
.endif

EnsureBrushCode:
        RW_assume a16i16
        lda     brush_code_valid
        bne     @Ready
        BSP_STATIC_COPY __GSU_BRUSH_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__), __GSU_BRUSH_CODE_SIZE__
        lda     #$0001
        sta     brush_code_valid
        ; Reloading the general overlay also restores every sparse T4 brush window.
.if .defined(PLAYABLE_FLAT_BRUSH_CODE) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_FLAT_X3_CODE))
        lda     texture_renderer_code_variant
        cmp     #FLAT_BRUSH_CODE_VARIANT
        bne     :+
  .if .defined(PLAYABLE_FLAT_COMPONENT_PROJECTOR) || .defined(PLAYABLE_FLAT_BRUSH_DEPTH)
        ; Restore the projection operands and monotone row cache site.
        jsr     RestoreFlatBrushCode
  .else
        jsr     InvalidateFlatBrushCodeCache
  .endif
:
.endif
        stz     texture_renderer_code_variant
@Ready:
        rts

; Install the visibility code for the selected viewport before the first job.
EnsureAliasCode:
        RW_assume a16i16
        BSP_STATIC_COPY __GSU_ALIAS_VISIBILITY_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_ALIAS_VISIBILITY_CODE_LOAD__), __GSU_ALIAS_VISIBILITY_CODE_SIZE__
        rts

EnsureTechnique4RendererCode:
        RW_assume a16i16
        lda     texture_renderer_code_variant
        beq     @Install
.if .defined(PLAYABLE_FLAT_BRUSH_CODE) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_FLAT_X3_CODE))
        cmp     #$0001
        beq     @Ready
        jsr     RestoreFlatBrushCode
        bra     @Install
.endif
@Ready:
        rts
@Install:
        ; The shared projection CACHE also covers this retired T2 raster
        ; prefix. Patch only the ordinary component calls; aliases and the
        ; runtime focal scale keep their original public implementations.
        BSP_STATIC_COPY __GSU_T4_PROJECTION_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_PROJECTION_CODE_LOAD__), __GSU_T4_PROJECTION_CODE_SIZE__
        lda     #.loword(T4ConvexProjectComponentCached)
        sta     f:TextureShadeProjectRightCall+2
        sta     f:TextureShadeProjectUpCall+2
        BSP_STATIC_COPY __GSU_T4_REPLAY_BOUNDS_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_REPLAY_BOUNDS_CODE_LOAD__), __GSU_T4_REPLAY_BOUNDS_CODE_SIZE__
.if .defined(PLAYABLE_MAP_ID) && (BSP_RENDER_SCALE = 3)
  .if (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID)
        lda     #.loword(T4TextureCopyX3ShadedContour)
        sta     f:TextureCopyX3ShadedContourCall+1
        lda     #.loword(T4TextureSkyRowsCompleted)
        sta     f:SkyMarkerReplayCompleteCall+1
  .endif
.endif
        BSP_STATIC_COPY __GSU_T4_REPLAY_BOUNDS_MATH_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_REPLAY_BOUNDS_MATH_CODE_LOAD__), __GSU_T4_REPLAY_BOUNDS_MATH_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_REPLAY_BOUNDS_LOAD_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_REPLAY_BOUNDS_LOAD_PATCH_LOAD__), __GSU_T4_REPLAY_BOUNDS_LOAD_PATCH_SIZE__
        lda     #.loword(T4PrepareReplayBounds)
        sta     f:TextureEndpointBatchMathCall+2
        lda     #.loword(T4TextureEndpointLoadRow)
        sta     f:TextureEndpointLoadRowCall+2
        lda     #.loword(T4PrepareEndpointDepth)
        sta     f:BrushArbiterDepthMathCall+2
        lda     #.loword(T4TextureEndpointDepthBatch)
        sta     f:BrushArbiterDepthBatchCall+1
        BSP_STATIC_COPY __GSU_T4_RASTER_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_RASTER_CODE_LOAD__), __GSU_T4_RASTER_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_EDGE_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_EDGE_PATCH_LOAD__), __GSU_T4_EDGE_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_EDGE_DEPTH_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_EDGE_DEPTH_CODE_LOAD__), __GSU_T4_EDGE_DEPTH_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_STAGE_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_STAGE_CODE_LOAD__), __GSU_T4_STAGE_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_EDGE_OUTPUT_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_EDGE_OUTPUT_CODE_LOAD__), __GSU_T4_EDGE_OUTPUT_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_FACE_DISPATCH_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_FACE_DISPATCH_PATCH_LOAD__), __GSU_T4_FACE_DISPATCH_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BLOCK_SELECT_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BLOCK_SELECT_CODE_LOAD__), __GSU_T4_BLOCK_SELECT_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_SAMPLE_WRAP_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_SAMPLE_WRAP_CODE_LOAD__), __GSU_T4_SAMPLE_WRAP_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_SAMPLE_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_SAMPLE_CODE_LOAD__), __GSU_T4_SAMPLE_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_SAMPLE_SELECT_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_SAMPLE_SELECT_PATCH_LOAD__), __GSU_T4_SAMPLE_SELECT_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_SAMPLE_AUX_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_SAMPLE_AUX_CODE_LOAD__), __GSU_T4_SAMPLE_AUX_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_FRAGMENT_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_FRAGMENT_PATCH_LOAD__), __GSU_T4_BRUSH_FRAGMENT_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_WORLD_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_WORLD_PATCH_LOAD__), __GSU_T4_BRUSH_WORLD_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_SAMPLE_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_SAMPLE_PATCH_LOAD__), __GSU_T4_BRUSH_SAMPLE_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_RASTER_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_RASTER_PATCH_LOAD__), __GSU_T4_BRUSH_RASTER_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_MODE_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_MODE_PATCH_LOAD__), __GSU_T4_BRUSH_MODE_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_PREP_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_PREP_PATCH_LOAD__), __GSU_T4_BRUSH_PREP_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_ROW_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_ROW_PATCH_LOAD__), __GSU_T4_BRUSH_ROW_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_MATERIAL_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_MATERIAL_PATCH_LOAD__), __GSU_T4_BRUSH_MATERIAL_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_FORWARD_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_FORWARD_PATCH_LOAD__), __GSU_T4_BRUSH_FORWARD_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_REVERSE_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_REVERSE_PATCH_LOAD__), __GSU_T4_BRUSH_REVERSE_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_SPAN_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_SPAN_PATCH_LOAD__), __GSU_T4_BRUSH_SPAN_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_BLOCK_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_BLOCK_PATCH_LOAD__), __GSU_T4_BRUSH_BLOCK_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_FINAL_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_FINAL_PATCH_LOAD__), __GSU_T4_BRUSH_FINAL_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_FALLBACK_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_T4_BRUSH_FALLBACK_PATCH_LOAD__), __GSU_T4_BRUSH_FALLBACK_PATCH_SIZE__
        lda     #$0001
        sta     texture_renderer_code_variant
        rts

EnsureGeneralTextureRendererCode:
        RW_assume a16i16
        lda     texture_renderer_code_variant
.if .defined(PLAYABLE_FLAT_BRUSH_CODE) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_FLAT_X3_CODE))
        beq     @VerifyGeneral
        cmp     #FLAT_BRUSH_CODE_VARIANT
        bne     @Restore
        jmp     RestoreFlatBrushCode
@VerifyGeneral:
.else
        bne     @Restore
.endif
        ; A brush reload can clear the variant while the mixed slot remains.
        lda     f:GSU_RENDER_BASE+GSU_T4_SAMPLE_CODE_OFFSET
        cmp     #$A13D
        beq     @Restore
        ; The AUX world hook survives a brush reload that clears the variant,
        ; even when both mutable slots currently contain their default roles.
        lda     f:TextureEndpointBatchMathCall+2
        cmp     #.loword(T4PrepareReplayBounds)
        beq     @Restore
        ; A variant reset can also leave the world loader resident.
        lda     f:GSU_RENDER_BASE+.loword(T4TextureEndpointDepthBatch)
        cmp     #$AA3D
        beq     @Restore
        rts
@Restore:
.ifdef PLAYABLE_E1M1_SHADED_PROJECTOR
        lda     #.loword(T4ConvexProjectComponentCached)
.else
        lda     #.loword(ConvexProjectComponent)
.endif
        sta     f:TextureShadeProjectRightCall+2
        sta     f:TextureShadeProjectUpCall+2
        BSP_STATIC_COPY __GSU_T4_PROJECTION_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(__GSU_T4_PROJECTION_CODE_RUN__-__GSUCODE_RUN__), __GSU_T4_PROJECTION_CODE_SIZE__
        lda     #.loword(TextureEndpointBatchMath)
        sta     f:TextureEndpointBatchMathCall+2
        sta     f:BrushArbiterDepthMathCall+2
        lda     #.loword(TextureEndpointLoadRow)
        sta     f:TextureEndpointLoadRowCall+2
        lda     #.loword(TextureEndpointDepthBatch)
        sta     f:BrushArbiterDepthBatchCall+1
        BSP_STATIC_COPY __GSU_T4_REPLAY_BOUNDS_LOAD_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_AUX_CODE_LOAD__)+(__GSU_T4_REPLAY_BOUNDS_LOAD_PATCH_RUN__-__GSU_AUX_CODE_RUN__), __GSU_T4_REPLAY_BOUNDS_LOAD_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_REPLAY_BOUNDS_MATH_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_AUX_CODE_LOAD__)+(__GSU_T4_REPLAY_BOUNDS_MATH_CODE_RUN__-__GSU_AUX_CODE_RUN__), __GSU_T4_REPLAY_BOUNDS_MATH_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_REPLAY_BOUNDS_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(__GSU_T4_REPLAY_BOUNDS_CODE_RUN__-__GSUCODE_RUN__), __GSU_T4_REPLAY_BOUNDS_CODE_SIZE__
.if .defined(PLAYABLE_MAP_ID) && (BSP_RENDER_SCALE = 3)
  .if (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID)
        lda     #.loword(TextureCopyX3ShadedContour)
        sta     f:TextureCopyX3ShadedContourCall+1
        lda     #.loword(X3TextureSkyRowsCompleted)
        sta     f:SkyMarkerReplayCompleteCall+1
  .endif
.endif
.if BSP_RENDER_SCALE = 2
        lda     #.loword(WorldLightmapRasterTarget)
        sta     f:WorldLightmapRasterCall+2
.endif
        BSP_STATIC_COPY __GSU_T4_RASTER_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(__GSU_T4_RASTER_CODE_RUN__-__GSUCODE_RUN__), __GSU_T4_RASTER_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_EDGE_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(__GSU_T4_EDGE_PATCH_RUN__-__GSUCODE_RUN__), __GSU_T4_EDGE_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_EDGE_DEPTH_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(__GSU_T4_EDGE_DEPTH_CODE_RUN__-__GSUCODE_RUN__), __GSU_T4_EDGE_DEPTH_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_STAGE_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(__GSU_T4_STAGE_CODE_RUN__-__GSUCODE_RUN__), __GSU_T4_STAGE_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_EDGE_OUTPUT_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(__GSU_T4_EDGE_OUTPUT_CODE_RUN__-__GSUCODE_RUN__), __GSU_T4_EDGE_OUTPUT_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_FACE_DISPATCH_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(__GSU_T4_FACE_DISPATCH_PATCH_RUN__-__GSUCODE_RUN__), __GSU_T4_FACE_DISPATCH_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BLOCK_SELECT_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(__GSU_T4_BLOCK_SELECT_CODE_RUN__-__GSUCODE_RUN__), __GSU_T4_BLOCK_SELECT_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_SAMPLE_WRAP_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(__GSU_T4_SAMPLE_WRAP_CODE_RUN__-__GSUCODE_RUN__), __GSU_T4_SAMPLE_WRAP_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_SAMPLE_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(__GSU_T4_SAMPLE_CODE_RUN__-__GSUCODE_RUN__), __GSU_T4_SAMPLE_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_SAMPLE_SELECT_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(__GSU_T4_SAMPLE_SELECT_PATCH_RUN__-__GSUCODE_RUN__), __GSU_T4_SAMPLE_SELECT_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_SAMPLE_AUX_CODE_RUN__, BSP_CPU_CODE_ADDRESS(__GSUCODE_LOAD__)+(__GSU_T4_SAMPLE_AUX_CODE_RUN__-__GSUCODE_RUN__), __GSU_T4_SAMPLE_AUX_CODE_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_FRAGMENT_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_FRAGMENT_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_FRAGMENT_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_WORLD_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_WORLD_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_WORLD_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_SAMPLE_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_SAMPLE_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_SAMPLE_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_RASTER_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_RASTER_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_RASTER_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_MODE_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_MODE_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_MODE_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_PREP_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_PREP_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_PREP_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_ROW_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_ROW_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_ROW_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_MATERIAL_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_MATERIAL_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_MATERIAL_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_FORWARD_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_FORWARD_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_FORWARD_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_REVERSE_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_REVERSE_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_REVERSE_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_SPAN_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_SPAN_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_SPAN_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_BLOCK_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_BLOCK_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_BLOCK_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_FINAL_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_FINAL_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_FINAL_PATCH_SIZE__
        BSP_STATIC_COPY __GSU_T4_BRUSH_FALLBACK_PATCH_RUN__, BSP_CPU_CODE_ADDRESS(__GSU_BRUSH_CODE_LOAD__)+(__GSU_T4_BRUSH_FALLBACK_PATCH_RUN__-__GSU_BRUSH_CODE_RUN__), __GSU_T4_BRUSH_FALLBACK_PATCH_SIZE__
        stz     texture_renderer_code_variant
        rts

.if .defined(PLAYABLE_FLAT_BRUSH_CODE) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_FLAT_X3_CODE))
.include "FlatBrushCode.s"
.endif
.if RENDERER_TELEMETRY
RenderFlatRenderer:
        RW_forced a8i16
        lda     #GSU_LOGICAL_SCBR
        sta     FX3_SCBR
        RW_forced a16i16
        ldx     #.loword(GSU_Code)
RenderRendererReady:
.if .defined(PLAYABLE_RESIDENT_WORLD) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_RESIDENT_WORLD_X3))
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
.endif
        ; Flat output owns both the phase-overlaid Q12 mirror and the hidden
        ; texture-row helper. Restore them on the next textured transition.
        stz     texture_phase_overlay_valid
 .ifdef PLAYABLE_SPRITE_STREAM
        jsr     SpriteStreamPrepareRenderer
 .endif
        RW_forced a8i16
        FX3_JOB_START FX3_SCMR_128X128_4BPP_ROM, x, set
.ifdef PLAYABLE_SPRITE_STREAM
        ; Flat output also needs the refill fence before later frame staging.
        jsr     SpriteStreamJoinRenderer
.endif
        RW_forced a16i16
        inc     render_counter
        rts
.endif
