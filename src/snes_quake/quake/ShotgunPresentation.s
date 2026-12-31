; E1M1 has no replay mixer. Upload the stock gameplay samples at boot and send
; a nonblocking trigger on the same sound callback as the original game.
.import ShotgunSoundDriver, ShotgunBrr, QuakeMapAudio
.include "quake/GameplayAuxSound.i"
.include "Data/QuakeBSPDogAudio.i"

.if .defined(QC_DOG_FIRST) || .defined(QC_KNIGHT_ROSTER)
.assert !QC_HUB_ENABLED, error, "Monster cues share ARAM with START teleport audio"
.pushseg
.ifdef PLAYABLE_MAP_SOUND_SEEK
QUAKE_MONSTER_AUDIO_BYTES = PLAYABLE_MAP_SOUND_BYTES
.assert QUAKE_MONSTER_AUDIO_BYTES <= 2 * BSP_FRAME_STAGE_BYTES, error, "Monster sample exceeds boot staging buffer"
.else
.segment "BSP_CPU_MAP_SOUND"
QuakeMonsterAudio:
.ifdef QC_DOG_FIRST
        .incbin "Data/QuakeBSPDogAudio.brr", QC_WEAPON_AUDIO_BYTES
QUAKE_MONSTER_AUDIO_BYTES = QC_DOG_AUDIO_BYTES-QC_WEAPON_AUDIO_BYTES
.elseif .defined(QC_CAMPAIGN_ITEMS)
        .incbin "Data/QuakeBSPKnightAudio.brr", QC_WEAPON_AUDIO_BYTES
QUAKE_MONSTER_AUDIO_BYTES = QC_KNIGHT_AUDIO_BYTES
.else
        .incbin "Data/QuakeBSPKnightAudio.brr"
QUAKE_MONSTER_AUDIO_BYTES = QC_KNIGHT_AUDIO_BYTES
.endif
.assert *-QuakeMonsterAudio = QUAKE_MONSTER_AUDIO_BYTES, error, "Monster sample size changed"
.endif
.assert QuakeMapAudio+QUAKE_MONSTER_AUDIO_BYTES <= $FFC0, lderror, "Warm map audio overlaps the SPC IPL ROM"
.popseg
.endif
.ifdef QC_SSG_SOUND
.ifndef PLAYABLE_WEAPON_SOUND_SEEK
.pushseg
.segment "BSP_CPU_WEAPON_SOUND"
QuakeWeaponAudio:
.ifdef QC_DOG_FIRST
        .incbin "Data/QuakeBSPDogAudio.brr", 0, QC_WEAPON_AUDIO_BYTES
.elseif .defined(QC_KNIGHT_ROSTER)
        .incbin "Data/QuakeBSPKnightAudio.brr", 0, QC_WEAPON_AUDIO_BYTES
.else
        .incbin "Data/QuakeBSPWeaponAudio.brr"
.endif
SuperShotgunSample:
        .incbin "Data/QuakeBSPSuperShotgun.brr"
.assert *-SuperShotgunSample = QC_WEAPON_SLOT_BYTES, error, "Weapon voice transfer length changed"
.popseg
.endif
.endif

.ifdef BSP_START_ZOMBIE_COUNT
.pushseg
.ifdef PLAYABLE_MAP_SOUND_SEEK
QUAKE_MONSTER_AUDIO_BYTES = PLAYABLE_MAP_SOUND_BYTES
.assert QUAKE_MONSTER_AUDIO_BYTES <= 2 * BSP_FRAME_STAGE_BYTES, error, "START voice upload exceeds boot staging buffer"
.else
.segment "BSP_CPU_MAP_SOUND"
QuakeMonsterAudio:
        .incbin "Data/QuakeBSPTeleportArrival.brr"
StartResidentZombieVoice:
        .incbin "Data/QuakeBSPZombieIdle.brr"
.assert *-StartResidentZombieVoice = START_ZOMBIE_BRR_BYTES, error, "Zombie sample size changed"
.ifdef BSP_START_TORCH_SMALL_END
StartResidentFire:
        .incbin "Data/QuakeBSPStartFire.brr"
