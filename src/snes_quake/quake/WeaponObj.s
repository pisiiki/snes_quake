; Pose CHR is uploaded into the inactive OBJ allocation beside the world
; chunks. OAM is published with the final world page.
.segment "ZEROPAGE"
weapon_obj_pointer: .res 3
weapon_obj_bob_groups: .res 2
weapon_obj_bob_shift: .res 2

.segment "LORAM"
weapon_obj_resident: .res 2
weapon_obj_alternate: .res 2
weapon_obj_oam_word: .res 2
weapon_obj_page: .res 2
weapon_obj_frozen: .res 2
weapon_obj_masked: .res 2
weapon_obj_menu_pending: .res 2
weapon_obj_presented_mask: .res 2
weapon_obj_slot_mask: .res 4
weapon_obj_short_upload: .res 2
.if .defined(PLAYABLE_MAP_ID) && .defined(BSP_X3_SPARSE_ROW_BYTES)
weapon_obj_fourth_bytes: .res 2
.endif
weapon_obj_menu_shadow_dirty: .res 1
weapon_obj_tint_effect: .res 1
weapon_obj_palette_key: .res 1
weapon_obj_shifted_oam: .res 1
WEAPON_OBJ_DAMAGE_TINT = 4
WEAPON_OBJ_SHOT_TINT = 8
WEAPON_OBJ_QUAD_TINT = 12
WEAPON_OBJ_SUIT_TINT = 16

; While the weapon owns OAM, menu building is inactive. Opening the menu
; rebuilds its shadow before reusing it.
WeaponObjOam = RuntimeMenuOAM

.segment "RODATA"
.include "Data/QuakeBSPWeaponObj.i"
.assert WEAPON_OBJ_CHUNKS = BSP_TEXTURE_UPLOAD_CHUNKS, error, "World and OBJ upload chunk counts differ"
WeaponObjChunkOffsets:
.repeat WEAPON_OBJ_CHUNKS, i
        .word i*WEAPON_OBJ_CHR_DESC+4
.endrepeat

.segment "CODE"

; The E1M1 CPU prefix is full. Place the boot-only initializer in its
; existing CPU ROM reserve; neither steady-state path calls this helper.
.ifdef QC_E1M1_HINTS
.pushseg
.segment "BSP_CPU_PICKUP_PALETTE"
.endif
WeaponObjBoot:
        RW_assume a8i16
        RW      a16
        stz     weapon_obj_resident
        stz     weapon_obj_alternate
        stz     weapon_obj_oam_word
        stz     weapon_obj_page
        stz     weapon_obj_masked
        stz     weapon_obj_frozen
        stz     weapon_obj_menu_pending
        stz     weapon_obj_presented_mask
        stz     weapon_obj_slot_mask
        stz     weapon_obj_slot_mask+2
        stz     weapon_obj_short_upload
        lda     #0
        sta     f:GSU_DATA_BASE+WEAPON_OBJ_CORE_FLAG
        RW      a8
        stz     weapon_obj_menu_shadow_dirty
        stz     weapon_obj_tint_effect
        lda     upload_palette_mode
        sta     weapon_obj_palette_key
.ifdef QC_E1M1_HINTS
        rtl
.popseg
.else
        rts
.endif

WeaponObjBootPresent:
        RW_assume a8i16
        jsr     PlayableEnsureArchive
        RW      a16
        lda     staging_weapon_frame
        beq     @Done
        sta     presented_weapon_frame
        stz     upload_slot
        ldx     #$1801
        stx     DMAP7
        RW      a8
        lda     #$80
        sta     VMAINC
        RW      a16
        ldx     #0
@Chunk:
        stx     upload_chunk
        phx
        RW      a8
        jsr     WeaponObjUploadChunk
        RW      a16
        plx
        inx
        cpx     #WEAPON_OBJ_CHUNKS
        bne     @Chunk
        stz     upload_chunk
        jsr     WeaponObjPresent
@Done:
        RW      a8
        rts

; Freeze the weapon class for the frame while allowing the late shotgun
; sample to choose the flash and bob. A switch becomes visible next frame.
WeaponObjPrepareWorld:
        RW_assume a16i16
        stz     weapon_obj_frozen
.if !.defined(QC_HUB_WARNING_COUNT) .or .defined(QC_HINT_REPEAT_Q6)
.ifdef PLAYABLE_MAP_ID
  .ifdef PANEL_CHR_SEEK
        lda     f:intermission_phase
        cmp     #2
        beq     @Publish
  .endif
        lda     render_death_view
        bne     @Publish
