; No alternate entry into these terminal sequences. Charge each original
; instruction, including the implicit DONE after the optional callback.
QCOpParmReturn:
        QC_LOAD_AB_XY 1
        .repeat 3, I
        lda     a:qcg+I*2,x
        sta     a:qcg+8+I*2
        .endrepeat
        bra     QCCallbackReturn

QCOpStateReturn:
        QC_LOAD_AB_XY 1
        lda     a:qcg,x
        ldx     a:qcg+QC_GLOBAL_SELF
        sta     a:qce+QC_FIELD_FRAME,x
        lda     a:qcg+QC_GLOBAL_TIME
        clc
        adc     #6
        sta     a:qce+QC_FIELD_NEXTTHINK,x
        lda     a:qcg,y
        sta     a:qce+QC_FIELD_THINK,x
QCCallbackReturn:
        ldx     z:qc_c
        beq     @Done
        dec     z:qc_budget
        beq     @Fault
.ifndef PLAYABLE_E1M1_STATEMENT_BATCH
        inc     a:.loword(quakec_statements)
.endif
        lda     a:qcg,x
        jsr     QuakeCInvoke
        lda     a:.loword(quakec_fault)
        bne     @Exit
@Done:  dec     z:qc_budget
        beq     @Fault
.ifndef PLAYABLE_E1M1_STATEMENT_BATCH
        inc     a:.loword(quakec_statements)
.endif
        ldx     #0
        jmp     QCOpReturnCopy
@Fault: jmp     QCNoOpcode
@Exit:  rts
