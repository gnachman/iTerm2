/*
 **  ITAddressBookMgr.h
 **
 **  Copyright (c) 2002, 2003
 **
 **  Author: Fabian, Ujwal S. Setlur
 **
 **  Project: iTerm
 **
 **  Description: keeps track of the address book data.
 **
 **  This program is free software; you can redistribute it and/or modify
 **  it under the terms of the GNU General Public License as published by
 **  the Free Software Foundation; either version 2 of the License, or
 **  (at your option) any later version.
 **
 **  This program is distributed in the hope that it will be useful,
 **  but WITHOUT ANY WARRANTY; without even the implied warranty of
 **  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 **  GNU General Public License for more details.
 **
 **  You should have received a copy of the GNU General Public License
 **  along with this program; if not, write to the Free Software
 **  Foundation, Inc., 675 Mass Ave, Cambridge, MA 02139, USA.
 */
// Notes:
// Empty or bogus font? Use [NSFont userFixedPitchFontOfSize: 0.0]


#import <Foundation/Foundation.h>
#import <Cocoa/Cocoa.h>
#import "FutureMethods.h"
#import "iTermOpenDirectory+MainApp.h"
#import "iTermUnicodeNormalization.h"
#import "ProfileModel.h"

// Prefs-level keys
#define KEY_DEFAULT_GUID                @"Default Bookmark Guid"  // use this instead (not in a bookmark)
#define KEY_DEPRECATED_BOOKMARKS        @"Bookmarks"  // Deprecated
#define KEY_NEW_BOOKMARKS               @"New Bookmarks"
#define KEY_DEFAULT_BROWSER_GUID        @"Default Browser Profile Guid"

#pragma mark - Profile-level keys
// IMPORTANT: If you add keys, also modify doCopyFrom in PreferencePanel.m.

#define KEY_CHILDREN                    @"Children"  // Deprecated
#define KEY_NAME                        @"Name"
#define KEY_DESCRIPTION                 @"Description"  // Deprecated
#define KEY_CUSTOM_COMMAND              @"Custom Command"
#define KEY_COMMAND_LINE                @"Command"
#define KEY_PROFILE_TYPE_PHONY          @"Profile Type (Phony)"  // Not actually stored - has a synthetic getter and setter
#define KEY_INITIAL_URL                 @"Initial URL"  // string
#define KEY_INITIAL_TEXT                @"Initial Text"  // String. Evaluated as a swifty string.
#define KEY_CUSTOM_DIRECTORY            @"Custom Directory"  // values are Yes, No, Recycle, Advanced
#define KEY_WORKING_DIRECTORY           @"Working Directory"
#define KEY_BADGE_FORMAT                @"Badge Text"
#define KEY_TERMINAL_PROFILE            @"Terminal Profile"  // Deprecated
#define KEY_KEYBOARD_PROFILE            @"Keyboard Profile"  // Deprecated
#define KEY_DISPLAY_PROFILE             @"Display Profile"  // Deprecated
#define KEY_SHORTCUT                    @"Shortcut"
#define KEY_ICON                        @"Icon"  // Number with iTermProfileIcon enum
#define KEY_ICON_PATH                   @"Custom Icon Path"
#define KEY_BONJOUR_GROUP               @"Bonjour Group"  // Deprecated
#define KEY_BONJOUR_SERVICE             @"Bonjour Service"  // Deprecated
#define KEY_BONJOUR_SERVICE_ADDRESS     @"Bonjour Service Address"  // Deprecated
#define KEY_TAGS                        @"Tags"
#define KEY_GUID                        @"Guid"
#define KEY_ORIGINAL_GUID               @"Original Guid"  // GUID before divorce. Not saved to preferences plist.
#define KEY_DEFAULT_BOOKMARK            @"Default Bookmark"  // deprecated
#define KEY_ASK_ABOUT_OUTDATED_KEYMAPS  @"Ask About Outdated Keymaps"
#define KEY_TITLE_COMPONENTS            @"Title Components"
#define KEY_TITLE_FUNC                  @"Title Function"  // Value is iTermTuple.plistValue of (display name, unique identifier); e.g. ("Hello world", "com.iterm2.example.title-provider")
#define KEY_BADGE_TOP_MARGIN            @"Badge Top Margin"
#define KEY_BADGE_RIGHT_MARGIN          @"Badge Right Margin"
#define KEY_BADGE_MAX_WIDTH             @"Badge Max Width"
#define KEY_BADGE_MAX_HEIGHT            @"Badge Max Height"
#define KEY_BADGE_FONT                  @"Badge Font"
#define KEY_PREVENT_APS                 @"Prevent Automatic Profile Switching"  // Not in regular prefs, only for divorced prefs.
#define KEY_SUBTITLE                    @"Subtitle"
// Rich tab content (see TabContentModel.swift). These are window settings:
// a window follows the profile it was created with, and every tab in it uses
// that profile's values, whatever profile the tab has.
// Whether the window's tabs show rich content. Off by default; when off, tabs
// draw their title and subtitle as before.
#define KEY_SHOW_RICH_TAB_CONTENT       @"Show Rich Tab Content"
// The lines tabs show, in order, with their sizes: an array of {id, size,
// lines}. Absent means the default layout.
#define KEY_TAB_CONTENT_LAYOUT          @"Tab Content Layout"
// The most lines of rich content a tab is tall enough for, or 0 for no limit.
// Lines past the limit are cut off.
#define KEY_TAB_CONTENT_MAXIMUM_LINES   @"Tab Content Maximum Lines"
// Per-slot overrides of rich tab content: a dictionary from slot identifier
// to the fields this profile changes from the built-in defaults.
#define KEY_TAB_CONTENT_LINES           @"Tab Content Lines"
#define KEY_SSH_CONFIG                  @"SSH"

