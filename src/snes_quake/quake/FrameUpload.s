; Drain one chunk each VBlank; present only after the complete page is resident.
UploadFrameChunk:
        RW_forced a16i16
        lda     upload_offset
.ifdef PLAYABLE_WEAPON_OBJ
        ; Retry a completed page without issuing another world or OBJ DMA.
  .ifdef BSP_X3_SPARSE_ROW_BYTES
        ldx     upload_format
        cpx     #BSP_UPLOAD_FORMAT_TEXTURE_X3
        bne     @CheckX2Staged
        cmp     #BSP_PLAYABLE_X3_STAGE_BYTES
        beq     @AlreadyStaged
        bra     @CheckChunkStaged
@CheckX2Staged:
  .endif
        cmp     #BSP_PLAYABLE_X2_STAGE_BYTES
        beq     @AlreadyStaged
@CheckChunkStaged:
        ldx     upload_chunk
        cpx     #BSP_TEXTURE_UPLOAD_CHUNKS
        bne     :+
@AlreadyStaged:
        jmp     UploadFrameComplete
:
        ; A new pose needs the MSU data port after this world transfer.
        ; A suspended foreground read retains its seek and upload cursor.
        RW      a8
        lda     playable_archive_busy
        RW      a16
        beq     @MsuAvailable
        lda     weapon_obj_short_upload
        bne     @CachedChunk
        lda     upload_slot
        asl
        tax
        lda     slot_weapon_frame,x
        and     #$00ff
        beq     @CachedChunk
        cmp     weapon_obj_resident
        beq     @CachedChunk
        cmp     weapon_obj_alternate
        beq     @CachedChunk
        RW      a8
        rts
@CachedChunk:
        RW_forced a16i16
@MsuAvailable:
.ifdef PLAYABLE_MAP_ID
        ; A new pose also streams up to 1024 bytes of OBJ tiles after
        ; the world transfer. Retry a late NMI before changing either cursor.
        lda     weapon_obj_short_upload
        bne     @WorldOnly
        RW      a8
        lda     STAT78
        lda     SLHV
        lda     OPVCT
        xba
        lda     OPVCT
        lsr
        xba
        bcs     @LatePose
.ifdef QC_E1M2_DEFER_UPLOAD
        ; The input deferral checks and pickup HUD need another line
        ; when both a full world chunk and a cold pose use this VBlank.
        cmp     #230
.else
        cmp     #231
.endif
        bcc     :+
@LatePose:
        rts
:       RW      a16
@WorldOnly:
.endif
        lda     upload_offset
.endif
        lsr
        tay
        lda     upload_format
        bne     @TextureDestination
        lda     upload_target
        beq     @DestinationA
        tya
        clc
        adc     #VRAM_TILES_B >> 1
        tay
        bra     UploadChunkDestinationReady
@DestinationA:
        tya
        clc
        adc     #VRAM_TILES_A >> 1
        tay
        bra     UploadChunkDestinationReady
@TextureDestination:
        lda     upload_target
        beq     @TextureDestinationA
        tya
        clc
        adc     #VRAM_TEXTURE_TILES_B >> 1
        tay
        bra     UploadChunkDestinationReady
@TextureDestinationA:
        tya
        clc
        adc     #VRAM_TEXTURE_TILES_A >> 1
        tay
        ; Reserve time for pickup text HDMA, plus the active-step and
        ; input-latch checks on E1M2. A late then early burst can still
        ; finish in three VBlanks. Guard the longer E1M2 tail one line
        ; earlier to cover the extra 64 bytes.
.ifdef QC_E1M2_DEFER_UPLOAD
X2_LATE_BYTES = 4608
X2_EARLY_BYTES = 4800
X2_TAIL_BYTES = 3904
X2_TAIL_LIMIT = 231
.else
  .ifdef QC_PICKUP_NOTICES
X2_LATE_BYTES = 4608
X2_EARLY_BYTES = 4896
  .else
X2_LATE_BYTES = 4736
X2_EARLY_BYTES = 5024
  .endif
