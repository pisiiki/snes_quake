; Four stationary loops share the existing DSP mixer. The original V0/V2
; foreground packets stay in the common cartridge image and retain their pitch.
; Only E1M1 replaces their previously permanent SPC sample regions.
.if .defined(PLAYABLE_MAP_ID) && .defined(QC_E1M1_TELEPORT)
.include "Data/QuakeIndustrialAmbient.i"
.import IndustrialBulkImage
.importzp IndustrialBulkSize
.import IndustrialCompBrr, IndustrialDroneBrr, IndustrialLightBrr, IndustrialSparkBrr
.import ShotgunDirectory, ShellPickupBrr, LandBrr, JumpBrr, SecretBrr, LiftButtonBrr
.import weapon_data
.import GruntBrr0, GruntBrr1, GruntBrr2, GruntBrr3, GruntBrr4, GruntBrr5
.import AxeSwingBrr, AxeWallBrr, TalkBrr, Swim1Brr, Swim2Brr, LandHardBrr, LandWaterBrr
INDUSTRIAL_SLOT_COUNT = 4
INDUSTRIAL_LIFT_BYTES = 2556 + 3348 + 3249
INDUSTRIAL_GASP1_BYTES = 1773
INDUSTRIAL_GASP2_BYTES = 2682
INDUSTRIAL_HEALTH_SMALL_BYTES = 1377
INDUSTRIAL_HEALTH_LARGE_BYTES = 1620
IndustrialGasp1Brr = LiftButtonBrr + INDUSTRIAL_LIFT_BYTES
IndustrialGasp2Brr = IndustrialGasp1Brr + INDUSTRIAL_GASP1_BYTES
IndustrialHealthSmallBrr = IndustrialGasp2Brr + INDUSTRIAL_GASP2_BYTES
IndustrialHealthLargeBrr = IndustrialHealthSmallBrr + INDUSTRIAL_HEALTH_SMALL_BYTES
IndustrialSlot3Brr = IndustrialGasp1Brr + INDUSTRIAL_FOREGROUND_CAPACITY
.assert LandBrr - LiftButtonBrr = INDUSTRIAL_LIFT_BYTES + INDUSTRIAL_GASP1_BYTES + INDUSTRIAL_GASP2_BYTES + INDUSTRIAL_HEALTH_SMALL_BYTES + INDUSTRIAL_HEALTH_LARGE_BYTES, lderror, "Cold lift/gasp/health BRR span changed"
.assert IndustrialCompBrr+INDUSTRIAL_BYTES_0 <= IndustrialSparkBrr, lderror, "Computer loop overlaps sparks"
.assert IndustrialSparkBrr+INDUSTRIAL_BYTES_3 <= SecretBrr, lderror, "Sparks escape the V0 region"
.assert IndustrialLightBrr+INDUSTRIAL_BYTES_2 <= LiftButtonBrr, lderror, "Lamp loop escapes the V2 region"
.assert IndustrialDroneBrr+INDUSTRIAL_BYTES_1 <= ShotgunBrr, lderror, "Drone overlaps weapon audio"
.assert IndustrialSlot3Brr+INDUSTRIAL_FOREGROUND_CAPACITY <= IndustrialHealthLargeBrr, lderror, "Fourth foreground slot overlaps resident large health audio"
.assert INDUSTRIAL_GASP1_BYTES <= INDUSTRIAL_FOREGROUND_CAPACITY, error, "Low-air gasp exceeds foreground slot"
.assert INDUSTRIAL_GASP2_BYTES <= INDUSTRIAL_FOREGROUND_CAPACITY, error, "Empty-air gasp exceeds foreground slot"
.assert INDUSTRIAL_HEALTH_SMALL_BYTES <= INDUSTRIAL_FOREGROUND_CAPACITY, error, "Small health fallback exceeds foreground slot"
.pushseg
.segment "LORAM"
industrial_slot0: .res 1
industrial_slot1: .res 1
industrial_slot2: .res 1
industrial_slot3: .res 1
industrial_voice0_slot: .res 1
industrial_voice2_slot: .res 1
industrial_victim: .res 2
industrial_aux_active: .res 2
industrial_request: .res 1
industrial_dest: .res 2
industrial_bytes: .res 2
industrial_wave: .res 2
industrial_source: .res 2
industrial_mask: .res 1
industrial_packet: .res 1
industrial_offset: .res 4
industrial_left: .res 8
industrial_right: .res 8
industrial_previous: .res 8
industrial_delta: .res 6
industrial_square: .res 2
industrial_gain: .res 2
industrial_spot: .res 2
industrial_pan: .res 2
industrial_update: .res 2
.segment "BSP_CPU_WALK_RUN"
.macro PUBLISH_INDUSTRIAL_TOKEN
        lda     f:shotgun_sound_token
        inc
        sta     f:shotgun_sound_token
        sta     f:SMPIO3
