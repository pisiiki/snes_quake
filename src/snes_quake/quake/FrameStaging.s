; Immutable frame staging and the one-selector lookahead used to overlap the
; completed frame's WRAM DMA with disjoint bank-$71 selector work.

; The static-world packet owns projection and painter state for one complete
; camera pose. Keep the normal and overlapped selectors on the same predicate:
; yaw/pitch plus the packed position bytes consumed by the GSU, with committed
; guard/error authority. Playable projection uses the two top fractional bits.
.if BSP_QUAKEC_GAMEPLAY
BSP_PLAYABLE_CAMERA_POSITION_UNITS = BSP_WORLD_PLAYABLE_CAMERA_POSITION_UNITS
PACKET_CAMERA_POSITION_MASK = $FFFF - (16 * BSP_PLAYABLE_CAMERA_POSITION_UNITS - 1)
.assert BSP_PLAYABLE_CAMERA_POSITION_UNITS = 4 .or BSP_PLAYABLE_CAMERA_POSITION_UNITS = 16, error, "Unsupported camera grid"
.export BSP_PLAYABLE_CAMERA_POSITION_UNITS
.else
PACKET_CAMERA_POSITION_MASK = $FF00
.endif
.macro REQUIRE_ACTIVE_PACKET_CAMERA_MATCH stale
        jsr     CheckActivePacketCamera
        bne     stale
.endmacro

; RTS preserves Z from the first mismatch or the final masked comparison.
CheckActivePacketCamera:
        RW_assume a16i16
        lda     active_packet_guard_status
        cmp     #GSU_PACKET_GUARD_VALUE
        bne     @Done
        lda     active_packet_error
        bne     @Done
        lda     active_packet_camera+0
        cmp     render_camera+0
        bne     @Done
        lda     active_packet_camera+2
        cmp     render_camera+2
        bne     @Done
        lda     active_packet_camera_q8+0
        eor     render_camera_q8+0
        and     #PACKET_CAMERA_POSITION_MASK
        bne     @Done
        lda     active_packet_camera_q8+2
        eor     render_camera_q8+2
        and     #PACKET_CAMERA_POSITION_MASK
        bne     @Done
        lda     active_packet_camera_q8+4
        eor     render_camera_q8+4
        and     #PACKET_CAMERA_POSITION_MASK
@Done:
        rts

;-------------------------------------------------------------------------------
; Freeze every field consumed after StageCommand is allowed to publish the next
; command. The render_* identity remains owned by the next selector/renderer.
SnapshotRenderedFrameForStage:
        RW_forced a16i16
.ifdef PLAYABLE_MAP_ID
        stz     staging_death_view
.endif
        lda     render_camera+0
        sta     staging_camera+0
        lda     render_camera+2
        sta     staging_camera+2
        lda     render_camera+4
        sta     staging_camera+4
        lda     render_camera+6
        sta     staging_camera+6
        lda     render_camera+8
        sta     staging_camera+8
        lda     render_camera+10
        sta     staging_camera+10
        lda     render_camera+12
        sta     staging_camera+12
        lda     render_camera+14
        sta     staging_camera+14
.if RENDERER_TELEMETRY
        lda     render_camera_q8+0
        sta     staging_camera_q8+0
        lda     render_camera_q8+2
        sta     staging_camera_q8+2
        lda     render_camera_q8+4
        sta     staging_camera_q8+4
.endif
        lda     render_brush_visual_state
        sta     staging_brush_visual_state
.if RENDERER_TELEMETRY && .defined(PLAYABLE_SWITCHED_LIGHTS)
        lda     switched_render_mask
        sta     switched_staging_mask
.endif
.if BSP_QUAKEC_GAMEPLAY
  .if QC_ENTRANCE_COUNT > 0
        lda     render_entrance_variants
        sta     staging_entrance_variants
        lda     render_entrance_variants+2
        sta     staging_entrance_variants+2
  .endif
  .ifdef QC_EXIT_MOVER_COUNT
        lda     render_exit_pose_word
        sta     staging_exit_pose_word
    .if RENDERER_TELEMETRY && .defined(QC_SECRET_DOOR_COUNT)
        lda     render_secret_revision
        sta     staging_secret_revision
    .endif
    .if QC_EXIT_MOVER_COUNT > 8
        lda     render_exit_pose_word_high
        sta     staging_exit_pose_word_high
    .endif
  .endif
