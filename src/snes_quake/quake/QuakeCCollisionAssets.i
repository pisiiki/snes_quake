.import __BSP_WALK_HULL_LOAD__, __BSP_WALK_HULL_RUN__
.assert __BSP_WALK_HULL_RUN__ = BSP_CPU_CODE_ADDRESS(__BSP_WALK_HULL_LOAD__), lderror, "Player hull needs the S-CPU ROM mirror"
.segment "BSP_WALK_HULL"
WalkHullData:
.ifdef PLAYABLE_E1M2_INDEXED_MOVERS
        .assert .defined(PLAYABLE_WALK_HULL_SPLIT_THIRD), error, "Indexed movers require the split walk hull"
        .assert .defined(PLAYABLE_CASTLE_CLEAR_BOXES), error, "Indexed movers require the packed shot prefix"
.endif
.ifdef PLAYABLE_REGISTER_WALK_TRACE
  .ifdef PLAYABLE_WALK_HULL_SPLIT_THIRD
    .ifdef PLAYABLE_E1M2_INDEXED_MOVERS
        .incbin "Data/PlayableWalkDispatch.bin"
        .assert *-WalkHullData = PLAYABLE_WALK_HULL_E1M2_COLD_END, error, "Indexed walk prefix length changed"
        .incbin "Data/PlayableWalkHull.bin", PLAYABLE_WALK_HULL_E1M2_COLD_END, PLAYABLE_WALK_HULL_THIRD-PLAYABLE_WALK_HULL_E1M2_COLD_END
    .else
        .incbin "Data/PlayableWalkHull.bin", 0, PLAYABLE_WALK_HULL_THIRD
    .endif
.assert *-WalkHullData = PLAYABLE_WALK_HULL_THIRD, error, "Playable walk node/plane length changed"
  .else
        .incbin "Data/PlayableWalkHull.bin"
.assert *-WalkHullData = PLAYABLE_WALK_HULL_BYTES, error, "Playable hull asset length changed"
  .endif
.else
        .incbin "Data/QuakeBSPWalkHull.bin"
.assert *-WalkHullData = WALK_HULL_BYTES, error, "Player hull asset length changed"
.endif
.ifdef QC_LIQUID_ROOT
  .if .defined(QC_E1M4_LIFTS) .or .defined(QC_E1M2_NAIL_COUNT)
        ; The liquid reader uses long addresses. Leave room in the near walk hull bank.
        .pushseg
        .segment "BSP_QUAKEC_MOVER_PATHS"
  .endif
WalkLiquidNodes:
  .ifdef PLAYABLE_E1M2_LIQUID_BSP
        .include "Data/PlayableE1M2Liquids.i"
  .else
        .incbin "Data/QuakeBSPLiquids.bin"
  .endif
  .if .defined(QC_E1M4_LIFTS) .or .defined(QC_E1M2_NAIL_COUNT)
        .popseg
  .endif
.endif
.ifdef QC_HUB_SWIM_OFFSET
WalkSwimData:
        .incbin "Data/QuakeBSPHubGameplay.bin", QC_HUB_SWIM_OFFSET, QC_HUB_SWIM_END-QC_HUB_SWIM_OFFSET
.assert QC_HUB_SWIM_END = QC_HUB_BYTES, error, "Pool table must be last in the hub asset"
.endif
.ifdef PLAYABLE_WALK_HULL_E1M2_TAIL_ROOT
        .assert *-WalkHullData <= $8000, error, "E1M2 walk hull exceeds halfbank"
        ; Both trace routines fetch the certificate with long addressing.
        .pushseg
        .segment "BSP_QUAKEC_MOVER_PATHS"
E1M2TailColumns:
        .incbin "Data/PlayableE1M2Tail.bin"
        .assert *-E1M2TailColumns = 256, error, "E1M2 tail requires 256 column masks"
E1M2TailBits:
        .byte 1, 2, 4, 8, 16, 32, 64, 128, 0
        .popseg
.endif
.if .defined(PLAYABLE_E1M2_SHOT_STATIC_FIRST) .or .defined(PLAYABLE_E1M1_SHOT_STATIC_FIRST)
        .pushseg
  .ifdef PLAYABLE_E1M2_SHOT_STATIC_FIRST
        .segment "BSP_CPU_SHOT_COMPILED"
SHOT_MOVER_BOXES_OFF = PLAYABLE_E1M2_SHOT_MOVER_BOXES_OFF
  .else
        .segment "BSP_CPU_WALK_RUN"
SHOT_MOVER_BOXES_OFF = PLAYABLE_E1M1_SHOT_MOVER_BOXES_OFF
  .endif
ShotMoverGroupTable:
        .incbin "Data/PlayableShotMoverBoxes.bin"
