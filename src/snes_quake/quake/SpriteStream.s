; Mandatory playable QBA pixel refill. Source baselines and demos omit this.
.if .defined(PLAYABLE_MAP_ID) && .defined(PLAYABLE_VISIBILITY_STREAM) && .defined(PLAYABLE_E1M1_TERMINAL_SELECTOR_CPU) && .defined(PLAYABLE_COORDINATE_COOP) && .defined(PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE)
; Values above the ordinary selector or painter owner.
X3_SELECTOR_YIELD_ARMED = 2
X3_PAINTER_PRELAUNCHED = 3
.endif
.ifdef PLAYABLE_COORDINATE_COOP
  .ifdef PLAYABLE_SPRITE_STREAM
    .if PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID || PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID || PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID
PLAYABLE_SPRITE_STREAM_COOP = 1
    .endif
  .endif
.pushseg
  .if .defined(PLAYABLE_LARGE_DISTANCE_CACHE) || .defined(PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE)
PLAYABLE_COORDINATE_YIELD_DP = 1
.zeropage
  .else
.segment "LORAM"
  .endif
SpriteStreamCoordinateYield: .res 2
.segment "CODE"
; Called at a stopped FX3 job during cooperative gameplay with DB=$7F.
; Service a pending renderer refill and resume at its saved PC.
SpriteStreamYieldCoordinate:
  .ifdef PLAYABLE_WORLD_COORDINATE_STREAM
        RW_assume a16i16
        php
        phx
        phy
        phb
        phk
        plb
    .ifdef X3_SELECTOR_YIELD_ARMED
      .ifdef PLAYABLE_COORDINATE_YIELD_DP
        lda     z:SpriteStreamCoordinateYield
      .else
        lda     SpriteStreamCoordinateYield
      .endif
        cmp     #X3_SELECTOR_YIELD_ARMED
        bne     :+
        ; Switch from selector ownership to the usual refill path only if the
        ; already frozen painter was started. The live simulation never recurses.
        lda     active_render_scale
        cmp     #2
        beq     @PrelaunchX2
        jsr     F3_TryPrelaunchOverlappedPainter
        bra     @PrelaunchResult
@PrelaunchX2:
        jsr     TryPrelaunchOverlappedPainter
@PrelaunchResult:
        lda     #0
        adc     #0
      .ifdef PLAYABLE_COORDINATE_YIELD_DP
        sta     z:SpriteStreamCoordinateYield
      .else
        sta     SpriteStreamCoordinateYield
      .endif
        jmp     @Done
:
    .endif
    .ifdef PLAYABLE_LIGHTMAP_COOP
        lda     f:WorldLightmapStreamBank
        and     #$FFC0
        cmp     #WORLD_LIGHTMAP_REQUEST_TAG
        bne     @TryCoordinate
      .ifdef PLAYABLE_LIGHTMAP_HIT_COOP
        jsr     WorldLightmapTryCached
        bcc     @Disable
      .else
        ; Both hits and checked archive refills resume the same renderer job.
        jsr     WorldLightmapStreamFill
      .endif
        lda     #.loword(WorldLightmapStreamResume)
        bra     @Resume
@TryCoordinate:
    .endif
        jsr     SpriteStreamCoordinateResume
    .ifdef PLAYABLE_SPRITE_STREAM_COOP
        bcs     @Resume
      .ifdef PLAYABLE_SWITCHED_LIGHTS
        ; The renderer owns a frozen mask while gameplay services its inputs.
        lda     f:SwitchedGridRequest
        cmp     #$4000
        bne     :+
        jsr     SwitchedGridFillForScale
        bra     @Resume
:
      .endif
        ; Contour and alias requests share the mailbox. A contour wins first.
        jsr     SpriteStreamResumeRequest
    .endif
        bcc     @Disable
@Resume:
        tax
        stx     FX3_R15
        bra     @Done
@Disable:
    .ifdef PLAYABLE_COORDINATE_YIELD_DP
        stz     z:SpriteStreamCoordinateYield
    .else
        stz     SpriteStreamCoordinateYield
    .endif
    .if .defined(PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE) && .defined(PLAYABLE_FX3_PLANE_DISTANCE)
.if RENDERER_TELEMETRY
        lda     render_coverage_mode
        bne     @Done
.endif
      .ifdef PLAYABLE_WORLD_LIGHTMAP_STREAM
        ; A lightmap miss can still own a stopped painter's registers.
        lda     f:WorldLightmapStreamBank
        and     #$FFC0
        cmp     #WORLD_LIGHTMAP_REQUEST_TAG
        beq     @Done
      .endif
        lda     f:GSU_DATA_BASE+GSU_TELEMETRY_MAGIC
        cmp     #$B529
        bne     @Done
        ; The flushed painter has no live registers. Give collision the
        ; stopped processor until the enclosing gameplay callback returns.
        lda     #FX3_COLLISION_COOP_ARMED
        sta     f:qc_fx3_plane_foreground_wram
    .endif
@Done:
        plb
        ply
        plx
        plp
  .else
        ; The sizing link has the same simulation call sites and no archive.
    .ifdef PLAYABLE_COORDINATE_YIELD_DP
        stz     z:SpriteStreamCoordinateYield
    .else
        lda     #0
        sta     f:SpriteStreamCoordinateYield
    .endif
  .endif
        rtl
.popseg
.endif

.ifdef PLAYABLE_SPRITE_STREAM
.ifndef SPRITE_STREAM_BANK_COUNT
.include "Data/QuakeBSPPlayableSpriteStream.i"
.endif
.import SpriteStreamRequestBank:far, SpriteStreamRequestAddress:far
.import SpriteStreamRequestBytes:far, SpriteStreamRequestReady:far
.import SpriteStreamCacheBank:far, SpriteStreamCacheAddress:far, SpriteStreamCacheBytes:far
.import SpriteStreamRequestResume:far
.import AliasSpriteStreamResume:far, F3_AliasSpriteStreamResume:far
.assert SPRITE_STREAM_CACHE_OFFSET = $C000, error, "Alias cache must overlay the completed opaque colormap phase"
.assert SPRITE_STREAM_CACHE_BYTES = $0600 + $0800 * .defined(QC_OGRE_FIRE), error, "Alias cache capacity changed"
.assert SPRITE_STREAM_BANK_RECORD_BYTES = 4, error, "Sprite stream table must contain paired MSU seek dwords"
.assert .bankbyte(AliasSpriteStreamResume) = $70, lderror, "Alias resume must execute in retained RAM bank70"
.assert .bankbyte(F3_AliasSpriteStreamResume) = $70, lderror, "F3 alias resume must execute in retained RAM bank70"