.endif
.if RENDERER_TELEMETRY
        lda     render_coverage_mode
        sta     staging_coverage_mode
.endif
.if (BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_WEAPON_OBJ)
  .if BSP_RENDER_SCALE = 3
        ; X3 keeps the whole world. Do not reuse the last X2 mask decision.
        stz     weapon_obj_frozen
  .endif
  .if BSP_QUAKEC_GAMEPLAY
        ; Gameplay can fire while FX3 renders. Freeze the current weapon
        ; beside the completed world just before composing the stage.
        jsr     SelectRenderWeapon
  .endif
        lda     render_weapon_frame
        sta     staging_weapon_frame
.endif
        lda     render_demo_epoch
        sta     staging_demo_epoch
        lda     render_sky_phase_q16+0
        sta     staging_sky_phase_q16+0
        lda     render_sky_phase_q16+2
        sta     staging_sky_phase_q16+2
        lda     render_turbulence_phase_q16+0
        sta     staging_turbulence_phase_q16+0
        lda     render_turbulence_phase_q16+2
        sta     staging_turbulence_phase_q16+2
        jsr     SnapshotRenderedSkyState
        rts

;-------------------------------------------------------------------------------
; The texture DMA must begin early enough to finish before VBlank. The selector
; starts first while NMI remains enabled; this final gate certifies the actual
; DMA boundary without suppressing an input/presentation tick.
.ifdef PLAYABLE_MAP_ID
.pushseg
.segment "BSP_CPU_WALK_RUN"
.endif
WaitForSafeStagingFrame:
.if .defined(PLAYABLE_MAP_ID) && ((BSP_RENDER_SCALE = 2) || .defined(BSP_X3_SPARSE_ROW_BYTES))
        ldy     #0                      ; Bytes staged before the next NMI.
.endif
@Sample:
        RW_forced a8i16
        lda     STAT78                  ; Reset OPVCT's low/high read toggle.
        lda     SLHV                    ; Latch and consume the full V counter.
        lda     OPVCT
        sta     staging_scanline
        lda     OPVCT
        and     #$01
        sta     staging_scanline+1
        RW      a16
.ifdef PLAYABLE_MAP_ID
        lda     staging_scanline
        ; A DMA byte takes eight master clocks. Keep one of the scanlines
        ; saved by the shorter transfer as margin before the next NMI.
.if .defined(BSP_X3_SPARSE_ROW_BYTES) && (BSP_RENDER_SCALE = 3)
        ldx     staging_death_view
        bne     @DenseStageLimit
        cmp     #BSP_STAGING_TEXTURE_LIMIT+((GSU_TEXTURE_VISIBLE_BYTES-(9*BSP_X3_SPARSE_ROW_BYTES))*8/1364)-2
        bcc     @Safe
        bra     @CheckVBlankSafe
@DenseStageLimit:
.endif
        cmp     #BSP_STAGING_TEXTURE_LIMIT+((GSU_TEXTURE_VISIBLE_BYTES-BSP_VIEW_STAGE_BYTES)*8/1364)-1
        bcc     @Safe
@CheckVBlankSafe:
        cmp     #228
        bcs     @Safe
.if (BSP_RENDER_SCALE = 2) || .defined(BSP_X3_SPARSE_ROW_BYTES)
.if BSP_RENDER_SCALE = 3
        ldx     staging_death_view
        bne     @Sample
.endif
        ; The producer slot remains private until FrameReadyPublished.
        ; Copy one prefix while the selector runs, then keep polling with
        ; NMI enabled. At 160 bytes per line DMA uses 1280 of 1364 clocks.
        ; Stop budgeting at line 212, leaving 13 lines for setup and jitter.
        cpy     #0
        bne     @Sample
        cmp     #212
        bcs     @Sample
        eor     #$FFFF
        clc
        adc     #213
