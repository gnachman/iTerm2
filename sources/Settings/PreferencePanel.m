/*
 **  PreferencePanel.m
 **
 **  Copyright (c) 2002, 2003
 **
 **  Author: Fabian, Ujwal S. Setlur
 **
 **  Project: iTerm
 **
 **  Description: Implements the model and controller for the preference panel.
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

/*
 * Preferences in iTerm2 are complicated, to say the least. Here is how the classes are organized.
 *
 * - PreferencePanel: There are two instances of this class: -sharedInstance and -sessionsInstance.
 *       The sharedInstance is the app settings panel, while sessionsInstance is for editing a
 *       single session (View>Edit Current Session).
 *     - GeneralPreferencesViewController:    View controller for Prefs>General
 *     - AppearancePreferencesViewController: View controller for Prefs>Appearance
 *     - KeysPreferencesViewController:       View controller for Prefs>Keys
 *     - PointerPreferencesViewController:    View controller for Prefs>Pointer
 *     - iTermShortcutsViewController:        View controller for Prefs>Shortcuts
 *     - ProfilePreferencesViewController:    View controller for Prefs>Profiles
 *     - WindowArrangements:                  Owns Prefs>Arrangements
 *     - iTermAdvancedSettingsController:     Owns Prefs>Advanced
 *
 *  View controllers of tabs in PreferencePanel derive from iTermPreferencesBaseViewController.
 *  iTermPreferencesBaseViewController provides a map from NSControl* to PreferenceInfo.
 *  PreferenceInfo stores a pref's type, user defaults key, can constrain its value, and
 *  stores pointers to blocks that are run when a value is changed or a field needs to be updated
 *  for customizing how controls are bound to storage. Each view controller defines these bindings
 *  in its -awakeFromNib method.
 *
 *  User defaults are accessed through iTermPreferences, which assigns string constants to user
 *  defaults keys, defines default values for each key, and provides accessors. It also allows the
 *  exposed values to be computed from underlying values. (Currently, iTermPreferences is not used
 *  by advanced settings, but that should change).
 *
 *  Because per-profile preferences are similar, a parallel class structure exists for them.
 *  The following classes are view controllers for tabs in Prefs>Profiles:
 *
 *  - ProfilesGeneralPreferencesViewController
 *  - ProfilesColorPreferencesViewController
 *  - ProfilesTextPreferencesViewController
 *  - ProfilesWindowPreferencesViewController
 *  - ProfilesTerminalPreferencesViewController
 *  - ProfilesKeysPreferencesViewController
 *  - ProfilesAdvancedPreferencesViewController
 *
 *  These derive from iTermProfilePreferencesBaseViewController, which is just like
 *  iTermPreferencesBaseViewController, but its methods for accessing preference values take an
 *  additional profile: parameter. The analog of iTermPreferences is iTermProfilePreferences.
 *  */
#import "PreferencePanel.h"
#import "BulkCopyProfilePreferencesWindowController.h"
#import "SFSymbolEnum/SFSymbolEnum.h"

#import "AppearancePreferencesViewController.h"
#import "DebugLogging.h"
#import "GeneralPreferencesViewController.h"
#import "ITAddressBookMgr.h"
#import "KeysPreferencesViewController.h"
#import "NSAppearance+iTerm.h"
#import "NSArray+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSFileManager+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSNumber+iTerm.h"
#import "NSPopUpButton+iTerm.h"
#import "NSStringITerm.h"
#import "NSView+iTerm.h"
#import "NSWindow+iTerm.h"
#import "PTYSession.h"
#import "PasteboardHistory.h"
#import "PointerPrefsController.h"
#import "ProfileModel.h"
#import "ProfilePreferencesViewController.h"
#import "ProfilesColorsPreferencesViewController.h"
#import "PseudoTerminal.h"
#import "SessionView.h"
#import "WindowArrangements.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermAdvancedSettingsViewController.h"
#import "iTermApplication.h"
#import "iTermApplicationDelegate.h"
#import "iTermController.h"
#import "iTermKeyMappingViewController.h"
#import "iTermLaunchServices.h"
#import "iTermPreferences.h"
#import "iTermPreferencesSearch.h"
#import "iTermPreferencesSearchEngineResultsWindowController.h"
#import "iTermRemotePreferences.h"
#import "iTermSearchableViewController.h"
#import "iTermShortcutsViewController.h"
#import "iTermSizeRememberingView.h"
#import "iTermUserDefaults.h"
#import "iTermWarning.h"
#include <stdlib.h>

NSString *const kRefreshTerminalNotification = @"kRefreshTerminalNotification";
NSString *const kUpdateLabelsNotification = @"kUpdateLabelsNotification";
NSString *const kPreferencePanelDidUpdateProfileFields = @"kPreferencePanelDidUpdateProfileFields";
NSString *const kSessionProfileDidChange = @"kSessionProfileDidChange";
NSString *const kPreferencePanelDidLoadNotification = @"kPreferencePanelDidLoadNotification";
NSString *const kPreferencePanelWillCloseNotification = @"kPreferencePanelWillCloseNotification";

static NSString *const iTermPreferencePanelSearchFieldToolbarItemIdentifier = @"iTermPreferencePanelSearchFieldToolbarItemIdentifier";
static NSString *const iTermPrefsScrimMouseUpNotification = @"iTermPrefsScrimMouseUpNotification";

CGFloat iTermPreferencePanelGetWindowMinimumWidth(BOOL session) {
    if (session) {
        return 560;
    }
#if DEBUG
    if (@available(macOS 26.1, *)) {} else if (@available(macOS 26, *)) {
        // Work around a bug in macOS Tahoe that causes constraint failures
        return 880;
    }
#endif

    // Need extra space to keep search field from collapsing.
    // Use 760 if you are OK with the search field hiding tabs when focused (I don't like it
    // because it stays hidden after the search field loses focus if there's a query).
    return 785;
}

// Strong references to the two preference panels.
static PreferencePanel *gSharedPreferencePanel;
static PreferencePanel *gSessionsPreferencePanel;

@interface iTermPrefsScrim : NSView
@property (nonatomic) NSView *cutoutView;
@end

@implementation iTermPrefsScrim {
    NSClickGestureRecognizer *_recognizer;
    BOOL savedPostNotifs;
    __weak NSClipView *_enclosingClipView;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _recognizer = [[NSClickGestureRecognizer alloc] initWithTarget:self action:@selector(click:)];
        [self addGestureRecognizer:_recognizer];
    }
    return self;
}

- (void)setCutoutView:(NSView *)cutoutView {
    _enclosingClipView.postsBoundsChangedNotifications = savedPostNotifs;
    [[NSNotificationCenter defaultCenter] removeObserver:self];

    _cutoutView = cutoutView;

    NSView *temp = cutoutView;
    NSScrollView *outermostScrollview = nil;
    while (temp.enclosingScrollView) {
        outermostScrollview = temp.enclosingScrollView;
        temp = outermostScrollview;
    }
    _enclosingClipView = outermostScrollview.contentView;
    if (_enclosingClipView) {
        savedPostNotifs = _enclosingClipView.postsBoundsChangedNotifications;
        _enclosingClipView.postsBoundsChangedNotifications = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(scrollViewDidScroll:)
                                                     name:NSViewBoundsDidChangeNotification
                                                   object:_enclosingClipView];
    }
    [self setNeedsDisplay:YES];
}

- (void)scrollViewDidScroll:(NSNotification *)notification {
    [self setNeedsDisplay:YES];
}

- (BOOL)isOpaque {
    return NO;
}

- (void)drawRect:(NSRect)dirtyRect {
    dirtyRect = NSIntersectionRect(dirtyRect, self.bounds);
    const BOOL darkMode = [self.window.effectiveAppearance it_isDark];
    const CGFloat baselineAlpha = darkMode ? 0.8 : 0.7;
    [[[NSColor blackColor] colorWithAlphaComponent:baselineAlpha] set];
    NSRectFill(dirtyRect);

    if (!_cutoutView) {
        return;
    }
    NSRect rect = [self convertRect:_cutoutView.bounds fromView:_cutoutView];

    const NSInteger steps = darkMode ? 15 : 30;
    const CGFloat stepSize = 0.5;
    const CGFloat highlightAlpha = darkMode ? 0.0 : 0.2;
    const CGFloat alphaStride = (baselineAlpha - highlightAlpha) / steps;
    CGFloat a = baselineAlpha - alphaStride;
    [[[NSColor blackColor] colorWithAlphaComponent:a] set];

    [[NSGraphicsContext currentContext] setCompositingOperation:NSCompositingOperationCopy];
    for (int i = 0; i < steps; i++) {
        const int r = (steps - i - 1);
        const CGFloat inset = stepSize * r;
        [[[NSColor blackColor] colorWithAlphaComponent:a] set];
        const NSRect insetRect = NSInsetRect(rect, -inset, -inset);
        const CGFloat radius = (inset + 1) * 2;
        NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:insetRect xRadius:radius yRadius:radius];
        [path fill];
        a -= alphaStride;
    }
}

