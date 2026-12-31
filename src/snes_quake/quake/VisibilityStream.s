; The selector's STOP owns the existing bank-$71 face bitset exclusively.
.ifdef PLAYABLE_VISIBILITY_STREAM
.import VisibilityStreamResume:far
.assert .bankbyte(VisibilityStreamResume) = $70, lderror, "Visibility continuation must stay in GSU RAM"
.assert VISIBILITY_STREAM_ROW_COUNT = BSP_WORLD_VIS_LEAF_COUNT + 1, error, "Visibility stream leaf count changed"
.assert VISIBILITY_STREAM_ROW_BYTES = BSP_WORLD_FACE_BITSET_BYTES, error, "Visibility stream width changed"

.segment "LORAM"
VisibilityStreamMetadata: .res 4
VisibilityStreamUploads: .res 2
.ifdef VISIBILITY_STREAM_HAS_CONTACTS
VisibilityStreamRowOffset: .res 2

; The generated table is shared with the GSU. Keep 65816 code here.
.macro VISIBILITY_CONTACT_AXIS coordinate
        lda     f:GSU_DATA_BASE+coordinate
.endmacro
.macro VISIBILITY_CONTACT_TEST plane, target
        cmp     #plane
        beq     target
.endmacro

.segment "CODE"
; Contact rows extend visibility without changing the leaf used by brushes.
; Switching banks in the same leaf must invalidate both selector shortcuts.
VisibilityStreamSelectBank:
        RW_assume a16i16
        BRANCH_IF_LIQUID_CONTACT @Contact
        lda     #0
        bra     @Compare
@Contact:
        lda     #VISIBILITY_STREAM_ROW_COUNT
@Compare:
        cmp     VisibilityStreamRowOffset
        beq     @Done
        sta     VisibilityStreamRowOffset
        lda     #$FFFF
        sta     f:GSU_DATA_BASE+GSU_TELEMETRY_LEAF
        lda     render_camera+12
        eor     #$FFFF
        sta     f:GSU_DATA_BASE+GSU_TELEMETRY_PACKET_CAMERA_REVISION
@Done:
        rts
.endif

.segment "CODE"
.ifdef PLAYABLE_E1M1_TERMINAL_SELECTOR_CPU
; Frame staging cleared the marker immediately before launch. The GSU
; publishes $B529 as soon as the leaf is settled. Otherwise refill only at
; STOP, then let packet generation run during the previous frame's DMA.
VisibilityStreamTryEarlyFill:
        RW_assume a16i16
@Poll:
        lda     f:GSU_DATA_BASE+GSU_TELEMETRY_MAGIC
        cmp     #$B529
        beq     @Done
        ldx     FX3_R15
        bne     @Poll
        ; STOP may have published a request since the last live read.
        lda     f:GSU_DATA_BASE+GSU_TELEMETRY_MAGIC
        cmp     #VISIBILITY_STREAM_REQUEST
        bne     @Done
        phy
        phb
        phk
        plb
        jsr     VisibilityStreamFill
        plb
        ply
        ldx     #.loword(VisibilityStreamResume)
        stx     FX3_R15
@Done:
        rts
.endif

VisibilityStreamJoinSelector:
        php
        RW_forced a16i16
        pha
        phy
        phb
        phk
        plb
@Wait:
.ifdef PLAYABLE_SELECTOR_COOP
        lda     active_render_scale
        cmp     #2
  .ifdef PLAYABLE_E1M1_TERMINAL_SELECTOR_CPU
        bne     @TryStagedX3
  .else
        bne     @PlainWait
  .endif
@Queued:
        ldx     FX3_R15
        beq     @Ready
        lda     f:QC_INPUT_TICK
        cmp     f:quakec_last_tick
        beq     @Queued
.if .defined(PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE) && .defined(PLAYABLE_MAP_ID)
        jsl     ServiceOrDeferSelectorGameplay
  .ifdef X3_SELECTOR_YIELD_ARMED
        bcc     @Queued
        jsr     X2SelectorCanOverlap
        bcc     @PlainWait
