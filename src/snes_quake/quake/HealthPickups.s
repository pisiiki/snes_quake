.ifdef QC_HEALTH_COUNT
.pushseg

HEALTH_RECORD_BYTES = 18
HEALTH_SMALL_SAMPLE = 21
HEALTH_MAX_Q6 = 250*64
.ifdef QC_QUEUED_INPUT
HEALTH_ROT_HZ = QC_SIMULATION_HZ
.else
HEALTH_ROT_HZ = 64
.endif

.segment "LORAM"
pickup_render_mask: .res 2
pickup_render_high: .res 2
.ifdef QC_E1M2_NAIL_COUNT
pickup_render_top: .res 2
pickup_mask_cached: .res 8
.endif
pickup_pixels_dirty: .res 2

; Table reads are long-addressed; share the map's allocated ROM bank
; with its immutable initial VM data, leaving bank zero for near code.
.segment "BSP_QUAKEC_INIT"
.ifdef QC_E1M2_NAIL_COUNT
CastleShells:
        .repeat 4, I
        .word .ident(.sprintf("QC_SHELL_%d_MASK", I))
        .endrepeat
CastleHealthLow:
        .repeat 4, I
        .word .ident(.sprintf("QC_HEALTH_%d_MASK", I))
        .endrepeat
CastleHealthHigh:
        .repeat 4, I
        .word .ident(.sprintf("QC_HEALTH_%d_MASK_HIGH", I))
        .endrepeat
CastleNails:
        .repeat 4, I
        .word .ident(.sprintf("QC_NAIL_%d_MASK", I))
        .endrepeat
.endif
QuakeCHealthPacks:
        .repeat QC_HEALTH_COUNT, I
        .word   1 << (I .mod 16)
        .word   .loword(.ident(.sprintf("QC_HEALTH_%d_X_MIN", I)) - BSP_WORLD_ORIGIN_X*16)
        .word   .ident(.sprintf("QC_HEALTH_%d_X_MAX", I)) - .ident(.sprintf("QC_HEALTH_%d_X_MIN", I)) + 1
        .word   .loword(.ident(.sprintf("QC_HEALTH_%d_Y_MIN", I)) - BSP_WORLD_ORIGIN_Y*16)
        .word   .ident(.sprintf("QC_HEALTH_%d_Y_MAX", I)) - .ident(.sprintf("QC_HEALTH_%d_Y_MIN", I)) + 1
        .word   .loword(.ident(.sprintf("QC_HEALTH_%d_Z_MIN", I)) - BSP_WORLD_ORIGIN_Z*16)
        .word   .ident(.sprintf("QC_HEALTH_%d_Z_MAX", I)) - .ident(.sprintf("QC_HEALTH_%d_Z_MIN", I)) + 1
        .word   .ident(.sprintf("QC_HEALTH_%d_AMOUNT", I))*64
        .word   .ident(.sprintf("QC_HEALTH_%d_SOUND", I))+1
        .endrepeat
.assert *-QuakeCHealthPacks = QC_HEALTH_COUNT*HEALTH_RECORD_BYTES, error, "health record size changed"

.segment "CODE"
; The shell touch gate already excludes menu and release. The player eye
; and health fields use the same WRAM bank as the existing QuakeC service.
QuakeCHealthTouch:
        RW_assume a16i16
        lda     f:QuakeCHealthMask
.ifdef QC_E1M2_NAIL_COUNT
        ora     f:QuakeCHealthMaskHigh
        beq     @Reject
.else
        beq     @Reject
        tay
.endif
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        beq     @Reject
        bmi     @Reject
        cmp     #HEALTH_MAX_Q6
        bcc     @Scan
@Reject:
        rtl
@Scan:
        ldx     #0
        cmp     a:qce+QC_ENTITY_STRIDE+QC_FIELD_MAX_HEALTH
        bcc     @Box
.if QC_REGULAR_HEALTH_COUNT = QC_HEALTH_COUNT
        rtl
.else
        ldx     #QC_REGULAR_HEALTH_COUNT*HEALTH_RECORD_BYTES
.endif
@Box:
.ifdef QC_E1M2_NAIL_COUNT
        ldy     #0
        cpx     #16*HEALTH_RECORD_BYTES
        bcc     :+
        ldy     #2