- (void)click:(NSGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer.state == NSGestureRecognizerStateRecognized) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermPrefsScrimMouseUpNotification object:nil];
    }
}

@end

// Workaround for macOS 26 (Tahoe) search field bugs. Issue 12708.
//
// 1. Vertical centering: NSSearchToolbarItem draws the text and glyphs off
//    center. Merely round-tripping the cell through the archiver (see
//    -bigSurSearchFieldToolbarItem, which decodes into this subclass) fixes it,
//    so no rect overrides are needed for that.
// 2. Focus ring: on 26.2 the system focus ring was broken (it hugged the small
//    internal editor instead of the capsule; FB21919006), so we draw our own.
//    It was fixed by 26.5.1, where the custom ring instead leaves corner
//    artifacts, so we skip it there and let the system draw the ring.
@interface iTermPrefsSearchFieldCell : NSSearchFieldCell
@end

@implementation iTermPrefsSearchFieldCell

- (NSRect)cancelButtonRectForBounds:(NSRect)rect {
    NSRect result = [super cancelButtonRectForBounds:rect];
    result.origin.y -= 2;
    return result;
}

- (void)drawWithFrame:(NSRect)cellFrame inView:(NSView *)controlView {
    [super drawWithFrame:cellFrame inView:controlView];

    if (@available(macOS 26.5.1, *)) {
        // The system focus ring works again as of 26.5.1. Drawing our own on top
        // leaves thin angled fragments below the capsule corners, so skip it.
        return;
    }

    // Draw custom focus ring that extends beyond cell bounds
    if ([controlView respondsToSelector:@selector(currentEditor)] &&
        [(NSControl *)controlView currentEditor] != nil) {
        [NSGraphicsContext saveGraphicsState];

        // Extend frame by 4 points on top and bottom
        NSRect focusFrame = NSInsetRect(cellFrame, -0.5, -4);

        // Use system accent color for focus ring
        NSColor *focusColor = [NSColor keyboardFocusIndicatorColor];
        [focusColor setStroke];

        NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:focusFrame xRadius:16 yRadius:16];
        path.lineWidth = 3.0;
        [path stroke];

        [NSGraphicsContext restoreGraphicsState];
    }
}

@end

@interface iTermPrefsFieldEditor: NSTextView
@end

@implementation iTermPrefsFieldEditor

// A text field's field editor is ahead of PreferencePanel in the responder chain and would claim
// Find… for itself even though it has no find panel. Let Settings focus its search field instead.
- (BOOL)shouldForwardFindPanelAction {
    if (self.usesFindPanel || self.usesFindBar) {
        return NO;
    }
    return [self.window.delegate respondsToSelector:@selector(performFindPanelAction:)];
}

- (void)performFindPanelAction:(id)sender {
    if ([self shouldForwardFindPanelAction]) {
        [(id)self.window.delegate performFindPanelAction:sender];
        return;
    }
    [super performFindPanelAction:sender];
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action == @selector(performFindPanelAction:) &&
        [self shouldForwardFindPanelAction]) {
        id<NSMenuItemValidation> delegate = (id<NSMenuItemValidation>)self.window.delegate;
        if ([delegate respondsToSelector:@selector(validateMenuItem:)]) {
            return [delegate validateMenuItem:menuItem];
        }
        return YES;
    }
    return [super validateMenuItem:menuItem];
}

- (BOOL)isFieldEditor {
    return YES;
}

- (BOOL)isRichText {
    return NO;
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSMenu *menu = [super menuForEvent:event];
    if (!menu) {
        return nil;
    }
    NSTextField *textField = [NSTextField castFrom:self.delegate];
    if (!textField) {
        return menu;
    }

    id defaultObj = [self defaultObjectForSetting];
    if (!defaultObj) {
        return menu;
    }
    NSString *defaultString = nil;
    if ([defaultObj isKindOfClass:[NSString class]])  {
        if ([textField.stringValue isEqualToString:defaultObj]) {
            return menu;
        }
        defaultString = defaultObj;
    } else if ([defaultObj isKindOfClass:[NSNumber class]]) {
        NSNumber *n = defaultObj;
        if ([n isEqualToString:textField.stringValue threshold:0.001]) {
            return menu;
        }
        NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
        formatter.locale = [NSLocale currentLocale];
        formatter.numberStyle = NSNumberFormatterDecimalStyle;
        formatter.generatesDecimalNumbers = YES;
        formatter.allowsFloats = n.it_hasFractionalPart;
        defaultString = [formatter stringFromNumber:n];

    } else {
        return menu;
    }
    NSString *repr = defaultString;
    if (!repr.length) {
        repr = NSLocalizedStringWithDefaultValue(@"PreferencePanel.EmptyDefault", nil, [NSBundle mainBundle], @"Empty Default", @"Placeholder shown when a preference's default value is an empty string");
    }
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PreferencePanel.ResetToDefault", nil, [NSBundle mainBundle], @"Reset to %@", @"Menu item to reset a preference to its default value; %@ is the default value"), repr]
                                                  action:@selector(resetPrefToDefaultValue:)
                                           keyEquivalent:@""];
    item.target = self;
    item.representedObject = defaultString;
    [menu insertItem:item atIndex:0];
    [menu insertItem:[NSMenuItem separatorItem] atIndex:1];
    return menu;
}

- (id)defaultObjectForSetting {
    NSTextField *textField = [NSTextField castFrom:self.delegate];
    if (!textField) {
        return nil;
    }

    NSResponder *responder = textField;
    while (responder != nil && ![responder isKindOfClass:[iTermPreferencesBaseViewController class]]) {
        responder = responder.nextResponder;
    }
    iTermPreferencesBaseViewController *vc = [iTermPreferencesBaseViewController castFrom:responder];
    if (!vc) {
        return nil;
    }
    PreferenceInfo *info = [vc safeInfoForControl:textField];
    if (!info) {
        return nil;
    }
    return [vc defaultValueForKey:info.key];
}

- (NSString *)defaultValueForSetting {
    id obj = [self defaultObjectForSetting];
    NSString *defaultValue = [NSString castFrom:obj];
    if (!defaultValue) {
        defaultValue = [[NSNumber castFrom:obj] stringValue];
    }
    if (!defaultValue) {
        return nil;
    }
    return defaultValue;
}

- (void)resetPrefToDefaultValue:(id)sender {
    NSTextField *textField = [NSTextField castFrom:self.delegate];
    if (!textField) {
        return;
    }

    // Replaced as typing would replace it, so the control hears of the change and stores it
    // (setting the field's string while it's being edited changed only what it showed).
    NSString *value = [sender representedObject] ?: @"";
    const NSRange all = NSMakeRange(0, self.string.length);
    if (![self shouldChangeTextInRange:all replacementString:value]) {
        return;
    }
    DLog(@"Reset %@ to %@", textField, value);
    [self replaceCharactersInRange:all withString:value];
    [self didChangeText];
}
@end

@implementation iTermPrefsPanel {
    iTermPrefsFieldEditor *_fieldEditor;
}

- (BOOL)setFrameUsingName:(NSWindowFrameAutosaveName)name {
    return [self setFrameUsingName:name force:NO];
}

- (NSString *)userDefaultsKeyForFrameName:(NSString *)name {
    return [NSString stringWithFormat:@"NoSyncFrame_%@", name];
}

- (BOOL)setFrameUsingName:(NSWindowFrameAutosaveName)name force:(BOOL)force {
    NSDictionary *dict = [[iTermUserDefaults userDefaults] objectForKey:[self userDefaultsKeyForFrameName:name]];
    return [self setFrameFromDict:dict];
}

- (void)saveFrameUsingName:(NSWindowFrameAutosaveName)name {
    [[iTermUserDefaults userDefaults] setObject:[self dictForFrame:self.frame onScreen:self.screen]
                                              forKey:[self userDefaultsKeyForFrameName:name]];
}

- (BOOL)haveSavedFrameForFrameWithName:(NSString *)name {
    return [[iTermUserDefaults userDefaults] objectForKey:[self userDefaultsKeyForFrameName:name]] != nil;
}