ShotMoverBoxTable = ShotMoverGroupTable + SHOT_MOVER_BOXES_OFF
.assert SHOT_HULL_STACK_ENTRIES >= 64, error, "Insufficient stack for static-first scratch"
SHOT_SF_BASE    = w_stack + (SHOT_HULL_STACK_ENTRIES - 4) * 8
w_sf_phase      = SHOT_SF_BASE + 0
w_sf_saw_empty  = SHOT_SF_BASE + 2
w_sf_best_lo    = SHOT_SF_BASE + 4
w_sf_best_enter = SHOT_SF_BASE + 6
w_sf_best_node  = SHOT_SF_BASE + 8
w_sf_best_is_mov = SHOT_SF_BASE + 10
w_sf_sight_bool = SHOT_SF_BASE + 30
.ifdef PLAYABLE_E1M2_SHOT_STATIC_FIRST
.pushseg
.segment "ZEROPAGE"
w_sf_grp_off:   .res 2
w_sf_mov_off:   .res 2
w_sf_mov_end:   .res 2
w_sf_clip_lo:   .res 6
w_sf_clip_hi:   .res 6
.popseg
.elseif .defined(PLAYABLE_E1M1_SHOT_STATIC_FIRST) && .defined(PLAYABLE_MAP_ID)
; Alias hot mover-clip state onto dead QuakeC VM scratch in ZEROPAGE during
; ShotHull::WalkTrace (preserving E1M1 ZEROPAGE layout). Keep w_sf_mov_off
; in WRAM since it is only loaded once at entry and saved once on return.
.assert qc_descriptor = qc_size + 2 && qc_local = qc_size + 4, error, "E1M1 clip_lo alias not contiguous"
.assert qc_factor = qc_sign + 2 && qc_prod_hi = qc_sign + 4, error, "E1M1 clip_hi alias not contiguous"
w_sf_clip_lo    = qc_size
w_sf_grp_off    = qc_arg
w_sf_clip_hi    = qc_sign
w_sf_mov_end    = qc_prod_lo
w_sf_mov_off    = SHOT_SF_BASE + 14
SHOT_SF_BANK_LOCAL_MOVERS = 1
.else
w_sf_grp_off    = SHOT_SF_BASE + 12
w_sf_mov_off    = SHOT_SF_BASE + 14
w_sf_mov_end    = SHOT_SF_BASE + 16
w_sf_clip_lo    = SHOT_SF_BASE + 18
w_sf_clip_hi    = SHOT_SF_BASE + 24
.endif

ShotStaticFirstPrepareClip:
        RW_assume a16i16
        stz     w_sf_grp_off
        stz     w_sf_mov_off
        stz     w_sf_mov_end
        lda     a:w_sf_best_lo
        bne     :+
        jmp     ShotStaticFirstAtOrigin
:       cmp     #4096
        bcc     :+
        jmp     ShotStaticFirstFullRay
:
.if .defined(PLAYABLE_E1M1_M7_LATCH_RESTORE) && .defined(PLAYABLE_E1M1_SHOT_STATIC_FIRST)
        ; Conservative Q7 scale s = ceil(best_lo / 32) in [1, 127].
        ; Uses one zero-wait signed 16x8 Mode-7 multiply per axis (no WRM stalls).
        clc
        adc     #31
        .repeat 5
        lsr
        .endrepeat
        cmp     #128
        bcc     :+
        jmp     ShotStaticFirstFullRay
:       sta     z:w_d1
        .repeat 3, I
        .scope
        RW_assume a16i16
        lda     a:w_to+2*I
        sec
        sbc     a:w_from+2*I
        bvc     :+
        jmp     axisFull
:       bne     :+
        jmp     axisZero
:       sta     z:w_mul_a
        RW      a8
        sta     f:M7A
        xba
        sta     f:M7A
        lda     z:w_d1
        sta     f:M7B
        lda     f:MPYL
        asl
        RW      a16
        lda     f:MPYM
        rol                             ; floor(delta * s / 128), N matches sign(delta)
        bmi     negStep
        clc
        adc     #3                      ; +1 truncation bound + 2 Q3 slack
        sta     z:w_d0
        lda     a:w_from+2*I
        eor     #$8000
        tay
        sec
        sbc     #2
        bcs     :+
        lda     #0
:       sta     w_sf_clip_lo+2*I
        tya
        clc
        adc     z:w_d0
        bcc     :+
        lda     #$ffff
:       sta     w_sf_clip_hi+2*I
        bra     axisDone
negStep:
        eor     #$ffff
        clc
        adc     #4                      ; -q + 3 = (q ^ $ffff) + 4
        sta     z:w_d0
        lda     a:w_from+2*I
        eor     #$8000
        tay
        sec
        sbc     z:w_d0
        bcs     :+
        lda     #0
:       sta     w_sf_clip_lo+2*I
        tya
        clc
        adc     #2
        bcc     :+
        lda     #$ffff
:       sta     w_sf_clip_hi+2*I
        bra     axisDone
