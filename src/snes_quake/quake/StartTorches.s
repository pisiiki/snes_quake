; NMI advances the two authored MDL groups. Stage the selected frames into
; the frozen alias command, shared by X2 and X3.
.include "Data/QuakeBSPTorches.i"

START_TORCH_FRAME_OFFSETS = GSU_START_AMBIENT_FRAMES + 9

.pushseg
.segment "BSS"
start_torch_clock: .res 2       ; Low byte wall-torch tick, high byte large-flame tick.
start_torch_staged_clock: .res 2
.ifdef BSP_WORLD_SLIPGATE_FRAME_0
START_SLIPGATE_TICKS_PER_FRAME = 12 ; Two stock 10 Hz animation ticks at 60 Hz.
START_SLIPGATE_CYCLE_TICKS = 7 * START_SLIPGATE_TICKS_PER_FRAME
start_slipgate_clock: .res 2
.endif

.segment "CODE"
StartInitTorches:
        RW_assume a16i16
        lda     #0
        sta     f:start_torch_clock
        sta     f:start_torch_staged_clock
.ifdef BSP_WORLD_SLIPGATE_FRAME_0
        sta     f:start_slipgate_clock
.endif
        rts

StartStepTorches:
        RW_assume a16i16
        lda     f:start_torch_clock
        clc
        adc     #$0101
        cmp     #(QC_START_TORCH_LARGE_TICKS << 8)
        bcc     :+
        and     #$00ff
:       pha
        and     #$00ff
        cmp     #QC_START_TORCH_SMALL_TICKS
        pla
        bcc     :+
        and     #$ff00
:       sta     f:start_torch_clock
.ifdef BSP_WORLD_SLIPGATE_FRAME_0
        lda     f:start_slipgate_clock
        inc     a
        cmp     #START_SLIPGATE_CYCLE_TICKS
        bcc     :+
        lda     #0
:       sta     f:start_slipgate_clock
.endif
        rts

StartStageTorches:
        RW_assume a16i16
        phy
        lda     f:start_torch_clock
        sta     f:start_torch_staged_clock
        tay
        and     #$00ff
        tax
        lda     f:StartTorchSmallOffsets,x
        and     #$00ff
        pha
        tya
        xba
        and     #$00ff
        tax
        lda     f:StartTorchLargeOffsets,x
        and     #$00ff
        xba
        ora     1,s
        plx
        sta     f:GSU_DATA_BASE+START_TORCH_FRAME_OFFSETS
.ifdef BSP_WORLD_SLIPGATE_FRAME_0
        lda     f:start_slipgate_clock
        tax
        lda     f:StartSlipgateTextureByTick,x
        and     #$00ff
  .ifdef PLAYABLE_RESIDENT_WORLD
        pha
        lda     f:GSU_DATA_BASE+GSU_START_SLIPGATE_TEXTURE_OFFSET
        tax
        and     #$00ff
        cmp     1,s
        beq     @SlipgateUnchanged
        txa
        bit     #$0100
        beq     @SlipgateStore
        lda     #0
        sta     f:GSU_DATA_BASE+GSU_RESIDENT_WORLD_STATUS
@SlipgateStore:
        pla
        sta     f:GSU_DATA_BASE+GSU_START_SLIPGATE_TEXTURE_OFFSET
        bra     @SlipgateDone
@SlipgateUnchanged:
        pla
@SlipgateDone:
  .else
        sta     f:GSU_DATA_BASE+GSU_START_SLIPGATE_TEXTURE_OFFSET
  .endif
.endif
        ply
        rts

START_TORCH_PHASE_TABLES
.ifdef BSP_WORLD_SLIPGATE_FRAME_0
StartSlipgateTextureByTick:
        .repeat 7, Frame
          .repeat START_SLIPGATE_TICKS_PER_FRAME
            .byte .ident(.concat("BSP_WORLD_SLIPGATE_FRAME_", .sprintf("%d", Frame)))
          .endrepeat
        .endrepeat
        .byte 0 ; Pad final 16-bit phase lookup.
.endif
.popseg