// Advanced working directory settings
#define KEY_AWDS_WIN_OPTION             @"AWDS Window Option"
#define KEY_AWDS_WIN_DIRECTORY          @"AWDS Window Directory"
#define KEY_AWDS_TAB_OPTION             @"AWDS Tab Option"
#define KEY_AWDS_TAB_DIRECTORY          @"AWDS Tab Directory"
#define KEY_AWDS_PANE_OPTION            @"AWDS Pane Option"
#define KEY_AWDS_PANE_DIRECTORY         @"AWDS Pane Directory"

// Colors
// Keys starting here have light and dark variants
#define KEY_FOREGROUND_COLOR       @"Foreground Color"
#define KEY_BACKGROUND_COLOR       @"Background Color"
#define KEY_BOLD_COLOR             @"Bold Color"
#define KEY_USE_BOLD_COLOR         @"Use Bright Bold"  // Pre-3.3.7: Means "use the specified bold color, and also use the bright version of dark ansi colors". Post-3.3.7: Use the specified bold color
#define KEY_BRIGHTEN_BOLD_TEXT     @"Brighten Bold Text"  // New in 3.3.7.
#define KEY_HARMONIZE_256_COLORS   @"Harmonize 256 Colors"
#define KEY_LINK_COLOR             @"Link Color"
#define KEY_MATCH_COLOR            @"Match Background Color"
#define KEY_SELECTION_COLOR        @"Selection Color"
#define KEY_SELECTED_TEXT_COLOR    @"Selected Text Color"
#define KEY_CURSOR_COLOR           @"Cursor Color"
#define KEY_CURSOR_TEXT_COLOR      @"Cursor Text Color"
#define KEY_IME_CURSOR_COLOR       @"IME Cursor Color"
#define KEY_ANSI_0_COLOR           @"Ansi 0 Color"   // Black
#define KEY_ANSI_1_COLOR           @"Ansi 1 Color"   // Red
#define KEY_ANSI_2_COLOR           @"Ansi 2 Color"   // Green
#define KEY_ANSI_3_COLOR           @"Ansi 3 Color"   // Yellow
#define KEY_ANSI_4_COLOR           @"Ansi 4 Color"   // Blue
#define KEY_ANSI_5_COLOR           @"Ansi 5 Color"   // Magenta
#define KEY_ANSI_6_COLOR           @"Ansi 6 Color"   // Cyan
#define KEY_ANSI_7_COLOR           @"Ansi 7 Color"   // White
#define KEY_ANSI_8_COLOR           @"Ansi 8 Color"   // Bright black
#define KEY_ANSI_9_COLOR           @"Ansi 9 Color"   // Bright red
#define KEY_ANSI_10_COLOR          @"Ansi 10 Color"  // Bright green
#define KEY_ANSI_11_COLOR          @"Ansi 11 Color"  // Bright yellow
#define KEY_ANSI_12_COLOR          @"Ansi 12 Color"  // Bright blue
#define KEY_ANSI_13_COLOR          @"Ansi 13 Color"  // Bright magenta
#define KEY_ANSI_14_COLOR          @"Ansi 14 Color"  // Bright cyan
#define KEY_ANSI_15_COLOR          @"Ansi 15 Color"  // Bright white
#define KEYTEMPLATE_ANSI_X_COLOR   @"Ansi %d Color"
#define KEY_SMART_CURSOR_COLOR     @"Smart Cursor Color"
#define KEY_MINIMUM_CONTRAST       @"Minimum Contrast"
#define KEY_FAINT_TEXT_ALPHA       @"Faint Text Alpha"
#define KEY_TAB_COLOR              @"Tab Color"
#define KEY_USE_TAB_COLOR          @"Use Tab Color"
#define KEY_USE_SELECTED_TEXT_COLOR @"Use Selected Text Color"
#define KEY_UNDERLINE_COLOR        @"Underline Color"
#define KEY_USE_UNDERLINE_COLOR    @"Use Underline Color"
#define KEY_CURSOR_BOOST           @"Cursor Boost"
#define KEY_HDR_CURSOR             @"HDR Cursor"
#define KEY_HDR_CURSOR_BRIGHTNESS  @"HDR Cursor Brightness"
#define KEY_HDR_TEXT               @"HDR Text"
#define KEY_HDR_TEXT_BRIGHTNESS    @"HDR Text Brightness"
#define KEY_USE_CURSOR_GUIDE       @"Use Cursor Guide"
#define KEY_CURSOR_GUIDE_COLOR     @"Cursor Guide Color"
#define KEY_BADGE_COLOR            @"Badge Color"
#define KEY_USE_ACTIVE_PANE_BORDER @"Use Active Pane Border"
#define KEY_ACTIVE_PANE_BORDER_COLOR @"Active Pane Border Color"

// End of key swith light and dark variants
#define KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE @"Use Separate Colors for Light and Dark Mode"
#define COLORS_LIGHT_MODE_SUFFIX @" (Light)"
#define COLORS_DARK_MODE_SUFFIX @" (Dark)"

// Display
#define KEY_ROWS                   @"Rows"  // not to exceed iTermMaxInitialSessionSize
#define KEY_COLUMNS                @"Columns"  // not to exceed iTermMaxInitialSessionSize
#define KEY_WIDTH_PERCENTAGE       @"Width Percentage"
#define KEY_HEIGHT_PERCENTAGE      @"Height Percentage"

