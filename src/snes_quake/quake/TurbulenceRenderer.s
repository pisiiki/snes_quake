; S-CPU clock and command staging for Quake turbulent special surfaces.

.assert BSP_TURBULENCE_ENABLED = 1, error, "Turbulence renderer requires generated assets"
.assert BSP_TURBULENCE_CYCLE = 128, error, "Turbulence phase mask requires 128 entries"
.assert BSP_TURBULENCE_PHASE_RECORD_BYTES = 3, error, "Turbulence staging requires packed LE24 Q16 phases"
.assert BSP_TURBULENCE_PHASE_POSE_COUNT = BSP_DEMO_PRECISE_TRACK_POSE_COUNT, error, "Turbulence phase count must match the precise demo track"
.assert BSP_TURBULENCE_LIVE_CLOCK_FRACTION_BITS = 8, error, "Live turbulence residual must remain Q8"
.assert BSP_TURBULENCE_PHASE_GSU_ROM_BANK = BSP_TURBULENCE_PHASE_EXPECTED_ROM_BANK, error, "Turbulence phase identity disagrees with its assigned bank"
.assert ((BSP_TURBULENCE_PHASE_GSU_ROM_BANK < $40) .and (BSP_TURBULENCE_PHASE_GSU_ROM_ADDRESS >= $8000)) .or ((BSP_TURBULENCE_PHASE_GSU_ROM_BANK >= $40) .and (BSP_TURBULENCE_PHASE_GSU_ROM_BANK < $70) .and (BSP_TURBULENCE_PHASE_GSU_ROM_ADDRESS >= 0)), error, "Turbulence phase table escaped GSU ROM"
.assert BSP_TURBULENCE_PHASE_GSU_ROM_END_ADDRESS <= $10000, error, "Turbulence phase table crosses its GSU ROM bank"

.segment "CODE"
InitTurbulenceClock:
        RW_assume a16i16
        stz     live_turbulence_phase_q16
        stz     live_turbulence_phase_q16+2
        stz     live_turbulence_phase_fraction_q8
        stz     live_turbulence_clock_revision
        stz     render_turbulence_phase_q16
        stz     render_turbulence_phase_q16+2
        stz     render_turbulence_present
        stz     staging_turbulence_phase_q16
        stz     staging_turbulence_phase_q16+2
        stz     staging_turbulence_present
        stz     slot_turbulence_phase_q16+0
        stz     slot_turbulence_phase_q16+2
        stz     slot_turbulence_phase_q16+4
        stz     slot_turbulence_phase_q16+6
        stz     presented_turbulence_phase_q16
        stz     presented_turbulence_phase_q16+2
        rts

; Advance the live clock from unpaused NTSC VBlank. The generated residual
; schedule tracks Quake's 20-Hz phase without tying animation to render FPS.
UpdateLiveTurbulenceClock:
        RW_assume a16i16
.ifndef PLAYABLE_MAP_ID
        lda     runtime_menu_open
        bne     @Return
.endif
.ifdef PLAYABLE_MAP_ID
        lda     live_turbulence_phase_fraction_q8
        clc
        adc     #BSP_TURBULENCE_LIVE_CLOCK_FRACTION_STEP_Q8
        cmp     #$0100
        and     #$00FF
        sta     live_turbulence_phase_fraction_q8
        ; The comparison's carry is the fractional phase rollover.
        lda     live_turbulence_phase_q16
        adc     #BSP_TURBULENCE_LIVE_CLOCK_PHASE_STEP_Q16
.else
        lda     live_turbulence_phase_fraction_q8
        clc
        adc     #BSP_TURBULENCE_LIVE_CLOCK_FRACTION_STEP_Q8
        cmp     #$0100
        bcc     @BaseStep
        and     #$00FF
        sta     live_turbulence_phase_fraction_q8
        lda     #BSP_TURBULENCE_LIVE_CLOCK_PHASE_STEP_Q16+1
        bra     @AddPhase
@BaseStep:
        sta     live_turbulence_phase_fraction_q8
        lda     #BSP_TURBULENCE_LIVE_CLOCK_PHASE_STEP_Q16
@AddPhase:
        clc
        adc     live_turbulence_phase_q16
.endif
        sta     live_turbulence_phase_q16
        lda     live_turbulence_phase_q16+2
        adc     #0
        and     #$007F
        sta     live_turbulence_phase_q16+2
        inc     live_turbulence_clock_revision
@Return:
        rts

; Publish one coherent integer phase after the owning render command is
; sampled. Retry if an NMI advanced the VBlank clock during the read.
StageTurbulenceCommand:
        RW_assume a16i16
@Retry:
        lda     live_turbulence_clock_revision
        pha
        lda     #GSU_TURBULENCE_TABLE_OFFSET
        sta     f:GSU_DATA_BASE+GSU_TURBULENCE_TABLE_BASE_OFFSET
        stz     render_turbulence_phase_q16
        stz     render_turbulence_phase_q16+2
        lda     render_camera+10
        and     #$00FF
        cmp     #$0002
        bcc     @Ready
        cmp     #$0005
        bcs     @Ready
        lda     live_turbulence_phase_q16+0
        sta     render_turbulence_phase_q16+0
        lda     live_turbulence_phase_q16+2
        and     #$007F
        sta     render_turbulence_phase_q16+2
@Publish:
        lda     render_turbulence_phase_q16+2
        and     #$007F
        clc
        adc     #GSU_TURBULENCE_TABLE_OFFSET
        sta     f:GSU_DATA_BASE+GSU_TURBULENCE_TABLE_BASE_OFFSET
@Ready:
        pla
        cmp     live_turbulence_clock_revision
        beq     :+
        jmp     @Retry
:
        rts

PresentTurbulenceStateFromSlot:
        RW_assume a16i16
        ; PresentSkyStateFromSlot leaves the immutable slot's Q16 offset in X.
        lda     slot_turbulence_phase_q16+0,x
        sta     presented_turbulence_phase_q16+0
        lda     slot_turbulence_phase_q16+2,x
        sta     presented_turbulence_phase_q16+2
        rts

.segment "LORAM"
live_turbulence_phase_q16: .res 4
live_turbulence_phase_fraction_q8: .res 2
live_turbulence_clock_revision: .res 2
render_turbulence_phase_q16: .res 4
render_turbulence_present: .res 2
staging_turbulence_phase_q16: .res 4
staging_turbulence_present: .res 2
slot_turbulence_phase_q16: .res 8
presented_turbulence_phase_q16: .res 4

.segment "CODE"
