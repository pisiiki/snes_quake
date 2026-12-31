; Enter with Y = entry PC, X = descriptor offset, and locals == 0.
; The ordinary path still handles zero-size descriptors with >= 2 arguments.
.assert PLAYABLE_E1M1_LOCAL_COPY_END = 1, error, "Empty frames require checked end offsets"
@CheckEmptyLocalArguments:
        lda     f:QuakeCFunctions+6,x
.ifndef PLAYABLE_E1M1_SINGLE_SCALAR_ARG
        and     #$ff
.endif
        beq     @InvokeEmptyFrame
.ifdef PLAYABLE_E1M1_SINGLE_SCALAR_ARG
        cmp     #1
        bne     @EmptyMultiArg
        lda     f:QuakeCFunctions+2,x
        tax
        lda     a:qcg+8
        sta     a:qcg,x
        bra     @InvokeEmptyFrame
.endif
@EmptyMultiArg:
        phy                             ; Entry PC.
        stx     z:qc_descriptor
        lda     f:QuakeCFunctions+2,x
        sta     z:qc_local
        pha                             ; First local byte.
        stz     z:qc_size
        lda     #0
        jmp     @SaveFrameSize

@InvokeEmptyFrame:
        lda     z:qc_depth
.ifdef QC_EXPLOBOX
        cmp     #20
.else
        cmp     #12
.endif
        bcs     @EmptyDepthFault
        inc     z:qc_depth
.ifdef PLAYABLE_E1M1_VM_PBR_DISPATCH
        QC_YIELD_COORDINATE_STREAM
        tya                             ; Validated script entry PC.
        ; A checked linked entry can call its handler directly. Keep the
        ; budget fault on the same return path as an ordinary statement.
        dec     z:qc_budget
        beq     @EmptyNoOpcode
        tax
        clc
        adc     #8
        sta     z:qc_pc
        jsr     (.loword(QuakeCCode),x)
.else
        sty     z:qc_pc
        QC_YIELD_COORDINATE_STREAM
        jsr     QuakeCDispatchChecked
.endif
@EmptyReturn:
        dec     z:qc_depth
        rts
.ifdef PLAYABLE_E1M1_VM_PBR_DISPATCH
@EmptyNoOpcode:
        jsr     QCNoOpcodeTarget
        bra     @EmptyReturn
.endif
@EmptyDepthFault:
        jmp     QuakeCTrap
