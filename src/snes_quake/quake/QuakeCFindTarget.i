.ifdef PLAYABLE_E1M1_LINKED_FIND_TARGET
RW_assume a16i16
; The linker matches the seven stock sight-sharing statements. Leave their
; records intact for short budgets and other entries.
QCFindTargetSightGate:
        lda     z:qc_budget
        cmp     #8                      ; Include the next dispatch's budget check.
        bcs     :+
        jmp     QCOpSub
:       sbc     #6                      ; The interpreter already charged SUB.
        sta     z:qc_budget
        lda     a:qcg+$003e
        sec
        sbc     a:qcg+$0242
        sta     a:qcg+$0490
        eor     #$8000
        sta     z:qc_rhs
        lda     a:qcg+$035c
        eor     #$8000
        sta     z:qc_tmp
        cmp     z:qc_rhs
        lda     #0
        bcc     :+
        lda     #64
:       sta     a:qcg+$0492
        lda     a:qcg+$0038
        clc
        adc     #$00b2                  ; Wrap the edict offset like QCLoadSelf.
        tax
        lda     a:qce,x
        sta     a:qcg+$0494
        and     a:qcg+$0110
        and     #$ffc0
        sta     a:qcg+$0496
        beq     :+
        lda     #0
        bra     @NotResult
:       lda     #64
@NotResult:
        sta     a:qcg+$0498
        lda     z:qc_pc
        clc
        adc     #5*8                    ; The linked IFNOT record.
        tax
        ldy     #$049a
        sty     z:qc_c
        lda     a:qcg+$0492
        and     a:qcg+$0498             ; Both comparison results are 0 or 64.
        sta     a:qcg,y
        beq     @CheckClient
        txa
        adc     #8                      ; The packed VM offset cannot set carry.
        jmp     QuakeCDispatchTarget
@CheckClient:
        lda     f:QuakeCCode+4,x
        jmp     QuakeCDispatchTarget
.assert ^QCFindTargetSightGate = ^QuakeCDispatch, lderror, "Linked FindTarget escaped the VM bank"
.endif
