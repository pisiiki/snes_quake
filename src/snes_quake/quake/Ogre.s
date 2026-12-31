; The grenade shares the swept projectile pool. Nail yaws are bytes, so
; the same word can identify the throwing edict for a rotationally
; symmetric grenade. Velocity is in quarter-Q3 units per 20 Hz tick.
MonsterProjectileSlot:
        clc
        ldx     #0
@Find:  lda     f:nails+NAIL_LIFE,x
        beq     @Free
        txa
        clc
        adc     #NAIL_RECORD
        tax
        cpx     #NAIL_RECORD*NAIL_CAPACITY
        bcc     @Find
@Free:  rts                             ; C set only when full.

OgreFire:
        jsr     MonsterProjectileSlot
        bcc     @Free
        rts
@Free:  phx
        ldy     a:qcg+QC_GLOBAL_SELF
        tya
        sta     f:nails+NAIL_YAW,x
        .repeat 3, Axis
        lda     a:qce+QC_FIELD_ORIGIN+2*Axis,y
        sta     f:nails+NAIL_POS+2*Axis,x
        .endrepeat
        lda     a:qce+QC_FIELD_ENEMY,y
        tay
        .repeat 3, Axis
        lda     a:qce+QC_FIELD_ORIGIN+2*Axis,y
        sec
        sbc     f:nails+NAIL_POS+2*Axis,x
        sta     a:qcg+8+2*Axis
        .endrepeat
        jsr     GruntNormalize
        plx
        .repeat 2, Axis
        lda     a:qcg+2+2*Axis
        asl
        asl
        asl
        asl
        sec
        sbc     a:qcg+2+2*Axis          ; 600 horizontal units/s times Q6 heading.
        sta     f:nails+NAIL_DELTA+2*Axis,x
        .endrepeat
        lda     #320                    ; Fixed 200 units/s upward impulse.
        sta     f:nails+NAIL_DELTA+4,x
        lda     #0
        sta     f:nails+NAIL_REMAINDER,x
        lda     #50
        sta     f:nails+NAIL_LIFE,x
        inc     a:.loword(nail_active)
        inc     a:.loword(quakec_sounds)
        lda     #GAMEPLAY_SECRET_DOOR_STOP
        jmp     GameplayPlaySound

; A touch with DAMAGE_AIM detonates at the swept endpoint. The original
; OgreGrenadeTouch applies T_RadiusDamage once, even for the contact actor.
OgreFlight:
        lda     a:qcg+QC_GLOBAL_TRACE_FRACTION
        cmp     #64
        bcc     :+
        clc
        rts
:       .repeat 3, Axis
        lda     a:qcg+QC_GLOBAL_TRACE_ENDPOS+2*Axis
        sta     f:nails+NAIL_POS+2*Axis,x
        .endrepeat
        ldy     a:qcg+QC_GLOBAL_TRACE_ENT
        beq     @Bounce
        tya
        cmp     f:nails+NAIL_YAW,x
        beq     @ClipOwner
        lda     a:qce+QC_FIELD_TAKEDAMAGE,y
        cmp     #2*64
        bne     @Bounce
        jmp     OgreBlast

; ClipVelocity(v, n, 1.5): subtract the impulse along the plane normal.
; QCMulRound preserves Y and clobbers X. The velocity stays in Q5/tick.
@Bounce:
        ; Do not cut off a shot or restart an already sounding bounce.
        inc     a:.loword(quakec_sounds)
        jsr     CastleBackgroundFree
        bcs     @ClipOwner
        jsl     CastleBounce
@ClipOwner:
        stz     a:.loword(nail_math)
        ldy     #0
@Dot:   lda     a:qcg+QC_GLOBAL_TRACE_NORMAL,y
        sta     z:qc_rhs
        ; The shot trace rounds its endpoint down to Q3. Keep a bouncing
        ; projectile on the open side of a sloped face for the next sweep.
        beq     @Component
        bmi     @Negative
        lda     f:nails+NAIL_POS,x
        inc
        bra     @Inset
@Negative:
        lda     f:nails+NAIL_POS,x
        dec
