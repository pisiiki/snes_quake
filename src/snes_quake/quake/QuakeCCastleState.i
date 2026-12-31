.export QuakeCE1M2Offsets:far, QuakeCExitPoses:far, qc_exit_ages_wram:far
.export qc_castle_button_wram:far, qc_castle_panel_wram:far
.ifdef QC_TRAP_WALL
.export qc_spike_lamps:far, qc_spike_reset:far, qc_spike_volleys:far
qc_spike_lamps: .res 2
qc_spike_reset: .res 2
qc_spike_volleys: .res 2
.macro QC_CASTLE_WALL_SIGNON
        cmp     #2
        bcs     :+
        ldx     #QC_TRAP_WALL*2
        inc     a:qc_exit_poses,x
        lda     #QC_TRAP_OFF_Q4
        jsr     QCCastleStore
        lda     f:quake_skill_active
:
.endmacro
.endif
render_castle_poses: .res QC_EXIT_MOVER_COUNT*2
QC_WORD qc_castle_slot
QC_WORD qc_castle_next
QC_WORD qc_castle_delta
QC_WORD qc_castle_axis
QC_WORD qc_castle_step
QC_WORD qc_castle_time
QC_WORD qc_castle_button
QC_WORD qc_castle_panel
QC_WORD qc_castle_extra
qc_castle_vector = .loword(*)
        .res 6
qc_castle_crush_cooldown = .loword(*)
        .res 6                          ; two trains and the secret panel
.export qc_castle_doors:far
qc_castle_doors: .res 14               ; two phases, two waits, three touch cooldowns
.ifdef QC_CASTLE_LIFT
.export qc_lift_phase:far, qc_lift_wait:far, qc_lift_height_q5:far
qc_lift_phase: .res 2
qc_lift_wait: .res 2
qc_lift_height_q5: .res 2
.endif
QuakeCE1M2Offsets:
