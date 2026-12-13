.ifndef DEATH_VIEW_COS
; Inverse sampling around the centered viewport. The Q8 coefficients roll
; 80.05 degrees and crop far enough inward that the corners use world pixels.
; Canonical pixels are horizontally reflected on the physical display.
DEATH_VIEW_COS = 30
DEATH_VIEW_SIN = 171
DEATH_VIEW_PLANAR = $4000
DEATH_VIEW_PLANAR_BYTES = BSP_PLAYABLE_X2_STAGE_BYTES
DEATH_VIEW_SWIZZLE = DEATH_VIEW_PLANAR+DEATH_VIEW_PLANAR_BYTES
DEATH_VIEW_PIXELS = DEATH_VIEW_SWIZZLE+128
DEATH_VIEW_CHUNK_ROWS = 8
.assert (DEATH_VIEW_PLANAR & $03ff) = 0, error, "Death view output must align to SCBR"
.assert DEATH_VIEW_PIXELS+128*DEATH_VIEW_CHUNK_ROWS <= GSU_SKY_HOT_CODE_OFFSET, error, "Death view scratch overlaps hot code"
.endif
