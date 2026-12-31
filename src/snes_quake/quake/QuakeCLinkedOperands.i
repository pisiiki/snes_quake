; Linked records encode fixed argument destinations. Keep the scalar copies
; ordered so overlapping source and destination vectors retain VM semantics.
.macro QC_STORE_VECTOR_PARM handler, destination
handler:
        ldy     #destination
        bra     QCStoreVectorSource
.endmacro
QC_STORE_VECTOR_PARM QCStoreVectorParm0, 8
QC_STORE_VECTOR_PARM QCStoreVectorParm1, 14
QC_STORE_VECTOR_PARM QCStoreVectorParm2, 20
QC_STORE_VECTOR_PARM QCStoreVectorParm3, 26
QC_STORE_VECTOR_PARM QCStoreVectorParm4, 32
.delmacro QC_STORE_VECTOR_PARM

.ifdef PLAYABLE_INDEXED_QUAKEC_FUNCTIONS
; The linker proves the live global cannot change and the saved offset still
; names the same descriptor, including its native builtin destination.
QCOpCallDescriptor:
        lda     z:qc_pc
QCOpCallDescriptorWithReturnPc:
        pha
        lda     f:QuakeCCode+2,x
        tax
        jsr     QuakeCInvokeDescriptor
        jmp     QCReturnFromCall

.ifdef PLAYABLE_E1M1_VM_PBR_DISPATCH
; The linker only pairs argument zero with CALL1 records that already
; carry a descriptor offset. Their regular entry remains callable.
QCStoreVectorParm0CallDescriptor:
        lda     f:QuakeCCode+2,x
        tax
  .repeat 3, Component
        lda     a:qcg+2*Component,x
        sta     a:qcg+8+2*Component
  .endrepeat
        dec     z:qc_budget
        bne     :+
        jmp     QCNoOpcode
:       ldx     z:qc_pc
        txa
        clc
        adc     #8
        sta     z:qc_pc
        jmp     (.loword(QuakeCCode+6),x)  ; Linked continuation for this CALL1.

.pushseg
.segment "BSP_QUAKEC_BYTECODE"
QCOpCallDescriptorStore:
        lda     z:qc_pc
QCOpCallDescriptorStoreWithReturnPc:
        pha
        lda     f:QuakeCCode+2,x
        tax
        jsr     QuakeCInvokeDescriptor
QCReturnFromCallStore:
        pla
        sta     z:qc_pc
        lda     a:.loword(quakec_fault)
        beq     :+
        rts                             ; The nested call owns the fault record.
:       ldx     z:qc_pc                 ; The linker proved this store successor.
        dec     z:qc_budget
        bne     :+
        jmp     QCNoOpcode
:       txa
        clc
        adc     #8
        sta     z:qc_pc
        jmp     QCStoreReturnWord
.assert ^QCOpCallDescriptorStore = ^QuakeCDispatch, lderror, "Linked call-store escaped the VM bank"

QCOpCallEmpty0:
        lda     z:qc_pc
QCOpCallEmpty0WithReturnPc:
        pha
        lda     f:QuakeCCode+2,x        ; Proven empty-frame script entry PC.
        tay
        jsr     QuakeCInvokeEmpty0
        jmp     QCReturnFromCall

QCOpCallEmpty0Store:
        lda     z:qc_pc
QCOpCallEmpty0StoreWithReturnPc:
        pha
        lda     f:QuakeCCode+2,x
        tay
        jsr     QuakeCInvokeEmpty0
        bra     QCReturnFromCallStore

QCOpCallEmpty1:
        lda     z:qc_pc
QCOpCallEmpty1WithReturnPc:
        pha
        lda     f:QuakeCCode+4,x        ; Proven first_local offset.
        tay
        lda     a:qcg+8
        sta     a:qcg,y
        lda     f:QuakeCCode+2,x        ; Proven empty-frame script entry PC.
        tay
        jsr     QuakeCInvokeEmpty0
        jmp     QCReturnFromCall

QCOpCallEmpty1Store:
        lda     z:qc_pc
