//
//  TmuxStateParser.m
//  iTerm
//
//  Created by George Nachman on 11/30/11.
//  Copyright (c) 2011 Georgetech. All rights reserved.
//

#import "TmuxStateParser.h"

NSString *kStateDictSavedGrid = @"alternate_on";
// These are the cursor coords in the primary screen, valid only when in the alt screen.
// CSI ? 1049 h saves to this, CSI ? 1049 h restores from it. CSI ? 1048 h/l is not supported by
// tmux.
NSString *kStateDictAltSavedCX = @"alternate_saved_x";
NSString *kStateDictAltSavedCY = @"alternate_saved_y";

// This is the current screen's cursor position.
NSString *kStateDictCursorX = @"cursor_x";
NSString *kStateDictCursorY = @"cursor_y";
NSString *kStateDictScrollRegionUpper = @"scroll_region_upper";
NSString *kStateDictScrollRegionLower = @"scroll_region_lower";
NSString *kStateDictPaneWidth = @"pane_width";
NSString *kStateDictPaneHeight = @"pane_height";
NSString *kStateDictTabstops = @"pane_tabs";

// Cursor visible? (DECTCEM)
NSString *kStateDictCursorMode = @"cursor_flag";

// Insert mode?
NSString *kStateDictInsertMode = @"insert_flag";

// Application cursor mode (DECCKM)
NSString *kStateDictKCursorMode = @"keypad_cursor_flag";

// Corresponds to VT100Terminal's setKeypadMode:
NSString *kStateDictKKeypadMode = @"keypad_flag";
NSString *kStateDictWrapMode = @"wrap_flag";
NSString *kStateDictMouseStandardMode = @"mouse_standard_flag";
NSString *kStateDictMouseButtonMode = @"mouse_button_flag";
NSString *kStateDictMouseAnyMode = @"mouse_any_flag";
NSString *kStateDictMouseUTF8Mode = @"mouse_utf8_flag";
NSString *kStateDictMouseSGRMode = @"mouse_sgr_flag";  // tmux 3.1+
NSString *kStateDictBracketedPasteMode = @"bracket_paste_flag";  // Requires tmux patch (not yet in any release)
NSString *kStateDictPaneKeyMode = @"pane_key_mode";  // tmux 3.5+; reports per-pane modifyOtherKeys state
// A pane option, not a format variable. tmux formats look up options by name.
NSString *kStateDictScrollOnClear = @"scroll-on-clear";  // tmux 3.3+
// Lines scrolled into history since the screen was last cleared. Requires tmux patch (not yet in
// any release).
NSString *kStateDictHistoryScrolled = @"history_scrolled";
// Requires tmux patch (not yet in any release). Empty unless the alternate screen shows.
NSString *kStateDictAltSavedWidth = @"alternate_saved_width";
NSString *kStateDictAltSavedHeight = @"alternate_saved_height";
