"""Fifth library audit: UI state, charset conversion and fixed-point edge cases."""
import sys

import audit_library_round4 as runner
from audit_library_round2 import point
from audit_library_round3 import word, F640_DEFS

ROOT=runner.ROOT
OUT=ROOT/'private/temp/audit-round5'
CORE=runner.CORE
CASES={}

for angle,op,expected in [(32760,'fcos_deg',65536),(32400,'fcos_deg',65536),
                          (-32760,'fcos_deg',65536),(32760,'fsin_deg',0)]:
    name=f'{op}_{"neg" if angle<0 else ""}{abs(angle)}'
    CASES[name]=dict(modules=CORE+['core/fixed','core/fixtrig'],
        defines='''        .virtual LIB_ZP_END
        .include "lib/core/fixed_zp.asm"
        .endv
''',body=f'''        #LDIMM {angle} * ONE, fs_a
        jsr {op}
        stq audit_result
''',data='audit_result: .dword 0\n',checks=['peek audit_result 4']+[
            f'expect @(audit_result+{i}) == ${(expected>>(8*i))&255:02x}' for i in range(4)])

for name,address in [('charset_src_cross',0x4fc00),('charset_src_control',0x4f800)]:
    body='''        jsr fcm_init
        jsr rom_unprotect
''' + point('ptr1','audit_charset')+point('ptr2',f'${address:x}')+word('tmp5',2048)+'''
        jsr dma_copy_far
''' + point('ptr0',f'${address:x}')+point('ptr1','$20000')+point('ptr2','audit_colours')+'''
        jsr c64_charset
'''
    CASES[name]=dict(modules=CORE+['video/video_fcm','draw/blit','draw/c64gfx'],body=body,
        data='audit_charset: .fill 1024, 0\n        .fill 1024, $ff\naudit_colours: .fill 256, 1\n',
        checks=['expect mem $21fc0 00 00 00 00 00 00 00 00',
                'expect mem $22000 01 01 01 01 01 01 01 01',
                'expect mem $23fc0 01 01 01 01 01 01 01 01',
                f'expect mem ${address+1024:x} ff ff ff ff ff ff ff ff'])

TUI_MODULES=CORE+['input/mouse','video/hwsprite','tui/tui_screen','tui/tui_event',
                 'tui/tui_dialog','tui/tui_font']
TUI_DEFS='        .include "lib/tui/tui_zp.asm"\n'

for nested in (False,True):
    body='''        jsr tui_init
        jsr tui_event_init
        lda #1
        sta tui_dbg_q
        sta tui_dbg_q+3
        lda #$0d
        sta tui_dbg_q+1
        sta tui_dbg_q+4
        lda #0
        sta tui_dbg_q+2
        sta tui_dbg_q+5
        sta tui_dbg_pos
        lda #6
        sta tui_dbg_len
        lda #<audit_dialog
        ldx #>audit_dialog
        jsr tui_dialog
        sta audit_result
'''
    data='''audit_result: .byte 0
audit_inner_result: .byte 0
audit_hook:
        cmp #DH_BUTTON
        bne +
'''
    if nested:
        data+='''        lda #<audit_inner
        ldx #>audit_inner
        jsr tui_dialog
        sta audit_inner_result
'''
    data+='''+       clc
        rts
audit_dialog:
        #DLG 7, 36, 0, audit_hook
        #DLG_BUTTON 4, DLG_AUTO, audit_accept, 42, 1
        #DLG_END
audit_inner:
        #DLG 7, 36, 0, 0
        #DLG_BUTTON 4, DLG_AUTO, audit_accept, 1, 1
        #DLG_END
audit_accept: .null "OK"
'''
    CASES['nested_dialog' if nested else 'dialog_control']=dict(modules=TUI_MODULES,
        defines=TUI_DEFS,body=body,data=data,checks=['peek audit_result 1','expect @audit_result == $2a']+
        (['expect @audit_inner_result == 1'] if nested else []))

for button in (False,True):
    body='''        jsr tui_init
        jsr tui_event_init
        lda #1
        sta tui_dbg_q
        lda #$1b
        sta tui_dbg_q+1
        lda #0
        sta tui_dbg_q+2
        sta tui_dbg_pos
        lda #3
        sta tui_dbg_len
        lda #1
        sta audit_started
        lda #<audit_dialog
        ldx #>audit_dialog
        jsr tui_dialog
        sta audit_result
'''
    data='''audit_started: .byte 0
audit_result: .byte $ff
audit_dialog:
        #DLG 7, 36, 0, 0
        #DLG_LABEL 2, DLG_AUTO, audit_label
'''
    if button:
        data+='        #DLG_BUTTON 4, DLG_AUTO, audit_label, 1, 1\n'
    data+='        #DLG_END\naudit_label: .null "Status"\n'
    CASES['dialog_label_button_control' if button else 'dialog_labels_only']=dict(
        modules=TUI_MODULES,defines=TUI_DEFS,body=body,data=data,
        checks=['expect @audit_started == 1','expect @audit_result == 0'])

for length in (250,255,256,300):
    body='''        jsr f640_init
        jsr gui_init
        #GUI_WIN 1, 0, 0, 300, 180, 0, audit_title
        #GUI_GAD 1, 1, GK_VIEW, 0, 0, 177, 100, 0, 0, 0
        lda #1
        jsr gui_win_show
        jsr gui_redraw
        lda #<audit_line
        sta txt_ptr
        lda #>audit_line
        sta txt_ptr+1
        lda #1
        sta audit_started
        ldx #1
        jsr gui_view_append
'''
    CASES[f'view_line_{length}']=dict(
        modules=CORE+['video/fcm640','draw/draw640','draw/font8','input/mouse',
                      'video/hwsprite','input/keyboard','gui/gui','gui/grid'],
        defines=F640_DEFS+'MOUSE_MAX_X = 639\n',body=body,
        data=f'audit_started: .byte 0\naudit_title: .null "Audit"\naudit_line: .fill {length}, $41\n        .byte 0\n',
        checks=['expect @audit_started == 1','peek gb_n 1',
                f'expect @gb_n == ${(length+19)//20:x}'])


if __name__=='__main__':
    runner.OUT=OUT
    runner.CASES=CASES
    sys.exit(runner.main())