:       cmp     f:SMPIO3
        bne     :-
.endmacro
; X and Y are preserved. Each input byte is consumed before its matching echo.
IndustrialCommand:
        pha                             ; Let an earlier nonblocking foreground command reach SPC.
        lda     f:shotgun_sound_token
:       cmp     f:SMPIO3
        bne     :-
        pla
IndustrialSend:
        RW_assume a8i16
        sta     f:SMPIO2
        PUBLISH_INDUSTRIAL_TOKEN
        rts

.pushseg
.segment "CODE"
; A is the Q3 distance, Y the Q3 cutoff, and the sample is on the stack.
E1M1SendGruntSound:
        RW_assume a16i16
        sta     f:WRDIVL
        ldx     #100                    ; 8000/80 Q3 units per DSP gain step.
        cpy     #500*8
        bne     :+
        ldx     #50
:       txa
        RW      a8
        sta     f:WRDIVB
        RW      a16
        pla
        tax                             ; The divider settles during the stack restore.
        RW      a8
        lda     #$50
        sec
        sbc     f:RDDIVL
        pha
        txa
        pha
        jsl     IndustrialPrepareSound  ; Only audible cues can occupy the BRR cache.
        lda     #GAMEPLAY_INDUSTRIAL_GAIN
        jsl     IndustrialCommandFar
        lda     #0                     ; V0 DSP register base.
        jsl     IndustrialSendFar
        pla
        jsl     IndustrialSendFar
        lda     #0                     ; 4 kHz sample pitch ($0200).
        jsl     IndustrialSendFar
        lda     #2
        jsl     IndustrialSendFar
        pla
        jsl     IndustrialSendCenteredGainFar
        lda     #GAMEPLAY_V0_GAIN_ONESHOT
        jsl     IndustrialSendFar
        RW      a16
        rtl
.popseg

IndustrialHeader:
        RW_assume a8i16
        sta     f:industrial_mask
        lda     #GAMEPLAY_TRANSFER_SAMPLE
        jsr     IndustrialCommand
        .repeat 4, I
        lda     f:industrial_dest+I
        jsr     IndustrialSend
        .endrepeat
        lda     f:industrial_mask
        jmp     IndustrialSend
IndustrialWaitMSU:
        RW_assume a8i16
:       lda     f:$002000
        bmi     :-
        rts
IndustrialInit:
        RW_assume a8i16
        phx
        phy
        jsl     IndustrialInstallBulk
        RW      a16
        lda     #0
        sta     f:industrial_slot0
        sta     f:industrial_slot2
        sta     f:industrial_voice0_slot
        sta     f:industrial_aux_active
        lda     #32                    ; Checked QPL1 header's ambient-bank pointer.
        sta     f:$002000
        lda     #0
        sta     f:$002002
        RW      a8
        jsr     IndustrialWaitMSU
        .repeat 4, I
        lda     f:$002001
        sta     f:industrial_offset+I
        .endrepeat
        RW      a16
        lda     f:industrial_offset
        sta     f:$002000
        lda     f:industrial_offset+2
        sta     f:$002002
        lda     #0
        sta     f:industrial_wave
        RW      a8
        jsr     IndustrialWaitMSU
@Wave:
        RW      a16
        lda     f:industrial_wave
        tax
        lda     f:IndustrialAddresses,x
        sta     f:industrial_dest
        lda     f:IndustrialSizes,x
        sta     f:industrial_bytes
        tay
        RW      a8
        lda     #0
        jsr     IndustrialHeader
@Data:  lda     f:$002001
        sta     f:industrial_packet
        eor     f:$002001
        cmp     #$ff
        beq     :+
        lda     #3
        jml     PlayableArchiveFatal
