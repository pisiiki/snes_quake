; Native 65816 fast pellet loop for proven FireBullets -> TraceAttack ->
; SpawnBlood / AddMultiDamage / TE_GUNSHOT bursts (BSP_CPU_WALK_RUN).
; Preserves exact shot_rng LFSR, qc_budget, Q6 rounding, impact spawning,
; multi_damage accumulation, and cooperative renderer yields.

.if .defined(QC_FB_FAST_VALID) .and .defined(PLAYABLE_E1M1_M7_LATCH_RESTORE) .and .defined(PLAYABLE_MAP_ID)
.assert QC_GLOBAL_TRACE_ENT = QC_FB_TRACE_ENT, error, "FireBulletsFast trace_ent global offset mismatch"
.pushseg
.segment "BSP_CPU_WALK_RUN"

; Entry: a16i16, DB = $7F.
; Returns: C=1 when shotcount <= 0 (caller clears gr_solid_burst and jumps to
; ApplyMultiDamage), or C=0 to resume the compiled CFG loop at QCCfgFireBullets.
QCNativeFireBulletsLoop:
        RW_assume a16i16
        ; Require spread_x, spread_y, v_right[0..2], v_up[0..2] in [-127, +127]
        ; so every spread and basis scale uses exact 8x8 Mode-7 rounding.
        lda     a:qcg+QC_FB_SPREAD
        clc
        adc     #$007f
        cmp     #$00ff
        bcs     @FallbackEarly
        lda     a:qcg+QC_FB_SPREAD+2
        clc
        adc     #$007f
        cmp     #$00ff
        bcs     @FallbackEarly
        .repeat 3, I
        lda     a:qcg+QC_GLOBAL_RIGHT+2*I
        clc
        adc     #$007f
        cmp     #$00ff
        bcs     @FallbackEarly
        lda     a:qcg+QC_GLOBAL_UP+2*I
        clc
        adc     #$007f
        cmp     #$00ff
        bcs     @FallbackEarly
        .endrepeat
.ifdef GRUNT_RAY_CROSS
        jsr     GruntInitBurstBox
.endif
        bra     @PelletLoop
@FallbackEarly:
        clc
        rtl

@PelletDone:
        lda     z:qc_budget
        cmp     #3
        bcc     @FallbackEarly
        sbc     #2
        sta     z:qc_budget
        sec
        rtl

@PelletLoop:
        lda     a:qcg+QC_FB_SHOTCOUNT
        beq     @PelletDone
        bmi     @PelletDone
        lda     z:qc_budget
        cmp     #120
        bcc     @FallbackEarly
        QC_YIELD_COORDINATE_STREAM

        ; s1 = QCMulRound(CRandom(), spread_x)
        jsr     QCFbCRandom
        beq     @NoRightSpread
        tax
        lda     a:qcg+QC_FB_SPREAD
        beq     @NoRightSpread
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        RW      a16
        txa
        jsr     QCFbMul8x8
        beq     @NoRightSpread
        ; tmp_dir = dir + s1 * v_right
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        RW      a16
        lda     a:qcg+QC_GLOBAL_RIGHT
        jsr     QCFbMul8x8
        clc
        adc     a:qcg+QC_FB_DIR
        sta     z:w_d0
        lda     a:qcg+QC_GLOBAL_RIGHT+2
        jsr     QCFbMul8x8
        clc
        adc     a:qcg+QC_FB_DIR+2
        sta     z:w_d0_high
        lda     a:qcg+QC_GLOBAL_RIGHT+4
        jsr     QCFbMul8x8
        clc
        adc     a:qcg+QC_FB_DIR+4
        sta     z:w_d1
        bra     @DoUpSpread
@NoRightSpread:
        lda     a:qcg+QC_FB_DIR
        sta     z:w_d0
        lda     a:qcg+QC_FB_DIR+2
        sta     z:w_d0_high
        lda     a:qcg+QC_FB_DIR+4
        sta     z:w_d1