// for browser only, at least for now
#define KEY_WIDTH                  @"Width in Points"  // NSNumber
#define KEY_HEIGHT                 @"Height in Points"  // NSNumber
#define KEY_FULLSCREEN             @"Full Screen"  // DEPRECATED
#define KEY_WINDOW_TYPE            @"Window Type"
#define KEY_USE_CUSTOM_WINDOW_TITLE           @"Use Custom Window Title"
#define KEY_CUSTOM_WINDOW_TITLE               @"Custom Window Title"
#define KEY_USE_CUSTOM_TAB_TITLE   @"Use Custom Tab Title"
#define KEY_CUSTOM_TAB_TITLE       @"Custom Tab Title"
#define KEY_SCREEN                 @"Screen"
#define KEY_SPACE                  @"Space"  // integer, iTermProfileSpaceSetting
#define KEY_NORMAL_FONT            @"Normal Font"
#define KEY_NON_ASCII_FONT         @"Non Ascii Font"
#define KEY_FONT_CONFIG            @"Special Font Config"
#define KEY_HORIZONTAL_SPACING     @"Horizontal Spacing"
#define KEY_VERTICAL_SPACING       @"Vertical Spacing"
#define KEY_BLINKING_CURSOR        @"Blinking Cursor"
#define KEY_CURSOR_SHADOW          @"Cursor Shadow"
#define KEY_CURSOR_HIDDEN_WITHOUT_FOCUS  @"Cursor Hidden When Unfocused"
#define KEY_ANIMATE_MOVEMENT       @"Animate Movement"
#define KEY_ANIMATE_MOVEMENT_ONLY_IN_INTERACTIVE_APPS     @"Animate Movement Only in Interactive Apps"
#define KEY_CURSOR_SMOOTH_SLIDE    @"Cursor Smooth Slide"
#define KEY_CURSOR_SMOOTH_BLINK    @"Cursor Smooth Blink"
#define KEY_CURSOR_BLINK_FADE_IN_DURATION   @"Cursor Blink Fade In Duration"
#define KEY_CURSOR_BLINK_FADE_OUT_DURATION  @"Cursor Blink Fade Out Duration"
#define KEY_CURSOR_BLINK_FADE_IN_CURVE      @"Cursor Blink Fade In Curve"
#define KEY_CURSOR_BLINK_FADE_OUT_CURVE     @"Cursor Blink Fade Out Curve"
#define KEY_CURSOR_BLINK_VISIBLE_DWELL      @"Cursor Blink Visible Dwell"
#define KEY_CURSOR_BLINK_HIDDEN_DWELL       @"Cursor Blink Hidden Dwell"
#define KEY_BLINK_ALLOWED          @"Blink Allowed"
#define KEY_CURSOR_TYPE            @"Cursor Type"
#define KEY_DISABLE_BOLD           @"Disable Bold"  // DEPRECATED
#define KEY_USE_BOLD_FONT          @"Use Bold Font"
#define KEY_THIN_STROKES           @"Thin Strokes"
#define KEY_USE_ITALIC_FONT        @"Use Italic Font"
#define KEY_TRANSPARENCY           @"Transparency"
#define KEY_INITIAL_USE_TRANSPARENCY @"Initial Use Transparency"
#define KEY_BLEND                  @"Blend"
#define KEY_BLUR                   @"Blur"
#define KEY_BLUR_RADIUS            @"Blur Radius"
#define KEY_ANTI_ALIASING          @"Anti Aliasing"  // DEPRECATED
#define KEY_ASCII_ANTI_ALIASED     @"ASCII Anti Aliased"
#define KEY_USE_NONASCII_FONT      @"Use Non-ASCII Font"
#define KEY_NONASCII_ANTI_ALIASED  @"Non-ASCII Anti Aliased"
#define KEY_BACKGROUND_IMAGE_LOCATION @"Background Image Location"
#define KEY_BACKGROUND_IMAGE_SOURCE_MODE @"Background Image Source Mode"  // iTermBackgroundImageSourceMode enum
#define KEY_BACKGROUND_IMAGE_FOLDER_LOCATION @"Background Image Folder Location"
#define KEY_BACKGROUND_IMAGE_FOLDER_INTERVAL @"Background Image Folder Interval"
#define KEY_BACKGROUND_IMAGE_TILED_DEPRECATED @"Background Image Is Tiled"  // DEPRECATED
#define KEY_ASCII_LIGATURES        @"ASCII Ligatures"
#define KEY_NON_ASCII_LIGATURES    @"Non-ASCII Ligatures"
#define KEY_BACKGROUND_IMAGE_MODE  @"Background Image Mode"  // iTermBackgroundImageMode enum
#define KEY_POWERLINE              @"Draw Powerline Glyphs"

// Web
#define KEY_BROWSER_ZOOM           @"Browser Zoom"  // 100 = 100%
#define KEY_BROWSER_DEV_NULL       @"Dev Null Mode"
#define KEY_BROWSER_EXTENSIONS_ROOT @"Browser Extensions Root"
#define KEY_BROWSER_EXTENSION_ACTIVE_IDS @"Browser Extension Active IDs"
#define KEY_INSTANT_REPLAY         @"Instant Replay"

