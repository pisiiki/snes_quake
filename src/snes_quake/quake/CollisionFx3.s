; DB is bank $7F. The caller has exclusive use of the stopped FX3.
; Gameplay entry and the textured renderer join leave PBR at $70.
.import CollisionFx3PlaneDistanceGSU:far
.import CollisionFx3FractionGSU:far

FX3_COLLISION_COOP_ARMED = $4000
FX3_COLLISION_COOP_PREPARED = $8000 | FX3_COLLISION_COOP_ARMED

.macro FX3_COLLISION_ENTER program
        RW      a8
        lda     #(.bankbyte(program) & $7f)
        sta     f:FX3_PBR
        lda     #FX3_SCMR_128X128_8BPP_ROM
        sta     f:FX3_SCMR
        RW      a16
.endmacro

.macro FX3_COLLISION_LEAVE
        RW      a8
        lda     #0
        sta     f:FX3_SCMR
        lda     #$70
        sta     f:FX3_PBR
        RW      a16
.endmacro

.macro FX3_PLANE_INPUTS
        lda     z:w_cache_coord_a
        sta     f:FX3_R1
        lda     z:w_cache_coord_b
        sta     f:FX3_R2
        lda     z:w_coeff_a
        sta     f:FX3_R6
        lda     z:w_coeff_b
        sta     f:FX3_R7
        lda     z:w_dist
        sta     f:FX3_R8
        lda     z:w_dist_high
        sta     f:FX3_R9
.endmacro

.macro FX3_PLANE_JOB wait_label
        lda     #.loword(CollisionFx3PlaneDistanceGSU)
        sta     f:FX3_R15
wait_label:
        lda     f:FX3_R15
        bne     wait_label
        lda     f:FX3_R4
        sta     z:w_eval
        lda     f:FX3_R0
        sta     z:w_eval_high
.endmacro

WalkPlaneDistanceFx3:
.ifdef PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE
        lda     a:qc_fx3_plane_foreground
        bit     #FX3_COLLISION_COOP_ARMED
        beq     :+
        jsl     PrepareCooperativePlaneDistance
        rts
:
.endif
        FX3_PLANE_INPUTS
        FX3_COLLISION_ENTER CollisionFx3PlaneDistanceGSU
        FX3_PLANE_JOB @Wait
        FX3_COLLISION_LEAVE
        rts

.pushseg
.segment "BSP_QUAKEC"
; The painter has released the GSU. Claim any due live tap before handing
; the completed frame to staging and the next normal gameplay service.
ServiceBakedFrameGameplay:
        RW_assume a16i16
        lda     f:render_camera+10
        and     #$00FF
        cmp     #RUNTIME_MENU_TECHNIQUE_FACE_COLORS
        bne     @Done
        lda     f:runtime_menu_open
        bne     @Done
        lda     f:quakec_last_tick
        cmp     f:QC_INPUT_TICK
        beq     @Done
.ifdef PLAYABLE_E1M1_PREFETCH_GAMEPLAY
        inc
        beq     @Immediate              ; The deferred input token needs a nonzero tick.
        ldx     a:qc_sample_weapon
        bne     @Immediate              ; Retain the weapon selection before staging.
        jml     GameplayCaptureDeferredLiveInput
@Immediate:
.endif
        jml     ServiceExclusiveBakedGameplay
.ifdef PLAYABLE_E1M1_PREFETCH_GAMEPLAY
        .res    2, $EA
.else
        .res    14, $EA
.endif
@Done:
        rtl
.popseg

.pushseg
.segment "CODE"
.ifdef PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE
PrepareCooperativePlaneDistance:
        jsl     PrepareCooperativeCollision
        jmp     WalkPlaneDistanceBaked

; A terminal painter grant changes hardware state only on its first job.
PrepareCooperativeCollision:
        RW_assume a16i16
        FX3_COLLISION_ENTER CollisionFx3PlaneDistanceGSU
        lda     #FX3_COLLISION_COOP_PREPARED
        sta     f:qc_fx3_plane_foreground_wram
        rtl

FinishCooperativeCollision:
        lda     f:qc_fx3_plane_foreground_wram
        bpl     @Clear
        bit     #FX3_COLLISION_COOP_ARMED
        beq     @Clear
        FX3_COLLISION_LEAVE
@Clear:
        lda     #0
        sta     f:qc_fx3_plane_foreground_wram
        rtl
.endif

; This entry owns the stopped FX3 for the entire gameplay callback.
; No renderer refill runs until the service returns and restores the bank.
ServiceExclusiveBakedGameplay:
        lda     #$8000
        sta     f:qc_fx3_plane_foreground_wram
        FX3_COLLISION_ENTER CollisionFx3PlaneDistanceGSU
        jsl     QuakeCService
        FX3_COLLISION_LEAVE
        lda     #0
        sta     f:qc_fx3_plane_foreground_wram
        rtl

WalkPlaneDistanceBaked:
        FX3_PLANE_INPUTS
        FX3_PLANE_JOB @Wait
        rtl

; A holds the same ownership word used for exact plane-distance jobs.
; Return C set with the quotient in w_fraction, or clear on a busy FX3.
WalkFractionTryFx3:
        bmi     @Prepared
.ifdef PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE
        bit     #FX3_COLLISION_COOP_ARMED
        bne     @PrepareCooperative
.endif
        lda     f:FX3_R15
        bne     @Busy
        FX3_COLLISION_ENTER CollisionFx3FractionGSU
        jsr     @Run
        FX3_COLLISION_LEAVE
        sec
        rtl
.ifdef PLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE
@PrepareCooperative:
        lda     f:FX3_R15
        bne     @Busy
        jsl     PrepareCooperativeCollision
.endif
@Prepared:
        jsr     @Run
        sec
        rtl
@Busy:
        clc
        rtl
@Run:
        lda     #$0010
        sta     f:FX3_R0
        lda     z:w_numerator
        sta     f:FX3_R1
        lda     z:w_denominator
        sta     f:FX3_R2
        lda     #.loword(CollisionFx3FractionGSU)
        sta     f:FX3_R15
@Wait:
        lda     f:FX3_R15
        bne     @Wait
        lda     f:FX3_R0
        sta     z:w_fraction
        rts
.popseg

.ifdef PLAYABLE_E1M1_PREFETCH_GAMEPLAY
.pushseg
.segment "BSP_QUAKEC"
; While waiting for the NMI queue slot to drain, FX3 is stopped and the
; completed frame is already resident in GSU RAM. Service any due gameplay
; tick with exclusive FX3 collision access instead of spinning idle.
ServiceQueueWaitGameplay:
        RW_assume a16i16
        lda     f:QC_INPUT_TICK
        cmp     f:quakec_last_tick
        beq     @Done
        lda     f:FX3_R15
        ora     f:runtime_menu_open
        ora     f:playable_switch_pending
        ora     f:quake_restart_pending
        ora     f:quakec_fault
        bne     @Done
        jml     ServiceExclusiveBakedGameplay
@Done:
        rtl
.popseg
.endif