.if BSP_RENDER_SCALE = 3
        ; A is the number of whole scanlines to the conservative cutoff.
        ; Spend five per visible row (704 DMA bytes) and keep two extra
        ; lines for setup and refresh. Never publish or fill the last row
        ; until the normal staging path resumes after the gate.
        .assert BSP_X3_SPARSE_ROW_BYTES <= 704, error, "X3 prefix DMA budget exceeded"
        .assert BSP_VIEW_STAGE_BYTES = 9 * BSP_X3_DMA_ROW_STRIDE, error, "Unexpected X3 tail"
        sec
        sbc     #2
        bcc     @Sample
@PrefixRow:
        sec
        sbc     #5
        bcc     @Sample
        pha
        tya
        ldx     #BSP_X3_SPARSE_ROW_BYTES
        jsr     CopyStageRange
        tya
        clc
        adc     #BSP_X3_DMA_ROW_STRIDE
        tay
        pla
        cpy     #BSP_VIEW_STAGE_BYTES-BSP_X3_DMA_ROW_STRIDE
        bcc     @PrefixRow
.else
        ; The next latch overwrites staging_scanline. Y owns the resume cursor.
        xba
        lsr
        sta     staging_scanline
        lsr
        lsr
        clc
        adc     staging_scanline        ; (212 - line) * (128 + 32)
        tay
        tax
        lda     #0
        jsr     CopyStageRange
.endif
.endif
        bra     @Sample
.else
        lda     staging_camera+10
        and     #$00FF
        cmp     #$0002
        bcc     @FlatLimit
        lda     staging_scanline
.if BSP_QUAKEC_GAMEPLAY
        cmp     #BSP_STAGING_TEXTURE_LIMIT
        bcc     @Safe
        cmp     #228
        bcc     @Wait
        lda     active_render_scale
        cmp     #2
        beq     @Safe
        bra     @Wait
.else
        cmp     #BSP_STAGING_TEXTURE_LIMIT
.endif
        bcc     @Safe
        bra     @Wait
@FlatLimit:
        lda     staging_scanline
        cmp     #BSP_STAGING_FLAT_LIMIT
        bcc     @Safe
.endif
@Wait:
        RW      a8
        lda     HVBJOY
        bmi     @WaitForActive
@WaitForVBlank:
        lda     HVBJOY
        bpl     @WaitForVBlank
@WaitForActive:
        lda     HVBJOY
        bmi     @WaitForActive
@Safe:
.if .defined(PLAYABLE_MAP_ID) && ((BSP_RENDER_SCALE = 2) || .defined(BSP_X3_SPARSE_ROW_BYTES))
        ; Once the gate passes this word holds the private slot cursor.
        sty     staging_scanline
.endif
        RW_forced a8i16
.ifdef PLAYABLE_MAP_ID
        rtl
.if BSP_RENDER_SCALE = 2
; The final transfer still runs inside the existing publication fence.
; Boot uses the same path with a zero cursor. Reload every DMA register
; after the wait since the intervening VBlank may have used the WRAM port.
CopyX2StageTail:
        RW_assume a16i16
        lda     #BSP_VIEW_STAGE_BYTES
        sec
        sbc     staging_scanline
        tax
        lda     staging_scanline
        jsr     CopyStageRange
        rtl

; A = byte offset in the frozen page, X = length. Preserve Y across DMA.
CopyStageRange:
        RW_assume a16i16
        stx     DAS6L
        pha
        ldx     producer_slot
        clc
        beq     :+
        adc     #.loword(StagedFrame1)
        bra     :++
:       adc     #.loword(StagedFrame0)
:       sta     WMADDL
        pla
        ldx     staging_death_view
        clc
        beq     :+
        adc     #.loword(DeathViewPlanarOutput)
        bra     :++
:       adc     #.loword(GSU_OUTPUT)
:       sta     A1T6L
        RW      a8
        stz     WMADDH
        lda     #^GSU_OUTPUT
        sta     A1B6
        stz     DMAP6
        lda     #$80
        sta     BBAD6
        lda     #%01000000
        sta     MDMAEN
        RW      a16
        rts
.endif
.popseg
.else
        rts
.endif

;-------------------------------------------------------------------------------
; Publish frame N+1's command and start only its selector. Packet reuse skips
; the job; the normal RenderFrame path handles the cheap technique-only work.
TryStartOverlappedSelector:
        RW_forced a16i16
        stz     overlap_selector_active
        stz     prefetched_selector_valid