- (BOOL)setFrameFromDict:(NSDictionary *)dict {
    if (!dict[@"topLeft"] || !dict[@"screenFrame"]) {
        return NO;
    }
    const NSPoint topLeft = NSPointFromString(dict[@"topLeft"]);
    const NSRect screenFrame = NSRectFromString(dict[@"screenFrame"]);

    for (NSScreen *screen in [NSScreen screens]) {
        if (NSEqualRects(screen.frame, screenFrame)) {
            NSRect frame = self.frame;
            frame.origin.x = topLeft.x;
            frame.origin.y = topLeft.y - frame.size.height;
            [self setFrame:frame display:NO];
            return YES;
        }
    }
    return NO;
}

- (NSDictionary *)dictForFrame:(NSRect)frame onScreen:(NSScreen *)screen {
    const NSPoint topLeft = NSMakePoint(frame.origin.x,
                                        frame.origin.y + frame.size.height);
    return @{ @"topLeft": NSStringFromPoint(topLeft),
              @"screenFrame": NSStringFromRect(screen.frame) };
}

- (NSWindowPersistableFrameDescriptor)stringWithSavedFrame {
    return @"";
}

- (void)setFrameFromString:(NSWindowPersistableFrameDescriptor)string {
}

// Animated window changes call this a lot of times fast. Dumber than iOS, but occasionally comprehensible!
- (void)setFrame:(NSRect)frameRect display:(BOOL)flag {
    [super setFrame:frameRect display:flag];
    [self.prefsPanelDelegate prefsPanelDidChangeFrameTo:frameRect];
}

- (BOOL)makeFirstResponder:(NSResponder *)responder {
    BOOL result = [self it_makeFirstResponderIfNotDeclined:responder callSuper:^BOOL(NSResponder *newResponse) {
        return [super makeFirstResponder:newResponse];
    }];
    if (result) {
        [self.prefsPanelDelegate responderWillBecomeFirstResponder:responder];
    }
    return result;
}

- (NSText *)fieldEditor:(BOOL)createFlag forObject:(id)object {
    if (![object isKindOfClass:[NSTextField class]]) {
        return [super fieldEditor:createFlag forObject:object];
    }
    if (createFlag && !_fieldEditor) {
        _fieldEditor = [[iTermPrefsFieldEditor alloc] initWithFrame:NSZeroRect];
        _fieldEditor.fieldEditor = YES;
        _fieldEditor.richText = NO;
    }
    return _fieldEditor;
}

@end

@interface PreferencePanel() <iTermPrefsPanelDelegate, iTermPreferencesSearchEngineResultsWindowControllerDelegate, NSSearchFieldDelegate, NSTabViewDelegate, iTermPreferencePanelSizing, NSToolbarItemValidation, NSMenuItemValidation>

@end

static iTermPreferencesSearchEngine *gSearchEngine;
// The panel whose documents gSearchEngine has. Documents for controls without a key get a new
// identifier each time a panel loads, so another panel's would be stale.
static __weak PreferencePanel *gSearchEnginePanel;

@implementation PreferencePanel {
    ProfileModel *_profileModel;
    BOOL _editCurrentSessionMode;
    IBOutlet GeneralPreferencesViewController *_generalPreferencesViewController;
    IBOutlet AppearancePreferencesViewController *_appearancePreferencesViewController;
    IBOutlet KeysPreferencesViewController *_keysViewController;
    IBOutlet ProfilePreferencesViewController *_profilesViewController;
    IBOutlet PointerPreferencesViewController *_pointerViewController;
    IBOutlet iTermAdvancedSettingsViewController *_advancedViewController;
    IBOutlet iTermShortcutsViewController *_shortcutsViewController;

    IBOutlet NSToolbar *_toolbar;
    IBOutlet NSTabView *_tabView;
    IBOutlet NSToolbarItem *_globalToolbarItem;
    IBOutlet NSTabViewItem *_globalTabViewItem;
    IBOutlet NSToolbarItem *_appearanceToolbarItem;
    IBOutlet NSTabViewItem *_appearanceTabViewItem;
    IBOutlet NSToolbarItem *_keyboardToolbarItem;
    IBOutlet NSToolbarItem *_arrangementsToolbarItem;
    IBOutlet NSTabViewItem *_keyboardTabViewItem;
    IBOutlet NSTabViewItem *_arrangementsTabViewItem;
    IBOutlet NSToolbarItem *_profilesToolbarItem;
    IBOutlet NSTabViewItem *_profilesTabViewItem;
    IBOutlet NSToolbarItem *_mouseToolbarItem;
    IBOutlet NSTabViewItem *_mouseTabViewItem;
    IBOutlet NSToolbarItem *_advancedToolbarItem;
    IBOutlet NSTabViewItem *_advancedTabViewItem;
    IBOutlet NSTabViewItem *_shortcutsTabViewItem;
    IBOutlet NSToolbarItem *_shortcutsToolbarItem;

    NSToolbarItem *_searchFieldToolbarItem;
    NSSearchToolbarItem *_bigSurSearchFieldToolbarItem;
    NSMenuItem *_showNonDefaultValuesMenuItem;
    NSDictionary<NSString *, NSString *> *_keywords;
    NSDictionary<NSString *, id<iTermSearchableViewController>> *_keywordToViewController;
    // This class is not well named. It is a view controller for the window
    // arrangements tab. It's also a singleton :(
    IBOutlet WindowArrangements *arrangements_;
    NSSize _standardSize;
    NSInteger _disableResize;
    BOOL _tmux;
    NSTimeInterval _delay;

    iTermPrefsScrim *_scrim;
    iTermPreferencesSearchEngineResultsWindowController *_serpWindowController;
    BOOL _revealingControl;
}

+ (instancetype)sharedInstance {
    if (!gSharedPreferencePanel) {
        gSharedPreferencePanel = [[PreferencePanel alloc] initWithProfileModel:[ProfileModel sharedInstance]
                                                        editCurrentSessionMode:NO];
    }
    return gSharedPreferencePanel;
}

+ (instancetype)sessionsInstance {
    if (!gSessionsPreferencePanel) {
        gSessionsPreferencePanel = [[PreferencePanel alloc] initWithProfileModel:[ProfileModel sessionsInstance]
                                                          editCurrentSessionMode:YES];
    }
    return gSessionsPreferencePanel;
}

- (BOOL)isSessionsInstance {
    return (self == [PreferencePanel sessionsInstance]);
}

- (instancetype)initWithProfileModel:(ProfileModel*)model
              editCurrentSessionMode:(BOOL)editCurrentSessionMode {
    self = [super initWithWindowNibName:@"PreferencePanel"];
    if (self) {
        _profileModel = model;

        [_toolbar setSelectedItemIdentifier:[_globalToolbarItem itemIdentifier]];

        _editCurrentSessionMode = editCurrentSessionMode;
    }
    return self;
}

- (BOOL)autoHidesHotKeyWindow {
    return NO;
}

#pragma mark - View layout