.segment "LORAM"
SpriteStreamColormapDirty: .res 2        ; Maximum overwritten prefix since the last restore.
SpriteStreamCopyBytes: .res 2
SpriteStreamCopyValue: .res 1
SpriteStreamUploads: .res 2
.if PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID
PLAYABLE_SPRITE_WRAM_CACHE = 1
PLAYABLE_SPRITE_COPY_64 = 1
PLAYABLE_E1M1_WIDE_Q3 = 1
SPRITE_WRAM_SLOTS = 27
SPRITE_WRAM_SLOT_BYTES = $0300
SpriteStreamWramNext: .res 2
SpriteStreamWramHits: .res 2
; Retain the linked low WRAM layout while reclaiming one raster slot in $7E.
SpriteStreamWramTags: .res 28 * 8
  .ifdef PLAYABLE_COORDINATE_CACHE
; In Flat mode, WorldCoordinateCache (1,024 B tags + 8,192 B data in bank $7E)
; is completely idle; host 5 fixed $0600 large-sprite slots in WorldCoordinateCacheData
; with tags in WorldCoordinateCacheTags so >768 B sprites stay cached without
; evicting any of the 27 small-sprite slots or growing LORAM.
PLAYABLE_SPRITE_FLAT_LARGE_CACHE = 1
SPRITE_LARGE_SLOTS = 5
SPRITE_LARGE_SLOT_BYTES = $0600
SpriteStreamLargeTags = WorldCoordinateCacheTags
.assert SPRITE_LARGE_SLOTS * 8 <= WORLD_COORDINATE_CACHE_SLOTS * 4, error, "Flat large sprite tags exceed idle coordinate tags"
.assert SPRITE_LARGE_SLOTS * SPRITE_LARGE_SLOT_BYTES <= WORLD_COORDINATE_CACHE_SLOTS * 32, error, "Flat large sprite slots exceed idle coordinate data"
.assert SPRITE_STREAM_CACHE_BYTES <= SPRITE_LARGE_SLOT_BYTES, error, "Flat large sprite slot cannot hold max sprite"
SpriteStreamFlatMode: .res 2
SpriteStreamLargeNext: .res 2
  .endif
  .ifdef PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE
PLAYABLE_E1M1_FINAL_TOKEN_HOLD = 1
final_mixed_wait_used: .res 2
  .endif
.assert * <= $002000, lderror, "Sprite cache tags must fit in low WRAM"
.segment "PLAYABLE_STREAM_CACHE"
SpriteStreamWramData: .res SPRITE_WRAM_SLOTS * SPRITE_WRAM_SLOT_BYTES
.assert .bankbyte(SpriteStreamWramData) = $7E && .bankbyte(*-1) = $7E, lderror, "Sprite cache data must fit in bank $7E"
.elseif PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID || PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID
PLAYABLE_SPRITE_WRAM_CACHE = 1
PLAYABLE_SPRITE_WRAM_RING = 1
PLAYABLE_SPRITE_COPY_64 = 1
SPRITE_WRAM_TAG_SLOTS = 48
SpriteStreamWramCount: .res 2           ; Searchable tags, newest first.
SpriteStreamWramPrior: .res 2           ; Oldest subset from the previous data pass.
  .if PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID
; Pack frequently reused small poses into an 11 KiB ring
; in bank $7F (expanding contiguously to 23.1 KiB across idle WorldLightmapCacheData
; in Flat mode), with 48 tags in bank $7E.
PLAYABLE_SPRITE_WRAM_BANK7F = 1
SPRITE_WRAM_SLOT_BYTES = $0800
    .ifndef SPRITE_WRAM_BYTES
SPRITE_WRAM_BYTES = $2C00
    .endif
    .if .defined(PLAYABLE_WORLD_LIGHTMAP_STREAM) && .defined(PLAYABLE_LIGHTMAP_REGIONS)
PLAYABLE_SPRITE_FLAT_LIGHTMAP_EXPAND = 1
; Limit insertion DMA and evictions in both modes. Keep the results
; panel reservation independent of the largest cacheable pose.
SPRITE_WRAM_ADMISSION_BYTES = $0740
SPRITE_WRAM_PREFETCH_BYTES = $0A00
SPRITE_WRAM_FLAT_BYTES = SPRITE_WRAM_BYTES + WORLD_LIGHTMAP_CACHE_BYTES
SpriteStreamFlatMode: .res 2
SpriteStreamWramLimit: .res 2
    .endif
    .ifdef QC_INTERMISSION_SINGLE_CACHE
; The results panel owns the first 8 KiB only after gameplay has ended.
SPRITE_RESULTS_SLOTS = 4
SPRITE_RESULTS_BYTES = SPRITE_RESULTS_SLOTS * SPRITE_WRAM_SLOT_BYTES
.assert SPRITE_RESULTS_BYTES < SPRITE_WRAM_BYTES, error, "Intermission needs contiguous bank $7F space"
    .endif
SpriteStreamWramWriteOff: .res 2
SpriteStreamWramNext: .res 2
SpriteStreamWramHits: .res 2
    .ifdef PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE
PLAYABLE_E1M1_FINAL_TOKEN_HOLD = 1
final_mixed_wait_used: .res 2
    .endif
.assert * <= $002000, lderror, "Sprite cache state must fit in low WRAM"
    .ifndef PLAYABLE_SPRITE_FLAT_LIGHTMAP_EXPAND
.segment "WORLD_LIGHTMAP_CACHE"
SpriteStreamWramData: .res SPRITE_WRAM_BYTES
.assert .bankbyte(SpriteStreamWramData) = $7F && .bankbyte(*-1) = $7F, lderror, "Sprite cache data must fit in bank $7F"
    .endif
.segment "PLAYABLE_STREAM_CACHE"
SpriteStreamWramTags: .res SPRITE_WRAM_TAG_SLOTS * 8
.assert .bankbyte(SpriteStreamWramTags) = $7E && .bankbyte(*-1) = $7E, lderror, "Sprite cache tags must fit in bank $7E"
  .else
SPRITE_WRAM_SLOT_BYTES = $0480
SPRITE_WRAM_BYTES = 25 * SPRITE_WRAM_SLOT_BYTES
SpriteStreamWramWriteOff: .res 2
SpriteStreamWramNext: .res 2
SpriteStreamWramHits: .res 2
SpriteStreamWramTags: .res SPRITE_WRAM_TAG_SLOTS * 8
.assert * <= $002000, lderror, "Sprite cache tags must fit in low WRAM"
.segment "PLAYABLE_STREAM_CACHE"
SpriteStreamWramData: .res SPRITE_WRAM_BYTES
.assert .bankbyte(SpriteStreamWramData) = $7E && .bankbyte(*-1) = $7E, lderror, "Sprite cache data must fit in bank $7E"
  .endif
.endif

.segment "RODATA"
SpriteStreamBankTable:
        .incbin "Data/QuakeBSPPlayableSpriteStream.bin"