@PollStagedX2:
        ldx     FX3_R15
        beq     @Ready
        lda     f:GSU_DATA_BASE+GSU_TELEMETRY_MAGIC
        cmp     #$B529
        bne     @PollStagedX2
        jsr     X2SelectorCanOverlap
        bcc     @PlainWait
        ldx     FX3_R15
        beq     @Ready
        jmp     @ServiceArmed
  .else
        bcs     @PlainWait
  .endif
.else
        ; The selector owns its scratch until STOP.
        jsl     QuakeCService
.endif
        bra     @Queued
  .ifdef PLAYABLE_E1M1_TERMINAL_SELECTOR_CPU
@TryStagedX3:
        cmp     #3
        bne     @PlainWait
        jsr     VisibilityStreamCanOverlapX3
        bcc     @PlainWait
@PollStagedX3:
        ldx     FX3_R15
        beq     @Ready
        lda     f:QC_INPUT_TICK
        cmp     f:quakec_last_tick
        beq     @PollStagedX3
        lda     f:GSU_DATA_BASE+GSU_TELEMETRY_MAGIC
        cmp     #$B529
        bne     @PollStagedX3
        jsr     VisibilityStreamCanOverlapX3
        bcc     @PlainWait
        ldx     FX3_R15
        beq     @Ready
    .if .defined(PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE) && .defined(PLAYABLE_MAP_ID)
        bra     @ServiceTerminalX3
    .else
        jsl     QuakeCService
        bra     @PlainWait
    .endif
  .endif
@PlainWait:
.endif
        FX3_JOB_JOIN
.ifdef PLAYABLE_SELECTOR_COOP
@Ready:
.endif
        lda     f:GSU_DATA_BASE+GSU_TELEMETRY_MAGIC
        cmp     #VISIBILITY_STREAM_REQUEST
        bne     @Done
        jsr     VisibilityStreamFill
        ldx     #.loword(VisibilityStreamResume)
        stx     FX3_R15
.if .defined(PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE) && .defined(PLAYABLE_MAP_ID)
        lda     active_render_scale
        cmp     #3
  .ifdef X3_SELECTOR_YIELD_ARMED
        beq     :+
        ; X2 keeps an armed yield: the resumed selector settles the leaf
        ; and publishes its staged marker before it can stop again.
        jmp     @Wait
:
  .else
        bne     @Wait
  .endif
        ; A staging selector that has consumed its PVS row only needs one
        ; terminal STOP. The frozen command and output page already have owners.
  .ifdef PLAYABLE_E1M1_TERMINAL_SELECTOR_CPU
        jsr     VisibilityStreamCanOverlapX3
        bcc     @PlainWait
  .else
        lda     overlap_selector_active
        beq     @PlainWait
        lda     runtime_menu_open
.if RENDERER_TELEMETRY
        ora     render_coverage_mode
.endif
        bne     @PlainWait
        lda     render_camera+10
        dec
        and     #$00FE
        cmp     #(RUNTIME_MENU_TECHNIQUE_FACE_COLORS-1)
        bne     @PlainWait
  .endif
        ldx     FX3_R15
        beq     @Ready
        lda     f:QC_INPUT_TICK
        cmp     f:quakec_last_tick
        beq     @PlainWait
@ServiceTerminalX3:
  .ifdef X3_SELECTOR_YIELD_ARMED
        ; Both the same-leaf and resumed PVS paths own their last refill.
        lda     overlap_selector_active
        cmp     #X3_SELECTOR_YIELD_ARMED
        beq     @ServiceArmed
  .endif
        jsl     QuakeCService
        bra     @PlainWait
.else
        bra     @Wait
.endif
@Done:
        plb
        ply
        pla
        plp
        rts
.ifdef X3_SELECTOR_YIELD_ARMED
@ServiceArmed:
        lda     #X3_SELECTOR_YIELD_ARMED
  .ifdef PLAYABLE_COORDINATE_YIELD_DP
        sta     z:SpriteStreamCoordinateYield
  .else
        sta     SpriteStreamCoordinateYield
  .endif
        jsl     QuakeCService
  .ifdef PLAYABLE_COORDINATE_YIELD_DP
        stz     z:SpriteStreamCoordinateYield
  .else
        stz     SpriteStreamCoordinateYield
  .endif
        lda     overlap_selector_active
        cmp     #X3_PAINTER_PRELAUNCHED
        beq     :+
        jmp     @PlainWait