.endif
        lda     weapon_obj_menu_pending
        bne     @Publish
        lda     render_camera+10
        and     #$00ff
        sec
        sbc     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        cmp     #2
        bcs     @Publish
.if RENDERER_TELEMETRY
        lda     render_coverage_mode
        bne     @Publish
.endif
        lda     f:axe_selected
        bne     @Publish
.if .defined(QC_NAIL_COUNT) || .defined(QC_CAMPAIGN_ITEMS)
        lda     f:ShotgunPlayer+QC_FIELD_WEAPON
        cmp     #64
        bne     @Publish
.endif
        inc     weapon_obj_frozen
.endif
@Publish:
        lda     weapon_obj_frozen
        sta     f:GSU_DATA_BASE+WEAPON_OBJ_CORE_FLAG
WeaponObjMaskReady:
        bne     @Armed
        lda     weapon_obj_masked
        beq     @Done
        ; Unwritten world pixels persist in FX3 RAM. Clear the old image
        ; once when the conservative shotgun rectangle is exposed.
.if .defined(PLAYABLE_MAP_ID) && BSP_QUAKEC_GAMEPLAY && (BSP_RENDER_SCALE = 2)
        inc     gsu_clear_output_pending
.else
  .if .defined(PLAYABLE_RESIDENT_WORLD) && (BSP_RENDER_SCALE = 2)
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
  .endif
        RW      a8
        lda     #0
        sta     f:GSU_OUTPUT
        BSP_STATIC_COPY GSU_OUTPUT+1, GSU_OUTPUT, BSP_VIEW_STAGE_BYTES-1
        RW      a16
.endif
@Done:
        stz     weapon_obj_masked
        rts
@Armed:
        sta     weapon_obj_masked
        rts

.if .defined(PLAYABLE_MAP_ID) && BSP_QUAKEC_GAMEPLAY && (BSP_RENDER_SCALE = 2)
ArmGsuClearOutputX2:
        RW_assume a8i16
        lda     gsu_clear_output_pending
        beq     @Done
        stz     gsu_clear_output_pending
        stx     FX3_R9
        ldx     #.loword(ClearFreshX2World)
@Done:
        rts
QuakeCX3PickupClearNeeded:
        RW_assume a16i16
        .assert RUNTIME_MENU_TECHNIQUE_FACE_COLORS = 3, error, "Flat technique changed"
        .assert BSP_TECHNIQUE_TEXTURED_LIGHTMAP = 4, error, "Full technique changed"
        lda     render_camera+10
        and     #$00FF
        dec
        dec
        dec
        cmp     #2
        rts
MarkGsuClearOutputPending:
        RW_assume a16i16
        inc     gsu_clear_output_pending
        rts
.endif

; Read the pose asset base for the requested inactive or resident allocation.
; A16: one-based pose. Y16: byte offset of the page pointer within its pair.
WeaponObjSelect:
        RW_assume a16i16
        dec
        sta     weapon_obj_pointer
        asl
        clc
        adc     weapon_obj_pointer
        asl                     ; six address bytes per pose
        sty     weapon_obj_pointer
        clc
        adc     weapon_obj_pointer
        tax
        lda     f:WeaponObjPoseAddresses,x
        sta     weapon_obj_pointer
        lda     f:WeaponObjPoseAddresses+2,x
        RW      a8
        sta     weapon_obj_pointer+2
        RW      a16
        rts

; A8 on both entry and exit. The world transfer just used channel 7.
WeaponObjUploadChunk:
        RW_assume a8i16
        RW      a16
        lda     upload_slot
        asl
        tax
        lda     slot_weapon_frame,x
        and     #$00ff
        beq     @Done
        cmp     weapon_obj_resident
        beq     @Done
        cmp     weapon_obj_alternate
        beq     @Done
        ldy     #0
        ldx     weapon_obj_page
        bne     :+
        ldy     #WEAPON_OBJ_POINTER_BYTES
:
        jsr     WeaponObjSelect
.if .defined(PLAYABLE_MAP_ID) && .defined(BSP_X3_SPARSE_ROW_BYTES)
        ; The inactive placement is fixed for the duration of this upload.
        ldy     #3*WEAPON_OBJ_CHR_DESC+4
        lda     [weapon_obj_pointer],y
        sta     weapon_obj_fourth_bytes