QCOpCallEmpty1StoreWithReturnPc:
        pha
        lda     f:QuakeCCode+4,x
        tay
        lda     a:qcg+8
        sta     a:qcg,y
        lda     f:QuakeCCode+2,x
        tay
        jsr     QuakeCInvokeEmpty0
        jmp     QCReturnFromCallStore

QCOpCallBuiltin:
        lda     z:qc_pc
QCOpCallBuiltinWithReturnPc:
        pha
        jsr     QCInvokeNearBuiltin
        jmp     QCReturnFromCall

QCOpCallBuiltinStore:
        lda     z:qc_pc
QCOpCallBuiltinStoreWithReturnPc:
        pha
        jsr     QCInvokeNearBuiltin
        jmp     QCReturnFromCallStore
QCInvokeNearBuiltin:
        jmp     (.loword(QuakeCCode+2),x)

QCStoreParm0CallEmpty1:
        lda     z:qc_budget
        cmp     #2
        bcs     :+
        jmp     QCStoreVectorParm0CallDescriptor
:       dec     z:qc_budget             ; Charge CALL1.
        lda     f:QuakeCCode+10,x       ; Callee entry PC at (i+1)*8 + 2.
        pha
        lda     f:QuakeCCode+12,x       ; Callee first_local at (i+1)*8 + 4.
        sta     z:qc_a
        lda     f:QuakeCCode+2,x        ; Argument source global offset.
        tay
        lda     a:qcg,y
        sta     a:qcg+8
        ldx     z:qc_a
        sta     a:qcg,x
        lda     a:qcg+2,y
        sta     a:qcg+10
        lda     a:qcg+4,y
        sta     a:qcg+12
        ply                             ; Y = callee entry PC.
        lda     z:qc_pc
        clc
        adc     #8
        sta     z:qc_pc
        pha
        jsr     QuakeCInvokeEmpty0
        jmp     QCReturnFromCall

QCStoreParm0CallEmpty1Store:
        lda     z:qc_budget
        cmp     #2
        bcs     :+
        jmp     QCStoreVectorParm0CallDescriptor
:       dec     z:qc_budget             ; Charge CALL1.
        lda     f:QuakeCCode+10,x       ; Callee entry PC at (i+1)*8 + 2.
        pha
        lda     f:QuakeCCode+12,x       ; Callee first_local at (i+1)*8 + 4.
        sta     z:qc_a
        lda     f:QuakeCCode+2,x        ; Argument source global offset.
        tay
        lda     a:qcg,y
        sta     a:qcg+8
        ldx     z:qc_a
        sta     a:qcg,x
        lda     a:qcg+2,y
        sta     a:qcg+10
        lda     a:qcg+4,y
        sta     a:qcg+12
        ply                             ; Y = callee entry PC.
        lda     z:qc_pc
        clc
        adc     #8
        sta     z:qc_pc
        pha
        jsr     QuakeCInvokeEmpty0
        jmp     QCReturnFromCallStore

QCStoreSelfField:
        lda     z:qc_budget
        cmp     #2
        bcs     :+
        jmp     QCAddressSelf
:       dec     z:qc_budget             ; Charge OP_STOREP.
        lda     f:QuakeCCode+6,x        ; Temp global offset.
        tay
        lda     f:QuakeCCode+2,x        ; Value global offset.
        sta     z:qc_a
        lda     a:qcg+QC_GLOBAL_SELF
        clc
        adc     f:QuakeCCode+4,x        ; Proven field offset.
        sta     a:qcg,y                 ; Preserve temp global.
        tax
        ldy     z:qc_a
        lda     a:qcg,y
        sta     a:qce,x
.ifdef GR_BIN_MASK
        GR_BIN_CHECK_POINTER txa
.endif
        lda     z:qc_pc
        clc
        adc     #8
        jmp     QuakeCDispatchTarget

QCStateDone:
        lda     z:qc_budget
        cmp     #2
        bcs     :+
        jmp     QCOpState
