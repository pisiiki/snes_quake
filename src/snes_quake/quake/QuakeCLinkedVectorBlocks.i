; The guarded vector operations stay in bank $7F and make no calls.
; Budget and PC are in low WRAM, so neither is visible to the body.
.assert qce + QC_EDICT_BYTES <= $10000, lderror, "QuakeC edicts cross their WRAM bank"
.assert qcg + QC_GLOBAL_BYTES <= $10000, lderror, "QuakeC globals cross their WRAM bank"

QC_VB_FUSED .set 0
QC_VB_FOLLOWING_PC .set 0
QC_VB_FIRST_ACTOR .set 0
QC_VB_SECOND_ACTOR .set 0
QC_VB_STAGE .set 0
QC_VB_PAIR_INDEX .set 0
QC_VB_A1 .set 0
QC_VB_F1 .set 0
QC_VB_R1 .set 0
QC_VB_S1 .set 0
QC_VB_A2 .set 0
QC_VB_F2 .set 0
QC_VB_R2 .set 0
QC_VB_S2 .set 0
QC_VB_ADD_RESULT .set 0

.macro QC_VECTOR_BLOCK_GUARD following_pc, first_actor, first_field, second_actor, second_field
.local Fallback, Body
    .if first_field + 6 > QC_EDICT_BYTES || second_field + 6 > QC_EDICT_BYTES
        QC_VB_FUSED .set 0
        jmp     QCLoadSelfVector
    .else
        QC_VB_FUSED .set 1
        QC_VB_FOLLOWING_PC .set following_pc
        QC_VB_FIRST_ACTOR .set first_actor
        QC_VB_SECOND_ACTOR .set second_actor
        QC_VB_STAGE .set 0
        QC_VB_PAIR_INDEX .set 0
        lda     z:qc_budget
        sec
        sbc     #7                     ; Dispatch already charged the first statement.
        beq     Fallback               ; budget == 7 -> need >= 8.
        bcc     Fallback               ; budget < 7.
        tax                            ; Keep decremented budget in X until Body.
        lda     a:qcg+first_actor
        cmp     #QC_EDICT_BYTES-first_field-5
        bcs     Fallback
        tay                            ; Keep checked first_actor in Y.
        lda     a:qcg+second_actor
        cmp     #QC_EDICT_BYTES-second_field-5
        bcc     Body
Fallback:
        ldx     #(following_pc - 8*8)   ; Restore the statement offset after TAX.
        jmp     QCLoadSelfVector       ; The original interior entries handle every later statement.
Body:
        stx     z:qc_budget
      .ifndef PLAYABLE_E1M1_VM_PBR_DISPATCH
        lda     #following_pc
        sta     z:qc_pc
      .endif
        ; Y holds first_actor; first pair uses it via TYX without reloading qcg.
    .endif
.endmacro

.macro QC_VECTOR_BLOCK_LOAD actor, field, result, self_load
  .if QC_VB_FUSED
    .if QC_VB_STAGE = 0
        QC_VB_A1 .set actor
        QC_VB_F1 .set field
        QC_VB_R1 .set result
        QC_VB_S1 .set self_load
        QC_VB_STAGE .set 1
    .else
        QC_VB_A2 .set actor
        QC_VB_F2 .set field
        QC_VB_R2 .set result
        QC_VB_S2 .set self_load
        QC_VB_STAGE .set 2
    .endif
  .else
    .if !self_load
        lda     #result
        sta     z:qc_c
    .endif
        ldx     a:qcg+actor
    .repeat 3, I
        lda     a:qce+field+2*I,x
        sta     a:qcg+result+2*I
    .endrepeat
  .endif
.endmacro

.macro QC_VECTOR_BLOCK_ADD left, right, result
  .if QC_VB_FUSED
        .assert (QC_VB_STAGE = 2) && (QC_VB_A1 = QC_VB_A2) && (left = QC_VB_R1) && (right = QC_VB_R2), error, "Unexpected QC_VECTOR_BLOCK_ADD sequence"
        QC_VB_ADD_RESULT .set result
        QC_VB_STAGE .set 3
  .else
        lda     #result
        sta     z:qc_c
        lda     #right
        sta     z:qc_b
    .repeat 3, I
        lda     a:qcg+left+2*I
        clc
        adc     a:qcg+right+2*I
        sta     a:qcg+result+2*I
    .endrepeat
  .endif
.endmacro

.macro QC_VECTOR_BLOCK_STORE source, destination, dead_temps
  .if QC_VB_FUSED
        .assert (QC_VB_STAGE = 3) && (source = QC_VB_ADD_RESULT), error, "Unexpected QC_VECTOR_BLOCK_STORE sequence"
    .if QC_VB_PAIR_INDEX = 0 && QC_VB_A1 = QC_VB_FIRST_ACTOR
        tyx
    .else
        ldx     a:qcg+QC_VB_A1
    .endif
    .ifnblank dead_temps
      .if dead_temps <> 0
    .repeat 3, I
        lda     a:qce+QC_VB_F1+2*I,x
        clc
        adc     a:qce+QC_VB_F2+2*I,x
        sta     a:qcg+destination+2*I
    .endrepeat
      .else
    .repeat 3, I
        lda     a:qce+QC_VB_F1+2*I,x
        sta     a:qcg+QC_VB_R1+2*I
        ldy     a:qce+QC_VB_F2+2*I,x
        sty     a:qcg+QC_VB_R2+2*I
        clc
        adc     a:qcg+QC_VB_R2+2*I
        sta     a:qcg+source+2*I
        sta     a:qcg+destination+2*I
    .endrepeat
      .endif
    .else
    .repeat 3, I
        lda     a:qce+QC_VB_F1+2*I,x
        sta     a:qcg+QC_VB_R1+2*I
        ldy     a:qce+QC_VB_F2+2*I,x
        sty     a:qcg+QC_VB_R2+2*I
        clc
        adc     a:qcg+QC_VB_R2+2*I
        sta     a:qcg+source+2*I
        sta     a:qcg+destination+2*I
    .endrepeat
    .endif
    .if QC_VB_PAIR_INDEX = 1
        lda     #source
        sta     z:qc_c
        lda     #QC_VB_R2
        sta     z:qc_b
    .endif
        QC_VB_PAIR_INDEX .set QC_VB_PAIR_INDEX + 1
        QC_VB_STAGE .set 0
  .else
    .repeat 3, I
        lda     a:qcg+source+2*I
        sta     a:qcg+destination+2*I
    .endrepeat
  .endif
.endmacro

.macro QC_VECTOR_BLOCK_FINISH source, destination
        ldx     #source
        ldy     #destination
  .if QC_VB_FUSED && .defined(PLAYABLE_E1M1_VM_PBR_DISPATCH)
        lda     #QC_VB_FOLLOWING_PC
        jmp     QuakeCDispatchTarget
  .else
        jmp     QuakeCDispatch
  .endif
.endmacro