:       lda     f:industrial_packet
        jsr     IndustrialSend
        dey
        bne     @Data
        RW      a16
        lda     f:industrial_wave
        inc
        inc
        sta     f:industrial_wave
        cmp     #8
        bcc     @Wave
        ldx     #ShotgunDirectory+4
        ldy     #10*4
        lda     #ShellPickupBrr
        jsl     IndustrialDirectoryRange
        ldx     #ShotgunDirectory+13*4
        ldy     #3*4
        lda     #LandBrr
        jsl     IndustrialDirectoryRange
        ldx     #ShotgunDirectory+23*4
        ldy     #3*4
        lda     #LandBrr
        jsl     IndustrialDirectoryRange
        RW      a8
        ply
        plx
        rtl
IndustrialAddresses:
        .word IndustrialCompBrr, IndustrialDroneBrr, IndustrialLightBrr, IndustrialSparkBrr
IndustrialSizes:
        .word INDUSTRIAL_BYTES_0, INDUSTRIAL_BYTES_1, INDUSTRIAL_BYTES_2, INDUSTRIAL_BYTES_3

; Fill the first empty slot. Otherwise keep the packets that cost more
; to reload, evicting the last slot in a tie as before. Return the slot in X.
IndustrialPickVictim:
        RW_assume a8i16
        ldx     #0
        ldy     #$ffff
@Pick:  txa
        inc
        cmp     f:industrial_voice2_slot
        beq     @NextVictim
        lda     f:industrial_slot0,x
        beq     @Done
        phx
        RW      a16
        jsr     IndustrialCachedPacketCount
        plx
        phy
        cmp     1,s
        bcc     @Victim
        beq     @Victim
        ply
        bra     @CompareDone
@Victim:
        ply
        tay
        txa
        sta     f:industrial_victim
@CompareDone:
        RW      a8
@NextVictim:
        inx
        cpx     #INDUSTRIAL_SLOT_COUNT
        bcc     @Pick
        RW      a16
        lda     f:industrial_victim
        tax
        RW      a8
@Done:  rtl

IndustrialCachedPacketCount:
        RW_assume a16i16
        and     #$00ff
        dec
        asl
        asl
        tax
        lda     f:IndustrialForeground+2,x
        rts

.pushseg
.segment "BSP_CPU_WALK_RESUME"
; V2 may claim either low slot, excluding the one V0 is playing. Once
; assigned, only V2 may change that slot until the next map initialization.
IndustrialPrepareSound:
        RW_assume a8i16
        cmp     #1
        bcc     @Done
        cmp     #11
        bcs     @Done
        phx
        phy
        sta     f:industrial_request
        ldx     #INDUSTRIAL_SLOT_COUNT-1
@Find:  txa
        inc
        cmp     f:industrial_voice2_slot
        beq     @NextHit
        lda     f:industrial_request
        cmp     f:industrial_slot0,x
        beq     @Selected
@NextHit:
        dex
        bpl     @Find
        jsl     IndustrialPickVictim
@Selected:
        txa
        inc
        sta     f:industrial_voice0_slot
        lda     #1                     ; Release the old V0 before replacing its packet.
        bra     IndustrialPrepareSelectedSlot
@Done:  rtl

IndustrialPrepareBody:
        RW_assume a8i16
        cmp     #$c0
        bcs     @Land
        .repeat 6
        lsr
        .endrepeat
        bra     @Body
@Land:  .repeat 4
        lsr
        .endrepeat
        sec
        sbc     #9                     ; $C/$D/$E become indices 3/4/5.
@Body:  clc
        adc     #11                    ; V2 packets follow the ten V0 packets.
        phx
        phy
        sta     f:industrial_request
        ldx     #0
        lda     f:industrial_voice2_slot
        bne     @KeepSlot
        lda     f:industrial_voice0_slot
        cmp     #2
        beq     @Selected
        bra     @SlotOne
@KeepSlot:
        cmp     #2
        bne     @Selected
@SlotOne:
        inx
@Selected:
        txa
        inc
        sta     f:industrial_voice2_slot
        lda     #4