.if (BSP_RENDER_SCALE = 2) && .defined(PLAYABLE_MAP_ID)
        ; The next render will stage current visuals. An unchanged camera
        ; with a valid packet needs no speculative selector command here.
        lda     control_revision
        cmp     render_camera+12
        bne     @StageSelector
        REQUIRE_ACTIVE_PACKET_CAMERA_MATCH @StageSelector
        rts
@StageSelector:
.endif
        jsr     StageCommand
.if RENDERER_TELEMETRY
        lda     coverage_debug
        sta     render_coverage_mode
.endif
.if BSP_RENDER_SCALE = 2 && !BSP_QUAKEC_GAMEPLAY
        jsr     SelectRenderWeapon
.endif
        REQUIRE_ACTIVE_PACKET_CAMERA_MATCH @StartSelector
.ifdef PLAYABLE_E1M1_TERMINAL_SELECTOR_CPU
        ; StageCommand already froze this frame, and the guarded packet
        ; matches it. Reuse the same epoch/menu checks as a newly completed
        ; selector. The X2 early return above has no frozen command.
.ifdef SELECTOR_ROSTER
        jsl     GruntStageRoster
.endif
        inc     prefetched_selector_valid
.endif
        rts
@StartSelector:
SelectorStageOverlapBegin:
.ifdef VISIBILITY_STREAM_HAS_CONTACTS
        jsr     VisibilityStreamSelectBank
.endif
.ifdef PLAYABLE_E1M1_TERMINAL_SELECTOR_CPU
        ; A previous painter or selector may have left the completion magic.
        ; Only a selector running this staged command can grant new overlap.
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_TELEMETRY_MAGIC
.endif
.if .defined(PLAYABLE_RESIDENT_WORLD) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_RESIDENT_WORLD_X3))
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
.endif
        inc     gsu_job_counter
        RW      a8
        FX3_JOB_START FX3_SCMR_128X128_4BPP_ROM, .loword(GSU_SelectVisibility), set
        RW      a16
        lda     #$0001
        sta     overlap_selector_active
.if .defined(PLAYABLE_E1M1_TERMINAL_SELECTOR_CPU) && .defined(PLAYABLE_VISIBILITY_STREAM)
        ; Resume a changed leaf before the staging DMA.
        ; The final scanline check and normal join still follow this call.
  .ifdef SELECTOR_ROSTER
        ; The selector does not read poses or material latches. Finish
        ; both before the join can advance gameplay or launch the painter.
        jsr     VisibilityStreamTryEarlyFill
        jsl     GruntStageRoster
        rts
  .else
        jmp     VisibilityStreamTryEarlyFill
  .endif
.else
        rts
.endif

;-------------------------------------------------------------------------------
; Finish the selector only after the staging DMA and metadata publication. The
; subsequent renderer is therefore structurally unable to overwrite frame N.
JoinOverlappedSelector:
        RW_forced a16i16
        lda     overlap_selector_active
        beq     JoinOverlappedSelectorReturn
JoinSilentOverlappedSelector:
        RW_forced a8i16
.ifdef PLAYABLE_VISIBILITY_STREAM
        jsr     VisibilityStreamJoinSelector
.else
        FX3_JOB_JOIN
.endif
.ifdef X3_SELECTOR_YIELD_ARMED
        RW_forced a16i16
        lda     overlap_selector_active
        cmp     #X3_PAINTER_PRELAUNCHED
        beq     JoinOverlappedSelectorReturn
        RW_forced a8i16
.endif
JoinOverlappedSelectorComplete:
        stz     FX3_SCMR
        RW      a16
        stz     overlap_selector_active
        jsr     CaptureSelectorTelemetry
        lda     runtime_menu_open
        bne     JoinOverlappedSelectorDiscard
        lda     #$0001
        sta     prefetched_selector_valid
SelectorStageJoinDone:
JoinOverlappedSelectorReturn:
        rts
JoinOverlappedSelectorDiscard:
        stz     prefetched_selector_valid
        stz     stage_frame_required
        bra     JoinOverlappedSelectorReturn

