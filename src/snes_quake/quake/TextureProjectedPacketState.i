; This camera loader runs once per renderer command. Its 106-byte cold slot is
; more valuable to the per-pixel lightmap tail below, so keep its public entry
; at the old hot-tail address and leave downstream layout unchanged.
        iwt     R10, #COMMAND
        GSU_LOAD_BYTE R4               ; yaw
        GSU_LOAD_BYTE R5               ; pitch
        iwt     R10, #COMMAND+8
        GSU_LOAD_BYTE R0               ; camera x
        with    R0
        sex
        sm      (CAMERA_X), R0
        GSU_LOAD_BYTE R0               ; camera y
        with    R0
        sex
        sm      (CAMERA_Y), R0
        GSU_LOAD_BYTE R0               ; camera z
        with    R0
        sex
        sm      (CAMERA_Z), R0
        GSU_LOAD_SIGNED_TABLE R0, GSU_CAMERA_SIN_OFFSET, R4
        sm      (YAW_SIN), R0
        GSU_LOAD_SIGNED_TABLE R0, GSU_CAMERA_COS_OFFSET, R4
        sm      (YAW_COS), R0
        GSU_LOAD_SIGNED_TABLE R0, GSU_CAMERA_SIN_OFFSET, R5
        sm      (PITCH_SIN), R0
        GSU_LOAD_SIGNED_TABLE R0, GSU_CAMERA_COS_OFFSET, R5
        sm      (PITCH_COS), R0
        ; Clear cached sampler identity once per render job so TextureSelectSampleRoutine
        ; always republishes TEXTURE_STEP_S..TEXTURE_ERR_T after PacketSelection
        ; (which shares low scratch $0000..$007F).
        move    R0, #0
        sm      (TEXTURE_SAMPLE_ROUTINE), R0
        ; Selector admission already populated PROJECTED and VALID for every
        ; accepted local vertex. Retain only the camera state needed by the
        ; cold near-plane clipper; unchanged packets reuse all three arrays.
        GSU_ABSOLUTE_GOTO ViewMatrixRendererInit