// Terminal
#define KEY_DISABLE_WINDOW_RESIZING           @"Disable Window Resizing"
#define KEY_DISABLE_UNFOCUSED_WINDOW_RESIZING @"Disable Window Resizing by Unfocused Sessions"
#define KEY_PREVENT_TAB                       @"Prevent Opening in a Tab"
#define KEY_TRANSPARENCY_AFFECTS_ONLY_DEFAULT_BACKGROUND_COLOR @"Only The Default BG Color Uses Transparency"
#define KEY_OPEN_TOOLBELT                     @"Open Toolbelt"
#define KEY_HIDE_AFTER_OPENING                @"Hide After Opening"
#define KEY_LOCK_WINDOW_SIZE_AUTOMATICALLY    @"Lock Window Size Automatically"
#define KEY_SYNC_TITLE_DEPRECATED             @"Sync Title"  // DEPRECATED
#define KEY_SESSION_END_ACTION                @"Close Sessions On End"  // iTermSessionEndAction
#define KEY_TREAT_NON_ASCII_AS_DOUBLE_WIDTH   @"Non Ascii Double Width"  // DEPRECATED
#define KEY_AMBIGUOUS_DOUBLE_WIDTH            @"Ambiguous Double Width"
#define KEY_USE_HFS_PLUS_MAPPING              @"Use HFS Plus Mapping"  // DEPRECATED
#define KEY_UNICODE_NORMALIZATION             @"Unicode Normalization"
#define KEY_SILENCE_BELL                      @"Silence Bell"
// Empty for the system alert sound, the name of an installed sound, or the path to an
// audio file. See iTermBellSound.
#define KEY_BELL_SOUND                        @"Bell Sound"
#define KEY_VISUAL_BELL                       @"Visual Bell"
#define KEY_FLASHING_BELL                     @"Flashing Bell"
#define KEY_PREVENT_SLEEP                     @"Prevent Sleep"
#define KEY_XTERM_MOUSE_REPORTING             @"Mouse Reporting"
#define KEY_XTERM_MOUSE_REPORTING_ALLOW_MOUSE_WHEEL @"Mouse Reporting allow mouse wheel"
#define KEY_XTERM_MOUSE_REPORTING_ALLOW_CLICKS_AND_DRAGS @"Mouse Reporting allow clicks and drags"
#define KEY_UNICODE_VERSION                   @"Unicode Version"
#define KEY_DISABLE_SMCUP_RMCUP               @"Disable Smcup Rmcup"
#define KEY_ALLOW_TITLE_REPORTING             @"Allow Title Reporting"
#define KEY_ALLOW_ALTERNATE_MOUSE_SCROLL      @"Allow Alternate Mouse Scroll"
#define KEY_RESTRICT_MOUSE_REPORTING_TO_ALTERNATE_SCREEN_MODE @"Restrict Mouse Reporting to Alternate Screen Mode"
#define KEY_ALLOW_PASTE_BRACKETING            @"Allow Paste Bracketing"
#define KEY_ENABLE_PROGRESS_BARS              @"Enable Progress Bars"
#define KEY_PROGRESS_BAR_HEIGHT               @"Progress Bar Height"
#define KEY_PROGRESS_BAR_COLOR_SCHEME         @"Progress Bar Color Scheme"

// Progress bar color scheme constants
extern NSString *const iTermProgressBarColorSchemeDefault;
extern NSString *const iTermProgressBarColorSchemeRainbow;
extern NSString *const iTermProgressBarColorSchemeRed;
extern NSString *const iTermProgressBarColorSchemeGreen;
extern NSString *const iTermProgressBarColorSchemeBlue;
extern NSString *const iTermProgressBarColorSchemeYellow;
extern NSString *const iTermProgressBarColorSchemePurple;
extern NSString *const iTermProgressBarColorSchemeCyan;
extern NSString *const iTermProgressBarColorSchemeOrange;

#define KEY_ALLOW_TITLE_SETTING               @"Allow Title Setting"
#define KEY_DISABLE_PRINTING                  @"Disable Printing"
#define KEY_SCROLLBACK_WITH_STATUS_BAR        @"Scrollback With Status Bar"
#define KEY_SCROLLBACK_IN_ALTERNATE_SCREEN    @"Scrollback in Alternate Screen"
#define KEY_DRAG_TO_SCROLL_IN_ALTERNATE_SCREEN_MODE_DISABLED @"Drag to Scroll in Alternate Screen Mode Disabled"
#define KEY_BOOKMARK_USER_NOTIFICATIONS       @"BM Growl"
#define KEY_SEND_BELL_ALERT                   @"Send Bell Alert"
#define KEY_SEND_IDLE_ALERT                   @"Send Idle Alert"
#define KEY_SEND_NEW_OUTPUT_ALERT             @"Send New Output Alert"
#define KEY_SEND_SESSION_ENDED_ALERT          @"Send Session Ended Alert"
#define KEY_SEND_TERMINAL_GENERATED_ALERT     @"Send Terminal Generated Alerts"
#define KEY_SEND_ALERTS_TO_COMPANION          @"Send Alerts To Companion"
#define KEY_SUPPRESS_ALERTS_IN_ACTIVE_SESSION @"Suppress Alerts in Active Session"
#define KEY_ALLOW_CHANGE_CURSOR_BLINK         @"Allow Change Cursor Blink"
#define KEY_LOAD_SHELL_INTEGRATION_AUTOMATICALLY @"Load Shell Integration Automatically"
#define KEY_RUN_COMMAND_IN_LOGIN_SHELL        @"Run Command In Login Shell"
#define KEY_AUTOMATICALLY_ENABLE_ALTERNATE_MOUSE_SCROLL @"Automatically Enable Alternate Mouse Scroll"
#define KEY_RESTRICT_ALTERNATE_MOUSE_SCROLL_TO_VERTICAL @"Restrict Alternate Mouse Scroll to Vertical"