IndustrialPrepareSelectedSlot:
        pha
        lda     f:industrial_request
        cmp     f:industrial_slot0,x
        beq     @Done
        sta     f:industrial_slot0,x
        cpx     #2
        bcc     :+
        lda     f:industrial_aux_active-2,x
        beq     :+
        ora     1,s
        sta     1,s
        lda     #0
        sta     f:industrial_aux_active-2,x
:       RW      a16
        txa
        asl
        tax
        lda     f:IndustrialSlotAddresses,x
        pha
        ; A miss has a new SRCN, so neither foreground voice is reading
        ; this directory entry. Update it before entering the bulk transfer.
        lda     f:industrial_request
        and     #$ff
        dec
        tax
        lda     f:IndustrialDirectoryOffsets,x
        and     #$ff
        clc
        adc     #ShotgunDirectory
        tax
        ldy     #4
        pla
        jsl     IndustrialDirectoryRange
        lda     f:industrial_source
        sta     f:industrial_dest
        lda     f:industrial_request
        and     #$ff
        dec
        asl
        asl
        tax
        RW      a8
        pla
        jml     IndustrialLoadForeground
@Done:
        pla
        ply
        plx
        rtl

.macro INDUSTRIAL_FOREGROUND_SLOT Address
        ; The warm map bank may extend well past the common cold image.
  .ifdef QUAKE_MONSTER_AUDIO_BYTES
        .assert (Address+INDUSTRIAL_FOREGROUND_CAPACITY <= QuakeMapAudio) .or (Address >= QuakeMapAudio+QUAKE_MONSTER_AUDIO_BYTES), lderror, "Foreground cache overlaps resident map audio"
  .endif
        .assert Address+INDUSTRIAL_FOREGROUND_CAPACITY <= $ffc0, lderror, "Foreground cache overlaps the SPC IPL ROM"
        .word Address
.endmacro

IndustrialSlotAddresses:
        INDUSTRIAL_FOREGROUND_SLOT ShellPickupBrr
        INDUSTRIAL_FOREGROUND_SLOT LandBrr
        INDUSTRIAL_FOREGROUND_SLOT IndustrialGasp1Brr
        INDUSTRIAL_FOREGROUND_SLOT IndustrialSlot3Brr
IndustrialDirectoryOffsets:
        .byte 4, 8, 12, 16, 20, 24, 28, 32, 36, 40
        .byte 13*4, 14*4, 15*4, 23*4, 24*4, 25*4

IndustrialDirectoryRange:
        RW_assume a16i16
        sta     f:industrial_source
        txa
        sta     f:industrial_dest
        tya
        sta     f:industrial_bytes
        RW      a8
        lda     #0
        jsl     IndustrialHeaderFar
@Pointer:
        lda     f:industrial_source
        jsl     IndustrialSendFar
        lda     f:industrial_source+1
        jsl     IndustrialSendFar
        dey
        dey
        bne     @Pointer
        RW      a16
        rtl
.popseg

.ifndef PLAYABLE_SMPCODE_SEEK
IndustrialColdImage = BSP_CPU_CODE_ADDRESS(__SMPCODE_LOAD__)
.endif
IndustrialHeaderFar:
        jsr     IndustrialHeader
        rtl
IndustrialCommandFar:
        jsr     IndustrialCommand
        rtl
IndustrialSendCenteredGainFar:
        pha
        jsr     IndustrialSend
        pla
        jsr     IndustrialSend
        rtl
IndustrialSendFar:
        jsr     IndustrialSend
        rtl

.pushseg
.segment "BSP_CPU_BRR_INSTALL"
IndustrialInstallBulk:
        RW_assume a8i16
        RW      a16
        lda     #GAMEPLAY_TRANSFER_BULK_RUN
        sta     f:industrial_dest
        lda     #IndustrialBulkSize
        sta     f:industrial_bytes
        tay
        ldx     #0
        RW      a8
        lda     #0
        jsl     IndustrialHeaderFar
@Byte:  lda     f:IndustrialBulkImage,x
        jsl     IndustrialSendFar
        inx
        dey
        bne     @Byte
        rtl
.popseg

