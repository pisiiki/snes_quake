.ifdef PLAYABLE_MAP_ID
  .if .defined(PLAYABLE_FLAT_BRUSH_PROJECTIVE_EDGE) && ((PLAYABLE_MAP_ID = PLAYABLE_E1M1_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_START_MAP_ID) || (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID))
.pushseg
.segment "BSP_CPU_WALK_RUN"
; Each bank-$70 patch has a length minus one and two source pointers.
; A selects install (0) or restore (2). X points to the destination table.
SharedFlatPatchRun:
        RW_assume a16i16
        phb
        pha
        ldy     #0
@Next:
        phk
        plb
        phy
        phx
        lda     a:0, x
        pha
        tya
        clc
        adc     7, s
        tax
        lda     a:.loword(SharedFlatPatchMeta)+1, x
        tax
        lda     a:.loword(SharedFlatPatchMeta), y
        and     #$00FF
        ply
        mvn     #^SharedFlatPatchRun, #$70
        pla
        inc     a
        inc     a
        tax
        pla
        clc
        adc     #5
        tay
        cpy     #(SharedFlatPatchMetaEnd - SharedFlatPatchMeta)
        bcc     @Next
        ; Patch or restore BrushRenderFragment's 33B material-skip branch and direct build target.
        phk
        plb
        pla
        bne     @RestoreDirect
        ldy     a:6, x                  ; .loword(BrushBuildDepthView)
        lda     a:4, x                  ; .loword(FlatBrushDirectBuildTarget)
        phx
        tax
        tya
        sta     f:GSU_RENDER_BASE, x
        plx
        lda     a:0, x                  ; .loword(FlatBrushRenderSkipMaterialSite)
        tax
        lda     #$2305                  ; bra +35 -> BrushFragmentTextureReady
        sta     f:GSU_RENDER_BASE, x
        RW      a8
        lda     #$01                    ; nop in bra delay slot
        sta     f:GSU_RENDER_BASE+2, x
        RW      a16
        plb
        rtl
@RestoreDirect:
        ldy     a:8, x                  ; .loword(BrushBuildFragmentView)
        lda     a:4, x                  ; .loword(FlatBrushDirectBuildTarget)
        phx
        tax
        tya
        sta     f:GSU_RENDER_BASE, x
        plx
        ldy     a:2, x                  ; .loword(BrushLoadFaceMaterial)
        lda     a:0, x                  ; .loword(FlatBrushRenderSkipMaterialSite)
        tax
        lda     #$FF94                  ; LINK #4; IWT R15
        sta     f:GSU_RENDER_BASE, x
        tya                             ; .loword(BrushLoadFaceMaterial)
        sta     f:GSU_RENDER_BASE+2, x
        plb
        rtl
SharedFlatPatchMeta:
        .byte   8
        .word   .loword(SharedFlatProjectSkip), .loword(SharedFlatProjectOrig)
        .byte   5
        .word   .loword(SharedFlatStageSkip), .loword(SharedFlatStageOrig)
        .byte   5
        .word   .loword(SharedFlatLoadSkip), .loword(SharedFlatLoadOrig)
        .byte   2
        .word   .loword(SharedFlatSwapSkip), .loword(SharedFlatSwapOrig)
        .byte   5
        .word   .loword(SharedFlatEmitSkip), .loword(SharedFlatEmitOrig)
        .byte   0
        .word   .loword(SharedFlatCountSkip), .loword(SharedFlatCountOrig)
        .byte   0
        .word   .loword(SharedFlatStepSkip), .loword(SharedFlatStepOrig)
SharedFlatPatchMetaEnd:
SharedFlatProjectSkip:
        ; with R10; add #8; with R5; add #4; bra +7; nop
        .byte   $2A, $3E, $58, $25, $3E, $54, $05, $07, $01
SharedFlatProjectOrig:
        ; with R10; add #4; ldw (R10); stw (R5); inc R10; inc R10; inc R5; inc R5
        .byte   $2A, $3E, $54, $4A, $35, $DA, $DA, $D5, $D5
SharedFlatStageSkip:
        ; Flat skips S/T (+8..+14) and dead depth (+16..+18); contested rows
        ; recompute +16/+18 in FlatBrushFillContestedDepths.
        ; with R10; add #12; bra +32; nop (3 + 2 + 1 = 6B -> 5 + 32 = 37B stride)
        .byte   $2A, $3E, $5C, $05, $20, $01
SharedFlatStageOrig:
        ; lms R0, (TEXTURE_LEFT_S); stw (R10); inc R10; inc R10
        .byte   $3D, $A0, <FlatBrushLeftSByte, $3A, $DA, $DA
SharedFlatLoadSkip:
        ; with R10; add #10; bra +21; nop
        .byte   $2A, $3E, $5A, $05, $15, $01
SharedFlatLoadOrig:
        ; inc R10; inc R10; ldw (R10); sms (TEXTURE_LEFT_S), R0
        .byte   $DA, $DA, $4A, $3E, $A0, <FlatBrushLeftSByte
SharedFlatSwapSkip:
        ; bra +22; nop
        .byte   $05, $16, $01
SharedFlatSwapOrig:
        ; lms R2, (TEXTURE_LEFT_S)
        .byte   $3D, $A2, <FlatBrushLeftSByte
; Flat clipping keeps the ten-byte stride but only writes and interpolates XYZ.
SharedFlatEmitSkip:
        .byte   $28, $3E, $55, $05, $11, $D8  ; R8 += 5, branch to Advance with INC R8.
SharedFlatEmitOrig:
        .byte   $D8, $D8, $38, $D8, $D8, $B1
SharedFlatCountSkip:
        .byte   3
SharedFlatCountOrig:
        .byte   5
SharedFlatStepSkip:
        .byte   $54
SharedFlatStepOrig:
        .byte   $50
.popseg
  .endif
.endif