:
  .ifdef PLAYABLE_FX3_PLANE_DISTANCE
        jsl     FinishCooperativeCollision
  .endif
        bra     @Done
.endif

.ifdef PLAYABLE_E1M1_TERMINAL_SELECTOR_CPU
; The caller establishes X3. Wait normally when either setup or the menu
; owns the selector. QuakeCService itself consumes no more than one due tick.
VisibilityStreamCanOverlapX3:
        lda     overlap_selector_active
        beq     @Unsafe
        lda     runtime_menu_open
.if RENDERER_TELEMETRY
        ora     render_coverage_mode
.endif
        bne     @Unsafe
        lda     render_camera+10
        dec
        and     #$00FE
        cmp     #(RUNTIME_MENU_TECHNIQUE_FACE_COLORS-1)
        bne     @Unsafe
        sec
        rts
@Unsafe:
        clc
        rts
.endif

.ifdef X3_SELECTOR_YIELD_ARMED
PrelaunchedRenderCurrent:
        RW_assume a16i16
        lda     runtime_menu_open
        ora     runtime_menu_release_gate
        ora     playable_switch_pending
        ora     quake_restart_pending
        bne     @Stale
        lda     active_render_scale
        cmp     #2
        bne     @X3
        lda     frame_pipeline_entry
        cmp     #.loword(FrameMain)
        bra     @Pipeline
@X3:
        lda     frame_pipeline_entry
        cmp     #.loword(F3_FrameMain)
@Pipeline:
        bne     @Stale
        lda     demo_schedule_revision
        cmp     render_demo_epoch
        bne     @Stale
        sec
        rts
@Stale:
        clc
        rts

; X2 retains the shotgun OBJ mask and the frozen pickup page. Check again
; at the yield because the admitted service can switch weapons or take an item.
X2SelectorCanOverlap:
        RW_assume a16i16
        lda     overlap_selector_active
        cmp     #X3_SELECTOR_YIELD_ARMED
        bne     @Unsafe
        jsr     PrelaunchedRenderCurrent
        bcc     @Unsafe
        lda     qc_sample_actions
.if RENDERER_TELEMETRY
        ora     render_coverage_mode
.endif
        ora     qc_sample_weapon
        ora     deferred_live_input_tick
        ora     f:quakec_fault
  .ifdef QC_INTERMISSION_COUNT
        ora     f:intermission_phase
  .endif
  .ifdef QC_HEALTH_COUNT
        ora     pickup_pixels_dirty
  .endif
  .ifdef PLAYABLE_WEAPON_OBJ
        ora     weapon_obj_menu_pending
        ora     f:axe_selected
  .endif
        bne     @Unsafe
  .if .defined(PLAYABLE_WEAPON_OBJ) && (.defined(QC_NAIL_COUNT) || .defined(QC_CAMPAIGN_ITEMS))
        lda     f:ShotgunPlayer+QC_FIELD_WEAPON
        cmp     #64
        bne     @Unsafe
  .endif
        lda     render_camera+10
        dec
        and     #$00FE
        cmp     #(RUNTIME_MENU_TECHNIQUE_FACE_COLORS-1)
        bne     @Unsafe
        sec
        rts
@Unsafe:
        clc
        rts
.endif

VisibilityStreamFill:
        RW_assume a16i16
        lda     f:GSU_DATA_BASE+GSU_TELEMETRY_LEAF
        cmp     #VISIBILITY_STREAM_ROW_COUNT
        bcc     :+
        RW      a8
        lda     #9
        jmp     PlayableArchiveFatal
:
        RW_forced a16i16
.ifdef VISIBILITY_STREAM_HAS_CONTACTS
        adc     VisibilityStreamRowOffset ; bounds check above cleared carry
.endif
.ifdef BSP_START_TORCH_SMALL_END
        jsl     StartLeafAmbientSelect
.endif
        stz     playable_archive_seek+2