#define KEY_SET_LOCALE_VARS                   @"Set Local Environment Vars"
#define KEY_CUSTOM_LOCALE                     @"Custom Locale"
#define KEY_CHARACTER_ENCODING                @"Character Encoding"
#define KEY_SCROLLBACK_LINES                  @"Scrollback Lines"
#define KEY_UNLIMITED_SCROLLBACK              @"Unlimited Scrollback"
#define KEY_TERMINAL_TYPE                     @"Terminal Type"
#define KEY_ANSWERBACK_STRING                 @"Answerback String"
#define KEY_USE_CANONICAL_PARSER              @"Use Canonical Parser"  // Deprecated
#define KEY_PLACE_PROMPT_AT_FIRST_COLUMN      @"Place Prompt at First Column"
#define KEY_SHOW_MARK_INDICATORS              @"Show Mark Indicators"
#define KEY_USE_THEME_MARK_COLORS             @"Use Theme Mark Colors"
#define KEY_SHOW_OFFSCREEN_COMMANDLINE        @"Show Offscreen Command line"
#define KEY_SHOW_OFFSCREEN_COMMANDLINE_FOR_CURRENT_COMMAND @"Show Offscreen Command line for Current Command"
#define KEY_TMUX_NEWLINE                      @"Tmux Newline"
#define KEY_PROMPT_PATH_CLICK_OPENS_NAVIGATOR @"Prompt Path Click Opens Navigator"
// Session
#define KEY_AUTOLOG                           @"Automatically Log"
#define KEY_ARCHIVE                           @"Archive On Closure"
#define KEY_ARCHIVEDIR                        @"Archive Directory"
#define KEY_UNDO_TIMEOUT                      @"Session Close Undo Timeout"
#define KEY_LOGDIR                            @"Log Directory"
#define KEY_LOG_FILENAME_FORMAT               @"Log Filename Format"
#define KEY_SEND_CODE_WHEN_IDLE               @"Send Code When Idle"
#define KEY_IDLE_CODE                         @"Idle Code"
#define KEY_IDLE_PERIOD                       @"Idle Period"
#define KEY_PROMPT_CLOSE_DEPRECATED           @"Prompt Before Closing"  // Deprecated due to bad migration in 8/28 build
#define KEY_PROMPT_CLOSE                      @"Prompt Before Closing 2"
#define KEY_JOBS                              @"Jobs to Ignore"
#define KEY_REDUCE_FLICKER                    @"Reduce Flicker"
#define KEY_SHOW_STATUS_BAR                   @"Show Status Bar"
#define KEY_STATUS_BAR_LAYOUT                 @"Status Bar Layout"
#define KEY_LOGGING_STYLE                     @"Plain Text Logging"  // Formerly a boolean (false=raw, true=text) now an integer (iTermLoggingStyle)
#define KEY_OPEN_PASSWORD_MANAGER_AUTOMATICALLY @"Open Password Manager Automatically"
#define KEY_DEFAULT_PANE_LOCKED               @"Default Pane Locked"
#define KEY_BUFFER_BY_DEFAULT                 @"Buffer Input by Default"

// NOTE: KEY_SHOW_TIMESTAMPS was the original value. It is no longer used, and we just keep it around for migration to the new settings.
#define KEY_SHOW_TIMESTAMPS                   @"Show Timestamps"  // NSNumber iTermTimestampsMode

// These have computed values to ease migration from KEY_SHOW_TIMESTAMPS.
#define KEY_TIMESTAMPS_STYLE                  @"Timestamps Style"  // Cannot be .off
#define KEY_TIMESTAMPS_VISIBLE                @"Timestamps Visible"  // Boolean

// Keyboard
#define KEY_KEYBOARD_MAP                      @"Keyboard Map"
#define KEY_TOUCHBAR_MAP                      @"Touch Bar Map"
#define KEY_OPTION_KEY_SENDS                  @"Option Key Sends"
#define KEY_RIGHT_OPTION_KEY_SENDS            @"Right Option Key Sends"
#define KEY_LEFT_OPTION_KEY_CHANGEABLE        @"Left Option Key Changeable"
#define KEY_RIGHT_OPTION_KEY_CHANGEABLE       @"Right Option Key Changeable"
#define KEY_APPLICATION_KEYPAD_ALLOWED        @"Application Keypad Allowed"
#define KEY_MOVEMENT_KEYS_SCROLL_OUTSIDE_INTERACTIVE_APPS @"Movement Keys Scroll Outside Interactive Apps"
#define KEY_TREAT_OPTION_AS_ALT               @"Treat Option as Alt"
#define KEY_ALLOW_MODIFY_OTHER_KEYS           @"Allow modifyOtherKeys"
#define KEY_HAS_HOTKEY                        @"Has Hotkey"  // This determines whether the "has a hotkey" box is checked. See also KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS.
#define KEY_HOTKEY_KEY_CODE                   @"HotKey Key Code"
#define KEY_HOTKEY_CHARACTERS                 @"HotKey Characters"
#define KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS @"HotKey Characters Ignoring Modifiers"  // If this is non-empty then a hotkey is assigned, but see also KEY_HAS_HOTKEY.
#define KEY_HOTKEY_MODIFIER_FLAGS             @"HotKey Modifier Flags"
#define KEY_HOTKEY_AUTOHIDE                   @"HotKey Window AutoHides"
#define KEY_HOTKEY_REOPEN_ON_ACTIVATION       @"HotKey Window Reopens On Activation"
#define KEY_HOTKEY_ANIMATE                    @"HotKey Window Animates"
#define KEY_HOTKEY_FLOAT                      @"HotKey Window Floats"
#define KEY_HOTKEY_DOCK_CLICK_ACTION          @"HotKey Window Dock Click Action"
#define KEY_HOTKEY_ACTIVATE_WITH_MODIFIER     @"HotKey Activated By Modifier"
#define KEY_HOTKEY_MODIFIER_ACTIVATION        @"HotKey Modifier Activation"
#define KEY_HOTKEY_ALTERNATE_SHORTCUTS        @"HotKey Alternate Shortcuts"
#define KEY_USE_LIBTICKIT_PROTOCOL            @"Use libtickit protocol"

#define KEY_LEFT_CONTROL                      @"Left Control Key"  // iTermBuckyBit
#define KEY_RIGHT_CONTROL                     @"Right Control Key"  // iTermBuckyBit
#define KEY_LEFT_COMMAND                      @"Left Command Key"  // iTermBuckyBit
#define KEY_RIGHT_COMMAND                     @"Right Command Key"  // iTermBuckyBit
#define KEY_FUNCTION                          @"Function Key"  // iTermBuckyBit