axisZero:
        lda     a:w_from+2*I
        eor     #$8000
        tay
        sec
        sbc     #2
        bcs     :+
        lda     #0
:       sta     w_sf_clip_lo+2*I
        tya
        clc
        adc     #2
        bcc     :+
        lda     #$ffff
:       sta     w_sf_clip_hi+2*I
        bra     axisDone
axisFull:
.ifdef WALK_BIAS_DP
        lda     z:w_biased_to_dp+2*I
        eor     #$ffff
        sta     w_sf_clip_lo+2*I
        lda     z:w_biased_from_dp+2*I
        eor     #$ffff
        sta     w_sf_clip_hi+2*I
.else
        lda     a:w_biased_to+2*I
        eor     #$ffff
        sta     w_sf_clip_lo+2*I
        lda     a:w_biased_from+2*I
        eor     #$ffff
        sta     w_sf_clip_hi+2*I
.endif
axisDone:
        .endscope
        .endrepeat
        rtl
.else
        clc
        adc     #15
        .repeat 4
        lsr
        .endrepeat
        cmp     #256
        bcc     :+
        jmp     ShotStaticFirstFullRay
:       sta     z:w_d1                  ; t_hi8 in low byte (1..255).
        .repeat 3, I
        .scope
        RW_assume a16i16
        lda     a:w_to+2*I
        sec
        sbc     a:w_from+2*I
        bvc     :+
        jmp     axisFull
:       bne     :+
        jmp     axisZero
:       php                             ; Save sign (N=1 if delta < 0).
        bpl     posDelta
        eor     #$ffff
        inc
posDelta:
        sta     z:w_d0                  ; abs_d (1..32768).
        RW      a8
        sta     f:WRMPYA                ; lo_byte(abs_d)
        lda     z:w_d1
        sta     f:WRMPYB                ; t_hi8
        RW      a16
        nop
        nop
        nop
        lda     f:RDMPYL                ; p_lo (0..65025)
        clc
        adc     #255                    ; never carries (max 65280)
        xba
        and     #$00ff                  ; (p_lo + 255) >> 8
        pha
        RW      a8
        lda     z:w_d0+1                ; hi_byte(abs_d)
        sta     f:WRMPYA
        lda     z:w_d1
        sta     f:WRMPYB
        RW      a16
        nop
        nop
        nop
        pla
        clc
        adc     f:RDMPYL                ; + p_hi (max 32895)
        adc     #2                      ; +2 Q3 slack (max 32897)
        sta     z:w_d0
        lda     a:w_from+2*I
        eor     #$8000
        sta     z:w_mul_a
        plp
        bmi     negStep
        sec
        sbc     #2
        bcs     :+
        lda     #0
:       sta     w_sf_clip_lo+2*I
        lda     z:w_mul_a
        clc
        adc     z:w_d0
        bcc     :+
        lda     #$ffff
:       sta     w_sf_clip_hi+2*I
        bra     axisDone
negStep:
        sec
        sbc     z:w_d0
        bcs     :+
        lda     #0
:       sta     w_sf_clip_lo+2*I
        lda     z:w_mul_a
        clc
        adc     #2
        bcc     :+
        lda     #$ffff
:       sta     w_sf_clip_hi+2*I
        bra     axisDone
axisZero:
        lda     a:w_from+2*I
        eor     #$8000
        tay
        sec
        sbc     #2
        bcs     :+
        lda     #0
:       sta     w_sf_clip_lo+2*I
        tya
        clc
        adc     #2
        bcc     :+
        lda     #$ffff
:       sta     w_sf_clip_hi+2*I
        bra     axisDone
axisFull:
.ifdef WALK_BIAS_DP
        lda     z:w_biased_to_dp+2*I
        eor     #$ffff
        sta     w_sf_clip_lo+2*I
        lda     z:w_biased_from_dp+2*I
        eor     #$ffff
        sta     w_sf_clip_hi+2*I
.else
        lda     a:w_biased_to+2*I
        eor     #$ffff
        sta     w_sf_clip_lo+2*I
        lda     a:w_biased_from+2*I
        eor     #$ffff
        sta     w_sf_clip_hi+2*I
.endif
axisDone:
        .endscope
        .endrepeat
        rtl
.endif
ShotStaticFirstFullRay:
        .repeat 3, I
.ifdef WALK_BIAS_DP
        lda     z:w_biased_to_dp+2*I
        eor     #$ffff
        sta     w_sf_clip_lo+2*I
        lda     z:w_biased_from_dp+2*I
        eor     #$ffff
        sta     w_sf_clip_hi+2*I
.else
        lda     a:w_biased_to+2*I
        eor     #$ffff
        sta     w_sf_clip_lo+2*I
        lda     a:w_biased_from+2*I
        eor     #$ffff
        sta     w_sf_clip_hi+2*I
.endif
        .endrepeat
        rtl
