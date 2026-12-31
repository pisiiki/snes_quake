; Mouse/joypad input state has an independent lifetime from visual overlays.
; Keep this include after the renderer BSS to preserve its hot state placement.
.pushseg
.segment "BSS"
MouseLookState:
camera_input_buttons: .res 2
mouse_look_status: .res 1
mouse_look_buttons: .res 1
mouse_look_raw_x: .res 1
mouse_look_raw_y: .res 1
mouse_look_poll_counter: .res 2
mouse_look_dx: .res 2
mouse_look_dy: .res 2
mouse_look_yaw_step: .res 2
mouse_look_pitch_step: .res 2
MouseLookStateEnd:
.assert (MouseLookStateEnd-MouseLookState) .mod 2 = 0, error, "Mouse state clear requires words"
.popseg
