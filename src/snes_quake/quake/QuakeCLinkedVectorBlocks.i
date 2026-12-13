; The guarded vector operations stay in bank $7F and make no calls.
; Budget and PC are in low WRAM, so neither is visible to the body.
.assert qce + QC_EDICT_BYTES <= $10000, lderror, "QuakeC edicts cross their WRAM bank"
.assert qcg + QC_GLOBAL_BYTES <= $10000, lderror, "QuakeC globals cross their WRAM bank"

.macro QC_VECTOR_BLOCK_GUARD following_pc, first_actor, first_field, second_actor, second_field
.local Fallback, Body
    .if first_field + 6 > QC_EDICT_BYTES || second_field + 6 > QC_EDICT_BYTES
        jmp     QCLoadSelfVector
    .else
        lda     z:qc_budget
        cmp     #8                     ; Dispatch already charged the first statement.
        bcc     Fallback
        lda     a:qcg+first_actor
        cmp     #QC_EDICT_BYTES-first_field-5
        bcs     Fallback
        lda     a:qcg+second_actor
        cmp     #QC_EDICT_BYTES-second_field-5
        bcc     Body
Fallback:
        jmp     QCLoadSelfVector       ; The original interior entries handle every later statement.
Body:
        lda     z:qc_budget
        sec
        sbc     #7
        sta     z:qc_budget
        lda     #following_pc
        sta     z:qc_pc
    .endif
.endmacro

.macro QC_VECTOR_BLOCK_LOAD actor, field, result, self_load
  .if !self_load
        lda     #result
        sta     z:qc_c
  .endif
        ldx     a:qcg+actor
  .repeat 3, I
        lda     a:qce+field+2*I,x
        sta     a:qcg+result+2*I
  .endrepeat
.endmacro

.macro QC_VECTOR_BLOCK_ADD left, right, result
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
.endmacro

.macro QC_VECTOR_BLOCK_STORE source, destination
  .repeat 3, I
        lda     a:qcg+source+2*I
        sta     a:qcg+destination+2*I
  .endrepeat
.endmacro

.macro QC_VECTOR_BLOCK_FINISH source, destination
        ldx     #source
        ldy     #destination
        jmp     QuakeCDispatch
.endmacro