- (void)awakeFromNib {
    ITAssertWithMessage(self.isWindowLoaded, @"window not loaded in %@", NSStringFromSelector(_cmd));
    [self.window setCollectionBehavior:NSWindowCollectionBehaviorMoveToActiveSpace];
    [_toolbar setSelectedItemIdentifier:[_globalToolbarItem itemIdentifier]];

    BOOL setStyle = YES;
#if DEBUG
    if (@available(macOS 26.1, *)) {} else if (@available(macOS 26, *)) {
        setStyle = NO;
    }
#endif
    if (setStyle) {
        self.window.toolbarStyle = NSWindowToolbarStylePreference;
    }

    _globalToolbarItem.image = [NSImage it_imageForSymbolName:SFSymbolGetString(SFSymbolGearshape) accessibilityDescription:NSLocalizedStringWithDefaultValue(@"PreferencePanel.ToolbarGeneral", nil, [NSBundle mainBundle], @"General", @"Accessibility description for the General settings toolbar item")];
    _appearanceToolbarItem.image = [NSImage it_imageForSymbolName:SFSymbolGetString(SFSymbolEye) accessibilityDescription:NSLocalizedStringWithDefaultValue(@"PreferencePanel.ToolbarAppearance", nil, [NSBundle mainBundle], @"Appearance", @"Accessibility description for the Appearance settings toolbar item")];
    _keyboardToolbarItem.image = [NSImage it_imageForSymbolName:SFSymbolGetString(SFSymbolKeyboard) accessibilityDescription:NSLocalizedStringWithDefaultValue(@"PreferencePanel.ToolbarKeys", nil, [NSBundle mainBundle], @"Keys", @"Accessibility description for the Keys settings toolbar item")];
    _arrangementsToolbarItem.image = [NSImage it_imageForSymbolName:SFSymbolGetString(SFSymbolMacwindowOnRectangle) accessibilityDescription:NSLocalizedStringWithDefaultValue(@"PreferencePanel.ToolbarArrangements", nil, [NSBundle mainBundle], @"Arrangements", @"Accessibility description for the Arrangements settings toolbar item")];
    _profilesToolbarItem.image = [NSImage it_imageForSymbolName:SFSymbolGetString(SFSymbolPerson) accessibilityDescription:NSLocalizedStringWithDefaultValue(@"PreferencePanel.ToolbarProfiles", nil, [NSBundle mainBundle], @"Profiles", @"Accessibility description for the Profiles settings toolbar item")];
    _mouseToolbarItem.image = [NSImage it_imageForSymbolName:SFSymbolGetString(SFSymbolCursorarrowMotionlines) accessibilityDescription:NSLocalizedStringWithDefaultValue(@"PreferencePanel.ToolbarPointer", nil, [NSBundle mainBundle], @"Pointer", @"Accessibility description for the Pointer settings toolbar item")];
    _advancedToolbarItem.image = [NSImage it_imageForSymbolName:SFSymbolGetString(SFSymbolGearshape2) accessibilityDescription:NSLocalizedStringWithDefaultValue(@"PreferencePanel.ToolbarAdvanced", nil, [NSBundle mainBundle], @"Advanced", @"Accessibility description for the Advanced settings toolbar item")];
    _shortcutsToolbarItem.image = [NSImage it_imageForSymbolName:SFSymbolGetString(SFSymbolBoltCircle) accessibilityDescription:NSLocalizedStringWithDefaultValue(@"PreferencePanel.ToolbarShortcuts", nil, [NSBundle mainBundle], @"Shortcuts", @"Accessibility description for the Shortcuts settings toolbar item")];

    _globalTabViewItem.view = _generalPreferencesViewController.view;
    _appearanceTabViewItem.view = _appearancePreferencesViewController.view;
    _keyboardTabViewItem.view = _keysViewController.view;
    _arrangementsTabViewItem.view = arrangements_.view;
    _mouseTabViewItem.view = _pointerViewController.view;
    _advancedTabViewItem.view = _advancedViewController.view;
    _shortcutsTabViewItem.view = _shortcutsViewController.view;

    _generalPreferencesViewController.preferencePanel = self;
    _appearancePreferencesViewController.preferencePanel = self;
    _keysViewController.preferencePanel = self;
    _profilesViewController.preferencePanel = self;
    _profilesViewController.tmuxSession = _tmux;
    _pointerViewController.preferencePanel = self;

    if (_editCurrentSessionMode) {
        [self layoutSubviewsForEditCurrentSessionMode];
        self.window.title = NSLocalizedStringWithDefaultValue(@"PreferencePanel.EditSessionWindowTitle", nil, [NSBundle mainBundle], @"Edit Session", @"Window title when editing the current session's settings");
    } else {
        [_toolbar setVisible:YES];
        [self resizeWindowForTabViewItem:_globalTabViewItem animated:NO];
        NSString *suiteName = [iTermUserDefaults customSuiteName];
        if (suiteName.length > 0) {
            self.window.title = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PreferencePanel.SettingsWindowTitleWithSuite", nil, [NSBundle mainBundle], @"Settings: %@", @"Settings window title including the settings suite name"), suiteName];
        } else {
            self.window.title = NSLocalizedStringWithDefaultValue(@"PreferencePanel.SettingsWindowTitle", nil, [NSBundle mainBundle], @"Settings", @"Settings window title");
        }
    }

    iTermPrefsPanel *panel = (iTermPrefsPanel *)self.window;
    panel.prefsPanelDelegate = self;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(scrimMouseUp:)
                                                 name:iTermPrefsScrimMouseUpNotification
                                               object:nil];
    BOOL addVC = YES;
#if DEBUG
    if (@available(macOS 26.1, *)) {} else if (@available(macOS 26, *)) {
        addVC = NO;
    }
#endif
    if (addVC) {
        // The window already has the size and title it opens with.
        const CGFloat maxTextWidth = [iTermDonateViewController maxTextWidthForWindowWidth:NSWidth(self.window.frame)
                                                                                     title:self.window.title];
        iTermDonateViewController *vc = [[iTermDonateViewController alloc] initWithMaxTextWidth:maxTextWidth];
        [self.window addTitlebarAccessoryViewController:vc];
    }

    if (!_editCurrentSessionMode && iTermUserDefaultsUnsavedController.allowed) {
        iTermUserDefaultsUnsavedController *unsaved = [[iTermUserDefaultsUnsavedController alloc] init];
        [self.window addTitlebarAccessoryViewController:unsaved];
    }
    if (!_editCurrentSessionMode) {
        [_profilesViewController selectDefaultProfile];
    }
}

- (void)layoutSubviewsForEditCurrentSessionMode {
    [self selectProfilesTab];
    [_profilesViewController layoutSubviewsForEditCurrentSessionMode];
    [_toolbar setVisible:NO];

    [_profilesViewController resizeWindowForCurrentTabAnimated:NO];
    [_profilesViewController didLayoutSubviewsForEditCurrentSessionMode];
}

#pragma mark - API

- (BOOL)toggleSetting:(NSString *)key {
    if (!key) {
        return NO;
    }
    if (![iTermPreferences keyHasDefaultValue:key]) {
        return NO;
    }
    [self window];
    for (NSTabViewItem *tabViewItem in _tabView.tabViewItems) {
        if ([tabViewItem.identifier isEqualToString:@"Profiles"]) {
            continue;
        }
        iTermPreferencesBaseViewController *vc = [self viewControllerForTabViewItem:tabViewItem];
        if (![vc hasControlWithKey:key]) {
            continue;
        }
        [vc tryToggleControlWithKey:key];
        break;
    }
    return YES;
}

- (BOOL)toggleProfileSetting:(NSString *)key {
    if (!key) {
        return NO;
    }
    [self window];
    if (![iTermProfilePreferences keyHasDefaultValue:key]) {
        return NO;
    }
    if (![_profilesViewController hasControlWithKey:key]) {
        return NO;
    }
    [_profilesViewController tryToggleControlWithKey:key];
    return YES;
}

- (void)configureHotkeyForProfile:(Profile *)profile {
    _profilesViewController.scope = nil;
    [self window];
    [self selectProfilesTab];
    [self run];
    [_profilesViewController openToProfileWithGuidAndEditHotKey:profile[KEY_GUID]
                                                          scope:nil];
}

- (void)selectProfilesTab {
    // We want to disable resizing when opening sessionsInstace because it
    // would resize to be way too big (leaving space for the profiles list).
    // You can also get here because you want to open prefs directly to the
    // profile tab (such as when coming from the Profiles window).
    const BOOL shouldDisableResize = [self isSessionsInstance];
    if (shouldDisableResize) {
       _disableResize++;
    }
    [_tabView selectTabViewItem:_profilesTabViewItem];
    if (shouldDisableResize) {
        _disableResize--;
    }
    [_toolbar setSelectedItemIdentifier:[_profilesToolbarItem itemIdentifier]];
}

// NOTE: Callers should invoke makeKeyAndOrderFront if they are so inclined.
- (void)openToProfileWithGuid:(NSString *)guid
             selectGeneralTab:(BOOL)selectGeneralTab
                         tmux:(BOOL)tmux
                        scope:(iTermVariableScope<iTermSessionScope> *)scope
                   showWindow:(BOOL)show {
    _tmux = tmux;
    _profilesViewController.tmuxSession = tmux;
    _profilesViewController.scope = scope;
    [self window];
    [self selectProfilesTab];
    [self runAndShow:show];
    [_profilesViewController openToProfileWithGuid:guid
                                  selectGeneralTab:selectGeneralTab
                                             scope:scope];
}

- (void)openToProfileWithGuid:(NSString *)guid
andEditComponentWithIdentifier:(NSString *)identifier
                         tmux:(BOOL)tmux
                        scope:(iTermVariableScope<iTermSessionScope> *)scope {
    _tmux = tmux;
    _profilesViewController.tmuxSession = tmux;
    _profilesViewController.scope = scope;
    [self window];
    [self selectProfilesTab];
    [self run];
    [_profilesViewController openToProfileWithGuid:guid
                    andEditComponentWithIdentifier:identifier
                                             scope:scope];
}