// Advanced
#define KEY_TRIGGERS                         @"Triggers"  // NSArray of NSDictionary
#define KEY_ENABLE_TRIGGERS_IN_INTERACTIVE_APPS @"Enable Triggers in Interactive Apps"  // Bool
#define KEY_TRIGGERS_USE_INTERPOLATED_STRINGS @"Triggers Use Interpolated Strings"
#define KEY_SMART_SELECTION_RULES            @"Smart Selection Rules"
#define KEY_SMART_SELECTION_ACTIONS_USE_INTERPOLATED_STRINGS @"Smart Selection Actions Use Interpolated Strings"  // Bool
#define KEY_SEMANTIC_HISTORY                 @"Semantic History"
#define KEY_BOUND_HOSTS                      @"Bound Hosts"
#define KEY_SNIPPETS_FILTER                  @"Snippets Filter"

// Dynamic Profiles (not in prefs ui)
#define KEY_DYNAMIC_PROFILE_PARENT_NAME      @"Dynamic Profile Parent Name"
#define KEY_DYNAMIC_PROFILE_PARENT_GUID      @"Dynamic Profile Parent GUID"
#define KEY_DYNAMIC_PROFILE_FILENAME         @"Dynamic Profile Filename"
#define KEY_DYNAMIC_PROFILE_REWRITABLE       @"Rewritable"
#define KEY_DYNAMIC_PROFILE                  @"Is Dynamic Profile"  // NSNumber boolean

// Session-only key
#define KEY_SESSION_HOTKEY                   @"Session Hotkey"

// This is not a real setting. It's just a way for the session to communicate
// the tmux pane title to the edit session dialog so it can prepopulate the
// field correctly.
#define KEY_TMUX_PANE_TITLE                  @"tmux Pane Title"

// This is not a real setting. It's a way to communicate that a newly created
// window should not use auto-saved frames (see -loadAutoSave). Takes a boolean.
#define KEY_DISABLE_AUTO_FRAME               @"Disable Auto Frame"

// This is not a real setting. It's used to make a session short-lived single use, such as when
// showing a man url. It takes a NSNumber boolean.
#define KEY_SHORT_LIVED_SINGLE_USE           @"Short-Lived Single Use"

// This is not a real setting. It's used to keep the session scrolled to the top until the user
// moves it to the bottom. This is useful for showing man pages. It's a NSNumber boolean.
#define KEY_LOCK_SCROLL_ON_LAUNCH            @"Lock Scroll on Launch"

// This setting is not exposed in the settings UI. You can change it with menu commands.
#define KEY_COMPOSER_TOP_OFFSET             @"Composer Top Offset"

// A dictionary mapping a profile key to a variable binding (e.g., KEY_BACKGROUND_COLOR -> "user.bgColor"
#define KEY_BINDINGS                        @"Bindings"

@class iTermVariableScope;

// Posted when a session's unicode version changes.
extern NSString *const iTermUnicodeVersionDidChangeNotification;

// Minimum time between sending anti-idle codes. "1" otherwise results in a flood.
extern const NSTimeInterval kMinimumAntiIdlePeriod;

// Values for KEY_CUSTOM_COMMAND
extern NSString *const kProfilePreferenceCommandTypeCustomValue;
extern NSString *const kProfilePreferenceCommandTypeLoginShellValue;
extern NSString *const kProfilePreferenceCommandTypeCustomShellValue;
extern NSString *const kProfilePreferenceCommandTypeSSHValue;
extern NSString *const kProfilePreferenceCommandTypeBrowserValue;

// I chose 1250 because on a 6k display each cell would be less than 5 points wide,
// which won't be legible. It needs an upper bound because of issue 8592.
extern const NSInteger iTermMaxInitialSessionSize;

// Special values for KEY_SPACE.
typedef NS_ENUM(NSInteger, iTermProfileSpaceSetting) {
    iTermProfileJoinsAllSpaces = -1,
    iTermProfileOpenInCurrentSpace = 0
};

typedef NS_ENUM(NSUInteger, iTermSessionEndAction) {
    iTermSessionEndActionDefault = 0,
    iTermSessionEndActionClose = 1,
    iTermSessionEndActionRestart = 2
};

typedef NS_ENUM(int, iTermOptionKeyBehavior) {
    OPT_NORMAL = 0,
    OPT_META = 1,
    OPT_ESC = 2
};

typedef NS_ENUM(NSUInteger, iTermBuckyBit) {
    iTermBuckyBitRegular,
    iTermBuckyBitHyper,
    iTermBuckyBitMeta,
    iTermBuckyBitSuper
};