.pushseg
.segment "BSP_CPU_BRR_BULK"
IndustrialLoadForeground:
        RW_assume a8i16
        sta     f:industrial_mask
        RW      a16
        lda     f:IndustrialForeground+2,x
        tay
        asl
        clc
        adc     f:IndustrialForeground+2,x
        sta     f:industrial_bytes
        lda     f:IndustrialForeground,x
        tax
.ifdef PLAYABLE_SMPCODE_SEEK
        lda     #.loword(PLAYABLE_SMPCODE_SEEK)
        sta     f:industrial_offset
        lda     #.hiword(PLAYABLE_SMPCODE_SEEK)
        sta     f:industrial_offset+2
.endif
        RW      a8
        jsr     IndustrialLoadBulkCommon
        ply
        plx
        rtl

.ifdef PLAYABLE_WEAPON_SOUND_SEEK
.assert QC_WEAPON_SLOT_BYTES .mod 3 = 0, error, "Weapon slot length must be divisible by 3"
.pushseg
.segment "BSP_CPU_WALK_RUN"
IndustrialLoadWeaponBulk:
        RW_assume a16i16
        phx
        phy
        pha
        lda     #weapon_data
        sta     f:industrial_dest
        lda     #QC_WEAPON_SLOT_BYTES
        sta     f:industrial_bytes
        lda     #.loword(PLAYABLE_WEAPON_SOUND_SEEK)
        sta     f:industrial_offset
        lda     #.hiword(PLAYABLE_WEAPON_SOUND_SEEK)
        sta     f:industrial_offset+2
        pla
        beq     @SeekNail
        ldx     #QC_WEAPON_AUDIO_BYTES
        bra     @SeekReady
@SeekNail:
        ldx     #QC_NAIL_AUDIO_OFFSET_0
@SeekReady:
        ldy     #(QC_WEAPON_SLOT_BYTES / 3)
        RW_push set:a8i16
        lda     #$01
        sta     f:industrial_mask
        jsl     IndustrialLoadBulkCommonFar
        RW_pull
        ply
        plx
        rtl
.popseg
.endif

IndustrialLoadBulkCommonFar:
        jsr     IndustrialLoadBulkCommon
        rtl

IndustrialLoadBulkCommon:
        RW_assume a8i16
        phb
        lda     #0
        pha
        plb
        RW      a16
        jsr     IndustrialBulkYield
        RW      a8
        lda     a:industrial_mask
        ora     #GAMEPLAY_TRANSFER_BULK
        jsl     IndustrialHeaderFar
        ; The extra strobe acknowledges the SPC's snapshot of both mailboxes.
        lda     #0
        sta     a:SMPIO2
        PUBLISH_INDUSTRIAL_TOKEN
        RW      a16
        lda     a:SMPIO0
        pha
.ifdef PLAYABLE_SMPCODE_SEEK
        jsl     IndustrialSeekOffset
        RW      a8
        jsr     IndustrialPrefetch3
.else
        RW      a8
.endif
        lda     f:shotgun_sound_token
        inc
        sta     a:industrial_bytes+1
@Packet:
        ; VBlank leaves the audio mailboxes alone. In 16-bit mode,
        ; sta SMPIO2 writes SMPIO2 (byte 2) before SMPIO3 (token).
.ifdef PLAYABLE_SMPCODE_SEEK
        RW      a16
        lda     a:industrial_dest
        sta     a:SMPIO0
        lda     a:industrial_bytes
        sta     a:SMPIO2
        RW      a8
        xba                             ; A = published token.
.else
        RW      a16
        lda     f:IndustrialColdImage,x
        sta     a:SMPIO0
        RW      a8
        lda     f:IndustrialColdImage+2,x
        sta     a:SMPIO2
        lda     a:industrial_bytes+1
        sta     a:SMPIO3
.endif
        ; Advance while the SPC consumes the packet. Prefetch the next 3
        ; MSU-1 bytes and advance next_token during the SPC handshake wait.
        .repeat 3
          inx
        .endrepeat
        dey
        beq     @FinishPacket
        xba                             ; Keep published token in B while classifying Y.
        tya
        and     #$3f                    ; 64 packets still align to 64 bytes.
        beq     @RefillPacket
        inc     a:industrial_bytes+1
.ifdef PLAYABLE_SMPCODE_SEEK
        jsr     IndustrialPrefetch3     ; Preserves token in B.
.endif
        xba