.ifdef VISIBILITY_STREAM_SPARSE
  .ifdef VISIBILITY_STREAM_REMAP
        VISIBILITY_GROUP_BASE = GSU_DATA_BASE + GSU_REMAP_SKIP_OFFSET
        VISIBILITY_GROUP_COUNT = VISIBILITY_STREAM_ROW_BYTES/4 + 1
  .else
        VISIBILITY_GROUP_BASE = GSU_WORLD_VISIBILITY
        VISIBILITY_GROUP_COUNT = VISIBILITY_STREAM_ROW_BYTES/4
  .endif
        .assert VISIBILITY_STREAM_SHIFT = 11, error, "Unexpected sparse row stride"
        .assert VISIBILITY_STREAM_ROW_COUNT * 2 <= $2000, error, "Sparse row index overflow"
        .assert (VISIBILITY_STREAM_ROW_BYTES .mod 4) <= 1, error, "Unexpected visibility tail"
        ; Row << 11 is a three-bit shift into the middle word. The upper
        ; bound above also guarantees clear carry for the base addition.
        asl
        asl
        asl
        sta     playable_archive_seek+1
        xba
        and     #$FF00
.else
        .repeat VISIBILITY_STREAM_SHIFT
        asl
        rol     playable_archive_seek+2
        .endrepeat
        clc
.endif
        adc     #.loword(VISIBILITY_STREAM_SEEK)
        sta     playable_archive_seek
        lda     playable_archive_seek+2
        adc     #.hiword(VISIBILITY_STREAM_SEEK)
        sta     playable_archive_seek+2
        RW_forced a8i16
        lda     playable_archive_busy
        beq     :+
        lda     #5
        jmp     PlayableArchiveFatal
:
        inc     playable_archive_busy
        jsr     PlayableEnsureArchive
        jsr     PlayableSeekArchive
.ifdef VISIBILITY_STREAM_SPARSE
        ; At STOP the GSU has zeroed the row. Each stored byte and its
        ; complement add to zero with carry set, ready for the next pair.
        phd
        pea     $2000
        pld
        cld
        ldx     #0
@Metadata:
        lda     z:$01
        sta     a:VisibilityStreamMetadata,x
        sec
        adc     z:$01
        bne     @SparseBad
        inx
        cpx     #4
        bne     @Metadata
        lda     z:$01
.if (VISIBILITY_STREAM_ROW_BYTES .mod 4) = 1
        sta     f:GSU_WORLD_VISIBILITY+VISIBILITY_STREAM_ROW_BYTES-1
.endif
        adc     z:$01
        bne     @SparseBad
        xba                             ; zero high byte before TAY and TAX
        lda     z:$01
        tay
        adc     z:$01
        bne     @SparseBad
        cpy     #(VISIBILITY_GROUP_COUNT+1)
        bcs     @SparseBad
        tya
        beq     @SparseDone
        stz     a:playable_copy_value
@SparseBlock:
        lda     z:$01
        tax
        sec
        adc     z:$01
        bne     @SparseBad
        cpx     #VISIBILITY_GROUP_COUNT
        bcs     @SparseBad
        txa
        cmp     a:playable_copy_value
        bcc     @SparseBad
        inc
        sta     a:playable_copy_value
        RW      a16
        txa
        asl
        asl
        tax
        lda     #0
        RW      a8
        sec
        .repeat 4, I
        lda     z:$01
        sta     f:VISIBILITY_GROUP_BASE+I,x
        adc     z:$01
        bne     @SparseBad
        .endrepeat
        dey
        bne     @SparseBlock
        bra     @SparseDone
@SparseBad:
        pld
        bra     VisibilityStreamBadPair
@SparseDone:
        pld
.else
        ldx     #0
@Metadata:
        lda     f:$002001
        sta     a:VisibilityStreamMetadata,x
        eor     f:$002001
        cmp     #$FF
        beq     :+
        jmp     VisibilityStreamBadPair
