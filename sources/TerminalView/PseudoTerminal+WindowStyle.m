//
//  PseudoTerminal+WindowStyle.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/21/20.
//

#import "PseudoTerminal+WindowStyle.h"
#import "PseudoTerminal+TouchBar.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermApplicationDelegate.h"
#import "iTermMenuBarObserver.h"
#import "iTermPreferences.h"
#import "iTermRootTerminalView.h"
#import "iTermTabBarControlView.h"
#import "iTermWindowShortcutLabelTitlebarAccessoryViewController.h"
#import "NSDate+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSScreen+iTerm.h"
#import "NSWindow+iTerm.h"
#import "SessionView.h"
#import "PTYTab.h"
#import "PseudoTerminal+Private.h"

@implementation PseudoTerminal (WindowStyle)

#pragma mark - Window Type

iTermWindowType iTermWindowTypeNormalized(iTermWindowType windowType) {
    switch (iTermThemedWindowType(windowType)) {
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            return windowType;

        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
            return WINDOW_TYPE_NORMAL;

        case WINDOW_TYPE_COMPACT_MAXIMIZED:
            return WINDOW_TYPE_MAXIMIZED;

        case WINDOW_TYPE_COMPACT_CENTERED:
            return WINDOW_TYPE_CENTERED;

        case WINDOW_TYPE_LION_FULL_SCREEN:
            return WINDOW_TYPE_TRADITIONAL_FULL_SCREEN;
    }
}

+ (BOOL)windowTypeHasFullSizeContentView:(iTermWindowType)windowType {
    switch (iTermThemedWindowType(windowType)) {
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            return YES;

        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return NO;

        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_CENTERED:
            return YES;

        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_NORMAL:
            return NO;
    }
}

+ (BOOL)windowType:(iTermWindowType)windowType shouldBeCompactWithSavedWindowType:(iTermWindowType)savedWindowType {
    switch (iTermThemedWindowType(windowType)) {
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            return YES;

        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_ACCESSORY:
            return NO;
            break;

        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_CENTERED:
            return YES;
            break;

        case WINDOW_TYPE_LION_FULL_SCREEN:
            return iTermWindowTypeIsCompact(iTermThemedWindowType(savedWindowType));
    }
    return NO;
}

- (void)updateTitlebarSeparatorStyle {
    // .none is harmful outside full screen mode because it causes the titlebar to be the wrong color.
    // In order to avoid having the separator in non-fullscreen windows, we use a series of disgusting hacks.
    // See commit 883a3faac0392dbea9464e5255212c96b9f1470c.
    // .none is absolutely necessary in full screen mode to avoid a flashing white line.
    // See commit 0257ba8f8398240c813c35aa72fe2f652cb11b1e.
    if ([self lionFullScreen] && !exitingLionFullscreen_) {
        self.window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    } else {
        self.window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleAutomatic;
    }
}

- (NSWindow *)setWindowWithWindowType:(iTermWindowType)windowType
                      savedWindowType:(iTermWindowType)savedWindowType
               windowTypeForStyleMask:(iTermWindowType)windowTypeForStyleMask
                     hotkeyWindowType:(iTermHotkeyWindowType)hotkeyWindowType
                         initialFrame:(NSRect)initialFrame {
    // For reasons that defy comprehension, you have to do this when switching to full-size content
    // view style mask. Otherwise, you are left with an unusable title bar.
    if (self.window.styleMask & NSWindowStyleMaskTitled) {
        DLog(@"Remove title bar accessory view controllers to appease appkit");
        [self returnTabBarToContentView];
        [_titlebarAccessoryNanny removeAll];
        [_titlebarAccessoryNanny updateIfNeeded];
    }

    const BOOL panel = (hotkeyWindowType == iTermHotkeyWindowTypeFloatingPanel) || (windowType == WINDOW_TYPE_ACCESSORY);
    const BOOL compact = [PseudoTerminal windowType:windowType shouldBeCompactWithSavedWindowType:savedWindowType];
    Class windowClass;
    if (panel) {
        if (compact) {
            windowClass = [iTermCompactPanel class];
        } else {
            windowClass = [iTermPanel class];
        }
    } else {
        if (compact) {
            windowClass = [iTermCompactWindow class];
        } else {
            windowClass = [iTermWindow class];
        }
    }
    NSWindowStyleMask styleMask = [PseudoTerminal styleMaskForWindowType:windowTypeForStyleMask
                                                         savedWindowType:savedWindowType
                                                        hotkeyWindowType:hotkeyWindowType];
    const BOOL defer = (hotkeyWindowType != iTermHotkeyWindowTypeNone);
    NSWindow<PTYWindow> *myWindow = [[windowClass alloc] initWithContentRect:initialFrame
                                                                   styleMask:styleMask
                                                                     backing:NSBackingStoreBuffered
                                                                       defer:defer];
    myWindow.collectionBehavior = [self desiredWindowCollectionBehavior];
    if (@available(macOS 26, *)) {
        // macOS 26 forces me to use the .titled window style and set
        // titleVisibility to .hidden. If I don't use .titled then the window
        // gets ugly square corners.
        myWindow.titleVisibility = [PseudoTerminal shouldHideWindowTitleForWindowType:windowType] ? NSWindowTitleHidden : NSWindowTitleVisible;
    }
    if (windowType != WINDOW_TYPE_LION_FULL_SCREEN) {
        // For some reason, you don't always get the frame you requested. I saw
        // this on OS 10.10 when creating normal windows on a 2-screen display. The
        // frames were within the visible frame of screen #2.
        // However, setting the frame at this point while restoring a Lion fullscreen window causes
        // it to appear with a title bar. TODO: Test if lion fullscreen windows restore on the right
        // monitor.
        [myWindow setFrame:initialFrame display:NO];
    }
    myWindow.movable = [self.class windowTypeIsMovable:windowType];

    [self updateForTransparency:(NSWindow<PTYWindow> *)myWindow];
    [self updateTitlebarSeparatorStyle];
    NSWindow *oldWindow = self.window;
    [self setWindow:myWindow];
    if (oldWindow != self.window) {
        [oldWindow orderOut:nil];
        [oldWindow close];
    }

    [self updateVariables];
    return myWindow;
}