.assert *-SpriteStreamBankTable = SPRITE_STREAM_BANK_COUNT*SPRITE_STREAM_BANK_RECORD_BYTES, error, "Sprite stream table length changed"
.endif ; PLAYABLE_SPRITE_STREAM

.if .defined(PLAYABLE_SPRITE_STREAM) .or .defined(PLAYABLE_WORLD_COORDINATE_STREAM)
.segment "CODE"
.ifdef PLAYABLE_RESIDENT_WORLD_SNAPSHOT
.include "quake/BrushResidentWorldSnapshot.s"
.endif
; Call after all selector/coarse jobs, immediately before each actual draw.
; The selector may reuse these phase words; no prior-job cache tag survives.
; Preserve X because it holds the renderer entry at both launch sites.
SpriteStreamPrepareRenderer:
        php
        RW_forced a16i16
        pha
        lda     #0
.ifdef PLAYABLE_SPRITE_STREAM
        sta     f:SpriteStreamRequestBank
        sta     f:SpriteStreamRequestReady
        sta     f:SpriteStreamCacheBytes
  .ifdef PLAYABLE_E1M1_FINAL_TOKEN_HOLD
        sta     f:final_mixed_wait_used
  .endif
  .if .defined(PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE) && .defined(PLAYABLE_FX3_PLANE_DISTANCE)
        ; Selector completion uses the same marker. Retire it before launch.
        sta     f:GSU_DATA_BASE+GSU_TELEMETRY_MAGIC
  .endif
        lda     #$FFFF
        sta     f:SpriteStreamCacheBank
.else
        sta     f:WorldCoordinateStreamRequest
.endif
.ifdef PLAYABLE_SWITCHED_LIGHTS
        lda     switched_render_mask
        eor     #15
        sta     f:GSU_DATA_BASE+GSU_SWITCHED_GRID_MASK_OFFSET
.endif
.ifdef RESIDENT_SNAPSHOT_BORROW_LIGHTMAP
        lda     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
        and     #RESIDENT_SAVED
        sta     f:resident_world_snapshot_held
.endif
.ifdef RESIDENT_SNAPSHOT_BORROW_E1M1
        lda     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
        and     #RESIDENT_SAVED
        bne     @KeepE1M1SnapHeld
        lda     f:resident_world_snapshot_held
        beq     @E1M1SnapSyncDone
        jsl     ReleaseE1M1ResidentSnapshotLong
        bra     @E1M1SnapSyncDone
@KeepE1M1SnapHeld:
        sta     f:resident_world_snapshot_held
@E1M1SnapSyncDone:
.endif
.ifdef PLAYABLE_SPRITE_FLAT_LIGHTMAP_EXPAND
        lda     render_camera+10
        and     #$00FF
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        beq     @SyncFlatExpand
        lda     SpriteStreamFlatMode
        beq     @SyncFullLimit
        jsl     SpriteStreamExitFlatLightmapLong
@SyncFullLimit:
        lda     #SPRITE_WRAM_BYTES+1
        sta     SpriteStreamWramLimit
        bra     @SyncModeDone
@SyncFlatExpand:
        lda     #1
        sta     SpriteStreamFlatMode
        lda     #SPRITE_WRAM_FLAT_BYTES+1
        sta     SpriteStreamWramLimit
@SyncModeDone:
.endif
.ifdef PLAYABLE_SPRITE_FLAT_LARGE_CACHE
        lda     render_camera+10
        and     #$00FF
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        beq     @SyncFlatLarge
        lda     SpriteStreamFlatMode
        beq     @SyncLargeDone
        jsl     SpriteStreamExitFlatLargeLong
        bra     @SyncLargeDone
@SyncFlatLarge:
        lda     SpriteStreamFlatMode
        bne     @SyncLargeDone
        jsl     SpriteStreamEnterFlatLargeLong
@SyncLargeDone:
.endif
        pla
        plp
        rts
.endif

.if .defined(PLAYABLE_SPRITE_STREAM) .or .defined(PLAYABLE_WORLD_LIGHTMAP_STREAM) .or .defined(PLAYABLE_WORLD_COORDINATE_STREAM)
; The ordinary join may return for an internal sprite refill STOP. Do not
; clear SCMR, pack a frame, increment render counters or publish any slot until
; the shader finally stops with RequestBank=0. CPU writes no live GSU register
; except R15, preserving the halted register file/PBR/CBR/RAMBR and PLOT state.
SpriteStreamJoinRenderer:
        php
        RW_forced a16i16
        pha
        phy
        phb
        phk
        plb
.ifdef PLAYABLE_MAP_ID
        lda     video_active
        bne     @Wait
        ; The PPU is forced blank during startup. Fill its independent HUD
        ; pages while FX3 renders the first world frame.
        RW      a8
        jsr     StatusHudLoad
        RW      a16
.endif
@Wait:
.ifdef X3_SELECTOR_YIELD_ARMED
        lda     overlap_selector_active
        cmp     #X3_PAINTER_PRELAUNCHED
        bne     @Cooperate
        jsr     PrelaunchedRenderCurrent
        bcs     @Cooperate
        ; A menu or map transition still needs the existing stream drain.
        FX3_JOB_JOIN
        bra     @Requests
@Cooperate:
.endif
        jsr     QuakeCJoinRenderer
.ifdef X3_SELECTOR_YIELD_ARMED
@Requests:
.endif
        RW_forced a16i16
.ifdef PLAYABLE_WORLD_COORDINATE_STREAM
@CheckRequests:
.endif
.ifdef PLAYABLE_SWITCHED_LIGHTS
        lda     f:SwitchedGridRequest
        cmp     #$4000
        bne     :+
        jsr     SwitchedGridFillForScale
        tax
        ; A running grid job can yield again at a gameplay boundary.
        ; Recheck queued input instead of polling with the archive seek's Y.
@ResumeSwitchedGrid:
        stx     FX3_R15
        bra     @Wait
:
.endif
.ifdef PLAYABLE_RESIDENT_WORLD_SNAPSHOT
        ; Ordinary stops need neither snapshot processing nor a long call.
        .assert RESIDENT_WORLD_RESTORE >= RESIDENT_WORLD_SAVE, error, "Snapshot command order changed"
        lda     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_COMMAND
        cmp     #RESIDENT_WORLD_SAVE
        bcc     :+
        jsl     ServiceBrushResidentWorldSnapshot
        bcs     @JoinAgain
:
.endif
.ifdef PLAYABLE_WORLD_LIGHTMAP_STREAM
        lda     f:WorldLightmapStreamBank
        and     #$FFC0
        cmp     #WORLD_LIGHTMAP_REQUEST_TAG
        bne     @TrySprite
        jsr     WorldLightmapStreamFill
        ldx     #.loword(WorldLightmapStreamResume)
  .ifdef PLAYABLE_COORDINATE_YIELD_DP
        ldy     #3840
  .endif
        bra     @StartJob