.assert *-StartResidentFire = START_TORCH_BRR_BYTES, error, "START fire sample size changed"
.endif
QUAKE_MONSTER_AUDIO_BYTES = *-QuakeMonsterAudio
.endif
.assert QUAKE_MONSTER_AUDIO_BYTES <= QC_MAP_AUDIO_BYTES, error, "START voice upload escapes the common map slot"
.popseg
.endif

.if .defined(PLAYABLE_MAP_ID) && .defined(BSP_START_TORCH_SMALL_END)
.include "Data/QuakeBSPStartLeafAudio.i"
.import GruntBrr0, AxeSwingBrr, LiftButtonBrr, Gasp1Brr
.assert GruntBrr0+START_WATER_BRR_BYTES <= AxeSwingBrr, lderror, "START water overlaps common axe cues"
.assert LiftButtonBrr+START_WIND_BRR_BYTES <= Gasp1Brr, lderror, "START wind overlaps common gasp cues"
; Both samples fit the idle boot framebuffer. It is rendered only after init.
.assert START_WATER_BRR_BYTES <= BSP_FRAME_STAGE_BYTES, error, "Water BRR exceeds boot scratch"
.assert START_WIND_BRR_BYTES <= BSP_FRAME_STAGE_BYTES, error, "Wind BRR exceeds boot scratch"
.macro StartSoundUpload Dest, Seek, Count
        RW_push set:a16i16
        ldy     #((Seek) >> 24)
        jsl     PlayableCopyInlineExtended
        .faraddr (Seek) & $FFFFFF
        .faraddr StagedFrame0
        .word   Count
        RW_pull
        jsr     StartSoundEnterIpl
        SMP_exec Dest, StagedFrame0, Count, ShotgunSoundDriver
.endmacro
.endif

.ifdef PLAYABLE_SMPCODE_SEEK
.macro SmpExecFromArchive Dest, RelOffset, Count
        RW_assume a8i16
        RW      a16
        lda     #.loword(PLAYABLE_SMPCODE_SEEK + 2 * (RelOffset))
        sta     playable_archive_seek
        lda     #.hiword(PLAYABLE_SMPCODE_SEEK + 2 * (RelOffset))
        sta     playable_archive_seek+2
        RW      a8
        ldy     #(Dest)
        ldx     #(Count)
        jsr     SmpExecArchiveHelper
.endmacro
.endif

.ifdef PLAYABLE_WEAPON_SOUND_SEEK
.macro SmpExecWeaponFromArchive Dest, Count
        RW_assume a8i16
        RW      a16
        lda     #.loword(PLAYABLE_WEAPON_SOUND_SEEK)
        sta     playable_archive_seek
        lda     #.hiword(PLAYABLE_WEAPON_SOUND_SEEK)
        sta     playable_archive_seek+2
        RW      a8
        ldy     #(Dest)
        ldx     #(Count)
        jsr     SmpExecArchiveHelper
.endmacro
.endif

.pushseg
.segment "BSP_CPU_WALK_RUN"
ShotgunSoundInit:
        RW_assume a16i16
        RW_push set:a8i16
.ifdef PLAYABLE_MAP_ID
        lda     #0
        sta     f:$002007               ; Drop an old map's MSU effect on reload.
        ; The driver and all common cues survive a warm level load.
        lda     SMPIO0
        cmp     #$a5
        bne     @ColdUpload
        lda     SFX_nmitimen
        and     #$7f
        sta     NMITIMEN
        bra     @UploadMapAudio
@ColdUpload:
.endif
        lda     SFX_nmitimen
        and     #$7f
        sta     NMITIMEN
        SMP_ready
.ifdef PLAYABLE_SMPCODE_SEEK
        SmpExecFromArchive __SMPCODE_RUN__, 0, __SMPCODE_SIZE__