.endif
        lda     upload_chunk
        and     #$00ff
        asl
        tax
        lda     f:WeaponObjChunkOffsets,x
        tay
        lda     [weapon_obj_pointer],y
        beq     @Done
        sta     DAS7L
        dey
        dey
        dey
        dey
        lda     [weapon_obj_pointer],y
        lsr
        sta     VMADDL
        iny
        iny
        lda     [weapon_obj_pointer],y
        asl                             ; Word offset -> 17-bit byte offset; C = bit 16.
        ldx     #.hiword(WEAPON_OBJ_CHR_SEEK)
        bcc     :+
        inx
:       clc
        adc     #.loword(WEAPON_OBJ_CHR_SEEK)
        sta     f:$002000
        txa
        adc     #0
        sta     f:$002002
        lda     #$2001                 ; Fixed A-bus source, paired VRAM ports.
        sta     A1T7L
        RW      a8
        stz     A1B7
        lda     #$09
        sta     DMAP7
        jsr     PlayableWaitArchiveReady
        lda     #$80
        sta     MDMAEN
        rts
@Done:
        RW_assume a16i16
        RW      a8
        rts

WeaponObjPresent:
        RW_assume a16i16
        lda     presented_weapon_frame
        bne     :+
@NoWeapon:
        jmp     WeaponObjHide
:
        and     #$00ff
        cmp     weapon_obj_resident
        beq     @Resident
        tax
        lda     weapon_obj_resident
        sta     weapon_obj_alternate
        stx     weapon_obj_resident
        lda     weapon_obj_page
        eor     #1
        sta     weapon_obj_page
@Resident:
        lda     presented_weapon_frame
        cmp     weapon_obj_oam_word
        bne     :+
@Return:
        rts
:
        sta     weapon_obj_oam_word
        ldy     #0
        lda     weapon_obj_page
        beq     :+
        ldy     #WEAPON_OBJ_POINTER_BYTES
:
        lda     weapon_obj_resident
        jsr     WeaponObjSelect
        ldx     #0
        stx     OAMADDL
        ldx     #$0400
        stx     DMAP7
        lda     weapon_obj_pointer
        clc
        adc     #WEAPON_OBJ_CHUNKS*WEAPON_OBJ_CHR_DESC
        sta     weapon_obj_pointer
        lda     [weapon_obj_pointer]
        sta     weapon_obj_bob_groups
        inc     weapon_obj_pointer
        inc     weapon_obj_pointer
        lda     weapon_obj_bob_groups
        beq     @Empty
        lda     weapon_obj_oam_word
        and     #$ff00
        ; A shifted menu restore still owns this VBlank, even on direct DMA.
        xba
        RW      a8
        sta     weapon_obj_shifted_oam
        RW      a16
        xba
        ldx     weapon_obj_resident
.ifdef BSP_WEAPON_SSG_IDLE
        cpx     #BSP_WEAPON_SSG_IDLE
        beq     @Idle
.endif
        dex
        bne     @OtherPose
@Idle:
        ; Both idle shotguns have seven OAM images at a 256-byte stride. Bias
        ; the signed bob into [0,6] without changing the resident CHR ID.
        .assert BSP_WEAPON_BOB_LIMIT = 3, error, "Idle OBJ image count"
        clc
        adc     #$0300
        clc
        adc     weapon_obj_pointer
        sta     weapon_obj_pointer
        bra     @Unshifted
@OtherPose:
        cmp     #0
        bne     @Bobbing
@Unshifted:
        lda     weapon_obj_pointer
        sta     A1T7L
        lda     weapon_obj_bob_groups
        .repeat 5
        asl
        .endrepeat
        tax
        stx     DAS7L
        clc
        adc     weapon_obj_pointer
        tay
        jsr     WeaponObjDmaRom
        jmp     @PadAndHigh
@Empty:
        ldx     #0
        ldy     weapon_obj_pointer
        jmp     @PadAndHigh
@Bobbing:
        RW_forced a16i16
        asl
        bpl     :+
        dec                             ; Seed negative additions with carry set.
:       sta     weapon_obj_bob_shift
        ; Build low OAM backwards with word pushes. At boot or inside NMI
        ; no interrupt may use S here. Save the DMA length and high table
        ; on the regular stack before borrowing the menu shadow.
        .assert WeaponObjOam + 512 <= $2000, lderror, "OAM stack must fit low WRAM"
        lda     z:weapon_obj_bob_groups
        .repeat 5
        asl
        .endrepeat
        pha
        clc
        adc     z:weapon_obj_pointer
        pha
        sec
        sbc     #32
        tay
        phb
        RW      a8
        lda     weapon_obj_pointer+2
        pha
        plb
        RW      a16
        tsx
        lda     #.loword(WeaponObjOam+511)
        tcs