+ (BOOL)windowTypeIsMovable:(iTermWindowType)windowType {
    switch (windowType) {
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
            return YES;

        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
            return NO;
    }
}

- (BOOL)windowTypeIsFullScreen:(iTermWindowType)windowType {
    switch (windowType) {
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
            return NO;
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
            return YES;
    }
}

- (BOOL)windowTypeHasTitleBar:(iTermWindowType)newWindowType {
    switch (self.windowType) {
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
            return YES;

        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
            return NO;
    }
}

- (BOOL)changeToWindowType:(iTermWindowType)newWindowType {
    RLog(@"%@ %@", self, @(newWindowType));
    if (newWindowType == self.windowType) {
        DLog(@"Already that type");
        return NO;
    }
    // The general categories of window are:
    // Full screen
    // Edge-attached
    // Normal
    // No title bar
    if (![self windowTypeIsFullScreen:newWindowType] && [self windowTypeIsFullScreen:self.windowType]) {
        DLog(@"Exit full screen mode.");
        [self toggleFullScreenMode:nil completion:^(BOOL ok) {
            if (!ok) {
                DLog(@"Not ok");
                return;
            }
            DLog(@"Recursing");
            [self changeToWindowType:newWindowType];
        }];
        return YES;
    }

    // Because this is not a transition out of full screen, we must update the saved window type
    // before calculating the style mask. That is because the style mask calculation decides
    // whether there is a full screen content view based on the *saved* window type, since it wants
    // to preserve the value when entering full screen.
    _savedWindowType = newWindowType;

    switch (newWindowType) {
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
            DLog(@"edge-attached");
            if ([self windowTypeHasTitleBar:self.windowType]) {
                DLog(@"Window type has title bar");
                [self updateWindowForWindowType:newWindowType];
                _percentage.width = -1;
                _percentage.height = -1;
                if (newWindowType == WINDOW_TYPE_TOP_PERCENTAGE ||
                    newWindowType == WINDOW_TYPE_BOTTOM_PERCENTAGE) {
                    _percentage.width = 100;
                } else if (newWindowType == WINDOW_TYPE_LEFT_PERCENTAGE ||
                           newWindowType == WINDOW_TYPE_RIGHT_PERCENTAGE) {
                    _percentage.height = 100;
                }
                self.windowType = newWindowType;
                [self updateTabColors];
                [self.contentView didChangeCompactness];
                [self.contentView layoutSubviews];
            } else {
                self.windowType = newWindowType;
                self.window.movable = [self.class windowTypeIsMovable:newWindowType];
            }
            [self canonicalizeWindowFrame];
            return YES;

        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_NORMAL:
            DLog(@"normalish");
            if (![self windowTypeHasTitleBar:self.windowType]) {
                DLog(@"Window type has title bar");
                [self updateWindowForWindowType:newWindowType];
                self.windowType = newWindowType;
                [self updateTabColors];
                [self.contentView didChangeCompactness];
                [self.contentView layoutSubviews];
                [self canonicalizeWindowFrame];
            } else {
                self.windowType = newWindowType;
                self.window.movable = [self.class windowTypeIsMovable:newWindowType];
            }
            [self canonicalizeWindowFrame];
            break;

        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
            DLog(@"full screen");
            if (self.anyFullScreen) {
                DLog(@"Already full screen");
                return YES;
            }
            [self toggleFullScreenMode:nil];
            return YES;

        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            DLog(@"No title bar");
            if ([self windowTypeHasTitleBar:self.windowType]) {
                DLog(@"Window type has title bar");
                [self updateWindowForWindowType:newWindowType];
                self.windowType = newWindowType;
                [self updateTabColors];
                [self.contentView didChangeCompactness];
                [self.contentView layoutSubviews];
            } else {
                // The old type was already chromeless, so there is no window to
                // rebuild, but the type must still be recorded. Formerly it was
                // not, which meant that switching between two chromeless types
                // (an edge-attached one to No Title Bar, or either centered
                // variant to the other) left windowType stale.
                self.windowType = newWindowType;
                self.window.movable = [self.class windowTypeIsMovable:newWindowType];
            }
            // WINDOW_TYPE_CENTERED_NO_TITLE_BAR has a canonical frame and must
            // be re-centered after the switch. This leaves the frame alone for
            // WINDOW_TYPE_NO_TITLE_BAR, which does not.
            [self canonicalizeWindowFrame];
            return YES;
    }
    return YES;
}

