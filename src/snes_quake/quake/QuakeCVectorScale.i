QCOpScaleLeft:
.if .defined(PLAYABLE_MAP_ID) && .defined(PLAYABLE_E1M1_LAZY_QC_OPERANDS)
        ; Read the scalar once. The result may overlap the input vector,
        ; so fetch each component immediately before its ordered multiply.
        QC_LOAD_AB_XY 1
        sty     z:qc_a
        lda     a:qcg,x
        bra     QCScaleDecoded
QCOpScale:
        QC_LOAD_AB_XY 1
        stx     z:qc_a
        lda     a:qcg,y
QCScaleDecoded:
.ifdef QC_SCALE_VECTOR_M7_DIRECT
        ldx     z:qc_a
        ldy     z:qc_c
        jsl     QCScaleVectorM7
.else
        sta     z:qc_rhs
        ldy     z:qc_c                  ; QCMulRound preserves Y.
        .repeat 3, I
        ldx     z:qc_a
        lda     a:qcg+2*I,x
        jsr     QCMulRound
        sta     a:qcg+2*I,y
        .endrepeat
.endif
.else
.ifdef PLAYABLE_E1M1_LAZY_QC_OPERANDS
        jsr     QCReadOperands
.endif
        ldx     z:qc_a
        ldy     z:qc_b
        stx     z:qc_b
        sty     z:qc_a
.ifdef PLAYABLE_E1M1_LAZY_QC_OPERANDS
        bra     QCScaleDecoded
.endif
QCOpScale:
.ifdef PLAYABLE_E1M1_LAZY_QC_OPERANDS
        jsr     QCReadOperands
QCScaleDecoded:
.endif
        ldx     z:qc_b
        lda     a:qcg,x
        sta     z:qc_rhs
        lda     #3
        sta     z:qc_size
@Component:
        ldx     z:qc_a
        lda     a:qcg,x
        jsr     QCMulRound
        ldy     z:qc_c
        sta     a:qcg,y
        inc     z:qc_a
        inc     z:qc_a
        inc     z:qc_c
        inc     z:qc_c
        dec     z:qc_size
        bne     @Component
.endif
        jmp     QuakeCDispatch