:       dec     z:qc_budget             ; Charge OP_DONE.
        lda     f:QuakeCCode+2,x
        tay
        lda     f:QuakeCCode+4,x
        sta     z:qc_b
        ldx     a:qcg+QC_GLOBAL_SELF
        lda     a:qcg,y
        sta     a:qce+QC_FIELD_FRAME,x
        lda     a:qcg+QC_GLOBAL_TIME
        clc
        adc     #6
        sta     a:qce+QC_FIELD_NEXTTHINK,x
        ldy     z:qc_b
        lda     a:qcg,y
        sta     a:qce+QC_FIELD_THINK,x
        lda     z:qc_pc
        clc
        adc     #8
        sta     z:qc_pc
        jmp     QCOpReturnGlobalZero

QCStateTailCall0Empty:
        lda     z:qc_budget
        cmp     #2
        bcs     :+
        jmp     QCOpState
:       dec     z:qc_budget             ; Charge CALL0; DONE is charged on return.
        lda     f:QuakeCCode+2,x
        tay
        lda     f:QuakeCCode+4,x
        sta     z:qc_b
        lda     f:QuakeCCode+6,x        ; Callee entry PC.
        pha
        ldx     a:qcg+QC_GLOBAL_SELF
        lda     a:qcg,y
        sta     a:qce+QC_FIELD_FRAME,x
        lda     a:qcg+QC_GLOBAL_TIME
        clc
        adc     #6
        sta     a:qce+QC_FIELD_NEXTTHINK,x
        ldy     z:qc_b
        lda     a:qcg,y
        sta     a:qce+QC_FIELD_THINK,x
        ply                             ; Y = callee entry PC.
        lda     z:qc_pc
        clc
        adc     #8                      ; PC of OP_DONE = (i+2)*8.
        jmp     QCStateCallEmptyFinish

QCStateTailCall1Empty:
        lda     z:qc_budget
        cmp     #3
        bcs     :+
        jmp     QCOpState
:       dec     z:qc_budget             ; Charge STORE_V.
        dec     z:qc_budget             ; Charge CALL1; DONE is charged on return.
        lda     f:QuakeCCode+18,x       ; Callee entry PC at (i+2)*8 + 2.
        pha
        lda     f:QuakeCCode+20,x       ; Callee first_local at (i+2)*8 + 4.
        sta     z:qc_a
        lda     f:QuakeCCode+6,x        ; Argument source global offset.
        tay
        lda     f:QuakeCCode+2,x        ; Frame global offset.
        sta     z:qc_tmp
        lda     f:QuakeCCode+4,x        ; Think global offset.
        sta     z:qc_b
        lda     a:qcg,y
        sta     a:qcg+8
        ldx     z:qc_a
        sta     a:qcg,x                 ; Copy scalar arg directly to first_local.
        lda     a:qcg+2,y
        sta     a:qcg+10
        lda     a:qcg+4,y
        sta     a:qcg+12
        ldx     a:qcg+QC_GLOBAL_SELF
        ldy     z:qc_tmp
        lda     a:qcg,y
        sta     a:qce+QC_FIELD_FRAME,x
        lda     a:qcg+QC_GLOBAL_TIME
        clc
        adc     #6
        sta     a:qce+QC_FIELD_NEXTTHINK,x
        ldy     z:qc_b
        lda     a:qcg,y
        sta     a:qce+QC_FIELD_THINK,x
        ply                             ; Y = callee entry PC.
        lda     z:qc_pc
        clc
        adc     #16                     ; PC of OP_DONE = (i+3)*8.
QCStateCallEmptyFinish:
        sta     z:qc_pc
        pha
        jsr     QuakeCInvokeEmpty0
        jmp     QCStateCallReturn