- (BOOL)replaceWindowWithWindowOfType:(iTermWindowType)newWindowType {
    if (_willClose) {
        return NO;
    }
    iTermWindowType effectiveWindowType;
    if (_windowType == WINDOW_TYPE_LION_FULL_SCREEN) {
        effectiveWindowType = _savedWindowType;
    } else {
        effectiveWindowType = _windowType;
    }
    if (newWindowType == effectiveWindowType) {
        return NO;
    }
    NSWindow *oldWindow = self.window;
    oldWindow.delegate = nil;
    iTermRootTerminalView *originalCntentView NS_VALID_UNTIL_END_OF_SCOPE = self.contentView;
    [self setWindowWithWindowType:newWindowType
                  savedWindowType:self.savedWindowType
           windowTypeForStyleMask:newWindowType
                 hotkeyWindowType:self.hotkeyWindowType
                     initialFrame:[self traditionalFullScreenFrameForScreen:self.window.screen]];
    [self.window.ptyWindow setLayoutDone];
    iTermRootTerminalView *contentView = self.contentView;
    [contentView removeFromSuperview];
    self.window.contentView = contentView;
    self.window.opaque = NO;
    self.window.delegate = self;
    self.isReplacingWindow = YES;
    [oldWindow close];
    self.isReplacingWindow = NO;
    return YES;
}

- (iTermWindowType)windowTypeImpl {
    return iTermThemedWindowType(_windowType);
}

- (iTermWindowType)savedWindowType {
    return iTermThemedWindowType(_savedWindowType);
}

- (void)setWindowType:(iTermWindowType)windowType {
    _windowType = iTermThemedWindowType(windowType);
    _shortcutAccessoryViewController.titlebarStyle = [iTermWindowShortcutLabelTitlebarAccessoryViewController titlebarStyleForWindowType:_windowType];
    // Keep the window.style variable in sync. A style change doesn't always change the frame, which
    // is the other thing that updates it.
    [self updateVariables];
}

- (void)updateWindowType {
    if (self.windowType == _windowType) {
        return;
    }
    // -updateWindowForWindowType: assigns a new contentView which causes
    // -viewDidChangeEffectiveAppearance to be called, which eventually calls back into this method.
    // Then cocoa 💩s when you try to change the content view from within setContentView:.
    if (_updatingWindowType) {
        return;
    }
    assert(_windowType == WINDOW_TYPE_NORMAL ||
           _windowType == WINDOW_TYPE_COMPACT ||
           _windowType == WINDOW_TYPE_MAXIMIZED ||
           _windowType == WINDOW_TYPE_COMPACT_MAXIMIZED ||
           _windowType == WINDOW_TYPE_CENTERED ||
           _windowType == WINDOW_TYPE_COMPACT_CENTERED);
    assert(self.windowType == WINDOW_TYPE_NORMAL ||
           self.windowType == WINDOW_TYPE_COMPACT ||
           self.windowType == WINDOW_TYPE_MAXIMIZED ||
           self.windowType == WINDOW_TYPE_COMPACT_MAXIMIZED ||
           self.windowType == WINDOW_TYPE_CENTERED ||
           self.windowType == WINDOW_TYPE_COMPACT_CENTERED);

    _updatingWindowType = YES;
    [self updateWindowForWindowType:self.windowType];
    _updatingWindowType = NO;

    _windowType = self.windowType;
    [self updateVariables];
}

// The view in the content view that has keyboard focus, or nil. For a text field being edited
// this is the field, not the window's shared field editor, which does not move with it.
- (NSView *)focusedViewInContentView {
    NSResponder *responder = self.window.firstResponder;
    NSTextView *textView = [NSTextView castFrom:responder];
    if (textView.isFieldEditor) {
        responder = [NSView castFrom:textView.delegate];
    }
    NSView *view = [NSView castFrom:responder];
    if (view && [view isDescendantOf:self.contentView]) {
        return view;
    }
    return nil;
}

// Puts back the caret and selection that a text field's field editor had before it moved to a new
// window. Ranges that no longer fit the text are dropped.
- (void)restoreSelectedRanges:(NSArray<NSValue *> *)ranges inFieldEditorFor:(NSView *)view {
    if (ranges.count == 0) {
        return;
    }
    NSTextView *editor = [NSTextView castFrom:self.window.firstResponder];
    if (!editor.isFieldEditor || editor.delegate != (id)view) {
        return;
    }
    const NSUInteger length = editor.string.length;
    NSMutableArray<NSValue *> *valid = [NSMutableArray array];
    for (NSValue *value in ranges) {
        if (NSMaxRange(value.rangeValue) <= length) {
            [valid addObject:value];
        }
    }
    if (valid.count == 0) {
        return;
    }
    DLog(@"Restore selection %@ in field editor for %@", valid, view);
    editor.selectedRanges = valid;
}

- (void)updateWindowForWindowType:(iTermWindowType)windowType {
    if (_willClose) {
        return;
    }
    NSRect frame = self.window.frame;
    NSString *title = [self.window.title copy];
    // A new window replaces the old one when the title bar comes or goes. Closing the old window
    // leaves no key window, so the replacement must take over as key or typing goes nowhere and
    // menu items that act on the current window (including Window Style itself) are disabled.
    const BOOL wasKey = self.window.isKeyWindow;
    // The content view moves to the new window, so a view inside it that had focus (the find bar,
    // the composer, a tool) can keep it.
    NSView *previousFocus = [self focusedViewInContentView];
    // Making a text field first responder selects all its text, so remember the caret and
    // selection in its field editor to put them back. Otherwise the next keystroke would replace
    // the text (such as the find bar's query) instead of continuing it.
    NSTextView *previousFieldEditor = [NSTextView castFrom:self.window.firstResponder];
    NSArray<NSValue *> *previousSelectedRanges = nil;
    if (previousFocus && previousFieldEditor.isFieldEditor) {
        previousSelectedRanges = [previousFieldEditor.selectedRanges copy];
    }
    const BOOL changed = [self replaceWindowWithWindowOfType:windowType];
    [self.window setFrame:frame display:YES];
    if (changed && wasKey) {
        DLog(@"Make the replacement window key");
        [self.window makeKeyAndOrderFront:nil];
    } else {
        [self.window orderFront:nil];
    }
    [self.contentView layoutSubviews];
    self.window.title = title;

    if (changed) {
        // The new window's first responder is the window itself, so keys would not reach the
        // session even once it is key.
        if (previousFocus && previousFocus.window == self.window) {
            [self.window makeFirstResponder:previousFocus];
            [self restoreSelectedRanges:previousSelectedRanges inFieldEditorFor:previousFocus];
        } else {
            [self.window makeFirstResponder:self.currentSession.mainResponder];
        }
        [self forceFrame:frame];
        // Title bar visibility may have changed, so update active pane borders
        // to recalculate which corners should be rounded.
        for (PTYSession *session in self.allSessions) {
            [session.view updateActivePaneBorder];
        }
    }
}

