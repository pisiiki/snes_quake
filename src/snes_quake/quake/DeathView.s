; Quake's live eye is +22 above the body. PlayerDie changes the offset to -8.
; The renderer lowers its own eye so physics and respawn retain their coordinates.
.import DeathViewReadGSU, DeathViewWriteGSU
.include "quake/DeathView.i"
DeathViewPlanarOutput = GSU_OUTPUT + DEATH_VIEW_PLANAR

.pushseg
.segment "LORAM"
render_death_view: .res 2
staging_death_view: .res 2
death_view_height: .res 2

.segment "BSP_CPU_WALK_RUN"
DeathViewEye:
        RW_assume a16i16
        ldx     #0
        tay
        lda     f:ShotgunPlayer+QC_FIELD_HEALTH
        beq     @Lower
        bpl     @Bind
@Lower:
.ifdef PANEL_CHR_SEEK
        ; An exit on the fatal tick owns the camera for both passes.
        lda     f:intermission_phase
        cmp     #2
        beq     @Bind
.endif
        inx
@Bind:
        cpx     a:render_death_view
        beq     :+
        stx     a:render_death_view
        ; The GSU selector can reuse its last packet on equal revisions.
        ; StageCommand retries to freeze the new view and revision together.
        inc     a:control_revision
:       tya
        cpx     #0
        beq     DeathViewEyeReady
DeathViewLowerEye:
        sec
        sbc     #30*16
        bvc     DeathViewEyeReady
        lda     #$8000
DeathViewEyeReady:
        rtl

.macro DEATH_VIEW_RASTER width, height
        lda     #(((width-1)*(256-DEATH_VIEW_COS)-(height-1)*DEATH_VIEW_SIN+256)/2)
        sta     FX3_R6
        lda     #(((height-1)*(256-DEATH_VIEW_COS)+(width-1)*DEATH_VIEW_SIN+256)/2)
        sta     FX3_R7
        lda     #width
        sta     FX3_R8
        lda     #height
        sta     a:death_view_height
        lda     #.loword(DEATH_VIEW_SIN-width*DEATH_VIEW_COS)
        sta     FX3_R12
        lda     #(DEATH_VIEW_COS+width*DEATH_VIEW_SIN)
        sta     FX3_R13
.endmacro

DeathViewRotate:
        RW_assume a16i16
        cmp     #3
        beq     @X3
        DEATH_VIEW_RASTER 128, BSP_PLAYABLE_X2_HEIGHT
        bra     @Rotate
@X3:
        DEATH_VIEW_RASTER 85, BSP_PLAYABLE_X3_HEIGHT
@Rotate:
        ; Keep the renderer's unrolled page for its ordinary next draw.
        ; The second planar page borrows the reciprocal mirror and MSU slots.
        stz     a:texture_phase_overlay_valid
        RW      a8
        lda     #BSP_GSU_ROM2_BANK
        sta     FX3_PBR
        RW      a16
        ldx     #0
@Chunk:
        stx     FX3_R9                  ; Start row for both pixel jobs.
        txa
        clc
        adc     #DEATH_VIEW_CHUNK_ROWS
        cmp     a:death_view_height
        bcc     :+
        lda     a:death_view_height
:
        sta     FX3_R5                  ; Exclusive end row.
        RW      a8
        stz     FX3_SCBR
        FX3_JOB_RUN FX3_SCMR_128X128_8BPP_ROM, .loword(DeathViewReadGSU), set
        lda     #(DEATH_VIEW_PLANAR >> 10)
        sta     FX3_SCBR
        FX3_JOB_RUN FX3_SCMR_128X128_8BPP_ROM, .loword(DeathViewWriteGSU), keep
        RW      a16
        ldx     FX3_R5
        cpx     a:death_view_height
        bne     @Chunk
        RW      a8
        stz     FX3_SCMR
        stz     FX3_SCBR
        lda     #$70
        sta     FX3_PBR
        RW      a16
        rtl
.popseg