.else
        SMP_exec __SMPCODE_RUN__, BSP_CPU_CODE_ADDRESS(__SMPCODE_LOAD__), __SMPCODE_SIZE__, ShotgunSoundDriver
.endif
@Ready:
        lda     SMPIO0
        cmp     #$a5
        bne     @Ready
.if .defined(QUAKE_MONSTER_AUDIO_BYTES) || .defined(PLAYABLE_MAP_ID)
  ; ca65 evaluates logical negation after AND. Test each absent payload
  ; separately so a cold E1M2 boot replaces START's resident samples.
  .ifndef QUAKE_MONSTER_AUDIO_BYTES
    .ifndef QC_SSG_SOUND
        bra     @Resume
    .endif
  .endif
@UploadMapAudio:
        ; Reenter IPL for the one level-specific sample range. Common
        ; sample pointers and playback code stay in ARAM.
        lda     #GAMEPLAY_SAMPLE_IPL
        sta     SMPIO2
        lda     SMPIO3
        inc
        sta     SMPIO3
        SMP_ready
  .ifdef QUAKE_MONSTER_AUDIO_BYTES
    .ifdef QC_SSG_SOUND
      .ifdef PLAYABLE_WEAPON_SOUND_SEEK
        SmpExecWeaponFromArchive ShotgunBrr, QC_WEAPON_AUDIO_BYTES
      .else
        SMP_exec ShotgunBrr, BSP_CPU_CODE_ADDRESS(QuakeWeaponAudio), QC_WEAPON_AUDIO_BYTES, ShotgunSoundDriver
      .endif
    .else
        ; Restore the full-bandwidth shotgun when switching from E1M1. Its
        ; ROM bytes belong to the common cold image, shared by every map.
.ifdef PLAYABLE_SMPCODE_SEEK
        SmpExecFromArchive ShotgunBrr, ShotgunBrr-__SMPCODE_RUN__, QC_STOCK_SHOT_BYTES
.else
        SMP_exec ShotgunBrr, BSP_CPU_CODE_ADDRESS(__SMPCODE_LOAD__)+(ShotgunBrr-__SMPCODE_RUN__), QC_STOCK_SHOT_BYTES, ShotgunSoundDriver
.endif
    .endif
:       lda     SMPIO0
        cmp     #$a5
        bne     :-
        lda     #GAMEPLAY_SAMPLE_IPL
        sta     SMPIO2
        lda     SMPIO3
        inc
        sta     SMPIO3
.ifdef PLAYABLE_MAP_SOUND_SEEK
        jsr     StageMapAudioFromArchive
        SMP_ready
        SMP_exec QuakeMapAudio, StagedFrame0, QUAKE_MONSTER_AUDIO_BYTES, ShotgunSoundDriver
.else
        SMP_ready
        SMP_exec QuakeMapAudio, BSP_CPU_CODE_ADDRESS(QuakeMonsterAudio), QUAKE_MONSTER_AUDIO_BYTES, ShotgunSoundDriver
.endif
  .elseif .defined(QC_SSG_SOUND)
    .ifdef PLAYABLE_WEAPON_SOUND_SEEK
        SmpExecWeaponFromArchive ShotgunBrr, QC_WEAPON_AUDIO_BYTES
    .else
        SMP_exec ShotgunBrr, BSP_CPU_CODE_ADDRESS(QuakeWeaponAudio), QC_WEAPON_AUDIO_BYTES, ShotgunSoundDriver
    .endif
  .else
.ifdef PLAYABLE_SMPCODE_SEEK
        SmpExecFromArchive ShotgunBrr, ShotgunBrr-__SMPCODE_RUN__, QC_WEAPON_AUDIO_BYTES+QC_ARRIVAL_AUDIO_BYTES
.else
        SMP_exec ShotgunBrr, BSP_CPU_CODE_ADDRESS(__SMPCODE_LOAD__)+(ShotgunBrr-__SMPCODE_RUN__), QC_WEAPON_AUDIO_BYTES+QC_ARRIVAL_AUDIO_BYTES, ShotgunSoundDriver
.endif
  .endif