@Shift:
        ; Padding and live Y coordinates remain in range. Each addition
        ; preserves the sign carry seeded at the start of the group.
        lda     z:weapon_obj_bob_shift
        asl
        .repeat 8, sprite
        lda     a:30-sprite*4,y
        pha
        lda     a:28-sprite*4,y
        adc     z:weapon_obj_bob_shift
        pha
        .endrepeat
        tya
        sec
        sbc     #32
        tay
        dec     z:weapon_obj_bob_groups
        bne     @Shift
        tsc
        inc                             ; First byte in the right-aligned buffer.
        txs
        plb
        ply
        plx
        sta     A1T7L
        stx     DAS7L
        RW      a8
        lda     #1
        sta     weapon_obj_menu_shadow_dirty
        lda     #^WeaponObjOam
        jsr     WeaponObjDmaGo
@PadAndHigh:
        RW_assume a16i16
        ; X = active low-OAM bytes (0..512), Y = pointer to 32-byte high OAM.
        stx     weapon_obj_bob_groups
        lda     #512
        sec
        sbc     weapon_obj_bob_groups
        beq     @HighOam
        sta     DAS7L
        lda     #.loword(WEAPON_OBJ_OAM_PAD)
        sta     A1T7L
        RW      a8
        lda     #^WEAPON_OBJ_OAM_PAD
        jsr     WeaponObjDmaGo
@HighOam:
        RW_assume a16i16
        sty     A1T7L
        lda     #32
        sta     DAS7L
        jsr     WeaponObjDmaRom
@Enable:
        RW      a8
.ifdef PLAYABLE_MAP_ID
        stz     status_hud_obj_blanked
        lda     #1
        sta     status_hud_obj_replay
.endif
        lda     #objsel($8000, OBJ_8x8_16x16, $2000)
        sta     OBJSEL
        lda     #tm(ON, OFF, OFF, OFF, ON)
        sta     TM
WeaponObjPresented:
        RW      a16
@Done:
        rts
WeaponObjHide:
        stz     weapon_obj_oam_word
        RW      a8
        lda     #tm(ON, OFF, OFF, OFF, OFF)
        sta     TM
        RW      a16
        rts
WeaponObjDmaRom:
        RW_assume a16i16
        RW      a8
        lda     weapon_obj_pointer+2
WeaponObjDmaGo:
        RW_assume a8i16
        sta     A1B7
        lda     #$80
        sta     MDMAEN
        RW      a16
        rts

; Every page flip needs time to arm its matching HUD tilemap. A pose or
; palette change can also need 544 bytes of OAM and 512 bytes of CGRAM.
.ifdef PLAYABLE_MAP_ID
.pushseg
.segment "BSP_CPU_WALK_RUN"
.endif
WeaponObjPageCanPublish:
        RW_assume a8i16
        ldx     #257                    ; Five scanlines for page, HUD and digit OAM.
        RW      a16
        lda     upload_slot
        asl
        tay
        lda     slot_weapon_frame,y
        cmp     weapon_obj_oam_word
        beq     @Palette
        bit     #$ff00
        beq     @Direct
        and     #$00ff
.ifdef BSP_WEAPON_SSG_IDLE
        cmp     #BSP_WEAPON_SSG_IDLE
        beq     @Direct
.endif
        dec                             ; Both idle poses use DMA at every bob.
        bne     @ShiftedWeapon
@Direct:
.ifdef QC_PICKUP_NOTICES
        ldx     #249                    ; Also rearm the pickup text and scroll channels.
.else
        ldx     #251                    ; Eleven scanlines for OAM DMA, page and HUD.
.endif
        ; X3 must also rearm its scroll/window HDMA when the weapon changes.
        ; Keep the palette, HUD update and final brightness write in VBlank.
        lda     upload_format
        cmp     #BSP_UPLOAD_FORMAT_TEXTURE_X3
        bne     @Palette
        ldx     #245
        bra     @Palette
@ShiftedWeapon:
        ldx     #233                    ; Reserve 29 lines for the largest shifted pose and HUD.
@Palette:
        RW      a8
        lda     weapon_obj_palette_key
        and     #$03
        cmp     upload_palette_mode
        beq     @Check
        ; Reserve four more scanlines for WeaponObjSyncPalette's 512B CGRAM DMA.
        dex
        dex
        dex
        dex
