.ifdef QC_SCRAG_FIRE
        cmp     #QC_SCRAG_FIRE
        bne     :+
        jmp     ScragFire
:
.endif
.ifdef QC_OGRE_FIRE
        cmp     #QC_OGRE_FIRE
        bne     :+
        jmp     OgreFire
:       cmp     #QC_OGRE_SPRAY
        bne     :+
        jmp     OgreSpray
:
.endif