@DoUpSpread:
        ; s2 = QCMulRound(CRandom(), spread_y)
        jsr     QCFbCRandom
        beq     @NoUpSpread
        tax
        lda     a:qcg+QC_FB_SPREAD+2
        beq     @NoUpSpread
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        RW      a16
        txa
        jsr     QCFbMul8x8
        beq     @NoUpSpread
        ; direction = tmp_dir + s2 * v_up
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        RW      a16
        lda     a:qcg+QC_GLOBAL_UP
        jsr     QCFbMul8x8
        clc
        adc     z:w_d0
        sta     z:w_d0
        lda     a:qcg+QC_GLOBAL_UP+2
        jsr     QCFbMul8x8
        clc
        adc     z:w_d0_high
        sta     z:w_d0_high
        lda     a:qcg+QC_GLOBAL_UP+4
        jsr     QCFbMul8x8
        clc
        adc     z:w_d1
        sta     z:w_d1
@NoUpSpread:
        ; Publish direction and build ShotgunTrace(src, src + direction*2048, 0, self).
        lda     z:w_d0
        sta     a:qcg+QC_FB_DIRECTION
        xba
        and     #$ff00
        clc
        adc     a:qcg+QC_FB_SRC
        sta     a:qcg+14
        lda     z:w_d0_high
        sta     a:qcg+QC_FB_DIRECTION+2
        xba
        and     #$ff00
        clc
        adc     a:qcg+QC_FB_SRC+2
        sta     a:qcg+16
        lda     z:w_d1
        sta     a:qcg+QC_FB_DIRECTION+4
        xba
        and     #$ff00
        clc
        adc     a:qcg+QC_FB_SRC+4
        sta     a:qcg+18
        lda     a:qcg+QC_FB_SRC
        sta     a:qcg+8
        lda     a:qcg+QC_FB_SRC+2
        sta     a:qcg+10
        lda     a:qcg+QC_FB_SRC+4
        sta     a:qcg+12
        stz     a:qcg+20
        lda     a:qcg+QC_GLOBAL_SELF
        sta     a:qcg+26
        jsl     QCCfgBuiltin_ShotgunTrace

        lda     a:qcg+QC_GLOBAL_TRACE_FRACTION
        cmp     #64
        bne     @PelletHit
        lda     z:qc_budget
        sec
        sbc     #QC_FB_BUDGET_MISS
        sta     z:qc_budget
        jmp     @NextPellet

@PelletHit:
        QC_YIELD_COORDINATE_STREAM
        ; TraceAttack: vel = normalize(dir_p + v_up*crandom() + v_right*crandom())
        jsr     QCFbCRandom
        beq     @HitNoUp
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        RW      a16
        lda     a:qcg+QC_GLOBAL_UP
        jsr     QCFbMul8x8
        clc
        adc     a:qcg+QC_FB_DIRECTION
        sta     z:w_d0
        lda     a:qcg+QC_GLOBAL_UP+2
        jsr     QCFbMul8x8
        clc
        adc     a:qcg+QC_FB_DIRECTION+2
        sta     z:w_d0_high
        lda     a:qcg+QC_GLOBAL_UP+4
        jsr     QCFbMul8x8
        clc
        adc     a:qcg+QC_FB_DIRECTION+4
        sta     z:w_d1
        bra     @HitRight
@HitNoUp:
        lda     a:qcg+QC_FB_DIRECTION
        sta     z:w_d0
        lda     a:qcg+QC_FB_DIRECTION+2
        sta     z:w_d0_high
        lda     a:qcg+QC_FB_DIRECTION+4
        sta     z:w_d1
@HitRight:
        jsr     QCFbCRandom
        beq     @HitNoRight
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        RW      a16
        lda     a:qcg+QC_GLOBAL_RIGHT
        jsr     QCFbMul8x8
        clc
        adc     z:w_d0
        sta     a:qcg+8
        lda     a:qcg+QC_GLOBAL_RIGHT+2
        jsr     QCFbMul8x8
        clc
        adc     z:w_d0_high
        sta     a:qcg+10
        lda     a:qcg+QC_GLOBAL_RIGHT+4
        jsr     QCFbMul8x8
        clc
        adc     z:w_d1
        sta     a:qcg+12
        bra     @HitNorm
@HitNoRight:
        lda     z:w_d0
        sta     a:qcg+8
        lda     z:w_d0_high
        sta     a:qcg+10
        lda     z:w_d1
        sta     a:qcg+12
@HitNorm:
        jsl     QCCfgBuiltin_GruntNormalize

        ; org = trace_endpos - round_half_away(direction / 2) -> qcg+8..12
        .repeat 3, I
        lda     a:qcg+QC_FB_DIRECTION+2*I
        bmi     :+
        inc     a
        lsr
        bra     :++
:       cmp     #$8000
        ror