- (void)openToProfileWithGuid:(NSString *)guid
                          key:(NSString *)key {
    _tmux = NO;
    _profilesViewController.tmuxSession = NO;
    _profilesViewController.scope = nil;
    [self window];
    [self selectProfilesTab];
    [self run];
    [_profilesViewController openToProfileWithGuid:guid];
    [self openToPreferenceWithKey:key];
}

- (void)openToPreferenceWithKey:(NSString *)key {
    [self window];
    [self buildSearchEngineIfNeeded];
    iTermPreferencesSearchDocument *document = [gSearchEngine documentWithKey:key];
    if (!document) {
        return;
    }
    [self run];
    // Let it become first responder. Then show the scrim. Becoming first responder hides the scrim.
    [self performSelector:@selector(revalDocument:) withObject:document afterDelay:0];
}

- (void)revalDocument:(iTermPreferencesSearchDocument *)document {
    [self showScrimIfNeeded];
    [self.window makeKeyAndOrderFront:nil];
    BOOL switchingTabs = NO;
    BOOL switchingInnerTabs = NO;
    [self revealDocument:document
           switchingTabs:&switchingTabs
      switchingInnerTabs:&switchingInnerTabs];
    [self fadeOutScrimAfterDelay:[self delayToWaitForTabToSwitch:switchingTabs
                                         waitForInnerTabToSwitch:switchingInnerTabs]];
}

- (NSWindow *)window {
    BOOL shouldPostWindowLoadNotification = !self.windowLoaded;
    if (!shouldPostWindowLoadNotification) {
        return [super window];
    }
    __block NSWindow *window = nil;
    // The notification is inside the interval because its observers (one per control) are
    // part of the cost of loading. They observe every panel's notification, so controls
    // belonging to other live panels add to this interval too.
    [iTermSettingsSignposts measureWindowLoad:^{
        window = [super window];
        [[NSNotificationCenter defaultCenter] postNotificationName:kPreferencePanelDidLoadNotification
                                                            object:self];
    }];
    return window;
}

- (NSWindow *)windowIfLoaded {
    if (self.isWindowLoaded) {
        return self.window;
    } else {
        return nil;
    }
}

- (WindowArrangements *)arrangements {
    return arrangements_;
}

- (void)run {
    [self runAndShow:YES];
}

- (void)runAndShow:(BOOL)show {
    [iTermSettingsSignposts measureShow:^{
        if (show) {
            [NSApp activateIgnoringOtherApps:YES];
        }
        [self window];
        [self->_generalPreferencesViewController updateEnabledState];
        [self->_profilesViewController selectFirstProfileIfNecessary];
        if (!self.window.isVisible && show) {
            [self showWindow:self];
        }
    }];
}

// Update the values in form fields to reflect the profile's state
- (void)underlyingProfileDidChange {
    [_profilesViewController refresh];
}

- (NSString *)nameForFrame {
    return [NSString stringWithFormat:@"%@Preferences", _profileModel.modelName];
}

- (NSArray<iTermSetting *> *)allSettings {
    // _tabView is nil until the window's nib loads, and not every caller loads it.
    return [_tabView.tabViewItems flatMapWithBlock:^NSArray *(__kindof NSTabViewItem *tabViewItem) {
        NSToolbarItem *toolbarItem = [self toolbarItemForTabViewItem:tabViewItem];
        iTermPreferencesBaseViewController *vc = [self viewControllerForTabViewItem:tabViewItem];
        return [vc allSettingsWithPathComponents:@[toolbarItem.label]];
    }] ?: @[];
}

#if ITERM_DEBUG
// Debug-only: walk every tab (and sub-tab) of the Settings window and report any
// control whose localized text is truncated in the current UI locale. Findings
// go to stderr via iTermSettingsTruncationChecker.
- (void)debugCheckControlTruncation {
    [self runAndShow:YES];
    NSWindow *window = self.window;

    [iTermSettingsTruncationChecker beginReport];

    // Detach the outer tab view delegate so selecting tabs doesn't trigger the
    // usual animated window resize (which would leave geometry in a transient
    // state while we measure). We drive the resize ourselves, non-animated.
    id<NSTabViewDelegate> savedDelegate = _tabView.delegate;
    _tabView.delegate = nil;
    NSTabViewItem *savedSelection = _tabView.selectedTabViewItem;

    for (NSTabViewItem *item in [_tabView.tabViewItems copy]) {
        [_tabView selectTabViewItem:item];
        NSString *topLabel = [self toolbarItemForTabViewItem:item].label ?: item.label ?: @"?";

        // The Profiles tab manages its own inner tab view and per-tab view
        // controllers, so hand it off to a dedicated helper.
        if (item == _profilesTabViewItem) {
            [_profilesViewController debugCheckControlTruncationWithTopLabel:topLabel
                                                                     window:window];
            continue;
        }

        // Size the window for this tab before measuring.
        [self resizeWindowForTabViewItem:item animated:NO];
        [window layoutIfNeeded];

        iTermPreferencesBaseViewController *vc = [self viewControllerForTabViewItem:item];
        NSTabView *inner = vc.tabView;
        if (inner != nil) {
            id<NSTabViewDelegate> savedInnerDelegate = inner.delegate;
            inner.delegate = nil;
            NSTabViewItem *savedInner = inner.selectedTabViewItem;
            for (NSTabViewItem *sub in [inner.tabViewItems copy]) {
                [inner selectTabViewItem:sub];
                [vc resizeWindowForCurrentTabAnimated:NO];
                [window layoutIfNeeded];
                NSString *subLabel = sub.label ?: @"?";
                [iTermSettingsTruncationChecker check:(sub.view ?: vc.view)
                                                 path:@[topLabel, subLabel]];
            }
            if (savedInner) {
                [inner selectTabViewItem:savedInner];
            }
            inner.delegate = savedInnerDelegate;
        } else {
            NSView *root = vc.view ?: item.view;
            if (root) {
                [iTermSettingsTruncationChecker check:root path:@[topLabel]];
            }
        }
    }

    // Restore the original selection and delegate, then put the window back to
    // the size the originally-selected tab needs. During the sweep the delegate
    // was detached, so nothing resized the window afterward; without this the
    // window is left at the size of the last (often largest) tab we visited.
    // This mirrors -tabView:didSelectTabViewItem:.
    if (savedSelection) {
        [_tabView selectTabViewItem:savedSelection];
    }
    _tabView.delegate = savedDelegate;
    if (savedSelection == _profilesTabViewItem) {
        [_profilesViewController resizeWindowForCurrentTabAnimated:NO];
    } else if (savedSelection) {
        [self resizeWindowForTabViewItem:savedSelection animated:NO];
    }
    [window layoutIfNeeded];

    [iTermSettingsTruncationChecker endReport];
}
#endif

#pragma mark - NSWindowController

- (void)windowWillLoad {
    DLog(@"Will load prefs panel from %@", [NSThread callStackSymbols]);
    // We finally set our autosave window frame name and restore the one from the user's defaults.
    [self setShouldCascadeWindows:NO];
}

- (void)windowDidLoad {
    // We shouldn't use setFrameAutosaveName: because this window controller controls two windows
    // with different frames (besides, I tried it and it doesn't work here for some reason).
    if (![(iTermPrefsPanel *)self.window haveSavedFrameForFrameWithName:self.nameForFrame]) {
        [self.window center];
    } else {
        [self.window setFrameUsingName:self.nameForFrame force:NO];
    }
}

#pragma mark - NSWindowDelegate

- (void)responderWillBecomeFirstResponder:(NSResponder *)responder {
    NSSearchField *searchField = self.searchField;
    if (responder == searchField && searchField.stringValue.length > 0) {
        [self showScrimAndSERP];
    } else if (responder != nil && !_revealingControl) {
        [self hideScrimAndSERP];
    }
}

- (void)windowDidMove:(NSNotification *)notification {
    [self.window saveFrameUsingName:self.nameForFrame];
}

- (void)windowWillClose:(NSNotification *)aNotification {
    [self.window saveFrameUsingName:self.nameForFrame];
    __typeof(self) strongSelf = self;
    if (self == gSharedPreferencePanel) {
        gSharedPreferencePanel = nil;
    } else if (self == gSessionsPreferencePanel) {
        gSessionsPreferencePanel = nil;
    }

    [strongSelf postWillCloseNotification];
    [[iTermUserDefaults userDefaults] synchronize];
}

- (void)windowDidBecomeKey:(NSNotification *)aNotification {
    [[NSNotificationCenter defaultCenter] postNotificationName:kNonTerminalWindowBecameKeyNotification
                                                        object:nil
                                                      userInfo:nil];
}