X2_TAIL_BYTES = 3840
X2_TAIL_LIMIT = 232
.endif
UploadChunkDestinationReady:
        lda     upload_offset
        ldx     upload_slot
        beq     @SourceSlot0
        clc
        adc     #.loword(StagedFrame1)
        tax
        bra     @SourceReady
@SourceSlot0:
        clc
        adc     #.loword(StagedFrame0)
        tax
@SourceReady:
        stx     A1T7L
.ifdef PLAYABLE_MAP_ID
.ifdef BSP_X3_SPARSE_ROW_BYTES
        lda     upload_format
        cmp     #BSP_UPLOAD_FORMAT_TEXTURE_X3
        bne     :+
        jml     UploadX3VisibleRows
:
.endif
.ifdef PLAYABLE_WEAPON_OBJ
        lda     weapon_obj_short_upload
        beq     @RegularChunk
        ; Larger transfers cannot be the last one. Leave room on that
        ; VBlank for palette, OAM, page publication and the HUD.
        lda     #BSP_PLAYABLE_X2_STAGE_BYTES
        sec
        sbc     upload_offset
        tax
        cmp     #(BSP_PLAYABLE_X2_STAGE_BYTES / BSP_TEXTURE_UPLOAD_CHUNKS)+1
        bcc     @ChunkBytesReady
        cmp     #X2_TAIL_BYTES+1
        bcc     @GuardObjChunk
        cmp     #X2_EARLY_BYTES+1       ; Largest intermediate chunk must leave a tail.
        bcc     @RegularChunk
        ldx     #X2_LATE_BYTES
@GuardObjChunk:
        RW      a8
        lda     STAT78
        lda     SLHV
        lda     OPVCT
        xba
        lda     OPVCT
        lsr
        xba                             ; Carry is line bit 8, A is the low byte.
        bcs     @RetryChunk
        cmp     #237                    ; A regular 3328-byte transfer still needs 20 lines.
        bcc     :+
@RetryChunk:
        rts                             ; No cursor or VRAM changes yet.
:
        cpx     #X2_LATE_BYTES
        beq     @Intermediate
        cmp     #X2_TAIL_LIMIT          ; Reserve time for final page publication.
        bcc     @ObjChunkInTime
@SlowObjChunk:
        RW      a16
        bra     @RegularChunk
@Intermediate:
        RW_assume a8i16
        cmp     #231
        bcs     @SlowObjChunk
        ; Earlier starts allow a longer intermediate burst.
        cmp     #230
        bcs     @ObjChunkInTime
        ldx     #4736                   ; Leave room for the HUD even late on line 229.
        cmp     #229
        bcs     @ObjChunkInTime
        ldx     #X2_EARLY_BYTES
@ObjChunkInTime:
        RW_forced a16i16
        bra     @ChunkBytesReady
@RegularChunk:
.endif
.ifdef BSP_X3_SPARSE_ROW_BYTES
        ldx     #BSP_PLAYABLE_X2_STAGE_BYTES / BSP_TEXTURE_UPLOAD_CHUNKS
.else
        lda     upload_format
        ldx     #BSP_PLAYABLE_X2_STAGE_BYTES / BSP_TEXTURE_UPLOAD_CHUNKS
        cmp     #BSP_UPLOAD_FORMAT_TEXTURE_X3
        bne     @ChunkBytesReady
        ldx     #BSP_PLAYABLE_X3_STAGE_BYTES / BSP_TEXTURE_UPLOAD_CHUNKS
.endif
.else
        ldx     #BSP_UPLOAD_CHUNK_BYTES
        lda     upload_format
        beq     @ChunkBytesReady
        ldx     #BSP_TEXTURE_UPLOAD_CHUNK_BYTES
        lda     upload_chunk
        cmp     #BSP_TEXTURE_UPLOAD_CHUNKS-1
        bne     @ChunkBytesReady
        ldx     #BSP_TEXTURE_UPLOAD_LAST_CHUNK_BYTES
        bra     @ChunkBytesReady