:       sta     z:qc_tmp
        lda     a:qcg+QC_GLOBAL_TRACE_ENDPOS+2*I
        sec
        sbc     z:qc_tmp
        sta     a:qcg+8+2*I
        .endrepeat

        lda     a:qcg+QC_GLOBAL_TRACE_ENT
        clc
        adc     #QC_FB_TAKEDAMAGE_FIELD
        tax
        lda     a:qce,x
        bne     @MonsterHit
        jmp     @WallHit

@MonsterHit:
        ; blood_dir = QCMulRound(QCMulRound((norm + 2*normal) * 200, 13), 6) -> qcg+14..18
        .repeat 3, I
        lda     a:qcg+QC_GLOBAL_TRACE_NORMAL+2*I
        asl
        clc
        adc     a:qcg+2+2*I
        sta     z:qc_tmp
        asl
        clc
        adc     z:qc_tmp
        asl
        asl
        asl
        clc
        adc     z:qc_tmp
        asl
        asl
        asl
        beq     :+
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        lda     #13
        sta     f:M7B
        jsr     QCMulFinish24A8
        RW_assume a16i16
        beq     :+
        sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        lda     #6
        sta     f:M7B
        jsr     QCMulFinish24A8
        RW_assume a16i16
:       sta     a:qcg+14+2*I
        .endrepeat

        lda     #73*64
        sta     a:qcg+20
        lda     #512
        sta     a:qcg+26
.ifdef QC_IMPACT_ROW
        jsl     CombatImpactBlood
.else
        jsl     QCCfgBuiltin_QCParticleBuiltin
.endif

        ; AddMultiDamage(trace_ent, 256)
        ldx     a:qcg+QC_GLOBAL_TRACE_ENT
        cpx     a:qcg+QC_FB_MULTI_ENT
        bne     @SwitchTarget
        lda     a:qcg+QC_FB_MULTI_DMG
        clc
        adc     #256
        sta     a:qcg+QC_FB_MULTI_DMG
        lda     z:qc_budget
        sec
        sbc     #QC_FB_BUDGET_HIT_SAME
        sta     z:qc_budget
        jmp     @NextPellet
@SwitchTarget:
        lda     a:qcg+QC_FB_MULTI_ENT
        bne     @FlushPrev
        stx     a:qcg+QC_FB_MULTI_ENT
        lda     #256
        sta     a:qcg+QC_FB_MULTI_DMG
        lda     z:qc_budget
        sec
        sbc     #QC_FB_BUDGET_HIT_FIRST
        sta     z:qc_budget
        jmp     @NextPellet
@FlushPrev:
        phx
        lda     z:qc_budget
        sec
        sbc     #QC_FB_BUDGET_HIT_FLUSH_PRE
        sta     z:qc_budget
        jsl     QCCfgFlushMultiDamageFar
        plx
        lda     a:.loword(quakec_fault)
        bne     @FaultExit
        stx     a:qcg+QC_FB_MULTI_ENT
        lda     #256
        sta     a:qcg+QC_FB_MULTI_DMG
        lda     z:qc_budget
        sec
        sbc     #QC_FB_BUDGET_HIT_FLUSH_POST
        sta     z:qc_budget
        jmp     @NextPellet
@FaultExit:
        clc
        rtl

@WallHit:
.ifdef QC_IMPACT_ROW
        lda     #5
        sta     a:impact_style
        stz     a:impact_message
        .repeat 3, I
        lda     a:qcg+8+2*I
        sta     a:impact_origin+2*I
        stz     a:impact_delta+2*I
        .endrepeat
        jsl     CombatImpactSpawn
.endif
        lda     #5
        sta     a:shot_effect_word
        lda     a:qcg+QC_GLOBAL_SELF
        cmp     #QC_ENTITY_STRIDE
        bne     @WallBudget
.ifdef QC_QUEUED_INPUT
        ldx     a:.loword(axe_selected)
        bne     @WallBudget
.endif
        inc     a:.loword(shotgun_impact_events)
@WallBudget:
        lda     z:qc_budget
        sec
        sbc     #QC_FB_BUDGET_WALL
        sta     z:qc_budget

@NextPellet:
        lda     a:qcg+QC_FB_SHOTCOUNT
        sec
        sbc     #64
        sta     a:qcg+QC_FB_SHOTCOUNT
        jmp     @PelletLoop

