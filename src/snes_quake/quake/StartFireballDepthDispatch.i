; START's dynamic indices can refer to a frozen projectile rather than an
; ordinary ROM-backed QBA1 actor.
.ifdef BSP_START_FIREBALL_SPRITE
        GSU_ABSOLUTE_GOTO AliasStartFireballDepthState
.else
        lm      R4, (ALIAS_DYNAMIC_ADDRESS)
        with    R4
        add     R0
        lm      R0, (ALIAS_DYNAMIC_BANK)
.endif