// The numerical values for each enum matter because they are used in
// the UI as "tag" values for each select list item. They are also
// stored in saved arrangements.
typedef NS_ENUM(int, iTermWindowType) {
    WINDOW_TYPE_NORMAL = 0,  // May be converted to compact depending on theme
    WINDOW_TYPE_TRADITIONAL_FULL_SCREEN = 1,  // Pre-Lion fullscreen
    // note: 2 is out of order below
    
    // Type 3 is deprecated and used to be used internally to create a
    // fullscreen window during toggling.
    
    WINDOW_TYPE_LION_FULL_SCREEN = 4,  // Lion-native fullscreen
    
    // These are glued to an edge of the screen. Their width or height may be a number of cells or
    // a percentage of the screen width/height. Legacy profiles fall back to 100% spanning of the
    // attached edge (so WINDOW_TYPE_TOP_PERCENTAGE defaults to 100% width).
    WINDOW_TYPE_TOP_PERCENTAGE = 2,  // note: number is out of order
    WINDOW_TYPE_BOTTOM_PERCENTAGE = 5,
    WINDOW_TYPE_LEFT_PERCENTAGE = 6,
    WINDOW_TYPE_RIGHT_PERCENTAGE = 7,
    
    // These are glued to an edge of the screen but may vary in width/height, given in cells only.
    WINDOW_TYPE_BOTTOM_CELLS = 8,
    WINDOW_TYPE_TOP_CELLS = 9,
    WINDOW_TYPE_LEFT_CELLS = 10,
    WINDOW_TYPE_RIGHT_CELLS = 11,
    
    WINDOW_TYPE_NO_TITLE_BAR = 12,
    WINDOW_TYPE_COMPACT = 13,  // May be converted to normal depending on theme
    WINDOW_TYPE_ACCESSORY = 14,
    
    WINDOW_TYPE_MAXIMIZED = 15,
    WINDOW_TYPE_COMPACT_MAXIMIZED = 16,
    
    WINDOW_TYPE_CENTERED = 17,  // May be converted to compact-centered depending on theme
    WINDOW_TYPE_COMPACT_CENTERED = 18,

    // Centered like WINDOW_TYPE_CENTERED but chromeless like WINDOW_TYPE_NO_TITLE_BAR.
    // Like WINDOW_TYPE_NO_TITLE_BAR it has no title bar in any theme, so unlike the
    // centered pair above it needs no compact variant.
    WINDOW_TYPE_CENTERED_NO_TITLE_BAR = 19,
};

iTermWindowType iTermWindowDefaultType(void);
iTermWindowType iTermThemedWindowType(iTermWindowType windowType);

// Maps a window type back to a value that is a tag in the popup button in settings for window type.
iTermWindowType iTermUnthemedWindowType(iTermWindowType windowType);

typedef NS_ENUM(NSInteger, iTermObjectType) {
  iTermWindowObject,
  iTermTabObject,
  iTermPaneObject,
};

// Type for KEY_THIN_STROKES
typedef NS_ENUM(NSInteger, iTermThinStrokesSetting) {
    iTermThinStrokesSettingNever = 0,
    iTermThinStrokesSettingRetinaDarkBackgroundsOnly = 1,
    iTermThinStrokesSettingDarkBackgroundsOnly = 2,
    iTermThinStrokesSettingAlways = 3,
    iTermThinStrokesSettingRetinaOnly = 4,
};

typedef NS_ENUM(NSUInteger, iTermHotKeyDockPreference) {
    iTermHotKeyDockPreferenceDoNotShow,
    iTermHotKeyDockPreferenceAlwaysShow,
    iTermHotKeyDockPreferenceShowIfNoOtherWindowsOpen,
};

// Do not renumber. These are tag numbers and also saved in prefs.
typedef NS_ENUM(NSUInteger, iTermHotKeyModifierActivation) {
    iTermHotKeyModifierActivationControl = 0,
    iTermHotKeyModifierActivationShift = 1,
    iTermHotKeyModifierActivationOption = 2,
    iTermHotKeyModifierActivationCommand = 3,
};


typedef NS_ENUM(NSUInteger, iTermBackgroundImageMode) {
    iTermBackgroundImageModeStretch = 0,
    iTermBackgroundImageModeTile = 1,
    iTermBackgroundImageModeScaleAspectFill = 2,
    iTermBackgroundImageModeScaleAspectFit = 3
};

typedef NS_ENUM(NSUInteger, iTermBackgroundImageSourceMode) {
    iTermBackgroundImageSourceModeSingleImage = 0,
    iTermBackgroundImageSourceModeFolderRotation = 1
};

typedef NS_OPTIONS(NSUInteger, iTermTitleComponents) {
    iTermTitleComponentsSessionName = 1 << 0,
    iTermTitleComponentsJob = 1 << 1,
    iTermTitleComponentsWorkingDirectory = 1 << 2,
    iTermTitleComponentsTTY = 1 << 3,
    iTermTitleComponentsCustom = 1 << 4,  // Mutually exclusive with all other options.
    iTermTitleComponentsProfileName = 1 << 5,
    iTermTitleComponentsProfileAndSessionName = 1 << 6,
    iTermTitleComponentsUser = 1 << 7,
    iTermTitleComponentsHost = 1 << 8,
    iTermTitleComponentsCommandLine = 1 << 9,
    iTermTitleComponentsSize = 1 << 10,
    iTermTitleComponentsTemporarySessionName = 1 << 11,
    iTermTitleComponentsAI = 1 << 12  // On-device (Apple Intelligence) generated name for the visible work.
};

// The mutually-exclusive "name group": the components the title popup treats as radio
// buttons (selecting one deselects the others). Defined ONCE so a new name-slot
// component is added in a single place rather than hand-spelled into every ad hoc mask;
// omitting AI from one such mask silently broke the popup's mutual exclusion once
// before. NOT the same as "a session name is already visible" (which also
// counts TemporarySessionName and excludes AI) - that is a different concept, spelled
// out at its own site. Swift can't see this macro: TitleComponentsMenu.nameGroup repeats it, so
// change both together.
#define iTermTitleComponentsNameGroup \
    (iTermTitleComponentsSessionName | \
     iTermTitleComponentsProfileName | \
     iTermTitleComponentsProfileAndSessionName | \
     iTermTitleComponentsAI)

typedef NS_ENUM(NSUInteger, iTermProfileIcon) {
    iTermProfileIconNone = 0,
    iTermProfileIconAutomatic = 1,
    iTermProfileIconCustom = 2
};

typedef NS_ENUM(NSUInteger, iTermTimestampsMode) {
    iTermTimestampsModeOff,
    iTermTimestampsModeOverlap,
    iTermTimestampsModeHover,
    iTermTimestampsModeAdjacent
};

