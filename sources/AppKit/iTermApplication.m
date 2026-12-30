/*
 **  iTermApplication.m
 **
 **  Copyright (c) 2002-2004
 **
 **  Author: Ujwal S. Setlur
 **
 **  Project: iTerm
 **
 **  Description: overrides sendEvent: so that key mappings with command mask
 **               are handled properly.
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

#import "iTermApplication.h"

#import <objc/runtime.h>

#import "SFSymbolEnum/SFSymbolEnum.h"
#import "iTerm2SharedARC-Swift.h"
#import "DebugLogging.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermController.h"
#import "iTermEventTap.h"
#import "iTermHotKeyController.h"
#import "iTermKeyMappings.h"
#import "iTermKeystroke.h"
#import "iTermModifierRemapper.h"
#import "iTermNotificationCenter.h"
#import "iTermPreferences.h"
#import "iTermScriptingWindow.h"
#import "iTermShortcutInputView.h"
#import "NSArray+iTerm.h"
#import "NSEvent+iTerm.h"
#import "NSDate+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSTextField+iTerm.h"
#import "NSView+iTerm.h"
#import "NSWindow+iTerm.h"
#import "PreferencePanel.h"
#import "PseudoTerminal.h"
#import "PTYSession.h"
#import "PTYTab.h"
#import "PTYTextView.h"
#import "PTYWindow.h"

unsigned short iTermBogusVirtualKeyCode = 0xffff;
NSString *const iTermApplicationActiveStateDidChangeNotification = @"iTermApplicationActiveStateDidChangeNotification";
NSString *const iTermApplicationCharacterPaletteWillOpen = @"iTermApplicationCharacterPaletteWillOpen";
NSString *const iTermApplicationCharacterPaletteDidClose = @"iTermApplicationCharacterPaletteDidClose";

NSString *const iTermApplicationInputMethodEditorDidOpen = @"iTermApplicationInputMethodEditorDidOpen";
NSString *const iTermApplicationInputMethodEditorDidClose = @"iTermApplicationInputMethodEditorDidClose";

NSString *const iTermApplicationIsUIElementDidChange = @"iTermApplicationIsUIElementDidChange";
NSString *const iTermApplicationWillShowModalWindow = @"iTermApplicationWillShowModalWindow";
NSString *const iTermApplicationDidCloseModalWindow = @"iTermApplicationDidCloseModalWindow";

NSNotificationName const iTermApplicationCharacterAccentMenuVisibilityDidChange = @"iTermApplicationCharacterAccentMenuVisibilityDidChange";

static const char *iTermApplicationKVOKey = "iTermApplicationKVOKey";
static BOOL sHandlingException = NO;

static void iTermLogExceptionForCrash(NSException *exception, const char *label) {
    sHandlingException = YES;
    NSString *header = nil;
    @try {
        header = iTermDebugLogHeaderString();
    } @catch (NSException *headerException) {
        header = [@"Exception while generating header: " stringByAppendingString:headerException.debugDescription];
    }
    LogForNextCrash(__FILE__, __LINE__, __FUNCTION__,
                    [NSString stringWithFormat:@"%s: %@\n\n%@", label, exception.debugDescription, header],
                    YES);
}

static void iTermUncaughtExceptionHandler(NSException *exception) {
    if (sHandlingException) {
        return;
    }
    iTermLogExceptionForCrash(exception, "Uncaught exception");
}

// AppKit crashes through +[NSApplication _crashOnException:] for an exception raised
// while drawing (among other places), which bypasses both the uncaught exception
// handler and -reportException:. It's a class method, so overriding it in a subclass
// doesn't help; its implementation is replaced instead.
static void (*sOriginalCrashOnException)(id, SEL, NSException *);

static void iTermCrashOnException(id self, SEL _cmd, NSException *exception) {
    iTermLogExceptionForCrash(exception, "_crashOnException");
    sOriginalCrashOnException(self, _cmd, exception);
}

static void iTermInstallCrashOnExceptionHook(void) {
    Method method = class_getClassMethod([NSApplication class], NSSelectorFromString(@"_crashOnException:"));
    if (!method) {
        DLog(@"+[NSApplication _crashOnException:] not found");
        return;
    }
    sOriginalCrashOnException = (void (*)(id, SEL, NSException *))method_setImplementation(method, (IMP)iTermCrashOnException);
}

@interface iTermApplication()
@property(nonatomic, strong, readwrite) NSWindow *it_windowBecomingKey;
@property(atomic, readwrite) BOOL it_isActiveThreadSafe;
@end

@implementation iTermApplication {
    BOOL _it_characterPanelIsOpen;
    BOOL _it_characterPanelShouldOpenSoon;
    // Are we within one spin of didBecomeActive?
    BOOL _it_justBecameActive;
    BOOL _leader;
    BOOL _activated;
    NSTimeInterval _activationStartTime;
    NSEventModifierFlags _previousFlags;
    BOOL _functionPressed;
    BOOL _characterAccentWindowWasOpen;
    NSTimeInterval _lastRepeatTime;
#if DEBUG
    NSEventModifierFlags _it_modifierFlags;
#endif
}

- (void)dealloc {
    [self removeObserver:self forKeyPath:@"modalWindow"];
}

+ (iTermApplication *)sharedApplication {
    __kindof NSApplication *sharedApplication = [super sharedApplication];
    assert([sharedApplication isKindOfClass:[iTermApplication class]]);
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSSetUncaughtExceptionHandler(&iTermUncaughtExceptionHandler);
        iTermInstallCrashOnExceptionHook();
        [sharedApplication addObserver:sharedApplication
                            forKeyPath:@"modalWindow"
                               options:NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld
                               context:(void *)iTermApplicationKVOKey];
        [[NSNotificationCenter defaultCenter] addObserver:sharedApplication
                                                 selector:@selector(it_windowDidOrderOnScreen:)
                                                     name:@"NSWindowDidOrderOnScreenAndFinishAnimatingNotification"
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:sharedApplication
                                                 selector:@selector(it_windowDidOrderOffScreen:)
                                                     name:@"NSWindowDidOrderOffScreenAndFinishAnimatingNotification"
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:sharedApplication
                                                 selector:@selector(it_applicationDidBecomeActive:)
                                                     name:NSApplicationDidBecomeActiveNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:sharedApplication
                                                 selector:@selector(it_applicationDidResignActive:)
                                                     name:NSApplicationDidResignActiveNotification
                                                   object:nil];

    });
    return sharedApplication;
}

// Giant pile of private API hacks for issue 7521.
- (void)it_windowDidOrderOnScreen:(NSNotification *)notification {
    RLog(@"windowDidOrderOnScreen");
    NSObject *object = notification.object;
    if ([object isKindOfClass:[NSWindow class]]) {
        [iTermViewBridgeWindowAttacher windowDidOrderOnScreen:(NSWindow *)object];
    }
    if ([NSStringFromClass(object.class) isEqualToString:@"NSPanelViewBridge"]) {
        _it_imeOpen = YES;
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermApplicationInputMethodEditorDidOpen object:nil];
    }
}

- (void)it_windowDidOrderOffScreen:(NSNotification *)notification {
    RLog(@"windowDidOrderOffScreen");
    NSObject *object = notification.object;
    if ([object isKindOfClass:[NSWindow class]]) {
        [iTermViewBridgeWindowAttacher windowDidOrderOffScreen:(NSWindow *)object];
    }
    if ([NSStringFromClass(object.class) isEqualToString:@"NSPanelViewBridge"]) {
        _it_imeOpen = NO;
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermApplicationInputMethodEditorDidClose object:nil];
    }
}

- (void)it_applicationDidResignActive:(NSNotification *)notification {
    RLog(@"Resign active");
    if (_leader) {
        [self toggleLeader];
    }
    self.it_isActiveThreadSafe = NO;
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermApplicationActiveStateDidChangeNotification
                                                        object:nil];
}

- (void)it_applicationDidBecomeActive:(NSNotification *)notification {
    _it_justBecameActive = YES;
    self.it_isActiveThreadSafe = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermApplicationActiveStateDidChangeNotification
                                                        object:nil];
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf it_resetJustBecameActive];
    });
}

- (BOOL)it_justBecameActive {
    return _it_justBecameActive || (self.isActive && !self.it_isActiveThreadSafe);
}

- (void)it_resetJustBecameActive {
    _it_justBecameActive = NO;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey,id> *)change context:(void *)context {
    if (context != iTermApplicationKVOKey) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    if ([keyPath isEqualToString:@"modalWindow"]) {
        NSDictionary *dict = [change dictionaryByRemovingNullValues];
        [self it_modalWindowDidChangeFrom:dict[NSKeyValueChangeOldKey] to:dict[NSKeyValueChangeNewKey]];
        return;
    }
}

- (void)it_modalWindowDidChangeFrom:(NSWindow *)oldValue to:(NSWindow *)newValue {
    RLog(@"modal window did change from %@ to %@", oldValue, newValue);
    if (oldValue == nil && newValue != nil) {
        _it_modalWindowOpen = YES;
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermApplicationWillShowModalWindow object:nil];
        return;
    }
    if (oldValue != nil && newValue == nil) {
        _it_modalWindowOpen = NO;
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermApplicationDidCloseModalWindow object:nil];
    }
}

- (BOOL)_eventUsesNavigationKeys:(NSEvent*)event {
    NSString* unmodkeystr = [event charactersIgnoringModifiers];
    if ([unmodkeystr length] == 0) {
        return NO;
    }
    unichar unmodunicode = [unmodkeystr length] > 0 ? [unmodkeystr characterAtIndex:0] : 0;
    switch (unmodunicode) {
        case NSUpArrowFunctionKey:
        case NSDownArrowFunctionKey:
        case NSLeftArrowFunctionKey:
        case NSRightArrowFunctionKey:
        case NSInsertFunctionKey:
        case NSDeleteFunctionKey:
        case NSDeleteCharFunctionKey:
        case NSHomeFunctionKey:
        case NSEndFunctionKey:
            return YES;
        default:
            return NO;
    }
}

- (NSEvent *)eventByRemappingEvent:(NSEvent *)event {
    if (![[iTermModifierRemapper sharedInstance] isAnyModifierRemapped]) {
        DLog(@"Not remapping modifiers");
        return event;
    }
    CGEventRef cgEvent;
    @try {
        cgEvent = event.CGEvent;
    } @catch (NSException *exception) {
        RLog(@"Can't get CGEvent from %@", event);
        return nil;
    }
    CGEventRef maybeRemappedCGEvent = [[iTermModifierRemapper sharedInstance] eventByRemappingEvent:cgEvent
                                                                                           eventTap:nil];
    if (!maybeRemappedCGEvent) {
        return nil;
    }
    event = [NSEvent eventWithCGEvent:maybeRemappedCGEvent];
    RLog(@"Remapped modifiers to %@", RLogRedact(event, event.it_redactedDescription));
    return event;
}

- (NSEvent *)eventByRemappingForSecureInput:(NSEvent *)event {
    const BOOL secureInput = IsSecureEventInputEnabled();
    iTermModifierRemapper *remapper = [iTermModifierRemapper sharedInstance];
    const BOOL remapping = [remapper isRemappingModifiers];
    if (secureInput || !remapping) {
        // The event tap is not running, but we can still remap modifiers for non-system
        // keys. Only things like cmd-tab will not be remapped in this case. Otherwise,
        // the event tap performs the remapping. Besides secure input, a missing permission,
        // or remapping not being global, the taps are intentionally off while iTerm2 is
        // inactive. Keys still arrive here then when a nonactivating panel, such as a
        // floating hotkey window or Open Quickly, is key, and remapping them is intended.
        RLog(@"May need remapping because secure input is on or event tap not running");
        return [self eventByRemappingEvent:event];
    }
    if ([remapper eventTapMissedEvent:event]) {
        // The taps are installed on activation, so a key typed while iTerm2 was becoming active
        // can arrive after they exist without having passed through them.
        RLog(@"Remapping because the event predates the event tap");
        return [self eventByRemappingEvent:event];
    }
    return event;
}

- (NSArray<NSWindow *> *)it_windowsWithSheetModals {
    return [self.windows filteredArrayUsingBlock:^BOOL(NSWindow *window) {
        return window.sheets.count > 0 || window.attachedSheet != nil;
    }];
}

- (NSWindow *)it_keyWindow {
    NSWindow *window = self.keyWindow;
    while (window.sheets.count) {
        window = window.sheets.lastObject;
    }
    return window;
}

- (iTermShortcutInputView *)focusedShortcutInputView {
    NSResponder *firstResponder = [[NSApp it_keyWindow] firstResponder];
    if ([firstResponder isKindOfClass:[iTermShortcutInputView class]]) {
        return (iTermShortcutInputView *)firstResponder;
    }
    return nil;
}

- (BOOL)routeEventToShortcutInputView:(NSEvent *)event {
    iTermShortcutInputView *shortcutView = [self focusedShortcutInputView];
    if (!shortcutView) {
        RLog(@"No shortcut input view");
        return NO;
    }
    if (event.keyCode == iTermBogusVirtualKeyCode) {
        // You can't register a carbon hotkey for these so just ignore them when listening for a shortcut.
        RLog(@"Bogus keycode");
        return YES;
    }
    RLog(@"Routing event to shortcut input view");
    [shortcutView handleShortcutEvent:event];
    return YES;
}

- (int)digitKeyForEvent:(NSEvent *)event {
    if ([iTermPreferences boolForKey:kPreferenceKeyEmulateUSKeyboard]) {
        switch (event.keyCode) {
            case kVK_ANSI_1:
            case kVK_ANSI_Keypad1:
                return 1;
            case kVK_ANSI_2:
            case kVK_ANSI_Keypad2:
                return 2;
            case kVK_ANSI_3:
            case kVK_ANSI_Keypad3:
                return 3;
            case kVK_ANSI_4:
            case kVK_ANSI_Keypad4:
                return 4;
            case kVK_ANSI_5:
            case kVK_ANSI_Keypad5:
                return 5;
            case kVK_ANSI_6:
            case kVK_ANSI_Keypad6:
                return 6;
            case kVK_ANSI_7:
            case kVK_ANSI_Keypad7:
                return 7;
            case kVK_ANSI_8:
            case kVK_ANSI_Keypad8:
                return 8;
            case kVK_ANSI_9:
            case kVK_ANSI_Keypad9:
                return 9;
        }
        return -1;
    } else {
        int digit = [[event charactersIgnoringModifiers] intValue];
        if (!digit) {
            digit = [[event characters] intValue];
        }
        return digit;
    }
}

- (BOOL)switchToWindowByNumber:(NSEvent *)event {
    const NSUInteger allModifiers =
        (NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagCommand | NSEventModifierFlagOption);
    const NSUInteger maskedValue = ([event it_modifierFlags] & allModifiers);
    const NSUInteger requirement = [iTermPreferences maskForModifierTag:[iTermPreferences intForKey:kPreferenceKeySwitchWindowModifier]];
    if (maskedValue == requirement) {
        // Command-Alt (or selected modifier) + number: Switch to window by number.
        int digit = [self digitKeyForEvent:event];
        if (digit >= 1 && digit <= 9) {
            PseudoTerminal* termWithNumber = [[iTermController sharedInstance] terminalWithNumber:(digit - 1)];
            RLog(@"Switching windows");
            if (termWithNumber) {
                if ([termWithNumber isHotKeyWindow] && [[termWithNumber window] alphaValue] < 1) {
                    iTermProfileHotKey *hotKey =
                        [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:termWithNumber];
                    [[iTermHotKeyController sharedInstance] showWindowForProfileHotKey:hotKey url:nil];
                } else {
                    [[termWithNumber window] makeKeyAndOrderFront:self];
                }
            }
            return YES;
        }
    }
    return NO;
}

// ⌥⇧⌘N: activate the Nth peer in the active session's workgroup
// peer group (1..8 by index, 9 always picks the last). Only fires
// when the active session belongs to a workgroup peer port; falls
// through silently for unrelated sessions so the same chord can be
// rebound elsewhere by users who aren't using workgroups.
//
// Uses keyCode directly because charactersIgnoringModifiers does
// NOT ignore Shift — ⌘⇧⌥2 reports "@" / "€" depending on layout,
// not "2" — so digitKeyForEvent: would miss the digit on every
// non-US-emulation layout.
- (BOOL)switchToWorkgroupPeerByNumber:(NSEvent *)event
                   inWindowController:(PseudoTerminal *)currentTerminal {
    const NSUInteger mask = NSEventModifierFlagShift | NSEventModifierFlagControl |
                            NSEventModifierFlagOption | NSEventModifierFlagCommand;
    const NSUInteger required = NSEventModifierFlagShift |
                                NSEventModifierFlagOption |
                                NSEventModifierFlagCommand;
    if (([event it_modifierFlags] & mask) != required) {
        return NO;
    }
    const NSInteger digit = [self digitForTopRowOrKeypadKeyCode:event.keyCode];
    if (digit < 1 || digit > 9) {
        return NO;
    }
    PTYSession *session = [currentTerminal currentSession];
    iTermWorkgroupInstance *instance = session.workgroupInstance;
    if (!instance) {
        return NO;
    }
    return [instance activatePeerByShortcutDigit:digit fromSession:session];
}

// Dispatch a custom workgroup peer-switch or toolbar (navigation /
// reload) shortcut for the focused session. Unlike the fixed
// ⌥⇧⌘<digit> chord handled by switchToWorkgroupPeerByNumber:, these
// bindings are user-configurable, so the workgroup instance does the
// matching: it scans the focused session's toolbar items and every
// peer's configured peerSwitchShortcut. Returns NO (letting normal
// dispatch continue) when the focused session isn't in a workgroup or
// nothing matched.
- (BOOL)handleWorkgroupToolbarShortcut:(NSEvent *)event
                    inWindowController:(PseudoTerminal *)currentTerminal {
    PTYSession *session = [currentTerminal currentSession];
    iTermWorkgroupInstance *instance = session.workgroupInstance;
    if (!instance) {
        return NO;
    }
    return [instance handleToolbarShortcutWithEvent:event focusedSession:session];
}

// Layout-independent 1..9 digit mapping for the number row and
// numeric keypad. Returns -1 for any other key. Used by the
// workgroup peer shortcut where Shift is held and characters-based
// detection would yield punctuation instead of digits.
- (NSInteger)digitForTopRowOrKeypadKeyCode:(unsigned short)keyCode {
    switch (keyCode) {
        case kVK_ANSI_1: case kVK_ANSI_Keypad1: return 1;
        case kVK_ANSI_2: case kVK_ANSI_Keypad2: return 2;
        case kVK_ANSI_3: case kVK_ANSI_Keypad3: return 3;
        case kVK_ANSI_4: case kVK_ANSI_Keypad4: return 4;
        case kVK_ANSI_5: case kVK_ANSI_Keypad5: return 5;
        case kVK_ANSI_6: case kVK_ANSI_Keypad6: return 6;
        case kVK_ANSI_7: case kVK_ANSI_Keypad7: return 7;
        case kVK_ANSI_8: case kVK_ANSI_Keypad8: return 8;
        case kVK_ANSI_9: case kVK_ANSI_Keypad9: return 9;
        default: return -1;
    }
}

- (BOOL)switchToPaneInWindowController:(PseudoTerminal *)currentTerminal byNumber:(NSEvent *)event {
    const int mask = NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand;
    if (([event it_modifierFlags] & mask) == [iTermPreferences maskForModifierTag:[iTermPreferences intForKey:kPreferenceKeySwitchPaneModifier]]) {
        const NSInteger digit = [self digitKeyForEvent:event];
        NSArray *orderedSessions = currentTerminal.currentTab.orderedSessions;
        __block BOOL ok = NO;
        [currentTerminal.currentTab unmaximizeTemporarilyAndActivate:^PTYSession *{
            int numSessions = [orderedSessions count];
            if (digit == 9 && numSessions > 0) {
                // Modifier+9: Switch to last split pane if there are fewer than 9.
                RLog(@"Switching to last split pane");
                ok = YES;
                return [orderedSessions lastObject];
            }
            if (digit >= 1 && digit <= numSessions) {
                // Modifier+number: Switch to split pane by number.
                RLog(@"Switching to split pane");
                ok = YES;
                return orderedSessions[digit - 1];
            }
            if (digit >= 1 && digit <= 9) {
                // Ignore Modifier+Number if there's no matching split pane. Issue 6624.
                ok = YES;
            }
            return nil;
        }];
        return ok;
    }
    return NO;
}

- (BOOL)switchToTabInWindowController:(PseudoTerminal *)windowController byNumber:(NSEvent *)event {
    const int mask = NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand;
    if (([event it_modifierFlags] & mask) == [iTermPreferences maskForModifierTag:[iTermPreferences intForKey:kPreferenceKeySwitchTabModifier]]) {
        int digit = [self digitKeyForEvent:event];
        // Numbered as the tab bar shows them, which differs from the window's
        // order while the bar is sorted.
        NSArray<PTYTab *> *tabs = [windowController tabsInShortcutOrder];
        if (digit == 9 && tabs.count > 0) {
            // Command (or selected modifier)+9: Switch to last tab if there are fewer than 9.
            RLog(@"Switching to last tab");
            [windowController.tabView selectTabViewItem:tabs.lastObject.tabViewItem];
            return YES;
        }
        if (digit >= 1 && digit <= (int)tabs.count) {
            // Command (or selected modifier)+number: Switch to tab by number.
            RLog(@"Switching tabs");
            [windowController.tabView selectTabViewItem:tabs[digit - 1].tabViewItem];
            return YES;
        }
        if (digit >= 1 && digit <= 9) {
            // Ignore Modifier+Number if there's no matching tab. Issue 6624.
            return YES;
        }
    }
    return NO;
}

- (BOOL)responderIsEditingText:(NSResponder *)responder {
    if ([responder isKindOfClass:[NSTextView class]]) {
        return YES;
    }
    if ([responder conformsToProtocol:@protocol(iTermEditableTextDetecting)]) {
        id<iTermEditableTextDetecting> detector = (id<iTermEditableTextDetecting>)responder;
        return detector.isEditingText;
    }
    return NO;
}

- (BOOL)remapEvent:(NSEvent *)event inResponder:(NSResponder *)responder currentSession:(PTYSession *)currentSession {
    BOOL okToRemap = YES;
    if ([self responderIsEditingText:responder]) {
        // Disable keymaps that send text
        if ([currentSession hasTextSendingKeyMappingForEvent:event]) {
            okToRemap = NO;
        }
        if ([self _eventUsesNavigationKeys:event]) {
            okToRemap = NO;
        }
    }

    if (okToRemap && [currentSession hasActionableKeyMappingForEvent:event]) {
        if ([currentSession sessionModeConsumesEvent:event]) {
            return NO;
        }
        // Remap key.
        RLog(@"Remapping to actionable event");
        [currentSession keyDown:event];
        return YES;
    }
    return NO;
}

- (BOOL)handleLeader:(NSEvent *)event {
    if (event.modifierFlags & (NSEventModifierFlags)iTermLeaderModifierFlag) {
        RLog(@"Leader flag unset");
        return NO;
    }
    if (_leader) {
        RLog(@"Re-send event with leader modifier flag set");
        NSEvent *modified = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                             location:event.locationInWindow
                                        modifierFlags:event.modifierFlags | (NSEventModifierFlags)iTermLeaderModifierFlag
                                            timestamp:event.timestamp
                                         windowNumber:event.windowNumber
                                              context:nil
                                           characters:event.characters
                          charactersIgnoringModifiers:event.charactersIgnoringModifiers
                                            isARepeat:event.isARepeat
                                              keyCode:event.keyCode];
        [self sendEvent:modified];
        RLog(@"Now disable leader");
        [self toggleLeader];
        return YES;
    }
    if ([[iTermKeyMappings leader] isEqual:[iTermKeystroke withEvent:event]]) {
        // Pressed the leader
        RLog(@"Leader pressed");
        iTermShortcutInputView *shortcutInputView = [self focusedShortcutInputView];
        if (!shortcutInputView || shortcutInputView.leaderAllowed) {
            RLog(@"Not in a shortcut input view. Toggle leader.");
            [self toggleLeader];
            return YES;
        }
    }
    return NO;
}

- (BOOL)dispatchHotkeyLocally:(NSEvent *)event {
    if (IsSecureEventInputEnabled() &&
        [[iTermHotKeyController sharedInstance] eventIsHotkey:event]) {
        // User pressed the hotkey while secure input is enabled so the event
        // tap won't get it. Do what the event tap would do in this case.
        RLog(@"Directing to hotkey handler");
        [[iTermHotKeyController sharedInstance] hotkeyPressed:event];
        return YES;
    }
    return NO;
}

- (BOOL)inputMethodHandlerTakesPrecedenceForResponder:(NSResponder *)responder {
    const BOOL inTextView = [responder isKindOfClass:[PTYTextView class]];
    return (inTextView && [(PTYTextView *)responder hasMarkedText]);
}

- (BOOL)handleKeypressInTerminalWindow:(NSEvent *)event {
    if ([[self keyWindow] isTerminalWindow]) {
        // Focus is in a terminal window.
        NSResponder *responder = [[self keyWindow] firstResponder];

        if ([self inputMethodHandlerTakesPrecedenceForResponder:responder]) {
            // Let the IM process it (I used to call interpretKeyEvents:
            // here but it caused bug 2882).
            RLog(@"Sending to input method handler");
            [super sendEvent:event];
            return YES;
        }

        PseudoTerminal* currentTerminal = [[iTermController sharedInstance] currentTerminal];
        if ([self switchToPaneInWindowController:currentTerminal byNumber:event]) {
            return YES;
        }
        if ([self switchToTabInWindowController:currentTerminal byNumber:event]) {
            return YES;
        }
        if ([self remapEvent:event inResponder:responder currentSession:[currentTerminal currentSession]]) {
            return YES;
        }
        // Workgroup peer shortcut runs AFTER user key mappings so a
        // user-configured ⌘⇧⌥<digit> action takes precedence over
        // peer activation.
        if ([self switchToWorkgroupPeerByNumber:event inWindowController:currentTerminal]) {
            return YES;
        }
        // Custom (user-configurable) workgroup peer-switch and toolbar
        // navigation/reload shortcuts. Dispatched centrally here — like
        // the digit shortcut above — so they fire no matter which view
        // in the terminal window is first responder: a button in an
        // overlay, the clippings table, a prompt text view, etc. The
        // alternative (a view's performKeyEquivalent:) only works when
        // that specific view is first responder, which is the bug this
        // replaces. Defers to global key mappings internally so
        // user-configured bindings still win.
        if ([self handleWorkgroupToolbarShortcut:event inWindowController:currentTerminal]) {
            return YES;
        }
        if ([[self sessionOfFirstResponder] handleKeyDownWithBuckyBits:event]) {
            return YES;
        }
    }

    return NO;
}

- (BOOL)handleShortcutWithoutTerminal:(NSEvent *)event {
    if ([[self keyWindow] isTerminalWindow] && [[[self keyWindow] firstResponder] it_isTerminalResponder]) {
        // Route to PTYTextView through normal channels.
        return NO;
    }
    // A special key binding action that works regardless of first responder.
    if ([PTYSession handleShortcutWithoutTerminal:event]) {
        RLog(@"handled by session");
        return YES;
    }
    return NO;
}

- (void)reportKeyDownToAPIClientsIfNeeded:(NSEvent *)event {
    if (![event it_eventGetsSpecialHandlingForAPINotifications]) {
        return;
    }
    if (![[self keyWindow] isTerminalWindow]) {
        return;
    }
    __kindof NSResponder *responder = [self.keyWindow firstResponder];
    if (![responder conformsToProtocol:@protocol(iTermSpecialHandlerForAPIKeyDownNotifications)]) {
        return;
    }
    id<iTermSpecialHandlerForAPIKeyDownNotifications> observer = responder;
    [observer handleSpecialKeyDown:event];
}


- (BOOL)handleFlagsChangedEvent:(NSEvent *)event {
    event.it_previousFlags = _previousFlags;
    event.it_functionModifierPreviouslyPressed = _functionPressed;
    _previousFlags = event.it_modifierFlags;
    if (event.keyCode == kVK_Function) {
        // The flag is bit 23. Without the comparison, a BOOL that is a signed char (as on Intel)
        // keeps only the low byte of the masked flags, which is always zero.
        _functionPressed = (event.modifierFlags & NSEventModifierFlagFunction) != 0;
        iTermFlagsChangedEventTap *flagsTap = [iTermFlagsChangedEventTap sharedInstanceCreatingIfNeeded:NO];
        BOOL eventTapHandlesFn = (flagsTap &&
                                  [flagsTap isEnabled] &&
                                  flagsTap.remappingDelegate == (id)[iTermModifierRemapper sharedInstance]);
        if (!eventTapHandlesFn) {
            // Only update physicalFnKeyDown here when the flagsChanged event tap is
            // not actively delegating to iTermModifierRemapper. When it is, it already
            // set physicalFnKeyDown from the original (pre-remapping) event. The event
            // arriving here may have been remapped by the event tap (Fn flag stripped),
            // so its flags no longer reflect the physical key state.
            [iTermModifierRemapper sharedInstance].physicalFnKeyDown = _functionPressed;
        }
    }
    event.it_functionModifierPressed = _functionPressed;

    if (_leader && !(event.modifierFlags & (NSEventModifierFlags)iTermLeaderModifierFlag)) {
        RLog(@"Flags changed while leader on. Rewrite event with leader flag and resend");
        NSEvent *flagChangedPlusHelp = [NSEvent keyEventWithType:NSEventTypeFlagsChanged
                                                        location:event.locationInWindow
                                                   modifierFlags:event.modifierFlags | (NSEventModifierFlags)iTermLeaderModifierFlag
                                                       timestamp:event.timestamp
                                                    windowNumber:event.windowNumber
                                                         context:nil
                                                      characters:@""
                                     charactersIgnoringModifiers:@""
                                                       isARepeat:NO
                                                         keyCode:event.keyCode];
        [self sendEvent:flagChangedPlusHelp];
        return YES;
    }
    if ([self routeEventToShortcutInputView:event]) {
        [[iTermFlagsChangedEventTap sharedInstanceCreatingIfNeeded:NO] resetCount];
        return YES;
    }
    RLog(@"Posting flags-changed notification for event %@", event);
    [[iTermFlagsChangedNotification notificationWithEvent:event] post];

    if ([[self sessionOfFirstResponder] handleFlagsChangedWithBuckyBits:event]) {
        return YES;
    }

    return NO;
}

- (PTYSession *)sessionOfFirstResponder {
    NSResponder *firstResponder = [self.keyWindow firstResponder];
    PTYTextView *textView = [PTYTextView castFrom:firstResponder];
    if (textView) {
        return [[[iTermController sharedInstance] currentTerminal] currentSession];
    }
    return nil;
}

- (BOOL)handleKeyDownEvent:(NSEvent *)event {
    RLog(@"Received KeyDown event: %@. Key window is %@. First responder is %@", RLogRedact(event, event.it_redactedDescription), [self keyWindow], [[self keyWindow] firstResponder]);
    if ((event.modifierFlags & (NSEventModifierFlags)iTermLeaderModifierFlag)) {
        RLog(@"Leader flag set");
    }
    if (event.isARepeat) {
        _lastRepeatTime = [NSDate it_timeSinceBoot];
    }
    if ([self handleLeader:event]) {
        return YES;
    }

    if ([self dispatchHotkeyLocally:event]) {
        return YES;
    }

    if ([self routeEventToShortcutInputView:event]) {
        return YES;
    }

    if ([self switchToWindowByNumber:event]) {
        return YES;
    }

    if ([self handleKeypressInTerminalWindow:event]) {
        return YES;
    }

    if ([self handleShortcutWithoutTerminal:event]) {
        return YES;
    }

    // Reaching here means no key binding (profile or global) claimed ⌘⇧T. When
    // nothing can be restored the Undo Close menu item is disabled and its key
    // equivalent won't fire either, so detect the keystroke here to still show
    // the one-time notice about the shortcut change. Placed after the binding
    // handlers so an existing ⌘⇧T binding is always respected.
    if ([iTermUndoCloseShortcutChangeWarning maybeHandleKeyDownWhenUndoCloseDisabled:event]) {
        return YES;
    }

    // No binding (profile or global) claimed this keyDown. This is the single point
    // per event, so the physical-key-binding offer is decided and presented exactly
    // once. Pass the session receiving the keystroke (for an in-session banner) or nil
    // (for a modal) using the same terminal-responder test as handleShortcutWithoutTerminal:.
    [self maybeSuggestPhysicalKeyBindingsForUnclaimedKeyDown:event];

    [self reportKeyDownToAPIClientsIfNeeded:event];

    return NO;
}

- (void)maybeSuggestPhysicalKeyBindingsForUnclaimedKeyDown:(NSEvent *)event {
    NSWindow *keyWindow = [self keyWindow];
    PTYSession *session = nil;
    if ([keyWindow isTerminalWindow] && [[keyWindow firstResponder] it_isTerminalResponder]) {
        session = [self sessionOfFirstResponder] ?: [[[iTermController sharedInstance] currentTerminal] currentSession];
    }
    [PTYSession maybeSuggestPhysicalKeyBindingsForKeyDownEvent:event inSession:session];
}

- (void)handleScrollWheelEvent:(NSEvent *)event {
    NSPoint point = event.locationInWindow;
    if (event.window) {
        point = [event.window convertPointToScreen:point];
    }
    NSView *current = [NSView viewAtScreenCoordinate:point];
    if (current.window != event.window) {
        return;
    }
    while (current) {
        if ([current respondsToSelector:@selector(it_wantsScrollWheelMomentumEvents)] &&
            [current it_wantsScrollWheelMomentumEvents]) {
            RLog(@"Deliver scroll event %@ to %@", event, current);
            [current it_scrollWheelMomentum:event];
            return;
        }
        current = current.superview;
    }
}

- (NSEventModifierFlags)it_modifierFlags {
    NSEvent *event = self.currentEvent;
#if DEBUG
    if (iTermKeyEventReplayer.isReplaying) {
        // I don't trust NSEvent.currentEvent for replay. This is an almost-never-taken code path
        // that's used when testing the key mapper.
        return _it_modifierFlags;
    }
#endif
    if (!event) {
        return 0;
    }
    // This method is meant to be a replacement for NSEvent.currentEvent.modifierFlags.
    // Amazingly, the event it reports is not affected by my own event tap! You can verify this by
    // adding logging to iTermEventTapCallback(). Therefore, we always perform remapping here,
    // not only when secure keyboard entry is on.
    return [self eventByRemappingEvent:event].it_modifierFlags;
}

// override to catch key press events very early on
- (void)sendEvent:(NSEvent *)event {
    switch (event.type) {
        case NSEventTypeFlagsChanged: {
            RLog(@"begin flags-changed");
#if DEBUG
            [iTermKeyEventRecorder.instance record:event];
#endif
            if (_leader) {
                [self makeCursorSparkles];
            }
#if DEBUG
            const NSEventModifierFlags originalFlags = event.modifierFlags;
#endif
            event = [self eventByRemappingForSecureInput:event];
            if (!event) {
#if DEBUG
                _it_modifierFlags = originalFlags;
#endif
                RLog(@"Disard event");
                return;
            }
#if DEBUG
            _it_modifierFlags = event.modifierFlags;
#endif
            if ([self handleFlagsChangedEvent:event]) {
                return;
            }
            break;
        }
        case NSEventTypeKeyDown:
            RLog(@"begin key-down");
#if DEBUG
            [iTermKeyEventRecorder.instance record:event];
#endif
            event.it_functionModifierPressed = _functionPressed;
            event = [self eventByRemappingForSecureInput:event];
            if (!event) {
                RLog(@"Disard event");
                return;
            }
            if ([self handleKeyDownEvent:event]) {
                return;
            }
#if DEBUG
            _it_modifierFlags = event.it_modifierFlags;
#endif
            RLog(@"NSKeyDown event taking the regular path");
            break;
        case NSEventTypeKeyUp:
            RLog(@"begin key-up");
#if DEBUG
            [iTermKeyEventRecorder.instance record:event];
#endif
            RLog(@"Key up: %@", RLogRedact(event, event.it_redactedDescription));
            event.it_functionModifierPressed = _functionPressed;
            event = [self eventByRemappingForSecureInput:event];
            if (_leader) {
                [self makeCursorSparkles];
            }
#if DEBUG
            _it_modifierFlags = event.it_modifierFlags;
#endif
            if ([[self sessionOfFirstResponder] handleKeyUpWithBuckyBits:event]) {
                return;
            }
            break;
        case NSEventTypeScrollWheel:
            RLog(@"begin scroll-wheel");
            event = [self eventByRemappingEvent:event];
            event.it_functionModifierPressed = _functionPressed;
            if (event.momentumPhase == NSEventPhaseChanged ||
                event.momentumPhase == NSEventPhaseEnded) {
                [self handleScrollWheelEvent:event];
            }
            break;
        case NSEventTypeMouseMoved:
        case NSEventTypeMouseExited:
        case NSEventTypeMouseEntered:
        case NSEventTypeLeftMouseUp:
        case NSEventTypeLeftMouseDown:
        case NSEventTypeLeftMouseDragged:
        case NSEventTypeRightMouseUp:
        case NSEventTypeRightMouseDown:
        case NSEventTypeRightMouseDragged:
        case NSEventTypeOtherMouseUp:
        case NSEventTypeOtherMouseDown:
        case NSEventTypeOtherMouseDragged:
            DLog(@"begin mouse event");
            event = [self eventByRemappingEvent:event];
            event.it_functionModifierPressed = _functionPressed;
            break;
        default:
            break;
    }

    [super sendEvent:event];
}

- (iTermApplicationDelegate *)delegate {
    return (iTermApplicationDelegate *)[super delegate];
}

- (NSEvent *)currentEvent {
    if (_fakeCurrentEvent) {
        return _fakeCurrentEvent;
    } else {
        return [super currentEvent];
    }
}

- (NSArray<iTermScriptingWindow *> *)orderedScriptingWindows {
    return [self.orderedWindows mapWithBlock:^id(NSWindow *window) {
        if ([window conformsToProtocol:@protocol(PTYWindow)]) {
            return [iTermScriptingWindow scriptingWindowWithWindow:window];
        } else {
            return nil;
        }
    }];
}

- (void)setIsUIElement:(BOOL)uiElement {
    if (uiElement == _isUIElement) {
        return;
    }
    _isUIElement = uiElement;

    ProcessSerialNumber psn = { 0, kCurrentProcess };
    TransformProcessType(&psn,
                         uiElement ? kProcessTransformToUIElementApplication :
                                     kProcessTransformToForegroundApplication);
    if (uiElement) {
        // Gotta wait for a spin of the runloop or else it doesn't activate. That's bad news
        // when toggling the preference because all the windows disappear.
        dispatch_async(dispatch_get_main_queue(), ^{
            RLog(@"uiElement=%@", @(uiElement));
            [[NSApplication sharedApplication] activateIgnoringOtherApps:YES];
        });
    }
    [[iTermAIMenuBarStatusController sharedInstance] refresh];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermApplicationIsUIElementDidChange
                                                        object:self];
}

- (NSArray<NSWindow *> *)orderedWindowsPlusVisibleHotkeyPanels {
    NSArray<NSWindow *> *panels = [[iTermHotKeyController sharedInstance] visibleFloatingHotkeyWindows] ?: @[];
    return [panels arrayByAddingObjectsFromArray:[self orderedWindows]];
}

- (NSArray<NSWindow *> *)orderedWindowsPlusAllHotkeyPanels {
    NSArray<NSWindow *> *panels = [[iTermHotKeyController sharedInstance] allFloatingHotkeyWindows] ?: @[];
    return [panels arrayByAddingObjectsFromArray:[self orderedWindows]];
}

- (void)activateIgnoringOtherApps:(BOOL)flag {
    RLog(@"activateIgnoringOtherApps flag=%@", @(flag));
    if (iTermTestHostActivation.suppressed) {
        return;
    }
    [super activateIgnoringOtherApps:flag];
}

- (void)activate {
    RLog(@"activate");
    if (iTermTestHostActivation.suppressed) {
        return;
    }
    [super activate];
}

- (void)activateAppWithCompletion:(void (^)(void))completion {
    RLog(@"Activate with completion...");
    if ([self isActive]) {
        RLog(@"Application already active. Run completion block synchronously");
        completion();
        return;
    }
    if (iTermTestHostActivation.suppressed) {
        // Run it the way it runs after a real activation: on a later spin, not before returning.
        RLog(@"Test host does not activate. Run completion block asynchronously");
        dispatch_async(dispatch_get_main_queue(), ^{
            completion();
        });
        return;
    }
    RLog(@"activateAppWithCompletion");
    _activated = NO;
    _activationStartTime = [NSDate it_timeSinceBoot];

    // `finish` runs the completion block exactly once, whether activation succeeds (the
    // notification fires) or we eventually give up (see activateWithRetry:). Without the
    // give-up path running it, an activation that never completes (for example while the
    // screen is locked and loginwindow owns focus) would leak the completion block. For
    // hotkey windows that left _rollingIn stuck at YES and the window ordered front but
    // stuck at alpha 0, permanently breaking the hotkey. See issue 12879.
    __block BOOL done = NO;
    __block id observer = nil;
    void (^finish)(void) = ^{
        if (done) {
            return;
        }
        done = YES;
        if (observer) {
            [[NSNotificationCenter defaultCenter] removeObserver:observer];
            observer = nil;
        }
        completion();
    };

    __weak __typeof(self) weakSelf = self;
    observer = [[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationDidBecomeActiveNotification
                                                                 object:nil
                                                                  queue:NULL
                                                             usingBlock:^(NSNotification * _Nonnull note) {
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        strongSelf->_activated = YES;
        RLog(@"Application did become active. Invoke completion block");
        finish();
    }];

    // On macOS 14 we have to wait a spin or it doesn't work on modifier double-tap although
    // it still works for a carbon hotkey (issue 11129).
    // I have no freaking idea why. Smells like an OS bug to me. If anyone every investigates
    // this further, [self activateIgnoringOtherApps:YES] and [NSApp activate] *also* fail when
    // a carbon hotkey is pressed. I considered filing a radar but I think wishing on a star
    // would be a better use of my time so I'll do that instead.
    RLog(@"activateAppWithCompletion doing dispatch_async");
    [self performSelector:@selector(activateWithRetry:) withObject:[finish copy] afterDelay:0];
}

- (void)activateWithRetry:(void (^)(void))finish {
    if (_activated) {
        RLog(@"Already activated");
        return;
    }
    RLog(@"Call activateWithOptions:.ignoringOtherApps");
    [[NSRunningApplication currentApplication] it_activateWithOptions:NSApplicationActivateIgnoringOtherApps];
    const NSTimeInterval elapsed = [NSDate it_timeSinceBoot] - _activationStartTime;
    if (elapsed < 2.0) {
        RLog(@"rescheduling with interval 0");
        [self performSelector:@selector(activateWithRetry:) withObject:finish afterDelay:0];
    } else if (elapsed < 6.0) {
        RLog(@"rescheduling with interval 0.2");
        [self performSelector:@selector(activateWithRetry:) withObject:finish afterDelay:0.2];
    } else {
        RLog(@"giving up; running completion anyway so callers don't get stuck");
        finish();
    }
}

- (BOOL)it_characterPanelIsOpen {
    return _it_characterPanelShouldOpenSoon || _it_characterPanelIsOpen;
}

- (BOOL)it_accentMenuOpen {
    for (NSWindow *window in self.windows) {
        // This works on macOS 15. Who knows about other versions. I wish there were an API.
        if (window.level == kCGDockWindowLevel &&
            [NSStringFromClass(window.class) isEqualToString:@"NSPanel.ViewBridge.rendezvous"] &&
            window.alphaValue == 1) {
            RLog(@"%@ loks like a character accent menu to me", window);
            return YES;
        }
    }
    return NO;
}

- (void)updateWindows {
    [super updateWindows];
    if (![self shouldCheckForAccentWindowVisibilityChange]) {
        return;
    }
    const BOOL accentMenuOpen = [self it_accentMenuOpen];
    RLog(@"accent menu open=%@, previous value is %@", @(accentMenuOpen), @(_characterAccentWindowWasOpen));
    if (_characterAccentWindowWasOpen != accentMenuOpen) {
        RLog(@"post");
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermApplicationCharacterAccentMenuVisibilityDidChange
                                                            object:nil];
        _characterAccentWindowWasOpen = accentMenuOpen;
    }
}

- (BOOL)shouldCheckForAccentWindowVisibilityChange {
    if (_characterAccentWindowWasOpen) {
        return YES;
    }
    if (_lastRepeatTime > 0) {
        const NSTimeInterval delta = [NSDate it_timeSinceBoot] - _lastRepeatTime;
        RLog(@"_lastRepeatTime=%@, timesinceboot=%@, delta=%@", @(_lastRepeatTime), @([NSDate it_timeSinceBoot]), @(delta));
        if (delta < 5.0) {
            RLog(@"Repeat was recent");
            return YES;
        }
        _lastRepeatTime = 0;
    }
    return NO;
}

- (void)orderFrontCharacterPalette:(id)sender {
    _it_characterPanelShouldOpenSoon = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermApplicationCharacterPaletteWillOpen
                                                        object:nil];
    [super orderFrontCharacterPalette:sender];
    const NSTimeInterval deadlineToOpen = ([NSDate timeIntervalSinceReferenceDate] +
                                           [iTermAdvancedSettingsModel timeToWaitForEmojiPanel]);
    [iTermWindowHacks pollForCharacterPanelToOpenOrCloseWithCompletion:^BOOL(BOOL open) {
        if (open && self->_it_characterPanelShouldOpenSoon) {
            self->_it_characterPanelShouldOpenSoon = NO;
            self->_it_characterPanelIsOpen = YES;
        } else if (!open && self.it_characterPanelIsOpen) {
            self->_it_characterPanelShouldOpenSoon = NO;
            self->_it_characterPanelIsOpen = NO;
            [[NSNotificationCenter defaultCenter] postNotificationName:iTermApplicationCharacterPaletteDidClose
                                                                object:nil];
        }
        return open || ([NSDate timeIntervalSinceReferenceDate] < deadlineToOpen);  // keep running while open
    }];
}

- (void)it_makeWindowKey:(NSWindow *)window {
    NSWindow *saved = self.it_windowBecomingKey;
    self.it_windowBecomingKey = window;
    [window makeKeyAndOrderFront:nil];
    self.it_windowBecomingKey = saved;
}

- (void)toggleLeader {
    if (_leader) {
        RLog(@"leader up");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.01 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[NSCursor arrowCursor] set];
        });
        NSEvent *event = [self currentEvent];
        NSEvent *flagUp = [NSEvent keyEventWithType:NSEventTypeFlagsChanged
                                           location:event.locationInWindow
                                      modifierFlags:event.modifierFlags & ~(NSEventModifierFlags)iTermLeaderModifierFlag
                                          timestamp:event.timestamp
                                       windowNumber:event.windowNumber
                                            context:nil
                                         characters:@""
                        charactersIgnoringModifiers:@""
                                          isARepeat:NO
                                            keyCode:kVK_Help];
        [self sendEvent:flagUp];
    } else {
        RLog(@"leader down");
        [self makeCursorSparkles];
        NSEvent *event = [self currentEvent];
        NSEvent *flagDown = [NSEvent keyEventWithType:NSEventTypeFlagsChanged
                                             location:event.locationInWindow
                                        modifierFlags:event.modifierFlags | (NSEventModifierFlags)iTermLeaderModifierFlag
                                            timestamp:event.timestamp
                                         windowNumber:event.windowNumber
                                              context:nil
                                           characters:@""
                          charactersIgnoringModifiers:@""
                                            isARepeat:NO
                                              keyCode:kVK_Help];
        [self sendEvent:flagDown];
    }
    _leader = !_leader;
}

- (void)makeCursorSparkles {
    static NSCursor *sparkles;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSImage *image = [NSImage imageWithSystemSymbolName:SFSymbolGetString(SFSymbolSparkles)
                                   accessibilityDescription:NSLocalizedStringWithDefaultValue(@"iTermApplication.LeaderPending", nil, [NSBundle mainBundle], @"Leader pending", @"Accessibility description for the leader-pending sparkles cursor")];
        NSImage *black = [image it_imageWithTintColor:[NSColor blackColor]];
        NSImage *white = [image it_imageWithTintColor:[NSColor whiteColor]];
        NSSize size = image.size;
        size.width *= 1.25;
        size.height *= 1.25;
        NSImage *composite = [NSImage imageOfSize:NSMakeSize(size.width + 1, size.height + 1)
                                        drawBlock:^{
            for (int dx = 0; dx <= 2; dx++) {
                for (int dy = 0; dy <= 2; dy++){
                    if (dx == 1 && dy == 1) {
                        continue;
                    }
                    [white drawInRect:NSMakeRect(dx / 2,
                                                 dy / 2,
                                                 size.width,
                                                 size.height)
                             fromRect:NSZeroRect
                            operation:NSCompositingOperationSourceOver
                             fraction:1];
                }
            }
            [black drawInRect:NSMakeRect(1.0 / 2,
                                         1.0 / 2,
                                         size.width,
                                         size.height)
                     fromRect:NSZeroRect
                    operation:NSCompositingOperationSourceOver
                     fraction:1];
        }];
        sparkles = [[NSCursor alloc] initWithImage:composite hotSpot:NSMakePoint(size.width / 2.0, size.height / 2.0)];
    });
    dispatch_async(dispatch_get_main_queue(), ^{
        [sparkles set];
    });
}

- (void)reportException:(NSException *)exception {
    iTermLogExceptionForCrash(exception, "reportException");
    [super reportException:exception];
}

// If you try to open a modal while a hotkey window is animating out, the app locks up
// because the runloop is waiting for you to interact with a modal that cannot be interacted with.
// Prevent this by canceling the roll-out.
- (NSModalResponse)runModalForWindow:(NSWindow *)window {
    PseudoTerminal *pseudoterminal = [PseudoTerminal castFrom:[window.sheetParent delegate]];
    RLog(@"pseudoterminal is %@", pseudoterminal);
    if (pseudoterminal) {
        iTermProfileHotKey *hotkey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:pseudoterminal];
        RLog(@"hotkey is %@", hotkey);
        if ([hotkey rollOutCancelable]) {
            RLog(@"cancel roll out");
            [hotkey cancelRollOut];
        } else if (window.alphaValue < 1) {
            RLog(@"show hotkey window");
            [hotkey showHotKeyWindow];
        }
    }

    return [super runModalForWindow:window];
}

- (void)updateAppearance {
    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    switch (preferredStyle) {
        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_MINIMAL:
        case TAB_STYLE_COMPACT:
            self.appearance = nil;
            return;

        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
            self.appearance = [NSAppearance it_appearanceForCurrentTheme];
            return;
    }
}

- (BOOL)it_functionPressed {
    return _functionPressed;
}

@end

