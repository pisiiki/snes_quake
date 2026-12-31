; Inline BSP node ROM load + axial plane-side evaluation inside a painter
; cache window. Interleaves axial distance decode, count mask, stack pointer, and
; emit-tag preparation into the 5-cycle ROM-buffer refill shadows.
; Inputs:  R14 = node ROM address (bank already set to WORLD_NODES_ROM_BANK).
; Outputs: R1 = near child, R2 = far child, R7 = first face, R8 = face end,
;          R12 = stack pointer loaded from sp_var, R13 = emit tag.
;          Ordinary (~5%) nodes call PlayableCameraOrdinaryNode (preserves R5/R6/R12/R13).
.macro PLAYABLE_LOAD_NODE_AND_PAINTER_SIDE sp_var, emit_mode, face_spill, end_spill, back_label, ready_label, switched_inc, ordinary_node
        .local  TaggedYZ, TaggedY, TaggedShifted, SideReady, Ordinary
.ifdef PLAYABLE_COMPACT_NODES
        ; First face, plane, front, back. The next first face is our end.
        BSP_ROM_LOAD_WORD R7
.else
        ibt     R3, #31
.endif
        to      R4
        getb
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
        with    R4
        getbh
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
        from    R4
        add     R4
        to      R1
        add     R0                       ; R1 = R4 << 2
        to      R5
        getb
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
        with    R1
        asr
        with    R1
        asr                              ; R1 = signed 14-bit axial distance.
        with    R5
        getbh
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
  .if (emit_mode = 0) || (emit_mode = 2)
        move    R12, R10
  .else
        lm      R12, (sp_var)
  .endif
        to      R6
        getb
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
  .if emit_mode = 0
        iwt     R13, #BRUSH_TRAVERSAL_EMIT_TAG
  .else
        iwt     R13, #$4000
  .endif
        with    R6
        getbh
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
  .if emit_mode = 1
        lm      R0, (PACKET_PAINTER_NODE)
        to      R13
        or      R13
  .endif
.ifndef PLAYABLE_COMPACT_NODES
        to      R7
        getb
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
        with    R7
        getbh
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
.endif
        to      R8
        getb
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
        moves   R0, R4                   ; GETBH preserves the plane tag's sign.
        with    R8
        getbh
        bmi     TaggedYZ
        add     R0
        bpl     Ordinary
        nop
  .if ((emit_mode = 0) || (emit_mode = 2)) && .defined(PLAYABLE_AXIAL_FACE_FLAGS)
        ; The selector's face culler cached 32*Q2 in GSU_PACKET_FACE_CAMERA_POSITIVE.
        ; The staged camera is in [-512,511], so ASR is exact here.
        lm      R0, (GSU_PACKET_FACE_CAMERA_POSITIVE)
        bra     TaggedShifted
        asr
TaggedYZ:
        bpl     TaggedY
        nop
        lm      R0, (GSU_PACKET_FACE_CAMERA_POSITIVE+4)
        bra     TaggedShifted
        asr
TaggedY:
        lm      R0, (GSU_PACKET_FACE_CAMERA_POSITIVE+2)
        asr
TaggedShifted:
  .else
        lm      R0, (GSU_PLAYABLE_CAMERA_Q2_X)
        bra     TaggedShifted
        add     R0
TaggedYZ:
        bpl     TaggedY
        nop
        lm      R0, (GSU_PLAYABLE_CAMERA_Q2_Z)
        bra     TaggedShifted
        add     R0
TaggedY:
        lm      R0, (GSU_PLAYABLE_CAMERA_Q2_Y)
        add     R0
TaggedShifted:
    .repeat 3
        add     R0
    .endrepeat
  .endif
.ifndef PLAYABLE_COMPACT_NODES
        with    R8
        and     R3
        with    R8
        add     R7                       ; R8 = face_end = first_face + (count & 31).
.endif
        sub     R1                       ; N = sign(16*cam - dist).
SideReady:
        bmi     back_label
        nop
        move    R1, R5                   ; Near.
        move    R2, R6                   ; Far.
        bra     ready_label
        nop
Ordinary:
        ; PlayableCameraOrdinaryNode preserves R5/R6/R7/R8/R12/R13 and returns
        ; with N flag live from moves R0, R2.
.ifndef PLAYABLE_COMPACT_NODES
        with    R8
        add     R7
.endif
  .ifblank ordinary_node
        jal     PlayableCameraOrdinaryNode
  .else
        jal     ordinary_node
  .endif
        bra     SideReady
        nop
  .if !.blank(switched_inc)
    .ifdef PLAYABLE_SWITCHED_LIGHTS
.include "quake/SwitchedGridAlternate.sgs"
    .endif
  .endif
back_label:
        move    R1, R6                   ; Near.
        move    R2, R5                   ; Far.
ready_label:
.endmacro
