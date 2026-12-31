; Probe the oblique plane distance cache at slot X (16-byte stride).
; E1M2 stores its larger coordinate-hashed caches in LORAM (bank $00) while
; other maps keep them in EXRAM (bank $7F, DBR=$7F).
        lda     z:w_plane
        ora     #1                      ; A zeroed key is always invalid.
.ifdef PLAYABLE_E1M2_OBLIQUE_OPT
        cmp     f:w_distance_cache,x
        bne     @Miss
        lda     z:w_cache_coord_a
        cmp     f:w_distance_cache+2,x
        bne     @Miss
        lda     z:w_cache_coord_b
        cmp     f:w_distance_cache+4,x
        bne     @Miss
        lda     f:w_distance_cache+6,x
        sta     z:w_eval
        lda     f:w_distance_cache+8,x
.else
        cmp     a:w_distance_cache,x
        bne     @Miss
        lda     z:w_cache_coord_a
        cmp     a:w_distance_cache+2,x
        bne     @Miss
        lda     z:w_cache_coord_b
        cmp     a:w_distance_cache+4,x
        bne     @Miss
        lda     a:w_distance_cache+6,x
        sta     z:w_eval
        lda     a:w_distance_cache+8,x
.endif
        sta     z:w_eval_high
        rts