#pragma mark - Traditional Full Screen

- (void)willEnterTraditionalFullScreenMode {
    DLog(@"willEnterTraditionalFullScreenMode");
    oldFrame_ = self.window.frame;
    oldFrameSizeIsBogus_ = NO;
    RLog(@"Set saved window type to %@", @(self.windowType));
    _savedWindowType = self.windowType;
    if (self.contentView.tabBarControlOnLoan) {
        DLog(@"returnTabBarToContentView");
        [self returnTabBarToContentView];
    }
    [_shortcutAccessoryViewController removeFromParentViewController];
    [self.window setOpaque:NO];
    self.window.alphaValue = 0;
    if (self.ptyWindow.isCompact) {
        [self replaceWindowWithWindowOfType:WINDOW_TYPE_TRADITIONAL_FULL_SCREEN];
        self.windowType = WINDOW_TYPE_TRADITIONAL_FULL_SCREEN;
    } else {
        self.windowType = WINDOW_TYPE_TRADITIONAL_FULL_SCREEN;
        [self safelySetStyleMask:self.styleMask];
        [self.window setFrame:[self traditionalFullScreenFrameForScreen:self.window.screen]
                      display:YES];
    }
    self.window.alphaValue = 1;
}

- (void)willExitTraditionalFullScreenMode {
    DLog(@"%@", self);
    BOOL shouldForce = NO;
    if ([PseudoTerminal windowType:self.savedWindowType shouldBeCompactWithSavedWindowType:self.savedWindowType]) {
        shouldForce = [self replaceWindowWithWindowOfType:self.savedWindowType];
        self.windowType = self.savedWindowType;
    } else {
        // NOTE: Setting the style mask causes the presentation options to be
        // changed (menu/dock hidden) because refreshTerminal gets called.
        iTermWindowType newType = self.savedWindowType;
        if (newType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN) {
            // Hm, how'd that happen?
            newType = WINDOW_TYPE_NORMAL;
        }
        self.windowType = newType;
        [self safelySetStyleMask:[self styleMask]];
    }
    [[iTermPresentationController sharedInstance] update];

    // This will be close but probably not quite right because tweaking to the decoration size
    // happens later.
    if (oldFrameSizeIsBogus_) {
        oldFrame_.size = [self preferredWindowFrameToPerfectlyFitCurrentSessionInInitialConfiguration];
    }
    [self.window setFrame:oldFrame_ display:YES];
    switch ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle]) {
        case TAB_STYLE_MINIMAL:
        case TAB_STYLE_COMPACT:
            if (shouldForce) {
                [self forceFrame:oldFrame_];
            }
            break;

        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
            break;
    }

    [self addShortcutAccessorViewControllerToTitleBarIfNeeded];
    [self updateTabBarControlIsTitlebarAccessory];

    DLog(@"toggleFullScreenMode - allocate new terminal");
}

- (void)updateTransparencyBeforeTogglingTraditionalFullScreenMode {
    if (!_fullScreen &&
        [iTermPreferences boolForKey:kPreferenceKeyDisableFullscreenTransparencyByDefault]) {
        oldUseTransparency_ = useTransparency_;
        useTransparency_ = NO;
        restoreUseTransparency_ = YES;
    } else {
        if (_fullScreen && restoreUseTransparency_) {
            useTransparency_ = oldUseTransparency_;
        } else {
            restoreUseTransparency_ = NO;
        }
    }
}

- (void)toggleTraditionalFullScreenModeImpl {
    [SessionView windowDidResize];
    DLog(@"toggleFullScreenMode called");
    if (self.swipeIdentifier) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSwipeHandlerCancelSwipe
                                                            object:self.swipeIdentifier];
    }
    CGFloat savedToolbeltWidth = self.contentView.toolbeltWidth;
    if (!_fullScreen) {
        [self willEnterTraditionalFullScreenMode];
    } else {
        [self willExitTraditionalFullScreenMode];
    }
    [self updateForTransparency:self.ptyWindow];

    [self updateTransparencyBeforeTogglingTraditionalFullScreenMode];
    _fullScreen = !_fullScreen;
    [self didToggleTraditionalFullScreenModeWithSavedToolbeltWidth:savedToolbeltWidth];
    iTermApplicationDelegate *itad = [iTermApplication.sharedApplication delegate];
    [itad didToggleTraditionalFullScreenMode];
    RLog(@"done toggling trad fullscreen. fullscreen=%@", @(_fullScreen));
}