@TrySprite:
.endif
.ifdef PLAYABLE_WORLD_COORDINATE_STREAM
  .ifdef PLAYABLE_COORDINATE_COOP
        jsr     SpriteStreamCoordinateResume
        bcc     @Sprite
    .ifdef PLAYABLE_COORDINATE_YIELD_DP
        tax
@ContourWaitBudget:
        ldy     #12288
        bra     @StartJob
    .else
        bra     @Resume
    .endif
  .else
        lda     f:WorldCoordinateStreamRequest
        cmp     #WORLD_COORDINATE_REQUEST_TAG
        bne     @Sprite
        jsr     WorldCoordinateStreamFill
        ldx     #.loword(WorldCoordinateStreamResume)
        bra     @StartJob
  .endif
@Sprite:
.endif
.ifdef PLAYABLE_SPRITE_STREAM
        jsr     SpriteStreamResumeRequest
        bcc     @Done
.else
        bra     @Done
.endif
@Resume:
        tax
.ifdef PLAYABLE_COORDINATE_YIELD_DP
@SpriteWaitBudget:
        ldy     #12288
.endif
@StartJob:
        stx     FX3_R15
.ifdef PLAYABLE_WORLD_COORDINATE_STREAM
        lda     active_render_scale
        cmp     #2
  .ifdef PLAYABLE_E1M1_DUE_REFILL_WAIT
        bne     @TryX3Flat
  .else
        bne     @JoinAgain
  .endif
        ; Give short contour runs a chance to reach their next refill
        ; before entering a full gameplay step. Longer raster runs still
        ; overlap the usual queued simulation.
  .ifdef PLAYABLE_COORDINATE_COOP
        ; Gameplay can now finish the refill, so give it the CPU sooner.
    .if PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID
      .ifndef PLAYABLE_COORDINATE_YIELD_DP
        ldy     #3840
      .endif
    .else
        ldy     #320
    .endif
  .else
        ldy     #640
  .endif
  .if .defined(PLAYABLE_E1M1_DUE_REFILL_WAIT) && (PLAYABLE_MAP_ID <> PLAYABLE_START_MAP_ID)
        ; Let a resumed job chain short refills, then give an already-due
        ; gameplay step the existing cooperative renderer join.
        lda     render_camera+10
        and     #$00FF
        cmp     #BSP_TECHNIQUE_TEXTURED_LIGHTMAP
        bne     @TryFlatDue
@CheckDue:
        lda     f:QC_INPUT_TICK
        cmp     f:quakec_last_tick
    .ifdef PLAYABLE_COORDINATE_YIELD_DP
        bne     @UseDueBudget
        cpy     #PLAYABLE_E1M1_DUE_REFILL_WAIT
        bcc     @PollRefill
      .ifdef PLAYABLE_WORLD_STREAM_PREFETCH
        jmp     @Wait
      .else
        jmp     @PollRefillWhileIdle
      .endif
    .else
        beq     @PollRefill
    .endif
@UseDueBudget:
        ldy     #PLAYABLE_E1M1_DUE_REFILL_WAIT
  .endif
@PollRefill:
        ldx     FX3_R15
        bne     :+
        jmp     @CheckRequests
:
        dey
        bne     @PollRefill
@JoinAgain:
        jmp     @Wait
  .ifdef PLAYABLE_E1M1_DUE_REFILL_WAIT
    .if PLAYABLE_MAP_ID <> PLAYABLE_START_MAP_ID
@TryFlatDue:
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        beq     @CheckDue
        bra     @PollRefill
    .endif
@TryX3Flat:
        cmp     #3
        bne     @JoinAgain
        ; Use the due refill budget for Flat X3; for Full X3, chain refills only
        ; while no gameplay step is due so overdue simulation never stalls.
        lda     render_camera+10
        and     #$00FF
    .if PLAYABLE_MAP_ID <> PLAYABLE_START_MAP_ID
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        beq     @CheckDue
    .endif
        cmp     #BSP_TECHNIQUE_TEXTURED_LIGHTMAP
        bne     @JoinAgain
        lda     f:QC_INPUT_TICK
        cmp     f:quakec_last_tick
        bne     @JoinAgain
    .ifdef PLAYABLE_COORDINATE_YIELD_DP
        cpy     #PLAYABLE_E1M1_DUE_REFILL_WAIT
        bcc     @PollRefill
        jmp     @PollRefillWhileIdle
    .else
        bra     @PollRefill
    .endif
  .endif
.else
        bra     @Wait
.endif
@Done:
        plb
        ply
.ifdef PLAYABLE_SPRITE_FLAT_LIGHTMAP_EXPAND
        lda     render_camera+10
        and     #$00FF
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        beq     @SyncFlatExpand
        lda     SpriteStreamFlatMode
        beq     @SyncFullLimit
        jsl     SpriteStreamExitFlatLightmapLong
@SyncFullLimit:
        lda     #SPRITE_WRAM_BYTES+1
        sta     SpriteStreamWramLimit
        bra     @SyncModeDone
@SyncFlatExpand:
        lda     #1
        sta     SpriteStreamFlatMode
        lda     #SPRITE_WRAM_FLAT_BYTES+1
        sta     SpriteStreamWramLimit
@SyncModeDone:
.endif
.ifdef PLAYABLE_SPRITE_FLAT_LARGE_CACHE
        lda     render_camera+10
        and     #$00FF
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        beq     @SyncFlatLarge
        lda     SpriteStreamFlatMode
        beq     @SyncLargeDone
        jsl     SpriteStreamExitFlatLargeLong
        bra     @SyncLargeDone
@SyncFlatLarge:
        lda     SpriteStreamFlatMode
        bne     @SyncLargeDone
        jsl     SpriteStreamEnterFlatLargeLong
@SyncLargeDone:
.endif
        pla
        plp
        rts

.if .defined(PLAYABLE_E1M1_DUE_REFILL_WAIT) && .defined(PLAYABLE_COORDINATE_YIELD_DP)
.assert PLAYABLE_E1M1_DUE_REFILL_WAIT .mod 256 = 0, error, "Due refill budget must be a multiple of the polling interval"
; The original X2 refill budgets are whole 256-poll batches. Once input
; becomes due, use the ordinary due budget if it is shorter than the time
; left. Keep the same STOP path, and never extend the original wait.
@PollRefillWhileIdle:
        tya
        xba
        and     #$00FF
        tay
@IdleBatch:
        lda     #256
@IdlePoll:
        ldx     FX3_R15
        bne     :+
        jmp     @CheckRequests
:
        dec
        bne     @IdlePoll
        dey
        beq     @IdleBudgetExpired
        lda     f:QC_INPUT_TICK
        cmp     f:quakec_last_tick
        beq     @IdleBatch
        cpy     #(PLAYABLE_E1M1_DUE_REFILL_WAIT / 256)
        bcc     @IdleBatch
.if PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID
        jmp     @Wait
.else
        jmp     @UseDueBudget
.endif
@IdleBudgetExpired:
        jmp     @Wait
.endif

.ifdef PLAYABLE_SWITCHED_LIGHTS
; Both the ordinary join and an in-service yield resume the active image.
SwitchedGridFillForScale:
        jsr     SwitchedGridFill
        ldx     active_render_scale
        cpx     #3
        bne     :+
        .assert F3_SwitchedGridResident-SwitchedGridResident = F3_SwitchedGridResume-SwitchedGridResume, lderror, "Switched-grid continuations need equal scale offsets"
        clc
        adc     #.loword(F3_SwitchedGridResume-SwitchedGridResume)
:       rts
.endif

.if .defined(PLAYABLE_WORLD_COORDINATE_STREAM) .and .defined(PLAYABLE_COORDINATE_COOP)
; Return the original resume address in A and C set after a checked fill.
SpriteStreamCoordinateResume:
        lda     f:WorldCoordinateStreamRequest
        cmp     #WORLD_COORDINATE_REQUEST_TAG
        bne     @NoRequest
        jsr     WorldCoordinateStreamFill
        lda     #.loword(WorldCoordinateStreamResume)
        sec
        rts
@NoRequest:
        clc
        rts
.endif
.endif

.ifdef PLAYABLE_SPRITE_STREAM
; Return the checked stopped alias continuation in A with carry set.
SpriteStreamResumeRequest:
.if RENDERER_TELEMETRY
        lda     render_coverage_mode
        bne     @NoRequest             ; Diagnostic jobs never sample QBA pixels.
.endif
        lda     f:SpriteStreamRequestBank
        beq     @NoRequest
        jsr     SpriteStreamFillRequest
        lda     f:SpriteStreamRequestResume
        cmp     #.loword(AliasSpriteStreamResume)
        beq     @Resume
        cmp     #.loword(F3_AliasSpriteStreamResume)
        beq     @Resume
        bra     SpriteStreamBadRequest
@Resume:
        sec
        rts
@NoRequest:
        clc
        rts
SpriteStreamBadRequest:
        jmp     SpriteStreamInvalidRequest

; A committed request names a raw offset in one virtual 32KiB QBA pixel bank.
; All descriptors remain immutable; only the selected exact sprite is loaded.
; No CPU facing/animation calculation and no conventional ROM fallback exist.
.ifdef PLAYABLE_SPRITE_WRAM_CACHE
.macro SPRITE_STREAM_COPY_CHECKED_BYTE bad_pair, absolute_store
        lda     z:$01                   ; Direct page is temporarily at $2000.
  .if absolute_store
        sta     a:SPRITE_STREAM_CACHE_OFFSET,x
  .else
        sta     f:GSU_DATA_BASE+SPRITE_STREAM_CACHE_OFFSET,x
  .endif
        ; With carry set, only a complementary byte gives zero and carry set.
        adc     z:$01
        bne     bad_pair
        inx
.endmacro
.endif
SpriteStreamFillRequest:
        RW_forced a16i16
        phb
        phk
        plb
        lda     f:SpriteStreamRequestReady
        bne     SpriteStreamBadRequest
        lda     f:SpriteStreamRequestBank
        sec
        sbc     #$0080
        beq     SpriteStreamBadRequest
        cmp     #SPRITE_STREAM_BANK_COUNT
        bcs     SpriteStreamBadRequest
        asl
        asl
        tax
        lda     f:SpriteStreamRequestBytes
        beq     SpriteStreamBadRequest
        cmp     #SPRITE_STREAM_CACHE_BYTES+1
        bcs     SpriteStreamBadRequest
        sta     SpriteStreamCopyBytes
        lda     f:SpriteStreamRequestAddress
        bmi     SpriteStreamBadRequest
        clc
        adc     SpriteStreamCopyBytes
        cmp     #$8001
        bcs     SpriteStreamBadRequest
        lda     f:SpriteStreamRequestAddress
        asl                             ; The archive stores byte/complement pairs.
        clc
        adc     SpriteStreamBankTable,x
        sta     playable_archive_seek
        lda     SpriteStreamBankTable+2,x
        adc     #0
        sta     playable_archive_seek+2
.ifdef PLAYABLE_SPRITE_WRAM_CACHE
        jsr     SpriteStreamRestoreWram
        bcc     :+
        jmp     @Upload
:
.endif
        RW_forced a8i16
        lda     playable_archive_busy
        beq     :+
        lda     #5
        jmp     PlayableArchiveFatal
:
        inc     playable_archive_busy
        jsr     PlayableEnsureArchive
        jsr     PlayableSeekArchive
        ldx     #0
.ifdef PLAYABLE_SPRITE_COPY_64
        phy
        phd
        pea     $2000
        pld
        cld
        RW_forced a16i16
        lda     a:SpriteStreamCopyBytes
        jsl     SpriteStreamCopyChecked64Long
        RW_forced a8i16
        bcs     @CopyDone
        pld
        ply
        lda     #3
        jmp     PlayableArchiveFatal
@CopyDone:
        pld
        ply
.elseif .defined(PLAYABLE_SPRITE_WRAM_CACHE)
        phy
        phd
        pea     $2000
        pld
        cld
        RW_forced a16i16
        lda     a:SpriteStreamCopyBytes
        lsr
        lsr
        lsr
        tay
        RW_forced a8i16
        beq     @Tail
        ; The grouped copy only accesses MSU-1 through DP and FX3 RAM
        ; through DBR. Restore DBR before reading the tail's WRAM limit.
        phb
        lda     #^GSU_DATA_BASE
        pha
        plb
        sec
@EightBytes:
        .repeat 8
        SPRITE_STREAM_COPY_CHECKED_BYTE @BadBulkPair, 1
        .endrepeat
        dey
        bne     @EightBytes
        plb
@Tail:
        cpx     a:SpriteStreamCopyBytes
        beq     @CopyDone
@TailByte:
        sec
        SPRITE_STREAM_COPY_CHECKED_BYTE @BadPair, 0
        cpx     a:SpriteStreamCopyBytes
        bne     @TailByte
        bra     @CopyDone
@BadBulkPair:
        plb
@BadPair:
        ; Keep the partially copied slot unavailable on a corrupt pair.
        pld
        lda     #3
        jmp     PlayableArchiveFatal
@CopyDone:
        pld
        ply
.else
        RW_forced a8i16