@Inset: sta     f:nails+NAIL_POS,x
@Component:
        phx
        lda     f:nails+NAIL_DELTA,x
        jsr     QCMulRound
        plx
        clc
        adc     a:.loword(nail_math)
        sta     a:.loword(nail_math)
        inx
        inx
        iny
        iny
        cpy     #6
        bcc     @Dot
        lda     #96
        sta     z:qc_rhs
        lda     a:.loword(nail_math)
        jsr     QCMulRound
        sta     a:.loword(nail_math)
        ldx     a:.loword(nail_slot)
        ldy     #0
@Clip:  lda     a:qcg+QC_GLOBAL_TRACE_NORMAL,y
        sta     z:qc_rhs
        phx
        lda     a:.loword(nail_math)
        jsr     QCMulRound
        plx
        sta     a:.loword(nail_math8)
        lda     f:nails+NAIL_DELTA,x
        sec
        sbc     a:.loword(nail_math8)
        sta     f:nails+NAIL_DELTA,x
        inx
        inx
        iny
        iny
        cpy     #6
        bcc     @Clip
        jsr     OgreClearContact
        ldx     a:.loword(nail_slot)
        lda     a:qcg+QC_GLOBAL_TRACE_NORMAL+4
        bmi     @Flying
        cmp     #45                     ; normal.z > .7
        bcc     @Flying
        lda     f:nails+NAIL_DELTA+4,x
        bmi     @Settle
        cmp     #96                     ; 60 units/s in Q5 per tick
        bcs     @Flying
@Settle:
        lda     #0
        .repeat 3, Axis
        sta     f:nails+NAIL_DELTA+2*Axis,x
        .endrepeat
        lda     #$8000                  ; grounded flag above the three remainders
        sta     f:nails+NAIL_REMAINDER,x
@Flying:
        clc
        rts

; A normal offset can still enter the adjacent face of a tight corner.
; Test the point against the shot hull, then retreat toward the last
; valid position by one Q3 unit per axis. Bound retries on moving brushes.
OgreClearContact:
        ldy     #3
@Probe: phy
        ldx     a:.loword(nail_slot)
        .repeat 3, Axis
        lda     f:nails+NAIL_POS+2*Axis,x
        sta     a:w_from+2*Axis
        sta     a:w_to+2*Axis
        .endrepeat
        jsr     ShotHull::WalkTrace
        ply
        bcc     @Done
        dey
        beq     @Restart
        phy
        ldx     a:.loword(nail_slot)
        ldy     #0
@Back:  lda     a:qcg+8,y
        sec
        sbc     f:nails+NAIL_POS,x
        beq     @Next
        bmi     @Minus
        lda     f:nails+NAIL_POS,x
        inc
        bra     @Store
@Minus: lda     f:nails+NAIL_POS,x
        dec
@Store: sta     f:nails+NAIL_POS,x
@Next:  inx
        inx
        iny
        iny
        cpy     #6
        bcc     @Back
        ply
        bra     @Probe
@Restart:
        ldx     a:.loword(nail_slot)
        .repeat 3, Axis
        lda     a:qcg+8+2*Axis
        sta     f:nails+NAIL_POS+2*Axis,x
        .endrepeat
@Done:  rts

.include "quake/OgreEffects.s"

OgreBlast:
        .repeat 3, Axis
        lda     f:nails+NAIL_POS+2*Axis,x
        sta     a:qce+QC_GRUNT_DROP+QC_FIELD_ORIGIN+2*Axis
        .endrepeat
        jsr     OgreBurst
        lda     #QC_GRUNT_DROP
        sta     a:qcg+QC_GLOBAL_SELF
        sta     a:qcg+8                 ; inflictor
        lda     f:nails+NAIL_YAW,x
        sta     a:qce+QC_GRUNT_DROP+QC_FIELD_OWNER
        sta     a:qcg+14                ; attacker
        lda     #40*64
        sta     a:qcg+20
        stz     a:qcg+26                ; world, no ignored victim
        lda     a:grunt_clock
        sta     a:qcg+QC_GLOBAL_TIME
        lda     #32767                  ; one callback may hit several actors
        sta     z:qc_budget
        lda     #QC_OGRE_RADIUS_DAMAGE
        jsr     QuakeCInvokeOuter
        jsr     GruntPublishPose
        inc     a:.loword(quakec_sounds)
        lda     #GAMEPLAY_PLAT_STOP
        jsr     GameplayPlaySound
        sec
        rts