- (void)didExitTraditionalFullScreenMode {
    NSSize contentSize = self.window.frame.size;
    NSSize decorationSize = self.windowDecorationSize;
    if (self.contentView.shouldShowToolbelt) {
        decorationSize.width += self.contentView.toolbelt.frame.size.width;
    }
    contentSize.width -= decorationSize.width;
    contentSize.height -= decorationSize.height;

    self.window.movable = [self.class windowTypeIsMovable:self.windowType];
    [self fitWindowToTabSize:contentSize];
}

- (void)didToggleTraditionalFullScreenModeWithSavedToolbeltWidth:(CGFloat)savedToolbeltWidth {
    [self didChangeAnyFullScreen];
    [self.contentView.tabBarControl updateFlashing];
    togglingFullScreen_ = YES;
    self.contentView.toolbeltWidth = savedToolbeltWidth;
    [self.contentView constrainToolbeltWidth];
    [self.contentView updateToolbeltForWindow:self.window];
    [self updateUseTransparency];

    // Update active pane borders since title bar visibility may have changed
    for (PTYSession *session in self.allSessions) {
        [session.view updateActivePaneBorder];
    }

    if (_fullScreen) {
        DLog(@"toggleFullScreenMode - call adjustFullScreenWindowForBottomBarChange");
        [self fitTabsToWindow];
        [[iTermPresentationController sharedInstance] update];
    }

    // The toolbelt may try to become the first responder.
    [[self window] makeFirstResponder:[[self currentSession] mainResponder]];

    if (!_fullScreen) {
        // Find the largest possible session size for the existing window frame
        // and fit the window to an imaginary session of that size.
        [self didExitTraditionalFullScreenMode];
    }
    togglingFullScreen_ = NO;
    DLog(@"toggleFullScreenMode - calling updateSessionScrollbars");
    [self updateSessionScrollbars];
    DLog(@"toggleFullScreenMode - calling fitTabsToWindow");
    [self.contentView layoutSubviews];

    if (!_fullScreen && oldFrameSizeIsBogus_) {
        // The window frame can be established exactly, now.
        if (oldFrameSizeIsBogus_) {
            oldFrame_.size = [self preferredWindowFrameToPerfectlyFitCurrentSessionInInitialConfiguration];
        }
        [self.window setFrame:oldFrame_ display:YES];
    }

    [self fitTabsToWindow];
    DLog(@"toggleFullScreenMode - calling fitWindowToTabs");
    [self fitWindowToTabsExcludingTmuxTabs:YES];
    for (TmuxController *c in [self uniqueTmuxControllers]) {
        [c windowDidResize:self];
    }

    DLog(@"toggleFullScreenMode - calling setWindowTitle");
    [self setWindowTitle];
    DLog(@"toggleFullScreenMode - calling window update");
    [[self window] update];
    for (PTYTab *aTab in [self tabs]) {
        [aTab notifyWindowChanged];
    }
    if (_fullScreen) {
        [self notifyTmuxOfWindowResize];
    }
    DLog(@"toggleFullScreenMode returning");
    togglingFullScreen_ = false;

    switch ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle]) {
        case TAB_STYLE_MINIMAL:
        case TAB_STYLE_COMPACT:
            [self forceFrame:self.window.frame];
            break;

        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
            break;
    }

    [self performSelector:@selector(makeWindowKeyAndOrderFront) withObject:nil afterDelay:0];
    [self.window makeFirstResponder:[[self currentSession] mainResponder]];
    if (iTermWindowTypeIsCompact(self.savedWindowType) ||
        iTermWindowTypeIsCompact(self.windowType)) {
        [self didChangeCompactness];
    }
    [self refreshTools];
    [self updateTabColors];
    [self saveTmuxWindowOrigins];
    [self didChangeCompactness];
    [self updateTouchBarIfNeeded:NO];
    [self updateUseMetalInAllTabs];
    [self updateForTransparency:self.ptyWindow];
    [self updateWindowMenu];
}

- (void)makeWindowKeyAndOrderFront {
    [self.window makeKeyAndOrderFront:nil];
}

- (BOOL)fullScreenImpl {
    return _fullScreen;
}

- (NSRect)traditionalFullScreenFrameForScreen:(NSScreen *)screen {
    return [self.windowSizeHelper traditionalFullScreenFrameForScreen:screen forWindow:self.window];
}

// Like toggleTraditionalFullScreenMode but does nothing if it's already
// fullscreen. Save to call from a timer.
- (void)enterTraditionalFullScreenMode {
    if (!togglingFullScreen_ &&
        !togglingLionFullScreen_ &&
        ![self anyFullScreen]) {
        [self toggleTraditionalFullScreenMode];
    }
}

- (NSRect)traditionalFullScreenFrame {
    return [self traditionalFullScreenFrameForScreen:self.window.screen];
}

#pragma mark - General Full Screen

- (void)didChangeAnyFullScreen {
    for (PTYSession *session in self.allSessions) {
        [session updateStatusBarStyle];
    }
    if (!togglingLionFullScreen_ && !exitingLionFullscreen_) {
        if (lionFullScreen_) {
            [self safelySetStyleMask:self.styleMask | NSWindowStyleMaskFullScreen];
        } else {
            NSRect frameBefore = self.window.frame;
            [self safelySetStyleMask:[self styleMask]];
            if (!_fullScreen) {
                // Changing the style mask can cause the frame to change.
                [self.window setFrame:frameBefore display:YES];
            }
        }
        [self.contentView layoutSubviews];
    }
    [self.contentView invalidateAutomaticTabBarBackingHiding];
}

