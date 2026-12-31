QC_WORD grunt_clock
QC_WORD grunt_frame
QC_WORD grunt_yaw
QC_WORD grunt_shots
QC_WORD grunt_damage_flash
QC_WORD gr_tick_actor
.ifdef QC_GIB_FIRST_ROW
QC_WORD gib_actor_count
QC_WORD gib_cursor
QC_WORD gib_remaining
.endif
QC_WORD gr_skill_mask
QC_WORD gr_render_offset
QC_WORD gr_lift_top
QC_WORD gr_lift_delta
QC_WORD gr_trace_passed
QC_WORD gr_trace_actor
QC_WORD gr_trace_axis
QC_WORD gr_trace_normal
QC_WORD gr_normal
QC_WORD gr_enter
QC_WORD gr_exit
QC_WORD gr_axis_hit
QC_WORD gr_min
QC_WORD gr_max
QC_WORD gr_start
QC_WORD gr_end
QC_WORD gr_sum_lo
QC_WORD gr_sum_hi
QC_WORD gr_root
QC_WORD gr_bit
QC_WORD gr_trial
QC_WORD gr_length_shift
QC_WORD gr_math_axis
QC_WORD gr_old_health
.ifdef QC_CASTLE_EMITTERS
QC_WORD castle_waiting_voice
.endif
.if .defined(QC_DOG_FIRST) || .defined(QC_FIEND_FIRST)
QC_WORD dog_hit_player
QC_WORD dog_landed
.endif
GruntVector: .res 6
gr_vector = .loword(GruntVector)
QC_WORD grunt_moves
QC_WORD grunt_blocked_moves
QC_WORD grunt_unsupported_moves
QC_WORD grunt_steps_up
QC_WORD gr_move_distance
QC_WORD gr_move_angle
QC_WORD gr_close_xy
QC_WORD gr_goal_x
QC_WORD gr_goal_y
QC_WORD gr_goal_actor
QC_WORD gr_old_direction
QC_WORD gr_reverse
QC_WORD gr_nav_x
QC_WORD gr_nav_y
QC_WORD gr_nav_abs_y
QC_WORD gr_nav_scan
QC_WORD gr_nav_random
QC_WORD gr_turn_only
QC_WORD gr_foot_z
QC_WORD gr_foot_index
QC_WORD gr_min_support
gr_move_base = .loword(*)
        .res 6
gr_move_target = .loword(*)
        .res 6
gr_move_q3 = .loword(*)
        .res 6
grunt = qce + QC_GRUNT
.ifdef QC_STOCK_AIM
; The two per-monster counters fit in the world and final shell edict tails.
.assert QC_GRUNT = 7*QC_ENTITY_STRIDE && QC_SHELL_COUNT = 3, error, "shell edict layout changed"
.assert IMPACT_EDICT_OFFSET+QC_GRUNT_COUNT*2 <= QC_ENTITY_STRIDE, error, "monster counters cross an edict"
.export GruntActorMoves:far, GruntActorShots:far
GruntActorMoves = QuakeCEdicts+IMPACT_EDICT_OFFSET
GruntActorShots = QuakeCEdicts+6*QC_ENTITY_STRIDE+IMPACT_EDICT_OFFSET
.else
GruntActorMoves: .res QC_GRUNT_COUNT*2
GruntActorShots: .res QC_GRUNT_COUNT*2
.endif
gr_actor_moves = .loword(GruntActorMoves)
gr_actor_shots = .loword(GruntActorShots)
.assert QC_ENTITY_STRIDE = $200, error, "Grunt counter indexing uses the edict stride"

.ifdef PLAYABLE_E1M1_LINKED_QC_FIELDS
; Only the fixed E1M1/E1M2 rosters use these two words between the stock
; fields and the footing memo. Spawn always returns the separate DROP edict.
GR_NEXT = 390
GR_NEXT_POSE = GR_NEXT+2
.assert PLAYABLE_ACTOR_FIELD_END <= GR_NEXT && GR_NEXT_POSE+2 <= 394, error, "Roster links overlap edict data"
.assert QC_GRUNT_COUNT > 0 && QC_GRUNT_DROP-QC_GRUNT = QC_ENTITY_STRIDE*QC_GRUNT_COUNT, error, "Noncontiguous actor roster"
.assert QC_GRUNT_DROP+QC_ENTITY_STRIDE <= QC_EDICT_BYTES, error, "Missing scratch edict"
.assert QC_ENTRANCE_INIT_BYTES = 0 || QC_ENTRANCE_INIT_TARGET > QC_GRUNT_DROP, error, "Entrance overlaps roster"
.assert GSU_GRUNT_POSE_BYTES = 8, error, "Roster pose offset uses eight-byte records"
.endif

.if .defined(GR_NEXT) && .defined(QC_FIEND_FIRST) && .defined(PLAYABLE_GRUNT_DP)
; Each head covers 64 world units. Fold distant cells onto the same
; list and always test current edict coordinates before blocking a move.
GR_BIN_MASK = $003e
.assert QC_GRUNT > 0 && (QC_GRUNT & $ff) = 0, error, "Actor bins use zero as their end marker"
.pushseg
.segment "PLAYABLE_STREAM_CACHE"
GrBinHead:  .res GR_BIN_MASK+2
GrBinNext:  .res QC_GRUNT_COUNT*2
GrBinDirty: .res 2
.popseg

.macro GR_BIN_CHECK_POINTER transfer
        transfer
        and     #(QC_ENTITY_STRIDE-1)
        cmp     #QC_FIELD_ORIGIN
        bne     :+
        sta     f:GrBinDirty
:
.endmacro
.assert QC_FIELD_ORIGIN <> 0, error, "Origin offset doubles as a dirty flag"
.endif

; Builtins use QuakeC's current self, which may differ from the scheduled
; thinker during nested damage, pain, and death callbacks.
.macro GRUNT_FIELD op, field
        ldy     a:qcg+QC_GLOBAL_SELF
        op      a:qce+field,y
.endmacro

.macro GruntRebaseField field
        lda     a:qce+field,x
        jsr     GruntRebaseTime
        sta     a:qce+field,x
.endmacro
