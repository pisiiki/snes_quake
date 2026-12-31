; Only intermission owns a second render. The ordinary page is already in
; the unpublished producer slot. No new StageCommand or input sample is needed.
.import PanelPacketY, PanelAliasY, PanelShadeY
.if RENDERER_TELEMETRY
.import PanelConvexY
.endif
.ifdef PLAYABLE_E1M1_SHADED_PROJECTOR
  .if BSP_RENDER_SCALE = 2
.import PanelScreenY:absolute, PanelZeroY:absolute
  .else
.import PanelScreenY, PanelZeroY
  .endif
.endif
.if BSP_RENDER_SCALE = 2
PANEL_SHIFT = 16
PANEL_COPY_BYTES = $400
.else
PANEL_SHIFT = 8
PANEL_COPY_BYTES = BSP_X3_SPARSE_ROW_BYTES
.endif
PANEL_LAST_ROW = BSP_VIEW_STAGE_BYTES - $400
PANEL_SOURCE = GSU_OUTPUT + PANEL_LAST_ROW - (PANEL_SHIFT / 8) * $400

PanelRunSelector:
        jsr     RenderRunSelector
        rtl

.pushseg
.segment "BSP_CPU_PANEL"
PANEL_CENTER = 112 / BSP_RENDER_SCALE

; On entry a pending gameplay frame can already have been painted with
; the shorter viewport. Repaint that pose once before copying its rows.
PanelCenterWorld:
        RW_assume a16i16
        lda     f:PanelPacketY
        and     #$FF
        cmp     #PANEL_CENTER
        beq     @Done
        lda     #PANEL_CENTER
        jsr     .loword(PANEL_ENTRY(PanelPaint))
@Done:  rtl

PanelPaint:
        RW_assume a16i16
        jsr     .loword(PANEL_ENTRY(PanelSetProjection))
        lda     render_counter
        pha
        jsl     PanelRunSelector
        RW_forced a16i16
        FX3_JOB_JOIN
        pla
        sta     render_counter
        rts

PanelRenderTail:
        RW_assume a16i16
        RW      a8
        lda     RDNMI
        VBL_on
        cli
        RW      a16
        lda     #PANEL_CENTER-PANEL_SHIFT
        jsr     .loword(PANEL_ENTRY(PanelPaint))
        lda     stage_frame_required
        beq     @Restore
        jsr     .loword(PANEL_ENTRY(PanelCopyRows))
@Restore:
        ; The next panel frame starts at the same centered upper projection.
        lda     #PANEL_CENTER
        jsr     .loword(PANEL_ENTRY(PanelSetProjection))
        RW      a8
        sei
        VBL_off
        RW      a16
        ; A menu or map request can interrupt either pass. Only publish
        ; after restoring the upper projection, with NMI masked again.
        lda     stage_frame_required
        beq     @Discard
        lda     demo_schedule_revision
        eor     staging_demo_epoch
        ora     runtime_menu_open
        ora     f:playable_switch_pending
        bne     @Discard
        lda     #$80
        sta     temporal_stage_metadata_only
        clc
        rtl
@Discard:
        sec
        rtl

; The active linked RAM image owns all projection immediates except the
; ROM sky compositor. Change only the center, leaving focal length intact.
PanelSetProjection:
        RW_assume a16i16
        RW      a8
        sta     f:PanelPacketY
        sta     f:PanelAliasY
        RW      a16
        and     #$FF
        pha
.if BSP_RENDER_SCALE = 3
        asl
        clc
        adc     1,s
.endif
        sta     f:GSU_DATA_BASE+WEAPON_BOB_DELTAS
        pla
        .repeat 7
        asl
        .endrepeat
        sta     f:PanelShadeY
.if RENDERER_TELEMETRY
        sta     f:PanelConvexY
.endif
.ifdef PLAYABLE_E1M1_SHADED_PROJECTOR
  .if BSP_RENDER_SCALE = 2
        ldx     flat_monotone_resident
        beq     :+
        sta     f:GSU_OUTPUT+PanelScreenY
        sta     f:GSU_OUTPUT+PanelZeroY
:
  .else
        sta     f:PanelScreenY
        sta     f:PanelZeroY
  .endif
.endif
        ; A pose revision alone cannot distinguish the two projections.
        stz     active_packet_guard_status
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_TELEMETRY_PACKET_REVISION
.ifdef PLAYABLE_PACKET_VIEW_REUSE
        sta     f:GSU_DATA_BASE+GSU_PACKET_VIEW_CACHE_VALID_OFFSET
        sta     f:GSU_DATA_BASE+GSU_BRUSH_MERGE_CACHE_COUNT
.endif
.ifdef PLAYABLE_PACKET_SCREEN_REUSE
        sta     f:GSU_DATA_BASE+GSU_PACKET_SCREEN_READY
.endif
.if .defined(PLAYABLE_RESIDENT_WORLD) && ((BSP_RENDER_SCALE = 2) || .defined(PLAYABLE_RESIDENT_WORLD_X3))
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
.endif
        sta     f:GSU_DATA_BASE+GSU_SKY_PRESENT_OFFSET
        sta     f:GSU_DATA_BASE+GSU_BRUSH_RASTER_RETURN_OFFSET
        RW      a8
        lda     #$70
        sta     FX3_PBR
        RW      a16
        rts

; Merge only the previously invisible planar rows. X2 uses odd rows of
; each bitplane pair. X3 uses (3*y)&7 and retains logical row 66 through
; physical line 200. The next tile row is contiguous in both layouts.
; Process two complete eight-word mask periods per loop at either scale.
PANEL_COPY_STRIDE = 32
.assert (PANEL_COPY_BYTES .mod PANEL_COPY_STRIDE) = 0, error, "Partial intermission mask block"
PanelCopyRows:
        RW_assume a16i16
        phb
        ldy     #.loword(PANEL_TAIL)
        ldx     #.loword(StagedFrame0)+PANEL_LAST_ROW
        lda     producer_slot
        beq     :+
        ldy     #.loword(PANEL_TAIL)+$400
        ldx     #.loword(StagedFrame1)+PANEL_LAST_ROW
:       phy
        txy
        pea     $7E7E
        plb
        plb
        ldx     #0
@Pair:
        .repeat PANEL_COPY_STRIDE / 2,I
          .if ((BSP_RENDER_SCALE = 2) && (I & 1)) || ((BSP_RENDER_SCALE = 3) && (((3*I) & 7) >= 3))
        lda     f:PANEL_SOURCE+2*I,x
        sta     a:2*I,y
          .endif
        .endrepeat
        tya
        clc
        adc     #PANEL_COPY_STRIDE
        tay
        txa
        clc
        adc     #PANEL_COPY_STRIDE
        tax
        cpx     #PANEL_COPY_BYTES
        bcc     @Pair
        ply
        ldx     #.loword(PANEL_SOURCE)+$400
        lda     #PANEL_COPY_BYTES-1
        mvn     #^GSU_OUTPUT, #^PANEL_TAIL
        plb
        rts
.popseg
