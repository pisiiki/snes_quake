; Store the exact 32-bit oblique distance at slot X.
        ora     #1
.ifdef PLAYABLE_E1M2_OBLIQUE_OPT
        sta     f:w_distance_cache,x
        lda     z:w_cache_coord_a
        sta     f:w_distance_cache+2,x
        lda     z:w_cache_coord_b
        sta     f:w_distance_cache+4,x
        lda     z:w_eval
        sta     f:w_distance_cache+6,x
        lda     z:w_eval_high
        sta     f:w_distance_cache+8,x
.else
        sta     a:w_distance_cache,x
        lda     z:w_cache_coord_a
        sta     a:w_distance_cache+2,x
        lda     z:w_cache_coord_b
        sta     a:w_distance_cache+4,x
        lda     z:w_eval
        sta     a:w_distance_cache+6,x
        lda     z:w_eval_high
        sta     a:w_distance_cache+8,x
.endif
