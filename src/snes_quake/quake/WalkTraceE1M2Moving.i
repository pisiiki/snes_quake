; Inline E1M2 moving axial threshold + tag-to-axis decode (eliminates JSR/RTS/CLV/4xLSR).
; Entry: A = z:w_plane (original moving axial plane reference).
; Exit:  Y = axis byte offset (0=X, 2=Y, 4=Z), A = reverse-biased signed threshold.
        and     #WALK_PLANE_OFFSET
        lsr
        lsr
        tax
        ldy     #0                      ; tag 3 ($6000) or tag 7 ($E000) -> X (0)
        lda     z:w_plane
        bpl     :+
        cmp     #$E000
        bcs     :+
        ldy     #2                      ; tag 4 ($8000) -> Y (2)
        cmp     #$A000
        bcc     :+
        ldy     #4                      ; tag 5 ($A000) or tag 6 ($C000) -> Z (4)
:
.ifdef POINT_SHOT
        lda     a:qc_e1m2_threshold_q3-QC_E1M2_Q3_FIRST,x
.else
        lda     a:qc_e1m2_threshold_q4-QC_E1M2_Q4_FIRST,x
.endif
        eor     #$7fff