:       lda     a:.loword(QuakeCHealthMask),y
.else
        tya
.endif
        and     f:QuakeCHealthPacks,x
        beq     @Next
@Bounds:
        .repeat 3, Axis
        lda     a:w_from+2*Axis
        sec
        sbc     f:QuakeCHealthPacks+2+4*Axis,x
        cmp     f:QuakeCHealthPacks+4+4*Axis,x
        bcs     @Next
        .endrepeat
        bra     @Pickup
@Next:
        txa
        clc
        adc     #HEALTH_RECORD_BYTES
        tax
        cpx     #QC_HEALTH_COUNT*HEALTH_RECORD_BYTES
        bcc     @Box
        rtl
@Pickup:
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        clc
        adc     f:QuakeCHealthPacks+14,x
        cpx     #QC_REGULAR_HEALTH_COUNT*HEALTH_RECORD_BYTES
        bcs     @Limit
        cmp     a:qce+QC_ENTITY_STRIDE+QC_FIELD_MAX_HEALTH
        bcc     @Limit
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_MAX_HEALTH
@Limit: cmp     #HEALTH_MAX_Q6
        bcc     :+
        lda     #HEALTH_MAX_Q6
:       sta     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        lda     f:QuakeCHealthPacks,x
.ifdef QC_E1M2_NAIL_COUNT
        eor     a:.loword(QuakeCHealthMask),y
        sta     a:.loword(QuakeCHealthMask),y
.else
        eor     f:QuakeCHealthMask
        sta     f:QuakeCHealthMask
.endif
.ifdef QC_PICKUP_NOTICES
        lda     f:QuakeCHealthPacks+16,x
        clc
        adc     #NOTICE_HEALTH15-1
        jsl     PickupNotify
.endif
        lda     f:QuakeCHealthPacks+16,x
        sta     f:QuakeCHealthSound
.ifdef QC_MEGA_COUNT
        cmp     #3
        bne     @RegularSound
        lda     f:QuakeCItemsHigh
        ora     #1
        sta     f:QuakeCItemsHigh
        ; Each consumed box owns its own stock item_megahealth_rot think.
        ldy     #0
        cpx     #(QC_REGULAR_HEALTH_COUNT+1)*HEALTH_RECORD_BYTES
        bcc     :+
        iny
        iny
:       lda     #5*HEALTH_ROT_HZ+1
        sta     a:.loword(QuakeCMegaTimers),y
        lda     #GAMEPLAY_MEGA_SAMPLE
        bra     @PlaySound
@RegularSound:
.endif
.ifdef QC_POWERUP_COUNT
        phx                            ; The MSU audio selector uses X; resume at this box.
        jsl     PowerupHealthSound
        plx
        bra     @Invalidate
.endif
        clc
        adc     #HEALTH_SMALL_SAMPLE-1
@PlaySound:
        inc     a:.loword(quakec_sounds)
        jsl     GameplayPlaySoundLong
@Invalidate:
        ; Also invalidate a stationary producer command after a pickup.
        phb
        phk
        plb
        inc     control_revision
        inc     pickup_pixels_dirty
        plb
.ifdef QC_E1M2_NAIL_COUNT
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        cmp     a:qce+QC_ENTITY_STRIDE+QC_FIELD_MAX_HEALTH
        bcs     @Done
.else
        lda     f:QuakeCHealthMask
        beq     @Done
        tay
        cpx     #(QC_REGULAR_HEALTH_COUNT-1)*HEALTH_RECORD_BYTES
        bcs     @Continue
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        cmp     a:qce+QC_ENTITY_STRIDE+QC_FIELD_MAX_HEALTH
        bcc     @Continue
.if QC_REGULAR_HEALTH_COUNT = QC_HEALTH_COUNT
        rtl
.else
        ldx     #QC_REGULAR_HEALTH_COUNT*HEALTH_RECORD_BYTES
        jmp     @Box
.endif
@Continue:
.endif
        jmp     @Next
@Done:
        rtl