ShotStaticFirstAtOrigin:
        .repeat 3, I
        lda     a:w_from+2*I
        eor     #$8000
        tay
        sec
        sbc     #2
        bcs     :+
        lda     #0
:       sta     w_sf_clip_lo+2*I
        tya
        clc
        adc     #2
        bcc     :+
        lda     #$ffff
:       sta     w_sf_clip_hi+2*I
        .endrepeat
        rtl

ShotStaticFirstNextMover:
        RW_assume a16i16
.ifdef SHOT_SF_BANK_LOCAL_MOVERS
        ldx     a:w_sf_mov_off
        phb
        phk
        plb
.elseif .defined(PLAYABLE_E1M2_SHOT_STATIC_FIRST)
        phb
        phk
        plb
        ldx     w_sf_mov_off
.else
        ldx     w_sf_mov_off
.endif
        bra     @MoverEntry
@MoverLoop:
        .repeat 3, I
        lda     w_sf_clip_hi+2*I
.if .defined(PLAYABLE_E1M2_SHOT_STATIC_FIRST) || .defined(SHOT_SF_BANK_LOCAL_MOVERS)
        cmp     a:ShotMoverBoxTable+4*I,x
        bcc     @MoverNext
        lda     a:ShotMoverBoxTable+4*I+2,x
.else
        cmp     f:ShotMoverBoxTable+4*I,x
        bcc     @MoverNext
        lda     f:ShotMoverBoxTable+4*I+2,x
.endif
        cmp     w_sf_clip_lo+2*I
        bcc     @MoverNext
        .endrepeat
.ifdef SHOT_SF_BANK_LOCAL_MOVERS
        lda     a:ShotMoverBoxTable+12,x
        plb
        pha
        txa
        clc
        adc     #14
        sta     a:w_sf_mov_off
        pla
.elseif .defined(PLAYABLE_E1M2_SHOT_STATIC_FIRST)
        txa
        clc
        adc     #14
        sta     w_sf_mov_off
        lda     a:ShotMoverBoxTable+12,x
        plb
.else
        txa
        clc
        adc     #14
        sta     w_sf_mov_off
        lda     f:ShotMoverBoxTable+12,x
.endif
        sec
        rtl
@MoverNext:
        ; All @MoverNext branches are bcc, guaranteeing C=0.
        txa
        adc     #14
        tax
@MoverEntry:
        cpx     w_sf_mov_end
        bcc     @MoverLoop
        ldx     w_sf_grp_off
        bra     @GroupCheck
@GroupNextC1:
        ; Reached from xmin > hi with C=1 guaranteed; +15+1 advances by 16.
        txa
        adc     #15
        tax
        bra     @GroupCheck
@GroupNextC0:
        ; All @GroupNextC0 branches are bcc, guaranteeing C=0.
        txa
        adc     #16
        tax
@GroupCheck:
.if .defined(PLAYABLE_E1M2_SHOT_STATIC_FIRST) || .defined(SHOT_SF_BANK_LOCAL_MOVERS)
        lda     a:ShotMoverGroupTable,x
.else
        lda     f:ShotMoverGroupTable,x
.endif
        cmp     #$ffff
        beq     @Done
        cmp     w_sf_clip_hi
        bcc     @GrpXMax
        bne     @GroupNextC1
@GrpXMax:
.if .defined(PLAYABLE_E1M2_SHOT_STATIC_FIRST) || .defined(SHOT_SF_BANK_LOCAL_MOVERS)
        lda     a:ShotMoverGroupTable+2,x
.else
        lda     f:ShotMoverGroupTable+2,x
.endif
        cmp     w_sf_clip_lo
        bcc     @GroupNextC0
        .repeat 2, J
        lda     w_sf_clip_hi+2*(J+1)
.if .defined(PLAYABLE_E1M2_SHOT_STATIC_FIRST) || .defined(SHOT_SF_BANK_LOCAL_MOVERS)
        cmp     a:ShotMoverGroupTable+4*(J+1),x
        bcc     @GroupNextC0
        lda     a:ShotMoverGroupTable+4*(J+1)+2,x
.else
        cmp     f:ShotMoverGroupTable+4*(J+1),x
        bcc     @GroupNextC0
        lda     f:ShotMoverGroupTable+4*(J+1)+2,x
.endif
        cmp     w_sf_clip_lo+2*(J+1)
        bcc     @GroupNextC0
        .endrepeat
        txa
        clc
        adc     #16
        sta     w_sf_grp_off
.if .defined(PLAYABLE_E1M2_SHOT_STATIC_FIRST) || .defined(SHOT_SF_BANK_LOCAL_MOVERS)
        lda     a:ShotMoverGroupTable+14,x
        sta     w_sf_mov_end
        lda     a:ShotMoverGroupTable+12,x