- (void)toggleFullScreenModeImpl:(id)sender
                      completion:(void (^)(BOOL))completion {
    RLog(@"toggleFullScreenMode:. window type is %d", self.windowType);
    if (self.toggleFullScreenShouldUseLionFullScreen) {
        [[self ptyWindow] toggleFullScreen:self];
        if (completion) {
            [_toggleFullScreenModeCompletionBlocks addObject:[completion copy]];
        }
        return;
    }

    [self toggleTraditionalFullScreenMode];
    if (completion) {
        completion(YES);
    }
}

- (void)delayedEnterFullscreenImpl {
    if (self.windowType == WINDOW_TYPE_LION_FULL_SCREEN &&
        [iTermPreferences boolForKey:kPreferenceKeyLionStyleFullscreen]) {
        if (![[[iTermController sharedInstance] keyTerminalWindow] lionFullScreen]) {
            // call enter(Traditional)FullScreenMode instead of toggle... because
            // when doing a lion resume, the window may be toggled immediately
            // after creation by the window restorer.
            _haveDelayedEnterFullScreenMode = YES;
            [self performSelector:@selector(enterFullScreenMode)
                       withObject:nil
                       afterDelay:0];
        }
    } else if (!_fullScreen) {
        [self performSelector:@selector(enterTraditionalFullScreenMode)
                   withObject:nil
                   afterDelay:0];
    }
}

// Like toggleFullScreenMode but does nothing if it's already fullscreen.
// Save to call from a timer.
- (void)enterFullScreenMode {
    _haveDelayedEnterFullScreenMode = NO;
    if (!togglingFullScreen_ &&
        !togglingLionFullScreen_ &&
        ![self anyFullScreen]) {
        [self toggleFullScreenMode:nil];
    }
}

#pragma mark - Lion Full screen

- (void)windowWillEnterFullScreenImpl:(NSNotification *)notification {
    RLog(@"Window will enter lion fullscreen %@", self);
    if (self.swipeIdentifier) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSwipeHandlerCancelSwipe
                                                            object:self.swipeIdentifier];
    }
    togglingLionFullScreen_ = YES;
    [self didChangeAnyFullScreen];
    [self updateUseMetalInAllTabs];
    [self updateForTransparency:self.ptyWindow];
    [self.contentView layoutSubviews];
    [self.contentView didChangeCompactness];
    [self updateTabBarControlIsTitlebarAccessory];
    if (self.windowType != WINDOW_TYPE_LION_FULL_SCREEN) {
        RLog(@"Set saved window type to %@", @(self.windowType));
        _savedWindowType = self.windowType;
        _windowType = WINDOW_TYPE_LION_FULL_SCREEN;
    }
}

- (void)windowDidEnterFullScreenImpl:(NSNotification *)notification {
    RLog(@"Window did enter lion fullscreen %@", self);

    zooming_ = NO;
    togglingLionFullScreen_ = NO;
    _fullScreenRetryCount = 0;
    lionFullScreen_ = YES;
    [self updateTitlebarSeparatorStyle];
    [self updateTabBarControlIsTitlebarAccessory];
    [self didChangeAnyFullScreen];
    [self.contentView.tabBarControl setFlashing:YES];
    [self.contentView updateToolbeltForWindow:self.window];
    [self.contentView layoutSubviews];
    // Set scrollbars appropriately
    [self updateSessionScrollbars];
    [self fitTabsToWindow];
    [self invalidateRestorableState];
    [self notifyTmuxOfWindowResize];
    for (PTYTab *aTab in [self tabs]) {
        [aTab notifyWindowChanged];
    }
    [self saveTmuxWindowOrigins];
    [self.window makeFirstResponder:self.currentSession.mainResponder];
    if (self.didEnterLionFullscreen) {
        self.didEnterLionFullscreen(self);
        self.didEnterLionFullscreen = nil;
    }
    [self updateTouchBarIfNeeded:NO];

    [self updateUseMetalInAllTabs];
    [self updateForTransparency:self.ptyWindow];
    [self didFinishFullScreenTransitionSuccessfully:YES];
    [self updateVariables];
    [self fulfillFullScreenPromise];
}

- (void)fulfillFullScreenPromise {
    DLog(@"%@", self.fullScreenEnteredSeal);
    [self.fullScreenEnteredSeal fulfill:[NSNull null]];
    self.fullScreenEnteredSeal = nil;
    self.fullScreenPromise = nil;
}

- (void)didFinishFullScreenTransitionSuccessfully:(BOOL)success {
    RLog(@"didFinishFullScreenTransitionSuccessfully:%@", @(success));
    NSArray<void (^)(BOOL)> *blocks = [_toggleFullScreenModeCompletionBlocks copy];
    [_toggleFullScreenModeCompletionBlocks removeAllObjects];
    for (void (^block)(BOOL) in blocks) {
        block(success);
    }
}

- (void)windowDidFailToEnterFullScreenImpl:(NSWindow *)window {
    RLog(@"windowDidFailToEnterFullScreen %@", self);
    [self didFinishFullScreenTransitionSuccessfully:NO];
    if (!togglingLionFullScreen_) {
        DLog(@"It's ok though because togglingLionFullScreen is off");
        return;
    }
    if (_fullScreenRetryCount < 3) {
        _fullScreenRetryCount++;
        RLog(@"Increment retry count to %@ and schedule an attempt after a delay %@", @(_fullScreenRetryCount), self);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            RLog(@"About to retry entering full screen with count %@: %@", @(self->_fullScreenRetryCount), self);
            [self.window toggleFullScreen:self];
        });
    } else {
        RLog(@"Giving up after three retries: %@", self);
        togglingLionFullScreen_ = NO;
        _fullScreenRetryCount = 0;
        [self.contentView didChangeCompactness];
        [self.contentView layoutSubviews];
        [self fulfillFullScreenPromise];
    }
    [self updateVariables];
}

