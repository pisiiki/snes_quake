; Return on the next aligned cache line without moving the packet scan.
        .assert PACKET_SELECTOR_FAN_CACHE, error, "Paged remap needs the high-byte unseen tag"
PacketRemapBegin:
        GSU_ABSOLUTE_GOTO PacketClearRemapPages
        .align  GSU_CACHE_LINE_BYTES, $01
PacketRemapDone:
        cache
        .res    $10 - (* - PacketRemapBegin), $01