.ifdef X3_SELECTOR_YIELD_ARMED
; The accepted same-leaf job has already published its last-refill marker.
; The cooperative poll saw R15 stop, and the previous frame is publishable.
TryPrelaunchOverlappedPainter:
        RW_forced a16i16
        lda     overlap_selector_active
        cmp     #X3_SELECTOR_YIELD_ARMED
        bne     @Decline
        jsr     PrelaunchedRenderCurrent
        bcc     @Decline
.if BSP_RENDER_SCALE = 2
        jsr     X2SelectorCanOverlap
        bcc     @Decline
.endif
        lda     a:playable_archive_busy
        and     #$00FF
  .ifdef QC_HEALTH_COUNT
        ora     pickup_pixels_dirty
  .endif
        bne     @Decline
        lda     f:GSU_DATA_BASE+GSU_TELEMETRY_ERROR
        bne     @Decline
        lda     f:GSU_DATA_BASE+GSU_TELEMETRY_GUARD_STATUS
        cmp     #GSU_PACKET_GUARD_VALUE
        bne     @Decline
        lda     f:GSU_DATA_BASE+GSU_TELEMETRY_PACKET_CAMERA_REVISION
        cmp     render_camera+12
        bne     @Decline
        RW      a8
        stz     FX3_SCMR
        jsr     CaptureSelectorTelemetry
        RW_forced a16i16
        lda     #X3_PAINTER_PRELAUNCHED
        sta     overlap_selector_active
        ; Start from the immutable command and alias archive. Leave live
        ; pickup dirtiness for normal setup.
        jsr     RenderStartRenderer
        sec
        rts
@Decline:
        clc
        rts
TryPrelaunchOverlappedPainterEnd:
.endif

.if .defined(BSP_X3_SPARSE_ROW_BYTES) && (BSP_RENDER_SCALE = 3)
.assert BSP_X3_SPARSE_ROW_BYTES = ((BSP_VIEW_WIDTH + 7) / 8) * 64, error, "X3 DMA must cover the mosaic tile columns"
StageX3VisibleRows:
        RW_assume a8i16
  .ifdef PLAYABLE_MAP_ID
        ; Resume at the first untransferred row after VBlank.
        .assert .loword(GSU_OUTPUT) = 0, error, "Sparse rows require zero source base"
        RW      a16
        txa
        clc
        adc     staging_scanline
        tay
        ldx     staging_scanline
        RW      a8
  .else
        txy
        ldx     #.loword(GSU_OUTPUT)
  .endif
        stz     WMADDH
        lda     #^GSU_OUTPUT
        sta     A1B6
        stz     DMAP6
        lda     #$80
        sta     BBAD6
        RW      a16
@Row:
        stx     A1T6L
        sty     WMADDL
        lda     #BSP_X3_SPARSE_ROW_BYTES
        sta     DAS6L
        RW      a8
        lda     #%01000000
        sta     MDMAEN
        RW      a16
        txa
        clc
        adc     #BSP_X3_DMA_ROW_STRIDE
        tax
        cpx     #.loword(GSU_OUTPUT) + BSP_VIEW_STAGE_BYTES
        beq     @Done
        tya
        clc
        adc     #BSP_X3_DMA_ROW_STRIDE
        tay
        bra     @Row
@Done:
        RW      a8
        rts
.endif

;-------------------------------------------------------------------------------
; Copy completed output into one of two WRAM producer slots, then associate the
; exact snapshotted camera and scheduler identity with that immutable slot.
StageExpandedFrame:
        RW_forced a16i16
        lda     temporal_stage_metadata_only
        beq     :+
TemporalMetadataOnlyStaging:
        jmp     SelectorStageMetadataOnly
:
.if .defined(PLAYABLE_MAP_ID) && (BSP_RENDER_SCALE = 2)
SelectorStageDmaBegin:
        jsl     CopyX2StageTail
.else
        RW_forced a8i16
        stz     MDMAEN
        lda     producer_slot
        beq     @SlotZero
        ldx     #.loword(StagedFrame1)
        bra     @DestinationReady
@SlotZero:
        ldx     #.loword(StagedFrame0)
