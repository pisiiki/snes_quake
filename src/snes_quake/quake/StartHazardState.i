; START-only state inside the ordinary level reset range.
START_FIREBALL_RECORD = 14
START_FIREBALL_LIFE = 12
START_FIREBALL_CAPACITY = 2*QC_START_FIREBALL_EMITTERS
START_LAVA_VIEW_TINT = $20

QC_WORD start_lava_walk_level
QC_WORD start_lava_level
QC_WORD start_lava_wet
QC_WORD start_lava_wait
QC_WORD start_lava_damage_events
StartViewLavaPalette: .res 2
QC_WORD start_fireball_phase
QC_WORD start_fireball_rng
QC_WORD start_fireball_spawned
QC_WORD start_fireball_player_hits
QC_WORD start_fireball_world_hits
QC_WORD start_fireball_expired
QC_WORD start_fireball_slot
QC_WORD start_fireball_emitter
QC_WORD start_fireball_delay
QC_WORD start_lava_sample_tick
StartLavaPoint: .res 6
StartLavaDot: .res 4
StartLavaEye: .res 2
StartLavaProbeLevel: .res 2
StartFireballWalkSave: .res 12
StartFireballEmitters: .res 2*QC_START_FIREBALL_EMITTERS
StartFireballs: .res START_FIREBALL_RECORD*START_FIREBALL_CAPACITY