- (void)windowWillExitFullScreenImpl:(NSNotification *)notification {
    RLog(@"Window will exit lion fullscreen %@", self);
    if (self.swipeIdentifier) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSwipeHandlerCancelSwipe
                                                            object:self.swipeIdentifier];
    }
    exitingLionFullscreen_ = YES;
    [self updateTitlebarSeparatorStyle];
    [self updateTabBarControlIsTitlebarAccessory];
    [self updateForTransparency:(NSWindow<PTYWindow> *)self.window];
    [self.contentView.tabBarControl updateFlashing];
    [self fitTabsToWindow];
    self.window.hasShadow = YES;
    [self updateUseMetalInAllTabs];
    [self updateForTransparency:self.ptyWindow];
    self.windowType = WINDOW_TYPE_LION_FULL_SCREEN;
    if (![self shouldRevealStandardWindowButtons]) {
        [self hideStandardWindowButtonsAndTitlebarAccessories];
    }
    [self.contentView didChangeCompactness];
    [self.contentView layoutSubviews];
}

- (void)windowDidExitFullScreenImpl:(NSNotification *)notification {
    RLog(@"Window did exit lion fullscreen %@", self);
    exitingLionFullscreen_ = NO;
    zooming_ = NO;
    lionFullScreen_ = NO;

    RLog(@"Window did exit fullscreen. Set window type to %d", self.savedWindowType);
    [self safelySetStyleMask:[PseudoTerminal styleMaskForWindowType:self.savedWindowType
                                                    savedWindowType:self.savedWindowType
                                                   hotkeyWindowType:self.hotkeyWindowType]];
    const iTermWindowType desiredWindowType = self.savedWindowType;
    [self updateWindowForWindowType:desiredWindowType];
    self.windowType = desiredWindowType;
    [self didChangeAnyFullScreen];

    [self updateTabBarControlIsTitlebarAccessory];
    // Work around macOS bug where the content view frame isn't updated to
    // account for titlebar accessories after exiting Lion fullscreen. Issue 12810.
    if (@available(macOS 26, *)) {
        [_titlebarAccessoryNanny forceReaddAll];
    }
    [self.contentView.tabBarControl updateFlashing];
    // Set scrollbars appropriately
    [self updateSessionScrollbars];
    [self fitTabsToWindow];
    [self.contentView layoutSubviews];
    [self invalidateRestorableState];
    [self.contentView updateToolbeltForWindow:self.window];

    for (PTYTab *aTab in [self tabs]) {
        [aTab notifyWindowChanged];
    }
    [self.currentTab recheckBlur];
    [self notifyTmuxOfWindowResize];
    [self saveTmuxWindowOrigins];
    [self.window makeFirstResponder:self.currentSession.mainResponder];
    [self updateTouchBarIfNeeded:NO];
    [self updateUseMetalInAllTabs];
    [self.contentView didChangeCompactness];
    [self.contentView layoutSubviews];
    [self updateForTransparency:self.ptyWindow];
    [self addShortcutAccessorViewControllerToTitleBarIfNeeded];
    [self updateTabColors];  // This updates the window's background colors in case some panes are now transparent.
    [self.contentView setCurrentSessionAlpha:self.currentSession.textview.transparencyAlpha];
    for (PTYSession *session in self.allSessions) {
        [session invalidateBlend];
    }
    [self didFinishFullScreenTransitionSuccessfully:YES];
    [self updateVariables];

    // Windows forget their collection behavior when exiting full screen when the app is a LSUIElement. Issue 8048.
    if ([[iTermApplication sharedApplication] isUIElement]) {
        self.window.collectionBehavior = self.desiredWindowCollectionBehavior;
    }
    self.window.movable = [self.class windowTypeIsMovable:self.windowType];
    [[iTermPresentationController sharedInstance] update];
}

- (BOOL)togglingLionFullScreenImpl {
    return togglingLionFullScreen_;
}

- (IBAction)toggleFullScreenModeImpl:(id)sender {
    [self toggleFullScreenMode:sender completion:nil];
}

#pragma mark - Compact Style

BOOL iTermWindowTypeIsCompact(iTermWindowType windowType) {
    return (windowType == WINDOW_TYPE_COMPACT ||
            windowType == WINDOW_TYPE_COMPACT_MAXIMIZED ||
            windowType == WINDOW_TYPE_COMPACT_CENTERED);
}

- (void)didChangeCompactness {
    [self updateForTransparency:(NSWindow<PTYWindow> *)self.window];
    [self.contentView didChangeCompactness];
}

#pragma mark - Style Mask

