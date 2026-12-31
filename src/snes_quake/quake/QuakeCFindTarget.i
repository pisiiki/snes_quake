.ifdef PLAYABLE_E1M1_LINKED_FIND_TARGET
.ifndef QC_FIND_TARGET_TIME
QC_FIND_TARGET_TIME       = $003e
QC_FIND_TARGET_CONST      = $0242
QC_FIND_TARGET_T0         = $0490
QC_FIND_TARGET_SIGHT_TIME = $035c
QC_FIND_TARGET_T1         = $0492
QC_FIND_TARGET_SELF       = $0038
QC_FIND_TARGET_SPAWNFLAGS = $00b2
QC_FIND_TARGET_T2         = $0494
QC_FIND_TARGET_MASK       = $0110
QC_FIND_TARGET_T3         = $0496
QC_FIND_TARGET_T4         = $0498
QC_FIND_TARGET_T5         = $049a
.endif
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
        lda     a:qcg+QC_FIND_TARGET_TIME
        sec
        sbc     a:qcg+QC_FIND_TARGET_CONST
        sta     a:qcg+QC_FIND_TARGET_T0
        eor     #$8000
        sta     z:qc_rhs
        lda     a:qcg+QC_FIND_TARGET_SIGHT_TIME
        eor     #$8000
        sta     z:qc_tmp
        cmp     z:qc_rhs
        lda     #0
        bcc     :+
        lda     #64
:       sta     a:qcg+QC_FIND_TARGET_T1
        lda     a:qcg+QC_FIND_TARGET_SELF
        clc
        adc     #QC_FIND_TARGET_SPAWNFLAGS ; Wrap the edict offset like QCLoadSelf.
        tax
        lda     a:qce,x
        sta     a:qcg+QC_FIND_TARGET_T2
        and     a:qcg+QC_FIND_TARGET_MASK
        and     #$ffc0
        sta     a:qcg+QC_FIND_TARGET_T3
        beq     :+
        lda     #0
        bra     @NotResult
:       lda     #64
@NotResult:
        sta     a:qcg+QC_FIND_TARGET_T4
        lda     z:qc_pc
        clc
        adc     #5*8                    ; The linked IFNOT record.
        tax
        ldy     #QC_FIND_TARGET_T5
        sty     z:qc_c
        lda     a:qcg+QC_FIND_TARGET_T1
        and     a:qcg+QC_FIND_TARGET_T4 ; Both comparison results are 0 or 64.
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