@DestinationReady:
.if .defined(BSP_X3_SPARSE_ROW_BYTES) && (BSP_RENDER_SCALE = 3)
SelectorStageDmaBegin:
        lda     staging_death_view
        bne     @Dense
        lda     video_active
        beq     @Dense
        jsr     StageX3VisibleRows
        bra     @Transferred
@Dense:                                 ; VideoInit uploads complete cold pages.
.endif
        stx     WMADDL
        stz     WMADDH
        ldx     #.loword(GSU_OUTPUT)
.ifdef PLAYABLE_MAP_ID
        lda     staging_death_view
        beq     :+
        ldx     #.loword(DeathViewPlanarOutput)
:
.endif
        stx     A1T6L
        lda     #^GSU_OUTPUT
        sta     A1B6
.ifdef PLAYABLE_MAP_ID
        ldx     #BSP_VIEW_STAGE_BYTES
.else
        ldx     #GSU_OUTPUT_BYTES
        lda     staging_camera+10
        cmp     #$02
        bcc     @TransferSizeReady
        ldx     #GSU_TEXTURE_VISIBLE_BYTES
@TransferSizeReady:
.endif
        stx     DAS6L
        stz     DMAP6
        lda     #$80
        sta     BBAD6
.if !(.defined(BSP_X3_SPARSE_ROW_BYTES) && (BSP_RENDER_SCALE = 3))
SelectorStageDmaBegin:
.endif
        lda     #%01000000
        sta     MDMAEN
.if .defined(BSP_X3_SPARSE_ROW_BYTES) && (BSP_RENDER_SCALE = 3)
@Transferred:
.endif
        RW      a16
.endif
SelectorStageDmaDone:
        RW_forced a16i16
.if RENDERER_TELEMETRY
        inc     staging_dma_counter
.endif
.if .defined(QC_INTERMISSION_COUNT) && (.defined(PLAYABLE_LARGE_DISTANCE_CACHE) || .defined(QC_INTERMISSION_SINGLE_CACHE))
        lda     f:intermission_phase
        cmp     #2
        bne     :+
  .ifdef PANEL_CHR_SEEK
        ; The exit may have fired after SnapshotRenderedFrameForStage.
        stz     staging_weapon_frame
        jsl     PANEL_ENTRY(PanelRenderTail)
        bcc     :+
        ; Only the live pipeline can enter intermission. Drop its
        ; StageExpandedFrame return address and skip publication.
        pla
        jmp     DiscardStaleStage
  .else
        lda     #BSP_RENDER_SCALE
        jsl     IntermissionStage
  .endif
:
.endif
SelectorStageMetadataOnly:
        ldx     #0
        lda     producer_slot
        beq     @CameraSlotReady
        ldx     #CAMERA_COMMAND_BYTES
@CameraSlotReady:
        lda     staging_camera+0
        sta     slot_camera+0,x
        lda     staging_camera+2
        sta     slot_camera+2,x
        lda     staging_camera+4
        sta     slot_camera+4,x
        lda     staging_camera+6
        sta     slot_camera+6,x
        lda     staging_camera+8
        sta     slot_camera+8,x
        lda     staging_camera+10
        sta     slot_camera+10,x
        lda     staging_camera+12
        sta     slot_camera+12,x
        lda     staging_camera+14
        sta     slot_camera+14,x

        lda     producer_slot
        asl
        tax
@BrushStateSlotReady:
        lda     staging_brush_visual_state
        sta     slot_brush_visual_state,x
.if BSP_QUAKEC_GAMEPLAY
  .ifdef QC_EXIT_MOVER_COUNT
        lda     staging_exit_pose_word
        sta     slot_exit_pose_word,x
    .if QC_EXIT_MOVER_COUNT > 8
        lda     staging_exit_pose_word_high
        sta     slot_exit_pose_word_high,x
    .endif
  .endif
  .if QC_ENTRANCE_COUNT > 0
        txa
        asl
        tax
        lda     staging_entrance_variants
        sta     slot_entrance_variants,x
        lda     staging_entrance_variants+2
        sta     slot_entrance_variants+2,x
        txa
        lsr
        tax
  .endif
.endif

        ; The producer slot is immutable while NMI is masked. Reuse its word
        ; offset for the fixed presentation callback and adjacent metadata.