.endif
@ChunkBytesReady:
.ifdef QC_E1M2_DEFER_UPLOAD
        ; A page can defer one intermediate X2 Flat chunk for each of
        ; an active gameplay step and a due input latch. Keep the old
        ; page visible and leave the upload cursor intact.
        lda     upload_defer_budget
        beq     @Transfer
        lda     upload_format
        cmp     #BSP_UPLOAD_FORMAT_TEXTURE
        bne     @Transfer
        txa
        clc
        adc     upload_offset
        cmp     #BSP_PLAYABLE_X2_STAGE_BYTES
        bcs     @Transfer
        lda     upload_defer_budget
        bit     #E1M2_DEFER_ACTIVE
        beq     @CheckLatch
        ; With another page already staged, keep draining this upload.
        ; A due input latch still takes priority over an intermediate chunk.
        lda     frame_ready
        bne     @CheckLatch
        lda     f:QCE1M2SimulationActive
        bne     @DeferActive
@CheckLatch:
        lda     upload_defer_budget
        bit     #E1M2_DEFER_LATCH
        beq     @Transfer
        lda     qc_input_divider
        cmp     #QC_INPUT_VBLANKS - 1
        bcc     @Transfer
        lda     qc_input_replay
        bne     @ReplayLatch
        lda     qc_input_tick
        cmp     f:quakec_last_tick
        bne     @Transfer
        bra     @DeferLatch
@ReplayLatch:
        lda     qc_input_tail
        clc
        adc     #QC_INPUT_RECORD_SIZE
        and     #QC_INPUT_QUEUE_MASK
        cmp     qc_input_head
        beq     @Transfer
@DeferLatch:
        lda     #E1M2_DEFER_LATCH
        bra     @Defer
@DeferActive:
        lda     #E1M2_DEFER_ACTIVE
@Defer:
        trb     upload_defer_budget
        jmp     UploadFrameReturn
@Transfer:
.endif
        lda     #$1801                  ; Alternate $2118/$2119 for tile bytes.
        sta     DMAP7
        RW      a8
        sty     VMADDL
        lda     #$80                    ; Word writes; advance after $2119.
        sta     VMAINC
        lda     #^StagedFrame0
        sta     A1B7
        stx     DAS7L
        lda     #%10000000
        sta     MDMAEN
        RW      a16
.ifdef BSP_X3_SPARSE_ROW_BYTES
UploadFrameChunkTransferred:
.endif
        inc     vram_chunk_counter
        txa
        clc
        adc     upload_offset
        sta     upload_offset
.if .defined(PLAYABLE_MAP_ID) && .defined(PLAYABLE_WEAPON_OBJ)
        ; A streaming pose needs the old descriptor index. Both paths
        ; finish by byte count so an empty last descriptor costs no VBlank.
        ldx     weapon_obj_short_upload
        bne     @Advance
        RW      a8
        jsr     WeaponObjUploadChunk
        RW      a16
        lda     upload_offset
@Advance:
        inc     upload_chunk
  .ifdef BSP_X3_SPARSE_ROW_BYTES
        ldx     upload_format
        cpx     #BSP_UPLOAD_FORMAT_TEXTURE_X3
        bne     @CheckX2ShortDone
        cmp     #BSP_PLAYABLE_X3_STAGE_BYTES
        beq     UploadFrameComplete
        jmp     UploadFrameReturn
@CheckX2ShortDone:
  .endif
        cmp     #BSP_PLAYABLE_X2_STAGE_BYTES
        beq     UploadFrameComplete
        jmp     UploadFrameReturn
.else
  .ifdef PLAYABLE_WEAPON_OBJ
        lda     weapon_obj_short_upload
        bne     :+
        RW      a8
        jsr     WeaponObjUploadChunk
        RW      a16
:
  .endif
        inc     upload_chunk
.ifdef PLAYABLE_MAP_ID
        lda     #BSP_TEXTURE_UPLOAD_CHUNKS
.else
        lda     upload_format
        beq     @FlatUploadChunks
        lda     #BSP_TEXTURE_UPLOAD_CHUNKS
        bra     @UploadChunksReady
@FlatUploadChunks:
        lda     #BSP_UPLOAD_CHUNKS
@UploadChunksReady:
.endif
        cmp     upload_chunk
        beq     UploadFrameComplete
        jmp     UploadFrameReturn
.endif
UploadFrameComplete:
        RW      a8