.else
        lda     f:ShotMoverGroupTable+14,x
        sta     w_sf_mov_end
        lda     f:ShotMoverGroupTable+12,x
.endif
        tax
        bra     @MoverEntry
@Done:
        stx     w_sf_grp_off
        lda     w_sf_mov_end
.ifdef SHOT_SF_BANK_LOCAL_MOVERS
        plb
        sta     a:w_sf_mov_off
.elseif .defined(PLAYABLE_E1M2_SHOT_STATIC_FIRST)
        sta     w_sf_mov_off
        plb
.else
        sta     w_sf_mov_off
.endif
        clc
        rtl
        .popseg
.endif
.ifdef PLAYABLE_E1M1_WALK_TAIL_BYTES
        .include "quake/WalkTailCertificate.s"
        .assert * - WalkHullData <= $8000, error, "Walk-tail certificate exceeds the hull half-bank"
.endif
.import __BSP_SHOT_HULL_LOAD__, __BSP_SHOT_HULL_RUN__
.assert __BSP_SHOT_HULL_RUN__ = BSP_CPU_CODE_ADDRESS(__BSP_SHOT_HULL_LOAD__), lderror, "Shot hull needs the S-CPU ROM mirror"
.segment "BSP_SHOT_HULL"
ShotHullData:
.ifdef PLAYABLE_SHOT_HULL_BYTES
  .ifndef PLAYABLE_SHOT_HULL_STORED_BYTES
PLAYABLE_SHOT_HULL_STORED_BYTES = PLAYABLE_SHOT_HULL_BYTES
  .endif
  .ifdef PLAYABLE_CASTLE_CLEAR_BOXES
        ; The linker proves that no direct or live plane references the
        ; third coefficients. Keep the following player hull at its address.
    .ifdef PLAYABLE_E1M2_INDEXED_MOVERS
      .ifdef PLAYABLE_E1M2_SHOT_STATIC_FIRST
        .incbin "Data/PlayableShotDispatch.bin"
        .assert *-ShotHullData = PLAYABLE_SHOT_HULL_PLANES, error, "Unchained shot node table length changed"
        .incbin "Data/PlayableShotHull.bin", PLAYABLE_SHOT_HULL_PLANES, PLAYABLE_SHOT_HULL_THIRD-PLAYABLE_SHOT_HULL_PLANES
      .else
        .incbin "Data/PlayableShotDispatch.bin"
        .assert *-ShotHullData = PLAYABLE_SHOT_HULL_E1M2_COLD_END, error, "Indexed shot prefix length changed"
        .incbin "Data/PlayableShotHull.bin", PLAYABLE_SHOT_HULL_E1M2_COLD_END, PLAYABLE_SHOT_HULL_THIRD-PLAYABLE_SHOT_HULL_E1M2_COLD_END
      .endif
    .else
        .incbin "Data/PlayableShotHull.bin", 0, PLAYABLE_SHOT_HULL_THIRD
    .endif
TryE1M2PointBoxes:
        RW_assume a16i16
        .assert .defined(WALK_BIAS_DP), error, "Castle corridors need sorted direct-page endpoints"
        ldx     z:w_biased_from_dp+2
.macro E1M2_CLEAR_AXIS axis, lo, hi, miss
        lda     z:w_biased_from_dp+axis
        cmp     #lo
        bcc     miss
        lda     #hi
        cmp     z:w_biased_to_dp+axis
        bcc     miss
.endmacro
.macro E1M2_CLEAR_BOX ymin, ymax, xmin, xmax, zmin, zmax
        .local reject
        cpx     #ymin
        bcc     reject
        lda     #ymax
        cmp     z:w_biased_to_dp+2
        bcc     reject
        E1M2_CLEAR_AXIS 0, xmin, xmax, reject
        E1M2_CLEAR_AXIS 4, zmin, zmax, reject
        sec
        rtl
reject:
.endmacro
        .include "Data/PlayableCastleClear.i"
        clc
        rtl
.delmacro E1M2_CLEAR_BOX
    .ifdef PLAYABLE_E1M2_MOVER_GROUPS
        .include "quake/ShotPrefix.i"
    .endif
.delmacro E1M2_CLEAR_AXIS
        .res PLAYABLE_SHOT_HULL_STORED_BYTES-(*-ShotHullData), 0
  .else
        .incbin "Data/PlayableShotHull.bin", 0, PLAYABLE_SHOT_HULL_STORED_BYTES
  .endif
.assert *-ShotHullData = PLAYABLE_SHOT_HULL_STORED_BYTES, error, "Playable shot hull asset length changed"
  .ifdef PLAYABLE_SHOT_RESUME_BYTES
ShotResumeGrid:
        .incbin "Data/PlayableShotResume.bin"
        .assert *-ShotResumeGrid = PLAYABLE_SHOT_RESUME_BYTES, error, "Point-hull resume asset length changed"
    .ifdef PLAYABLE_SHOT_TAIL_MASK_BYTES
        .pushseg
        .segment "BSP_CPU_SHOT_TAIL_MASK"