@Byte:
        lda     f:$002001
        ; GSU is halted and Ready remains zero until every pair validates.
        ; A corrupt pair aborts before the partial slot can be consumed.
        sta     f:$710000+SPRITE_STREAM_CACHE_OFFSET,x
        eor     f:$002001
        cmp     #$FF
        beq     :+
        lda     #3
        jmp     PlayableArchiveFatal
:
        inx
        cpx     SpriteStreamCopyBytes
        bne     @Byte
.endif
        stz     playable_archive_busy
        RW_forced a16i16
.ifdef PLAYABLE_SPRITE_WRAM_CACHE
        jsr     SpriteStreamRememberWram
@Upload:
.endif
        inc     SpriteStreamUploads
        lda     f:SpriteStreamRequestBytes
        sta     f:SpriteStreamCacheBytes
        ; Checked MSU and WRAM fills both start at the first colormap byte.
        ; A shorter subsequent sprite must not hide an earlier overwrite.
        cmp     SpriteStreamColormapDirty
        bcc     :+
        sta     SpriteStreamColormapDirty
:
        lda     f:SpriteStreamRequestAddress
        sta     f:SpriteStreamCacheAddress
        lda     f:SpriteStreamRequestBank
        sta     f:SpriteStreamCacheBank
        lda     #1
        sta     f:SpriteStreamRequestReady ; Reply commit after every pixel/key.
SpriteStreamFillComplete:
        plb
        rts

.ifdef PLAYABLE_SPRITE_WRAM_CACHE
.ifdef PLAYABLE_SPRITE_WRAM_RING
; The seek and size identify immutable checked bytes in the bound archive.
; Each 8-byte tag stores (len, seek_lo, seek_hi, offset). New writes
; occupy a contiguous prefix. A tag from the previous pass survives only
; when its first byte is still beyond that prefix. Older passes are retired.
SpriteStreamRestoreWram:
        RW_assume a16i16
.ifdef SPRITE_WRAM_ADMISSION_BYTES
        lda     SpriteStreamCopyBytes
  .ifdef PLAYABLE_WORLD_STREAM_PREFETCH
        cmp     #SPRITE_WRAM_PREFETCH_BYTES+1
  .else
        cmp     #SPRITE_WRAM_ADMISSION_BYTES+1
  .endif
        bcs     @Miss
.endif
        ldy     SpriteStreamWramCount
        beq     @Miss
        ldx     SpriteStreamWramNext
@Find:
        cpx     #0
        bne     :+
        ldx     #SPRITE_WRAM_TAG_SLOTS*8
:       cpx     #32
        bcc     @One
        ; Filter consecutive tags by seek. Y still includes this entry
        ; when a low-word match reaches the full key and overlap checks.
        lda     playable_archive_seek
        cmp     f:SpriteStreamWramTags-6,x
        beq     @First
        dey
        beq     @Miss
        cmp     f:SpriteStreamWramTags-14,x
        beq     @Second
        dey
        beq     @Miss
        cmp     f:SpriteStreamWramTags-22,x
        beq     @Third
        dey
        beq     @Miss
        txa
        sec
        sbc     #32
        bra     @Single
@One:
        txa
        sec
        sbc     #8
@Single:
        tax
        lda     playable_archive_seek
        cmp     f:SpriteStreamWramTags+2,x
        beq     @Check
@Next:
        dey
        bne     @Find
@Miss:
        clc
        rts
@Third:
        txa
        sec
        sbc     #24
        bra     @Found
@Second:
        txa
        sec
        sbc     #16
        bra     @Found
@First:
        txa
        sec
        sbc     #8
@Found:
        tax
@Check:
        lda     f:SpriteStreamWramTags+4,x
        cmp     playable_archive_seek+2
        bne     @Next
        lda     f:SpriteStreamWramTags,x
        cmp     SpriteStreamCopyBytes
        bne     @Next
@Match:
        lda     f:SpriteStreamWramTags+6,x
        dey
        cpy     SpriteStreamWramPrior
        bcs     @Hit
        cmp     SpriteStreamWramWriteOff
        bcc     @Miss                   ; Any older copy is stale too.
@Hit:
        clc
        adc     #.loword(SpriteStreamWramData)
        tax
        lda     SpriteStreamCopyBytes
        ldy     #SPRITE_STREAM_CACHE_OFFSET
        sec
.ifdef PLAYABLE_SPRITE_WRAM_BANK7F
        jsr     WorldCopyCheckedCache
.else
        jsr     PlayableCopyCheckedCache7e
.endif
        inc     SpriteStreamWramHits
        sec
        rts

SpriteStreamRememberWram:
        RW_assume a16i16
.ifdef SPRITE_WRAM_ADMISSION_BYTES
        lda     SpriteStreamCopyBytes
        cmp     #SPRITE_WRAM_ADMISSION_BYTES+1
        bcc     :+
        rts
:
.endif
        lda     SpriteStreamWramWriteOff
        clc
        adc     SpriteStreamCopyBytes
.ifdef PLAYABLE_SPRITE_FLAT_LIGHTMAP_EXPAND
        cmp     SpriteStreamWramLimit
.else
        cmp     #SPRITE_WRAM_BYTES+1
.endif
        bcc     @Fits
.ifdef SPRITE_RESULTS_SLOTS
        lda     f:intermission_phase
        cmp     #2
        lda     #0
        bcc     :+
        lda     #SPRITE_RESULTS_BYTES
:
.else
        lda     #0
.endif
        tay
        clc
        adc     SpriteStreamCopyBytes
.ifdef PLAYABLE_SPRITE_FLAT_LIGHTMAP_EXPAND
        cmp     SpriteStreamWramLimit
.else
        cmp     #SPRITE_WRAM_BYTES+1
.endif
        bcc     @Wrap
        rts                             ; The results panel may leave too little room.
@Wrap:
        sty     SpriteStreamWramWriteOff
        pha
        lda     SpriteStreamWramCount
        sec
        sbc     SpriteStreamWramPrior
        sta     SpriteStreamWramCount
        sta     SpriteStreamWramPrior
        pla
@Fits:
        pha                             ; New write cursor after the checked copy.
        lda     SpriteStreamWramWriteOff
        clc
        adc     #.loword(SpriteStreamWramData)
        tax
        lda     SpriteStreamCopyBytes
        ldy     #SPRITE_STREAM_CACHE_OFFSET
        clc
.ifdef PLAYABLE_SPRITE_WRAM_BANK7F
        jsr     WorldCopyCheckedCache
.else
        jsr     PlayableCopyCheckedCache7e
.endif
        lda     SpriteStreamWramCount
        cmp     #SPRITE_WRAM_TAG_SLOTS
        bcs     @Replace
        inc     SpriteStreamWramCount
        bra     @Advance
@Replace:
        lda     SpriteStreamWramPrior
        beq     @Advance
        dec     SpriteStreamWramPrior