@MapAudioReady:
        lda     SMPIO0
        cmp     #$a5
        bne     @MapAudioReady
.endif
.ifdef PLAYABLE_START_LEAF_AUDIO_SEEK
        jsl     StartSoundUploadSamples
:       lda     SMPIO0
        cmp     #$a5
        bne     :-
.endif
@Resume:
        lda     SMPIO3
        sta     f:shotgun_sound_token
.if .defined(PLAYABLE_MAP_ID) && .defined(QC_E1M1_TELEPORT)
        jsl     IndustrialInit
.endif
        lda     SFX_nmitimen
        sta     NMITIMEN
@Return:
        RW_pull
        rtl

.ifdef PLAYABLE_MAP_SOUND_SEEK
StageMapAudioFromArchive:
        RW_assume a8i16
        RW      a16
        lda     #.loword(PLAYABLE_MAP_SOUND_SEEK)
        sta     playable_archive_seek
        lda     #.hiword(PLAYABLE_MAP_SOUND_SEEK)
        sta     playable_archive_seek+2
        lda     #.loword(StagedFrame0)
        sta     PlayableCopyDestination
        lda     #QUAKE_MONSTER_AUDIO_BYTES
        sta     PlayableCopyLength
        jsl     PlayableSeekExclusiveLong
        ldx     #0
        RW      a8
        lda     #^StagedFrame0
        sta     PlayableCopyDestination+2
        jsl     PlayableCopyKernel
        bcs     :+
        lda     #3
        jml     PlayableArchiveFatal
:
        stz     playable_archive_busy
        rts
.endif

.ifdef PLAYABLE_SMPCODE_SEEK
; Stream X bytes from playable_archive_seek (paired MSU-1 archive) directly
; into SMP RAM at Y via the IPL boot protocol, then jump to ShotgunSoundDriver.
SmpExecArchiveHelper:
        RW_assume a8i16
        phx
        phy
        RW      a16
        jsl     PlayableSeekExclusiveLong
        RW      a8
        ply
        sty     SMPIO2
        ldy     #$bbaa
:       cpy     SMPIO0
        bne     :-
        lda     #$cc
        sta     SMPIO1
        sta     SMPIO0
:       cmp     SMPIO0
        bne     :-
        plx
        ldy     #$0000
@Byte:  lda     f:$002001
        sta     SMPIO1
        lda     f:$002001               ; Discard paired archive byte.
        tya
        sta     SMPIO0
:       cmp     SMPIO0
        bne     :-
        iny
        dex
        bne     @Byte
        ldy     #ShotgunSoundDriver
        sty     SMPIO2
        stz     SMPIO1
        lda     SMPIO0
        inc     a
        inc     a
        sta     SMPIO0
:       cmp     SMPIO0
        bne     :-
        stz     playable_archive_busy
        rts
.endif

.ifdef PLAYABLE_START_LEAF_AUDIO_SEEK
.pushseg
.segment "CODE"
StartSoundUploadSamples:
        RW_assume a8i16
        ; START has no live grunt or lift cues. The switch path restores the
        ; shared cold image before loading another module.
        StartSoundUpload GruntBrr0, PLAYABLE_START_LEAF_AUDIO_SEEK, START_WATER_BRR_BYTES
        StartSoundUpload LiftButtonBrr, PLAYABLE_START_LEAF_AUDIO_SEEK+2*START_WATER_BRR_BYTES, START_WIND_BRR_BYTES
        rtl

StartSoundEnterIpl:
        RW_assume a8i16
:       lda     SMPIO0
        cmp     #$a5
        bne     :-
        lda     #GAMEPLAY_SAMPLE_IPL
        sta     SMPIO2
        lda     SMPIO3
        inc
        sta     SMPIO3
        SMP_ready
        rts
.popseg
.endif

.segment "CODE"