.ifdef QC_MEGA_COUNT
.pushseg
.segment "BSP_QUAKEC"
; Called after the same menu/release gate as the monster thinkers.
QuakeCMegaRot:
        RW_assume a16i16
        ldx     #2*(QC_MEGA_COUNT-1)
@Box:   lda     a:.loword(QuakeCMegaTimers),x
        beq     @Next
        dec     a:.loword(QuakeCMegaTimers),x
        bne     @Next
        lda     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        cmp     a:qce+QC_ENTITY_STRIDE+QC_FIELD_MAX_HEALTH
        beq     @Finished
        bmi     @Finished
        sec
        sbc     #64
        sta     a:qce+QC_ENTITY_STRIDE+QC_FIELD_HEALTH
        lda     #HEALTH_ROT_HZ
        sta     a:.loword(QuakeCMegaTimers),x
        bra     @Next
@Finished:
        lda     f:QuakeCItemsHigh
        and     #$fffe
        sta     f:QuakeCItemsHigh
@Next:  dex
        dex
        bpl     @Box
        rtl
.popseg

.endif

.ifdef QC_E1M2_NAIL_COUNT
.pushseg
.segment "BSP_QUAKEC_INIT"
; Indexed by the external brush directory, sorted by original edict number.
CastleRenderBits:
.repeat BSP_EXTERNAL_BSP_STATIC_COUNT, I
        .if .ident(.sprintf("QC_EXTERNAL_%d_WORD", I)) = 0
        .word .loword(QuakeCShellMask)
        .elseif .ident(.sprintf("QC_EXTERNAL_%d_WORD", I)) = 1
        .word .loword(QuakeCHealthMask)
        .elseif .ident(.sprintf("QC_EXTERNAL_%d_WORD", I)) = 2
        .word .loword(QuakeCHealthMaskHigh)
        .else
        .assert .ident(.sprintf("QC_EXTERNAL_%d_WORD", I)) = 3, error, "unexpected pickup mask"
        .word .loword(QuakeCNailMask)
        .endif
        .word .ident(.sprintf("QC_EXTERNAL_%d_BIT", I))
.endrepeat
.popseg

; Pack the high partial word first, then the two full words. Preserve
; the viewport transfer count in Y and return the low mask in A.
; Memoize the four WRAM pickup mask words so unchanged frames skip the 45-bit repack.
QuakeCExternalPickupMask:
        RW_assume a16i16
        lda     f:QuakeCShellMask
        cmp     pickup_mask_cached+0
        bne     @Save0
        lda     f:QuakeCHealthMask
        cmp     pickup_mask_cached+2
        bne     @Save2
        lda     f:QuakeCHealthMaskHigh
        cmp     pickup_mask_cached+4
        bne     @Save4
        lda     f:QuakeCNailMask
        cmp     pickup_mask_cached+6
        bne     @Save6
        lda     pickup_render_mask
        rts
@Save0: sta     pickup_mask_cached+0
        lda     f:QuakeCHealthMask
@Save2: sta     pickup_mask_cached+2
        lda     f:QuakeCHealthMaskHigh
@Save4: sta     pickup_mask_cached+4
        lda     f:QuakeCNailMask
@Save6: sta     pickup_mask_cached+6
        phx
        phy
        ldx     #4*BSP_EXTERNAL_BSP_STATIC_COUNT
        .repeat 3, I
        .scope
        ldy     #0
next:   dex
        dex
        dex
        dex
        phx
        lda     f:CastleRenderBits,x
        tax
        lda     f:$7f0000,x
        plx
        and     f:CastleRenderBits+2,x
        cmp     #1
        tya
        rol
        tay
        cpx     #(2-I)*64
        bne     next
        sta     pickup_render_mask+(2-I)*2
        .endscope
        .endrepeat
        ply
        plx
        rts
.else
.macro QC_PICKUP_RENDER_BIT group, state, index
        .local skip
        lda     f:state
        bit     #(1 << index)
        beq     skip
        .if .ident(.sprintf("QC_%s_%d_RENDER_HIGH", .string(group), index))
        lda     pickup_render_high
        ora     #.ident(.sprintf("QC_%s_%d_RENDER_BIT", .string(group), index))
        sta     pickup_render_high
        .else
        lda     pickup_render_mask
        ora     #.ident(.sprintf("QC_%s_%d_RENDER_BIT", .string(group), index))
        sta     pickup_render_mask
        .endif