; Fast exact CRandom() returning signed Q6 [-64, +62] in A.
QCFbCRandom:
        RW_assume a16i16
        lda     a:shot_rng
        beq     @Seed
        lsr
        bcc     :+
        eor     #$b400
:       sta     a:shot_rng
        xba
        and     #63
        bra     @Scale
@Seed:
        jsl     QCCfgBuiltin_ShotgunRandom
        lda     a:qcg+$0002
@Scale:
        sec
        sbc     #$0020
        asl
        rts

; Exact QCMulRound(M7A, A) when both M7A and A are in [-127, +127].
QCFbMul8x8:
        RW_assume a16i16
        beq     @Zero
        RW      a8
        sta     f:M7B
        RW      a16
        lda     f:MPYL
        bmi     @Neg
        clc
        adc     #$0020
        asl
        asl
        xba
        and     #$00ff
        rts
@Neg:
        clc
        adc     #$001f
        bpl     @Zero
        asl
        asl
        xba
        ora     #$ff00
        rts
@Zero:
        lda     #0
        rts

.ifdef GRUNT_RAY_CROSS
; Compute exact conservative biased 3D bounding box [gr_burst_min, gr_burst_max]
; enclosing all rays src -> src + 2048*(dir + c1*sx*right + c2*sy*up) for
; |c1|,|c2| <= 64. Caller proved |sx|,|sy|,|right[i]|,|up[i]| <= 127.
GruntInitBurstBox:
        RW_assume a16i16
        lda     a:qcg+QC_FB_SPREAD
        bpl     :+
        eor     #$ffff
        inc     a
:       sta     z:w_d0                  ; |spread_x| (0..127)
        lda     a:qcg+QC_FB_SPREAD+2
        bpl     :+
        eor     #$ffff
        inc     a
:       sta     z:w_d0_high             ; |spread_y| (0..127)
        .repeat 3, Axis
        .scope
        RW_assume a16i16
        ; margin = ((|sx|*|right[Axis]| + |sy|*|up[Axis]|) >> 6) + 6
        lda     a:qcg+QC_GLOBAL_RIGHT+2*Axis
        bpl     :+
        eor     #$ffff
        inc     a
:       sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        lda     z:w_d0
        sta     f:M7B
        RW      a16
        lda     f:MPYL
        sta     z:w_d1
        lda     a:qcg+QC_GLOBAL_UP+2*Axis
        bpl     :+
        eor     #$ffff
        inc     a
:       sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        lda     z:w_d0_high
        sta     f:M7B
        RW      a16
        lda     f:MPYL
        clc
        adc     z:w_d1
        .repeat 6
        lsr
        .endrepeat
        clc
        adc     #6
        sta     z:w_d1                  ; margin
        lda     a:qcg+QC_FB_DIR+2*Axis
        bpl     :+
        eor     #$ffff
        inc     a
:       clc
        adc     z:w_d1
        cmp     #127
        bcs     Widen
        ; lo_end = src + ((dir - margin) << 8)
        lda     a:qcg+QC_FB_DIR+2*Axis
        sec
        sbc     z:w_d1
        xba
        and     #$ff00
        clc
        adc     a:qcg+QC_FB_SRC+2*Axis
        bvs     Widen
        eor     #$8000
        sta     z:w_d1_high             ; b_lo
        ; hi_end = src + ((dir + margin) << 8)
        lda     a:qcg+QC_FB_DIR+2*Axis
        clc
        adc     z:w_d1
        xba
        and     #$ff00
        clc
        adc     a:qcg+QC_FB_SRC+2*Axis
        bvs     Widen
        eor     #$8000
        tay                             ; b_hi
        lda     a:qcg+QC_FB_SRC+2*Axis
        eor     #$8000                  ; b_src
        tax
        cmp     z:w_d1_high
        bcc     :+
        lda     z:w_d1_high
:       sta     a:gr_burst_min+2*Axis
        txa
        sty     z:w_d1_high
        cmp     z:w_d1_high
        bcs     :+
        lda     z:w_d1_high
:       sta     a:gr_burst_max+2*Axis
        bra     Done
Widen:
        lda     #0
        sta     a:gr_burst_min+2*Axis
        lda     #$ffff
        sta     a:gr_burst_max+2*Axis
Done:
        .endscope
        .endrepeat
        lda     #1
        sta     a:gr_burst_valid
        rts
.endif

.popseg
.endif