:       cmp     a:SMPIO3
        bne     :-
        bra     @Packet
@RefillPacket:
        inc     a:industrial_bytes+1
        xba
:       cmp     a:SMPIO3
        bne     :-
.ifdef PLAYABLE_COORDINATE_COOP
        RW      a16
  .ifdef PLAYABLE_COORDINATE_YIELD_DP
        lda     z:SpriteStreamCoordinateYield
  .else
        lda     f:SpriteStreamCoordinateYield
  .endif
        beq     @RefillSkip
        lda     f:FX3_R15
        bne     @RefillSkip
        RW      a8
  .ifdef PLAYABLE_SMPCODE_SEEK
        lda     #0
        sta     a:playable_archive_busy
  .endif
        RW      a16
        phb
        jsl     SpriteStreamYieldCoordinate
        plb
  .ifdef PLAYABLE_SMPCODE_SEEK
        jsl     IndustrialSeekOffset
  .endif
@RefillSkip:
        RW      a8
.endif
.ifdef PLAYABLE_SMPCODE_SEEK
        jsr     IndustrialPrefetch3
.endif
        bra     @Packet
@FinishPacket:
        sta     f:shotgun_sound_token
:       cmp     a:SMPIO3
        bne     :-
.ifdef PLAYABLE_SMPCODE_SEEK
        lda     #0
        sta     a:playable_archive_busy
.endif
        ; Restore CPU-to-SPC values before releasing the transfer transaction.
        RW      a16
        pla
        sta     a:SMPIO0
        RW      a8
        PUBLISH_INDUSTRIAL_TOKEN
        plb
        rts
.ifdef PLAYABLE_SMPCODE_SEEK
; Read the next 3 paired MSU-1 bytes into industrial_dest..industrial_bytes.
; Preserves B (high byte of A), X, Y. Requires DB = $00.
IndustrialPrefetch3:
        RW_assume a8i16
        lda     a:$2001
        sta     a:industrial_dest
        lda     a:$2001
        lda     a:$2001
        sta     a:industrial_dest+1
        lda     a:$2001
        lda     a:$2001
        sta     a:industrial_bytes
        lda     a:$2001
        rts
.endif
IndustrialBulkYield:
        RW_assume a16i16
        phb
        QC_YIELD_COORDINATE_STREAM
        plb
        rts
.popseg

.pushseg
.segment "BSP_QUAKEC"
; Rare non-MSU fallback cues (prolonged submersion gasp on V5 or small health
; pickup while MSU PCM is occupied on V6) restore their cold BRR into slot 2/3.
IndustrialPrepareHealthSmall:
        php
        RW_forced a16i16
        pha
        phx
        phy
        ldy     #16
        ldx     #1
        RW      a8
        lda     #$40
        bra     IndustrialPrepareAuxCue
IndustrialPrepareGasp:
        php
        RW_forced a16i16
        pha
        phx
        phy
        ldy     #0
        cmp     #GAMEPLAY_AUX_GASP_LOW
        beq     :+
        ldy     #8
:       ldx     #0
        RW      a8
        lda     #$20
IndustrialPrepareAuxCue:
        sta     f:industrial_aux_active,x
        pha
        lda     #0
        sta     f:industrial_slot2,x
        txa
        clc
        adc     #3
        cmp     f:industrial_voice0_slot
        bne     :+
        lda     #0
        sta     f:industrial_voice0_slot
        lda     1,s
        ora     #$01
        sta     1,s
:       RW      a16
        phy
        tyx
        lda     f:IndustrialAuxCues+2,x
        pha
        lda     f:IndustrialAuxCues,x
        plx
        ldy     #4
        jsl     IndustrialDirectoryRange
        lda     f:industrial_source
        sta     f:industrial_dest
        plx
        lda     f:IndustrialAuxCues+6,x
        sta     f:industrial_bytes
        tay
        lda     f:IndustrialAuxCues+4,x
        tax
        QC_YIELD_COORDINATE_STREAM
.ifdef PLAYABLE_SMPCODE_SEEK
        jsl     IndustrialSeekSmpcode
.endif
        RW      a8
        pla
        jsl     IndustrialHeaderFar
@AuxByte:
.ifdef PLAYABLE_SMPCODE_SEEK
        lda     f:$002001
        xba
        lda     f:$002001
        xba