- (void)postWillCloseNotification {
    [[NSNotificationCenter defaultCenter] postNotificationName:kPreferencePanelWillCloseNotification
                                                        object:self];
}

- (void)updateSERPOrigin {
    NSPoint point = [self.window convertPointToScreen:[self.searchField convertPoint:NSMakePoint(0, NSHeight(self.searchField.bounds))
                                                                              toView:nil]];
    point.y -= 1;
    [_serpWindowController.window setFrameTopLeftPoint:point];
}

#pragma mark - Handle calls to current first responder

// Shell>Close
- (void)closeCurrentSession:(id)sender {
    [self close];
}

// Shell>Close Terminal Window
- (void)closeWindow:(id)sender {
    [self close];
}

- (void)close {
    [self postWillCloseNotification];
    [super close];
}

#pragma mark - IBActions

- (IBAction)showGlobalTabView:(id)sender {
    [self hideScrimAndSERP];
    [_tabView selectTabViewItem:_globalTabViewItem];
}

- (IBAction)showAppearanceTabView:(id)sender {
    [self hideScrimAndSERP];
    [_tabView selectTabViewItem:_appearanceTabViewItem];
}

- (IBAction)showProfilesTabView:(id)sender {
    [self hideScrimAndSERP];
    [_tabView selectTabViewItem:_profilesTabViewItem];
}

- (IBAction)showKeyboardTabView:(id)sender {
    [self hideScrimAndSERP];
    [_tabView selectTabViewItem:_keyboardTabViewItem];
}

- (IBAction)showArrangementsTabView:(id)sender {
    [self hideScrimAndSERP];
    [_tabView selectTabViewItem:_arrangementsTabViewItem];
}

- (IBAction)showMouseTabView:(id)sender {
    [self hideScrimAndSERP];
    [_tabView selectTabViewItem:_mouseTabViewItem];
}

- (IBAction)showAdvancedTabView:(id)sender {
    [self hideScrimAndSERP];
    [_tabView selectTabViewItem:_advancedTabViewItem];
}

- (IBAction)showShortcutsTabView:(id)sender {
    [self hideScrimAndSERP];
    [_tabView selectTabViewItem:_shortcutsTabViewItem];
}

#pragma mark - NSToolbarDelegate and ToolbarItemValidation

- (BOOL)validateToolbarItem:(NSToolbarItem *)theItem {
    return YES;
}

- (NSSearchToolbarItem *)bigSurSearchFieldToolbarItem {
    if (!_bigSurSearchFieldToolbarItem) {
        _bigSurSearchFieldToolbarItem = [[NSSearchToolbarItem alloc] initWithItemIdentifier:iTermPreferencePanelSearchFieldToolbarItemIdentifier];
        _bigSurSearchFieldToolbarItem.label = @"";
        // Prevent the search field from expanding when focused, which shifts toolbar icons.
        _bigSurSearchFieldToolbarItem.preferredWidthForSearchField = 180;
        _bigSurSearchFieldToolbarItem.searchField.delegate = self;

        // Workaround for macOS 26 search field bugs. Issue 12708. See
        // iTermPrefsSearchFieldCell for details.
        if (@available(macOS 27, *)) {
            // Presumably fixed in macOS 27.
        } else if (@available(macOS 26, *)) {
            // Copy the existing cell and replace it with our subclass. The archiver
            // round-trip alone fixes the vertical centering of the text and glyphs.
            NSSearchFieldCell *originalCell = _bigSurSearchFieldToolbarItem.searchField.cell;
            NSData *archivedCell = [NSKeyedArchiver archivedDataWithRootObject:originalCell
                                                         requiringSecureCoding:NO
                                                                         error:nil];
            NSKeyedUnarchiver *unarchiver = [[NSKeyedUnarchiver alloc] initForReadingFromData:archivedCell error:nil];
            unarchiver.requiresSecureCoding = NO;
            [unarchiver setClass:[iTermPrefsSearchFieldCell class] forClassName:NSStringFromClass([NSSearchFieldCell class])];
            NSSearchFieldCell *newCell = [unarchiver decodeObjectForKey:NSKeyedArchiveRootObjectKey];
            _bigSurSearchFieldToolbarItem.searchField.cell = newCell;

            if (@available(macOS 26.5.1, *)) {
                // The system focus ring works again; let it draw normally.
            } else {
                // The system focus ring is broken on 26.2 (FB21919006); suppress it
                // so the custom ring in -[iTermPrefsSearchFieldCell drawWithFrame:]
                // is the only one shown.
                _bigSurSearchFieldToolbarItem.searchField.focusRingType = NSFocusRingTypeNone;
            }
        }

        [self updateSearchOptionsMenu];
    }
    return _bigSurSearchFieldToolbarItem;
}

- (void)updateSearchOptionsMenu {
    if (!_bigSurSearchFieldToolbarItem) {
        // It's built with the search field.
        return;
    }
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Search Options"];
    NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PreferencePanel.ShowIndicatorsForNonDefaultValues", nil, [NSBundle mainBundle], @"Show indicators for non-default values", @"Search options menu item to show indicators for non-default values")
                                                      action:@selector(toggleIndicateNonDefaultValues:)
                                               keyEquivalent:@""];
    menuItem.target = self;
    menuItem.state = NSControlStateValueOff;
    [menu addItem:menuItem];
    _showNonDefaultValuesMenuItem = menuItem;

    // Back to the new Settings window, for those who've used it. Edit Session follows Settings.
    if (!_editCurrentSessionMode && iTermSettingsRouter.offersNewWindow) {
        [menu addItem:[NSMenuItem separatorItem]];
        NSMenuItem *switchItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"Settings.Window.UseNewSettings", nil, [NSBundle mainBundle], @"Use New Settings", @"Menu item in the classic Settings window's search menu that switches to the new Settings window")
                                                            action:@selector(switchToNewSettingsWindow:)
                                                     keyEquivalent:@""];
        switchItem.target = self;
        [menu addItem:switchItem];
    }
    DLog(@"Search options menu has %@ items", @(menu.numberOfItems));
    _bigSurSearchFieldToolbarItem.searchField.searchMenuTemplate = menu;
}

- (void)switchToNewSettingsWindow:(id)sender {
    [iTermSettingsRouter switchToNewWindow];
}

- (void)toggleIndicateNonDefaultValues:(id)sender {
    [iTermPreferences setBool:![iTermPreferences boolForKey:kPreferenceKeyIndicateNonDefaultValues]
                       forKey:kPreferenceKeyIndicateNonDefaultValues];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermPreferencesDidToggleIndicateNonDefaultValues
                                                        object:nil];
}

// Settings is a panel, so the terminal window behind it stays main. Without this, Edit > Find >
// Find… fell through to the main window and opened the terminal's find bar.
- (BOOL)canFocusSearchFieldForFindPanelAction:(id)sender {
    if ([sender respondsToSelector:@selector(tag)] &&
        [sender tag] != NSFindPanelActionShowFindPanel) {
        return NO;
    }
    NSSearchField *searchField = self.searchField;
    return searchField != nil && searchField.window == self.window;
}

- (IBAction)performFindPanelAction:(id)sender {
    if (![self canFocusSearchFieldForFindPanelAction:sender]) {
        DLog(@"Ignore find panel action from %@", sender);
        return;
    }
    NSSearchField *searchField = self.searchField;
    NSText *editor = [NSText castFrom:self.window.firstResponder];
    if (editor && editor.delegate == (id)searchField) {
        // Already editing the search field. Refocusing would end and restart editing.
        [editor selectAll:nil];
        return;
    }
    [self.window makeFirstResponder:searchField];
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    if (menuItem.action == @selector(toggleIndicateNonDefaultValues:)) {
        menuItem.state = [iTermPreferences boolForKey:kPreferenceKeyIndicateNonDefaultValues] ? NSControlStateValueOn: NSControlStateValueOff;
        return YES;
    }
    if (menuItem.action == @selector(performFindPanelAction:)) {
        return [self canFocusSearchFieldForFindPanelAction:menuItem];
    }
    return YES;
}

- (NSArray *)orderedToolbarIdentifiersExcludingSearch:(BOOL)excludesSearch {
    if (!_globalToolbarItem) {
        return @[];
    }
    if (!_searchFieldToolbarItem) {
        [self createSearchField];
    }
    NSArray *result = @[ [_globalToolbarItem itemIdentifier],
                         [_appearanceToolbarItem itemIdentifier],
                         [_profilesToolbarItem itemIdentifier],
                         [_keyboardToolbarItem itemIdentifier],
                         [_arrangementsToolbarItem itemIdentifier],
                         [_mouseToolbarItem itemIdentifier],
                         [_shortcutsToolbarItem itemIdentifier],
                         [_advancedToolbarItem itemIdentifier],
                         NSToolbarFlexibleSpaceItemIdentifier,
                         [_searchFieldToolbarItem itemIdentifier] ];
    if (excludesSearch) {
        result = [result subarrayWithRange:NSMakeRange(0, [result count] - 2)];
    }
    return result;
}