// See note at callsite on why this exists.
+ (BOOL)shouldHideWindowTitleForWindowType:(iTermWindowType)windowType {
    if (@available(macOS 26, *)) {
        switch (iTermThemedWindowType(windowType)) {
            case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            case WINDOW_TYPE_LION_FULL_SCREEN:
            case WINDOW_TYPE_ACCESSORY:
            case WINDOW_TYPE_NORMAL:
            case WINDOW_TYPE_MAXIMIZED:
            case WINDOW_TYPE_CENTERED:
                return NO;
            case WINDOW_TYPE_NO_TITLE_BAR:
            case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            case WINDOW_TYPE_TOP_PERCENTAGE:
            case WINDOW_TYPE_BOTTOM_PERCENTAGE:
            case WINDOW_TYPE_LEFT_PERCENTAGE:
            case WINDOW_TYPE_RIGHT_PERCENTAGE:
            case WINDOW_TYPE_TOP_CELLS:
            case WINDOW_TYPE_BOTTOM_CELLS:
            case WINDOW_TYPE_LEFT_CELLS:
            case WINDOW_TYPE_RIGHT_CELLS:
            case WINDOW_TYPE_COMPACT:
            case WINDOW_TYPE_COMPACT_MAXIMIZED:
            case WINDOW_TYPE_COMPACT_CENTERED:
                return YES;
        }
    }
    return NO;
}
+ (NSWindowStyleMask)styleMaskForWindowType:(iTermWindowType)windowType
                            savedWindowType:(iTermWindowType)savedWindowType
                           hotkeyWindowType:(iTermHotkeyWindowType)hotkeyWindowType {
    NSWindowStyleMask mask = 0;
    if (hotkeyWindowType == iTermHotkeyWindowTypeFloatingPanel) {
        mask = NSWindowStyleMaskNonactivatingPanel;
    }
    NSWindowStyleMask resizable = NSWindowStyleMaskResizable;
    if (![iTermAdvancedSettingsModel allowLiveResize]) {
        resizable = 0;
    }
    switch (iTermThemedWindowType(windowType)) {
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            return (mask |
                    NSWindowStyleMaskTitled |
                    NSWindowStyleMaskFullSizeContentView |
                    NSWindowStyleMaskClosable |
                    NSWindowStyleMaskMiniaturizable |
                    resizable);

        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return mask | NSWindowStyleMaskBorderless | NSWindowStyleMaskMiniaturizable;

        case WINDOW_TYPE_COMPACT:
            return (mask |
                    NSWindowStyleMaskTitled |
                    NSWindowStyleMaskFullSizeContentView |
                    NSWindowStyleMaskClosable |
                    NSWindowStyleMaskMiniaturizable |
                    resizable);

        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_CENTERED:
            return (mask |
                    NSWindowStyleMaskTitled |
                    NSWindowStyleMaskFullSizeContentView |
                    NSWindowStyleMaskClosable |
                    NSWindowStyleMaskMiniaturizable |
                    resizable);

        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
            return (mask |
                    NSWindowStyleMaskTitled |
                    NSWindowStyleMaskClosable |
                    NSWindowStyleMaskMiniaturizable |
                    resizable);

        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_NORMAL:
            if ([self windowTypeHasFullSizeContentView:iTermThemedWindowType(savedWindowType)]) {
                mask |= NSWindowStyleMaskFullSizeContentView;
            }
            return (mask |
                    NSWindowStyleMaskTitled |
                    NSWindowStyleMaskClosable |
                    NSWindowStyleMaskMiniaturizable |
                    resizable);
    }
}

- (NSWindowStyleMask)styleMask {
    NSWindowStyleMask styleMask = [PseudoTerminal styleMaskForWindowType:self.windowType
                                                         savedWindowType:self.savedWindowType
                                                        hotkeyWindowType:self.hotkeyWindowType];
    if (self.lionFullScreen || togglingLionFullScreen_) {
        styleMask |= NSWindowStyleMaskFullScreen;
    }
    DLog(@"Returning style mask of %@", @(styleMask));
    return styleMask;
}

- (void)safelySetStyleMask:(NSWindowStyleMask)styleMask {
    assert(!_settingStyleMask);
    // During a fullscreen transition, AppKit may have already removed/added
    // NSWindowStyleMaskFullScreen on the window while our ivars haven't caught up.
    // Setting that bit on a window AppKit no longer considers fullscreen crashes on
    // macOS 26 ("NSWindowStyleMaskFullScreen set on a window outside of a full screen
    // transition").
    if (togglingLionFullScreen_ || exitingLionFullscreen_) {
        styleMask &= ~NSWindowStyleMaskFullScreen;
    }
    _settingStyleMask = YES;
    self.window.styleMask = styleMask;
    _settingStyleMask = NO;

    // macOS 26 may reset titleVisibility when style mask changes.
    // Ensure it remains correct for the current window type.
    if (@available(macOS 26, *)) {
        self.window.titleVisibility = [PseudoTerminal shouldHideWindowTitleForWindowType:self.windowType] ? NSWindowTitleHidden : NSWindowTitleVisible;
    }
}

#pragma mark - Force Frame

// When you replace the window with one of a different type and then order it
// front, the window gets moved to the first screen after a little while. It's
// not after one spin of the runloop, but just a little while later. I can't
// tell why. But it's horrible and I can't find a better workaround than to
// just muscle it back to the frame we want if it changes for apparently no
// reason for some time.
- (void)forceFrame:(NSRect)frame {
    if (![iTermAdvancedSettingsModel workAroundMultiDisplayOSBug]) {
        return;
    }
    if (NSEqualRects(frame, NSIntersectionRect(frame, NSScreen.screens.firstObject.frame))) {
        DLog(@"Frame is entirely in the first screen. Not forcing.");
        return;
    }
    [self clearForceFrame];
    _forceFrame = frame;
    _screenConfigurationAtTimeOfForceFrame = [self screenConfiguration];
    _forceFrameUntil = [NSDate it_timeSinceBoot] + 2;
    DLog(@"Force frame to %@", NSStringFromRect(frame));
    [self.window setFrame:frame display:YES animate:NO];
}

- (void)clearForceFrame {
    _screenConfigurationAtTimeOfForceFrame = nil;
    _forceFrameUntil = 0;
    _forceFrame = NSZeroRect;
}

@end
