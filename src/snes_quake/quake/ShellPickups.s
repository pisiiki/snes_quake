; The asset builder converts original linked item/player boxes into
; inclusive eye-coordinate bounds. WalkService has just computed w_from.
.macro QC_SHELL_AXIS axis, offset, lower, upper, skip
        lda     a:w_from+offset
        sec
        sbc     #.loword(lower - axis * 16)
        cmp     #upper-lower+1
        bcs     skip
.endmacro

.macro QC_SHELL_ITEM I
        .local next
        lda     f:QuakeCShellMask
        bit     #(1 << I)
        beq     next
        QC_SHELL_AXIS BSP_WORLD_ORIGIN_X, 0, .ident(.sprintf("QC_SHELL_%d_X_MIN", I)), .ident(.sprintf("QC_SHELL_%d_X_MAX", I)), next
        QC_SHELL_AXIS BSP_WORLD_ORIGIN_Y, 2, .ident(.sprintf("QC_SHELL_%d_Y_MIN", I)), .ident(.sprintf("QC_SHELL_%d_Y_MAX", I)), next
        QC_SHELL_AXIS BSP_WORLD_ORIGIN_Z, 4, .ident(.sprintf("QC_SHELL_%d_Z_MIN", I)), .ident(.sprintf("QC_SHELL_%d_Z_MAX", I)), next
        ldx     #(4+I)*QC_ENTITY_STRIDE
        ldy     #QC_ENTITY_STRIDE
        lda     a:qce+(4+I)*QC_ENTITY_STRIDE+QC_FIELD_TOUCH
        jsr     QuakeCEvent
        lda     a:qce+(4+I)*QC_ENTITY_STRIDE+QC_FIELD_SOLID
        bne     next
        lda     f:QuakeCShellMask
        and     #.loword(~(1 << I))
        sta     f:QuakeCShellMask
.ifdef QC_PICKUP_NOTICES
        lda     #NOTICE_SHELLS
        jsl     PickupNotify
.endif
next:
.endmacro

.ifdef PLAYABLE_PICKUP_CELLS
.pushseg
.segment "BSP_CPU_PICKUP_PALETTE"
PickupCells:
        .incbin "Data/PlayablePickupCells.bin"
.assert * - PickupCells = 257, error, "Expected 16x16 pickup cells and one padding byte"
.popseg
.endif

QuakeCShellTouch:
        lda     f:QC_INPUT_MENU_OPEN
        ora     f:QC_INPUT_RELEASE_GATE
        beq     :+
        rts
:
.ifdef PLAYABLE_PICKUP_CELLS
        ; High nibbles of the same rebased Q4 eye used by each exact scan.
        lda     a:w_from+2
        xba
        .repeat 4
        lsr
        .endrepeat
        and     #15
        pha
        lda     a:w_from+1
        and     #$f0
        ora     1,s
        tax
        pla
        lda     f:PickupCells,x
        pha
        lsr
        bcs     :+
        jmp     PickupAfterShells
:
.endif
.ifdef QC_E1M2_NAIL_COUNT
        lda     f:QuakeCShellMask
        pha
.endif
        .repeat QC_SHELL_COUNT, I
        QC_SHELL_ITEM I
        .endrepeat
.ifdef QC_E1M2_NAIL_COUNT
        ; Some shell boxes occupy the upper visibility words, outside
        ; the resident world's low-word key. Refresh even at a fixed eye.
        pla
        cmp     f:QuakeCShellMask
        beq     :+
        lda     f:control_revision
        inc
        sta     f:control_revision
        lda     f:pickup_pixels_dirty
        inc
        sta     f:pickup_pixels_dirty
:
.endif
.ifdef PLAYABLE_PICKUP_CELLS
PickupAfterShells:
.endif
.ifdef QC_HEALTH_COUNT
.ifdef QC_ARMOR_COUNT
        jsl     ArmorTouch
.endif
.if .defined(QC_NAIL_COUNT) || .defined(QC_E1M2_NAIL_COUNT)
.ifdef PLAYABLE_PICKUP_CELLS
        lda     1,s
        bit     #4
        beq     :+
.endif
        jsl     NailPickupTouch
:       jsl     SuperShotgunTouch
.endif
.ifdef PLAYABLE_PICKUP_CELLS
        pla
        lsr
        lsr
        bcc     :+
.endif
        jsl     QuakeCHealthTouch
:
.ifdef QC_POWERUP_COUNT
        jsl     PowerupTouch
.endif
.endif
        rts