@Check:
; Only START needs to spill the scanline test out of the walk bank.
.if .defined(PLAYABLE_MAP_ID) && .defined(QC_START_LAVA_ROOT)
        jml     WeaponObjCheckScanline
.popseg
.endif
WeaponObjCheckScanline:
        RW_assume a8i16
        lda     HVBJOY
        bpl     @Late
        lda     STAT78
        lda     SLHV
        lda     OPVCT
        pha
        lda     OPVCT
        and     #1
        xba
        pla
        RW      a16
        phx
        cmp     1,s
        plx
        RW      a8
.ifdef PLAYABLE_MAP_ID
        rtl
.else
        rts
.endif
@Late:
        sec
.ifdef PLAYABLE_MAP_ID
        rtl
.else
        rts
.endif

.if .defined(PLAYABLE_MAP_ID) && !.defined(QC_START_LAVA_ROOT)
.popseg
.endif

; A visible world page owns the scene palette. The independent VBlank tint
; applies to every RGB555 color, including all five weapon OBJ palettes.
.ifdef QC_START_LAVA_ROOT
WeaponObjViewTint:
        RW_assume a8i16
        lda     runtime_menu_open
        ora     runtime_menu_open+1
        bne     @Dry
        lda     f:StartViewLavaPalette
        ora     weapon_obj_tint_effect
        rts
@Dry:   lda     weapon_obj_tint_effect
        rts
.endif
WeaponObjSyncPalette:
        RW_assume a8i16
.ifdef PICKUP_BLEND
        jsl     PickupPalettePublish
        bcc     :+
        rts
:
.endif
.ifdef QC_START_LAVA_ROOT
        jsr     WeaponObjViewTint
.else
        lda     weapon_obj_tint_effect
.endif
        ora     presented_palette_mode
        cmp     weapon_obj_palette_key
        beq     @Done
        pha
        ldx     #256                    ; Six scanlines for 512B CGRAM DMA and HUD.
.ifdef PLAYABLE_MAP_ID
        jsl     WeaponObjCheckScanline
.else
        jsr     WeaponObjCheckScanline
.endif
        pla
        bcc     :+
        rts
:
        sta     weapon_obj_palette_key
.ifdef QC_START_LAVA_ROOT
        and     #($1c | START_LAVA_VIEW_TINT)
.else
        lda     weapon_obj_tint_effect
.endif
        bne     @Tint
        lda     presented_palette_mode
        jmp     LoadTexturePalette
@Tint:
.ifdef QC_E1M1_HINTS
        jsl     WeaponObjSyncPaletteTint
@Done:
        rts
.pushseg
.segment "BSP_CPU_PICKUP_PALETTE"
WeaponObjSyncPaletteTint:
        RW_assume a8i16
.endif
        RW      a16
.ifdef QC_START_LAVA_ROOT
        bit     #START_LAVA_VIEW_TINT
        beq     :+
        and     #$001c
        lsr
        lsr
        pha
        lda     presented_palette_mode
        and     #3
        asl
        clc
        adc     presented_palette_mode
        adc     1,s
        adc     #12                     ; Six dry flashes and six dry artifact palettes.
        plx
        bra     @PaletteIndex
:
.endif
        and     #$001c
.ifdef QC_POWERUP_COUNT
        cmp     #WEAPON_OBJ_SUIT_TINT
        bne     :+
        lda     presented_palette_mode
        and     #3
        clc
        adc     #9
        bra     @PaletteIndex
:
        cmp     #WEAPON_OBJ_QUAD_TINT
        bne     :+
        lda     presented_palette_mode
        and     #3
        clc
        adc     #6                      ; Three pairs of damage/shot palettes precede Quad.
        bra     @PaletteIndex
:
.endif
        lsr
        lsr
        dec
        pha
        lda     presented_palette_mode
        and     #$0003
        asl
        clc
        adc     1,s
        plx
@PaletteIndex:
        xba
        asl
        clc
        adc     #.loword(WEAPON_OBJ_TINTS)
        tax
        stx     A1T7L
        ldx     #$2200
        stx     DMAP7
        ldx     #BSP_TEXTURE_PALETTE_UPLOAD_BYTES
        stx     DAS7L
        RW      a8
        lda     #^WEAPON_OBJ_TINTS
        sta     A1B7
        stz     CGADD
        lda     #$80
        sta     MDMAEN
.ifdef QC_E1M1_HINTS
        rtl
.popseg
.else
@Done:
        rts
.endif