.ifdef PLAYABLE_WEAPON_OBJ
        lda     upload_format
        beq     @SelectFormat
.ifdef PLAYABLE_MAP_ID
        jsl     WeaponObjPageCanPublish
.else
        jsr     WeaponObjPageCanPublish
.endif
        bcc     @SelectFormat
        ; Keep the old world page and its HUD split together until the
        ; resident page, weapon and palette can all be published in VBlank.
        jmp     UploadFrameReturn
@SelectFormat:
.endif
        lda     upload_format
        beq     @PresentFlat
        jmp     UploadPresentTexture
@PresentFlat:
        jmp     UploadPresentFlat
UploadPresentTexture:
.ifndef PLAYABLE_WEAPON_OBJ
        lda     presented_format
        cmp     upload_format
        bne     UploadLoadTexturePalette
        lda     upload_palette_mode
        cmp     presented_palette_mode
        bne     :+
        jmp     UploadTexturePaletteReady
:
UploadLoadTexturePalette:
        jsr     ApplyUploadTexturePalette
UploadTexturePaletteReady:
.endif
.if BSP_QUAKEC_GAMEPLAY
        ; The mirrored mosaic reads the odd source pixel of each pair.
        lda     #1
        sta     BG1HOFS
.else
        stz     BG1HOFS
.endif
        stz     BG1HOFS
        lda     #bgmode(BG_MODE_3, BG3_PRIO_NORMAL, BG_SIZE_8X8, BG_SIZE_8X8, BG_SIZE_8X8, BG_SIZE_8X8)
        sta     BGMODE                 ; Mode 3 gives BG1 all eight bitplanes.
        RW      a16
        lda     upload_slot
        asl
        tax
        RW      a8
        jmp     (slot_present_direct,x)
UploadPresentDirect:
        RW_forced a16i16
        RW_forced a8i16
        stz     TMW
        lda     #2
        sta     presented_render_scale
        lda     #$11                    ; Mosaic size 2, BG1 enabled.
        sta     MOSAIC
        lda     #bgsc(VRAM_TEXTURE_TILEMAP, SC_SIZE_32X32)
        sta     BG1SC
        ; Align mosaic pairs to source rows (0,1), (2,3), ... . With the
        ; mirrored tile quads this makes the GSU row swizzle present in
        ; ascending logical order instead of reversing every eight-row tile.
        lda     #$FF
        sta     BG1VOFS
        sta     BG1VOFS
        lda     upload_target
        beq     UploadPresentDirectA
        lda     #bg12nba(VRAM_TEXTURE_TILES_B, 0)
        sta     BG12NBA
        bra     UploadPresented
UploadPresentDirectA:
        lda     #bg12nba(VRAM_TEXTURE_TILES_A, 0)
        sta     BG12NBA
        bra     UploadPresented
UploadPresentFlat:
        lda     presented_format
        beq     UploadFlatPaletteReady
        CGRAM_memcpy 0, BSP_CPU_CODE_ADDRESS(QuakeBSPPalette), 32
UploadFlatPaletteReady:
        stz     TMW
        stz     BG1HOFS
        stz     BG1HOFS
        lda     #bgmode(BG_MODE_1, BG3_PRIO_NORMAL, BG_SIZE_8X8, BG_SIZE_8X8, BG_SIZE_8X8, BG_SIZE_8X8)
        sta     BGMODE
        stz     MOSAIC
        lda     #bgsc(VRAM_TILEMAP, SC_SIZE_32X32)
        sta     BG1SC
        lda     #$FF
        sta     BG1VOFS
        sta     BG1VOFS
        lda     upload_target
        beq     UploadPresentFlatA
        lda     #bg12nba(VRAM_TILES_B, 0)
        sta     BG12NBA
        bra     UploadPresented
UploadPresentFlatA:
        lda     #bg12nba(VRAM_TILES_A, 0)
        sta     BG12NBA
UploadPresented:
        lda     upload_metadata_only
        bne     UploadPresentedMetadata
        lda     upload_format
        sta     presented_format
        lda     upload_target
        eor     #$01
        sta     upload_target
        lda     #inidisp(ON, DISP_BRIGHTNESS_MAX)
        sta     SFX_inidisp

        RW      a16
        inc     page_flip_counter
        bra     UploadPresentedState