skip:
.endmacro

QuakeCExternalPickupMask:
        RW_assume a16i16
        stz     pickup_render_mask
        stz     pickup_render_high
        .repeat QC_SHELL_COUNT, I
        QC_PICKUP_RENDER_BIT SHELL, QuakeCShellMask, I
        .endrepeat
        .repeat QC_HEALTH_COUNT, I
        QC_PICKUP_RENDER_BIT HEALTH, QuakeCHealthMask, I
        .endrepeat
        .ifdef QC_NAIL_COUNT
        .repeat QC_NAIL_COUNT, I
        QC_PICKUP_RENDER_BIT NAIL, QuakeCNailMask, I
        .endrepeat
        .endif
        .ifdef QC_EXPLOBOX
        lda     f:QuakeCEdicts+QC_EXPLOBOX+QC_FIELD_SOLID
        beq     :+
        .if QC_EXPLOBOX_0_RENDER_HIGH
        lda     pickup_render_high
        ora     #QC_EXPLOBOX_0_RENDER_BIT
        sta     pickup_render_high
        .else
        lda     pickup_render_mask
        ora     #QC_EXPLOBOX_0_RENDER_BIT
        sta     pickup_render_mask
        .endif
:
        .endif
        lda     pickup_render_mask
        rts

.endif

; Y is the active viewport's MVN count. QuakeCExternalPickupMask preserves
; it. X3 keeps live projected vertices immediately above the staged rows.
QuakeCClearCollectedHealthPixels:
        RW_assume a16i16
        lda     pickup_pixels_dirty
        beq     :+
        ; An overlapped selector may still own a command staged before touch.
        jsr     QuakeCExternalPickupMask
        cmp     f:GSU_COMMAND+14
        bne     :+
        lda     pickup_render_high
        cmp     f:GSU_DATA_BASE+GSU_PICKUP_MASK_HIGH
        bne     :+
.ifdef QC_E1M2_NAIL_COUNT
        lda     pickup_render_top
        cmp     f:GSU_DATA_BASE+GSU_PICKUP_MASK_TOP
        bne     :+
.endif
        stz     pickup_pixels_dirty
.ifdef PLAYABLE_RESIDENT_WORLD
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
.endif
.if .defined(PLAYABLE_MAP_ID) && BSP_QUAKEC_GAMEPLAY && (BSP_RENDER_SCALE = 2)
  .ifdef PLAYABLE_WEAPON_OBJ
        jmp     MarkGsuClearOutputPending
  .else
        inc     gsu_clear_output_pending
        rts
  .endif
.elseif .defined(PLAYABLE_MAP_ID) && BSP_QUAKEC_GAMEPLAY && (BSP_RENDER_SCALE = 3)
        ; Full and Flat X3 launches run ClearFreshX3World when resident state is invalidated.
  .ifdef PLAYABLE_WEAPON_OBJ
        jsr     QuakeCX3PickupClearNeeded
        bcc     :+
  .else
        .assert RUNTIME_MENU_TECHNIQUE_FACE_COLORS = 3, error, "Flat technique changed"
        .assert BSP_TECHNIQUE_TEXTURED_LIGHTMAP = 4, error, "Full technique changed"
        lda     render_camera+10
        and     #$00FF
        dec
        dec
        dec
        cmp     #2
        bcc     :+
  .endif
.endif
        ; Uncovered pixels must not retain the collected box's previous draw.
QuakeCClearVisibleOutput:
        lda     #0
.if .defined(PLAYABLE_RESIDENT_WORLD) && (BSP_RENDER_SCALE = 2)
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
.endif
        sta     f:GSU_OUTPUT
        ; The store seeded two zero bytes. Propagate that word forward
        ; for the remaining stage bytes (MVN count = remaining - 1).
        .assert .loword(GSU_OUTPUT) = 0, error, "Visible clear assumes GSU_OUTPUT at $0000"
        phb
        tax
        tya
        ldy     #.loword(GSU_OUTPUT+2)
        mvn     #^GSU_OUTPUT, #^GSU_OUTPUT
        plb
:       rts
.popseg
.endif
