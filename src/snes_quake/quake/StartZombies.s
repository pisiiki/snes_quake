; START's crucified actors have no movement or combat state. Each keeps its
; own QuakeC frame deadline and uses a separate deterministic random stream.
.pushseg
.segment "BSP_CPU_WALK_RUN"

StartInitZombies:
        RW_assume a16i16
        ldx     #(BSP_START_ZOMBIE_COUNT-1)*2
StartInitializeZombieLoop:
        lda     #0
        sta     f:start_zombie_pose,x
        lda     #6
        sta     f:start_zombie_wait,x
        dex
        dex
        bpl     StartInitializeZombieLoop
        lda     #$ACE1
        sta     f:start_zombie_rng
        lda     #1
        sta     f:start_zombie_initial
        rtl

StartTickZombies:
        RW_assume a16i16
        lda     #0
        sta     f:start_zombie_best_gain
        ldx     #0
@Actor:
        lda     f:start_zombie_initial
        beq     @Advance
        jsr     StartZombieTryVoice
@Advance:
        lda     f:start_zombie_wait,x
        sec
        sbc     a:qc_elapsed_units
        bcc     @Due
        beq     @Due
        sta     f:start_zombie_wait,x
        bra     @Next
@Due:
        lda     f:start_zombie_pose,x
        inc
        cmp     #6
        bcc     @NewPose
        lda     #0
@NewPose:
        sta     f:start_zombie_pose,x
        bne     @RandomWait
        jsr     StartZombieTryVoice
        lda     #6
        bra     @StoreWait
@RandomWait:
        jsr     StartZombieRandomByte
        ; floor(random_byte * 6 / 256) adds up to 0.1 seconds in Q6.
        asl
        sta     f:start_zombie_twice
        asl
        clc
        adc     f:start_zombie_twice
        xba
        and     #$00FF
        clc
        adc     #6
@StoreWait:
        sta     f:start_zombie_wait,x
@Next:
        inx
        inx
        cpx     #(BSP_START_ZOMBIE_COUNT*2)
        bcc     @Actor
        lda     #0
        sta     f:start_zombie_initial
        jsr     StartPlayQueuedZombieSound
        rtl

StartZombieTryVoice:
        jsr     StartZombieRandomByte
        cmp     #26                    ; 10 percent, evaluated once per loop.
        bcs     @Done
        inc     a:.loword(quakec_sounds)
        jsr     StartQueueZombieSound
@Done:
        rts

StartZombieRandomByte:
        lda     f:start_zombie_rng
        lsr
        bcc     :+
        eor     #$B400
:       sta     f:start_zombie_rng
        xba
        and     #$00FF
        rts

StartStageZombies:
        RW_assume a16i16
        phy
        ldx     #0
        ldy     #0
StartStageZombieLoop:
        lda     f:start_zombie_pose,x
        asl
        asl
        asl
        phx
        tyx
        RW_push set:a8
        sta     f:GSU_DATA_BASE+GSU_START_AMBIENT_FRAMES,x
        RW_pull
        plx
        inx
        inx
        iny
        cpy     #.loword(BSP_START_ZOMBIE_COUNT)
        bcc     StartStageZombieLoop
        ply
        rtl

.segment "BSS"
start_zombie_pose:    .res BSP_START_ZOMBIE_COUNT*2
start_zombie_wait:    .res BSP_START_ZOMBIE_COUNT*2
start_zombie_rng:     .res 2
start_zombie_initial: .res 2
start_zombie_twice:   .res 2
.popseg
