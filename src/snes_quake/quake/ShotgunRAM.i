shotgun_shots:          .res 2
shotgun_pellets:        .res 2
shotgun_hits:           .res 2
shotgun_trace_fault:    .res 2
shotgun_impact_events:  .res 2
shotgun_sound_token:    .res 1
shotgun_flash:          .res 1
shotgun_view_shot:      .res 2
QC_WORD shot_clock
QC_WORD shot_rng
QC_WORD shot_yaw
QC_WORD shot_pitch
QC_WORD shot_pitch_sin
QC_WORD shot_pitch_cos
QC_WORD shot_yaw_sin
QC_WORD shot_yaw_cos
QC_WORD shot_effect_word
.ifdef QC_STOCK_AIM
QC_WORD aim_actor
QC_WORD aim_best
QC_WORD aim_score
QC_WORD aim_dot
QC_WORD aim_distance
aim_vector_wram: .res 6
.endif
.ifdef QC_IMPACT_ROW
IMPACT_EDICT_OFFSET = QC_PUSHER_FRACTION+2
.ifdef QC_CASTLE_FOG_ROW
; Castle shell edicts 4 and 5 hold the Ogre effects. Use 6–9 for impact
; records and the next shell edict for scratch, outside the full EXRAM bank.
IMPACT_FIRST_EDICT = 6
IMPACT_SCRATCH_EDICT = IMPACT_FIRST_EDICT+4
.export impact_active_wram:far
impact_active_wram = QuakeCEdicts+IMPACT_SCRATCH_EDICT*QC_ENTITY_STRIDE+IMPACT_EDICT_OFFSET
impact_active = .loword(impact_active_wram)
impact_next = impact_active+2
impact_message = impact_next+2
impact_style = impact_message+2
impact_origin = impact_style+2
impact_delta = impact_origin+6
.ifdef QC_OGRE_FIRST
gr_last_hit_actor = impact_delta+6
gr_last_hit_done = gr_last_hit_actor+2
gr_solid_head = gr_last_hit_done+2
gr_solid_burst = gr_solid_head+2
gr_burst_min = gr_solid_burst+2
gr_burst_max = gr_burst_min+6
gr_burst_valid = gr_burst_max+6
.assert (IMPACT_SCRATCH_EDICT+1)*QC_ENTITY_STRIDE <= QC_GRUNT, error, "impact state crosses the castle pickups"
.assert IMPACT_EDICT_OFFSET+42 <= QC_ENTITY_STRIDE, error, "impact scratch crosses an edict"
.else
.assert (IMPACT_SCRATCH_EDICT+1)*QC_ENTITY_STRIDE <= QC_GRUNT, error, "impact state crosses the castle pickups"
.assert IMPACT_EDICT_OFFSET+20 <= QC_ENTITY_STRIDE, error, "impact scratch crosses an edict"
.endif
.else
; The door, button and first two shell pickups reserve these E1M1 edicts.
IMPACT_FIRST_EDICT = 2
QC_WORD impact_active
QC_WORD impact_next
QC_WORD impact_message
QC_WORD impact_style
impact_origin = .loword(*)
        .res 6
impact_delta = .loword(*)
        .res 6
.if .defined(PLAYABLE_E1M1_TRACE_LAYOUT) && .defined(PLAYABLE_MAP_ID)
; Place E1M1 burst/solid-actor scratch in the unused tail of shell edict 6
; after GruntActorShots (402 + 42*2 = 486..507 < 512), preserving EXRAM layout.
.assert IMPACT_EDICT_OFFSET + QC_GRUNT_COUNT*2 + 22 <= QC_ENTITY_STRIDE, error, "E1M1 grunt burst scratch crosses shell edict 6"
gr_last_hit_actor = .loword(QuakeCEdicts + 6*QC_ENTITY_STRIDE + IMPACT_EDICT_OFFSET + QC_GRUNT_COUNT*2)
gr_last_hit_done  = gr_last_hit_actor + 2
gr_solid_head     = gr_last_hit_done + 2
gr_solid_burst    = gr_solid_head + 2
gr_burst_min      = gr_solid_burst + 2
gr_burst_max      = gr_burst_min + 6
gr_burst_valid    = gr_burst_max + 6
.endif
.endif
IMPACT_CAPACITY = 20
IMPACT_LIFE = 0
IMPACT_ROW = 2
IMPACT_POS = 4
IMPACT_DELTA = 10
IMPACT_REM = 16
IMPACT_RECORD = 22
; Place five records after the original fields and the two-byte pusher
; remainder. The last record ends exactly at the next edict boundary.
IMPACT_PER_EDICT = 5
IMPACT_END = 4*QC_ENTITY_STRIDE
.export impact_records_wram:far
impact_records_wram = QuakeCEdicts+IMPACT_FIRST_EDICT*QC_ENTITY_STRIDE+IMPACT_EDICT_OFFSET
impact_records = .loword(impact_records_wram)
.assert QC_EDICT_FIELD_BYTES <= QC_PUSHER_FRACTION, error, "stock fields overlap impact slots"
.assert IMPACT_EDICT_OFFSET+IMPACT_RECORD*IMPACT_PER_EDICT <= QC_ENTITY_STRIDE, error, "impact slots cross an edict"
.assert IMPACT_CAPACITY = 4*IMPACT_PER_EDICT, error, "unexpected impact pool geometry"
.endif
.ifdef QC_QUEUED_INPUT
axe_selected:          .res 2
axe_pending:           .res 2
axe_swings:            .res 2
axe_hits:              .res 2
.endif
.if !(.defined(PLAYABLE_LARGE_DISTANCE_CACHE) || .defined(PLAYABLE_E1M2_OBLIQUE_OPT))
shotgun_distance_cache = .loword(*)
        .res WALK_DISTANCE_CACHE_BYTES
.endif
ShotgunPlayer = QuakeCEdicts + QC_ENTITY_STRIDE
shot_player = .loword(ShotgunPlayer)
