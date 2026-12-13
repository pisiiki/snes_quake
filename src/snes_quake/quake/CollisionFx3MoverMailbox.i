; The stopped collision grant retires the previous painter's raster scratch.
; Keep commands, pending visits and live poses together in data RAM bank $71.
FX3_MOVER_TAIL_CONTROL = GSU_DATA_BASE + $8100
FX3_MOVER_TAIL_PENDING = GSU_DATA_BASE + $8160
FX3_MOVER_TAIL_POSES   = GSU_DATA_BASE + $8300
FX3_MOVER_RANK_BYTES   = 120
FX3_MOVER_POSE_BYTES   = FX3_MOVER_RANK_BYTES + 2 * 13

.assert FX3_MOVER_TAIL_CONTROL >= GSU_DATA_BASE + GSU_TEXTURE_ENDPOINT_STAGE_OFFSET, error, "Mover scratch starts below the endpoint arena"
.assert FX3_MOVER_TAIL_CONTROL + $54 <= FX3_MOVER_TAIL_PENDING, error, "Mover control overlaps pending visits"
.assert FX3_MOVER_TAIL_PENDING + $180 <= FX3_MOVER_TAIL_POSES, error, "Mover pending visits overlap poses"
.assert FX3_MOVER_TAIL_POSES + FX3_MOVER_POSE_BYTES <= GSU_DATA_BASE + GSU_SIN_OFFSET, error, "Mover poses overlap the sine table"
.assert PLAYABLE_WALK_MOVING_RANK_BYTES = FX3_MOVER_RANK_BYTES, error, "Mover rank layout changed"
.assert ^WalkMovingRanks = $7E && ^(WalkMovingRanks + FX3_MOVER_RANK_BYTES - 1) = $7E, lderror, "Mover rank DMA must fit in WRAM bank $7E"

.macro FX3_MOVER_TRANSLATION pose, table, slot
        lda     f:pose
        asl
        tax
        lda     f:table,x
        sta     f:FX3_MOVER_TAIL_POSES + FX3_MOVER_RANK_BYTES + 2 * slot
.endmacro

.macro FX3_MOVER_ENTRANCE_PROBE owner, pose, table, slot
        cpy     #owner
        bne     :+
        lda     a:w_entrance_probe_pose
        bra     :++
:       lda     f:pose
:       asl
        tax
        lda     f:table,x
        sta     f:FX3_MOVER_TAIL_POSES + FX3_MOVER_RANK_BYTES + 2 * slot
.endmacro

.macro FX3_MOVER_DELTA source, slot
        lda     f:source
        sta     f:FX3_MOVER_TAIL_POSES + FX3_MOVER_RANK_BYTES + 2 * slot
.endmacro

; Caller owns the stopped FX3 and the foreground DMA6/WRAM port.
; DBR is $7F. Preserve A/X/Y/P and publish fresh data for every launch.
WalkPublishFx3MoverMailbox:
        RW_assume a16i16
        php
        pha
        phx
        phy
        ; Reverse DMA reads the WRAM port and writes the idle FX3 RAM.
        lda     #.loword(WalkMovingRanks)
        sta     f:WMADDL
        lda     #.loword(FX3_MOVER_TAIL_POSES)
        sta     f:A1T6L
        lda     #FX3_MOVER_RANK_BYTES
        sta     f:DAS6L
        lda     #$8080
        sta     f:DMAP6
        RW      a8
        lda     #0
        sta     f:WMADDH
        lda     #^FX3_MOVER_TAIL_POSES
        sta     f:A1B6
        lda     #$40
        sta     f:MDMAEN
        RW      a16

        FX3_MOVER_TRANSLATION quakec_door_pose, QCDoorTranslations, 0
        FX3_MOVER_TRANSLATION quakec_button_pose, QCButtonTranslations, 1
        ldy     a:w_entrance_probe_owner
        FX3_MOVER_ENTRANCE_PROBE 2, quakec_entrance_pose0, QCEntrance0Translations, 2
        FX3_MOVER_ENTRANCE_PROBE 4, quakec_entrance_pose1, QCEntrance1Translations, 3
        FX3_MOVER_DELTA qc_sd_offsets + 44, 4
        FX3_MOVER_DELTA qc_sd_offsets + 46, 5
        FX3_MOVER_DELTA qc_sd_offsets + 48, 6
        FX3_MOVER_DELTA qc_exit_active_q4, 7
        FX3_MOVER_DELTA qc_exit_active_q4 + 2, 8
        FX3_MOVER_DELTA qc_exit_active_q4 + 26, 9
        FX3_MOVER_DELTA qc_exit_active_q4 + 28, 10
        FX3_MOVER_DELTA qc_exit_active_q4 + 30, 11
        FX3_MOVER_DELTA qc_exit_active_q4 + 32, 12
        ply
        plx
        pla
        plp
        rtl

.delmacro FX3_MOVER_DELTA
.delmacro FX3_MOVER_ENTRANCE_PROBE
.delmacro FX3_MOVER_TRANSLATION