- (void)createSearchField {
    _searchFieldToolbarItem = self.bigSurSearchFieldToolbarItem;
}

- (NSDictionary *)toolbarIdentifierToItemDictionary {
    if (!_globalToolbarItem) {
        return @{};
    }
    if (!_searchFieldToolbarItem) {
        [self createSearchField];
    }
    NSDictionary *dict =
    @{ [_globalToolbarItem itemIdentifier]: _globalToolbarItem,
       [_appearanceToolbarItem itemIdentifier]: _appearanceToolbarItem,
       [_profilesToolbarItem itemIdentifier]: _profilesToolbarItem,
       [_keyboardToolbarItem itemIdentifier]: _keyboardToolbarItem,
       [_arrangementsToolbarItem itemIdentifier]: _arrangementsToolbarItem,
       [_mouseToolbarItem itemIdentifier]: _mouseToolbarItem,
       [_shortcutsToolbarItem itemIdentifier]: _shortcutsToolbarItem,
       [_advancedToolbarItem itemIdentifier]: _advancedToolbarItem,
       _searchFieldToolbarItem.itemIdentifier: _searchFieldToolbarItem };
    return dict;
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
     itemForItemIdentifier:(NSString *)itemIdentifier
 willBeInsertedIntoToolbar:(BOOL)flag {
    if (!flag) {
        return nil;
    }
    NSDictionary *theDict = [self toolbarIdentifierToItemDictionary];
    return theDict[itemIdentifier];
}

- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self orderedToolbarIdentifiersExcludingSearch:NO];
}

- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return [self orderedToolbarIdentifiersExcludingSearch:NO];
}

- (NSArray *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar {
    return [self orderedToolbarIdentifiersExcludingSearch:YES];
}

#pragma mark - Hotkey Window

// This is used by iTermHotKeyController to not activate the hotkey while the field for typing
// the hotkey into is the first responder.
- (iTermShortcutInputView *)hotkeyField {
    return _keysViewController.hotkeyField;
}

#pragma mark - Accessors

- (NSString *)currentProfileGuid {
    return [_profilesViewController selectedProfile][KEY_GUID];
}

#pragma mark - ProfilePreferencesViewControllerDelegate

- (ProfileModel *)profilePreferencesModel {
    return _profileModel;
}

#pragma mark - NSTabViewDelegate

- (NSToolbarItem *)toolbarItemForTabViewItem:(NSTabViewItem *)tabViewItem {
    if (tabViewItem == _globalTabViewItem) {
        return _globalToolbarItem;
    }
    if (tabViewItem == _appearanceTabViewItem) {
        return _appearanceToolbarItem;
    }
    if (tabViewItem == _keyboardTabViewItem) {
        return _keyboardToolbarItem;
    }
    if (tabViewItem == _arrangementsTabViewItem) {
        return _arrangementsToolbarItem;
    }
    if (tabViewItem == _profilesTabViewItem) {
        return _profilesToolbarItem;
    }
    if (tabViewItem == _mouseTabViewItem) {
        return _mouseToolbarItem;
    }
    if (tabViewItem == _shortcutsTabViewItem) {
        return _shortcutsToolbarItem;
    }
    if (tabViewItem == _advancedTabViewItem) {
        return _advancedToolbarItem;
    }
    return nil;
}

- (NSTabViewItem *)tabViewItemForViewController:(id)viewController {
    if (viewController == _generalPreferencesViewController) {
        return _globalTabViewItem;
    }
    if (viewController == _appearancePreferencesViewController) {
        return _appearanceTabViewItem;
    }
    if (viewController == _keysViewController) {
        return _keyboardTabViewItem;
    }
    if (viewController == arrangements_) {
        return _arrangementsTabViewItem;
    }
    if (viewController == _profilesViewController ||
        [_profilesViewController hasViewController:viewController]) {
        return _profilesTabViewItem;
    }
    if (viewController == _pointerViewController) {
        return _mouseTabViewItem;
    }
    if (viewController == _shortcutsViewController) {
        return _shortcutsTabViewItem;
    }
    if (viewController == _advancedViewController) {
        return _advancedTabViewItem;
    }
    return nil;
}

- (iTermPreferencesBaseViewController *)viewControllerForTabViewItem:(NSTabViewItem *)tabViewItem {
    if (tabViewItem == _globalTabViewItem) {
        return _generalPreferencesViewController;
    }
    if (tabViewItem == _appearanceTabViewItem) {
        return _appearancePreferencesViewController;
    }
    if (tabViewItem == _keyboardTabViewItem) {
        return _keysViewController;
    }
    if (tabViewItem == _arrangementsTabViewItem) {
        // TODO: the arrangements vc doesn't have the right superclass
        return nil;
    }
    if (tabViewItem == _profilesTabViewItem) {
        return _profilesViewController;
    }
    if (tabViewItem == _mouseTabViewItem) {
        return _pointerViewController;
    }
    if (tabViewItem == _shortcutsTabViewItem) {
        return _shortcutsViewController;
    }
    if (tabViewItem == _advancedTabViewItem) {
        // TODO: the advanced vc doesn't have the right superclass
        return nil;
    }
    return nil;
}

- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)tabViewItem {
    if (tabViewItem == _profilesTabViewItem) {
        if (_disableResize == 0) {
            [_profilesViewController resizeWindowForCurrentTabAnimated:YES];
        }
        return;
    }

    [self resizeWindowForTabViewItem:tabViewItem animated:YES];
    [_profilesViewController invalidateSavedSize];
}

- (void)tabView:(NSTabView *)tabView willSelectTabViewItem:(NSTabViewItem *)tabViewItem {
    [[self viewControllerForTabViewItem:[tabView selectedTabViewItem]] willDeselectTab];
}

- (void)resizeWindowForTabViewItem:(NSTabViewItem *)tabViewItem animated:(BOOL)animated {
    iTermPreferencesBaseViewController *viewController = [self viewControllerForTabViewItem:tabViewItem];
    if (viewController.tabView != nil) {
        [viewController resizeWindowForCurrentTabAnimated:animated];
        return;
    }

    iTermSizeRememberingView *theView = (iTermSizeRememberingView *)tabViewItem.view;
    [theView resetToOriginalSize];
    NSRect rect = self.window.frame;
    NSPoint topLeft = rect.origin;
    topLeft.y += rect.size.height;
    NSSize size = [tabViewItem.view frame].size;
    rect.size = size;
    rect.size.height += 87;
    rect.size.width += 26;
    rect.origin = topLeft;
    rect.origin.y -= rect.size.height;
    rect.size.width = MAX([self preferencePanelMinimumWidth], rect.size.width);
    [[self window] setFrame:rect display:YES animate:animated];
}

#pragma mark - NSSearchFieldDelegate

- (NSSearchField *)searchField {
    if (self.bigSurSearchFieldToolbarItem) {
        return self.bigSurSearchFieldToolbarItem.searchField;
    }
    return (NSSearchField *)_searchFieldToolbarItem.view;
}

- (void)controlTextDidChange:(NSNotification *)obj {
    NSSearchField *searchField = self.searchField;
    if (searchField.stringValue.length == 0) {
        [self hideScrimAndSERP];
    } else {
        [self showScrimAndSERP];
    }
    _serpWindowController.documents = [self searchResults];
}

- (NSArray<id<iTermSearchableViewController>> *)searchableViewControllers {
    return @[_generalPreferencesViewController,
             _appearancePreferencesViewController,
             _keysViewController,
             _profilesViewController,
             _pointerViewController,
             _advancedViewController,
             _shortcutsViewController];
}

- (void)buildSearchEngineIfNeeded {
    if (gSearchEngine && gSearchEnginePanel == self) {
        return;
    }
    gSearchEnginePanel = self;
    [iTermSettingsSignposts measureBuildSearchIndex:^{
        gSearchEngine = [[iTermPreferencesSearchEngine alloc] init];

        for (id<iTermSearchableViewController> viewController in self.searchableViewControllers) {
            for (iTermPreferencesSearchDocument *doc in [viewController searchableViewControllerDocuments]) {
                [gSearchEngine addDocumentToIndex:doc];
            }
        }
    }];
}