; Port 1 echoes the full command. Its low five bits distinguish repeated
; events with the same selector. QuakeC counts the event before routing it.
; Gameplay events and restart callers can enter with different A widths.
GameplayPlayAuxSound:
        php
        sep     #$20
        RW_assume a8i16
        pha
        lda     f:SMPIO1
        inc
        and     #GAMEPLAY_AUX_TOKEN
        ora     1,s
        sta     f:SMPIO1
        pla
        plp
        rtl

GameplayPlaySoundLong:
        php
        sep     #$20
        RW_assume a8i16
.if .defined(PLAYABLE_MAP_ID) && .defined(QC_E1M1_TELEPORT)
        pha
        jsl     IndustrialPrepareSound
        pla
.endif
        sta     f:SMPIO2
        lda     f:shotgun_sound_token
        inc
        sta     f:shotgun_sound_token
        sta     f:SMPIO3
        plp
        rtl

; VBlank applies a short warm flash independently of a fresh FX3 frame.
; The runtime menu owns color math while it is open.
ShotgunVBlank:
        RW_assume a8i16
        lda     runtime_menu_open
        ora     runtime_menu_open+1
        bne     @Menu
        lda     f:grunt_damage_flash_wram
        beq     @ShotFlash
.if .defined(PLAYABLE_MAP_ID) .and .defined(QC_POWERUP_COUNT)
        jsl     StatusHudFaceDamage
.endif
        dec
        sta     f:grunt_damage_flash_wram
        beq     ShotgunClearFlashColor
.ifdef PLAYABLE_WEAPON_OBJ
        lda     #WEAPON_OBJ_DAMAGE_TINT
        sta     weapon_obj_tint_effect
.else
        stz     CGSWSEL
        lda     #CDAT_GREEN
        sta     COLDATA
        lda     #CDAT_RED | 10
        sta     COLDATA
        lda     #CG_BG1_ON | CG_BG2_ON
        sta     CGADSUB
.endif
        rts
@ShotFlash:
        lda     f:shotgun_flash
.ifdef PLAYABLE_WEAPON_OBJ
        beq     ShotgunClearFlashColor
.else
        beq     @Done
.endif
        dec
        sta     f:shotgun_flash
        beq     ShotgunClearFlashColor
.ifdef PLAYABLE_WEAPON_OBJ
        lda     #WEAPON_OBJ_SHOT_TINT
        sta     weapon_obj_tint_effect
.else
        stz     CGSWSEL
        lda     #CDAT_RED | 8
        sta     COLDATA
        lda     #CDAT_GREEN | 4
        sta     COLDATA
        lda     #CG_BG1_ON | CG_BG2_ON
        sta     CGADSUB
.endif
.ifndef PLAYABLE_WEAPON_OBJ
@Done:
.endif
        rts
@Menu:
        lda     #0
        sta     f:shotgun_flash
        sta     f:grunt_damage_flash_wram
.ifdef PLAYABLE_WEAPON_OBJ
        stz     weapon_obj_tint_effect
.endif
.ifdef PLAYABLE_MAP_ID
        bra     ShotgunResetFixedColor
.else
        ; The standalone menu owns the fixed color until it closes.
        rts
.endif
ShotgunClearFlashColor:
.ifdef PLAYABLE_WEAPON_OBJ
.ifdef QC_POWERUP_COUNT
        lda     f:QuakeCItemsHigh
        bit     #QC_POWERUP_0_ITEM_HIGH
        beq     :+
        lda     #WEAPON_OBJ_QUAD_TINT
        sta     weapon_obj_tint_effect
        rts
.if QC_POWERUP_COUNT > 1
:       bit     #QC_POWERUP_1_ITEM_HIGH
        beq     :+
        lda     #WEAPON_OBJ_SUIT_TINT
        sta     weapon_obj_tint_effect
        rts
.endif
:
.endif
        stz     weapon_obj_tint_effect
        rts
.else
        stz     CGADSUB
        lda     #RUNTIME_MENU_COLOR_WINDOW_CLOSED
        sta     CGSWSEL
.endif
ShotgunResetFixedColor:
        lda     #$e0
        sta     COLDATA
        rts
.popseg

.include "quake/IndustrialSound.s"