UploadPresentedMetadata:
        stz     upload_metadata_only
        ; This entry is called from the A8 NMI dispatcher. Force the physical
        ; REP here: assembler state also reaches this merge from the A16 pixel
        ; path and a state-only RW would elide it, truncating slot-1 metadata.
        RW_forced a16i16
        inc     metadata_present_counter
UploadPresentedState:
        jsr     PublishUploadSlotState
.ifdef PLAYABLE_WEAPON_OBJ
        jsr     WeaponObjPresent
.endif
        inc     present_counter
        ; Idle is the final commit word: when it becomes observable, the
        ; visible page, slot identity, metadata, and counters already agree.
        stz     upload_active
UploadFrameReturn:
        RW_forced a8i16
        rts

.ifdef BSP_X3_SPARSE_ROW_BYTES
.export BSP_X3_SPARSE_ROW_BYTES
.assert 9 * BSP_X3_DMA_ROW_STRIDE = BSP_PLAYABLE_X3_STAGE_BYTES, error, "X3 upload must cover nine tile rows"
.assert BSP_X3_DMA_ROW_STRIDE = $0400, error, "X3 row stride shift assumes $0400"
.assert BSP_TEXTURE_UPLOAD_CHUNKS = 4, error, "X3 must allow four weapon descriptors"
.assert 3 * BSP_X3_SPARSE_ROW_BYTES <= BSP_PLAYABLE_X3_STAGE_BYTES / BSP_TEXTURE_UPLOAD_CHUNKS, error, "X3 sparse chunk exceeds its DMA budget"
.ifdef PLAYABLE_MAP_ID
.pushseg
.segment "BSP_CPU_WALK_RUN"
.endif

; Upload 6+3 tile rows (4224B + 2112B) when weapon CHR is resident.
; Include the setup time of each sparse DMA in the scanline guard.
; A later first transfer can fit 5+4 before falling back to 3+3+3.
; Streaming poses complete on their third or fourth descriptor.
UploadX3VisibleRows:
        RW_assume a16i16
.ifdef PLAYABLE_WEAPON_OBJ
        lda     weapon_obj_short_upload
        beq     @RegularX3Rows
        lda     upload_offset
        beq     @FirstX3Rows
        cmp     #5*BSP_X3_DMA_ROW_STRIDE
        bne     @GuardShortX3ThreeRows
        RW      a8
        lda     STAT78
        lda     SLHV
        lda     OPVCT
        xba
        lda     OPVCT
        lsr
        xba
        bcs     @RetryShortX3Rows
        cmp     #239
        bcs     @RetryShortX3Rows
        RW      a16
        lda     #4
        bra     @RowsChosen
@GuardShortX3ThreeRows:
        RW_forced a8i16
        lda     STAT78
        lda     SLHV
        lda     OPVCT
        xba
        lda     OPVCT
        lsr
        xba
        bcs     @RetryShortX3Rows
        cmp     #243
        bcc     @ShortX3Late
@RetryShortX3Rows:
        RW_forced a8i16
.ifdef PLAYABLE_MAP_ID
        jml     UploadFrameReturn
.else
        jmp     UploadFrameReturn
.endif
@FirstX3Rows:
        RW_forced a8i16
        lda     STAT78
        lda     SLHV
        lda     OPVCT
        xba
        lda     OPVCT
        lsr
        xba
        bcs     @RetryShortX3Rows
        cmp     #243
        bcs     @RetryShortX3Rows
        cmp     #235
        bcs     @ShortX3Late
.ifdef QC_PICKUP_NOTICES
        cmp     #231                    ; Leave time for pickup layers after row six.
.else
        cmp     #232
.endif
        RW      a16
        lda     #6
        bcc     @RowsChosen
        dec                             ; Line 231/232 or later fits five.
        bra     @RowsChosen
@ShortX3Late:
        RW_forced a16i16
@ShortX3ThreeRows:
        lda     #3
        bra     @RowsChosen