ShotTailColumnMasks:
      .ifdef PLAYABLE_SHOT_TAIL_PACKED_BYTES
        .assert PLAYABLE_SHOT_TAIL_PACKED_BYTES * 2 = PLAYABLE_SHOT_TAIL_MASK_BYTES, error, "Point-tail column count changed"
        .incbin "Data/PlayableShotTailMask.bin", 0, PLAYABLE_SHOT_TAIL_PACKED_BYTES
ShotTailMaskDictionary:
        .incbin "Data/PlayableShotTailMask.bin", PLAYABLE_SHOT_TAIL_PACKED_BYTES
        .assert *-ShotTailMaskDictionary = PLAYABLE_SHOT_TAIL_DICTIONARY_BYTES, error, "Point-tail mask dictionary length changed"
      .else
        .incbin "Data/PlayableShotTailMask.bin"
        .assert *-ShotTailColumnMasks = PLAYABLE_SHOT_TAIL_MASK_BYTES, error, "Point-tail certificate asset length changed"
      .endif
        .popseg
    .endif
    .ifdef PLAYABLE_E1M1_POINT_OBLIQUE
        .assert *-ShotHullData <= $8000, error, "E1M1 point hull and resume grid exceed one halfbank"
        .pushseg
        .segment "BSP_WALK_HULL"
        ; Both helpers use far dispatch and long table reads. Keep the larger
        ; point hull contiguous and use the remaining player hull bank space.
        .include "quake/PointTraceVerticalResume.s"
        .include "quake/PointTraceObliqueBounds.s"
        .assert *-WalkHullData <= $8000, error, "E1M1 player hull and point helpers exceed one halfbank"
      .ifdef PLAYABLE_SHOT_PAIR_VISITS
        .segment "BSP_CPU_SHOT_PAIR"
        .include "quake/PointTracePairResume.s"
      .endif
        .popseg
    .endif
  .endif
.elseif .defined(PLAYABLE_START_FOOTING_BYTES)
        ; All START point hull planes have at most two nonzero components.
        ; The checked third-coefficient array is unused on this map.
        .incbin "Data/QuakeBSPShotHull.bin", 0, SHOT_HULL_THIRD_COEFFICIENTS
        .include "quake/StartEdgeSupport.s"
        .res SHOT_HULL_BYTES-(*-ShotHullData), 0
        .assert *-ShotHullData = SHOT_HULL_BYTES, error, "START shot hull length changed"
.else
        .incbin "Data/QuakeBSPShotHull.bin"
.assert *-ShotHullData = SHOT_HULL_BYTES, error, "Shot hull asset length changed"
.endif
.ifdef PLAYABLE_WALK_HULL_SPLIT_THIRD
WalkHullThirdData:
  .if .defined(PLAYABLE_CASTLE_WALK_BOXES) .or .defined(PLAYABLE_E1M2_MOVER_GROUPS)
    .ifdef PLAYABLE_CASTLE_WALK_BOXES
TryE1M2WalkBoxes:
        RW_assume a16i16
        .assert .defined(WALK_BIAS_DP), error, "Castle walk corridors need sorted direct-page endpoints"
        ldx     z:w_biased_from_dp+2
.macro E1M2_CLEAR_AXIS axis, lo, hi, miss
        lda     z:w_biased_from_dp+axis
        cmp     #lo
        bcc     miss
        lda     #hi
        cmp     z:w_biased_to_dp+axis
        bcc     miss
.endmacro
.macro E1M2_CLEAR_BOX ymin, ymax, xmin, xmax, zmin, zmax
        .local reject
        cpx     #ymin
        bcc     reject
        lda     #ymax
        cmp     z:w_biased_to_dp+2
        bcc     reject
        E1M2_CLEAR_AXIS 0, xmin, xmax, reject
        E1M2_CLEAR_AXIS 4, zmin, zmax, reject
        sec
        rtl
reject:
.endmacro
        .include "Data/PlayableCastleWalkClear.i"
        clc
        rtl
.delmacro E1M2_CLEAR_BOX
.delmacro E1M2_CLEAR_AXIS
    .endif
    .ifdef PLAYABLE_E1M2_MOVER_GROUPS
.macro E1M2_GROUP_CHARGE first_debt, rep_debt, stack_entries, max_stack, bit_mask, fail_label
        .local @First, @Done
        lda     z:w_sp
        cmp     #(stack_entries - max_stack)*8+1
        bcs     fail_label
        lda     a:w_tail_charge
        bit     #bit_mask
        beq     @First
        lda     z:w_limit
        cmp     #rep_debt+1
        bcc     fail_label
        sec
        sbc     #rep_debt
        sta     z:w_limit
        bra     @Done