@CoverageSlotReady:
.if BSP_RENDER_SCALE = 3
        lda     #.loword(F3_UploadPresentDirect)
.else
        lda     #.loword(UploadPresentDirect)
.endif
        sta     slot_present_direct,x
.if RENDERER_TELEMETRY
        lda     staging_coverage_mode
        sta     slot_coverage_mode,x
.endif

@ReuseSlotReady:
        lda     temporal_stage_metadata_only
        sta     slot_metadata_only,x

@DemoSlotReady:
.ifdef PLAYABLE_WEAPON_OBJ
  .if BSP_RENDER_SCALE = 2
        lda     weapon_obj_frozen
        sta     weapon_obj_slot_mask,x
  .else
        stz     weapon_obj_slot_mask,x
  .endif
.endif
.if (BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_WEAPON_OBJ)
        lda     staging_weapon_frame
        sta     slot_weapon_frame,x
.else
        stz     slot_weapon_frame,x
.endif
        lda     staging_demo_epoch
        sta     slot_demo_epoch,x

        txa
        asl
        tax
@SkyPhaseSlotReady:
        lda     staging_sky_phase_q16+0
        sta     slot_sky_phase_q16+0,x
        lda     staging_sky_phase_q16+2
        sta     slot_sky_phase_q16+2,x

@TurbulencePhaseSlotReady:
        lda     staging_turbulence_phase_q16+0
        sta     slot_turbulence_phase_q16+0,x
        lda     staging_turbulence_phase_q16+2
        sta     slot_turbulence_phase_q16+2,x

        txa
        lsr
        tax
@SkyPresentSlotReady:
        lda     staging_sky_present
        sta     slot_sky_present,x

.if RENDERER_TELEMETRY
        ; Snapshot the most recently scheduled command for diagnostic probes.
        ; The live upload reads only the immutable producer slot above.
        lda     staging_camera+0
        sta     scheduled_frame_camera+0
        lda     staging_camera+2
        sta     scheduled_frame_camera+2
        lda     staging_camera+4
        sta     scheduled_frame_camera+4
        lda     staging_camera+6
        sta     scheduled_frame_camera+6
        lda     staging_camera+8
        sta     scheduled_frame_camera+8
        lda     staging_camera+10
        sta     scheduled_frame_camera+10
        lda     staging_camera+12
        sta     scheduled_frame_camera+12
        lda     staging_camera+14
        sta     scheduled_frame_camera+14
        lda     staging_brush_visual_state
        sta     scheduled_frame_brush_visual_state
.if BSP_QUAKEC_GAMEPLAY
  .if QC_ENTRANCE_COUNT > 0
        lda     staging_entrance_variants
        sta     scheduled_entrance_variants
        lda     staging_entrance_variants+2
        sta     scheduled_entrance_variants+2
  .endif
  .ifdef QC_EXIT_MOVER_COUNT
        lda     staging_exit_pose_word
        sta     scheduled_exit_pose_word
    .ifdef QC_SECRET_DOOR_COUNT
        lda     staging_secret_revision
        sta     scheduled_secret_revision
.ifdef PLAYABLE_SWITCHED_LIGHTS
        lda     switched_staging_mask
        sta     switched_scheduled_mask
.endif
    .endif
    .if QC_EXIT_MOVER_COUNT > 8
        lda     staging_exit_pose_word_high
        sta     scheduled_exit_pose_word_high
    .endif
  .endif
.endif
        lda     staging_camera_q8+0
        sta     scheduled_frame_camera_q8+0
        lda     staging_camera_q8+2
        sta     scheduled_frame_camera_q8+2
        lda     staging_camera_q8+4
        sta     scheduled_frame_camera_q8+4
        lda     staging_coverage_mode
        sta     scheduled_frame_coverage_mode
.if BSP_RENDER_SCALE = 2
        lda     staging_weapon_frame
        sta     scheduled_weapon_frame
.endif
        lda     #$0001
        sta     scheduled_frame_valid
.endif
        stz     temporal_stage_metadata_only
        stz     stage_frame_required
        RW_forced a16i16
        rts

SelectorStageTransferDone = SelectorStageDmaDone
.ifdef PANEL_CHR_SEEK
.include "quake/PanelRenderTail.i"
.endif
