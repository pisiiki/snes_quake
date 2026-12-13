; Inline 10-byte BSP node ROM load + axial plane-side evaluation inside a painter
; cache window. Interleaves axial distance decode, count mask, stack pointer, and
; emit-tag preparation into the 5-cycle ROM-buffer refill shadows.
; Inputs:  R14 = node ROM address (bank already set to WORLD_NODES_ROM_BANK).
; Outputs: R1 = near child, R2 = far child, R7 = first face, R8 = face end,
;          R12 = stack pointer loaded from sp_var, R13 = emit tag.
;          Ordinary (~5%) nodes call PlayableCameraOrdinaryNode (preserves R5/R6/R12/R13).
.macro PLAYABLE_LOAD_NODE_AND_PAINTER_SIDE sp_var, emit_mode, face_spill, end_spill, back_label, ready_label, switched_inc
        .local  TaggedYZ, TaggedY, TaggedShifted, SideReady, Ordinary
        ibt     R3, #31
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
        to      R7
        getb
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
        with    R7
        getbh
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
        to      R8
        getb
        inc     R14                      ; gsu-lint: allow-r14-rom-buffer
        with    R8
        getbh
        moves   R0, R4                   ; N = bit 15; delay slot sets R0 = 2*R4, N = bit 14.
        bmi     TaggedYZ
        add     R0
        bpl     Ordinary
        nop
        lm      R10, (GSU_PLAYABLE_CAMERA_Q2_X)
        bra     TaggedShifted
        nop
TaggedYZ:
        bpl     TaggedY
        nop
        lm      R10, (GSU_PLAYABLE_CAMERA_Q2_Z)
        bra     TaggedShifted
        nop
TaggedY:
        lm      R10, (GSU_PLAYABLE_CAMERA_Q2_Y)
TaggedShifted:
        with    R8
        and     R3
        with    R8
        add     R7                       ; R8 = face_end = first_face + (count & 31).
        from    R10
        add     R10
  .repeat 3
        add     R0
  .endrepeat
        sub     R1                       ; N = sign(16*cam - dist).
SideReady:
        bmi     back_label
        nop
        move    R1, R5                   ; Near.
        move    R2, R6                   ; Far.
        bra     ready_label
        nop
Ordinary:
        with    R8
        add     R7
        sm      (face_spill), R7
        sm      (end_spill), R8
        jal     PlayableCameraOrdinaryNode
        lm      R7, (face_spill)
        lm      R8, (end_spill)
        moves   R0, R0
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
