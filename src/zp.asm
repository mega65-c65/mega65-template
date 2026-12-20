;=======================================================================================
; Project base-page variables, after the library's (lib/core/zp.asm). Keep below $90 if the
; program loads files with the KERNAL at boot.
;=======================================================================================
        .virtual LIB_ZP_END
zp_end:
        .endv
        .cerror zp_end > $90, "base page variables overflow into KERNAL space"