@Advance:
        ldx     SpriteStreamWramNext
        txa
        clc
        adc     #8
        cmp     #SPRITE_WRAM_TAG_SLOTS*8
        bcc     :+
        lda     #0
:
        sta     SpriteStreamWramNext
        lda     playable_archive_seek
        sta     f:SpriteStreamWramTags+2,x
        lda     playable_archive_seek+2
        sta     f:SpriteStreamWramTags+4,x
        lda     SpriteStreamWramWriteOff
        sta     f:SpriteStreamWramTags+6,x
        lda     SpriteStreamCopyBytes
        sta     f:SpriteStreamWramTags,x
        pla
        sta     SpriteStreamWramWriteOff
@Done:
        rts
.else
; Fixed-slot FIFO sprite WRAM cache (used on E1M1 where hot sprites <= $0300).
SpriteStreamRestoreWram:
        RW_assume a16i16
        lda     SpriteStreamCopyBytes
        cmp     #SPRITE_WRAM_SLOT_BYTES+1
.ifdef PLAYABLE_SPRITE_FLAT_LARGE_CACHE
        bcs     @TryFlatLarge
.else
        bcs     @Miss
.endif
        ldx     #0
        .assert SPRITE_WRAM_SLOTS .mod 3 = 0, error, "Incomplete sprite tag group"
@Find:
        lda     playable_archive_seek
        cmp     SpriteStreamWramTags+2,x
        beq     @Check
        cmp     SpriteStreamWramTags+10,x
        beq     @Second
        cmp     SpriteStreamWramTags+18,x
        beq     @Third
        txa
        clc
        adc     #24
        tax
        cpx     #SPRITE_WRAM_SLOTS*8
        bcc     @Find
        bra     @Miss
@Third:
        txa
        clc
        adc     #8
        tax
@Second:
        txa
        clc
        adc     #8
        tax
@Check:
        lda     SpriteStreamWramTags+4,x
        cmp     playable_archive_seek+2
        bne     @Next
        lda     SpriteStreamWramTags,x
        cmp     SpriteStreamCopyBytes
        beq     @Hit
@Next:
        ; A partial match can fall anywhere in the group. Continue
        ; one tag at a time to the exact end of the fixed table.
        txa
        clc
        adc     #8
        tax
        cpx     #SPRITE_WRAM_SLOTS*8
        bcs     @Miss
        lda     playable_archive_seek
        cmp     SpriteStreamWramTags+2,x
        beq     @Check
        bra     @Next
@Miss:
        clc
        rts
@Hit:
        jsr     SpriteStreamWramAddress
        lda     SpriteStreamCopyBytes
        ldy     #SPRITE_STREAM_CACHE_OFFSET
        sec
        jsr     PlayableCopyCheckedCache7e
        inc     SpriteStreamWramHits
        sec
        rts
.ifdef PLAYABLE_SPRITE_FLAT_LARGE_CACHE
@TryFlatLarge:
        lda     SpriteStreamFlatMode
        beq     @Miss
  .ifdef RESIDENT_SNAPSHOT_BORROW_E1M1
        lda     f:resident_world_snapshot_held
        bne     @Miss
  .endif
        ldx     #0
@FindLarge:
        lda     f:SpriteStreamLargeTags,x
        cmp     SpriteStreamCopyBytes
        bne     @NextLarge
        lda     f:SpriteStreamLargeTags+2,x
        cmp     playable_archive_seek
        bne     @NextLarge
        lda     f:SpriteStreamLargeTags+4,x
        cmp     playable_archive_seek+2
        beq     @HitLarge
@NextLarge:
        txa
        clc
        adc     #8
        tax
        cpx     #SPRITE_LARGE_SLOTS*8
        bcc     @FindLarge
        clc
        rts
@HitLarge:
        jsr     SpriteStreamLargeAddress
        lda     SpriteStreamCopyBytes
        ldy     #SPRITE_STREAM_CACHE_OFFSET
        sec
        jsr     PlayableCopyCheckedCache7e
        inc     SpriteStreamWramHits
        sec
        rts
.endif

SpriteStreamRememberWram:
        lda     SpriteStreamCopyBytes
        cmp     #SPRITE_WRAM_SLOT_BYTES+1
.ifdef PLAYABLE_SPRITE_FLAT_LARGE_CACHE
        bcs     @RememberLarge
.else
        bcs     @Done
.endif
        ldx     SpriteStreamWramNext
        jsr     SpriteStreamWramAddress
        lda     SpriteStreamCopyBytes
        ldy     #SPRITE_STREAM_CACHE_OFFSET
        clc
        jsr     PlayableCopyCheckedCache7e
        ldx     SpriteStreamWramNext
        lda     playable_archive_seek
        sta     SpriteStreamWramTags+2,x
        lda     playable_archive_seek+2
        sta     SpriteStreamWramTags+4,x
        lda     SpriteStreamCopyBytes
        sta     SpriteStreamWramTags,x
        txa
        clc
        adc     #8
        cmp     #SPRITE_WRAM_SLOTS*8
        bcc     :+
        lda     #0
.ifdef RESIDENT_SNAPSHOT_BORROW_E1M1
        ldx     resident_world_snapshot_held
        beq     :+
        ldx     active_render_scale
        cpx     #3
        beq     :+
        lda     #RESIDENT_E1M1_BORROW_SPRITE_SLOTS*8
.endif
:
        sta     SpriteStreamWramNext
@Done:
        rts
.ifdef PLAYABLE_SPRITE_FLAT_LARGE_CACHE
@RememberLarge:
        lda     SpriteStreamFlatMode
        beq     @Done
  .ifdef RESIDENT_SNAPSHOT_BORROW_E1M1
        lda     f:resident_world_snapshot_held
        bne     @Done
  .endif
        ldx     SpriteStreamLargeNext
        jsr     SpriteStreamLargeAddress
        lda     SpriteStreamCopyBytes
        ldy     #SPRITE_STREAM_CACHE_OFFSET
        clc
        jsr     PlayableCopyCheckedCache7e
        ldx     SpriteStreamLargeNext
        lda     playable_archive_seek
        sta     f:SpriteStreamLargeTags+2,x
        lda     playable_archive_seek+2
        sta     f:SpriteStreamLargeTags+4,x
        lda     SpriteStreamCopyBytes
        sta     f:SpriteStreamLargeTags,x
        txa
        clc
        adc     #8
        cmp     #SPRITE_LARGE_SLOTS*8
        bcc     :+
        lda     #0
:
        sta     SpriteStreamLargeNext
        rts

SpriteStreamLargeAddress:
        .assert SPRITE_LARGE_SLOT_BYTES = 8 * 3 * 64, error, "Large sprite slot stride changed"
        phx
        txa
        asl
        adc     1,s
        .repeat 6
        asl
        .endrepeat
        adc     #.loword(WorldCoordinateCacheData)
        tax
        pla
        rts