@First:
        lda     z:w_limit
        cmp     #first_debt+1
        bcc     fail_label
        sec
        sbc     #first_debt
        sta     z:w_limit
        lda     a:w_tail_charge
        ora     #($8000 | bit_mask)
        sta     a:w_tail_charge
@Done:
.endmacro
.macro E1M2_MOVER_GROUP_SKIP_FN fn_name, stack_entries, m00_node, m07_node, m19_node, m26_node, m29_node, m00_y_hi, m00_x_lo, m00_debt, m00_rep, m00_stack, m07_x_hi, m07_debt, m07_rep, m07_stack, m07_y_lo, m07_y_debt, m07_y_rep, m07_y_stack, m07_18_x_hi, m07_18_x_debt, m07_18_x_rep, m07_18_x_stack, m07_18_y_lo, m07_18_y_debt, m07_18_y_rep, m07_18_y_stack, m26_x_lo, m26_west_x, m26_west_y, m26_debt, m26_rep, m26_stack, m29_y_hi, m26_all_debt, m26_all_rep, m26_all_stack
        .local @CheckM07, @CheckM07Y, @CheckM07_18X, @CheckM07_18Y, @CheckM26, @SkipM00, @SkipM26All, @SkipM26Only, @NoSkipTop, @NoSkipMid, @NoSkipMid2, @NoSkip
fn_name:
        RW_assume a16i16
        lda     a:w_tail_charge
        inc
        beq     @NoSkipTop
        cpx     #m00_node
        bne     @CheckM07
        lda     z:w_biased_to_dp+2
        cmp     #m00_y_hi
        bcc     @SkipM00
        lda     z:w_biased_from_dp+0
        cmp     #m00_x_lo
        bcc     @NoSkipTop
@SkipM00:
        E1M2_GROUP_CHARGE m00_debt, m00_rep, stack_entries, m00_stack, $0001, @NoSkipTop
        ldx     #m07_node
        bra     @CheckM07
@NoSkipTop:
        clc
        rtl
@CheckM07:
        cpx     #m07_node
        beq     :+
        jmp     @CheckM26
:       lda     z:w_biased_to_dp+0
        cmp     #m07_x_hi
        bcs     @CheckM07Y
        E1M2_GROUP_CHARGE m07_debt, m07_rep, stack_entries, m07_stack, $0002, @NoSkipMid
        ldx     #m26_node
        jmp     @CheckM26
@CheckM07Y:
        lda     z:w_biased_from_dp+2
        cmp     #m07_y_lo
        bcc     @CheckM07_18X
        E1M2_GROUP_CHARGE m07_y_debt, m07_y_rep, stack_entries, m07_y_stack, $0010, @CheckM07_18X
        ldx     #m26_node
        jmp     @CheckM26
@NoSkipMid:
        clc
        rtl
@CheckM07_18X:
        lda     z:w_biased_to_dp+0
        cmp     #m07_18_x_hi
        bcs     @CheckM07_18Y
        E1M2_GROUP_CHARGE m07_18_x_debt, m07_18_x_rep, stack_entries, m07_18_x_stack, $0020, @NoSkipMid2
        lda     #m19_node
        sec
        rtl
@CheckM07_18Y:
        lda     z:w_biased_from_dp+2
        cmp     #m07_18_y_lo
        bcc     @NoSkipMid2
        E1M2_GROUP_CHARGE m07_18_y_debt, m07_18_y_rep, stack_entries, m07_18_y_stack, $0040, @NoSkipMid2
        lda     #m19_node
        sec
        rtl
@NoSkipMid2:
        clc
        rtl
@CheckM26:
  .if .defined(TryE1M2ShotGroupPrefix) && .xmatch({fn_name}, {TryE1M2ShotGroupSkip})
        jsr     TryE1M2ShotGroupPrefix
        bcs     @SkipM26All
  .endif
        lda     z:w_biased_from_dp+0
        cmp     #m26_x_lo
        bcc     @NoSkipMid2
        lda     z:w_biased_to_dp+2
        cmp     #m29_y_hi
        bcc     @SkipM26All
  .if .defined(E1M2_SHOT_SOUTH_Y_STOP) && .xmatch({fn_name}, {TryE1M2ShotGroupSkip})
        ; A holds reverse-biased min Y. Both endpoints must lie in the
        ; southern strip, which shares the X limit and both charge paths.
        cmp     #E1M2_SHOT_SOUTH_Y_STOP
        bcs     :+
        lda     z:w_biased_from_dp+2
        cmp     #E1M2_SHOT_SOUTH_Y_LO
        bcs     @SkipM26All
:
  .endif
        ; In the west both maxima must clear the certified bounds.
        ; The smaller reverse-biased word holds the larger world coordinate.
        lda     z:w_biased_from_dp
        cmp     #m26_west_x
        bcc     @SkipM26Only
        lda     z:w_biased_from_dp+2
        cmp     #m26_west_y
        bcc     @SkipM26Only