typedef NS_ENUM(NSUInteger, iTermLoggingStyle) {
    iTermLoggingStyleRaw,
    iTermLoggingStylePlainText,
    iTermLoggingStyleHTML,
    iTermLoggingStyleAsciicast
};

typedef NS_ENUM(NSUInteger, iTermSetLocalVarsMode) {
    iTermSetLocalVarsModeDoNotSet = 0,
    iTermSetLocalVarsModeSetAutomatically = 1,
    iTermSetLocalVarsModeCustom = 2,
    iTermSetLocalVarsModeMinimal = 3
};

static inline iTermLoggingStyle iTermLoggingStyleFromUserDefaultsValue(NSUInteger value) {
    switch (value) {
        case iTermLoggingStyleHTML:
        case iTermLoggingStyleRaw:
        case iTermLoggingStylePlainText:
        case iTermLoggingStyleAsciicast:
            return (iTermLoggingStyle)value;
    }
    return iTermLoggingStyleRaw;
}

typedef NS_ENUM(NSInteger, iTermTriggerMatchType) {
    // Regex-based (0-99)
    iTermTriggerMatchTypeRegex = 0,
    iTermTriggerMatchTypeURLRegex = 1,
    iTermTriggerMatchTypePageContentRegex = 2,

    // Event-based (100+)
    iTermTriggerMatchTypeEventPromptDetected = 100,
    iTermTriggerMatchTypeEventCommandFinished = 101,
    iTermTriggerMatchTypeEventDirectoryChanged = 102,
    iTermTriggerMatchTypeEventHostChanged = 103,
    iTermTriggerMatchTypeEventUserChanged = 104,
    iTermTriggerMatchTypeEventIdle = 105,
    iTermTriggerMatchTypeEventActivityAfterIdle = 106,
    iTermTriggerMatchTypeEventSessionEnded = 107,
    iTermTriggerMatchTypeEventBellReceived = 108,
    iTermTriggerMatchTypeEventLongRunningCommand = 109,
    iTermTriggerMatchTypeEventCustomEscapeSequence = 110,
    iTermTriggerMatchTypeEventNotificationPosted = 111,
    iTermTriggerMatchTypeEventProgressBarChanged = 112,
    // Foreground-job ancestry deltas. The trigger's job filter
    // selects the process name to watch for (e.g. "claude").
    iTermTriggerMatchTypeEventJobStarted = 113,
    iTermTriggerMatchTypeEventJobEnded = 114,
    // Fires when a session-scope variable changes value. The trigger's
    // eventParams select which variable to watch ("variableName") and an
    // optional regex its new value must match ("variableValueRegex").
    iTermTriggerMatchTypeEventVariableChanged = 115,
};

static inline BOOL iTermTriggerMatchTypeIsEvent(iTermTriggerMatchType type) {
    return type >= 100;
}

typedef struct {
    double width;
    double height;
} iTermPercentage;

iTermPercentage iTermPercentageFromProfile(Profile *profile, iTermWindowType windowType);
NSString *iTermPercentageDescription(iTermPercentage percentage);

NSString *iTermPathToSSH(void);

@interface ITAddressBookMgr : NSObject <NSNetServiceBrowserDelegate, NSNetServiceDelegate>

+ (id)sharedInstance;
+ (NSDictionary*)encodeColor:(NSColor*)origColor;
+ (NSColor*)decodeColor:(NSDictionary*)plist;
+ (void)setDefaultsInBookmark:(NSMutableDictionary*)aDict;
+ (NSString *)shellLauncherCommandWithCustomShell:(NSString *)customShell;
// Login command that leaves you in your home directory.
+ (NSString *)standardLoginCommand;
+ (NSString *)legacyStandardLoginCommand;
+ (NSFont *)fontWithDesc:(NSString *)fontDesc ligaturesEnabled:(BOOL)ligaturesEnabled;

// This is deprecated in favor of -[NSString fontValue] and -[NSFont stringValue].
+ (NSString *)descFromFont:(NSFont*)font __attribute__((deprecated));
+ (void)computeCommandForProfile:(Profile *)profile
                      objectType:(iTermObjectType)objectType
                           scope:(iTermVariableScope *)scope
                      completion:(void (^)(NSString *command, BOOL isSSH))completion;

// Like computeCommandForProfile:objectType:scope:completion: but does not evaluate it.
// The command a custom or SSH profile runs given its command line's value (already evaluated):
// it2ssh or ssh for an SSH profile, wrapped in the login shell when that applies.
+ (NSString *)commandByWrappingCommandLine:(NSString *)command forProfile:(Profile *)bookmark;

+ (NSString *)bookmarkCommandSwiftyString:(Profile *)bookmark
                            forObjectType:(iTermObjectType)objectType;

+ (NSString *)customShellForProfile:(Profile *)profile;

// Wraps `command` so it runs through `/usr/bin/login` + ShellLauncher,
// matching what KEY_RUN_COMMAND_IN_LOGIN_SHELL does inside
// bookmarkCommandSwiftyString:. Use this at sites that bypass the
// session-factory launch path (e.g. workgroup spawn / per-file restart)
// but still need dotfiles sourced and the user's interactive PATH.
+ (NSString *)commandByWrappingInLoginShell:(NSString *)command;

// Indicates if it is safe to remove the profile from the model.
+ (BOOL)canRemoveProfile:(Profile *)profile fromModel:(ProfileModel *)model;

// Removes the profile from the model, removes key mappings that reference this profile, and posts a
// kProfileWasDeletedNotification notification, then flushes the model to backing store.
+ (BOOL)removeProfile:(Profile *)profile fromModel:(ProfileModel *)model;
+ (void)performBlockWithCoalescedNotifications:(void (^)(void))block;
+ (BOOL)shortcutIdentifier:(NSString *)identifier title:(NSString *)title matchesItem:(NSMenuItem *)item;
@end