:
        inx
        cpx     #4
        bne     @Metadata
        ldx     #0
        ; Use DP=$2000 for MSU-1 data port and DBR=^GSU_WORLD_VISIBILITY so
        ; each checked byte uses 14 cycles (with Carry kept set by ADC #$FF+1).
        phy
        phd
        pea     $2000
        pld
        cld
        phb
        lda     #^GSU_WORLD_VISIBILITY
        pha
        plb
        sec
.macro COPY_VISIBILITY_PAIR
        lda     z:$01
        sta     a:.loword(GSU_WORLD_VISIBILITY),x
        adc     z:$01
        bne     @BadPair
        inx
.endmacro
        .if VISIBILITY_STREAM_ROW_BYTES >= 4
        ldy     #(VISIBILITY_STREAM_ROW_BYTES / 4)
@Group:
          .repeat 4
        COPY_VISIBILITY_PAIR
          .endrepeat
        dey
        bne     @Group
        .endif
        .if (VISIBILITY_STREAM_ROW_BYTES .mod 4) > 0
        ldy     #(VISIBILITY_STREAM_ROW_BYTES .mod 4)
@Tail:
        COPY_VISIBILITY_PAIR
        dey
        bne     @Tail
        .endif
        bra     @CopyDone
@BadPair:
        plb
        pld
        ply
        bra     VisibilityStreamBadPair
@CopyDone:
        plb
        pld
        ply
.endif
        stz     playable_archive_busy
        RW_forced a16i16
        lda     VisibilityStreamMetadata
        sta     f:GSU_DATA_BASE+GSU_TELEMETRY_ENCODED_BYTES
        lda     VisibilityStreamMetadata+2
        sta     f:GSU_DATA_BASE+GSU_TELEMETRY_FACE_COUNT
        inc     VisibilityStreamUploads
        rts

VisibilityStreamBadPair:
        RW_forced a8i16
        lda     #3
        jmp     PlayableArchiveFatal

.if .defined(PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE) && .defined(PLAYABLE_MAP_ID)
.pushseg
.ifdef PLAYABLE_E1M1_WALK_RESUME_BYTES
.segment "BSP_CPU_WALK_RESUME"
.else
.segment "BSP_CPU_WALK_RUN"
.endif
; Let the painter service the due step and retain any pending live tap.
; The frame pipeline services the step if it discards the command.
ServiceOrDeferSelectorGameplay:
        RW_assume a16i16
        lda     f:quakec_last_tick
        inc
        beq     @Service
        cmp     deferred_gameplay_tick
        beq     @Deferred
        lda     video_active
        beq     @Service
        lda     deferred_gameplay_tick
.if RENDERER_TELEMETRY
        ora     render_coverage_mode
.endif
        ora     runtime_menu_open
        ora     runtime_menu_release_gate
        ora     quake_restart_pending
        ora     playable_switch_pending
        ora     qc_sample_weapon
        ora     f:quakec_fault
.ifdef QC_INTERMISSION_COUNT
        ora     f:intermission_phase
.endif
.ifdef QC_HEALTH_COUNT
        ora     pickup_pixels_dirty
.endif
.ifdef PLAYABLE_WEAPON_OBJ
        ora     weapon_obj_menu_pending
        ora     f:axe_selected
.endif
        bne     @Service
.if .defined(PLAYABLE_WEAPON_OBJ) && (.defined(QC_NAIL_COUNT) || .defined(QC_CAMPAIGN_ITEMS))
        lda     f:ShotgunPlayer+QC_FIELD_WEAPON
        cmp     #64
        bne     @Service
.endif
        lda     demo_schedule_revision
        cmp     render_demo_epoch
        bne     @Service
        lda     render_camera+10
        dec
        and     #$00fe
        cmp     #(RUNTIME_MENU_TECHNIQUE_FACE_COLORS-1)
        bne     @Service
        lda     f:quakec_last_tick
        inc
        cmp     deferred_live_input_tick
        beq     @Record
        ldx     deferred_live_input_tick
        bne     @Service
        jsl     GameplayCaptureDeferredLiveInput
@Record:
        sta     deferred_gameplay_tick
@Deferred:
        sec
        rtl
@Service:
        jsl     QuakeCService
        clc
        rtl
.popseg
.endif
.endif