QCStateTailCall0:
        lda     z:qc_budget
        cmp     #2
        bcc     @SlowState0
        dec     z:qc_budget             ; Charge CALL0; DONE is charged on return.
        lda     f:QuakeCCode+2,x
        tay
        lda     f:QuakeCCode+4,x
        sta     z:qc_b
        lda     f:QuakeCCode+6,x        ; Callee descriptor offset.
        pha
        ldx     a:qcg+QC_GLOBAL_SELF
        lda     a:qcg,y
        sta     a:qce+QC_FIELD_FRAME,x
        lda     a:qcg+QC_GLOBAL_TIME
        clc
        adc     #6
        sta     a:qce+QC_FIELD_NEXTTHINK,x
        ldy     z:qc_b
        lda     a:qcg,y
        sta     a:qce+QC_FIELD_THINK,x
        plx                             ; X = callee descriptor offset.
        lda     z:qc_pc
        clc
        adc     #8                      ; PC of OP_DONE = (i+2)*8.
        jmp     QCStateCallFinish
@SlowState0:
        jmp     QCOpState

QCStateTailCall1:
        lda     z:qc_budget
        cmp     #3
        bcs     :+
        jmp     QCOpState
:       dec     z:qc_budget             ; Charge STORE_V.
        dec     z:qc_budget             ; Charge CALL1; DONE is charged on return.
        lda     f:QuakeCCode+18,x       ; Callee descriptor offset at (i+2)*8 + 2.
        pha
        lda     f:QuakeCCode+6,x        ; Argument source global offset.
        tay
        lda     a:qcg,y
        sta     a:qcg+8
        lda     a:qcg+2,y
        sta     a:qcg+10
        lda     a:qcg+4,y
        sta     a:qcg+12
        lda     f:QuakeCCode+2,x
        tay
        lda     f:QuakeCCode+4,x
        sta     z:qc_b
        ldx     a:qcg+QC_GLOBAL_SELF
        lda     a:qcg,y
        sta     a:qce+QC_FIELD_FRAME,x
        lda     a:qcg+QC_GLOBAL_TIME
        clc
        adc     #6
        sta     a:qce+QC_FIELD_NEXTTHINK,x
        ldy     z:qc_b
        lda     a:qcg,y
        sta     a:qce+QC_FIELD_THINK,x
        plx                             ; X = callee descriptor offset.
        lda     z:qc_pc
        clc
        adc     #16                     ; PC of OP_DONE = (i+3)*8.
QCStateCallFinish:
        sta     z:qc_pc
        pha
        jsr     QuakeCInvokeDescriptor
QCStateCallReturn:
        pla
        sta     z:qc_pc
        lda     a:.loword(quakec_fault)
        bne     @StateCallFault
        dec     z:qc_budget
        beq     @StateCallNoBudget
        lda     z:qc_pc
        clc
        adc     #8
        sta     z:qc_pc
        jmp     QCOpReturnGlobalZero
@StateCallFault:
        rts
@StateCallNoBudget:
        jmp     QCNoOpcode
.assert ^QCStateTailCall0 = ^QuakeCDispatch, lderror, "Linked state-call escaped the VM bank"
.popseg
.endif
.endif

.ifdef PLAYABLE_E1M1_LINKED_QC_FIELDS
; B is the proven field offset. Read self live and retain the original
; 16-bit wrap when computing the edict address.
.macro QC_SELF_FIELD
        lda     f:QuakeCCode+6,x
        tay
        lda     a:qcg+QC_GLOBAL_SELF
        clc
        adc     f:QuakeCCode+4,x
.endmacro

QCOpLoad:
        lda     f:QuakeCCode+2,x
        tay
        lda     a:qcg,y
        clc
        adc     f:QuakeCCode+4,x
        pha
        lda     f:QuakeCCode+6,x
        tay
        plx
        lda     a:qce,x
        sta     a:qcg,y
        jmp     QuakeCDispatch

QCLoadSelf:
        QC_SELF_FIELD
        tax
        lda     a:qce,x
QCStoreSelfResult:
        sta     a:qcg,y
        jmp     QuakeCDispatch

QCLoadSelfVector:
        QC_SELF_FIELD
        tax
        jmp     QCLoadFieldVectorXY

QCAddressSelf:
        QC_SELF_FIELD
        bra     QCStoreSelfResult
.delmacro QC_SELF_FIELD
.endif
