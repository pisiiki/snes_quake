; Quake EF_ROTATE: one 100-degree/second clock, independent of render speed.
.segment "CODE"
InitAliasClock:
        RW_assume a16i16
        stz     live_alias_phase_q32
        stz     live_alias_phase_q32+2
        stz     render_alias_yaw_q8
.ifdef QC_CASTLE_FLAME_BASE
        stz     castle_visual_clock
.endif
.ifdef BSP_START_ZOMBIE_COUNT
        jsl     StartInitZombies
.endif
.ifdef BSP_START_TORCH_SMALL_END
        jsr     StartInitTorches
        jsl     StartTorchSoundInit
  .ifdef PLAYABLE_MAP_ID
        jsl     StartLeafAmbientInit
  .endif
.endif
        rts

UpdateLiveAliasClock:
        RW_assume a16i16
.ifndef PLAYABLE_MAP_ID
        lda     runtime_menu_open
        bne     @Return
.endif
        lda     live_alias_phase_q32
        clc
        adc     #(BSP_ALIAS_ROTATION_STEP_Q32 & $FFFF)
        sta     live_alias_phase_q32
        lda     live_alias_phase_q32+2
        adc     #(BSP_ALIAS_ROTATION_STEP_Q32 >> 16)
        sta     live_alias_phase_q32+2
.ifdef QC_CASTLE_FLAME_BASE
        ; 36 video ticks per flame loop and 48 per material loop.
        inc     castle_visual_clock
        lda     castle_visual_clock
        cmp     #144
        bcc     @Return
        stz     castle_visual_clock
.endif
.ifdef BSP_START_TORCH_SMALL_END
        jsr     StartStepTorches
.endif
@Return:
        rts

; One 16-bit load snapshots the NMI-owned phase coherently. Round to 1/256
; turn and publish the two signed Q6 basis bytes once for the entire GSU job.
StageAliasRotation:
        RW_assume a16i16
.if BSP_QUAKEC_GAMEPLAY
.ifdef BSP_START_ZOMBIE_COUNT
        jsl     StartStageZombies
.endif
.ifdef BSP_START_TORCH_SMALL_END
        jsr     StartStageTorches
.endif
.if .defined(PLAYABLE_E1M1_TERMINAL_SELECTOR_CPU) && .defined(PLAYABLE_VISIBILITY_STREAM) && (.defined(QC_CASTLE_FLAME_BASE) || .defined(PLAYABLE_E1M1_TRACE_LAYOUT))
        ; Visibility only needs the camera. Stage the roster once, after
        ; the command passes its final retry check, while the selector runs.
SELECTOR_ROSTER = 1
  .ifdef QC_CASTLE_FLAME_BASE
CASTLE_SELECTOR_ROSTER = 1
        ; Freeze Castle's NMI-owned animation tick with the command.
        lda     f:castle_visual_clock
        sta     f:castle_staged_clock
  .endif
.else
        jsl     GruntStageRoster
.endif
        rts
.else
        lda     live_alias_phase_q32+2
        clc
        adc     #$0080
        xba
        and     #$00FF
        sta     render_alias_yaw_q8
        asl
        tax
        lda     f:BSP_ALIAS_ROTATION_BASES_CPU_ADDRESS,x
        sta     f:GSU_DATA_BASE+GSU_ALIAS_ROTATION_OFFSET
        rts
.endif

.ifdef BSP_START_ZOMBIE_COUNT
.include "quake/StartZombies.s"
.endif
.ifdef BSP_START_TORCH_SMALL_END
.include "quake/StartTorches.s"
.include "quake/StartTorchSound.s"
  .ifdef PLAYABLE_MAP_ID
  .include "quake/StartLeafAmbient.s"
  .endif
.endif

.segment "BSS"
live_alias_phase_q32: .res 4
render_alias_yaw_q8: .res 2
.ifdef QC_CASTLE_FLAME_BASE
castle_visual_clock: .res 2
castle_staged_clock: .res 2
.endif
