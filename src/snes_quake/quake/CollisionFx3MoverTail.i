; The native trace stays authoritative on an unsupported request or when
; the FX3 reaches an outer pending child. DBR=$7F, A/X/Y are 16-bit.
FX3_MOVER_DATA_BANK_ONE = 1
.include "quake/Fx3MoverTailMemory.i"
.import Fx3RegionSweep:far

.pushseg
.segment "BSP_CPU_FX3_MOVER_TAIL"
.include "quake/CollisionFx3MoverMailbox.i"
.include "quake/WalkFx3MoverGuardFlags.i"
.assert FX3_MOVER_TAIL_CONTROL = $710000 + FX3_MOVER_CONTROL, error, "Mover control address changed"
.assert FX3_MOVER_TAIL_PENDING = $710000 + FX3_REGION_PENDING, error, "Mover stack address changed"
.assert FX3_MOVER_TAIL_POSES = $710000 + FX3_MOVER_LIVE, error, "Mover pose address changed"

.macro MOVER_RAM_STORE input, output
        lda     input
        sta     f:$710000+output
.endmacro

WalkTryFx3MoverTail:
        RW_assume a16i16
        lda     f:qc_fx3_plane_foreground_wram
        cmp     #FX3_COLLISION_COOP_PREPARED
        bne     @Decline
        lda     f:FX3_R15
        bne     @Decline
        lda     z:w_sp
        cmp     #32*8+1
        bcs     @Decline
        .repeat 3, axis
        lda     a:w_to+2*axis
        sec
        sbc     a:w_from+2*axis
        bvs     @Decline
        cmp     #$8000
        beq     @Decline
        .endrepeat
        bra     @Input
@Decline:
        clc
        rtl

@Input:
        phx
        phy
        jsl     WalkPublishFx3MoverMailbox
        jsl     WalkFx3MoverGuardFlags
        sta     f:$710000+FX3_REGION_GUARD_FLAGS
        .repeat 3, axis
        MOVER_RAM_STORE a:w_from+2*axis, FX3_REGION_FROM+2*axis
        MOVER_RAM_STORE a:w_to+2*axis, FX3_REGION_TO+2*axis
        .endrepeat
        tya
        inc
        sta     f:$710000+FX3_REGION_START_VISITS
        MOVER_RAM_STORE z:w_lo, FX3_REGION_START_LO
        MOVER_RAM_STORE z:w_hi, FX3_REGION_START_HI
        MOVER_RAM_STORE a:w_enter, FX3_REGION_START_ENTER
        MOVER_RAM_STORE a:w_secret_tail_state, FX3_REGION_SECRET_STATE
        lda     #FX3_REGION_PENDING_END
        sta     f:$710000+FX3_REGION_STACK_LIMIT

        ldx     #0
        ldy     #0
@Push:
        cpy     z:w_sp
        beq     @Launch
        lda     a:w_stack,y
        sta     f:FX3_MOVER_TAIL_PENDING+4,x
        bmi     :+
        lda     #FX3_REGION_MOVER_NODE   ; An existing positive head returns to S-CPU.
:       sta     f:FX3_MOVER_TAIL_PENDING,x
        lda     #0
        sta     f:FX3_MOVER_TAIL_PENDING+2,x
        .repeat 3, field
        lda     a:w_stack+2+2*field,y
        sta     f:FX3_MOVER_TAIL_PENDING+6+2*field,x
        .endrepeat
        tya
        clc
        adc     #8
        tay
        txa
        adc     #12
        tax
        bra     @Push

@Launch:
        txa
        clc
        adc     #FX3_REGION_PENDING
        sta     f:$710000+FX3_REGION_START_STACK
        RW      a8
        MOVER_RAM_STORE f:FX3_RAMBR, FX3_REGION_RAM_BANK
        MOVER_RAM_STORE f:FX3_ROMBR, FX3_MOVER_ROM_BANK
        lda     f:FX3_PBR
        pha
        lda     #.bankbyte(Fx3RegionSweep)
        sta     f:FX3_PBR
        RW      a16
        lda     #.loword(Fx3RegionSweep)
        sta     f:FX3_R15
@Wait:  lda     f:FX3_R15
        bne     @Wait
        RW      a8
        pla
        sta     f:FX3_PBR
        RW      a16

        lda     f:FX3_R0
        beq     @Failed
        pla                             ; Original Y/X used only for fallback.
        pla
        lda     f:FX3_R1
        sta     z:w_lo
        lda     f:FX3_R2
        sta     z:w_hi
        lda     f:FX3_R3
        sta     a:w_enter
        lda     f:$710000+FX3_REGION_SECRET_STATE
        sta     a:w_secret_tail_state

        ldx     #0
        ldy     #0
@Pull:
        txa
        cmp     f:FX3_R4
        beq     @Ready
        .repeat 4, field
        lda     f:FX3_MOVER_TAIL_PENDING+4+2*field,x
        sta     a:w_stack+2*field,y
        .endrepeat
        tya
        clc
        adc     #8
        tay
        txa
        adc     #12
        tax
        bra     @Pull
@Ready:
        sty     z:w_sp
        lda     f:FX3_R5
        tay
        lda     f:FX3_R6
        tax
        sec
        rtl
@Failed:
        ply
        plx
        clc
        rtl

.delmacro MOVER_RAM_STORE
        .res PLAYABLE_FX3_MOVER_CPU_BYTES - (* - WalkFx3MoverCpuSegmentStart), $FF
.popseg
