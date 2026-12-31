  .if .defined(PLAYABLE_E1M2_WALK_COMPILED) .and !.defined(POINT_SHOT)
        jsl     ::WalkCompiled::Ordinary
  .elseif .defined(PLAYABLE_E1M2_SHOT_RESUME) .and .defined(POINT_SHOT)
        jsl     ::ShotCompiled::ResumeVertical
  .else
        lda     #WALK_TRACE_ROOT
  .endif