.endif

SpriteStreamWramAddress:
        .assert SPRITE_WRAM_SLOTS * SPRITE_WRAM_SLOT_BYTES <= $8000, error, "Sprite raster offset carries"
        .assert SPRITE_WRAM_SLOT_BYTES = 8 * 3 * 32, error, "Sprite raster stride changed"
        phx
        txa
        asl
        adc     1,s
        .repeat 5
        asl
        .endrepeat
        adc     #.loword(SpriteStreamWramData)
        tax
        pla
        rts
.endif
.endif

SpriteStreamInvalidRequest:
        RW_forced a8i16
        lda     #8                      ; Bad virtual key/bounds/resume/reply.
        jmp     PlayableArchiveFatal

.ifdef PLAYABLE_SPRITE_COPY_64
.pushseg
.segment "BSP_CPU_WALK_RUN"
.macro SPRITE_STREAM_COPY_CHECKED_OFF off, bad_pair
        lda     z:$01
        sta     a:SPRITE_STREAM_CACHE_OFFSET+off,x
        adc     z:$01
        bne     bad_pair
.endmacro

; Entry: a16i16, D=$2000, X=0, A=byte_count (1..$0E00).
; Returns: a8i16, C=1 on success, C=0 on corrupt MSU-1 pair.
SpriteStreamCopyChecked64Long:
        RW_assume a16i16
        phb
        pha                             ; 1,s = total byte count
        .repeat 6
        lsr
        .endrepeat
        tay
        RW      a8
        lda     #^GSU_DATA_BASE
        pha
        plb
        cpy     #0
        bne     @Loop64
        jmp     @Check8
@Bad0:
        jmp     @Bad
@Loop64:
        sec
        .repeat 13, I
        SPRITE_STREAM_COPY_CHECKED_OFF I, @Bad0
        .endrepeat
        .repeat 13, I
        SPRITE_STREAM_COPY_CHECKED_OFF (13 + I), @Bad1
        .endrepeat
        bra     @Chunk2
@Bad1:
        jmp     @Bad
@Chunk2:
        .repeat 13, I
        SPRITE_STREAM_COPY_CHECKED_OFF (26 + I), @Bad1
        .endrepeat
        .repeat 13, I
        SPRITE_STREAM_COPY_CHECKED_OFF (39 + I), @Bad2
        .endrepeat
        bra     @Chunk4
@Bad2:
        jmp     @Bad
@Chunk4:
        .repeat 12, I
        SPRITE_STREAM_COPY_CHECKED_OFF (52 + I), @Bad2
        .endrepeat
        ; C=1 is guaranteed by the complementary MSU-1 pair check; adc #63 adds 64.
        RW      a16
        txa
        adc     #63
        tax
        RW      a8
        dey
        beq     @Check8
        jmp     @Loop64
@Check8:
        RW      a16
        lda     1,s
        and     #$0038
        lsr
        lsr
        lsr
        tay
        RW      a8
        beq     @Check1
@Loop8:
        sec
        .repeat 8, I
        SPRITE_STREAM_COPY_CHECKED_OFF I, @Bad
        .endrepeat
        RW      a16
        txa
        adc     #7
        tax
        RW      a8
        dey
        bne     @Loop8
@Check1:
        RW      a16
        lda     1,s
        and     #$0007
        tay
        RW      a8
        beq     @Ok
        sec
@Tail1:
        lda     z:$01
        sta     a:SPRITE_STREAM_CACHE_OFFSET,x
        adc     z:$01
        bne     @Bad
        inx
        dey
        bne     @Tail1
@Ok:
        RW      a16
        pla
        RW      a8
        plb
        sec
        rtl
@Bad:
        RW      a16
        pla
        RW      a8
        plb
        clc
        rtl

  .ifdef PLAYABLE_SPRITE_FLAT_LIGHTMAP_EXPAND
; Leaving Flat mode on E1M2: invalidate expanded sprite ring tags and reset
; WorldLightmapCacheIndex + region heads so Full mode starts cleanly in $7F.
SpriteStreamExitFlatLightmapLong:
        RW_assume a16i16
        phx
        phy
        phb
        stz     SpriteStreamFlatMode
        stz     SpriteStreamWramCount
        stz     SpriteStreamWramPrior
        stz     SpriteStreamWramNext
        stz     SpriteStreamWramWriteOff
.ifdef SPRITE_RESULTS_SLOTS
        lda     f:intermission_phase
        cmp     #2
        bcc     :+
        lda     #SPRITE_RESULTS_BYTES
        sta     SpriteStreamWramWriteOff
:
.endif
        lda     #0
        sta     f:WorldLightmapCacheIndex
        lda     #WORLD_LIGHTMAP_INDEX_BYTES - 2
        ldx     #.loword(WorldLightmapCacheIndex)
        ldy     #.loword(WorldLightmapCacheIndex) + 1
        mvn     #$7E, #$7E
        stz     WorldLightmapCacheUsed
        stz     WorldLightmapActiveRegion
        ldx     #WORLD_LIGHTMAP_REGION_COUNT * 2 - 2
@ZeroRegions:
        stz     WorldLightmapRegionHead,x
        dex
        dex
        bpl     @ZeroRegions
        plb
        ply
        plx
        rtl
  .endif

  .ifdef PLAYABLE_SPRITE_FLAT_LARGE_CACHE
; Entering Flat mode on E1M1: clear the 5 large-sprite tags in bank $7E
; (backed by idle WorldCoordinateCacheTags/Data).
SpriteStreamEnterFlatLargeLong:
        RW_assume a16i16
        phx
        lda     #1
        sta     SpriteStreamFlatMode
        stz     SpriteStreamLargeNext
        lda     #0
        ldx     #SPRITE_LARGE_SLOTS * 8 - 2
@ZeroTags:
        sta     f:SpriteStreamLargeTags,x
        dex
        dex
        bpl     @ZeroTags
        plx
        rtl

; Leaving Flat mode on E1M1: clear WorldCoordinateCacheTags in bank $7E so
; Full mode starts with an empty coordinate cache.
SpriteStreamExitFlatLargeLong:
        RW_assume a16i16
        phx
        phy
        phb
        stz     SpriteStreamFlatMode
        lda     #0
        sta     f:WorldCoordinateCacheTags
        lda     #WORLD_COORDINATE_CACHE_SLOTS * 4 - 2
        ldx     #.loword(WorldCoordinateCacheTags)
        ldy     #.loword(WorldCoordinateCacheTags) + 1
        mvn     #$7E, #$7E
        plb
        ply
        plx
        rtl
  .endif
.popseg
.endif
.endif