@SkipM26All:
        E1M2_GROUP_CHARGE m26_all_debt, m26_all_rep, stack_entries, m26_all_stack, $0004, @SkipM26Only
        lda     #$ffff
        sec
        rtl
@SkipM26Only:
        E1M2_GROUP_CHARGE m26_debt, m26_rep, stack_entries, m26_stack, $0008, @NoSkip
        lda     #m29_node
        sec
        rtl
@NoSkip:
        clc
        rtl
.endmacro
        E1M2_MOVER_GROUP_SKIP_FN TryE1M2ShotGroupSkip, SHOT_HULL_STACK_ENTRIES, PLAYABLE_SHOT_HULL_E1M2_TAIL_ROOT, E1M2_SHOT_M07_NODE, E1M2_SHOT_M19_NODE, E1M2_SHOT_M26_NODE, E1M2_SHOT_M29_NODE, E1M2_SHOT_M00_Y_HI, E1M2_SHOT_M00_X_LO, E1M2_SHOT_M00_DEBT, E1M2_SHOT_M00_REP, E1M2_SHOT_M00_STACK, E1M2_SHOT_M07_X_HI, E1M2_SHOT_M07_DEBT, E1M2_SHOT_M07_REP, E1M2_SHOT_M07_STACK, E1M2_SHOT_M07_Y_LO, E1M2_SHOT_M07_Y_DEBT, E1M2_SHOT_M07_Y_REP, E1M2_SHOT_M07_Y_STACK, E1M2_SHOT_M07_18_X_HI, E1M2_SHOT_M07_18_X_DEBT, E1M2_SHOT_M07_18_X_REP, E1M2_SHOT_M07_18_X_STACK, E1M2_SHOT_M07_18_Y_LO, E1M2_SHOT_M07_18_Y_DEBT, E1M2_SHOT_M07_18_Y_REP, E1M2_SHOT_M07_18_Y_STACK, E1M2_SHOT_M26_X_LO, E1M2_SHOT_M26_WEST_X, E1M2_SHOT_M26_WEST_Y, E1M2_SHOT_M26_DEBT, E1M2_SHOT_M26_REP, E1M2_SHOT_M26_STACK, E1M2_SHOT_M29_Y_HI, E1M2_SHOT_M26_ALL_DEBT, E1M2_SHOT_M26_ALL_REP, E1M2_SHOT_M26_ALL_STACK
        E1M2_MOVER_GROUP_SKIP_FN TryE1M2WalkGroupSkip, WALK_HULL_STACK_ENTRIES, PLAYABLE_WALK_HULL_E1M2_TAIL_ROOT, E1M2_WALK_M07_NODE, E1M2_WALK_M19_NODE, E1M2_WALK_M26_NODE, E1M2_WALK_M29_NODE, E1M2_WALK_M00_Y_HI, E1M2_WALK_M00_X_LO, E1M2_WALK_M00_DEBT, E1M2_WALK_M00_REP, E1M2_WALK_M00_STACK, E1M2_WALK_M07_X_HI, E1M2_WALK_M07_DEBT, E1M2_WALK_M07_REP, E1M2_WALK_M07_STACK, E1M2_WALK_M07_Y_LO, E1M2_WALK_M07_Y_DEBT, E1M2_WALK_M07_Y_REP, E1M2_WALK_M07_Y_STACK, E1M2_WALK_M07_18_X_HI, E1M2_WALK_M07_18_X_DEBT, E1M2_WALK_M07_18_X_REP, E1M2_WALK_M07_18_X_STACK, E1M2_WALK_M07_18_Y_LO, E1M2_WALK_M07_18_Y_DEBT, E1M2_WALK_M07_18_Y_REP, E1M2_WALK_M07_18_Y_STACK, E1M2_WALK_M26_X_LO, E1M2_WALK_M26_WEST_X, E1M2_WALK_M26_WEST_Y, E1M2_WALK_M26_DEBT, E1M2_WALK_M26_REP, E1M2_WALK_M26_STACK, E1M2_WALK_M29_Y_HI, E1M2_WALK_M26_ALL_DEBT, E1M2_WALK_M26_ALL_REP, E1M2_WALK_M26_ALL_STACK
.delmacro E1M2_MOVER_GROUP_SKIP_FN
.delmacro E1M2_GROUP_CHARGE
    .endif
        .res (PLAYABLE_WALK_HULL_BYTES - PLAYABLE_WALK_HULL_THIRD) - (* - WalkHullThirdData), 0
  .else
        .incbin "Data/PlayableWalkHull.bin", PLAYABLE_WALK_HULL_THIRD, PLAYABLE_WALK_HULL_BYTES-PLAYABLE_WALK_HULL_THIRD
  .endif
.assert *-ShotHullData <= $8000, error, "Shot hull and walk coefficients exceed a halfbank"
.endif