- (ProfileType)currentProfileType {
    NSString *guid = [self currentProfileGuid];
    Profile *profile = [_profileModel bookmarkWithGuid:guid] ?: [_profileModel defaultProfile];
    return profile.profileType ?: ProfileTypeAll;
}

- (NSArray<iTermPreferencesSearchDocument *> *)searchDocumentsMatchingQuery:(NSString *)query
                                                        allowedProfileTypes:(ProfileType)profileTypes {
    [self window];
    [self buildSearchEngineIfNeeded];
    return [gSearchEngine documentsMatchingQuery:query allowedProfileTypes:profileTypes];
}

- (NSWindowController *)bulkCopyControllerForProfileWithGuid:(NSString *)guid {
    [self window];
    return [_profilesViewController bulkCopyControllerForProfileWithGuid:guid allCategories:YES];
}

- (NSArray<iTermPreferencesSearchDocument *> *)allSearchDocuments {
    [self window];
    return [self.searchableViewControllers flatMapWithBlock:^NSArray *(id<iTermSearchableViewController> vc) {
        return [vc searchableViewControllerDocuments];
    }];
}

- (NSArray<iTermPreferencesSearchDocument *> *)searchResults {
    [self buildSearchEngineIfNeeded];
    return [gSearchEngine documentsMatchingQuery:self.searchField.stringValue
                             allowedProfileTypes:self.currentProfileType];
}

- (void)controlTextDidEndEditing:(NSNotification *)obj {
    [self hideScrimAndSERP];
}

- (void)controlTextDidBeginEditing:(NSNotification *)obj {
    [self showScrimAndSERP];
}

- (void)hideScrimAndSERP {
    [_serpWindowController close];
    _serpWindowController = nil;
    [_scrim removeFromSuperview];
    _scrim = nil;
}

- (void)showScrimAndSERP {
    [self showScrimIfNeeded];
    if (_serpWindowController) {
        return;
    }
    [_serpWindowController close];
    _serpWindowController = [[iTermPreferencesSearchEngineResultsWindowController alloc] initWithWindowNibName:@"iTermPreferencesSearchEngineResultsWindowController"];
    _serpWindowController.delegate = self;
    [self updateSERPOrigin];
    [self.window addChildWindow:_serpWindowController.window
                        ordered:NSWindowAbove];
    _serpWindowController.documents = [self searchResults];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
    if (commandSelector == @selector(moveDown:)) {
        [_serpWindowController moveDown:nil];
        return YES;
    } else if (commandSelector == @selector(moveUp:)) {
        [_serpWindowController moveUp:nil];
        return YES;
    } else if (commandSelector == @selector(insertNewline:)) {
        [_serpWindowController insertNewline:nil];
        return YES;
    }
    return NO;
}

#pragma mark - iTermPrefsPanelDelegate

- (void)prefsPanelDidChangeFrameTo:(NSRect)newFrame {
    [self updateSERPOrigin];
    [_scrim setNeedsDisplay:YES];
}

#pragma mark - iTermPreferencesSearchEngineResultsWindowControllerDelegate

- (void)selectTabViewItem:(NSTabViewItem *)tabViewItem {
    [_tabView selectTabViewItem:tabViewItem];
    NSToolbarItem *item = [self toolbarItemForTabViewItem:tabViewItem];
    [_toolbar setSelectedItemIdentifier:item.itemIdentifier];
}

- (void)selectTabForViewController:(id<iTermSearchableViewController>)viewController {
    NSTabViewItem *tabViewItem = [self tabViewItemForViewController:viewController];
    if (tabViewItem) {
        [self selectTabViewItem:tabViewItem];
        return;
    }
    if ([viewController isKindOfClass:[iTermProfilePreferencesBaseViewController class]]) {
        [self selectTabViewItem:_profilesTabViewItem];
        if (_profilesViewController.selectedProfile == nil) {
            [_profilesViewController openToProfileWithGuid:[[ProfileModel sharedInstance] defaultProfile][KEY_GUID]
                                          selectGeneralTab:NO
                                                     scope:nil];
        }
    }
}

- (id<iTermSearchableViewController>)viewControllerForDocumentOwnerIdentifier:(NSString *)ownerIdentifier {
    [self window];
    for (id<iTermSearchableViewController> vc in [self searchableViewControllers]) {
        if ([vc.documentOwnerIdentifier isEqualToString:ownerIdentifier]) {
            return vc;
        }
    }
    return [_profilesViewController viewControllerWithOwnerIdentifier:ownerIdentifier];
}

- (BOOL)revealDocument:(iTermPreferencesSearchDocument *)document
         switchingTabs:(out BOOL *)switchingTabsOut
    switchingInnerTabs:(out BOOL *)switchingInnerTabsOut {
    _scrim.cutoutView = nil;
    id<iTermSearchableViewController> viewController = [self viewControllerForDocumentOwnerIdentifier:document.ownerIdentifier];
    if (!viewController) {
        return NO;
    }
    NSTabViewItem *tabViewItemBefore = _tabView.selectedTabViewItem;
    [self selectTabForViewController:viewController];
    const BOOL waitForTabToSwitch = (tabViewItemBefore != _tabView.selectedTabViewItem);
    BOOL waitForInnerTabToSwitch = NO;
     [self showScrimIfNeeded];
    // Revealing can cause a first responder change which removes the scrim, so note that we shouldn't do that.
    _revealingControl = YES;
    if ([viewController isKindOfClass:[iTermProfilePreferencesBaseViewController class]]) {
        [_profilesViewController switchProfilesIfNeededToRevealDocument:document];
    }
    _scrim.cutoutView = [viewController searchableViewControllerRevealItemForDocument:document
                                                                             forQuery:self.searchField.stringValue
                                                                        willChangeTab:&waitForInnerTabToSwitch];
    _revealingControl = NO;
    if (switchingTabsOut) {
        *switchingTabsOut = waitForTabToSwitch;
    }
    if (switchingInnerTabsOut) {
        *switchingInnerTabsOut = waitForInnerTabToSwitch;
    }
    return YES;
}

- (NSTimeInterval)delayToWaitForTabToSwitch:(BOOL)waitForTabToSwitch
                    waitForInnerTabToSwitch:(BOOL)waitForInnerTabToSwitch {
    if (waitForTabToSwitch || (!waitForTabToSwitch && waitForInnerTabToSwitch)) {
        return 2;
    }
    return 1;
}

- (void)preferencesSearchEngineResultsDidSelectDocument:(iTermPreferencesSearchDocument *)document {
    BOOL waitForTabToSwitch = NO;
    BOOL waitForInnerTabToSwitch = NO;
    if (![self revealDocument:document
                switchingTabs:&waitForTabToSwitch
           switchingInnerTabs:&waitForInnerTabToSwitch]) {
        return;
    }
    _delay = [self delayToWaitForTabToSwitch:waitForTabToSwitch
                     waitForInnerTabToSwitch:waitForInnerTabToSwitch];
}

- (NSTabViewItem *)innerTabViewItem {
    return [self viewControllerForTabViewItem:_tabView.selectedTabViewItem].tabView.selectedTabViewItem;
}

- (void)fadeOutScrimAfterDelay:(NSTimeInterval)delay {
    NSView *scrim = _scrim;
    self->_scrim = nil;
    [self.window makeFirstResponder:nil];
    [NSView animateWithDuration:0.5
                          delay:delay
                     animations:^{
                         scrim.animator.alphaValue = 0;
                     }
                     completion:^(BOOL finished) {
                         [scrim removeFromSuperview];
                     }];
}

- (void)preferencesSearchEngineResultsDidActivateDocument:(iTermPreferencesSearchDocument *)document {
    [self fadeOutScrimAfterDelay:_delay];
}

#pragma mark - Scrim

- (void)showScrimIfNeeded {
    if (_scrim) {
        return;
    }
    _scrim = [[iTermPrefsScrim alloc] init];
    _scrim.frame = self.window.contentView.bounds;
    _scrim.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [self.window.contentView addSubview:_scrim];
}

- (void)scrimMouseUp:(NSNotification *)notification {
    [self.window makeFirstResponder:nil];
}

#pragma mark - iTermPreferencePanelSizing

- (CGFloat)preferencePanelMinimumWidth {
    return iTermPreferencePanelGetWindowMinimumWidth(_editCurrentSessionMode);
}

@end

@interface iTermPreferencesPanelRootView: NSView
@end

@implementation iTermPreferencesPanelRootView

// Some day when support for macOS 15 is dropped, remove this and nudge everything around.
- (BOOL)prefersCompactControlSizeMetrics {
    return YES;
}
@end