.else
        lda     f:IndustrialColdImage,x
.endif
        jsl     IndustrialSendFar
        inx
        dey
        bne     @AuxByte
.ifdef PLAYABLE_SMPCODE_SEEK
        lda     #0
        sta     f:playable_archive_busy
.endif
        RW      a16
        ply
        plx
        pla
        plp
        rtl
.popseg
.ifdef PLAYABLE_SMPCODE_SEEK
.pushseg
.segment "CODE"
; Input: a16i16, X = byte offset within SMPCODE. Seeks MSU-1 to
; PLAYABLE_SMPCODE_SEEK + 2 * X, preserving X, Y, and DBR.
IndustrialSeekSmpcode:
        RW_assume a16i16
        pha
        lda     #.loword(PLAYABLE_SMPCODE_SEEK)
        sta     f:industrial_offset
        lda     #.hiword(PLAYABLE_SMPCODE_SEEK)
        sta     f:industrial_offset+2
        pla
; Input: a16i16, X = byte offset within industrial_offset. Seeks MSU-1 to
; industrial_offset + 2 * X, preserving X, Y, and DBR.
IndustrialSeekOffset:
        RW_assume a16i16
        phb
        phk
        plb
        phx
        phy
        lda     industrial_offset+2
        sta     playable_archive_seek+2
        txa
        asl
        bcc     :+
        inc     playable_archive_seek+2
:       clc
        adc     industrial_offset
        sta     playable_archive_seek
        bcc     :+
        inc     playable_archive_seek+2
:       jsl     PlayableSeekExclusiveLong
        ply
        plx
        plb
        rtl
.popseg
.endif
IndustrialAuxCues:
        .word IndustrialGasp1Brr, ShotgunDirectory+19*4, IndustrialGasp1Brr-__SMPCODE_RUN__, INDUSTRIAL_GASP1_BYTES
        .word IndustrialGasp1Brr, ShotgunDirectory+20*4, IndustrialGasp2Brr-__SMPCODE_RUN__, INDUSTRIAL_GASP2_BYTES
        .word IndustrialSlot3Brr, ShotgunDirectory+21*4, IndustrialHealthSmallBrr-__SMPCODE_RUN__, INDUSTRIAL_HEALTH_SMALL_BYTES
.delmacro PUBLISH_INDUSTRIAL_TOKEN
.macro INDUSTRIAL_PACKET Start, Finish
        .assert Finish > Start, lderror, "Foreground sample must be nonempty"
        .assert (Finish-Start) .mod 9 = 0, lderror, "Foreground sample must contain complete BRR blocks"
        .assert Finish-Start <= INDUSTRIAL_FOREGROUND_CAPACITY, lderror, "Foreground packet exceeds its cache slot"
        .word Start-__SMPCODE_RUN__, (Finish-Start)/3
.endmacro
IndustrialForeground:
        INDUSTRIAL_PACKET ShellPickupBrr, GruntBrr0
        INDUSTRIAL_PACKET GruntBrr0, GruntBrr1
        INDUSTRIAL_PACKET GruntBrr1, GruntBrr2
        INDUSTRIAL_PACKET GruntBrr2, GruntBrr3
        INDUSTRIAL_PACKET GruntBrr3, GruntBrr4
        INDUSTRIAL_PACKET GruntBrr4, GruntBrr5
        INDUSTRIAL_PACKET GruntBrr5, AxeSwingBrr
        INDUSTRIAL_PACKET AxeSwingBrr, AxeWallBrr
        INDUSTRIAL_PACKET AxeWallBrr, TalkBrr
        INDUSTRIAL_PACKET TalkBrr, SecretBrr
        INDUSTRIAL_PACKET JumpBrr, Swim1Brr
        INDUSTRIAL_PACKET Swim1Brr, Swim2Brr
        INDUSTRIAL_PACKET Swim2Brr, LiftButtonBrr
        INDUSTRIAL_PACKET LandBrr, LandHardBrr
        INDUSTRIAL_PACKET LandHardBrr, LandWaterBrr
        INDUSTRIAL_PACKET LandWaterBrr, ShotgunBrr
.include "quake/IndustrialSpatial.s"
.popseg
.endif