@RegularX3Rows:
.endif
.if .defined(PLAYABLE_MAP_ID) && .defined(PLAYABLE_WEAPON_OBJ)
        ; The first burst selects the inactive CHR page. Leave one world
        ; row for each remaining descriptor after the second burst.
        ; The 231 cutoff above bounds 4*704 world bytes plus 1024 OBJ bytes.
        lda     upload_chunk
        beq     @FourRows
        dec
        bne     @OneRow
        lda     weapon_obj_fourth_bytes
        bne     @ShortX3ThreeRows       ; 4+3+1+1
@FourRows:
        lda     #4                      ; 4+4+1
        bra     @RowsChosen
@OneRow:
        lda     #1
.else
        lda     upload_chunk
        cmp     #BSP_TEXTURE_UPLOAD_CHUNKS - 1
        lda     #2
        adc     #0
.endif
@RowsChosen:
        pha                             ; Keep row count for offset advance.
        pha                             ; Loop counter on top of stack.
        lda     #$1801
        sta     DMAP7
        RW      a8
        lda     #$80
        sta     VMAINC
        lda     #^StagedFrame0
        sta     A1B7
        RW      a16
@Row:
        stx     A1T7L
        sty     VMADDL
        lda     #BSP_X3_SPARSE_ROW_BYTES
        sta     DAS7L
        RW      a8
        lda     #%10000000
        sta     MDMAEN
        RW      a16
        lda     1,s
        dec
        beq     @Done
        sta     1,s
        txa
        clc
        adc     #BSP_X3_DMA_ROW_STRIDE
        tax
        tya
        clc
        adc     #BSP_X3_DMA_ROW_STRIDE / 2
        tay
        bra     @Row
@Done:
        pla
        pla
        xba                             ; rows * $0400 = rows << 10
        asl
        asl
        tax
.ifdef PLAYABLE_MAP_ID
        jml     UploadFrameChunkTransferred
.popseg
.else
        jmp     UploadFrameChunkTransferred
.endif
.endif

PublishUploadSlotState:
        RW_assume a16i16
        lda     upload_palette_mode
        sta     presented_palette_mode
        ldx     #0
        lda     upload_slot
        beq     @PresentedCameraReady
        ldx     #CAMERA_COMMAND_BYTES
@PresentedCameraReady:
        lda     slot_camera+0,x
        sta     presented_camera+0
        lda     slot_camera+2,x
        sta     presented_camera+2
        lda     slot_camera+4,x
        sta     presented_camera+4
        lda     slot_camera+6,x
        sta     presented_camera+6
        lda     slot_camera+8,x
        sta     presented_camera+8
        lda     slot_camera+10,x
        sta     presented_camera+10
        lda     slot_camera+12,x
        sta     presented_camera+12
        lda     slot_camera+14,x
        sta     presented_camera+14

        lda     upload_slot
        asl
        tax
        lda     slot_brush_visual_state,x
        sta     presented_brush_visual_state
.if BSP_QUAKEC_GAMEPLAY
  .ifdef QC_EXIT_MOVER_COUNT
        lda     slot_exit_pose_word,x
        sta     presented_exit_pose_word
    .if QC_EXIT_MOVER_COUNT > 8
        lda     slot_exit_pose_word_high,x
        sta     presented_exit_pose_word_high
    .endif
  .endif
  .if QC_ENTRANCE_COUNT > 0
        txa
        asl
        tax
        lda     slot_entrance_variants,x
        sta     presented_entrance_variants
        lda     slot_entrance_variants+2,x
        sta     presented_entrance_variants+2
        txa
        lsr
        tax
  .endif
.endif

@PresentedCoverageReady:
.if RENDERER_TELEMETRY
        lda     slot_coverage_mode,x
        sta     presented_coverage_mode
.endif

.ifdef PLAYABLE_WEAPON_OBJ
        lda     weapon_obj_slot_mask,x
        sta     weapon_obj_presented_mask
.endif
        lda     slot_weapon_frame,x
        sta     presented_weapon_frame
        lda     slot_demo_epoch,x
        sta     presented_demo_epoch
        jsr     PresentSkyStateFromSlot       ; X: word offset -> Q16 offset.
        jsr     PresentTurbulenceStateFromSlot ; Reuse that immutable slot offset.
        rts
