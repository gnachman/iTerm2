#import "PseudoTerminal+Private.h"
#import "PseudoTerminal+TouchBar.h"
#import "PseudoTerminal+WindowStyle.h"
#import "PseudoTerminal.h"

#import "CapturedOutput.h"
#import "ColorsMenuItemView.h"
#import "Coprocess.h"
#import "FutureMethods.h"
#import "FutureMethods.h"
#import "ITAddressBookMgr.h"
#import "MovePaneController.h"
#import "NSAppearance+iTerm.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSDate+iTerm.h"
#import "NSEvent+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSScreen+iTerm.h"
#import "NSScreen+iTerm.h"
#import "NSScroller+iTerm.h"
#import "NSSet+iTerm.h"
#import "NSStringITerm.h"
#import "NSView+RecursiveDescription.h"
#import "NSView+iTerm.h"
#import "NSWindow+PSM.h"
#import "NSWindow+iTerm.h"
#import "NSWorkspace+iTerm.h"
#import "PSMCachedTitle.h"
#import "PSMDarkHighContrastTabStyle.h"
#import "PSMDarkTabStyle.h"
#import "PSMLightHighContrastTabStyle.h"
#import "PSMMinimalTabStyle.h"
#import "PSMTabDragAssistant.h"
#import "PSMTabStyle.h"
#import "PSMYosemiteTabStyle.h"
#import "PTYScrollView.h"
#import "PTYSession.h"
#import "PTYSession.h"
#import "PTYTab.h"
#import "PTYTabView.h"
#import "PTYTask.h"
#import "PTYTextView+ARC.h"
#import "PTYTextView.h"
#import "PTYWindow.h"
#import "PasteboardHistory.h"
#import "PopupModel.h"
#import "PseudoTerminalRestorer.h"
#import "SessionView.h"
#import "TmuxControllerRegistry.h"
#import "TmuxDashboardController.h"
#import "TmuxLayoutParser.h"
#import "ToolCapturedOutputView.h"
#import "ToolCommandHistoryView.h"
#import "ToolDirectoriesView.h"
#import "VT100RemoteHost.h"
#import "VT100Screen.h"
#import "VT100ScreenMutableState.h"
#import "VT100ScreenMutableState+Resizing.h"
#import "VT100Terminal.h"
#import "iTermExpressionParser.h"
#import "iTerm.h"
#import "iTermAPIHelper.h"
#import "iTermAboutWindow.h"
#import "iTermAdjustFontSizeHelper.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermModalSheetRunner.h"
#import "iTermAnnouncementView.h"
#import "iTermApplication.h"
#import "iTermApplicationDelegate.h"
#import "iTermBroadcastInputHelper.h"
#import "iTermBroadcastPasswordHelper.h"
#import "iTermBuiltInFunctions.h"
#import "iTermColorPresets.h"
#import "iTermCommandHistoryCommandUseMO+Additions.h"
#import "iTermCommandHistoryEntryMO+Additions.h"
#import "iTermController.h"
#import "iTermEncoderAdapter.h"
#import "iTermExpressionEvaluator.h"
#import "iTermFindCursorView.h"
#import "iTermFindDriver.h"
#import "iTermFontPanel.h"
#import "iTermFunctionCallTextFieldDelegate.h"
#import "iTermGraphEncoder.h"
#import "iTermHotKeyController.h"
#import "iTermHotKeyMigrationHelper.h"
#import "iTermImageView.h"
#import "iTermInstantReplayWindowController.h"
#import "iTermKeyMappings.h"
#import "iTermMenuBarObserver.h"
#import "iTermMetalDriver.h"
#import "iTermNotificationCenter.h"
#import "iTermNotificationController.h"
#import "iTermObject.h"
#import "iTermOrderEnforcer.h"
#import "iTermPasswordManagerWindowController.h"
#import "iTermPreferences.h"
#import "iTermProfilePreferences.h"
#import "iTermProfilesWindowController.h"
#import "iTermPromptOnCloseReason.h"
#import "iTermQuickLookController.h"
#import "iTermRateLimitedUpdate.h"
#import "iTermRecordingCodec.h"
#import "iTermRestorableStateController.h"
#import "iTermRootTerminalView.h"
#import "iTermSavePanel.h"
#import "iTermScriptFunctionCall.h"
#import "iTermSecureKeyboardEntryController.h"
#import "iTermSelection.h"
#import "iTermSessionFactory.h"
#import "iTermSessionLauncher.h"
#import "iTermSessionRestorationStatusProtocol.h"
#import "iTermSessionTitleBuiltInFunction.h"
#import "iTermShellHistoryController.h"
#import "iTermSquash.h"
#import "iTermSystemVersion.h"
#import "iTermTabBarControlView.h"
#import "iTermTheme.h"
#import "iTermToolSnippets.h"
#import "iTermToolbeltView.h"
#import "iTermUserDefaults.h"
#import "iTermVariableReference.h"
#import "iTermVariableScope+Session.h"
#import "iTermVariableScope+Tab.h"
#import "iTermVariableScope+Window.h"
#import "iTermVariableScope.h"
#import "iTermWarning.h"
#import "iTermWindowShortcutLabelTitlebarAccessoryViewController.h"
#include "iTermFileDescriptorClient.h"
#import <QuartzCore/QuartzCore.h>
#include <unistd.h>

#import "iTerm2SharedARC-Swift.h"

// Declared here rather than in PseudoTerminal+Private.h because the generated
// Swift header cannot be imported from a header that the bridging header pulls in.
@interface PseudoTerminal () <iTermTabViewReplacementProviding, iTermWindowLocationLockControllerDelegate>
@end

@class QLPreviewPanel;

NSString *const kCurrentSessionDidChange = @"kCurrentSessionDidChange";
NSString *const kTerminalWindowControllerWasCreatedNotification = @"kTerminalWindowControllerWasCreatedNotification";
NSString *const iTermDidDecodeWindowRestorableStateNotification = @"iTermDidDecodeWindowRestorableStateNotification";
NSString *const iTermTabDidChangePositionInWindowNotification = @"iTermTabDidChangePositionInWindowNotification";
NSString *const iTermSelectedTabDidChange = @"iTermSelectedTabDidChange";
NSString *const iTermWindowDidCloseNotification = @"iTermWindowDidClose";
NSString *const iTermTabDidCloseNotification = @"iTermTabDidClose";
NSString *const iTermDidCreateTerminalWindowNotification = @"iTermDidCreateTerminalWindowNotification";

// When present in an -openTabWithArrangement: options dictionary, gives the
// index at which the new tab should be inserted, overriding the automatic
// placement that otherwise honors kPreferenceKeyNewTabsOpenAtEndOfTabBar.
NSString *const iTermOpenTabArrangementInsertionIndexKey = @"iTermOpenTabArrangementInsertionIndex";

#define PtyLog DLog

// Constants for saved window arrangement key names.
NSString *const TERMINAL_ARRANGEMENT_OLD_X_ORIGIN = @"Old X Origin";
NSString *const TERMINAL_ARRANGEMENT_OLD_Y_ORIGIN = @"Old Y Origin";
NSString *const TERMINAL_ARRANGEMENT_OLD_WIDTH = @"Old Width";
NSString *const TERMINAL_ARRANGEMENT_OLD_HEIGHT = @"Old Height";
NSString *const TERMINAL_ARRANGEMENT_X_ORIGIN = @"X Origin";
NSString *const TERMINAL_ARRANGEMENT_Y_ORIGIN = @"Y Origin";
NSString *const TERMINAL_ARRANGEMENT_WIDTH = @"Width";
NSString *const TERMINAL_ARRANGEMENT_HEIGHT = @"Height";
NSString *const TERMINAL_ARRANGEMENT_EDGE_SPANNING_OFF = @"Edge Spanning Off";  // Deprecated. Included in window type now.
NSString *const TERMINAL_ARRANGEMENT_TABS = @"Tabs";
NSString *const TERMINAL_ARRANGEMENT_FULLSCREEN = @"Fullscreen";
NSString *const TERMINAL_ARRANGEMENT_LION_FULLSCREEN = @"LionFullscreen";
NSString *const TERMINAL_ARRANGEMENT_WINDOW_TYPE = @"Window Type";
NSString *const TERMINAL_ARRANGEMENT_WINDOW_TYPE_PERCENTAGE = @"Window Type Percentage";
NSString *const TERMINAL_ARRANGEMENT_SAVED_WINDOW_TYPE = @"Saved Window Type";  // Only relevant for fullscreen
NSString *const TERMINAL_ARRANGEMENT_SELECTED_TAB_INDEX = @"Selected Tab Index";
NSString *const TERMINAL_ARRANGEMENT_SCREEN_INDEX = @"Screen";
NSString *const TERMINAL_ARRANGEMENT_HIDE_AFTER_OPENING = @"Hide After Opening";
NSString *const TERMINAL_ARRANGEMENT_TAB_BAR_ORDER = @"Tab Bar Order";
NSString *const TERMINAL_ARRANGEMENT_TAB_BAR_SORT = @"Tab Bar Sort";
NSString *const TERMINAL_ARRANGEMENT_TAB_BAR_SORT_REVERSED = @"Tab Bar Sort Reversed";
NSString *const TERMINAL_ARRANGEMENT_DESIRED_COLUMNS = @"Desired Columns";
NSString *const TERMINAL_ARRANGEMENT_DESIRED_ROWS = @"Desired Rows";
NSString *const TERMINAL_ARRANGEMENT_DESIRED_SCREEN_HEIGHT_PERCENTAGE = @"Desired Screen Height Percentage";
NSString *const TERMINAL_ARRANGEMENT_DESIRED_SCREEN_WIDTH_PERCENTAGE = @"Desired Screen Width Percentage";
NSString *const TERMINAL_ARRANGEMENT_IS_HOTKEY_WINDOW = @"Is Hotkey Window";
NSString *const TERMINAL_ARRANGEMENT_INITIAL_PROFILE = @"Initial Profile";  // Optional
NSString *const iTermTabContentFollowedProfileGUIDKey = @"Rich Tab Content Profile GUID";
NSString *const TERMINAL_GUID = @"TerminalGuid";
NSString *const TERMINAL_ARRANGEMENT_HAS_TOOLBELT = @"Has Toolbelt";
NSString *const TERMINAL_ARRANGEMENT_HIDING_TOOLBELT_SHOULD_RESIZE_WINDOW = @"Hiding Toolbelt Should Resize Window";
NSString *const TERMINAL_ARRANGEMENT_USE_TRANSPARENCY = @"Use Transparency";
NSString *const TERMINAL_ARRANGEMENT_TOOLBELT_PROPORTIONS = @"Toolbelt Proportions";
NSString *const TERMINAL_ARRANGEMENT_TITLE_OVERRIDE = @"Title Override";
NSString *const TERMINAL_ARRANGEMENT_TOOLBELT = @"Toolbelt";
NSString *const TERMINAL_ARRANGEMENT_ARCHIVE = @"Archive";

// This is used to adjust the window's size to preserve rows x cols when the scroller style changes.
// If the window was maximized to the screen's visible frame, it will be unset to disable this behavior.
NSString *const TERMINAL_ARRANGEMENT_SCROLLER_WIDTH = @"Scroller Width";

// Only present in arrangements created by the window restoration system, not (for example) saved arrangements in the UI.
// Boolean NSNumber.
NSString *const TERMINAL_ARRANGEMENT_MINIATURIZED = @"miniaturized";
NSString *const TERMINAL_ARRANGEMENT_SIZE_LOCKED = @"Size Locked";
NSString *const TERMINAL_ARRANGEMENT_LAYOUT_LOCKED = @"Layout Locked";

static void iTermPercentageSanitize(iTermPercentage *percentage) {
    if (percentage->width >= 0) {
        if (percentage->width <= 0 || percentage->width > 100) {
            percentage->width = 100;
        }
    }
    if (percentage->height >= 0) {
        if (percentage->height <= 0 || percentage->height > 100) {
            percentage->height = 100;
        }
    }
}

typedef NS_OPTIONS(NSUInteger, iTermSuppressMakeCurrentTerminal) {
    // Allow adding a tab to make this window current, revealing it.
    iTermSuppressMakeCurrentTerminalNone = 0,

    // This is a hotkey window and restoration should not reveal it.
    iTermSuppressMakeCurrentTerminalHotkey = 1 << 0,

    // This window is being restored miniaturized and restoration should not reveal it.
    iTermSuppressMakeCurrentTerminalMiniaturized = 1 << 1,

    // This window is being created from a saved arrangement. Adding a tab should not reveal it
    // yet; it is revealed once, after all its tabs are in and its saved frame is applied. See
    // -endDeferringMakeCurrentTerminal.
    iTermSuppressMakeCurrentTerminalLoadingArrangement = 1 << 2
};

typedef NS_ENUM(int, iTermShouldHaveTitleSeparator) {
    iTermShouldHaveTitleSeparatorUninitialized = 0,
    iTermShouldHaveTitleSeparatorYes = 1,
    iTermShouldHaveTitleSeparatorNo = 2
};

@interface PseudoTerminal () <
    iTermBroadcastInputHelperDelegate,
    iTermGraphCodable,
    iTermObject,
    iTermRestorableWindowController,
    iTermTabBarControlViewDelegate,
    iTermPasswordManagerDelegate,
    iTermUniquelyIdentifiable,
    iTermWindowInitialPositionerDelegate,
    PTYTabDelegate,
    iTermRootTerminalViewDelegate,
    iTermToolbeltViewDelegate,
    NSComboBoxDelegate,
    NSFontChanging,
    NSMenuItemValidation,
    PSMMinimalTabStyleDelegate>

@property(nonatomic, assign) BOOL windowInitialized;

// Tab-group contiguity enforcement + keyboard unit reordering (defined below).
- (void)enforceTabGroupContiguityInvariant;
- (void)applyTabOrder:(NSArray<PTYTab *> *)target;
- (void)moveCurrentTabByOffset:(NSInteger)offset;
// Group drag helpers (defined below).
- (void)moveTabGroup:(NSString *)groupID
             members:(NSArray<PTYTab *> *)tabs
          toTerminal:(PseudoTerminal *)dest
             atIndex:(NSInteger)dropIndex
       parentGroupID:(NSString *)parentGroupID;
- (void)tearOffTabGroup:(NSString *)groupID
                members:(NSArray<PTYTab *> *)tabs
          atScreenPoint:(NSPoint)screenPoint;
- (PseudoTerminal *)terminalForTabBar:(PSMTabBarControl *)bar;
- (void)reorderGroupTabs:(NSArray<PTYTab *> *)tabs beforeTabViewItem:(NSTabViewItem *)anchor;

// Session ID of session that currently has an auto-command history window open
@property(nonatomic, copy) NSString *autoCommandHistorySessionGuid;
@property(nonatomic, assign) NSTimeInterval timeOfLastResize;

// Used for delaying and coalescing title changes. After a title change request
// is received the new title is stored here and a .1 second delay begins. If a
// new request is made before the timer is up this property gets changed. It is
// reset to nil after the change is made in the window.
@property(nonatomic, copy) NSString *desiredTitle;

@property(nonatomic, readonly) iTermVariables *variables;
@property(nonatomic, readonly) iTermSwiftyString *windowTitleOverrideSwiftyString;
@end

@implementation PseudoTerminal {

    // Rich tab content. The window follows the profile it was created with,
    // found by the GUID under iTermTabContentFollowedProfileGUIDKey in
    // _tabContentProfile, which also holds a copy of that profile's values
    // for when the profile no longer exists.
    NSDictionary *_tabContentProfile;
    iTermTabContentConfiguration *_tabContentConfiguration;
    // Sizing lines for collapsed tab group chips, for _tabContentConfiguration.
    NSArray<PSMTabRichLine *> *_tabGroupSizingLines;
    BOOL _tabGroupSizingLinesValid;
    // The search field atop a vertical tab bar, made when first needed.
    iTermTabBarSearchController *_tabBarSearch;
    // Selections that keep focus in the search field (see
    // -selectTabViewItemKeepingSearchFieldFocus:), and the one after the
    // selected tab is removed.
    NSInteger _tabBarSearchFieldKeepsFocus;
    // The uniqueId of the tab -tabView:didSelectTabViewItem: last saw, so a
    // tab reselected after a move isn't taken for going to a new one.
    int _uniqueIdOfTabAtLastDidSelect;
    // A hidden tab was selected during a drag, as when the only shown tab is
    // dragged out. The search ends when the drag does, if it's still hidden.
    BOOL _endTabBarSearchAfterDrag;
    // The uniqueId of a tab the user renamed during a search, or 0. Its new
    // title arrives later; if it doesn't match, the search ends then.
    int _uniqueIdOfTabRenamedDuringSearch;
    // That tab's label when it was renamed, so title updates before the new
    // title arrives are ignored.
    NSString *_labelOfTabRenamedDuringSearch;
    // The searched texts of each tab (by uniqueId) as last applied to the tab
    // bar. While the pointer is over the bar, searching uses these, so tabs
    // don't come and go under it; text changes wait until it leaves.
    NSMutableDictionary<NSNumber *, NSArray<NSString *> *> *_tabBarSearchTextSnapshot;
    // A text change waited for the pointer to leave the bar.
    BOOL _tabBarSearchTextsChangedUnderPointer;
    // The order a vertical tab bar shows tabs in (see TabBarOrder).
    iTermTabBarOrderController *_tabBarOrder;
    // The headings the sorted bar shows, by identifier, as last applied.
    NSDictionary<NSString *, iTermTabBarOrderSection *> *_tabBarOrderSections;
    // Whether the bar was last given a sorted order.
    BOOL _tabBarWasSorted;
    // Whether the bar last showed sections in place of tab groups.
    BOOL _tabBarHidTabGroups;
    // While -removeTab: runs, the tabs in the order the bar showed them when
    // it began. Terminating the closing tab's sessions clears their statuses,
    // which re-sorts the bar before the tab that replaces it is chosen.
    NSArray<PTYTab *> *_tabsInShortcutOrderBeforeRemoval;
    // An update for the order becoming unavailable is queued.
    BOOL _tabBarOrderUnavailableUpdatePending;
    BOOL _tabBarSearchFieldKeepsFocusForRemoval;
    // The tabs a swipe in progress goes among, fixed when it begins.
    NSArray<PTYTab *> *_swipeTabs;
    // Coalesces re-filtering while a search is active.
    BOOL _tabBarSearchUpdatePending;

    // Reentrancy guard for -enforceTabGroupContiguityInvariant (it reorders
    // tabs, which can funnel back through reorder plumbing).
    BOOL _enforcingTabGroupContiguity;

    // YES while -restoreTabsFromArrangement: adds tabs. The nesting-depth repair
    // runs once at the end so a bad saved arrangement is logged as such rather
    // than as a reorder that broke the rule.
    BOOL _restoringTabsFromArrangement;

    // Nonzero while a batch operation (duplicate, whole-group move/tear-off,
    // reorder) transiently selects tabs: auto-selecting a collapsed member would
    // otherwise fire -tabView:didSelectTabViewItem: and spuriously expand its
    // group mid-operation. Deferred here and enforced once when the operation
    // settles. A counter (not a BOOL) so nested suppressions compose; manage it
    // only via -performWithTabGroupAutoExpandSuppressed: so it is exception-safe.
    NSInteger _tabGroupAutoExpandSuppressionCount;

    ////////////////////////////////////////////////////////////////////////////
    // Instant Replay
    iTermInstantReplayWindowController *_instantReplayWindowController;

    // This is either 0 or 1. If 1, then a tab item is in the process of being
    // added and the tabBarControl will be shown if it is added successfully
    // if it's not currently shown.
    int tabViewItemsBeingAdded;

    ////////////////////////////////////////////////////////////////////////////
    // Miscellaneous

    // When sending input to all sessions we temporarily change the background
    // color. This stores the normal background color so we can restore to it.
    NSColor *normalBackgroundColor;

    // This prevents recursive resizing.
    BOOL _resizeInProgressFlag;

    PasteboardHistoryWindowController* pbHistoryView;
    CommandHistoryPopupWindowController *commandHistoryPopup;
    DirectoriesPopupWindowController *_directoriesPopupWindowController;
    AutocompleteView* autocompleteView;

    // Window number, used for keyboard shortcut to select a window.
    // This value is 0-based while the UI is 1-based.
    int number_;

    // True if this window was created by dragging a tab from another window.
    // Affects how its size is set when the number of tabview items changes.
    BOOL wasDraggedFromAnotherWindow_;

    // Time since 1970 of last window resize
    double lastResizeTime_;

    iTermBroadcastInputHelper *_broadcastInputHelper;
    
    NSTimeInterval findCursorStartTime_;

    // Accumulated pinch magnification amount.
    double cumulativeMag_;

    // Time of last magnification change.
    NSTimeInterval lastMagChangeTime_;

    IBOutlet NSPanel *coprocesssPanel_;
    IBOutlet NSButton *coprocessOkButton_;
    IBOutlet NSComboBox *coprocessCommand_;
    IBOutlet NSButton *coprocessIgnoreErrors_;

    NSDictionary *lastArrangement_;

    // If positive, then any window resizing that happens is driven by tmux and
    // shouldn't be reported back to tmux as a user-originated resize.
    int tmuxOriginatedResizeInProgress_;

    BOOL liveResize_;
    enum {
        iTermPostponeTmuxTabLayoutChangeStateNone = 0,
        iTermPostponeTmuxTabLayoutChangeStateFixedSizeWindow = 1,
        iTermPostponeTmuxTabLayoutChangeStateVariableSizeWindow = 2
    } postponedTmuxTabLayoutChange_;

    // Recalls if this was a hide-after-opening window.
    BOOL hideAfterOpening_;

    // After dealloc starts, the restorable state should not be updated
    // because the window's state is a shambles.
    BOOL doNotSetRestorableState_;

    // If set, then hiding the toolbelt should shrink the window by the toolbelt's width.
    BOOL hidingToolbeltShouldResizeWindow_;

    // If set, prevents hidingToolbeltShouldResizeWindow_ from getting its value inferred based on
    // the window's frame.
    BOOL hidingToolbeltShouldResizeWindowInitialized_;

    iTermTabBarAccessoryViewController *_titleBarAccessoryTabBarViewController;

    // Number of tabs since last change.
    NSInteger _previousNumberOfTabs;

    // The window restoration completion block was called but windowDidDecodeRestorableState:
    // has not yet been called.
    BOOL _expectingDecodeOfRestorableState;
    
    // Tracks number of concurrent session restoration operations for deferred loading
    NSInteger _sessionRestorationCount;

    // Used to prevent infinite reentrancy in windowDidChangeScreen:.
    BOOL _inWindowDidChangeScreen;

    iTermPasswordManagerWindowController *_passwordManagerWindowController;

    // Keeps the touch bar from updating on every keypress which is distracting.
    iTermRateLimitedIdleUpdate *_touchBarRateLimitedUpdate;
    NSString *_previousTouchBarWord;

    BOOL _windowWasJustCreated;

    iTermSessionFactory *_sessionFactory;
    BOOL _openingPopupWindow;

    // This is true if the user is dragging the window by the titlebar. It should not be set for
    // programmatic moves or moves because of disconnecting a display.
    BOOL _windowIsMoving;
    NSInteger _screenBeforeMoving;
    BOOL _constrainFrameAfterDeminiaturization;

    // Size of the last grid size shown in the transient window title, or 0,0 for never shown before.
    VT100GridSize _previousGridSize;
    // Have we started showing a transient title? If so, don't stop until time runs out.
    BOOL _lockTransientTitle;

    BOOL _windowNeedsInitialSize;

    iTermFunctionCallTextFieldDelegate *_currentTabTitleTextFieldDelegate;
    iTermVariables *_userVariables;
    iTermBuiltInFunctions *_methods;

    BOOL _anyPaneIsTransparent;
    BOOL _windowDidResize;
    iTermSuppressMakeCurrentTerminal _suppressMakeCurrentTerminal;
    // Set when adding a tab would have made this window current but
    // iTermSuppressMakeCurrentTerminalLoadingArrangement deferred it.
    BOOL _makeCurrentTerminalDeferred;
    BOOL _deallocing;
    iTermOrderEnforcer *_proxyIconOrderEnforcer;
    BOOL _restorableStateInvalid;
    BOOL _inWindowDidMove;
    NSView *_swipeContainerView;

    // Work around a macOS bug. If you set the window's appearance to light when creating a new
    // lion full screen window while a lion full screen window is key then a bogus black window
    // is created on the primary display. Issue 8842.
    BOOL _deferSetAppearance;
    BOOL _haveDesiredAppearance;
    NSAppearance *_desiredAppearance;
    CGFloat _backingScaleFactor;

    // When restoring an arrangement with lots of tabs, updating object counts is slow because it
    // adds and removes tracking rects for each tab, which its itself slow. This is an optimization
    // to only update object counts once when creating gobs of tabs at once.
    BOOL _needsUpdateTabObjectCounts;

    // A disgusting hack. This is used to twiddle the titlebar separator style to force
    // the private method _updateDividerLayoutForController:animated: to be called so that we can
    // hide the divider between the title bar and its accessory view controller.
    iTermShouldHaveTitleSeparator _previousTerminalWindowShouldHaveTitlebarSeparator;

    // When restoring a window, this keeps track of how the window's width needs to be adjusted in
    // case scrollbar style has changed since the state was saved. It can be postiive or negative.
    // The frame is modified by this amount when it is safe to do so.
    CGFloat _widthAdjustment;

    NSSize _previousScreenSize;
    CGFloat _previousScreenScaleFactor;

    NSTimeInterval _creationTime;

    // Issue 10551
    iTermTextView *_fieldEditor;
    BOOL _needsCanonicalize;

    iTermIdempotentOperationJoiner *_rightExtraJoiner;
    // Total width the window was grown by to accommodate right-gutter panels
    // (mirrors the toolbelt's hidingToolbeltShouldResizeWindow_ idea, but
    // additive since multiple panels can show/hide independently). When a
    // panel shrinks rightExtra, we undo at most this much window width — so
    // sessions that pinned the window to the screen edge don't push the
    // window away when their panel hides.
    CGFloat _rightExtraWindowGrowthDelta;
    BOOL _excursionPrevented;

    // While a tab drag is in flight every window shows its tab bar (issue 12846). These remember
    // the window as it was before the drag so it can go back to exactly that frame afterwards,
    // even if the screen kept it from growing to fit the tab bar (issue 13165).
    BOOL _sawHideTabBarSuppressedDuringDrag;
    BOOL _haveFrameBeforeTabDrag;
    NSRect _frameBeforeTabDrag;
    // The frame after the drag showed the tab bar. A change after that (e.g., dropping a lone
    // tab on the desktop moves its window) is not the drag's to undo.
    NSRect _frameAfterTabDragBegan;
    NSInteger _numberOfTabsBeforeTabDrag;
    BOOL _excursionPreventedBeforeTabDrag;

    // Whether the tab bar was visible as of the last updateTabBarControlIsTitlebarAccessory, so
    // refreshTerminal: can tell whether a settings change showed or hid it. The tab bar control's
    // hidden flag doesn't say this reliably, nor does tabBarShouldBeVisible while the tab bar is a
    // titlebar accessory.
    BOOL _tabBarWasVisibleAtLastUpdate;

}

@synthesize scope = _scope;
@synthesize variables = _variables;
@synthesize windowTitleOverrideSwiftyString = _windowTitleOverrideSwiftyString;
@synthesize tabViewItemForColorPicker = _tabViewItemForColorPicker;
@synthesize tabGroupIDForColorPicker = _tabGroupIDForColorPicker;

+ (void)registerSessionsInArrangement:(NSDictionary *)arrangement {
    for (NSDictionary *tabArrangement in arrangement[TERMINAL_ARRANGEMENT_TABS]) {
        [PTYTab registerSessionsInArrangement:tabArrangement];
    }
}

+ (Profile *)expurgatedInitialProfile:(Profile *)profile {
    // We don't care about almost all the keys in the profile, so don't waste space and privacy storing them.
    return [profile ?: @{} dictionaryKeepingOnlyKeys:@[ KEY_CUSTOM_WINDOW_TITLE,
                                                        KEY_USE_CUSTOM_WINDOW_TITLE,
                                                        KEY_DISABLE_AUTO_FRAME ]];
}

- (instancetype)initWithWindowNibName:(NSString *)windowNibName {
    self = [super initWithWindowNibName:windowNibName];
    if (self) {
        _automaticallySelectNewTabs = YES;
        _automaticallyOrderFrontNewTabs = YES;
        self.autoCommandHistorySessionGuid = nil;
    }
    return self;
}

- (instancetype)initWithSmartLayout:(BOOL)smartLayout
                         windowType:(iTermWindowType)windowType
                    savedWindowType:(iTermWindowType)savedWindowType
                         percentage:(iTermPercentage)percentage
                             screen:(int)screenNumber
                            profile:(Profile *)profile {
    return [self initWithSmartLayout:smartLayout
                          windowType:windowType
                     savedWindowType:savedWindowType
                          percentage:percentage
                              screen:screenNumber
                    hotkeyWindowType:iTermHotkeyWindowTypeNone
                             profile:profile];
}

- (instancetype)initWithSmartLayout:(BOOL)smartLayout
                         windowType:(iTermWindowType)windowType
                    savedWindowType:(iTermWindowType)savedWindowType
                         percentage:(iTermPercentage)percentage
                             screen:(int)screenNumber
                   hotkeyWindowType:(iTermHotkeyWindowType)hotkeyWindowType
                            profile:(Profile *)profile {
    self = [self initWithWindowNibName:@"PseudoTerminal"];
    ITAssertWithMessage(self, @"initWithWindowNibName returned nil");
    if (self) {
        [self finishInitializationWithSmartLayout:smartLayout
                                       windowType:windowType
                                  savedWindowType:savedWindowType
                                       percentage:percentage
                                           screen:screenNumber
                                 hotkeyWindowType:hotkeyWindowType
                                          profile:profile];
    }
    return self;
}

+ (int)screenNumberForPreferredScreenNumber:(int)screenNumber
                                 windowType:(iTermWindowType)windowType
                              defaultScreen:(NSScreen *)defaultScreen {
    if ((windowType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN ||
         windowType == WINDOW_TYPE_LION_FULL_SCREEN) &&
        screenNumber == -1) {
        NSUInteger n = [[NSScreen screens] indexOfObjectIdenticalTo:defaultScreen];
        if (n == NSNotFound) {
            RLog(@"Convert default screen to screen number: No screen matches the window's screen so using main screen");
            return 0;
        } else {
            RLog(@"Convert default screen to screen number: System chose screen %lu", (unsigned long)n);
            return n;
        }
    } else if (screenNumber == -2) {
        // Select screen with cursor.
        NSScreen *screenWithCursor = [NSScreen screenWithCursor];
        NSUInteger preference = [[NSScreen screens] indexOfObject:screenWithCursor];
        if (preference == NSNotFound) {
            preference = 0;
        }
        return preference;
    } else {
        return screenNumber;
    }
}

- (NSScreen *)anchorToScreenNumber:(int)screenNumber {
    NSScreen *screen = nil;
    if (screenNumber == -1 || screenNumber >= [[NSScreen screens] count])  {
        screen = [[self window] screen];
        RLog(@"Screen number %d is out of range [0,%d] so using 0",
             screenNumber, (int)[[NSScreen screens] count]);
        [_windowPositioner setAnchoredScreenNumber:-1];
    } else if (screenNumber >= 0) {
        RLog(@"Selecting screen number %d", screenNumber);
        screen = [[NSScreen screens] objectAtIndex:screenNumber];
        [_windowPositioner setAnchoredScreenNumber:screenNumber];
    }
    return screen;
}

- (void)finishInitializationWithSmartLayout:(BOOL)smartLayout
                                 windowType:(iTermWindowType)unsafeWindowType
                            savedWindowType:(iTermWindowType)unsafeSavedWindowType
                                 percentage:(iTermPercentage)percentage
                                     screen:(int)screenNumber
                           hotkeyWindowType:(iTermHotkeyWindowType)hotkeyWindowType
                                    profile:(Profile *)profile {
    _initialProfile = [[PseudoTerminal expurgatedInitialProfile:profile] retain];
    _tabContentProfile = [[PseudoTerminal tabContentProfileFromProfile:profile ?: @{}] retain];
    [self loadTabContentConfiguration];
    const BOOL disableAutoFrame = [_initialProfile[KEY_DISABLE_AUTO_FRAME] boolValue];
    _windowPositioner = [[iTermWindowInitialPositioner alloc] initWithScreenNumberFromFirstProfile:screenNumber
                                                                                  disableAutoFrame:disableAutoFrame
                                                                                       profileGUID:profile[KEY_GUID]
                                                                                          delegate:self];
    _locationLockController = [[iTermWindowLocationLockController alloc] initWithDelegate:self];
    _titlebarAccessoryNanny = [[iTermTitlebarAccessoryNanny alloc] init];
    _titlebarAccessoryNanny.windowController = self;
    _titlebarAccessoryNanny.defaultHeight = [self desiredTabBarHeight];
    _automaticallySelectNewTabs = YES;
    _automaticallyOrderFrontNewTabs = YES;
    _creationTime = [NSDate it_timeSinceBoot];
    const iTermWindowType windowType = iTermThemedWindowType(unsafeWindowType);
    iTermWindowType savedWindowType = iTermThemedWindowType(unsafeSavedWindowType);
    RLog(@"-[%p finishInitializationWithSmartLayout:%@ windowType:%d screen:%d hotkeyWindowType:%@ ",
         self,
         smartLayout ? @"YES" : @"NO",
         windowType,
         screenNumber,
         @(hotkeyWindowType));

    _variables = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextWindow
                                                   owner:self];
    _variables.primaryKey = iTermVariableKeyWindowID;
    _scope = [iTermVariableScope newWindowScopeWithVariables:self.variables
                                                tabVariables:[[[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextNone
                                                                                               owner:self] autorelease]];
    _userVariables = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextNone
                                                       owner:self];
    _userVariables.isUserWritable = YES;
    [_scope setValue:_userVariables forVariableNamed:@"user"];
    _proxyIconOrderEnforcer = [[iTermOrderEnforcer alloc] init];
    _toggleFullScreenModeCompletionBlocks = [[NSMutableArray alloc] init];
    _windowWasJustCreated = YES;
    _deferSetAppearance = YES;
    _sizeLocked = [iTermProfilePreferences boolForKey:KEY_LOCK_WINDOW_SIZE_AUTOMATICALLY inProfile:profile];
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf disableDeferSetAppearance];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong __typeof(self) strongSelf = [[weakSelf retain] autorelease];
        if (strongSelf != nil) {
            strongSelf->_windowWasJustCreated = NO;
        }
    });

    // Force the nib to load
    [self window];
    screenNumber = [PseudoTerminal screenNumberForPreferredScreenNumber:screenNumber
                                                             windowType:windowType
                                                          defaultScreen:[[self window] screen]];
    iTermPercentageSanitize(&percentage);
    _percentage = percentage;
    if (windowType == WINDOW_TYPE_NORMAL) {
        // If you create a window with a minimize button and the menu bar is hidden then the
        // minimize button is disabled. Currently the only window type with a miniaturize button
        // is NORMAL.
        [[iTermPresentationController sharedInstance] forceShowMenuBarAndDock];
    }
    // Force the nib to load
    [self window];
    self.windowType = windowType;
    _broadcastInputHelper = [[iTermBroadcastInputHelper alloc] init];
    _broadcastInputHelper.delegate = self;

    NSScreen *screen = [self anchorToScreenNumber:screenNumber];

    _windowSizeHelper = [[iTermTerminalWindowSizeHelper alloc] init];
    NSRect initialFrame;
    switch (windowType) {
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_MAXIMIZED:
            initialFrame = [screen visibleFrameIgnoringHiddenDock];
            break;

        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            oldFrame_ = [[self window] frame];
            // The size is just whatever was in the .xib file's window, which is silly.
            // By setting this flag, we'll use the window size necessary to hold the current
            // session's rows/columns setting when exiting fullscreen.
            oldFrameSizeIsBogus_ = YES;
            initialFrame = [self traditionalFullScreenFrameForScreen:screen];
            break;

        default:
            PtyLog(@"Unknown window type: %d", (int)windowType);
            NSLog(@"Unknown window type: %d", (int)windowType);
            // fall through
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_ACCESSORY:
            // Use the system-supplied frame which has a reasonable origin. It may
            // be overridden by smart window placement or a saved window location.
            initialFrame = [[self window] frame];
            if (_windowPositioner.isAnchoredToScreen) {
                // Move the frame to the desired screen
                NSScreen* baseScreen = [[self window] screen];
                NSPoint basePoint = [baseScreen visibleFrame].origin;
                double xoffset = initialFrame.origin.x - basePoint.x;
                double yoffset = initialFrame.origin.y - basePoint.y;
                NSPoint destPoint = [screen visibleFrame].origin;

                RLog(@"Assigned screen has origin %@, destination screen has origin %@", NSStringFromPoint(baseScreen.visibleFrame.origin),
                     NSStringFromPoint(destPoint));
                destPoint.x += xoffset;
                destPoint.y += yoffset;
                initialFrame.origin = destPoint;
                RLog(@"New initial frame is %@", NSStringFromRect(initialFrame));
                // Make sure the top-right corner of the window is on the screen too
                NSRect destScreenFrame = [screen visibleFrame];
                double xover = destPoint.x + initialFrame.size.width - (destScreenFrame.origin.x + destScreenFrame.size.width);
                double yover = destPoint.y + initialFrame.size.height - (destScreenFrame.origin.y + destScreenFrame.size.height);
                if (xover > 0) {
                    destPoint.x -= xover;
                }
                if (yover > 0) {
                    destPoint.y -= yover;
                }
                RLog(@"after adjusting top right, initial origin is %@", NSStringFromPoint(destPoint));
                [[self window] setFrameOrigin:destPoint];
            }
            break;
    }
    _windowPositioner.preferredOrigin = initialFrame.origin;

    if (savedWindowType == WINDOW_TYPE_LION_FULL_SCREEN ||
        savedWindowType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN) {
        // This is not allowed.
        savedWindowType = windowType;
        if (savedWindowType == WINDOW_TYPE_LION_FULL_SCREEN ||
            savedWindowType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN) {
            savedWindowType = iTermWindowDefaultType();
        }
        PtyLog(@"Downgraded saved window type from fullscreen to %@", @(savedWindowType));
    }
    PtyLog(@"finishInitializationWithSmartLayout - initWithContentRect");
    // create the window programmatically with appropriate style mask
    NSUInteger styleMask;
    if (windowType == WINDOW_TYPE_LION_FULL_SCREEN) {
        // We want to set the style mask to the window's non-fullscreen appearance so we're prepared
        // to exit fullscreen with the right style.
        styleMask = [PseudoTerminal styleMaskForWindowType:savedWindowType
                                           savedWindowType:savedWindowType
                                          hotkeyWindowType:hotkeyWindowType];
    } else {
        styleMask = [PseudoTerminal styleMaskForWindowType:windowType
                                           savedWindowType:savedWindowType
                                          hotkeyWindowType:hotkeyWindowType];
    }
    RLog(@"Initialize saved window type to %@", @(savedWindowType));
    _savedWindowType = savedWindowType;

    RLog(@"initWithContentRect:%@ styleMask:%d", [NSValue valueWithRect:initialFrame], (int)styleMask);
    // This is necessary to do here because the collection behavior is computed in setWindowWithWindowType,
    // and the window may become full screen thereafter. That's no good for a hotkey window.to
    _hotkeyWindowType = hotkeyWindowType;
    [self setWindowWithWindowType:windowType
                  savedWindowType:savedWindowType
           windowTypeForStyleMask:(windowType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN) ? windowType : savedWindowType
                 hotkeyWindowType:hotkeyWindowType
                     initialFrame:initialFrame];
    _backingScaleFactor = self.window.backingScaleFactor;
    _fullScreen = (windowType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN);
    _contentView =
        [[[iTermRootTerminalView alloc] initWithFrame:[self.window.contentView frame]
                                                color:[NSColor windowBackgroundColor]
                                       tabBarDelegate:self
                                             delegate:self] autorelease];
    self.window.contentView = _contentView;
    if (hotkeyWindowType == iTermHotkeyWindowTypeNone) {
        self.window.alphaValue = 1;
    } else {
        self.window.alphaValue = 0;
    }
    self.window.opaque = NO;

    normalBackgroundColor = [_contentView color];

    _resizeInProgressFlag = NO;

    hidingToolbeltShouldResizeWindow_ = NO;
    // hidingToolbeltShouldResizeWindow_ can only be set to the right value after the window's frame
    // has been established. The window is always fiddled with (e.g., adding tabs) after this call
    // returns, so we'll do it on the next spin of the runloop.
    [self performSelector:@selector(finishToolbeltInitialization) withObject:nil afterDelay:0];

    if (!smartLayout || windowType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN) {
        PtyLog(@"no smart layout or is full screen, so set layout done");
        [self.ptyWindow setLayoutDone];
    }

    [self updateTabBarStyle];
    self.window.delegate = self;
    // A window created mid-drag (e.g., by dragging a tab out) has no pre-drag frame to restore.
    _sawHideTabBarSuppressedDuringDrag = [iTermPreferences hideTabBarSuppressedDuringDrag];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateWindowNumberVisibility:)
                                                 name:kUpdateLabelsNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(refreshTerminal:)
                                                 name:kRefreshTerminalNotification
                                               object:nil];
    // A collapsed tab group's chip shows its most urgent member's icon, and
    // statuses are ranked by these priorities.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(statusPrioritiesDidChange:)
                                                 name:iTermStatusPrioritySettings.didChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(scrollerStyleDidChange:)
                                                 name:@"NSPreferredScrollerStyleDidChangeNotification"
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tmuxFontDidChange:)
                                                 name:@"kPTYSessionTmuxFontDidChange"
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(reloadBookmarks)
                                                 name:kReloadAllProfiles
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(hideToolbelt)
                                                 name:kToolbeltShouldHide
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateFullScreenTabBar:)
                                                 name:kShowFullscreenTabsSettingDidChange
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(colorPresetsDidChange:)
                                                 name:kRebuildColorPresetsMenuNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyBindingsDidChange:)
                                                 name:kKeyBindingsChangedNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(applicationDidBecomeActive:)
                                                 name:NSApplicationDidBecomeActiveNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(applicationDidResignActive:)
                                                 name:NSApplicationDidResignActiveNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(windowOcclusionDidChange:)
                                                 name:iTermWindowOcclusionDidChange
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(draggingDidBeginOrEnd:)
                                                 name:PSMTabDragDidEndNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(draggingDidBeginOrEnd:)
                                                 name:PSMTabDragDidBeginNotification
                                               object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(activeSpaceDidChange:)
                                                               name:NSWorkspaceActiveSpaceDidChangeNotification
                                                             object:nil];
    [iTermNamedMarksDidChangeNotification subscribeWithOwner:self block:^(iTermNamedMarksDidChangeNotification * _Nonnull notif) {
        if (notif.sessionGuid == nil || [notif.sessionGuid isEqualToString:weakSelf.currentSession.guid]) {
            [weakSelf refreshNamedMarks];
        }
    }];
    PtyLog(@"set window inited");
    self.windowInitialized = YES;
    useTransparency_ = [iTermProfilePreferences boolForKey:KEY_INITIAL_USE_TRANSPARENCY inProfile:profile];
    number_ = [[iTermController sharedInstance] allocateWindowNumber];
    [_scope setValue:@(number_ + 1) forVariableNamed:iTermVariableKeyWindowNumber];

    // Update the collection behavior.
    self.hotkeyWindowType = hotkeyWindowType;

    _wellFormed = YES;
    [[self window] setRestorable:YES];
    [[self window] setRestorationClass:[PseudoTerminalRestorer class]];
    self.terminalGuid = [NSString stringWithFormat:@"pty-%@", [NSString uuid]];

    if ([iTermAdvancedSettingsModel useShortcutAccessoryViewController]) {
        _shortcutAccessoryViewController =
            [[iTermWindowShortcutLabelTitlebarAccessoryViewController alloc] initWithNibName:@"iTermWindowShortcutAccessoryView"
                                                                                      bundle:[NSBundle bundleForClass:self.class]];
    }
    [self addShortcutAccessorViewControllerToTitleBarIfNeeded];
    _shortcutAccessoryViewController.ordinal = number_ + 1;
    _shortcutAccessoryViewController.titlebarStyle = [iTermWindowShortcutLabelTitlebarAccessoryViewController titlebarStyleForWindowType:self.windowType];

    RLog(@"Creating window with profile:%@", RLogRedact(profile, @"[profile]"));
    DLog(@"%@\n%@", self, [NSThread callStackSymbols]);
    if ([iTermProfilePreferences boolForKey:KEY_USE_CUSTOM_WINDOW_TITLE inProfile:profile]) {
        NSString *override = [iTermProfilePreferences stringForKey:KEY_CUSTOM_WINDOW_TITLE inProfile:profile];
        [self.scope setValue:override.length ? override : @" " forVariableNamed:iTermVariableKeyWindowTitleOverrideFormat];
    }

    [[NSNotificationCenter defaultCenter] postNotificationName:kTerminalWindowControllerWasCreatedNotification object:self];

    _windowTitleOverrideSwiftyString =
        [[iTermSwiftyString alloc] initWithScope:self.scope
                                      sourcePath:iTermVariableKeyWindowTitleOverrideFormat
                                 destinationPath:iTermVariableKeyWindowTitleOverride
                              sideEffectsAllowed:NO];
    _windowTitleOverrideSwiftyString.observer = ^NSString *(NSString * _Nonnull newValue, NSError *error) {
        if (error) {
            // Localization unneeded
            return [NSString stringWithFormat:@"🐞 %@", error.localizedDescription];
        }
        [weakSelf setWindowTitle];
        return newValue;
    };
    [self updateVariables];
    _windowNeedsInitialSize = YES;
    RLog(@"Done initializing PseudoTerminal %@", self);
}

- (void)updateVariables {
    const NSRect rect = self.window.frame;
    [_scope setValue:@[ @(rect.origin.x),
                        @(rect.origin.y),
                        @(rect.size.width),
                        @(rect.size.height) ]
    forVariableNamed:iTermVariableKeyWindowFrame];

    NSString *style = @"unknown";
    switch (_windowType) {
        case WINDOW_TYPE_NORMAL:
            style = @"normal";
            break;
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            style = @"non-native full screen";
            break;
        case WINDOW_TYPE_LION_FULL_SCREEN:
            style = @"native full screen";
            break;
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
            style = @"compact maximized";
            break;
        case WINDOW_TYPE_MAXIMIZED:
            style = @"maximized";
            break;
        case WINDOW_TYPE_TOP_PERCENTAGE:
            if (_percentage.width == 100) {
                style = @"full-width top";
            } else {
                style = @"percentage-width top";
            }
            break;
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
            if (_percentage.width == 100) {
                style = @"full-width bottom";
            } else {
                style = @"percentage-width bottom";
            }
            break;
        case WINDOW_TYPE_LEFT_PERCENTAGE:
            if (_percentage.height == 100) {
                style = @"full-height left";
            } else {
                style = @"percentage-height left";
            }
            break;
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
            if (_percentage.height == 100) {
                style = @"full-height right";
            } else {
                style = @"percentage-height right";
            }
            break;
        case WINDOW_TYPE_BOTTOM_CELLS:
            style = @"bottom";
            break;
        case WINDOW_TYPE_CENTERED:
            style = @"centered";
            break;
        case WINDOW_TYPE_COMPACT_CENTERED:
            style = @"compact centered";
            break;
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            style = @"centered without title bar";
            break;
        case WINDOW_TYPE_TOP_CELLS:
            style = @"top";
            break;
        case WINDOW_TYPE_LEFT_CELLS:
            style = @"left";
            break;
        case WINDOW_TYPE_RIGHT_CELLS:
            style = @"right";
            break;
        case WINDOW_TYPE_NO_TITLE_BAR:
            style = @"no-title-bar";
            break;
        case WINDOW_TYPE_COMPACT:
            style = @"compact";
            break;
        case WINDOW_TYPE_ACCESSORY:
            style = @"accessory";
            break;
    }
    [_scope setValue:style forVariableNamed:iTermVariableKeyWindowStyle];
}

- (void)setTerminalGuid:(NSString *)terminalGuid {
    assert(_scope);
    _scope.windowID = terminalGuid;
}

- (NSString *)terminalGuid {
    return _scope.windowID;
}

- (BOOL)isHotKeyWindow {
    return self.hotkeyWindowType != iTermHotkeyWindowTypeNone;
}

- (BOOL)isFloatingHotKeyWindow {
    return self.isHotKeyWindow && [[[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self] floats];
}

- (NSWindowCollectionBehavior)desiredWindowCollectionBehavior {
    NSWindowCollectionBehavior result = self.window.collectionBehavior;
    if (self.windowType == WINDOW_TYPE_ACCESSORY) {
        return (NSWindowCollectionBehaviorFullScreenAuxiliary |
                NSWindowCollectionBehaviorManaged |
                NSWindowCollectionBehaviorParticipatesInCycle);
    }
    if (_spaceSetting == iTermProfileJoinsAllSpaces) {
        result |= NSWindowCollectionBehaviorCanJoinAllSpaces;
    }
    switch (_hotkeyWindowType) {
        case iTermHotkeyWindowTypeNone:
            // This allows the window to enter Lion fullscreen.
            result |= NSWindowCollectionBehaviorFullScreenPrimary;
            return result;

        case iTermHotkeyWindowTypeRegular:
        case iTermHotkeyWindowTypeFloatingPanel:
        case iTermHotkeyWindowTypeFloatingWindow: {
            result |= NSWindowCollectionBehaviorFullScreenAuxiliary;
            BOOL excludeFromCycling = [iTermAdvancedSettingsModel hotkeyWindowsExcludedFromCycling];
            if (!excludeFromCycling) {
                iTermProfileHotKey *profileHotKey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self];
                excludeFromCycling = !profileHotKey.isHotKeyWindowOpen;
            }
            if (excludeFromCycling) {
                result |= NSWindowCollectionBehaviorIgnoresCycle;
                result &= ~NSWindowCollectionBehaviorParticipatesInCycle;
            } else {
                result &= ~NSWindowCollectionBehaviorIgnoresCycle;
                result |= NSWindowCollectionBehaviorParticipatesInCycle;
            }
            break;
        }
    }
    return result;
}

- (void)setHotkeyWindowType:(iTermHotkeyWindowType)hotkeyWindowType {
    _hotkeyWindowType = hotkeyWindowType;
    self.window.collectionBehavior = self.desiredWindowCollectionBehavior;
    [_scope setValue:@(hotkeyWindowType != iTermHotkeyWindowTypeNone)
    forVariableNamed:iTermVariableKeyWindowIsHotkeyWindow];
}

- (void)finishToolbeltInitialization {
    // If the right edge of the window is "near" the right edge of the screen, then hiding an
    // initially visible toolbelt should not resize the window, the theory being that the user
    // wanted the window to be near the right edge of the screen. This will probably sow confusion
    // but may cause more good than harm. We'll see how loud they yell.
    if (!hidingToolbeltShouldResizeWindowInitialized_) {
        BOOL rightEdgeOfWindowIsNearRightEdgeOfScreen;
        CGFloat distanceFromRightEdgeOfWindowToRightEdgeOfScreen = fabs(NSMaxX(self.window.frame) - NSMaxX(self.window.screen.visibleFrame));
        rightEdgeOfWindowIsNearRightEdgeOfScreen = (distanceFromRightEdgeOfWindowToRightEdgeOfScreen < 10);
        hidingToolbeltShouldResizeWindow_ = !rightEdgeOfWindowIsNearRightEdgeOfScreen;

        // This isn't really necessary since this method isn't called a second time, but just to be
        // safe we'll set it.
        hidingToolbeltShouldResizeWindowInitialized_ = YES;
    }
}

ITERM_WEAKLY_REFERENCEABLE

- (void)dealloc {
    _deallocing = YES;
    [_contentView shutdown];

    [self closeInstantReplayWindow];
    doNotSetRestorableState_ = YES;
    _wellFormed = NO;

    // Do not assume that [self window] is valid here. It may have been freed.
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];

    // Release all our sessions.
    NSTabViewItem *aTabViewItem;
    while ([_contentView.tabView numberOfTabViewItems])  {
        aTabViewItem = [_contentView.tabView tabViewItemAtIndex:0];
        [[aTabViewItem identifier] terminateAllSessions];
        PTYTab* theTab = [aTabViewItem identifier];
        [theTab setParentWindow:nil];
        theTab.delegate = nil;
        [_contentView.tabView removeTabViewItem:aTabViewItem];
    }

    if ([[iTermController sharedInstance] currentTerminal] == self) {
        NSLog(@"Red alert! Current terminal is being freed!");
        [[iTermController sharedInstance] setCurrentTerminal:nil];
    }
    [self cleanUpTabColorPicker];
    [_broadcastInputHelper release];
    [_labelOfTabRenamedDuringSearch release];
    [_tabBarSearchTextSnapshot release];
    [_tabBarOrder release];
    [_tabBarOrderSections release];
    [_windowPositioner release];
    [_locationLockController release];
    [autocompleteView shutdown];
    [commandHistoryPopup shutdown];
    [_directoriesPopupWindowController shutdown];
    [pbHistoryView shutdown];
    [pbHistoryView release];
    [commandHistoryPopup release];
    [_directoriesPopupWindowController release];
    [autocompleteView release];
    [lastArrangement_ release];
    [_autoCommandHistorySessionGuid release];
    [_shortcutAccessoryViewController release];
    [_titleBarAccessoryTabBarViewController release];
    [_didEnterLionFullscreen release];
    [_desiredTitle release];
    [_tabsTouchBarItem release];
    [_autocompleteCandidateListItem release];
    [_passwordManagerWindowController release];
    [_touchBarRateLimitedUpdate invalidate];
    [_touchBarRateLimitedUpdate release];
    [_previousTouchBarWord release];
    [_sessionFactory release];
    [_variables release];
    [_scope release];
    [_userVariables release];
    [_windowTitleOverrideSwiftyString release];
    [_tabBarSearch release];
    [_swipeTabs release];
    [_initialProfile release];
    [_tabContentProfile release];
    [_tabContentConfiguration release];
    [_tabGroupSizingLines release];
    [_toggleFullScreenModeCompletionBlocks release];
    [_currentTabTitleTextFieldDelegate release];
    [_methods release];
    [_screenConfigurationAtTimeOfForceFrame release];
    [_proxyIconOrderEnforcer release];
    [_swipeIdentifier release];
    [_fieldEditor release];
    [_rightExtraJoiner release];
    [_fullScreenEnteredSeal rejectWithDefaultError];
    [_fullScreenPromise release];
    [_fullScreenEnteredSeal release];
    [_windowSizeHelper release];
    [_titlebarAccessoryNanny release];

    [super dealloc];
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p tabs=%d window=%@>",
            [self class], self, (int)[self numberOfTabs], self.isWindowLoaded ? [self window] : nil];
}

- (BOOL)tabBarVisibleOnTopEvenWhenOnLoan {
    return ([self tabBarShouldBeVisibleEvenWhenOnLoan] &&
            [iTermPreferences intForKey:kPreferenceKeyTabPosition] == PSMTab_TopTab);
}

- (BOOL)tabBarVisibleOnTop {
    return ([self tabBarShouldBeVisible] &&
            [iTermPreferences intForKey:kPreferenceKeyTabPosition] == PSMTab_TopTab);
}

- (BOOL)divisionViewShouldBeVisible {
    // The division is only shown if there is a title bar and no tab bar on top. There
    // are cases in fullscreen (e.g., when entering Lion fullscreen) when the
    // window doesn't have a title bar but also isn't borderless we also check
    // if we're in fullscreen.
    const iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    return ([iTermPreferences boolForKey:kPreferenceKeyEnableDivisionView] &&
            preferredStyle != TAB_STYLE_MINIMAL &&
            !togglingFullScreen_ &&
            (self.window.styleMask & NSWindowStyleMaskTitled) &&
            ![self titleBarShouldAppearTransparent] &&
            ![self anyFullScreen] &&
            ![self tabBarVisibleOnTopEvenWhenOnLoan]);
}

- (BOOL)rootTerminalViewShouldDrawWindowTitleInPlaceOfTabBar {
    if (togglingLionFullScreen_) {
        return NO;
    }
    if (self.anyFullScreen) {
        return NO;
    }
    if (!iTermWindowTypeIsCompact(self.windowType)) {
        return NO;
    }
    if (self.tabBarShouldBeVisible) {
        return NO;
    }
    if ([iTermPreferences intForKey:kPreferenceKeyTabPosition] != PSMTab_TopTab) {
        return NO;
    }
    return YES;
}

- (NSString *)rootTerminalViewWindowNameBesideTabs {
    if (togglingLionFullScreen_ || self.anyFullScreen) {
        return nil;
    }
    if (!iTermWindowTypeIsCompact(self.windowType)) {
        // Every other window type has a title bar to show the name in.
        return nil;
    }
    // Beside top tabs the name takes space from them. Atop a left or right tab
    // bar it takes nothing as long as something else already holds the strip
    // there open.
    BOOL nameIsFree = NO;
    switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
        case PSMTab_TopTab:
            break;
        case PSMTab_LeftTab:
            // The stoplight buttons are always atop a left tab bar.
            nameIsFree = YES;
            break;
        case PSMTab_RightTab:
            nameIsFree = ([self rootTerminalViewWindowNumberLabelShouldBeVisible] ||
                          [iTermPreferences boolForKey:kPreferenceKeyEnableProxyIcon]);
            break;
        case PSMTab_BottomTab:
            return nil;
    }
    if (!self.tabBarShouldBeVisible) {
        // The window title is already drawn in place of the tab bar.
        return nil;
    }
    const BOOL haveCustomName = ([self.scope valueForVariableName:iTermVariableKeyWindowTitleOverrideFormat] &&
                                 self.scope.windowTitleOverrideFormat.length > 0);
    switch ((iTermWindowNameBesideTabsMode)[iTermAdvancedSettingsModel showWindowNameBesideTabs]) {
        case iTermWindowNameBesideTabsModeNever:
            return nil;

        case iTermWindowNameBesideTabsModeWhenCustom:
            if (haveCustomName) {
                return self.scope.windowTitleOverride;
            }
            return nameIsFree ? self.currentSession.nameController.presentationWindowTitle : nil;

        case iTermWindowNameBesideTabsModeAlways:
            if (haveCustomName) {
                return self.scope.windowTitleOverride;
            }
            return self.currentSession.nameController.presentationWindowTitle;
    }
    return nil;
}

- (void)rootTerminalViewDidRequestEditWindowName {
    // -editWindowTitle: runs a modal alert, so let the click that got us here
    // finish before the nested run loop starts.
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf editWindowTitle:nil];
    });
}

// The right toolbelt appearing or disappearing while the toolbelt is shown is
// treated like showing or hiding the toolbelt, so hidingToolbeltShouldResizeWindow_
// always describes the width the right toolbelt added to the window.
- (void)rootTerminalViewRightToolbeltVisibilityDidChange:(BOOL)visible {
    // This is called during layout. Resize the window afterwards, not in the middle of it.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!_contentView.shouldShowToolbelt ||
            [_contentView rightToolbeltIsVisible] != visible ||
            [self anyFullScreen]) {
            // Things changed in the meantime, and whatever changed them handled the window size.
            return;
        }
        BOOL didResizeWindow;
        if (visible) {
            didResizeWindow = [self showToolbeltNotFullScreen];
        } else {
            didResizeWindow = [self shrinkWindowForHiddenRightToolbelt];
        }
        if (!didResizeWindow) {
            [self repositionWidgets];
            [self notifyTmuxOfWindowResize];
        }
    });
}

- (void)rootTerminalViewDidResizeContentArea {
    // Fixes an analog of issue 4323 that happens with left-side tabs. More
    // details in -toolbeltDidFinishGrowing.
    [self fitTabsToWindow];
}

- (void)toggleBroadcastingToCurrentSession:(id)sender {
    [_broadcastInputHelper toggleSession:self.currentSession.guid];
}

- (void)notifyTmuxOfWindowResize {
    DLog(@"notifyTmuxOfWindowResize from:\n%@", [NSThread callStackSymbols]);
    NSArray *tmuxControllers = [self uniqueTmuxControllers];
    if (tmuxControllers.count && !tmuxOriginatedResizeInProgress_) {
        for (TmuxController *controller in tmuxControllers) {
            [controller windowDidResize:self];
        }
    }
}

- (BOOL)shouldShowToolbelt {
    return _contentView.shouldShowToolbelt;
}

- (BOOL)liveResizing {
    return liveResize_;
}

- (BOOL)windowIsResizing {
    const BOOL result = togglingFullScreen_ || liveResize_ || togglingLionFullScreen_ || exitingLionFullscreen_ || zooming_;
    DLog(@"togglingFullScreen=%@ liveResize=%@ togglingLionFullscreen=%@ exitingLionFullscreen=%@ zooming=%@ DISPOSITION=%@ self=%@",
         @(togglingFullScreen_), @(liveResize_), @(togglingLionFullScreen_), @(exitingLionFullscreen_), @(zooming_), @(result), self);
    return result;
}

- (void)hideToolbelt {
    if (_contentView.shouldShowToolbelt) {
        [self toggleToolbeltVisibility:nil];
    }
}

- (IBAction)setDefaultToolbeltWidth:(id)sender {
    [iTermPreferences setFloat:_contentView.toolbeltWidth
                        forKey:kPreferenceKeyDefaultToolbeltWidth];
}

// Whether showing or hiding the toolbelt may change the window's width. Not when the width is a
// percentage of the screen: the next fit to the tabs would restore it anyway, and hiding the
// toolbelt would then shrink the window below it. The toolbelt takes its space from the tabs.
- (BOOL)toolbeltMayResizeWindow {
    return ![iTermFrameCanonicalizer sizesFromPercentage:self.windowType percentage:_percentage vertical:NO];
}

- (BOOL)showToolbeltNotFullScreen {
    if (!self.toolbeltMayResizeWindow) {
        hidingToolbeltShouldResizeWindow_ = NO;
        return NO;
    }
    BOOL didResizeWindow = NO;
    if (![_contentView rightToolbeltIsVisible]) {
        // All tools are in the left toolbelt, below the tabs, so the window needn't grow.
        hidingToolbeltShouldResizeWindow_ = NO;
        return NO;
    }
    // Tweak the window's frame to avoid shrinking content, if possible.
    NSRect windowFrame = self.window.frame;
    windowFrame.size.width += _contentView.toolbeltWidth;
    NSRect screenFrame = self.window.screen.visibleFrame;
    CGFloat rightLimit = NSMaxX(screenFrame);
    CGFloat overage = NSMaxX(windowFrame) - rightLimit;
    if (overage > 0) {
        // Compensate by making the toolbelt a little smaller, unless that would make it too
        // small.
        if (_contentView.toolbeltWidth - overage > 100) {
            windowFrame.size.width -= overage;
            const NSSize decorationSize = [self windowDecorationSize];
            const CGFloat viewWidth = windowFrame.size.width - decorationSize.width;
            const CGFloat proposedToolbeltWidth = _contentView.toolbeltWidth - overage;
            const CGFloat desiredNonToolbeltWidth = windowFrame.size.width - proposedToolbeltWidth;
            _contentView.toolbeltWidth = MIN([_contentView maximumToolbeltWidthForViewWidth:viewWidth],
                                             proposedToolbeltWidth);
            windowFrame.size.width = desiredNonToolbeltWidth + _contentView.toolbeltWidth;
            overage = 0;
        }
    }
    if (overage <= 0 && !NSEqualRects(self.window.frame, windowFrame)) {
        didResizeWindow = YES;
        [self.window setFrame:windowFrame display:YES];
    }
    hidingToolbeltShouldResizeWindow_ = didResizeWindow;
    return didResizeWindow;
}

// Gives back the width that showing the right toolbelt added to the window, if it added any.
- (BOOL)shrinkWindowForHiddenRightToolbelt {
    // The flag may predate a change to a percentage width, as when the window style changed
    // or an arrangement saved by an older version was restored.
    if ([self anyFullScreen] || !hidingToolbeltShouldResizeWindow_ || !self.toolbeltMayResizeWindow) {
        return NO;
    }
    hidingToolbeltShouldResizeWindow_ = NO;
    NSRect windowFrame = self.window.frame;
    windowFrame.size.width -= _contentView.toolbeltWidth;
    [self.window setFrame:windowFrame display:YES];
    return YES;
}

- (IBAction)toggleToolbeltVisibility:(id)sender {
    [self toggleToolbeltVisibilityWithSideEffects:YES];
}

- (void)toggleToolbeltVisibilityWithSideEffects:(BOOL)sideEffects {
    _contentView.shouldShowToolbelt = !_contentView.shouldShowToolbelt;
    BOOL didResizeWindow = NO;
    if (_contentView.shouldShowToolbelt) {
        if (![self anyFullScreen]) {
            didResizeWindow = [self showToolbeltNotFullScreen];
        }

        [self refreshTools];
    } else {
        didResizeWindow = [self shrinkWindowForHiddenRightToolbelt];
    }

    if (!didResizeWindow) {
        [self repositionWidgets];
        [self notifyTmuxOfWindowResize];
    }
    if (sideEffects) {
        [[self uniqueTmuxControllers] enumerateObjectsUsingBlock:^(TmuxController *controller, NSUInteger idx, BOOL * _Nonnull stop) {
            [controller savePerWindowSettings];
        }];
    }
}

- (IBAction)toggleNotifyOnStatusChange:(id)sender {
    // Armed state is centralized so this works whether or not the Status
    // toolbelt tool is visible.
    [[iTermNotifyOnStatusChangeController instance] toggleWindowArmedForGuid:self.terminalGuid];
}

- (void)popupWillClose:(iTermPopupWindowController *)popup {
    if (popup == pbHistoryView) {
        [pbHistoryView autorelease];
        pbHistoryView = nil;
    } else if (popup == commandHistoryPopup) {
        [commandHistoryPopup autorelease];
        commandHistoryPopup = nil;
    } else if (popup == _directoriesPopupWindowController) {
        [_directoriesPopupWindowController autorelease];
        _directoriesPopupWindowController = nil;
    } else if (popup == autocompleteView) {
        [autocompleteView autorelease];
        autocompleteView = nil;
    }
    [self.window makeKeyWindow];
}

- (void)draggingDidBeginOrEnd:(NSNotification *)notification {
    // While a tab drag is in flight, force kPreferenceKeyHideTabBar to read as
    // NO so that single-tab windows show their tab bar and become real drop
    // targets (issue 12846). The setter posts kRefreshTerminalNotification on
    // a real change, so every window refits as if the user had toggled the
    // setting in Settings.
    const BOOL begin = [notification.name isEqualToString:PSMTabDragDidBeginNotification];
    [iTermPreferences setHideTabBarSuppressedDuringDrag:begin];
    [self updateUseMetalInAllTabs];

    if (!begin) {
        // The pointer may have left the bar during the drag.
        [self applyTabBarSearchTextChangesHeldBackByPointer];
        [_tabBarOrder applyChangesHeldBackByPointer];
    }
    if (!begin && _endTabBarSearchAfterDrag) {
        _endTabBarSearchAfterDrag = NO;
        if ([self tabIsHiddenByTabBarSearch:self.currentTab]) {
            DLog(@"The drag left a hidden tab selected; end the tab bar search");
            [self clearTabBarSearch];
        }
    }
    if (!begin && [self isSearchingTabBar]) {
        // A tab dragged out and back can miss the search's update while its
        // cell was out of the bar, as when its selection moved elsewhere.
        [self updateTabGroupsForSearch];
    }
    // A group drag can leave the tab bar's collapsed-hidden cell flags out of
    // sync with the model: dragging a collapsed group out of the bar lets the
    // _cells<->tabView reconcile re-add its held members as fresh (non-collapsed)
    // cells, and a drop path that skips the reorder (e.g. dropped back in place,
    // or snapped back) never re-hides them. The per-tab tabGroupCollapsed flags
    // stay correct throughout, so re-push them from the model when the drag ends.
    if (!begin) {
        for (PTYTab *aTab in [self tabs]) {
            if (aTab.tabGroupHidden) {
                // Auto-expand was suppressed during the drag (isDragging), so settle
                // the invariant now and re-push the model's collapsed flags to the
                // cells (the reconcile can have re-added held members as fresh,
                // non-collapsed cells). Same settle every reorder/move/tear-off uses.
                [self settleTabGroupCollapsedStateAfterReorder];
                break;
            }
        }
    }
}

- (void)rightExtraDidChange {
    if (!_rightExtraJoiner) {
        _rightExtraJoiner = [[iTermIdempotentOperationJoiner asyncJoiner:dispatch_get_main_queue()] retain];
    }
    __weak __typeof(self) weakSelf = self;
    [_rightExtraJoiner setNeedsUpdateWithBlock:^{
        [weakSelf rightExtraDidChangeImpl];
    }];
}

// Symmetric resize for right-gutter panel show/hide. Mirrors the toolbelt's
// "remember whether show grew the window, undo on hide" pattern so that
// toggling clippings (or any other gutter panel) doesn't bloat the window
// past the screen edge.
- (void)rightExtraDidChangeImpl {
    RLog(@"rightExtraDidChangeImpl");
    // actualRightExtra/desiredRightExtra live on each SessionView; capture
    // before updateSessionScrollbars syncs them so we can decide whether the
    // window grow is even visible to the user. Resizing the window for a
    // session the user can't see is confusing, so we skip it unless not
    // growing would push some session to a non-positive cell-grid width.
    const BOOL needsGrow = [self rightExtraChangeRequiresWindowGrow];
    [self updateSessionScrollbars];
    if ([self anyFullScreen]) {
        [self fitTabsToWindow];
        return;
    }
    if (!needsGrow) {
        // The change is on a non-visible session and not big enough to crush
        // its cell grid. Drop the window resize entirely (we don't try to
        // catch up on tab switch — there's no hook for that, and growing the
        // window when the user changes tabs would itself be jarring): the
        // affected SessionView's cell grid will absorb the new rightExtra on
        // the next layout pass. We accept that trade to avoid widening the
        // window for something the user can't see.
        [self fitTabsToWindow];
        for (TmuxController *controller in [self uniqueTmuxControllers]) {
            [controller fitLayoutToWindows];
        }
        return;
    }
    // Snapshot the current frame to compute how much we actually grew/shrunk.
    const NSRect beforeFrame = self.window.frame;
    NSScreen *screen = self.window.screen;
    if (!screen) {
        // Off-screen window: visibleFrame would return NSZeroRect, which
        // would defeat the screen-edge clamp below. Fall back to a plain
        // re-layout.
        [self fitTabsToWindow];
        return;
    }
    const NSRect screenFrame = screen.visibleFrame;

    // Fast path: if the window is pinned to (or past) the screen's right
    // edge and we haven't previously grown it, leave the frame alone. The
    // tab content area absorbs the rightExtra change. This avoids a
    // visible grow-then-shrink flicker for windows the user has zoomed
    // (green-button) or dragged to fit the display. A 10pt slop matches
    // -finishToolbeltInitialization's edge detection; a tight threshold
    // (e.g. 0.5pt) misses windows that are off by a fraction of a pixel
    // due to character-grid snapping.
    const CGFloat distanceToRightEdge = NSMaxX(screenFrame) - NSMaxX(beforeFrame);
    if (distanceToRightEdge < 10 && _rightExtraWindowGrowthDelta <= 0) {
        [self fitTabsToWindow];
        for (TmuxController *controller in [self uniqueTmuxControllers]) {
            [controller fitLayoutToWindows];
        }
        return;
    }

    // Ask each tab for its ideal size (which reflects the new rightExtra)
    // and size the window to fit. fitWindowToIdealizedTabsPreservingHeight:
    // will grow or shrink the window to match.
    [self fitWindowToIdealizedTabsPreservingHeight:YES];

    // Correct the new frame so we honor:
    //   - the screen's right edge: never push the window past it. The tab
    //     content area absorbs the shortfall. Mirrors
    //     -showToolbeltNotFullScreen, which shrinks the toolbelt rather
    //     than growing the window past the screen. A width that is a
    //     percentage of the screen comes back unchanged from the fit, so
    //     the content absorbs the whole change.
    //   - prior growth: only undo shrinkage up to what we previously grew,
    //     so a window pinned to the edge before any panel was shown stays
    //     pinned when panels toggle off.
    NSRect correctedFrame = self.window.frame;
    const CGFloat rawDelta = correctedFrame.size.width - beforeFrame.size.width;
    CGFloat correctedDelta = rawDelta;
    if (rawDelta > 0) {
        const CGFloat overage = NSMaxX(correctedFrame) - NSMaxX(screenFrame);
        if (overage > 0) {
            correctedDelta = MAX(0, rawDelta - overage);
        }
    } else if (rawDelta < 0 && -rawDelta > _rightExtraWindowGrowthDelta) {
        correctedDelta = -_rightExtraWindowGrowthDelta;
    }
    if (correctedDelta != rawDelta) {
        correctedFrame.size.width = beforeFrame.size.width + correctedDelta;
        [self.window setFrame:correctedFrame display:YES];
    }
    // Read back the actual width: -constrainFrameRect:toScreen:,
    // content min/max size, and -canonicalFrameForScreen:windowFrame:preserveSize:
    // can each adjust the frame between setFrame: and the realized
    // window.frame, so the result may differ from correctedDelta.
    // Accumulating the intended delta would let any discrepancy drift
    // over many panel toggles and corrupt the shrink cap and edge anchor.
    const CGFloat actualDelta = self.window.frame.size.width - beforeFrame.size.width;
    _rightExtraWindowGrowthDelta += actualDelta;
    if (_rightExtraWindowGrowthDelta < 0) {
        _rightExtraWindowGrowthDelta = 0;
    }

    [self fitTabsToWindow];
    for (TmuxController *controller in [self uniqueTmuxControllers]) {
        [controller fitLayoutToWindows];
    }
}

// Decides whether the pending right-extra change should pull the window
// wider. A session is "visible" when it lives in the current tab — split
// panes are tiled, so an inactive split is still on screen. For visible
// sessions any mismatch is enough; for non-visible ones we only force a
// grow if PTYTab's minimum-session-size constraint (kVT100ScreenMinColumns
// at the current font, plus margins, scrollbar, and rightExtra) would be
// violated by leaving the view at its existing width. We pass
// respectPinning:NO because pinning lets a SessionView's preferredWidth
// override that floor, but for the safety check we want the column floor
// to be the actual invariant.
- (BOOL)rightExtraChangeRequiresWindowGrow {
    PTYTab *currentTab = self.currentTab;
    for (PTYSession *session in [self allSessions]) {
        SessionView *view = session.view;
        if (view.actualRightExtra == session.desiredRightExtra) {
            continue;
        }
        if ([currentTab.sessions containsObject:session]) {
            return YES;
        }
        PTYTab *tab = [self tabForSession:session];
        if (!tab) {
            continue;
        }
        const NSSize minSize = [tab _minSessionSize:view respectPinning:NO];
        if (view.frame.size.width < minSize.width) {
            return YES;
        }
    }
    return NO;
}

- (void)tmuxFontDidChange:(NSNotification *)notification {
    RLog(@"tmuxFontDidChange");
    PTYSession *session = notification.object;
    if ([[self uniqueTmuxControllers] count]) {
        if ([self.tabs anyWithBlock:^BOOL(PTYTab *tab) {
            return [tab.sessions containsObject:session] || !tab.tmuxController.variableWindowSize;
        }]) {
            [self fitWindowToIdealizedTabsPreservingHeight:NO];
        }
        TmuxController *first = self.uniqueTmuxControllers.firstObject;
        [first restoreWindowFrame:self];
    }
}

- (NSWindowController<iTermWindowController> *)terminalDraggedFromAnotherWindowAtPoint:(NSPoint)point {
    PseudoTerminal *term;

    int screen = -1;
    switch (self.windowType) {
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_COMPACT:
            screen = -1;
            break;

        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_ACCESSORY:
            screen = [self _screenAtPoint:point];
            break;
    }

    // create a new terminal window
    iTermWindowType newWindowType;
    iTermWindowType savedWindowType;
    
    iTermWindowType realWindowType;
    if (self.lionFullScreen) {
        realWindowType = WINDOW_TYPE_LION_FULL_SCREEN;
    } else {
        realWindowType = self.windowType;
    }
    switch (iTermThemedWindowType(realWindowType)) {
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            savedWindowType = self.savedWindowType;
            newWindowType = WINDOW_TYPE_TRADITIONAL_FULL_SCREEN;
            break;
            
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
            savedWindowType = newWindowType = iTermWindowDefaultType();
            break;
            
        case WINDOW_TYPE_LION_FULL_SCREEN:
            savedWindowType = newWindowType = self.savedWindowType;
            break;

        case WINDOW_TYPE_ACCESSORY:
            savedWindowType = newWindowType = WINDOW_TYPE_ACCESSORY;
            break;

        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_NO_TITLE_BAR:
            savedWindowType = newWindowType = self.windowType;
    }
    term = [[[PseudoTerminal alloc] initWithSmartLayout:NO
                                             windowType:newWindowType
                                        savedWindowType:savedWindowType
                                             percentage:_percentage
                                                 screen:screen
                                                profile:[self expurgatedInitialProfile]] autorelease];
    if (term == nil) {
        return nil;
    }
    term->wasDraggedFromAnotherWindow_ = YES;
    [term copySettingsFrom:self];

    [[iTermController sharedInstance] addTerminalWindow:term];

    switch (iTermThemedWindowType(newWindowType)) {
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
            [[term window] setFrameOrigin:point];
            break;
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            [[term window] makeKeyAndOrderFront:nil];
            [[iTermPresentationController sharedInstance] update];
            break;
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
            break;
    }

    return term;
}

- (int)number {
    return number_;
}

- (void)ensureSaneFrame {
    NSPoint recommendedOrigin = self.window.frame.origin;
    const double fractionOnScreen = [NSScreen fractionOfFrameOnAnyScreen:self.window.frame
                                                       recommendedOrigin:&recommendedOrigin];
    if (fractionOnScreen < 0.05) {
        RLog(@"Frame %@ is %@ percent onscreen. Move to %@",
             NSStringFromRect(self.window.frame),
             @(fractionOnScreen),
             NSStringFromPoint(recommendedOrigin));
        [self.window setFrameOrigin:recommendedOrigin];
    }
}

- (void)setFrameValue:(NSValue *)value
{
    [[self window] setFrame:[value rectValue] display:YES];
}

- (__kindof iTermTerminalWindow *)ptyWindow {
    return (iTermTerminalWindow *)[self window];
}

- (NSWindow<PTYWindow> *)windowForPositioner {
    return (NSWindow<PTYWindow> *)[self window];
}

- (PTYTab *)tabWithUniqueId:(int)uniqueId {
    for (int i = 0; i < [self numberOfTabs]; i++) {
        PTYTab *tab = [[_contentView.tabView tabViewItemAtIndex:i] identifier];
        if (tab.uniqueId == uniqueId) {
            return tab;
        }
    }
    return nil;
}

- (NSScreen *)screen {
    NSArray *screens = [NSScreen screens];
    const int anchoredScreenNumber = [_windowPositioner getAnchoredScreenNumber];
    const int screenNumberFromFirstProfile = _windowPositioner.screenNumberFromFirstProfile;
    if (screens.count == 0) {
        RLog(@"We are headless");
        return nil;
    } else if (_windowPositioner.isAnchoredToScreen && anchoredScreenNumber < screens.count) {
        RLog(@"Anchor screen preference %d respected", anchoredScreenNumber);
        return screens[anchoredScreenNumber];
    } else if (self.window.screen) {
        RLog(@"Not anchored, or anchored screen does not exist. Using current screen.");
        return self.window.screen;
    } else if (screenNumberFromFirstProfile >= 0 && screenNumberFromFirstProfile < screens.count) {
        RLog(@"Using screen number from first profile %d", screenNumberFromFirstProfile);
        return screens[screenNumberFromFirstProfile];
    } else {
        // screenNumberFromFirstProfile must be no preference (-1), where
        // cursor was at creation time (-2), or out of range. We'll use the
        // first screen for lack of any better option.
        RLog(@"Using first screen because screen number from first profile is %d", screenNumberFromFirstProfile);
        return screens.firstObject;
    }
}

- (void)magnifyWithEvent:(NSEvent *)event
{
    if ([iTermAdvancedSettingsModel pinchToChangeFontSizeDisabled]) {
        return;
    }
    const double kMagTimeout = 0.2;
    if ([[NSDate date] timeIntervalSinceDate:[NSDate dateWithTimeIntervalSince1970:lastMagChangeTime_]] > kMagTimeout) {
        cumulativeMag_ = 0;
    }
    lastMagChangeTime_ = [[NSDate date] timeIntervalSince1970];

    double factor = [event magnification];
    cumulativeMag_ += factor;
    int dir;
    const double kMagnifyThreshold = 0.4 ;
    if (cumulativeMag_ > kMagnifyThreshold) {
        dir = 1;
    } else if (cumulativeMag_ < -kMagnifyThreshold) {
        dir = -1;
    } else {
        return;
    }
    cumulativeMag_ = 0;
    [[self currentSession] changeFontSizeDirection:dir];
}

- (void)swipeWithEvent:(NSEvent *)event
{
    [[[self currentSession] textview] swipeWithEvent:event];
}

- (void)selectSessionAtIndexAction:(id)sender
{
    [_contentView.tabView selectTabViewItemAtIndex:[sender tag]];
}

- (NSInteger)indexOfTab:(PTYTab*)aTab
{
    NSArray* items = [_contentView.tabView tabViewItems];
    for (int i = 0; i < [items count]; i++) {
        NSTabViewItem *tabViewItem = [items objectAtIndex:i];
        if ([tabViewItem identifier] == aTab) {
            return i;
        }
    }
    return NSNotFound;
}

- (void)closeSession:(PTYSession *)aSession soft:(BOOL)soft {
    RLog(@"closeSession:%@ soft:%@", aSession, @(soft));
    PTYSession *tmuxPaneSession = [PseudoTerminal tmuxPaneSessionClosedByClosing:aSession];
    if (!soft && tmuxPaneSession) {
        [[tmuxPaneSession tmuxController] killWindowPane:[tmuxPaneSession tmuxPane]];
    } else {
        PTYTab *tab = [self tabForSession:aSession];
        if ([[tab sessions] count] == 1) {
            [self closeTab:tab soft:soft];
        } else {
            [aSession terminate];
        }
    }
}

// The name a close confirmation gives `session`: for a filter's or Instant Replay's stand-in, the
// session it shows, which is what closes (QA finding F-846).
+ (NSString *)nameForClosingSession:(PTYSession *)session {
    PTYSession *live = session.liveSession ?: session;
    return [[live name] removingHTMLFromTabTitleIfNeeded];
}

// The attached tmux pane's session that closing `session` closes, if any: the session itself, or
// the one a filter or Instant Replay stand-in shows. Closing a stand-in alone would leave its pane
// on the server, and a tmux workgroup member's pane there keeps its workgroup half alive (QA
// finding F-830).
+ (PTYSession *)tmuxPaneSessionClosedByClosing:(PTYSession *)session {
    PTYSession *live = session.liveSession ?: session;
    if (live.isTmuxClient && [[live tmuxController] isAttached]) {
        return live;
    }
    return nil;
}

- (PTYTab *)tabForSession:(PTYSession *)session {
    // This is kind of cheating; we shouldn't assume that a session's delegate
    // is a tab. But it always is, and it would be slow to search.
    return (PTYTab *)session.delegate;
}

- (void)tabTitleDidChange:(PTYTab *)tab {
    [self updateTouchBarIfNeeded:NO];
    [self checkTabRenamedDuringSearch:tab];
    [self tabBarSearchTextDidChange];
}

- (void)tabLabelDidChange:(PTYTab *)tab {
    [self checkTabRenamedDuringSearch:tab];
    [self tabBarSearchTextDidChange];
}

#pragma mark - Tab bar search

- (void)attachTabBarSearchField {
    PSMTabBarControl *control = _contentView.tabBarControl;
    if (!control) {
        return;
    }
    if (!_tabBarSearch) {
        _tabBarSearch = [[iTermTabBarSearchController alloc] init];
        __weak __typeof(self) weakSelf = self;
        _tabBarSearch.queryDidChange = ^(NSString *query) {
            [weakSelf tabBarSearchQueryDidChange];
        };
        _tabBarSearch.commit = ^{
            [weakSelf commitTabBarSearch];
        };
        _tabBarSearch.cancel = ^{
            [weakSelf endTabBarSearch];
        };
    }
    if (control.topAccessoryView != _tabBarSearch.accessoryView) {
        iTermTabBarOrderController *orderController = [self tabBarOrderController];
        _tabBarSearch.order = orderController.mode;
        _tabBarSearch.sort = orderController.sort;
        _tabBarSearch.reversed = orderController.reversed;
        __weak __typeof(self) weakSelf = self;
        _tabBarSearch.orderDidChange = ^(iTermTabBarOrderMode mode) {
            [weakSelf setTabBarOrderMode:mode];
        };
        _tabBarSearch.sortDidChange = ^(iTermTabBarSortMode sort, BOOL reversed) {
            [weakSelf setTabBarSort:sort reversed:reversed];
        };
        control.topAccessoryBandHeight = iTermTabBarSearchController.bandHeight;
        control.topAccessoryView = _tabBarSearch.accessoryView;
        [self updateTabBarSearchFieldAppearance];
    }
}

#pragma mark - Tab bar order

- (iTermTabBarSearchController *)tabBarSearchController {
    return _tabBarSearch;
}

- (iTermTabBarOrderController *)tabBarOrderController {
    if (!_tabBarOrder) {
        _tabBarOrder = [[iTermTabBarOrderController alloc] init];
        __weak __typeof(self) weakSelf = self;
        _tabBarOrder.needsUpdate = ^{
            [weakSelf tabBarOrderNeedsUpdate];
        };
        _tabBarOrder.liveTabs = ^NSArray<iTermTabBarOrderLiveTab *> *{
            return [weakSelf tabBarOrderLiveTabsForTabs:[weakSelf tabsInTabBar]] ?: @[];
        };
        _tabBarOrder.pointerIsHolding = ^BOOL{
            return [weakSelf tabBarOrderIsHeld];
        };
        _tabBarOrder.isActive = ^BOOL{
            return [weakSelf tabBarIsSorted] && !weakSelf.window.isMiniaturized;
        };
    }
    return _tabBarOrder;
}

// The tabs the bar has cells for, in order.
- (NSArray<PTYTab *> *)tabsInTabBar {
    return [[self tabs] filteredArrayUsingBlock:^BOOL(PTYTab *aTab) {
        return aTab.tabViewItem != nil;
    }];
}

// Whether the bar shows tabs in an order other than the window's. Like a
// search, only where it can be seen: a horizontal or hidden bar has no
// control to change it back.
- (BOOL)tabBarIsSorted {
    return (_tabBarOrder.reordersTabs &&
            [self tabBarIsVertical] &&
            _contentView.tabBarShouldBeVisible);
}

- (void)setTabBarOrderMode:(iTermTabBarOrderMode)mode {
    iTermTabBarOrderController *controller = [self tabBarOrderController];
    if (controller.mode == mode) {
        return;
    }
    RLog(@"Tab bar order changes from %@ to %@", @(controller.mode), @(mode));
    controller.mode = mode;
    _tabBarSearch.order = mode;
    [self updateTabGroupsForSearch];
    [self invalidateRestorableState];
}

- (void)setTabBarSort:(iTermTabBarSortMode)sort reversed:(BOOL)reversed {
    iTermTabBarOrderController *controller = [self tabBarOrderController];
    if (controller.sort == sort && controller.reversed == reversed) {
        return;
    }
    RLog(@"Tab bar sort changes from %@%@ to %@%@",
         @(controller.sort), controller.reversed ? @" reversed" : @"",
         @(sort), reversed ? @" reversed" : @"");
    controller.sort = sort;
    controller.reversed = reversed;
    _tabBarSearch.sort = sort;
    _tabBarSearch.reversed = reversed;
    [self updateTabGroupsForSearch];
    [self invalidateRestorableState];
}

- (void)restoreTabBarOrderFromArrangement:(NSDictionary *)arrangement {
    NSNumber *value = [NSNumber castFrom:arrangement[TERMINAL_ARRANGEMENT_TAB_BAR_ORDER]];
    switch (value.integerValue) {
        case iTermTabBarOrderModeStatus:
        case iTermTabBarOrderModeWorkingDirectory:
            [self setTabBarOrderMode:(iTermTabBarOrderMode)value.integerValue];
            break;
        default:
            break;
    }
    NSNumber *sort = [NSNumber castFrom:arrangement[TERMINAL_ARRANGEMENT_TAB_BAR_SORT]];
    const BOOL reversed = [[NSNumber castFrom:arrangement[TERMINAL_ARRANGEMENT_TAB_BAR_SORT_REVERSED]] boolValue];
    switch (sort.integerValue) {
        case iTermTabBarSortModeName:
        case iTermTabBarSortModeCreated:
        case iTermTabBarSortModeLastOutput:
        case iTermTabBarSortModeRecentlyUsed:
        case iTermTabBarSortModeUnread:
            [self setTabBarSort:(iTermTabBarSortMode)sort.integerValue reversed:reversed];
            break;
        default:
            break;
    }
}

- (NSArray<iTermTabBarOrderLiveTab *> *)tabBarOrderLiveTabsForTabs:(NSArray<PTYTab *> *)tabs {
    iTermStatusPrioritySettings *settings = [iTermStatusPrioritySettings shared];
    // Only the directory order needs directories, and finding them isn't free.
    const BOOL byDirectory = (_tabBarOrder.mode == iTermTabBarOrderModeWorkingDirectory);
    return [tabs mapWithBlock:^id(PTYTab *aTab) {
        iTermSessionTabStatus *status = aTab.aggregatedTabStatus;
        const NSInteger priority = status.hasActiveStatus ? [settings priorityFor:status.statusText] : NSIntegerMax;
        PTYSession *session = aTab.activeSession;
        // Moves keep tabs in their groups, which the bar doesn't show but
        // the window keeps together.
        NSString *groupKey = aTab.tabGroupID ? [NSString stringWithFormat:@"%@/%@", aTab.nestedTabGroupParentID ?: @"", aTab.tabGroupID] : nil;
        NSString *directory = byDirectory ? session.knownWorkingDirectory : nil;
        // A tab was created with its first session, and last showed output
        // and was last used when any of its sessions did.
        NSTimeInterval created = DBL_MAX;
        NSTimeInterval lastOutput = 0;
        NSInteger lastUsed = 0;
        for (PTYSession *tabSession in aTab.sessions) {
            created = MIN(created, tabSession.originalCreationDate.timeIntervalSinceReferenceDate);
            lastOutput = MAX(lastOutput, tabSession.lastOutputTime);
            lastUsed = MAX(lastUsed, tabSession.lastActivityOrdinal);
        }
        // What colors a background tab's title until it's seen.
        const BOOL unread = (aTab.state & (kPTYTabBellState | kPTYTabIdleState | kPTYTabNewOutputState)) != 0;
        iTermTabBarOrderTab *orderTab =
            [[[iTermTabBarOrderTab alloc] initWithPinned:aTab.isPinned
                                          statusPriority:priority
                                                 snoozed:aTab.isSnoozed
                                               directory:directory
                                                   group:groupKey
                                                   title:aTab.title ?: @""
                                                 created:created
                                              lastOutput:lastOutput
                                                lastUsed:lastUsed
                                                  unread:unread] autorelease];
        return [[[iTermTabBarOrderLiveTab alloc] initWithKey:aTab.uniqueId tab:orderTab] autorelease];
    }];
}

// Whether tabs keep the places they were last shown in. A tab drag holds
// them wherever the pointer is: a bar it has been over holds the drag's drop
// slots, and re-sorting it would move them. Changes apply when the drag ends
// (-draggingDidBeginOrEnd:).
- (BOOL)tabBarOrderIsHeld {
    return (_contentView.tabBarControl.pointerIsHoldingTabs ||
            [[PSMTabDragAssistant sharedDragAssistant] isDragging]);
}

// The order for these tabs. Without `store`, as for Next Tab or Move Tab, go
// by what the bar shows: the snapshot holds what was last applied, and a
// change the bar hasn't shown yet waits for a poll to notice it. With
// `store`, as when applying to the bar, this becomes what the bar shows: tabs
// as they are now, unless the pointer or a recent selection holds them in
// their places.
- (iTermTabBarOrderResult *)tabBarOrderResultForTabs:(NSArray<PTYTab *> *)tabs store:(BOOL)store {
    iTermTabBarOrderController *controller = [self tabBarOrderController];
    const BOOL useSnapshot = (!store ||
                              controller.isHoldingBack ||
                              controller.isHoldingForSelection ||
                              [self tabBarOrderIsHeld]);
    return [controller resultForTabs:[self tabBarOrderLiveTabsForTabs:tabs]
                         useSnapshot:useSnapshot
                               store:store];
}

- (void)tabBarOrderNeedsUpdate {
    if (![self tabBarIsSorted]) {
        return;
    }
    DLog(@"Re-sort the tab bar");
    [self updateTabGroups];
    [_contentView.tabBarControl updateWithoutAnimation];
}

// The field sits on the tab bar. The Minimal style draws the bar in the
// terminal's background color, so match the bar's own buttons, which judge
// light or dark the same way the bar does. Other styles give no appearance,
// so the field follows the window.
- (void)updateTabBarSearchFieldAppearance {
    NSAppearance *appearance = _contentView.tabBarControl.style.accessoryAppearance;
    DLog(@"Tab bar search field appearance: %@", appearance.name);
    _tabBarSearch.accessoryView.appearance = appearance;
}

// The search changed: show the result at once. Animating each keystroke would
// restart the collapse animation, so hidden tabs would keep popping back.
- (void)updateTabGroupsForSearch {
    if (![self isSearchingTabBar] && ![self tabBarHidesTabGroups] && ![self tabGroupAutoExpandIsSuppressed]) {
        // The search, or sections, may have just ended. The selected tab may be in a
        // collapsed group (selecting during a search doesn't expand it),
        // which must now open, since the selected tab is never in a collapsed
        // group. Does nothing if it isn't in one.
        [self expandTabGroupsHidingTab:self.currentTab];
    }
    [self updateTabGroups];
    [_contentView.tabBarControl updateWithoutAnimation];
}

- (NSString *)tabBarSearchQuery {
    // Without a visible field there's no search, even before
    // -tabBarSearchBecameUnavailable clears it. Ask the view, which lays the
    // bar out: -tabBarShouldBeVisible says YES for any native full screen,
    // where the bar can be hidden.
    if (![self tabBarIsVertical] || !_contentView.tabBarShouldBeVisible) {
        return @"";
    }
    return _tabBarSearch.query ?: @"";
}

// iTermRootTerminalViewDelegate
- (void)rootTerminalViewDidLayOutHiddenTabBar {
    [self tabBarSearchBecameUnavailable];
}

// A horizontal or hidden bar has no search field, so end any search rather
// than have it come back, with old tabs hidden, when the field does. Later,
// since this runs during layout.
- (void)tabBarSearchBecameUnavailable {
    const BOOL hadFocus = [self tabBarSearchFieldHasFocus];
    const BOOL searching = _tabBarSearch.query.length > 0;
    [self tabBarOrderAvailabilityMayHaveChanged];
    if (!hadFocus && !searching) {
        return;
    }
    DLog(@"Tab bar search became unavailable. Searching=%@ focused=%@", @(searching), @(hadFocus));
    [_tabBarSearch clear];
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (searching) {
            [weakSelf updateTabGroupsForSearch];
        }
        if (hadFocus) {
            // The field is hidden now, so typing would go nowhere.
            [weakSelf.currentSession takeFocus];
        }
    });
}

// Whether the bar can show its order depends on its position and
// visibility, which change without telling anyone, as when it flashes in full
// screen. Layout calls this. If what the bar shows no longer agrees, update
// it (see -updateTabGroups). Later, since this runs during layout.
- (void)tabBarOrderAvailabilityMayHaveChanged {
    const BOOL sorted = [self tabBarIsSorted];
    if (_tabBarOrderUnavailableUpdatePending || sorted == _tabBarWasSorted) {
        return;
    }
    DLog(@"Tab bar order availability changed; sorted now %@", @(sorted));
    _tabBarOrderUnavailableUpdatePending = YES;
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf tabBarOrderAvailabilityDidChangeLater];
    });
}

- (void)tabBarOrderAvailabilityDidChangeLater {
    _tabBarOrderUnavailableUpdatePending = NO;
    [self updateTabGroups];
    [_contentView.tabBarControl updateWithoutAnimation];
}

// Select `item` without taking focus from the search field if it has it:
// Next and Previous Tab from the field step through matches while the user
// keeps typing.
- (void)selectTabViewItemKeepingSearchFieldFocus:(NSTabViewItem *)item {
    [self performKeepingSearchFieldFocus:^{
        [_contentView.tabView selectTabViewItem:item];
    }];
}

- (void)performKeepingSearchFieldFocus:(void (NS_NOESCAPE ^)(void))block {
    _tabBarSearchFieldKeepsFocus++;
    @try {
        block();
    } @finally {
        _tabBarSearchFieldKeepsFocus--;
    }
}

// iTermTabViewReplacementProviding. Ctrl-Tab goes among the shown tabs, like
// Next Tab.
- (NSSet<NSTabViewItem *> *)tabViewItemsToCycleAmongInTabView:(PTYTabView *)tabView {
    if (![self tabNavigationFollowsSearch]) {
        return nil;
    }
    NSArray<PTYTab *> *tabs = self.tabs;
    iTermTabBarSearchResult *result = [self tabBarSearchResultForTabs:tabs];
    NSArray<NSNumber *> *navigable = result.navigable;
    NSMutableSet<NSTabViewItem *> *shown = [NSMutableSet set];
    [tabs enumerateObjectsUsingBlock:^(PTYTab *aTab, NSUInteger idx, BOOL *stop) {
        if ([navigable[idx] boolValue] && aTab.tabViewItem) {
            [shown addObject:aTab.tabViewItem];
        }
    }];
    return shown;
}

// PTYTabView finished removing a tab. Whatever selection that caused has
// happened, so a later one takes focus as usual.
- (void)tabViewDidFinishRemovingTabViewItem:(PTYTabView *)tabView {
    _tabBarSearchFieldKeepsFocusForRemoval = NO;
}

- (BOOL)tabBarSearchFieldHasFocus {
    NSResponder *responder = self.window.firstResponder;
    NSSearchField *field = _tabBarSearch.searchField;
    return field && (responder == field ||
                     ([responder isKindOfClass:[NSTextView class]] && [(NSTextView *)responder delegate] == (id)field));
}

// What the search needs to know about a tab. Its texts are only needed while
// searching, and gathering them isn't free. With `useSnapshot`, its texts are
// those last applied to the bar (see -tabBarSearchTextsForTab:...). With
// `store`, as when applying to the bar, what's used becomes the snapshot.
- (iTermTabBarSearchTab *)tabBarSearchTabForTab:(PTYTab *)tab
                                 includingTexts:(BOOL)includingTexts
                                    useSnapshot:(BOOL)useSnapshot
                                          store:(BOOL)store {
    NSString *parentID = tab.nestedTabGroupParentID;
    NSMutableArray<NSString *> *groupNames = [NSMutableArray array];
    if (includingTexts && tab.tabGroupID) {
        if (tab.tabGroupName.length) {
            [groupNames addObject:tab.tabGroupName];
        }
        if (parentID && tab.tabGroupParentName.length) {
            [groupNames addObject:tab.tabGroupParentName];
        }
    }
    NSArray<NSString *> *texts = includingTexts ? [self tabBarSearchTextsForTab:tab
                                                                     useSnapshot:useSnapshot
                                                                           store:store] : @[];
    if ([self tabBarHidesTabGroups]) {
        // A bar with sections doesn't show groups, so none hides or keeps a
        // tab. Group names still match.
        return [[[iTermTabBarSearchTab alloc] initWithTexts:texts
                                                 groupNames:groupNames
                                                    groupID:nil
                                              parentGroupID:nil
                                                     hidden:NO
                                            parentCollapsed:NO] autorelease];
    }
    return [[[iTermTabBarSearchTab alloc] initWithTexts:texts
                                             groupNames:groupNames
                                                groupID:tab.tabGroupID
                                          parentGroupID:parentID
                                                 hidden:tab.tabGroupHidden
                                        parentCollapsed:(parentID != nil && tab.tabGroupParentCollapsed)] autorelease];
}

// The search applied to these tabs, in order. Only matches are shown, the
// selected tab too.
- (iTermTabBarSearchResult *)tabBarSearchResultForTabs:(NSArray<PTYTab *> *)tabs {
    const BOOL searching = [self isSearchingTabBar];
    // Go by what the bar shows: the snapshot while the pointer holds changes
    // back, or while changes it held back haven't been applied yet.
    const BOOL useSnapshot = searching && (_tabBarSearchTextsChangedUnderPointer ||
                                           _contentView.tabBarControl.pointerIsHoldingTabs);
    NSArray<iTermTabBarSearchTab *> *searchTabs = [tabs mapWithBlock:^id(PTYTab *aTab) {
        return [self tabBarSearchTabForTab:aTab includingTexts:searching useSnapshot:useSnapshot store:NO];
    }];
    return [iTermTabBarSearch applyWithQuery:[self tabBarSearchQuery] tabs:searchTabs];
}

- (void)tabBarSearchQueryDidChange {
    [self forgetTabRenamedDuringSearch];
    // A new query goes by what tabs show now, pointer or not.
    [_tabBarSearchTextSnapshot removeAllObjects];
    [self updateTabGroupsForSearch];
}

// A tab arrived (a new one, or one dropped from another window). Only matches
// are shown, so it could be selected but invisible; end the search so the
// user sees it. Focus is left alone.
- (void)endTabBarSearchForArrivingTab {
    if (![self isSearchingTabBar]) {
        return;
    }
    DLog(@"A tab arrived; end the tab bar search");
    [self clearTabBarSearch];
}

- (void)forgetTabRenamedDuringSearch {
    _uniqueIdOfTabRenamedDuringSearch = 0;
    [_labelOfTabRenamedDuringSearch release];
    _labelOfTabRenamedDuringSearch = nil;
}

// Ends the search without moving focus.
- (void)clearTabBarSearch {
    [self forgetTabRenamedDuringSearch];
    [_tabBarSearchTextSnapshot removeAllObjects];
    [_tabBarSearch clear];
    [self updateTabGroupsForSearch];
}

// An action on the current tab, from the main menu or a shortcut, is about
// to run. If the search hides the tab, end the search so the user sees the
// tab it acts on. Not for closing or moving it away: the nearest shown tab
// takes over then (see -tabView:replacementForRemovedTabViewItem:...).
- (void)endTabBarSearchIfCurrentTabIsHidden {
    [self endTabBarSearchIfTabIsHidden:self.currentTab];
}

- (void)endTabBarSearchIfTabIsHidden:(PTYTab *)tab {
    if ([self tabIsHiddenByTabBarSearch:tab]) {
        DLog(@"Acting on %@, which the search hides; end the tab bar search", tab);
        [self clearTabBarSearch];
    }
}

// The user is changing these tabs (renaming or regrouping them) in `block`.
// If that makes a shown one stop matching, end the search so it doesn't
// vanish from under them. One the search already hid doesn't count.
- (void)performUserChangeToTabs:(NSArray<PTYTab *> *)tabs block:(void (NS_NOESCAPE ^)(void))block {
    NSMutableArray<PTYTab *> *shown = [NSMutableArray array];
    if ([self isSearchingTabBar]) {
        for (PTYTab *tab in tabs) {
            if (![self tabIsHiddenByTabBarSearch:tab]) {
                [shown addObject:tab];
            }
        }
    }
    block();
    for (PTYTab *tab in shown) {
        if ([self tabIsHiddenByTabBarSearch:tab]) {
            DLog(@"%@ stopped matching after the user changed it; end the tab bar search", tab);
            [self clearTabBarSearch];
            return;
        }
    }
}

// Whether a search is on and hides `tab`.
- (BOOL)tabIsHiddenByTabBarSearch:(PTYTab *)tab {
    if (![self isSearchingTabBar]) {
        return NO;
    }
    NSArray<PTYTab *> *tabs = self.tabs;
    const NSUInteger index = [tabs indexOfObjectIdenticalTo:tab];
    if (index == NSNotFound) {
        return NO;
    }
    return [[self tabBarSearchResultForTabs:tabs].hidden[index] boolValue];
}

- (BOOL)isSearchingTabBar {
    return [[self tabBarSearchQuery] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0;
}

// What a tab draws (see +[iTermTabBarSearch searchedTextsWithLabel:...]).
// What `tab` shows now: its label, then its rich content lines.
- (NSArray *)tabBarSearchRawTextsForTab:(PTYTab *)tab {
    NSArray<NSString *> *richLines = [tab.activeSession.tabContentLines mapWithBlock:^id(PSMTabRichLine *line) {
        return line.visibleText;
    }] ?: @[];
    return @[ [tab.tabViewItem.label removingHTMLFromTabTitleIfNeeded] ?: @"", richLines ];
}

// What the search matches `tab` against. With `useSnapshot`, while the
// pointer is over the bar, that's the text last applied to the bar, so what
// it shows and what navigation and selection go by agree. Its pinned state,
// which picks which of its texts count, is always current.
- (NSArray<NSString *> *)tabBarSearchTextsForTab:(PTYTab *)tab
                                     useSnapshot:(BOOL)useSnapshot
                                           store:(BOOL)store {
    NSNumber *key = @(tab.uniqueId);
    NSArray *raw = useSnapshot ? _tabBarSearchTextSnapshot[key] : nil;
    if (!raw) {
        raw = [self tabBarSearchRawTextsForTab:tab];
    }
    if (store) {
        if (!_tabBarSearchTextSnapshot) {
            _tabBarSearchTextSnapshot = [[NSMutableDictionary alloc] init];
        }
        _tabBarSearchTextSnapshot[key] = raw;
    }
    return [iTermTabBarSearch searchedTextsWithLabel:raw[0]
                                           richLines:raw[1]
                                              pinned:tab.isPinned];
}

// A tab's text changed. While searching, whether it matches may have too.
- (void)tabBarSearchTextDidChange {
    if (![self isSearchingTabBar] || _tabBarSearchUpdatePending) {
        return;
    }
    _tabBarSearchUpdatePending = YES;
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf tabBarSearchTextDidChangeLater];
    });
}

- (void)tabBarSearchTextDidChangeLater {
    _tabBarSearchUpdatePending = NO;
    if (![self isSearchingTabBar]) {
        return;
    }
    if (_contentView.tabBarControl.pointerIsHoldingTabs) {
        DLog(@"Tab text changed with the pointer holding the tab bar; wait for it to leave or rest");
        _tabBarSearchTextsChangedUnderPointer = YES;
        return;
    }
    [self updateTabGroupsForSearch];
}

// Apply text changes that waited for the pointer to leave the bar or stop
// moving over it, if it has. Called when it does, and as a fallback when the window stops being
// key or a drag ends, in case no exit arrives.
- (void)applyTabBarSearchTextChangesHeldBackByPointer {
    if (!_tabBarSearchTextsChangedUnderPointer || _contentView.tabBarControl.pointerIsHoldingTabs) {
        return;
    }
    if ([self isSearchingTabBar]) {
        DLog(@"The pointer released the tab bar; apply the text changes that waited");
        // Clears the flag.
        [self updateTabGroupsForSearch];
    } else {
        _tabBarSearchTextsChangedUnderPointer = NO;
    }
}

// PSMTabBarControlDelegate
- (void)tabViewPointerDidReleaseTabBar:(NSTabView *)tabView {
    [self applyTabBarSearchTextChangesHeldBackByPointer];
    [_tabBarOrder applyChangesHeldBackByPointer];
}

// Return: go to the first match and back to the terminal.
- (void)commitTabBarSearch {
    NSArray<PTYTab *> *tabs = [[self tabs] filteredArrayUsingBlock:^BOOL(PTYTab *aTab) {
        return aTab.tabViewItem != nil;
    }];
    iTermTabBarSearchResult *result = [self tabBarSearchResultForTabs:tabs];
    // The selected tab if it matches, as when the user moved to a later
    // match before pressing Return; otherwise the first match.
    const NSUInteger current = [tabs indexOfObject:self.currentTab];
    const NSInteger index = (current != NSNotFound && [result.matches[current] boolValue]) ? (NSInteger)current : result.firstMatchIndex;
    PTYTab *match = (result.isSearching && index != NSNotFound) ? tabs[index] : nil;
    DLog(@"Commit tab bar search, going to %@", match);
    if (result.isSearching && !match) {
        // Leave the query so a typo can be fixed.
        NSBeep();
        return;
    }
    // Select it first, so ending the search opens only its group, not that of
    // a tab passed through on the way.
    if (match) {
        [_contentView.tabView selectTabViewItem:match.tabViewItem];
    }
    [self endTabBarSearch];
}

// Esc: clear the search and go back to the terminal.
- (void)endTabBarSearch {
    DLog(@"End tab bar search");
    [self clearTabBarSearch];
    [self.currentSession takeFocus];
}

// PSMTabBarControlDelegate. Groups are shown differently during a search, so
// where a dragged one would land is unclear.
- (BOOL)tabView:(NSTabView *)aTabView shouldDragTabGroup:(NSString *)groupID {
    // A bar with sections has no group chips to drag, only section headings.
    return !_layoutLocked && ![self isSearchingTabBar] && ![self tabBarHidesTabGroups];
}

- (void)tabAddSwiftyStringsToGraph:(iTermSwiftyStringGraph *)graph {
    [graph addSwiftyString:_windowTitleOverrideSwiftyString
            withFormatPath:iTermVariableKeyWindowTitleOverrideFormat
            evaluationPath:iTermVariableKeyWindowTitleOverride
                     scope:self.scope];
}

- (void)tabSessionDidChangeTransparency:(PTYTab *)tab {
    // In case the last pane just becamse opaque, we can drop the visual effect view in the fake window title bar.
    [_contentView invalidateAutomaticTabBarBackingHiding];
    if (tab == self.currentTab) {
        [self haveTransparentPaneDidChange];
    }
}

- (BOOL)miniaturizedWindowShouldPreserveFrameUntilDeminiaturized {
    if (self.window.isMiniaturized) {
        switch (self.windowType) {
            case WINDOW_TYPE_NORMAL:
            case WINDOW_TYPE_NO_TITLE_BAR:
            case WINDOW_TYPE_ACCESSORY:
            case WINDOW_TYPE_CENTERED:
            case WINDOW_TYPE_COMPACT_CENTERED:
            case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
                RLog(@"Returning YES");
                return YES;
            case WINDOW_TYPE_MAXIMIZED:
            case WINDOW_TYPE_COMPACT_MAXIMIZED:
            case WINDOW_TYPE_TOP_PERCENTAGE:
            case WINDOW_TYPE_LEFT_PERCENTAGE:
            case WINDOW_TYPE_RIGHT_PERCENTAGE:
            case WINDOW_TYPE_BOTTOM_PERCENTAGE:
            case WINDOW_TYPE_TOP_CELLS:
            case WINDOW_TYPE_LEFT_CELLS:
            case WINDOW_TYPE_RIGHT_CELLS:
            case WINDOW_TYPE_BOTTOM_CELLS:
            case WINDOW_TYPE_LION_FULL_SCREEN:
            case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            case WINDOW_TYPE_COMPACT:
                break;
        }
    }

    RLog(@"Returning NO");
    return NO;
}

// Allow frame to go off-screen while hotkey window is sliding in or out.
- (BOOL)terminalWindowShouldConstrainFrameToScreen {
    if ([self miniaturizedWindowShouldPreserveFrameUntilDeminiaturized]) {
        _constrainFrameAfterDeminiaturization = YES;
        return NO;
    }
    iTermProfileHotKey *profileHotKey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self];
    return !([profileHotKey rollingIn] || [profileHotKey rollingOut]);
}

- (NSRect)terminalWindowConstrainFrame:(NSRect)frame
                              toScreen:(NSScreen *)screen
                      appKitConstraint:(NSRect (^ NS_NOESCAPE)(void))appKitConstraint {
    return [self constrainFrame:frame toScreen:screen appKitConstraint:appKitConstraint];
}

- (NSColor *)terminalWindowDecorationBackgroundColor {
    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    if (self.shouldUseMinimalStyle) {
        return [self minimalTabStyleBackgroundColor];
    } else {
        CGFloat whiteLevel = 0;
        switch ([self.window.effectiveAppearance it_tabStyle:preferredStyle]) {
            case TAB_STYLE_AUTOMATIC:
            case TAB_STYLE_COMPACT:
            case TAB_STYLE_MINIMAL:
                assert(NO);
            case TAB_STYLE_LIGHT:
                whiteLevel = 0.70;
                break;
            case TAB_STYLE_LIGHT_HIGH_CONTRAST:
                whiteLevel = 0.80;
                break;
            case TAB_STYLE_DARK:
                whiteLevel = 0.27;
                break;
            case TAB_STYLE_DARK_HIGH_CONTRAST:
                whiteLevel = 0.17;
                break;
        }

        return [NSColor colorWithCalibratedWhite:whiteLevel alpha:1];
    }
}

- (NSColor *)terminalWindowDecorationControlColor {
    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    if (self.shouldUseMinimalStyle) {
        if ([iTermAdvancedSettingsModel minimalSplitPaneDividerProminence] == 0 &&
            ![iTermPreferences dimOnlyText] &&
            [iTermPreferences boolForKey:kPreferenceKeyDimInactiveSplitPanes]) {
            // Use the dimmed background color to keep the divider invisible. Issue 9327.
            PTYSession *currentSession = [self currentSession];
            NSArray<NSColor *> *candidates = [[self.allSessions mapWithBlock:^NSColor *(PTYSession *session) {
                if (session == currentSession) {
                    return nil;
                }
                return [session effectiveProcessedBackgroundColor];
            }] uniq];
            if (candidates.count == 1) {
                return candidates[0];
            }
        }
        NSColor *color = [self terminalWindowDecorationBackgroundColor];
        const CGFloat perceivedBrightness = [color perceivedBrightness];
        const CGFloat target = perceivedBrightness < 0.5 ? 1 : 0;
        return [color colorDimmedBy:[iTermAdvancedSettingsModel minimalSplitPaneDividerProminence]
                   towardsGrayLevel:target];
    }
    switch ([self.window.effectiveAppearance it_tabStyle:preferredStyle]) {
        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_COMPACT:
        case TAB_STYLE_MINIMAL:
            assert(NO);
            
        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
            return [NSColor lightGrayColor];
            break;
        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
            return [NSColor darkGrayColor];
            break;
    }
}

- (id<PSMTabStyle>)terminalWindowTabStyle {
    return _contentView.tabBarControl.style;
}

- (NSColor *)terminalWindowDecorationTextColorForBackgroundColor:(NSColor *)backgroundColor {
    return [[iTermTheme sharedInstance] terminalWindowDecorationTextColorForBackgroundColor:backgroundColor
                                                                        effectiveAppearance:self.window.effectiveAppearance
                                                                                   tabStyle:_contentView.tabBarControl.style
                                                                              mainAndActive:(self.window.isMainWindow && NSApp.isActive)];
}

- (BOOL)shouldUseMinimalStyle {
    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    return (preferredStyle == TAB_STYLE_MINIMAL);
}

- (BOOL)terminalWindowUseMinimalStyle {
    return self.shouldUseMinimalStyle;
}

- (BOOL)terminalWindowShouldHaveTitlebarSeparator {
    if (togglingLionFullScreen_ || [self lionFullScreen]) {
        return YES;
    }
    if (_contentView.tabBarControlOnLoan) {
        return NO;
    }
    if (!_contentView.tabBarShouldBeVisible) {
        return YES;
    }
    switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
        case PSMTab_TopTab:
            return NO;
        case PSMTab_LeftTab:
        case PSMTab_RightTab:
        case PSMTab_BottomTab:
            return YES;
    }
    // Shouldn't happen
    return YES;
}

- (void)terminalWindowWillMoveToScreen:(NSScreen *)screen {
    RLog(@"moving to screen with frame %@. self=%@", NSStringFromRect(screen.frame), self);
    if (!_windowPositioner.isAnchoredToScreen) {
        RLog(@"Not anchored, do nothing");
        return;
    }
    NSArray<NSScreen *> *screens = [NSScreen screens];
    const int anchoredScreenNumber = [_windowPositioner getAnchoredScreenNumber];
    if (anchoredScreenNumber >= screens.count) {
        RLog(@"Am anchored to screen %@ but there aren't that many screens. Unanchor", @(anchoredScreenNumber));
        [_windowPositioner clearScreenAnchor];
        return;
    }

    NSScreen *currentScreen = screens[anchoredScreenNumber];
    if (NSEqualRects(currentScreen.frame, screen.frame)) {
        RLog(@"New screen has same frame. Doing nothing.");
        return;
    }
    RLog(@"Current screen has frame %@. Moving.", NSStringFromRect(currentScreen.frame));
    [_windowPositioner clearScreenAnchor];
}

- (void)moveToScreen:(NSScreen *)screen {
    const NSRect originalFrame = self.window.frame;
    NSRect destinationFrame;
    const NSRect sourceScreenFrame = self.fullScreen ? self.window.screen.frame : self.window.screen.visibleFrame;
    const NSRect destinationScreenFrame = self.fullScreen ? screen.frame : screen.visibleFrame;
    const NSPoint originOffset = NSMakePoint(originalFrame.origin.x - sourceScreenFrame.origin.x,
                                             originalFrame.origin.y - sourceScreenFrame.origin.y);
    const NSPoint offsetFraction = NSMakePoint(originOffset.x / sourceScreenFrame.size.width,
                                               originOffset.y / sourceScreenFrame.size.height);
    const NSPoint destinationOrigin = NSMakePoint(destinationScreenFrame.origin.x + offsetFraction.x * destinationScreenFrame.size.width,
                                                  destinationScreenFrame.origin.y + offsetFraction.y * destinationScreenFrame.size.height);
    destinationFrame.origin = destinationOrigin;
    destinationFrame.size.height = MIN(originalFrame.size.height, destinationScreenFrame.size.height);
    destinationFrame.size.width = MIN(originalFrame.size.width, destinationScreenFrame.size.width);

    // Move towards origin to fit
    CGFloat overage;
    overage = MAX(0, NSMaxX(destinationFrame) - NSMaxX(destinationScreenFrame));
    destinationFrame.origin.x = MAX(destinationScreenFrame.origin.x, destinationFrame.origin.x - overage);
    overage = MAX(0, NSMaxY(destinationFrame) - NSMaxY(destinationScreenFrame));
    destinationFrame.origin.y = MAX(destinationScreenFrame.origin.y, destinationFrame.origin.y - overage);
    RLog(@"Failed to move window. Current screen is %@. Desired screen is %@. originalFrame=%@ destinationFrame=%@ sourceScreenFrame=%@ destinationScreenFrame=%@ originOffset=%@ offsetFraction=%@ destinationOrigin=%@",
         self.window.screen,
         screen,
         NSStringFromRect(originalFrame),
         NSStringFromRect(destinationFrame),
         NSStringFromRect(sourceScreenFrame),
         NSStringFromRect(destinationScreenFrame),
         NSStringFromPoint(originOffset),
         NSStringFromPoint(offsetFraction),
         NSStringFromPoint(destinationOrigin));
    [self.window setFrame:destinationFrame display:NO];
    [self canonicalizeWindowFrame];
}

- (void)terminalWindowDidMoveToScreen:(NSScreen *)screen {
    if (self.window &&
        ![self.window.screen.it_uniqueKey isEqualToString:screen.it_uniqueKey] &&
        !self.window.isFullScreen) {
        RLog(@"Hit the backstop");
        [self moveToScreen:screen];
    }
    if (_needsCanonicalize) {
        RLog(@"moveToScreen finished so do deferred frame canonicalization");
        [self canonicalizeWindowFrame];
    }
    _needsCanonicalize = NO;
}

- (PTYWindowTitleBarFlavor)ptyWindowTitleBarFlavor {
    if (self.lionFullScreen || togglingLionFullScreen_) {
        return PTYWindowTitleBarFlavorDefault;
    }
    switch (_windowType) {
        case WINDOW_TYPE_LION_FULL_SCREEN:
            // This shouldn't happen.
            return PTYWindowTitleBarFlavorDefault;

        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_TOP_CELLS:
            return PTYWindowTitleBarFlavorZeroPoints;

        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            return PTYWindowTitleBarFlavorOnePoint;
    }

    assert(NO);
}

- (void)ptyWindowDidMakeKeyAndOrderFront:(id<PTYWindow>)window {
    RLog(@"%@", self);
    [[self currentTab] recheckBlur];
}

- (BOOL)ptyWindowIsDraggable:(id<PTYWindow>)window {
    if (self.lionFullScreen || togglingLionFullScreen_) {
        return NO;
    }
    switch (_windowType) {
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
            return NO;

        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
            return YES;
    }

    assert(NO);
}

- (void)closeSession:(PTYSession *)aSession {
    [self closeSession:aSession soft:NO];
}

- (void)softCloseSession:(PTYSession *)aSession
{
    [self closeSession:aSession soft:YES];
}

typedef NS_ENUM(NSInteger, iTermCloseSubject) {
    iTermCloseSubjectTab,
    iTermCloseSubjectTabLocked,
    iTermCloseSubjectPinnedTab,
    iTermCloseSubjectPinnedTabLocked,
    iTermCloseSubjectMultiPaneTab,
    iTermCloseSubjectMultiPaneTabLocked,
    iTermCloseSubjectPinnedMultiPaneTab,
    iTermCloseSubjectPinnedMultiPaneTabLocked,
    iTermCloseSubjectSession,
    iTermCloseSubjectLockedSession,
    iTermCloseSubjectWindow,
    iTermCloseSubjectWindowLocked,
};

// A complete localized close-confirmation body per (subject x job situation). We do not inject a
// reusable subject noun phrase into a frame, because its case, gender, and number agreement with
// the sentence differ by language; each whole sentence is its own translatable string.
- (NSString *)closeConfirmationBodyForSubject:(iTermCloseSubject)subject
                                  sortedNames:(NSArray *)sortedNames {
    const NSUInteger count = sortedNames.count;
    NSString *const job = sortedNames.firstObject;
    NSString *const joined = [sortedNames componentsJoinedWithOxfordComma];
    // The trailing “N others” varies by plural on the extra count (String Catalog
    // Vary-by-Plural; see CLAUDE.md), then is folded in as a self-contained count phrase.
    NSString *const others = count > 10
        ? [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.NMoreJobs", nil, [NSBundle mainBundle], @"%ld others", @"Count of additional running jobs beyond those listed; %ld is the number"), (long)count - 10]
        : @"";
    switch (subject) {
        case iTermCloseSubjectTab:
            if (count == 1) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Tab.One", nil, [NSBundle mainBundle], @"This tab is running %@.", @"Close-confirmation body when a tab is running a single job; %@ is the job name"), job];
            }
            if (count > 1 && count <= 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Tab.Jobs", nil, [NSBundle mainBundle], @"This tab is running the following jobs: %@.", @"Close-confirmation body when a tab is running several jobs; %@ is the job list"), joined];
            }
            if (count > 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Tab.JobsPlus", nil, [NSBundle mainBundle], @"This tab is running the following jobs: %1$@, plus %2$@.", @"Close-confirmation body when a tab is running many jobs; %1$@ is a job list and %2$@ is a count like “5 others”"), joined, others];
            }
            return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Tab.Closed", nil, [NSBundle mainBundle], @"This tab will be closed.", @"Close-confirmation body when a tab with no running jobs will be closed");
        case iTermCloseSubjectTabLocked:
            if (count == 1) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.TabLocked.One", nil, [NSBundle mainBundle], @"This tab (with a locked session) is running %@.", @"Close-confirmation body when a tab with a locked session is running a single job; %@ is the job name"), job];
            }
            if (count > 1 && count <= 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.TabLocked.Jobs", nil, [NSBundle mainBundle], @"This tab (with a locked session) is running the following jobs: %@.", @"Close-confirmation body when a tab with a locked session is running several jobs; %@ is the job list"), joined];
            }
            if (count > 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.TabLocked.JobsPlus", nil, [NSBundle mainBundle], @"This tab (with a locked session) is running the following jobs: %1$@, plus %2$@.", @"Close-confirmation body when a tab with a locked session is running many jobs; %1$@ is a job list and %2$@ is a count like “5 others”"), joined, others];
            }
            return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.TabLocked.Closed", nil, [NSBundle mainBundle], @"This tab (with a locked session) will be closed.", @"Close-confirmation body when a tab with a locked session with no running jobs will be closed");
        case iTermCloseSubjectPinnedTab:
            if (count == 1) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedTab.One", nil, [NSBundle mainBundle], @"This pinned tab is running %@.", @"Close-confirmation body when a pinned tab is running a single job; %@ is the job name"), job];
            }
            if (count > 1 && count <= 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedTab.Jobs", nil, [NSBundle mainBundle], @"This pinned tab is running the following jobs: %@.", @"Close-confirmation body when a pinned tab is running several jobs; %@ is the job list"), joined];
            }
            if (count > 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedTab.JobsPlus", nil, [NSBundle mainBundle], @"This pinned tab is running the following jobs: %1$@, plus %2$@.", @"Close-confirmation body when a pinned tab is running many jobs; %1$@ is a job list and %2$@ is a count like “5 others”"), joined, others];
            }
            return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedTab.Closed", nil, [NSBundle mainBundle], @"This pinned tab will be closed.", @"Close-confirmation body when a pinned tab with no running jobs will be closed");
        case iTermCloseSubjectPinnedTabLocked:
            if (count == 1) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedTabLocked.One", nil, [NSBundle mainBundle], @"This pinned tab (with a locked session) is running %@.", @"Close-confirmation body when a pinned tab with a locked session is running a single job; %@ is the job name"), job];
            }
            if (count > 1 && count <= 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedTabLocked.Jobs", nil, [NSBundle mainBundle], @"This pinned tab (with a locked session) is running the following jobs: %@.", @"Close-confirmation body when a pinned tab with a locked session is running several jobs; %@ is the job list"), joined];
            }
            if (count > 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedTabLocked.JobsPlus", nil, [NSBundle mainBundle], @"This pinned tab (with a locked session) is running the following jobs: %1$@, plus %2$@.", @"Close-confirmation body when a pinned tab with a locked session is running many jobs; %1$@ is a job list and %2$@ is a count like “5 others”"), joined, others];
            }
            return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedTabLocked.Closed", nil, [NSBundle mainBundle], @"This pinned tab (with a locked session) will be closed.", @"Close-confirmation body when a pinned tab with a locked session with no running jobs will be closed");
        case iTermCloseSubjectMultiPaneTab:
            if (count == 1) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.MultiPaneTab.One", nil, [NSBundle mainBundle], @"This multi-pane tab is running %@.", @"Close-confirmation body when a multi-pane tab is running a single job; %@ is the job name"), job];
            }
            if (count > 1 && count <= 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.MultiPaneTab.Jobs", nil, [NSBundle mainBundle], @"This multi-pane tab is running the following jobs: %@.", @"Close-confirmation body when a multi-pane tab is running several jobs; %@ is the job list"), joined];
            }
            if (count > 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.MultiPaneTab.JobsPlus", nil, [NSBundle mainBundle], @"This multi-pane tab is running the following jobs: %1$@, plus %2$@.", @"Close-confirmation body when a multi-pane tab is running many jobs; %1$@ is a job list and %2$@ is a count like “5 others”"), joined, others];
            }
            return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.MultiPaneTab.Closed", nil, [NSBundle mainBundle], @"This multi-pane tab will be closed.", @"Close-confirmation body when a multi-pane tab with no running jobs will be closed");
        case iTermCloseSubjectMultiPaneTabLocked:
            if (count == 1) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.MultiPaneTabLocked.One", nil, [NSBundle mainBundle], @"This multi-pane tab (with locked sessions) is running %@.", @"Close-confirmation body when a multi-pane tab with locked sessions is running a single job; %@ is the job name"), job];
            }
            if (count > 1 && count <= 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.MultiPaneTabLocked.Jobs", nil, [NSBundle mainBundle], @"This multi-pane tab (with locked sessions) is running the following jobs: %@.", @"Close-confirmation body when a multi-pane tab with locked sessions is running several jobs; %@ is the job list"), joined];
            }
            if (count > 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.MultiPaneTabLocked.JobsPlus", nil, [NSBundle mainBundle], @"This multi-pane tab (with locked sessions) is running the following jobs: %1$@, plus %2$@.", @"Close-confirmation body when a multi-pane tab with locked sessions is running many jobs; %1$@ is a job list and %2$@ is a count like “5 others”"), joined, others];
            }
            return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.MultiPaneTabLocked.Closed", nil, [NSBundle mainBundle], @"This multi-pane tab (with locked sessions) will be closed.", @"Close-confirmation body when a multi-pane tab with locked sessions with no running jobs will be closed");
        case iTermCloseSubjectPinnedMultiPaneTab:
            if (count == 1) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedMultiPaneTab.One", nil, [NSBundle mainBundle], @"This pinned multi-pane tab is running %@.", @"Close-confirmation body when a pinned multi-pane tab is running a single job; %@ is the job name"), job];
            }
            if (count > 1 && count <= 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedMultiPaneTab.Jobs", nil, [NSBundle mainBundle], @"This pinned multi-pane tab is running the following jobs: %@.", @"Close-confirmation body when a pinned multi-pane tab is running several jobs; %@ is the job list"), joined];
            }
            if (count > 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedMultiPaneTab.JobsPlus", nil, [NSBundle mainBundle], @"This pinned multi-pane tab is running the following jobs: %1$@, plus %2$@.", @"Close-confirmation body when a pinned multi-pane tab is running many jobs; %1$@ is a job list and %2$@ is a count like “5 others”"), joined, others];
            }
            return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedMultiPaneTab.Closed", nil, [NSBundle mainBundle], @"This pinned multi-pane tab will be closed.", @"Close-confirmation body when a pinned multi-pane tab with no running jobs will be closed");
        case iTermCloseSubjectPinnedMultiPaneTabLocked:
            if (count == 1) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedMultiPaneTabLocked.One", nil, [NSBundle mainBundle], @"This pinned multi-pane tab (with locked sessions) is running %@.", @"Close-confirmation body when a pinned multi-pane tab with locked sessions is running a single job; %@ is the job name"), job];
            }
            if (count > 1 && count <= 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedMultiPaneTabLocked.Jobs", nil, [NSBundle mainBundle], @"This pinned multi-pane tab (with locked sessions) is running the following jobs: %@.", @"Close-confirmation body when a pinned multi-pane tab with locked sessions is running several jobs; %@ is the job list"), joined];
            }
            if (count > 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedMultiPaneTabLocked.JobsPlus", nil, [NSBundle mainBundle], @"This pinned multi-pane tab (with locked sessions) is running the following jobs: %1$@, plus %2$@.", @"Close-confirmation body when a pinned multi-pane tab with locked sessions is running many jobs; %1$@ is a job list and %2$@ is a count like “5 others”"), joined, others];
            }
            return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.PinnedMultiPaneTabLocked.Closed", nil, [NSBundle mainBundle], @"This pinned multi-pane tab (with locked sessions) will be closed.", @"Close-confirmation body when a pinned multi-pane tab with locked sessions with no running jobs will be closed");
        case iTermCloseSubjectSession:
            if (count == 1) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Session.One", nil, [NSBundle mainBundle], @"This session is running %@.", @"Close-confirmation body when a session is running a single job; %@ is the job name"), job];
            }
            if (count > 1 && count <= 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Session.Jobs", nil, [NSBundle mainBundle], @"This session is running the following jobs: %@.", @"Close-confirmation body when a session is running several jobs; %@ is the job list"), joined];
            }
            if (count > 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Session.JobsPlus", nil, [NSBundle mainBundle], @"This session is running the following jobs: %1$@, plus %2$@.", @"Close-confirmation body when a session is running many jobs; %1$@ is a job list and %2$@ is a count like “5 others”"), joined, others];
            }
            return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Session.Closed", nil, [NSBundle mainBundle], @"This session will be closed.", @"Close-confirmation body when a session with no running jobs will be closed");
        case iTermCloseSubjectLockedSession:
            if (count == 1) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.LockedSession.One", nil, [NSBundle mainBundle], @"This locked session is running %@.", @"Close-confirmation body when a locked session is running a single job; %@ is the job name"), job];
            }
            if (count > 1 && count <= 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.LockedSession.Jobs", nil, [NSBundle mainBundle], @"This locked session is running the following jobs: %@.", @"Close-confirmation body when a locked session is running several jobs; %@ is the job list"), joined];
            }
            if (count > 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.LockedSession.JobsPlus", nil, [NSBundle mainBundle], @"This locked session is running the following jobs: %1$@, plus %2$@.", @"Close-confirmation body when a locked session is running many jobs; %1$@ is a job list and %2$@ is a count like “5 others”"), joined, others];
            }
            return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.LockedSession.Closed", nil, [NSBundle mainBundle], @"This locked session will be closed.", @"Close-confirmation body when a locked session with no running jobs will be closed");
        case iTermCloseSubjectWindow:
            if (count == 1) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Window.One", nil, [NSBundle mainBundle], @"This window is running %@.", @"Close-confirmation body when a window is running a single job; %@ is the job name"), job];
            }
            if (count > 1 && count <= 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Window.Jobs", nil, [NSBundle mainBundle], @"This window is running the following jobs: %@.", @"Close-confirmation body when a window is running several jobs; %@ is the job list"), joined];
            }
            if (count > 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Window.JobsPlus", nil, [NSBundle mainBundle], @"This window is running the following jobs: %1$@, plus %2$@.", @"Close-confirmation body when a window is running many jobs; %1$@ is a job list and %2$@ is a count like “5 others”"), joined, others];
            }
            return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Window.Closed", nil, [NSBundle mainBundle], @"This window will be closed.", @"Close-confirmation body when a window with no running jobs will be closed");
        case iTermCloseSubjectWindowLocked:
            if (count == 1) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.WindowLocked.One", nil, [NSBundle mainBundle], @"This window (with locked sessions) is running %@.", @"Close-confirmation body when a window with locked sessions is running a single job; %@ is the job name"), job];
            }
            if (count > 1 && count <= 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.WindowLocked.Jobs", nil, [NSBundle mainBundle], @"This window (with locked sessions) is running the following jobs: %@.", @"Close-confirmation body when a window with locked sessions is running several jobs; %@ is the job list"), joined];
            }
            if (count > 10) {
                return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.WindowLocked.JobsPlus", nil, [NSBundle mainBundle], @"This window (with locked sessions) is running the following jobs: %1$@, plus %2$@.", @"Close-confirmation body when a window with locked sessions is running many jobs; %1$@ is a job list and %2$@ is a count like “5 others”"), joined, others];
            }
            return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.WindowLocked.Closed", nil, [NSBundle mainBundle], @"This window (with locked sessions) will be closed.", @"Close-confirmation body when a window with locked sessions with no running jobs will be closed");
    }
    return @"";
}

// Names of the jobs running in all the live sessions in `sessions`, excluding login.
- (NSArray<NSString *> *)jobNamesForSessions:(NSArray<PTYSession *> *)sessions {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (PTYSession *aSession in sessions) {
        if ([aSession exited]) {
            continue;
        }
        [names addObjectsFromArray:[aSession.childJobNameTuples mapWithBlock:^id(iTermTuple<NSString *,NSString *> *tuple) {
            if ([tuple.firstObject isEqualToString:@"login"]) {
                return nil;
            }
            return tuple.secondObject.lastPathComponent;
        }]];
    }
    return names;
}

// Describes the jobs running in a batch of tabs being closed together. Returns nil if none are
// running anything. A few jobs get a sentence; more get one bullet per tab.
- (NSString *)closeConfirmationBodyForTabs:(NSArray<PTYTab *> *)tabs {
    const NSUInteger maxJobsInSentence = 3;
    NSMutableArray<NSString *> *allNames = [NSMutableArray array];
    NSMutableArray<NSString *> *bullets = [NSMutableArray array];
    PTYTab *lastTabWithJobs = nil;
    NSUInteger numberOfTabsWithJobs = 0;
    for (PTYTab *aTab in tabs) {
        NSArray<NSString *> *names = [self jobNamesForSessions:aTab.sessions];
        if (names.count == 0) {
            continue;
        }
        numberOfTabsWithJobs += 1;
        lastTabWithJobs = aTab;
        [allNames addObjectsFromArray:names];
        NSString *line = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Tabs.Bullet", nil, [NSBundle mainBundle], @"Tab #%1$d: %2$@", @"One line in a list of tabs being closed and the jobs each is running; %1$d is the tab number and %2$@ is its job list"),
                          aTab.tabNumber,
                          [[names countedInstancesStrings] componentsJoinedWithOxfordComma]];
        // Localization unneeded
        [bullets addObject:[@"• " stringByAppendingString:line]];
    }
    if (allNames.count == 0) {
        return nil;
    }
    NSArray<NSString *> *sortedNames = [allNames countedInstancesStrings];
    if (sortedNames.count <= maxJobsInSentence) {
        NSString *joined = [sortedNames componentsJoinedWithOxfordComma];
        if (numberOfTabsWithJobs == 1) {
            return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Tabs.OneTab", nil, [NSBundle mainBundle], @"Tab #%1$d is running %2$@.", @"Close-confirmation body when closing several tabs and only one is running jobs; %1$d is the tab number and %2$@ is its job list"), lastTabWithJobs.tabNumber, joined];
        }
        return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Tabs.Jobs", nil, [NSBundle mainBundle], @"The tabs being closed are running %@.", @"Close-confirmation body when closing several tabs that are running a few jobs; %@ is the job list"), joined];
    }
    NSString *heading = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Tabs.List", nil, [NSBundle mainBundle], @"The tabs being closed are running the following jobs:", @"Close-confirmation body when closing several tabs that are running many jobs; a bulleted list of tabs and their jobs follows");
    return [[@[ heading ] arrayByAddingObjectsFromArray:bullets] componentsJoinedByString:@"\n"];
}

// Asks before closing a batch of tabs if any of them would ask when closed on its own, or if the
// multiple-sessions preference applies. `alwaysConfirm` asks even if nothing else calls for it.
// Returns YES if the tabs should be closed.
- (BOOL)confirmCloseTabs:(NSArray<PTYTab *> *)tabs
                question:(NSString *)question
           alwaysConfirm:(BOOL)alwaysConfirm {
    BOOL mustAsk = alwaysConfirm;
    NSMutableArray<PTYSession *> *sessions = [NSMutableArray array];
    NSUInteger numClosing = 0;
    for (PTYTab *aTab in tabs) {
        const NSUInteger numLive = [[aTab.sessions filteredArrayUsingBlock:^BOOL(PTYSession *session) {
            return !session.exited;
        }] count];
        if (aTab.isPinned) {
            mustAsk = YES;
        }
        if (numLive > 0 && aTab.promptOnCloseReason.hasReason) {
            mustAsk = YES;
        }
        numClosing += numLive;
        [sessions addObjectsFromArray:aTab.sessions];
    }
    if (numClosing > 1 &&
        [iTermPreferences boolForKey:kPreferenceKeyConfirmClosingMultipleTabs]) {
        mustAsk = YES;
    }
    DLog(@"Closing %@ tabs with %@ live sessions. mustAsk=%@", @(tabs.count), @(numClosing), @(mustAsk));
    if (!mustAsk) {
        return YES;
    }

    NSString *count = [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.TabCount", nil, [NSBundle mainBundle], @"%lu tabs", @"A count of tabs shown in a close-confirmation; %lu is the number of tabs"), (unsigned long)tabs.count];
    NSMutableArray<NSString *> *paragraphs = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"%@ (%@)", question, count]];
    NSString *body = [self closeConfirmationBodyForTabs:tabs];
    if (body) {
        [paragraphs addObject:body];
    }
    const BOOL anyIsLocked = [sessions anyWithBlock:^BOOL(PTYSession *session) {
        return session.locked;
    }];
    if (anyIsLocked) {
        [paragraphs addObject:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseBody.Tabs.Locked", nil, [NSBundle mainBundle], @"Some of these tabs have locked sessions.", @"Added to a close-confirmation for several tabs when at least one has a locked session")];
    }
    NSString *cascade = [iTermWorkgroupInstance closeCascadeWarningForSessions:sessions];
    if (cascade.length > 0) {
        [paragraphs addObject:cascade];
    }

    // The PseudoTerminal might close while the dialog is open so keep it around for now.
    [[self retain] autorelease];
    const iTermWarningSelection selection =
        [iTermWarning showWarningWithTitle:[paragraphs componentsJoinedByString:@"\n\n"]
                                   actions:@[ NSLocalizedStringWithDefaultValue(@"General.Close", nil, [NSBundle mainBundle], @"Close", @"Close: used on buttons and menu items"), iTermLocalizedCancel() ]
                                 accessory:nil
                                identifier:@"NoSyncCloseTabGroup"
                               silenceable:kiTermWarningTypePersistent
                                   heading:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseTabsHeading", nil, [NSBundle mainBundle], @"Close Tabs", @"Warning heading shown when closing multiple tabs")
                                    window:self.window];
    return selection == kiTermWarningSelection0;
}

- (BOOL)confirmCloseForSessions:(NSArray *)sessions
                        subject:(iTermCloseSubject)subject
                     closeTitle:(NSString *)closeTitle {
    return [self confirmCloseForSessions:sessions
                                 subject:subject
                              closeTitle:closeTitle
                       additionalMessage:nil];
}

- (BOOL)confirmCloseForSessions:(NSArray *)sessions
                        subject:(iTermCloseSubject)subject
                     closeTitle:(NSString *)closeTitle
              additionalMessage:(NSString *)additionalMessage
{
    NSArray *sortedNames = [[self jobNamesForSessions:sessions] countedInstancesStrings];
    NSString *message = [self closeConfirmationBodyForSubject:subject sortedNames:sortedNames];
    if (additionalMessage.length > 0) {
        message = [NSString stringWithFormat:@"%@\n\n%@", message, additionalMessage];
    }
    // The PseudoTerminal might close while the dialog is open so keep it around for now.
    [[self retain] autorelease];

    const iTermWarningSelection selection =
        [iTermWarning showWarningWithTitle:message
                                   actions:@[ iTermLocalizedOK(), iTermLocalizedCancel() ]
                             actionMapping:nil
                                 accessory:nil
                                identifier:nil
                               silenceable:kiTermWarningTypePersistent
                                   heading:closeTitle
                               cancelLabel:iTermLocalizedCancel()
                                    window:self.window];
    return selection == kiTermWarningSelection0;
}

- (BOOL)confirmCloseTab:(PTYTab *)aTab suppressConfirmation:(BOOL)suppressConfirmation {
    if ([_contentView.tabView indexOfTabViewItemWithIdentifier:aTab] == NSNotFound) {
        return NO;
    }

    NSArray<PTYSession *> *sessions = [aTab sessions];
    int numClosing = 0;
    for (PTYSession* session in sessions) {
        if (![session exited]) {
            ++numClosing;
        }
    }

    BOOL mustAsk = NO;
    if (aTab.isPinned) {
        mustAsk = YES;
    }
    if (numClosing > 0 && [aTab promptOnCloseReason].hasReason) {
        mustAsk = YES;
    }
    if (numClosing > 1 &&
        [iTermPreferences boolForKey:kPreferenceKeyConfirmClosingMultipleTabs]) {
        mustAsk = YES;
    }
    if (numClosing > 0 && [PseudoTerminal closingEndsTmuxWorkgroup:sessions]) {
        mustAsk = YES;
    }

    if (mustAsk && !suppressConfirmation) {
        const BOOL anyIsLocked = [sessions anyWithBlock:^BOOL(PTYSession *anObject) {
            return anObject.locked;
        }];
        // When numClosing is 0 (e.g., closing a pinned tab whose sessions all
        // exited) fall back to the tab's pane count to pick singular vs plural
        // wording.
        const BOOL singular = (numClosing > 0) ? (numClosing == 1) : (sessions.count <= 1);
        // Select a subject for the complete-sentence body (see -closeConfirmationBodyForSubject:).
        const BOOL pinned = aTab.isPinned;
        iTermCloseSubject subject;
        if (singular) {
            if (pinned) {
                subject = anyIsLocked ? iTermCloseSubjectPinnedTabLocked : iTermCloseSubjectPinnedTab;
            } else {
                subject = anyIsLocked ? iTermCloseSubjectTabLocked : iTermCloseSubjectTab;
            }
        } else {
            if (pinned) {
                subject = anyIsLocked ? iTermCloseSubjectPinnedMultiPaneTabLocked : iTermCloseSubjectPinnedMultiPaneTab;
            } else {
                subject = anyIsLocked ? iTermCloseSubjectMultiPaneTabLocked : iTermCloseSubjectMultiPaneTab;
            }
        }
        return [self confirmCloseForSessions:sessions
                                     subject:subject
                                  closeTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseTabTitle", nil, [NSBundle mainBundle], @"Close tab #%d?", @"Close-confirmation title for a tab; %d is the tab number"), [aTab tabNumber]]
                           additionalMessage:[iTermWorkgroupInstance closeCascadeWarningForSessions:sessions]];
    }
    return YES;
}

- (IBAction)closeTerminalWindow:(id)sender {
    if ([self windowShouldClose:self.window]) {
        [self close];
    }
}

- (void)close {
    if (self.swipeIdentifier) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSwipeHandlerCancelSwipe
                                                            object:self.swipeIdentifier];
    }
    [super close];
}

- (void)performClose:(id)sender {
    [self close];
}

- (BOOL)tabIsAttachedTmuxTabWithSessions:(PTYTab *)aTab {
    return ([aTab isTmuxTab] &&
            [[aTab sessions] count] > 0 &&
            [[aTab tmuxController] isAttached]);
}

// Closing a member of a workgroup in a tmux Integration tab ends the workgroup and kills its other
// members' panes on the server. tmux hides panes' jobs from iTerm2, so the usual reasons to ask
// first may not apply; ask anyway, with the workgroup warning. QA finding F-618.
+ (BOOL)closingEndsTmuxWorkgroup:(NSArray<PTYSession *> *)sessions {
    const BOOL anyTmuxMember = [sessions anyWithBlock:^BOOL(PTYSession *session) {
        // A filter or Instant Replay shows the member through a stand-in.
        PTYSession *live = session.liveSession ?: session;
        return live.isTmuxClient && live.workgroupInstance != nil;
    }];
    return anyTmuxMember && [iTermWorkgroupInstance closeCascadeWarningForSessions:sessions] != nil;
}

- (BOOL)willShowTmuxWarningWhenClosingTab:(PTYTab *)aTab {
    return ([self tabIsAttachedTmuxTabWithSessions:aTab] &&
            ![iTermWarning identifierIsSilenced:@"ClosingTmuxTabKillsTmuxWindows"]);
}

- (void)closeTab:(PTYTab *)aTab soft:(BOOL)soft {
    if (!soft &&
        [self tabIsAttachedTmuxTabWithSessions:aTab]) {
        if ([self numberOfTabsWithTmuxController:aTab.tmuxController] == 1) {
            [self killOrHideTmuxWindowForController:aTab.tmuxController];
        } else {
            [self killOrHideTmuxTab:aTab];
        }
        return;
    }
    [self removeTab:aTab];
}

- (void)tab:(PTYTab *)tab closeSession:(PTYSession *)session {
    [self closeSessionWithoutConfirmation:session];
}

- (void)tabProcessInfoProviderDidChange:(PTYTab *)tab {
    [self refreshTools];
}

- (void)tab:(PTYTab *)tab progressDidChange:(VT100ScreenProgress)progress {
    [_contentView.tabBarControl setProgress:(PSMProgress)progress
                       forTabWithIdentifier:tab];
}

- (BOOL)tabBelongsToHotkeyWindow:(PTYTab *)tab {
    return [self isHotKeyWindow];
}

- (NSUInteger)numberOfTabsWithTmuxController:(TmuxController *)tmuxController {
    return [[self.tabs filteredArrayUsingBlock:^BOOL(PTYTab *tab) {
        return tab.tmuxController == tmuxController;
    }] count];
}

- (void)killOrHideTmuxTab:(PTYTab *)aTab {
    iTermWarningSelection selection =
        [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.KillOrHideTmux", nil, [NSBundle mainBundle], @"Kill tmux window, terminating its jobs, or hide it? Hidden windows may be restored from the tmux dashboard.", @"Confirmation prompt when closing a tmux tab")
                                   actions:@[ NSLocalizedStringWithDefaultValue(@"PseudoTerminal.Hide", nil, [NSBundle mainBundle], @"Hide", @"Button that hides a tmux window"), iTermLocalizedCancel(), NSLocalizedStringWithDefaultValue(@"PseudoTerminal.Kill", nil, [NSBundle mainBundle], @"Kill", @"Button that kills a tmux window") ]
                             actionMapping:@[ @(kiTermWarningSelection0), @(kiTermWarningSelection2), @(kiTermWarningSelection1)]
                                 accessory:nil
                                identifier:@"ClosingTmuxTabKillsTmuxWindows"
                               silenceable:kiTermWarningTypePermanentlySilenceable
                                   heading:nil
                                    window:self.window];
    if (selection == kiTermWarningSelection1) {
        [[aTab tmuxController] killWindow:[aTab tmuxWindow]];
    } else if (selection == kiTermWarningSelection0) {
        [[aTab tmuxController] hideWindow:[aTab tmuxWindow]];
    }
}

- (void)closeTab:(PTYTab *)aTab {
    [self closeTab:aTab soft:NO];
}

- (iTermRestorableSession *)restorableSessionForSession:(PTYSession *)session {
    if (session.isTmuxClient) {
        return nil;
    }
    if ([[[self tabForSession:session] sessions] count] > 1) {
        return [session restorableSession];
    }
    if (self.numberOfTabs > 1) {
        return [self restorableSessionForTab:[self tabForSession:session]];
    }
    iTermRestorableSession *restorableSession = [[[iTermRestorableSession alloc] init] autorelease];
    restorableSession.sessions = [self allSessions];
    restorableSession.terminalGuid = self.terminalGuid;
    restorableSession.arrangement = [self arrangement];
    restorableSession.group = kiTermRestorableSessionGroupWindow;
    restorableSession.windowTitle = [self.scope windowTitleOverrideFormat];
    [self storeWindowStateInRestorableSession:restorableSession];
    RLog(@"Create restorable session with terminal guid %@", restorableSession.terminalGuid);
    return restorableSession;
}

- (void)storeWindowStateInRestorableSession:(iTermRestorableSession *)restorableSession {
    restorableSession.windowType = self.lionFullScreen ? WINDOW_TYPE_LION_FULL_SCREEN : self.windowType;
    restorableSession.percentage = _percentage;
    restorableSession.savedWindowType = self.savedWindowType;
    restorableSession.screen = _windowPositioner.screenNumberFromFirstProfile;
    restorableSession.windowTitle = [self.scope windowTitleOverrideFormat];
}

- (iTermRestorableSession *)restorableSessionForTab:(PTYTab *)aTab {
    RLog(@"Create restorable session for tab %@", aTab);
    if (!aTab) {
        return nil;
    }

    iTermRestorableSession *restorableSession = [[[iTermRestorableSession alloc] init] autorelease];
    restorableSession.sessions = [aTab sessions];
    restorableSession.terminalGuid = self.terminalGuid;
    restorableSession.tabUniqueId = aTab.uniqueId;
    NSArray *tabs = [self tabs];
    NSUInteger index = [tabs indexOfObject:aTab];
    NSMutableArray *predecessors = [NSMutableArray array];
    for (NSUInteger i = 0; i < index; i++) {
        [predecessors addObject:@([tabs[i] uniqueId])];
    }
    restorableSession.predecessors = predecessors;
    restorableSession.arrangement = [aTab arrangement];
    restorableSession.group = kiTermRestorableSessionGroupTab;
    restorableSession.windowTitle = [self.scope windowTitleOverrideFormat];
    [self storeWindowStateInRestorableSession:restorableSession];
    return restorableSession;
}

// Just like closeTab but skips the tmux code. Terminates sessions, removes the
// tab, and closes the window if there are no tabs left.
- (void)removeTab:(PTYTab *)aTab {
    RLog(@"Remove tab %@", aTab);
    NSArray<PTYTab *> *const previousOrderBeforeRemoval = _tabsInShortcutOrderBeforeRemoval;
    _tabsInShortcutOrderBeforeRemoval = [[self tabsInShortcutOrder] copy];
    if (![aTab isTmuxTab]) {
        // Exit synthetic sessions (filter, instant replay, screenshot mode)
        // so the restorable session captures live sessions that can be revived.
        for (PTYSession *session in [aTab sessions]) {
            if (session.liveSession) {
                PTYSession *liveSession = session.liveSession;
                [self showLiveSession:liveSession inPlaceOf:session];
                [liveSession.view.findDriver setFilterWithoutSideEffects:@""];
            }
        }
        iTermRestorableSession *restorableSession = [[[iTermRestorableSession alloc] init] autorelease];
        restorableSession.sessions = [aTab sessions];
        restorableSession.terminalGuid = self.terminalGuid;
        restorableSession.tabUniqueId = aTab.uniqueId;
        restorableSession.windowTitle = [self.scope windowTitleOverrideFormat];
        [self storeWindowStateInRestorableSession:restorableSession];
        NSArray *tabs = [self tabs];
        NSUInteger index = [tabs indexOfObject:aTab];
        if (index != NSNotFound) {
            NSMutableArray *predecessors = [NSMutableArray array];
            for (NSUInteger i = 0; i < index; i++) {
                [predecessors addObject:@([tabs[i] uniqueId])];
            }
            restorableSession.predecessors = predecessors;
        }

        if (self.numberOfTabs == 1) {
            // Closing the last tab is equivalent to closing the window.
            restorableSession.arrangement = [self arrangement];
            restorableSession.group = kiTermRestorableSessionGroupWindow;
        } else {
            restorableSession.arrangement = [aTab arrangement];
            restorableSession.group = kiTermRestorableSessionGroupTab;
        }
        if (restorableSession.arrangement) {
            [[iTermController sharedInstance] pushCurrentRestorableSession:restorableSession];
        }
        for (PTYSession* session in [aTab sessions]) {
            [session terminate];
        }
        if (restorableSession.arrangement) {
            [[iTermController sharedInstance] commitAndPopCurrentRestorableSession];
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermTabDidCloseNotification
                                                            object:aTab];
    } else {
        for (PTYSession* session in [aTab sessions]) {
            [session terminate];
        }
    }

    if ([_contentView.tabView numberOfTabViewItems] <= 1 && self.windowInitialized) {
        [_tabsInShortcutOrderBeforeRemoval release];
        _tabsInShortcutOrderBeforeRemoval = previousOrderBeforeRemoval;
        [[self window] close];
    } else {
        NSTabViewItem *aTabViewItem;
        // now get rid of this tab
        aTabViewItem = [aTab tabViewItem];
        [_contentView.tabView removeTabViewItem:aTabViewItem];
        [_tabsInShortcutOrderBeforeRemoval release];
        _tabsInShortcutOrderBeforeRemoval = previousOrderBeforeRemoval;
        PtyLog(@"closeSession - calling fitWindowToTabs");
        [self fitWindowToTabs];
    }
}

- (IBAction)findCursor:(id)sender
{
    [[[self currentSession] textview] beginFindCursor:YES];
    if (!(GetCurrentKeyModifiers() & cmdKey)) {
        [[[self currentSession] textview] placeFindCursorOnAutoHide];
    }
    findCursorStartTime_ = [[NSDate date] timeIntervalSince1970];
}

- (IBAction)toggleCursorGuide:(id)sender {
  PTYSession *session = [self currentSession];
  session.highlightCursorLine = !session.highlightCursorLine;
}

- (IBAction)toggleShowClippings:(id)sender {
    PTYSession *session = [self currentSession];
    if (!session) {
        return;
    }
    session.clippingsVisible = !session.clippingsVisible;
}

- (IBAction)toggleShowInlineChat:(id)sender {
    PTYSession *session = [self currentSession];
    if (!session) {
        return;
    }
    [session toggleInlineChat];
}

- (IBAction)toggleSelectionRespectsSoftBoundaries:(id)sender {
    iTermController *controller = [iTermController sharedInstance];
    controller.selectionRespectsSoftBoundaries = !controller.selectionRespectsSoftBoundaries;
}

// Save the current scroll position
- (IBAction)saveScrollPosition:(id)sender {
    [[self currentSession] screenSaveScrollPosition];
}

- (IBAction)addNamedMark:(id)sender {
    if (self.currentSession.isBrowserSession) {
        // I'm not sure this is reachable but I want to be safe.
        [self.currentSession.view.browserViewController addNamedMark:sender];
        return;
    }
    __weak PTYSession *session = self.currentSession;
    [iTermBookmarkDialogViewController showInWindow:self.window
                                     withCompletion:^(NSString * _Nonnull name) {
        [session saveScrollPositionWithName:name];
    }];
}

// Jump to the saved scroll position
- (IBAction)jumpToSavedScrollPosition:(id)sender {
    [[self currentSession] jumpToSavedScrollPosition];
}

// Is there a saved scroll position?
- (BOOL)hasSavedScrollPosition
{
    return [[self currentSession] hasSavedScrollPosition];
}

- (void)updateFullScreenTabBar:(NSNotification *)notification {
    RLog(@"%@", self);
    if ([self anyFullScreen]) {
        [self updateTabBarControlIsTitlebarAccessory];
        [self updateSessionProgressBarVisibility];
        [_contentView.tabBarControl updateFlashing];
        [self repositionWidgets];
        [self fitTabsToWindow];
    } else {
        RLog(@"Not full screen");
    }
}

- (void)activeSpaceDidChange:(NSNotification *)notification {
    RLog(@"Active space did change. active=%@ self.window.isOnActiveSpace=%@", @(NSApp.isActive), @(self.window.isOnActiveSpace));
    if ([(iTermApplication *)NSApp isUIElement] && !NSApp.isActive && self.lionFullScreen && self.window.isOnActiveSpace) {
        RLog(@"Activating app because lion full screen window is on active space. %@", self);
        [NSApp activateIgnoringOtherApps:YES];
    }
}

- (void)keyBindingsDidChange:(NSNotification *)notification {
    [self updateTouchBarIfNeeded:NO];
}

- (void)colorPresetsDidChange:(NSNotification *)notification {
    [self updateColorPresets];
}

- (IBAction)closeCurrentTab:(id)sender {
    PTYTab *tab = self.currentTab;
    [self closeTabIfConfirmed:tab];
}

- (BOOL)closeTabIfConfirmed:(PTYTab *)tab {
    const BOOL shouldClose = [self tabView:_contentView.tabView
                    shouldCloseTabViewItem:tab.tabViewItem
                      suppressConfirmation:[self willShowTmuxWarningWhenClosingTab:tab]];
    if (shouldClose) {
        [self closeTab:tab];
        return YES;
    } else {
        return NO;
    }
}

- (IBAction)closeCurrentSession:(id)sender {
    iTermApplicationDelegate *appDelegate = [iTermApplication.sharedApplication delegate];
    [appDelegate userDidInteractWithASession];
    if ([[self window] isKeyWindow]) {
        PTYSession *aSession = [[[_contentView.tabView selectedTabViewItem] identifier] activeSession];
        if ([aSession closeComposer]) {
            return;
        }
        [self closeSessionWithConfirmation:aSession];
    }
}

- (BOOL)closeSessionWithConfirmation:(PTYSession *)aSession {
    if (_layoutLocked) {
        RLog(@"Layout is locked, refusing to close session");
        return NO;
    }
    PTYTab *tab = [self tabForSession:aSession];
    if ([[tab sessions] count] == 1) {
        return [self closeTabIfConfirmed:tab];
    }
    BOOL okToClose = NO;
    if ([aSession exited]) {
        okToClose = YES;
    } else if (![aSession promptOnCloseReason].hasReason &&
               ![PseudoTerminal closingEndsTmuxWorkgroup:@[ aSession ]]) {
        okToClose = YES;
    } else {
      okToClose = [self confirmCloseForSessions:@[aSession]
                                        subject:aSession.locked ? iTermCloseSubjectLockedSession : iTermCloseSubjectSession
                                     closeTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseSessionTitle", nil, [NSBundle mainBundle], @"Close session “%@”?", @"Close-confirmation title for a session; %@ is the session name"), [PseudoTerminal nameForClosingSession:aSession]]
                              additionalMessage:[iTermWorkgroupInstance closeCascadeWarningForSessions:@[aSession]]];
    }
    if (okToClose) {
        [self closeSessionWithoutConfirmation:aSession];
        return YES;
    }

    return NO;
}

- (void)closeSessionWithoutConfirmation:(PTYSession *)aSession {
    // Just in case IR is open, close it first.
    [self closeInstantReplay:self orTerminateSession:NO];
    [self closeSession:aSession];
}

- (IBAction)restartSession:(id)sender {
    RLog(@"restartSession");
    [self restartSessionWithConfirmation:self.currentSession];
}

- (IBAction)duplicateSession:(id)sender {
    RLog(@"duplicateSession");
    PTYSession *session = self.currentSession;
    if (!session) {
        return;
    }
    [self duplicateSession:session offeringHints:YES];
}

// The duplicate goes in a new tab, which a locked layout refuses.
- (BOOL)canDuplicateSession:(PTYSession *)session {
    PTYTab *tab = [self tabForSession:session];
    return session.tmuxMode == TMUX_NONE && !_layoutLocked && tab != nil && [self.tabs containsObject:tab];
}

- (void)duplicateSessionNow:(PTYSession *)session offeringHints:(BOOL)offeringHints {
    if (![self canDuplicateSession:session]) {
        DLog(@"Can't duplicate %@ in %@", session, self);
        return;
    }
    PTYTab *sourceTab = [self tabForSession:session];
    MutableProfile *profile = [[session.profile mutableCopy] autorelease];
    NSArray<iTermSSHReconnectionInfo *> *pendingJumps = nil;
    Profile *original = [[profile copy] autorelease];
    BOOL forceOldCWD = NO;
    // Nil when the connection's it2ssh didn't run here: then this duplicates a local session.
    if (session.sshIdentity) {
        // Also asks about nested connections, whose arguments would run on a remote host.
        [session settleUnconfirmedSSHHopsAskingUser];
    }
    NSArray<iTermSSHReconnectionInfo *> *sequence = session.sshIdentity ? session.sshCommandLineSequence : nil;
    if (session.sshIdentity && !sequence) {
        [session explainWhySSHHostWontBeReconnected];
    }
    if (sequence.count > 0) {
        if ([profile[KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeSSHValue]) {
            // SSH command type
            if (sequence[0].initialDirectory) {
                profile[KEY_CUSTOM_DIRECTORY] = @"Yes";
                profile[KEY_WORKING_DIRECTORY] = [iTermExpressionParser directoryForLiteralPath:sequence[0].initialDirectory];
            }
        } else {
            // Local session in which the user ran it2ssh. Change to ssh profile to first host.
            assert(sequence.count > 0);
            profile[KEY_CUSTOM_COMMAND] = kProfilePreferenceCommandTypeSSHValue;
            // The command line is an interpolated string, but these are ssh arguments to take
            // literally. They came back from the remote conductor.
            profile[KEY_COMMAND_LINE] = [sequence[0].sshargs stringByEscapingForInterpolatedString];
            if (sequence[0].initialDirectory) {
                profile[KEY_CUSTOM_DIRECTORY] = @"Yes";
                profile[KEY_WORKING_DIRECTORY] = [iTermExpressionParser directoryForLiteralPath:sequence[0].initialDirectory];
            }
        }
        pendingJumps = sequence;
        // TOOD: Should specify a pwd for each host along the way. This will do the wrong thing if
        // there are jump hosts.
        // Only when the whole chain is replayed: otherwise it's a directory on another host.
        NSString *pwd = session.sshChainIsFullyReplayable ? session.variablesScope.path : nil;
        if (pwd) {
            profile[KEY_CUSTOM_DIRECTORY] = kProfilePreferenceInitialDirectoryCustomValue;
            // This setting is an interpolated string but the path should be taken literally.
            profile[KEY_WORKING_DIRECTORY] = [iTermExpressionParser directoryForLiteralPath:pwd];
        }
    } else if (session.currentLocalWorkingDirectory) {
        // Start the duplicate in the source session's current directory, but do it as a one-shot
        // rather than by stamping a persistent Custom Directory override on the profile. A
        // persistent override would divorce the session and be inherited by any split panes created
        // from the duplicate, where it could go stale (e.g. point at an unmounted volume) and drop
        // the shell into the wrong directory. See issue 12981. The saved working directory is
        // already stored in the arrangement; forceOldCWD makes restoration honor it exactly once.
        forceOldCWD = YES;
    }
    if (session.isDivorced || ![profile isEqual:original]) {
        if (!session.isDivorced && !profile[KEY_ORIGINAL_GUID]) {
            profile[KEY_ORIGINAL_GUID] = profile[KEY_GUID];
        }
        // This will cause it to get a new sessions-instance profile and be divorced when the
        // session is created from the arrangement. See +[PTYSession sessionFromArrangement:…].
        profile[KEY_GUID] = [[NSUUID UUID] UUIDString];
    }
    RLog(@"Will use profile:\n%@", RLogRedact(profile, @"[profile]"));
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    iTermMutableDictionaryEncoderAdapter *encoder =
        [[[iTermMutableDictionaryEncoderAdapter alloc] initWithMutableDictionary:dict] autorelease];
    [session encodeArrangementWithContents:YES encoder:encoder];

    NSDictionary *tabArrangement = [sourceTab arrangementWithOnlySession:session
                                                                       profile:profile
                                                                   saveProgram:NO
                                                                  pendingJumps:pendingJumps];
    NSDictionary *options = forceOldCWD ? @{ PTYSessionArrangementOptionsForceOldCWD: @YES } : nil;
    PTYTab *tab = [self openTabWithArrangement:tabArrangement
                                         // Localization unneeded
                                         named:@"Unnamed arrangement"
                               hasFlexibleView:NO
                                       viewMap:nil
                                    sessionMap:nil
                            partialAttachments:nil
                                       options:options];
    PTYSession *duplicate = tab.activeSession;
    if (duplicate && offeringHints) {
        [[iTermCloneHint shared] sessionWasDuplicatedFrom:session to:duplicate];
    }
}

- (void)restartSessionWithConfirmation:(PTYSession *)aSession {
    assert(aSession.isRestartable);
    [[self retain] autorelease];
    if (aSession.exited) {
        [aSession restartSession];
    } else {
        iTermWarningAction *cancel = [iTermWarningAction warningActionWithLabel:iTermLocalizedCancel() block:nil];
        iTermWarningAction *ok =
            [iTermWarningAction warningActionWithLabel:iTermLocalizedOK()
                                                 block:^(iTermWarningSelection selection) {
                                                     if (selection == kiTermWarningSelection0) {
                                                         [aSession restartSession];
                                                     }
                                                 }];
        iTermWarning *warning = [[[iTermWarning alloc] init] autorelease];
        warning.heading = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.RestartSession", nil, [NSBundle mainBundle], @"Restart session?", @"Confirmation heading shown before restarting a session");
        warning.title = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.RunningJobsKilled", nil, [NSBundle mainBundle], @"Running jobs will be killed.", @"Warning that restarting a session kills its running jobs");
        warning.warningActions = @[ ok, cancel ];
        warning.identifier = @"NoSyncSuppressRestartSessionConfirmationAlert";
        warning.warningType = kiTermWarningTypePermanentlySilenceable;
        warning.window = self.window;
        [warning runModal];
    }
}

// For a million years macOS did not have tabs. So I made my own half-assed tabs.
// Then they finally got around to adding tabs and, even though this app opts out of their
// tabs (because they can't do half of what I need), they still add garbage disabled menu items to
// the window menu that conflict with longstanding shortcuts.
// I can't seem to prevent "Show Next/Previous Tab" from being added to the menu, and I already have
// the previously-standard shortcuts to switch tabs in the menu (as cmd-shift [ and ]) which I cannot
// change. So rather than have dead menu items I implement these methods to do what the default shortcut
// has always done. Of course this is different than the standard for macOS apps but I can't very
// well remove the existing menu items since people are used to their shortcuts; I don't want to
// remove them from the menu because people may have "perform menu item" keyboard shortcuts; and
// I certainly don't want dead menu items in my window menu. (╯°□°)╯︵ ┻━┻
- (IBAction)selectNextTab:(nullable id)sender {
    [[self tabView] cycleForwards:YES];
}

- (IBAction)selectPreviousTab:(nullable id)sender {
    [[self tabView] cycleForwards:NO];
}

// More magic cocoa poop.
- (IBAction)moveTabToNewWindow:(nullable id)sender {
    PTYTab *tab = [self currentTab];
    if (tab) {
        [self it_moveTabToNewWindow:tab];
    }
}

- (IBAction)previousTab:(id)sender {
    if ([self tabNavigationFollowsSearch]) {
        [self selectVisibleTabByOffset:-1];
        return;
    }
    // From the search field, even with nothing typed, focus stays there.
    [self performKeepingSearchFieldFocus:^{
        [_contentView.tabView selectPreviousTabWrapping];
    }];
}

- (IBAction)nextTab:(id)sender {
    if ([self tabNavigationFollowsSearch]) {
        [self selectVisibleTabByOffset:1];
        return;
    }
    [self performKeepingSearchFieldFocus:^{
        [_contentView.tabView selectNextTabWrapping];
    }];
}

// Next and previous follow a search only where it can be seen. With the tab
// bar hidden, skipping tabs would have no visible reason.
// A search requires a visible bar (-tabBarSearchQuery).
- (BOOL)tabNavigationFollowsSearch {
    return [self isSearchingTabBar] || [self tabBarIsSorted];
}

// iTermTabViewReplacementProviding. During a search, removing the selected
// tab, by closing it, burying its session or moving it elsewhere, would let
// the tab view select a neighbor the search hides. Choose the nearest shown
// tab instead. If none is left, the usual neighbor is selected, which ends
// the search (see -tabView:didSelectTabViewItem:).
- (NSTabViewItem *)tabView:(PTYTabView *)tabView
            replacementForRemovedTabViewItem:(NSTabViewItem *)tabViewItem
                               towardTheLeft:(BOOL)towardTheLeft {
    if (_deallocing) {
        return nil;
    }
    // The selected tab is going away while the user may be typing in the
    // search field; the selection that follows keeps focus there.
    _tabBarSearchFieldKeepsFocusForRemoval = [self tabBarSearchFieldHasFocus];
    if (![self tabNavigationFollowsSearch]) {
        return nil;
    }
    NSArray<PTYTab *> *tabs = self.tabs;
    const NSInteger index = [tabs indexOfObject:tabViewItem.identifier];
    if (index == NSNotFound) {
        return nil;
    }
    NSArray<NSNumber *> *visible = [self tabBarSearchResultForTabs:tabs].navigable;
    // While a tab closes, the bar's order is the one from before its sessions
    // terminated: clearing their statuses re-sorted the bar, moving the
    // closing tab away from its neighbors.
    const NSInteger other = [self replacementIndexForTabAtIndex:index
                                                       eligible:visible
                                                     preferLeft:towardTheLeft
                                                     shownOrder:_tabsInShortcutOrderBeforeRemoval];
    DLog(@"Removing selected tab %@ during a search; selecting %@", tabViewItem, @(other));
    // tabs comes from the tab view's items, so the indexes agree.
    return other == NSNotFound ? nil : [tabView tabViewItemAtIndex:other];
}

// While a search hides tabs, next and previous go among the ones shown.
- (void)selectVisibleTabByOffset:(NSInteger)offset {
    NSArray<PTYTab *> *tabs = self.tabs;
    const NSInteger index = [tabs indexOfObject:self.currentTab];
    if (index == NSNotFound) {
        return;
    }
    NSArray<NSNumber *> *visible = [self tabBarSearchResultForTabs:tabs].navigable;
    const NSInteger other = [self tabBarIsSorted] ? [iTermTabBarOrder adjacentVisibleIndexWithOrder:[self tabBarOrderResultForTabs:tabs store:NO].order
                                                                                             visible:visible
                                                                                       selectedIndex:index
                                                                                              offset:offset]
                                                  : [iTermTabBarSearch adjacentVisibleIndexWithVisible:visible
                                                                                         selectedIndex:index
                                                                                                offset:offset];
    DLog(@"Select visible tab by %@ from %@: %@", @(offset), @(index), @(other));
    if (other == NSNotFound) {
        return;
    }
    [self selectTabViewItemKeepingSearchFieldFocus:tabs[other].tabViewItem];
}

- (IBAction)nextTabGroup:(id)sender {
    [self selectTabGroupByOffset:1];
}

- (IBAction)previousTabGroup:(id)sender {
    [self selectTabGroupByOffset:-1];
}

- (IBAction)addTabToNewGroupAction:(id)sender {
    // A hidden current tab ends the search once the name is given.
    PTYTab *tab = [self currentTab];
    [self addTab:tab toNewGroupWithDefaultName:[[tab tabViewItem] label]];
}

- (IBAction)addTabToNewSubgroupAction:(id)sender {
    // A hidden current tab ends the search once the name is given.
    PTYTab *tab = [self currentTab];
    [self addTabToNewSubgroup:tab label:[[tab tabViewItem] label]];
}

- (IBAction)removeTabFromGroupAction:(id)sender {
    [self endTabBarSearchIfCurrentTabIsHidden];
    PTYTab *tab = [self currentTab];
    if (!tab) {
        return;
    }
    [self performUserChangeToTabs:@[ tab ] block:^{
        [self removeTabFromGroup:tab label:[[tab tabViewItem] label]];
    }];
}

// Selects the next (offset > 0) or previous (offset < 0) tab, but if the current
// tab belongs to a group it skips over all other members of that same group. When
// the current tab is ungrouped this behaves exactly like nextTab:/previousTab:.
// Wraps around, mirroring the wraparound of nextTab:/previousTab:.
- (void)selectTabGroupByOffset:(NSInteger)offset {
    if ([self tabBarHidesTabGroups]) {
        // A bar with sections shows no groups.
        [self selectVisibleTabByOffset:offset];
        return;
    }
    NSArray<PTYTab *> *tabs = self.tabs;
    // Sorted within each group, in the order the bar shows. Groups stay
    // together, so stepping over one works the same.
    NSArray<NSNumber *> *order = [self tabBarIsSorted] ? [self tabBarOrderResultForTabs:tabs store:NO].order : nil;
    if ([self isSearchingTabBar]) {
        // Among the tabs shown, like Next and Previous Tab, starting from
        // the selected tab, which may be hidden if it doesn't match.
        iTermTabBarSearchResult *result = [self tabBarSearchResultForTabs:tabs];
        NSMutableArray<PTYTab *> *shown = [NSMutableArray array];
        for (NSInteger i = 0; i < (NSInteger)tabs.count; i++) {
            const NSInteger idx = order ? order[i].integerValue : i;
            PTYTab *aTab = tabs[idx];
            if (![result.hidden[idx] boolValue] || aTab == self.currentTab) {
                [shown addObject:aTab];
            }
        }
        tabs = shown;
    } else if (order) {
        tabs = [order mapWithBlock:^id(NSNumber *i) {
            return tabs[i.integerValue];
        }];
    }
    const NSInteger count = (NSInteger)tabs.count;
    if (count < 2) {
        return;
    }
    const NSInteger sel = [tabs indexOfObject:self.currentTab];
    if (sel == NSNotFound || sel < 0 || sel >= count) {
        return;
    }
    // Step over the whole top-level group (sub-groups included).
    NSString *gid = tabs[sel].tabGroupTopLevelID;
    NSInteger target = (sel + offset + count) % count;
    if (gid != nil) {
        // Group members are kept contiguous, so stepping until we leave the
        // group lands on the first tab outside it (wrapping if needed).
        while (target != sel && [tabs[target].tabGroupTopLevelID isEqualToString:gid]) {
            target = (target + offset + count) % count;
        }
    }
    [self selectTabViewItemKeepingSearchFieldFocus:tabs[target].tabViewItem];
}

- (IBAction)previousPane:(id)sender {
    [[self currentTab] previousSession];
}

- (IBAction)nextPane:(id)sender {
    [[self currentTab] nextSession];
}

- (int)numberOfTabs
{
    return [_contentView.tabView numberOfTabViewItems];
}

- (PTYTab*)currentTab
{
    return [[_contentView.tabView selectedTabViewItem] identifier];
}

- (PTYTextView *)checkFirstResponder {
    NSResponder *responder = self.window.firstResponder;
    while (responder &&
           ![responder isKindOfClass:[PTYTextView class]] &&
           ![responder isKindOfClass:[iTermBrowserViewController class]]) {
        responder = responder.nextResponder;
    }
    if ([responder isKindOfClass:[iTermBrowserViewController class]]) {
        iTermBrowserViewController *vc = (iTermBrowserViewController *)responder;
        NSString *guid = [vc sessionGuid];
        PTYSession *session = [self.allSessions it_objectPassingTest:^BOOL(PTYSession *candidate, NSUInteger index, BOOL *stop) {
            return [candidate.guid isEqualToString:guid];
        }];
        if (session != self.currentSession) {
            [session notifyActive];
        }
    } else if ([responder isKindOfClass:[PTYTextView class]]) {
        return (PTYTextView *)responder;
    }
    return nil;
}

- (PTYSession *)currentSession {
    return [[[_contentView.tabView selectedTabViewItem] identifier] activeSession];
}

- (void)setWindowTitle {
    // Expose the rendered window title (as shown in the title bar, minus the
    // window-number/bell decorations and any transient size readout) so it can
    // be referenced and observed via window.title. This mirrors
    // session.presentationName and tab.title.
    [self.scope setValue:[self undecoratedWindowTitle] forVariableNamed:iTermVariableKeyWindowTitle];

    NSString *subtitle = (self.canShowSubtitleInTitlebar ? self.currentSession.subtitle : @"") ?: @"";
    if (self.isShowingTransientTitle) {
        RLog(@"showing transient title");
        PTYSession *session = self.currentSession;
        if ([self.currentTab sessionIsFloating:session]) {
            // A float keeps its grid as the window resizes. Show a grid that changes with it.
            session = [self.currentTab mostRecentlyActiveTiledSession] ?: session;
        }
        NSString *aTitle;
        VT100GridSize size = VT100GridSizeMake(session.columns, session.rows);
        if (!_lockTransientTitle) {
            if (VT100GridSizeEquals(_previousGridSize, VT100GridSizeMake(0, 0))) {
                _previousGridSize = size;
                RLog(@"NOT showing transient title because of no previous grid sizes");
                [self setWindowTitle:[self undecoratedWindowTitle]
                            subtitle:subtitle];
                return;
            }
            if (VT100GridSizeEquals(size, _previousGridSize)) {
                RLog(@"NOT showing transient title because of equal grid sizes");
                [self setWindowTitle:[self undecoratedWindowTitle]
                            subtitle:subtitle];
                return;
            }
            _lockTransientTitle = YES;
        }
        _previousGridSize = size;
        RLog(@"showing transient title %@", @(self.timeOfLastResize));
        if (self.window.frame.size.width < 250) {
            aTitle = [NSString stringWithFormat:@"%d✕%d", session.columns, session.rows];
        } else {
            NSString *detail = [self rootTerminalViewWindowSizeViewDetailString];
            NSString *sizeString = iTermColumnsByRowsString(session.columns, session.rows);
            NSString *undecoratedTitle = [self undecoratedWindowTitle];
            if ([undecoratedTitle containsString:sizeString]) {
                // If the session title already includes the size don't add it a second time.
                aTitle = [NSString stringWithFormat:@"%@%@",
                          undecoratedTitle,
                          detail ? [@" \u2014 " stringByAppendingString:detail] : @""];
            } else {
                aTitle = [NSString stringWithFormat:@"%@ \u2014 %@%@",
                          undecoratedTitle,
                          sizeString,
                          detail ? [@" \u2014 " stringByAppendingString:detail] : @""];
            }
        }
        [self setWindowTitle:aTitle
                    subtitle:subtitle];
    } else {
        _lockTransientTitle = NO;
        [self setWindowTitle:[self undecoratedWindowTitle]
                    subtitle:subtitle];
    }
}

- (BOOL)canShowSubtitleInTitlebar {
    switch ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle]) {
        case TAB_STYLE_MINIMAL:
            return YES;

        case TAB_STYLE_COMPACT:
        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
            return NO;
    }
}

- (NSString *)titleForWindowMenu {
    if (![iTermAdvancedSettingsModel includeShortcutInWindowsMenu]) {
        return self.window.title;
    }
    NSString *modifiers = [iTermWindowShortcutLabelTitlebarAccessoryViewController modifiersString];
    if (!modifiers) {
        return self.window.title;
    }
    if (number_ + 1 >= 10) {
        return [NSString stringWithFormat:@"%@ — %@", self.window.title, @(number_ + 1)];
    }
    NSString *formattedShortcut = [NSString stringWithFormat:@"%@%@",
                                   modifiers,
                                   @(number_ + 1)];
    return [NSString stringWithFormat:@"%@ — %@", _contentView.windowTitle, formattedShortcut];
}

- (void)setWindowTitle:(NSString *)title subtitle:(NSString *)subtitle {
    DLog(@"setWindowTitle:%@ for %@", title, self);
    if (_deallocing) {
        // This uses -weakSelf and can be called during dealloc. Doing so is a crash.
        RLog(@"deallocing");
        return;
    }
    if (title == nil) {
        // title can be nil during loadWindowArrangement
        title = @"";
    }
    if (title.length > 256) {
        const NSRange range = [title makeRangeSafe:NSMakeRange(0, 256)];
        title = [[title substringWithRange:range] stringByAppendingString:@"…"];
    }
    assert(subtitle != nil);

    NSString *titleExWindowNumber = title;

    if ([iTermPreferences boolForKey:kPreferenceKeyShowWindowNumber]) {
        NSString *tmuxId = @"";
        if ([[self currentSession] isTmuxClient] &&
            [iTermAdvancedSettingsModel tmuxIncludeClientNameInWindowTitle]) {
            NSString *clientName = [[[self currentSession] tmuxController] clientName];
            if (clientName) {
                tmuxId = [NSString stringWithFormat:@" [%@]", clientName];
            }
        }
        NSString *windowNumber = @"";

        if (!_shortcutAccessoryViewController ||
            !(self.window.styleMask & NSWindowStyleMaskTitled)) {
            windowNumber = [NSString stringWithFormat:@"%d. ", number_ + 1];
        }
        title = [NSString stringWithFormat:@"%@%@%@", windowNumber, title, tmuxId];
        titleExWindowNumber = [NSString stringWithFormat:@"%@%@", titleExWindowNumber, tmuxId];
        [self.contentView windowNumberDidChangeTo:@(number_ + 1)];
    } else {
        [self.contentView windowNumberDidChangeTo:nil];
    }
    if ((self.numberOfTabs == 1) && (self.tabs.firstObject.state & kPTYTabBellState) && !self.tabBarShouldBeVisible) {
        // Localization unneeded
        title = [title stringByAppendingString:@" 🔔"];
        // Localization unneeded
        titleExWindowNumber = [titleExWindowNumber stringByAppendingString:@" 🔔"];
    }
    if ((self.desiredTitle && [title isEqualToString:self.desiredTitle]) ||
        [title isEqualToString:self.window.title]) {
        // Title is already up to date.
        [_contentView setSubtitle:subtitle];
        DLog(@"Title has not changed");
        return;
    }

    [self.contentView windowTitleDidChangeTo:titleExWindowNumber];

    if (liveResize_) {
        // During a live resize this has to be done immediately because the runloop doesn't get
        // around to delayed performs until the live resize is done (bug 2812).
        [self applyWindowTitle:title];
        RLog(@"in a live resize");
        return;
    }
    // In bug 2593, we see a crazy thing where setting the window title right
    // after a window is created causes it to have the wrong background color.
    // A delay of 0 doesn't fix it. I'm at wit's end here, so this will have to
    // do until a better explanation comes along.

    // In bug 3957, we see that GNU screen is buggy and sends a crazy number of title changes.
    // We want to coalesce them to avoid the title flickering like mad. Also, setting the title
    // seems to be relatively slow, so we don't want to spend too much time doing that if the
    // terminal goes nuts and sends lots of title-change sequences.
    BOOL hadTimer = (self.desiredTitle != nil);
    self.desiredTitle = title;
    DLog(@"After adjusting title, setWindowTitle:%@", title);
    if (!hadTimer) {
        if (!_windowWasJustCreated && ![self.ptyWindow titleChangedRecently]) {
            // Unless the window was just created, set the title immediately. Issue 5876.
            DLog(@"set title immediately to %@", self.desiredTitle);
            [self applyWindowTitle:self.desiredTitle];
        }
        __weak __typeof(self) weakSelf = self;
        DLog(@"schedule timer to set window title");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(iTermWindowTitleChangeMinimumInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!(weakSelf.window.title == weakSelf.desiredTitle || [weakSelf.window.title isEqualToString:weakSelf.desiredTitle])) {
                RLog(@"timer fired. Set title to %@", RLogRedact(weakSelf.desiredTitle, @"[title]"));
                [weakSelf applyWindowTitle:weakSelf.desiredTitle];
            }
            weakSelf.desiredTitle = nil;
        });
    }
}

- (NSArray<PTYSession *> *)broadcastSessions {
    NSArray<PTYSession *> *allSessions = [self allSessions];
    return [[_broadcastInputHelper currentDomain].allObjects mapWithBlock:^id(NSString *guid) {
        PTYSession *session = [[iTermController sharedInstance] sessionWithGUID:guid];
        if (![allSessions containsObject:session]) {
            return nil;
        }
        return session;
    }];
}

- (void)sendInputToAllSessions:(NSString *)string
                      encoding:(NSStringEncoding)optionalEncoding
                 forceEncoding:(BOOL)forceEncoding {
    for (PTYSession *aSession in [self broadcastSessions]) {
        if (![aSession isTmuxGateway]) {
            // Broadcast input is the user typing into every one of these panes.
            [aSession noteUserInput];
            [aSession writeTaskNoBroadcast:string encoding:optionalEncoding forceEncoding:forceEncoding reporting:NO];
        }
    }
}

- (void)broadcastScrollToEnd:(PTYSession *)sender {
    NSArray<PTYSession *> *sessions = [self broadcastSessions];
    if (sessions.count == 0 && sender != nil) {
        sessions = @[ sender ];
    }
    for (PTYSession *aSession in sessions) {
        [aSession.textview scrollEnd];
        [(PTYScrollView *)[aSession.textview enclosingScrollView] detectUserScroll];
    }
}

- (BOOL)broadcastInputToSession:(PTYSession *)session fromSessionWithGUID:(NSString *)sender {
    return [_broadcastInputHelper shouldBroadcastToSessionWithID:session.guid
                                             fromSessionWithGUID:sender];
}

- (BOOL)sessionIsBroadcastSource:(PTYSession *)session {
    return ([_broadcastInputHelper.sources containsObject:session.guid] &&  // Is a source
            [_broadcastInputHelper shouldBroadcastToSessionWithID:session.guid fromSessionWithGUID:nil]); // Belongs to a domain
}

- (BOOL)broadcastInputHelper:(iTermBroadcastInputHelper *)helper tabWithSessionIsBroadcasting:(NSString *)sessionID {
    PTYSession *session = [[iTermController sharedInstance] sessionWithGUID:sessionID];
    if (!session) {
        RLog(@"NO: No session with id %@", sessionID);
        return NO;
    }
    PTYTab *tab = [self tabForSession:session];
    if (!tab) {
        RLog(@"NO: Session %@ belongs to no tab (wtf)", session);
        return NO;
    }
    RLog(@"Return %@", @(tab.isBroadcasting));
    return tab.isBroadcasting;
}

+ (iTermPercentage)percentageFromObject:(id)obj windowType:(iTermWindowType)windowType {
    iTermPercentage percentage = { .width = -1, .height = -1 };
    if (!obj) {
        percentage = (iTermPercentage){ .width = -1, .height = -1 };
    } else {
        NSNumber *number = [NSNumber castFrom:obj];
        NSArray *array = [NSArray castFrom:obj];
        if (number) {
            percentage = (iTermPercentage){ .width = -1, .height = -1 };
            switch ((iTermWindowType)windowType) {
                case WINDOW_TYPE_NORMAL:
                case WINDOW_TYPE_COMPACT:
                case WINDOW_TYPE_MAXIMIZED:
                case WINDOW_TYPE_COMPACT_MAXIMIZED:
                case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
                case WINDOW_TYPE_LION_FULL_SCREEN:
                case WINDOW_TYPE_CENTERED:
                case WINDOW_TYPE_COMPACT_CENTERED:
                case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
                case WINDOW_TYPE_BOTTOM_CELLS:
                case WINDOW_TYPE_TOP_CELLS:
                case WINDOW_TYPE_LEFT_CELLS:
                case WINDOW_TYPE_RIGHT_CELLS:
                case WINDOW_TYPE_NO_TITLE_BAR:
                case WINDOW_TYPE_ACCESSORY:
                    break;

                case WINDOW_TYPE_TOP_PERCENTAGE:
                case WINDOW_TYPE_BOTTOM_PERCENTAGE:
                    percentage.width = number.doubleValue;
                    break;

                case WINDOW_TYPE_LEFT_PERCENTAGE:
                case WINDOW_TYPE_RIGHT_PERCENTAGE:
                    percentage.height = number.doubleValue;
                    break;
            }
        } else if (array.count >= 2) {
            percentage.width = [array[0] doubleValue];
            percentage.height = [array[1] doubleValue];
        }
    }
    iTermPercentageSanitize(&percentage);
    return percentage;
}
+ (iTermWindowType)_windowTypeForArrangement:(NSDictionary*)arrangement
                                  percentage:(out iTermPercentage *)percentage {
    int windowType;
    if ([arrangement objectForKey:TERMINAL_ARRANGEMENT_WINDOW_TYPE]) {
        windowType = iTermThemedWindowType([[arrangement objectForKey:TERMINAL_ARRANGEMENT_WINDOW_TYPE] intValue]);
    } else {
        if ([arrangement objectForKey:TERMINAL_ARRANGEMENT_FULLSCREEN] &&
            [[arrangement objectForKey:TERMINAL_ARRANGEMENT_FULLSCREEN] boolValue]) {
            windowType = WINDOW_TYPE_TRADITIONAL_FULL_SCREEN;
        } else if ([[arrangement objectForKey:TERMINAL_ARRANGEMENT_LION_FULLSCREEN] boolValue]) {
            windowType = WINDOW_TYPE_LION_FULL_SCREEN;
        } else {
            windowType = iTermWindowDefaultType();
        }
    }
    id obj = arrangement[TERMINAL_ARRANGEMENT_WINDOW_TYPE_PERCENTAGE];
    *percentage = [self percentageFromObject:obj windowType:(iTermWindowType)windowType];
    return windowType;
}

+ (int)_screenIndexForArrangement:(NSDictionary*)arrangement {
    return [[arrangement objectForKey:TERMINAL_ARRANGEMENT_SCREEN_INDEX] intValue];
}

+ (void)drawArrangementPreview:(NSDictionary*)terminalArrangement
                  screenFrames:(NSArray *)frames
                          dark:(BOOL)dark {
    iTermPercentage percentage = { .width = -1, .height = -1 };
    int windowType = [PseudoTerminal _windowTypeForArrangement:terminalArrangement percentage:&percentage];
    int screenIndex = [PseudoTerminal _screenIndexForArrangement:terminalArrangement];
    if (screenIndex < 0 || screenIndex >= [[NSScreen screens] count]) {
        screenIndex = 0;
    }
    NSRect virtualScreenFrame = [[frames objectAtIndex:screenIndex] rectValue];
    NSRect screenFrame = [[[NSScreen screens] objectAtIndex:screenIndex] frame];
    double xScale = virtualScreenFrame.size.width / screenFrame.size.width;
    double yScale = virtualScreenFrame.size.height / screenFrame.size.height;
    double xOrigin = virtualScreenFrame.origin.x;
    double yOrigin = virtualScreenFrame.origin.y;

    NSRect rect = NSZeroRect;
    switch (iTermThemedWindowType(windowType)) {
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_MAXIMIZED:
            rect = virtualScreenFrame;
            break;

        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_NORMAL:
            rect.origin.x = xOrigin + xScale * ([[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_X_ORIGIN] doubleValue] - screenFrame.origin.x);
            double h = [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_HEIGHT] doubleValue];
            double y = [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_Y_ORIGIN] doubleValue] - screenFrame.origin.y;
            // y is distance from bottom of screen to bottom of window
            y += h;
            // y is distance from bottom of screen to top of window
            y = screenFrame.size.height - y;
            // y is distance from top of screen to top of window
            rect.origin.y = yOrigin + yScale * y;
            rect.size.width = xScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_WIDTH] doubleValue];
            rect.size.height = yScale * h;
            break;

        case WINDOW_TYPE_TOP_PERCENTAGE:
            rect.origin.y = yOrigin;
            if (percentage.width >= 0) {
                rect.size.width = virtualScreenFrame.size.width * percentage.width / 100;
            } else {
                rect.size.width = xScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_WIDTH] doubleValue];
            }
            rect.origin.x = xOrigin + (virtualScreenFrame.size.width - rect.size.width)/ 2;
            if (percentage.height >= 0) {
                rect.size.height = virtualScreenFrame.size.height * percentage.height / 100;
            } else {
                rect.size.height = yScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_HEIGHT] doubleValue];
            }
            break;

        case WINDOW_TYPE_TOP_CELLS:
            rect.origin.x = xOrigin;
            rect.origin.y = yOrigin;
            rect.size.width = xScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_WIDTH] doubleValue];
            rect.size.height = yScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_HEIGHT] doubleValue];
            break;

        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
            if (percentage.width >= 0) {
                rect.size.width = virtualScreenFrame.size.width * percentage.width / 100;
            } else {
                rect.size.width = xScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_WIDTH] doubleValue];
            }
            rect.origin.x = xOrigin + (virtualScreenFrame.size.width - rect.size.width) / 2;
            if (percentage.height >= 0) {
                rect.size.height = virtualScreenFrame.size.height * percentage.height / 100;
            } else {
                rect.size.height = yScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_HEIGHT] doubleValue];
            }
            rect.origin.y = virtualScreenFrame.size.height - rect.size.height;
            break;

        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            rect.size.width = xScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_WIDTH] doubleValue];
            rect.size.height = yScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_HEIGHT] doubleValue];
            rect.origin.x = virtualScreenFrame.origin.x + (virtualScreenFrame.size.width - rect.size.width) / 2;
            rect.origin.y = virtualScreenFrame.origin.y + (virtualScreenFrame.size.height - rect.size.height) / 2;
            break;

        case WINDOW_TYPE_BOTTOM_CELLS:
            rect.origin.x = xOrigin;
            rect.size.width = xScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_WIDTH] doubleValue];
            rect.size.height = yScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_HEIGHT] doubleValue];
            rect.origin.y = virtualScreenFrame.size.height - rect.size.height;
            break;

        case WINDOW_TYPE_LEFT_PERCENTAGE:
            rect.origin.x = xOrigin;
            if (percentage.width >= 0) {
                rect.size.width = virtualScreenFrame.size.width * percentage.width / 100;
            } else {
                rect.size.width = xScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_WIDTH] doubleValue];
            }
            if (percentage.height >= 0) {
                rect.size.height = virtualScreenFrame.size.height * percentage.height / 100;
            } else {
                rect.size.height = yScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_HEIGHT] doubleValue];
            }
            rect.origin.y = yOrigin + (virtualScreenFrame.size.height - rect.size.height) / 2;
            break;

        case WINDOW_TYPE_LEFT_CELLS:
            rect.origin.x = xOrigin;
            rect.origin.y = yOrigin;
            rect.size.width = xScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_WIDTH] doubleValue];
            rect.size.height = yScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_HEIGHT] doubleValue];
            break;

        case WINDOW_TYPE_RIGHT_PERCENTAGE:
            if (percentage.width >= 0) {
                rect.size.width = virtualScreenFrame.size.width * percentage.width / 100;
            } else {
                rect.size.width = xScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_WIDTH] doubleValue];
            }
            rect.origin.x = virtualScreenFrame.size.width - rect.size.width;
            if (percentage.height >= 0) {
                rect.size.height = virtualScreenFrame.size.height * percentage.height / 100;
            } else {
                rect.size.height = yScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_HEIGHT] doubleValue];
            }
            rect.origin.y = yOrigin + (virtualScreenFrame.size.height - rect.size.height) / 2;
            break;

        case WINDOW_TYPE_RIGHT_CELLS:
            rect.size.width = xScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_WIDTH] doubleValue];
            rect.origin.x = virtualScreenFrame.size.width - rect.size.width;
            rect.origin.y = yOrigin;
            rect.size.height = yScale * [[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_HEIGHT] doubleValue];
            break;
    }

    [[NSColor blackColor] set];
    NSRectFill(rect);
    [[NSColor grayColor] set];
    NSFrameRect(rect);
    NSRect windowRect = rect;

    int N = [(NSDictionary *)[terminalArrangement objectForKey:TERMINAL_ARRANGEMENT_TABS] count];
    [[NSColor controlAccentColor] set];
    NSRect tabsRect = NSMakeRect(rect.origin.x + 1,
                                 rect.origin.y,
                                 rect.size.width - 2,
                                 10);
    NSSize step = NSMakeSize(MIN(20, floor((rect.size.width - 2) / N)), 6);
    NSSize tabSize = NSZeroSize;
    const CGFloat kLeftTabPreviewWidth = 20;
    switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
        case PSMTab_BottomTab:
            tabsRect.origin.y += rect.size.height - 10;
            step.height = 0;
            tabSize = NSMakeSize(step.width - 2, 8);
            break;
        case PSMTab_TopTab:
            step.height = 0;
            tabSize = NSMakeSize(step.width - 2, 8);
            break;
        case PSMTab_LeftTab:
        case PSMTab_RightTab:
            tabsRect.size.width = kLeftTabPreviewWidth;
            if ([iTermPreferences intForKey:kPreferenceKeyTabPosition] == PSMTab_RightTab) {
                tabsRect.origin.x = NSMaxX(rect) - kLeftTabPreviewWidth - 1;
            }
            tabsRect.size.height = rect.size.height;
            step.width = 0;
            tabSize = NSMakeSize(kLeftTabPreviewWidth - 2, 4);
            break;
    }
    NSRectFill(tabsRect);

    [[NSColor darkGrayColor] set];
    NSRect tabRect = NSMakeRect(tabsRect.origin.x + 1,
                                tabsRect.origin.y + 1,
                                tabSize.width,
                                tabSize.height);
    for (int i = 0; i < N; i++) {
        if (NSMaxY(tabRect) > NSMaxY(rect) ||
            NSMaxX(tabRect) > NSMaxX(rect)) {
            break;
        }
        NSRectFill(tabRect);
        tabRect.origin.x += step.width;
        tabRect.origin.y += step.height;
    }

    NSDictionary* tabArrangement = terminalArrangement[TERMINAL_ARRANGEMENT_TABS][0];
    NSRect contentRect = NSMakeRect(rect.origin.x + 1,
                                    rect.origin.y,
                                    rect.size.width - 2,
                                    rect.size.height - 11);
    switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
          case PSMTab_BottomTab:
              break;
          case PSMTab_TopTab:
              contentRect.origin.y += 10;
              break;
          case PSMTab_LeftTab:
              contentRect.origin.x += kLeftTabPreviewWidth;
              contentRect.size.width -= kLeftTabPreviewWidth;
              contentRect.size.height += 10;
              break;
          case PSMTab_RightTab:
              contentRect.size.width -= kLeftTabPreviewWidth;
              contentRect.size.height += 10;
              break;
    }
    [PTYTab drawArrangementPreview:tabArrangement
                             frame:contentRect
                              dark:dark];
    if ([terminalArrangement[TERMINAL_ARRANGEMENT_HAS_TOOLBELT] boolValue]) {
        NSRect toolbeltRect = windowRect;
        int toolbeltWidth = toolbeltRect.size.width * 0.1;
        toolbeltRect.origin.x += toolbeltRect.size.width - toolbeltWidth;
        toolbeltRect.size.width = toolbeltWidth - 1;
        [[NSColor whiteColor] set];
        NSRectFill(toolbeltRect);

        [[NSColor blackColor] set];
        NSFrameRect(toolbeltRect);
    }
}

// Indicates if a newly created window will automatically enter Lion full screen.
+ (BOOL)willAutoFullScreenNewWindow {
    PseudoTerminal *keyWindow = [[iTermController sharedInstance] keyTerminalWindow];
    return [keyWindow lionFullScreen] || (keyWindow && keyWindow->togglingLionFullScreen_);
}

+ (BOOL)anyWindowIsEnteringLionFullScreen {
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        if (term->togglingLionFullScreen_ || term->_haveDelayedEnterFullScreenMode) {
            return YES;
        }
    }
    return NO;
}

+ (void)performWhenWindowCreationIsSafeForLionFullScreen:(BOOL)lionFullScreen
                                                   block:(void (^)(void))block {
    BOOL shouldDelay = NO;
    RLog(@"begin");
    if ([PseudoTerminal willAutoFullScreenNewWindow] &&
        [PseudoTerminal anyWindowIsEnteringLionFullScreen]) {
        RLog(@"Prevented by autofullscreen + a window entering.");
        shouldDelay = YES;
    }
    if (lionFullScreen &&
        [PseudoTerminal anyWindowIsEnteringLionFullScreen]) {
        RLog(@"Prevented by fs arrangement + a window entering.");
        shouldDelay = YES;
    }
    if (shouldDelay) {
        RLog(@"Trying again in .25 sec");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self performWhenWindowCreationIsSafeForLionFullScreen:lionFullScreen block:block];
        });
    } else {
        block();
    }
}

+ (BOOL)arrangementIsLionFullScreen:(NSDictionary *)arrangement {
    iTermPercentage dummy = { .width=-1, .height=-1 };
    return [PseudoTerminal _windowTypeForArrangement:arrangement percentage:&dummy] == WINDOW_TYPE_LION_FULL_SCREEN;
}

+ (BOOL)shouldRestoreHotKeyWindowWithGUID:(NSString *)guid {
    if (!guid) {
        // Something went wrong and we don't know the GUID. Or you just upgraded and a GUID wasn't
        // saved because it's new.
        if ([[iTermHotKeyMigrationHelper sharedInstance] didMigration] && [[[iTermHotKeyController sharedInstance] profileHotKeys] count] == 1) {
            iTermProfileHotKey *profileHotKey = [[[iTermHotKeyController sharedInstance] profileHotKeys] firstObject];
            guid = profileHotKey.profile[KEY_GUID];
            RLog(@"Restoring an arrangement with a hotkey window but its profile's GUID is missing. Guessing that it's the profile named %@ because there is only one hotkey profile", RLogRedact(profileHotKey.profile[KEY_NAME], @"[name]"));
        } else {
            RLog(@"Restoring an arrangement with a hotkey window but its profile's GUID is missing. There is more than one hotkey profile so I give up.");
            return NO;
        }
    }
    BOOL foundHotKey = NO;
    for (iTermProfileHotKey *hotKey in [[iTermHotKeyController sharedInstance] profileHotKeys]) {
        if ([[iTermProfilePreferences stringForKey:KEY_GUID inProfile:hotKey.profile] isEqualToString:guid]) {
            foundHotKey = YES;
            if (hotKey.windowController.weaklyReferencedObject) {
                // Already have a window for this profile hotkey
                return NO;
            }
        }
    }
    if (!foundHotKey) {
        // Do not have a hotkey defined for this profile
        return NO;
    }

    return YES;
}

+ (PseudoTerminal*)bareTerminalWithArrangement:(NSDictionary *)arrangement
                      forceOpeningHotKeyWindow:(BOOL)force
                                     restoring:(BOOL)restoring {
    BOOL isHotkeyWindow = [arrangement[TERMINAL_ARRANGEMENT_IS_HOTKEY_WINDOW] boolValue];
    NSString *guid = arrangement[TERMINAL_ARRANGEMENT_PROFILE_GUID];
    if (isHotkeyWindow && !force) {
        if (![self shouldRestoreHotKeyWindowWithGUID:guid]) {
            return nil;
        }
    }

    PseudoTerminal* term;
    iTermPercentage percentage = { .width=-1, .height=-1 };
    iTermWindowType windowType = iTermThemedWindowType([PseudoTerminal _windowTypeForArrangement:arrangement
                                                                                      percentage:&percentage]);
    int screenIndex = [PseudoTerminal _screenIndexForArrangement:arrangement];
    iTermProfileHotKey *profileHotKey = [[iTermHotKeyController sharedInstance] profileHotKeyForGUID:guid];
    iTermHotkeyWindowType hotkeyWindowType = iTermHotkeyWindowTypeNone;
    if (isHotkeyWindow) {
        if (!profileHotKey) {
            return nil;
        }
        hotkeyWindowType = profileHotKey.hotkeyWindowType;
    }
    if (windowType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN) {
        id percentageObj = arrangement[TERMINAL_ARRANGEMENT_WINDOW_TYPE_PERCENTAGE];
        iTermWindowType savedWindowType = (iTermWindowType)[arrangement[TERMINAL_ARRANGEMENT_SAVED_WINDOW_TYPE] intValue];
        iTermPercentage percentage = [PseudoTerminal percentageFromObject:percentageObj
                                                               windowType:savedWindowType];
        term = [[[PseudoTerminal alloc] initWithSmartLayout:NO
                                                 windowType:WINDOW_TYPE_TRADITIONAL_FULL_SCREEN
                                            savedWindowType:savedWindowType
                                                 percentage:percentage
                                                     screen:screenIndex
                                           hotkeyWindowType:hotkeyWindowType
                                                    profile:arrangement[TERMINAL_ARRANGEMENT_INITIAL_PROFILE]] autorelease];

        NSRect rect;
        rect.origin.x = [[arrangement objectForKey:TERMINAL_ARRANGEMENT_OLD_X_ORIGIN] doubleValue];
        rect.origin.y = [[arrangement objectForKey:TERMINAL_ARRANGEMENT_OLD_Y_ORIGIN] doubleValue];
        rect.size.width = [[arrangement objectForKey:TERMINAL_ARRANGEMENT_OLD_WIDTH] doubleValue];
        rect.size.height = [[arrangement objectForKey:TERMINAL_ARRANGEMENT_OLD_HEIGHT] doubleValue];
        term->oldFrame_ = rect;
        term->useTransparency_ =
            ![iTermPreferences boolForKey:kPreferenceKeyDisableFullscreenTransparencyByDefault];
        term->oldUseTransparency_ = YES;
        term->restoreUseTransparency_ = YES;
    } else if (windowType == WINDOW_TYPE_LION_FULL_SCREEN) {
        const iTermWindowType savedWindowType = [arrangement[TERMINAL_ARRANGEMENT_SAVED_WINDOW_TYPE] intValue];
        id percentageObj = arrangement[TERMINAL_ARRANGEMENT_WINDOW_TYPE_PERCENTAGE];
        iTermPercentage percentage = [PseudoTerminal percentageFromObject:percentageObj
                                                               windowType:savedWindowType];
        term = [[[PseudoTerminal alloc] initWithSmartLayout:NO
                                                 windowType:WINDOW_TYPE_LION_FULL_SCREEN
                                            savedWindowType:savedWindowType
                                                 percentage:percentage
                                                     screen:screenIndex
                                           hotkeyWindowType:hotkeyWindowType
                                                    profile:arrangement[TERMINAL_ARRANGEMENT_INITIAL_PROFILE]] autorelease];
        if (!restoring) {
            [term delayedEnterFullscreen];
        }
    } else {
        // Support legacy edge-spanning flag by adjusting the
        // window type.
        if ([arrangement[TERMINAL_ARRANGEMENT_EDGE_SPANNING_OFF] boolValue]) {
            switch (windowType) {
                case WINDOW_TYPE_TOP_PERCENTAGE:
                    windowType = WINDOW_TYPE_TOP_CELLS;
                    break;

                case WINDOW_TYPE_BOTTOM_PERCENTAGE:
                    windowType = WINDOW_TYPE_BOTTOM_CELLS;
                    break;

                case WINDOW_TYPE_LEFT_PERCENTAGE:
                    windowType = WINDOW_TYPE_LEFT_CELLS;
                    break;

                case WINDOW_TYPE_RIGHT_PERCENTAGE:
                    windowType = WINDOW_TYPE_RIGHT_CELLS;
                    break;

                case WINDOW_TYPE_CENTERED:
                case WINDOW_TYPE_COMPACT_CENTERED:
                case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
                case WINDOW_TYPE_MAXIMIZED:
                case WINDOW_TYPE_COMPACT_MAXIMIZED:
                case WINDOW_TYPE_NORMAL:
                case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
                case WINDOW_TYPE_LION_FULL_SCREEN:
                case WINDOW_TYPE_BOTTOM_CELLS:
                case WINDOW_TYPE_TOP_CELLS:
                case WINDOW_TYPE_LEFT_CELLS:
                case WINDOW_TYPE_RIGHT_CELLS:
                case WINDOW_TYPE_NO_TITLE_BAR:
                case WINDOW_TYPE_COMPACT:
                case WINDOW_TYPE_ACCESSORY:
                    break;
            }
        }
        term = [[[PseudoTerminal alloc] initWithSmartLayout:NO
                                                 windowType:windowType
                                            savedWindowType:windowType
                                                 percentage:percentage
                                                     screen:screenIndex
                                           hotkeyWindowType:hotkeyWindowType
                                                    profile:arrangement[TERMINAL_ARRANGEMENT_INITIAL_PROFILE]] autorelease];
        if ([arrangement[TERMINAL_ARRANGEMENT_MINIATURIZED] boolValue]) {
            term->_suppressMakeCurrentTerminal |= iTermSuppressMakeCurrentTerminalMiniaturized;
            [term.window miniaturize:nil];
        }
        NSRect rect;
        rect.origin.x = [[arrangement objectForKey:TERMINAL_ARRANGEMENT_X_ORIGIN] doubleValue];
        rect.origin.y = [[arrangement objectForKey:TERMINAL_ARRANGEMENT_Y_ORIGIN] doubleValue];
        // TODO: for window type top, set width to screen width.
        const NSSize originalSize = term.window.frame.size;
        rect.size.width = [[arrangement objectForKey:TERMINAL_ARRANGEMENT_WIDTH] doubleValue];
        rect.size.height = [[arrangement objectForKey:TERMINAL_ARRANGEMENT_HEIGHT] doubleValue];
        if (rect.size.width <= 0 || rect.size.height <= 0) {
            // In version 3.6.0 some people started getting 0x0 windows in arrangements.
            // I'm not sure why but at least we can repair them to be visible. Issue 12505.
            rect.size = originalSize;
        }
        RLog(@"Initialize nonfullscreen window to saved frame %@", NSStringFromRect(rect));
        rect = [self sanitizedWindowFrame:rect];
        [[term window] setFrame:rect display:NO];
    }

    if ([[arrangement objectForKey:TERMINAL_ARRANGEMENT_HIDE_AFTER_OPENING] boolValue]) {
        [term hideAfterOpening];
    }
    [term restoreTabBarOrderFromArrangement:arrangement];
    if (isHotkeyWindow) {
        BOOL ok = [[iTermHotKeyController sharedInstance] addRevivedHotkeyWindowController:term
                                                                        forProfileWithGUID:guid];
        if (ok) {
            term.window.alphaValue = 0;
            [[term window] orderOut:nil];
        }
    }
    return term;
}

+ (NSRect)sanitizedWindowFrame:(NSRect)frame {
    if (![iTermAdvancedSettingsModel restoreWindowsWithinScreens]) {
        return frame;
    }
    NSRect allowed = NSZeroRect;
    for (NSScreen *screen in [NSScreen screens]) {
        allowed = NSUnionRect(allowed, screen.frame);
    }

    NSRect intersected = NSIntersectionRect(frame, allowed);
    NSRect sanitized = frame;
    if (NSWidth(intersected) < NSWidth(frame)) {
        if (NSMinX(frame) < NSMinX(allowed)) {
            sanitized.origin.x = NSMinX(allowed);
        } else if (NSMaxX(frame) > NSMaxX(allowed)) {
            const CGFloat rightOverhang = NSMaxX(frame) - NSMaxX(allowed);
            const CGFloat leftSlop = NSMinX(frame) - NSMinX(allowed);
            sanitized.origin.x -= MIN(leftSlop, rightOverhang);
        }
    }

    if (NSHeight(intersected) < NSHeight(frame)) {
        if (NSMinY(frame) < NSMinY(allowed)) {
            sanitized.origin.y = NSMinY(allowed);
        } else if (NSMaxY(frame) > NSMaxY(allowed)) {
            const CGFloat topOverhang = NSMaxY(frame) - NSMaxY(allowed);
            const CGFloat bottomSlop = NSMinY(frame) - NSMinY(allowed);
            sanitized.origin.y -= MIN(topOverhang, bottomSlop);
        }
    }

    return sanitized;
}

+ (instancetype)terminalWithArrangement:(NSDictionary *)arrangement
                                  named:(NSString *)arrangementName
                               sessions:(NSArray *)sessions
                               archives:(iTermUndoCloseArchives *)archives
               forceOpeningHotKeyWindow:(BOOL)force {
    if (archives) {
        arrangement = [archives windowArrangementBySubstitutingArchivesIn:arrangement];
    }
    PseudoTerminal *term = [PseudoTerminal bareTerminalWithArrangement:arrangement
                                              forceOpeningHotKeyWindow:force
                                                             restoring:NO];
    if (!term) {
        // This happens when the arrangement is for a hotkey window whose profile no longer
        // has a hotkey. Don't revive the sessions since there is no window to hold them.
        DLog(@"Could not create a window for arrangement");
        return nil;
    }
    NSMutableArray *revivedSessions = sessions ? [NSMutableArray array] : nil;
    for (PTYSession *session in sessions) {
        if ([session revive]) {
            [revivedSessions addObject:session];
        } else {
            RLog(@"Failed to revive session %@", session);
        }
    }
    [term beginDeferringMakeCurrentTerminalForArrangement:arrangement];
    [term loadArrangement:arrangement
                    named:arrangementName
                 sessions:revivedSessions
       partialAttachments:nil
     largeContentProvider:nil];
    [term endDeferringMakeCurrentTerminal];
    return term;
}

// Restoring tabs used to reveal the window when its first tab was added, before the saved frame
// was applied. Ordering a window in lets -[NSWindow _reallyDoOrderWindowAboveOrBelow:] move it, and
// with separate Spaces per display it moves it to whichever display holds the active Space. Defer
// revealing the window until the arrangement is fully loaded so it goes on screen exactly once, at
// its saved frame. Issue 13002.
- (void)beginDeferringMakeCurrentTerminalForArrangement:(NSDictionary *)arrangement {
    iTermPercentage percentage;
    const iTermWindowType windowType = [PseudoTerminal _windowTypeForArrangement:arrangement
                                                                      percentage:&percentage];
    if (windowType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN ||
        windowType == WINDOW_TYPE_LION_FULL_SCREEN) {
        // Full screen windows depend on AppKit sizing them as they are ordered in.
        RLog(@"Not deferring make-current for full screen window %@", self);
        return;
    }
    RLog(@"Begin deferring make-current while loading arrangement in %@", self);
    _suppressMakeCurrentTerminal |= iTermSuppressMakeCurrentTerminalLoadingArrangement;
    _makeCurrentTerminalDeferred = NO;
}

- (void)endDeferringMakeCurrentTerminal {
    if (!(_suppressMakeCurrentTerminal & iTermSuppressMakeCurrentTerminalLoadingArrangement)) {
        return;
    }
    _suppressMakeCurrentTerminal &= ~iTermSuppressMakeCurrentTerminalLoadingArrangement;
    const BOOL deferred = _makeCurrentTerminalDeferred;
    _makeCurrentTerminalDeferred = NO;
    RLog(@"End deferring make-current in %@. deferred=%@ frame=%@",
         self, @(deferred), NSStringFromRect(self.window.frame));
    if (!deferred) {
        return;
    }
    // The frame is now the arrangement's, which reflects the user's intent regardless of AppKit's
    // opinion about secondary displays (see the comment in -loadArrangement:...), so refuse any
    // frame change AppKit makes while ordering the window in.
    const BOOL savedPreventFrameChange = self.ptyWindow.it_preventFrameChange;
    self.ptyWindow.it_preventFrameChange = YES;
    [[iTermController sharedInstance] setCurrentTerminal:self];
    self.ptyWindow.it_preventFrameChange = savedPreventFrameChange;
    RLog(@"Made restored window current. Frame is now %@", NSStringFromRect(self.window.frame));
}

+ (PseudoTerminal *)terminalWithArrangement:(NSDictionary *)arrangement
                                      named:(NSString *)arrangementName
                   forceOpeningHotKeyWindow:(BOOL)force {
    return [self terminalWithArrangement:arrangement
                                   named:arrangementName
                                sessions:nil
                                archives:nil
                forceOpeningHotKeyWindow:force];
}

- (iTermVariables *)variables {
    return _variables;
}

- (iTermVariableScope<iTermWindowScope> *)scope {
    return _scope;
}

- (IBAction)editWindowTitle:(id)sender {
    NSAlert *alert = [[[NSAlert alloc] init] autorelease];
    alert.messageText = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.SetWindowTitle", nil, [NSBundle mainBundle], @"Set Window Title", @"Title of the dialog for setting a window title");
    alert.informativeText = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.WindowTitleHelp", nil, [NSBundle mainBundle], @"If this is empty, the window takes the active session’s title. Variables and function calls enclosed in \\(…) will be replaced with their evaluation. This interpolated string is evaluated in the window’s context.", @"Explanatory text in the set-window-title dialog");
    NSTextField *titleTextField = [[[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 400, 24 * 3)] autorelease];
    iTermFunctionCallTextFieldDelegate *delegate;
    delegate = [[[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextWindow]
                                                                   passthrough:nil
                                                                 functionsOnly:NO] autorelease];
    delegate.canWarnAboutContextMistake = YES;
    delegate.contextMistakeText = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.WindowTitleContextMistake", nil, [NSBundle mainBundle], @"This interpolated string is evaluated in the window’s context, not the session’s context. To access variables in the current session, use currentTab.currentSession.sessionVariableNameHere", @"Warning shown when a window title interpolated string references session variables incorrectly");
    titleTextField.delegate = delegate;
    titleTextField.editable = YES;
    titleTextField.selectable = YES;
    titleTextField.stringValue = [self.scope valueForVariableName:iTermVariableKeyWindowTitleOverrideFormat] ?: @"";
    alert.accessoryView = titleTextField;
    [alert addButtonWithTitle:iTermLocalizedOK()];
    [alert addButtonWithTitle:iTermLocalizedCancel()];
    BOOL isDark;
    if ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle] == TAB_STYLE_MINIMAL) {
        isDark = self.minimalTabStyleBackgroundColor.isDark;
    } else {
        isDark = [self.window.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] == NSAppearanceNameDarkAqua;
    }
    alert.window.appearance = [NSAppearance appearanceNamed:isDark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    dispatch_async(dispatch_get_main_queue(), ^{
        [titleTextField.window makeFirstResponder:titleTextField];
    });
    [NSApp activateIgnoringOtherApps:YES];
    if ([alert runModal] == NSAlertFirstButtonReturn) {
        [self.scope setValue:titleTextField.stringValue.length ? titleTextField.stringValue : nil
            forVariableNamed:iTermVariableKeyWindowTitleOverrideFormat];
    }
}

- (IBAction)filter:(id)sender {
    RLog(@"begin");
    [self.currentSession showFilter];
}
- (IBAction)findUrls:(id)sender {
    RLog(@"begin");
    iTermFindDriver *findDriver = self.currentSession.view.findDriverCreatingIfNeeded;
    NSString *regex = [iTermAdvancedSettingsModel findUrlsRegex];
    RLog(@"findDriver=%@ regex=%@", findDriver, RLogRedact(regex, @"[query]"));
    __weak PTYSession *session = self.currentSession;
    __block BOOL done = NO;
    const BOOL browser = session.isBrowserSession;
    [findDriver closeViewAndDoTemporarySearchForString:regex
                                                  mode:iTermFindModeCaseSensitiveRegex
                    extendResultsAcrossSoftBoundaries:[iTermAdvancedSettingsModel findURLsRespectsSoftBoundaries]
                                              progress:^(NSRange linesSearched) {
        if (browser) {
            if (linesSearched.location == linesSearched.length) {
                [session convertVisibleSearchResultsToContentNavigationShortcutsWithAction:iTermContentNavigationActionOpen
                                                                                         clearOnEnd:YES];
                done = YES;
            }
            return;
        }

        // Terminal codepath
        if (!session.textview || done) {
            return;
        }
        const VT100GridRange visibleLines = [session.textview rangeOfVisibleLines];
        const NSRange visibleAbsLines = NSMakeRange(visibleLines.location + session.screen.totalScrollbackOverflow,
                                                    visibleLines.length);
        if (NSLocationInRange(visibleAbsLines.location, linesSearched)) {
            [session convertVisibleSearchResultsToContentNavigationShortcutsWithAction:iTermContentNavigationActionOpen
                                                                                     clearOnEnd:YES];
            done = YES;
            return;
        }
    }];
    [self makeCurrentSessionFirstResponder];
}

- (IBAction)smartSelectAllVisible:(id)sender {
    [self.currentSession smartSelectAllVisible];
    [self makeCurrentSessionFirstResponder];
}

- (IBAction)detachTmux:(id)sender {
    [[self currentTmuxController] requestDetach];
}

- (IBAction)forceDetachTmux:(id)sender {
    [self.currentSession forceTmuxDetach];
}

- (TmuxController *)currentTmuxController {
    TmuxController *controller = [[self currentSession] tmuxController];
    if (!controller) {
        controller = [[[iTermController sharedInstance] anyTmuxSession] tmuxController];
        RLog(@"No controller for current session %@, picking one at random: %@",
             [self currentSession], controller);
    }
    return controller;
}

- (IBAction)newTmuxWindow:(id)sender {
    [[self currentTmuxController] newWindowWithAffinity:nil
                                                   size:[PTYTab sizeForTmuxWindowWithAffinity:nil
                                                                                   controller:self.currentTmuxController]
                                       initialDirectory:[iTermInitialDirectory initialDirectoryFromProfile:self.currentSession.profile
                                                                                                objectType:iTermWindowObject]
                                                  index:nil
                                                  scope:[iTermVariableScope globalsScope]
                                             completion:nil];
}

- (IBAction)newTmuxTab:(id)sender {
    [self newTmuxTabAtIndex:nil];
}

- (void)newTmuxTabAtIndex:(NSNumber *)index {
    int tmuxWindow = [[self currentTab] tmuxWindow];
    if (tmuxWindow < 0) {
        tmuxWindow = -(number_ + 1);
    }
    NSString *affinity = [NSString stringWithFormat:@"%d", tmuxWindow];
    [[self currentTmuxController] newWindowWithAffinity:affinity
                                                   size:[PTYTab sizeForTmuxWindowWithAffinity:affinity
                                                                                   controller:self.currentTmuxController]
                                       initialDirectory:[iTermInitialDirectory initialDirectoryFromProfile:self.currentSession.profile
                                                                                                objectType:iTermTabObject]
                                                  index:index
                                                  scope:[iTermVariableScope globalsScope]
                                             completion:nil];
}

- (NSSize)tmuxCompatibleSize {
    RLog(@"Computing the tmux-compatible size...");
    NSSize tmuxSize = NSMakeSize(INT_MAX, INT_MAX);
    for (PTYTab *aTab in [self tabs]) {
        if ([aTab isTmuxTab]) {
            NSSize tabSize = [aTab tmuxSize];
            RLog(@"tab %@ size is %@", aTab, NSStringFromSize(tabSize));

            tmuxSize.width = (int) MIN(tmuxSize.width, tabSize.width);
            tmuxSize.height = (int) MIN(tmuxSize.height, tabSize.height);
        }
    }
    RLog(@"tmux-compatible size is %@", NSStringFromSize(tmuxSize));
    return tmuxSize;
}

- (void)loadTmuxLayout:(NSMutableDictionary *)parseTree
         visibleLayout:(NSMutableDictionary *)visibleParseTree
                window:(int)window
        tmuxController:(TmuxController *)tmuxController
                  name:(NSString *)name
      openInBackground:(BOOL)openInBackground {
    RLog(@"begin loadTmuxLayout openInBackground=%@", @(openInBackground));
    [self beginTmuxOriginatedResize];
    PTYTab *tab = [PTYTab openTabWithTmuxLayout:parseTree
                                  visibleLayout:visibleParseTree
                                     inTerminal:self
                                     tmuxWindow:window
                                 tmuxController:tmuxController
                               openInBackground:openInBackground];
    [tab setTmuxWindowName:name];
    [tab setReportIdealSizeAsCurrent:YES];
    RLog(@"loadTmuxLayout: window frame before lazyFitWindowToTabs=%@", NSStringFromRect(self.window.frame));
    [self lazyFitWindowToTabs];
    RLog(@"loadTmuxLayout: window frame after lazyFitWindowToTabs=%@", NSStringFromRect(self.window.frame));
    [tab setReportIdealSizeAsCurrent:NO];

    for (PTYSession *aSession in [tab sessions]) {
        [tmuxController registerSession:aSession withPane:[aSession tmuxPane] inWindow:window];
        [aSession setTmuxController:tmuxController];
        [self setDimmingForSession:aSession];
    }
    // -setTmuxController: above republishes each session's presentation name with
    // the tmux formatting applied. This covers what that can't: a session that has
    // not evaluated a title yet has nothing to republish, so the tab title falls
    // back to the tmux window name here. Must come after the loop.
    [tab updateTabTitle];
    // Apply the profile’s custom tab title to a newly created tmux window (a
    // manual Command-T open). Because tmux tabs derive their title from the
    // tmux window name, -setTitleOverride: renames the tmux window, so we only
    // do this for windows the user just created, never for the windows that are
    // loaded when attaching to an existing session (which would clobber their
    // names).
    if ([parseTree[kLayoutDictTabOpenedManually] boolValue]) {
        Profile *profile = [tmuxController profileForWindow:window];
        if ([iTermProfilePreferences boolForKey:KEY_USE_CUSTOM_TAB_TITLE inProfile:profile]) {
            [tab applyProfileCustomTabTitleForNewTmuxWindow:[iTermProfilePreferences stringForKey:KEY_CUSTOM_TAB_TITLE
                                                                                        inProfile:profile]];
        }
    }
    [self endTmuxOriginatedResize];
    RLog(@"end loadTmuxLayout");
}

- (void)beginTmuxOriginatedResize
{
    ++tmuxOriginatedResizeInProgress_;
}

- (void)endTmuxOriginatedResize
{
    --tmuxOriginatedResizeInProgress_;
}

- (void)hideAfterOpening
{
    hideAfterOpening_ = YES;
    [[self window] performSelector:@selector(miniaturize:)
                                            withObject:nil
                                            afterDelay:0];
}

+ (BOOL)arrangement:(NSDictionary *)arrangement
         passesTest:(BOOL (^NS_NOESCAPE)(NSDictionary *candidate))closure {
    for (NSDictionary *tabArrangement in [arrangement objectForKey:TERMINAL_ARRANGEMENT_TABS]) {
        if ([PTYTab arrangement:tabArrangement passesTest:closure]) {
            return YES;
        }
    }
    return NO;
}

+ (NSDictionary *)modifiedArrangement:(NSDictionary *)arrangement
                              mutator:(NSDictionary *(^)(NSDictionary *))mutator {
    NSMutableDictionary *mutableArrangement = [[arrangement mutableCopy] autorelease];
    NSMutableArray *mutableTabs = [NSMutableArray array];

    for (NSDictionary* tabArrangement in [arrangement objectForKey:TERMINAL_ARRANGEMENT_TABS]) {
        [mutableTabs addObject:[PTYTab modifiedArrangement:tabArrangement
                                                   mutator:mutator]];
    }
    mutableArrangement[TERMINAL_ARRANGEMENT_TABS] = mutableTabs;
    return mutableArrangement;
}

+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement replacingProfileWithGUID:(NSString *)badGuid withProfile:(Profile *)goodProfile {
    NSMutableDictionary *mutableArrangement = [[arrangement mutableCopy] autorelease];
    NSMutableArray *mutableTabs = [NSMutableArray array];

    for (NSDictionary* tabArrangement in [arrangement objectForKey:TERMINAL_ARRANGEMENT_TABS]) {
        [mutableTabs addObject:[PTYTab repairedArrangement:tabArrangement replacingProfileWithGUID:badGuid withProfile:(Profile *)goodProfile]];
    }
    mutableArrangement[TERMINAL_ARRANGEMENT_TABS] = mutableTabs;
    return mutableArrangement;
}

+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
     replacingOldCWDOfSessionWithGUID:(NSString *)guid
                           withOldCWD:(NSString *)replacementOldCWD {
    NSMutableDictionary *result = [[arrangement mutableCopy] autorelease];
    NSArray *tabs = result[TERMINAL_ARRANGEMENT_TABS];
    result[TERMINAL_ARRANGEMENT_TABS] = [tabs mapWithBlock:^id(NSDictionary *tabArrangement) {
        return [PTYTab repairedArrangement:tabArrangement
          replacingOldCWDOfSessionWithGUID:guid
                                withOldCWD:replacementOldCWD];
    }];
    return result;
}

+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
                       profileMutator:(Profile *(^)(Profile *))profileMutator {
    NSMutableDictionary *result = [[arrangement mutableCopy] autorelease];
    NSArray *tabs = result[TERMINAL_ARRANGEMENT_TABS];
    result[TERMINAL_ARRANGEMENT_TABS] = [tabs mapWithBlock:^id(NSDictionary *tabArrangement) {
        return [PTYTab repairedArrangement:tabArrangement
                            profileMutator:profileMutator];
    }];
    return result;
}

+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
                  settingCustomLocale:(NSString *)lang {
    NSMutableDictionary *result = [[arrangement mutableCopy] autorelease];
    NSArray *tabs = result[TERMINAL_ARRANGEMENT_TABS];
    result[TERMINAL_ARRANGEMENT_TABS] = [tabs mapWithBlock:^id(NSDictionary *tabArrangement) {
        return [PTYTab repairedArrangement:tabArrangement
                       settingCustomLocale:lang];
    }];
    return result;
}

+ (NSDictionary *)arrangementForSessionWithGUID:(NSString *)sessionGUID
                            inWindowArrangement:(NSDictionary *)arrangement {
    for (NSDictionary *tabArrangement in arrangement[TERMINAL_ARRANGEMENT_TABS]) {
        NSDictionary *dict = [PTYTab arrangementForSessionWithGUID:sessionGUID
                                                     inArrangement:tabArrangement];
        if (dict) {
            return dict;
        }
    }
    return nil;
}

- (BOOL)loadArrangement:(NSDictionary *)arrangement named:(NSString *)arrangementName {
    return [self loadArrangement:arrangement
                           named:arrangementName
                        sessions:nil
              partialAttachments:nil
            largeContentProvider:nil];
}

- (BOOL)loadArrangement:(NSDictionary *)arrangement
                  named:(NSString *)arrangementName
               sessions:(NSArray *)sessions
     partialAttachments:(NSDictionary *)partialAttachments
   largeContentProvider:(id<iTermLargeContentProvider>)largeContentProvider {
    PtyLog(@"Restore arrangement: %@", arrangement);
    [_windowSizeHelper willLoadArrangement:arrangement];
    iTermPercentage percentage = { .width = -1, .height = -1 };
    iTermWindowType windowType = iTermThemedWindowType([PseudoTerminal _windowTypeForArrangement:arrangement
                                                                                      percentage:&percentage]);
    NSRect rect;
    rect.origin.x = [[arrangement objectForKey:TERMINAL_ARRANGEMENT_X_ORIGIN] doubleValue];
    rect.origin.y = [[arrangement objectForKey:TERMINAL_ARRANGEMENT_Y_ORIGIN] doubleValue];

    NSSize proposedSize;
    proposedSize.width = [[arrangement objectForKey:TERMINAL_ARRANGEMENT_WIDTH] doubleValue];
    proposedSize.height = [[arrangement objectForKey:TERMINAL_ARRANGEMENT_HEIGHT] doubleValue];
    if (proposedSize.width > 0 && proposedSize.height > 0) {
        rect.size.width = proposedSize.width;
        rect.size.height = proposedSize.height;
    } else {
        rect.size = self.window.frame.size;
    }

    // TODO: The anchored screen isn't always respected, e.g., if the screen's origin/size changes
    // then rect might not lie inside it.
    if (windowType == WINDOW_TYPE_LION_FULL_SCREEN) {
        NSArray *screens = [NSScreen screens];
        const int anchoredScreenNumber = [_windowPositioner getAnchoredScreenNumber];
        if (anchoredScreenNumber >= 0 && anchoredScreenNumber < screens.count) {
            NSScreen *screen = screens[anchoredScreenNumber];
            rect = [self traditionalFullScreenFrameForScreen:screen];
        }
    }

    // 10.11 starts you off with a tiny little frame. I don't know why they do
    // that, but this fixes it.
    if (windowType == WINDOW_TYPE_LION_FULL_SCREEN) {
        [[self window] setFrame:rect display:YES];
    }

    const BOOL savedRestoringWindow = _restoringWindow;
    _restoringWindow = YES;
    if (self.hotkeyWindowType != iTermHotkeyWindowTypeNone) {
        _suppressMakeCurrentTerminal |= iTermSuppressMakeCurrentTerminalHotkey;
    }
    const BOOL restoreTabsOK = [self restoreTabsFromArrangement:arrangement
                                                          named:arrangementName
                                                       sessions:sessions
                                             partialAttachments:partialAttachments
                                           largeContentProvider:largeContentProvider];
    _suppressMakeCurrentTerminal &= ~iTermSuppressMakeCurrentTerminalHotkey;
    _restoringWindow = savedRestoringWindow;
    if (!restoreTabsOK) {
        return NO;
    }
    if (arrangement[TERMINAL_ARRANGEMENT_USE_TRANSPARENCY]) {
        useTransparency_ = [arrangement[TERMINAL_ARRANGEMENT_USE_TRANSPARENCY] boolValue];
    }
    _sizeLocked = [arrangement[TERMINAL_ARRANGEMENT_SIZE_LOCKED] boolValue];
    _layoutLocked = [arrangement[TERMINAL_ARRANGEMENT_LAYOUT_LOCKED] boolValue];
    [_locationLockController loadArrangement:arrangement];
    self.scope.windowTitleOverrideFormat = arrangement[TERMINAL_ARRANGEMENT_TITLE_OVERRIDE];

    _contentView.shouldShowToolbelt = [arrangement[TERMINAL_ARRANGEMENT_HAS_TOOLBELT] boolValue];
    [_contentView constrainToolbeltWidth];
    [_contentView setToolbeltProportions:arrangement[TERMINAL_ARRANGEMENT_TOOLBELT_PROPORTIONS]];
    [_contentView.toolbelts restoreFromState:arrangement[TERMINAL_ARRANGEMENT_TOOLBELT]];

    hidingToolbeltShouldResizeWindow_ = [arrangement[TERMINAL_ARRANGEMENT_HIDING_TOOLBELT_SHOULD_RESIZE_WINDOW] boolValue];
    hidingToolbeltShouldResizeWindowInitialized_ = YES;

    if (arrangement[TERMINAL_ARRANGEMENT_SCROLLER_WIDTH]) {
        const CGFloat savedWidth = [arrangement[TERMINAL_ARRANGEMENT_SCROLLER_WIDTH] doubleValue];
        const CGFloat preferredWidth = iTermScrollbarWidth();
        // Set _widthAdjustment here because it will be used below in the call to
        // -rectByAdjustingWidth:.
        _widthAdjustment = preferredWidth - savedWidth;
        RLog(@"Computing scroller width adjustment. preferredWidth=%@ savedWidth=%@ adjustment=%@",
              @(preferredWidth), @(savedWidth), @(_widthAdjustment));
    }

    {
        NSRect frame = rect;
        BOOL setFrame = YES;
        switch (windowType) {
            case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            case WINDOW_TYPE_LION_FULL_SCREEN:
                RLog(@"We shouldn't set the frame");
                setFrame = NO;
                break;
            case WINDOW_TYPE_TOP_PERCENTAGE:
            case WINDOW_TYPE_BOTTOM_PERCENTAGE:
            case WINDOW_TYPE_LEFT_PERCENTAGE:
            case WINDOW_TYPE_RIGHT_PERCENTAGE:
                if (_percentage.width >= 0) {
                    // Width specified in percentage
                    RLog(@"Neither width adjustment nor sanitization needed.");
                } else {
                    // Width specified in cells
                    RLog(@"No sanitization but width adjustment.");
                    frame = [self rectByAdjustingWidth:rect];
                }
                break;
            case WINDOW_TYPE_MAXIMIZED:
            case WINDOW_TYPE_COMPACT_MAXIMIZED:
                RLog(@"Neither width adjustment nor sanitization needed.");
                break;

            case WINDOW_TYPE_NORMAL:
            case WINDOW_TYPE_ACCESSORY:
            case WINDOW_TYPE_NO_TITLE_BAR:
            case WINDOW_TYPE_COMPACT:
                RLog(@"Needs width adjustment and sanitization.");
                frame = [PseudoTerminal sanitizedWindowFrame:[self rectByAdjustingWidth:rect]];
                RLog(@"Set width adjustment to 0 for %@", self);
                _widthAdjustment = 0;
                break;

            case WINDOW_TYPE_BOTTOM_CELLS:
            case WINDOW_TYPE_TOP_CELLS:
            case WINDOW_TYPE_LEFT_CELLS:
            case WINDOW_TYPE_RIGHT_CELLS:
            case WINDOW_TYPE_CENTERED:
            case WINDOW_TYPE_COMPACT_CENTERED:
            case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
                RLog(@"No sanitization but width adjustment.");
                // There's a good chance that sanitization would make sense here but I'm afraid of
                // breaking things I don't understand by changing it.
                frame = [self rectByAdjustingWidth:rect];
                break;
        }
        if (setFrame) {
            // As seen in issue 12167, orderWindow:relativeTo: (called by makeKeyAndOrderFront:), can cause the window's frame to change.
            // The logic in -[NSWindow _reallyDoOrderWindowAboveOrBelow:] is
            // a mess. It seems to happen when the window wouldn't fit ont he screen or it would be on a secondary screen with separate spaces, plus other bits and bobs.
            // If you're using window restoration this code path is basically a
            // no-op and otherwise we should respect the saved frames even if they're silly since an arrangement reflects the user's true intent, regardless of AppKit's opinion about secondary displays.
            // I will follow that up by canonicalizing the window frame in case it is something like a X-of-screen or maximized frame that is configuration dependent. At least it should be on the intended display now.
            //
            // Note: this has no effect when using system window restoration because the window's size
            // is set from the completion block passed to PseudoTerminalRestorer, which is controlled
            // by the system. However, it is still effective when restoring a saved arrangement.
            RLog(@"Set frame with adjustments %@ in %@", NSStringFromRect(frame), self);
            [[self window] setFrame:frame display:YES];
            RLog(@"Now canonicalize the frame %@", self);
            [self canonicalizeWindowFrame];
        } else {
            RLog(@"No change needed");
        }
    }

    const int tabIndex = [[arrangement objectForKey:TERMINAL_ARRANGEMENT_SELECTED_TAB_INDEX] intValue];
    if (tabIndex >= 0 && tabIndex < [_contentView.tabView numberOfTabViewItems]) {
        // This runs AFTER -restoreTabsFromArrangement: already cleared
        // _restoringWindow, so keep the restore auto-expand suppression covering
        // this final selection too (making the guard's comment at
        // -tabView:didSelectTabViewItem: actually true). Otherwise selecting a tab
        // that a malformed/legacy arrangement saved as a collapsed member would
        // auto-expand its group here; -normalizeTabGroupCollapsedState
        // below is the single authority that decides each group's collapsed state.
        const BOOL savedRestoringWindow = _restoringWindow;
        _restoringWindow = YES;
        [_contentView.tabView selectTabViewItemAtIndex:tabIndex];
        _restoringWindow = savedRestoringWindow;
    }
    // Restored tabs carry per-member collapsed flags. Normalize each group to a
    // uniform state (and never collapsed while it holds the active tab) so a
    // hand-edited or older arrangement can't leave a group with some members
    // hidden and no chevron, then push the normalized flags to the tab bar.
    [self normalizeTabGroupCollapsedState];
    [self updateTabGroups];
    // -updateTabGroups pushed the collapsed flags with an animated -update:YES; a
    // restored collapsed group would otherwise show its members and then slide
    // shut. Settle synchronously to final frames before the first display, like
    // every other internal collapse caller.
    [self relayoutTabGroupChipsSynchronously];

    Profile* addressbookEntry = [[[[[self tabs] objectAtIndex:0] sessions] objectAtIndex:0] profile];
    _spaceSetting = [addressbookEntry[KEY_SPACE] intValue];
    switch ([addressbookEntry[KEY_SPACE] intValue]) {
        case iTermProfileJoinsAllSpaces:
            self.window.collectionBehavior = [self desiredWindowCollectionBehavior];
        case iTermProfileOpenInCurrentSpace:
            break;
    }
    if ([arrangement objectForKey:TERMINAL_GUID] &&
        [[arrangement objectForKey:TERMINAL_GUID] isKindOfClass:[NSString class]]) {
        NSString *savedGUID = [arrangement objectForKey:TERMINAL_GUID];
        if ([[iTermController sharedInstance] terminalWithGuid:savedGUID] || ![self stringIsValidTerminalGuid:savedGUID]) {
            // Refuse to create a window with an already-used or invalid guid.
            self.terminalGuid = [NSString stringWithFormat:@"pty-%@", [NSString uuid]];
        } else {
            self.terminalGuid = savedGUID;
        }
    }

    NSDictionary *archive = [NSDictionary castFrom:arrangement[TERMINAL_ARRANGEMENT_ARCHIVE]];
    if (archive) {
        [self sessionInitiatedResize:self.allSessions.firstObject
                               width:[archive[@"columns"] intValue]
                              height:[archive[@"rows"] intValue]];
    } else {
        [self fitTabsToWindow];
    }

    // Sessions were created at the wrong size, which means they might not have been able to position
    // their cursors where they needed to be. Move the cursors to their rightful places. See the
    // comment where preferredCursorPosition is set for more details.
    for (PTYSession *session in self.allSessions) {
        RLog(@"restore preferred cursor position for %@", session);
        [session.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
            [mutableState restorePreferredCursorPositionIfPossible];
        }];
    }
    [_contentView updateToolbeltForWindow:self.window];
    [self updateTouchBarFunctionKeyLabels];
    // A lock restored from an arrangement starts dormant and has never been
    // enforced, and the arrangement's own frame may be whatever macOS left the
    // window at when it was saved. Give it its first enforcement once the window
    // is on a screen, which it may not be until this turn of the runloop ends.
    // The controller holds a weak delegate, so this is a no-op if the window is
    // gone by the time it runs.
    iTermWindowLocationLockController *locationLockController = _locationLockController;
    dispatch_async(dispatch_get_main_queue(), ^{
        [locationLockController enforce];
    });
    [self restoreSpaceFromArrangement:arrangement];
    return YES;
}

- (BOOL)stringIsValidTerminalGuid:(NSString *)string {
    NSCharacterSet *characterSet = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"];
    return [string rangeOfCharacterFromSet:characterSet.invertedSet].location == NSNotFound;
}

- (BOOL)restoreTabsFromArrangement:(NSDictionary *)arrangement
                             named:(NSString *)arrangementName
                          sessions:(NSArray<PTYSession *> *)sessions
                partialAttachments:(NSDictionary *)partialAttachments
              largeContentProvider:(id<iTermLargeContentProvider>)largeContentProvider {
    BOOL openedAny = NO;
    _restoringTabsFromArrangement = YES;
    for (NSDictionary *tabArrangement in arrangement[TERMINAL_ARRANGEMENT_TABS]) {
        NSDictionary<NSString *, PTYSession *> *sessionMap = nil;
        if (sessions) {
            sessionMap = [PTYTab sessionMapWithArrangement:tabArrangement sessions:sessions];
        }
        NSMutableDictionary *options = [NSMutableDictionary dictionary];
        if (arrangement[TERMINAL_ARRANGEMENT_ARCHIVE]) {
            options[PTYSessionArrangementOptionsArchive] = @YES;
        }
        if (largeContentProvider) {
            options[PTYSessionArrangementOptionsLargeContentProvider] = largeContentProvider;
        }
        if (![self openTabWithArrangement:tabArrangement
                                    named:arrangementName
                            hasFlexibleView:NO
                                    viewMap:nil
                                 sessionMap:sessionMap
                       partialAttachments:partialAttachments
                                  options:options.count > 0 ? options : nil]) {
            _restoringTabsFromArrangement = NO;
            return NO;
        }
        openedAny = YES;
    }
    _restoringTabsFromArrangement = NO;
    if (!openedAny) {
        return NO;
    }
    // Arrangements are saved without validation, so one saved while a bug had
    // nested groups too deeply would bring that back on every restore.
    if ([self repairTabGroupNestingDepthAfter:@"restoring an arrangement"]) {
        [self tabsDidReorder];
    }
    [self updateUseTransparency];
    return YES;
}

- (NSArray<PTYTab *> *)tabsToEncodeExcludingTmux:(BOOL)excludeTmux {
    return [self.tabs filteredArrayUsingBlock:^BOOL(PTYTab *theTab) {
        if (theTab.sessions.count == 0) {
            return NO;
        }
        if (excludeTmux && theTab.isTmuxTab) {
            return NO;
        }
        return YES;
    }];
}

- (NSDictionary *)arrangementExcludingTmuxTabs:(BOOL)excludeTmux
                             includingContents:(BOOL)includeContents {
    NSArray<PTYTab *> *tabs = [self tabsToEncodeExcludingTmux:excludeTmux];
    return [self arrangementWithTabs:tabs
                   includingContents:includeContents
                 representsThisWindow:YES];
}

- (Profile *)expurgatedInitialProfile {
    // The rich tab content values are current ones, so a restored window
    // looks the same even if its profile is gone by then.
    return [[PseudoTerminal expurgatedInitialProfile:_initialProfile] dictionaryByMergingDictionary:_tabContentProfile];
}

// representsThisWindow is NO when the arrangement describes only some of this
// window's tabs, as Save Tab as Window Arrangement and Save Tab Group as Window
// Arrangement do. Such an arrangement opens a new window later, and state that
// belongs to this window instance rather than to its tabs must not come along:
// a location lock would pin the new window to a frame its user never chose, and
// restoring the arrangement twice would stack two undraggable windows.
- (NSDictionary *)arrangementWithTabs:(NSArray<PTYTab *> *)tabs
                    includingContents:(BOOL)includeContents
                 representsThisWindow:(BOOL)representsThisWindow {
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithCapacity:7];
    iTermMutableDictionaryEncoderAdapter *adapter =
        [[[iTermMutableDictionaryEncoderAdapter alloc] initWithMutableDictionary:result] autorelease];
    const BOOL commit =
        [self populateArrangementWithTabs:tabs
                        includingContents:includeContents
                                  encoder:adapter];
    if (!commit) {
        return nil;
    }
    if (representsThisWindow) {
        [_locationLockController populateInArrangement:adapter];
        [self addSpaceToArrangement:result];
    }
    return result;
}

// Creates an archive
- (NSDictionary *)arrangementWithSession:(PTYSession *)session {
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithCapacity:7];
    iTermMutableDictionaryEncoderAdapter *adapter =
        [[[iTermMutableDictionaryEncoderAdapter alloc] initWithMutableDictionary:result] autorelease];
    const BOOL commit =
    [self populateArrangementWithSession:session
                                  encoder:adapter];
    if (!commit) {
        return nil;
    }
    return result;
}

+ (NSDictionary *)arrangementWithSession:(PTYSession *)session {
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithCapacity:7];
    iTermMutableDictionaryEncoderAdapter *adapter =
        [[[iTermMutableDictionaryEncoderAdapter alloc] initWithMutableDictionary:result] autorelease];
    const BOOL commit =
    [self populateArrangementWithSession:session
                                  encoder:adapter];
    if (!commit) {
        return nil;
    }
    return result;
}

+ (BOOL)populateArrangementWithSession:(PTYSession *)session
                               encoder:(id<iTermEncoderAdapter>)result {
    return [PseudoTerminal populateArrangementWith:[iTermOr second:session]
                                 includingContents:YES
                                           encoder:result
                                      terminalGuid:[[NSUUID UUID] UUIDString]
                                              rect:NSMakeRect(0, 0, 0, 0)
                                   useTransparency:YES
                                shouldShowToolbelt:NO
                               toolbeltProportions:nil
                           toolbeltRestorableState:nil
                         windowTitleOverrideFormat:nil
                  hidingToolbeltShouldResizeWindow:NO
                                     anyFullScreen:NO
                                    lionFullScreen:NO
                                          oldFrame:NSMakeRect(0, 0, 0, 0)
                                        windowType:WINDOW_TYPE_NORMAL
                                   savedWindowType:WINDOW_TYPE_NORMAL
                                        percentage:(iTermPercentage){ .width = -1, .height = -1 }
                                    initialProfile:session.profile
                                    isHotKeyWindow:NO
                                  hotkeyWindowType:iTermHotkeyWindowTypeNone
                                       screenIndex:0
                      screenNumberFromFirstProfile:0
                                  windowSizeHelper:nil
                                  hideAfterOpening:NO
                                  selectedTabIndex:0
                                               tab:nil
                                       profileGuid:nil
                                       isMaximized:NO];
}

- (BOOL)populateArrangementWithSession:(PTYSession *)session
                               encoder:(id<iTermEncoderAdapter>)result {
    return [self populateArrangementWith:[iTermOr second:session]
                       includingContents:YES
                                 encoder:result];
}

- (BOOL)populateArrangementWithTabs:(NSArray<PTYTab *> *)tabs
                  includingContents:(BOOL)includeContents
                            encoder:(id<iTermEncoderAdapter>)result {
    return [self populateArrangementWith:[iTermOr first:tabs]
                       includingContents:includeContents
                                 encoder:result];
}

- (BOOL)populateArrangementWith:(iTermOr<NSArray<PTYTab *> *, PTYSession *> *)tabsOrSession
              includingContents:(BOOL)includeContents
                        encoder:(id<iTermEncoderAdapter>)result {
    NSRect rect = [[self window] frame];

    const BOOL commit = [PseudoTerminal populateArrangementWith:tabsOrSession
                                 includingContents:includeContents
                                           encoder:result
                                      terminalGuid:self.terminalGuid
                                              rect:rect
                                   useTransparency:useTransparency_
                                shouldShowToolbelt:_contentView.shouldShowToolbelt
                               toolbeltProportions:_contentView.toolbelts.proportions
                           toolbeltRestorableState:_contentView.toolbelts.restorableState
                         windowTitleOverrideFormat:self.scope.windowTitleOverrideFormat
                  hidingToolbeltShouldResizeWindow:hidingToolbeltShouldResizeWindow_
                                     anyFullScreen:[self anyFullScreen]
                                    lionFullScreen:[self lionFullScreen]
                                          oldFrame:oldFrame_
                                        windowType:self.windowType
                                   savedWindowType:self.savedWindowType
                                        percentage:_percentage
                                    initialProfile:[self expurgatedInitialProfile]
                                    isHotKeyWindow:self.isHotKeyWindow
                                  hotkeyWindowType:_hotkeyWindowType
                                       screenIndex:[[NSScreen screens] indexOfObjectIdenticalTo:[[self window] screen]]
                      screenNumberFromFirstProfile:_windowPositioner.screenNumberFromFirstProfile
                                  windowSizeHelper:_windowSizeHelper
                                  hideAfterOpening:hideAfterOpening_
                                  selectedTabIndex:[_contentView.tabView indexOfTabViewItem:[_contentView.tabView selectedTabViewItem]]
                                               tab:nil
                                       profileGuid:[[[[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self] profile] objectForKey:KEY_GUID]
                                       isMaximized:[self isMaximized]];
    if (commit && _tabBarOrder.mode != iTermTabBarOrderModeManual) {
        result[TERMINAL_ARRANGEMENT_TAB_BAR_ORDER] = @(_tabBarOrder.mode);
    }
    if (commit && _tabBarOrder.sort != iTermTabBarSortModeManual) {
        result[TERMINAL_ARRANGEMENT_TAB_BAR_SORT] = @(_tabBarOrder.sort);
        if (_tabBarOrder.reversed) {
            result[TERMINAL_ARRANGEMENT_TAB_BAR_SORT_REVERSED] = @YES;
        }
    }
    return commit;
}

+ (BOOL)populateArrangementWith:(iTermOr<NSArray<PTYTab *> *, PTYSession *> *)tabsOrSession
              includingContents:(BOOL)includeContents
                        encoder:(id<iTermEncoderAdapter>)result
                   terminalGuid:(NSString *)terminalGuid
                           rect:(NSRect)rect
                useTransparency:(BOOL)useTransparency
             shouldShowToolbelt:(BOOL)shouldShowToolbelt
            toolbeltProportions:(NSDictionary *)proportions
        toolbeltRestorableState:(NSDictionary *)toolbeltRestorableState
      windowTitleOverrideFormat:(NSString *)windowTitleOverrideFormat
hidingToolbeltShouldResizeWindow:(BOOL)hidingToolbeltShouldResizeWindow
                  anyFullScreen:(BOOL)anyFullScreen
                 lionFullScreen:(BOOL)lionFullScreen
                       oldFrame:(NSRect)oldFrame
                     windowType:(iTermWindowType)windowType
                savedWindowType:(iTermWindowType)savedWindowType
                     percentage:(iTermPercentage)percentage
                 initialProfile:(Profile *)initialProfile
                 isHotKeyWindow:(BOOL)isHotKeyWindow
               hotkeyWindowType:(iTermHotkeyWindowType)hotkeyWindowType
                    screenIndex:(NSUInteger)screenIndex
  screenNumberFromFirstProfile:(int)screenNumberFromFirstProfile
               windowSizeHelper:(iTermTerminalWindowSizeHelper *)windowSizeHelper
               hideAfterOpening:(BOOL)hideAfterOpening
               selectedTabIndex:(NSUInteger)selectedTabIndex
                            tab:(PTYTab *)tab  // when saving a single session, set to enclosing tab if possible
                    profileGuid:(NSString *)profileGuid
                    isMaximized:(BOOL)isMaximized {
    [result setObject:terminalGuid forKey:TERMINAL_GUID];

    // Save window frame
    result[TERMINAL_ARRANGEMENT_X_ORIGIN] = @(rect.origin.x);
    result[TERMINAL_ARRANGEMENT_Y_ORIGIN] = @(rect.origin.y);
    result[TERMINAL_ARRANGEMENT_WIDTH] = @(rect.size.width);
    result[TERMINAL_ARRANGEMENT_HEIGHT] = @(rect.size.height);

    result[TERMINAL_ARRANGEMENT_USE_TRANSPARENCY] = @(useTransparency);

    RLog(@"While creating arrangement for %@ save frame of %@", self, NSStringFromRect(rect));
    DLog(@"%@", [NSThread callStackSymbols]);
    result[TERMINAL_ARRANGEMENT_HAS_TOOLBELT] = @(shouldShowToolbelt);
    if (proportions) {
        result[TERMINAL_ARRANGEMENT_TOOLBELT_PROPORTIONS] = proportions;
    }
    result[TERMINAL_ARRANGEMENT_TOOLBELT] = toolbeltRestorableState;

    if (windowTitleOverrideFormat) {
        result[TERMINAL_ARRANGEMENT_TITLE_OVERRIDE] = windowTitleOverrideFormat;
    }
    result[TERMINAL_ARRANGEMENT_HIDING_TOOLBELT_SHOULD_RESIZE_WINDOW] =
            @(hidingToolbeltShouldResizeWindow);

    if (anyFullScreen) {
        // Save old window frame
        result[TERMINAL_ARRANGEMENT_OLD_X_ORIGIN] = @(oldFrame.origin.x);
        result[TERMINAL_ARRANGEMENT_OLD_Y_ORIGIN] = @(oldFrame.origin.y);
        result[TERMINAL_ARRANGEMENT_OLD_WIDTH] = @(oldFrame.size.width);
        result[TERMINAL_ARRANGEMENT_OLD_HEIGHT] = @(oldFrame.size.height);
    }

    result[TERMINAL_ARRANGEMENT_WINDOW_TYPE] = @(lionFullScreen ? WINDOW_TYPE_LION_FULL_SCREEN : windowType);
    result[TERMINAL_ARRANGEMENT_WINDOW_TYPE_PERCENTAGE] = @[ @(percentage.width),
                                                             @(percentage.height) ];
    result[TERMINAL_ARRANGEMENT_SAVED_WINDOW_TYPE] = @(savedWindowType);
    result[TERMINAL_ARRANGEMENT_INITIAL_PROFILE] = initialProfile;
    if (hotkeyWindowType == iTermHotkeyWindowTypeNone) {
        result[TERMINAL_ARRANGEMENT_SCREEN_INDEX] = @(screenIndex);
    } else {
        result[TERMINAL_ARRANGEMENT_SCREEN_INDEX] = @(screenNumberFromFirstProfile);
    }
    [windowSizeHelper populateInArrangement:result];

    // Save tabs.
    __block BOOL fail = NO;
    [tabsOrSession whenFirst:^(NSArray<PTYTab *> *tabs) {
        if ([tabs count] == 0) {
            fail = YES;
            return;
        }
        [result encodeArrayWithKey:TERMINAL_ARRANGEMENT_TABS
                       identifiers:[tabs mapWithBlock:^id(PTYTab *tab) { return tab.stringUniqueIdentifier; }]
                        generation:iTermGenerationAlwaysEncode
                             block:^BOOL(id<iTermEncoderAdapter>  _Nonnull encoder,
                                         NSInteger index,
                                         NSString * _Nonnull identifier,
                                         BOOL *stop) {
            return [tabs[index] encodeWithContents:includeContents
                                           encoder:encoder];
        }];
        // Save index of selected tab.
        result[TERMINAL_ARRANGEMENT_SELECTED_TAB_INDEX] = @(selectedTabIndex);
        result[TERMINAL_ARRANGEMENT_HIDE_AFTER_OPENING] = @(hideAfterOpening);
        result[TERMINAL_ARRANGEMENT_IS_HOTKEY_WINDOW] = @(isHotKeyWindow);
    } second:^(PTYSession *session) {
        NSString *tabGuid = [[NSUUID UUID] UUIDString];
        NSDictionary *options = @{
            PTYTabArrangementOptionsOnlySessionID: session.guid,
            PTYTabArrangementOptionsReplacementProfile: session.profile,
            PTYTabArrangementOptionsReplacementSaveProgram: @NO,
            PTYSessionArrangementOptionsUnlimitedHistory: @YES,   // because this is the code path for archives
            PTYSessionArrangementOptionsArchive: @YES
        };
        [result encodeArrayWithKey:TERMINAL_ARRANGEMENT_TABS
                       identifiers:@[ tabGuid ]
                        generation:iTermGenerationAlwaysEncode
                             block:^BOOL(id<iTermEncoderAdapter>  _Nonnull encoder,
                                         NSInteger index,
                                         NSString * _Nonnull identifier,
                                         BOOL *stop) {
            if (tab) {
                return [tab encodeWithContents:YES constructIdMap:NO encoder:encoder options:options];
            } else {
                NSView *sessionSuperview = session.view.superview;
                const NSUInteger index = [sessionSuperview.subviews indexOfObject:session.view];
                const BOOL result = [PTYTab encodeWithContents:YES
                                                constructIdMap:NO
                                                       encoder:encoder
                                                       options:options
                                                 activeSession:session
                                                       tabGuid:tabGuid
                                                 titleOverride:nil
                                                   isMaximized:NO
                                              savedArrangement:nil
                                                         idMap:nil
                                                          root:[PTYTab placeholderSplitViewForSession:session]
                                             sessionViewFinder:^SessionView *(NSString *guid) {
                    return session.view;
                } sessionFinder:^PTYSession *(SessionView *sessionView) {
                    return session;
                }];
                if (index != NSNotFound) {
                    [sessionSuperview it_insertSubview:session.view atIndex:index];
                }
                return result;
            }
        }];
        result[TERMINAL_ARRANGEMENT_SELECTED_TAB_INDEX] = @0;
        result[TERMINAL_ARRANGEMENT_HIDE_AFTER_OPENING] = @NO;
        result[TERMINAL_ARRANGEMENT_IS_HOTKEY_WINDOW] = @NO;
        result[TERMINAL_ARRANGEMENT_ARCHIVE] = @{
            @"columns": @(session.screen.width),
            @"rows": @(session.screen.height),
        };
    }];
    if (fail) {
        return NO;
    }
    if (profileGuid) {
        result[TERMINAL_ARRANGEMENT_PROFILE_GUID] = profileGuid;
    }

    const CGFloat scrollerWidth = iTermScrollbarWidth();
    if (!isMaximized) {
        result[TERMINAL_ARRANGEMENT_SCROLLER_WIDTH] = @(scrollerWidth);
        RLog(@"Save scroller width of %@", @(scrollerWidth));
    } else {
        RLog(@"Window is maximized so don't save scroller width.");
    }

    return YES;
}

- (BOOL)isMaximized {
    if (self.window.screen == nil) {
        return NO;
    }
    return iTermApproximatelyEqualRects(self.window.frame,
                                        self.window.screen.visibleFrame,
                                        0.5);
}

- (NSDictionary*)arrangement {
    return [self arrangementExcludingTmuxTabs:YES includingContents:NO];
}

// NSWindow delegate methods
- (void)windowDidDeminiaturize:(NSNotification *)aNotification {
    RLog(@"windowDidDeminiaturize: %@", self);
    [[iTermDockBadgeController sharedInstance] resetBellCount];
    if ([[self currentTab] blur]) {
        [self enableBlur:[[self currentTab] blurRadius]];
    } else {
        [self disableBlur];
    }
    if (_constrainFrameAfterDeminiaturization) {
        _constrainFrameAfterDeminiaturization = NO;
        NSRect frame = [self.window constrainFrameRect:self.window.frame toScreen:self.window.screen];
        [self.window setFrame:frame display:YES animate:NO];
    }
    // The window had no screen while it was in the dock, so a location lock could
    // not act on any display change that happened meanwhile. Now it can.
    [_locationLockController enforce];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermWindowDidDeminiaturize"
                                                        object:self
                                                      userInfo:nil];
}

- (iTermPromptOnCloseReason *)promptOnCloseReason {
    iTermPromptOnCloseReason *reason = [iTermPromptOnCloseReason noReason];
    for (PTYSession *aSession in [self allSessions]) {
        [reason addReason:[aSession promptOnCloseReason]];
    }
    for (PTYTab *tab in self.tabs) {
        if (tab.isPinned) {
            [reason addReason:[iTermPromptOnCloseReason tabIsPinnedWithNumber:tab.tabNumber]];
        }
    }
    return reason;
}

// TODO: Kill this
- (iTermToolbelts *)toolbelts {
    return _contentView.toolbelts;
}

- (void)refreshTools {
    [_contentView.toolbelts refreshTools];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermSnippetsTagsDidChange object:nil];
}

- (void)refreshNamedMarks {
    [[_contentView.toolbelts namedMarksView] setNamedMarks:self.currentSession.namedMarks];
}

- (int)numRunningSessions
{
    int n = 0;
    for (PTYSession *aSession in [self allSessions]) {
        if (![aSession exited]) {
            ++n;
        }
    }
    return n;
}

- (BOOL)windowShouldClose:(NSNotification *)aNotification {
    RLog(@"windowShouldClose %@", self);
    // This counts as an interaction because it is only called when the user initiates the closing of the window (as opposed to a session dying on you).
    iTermApplicationDelegate *appDelegate = [iTermApplication.sharedApplication delegate];
    [appDelegate userDidInteractWithASession];

    BOOL needPrompt = NO;
    if ([self promptOnCloseReason].hasReason) {
        needPrompt = YES;
    }
    if ([iTermPreferences boolForKey:kPreferenceKeyConfirmClosingMultipleTabs] &&
         [self numRunningSessions] > 1) {
        needPrompt = YES;
    }

    BOOL shouldClose;
    if (needPrompt) {
        shouldClose = [self showCloseWindow];
    } else {
        shouldClose = YES;
    }

    if (shouldClose) {
        if (![self killOrHideTmuxWindowForController:nil]) {
            shouldClose = NO;
        }
    }

    RLog(@"Return %@", @(shouldClose));
    return shouldClose;
}

// If controller is nil, then do all of them.
// Returns YES if the close should proceed, NO if the user canceled.
- (BOOL)killOrHideTmuxWindowForController:(TmuxController *)controller {
    // The window can hold tabs from more than one tmux session. Only the ones being closed count.
    int n = 0;
    for (PTYTab *aTab in [self tabs]) {
        if ([aTab isTmuxTab] &&
            (controller == nil || aTab.tmuxController == controller) &&
            !aTab.tmuxController.detached) {
            n++;
        }
    }
    NSString *title = nil;
    if (n == 1) {
        title = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.KillTmuxWindowOne", nil, [NSBundle mainBundle], @"Kill window and its jobs, hide window from view, or detach from tmux session?\n\nHidden windows may be restored from the tmux dashboard.", @"Confirmation prompt when closing a single tmux window");
    } else if (n > 1) {
        title = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.KillTmuxWindowMany", nil, [NSBundle mainBundle], @"Kill all tmux windows and their jobs, hide windows from view, or detach from tmux session?\n\nHidden windows may be restored from the tmux dashboard.", @"Confirmation prompt when closing multiple tmux windows");
    }
    if (title) {
        iTermWarningSelection selection =
            [iTermWarning showWarningWithTitle:title
                                       actions:@[ NSLocalizedStringWithDefaultValue(@"PseudoTerminal.Hide", nil, [NSBundle mainBundle], @"Hide", @"Button that hides a tmux window"), NSLocalizedStringWithDefaultValue(@"PseudoTerminal.DetachTmuxSession", nil, [NSBundle mainBundle], @"Detach tmux Session", @"Button that detaches from the tmux session"), NSLocalizedStringWithDefaultValue(@"PseudoTerminal.Kill", nil, [NSBundle mainBundle], @"Kill", @"Button that kills a tmux window"), iTermLocalizedCancel() ]
                                    identifier:@"ClosingTmuxWindowKillsTmuxWindows"
                                   silenceable:kiTermWarningTypePermanentlySilenceable
                                        window:self.window];
        // If there are tmux tabs, tell the tmux server to kill/hide the
        // window, but go ahead and close the window anyway because there
        // might be non-tmux tabs as well. This is a rare instance of
        // performing an action on a tmux object without waiting for the
        // server to tell us to do it.

        NSMutableArray<TmuxController *> *controllersToDetach = [NSMutableArray array];

        for (PTYTab *aTab in [self tabs]) {
            if ([aTab isTmuxTab]) {
                if (controller != nil && aTab.tmuxController != controller) {
                    continue;
                }
                switch (selection) {
                    case kiTermWarningSelection0:
                        [[aTab tmuxController] hideWindow:[aTab tmuxWindow]];
                        break;
                    case kiTermWarningSelection1:
                        if (!aTab.tmuxController.detached &&
                            ![controllersToDetach containsObject:aTab.tmuxController]) {
                            [controllersToDetach addObject:aTab.tmuxController];
                        }
                        break;
                    case kiTermWarningSelection2:
                        [[aTab tmuxController] killWindow:[aTab tmuxWindow]];
                        break;
                    case kiTermWarningSelection3:
                        // Cancel
                        return NO;
                    case kiTermWarningSelection4:
                    case kiTermWarningSelection5:
                    case kiTermWarningSelection6:
                    case kiTermWarningSelection7:
                        ITAssertWithMessage(NO, @"Unexpected selection %@", @(selection));
                        break;
                    case kItermWarningSelectionError:
                        return NO;
                }
            }
        }

        for (TmuxController *controllerToDetach in controllersToDetach) {
            [controllerToDetach requestDetach];
        }
    }
    return YES;
}

- (void)closeInstantReplayWindow {
    [_instantReplayWindowController close];
    _instantReplayWindowController.delegate = nil;
    [_instantReplayWindowController release];
    _instantReplayWindowController = nil;
}

- (id)windowWillReturnFieldEditor:(NSWindow *)sender toObject:(id)client {
    if (!_fieldEditor) {
        _fieldEditor = [[iTermTextView alloc] init];
        _fieldEditor.fieldEditor = YES;
    }
    return _fieldEditor;
}

- (void)windowWillClose:(NSNotification *)aNotification {
   RLog(@"windowWillClose %@", self);
    _closing = YES;
    [iTermWindowCornerRadiusDetector windowDidClose:self.window];
    if (self.isHotKeyWindow && [[self allSessions] count] == 0) {
        // Remove hotkey window restorable state when the last session closes.
        iTermProfileHotKey *hotKey =
            [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self];
        [hotKey windowWillClose];
        [[self window] invalidateRestorableState];
    }
    // Close popups.
    [pbHistoryView close];
    [autocompleteView close];
    [commandHistoryPopup close];
    [_directoriesPopupWindowController close];

    [self disableBlur];
    // If a fullscreen window is closing, hide the menu bar unless it's only fullscreen because it's
    // mid-toggle in which case it's really the window that's replacing us that is fullscreen.
    if (_fullScreen && !togglingFullScreen_) {
        [[iTermPresentationController sharedInstance] update];
    }

    // Save frame position for last window
    if ([[[iTermController sharedInstance] terminals] count] == 1) {
        if (_instantReplayWindowController) {
            // We don't want the IR window to survive us, nor be saved in the restorable state.
            [self closeInstantReplayWindow];
        }
    }
    [_windowPositioner saveFrame];
    [_windowPositioner saveWindowPosition];

    // Exit synthetic sessions (filter, instant replay, screenshot mode) before
    // creating the restorable session. Synthetic sessions are non-undoable so
    // they go through hardStop during terminate, but hardStop can't remove the
    // restorable session from _restorableSessions because it's still on the
    // push stack. This leaves a non-revivable session in the committed
    // restorable session, crashing on undo.
    for (PTYTab *tab in [self tabs]) {
        for (PTYSession *session in [tab sessions]) {
            if (session.liveSession) {
                PTYSession *liveSession = session.liveSession;
                [self showLiveSession:liveSession inPlaceOf:session];
                [liveSession.view.findDriver setFilterWithoutSideEffects:@""];
            }
        }
    }

    if ([[self allSessions] count]) {
        // First close any tmux tabs because their closure is not undoable.
        for (PTYTab *tab in [self tabs]) {
            for (PTYSession *session in [tab sessions]) {
                if (session.isTmuxClient) {
                    [session terminate];
                }
            }
        }
    }
    if ([[self allSessions] count]) {
        // Save restorable sessions in controllers and make sessions terminate or prepare to terminate.
        iTermRestorableSession *restorableSession = [[[iTermRestorableSession alloc] init] autorelease];
        restorableSession.sessions = [self allSessions];
        restorableSession.terminalGuid = self.terminalGuid;
        restorableSession.arrangement = [self arrangement];
        restorableSession.group = kiTermRestorableSessionGroupWindow;
        restorableSession.windowTitle = [self.scope windowTitleOverrideFormat];
        [self storeWindowStateInRestorableSession:restorableSession];
        if (restorableSession.arrangement) {
            [[iTermController sharedInstance] pushCurrentRestorableSession:restorableSession];
        }
        for (PTYSession* session in [self allSessions]) {
            [session terminate];
        }
        if (restorableSession.arrangement) {
            [[iTermController sharedInstance] commitAndPopCurrentRestorableSession];
        }
    }

    [[self retain] autorelease];

    // This releases the last reference to self except for autorelease pools.
    [[iTermController sharedInstance] terminalWillClose:self];

    [[NSNotificationCenter defaultCenter] postNotificationName:iTermWindowDidCloseNotification
                                                        object:nil
                                                      userInfo:nil];
    [self didFinishFullScreenTransitionSuccessfully:NO];
    _willClose = YES;
}

- (void)windowWillMiniaturize:(NSNotification *)aNotification {
    RLog(@"windowWillMiniaturize: %@", self);
    [self disableBlur];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermWindowWillMiniaturize"
                                                        object:self
                                                      userInfo:nil];
}

- (void)windowDidBecomeKey:(NSNotification *)aNotification {
    RLog(@"windowDidBecomeKey:%@ window=%@", aNotification, self.window);
    DLog(@"%@", [NSThread callStackSymbols]);

    if ([NSApp isActive]) {
        _hasBeenKeySinceActivation = YES;
    }

    [iTermQuickLookController dismissSharedPanel];
    _shortcutAccessoryViewController.isMain = YES;
    if (!self.isHotKeyWindow) {
        [[iTermHotKeyController sharedInstance] nonHotKeyWindowDidBecomeKey];
    }
    [[iTermHotKeyController sharedInstance] autoHideHotKeyWindowsExcept:[[iTermHotKeyController sharedInstance] siblingWindowControllersOf:self]];
    [[iTermDockBadgeController sharedInstance] resetBellCount];

    [[iTermController sharedInstance] setCurrentTerminal:self];
    iTermApplicationDelegate *itad = [iTermApplication.sharedApplication delegate];
    [itad updateMaximizePaneMenuItem];
    [itad updateUseTransparencyMenuItem];
    if (_fullScreen) {
        if (![self isHotKeyWindow] ||
            [[[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self] rollingIn] ||
            [[self window] alphaValue] > 0) {
            // One of the following is true:
            // - This is a regular (non-hotkey) fullscreen window
            // - It's a fullscreen hotkey window that's getting rolled in (but its alpha is 0)
            // - It's a fullscreen hotkey window that's already visible (e.g., switching back from settings dialog)
            [[iTermPresentationController sharedInstance] update];
        }
    }

    // Note: there was a bug in the old iterm that setting fonts didn't work
    // properly if the font panel was left open in focus-follows-mouse mode.
    // There was code here to close the font panel. I couldn't reproduce the old
    // bug and it was reported as bug 51 in iTerm2 so it was removed. See the
    // svn history for the old impl.

    // update the cursor
    [[self currentSession] refresh];
    [[[self currentSession] textview] requestDelegateRedraw];
    [_contentView setNeedsDisplay:YES];
    [[iTermFindPasteboard sharedInstance] updateObservers:nil internallyGenerated:NO];

    // Start the timers back up
    for (PTYSession* aSession in [self allSessions]) {
        [aSession updateDisplayBecause:@"windowDidBecomeKey"];
        [[aSession view] setBackgroundDimmed:NO];
        [aSession setFocused:aSession == [self currentSession]];
        [aSession.view setNeedsDisplay:YES];
        [aSession useTransparencyDidChange];
    }
    // Some users report that the first responder isn't always set properly. Let's try to fix that.
    // This attempt (4/20/13) is to fix bug 2431.
    if (!self.window.firstResponder.it_preferredFirstResponder) {
        RLog(@"Window's first responder %@ is not preferred so schedule makeCurrentSessionFirstResponder",
              self.window.firstResponder);
        [self performSelector:@selector(makeCurrentSessionFirstResponderIfNoPreferred)
                   withObject:nil
                   afterDelay:0];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:kCurrentSessionDidChange object:nil];
    if (iTermSettingsRouter.editSessionIsLoaded && ![iTermAdvancedSettingsModel pinEditSession]) {
        [self editSession:self.currentSession makeKey:NO];
    }
    [self notifyTmuxOfTabChange];

    if ([iTermAdvancedSettingsModel clearBellIconAggressively]) {
        [self.currentSession setBell:NO];
    }
    [self updateUseMetalInAllTabs];
    [_contentView updateDivisionViewAndWindowNumberLabel];
    [self.currentSession.view.findDriver owningViewDidBecomeFirstResponder];
    [_contentView updateTitleAndBorderViews];
    [[iTermSecureKeyboardEntryController sharedInstance] update];
}

- (void)makeCurrentSessionFirstResponderIfNoPreferred {
    if (!self.window.firstResponder.it_preferredFirstResponder) {
        [self makeCurrentSessionFirstResponder];
    }
}

- (void)makeCurrentSessionFirstResponder {
    [self makeCurrentSessionFirstResponderWithRetry:YES];
}
- (void)makeCurrentSessionFirstResponderWithRetry:(BOOL)canRetry {
    if ([self currentSession]) {
        PtyLog(@"makeCurrentSessionFirstResponder. New first responder will be %@. The current first responder is %@",
               [[self currentSession] textview], [[self window] firstResponder]);
        NSView *view = [NSView castFrom:[[self currentSession] mainResponder]];
        if (view && view.window != self.window) {
            if (!canRetry) {
                return;
            }
            // Browser is added after a delay so we need to retry for it.
            __weak __typeof(self) weakSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf makeCurrentSessionFirstResponderWithRetry:NO];
            });
            return;
        }
        [[self window] makeFirstResponder:[[self currentSession] mainResponder]];
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSessionBecameKey
                                                            object:[self currentSession]
                                                          userInfo:nil];
    } else {
        PtyLog(@"There is no current session to make the first responder");
    }
}

// Forbid FFM from changing key window when the key window is an auto-hiding hotkey window.
- (BOOL)disableFocusFollowsMouse {
    if (!self.isHotKeyWindow) {
        return NO;
    }
    return [[[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self] autoHides];
}

- (BOOL)implementsDisableFocusFollowsMouse {
    return YES;
}

- (CGFloat)growToolbeltBy:(CGFloat)diff {
    CGFloat before = _contentView.toolbeltWidth;
    _contentView.toolbeltWidth = _contentView.toolbeltWidth + diff;
    [_contentView constrainToolbeltWidth];
    [self repositionWidgets];
    return _contentView.toolbeltWidth - before;
}

- (void)toolbeltDidFinishGrowing {
    // Fixes issue 4323. During live dragging it's fine to just resize the
    // visible tab, but when you're done they all must be in sync.
    [self fitTabsToWindow];
}

- (void)canonicalize {
    [self canonicalizeWindowFrame];
}

- (void)canonicalizeWindowFrame {
    PtyLog(@"canonicalizeWindowFrame %@\n%@", self, [NSThread callStackSymbols]);
    if (self.ptyWindow.it_isMovingScreen) {
        _needsCanonicalize = YES;
        RLog(@"Moving screens so don't canonicalize");
        return;
    }
    // It's important that this method respect the current screen if possible because
    // -windowDidChangeScreen calls it.

    NSScreen *screen = [[self window] screen];
    if (!screen) {
        screen = self.screen;
        if (!screen) {
            // Headless
            return;
        }
    }
    switch (self.windowType) {
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_ACCESSORY:
            if ([self updateSessionScrollbars]) {
                PtyLog(@"Fitting tabs to window because scrollbars changed.");
                [self fitTabsToWindow];
            }
            break;

        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR: {
            // Behave like a normal window: preserve the current size and only
            // re-center. Using preserveSize:NO here (as the edge-attached and
            // maximized types do) would snap the window back to the profile
            // grid size on every screen change or miniaturize/restore, losing
            // the user's manual resize (issue 12918). The initial grid size is
            // established by fitWindowToTabs at creation, so we do not need the
            // reset here.
            NSRect desiredWindowFrame = [self canonicalFrameForScreen:screen
                                                          windowFrame:self.window.frame
                                                         preserveSize:YES];
            if (desiredWindowFrame.size.width > 0 && desiredWindowFrame.size.height > 0) {
                [[self window] setFrame:desiredWindowFrame display:YES];
            }
            break;
        }

        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS: {
            NSRect desiredWindowFrame = [self canonicalFrameForScreen:screen];
            if (desiredWindowFrame.size.width > 0 && desiredWindowFrame.size.height > 0) {
                [[self window] setFrame:desiredWindowFrame display:YES];
            }
            break;
        }

        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN: {
            if ([screen frame].size.width > 0) {
                // This is necessary when restoring a traditional fullscreen window while scrollbars are
                // forced on systemwide.
                BOOL changedScrollBars = [self updateSessionScrollbars];
                NSRect originalFrame = self.window.frame;
                PtyLog(@"set window to screen's frame");

                [[self window] setFrame:[self canonicalFrameForScreen:screen] display:YES];

                if (changedScrollBars && NSEqualSizes(self.window.frame.size, originalFrame.size)) {
                    RLog(@"Fitting tabs to window when canonicalizing fullscreen window because of scrollbar change");
                    [self fitTabsToWindow];
                    if (!tmuxOriginatedResizeInProgress_) {
                        // When opening a new tmux tab in a fullscreen window, it'll be initialized
                        // with legacy scrollers (if the system is configured to use them) and then
                        // it needs to update its size when the scrollers are forced to be inline.
                        for (TmuxController *controller in self.uniqueTmuxControllers) {
                            if (controller.variableWindowSize) {
                                NSArray<NSString *> *windows = [self.tabs mapWithBlock:^id(PTYTab *anObject) {
                                    if (!anObject.tmuxTab) {
                                        return nil;
                                    }
                                    if (anObject.tmuxController != controller) {
                                        return nil;
                                    }
                                    return [NSString stringWithInt:anObject.tmuxWindow];
                                }];
                                if (windows.count > 0) {
                                    RLog(@"Calling window did resize because canonicalizing a full screen window, scrollbar style changed, and variable size tmux windows is enabled");
                                    [controller windowDidResize:self];
                                }
                            } else {
                                [controller setClientSize:self.tmuxCompatibleSize];
                            }
                        }
                    }
                }
            }
        }
    }

    [_contentView updateToolbeltFrameForWindow:self.window];
}

- (NSRect)canonicalFrameForScreen:(NSScreen *)screen {
    return [self canonicalFrameForScreen:screen windowFrame:self.window.frame preserveSize:NO];
}

- (NSRect)screenFrame {
    switch (self.windowType) {
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
            return self.window.screen.frame;

        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
            return [self screenFrameForEdgeSpanningWindows:self.window.screen];

        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            return [self visibleFrameForScreen:self.window.screen];
    }
}

// The area edge-attached windows span: their width for top and bottom, their height for left and
// right. Unlike -visibleFrameForScreen:, a floating window over another app's full-screen space
// stays below the hidden menu bar, because macOS pushes a full-height window down there (issue
// 9978). A top-of-screen window still goes all the way up there, because its top edge comes from
// -visibleFrameForScreen: (issue 7044). The difference is deliberate.
// -constrainFrame:toScreen:appKitConstraint: keeps floating windows in an area that contains this
// one, worked out without asking the window server. Change the two together.
- (NSRect)screenFrameForEdgeSpanningWindows:(NSScreen *)screen {
    RLog(@"Begin");
    if ([[[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self] floats]) {
        RLog(@"It floats");
        const BOOL menuBarIsHidden = ![[iTermMenuBarObserver sharedInstance] menuBarVisibleOnScreen:screen];
        RLog(@"menuBarIsHidden=%@", @(menuBarIsHidden));
        if (menuBarIsHidden && ![screen it_hasAnotherAppsFullScreenWindow]) {
            RLog(@"Using screen frame %@", NSStringFromRect(screen.frame));
            // When the menu bar is hidden because it hides automatically, we should go all the way to the top of the screen (issue 7149).
            // But if we are on another app's full-screen space, the system won't allow us to do that (issue 9978).
            return screen.frame;
        }
        RLog(@"Using screen frame excluding menu bar %@", NSStringFromRect(screen.frameExceptMenuBar));
        return screen.frameExceptMenuBar;
    } else {
        RLog(@"non-floating hotkey window uses visible frame ignoring hidden dock %@",
             NSStringFromRect([screen visibleFrameIgnoringHiddenDock]));
        return [screen visibleFrameIgnoringHiddenDock];
    }
}

- (NSRect)visibleFrameForScreen:(NSScreen *)screen {
    if ([[[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self] floats]) {
        RLog(@"visibleFrameForScreen: floating hotkey window gets frameExceptMenuBar");
        const BOOL menuBarIsHidden = ![[iTermMenuBarObserver sharedInstance] menuBarVisibleOnScreen:screen];
        if (menuBarIsHidden) {
            return screen.frame;
        }
        return screen.frameExceptMenuBar;
    }

    if (self.fullScreen) {
        RLog(@"visibleFrameForScreen: fullScreen gets visibleFrame %@", NSStringFromRect(screen.visibleFrame));
        return screen.visibleFrame;
    }

    BOOL otherScreenHasLionFullscreenTerminalWindow = NO;
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        if (term.lionFullScreen && term.window.isOnActiveSpace) {
            if (term.window.screen == screen) {
                // There's a Lion fullscreen window on this display. The window can go at the very
                // top of the screen. If there's a notch, it must be below it. Either way, the
                // usable frame equals that of my window. Note that screen.visibleFrame includes
                // a 5-point margin that the top which is actually not visible! ❤️
                return term.window.frame;
            } else {
                otherScreenHasLionFullscreenTerminalWindow = YES;
            }
        }
    }
    if (otherScreenHasLionFullscreenTerminalWindow) {
        RLog(@"visibleFrameForScreen: otherScreenHasLionFullscreenTerminalWindow gets frameExceptMenuBar");
        return screen.frameExceptMenuBar;
    } else {
        RLog(@"visibleFrameForScreen: !otherScreenHasLionFullscreenTerminalWindow gets visibleFrame %@", NSStringFromRect(screen.visibleFrame));
        return screen.visibleFrame;
    }
}

- (NSRect)canonicalFrameForScreen:(NSScreen *)screen
                      windowFrame:(NSRect)frame
                     preserveSize:(BOOL)preserveSize {
    return [self canonicalFrameForScreen:screen
                             windowFrame:frame
                                  sizing:preserveSize ? iTermFrameCanonicalizerSizingPreserve : iTermFrameCanonicalizerSizingReset];
}

- (NSRect)canonicalFrameForScreen:(NSScreen *)screen
                      windowFrame:(NSRect)frame
                           sizing:(iTermFrameCanonicalizerSizing)sizing {
    PTYSession* session = [self currentSession];
    const iTermPercentage percentage = _percentage;
    const iTermWindowType windowType = self.windowType;
    NSRect screenVisibleFrame = [self visibleFrameForScreen:screen];
    RLog(@"screenVisibleFrame is %@", NSStringFromRect(screenVisibleFrame));
    NSRect screenVisibleFrameIgnoringHiddenDock = [self screenFrameForEdgeSpanningWindows:screen];

    RLog(@"The new screen visible frame is %@", [NSValue valueWithRect:screenVisibleFrame]);

    // NOTE: In bug 1347, we see that for some machines, [screen frame].size.width==0 at some point
    // during sleep/wake from sleep. That is why we check that width is positive before setting the
    // window's frame.
    const NSSize decorationSize = [self windowDecorationSize];

    // Note: During window state restoration, this may be called before the tabs are created from
    // the arrangement, in which case the line height and char width will be 0.
    if (self.tabs.count == 0) {
        RLog(@"Window has no tabs. Returning early.");
        return self.window.frame;
    }
    PtyLog(@"Decoration size is %@", [NSValue valueWithSize:decorationSize]);
    PtyLog(@"Line height is %f, char width is %f", (float) [[session textview] lineHeight], [[session textview] charWidth]);
    if (session.textview.lineHeight == 0 || session.textview.charWidth == 0) {
        RLog(@"Line height or char width is 0. Returning existing frame. session=%@", session);
        return self.window.frame;
    }

    iTermFrameCanonicalizer *canonicalizer =
    [[[iTermFrameCanonicalizer alloc] initWithSizing:sizing
                                             windowType:windowType
                                     screenVisibleFrame:screenVisibleFrame
                   screenVisibleFrameIgnoringHiddenDock:screenVisibleFrameIgnoringHiddenDock
                                           initialFrame:frame
                                               cellSize:NSMakeSize(session.textview.charWidth,
                                                                   session.textview.lineHeight)
                                             percentage:percentage
                                         decorationSize:NSMakeSize(iTermScrollbarWidth(),
                                                                   decorationSize.height)
                                       windowSizeHelper:_windowSizeHelper
                                                 screen:screen
                                                 window:self.window] autorelease];
    return [canonicalizer canonicalized];
}

- (void)screenParametersDidChange {
    PtyLog(@"Screen parameters changed.");
    [self canonicalizeWindowFrame];
    // The anchor display may have just come back, in which case this is where a
    // lock that has been lying in wait since the displays went away gets to act.
    [_locationLockController enforce];
    if (self.window.backingScaleFactor != _backingScaleFactor) {
        _backingScaleFactor = self.window.backingScaleFactor;
        [self.currentTab bounceMetal];
    }
    if ([iTermAdvancedSettingsModel chaseAnchoredScreen]) {
        const int anchoredScreenNumber = [_windowPositioner getAnchoredScreenNumber];
        if (_windowPositioner.isAnchoredToScreen && anchoredScreenNumber >= 0 && anchoredScreenNumber < NSScreen.screens.count) {
            const NSInteger i = [[NSScreen screens] indexOfObject:self.window.screen];
            if (i != anchoredScreenNumber) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self.ptyWindow it_moveToScreen:NSScreen.screens[anchoredScreenNumber]];
                });
            }
        }
    }
}

- (void)windowOcclusionDidChange:(NSNotification *)notification {
    [self updateUseMetalInAllTabs];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    _hasBeenKeySinceActivation = [self.window isKeyWindow];
}

- (void)applicationDidResignActive:(NSNotification *)notification {
    if (self.swipeIdentifier) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSwipeHandlerCancelSwipe
                                                            object:self.swipeIdentifier];
    }
}

- (void)windowDidResignKey:(NSNotification *)aNotification {
    RLog(@"PseudoTerminal windowDidResignKey");
    // Another window may now be under the pointer, with no exit from the bar.
    [self applyTabBarSearchTextChangesHeldBackByPointer];
    [_tabBarOrder applyChangesHeldBackByPointer];
    if (self.swipeIdentifier) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSwipeHandlerCancelSwipe
                                                            object:self.swipeIdentifier];
    }
    if (_openingPopupWindow) {
        RLog(@"Ignoring it because we're opening a popup window now");
        return;
    }

    for (PTYSession *aSession in [self allSessions]) {
        if ([[aSession textview] isFindingCursor]) {
            [[aSession textview] endFindCursor];
        }
        [[aSession textview] removeUnderlineForFocusChange];
        [aSession useTransparencyDidChange];
        [aSession.view setNeedsDisplay:YES];
    }

    if (togglingFullScreen_) {
        PtyLog(@"windowDidResignKey returning because togglingFullScreen.");
        return;
    }

    BOOL shouldAutoHideHotkeyWindow = YES;
    if (self.ptyWindow.it_openingSheet) {
        shouldAutoHideHotkeyWindow = NO;
        RLog(@"windowDidResignKey not auto-hiding hotkey window because a sheet is being opened.");
    }
    if ([iTermApplication sharedApplication].it_characterPanelIsOpen) {
        shouldAutoHideHotkeyWindow = NO;
        RLog(@"windowDidResignKey not auto-hiding hotkey window because the character panel is open.");
    }
    RLog(@"Active app = %@", [[NSWorkspace sharedWorkspace] frontmostApplication].bundleIdentifier);
    if ([[NSWorkspace sharedWorkspace] it_securityAgentIsActive]) {
        shouldAutoHideHotkeyWindow = NO;
        RLog(@"windowDidResignKey not auto-hiding because SecurityAgent is open");
    }
    NSWindow *newKeyWindow = [NSApp keyWindow] ?: [[iTermApplication sharedApplication] it_windowBecomingKey];
    RLog(@"Window %@ resiging key. New key window (or key-window-elect) is %@", self, newKeyWindow);
    if (shouldAutoHideHotkeyWindow) {
        NSArray<NSWindowController *> *siblings = [[iTermHotKeyController sharedInstance] siblingWindowControllersOf:self];
        NSWindowController *newKeyWindowController = [newKeyWindow windowController];
        // No window may be becoming key. -containsObject: is declared nonnull and returns NO
        // for nil.
        if (!newKeyWindowController || ![siblings containsObject:newKeyWindowController]) {
            [[iTermHotKeyController sharedInstance] autoHideHotKeyWindows:siblings];
        }
    }

    [_contentView.tabBarControl setFlashing:NO];
    _contentView.tabBarControl.cmdPressed = NO;

    if ([[pbHistoryView window] isVisible] ||
        [[autocompleteView window] isVisible] ||
        [[commandHistoryPopup window] isVisible] ||
        [[_directoriesPopupWindowController window] isVisible]) {
        return;
    }

    PtyLog(@"%s(%d):-[PseudoTerminal windowDidResignKey:%@]",
          __FILE__, __LINE__, aNotification);

    if (_fullScreen) {
        [_contentView.tabBarControl setFlashing:NO];
        [[iTermPresentationController sharedInstance] update];
    }
    // update the cursor
    [[[self currentSession] textview] refresh];
    [[[self currentSession] textview] requestDelegateRedraw];
    [_contentView setNeedsDisplay:YES];

    // Note that if you have multiple displays you can see a lion fullscreen window when it's
    // not key.
    for (PTYSession* aSession in [self allSessions]) {
        [[aSession view] setBackgroundDimmed:YES];
    }

    for (PTYSession* aSession in [self allSessions]) {
        [aSession setFocused:NO];
    }

    [self updateUseMetalInAllTabs];
    [_contentView updateDivisionViewAndWindowNumberLabel];
    [_contentView updateTitleAndBorderViews];
    [[iTermSecureKeyboardEntryController sharedInstance] update];
}

- (void)windowDidBecomeMain:(NSNotification *)notification {
    _shortcutAccessoryViewController.isMain = YES;
    [_contentView updateDivisionViewAndWindowNumberLabel];
}

- (void)windowDidResignMain:(NSNotification *)aNotification {
    _shortcutAccessoryViewController.isMain = NO;
    PtyLog(@"%s(%d):-[PseudoTerminal windowDidResignMain:%@]",
          __FILE__, __LINE__, aNotification);
    if (![iTermApplication sharedApplication].it_characterPanelIsOpen &&
        ![[NSWorkspace sharedWorkspace] it_securityAgentIsActive]) {
        NSArray<NSWindowController *> *siblings = [[iTermHotKeyController sharedInstance] siblingWindowControllersOf:self];
        NSWindowController *newMainWindowController = [[NSApp mainWindow] windowController];
        // As above, when no window is main.
        if (!newMainWindowController || ![siblings containsObject:newMainWindowController]) {
            [[iTermHotKeyController sharedInstance] autoHideHotKeyWindows:siblings];
        }
    }

    // update the cursor
    [[[self currentSession] textview] refresh];
    [[[self currentSession] textview] requestDelegateRedraw];
    [_contentView updateDivisionViewAndWindowNumberLabel];
}

- (BOOL)isEdgeWindow {
    switch (self.windowType) {
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
            return YES;

        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            return NO;
    }
}

- (BOOL)movesWhenDraggedOntoSelf {
    switch (self.windowType) {
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            return NO;

        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
            return YES;
    }

    return YES;
}

- (BOOL)enableStoplightHotbox {
    if (!iTermWindowTypeIsCompact(self.windowType)) {
        return NO;
    }
    switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
        case PSMTab_BottomTab:
            return YES;
        case PSMTab_TopTab:
            return NO;
        case PSMTab_LeftTab:
            // A visible left tab bar has room for the buttons atop it.
            return !self.tabBarShouldBeVisible;
        case PSMTab_RightTab:
            // The buttons go in the top-left corner, over the session.
            return YES;
    }

    return NO;
}

- (BOOL)rootTerminalViewClickableSessionDecorationIntersectsRect:(NSRect)rect {
    return [self.currentTab.sessions anyWithBlock:^BOOL(PTYSession *session) {
        return [session.view clickableDecorationIntersectsWindowRect:rect];
    }];
}

// The insets plus, on a vertical bar, a band at the top for the search field.
// The root view asks for these whenever it lays out the tab bar, so this is
// also where the field is attached.
- (NSEdgeInsets)tabBarInsets {
    NSEdgeInsets insets = [self tabBarInsetsWithoutSearchBand];
    if (![self tabBarIsVertical]) {
        [self tabBarSearchBecameUnavailable];
        return insets;
    }
    [self attachTabBarSearchField];
    [self tabBarOrderAvailabilityMayHaveChanged];
    insets.top += iTermTabBarSearchController.bandHeight;
    return insets;
}

- (NSEdgeInsets)tabBarInsetsWithoutSearchBand {
    iTermWindowType effectiveWindowType = self.windowType;
    if (exitingLionFullscreen_) {
        effectiveWindowType = self.savedWindowType;
    }
    if (!iTermWindowTypeIsCompact(effectiveWindowType)) {
        if (@available(macOS 26, *)) {
            if ([iTermAdvancedSettingsModel useSequoiaStyleTabs]) {
                // These insets make room around the Tahoe pill. Sequoia-style tabs fill the bar
                // edge to edge, as they do on earlier OS versions. Issue 12498.
                return NSEdgeInsetsZero;
            }
            switch ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle]) {
                case TAB_STYLE_MINIMAL:
                case TAB_STYLE_COMPACT:
                    return NSEdgeInsetsZero;
                    
                case TAB_STYLE_AUTOMATIC:
                case TAB_STYLE_LIGHT:
                case TAB_STYLE_LIGHT_HIGH_CONTRAST:
                case TAB_STYLE_DARK:
                case TAB_STYLE_DARK_HIGH_CONTRAST: {
                    CGFloat topInset = 0;
                    CGFloat bottomInset = 8;
                    const CGFloat leftRightInset = 8;

                    if (self.window.titleVisibility == NSWindowTitleHidden) {
                        switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
                            case PSMTab_TopTab:
                                topInset = 4.5;
                                bottomInset = 3.5;
                                break;
                            case PSMTab_BottomTab:
                                topInset = 3.5;
                                bottomInset = 4.5;
                                break;
                            case PSMTab_LeftTab:
                            case PSMTab_RightTab:
                                break;
                        }
                    }

                    // Apply vertical adjustments for Tahoe style misalignment
                    PSMTabPosition tabPosition = [iTermPreferences intForKey:kPreferenceKeyTabPosition];

                    if (lionFullScreen_ && _contentView.tabBarControlOnLoan) {
                        // In Lion full screen the tab bar accessory sits flush against the
                        // top edge of the screen, with no stoplight row above it as there is
                        // in a windowed titlebar. Left top-aligned (the base insets put the
                        // whole gap at the bottom) the tabs jam against the screen edge.
                        // Center them by splitting the gap between top and bottom rather
                        // than only adding to the top: the cell height is
                        // (bar height - top - bottom), so a one-sided top inset would shrink
                        // the tabs instead of moving them. The Tahoe pill is drawn 1pt
                        // top-heavy inside its cell (see -backgroundRect in
                        // PSMTahoeTabStyle, which insets 2 top / 1 bottom), so bias the split
                        // 0.5pt toward the bottom so the tab looks vertically centered.
                        const CGFloat gap = topInset + bottomInset;
                        topInset = gap / 2.0 - 0.5;
                        bottomInset = gap / 2.0 + 0.5;
                    }
                    if (lionFullScreen_ && tabPosition == PSMTab_BottomTab) {
                        topInset += 4;
                        bottomInset -= 4;
                    }
                    else if (_fullScreen && (tabPosition == PSMTab_TopTab || tabPosition == PSMTab_BottomTab)) {
                        if (tabPosition == PSMTab_TopTab) {
                            topInset += 4;
                        } else {
                            // Bottom tabs: increase bottom inset, decrease top inset
                            bottomInset -= 4;
                            topInset += 4;
                        }
                    }
                    // Case 3: Outside fullscreen + tabbar on bottom → move down by 3 points
                    else if (!lionFullScreen_ && !_fullScreen && tabPosition == PSMTab_BottomTab) {
                        bottomInset -= 3.5;
                        topInset += 3.5;
                    }

                    return NSEdgeInsetsMake(topInset, leftRightInset, bottomInset, leftRightInset);
                }
            }
        }
        return NSEdgeInsetsZero;
    }
    if (!exitingLionFullscreen_) {
        if (self.anyFullScreen || togglingLionFullScreen_) {
            return NSEdgeInsetsZero;
        }
    }
    return [self tabBarInsetsForCompactWindow];
}

- (NSEdgeInsets)tabBarInsetsForCompactWindow {
    switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
        case PSMTab_TopTab: {
            const CGFloat extraSpace = MAX(0, [iTermAdvancedSettingsModel extraSpaceBeforeCompactTopTabBar]);
            // Both branches of this used to be spelled out here and again in the
            // root view, so the space reserved for the window name and the point
            // it was drawn at could disagree. One expression owns it now.
            const CGFloat leftInset = ([_contentView widthOfDecorationsBeforeWindowNameBesideTabs] +
                                       [_contentView windowNameBesideTabsWidthIncludingMargin] +
                                       extraSpace);
            return NSEdgeInsetsMake(0, leftInset, 0, 0);
        }
        case PSMTab_LeftTab:
        case PSMTab_RightTab:
            return NSEdgeInsetsMake([_contentView topInsetForCompactVerticalTabBar], 0, 0, 0);

        case PSMTab_BottomTab:
            return NSEdgeInsetsZero;
    }
    assert(false);
    return NSEdgeInsetsZero;
}

- (BOOL)tabBarAlwaysVisible {
    return ![iTermPreferences boolForKey:kPreferenceKeyHideTabBar];
}

- (BOOL)anyFullScreen {
    return _fullScreen || lionFullScreen_;
}

- (BOOL)windowTypeSupportsSizeLock {
    switch (self.windowType) {
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
            return YES;

        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
            return NO;
    }
    return NO;
}

- (BOOL)lionFullScreen {
    return lionFullScreen_;
}

- (BOOL)terminalWindowIsEnteringLionFullScreen {
    return togglingLionFullScreen_;
}

- (void)ptyWindowMakeCurrentSessionFirstResponder {
    [self.window makeFirstResponder:self.currentSession.mainResponder];
}

- (BOOL)toggleFullScreenShouldUseLionFullScreen {
    if ([self lionFullScreen]) {
        return YES;
    }

    if (self.windowType == WINDOW_TYPE_TRADITIONAL_FULL_SCREEN ||
        self.windowType == WINDOW_TYPE_ACCESSORY) {
        return NO;
    }
    if (self.isHotKeyWindow) {
        // NSWindowCollectionBehaviorFullScreenAuxiliary window can't enter Lion fullscreen mode properly
        return NO;
    }
    if (![iTermPreferences boolForKey:kPreferenceKeyLionStyleFullscreen]) {
        return NO;
    }
    return YES;
}

- (NSSize)windowWillResize:(NSWindow *)sender toSize:(NSSize)proposedFrameSize {
    RLog(@"windowWillResize: self=%@, proposedFrameSize=%@ screen=%@",
           self, NSStringFromSize(proposedFrameSize), self.window.screen.it_description);
    DLog(@"%@", [NSThread callStackSymbols]);
    if (self.swipeIdentifier) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSwipeHandlerCancelSwipe
                                                            object:self.swipeIdentifier];
    }
    if (self.togglingLionFullScreen || self.lionFullScreen || self.window.screen == nil) {
        RLog(@"Accepting proposal");
        return proposedFrameSize;
    }
    if (self.ptyWindow.it_isMovingScreen) {
        RLog(@"Accepting proposal (2)");
        return proposedFrameSize;
    }
    if (self.ptyWindow.it_resizingForTiling) {
        RLog(@"Accepting proposal (resizing for tiling)");
        return proposedFrameSize;
    }
    if (self.windowType == WINDOW_TYPE_MAXIMIZED || self.windowType == WINDOW_TYPE_COMPACT_MAXIMIZED) {
        RLog( @"Blocking resize" );
        self.timeOfLastResize = [NSDate timeIntervalSinceReferenceDate];
        return self.window.screen.visibleFrameIgnoringHiddenDock.size;
    }
    if (_sizeLocked && self.windowTypeSupportsSizeLock) {
        RLog(@"Blocking resize because size is locked");
        self.timeOfLastResize = [NSDate timeIntervalSinceReferenceDate];
        return self.window.frame.size;
    }
     NSSize originalProposal = proposedFrameSize;
    // Find the session for the current pane of the current tab.
    PTYTab* tab = [self currentTab];
    if (!tab) {
        return proposedFrameSize;
    }
    PTYSession* session = [tab activeSession];
    if ([tab sessionIsFloating:session]) {
        // The window is sized for the tiled layout, so snap to a tiled pane's cells, not a float's.
        // A tmux tab may have no tiled pane, so fall back to the float.
        session = [tab mostRecentlyActiveTiledSession] ?: session;
    }

    // Get the width and height of characters in this session.
    float charWidth = [[session textview] charWidth];
    float charHeight = [[session textview] lineHeight];

    // Decide when to snap.  (We snap unless control, and only control, is held down.)
    const NSUInteger theMask =
        (NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand | NSEventModifierFlagShift);
    BOOL modifierDown =
        (([[iTermApplication sharedApplication] it_modifierFlags] & theMask) == NSEventModifierFlagControl);
    BOOL snapWidth = !modifierDown;
    BOOL snapHeight = !modifierDown;
    if (sender != [self window]) {
      snapWidth = snapHeight = NO;
    }

    // If resizing a percentage-width/height X-of-screen window in a direction perpendicular to the screen
    // edge it's attached to, turn off snapping in the direction parallel to the edge.
    if (self.windowType == WINDOW_TYPE_RIGHT_PERCENTAGE || self.windowType == WINDOW_TYPE_LEFT_PERCENTAGE) {
        self.timeOfLastResize = [NSDate timeIntervalSinceReferenceDate];
        if (proposedFrameSize.height == self.window.frame.size.height) {
            snapHeight = NO;
        }
    }
    if (self.windowType == WINDOW_TYPE_TOP_PERCENTAGE || self.windowType == WINDOW_TYPE_BOTTOM_PERCENTAGE) {
        self.timeOfLastResize = [NSDate timeIntervalSinceReferenceDate];
        if (proposedFrameSize.width == self.window.frame.size.width) {
            snapWidth = NO;
        }
    }
    // Snapping lands the user's drag on whole cells. Any other resize, such as AppKit trimming a
    // frame we fitted to the tab to the screen, keeps its size: a window with split panes or one
    // sized as a percentage of the screen is no multiple of the active pane's cells.
    if (!liveResize_) {
        snapWidth = snapHeight = NO;
    }

    // There's an advanced preference to turn off snapping globally.
    if ([iTermAdvancedSettingsModel disableWindowSizeSnap]) {
        snapWidth = snapHeight = NO;
    }

    // Let accessibility resize windows as it pleases.
    if (self.ptyWindow.it_accessibilityResizing) {
        snapWidth = snapHeight = NO;
    }

    // Compute proposed tab size (window minus decorations).
    NSSize decorationSize = [self windowDecorationSize];
    NSSize internalDecorationSize = self.currentSession.view.internalDecorationSize;
    NSSize tabSize = NSMakeSize(proposedFrameSize.width - decorationSize.width - internalDecorationSize.width,
                                proposedFrameSize.height - decorationSize.height - internalDecorationSize.height);

    // Snap proposed tab size to grid.  The snapping uses a grid spaced to
    // match the current pane's character size and aligned so margins are
    // correct if all we have is a single pane.
    BOOL hasScrollbar = [self scrollbarShouldBeVisible];
    NSSize contentSize =
        [PTYScrollView contentSizeForFrameSize:tabSize
                       horizontalScrollerClass:nil
                         verticalScrollerClass:(hasScrollbar ? [PTYScroller class] : nil)
                                    borderType:NSNoBorder
                                   controlSize:NSControlSizeRegular
                                 scrollerStyle:[self scrollerStyle]
                                    rightExtra:self.currentSession.desiredRightExtra];

    const int hmargins = [iTermPreferences sideMargins] * 2;
    const int vmargins = [iTermPreferences topBottomMargins] * 2;
    int screenWidth = (contentSize.width - hmargins) / charWidth;
    int screenHeight = (contentSize.height - vmargins) / charHeight;

    if (snapWidth) {
      contentSize.width = screenWidth * charWidth + hmargins;
    }
    if (snapHeight) {
      contentSize.height = screenHeight * charHeight + vmargins;
    }
    tabSize =
        [PTYScrollView frameSizeForContentSize:contentSize
                       horizontalScrollerClass:nil
                         verticalScrollerClass:hasScrollbar ? [PTYScroller class] : nil
                                    borderType:NSNoBorder
                                   controlSize:NSControlSizeRegular
                                 scrollerStyle:[self scrollerStyle]
                                    rightExtra:self.currentSession.desiredRightExtra];
    // Respect minimum tab sizes.
    for (NSTabViewItem* tabViewItem in [_contentView.tabView tabViewItems]) {
        PTYTab* theTab = [tabViewItem identifier];
        NSSize minTabSize = [theTab minSize];
        tabSize.width = MAX(tabSize.width, minTabSize.width);
        tabSize.height = MAX(tabSize.height, minTabSize.height);
    }

    // Compute new window size from tab size.
    proposedFrameSize.width = tabSize.width + decorationSize.width + internalDecorationSize.width;
    proposedFrameSize.height = tabSize.height + decorationSize.height + internalDecorationSize.height;

    // If snapping, reject the new size if the mouse has not moved at least
    // half the current grid size in a given direction.  This is really
    // important to the feel of the snapping, especially when the window is
    // not aligned to the grid (e.g. after switching to a tab with a
    // different font size).
    NSSize senderSize = [sender frame].size;
    if (snapWidth) {
      CGFloat deltaX = floor(fabs(senderSize.width - proposedFrameSize.width));
      if (deltaX < floor(charWidth / 2)) {
        proposedFrameSize.width = senderSize.width;
      }
    }
    if (snapHeight) {
      int deltaY = floor(fabs(senderSize.height - proposedFrameSize.height));
      if (deltaY < floor(charHeight / 2)) {
        proposedFrameSize.height = senderSize.height;
      }
    }

    // If the original proposal was to fill the screen then allow it
    NSRect screenFrame = self.window.screen.visibleFrame;
    RLog(@"screenFrame=%@ accepted=%@ originalProposal=%@ charSize=%@",
          NSStringFromSize(screenFrame.size),
          NSStringFromSize(proposedFrameSize),
          NSStringFromSize(originalProposal),
          NSStringFromSize(NSMakeSize(charWidth, charHeight)));
    if (snapWidth &&
        proposedFrameSize.width + charWidth > screenFrame.size.width &&
        proposedFrameSize.width < screenFrame.size.width) {
        CGFloat snappedMargin = screenFrame.size.width - proposedFrameSize.width;
        CGFloat desiredMargin = screenFrame.size.width - originalProposal.width;
        if (desiredMargin <= ceil(snappedMargin / 2.0)) {
            proposedFrameSize.width = screenFrame.size.width;
        }
    }
    if (snapHeight &&
        proposedFrameSize.height + charHeight > screenFrame.size.height &&
        proposedFrameSize.height < screenFrame.size.height) {
        CGFloat snappedMargin = screenFrame.size.height - proposedFrameSize.height;
        CGFloat desiredMargin = screenFrame.size.height - originalProposal.height;
        if (desiredMargin <= ceil(snappedMargin / 2.0)) {
            proposedFrameSize.height = screenFrame.size.height;
        }
    }

    PtyLog(@"Accepted size: %fx%f", proposedFrameSize.width, proposedFrameSize.height);

    return proposedFrameSize;
}

- (void)invalidateRestorableState {
    [[self window] invalidateRestorableState];
    _restorableStateInvalid = YES;
}

- (BOOL)getAndResetRestorableState {
    const BOOL result = _restorableStateInvalid;
    _restorableStateInvalid = NO;
    return result;
}

- (NSArray *)uniqueTmuxControllers
{
    NSMutableSet *controllers = [NSMutableSet set];
    for (PTYTab *tab in [self tabs]) {
        BOOL hasClient = NO;
        for (PTYSession *aSession in [tab sessions]) {
            if ([aSession isTmuxClient]) {
                hasClient = YES;
                break;
            }
        }
        if (hasClient) {
            TmuxController *c = [tab tmuxController];
            if (c) {
                [controllers addObject:c];
            }
        }
    }
    return [controllers allObjects];
}

- (void)tmuxTabLayoutDidChange:(BOOL)nontrivialChange
                           tab:(PTYTab *)tab
            variableWindowSize:(BOOL)variableWindowSize {
    DLog(@"%@", [NSThread callStackSymbols]);
    if (liveResize_) {
        RLog(@"During live resize");
        if (nontrivialChange) {
            postponedTmuxTabLayoutChange_ = variableWindowSize ? iTermPostponeTmuxTabLayoutChangeStateVariableSizeWindow : iTermPostponeTmuxTabLayoutChangeStateFixedSizeWindow;
        }
        return;
    }
    RLog(@"Check if any tmux controller has outstanding window resizes.");
    for (TmuxController *controller in [self uniqueTmuxControllers]) {
        if ([controller hasOutstandingWindowResize]) {
            RLog(@"Yes - %@ does", controller);
            return;
        }
    }
    RLog(@"No - proceeding");
    if (variableWindowSize) {
        if (![iTermAdvancedSettingsModel disableTmuxWindowResizing]) {
            RLog(@"Variable window size and tmux window resizing is not disabled. Fit window to tab.");
            if (tab) {
                [self fitWindowToTab:tab];
            } else {
                [self fitWindowToTabs];
            }
        }
    } else {
        RLog(@"tmuxTabLayoutDidChange. Fit window to tabs");
        [self beginTmuxOriginatedResize];
        // Make the window the right size for the tmux tabs. This prevents the
        // non-tmux tabs from causing a window resize, which could get us into
        // a resize loop. See issue 10249.
        [self fitWindowToTabsExcludingTmuxTabs:NO
                              preservingHeight:NO
                              sizeOfLargestTab:[self sizeOfLargestTabWithExclusion:PseudoTerminalTabSizeExclusionRegular]];
        // Ensure the non-tmux tabs fit ok.
        [self fitNonTmuxTabsToWindow];
        [self endTmuxOriginatedResize];
    }
}

- (NSString *)tmuxPerWindowSetting {
    NSMutableDictionary<NSString *, id> *settings = [NSMutableDictionary dictionary];
    if (_contentView.shouldShowToolbelt != [iTermProfilePreferences boolForKey:KEY_OPEN_TOOLBELT inProfile:self.currentSession.profile]) {
        settings[@"toolbelt"] = @(_contentView.shouldShowToolbelt);
    }
    if (![self anyFullScreen]) {
        settings[@"size"] = NSStringFromSize(self.window.frame.size);
    } else {
        settings[@"size"] = @"fs";
    }

    if (settings.count == 0) {
        return nil;
    }

    return [[settings.allKeys mapWithBlock:^id _Nullable(NSString * _Nonnull key) {
        return [NSString stringWithFormat:@"%@=%@", key, settings[key]];
    }] componentsJoinedByString:@"&"];
}

- (void)setTmuxPerWindowSetting:(NSString *)setting 
                 tmuxController:(TmuxController *)tmuxController {
    RLog(@"SET per-window settings %@ for %@", setting, self.terminalGuid);
    NSArray<NSString *> *parts = [setting componentsSeparatedByString:@"&"];
    for (NSString *part in parts) {
        iTermTuple<NSString *, NSString *> *kvp = [part it_stringBySplittingOnFirstSubstring:@"="];
        if (!kvp) {
            continue;
        }
        if ([kvp.firstObject isEqualToString:@"toolbelt"]) {
            const BOOL shouldShow = [kvp.secondObject boolValue];
            if (shouldShow != [self shouldShowToolbelt]) {
                RLog(@"TOGGLE toolbelt");
                [self toggleToolbeltVisibilityWithSideEffects:NO];
            }
        } else if ([iTermAdvancedSettingsModel rememberTmuxWindowSizes] &&
                   tmuxController.variableWindowSize &&
                   [kvp.firstObject isEqualToString:@"size"]) {
            if ([kvp.secondObject isEqualToString:@"fs"] && ![self anyFullScreen]) {
                [self toggleFullScreenMode:nil];
            } else {
                const NSSize size = NSSizeFromString(kvp.secondObject);
                if (size.width > 0 && size.height > 0) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        NSRect frame = self.window.frame;
                        frame.size = size;
                        RLog(@"Recorded size for %@ is %@. Will set frame to %@",
                             self, kvp.secondObject, NSStringFromRect(frame));

                        [self.window setFrame:frame display:YES];
                    });
                }
            }
        }
    }
}

- (void)saveTmuxWindowOrigins
{
    for (TmuxController *tc in [self uniqueTmuxControllers]) {
        [tc saveWindowOrigins];
    }
}

- (void)windowDidChangeScreen:(NSNotification *)notification {
    // See comments on -forceFrame:
    RLog(@"windowDidChangeScreen frame=%@ forceFrame=%@ time left in forceFrameUntil=%@ screenConfig=%@",
         NSStringFromRect(self.window.frame),
         NSStringFromRect(_forceFrame),
         @([NSDate it_timeSinceBoot] - _forceFrameUntil),
         _screenConfigurationAtTimeOfForceFrame);
    DLog(@"%@",
         [NSThread callStackSymbols]);
    if (!NSEqualRects(self.window.frame, _forceFrame) &&
        !NSEqualRects(NSZeroRect, _forceFrame) &&
        [NSDate it_timeSinceBoot] < _forceFrameUntil &&
        [[self screenConfiguration] isEqual:_screenConfigurationAtTimeOfForceFrame]) {
        RLog(@"Schedule a set frame");
        NSRect rect = _forceFrame;
        RLog(@"Setting frame due to force-frame to %@", NSStringFromRect(rect));
        [self.window setFrame:rect display:YES animate:NO];
        RLog(@"Returning early");
        return;
    } else {
        RLog(@"Allowing screen change to go on");
    }
    BOOL canonicalize = ![self miniaturizedWindowShouldPreserveFrameUntilDeminiaturized];
    // This gets called when any part of the window enters or exits the screen and
    // appears to be spuriously called for nonnative fullscreen windows.
    RLog(@"windowDidChangeScreen called. This is known to happen when the screen didn't really change! screen=%@",
         self.window.screen);
    if (canonicalize && !_inWindowDidChangeScreen) {
        // Nicolas reported a bug where canonicalizeWindowFrame moved the window causing this to
        // be called reentrantly, and eventually the stack overflowed. If we insist the window should
        // be on screen A and the OS insists it should be on screen B, we'll never agree, so just
        // try once.
        _inWindowDidChangeScreen = YES;
        [self canonicalizeWindowFrame];
        _inWindowDidChangeScreen = NO;
    } else {
        RLog(@"** Re-entrant call to windowDidChangeScreen:! Not canonicalizing. **");
    }
    for (PTYSession *session in self.allSessions) {
        [session updateMetalDriver];
        [session.textview requestDelegateRedraw];
        [session didChangeScreen:self.window.backingScaleFactor];
    }
    const NSSize screenSize = self.window.screen.frame.size;
    const CGFloat scaleFactor = self.window.screen.backingScaleFactor;
    if (!NSEqualSizes(screenSize, _previousScreenSize) ||
        scaleFactor != _previousScreenScaleFactor) {
        RLog(@"Screen changed size %@->%@ scale %@->%@ so bounce metal",
             NSStringFromSize(_previousScreenSize),
             NSStringFromSize(screenSize),
             @(_previousScreenScaleFactor),
             @(scaleFactor));
        _previousScreenSize = screenSize;
        _previousScreenScaleFactor = scaleFactor;
        // Fixes gray screen after resolution change (issue 9515). But do it only if the resolution
        // changes because some poor souls have constant screen invalidations (issue 9685).
        for (PTYTab *tab in self.tabs) {
            [tab bounceMetal];
        }
    }
    [self.contentView enumerateHierarchy:^(NSView *view) {
        if ([view respondsToSelector:@selector(enclosingWindowDidMoveToScreen:)]) {
            [(id<iTermViewScreenNotificationHandling>)view enclosingWindowDidMoveToScreen:self.window.screen];
        }
    }];
    RLog(@"Returning from windowDidChangeScreen:.");
}

- (NSArray *)screenConfiguration {
    return [[NSScreen screens] mapWithBlock:^id(NSScreen *screen) {
        return @{ @"frame": NSStringFromRect(screen.frame),
                  @"visibleFrame": NSStringFromRect(screen.visibleFrame) };
    }];
}

- (void)windowWillMove:(NSNotification *)notification {
    // Called when the user starts dragging the window or double clicks the title
    // bar. Measured to be posted for -[NSWindow performWindowDragWithEvent:] drags
    // too, which is how compact and no-title-bar windows move, so this is the one
    // signal that a user drag has begun.
    RLog(@"Looks like the user started dragging the window.");
    [self userDragOfWindowMayBeBeginning];
}

- (void)userDragOfWindowMayBeBeginning {
    [self clearForceFrame];
    _windowIsMoving = YES;
    _screenBeforeMoving = [[NSScreen screens] indexOfObject:self.window.screen];
}

- (void)windowDidMove:(NSNotification *)notification {
    RLog(@"%@: Window %@ moved", self, self.window);
    DLog(@"Called from %@", [NSThread callStackSymbols]);
    if (_inWindowDidMove) {
        RLog(@"WARNING! Reentrant call to windowDidMove. Return early.");
        return;
    }
    _inWindowDidMove = YES;
    if (self.windowType == WINDOW_TYPE_MAXIMIZED || self.windowType == WINDOW_TYPE_COMPACT_MAXIMIZED) {
        [self canonicalizeWindowFrame];
    }
    [self saveTmuxWindowOrigins];
    // Beware: this almost never fires, and that is a deliberate trade rather than a
    // bug waiting to be fixed.
    //
    // _windowIsMoving is cleared at the bottom of this method, so it is only set
    // during the *first* -windowDidMove: of a drag, roughly 100ms after
    // -windowWillMove:. A drag that begins in the middle of a display reaches the
    // next one hundreds of move events later, long after the flag is gone, so the
    // anchor usually survives exactly the drag this was written to release. It
    // does work when the window starts near a boundary, because then the first few
    // pixels of movement already change which screen owns the window, which is
    // also how it gets tested by hand and why it looks like it works.
    //
    // It cannot be repaired by clearing the flag somewhere else. Nothing reports
    // that a drag ended: the window server performs the drag, so the app never
    // sees the mouse up, and the only usable signal is polling
    // +[NSEvent pressedMouseButtons] from inside some notification we happen to
    // receive. After the last move of a drag no more arrive, so a lazily cleared
    // flag stays set until an unrelated move turns up, measured at 27 to 38
    // seconds of ordinary use. That would trade a missed crossing for a spurious
    // anchor clear any time a programmatic move lands while a button happens to be
    // down, and throwing away an anchor the user configured destroys state, while
    // missing a crossing only leaves the previous behavior in place.
    if (_windowIsMoving && _windowPositioner.isAnchoredToScreen) {
        NSInteger screenIndex = [[NSScreen screens] indexOfObject:self.window.screen];
        if (screenIndex != _screenBeforeMoving) {
            RLog(@"User appears to have dragged the window from screen %@ to screen %@. Removing screen anchor.", @(_screenBeforeMoving), @(screenIndex));
            [_windowPositioner clearScreenAnchor];
        }
    }
    // -windowWillMove: is sent for a drag but not for a programmatic move, so it
    // is how we tell the user apart from an accessibility client.
    //
    // The mouse button is checked too because _windowIsMoving can be stale:
    // nothing is posted when a drag ends without moving the window, such as a
    // title bar click that doesn't move it, so the clear at the bottom of this
    // method never runs and the flag survives into some later programmatic move.
    // A live drag always has the left button down. Releasing a location lock
    // throws away something the user asked for, so it takes both signals.
    const BOOL userIsDraggingWindow = (_windowIsMoving &&
                                       ([NSEvent pressedMouseButtons] & 1) != 0);
    [_locationLockController windowDidMoveUserIsDragging:userIsDraggingWindow];
    // Keeps _windowIsMoving honest, at the cost of the anchor check above. Read
    // the comment there before moving or deleting this.
    _windowIsMoving = NO;
    [self updateVariables];
    _inWindowDidMove = NO;
}

- (void)windowDidResize:(NSNotification *)aNotification {
    PtyLog(@"windowDidResize to: %fx%f self=%@", [[self window] frame].size.width, [[self window] frame].size.height, self);
    PtyLog(@"%@", [NSThread callStackSymbols]);
    if (self.swipeIdentifier) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSwipeHandlerCancelSwipe
                                                            object:self.swipeIdentifier];
    }
    lastResizeTime_ = [[NSDate date] timeIntervalSince1970];
    [_locationLockController windowDidResize];
    if (zooming_) {
        RLog(@"zooming so pretend nothing happened for better performance");
        // Pretend nothing happened to avoid slowing down zooming.
        _resizeIgnoredWhileZooming = YES;
        return;
    }
    _resizeIgnoredWhileZooming = NO;

    _windowDidResize = YES;

    [SessionView windowDidResize];
    if (togglingFullScreen_) {
        PtyLog(@"windowDidResize returning because togglingFullScreen.");
        return;
    }

    // Adjust the size of all the sessions.
    PtyLog(@"windowDidResize - call repositionWidgets");
    [self repositionWidgets];

    [self notifyTmuxOfWindowResize];
    // windowDidMove does not get called if the origin changes because of a resize.
    [self saveTmuxWindowOrigins];

    for (PTYTab *aTab in [self tabs]) {
        if ([aTab isTmuxTab]) {
            [aTab updateFlexibleViewColors];
        }
    }

    self.timeOfLastResize = [NSDate timeIntervalSinceReferenceDate];
    [self setWindowTitle];
    [self fitTabsToWindow];

    // Post a notification
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermWindowDidResize"
                                                        object:self
                                                      userInfo:nil];
    [self invalidateRestorableState];

    // If the toolbelt changed size by autoresizing, keep things in sync. When it
    // is docked below the left tab bar its width is the tab bar's, not its own.
    if ([_contentView rightToolbeltIsVisible]) {
        _contentView.toolbeltWidth = [_contentView toolbeltWidthAtRightEdge];
    }
    [_contentView updateToolbeltProportionsIfNeeded];
    [self updateVariables];
    [_contentView windowDidResize];
}

- (void)clearTransientTitle {
    self.timeOfLastResize = 0;
}

- (BOOL)isShowingTransientTitle {
    const NSTimeInterval timeSinceLastResize =
        [NSDate timeIntervalSinceReferenceDate] - self.timeOfLastResize;
    static const NSTimeInterval kTimeToPreserveTemporaryTitle = 0.7;
    return timeSinceLastResize < kTimeToPreserveTemporaryTitle && [self age] > 1;
}

- (NSTimeInterval)age {
    return [NSDate it_timeSinceBoot] - _creationTime;
}

// This takes care of updating the metal state
- (void)updateUseTransparency {
    iTermApplicationDelegate *itad = [iTermApplication.sharedApplication delegate];
    [itad updateUseTransparencyMenuItem];
    for (PTYSession* aSession in [self allSessions]) {
        [aSession useTransparencyDidChange];
        [[aSession view] setNeedsDisplay:YES];
        [[aSession textview] requestDelegateRedraw];
    }
    [self haveTransparentPaneDidChange];
}

- (void)haveTransparentPaneDidChange {
    [[self currentTab] recheckBlur];
    [self updateTabColors];  // Updates the window's background color as a side-effect
    [self updateForTransparency:self.ptyWindow];
    [_contentView invalidateAutomaticTabBarBackingHiding];
    [_contentView setCurrentSessionAlpha:self.currentSession.textview.transparencyAlpha];
}

- (IBAction)toggleUseTransparency:(id)sender
{
    useTransparency_ = !useTransparency_;
    [self updateUseTransparency];
    [_contentView setNeedsDisplay:YES];
    for (PTYSession *session in self.currentTab.sessions) {
        [session setNeedsDisplay:YES];
    }
    restoreUseTransparency_ = NO;
}

- (BOOL)useTransparency
{
    if ([self lionFullScreen]) {
        return NO;
    }
    return useTransparency_;
}

// Returns YES if a change was made.
- (BOOL)updateSessionScrollbars {
    BOOL changed = NO;
    BOOL hasScrollbar = [self scrollbarShouldBeVisible];
    NSScrollerStyle style = [self scrollerStyle];
    for (PTYSession *aSession in [self allSessions]) {
        if ([aSession setScrollBarVisible:hasScrollbar style:style]) {
            changed = YES;
        }
    }

    return changed;
}

// This is a hack to fix the problem of exiting a fullscreen window that was never not-fullscreen.
// We need to have some size to go to. This method computes the size based on the current session's
// profile's rows and columns setting plus the window decoration size. It's sort of arbitrary
// because split panes will have to share that space, but there's no perfect solution to this issue.
- (NSSize)preferredWindowFrameToPerfectlyFitCurrentSessionInInitialConfiguration {
    PTYSession *session = [self currentSession];
    PTYTextView *textView = session.textview;
    const NSSize cellSize = NSMakeSize(textView.charWidth, textView.lineHeight);
    const NSSize decorationSize = [self windowDecorationSize];
    return [_windowSizeHelper preferredSizeForCellSize:cellSize
                                        decorationSize:decorationSize
                                               profile:session.profile
                                            screenSize:[self screenFrameForEdgeSpanningWindows:self.window.screen].size];
}

- (void)addShortcutAccessorViewControllerToTitleBarIfNeeded {
    RLog(@"addShortcutAccessorViewControllerToTitleBarIfNeeded");
    if (!_shortcutAccessoryViewController) {
        RLog(@"Don't already have a shortcut accessory view controller");
        return;
    }
    if ((self.window.styleMask & NSWindowStyleMaskTitled) == 0) {
        RLog(@"Style mask does not include titled");
        return;
    }
    if (self.shouldHaveShortcutAccessory &&
        [_titlebarAccessoryNanny.viewControllers containsObject:_shortcutAccessoryViewController]) {
        RLog(@"Have one and should have one");
        return;
    }
    if ([self shouldHaveShortcutAccessory]) {
        RLog(@"Need to add one");
        // Explicitly load the view before adding. Otherwise, for some reason, on WINDOW_TYPE_MAXIMIZED windows,
        // the NSWindow miscalculates the size, and ends up resizing the iTermRootTerminalView incorrectly.
        [_shortcutAccessoryViewController view];

        [_titlebarAccessoryNanny add:_shortcutAccessoryViewController];
        [self updateWindowNumberVisibility:nil];
    }
}

- (BOOL)shouldHaveShortcutAccessory {
    RLog(@"windowType=%@", @(self.windowType));

    switch (iTermThemedWindowType(self.windowType)) {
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
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            return NO;

        case WINDOW_TYPE_LION_FULL_SCREEN:
            return YES;

        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_NORMAL:
            return YES;
    }
}

- (void)toggleTraditionalFullScreenMode {
    [self toggleTraditionalFullScreenModeImpl];
}

- (BOOL)togglingLionFullScreen {
    return [self togglingLionFullScreenImpl];
}

- (BOOL)fullScreen {
    return [self fullScreenImpl];
}

- (iTermWindowType)windowType {
    return [self windowTypeImpl];
}

- (IBAction)setWindowStyle:(id)sender {
    NSMenuItem *menuItem = [NSMenuItem castFrom:sender];
    if (!menuItem) {
        RLog(@"Bogus sender: %@", sender);
        return;
    }
    // Setting the percentage to 100% x (invalid) is not ideal but I don't want to make the UI more
    // cumbersome by prompting.
    iTermPercentage oldPercentage = _percentage;
    _percentage.width = -1;
    _percentage.height = -1;
    BOOL force = NO;

    switch ((iTermWindowType)menuItem.tag) {
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
            force = (oldPercentage.width != 100);
            _percentage.width = 100;
            break;
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
            force = (oldPercentage.height != 100);
            _percentage.height = 100;
            break;
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            break;
    }

    const BOOL didChange = [self changeToWindowType:(iTermWindowType)menuItem.tag];
    if (!didChange && force) {
        // Ensure changing to a full-width/full-height frame does a resize.
        [self canonicalizeWindowFrame];
    }
    [[self currentTab] recheckBlur];
}

- (IBAction)toggleFullScreenMode:(id)sender {
    [self toggleFullScreenModeImpl:sender];
}

- (void)toggleFullScreenMode:(id)sender
                  completion:(void (^)(BOOL))completion {
    [self toggleFullScreenModeImpl:sender completion:completion];
}

- (void)delayedEnterFullscreen {
    [self delayedEnterFullscreenImpl];
}

- (void)updateWindowMenu {
    if ([iTermAdvancedSettingsModel includeShortcutInWindowsMenu]) {
        DLog(@"Include shortcut");
        [NSApp changeWindowsItem:self.window title:[self titleForWindowMenu] filename:NO];
        return;
    }

    if (!self.fullScreen) {
        RLog(@"No - not fullscreen %@", self);
        return;
    }
    switch ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle]) {
        case TAB_STYLE_MINIMAL:
        case TAB_STYLE_COMPACT:
            break;

        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
            RLog(@"No - not minimal/compact %@", self);
            return;
    }
    RLog(@"Yes - changeWindowsItem %@", self);
    [NSApp changeWindowsItem:self.window title:self.window.title filename:NO];
}

- (void)updateForTransparency:(NSWindow<PTYWindow> *)window {
    BOOL shouldEnableShadow = NO;
    switch (self.windowType) {
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            if (!exitingLionFullscreen_) {
                window.hasShadow = NO;
            }
            return;

        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
            shouldEnableShadow = YES;
            break;
    }
    if ([self anyPaneIsTransparent] != _anyPaneIsTransparent) {
        _anyPaneIsTransparent = [self anyPaneIsTransparent];
        [self repositionWidgets];
    }
    if ([iTermPreferences perPaneBackgroundImage]) {
        self.contentView.backgroundImage.hidden = YES;
    } else {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.contentView.backgroundImage.hidden = !iTermTextIsMonochrome() || (self.contentView.backgroundImage.image == nil);
        const CGFloat transparency = 1 - self.currentSession.textview.transparencyAlpha;
        self.contentView.backgroundImage.transparency = transparency;
        self.contentView.backgroundImage.blend = self.currentSession.desiredBlend;
        [CATransaction commit];
    }
    if (shouldEnableShadow) {
        window.hasShadow = YES;
    }
}

- (BOOL)tabBarShouldBeVisibleEvenWhenOnLoan {
    if (togglingLionFullScreen_ || [self lionFullScreen]) {
        return YES;
    }
    return _contentView.tabBarShouldBeVisibleEvenWhenOnLoan;
}

- (BOOL)tabBarShouldBeVisible {
    if (togglingLionFullScreen_ || [self lionFullScreen]) {
        return YES;
    }
    if (_contentView.tabBarControlOnLoan) {
        return NO;
    }
    return _contentView.tabBarShouldBeVisible;
}

- (BOOL)tabBarShouldBeVisibleWithAdditionalTabs:(int)n {
    return [_contentView tabBarShouldBeVisibleWithAdditionalTabs:n];
}

- (NSScrollerStyle)scrollerStyle
{
    if ([self anyFullScreen]) {
        return NSScrollerStyleOverlay;
    } else {
        return [NSScroller preferredScrollerStyle];
    }
}

- (BOOL)scrollbarShouldBeVisible {
    return _contentView.scrollbarShouldBeVisible;
}

- (BOOL)windowTitleIsVisible {
    switch (iTermThemedWindowType(_windowType)) {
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
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
            return NO;

        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_CENTERED:
            return [self rootTerminalViewShouldDrawWindowTitleInPlaceOfTabBar];

        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
            return YES;
    }
}
- (void)windowWillStartLiveResize:(NSNotification *)notification {
    RLog(@"self=%@", self);
    RLog(@"minSize=%@ contentMinSize=%@ frame=%@",
         NSStringFromSize(self.window.minSize),
         NSStringFromSize(self.window.contentMinSize),
         NSStringFromRect(self.window.frame));
    // -fittingSize forces a constraint-based layout pass. Keep it out of RLog, whose arguments are
    // always evaluated, so it only runs when the user has deliberately turned debug logging on.
    DLog(@"contentView fittingSize=%@ constraints=%@ frameView constraints=%@",
         NSStringFromSize(self.window.contentView.fittingSize),
         @(self.window.contentView.it_authoredConstraintCount),
         @(self.window.contentView.superview.it_authoredConstraintCount));

    [self clearForceFrame];
    liveResize_ = YES;
    _excursionPrevented = NO;
    if ([self windowTitleIsVisible]) {
        switch (self.windowType) {
            case WINDOW_TYPE_LION_FULL_SCREEN:
            case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            case WINDOW_TYPE_CENTERED:
            case WINDOW_TYPE_COMPACT_CENTERED:
            case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            case WINDOW_TYPE_TOP_CELLS:
            case WINDOW_TYPE_LEFT_CELLS:
            case WINDOW_TYPE_NO_TITLE_BAR:
            case WINDOW_TYPE_RIGHT_CELLS:
            case WINDOW_TYPE_BOTTOM_CELLS:
            case WINDOW_TYPE_COMPACT:
            case WINDOW_TYPE_ACCESSORY:
            case WINDOW_TYPE_NORMAL:
                break;

            case WINDOW_TYPE_TOP_PERCENTAGE:
            case WINDOW_TYPE_LEFT_PERCENTAGE:
            case WINDOW_TYPE_RIGHT_PERCENTAGE:
            case WINDOW_TYPE_BOTTOM_PERCENTAGE:
            case WINDOW_TYPE_MAXIMIZED:
            case WINDOW_TYPE_COMPACT_MAXIMIZED:
                // Force the note about the window not being resizable to be shown.
                self.timeOfLastResize = [NSDate timeIntervalSinceReferenceDate];
                _previousGridSize = VT100GridSizeMake(-1, -1);
                [self setWindowTitle];
                break;

        }
    }
    if (![self windowTitleIsVisible] && !self.anyFullScreen) {
        [_contentView setShowsWindowSize:YES];
    }
    [self updateUseMetalInAllTabs];
}

- (void)windowDidEndLiveResize:(NSNotification *)notification {
    RLog(@"self=%@", self);
    NSScreen *screen = self.window.screen;
    [_contentView setShowsWindowSize:NO];
    // Zoom/unzoom leaves wrong titlebar separator.
    [self forceUpdateTitlebarSeparator];

    // Canonicalize the frame so that centered windows stay centered, edge-attached windows stay edge
    // attached.
    NSRect frame = [self canonicalFrameForScreen:self.window.screen windowFrame:self.window.frame preserveSize:YES];
    NSRect screenFrameForEdgeSpanningWindow = [self screenFrameForEdgeSpanningWindows:screen];

    switch (self.windowType) {
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
            if (!self.ptyWindow.it_isMovingScreen) {
                _percentage.width = 100 * frame.size.width / screenFrameForEdgeSpanningWindow.size.width;
                if (_percentage.height >= 0) {
                    _percentage.height = 100 * frame.size.height / screenFrameForEdgeSpanningWindow.size.height;
                }
            }
            // FALL THROUGH
        case WINDOW_TYPE_TOP_CELLS:
            // desiredRows/Columns get reset here to fix issue 4073. If you manually resize a window
            // then its desired size becomes irrelevant; we want it to preserve the size you set
            // and forget about the size in its profile. This way it will go back to the old size
            // when toggling out of fullscreen.
            [_windowSizeHelper didEndLiveResizeVerticallyConstrained:YES];
            break;

        case WINDOW_TYPE_BOTTOM_CELLS:
            [_windowSizeHelper didEndLiveResizeVerticallyConstrained:YES];
            break;

        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
            if (!self.ptyWindow.it_isMovingScreen) {
                if (_percentage.width >= 0) {
                    _percentage.width = 100 * frame.size.width / screenFrameForEdgeSpanningWindow.size.width;
                }
                _percentage.height = 100 * frame.size.height / screenFrameForEdgeSpanningWindow.size.height;
            }
            // FALL THROUGH
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
            [_windowSizeHelper didEndLiveResizeVerticallyConstrained:NO];
            break;

        default:
            break;
    }
    if (!NSEqualRects(frame, self.window.frame) && frame.size.width > 0 && frame.size.height > 0) {
        [[self window] setFrame:frame display:NO];
    }

    liveResize_ = NO;
    // During the drag tmux was told only the selected tab's size (see
    // -[TmuxController variableSizeWindowDidResize:]). Tell it the rest now.
    [self notifyTmuxOfWindowResize];
    BOOL wasZooming = zooming_;
    RLog(@"set zooming=NO");
    zooming_ = NO;
    if (wasZooming) {
        // Reached zoom size. Update size.
        [self windowDidResize:[NSNotification notificationWithName:NSWindowDidResizeNotification
                                                            object:nil]];
    }
    if (postponedTmuxTabLayoutChange_) {
        [self tmuxTabLayoutDidChange:YES
                                 tab:nil
                  variableWindowSize:(postponedTmuxTabLayoutChange_ == iTermPostponeTmuxTabLayoutChangeStateVariableSizeWindow)];
        postponedTmuxTabLayoutChange_ = iTermPostponeTmuxTabLayoutChangeStateNone;
    }
    [self updateUseMetalInAllTabs];
}

- (NSTitlebarAccessoryViewController *)titleBarAccessoryTabBarViewController {
    if (!_titleBarAccessoryTabBarViewController) {
        _titleBarAccessoryTabBarViewController = [[iTermTabBarAccessoryViewController alloc] initWithView:[_contentView borrowTabBarControl]];
        _titleBarAccessoryTabBarViewController.layoutAttribute = NSLayoutAttributeBottom;
    }
    return _titleBarAccessoryTabBarViewController;
}

- (BOOL)shouldMoveTabBarToTitlebarAccessoryInLionFullScreen {
    switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
        case PSMTab_LeftTab:
        case PSMTab_RightTab:
        case PSMTab_BottomTab:
            DLog(@"side or bottom tabbar - return NO");
            return NO;

        case PSMTab_TopTab:
            if ([iTermPreferences boolForKey:kPreferenceKeyFlashTabBarInFullscreen] &&
                ![iTermPreferences boolForKey:kPreferenceKeyShowFullscreenTabBar]) {
                DLog(@"kPreferenceKeyFlashTabBarInFullscreen && !kPreferenceKeyShowFullscreenTabBar - return NO");
                return NO;
            }
            if (@available(macOS 13.0, *)) {
                // Starting in macOS 16 and ending at or before Ventura (macOS 13) there was an ugly
                // shadow under the full-screen titlebar if there was an accessory view. That does
                // not seem to be a problem in Ventura, so we'll move the tabbar into an accessory
                // once again! See issue 11038 for how we compare to Safari.
                // However, it's apparently broken for some users. I have no idea how common of a
                // problem this is and I don't know of a workaround, so there's an advanced setting
                // in case it's widespread. Issue 11058.
                if (![iTermAdvancedSettingsModel placeTabsInTitlebarAccessoryInFullScreen]) {
                    return NO;
                }
            } else {
                if ([iTermPreferences boolForKey:kPreferenceKeyShowFullscreenTabBar]) {
                    DLog(@"macOS 11 + kPreferenceKeyShowFullscreenTabBar - return NO");
                    // This prevents a shadow from being drawn between the tabbar and the rest of the window.
                    // When the tabbar is hidden, it must be a titlebar accessory vc or else you'd never see it.
                    // The only downside I see is that when you reveal the titlebar it overlaps the tabbar
                    // but that doesn't seem like a big problem. Issue 9639.
                    return NO;
                }
            }
            break;
    }
    DLog(@"return YES");
    return YES;
}

// Returns whether a permanent (i.e., not flashing) tabbar ought to be drawn while in full screen.
// It does not check if you're already in full screen.
- (BOOL)shouldShowPermanentFullScreenTabBar {
    if (togglingLionFullScreen_) {
        RLog(@"togglingLionFullSCreen so return YES");
        return YES;
    }

    if (![iTermPreferences boolForKey:kPreferenceKeyShowFullscreenTabBar]) {
        RLog(@"Not showing fullscreen tab bar so return NO");
        return NO;
    }

    if ([iTermPreferences boolForKey:kPreferenceKeyHideTabBar] && self.tabs.count == 1) {
        RLog(@"Not hiding it because of there being only one tab so return NO");
        return NO;
    }

    RLog(@"Return YES");
    return YES;
}

- (BOOL)tabBarShouldBeAccessory {
    DLog(@"%@", self);
    if (!(self.window.styleMask & NSWindowStyleMaskTitled)) {
        // You get an assertion if you try to add an accessory to an untitled window.
        DLog(@"NO - window not titled");
        return NO;
    }
    if (!exitingLionFullscreen_) {
        DLog(@"!exitingLionFullscreen");
        const BOOL assumeFullScreen = (self.lionFullScreen || togglingLionFullScreen_);
        if (assumeFullScreen) {
            DLog(@"tabBarShouldBeAccessory - assuming full screen, should=%@", @([self shouldMoveTabBarToTitlebarAccessoryInLionFullScreen]));
            return [self shouldMoveTabBarToTitlebarAccessoryInLionFullScreen];
        }
    }
    if (!self.tabBarShouldBeVisibleEvenWhenOnLoan) {
        DLog(@"NO - tab bar should not be visible");
        return NO;
    }
    switch ((PSMTabPosition)[iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
        case PSMTab_LeftTab:
        case PSMTab_RightTab:
        case PSMTab_BottomTab:
            DLog(@"NO - tabs not on top");
            return NO;

        case PSMTab_TopTab:
            break;
    }
    switch ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle]) {
        case TAB_STYLE_MINIMAL:
        case TAB_STYLE_COMPACT:
            DLog(@"NO - minimal or compact");
            return NO;

        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
            break;
    }
    // Assign to a local of the enum type before switching. Switching directly on the ternary would
    // promote its value to int (the usual arithmetic conversions apply to the conditional
    // operator), which silently disables -Wswitch exhaustiveness checking.
    const iTermWindowType effectiveWindowType = exitingLionFullscreen_ ? self.savedWindowType : self.windowType;
    switch (effectiveWindowType) {
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            DLog(@"NO - effective window type is %@ (windowType=%@)", @(effectiveWindowType), @(self.windowType));
            return NO;

        case WINDOW_TYPE_LION_FULL_SCREEN:
            DLog(@"lion full screen. return %@", @(!exitingLionFullscreen_));
            return !exitingLionFullscreen_;

        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
            if (@available(macOS 26, *)) {
                // On Tahoe the tab bar is a titlebar accessory that blends with
                // the titlebar. This applies to all titled window types, not just
                // normal windows: accessory (single-use) and maximized/centered
                // windows would otherwise keep the tab bar in the content view,
                // giving them a mismatched tab bar background and a titlebar
                // separator line.
                DLog(@"YES - macOS 26 with effective window type %@ (windowType=%@)", @(effectiveWindowType), @(self.windowType));
                return YES;
            }
            if (![iTermAdvancedSettingsModel allowTabbarInTitlebarAccessoryBigSur]) {
                return NO;
            }
            DLog(@"YES - normal, accessory, or maximized");
            return YES;
    }
    assert(NO);
    return YES;
}

//  Commit 2067c5e19 (Nov 2019) - Issue 8257:
//  "Remove and re-add the tabbar titlebar accessory view when changing its height
//  from 0 (one tab, hidden, minimal theme) to 38 (two tabs, visible tabbar, minimal
//  theme) because otherwise the OS gets confused about how high it should be."
//  This added the remove/re-add logic when the index was already present.
//
//  Commit c486f1a8e (Jan 2020) - Issue 8603:
//  "Fix bug introduced by commit 2067c5e19 that caused the tab bar not to be visible
//  when revealing the menu bar in native full screen. A gray bar does appear when
//  switching from regular to minimal theme, but that's a better bug to live with."
//  This reverted the remove/re-add approach because it broke the tab bar visibility when revealing the
//  menu bar.
- (void)updateTabBarControlIsTitlebarAccessory {
    RLog(@"updateTabBarControlIsTitlebarAccessory %@", self);
    _tabBarWasVisibleAtLastUpdate = [self tabBarShouldBeVisibleWithAdditionalTabs:0];
    if ((self.window.styleMask & NSWindowStyleMaskTitled) == 0) {
        RLog(@"Style mask does not include titled");
        return;
    }
    if ([self tabBarShouldBeAccessory]) {
        RLog(@"tab bar should be accessory");
        const NSRect frame = NSMakeRect(0, 0, self.window.frame.size.width, self.desiredTabBarHeight);
        NSTitlebarAccessoryViewController *viewController = [self titleBarAccessoryTabBarViewController];
        const CGFloat tabBarHeight = self.shouldShowPermanentFullScreenTabBar ? self.desiredTabBarHeight : 0;
        RLog(@"Set tabbar's fullScreenMinHeight to %@", @(tabBarHeight));
        RLog(@"View controller state: %@", viewController);
        RLog(@"Actual tab bar control: hidden=%@ alpha=%@ frame=%@",
             @(_contentView.tabBarControl.isHidden),
             @(_contentView.tabBarControl.alphaValue),
             NSStringFromRect(_contentView.tabBarControl.frame));
        // Dump from the window's frame view (superview of the content view) rather than the
        // content view itself. When the window is not in Lion fullscreen the tab bar lives in the
        // titlebar as an NSTitlebarAccessoryClipView, which is a sibling of the content view and is
        // therefore invisible to a content-view-rooted dump. Issue: tab bar squished after exiting
        // fullscreen.
        NSView *frameView = _contentView.tabBarControl.window.contentView.superview ?: _contentView.tabBarControl.window.contentView;
        DLog(@"View hierarchy:\n%@", [frameView iterm_recursiveDescription]);

        [_titlebarAccessoryNanny add:viewController];
        const BOOL minHeightChanged = [_titlebarAccessoryNanny updateViewController:viewController
                                                                   settingMinHeight:tabBarHeight
                                                                              frame:frame];
        if (minHeightChanged) {
            // Accessory's effective height changed, which alters how much of
            // the content view is usable for the tabView. Deferred because
            // callers may be mid-layout. Issue 12811.
            __weak __typeof(self) weakSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf repositionWidgets];
                [weakSelf notifyTmuxOfWindowResize];
            });
        }
    } else if (_contentView.tabBarControlOnLoan) {
        RLog(@"tab bar should NOT be accessory, but is on loan.");
        [self returnTabBarToContentView];
    }
    [self updateSessionProgressBarVisibility];
    RLog(@"Tab bar state after updateTabBarControlIsTitlebarAccessory: hidden=%@ alpha=%@ frame=%@",
         @(_contentView.tabBarControl.isHidden),
         @(_contentView.tabBarControl.alphaValue),
         NSStringFromRect(_contentView.tabBarControl.frame));
}

- (void)returnTabBarToContentView {
    RLog(@"returnTabBarToContentView %@", self);
    if ((self.window.styleMask & NSWindowStyleMaskTitled) == 0) {
        RLog(@"Style mask does not include titled");
        return;
    }
    if (![_titlebarAccessoryNanny has:_titleBarAccessoryTabBarViewController]) {
        assert(!_contentView.tabBarControlOnLoan);
        return;
    }
    assert(_contentView.tabBarControlOnLoan);

    [_titlebarAccessoryNanny remove:_titleBarAccessoryTabBarViewController];
    [_titlebarAccessoryNanny updateIfNeeded];

    [_contentView returnTabBarControlView:(iTermTabBarControlView *)_titleBarAccessoryTabBarViewController.realView];
    [_titleBarAccessoryTabBarViewController release];
    _titleBarAccessoryTabBarViewController = nil;
    [_contentView layoutSubviews];
}

- (void)windowWillEnterFullScreen:(NSNotification *)notification {
    RLog(@"windowWillEnterFullScreen window=%d", (int)self.window.windowNumber);
    _titlebarAccessoryNanny.enteringFullScreen = YES;
    [iTermWindowCornerRadiusDetector windowWillTransitionFullScreen:self.window];
    [self windowWillEnterFullScreenImpl:notification];
}

- (void)windowDidEnterFullScreen:(NSNotification *)notification {
    RLog(@"windowDidEnterFullScreen window=%d", (int)self.window.windowNumber);
    _titlebarAccessoryNanny.enteringFullScreen = NO;
    [iTermWindowCornerRadiusDetector windowDidTransitionFullScreen:self.window];
    [self windowDidEnterFullScreenImpl:notification];
    [self updateActivePaneBordersAfterFullScreenTransition];
}

- (void)windowDidFailToEnterFullScreen:(NSWindow *)window {
    RLog(@"windowDidFailToEnterFullScreen window=%d", (int)self.window.windowNumber);
    _titlebarAccessoryNanny.enteringFullScreen = NO;
    [iTermWindowCornerRadiusDetector windowDidTransitionFullScreen:self.window];
    [self windowDidFailToEnterFullScreenImpl:window];
}

- (void)hideStandardWindowButtonsAndTitlebarAccessories {
    RLog(@"hideStandardWindowButtonsAndTitlebarAccessories %@", self);
    [[self.window standardWindowButton:NSWindowCloseButton] setHidden:YES];
    [[self.window standardWindowButton:NSWindowMiniaturizeButton] setHidden:YES];
    [[self.window standardWindowButton:NSWindowZoomButton] setHidden:YES];
    [self returnTabBarToContentView];
    if ((self.window.styleMask & NSWindowStyleMaskTitled) == 0) {
        RLog(@"Style mask does not include titled");
        return;
    }
    [_titlebarAccessoryNanny removeAll];
    [_titlebarAccessoryNanny updateIfNeeded];
}

- (void)windowWillExitFullScreen:(NSNotification *)notification {
    RLog(@"windowWillExitFullScreen window=%d", (int)self.window.windowNumber);
    [iTermWindowCornerRadiusDetector windowWillTransitionFullScreen:self.window];
    [self windowWillExitFullScreenImpl:notification];
}

- (void)windowDidExitFullScreen:(NSNotification *)notification {
    RLog(@"windowDidExitFullScreen window=%d", (int)self.window.windowNumber);
    [iTermWindowCornerRadiusDetector windowDidTransitionFullScreen:self.window];
    [self windowDidExitFullScreenImpl:notification];
    [self updateActivePaneBordersAfterFullScreenTransition];
}

- (void)updateActivePaneBordersAfterFullScreenTransition {
    RLog(@"updateActivePaneBordersAfterFullScreenTransition window=%d sessionCount=%d", (int)self.window.windowNumber, (int)self.allSessions.count);
    for (PTYSession *session in self.allSessions) {
        [session.view updateActivePaneBorder];
    }
}

- (void)windowWillBeginSheet:(NSNotification *)notification {
    if (self.swipeIdentifier) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSwipeHandlerCancelSwipe
                                                            object:self.swipeIdentifier];
    }
}

- (NSRect)windowWillUseStandardFrame:(NSWindow *)sender defaultFrame:(NSRect)defaultFrame {
    RLog(@"windowWillUseStandardFrame. defaultFrame=%@ self=%@", NSStringFromRect(defaultFrame), self);
    // Disable redrawing during zoom-initiated live resize.
    RLog(@"Set zooming=YES");
    zooming_ = YES;
    [self updateUseMetalInAllTabs];
    if (togglingLionFullScreen_) {
        RLog(@"Currently toggling lion full screen so accept default frame");
        // Tell it to use the whole screen when entering Lion fullscreen.
        // This is actually called twice in a row when entering fullscreen.
        return defaultFrame;
    }

    NSRect proposedFrame;
    // Initially, set the proposed x-origin to remain unchanged in case we're
    // zooming vertically only. The y-origin always goes to the top of the screen
    // which is what the defaultFrame contains.
    proposedFrame.origin.x = [sender frame].origin.x;
    proposedFrame.origin.y = defaultFrame.origin.y;
    BOOL verticalOnly = NO;

    BOOL maxVerticallyPref;
    if (togglingLionFullScreen_ || [[self ptyWindow] isTogglingLionFullScreen] || [self lionFullScreen]) {
        // Going into lion fullscreen mode. Disregard the "maximize vertically"
        // preference.
        RLog(@"Going into lion fullscreen mode so disregard maximize vertically preference");
        verticalOnly = NO;
    } else {
        maxVerticallyPref = [iTermPreferences boolForKey:kPreferenceKeyMaximizeVerticallyOnly];
        if ([[NSApp currentEvent] type] == NSEventTypeKeyDown) {
            RLog(@"Is due to keydown");
            verticalOnly = maxVerticallyPref;
        } else if (maxVerticallyPref ^
                   (([[iTermApplication sharedApplication] it_modifierFlags] & NSEventModifierFlagShift) != 0)) {
            RLog(@"Not keydown, holding shift, pref is not for vertical only. maximize vertically only");
            verticalOnly = YES;
        }
    }

    if (verticalOnly) {
        RLog(@"verticalOnly=true");
        // Keep the width the same
        proposedFrame.size.width = [sender frame].size.width;
    } else {
        RLog(@"!verticalOnly");
        proposedFrame.size.width = defaultFrame.size.width;
        proposedFrame.origin.x = defaultFrame.origin.x;
    }
    proposedFrame.size.height = defaultFrame.size.height;
    proposedFrame.origin.y = defaultFrame.origin.y;
    RLog(@"Return frame %@", NSStringFromRect(proposedFrame));
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf resetZoomIfNotLiveResizing];
    });
    return proposedFrame;
}

- (void)resetZoomIfNotLiveResizing {
    if (liveResize_) {
        RLog(@"Not resetting zoom");
        return;
    }
    RLog(@"set zooming=NO without live resize. resizeIgnoredWhileZooming=%@", @(_resizeIgnoredWhileZooming));
    zooming_ = NO;
    [self updateUseMetalInAllTabs];
    if (_resizeIgnoredWhileZooming) {
        // A zoom that is not a live resize (e.g., option-clicking the green
        // button, or with Reduce Motion) gets no windowDidEndLiveResize: to
        // replay the resize ignored above, so do it here. Issue 13213.
        [self windowDidResize:[NSNotification notificationWithName:NSWindowDidResizeNotification
                                                            object:nil]];
    }
}

- (void)windowWillShowInitial {
    [_windowPositioner windowWillShowInitial];
}

- (BOOL)sessionInitiatedResize:(PTYSession *)session width:(int)width height:(int)height {
    RLog(@"sessionInitiatedResize: %dx%d", width, height);
    // For a float the pane is the window: change its grid within the tab, never the window. This is
    // allowed in full screen.
    if ([[self tabForSession:session] sessionResizeFloatingPane:session columns:width rows:height]) {
        return YES;
    }
    DLog(@"%@", [NSThread callStackSymbols]);
    __block BOOL result;
    [session resetMode];
    [session.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        PtyLog(@"sessionInitiatedResize");
        // ignore resize request when we are in full screen mode.
        if ([self anyFullScreen]) {
            PtyLog(@"sessionInitiatedResize - in full screen mode");
            result = NO;
            return;
        }

        // Defer sending TIOCSWINSZ until things have settled. The call to -safelySetSessionSize:rows:columns: may provide a size that's too big for the display.
        // It's only after fitWindowToTab that the final size is known.
        NSArray<PTYSession *> *sessions = [self allSessions];
        [iTermWinSizeController batchDeferChanges:[sessions mapWithBlock:^id _Nullable(PTYSession * _Nonnull session) {
            return session.shell.winSizeController;
        }] closure:^{
            PTYTab *tab = [self tabForSession:session];
            [tab setLockedSession:session];
            [self safelySetSessionSize:session rows:height columns:width];
            PtyLog(@"sessionInitiatedResize - calling fitWindowToTab");
            [self fitWindowToTab:tab];
            PtyLog(@"sessionInitiatedResize - calling fitTabsToWindow");
            [self fitTabsToWindow];
            [tab setLockedSession:nil];
        }];
        result = YES;
    }];
    return result;
}

// Contextual menu
- (void)editSession:(NSMenuItem *)item {
    NSTabViewItem *tabViewItem = item.representedObject;
    PTYTab *tab = tabViewItem.identifier;
    PTYSession *session = tab.activeSession;
    if (session) {
        [self editSession:session makeKey:NO];
    }
}

- (void)editCurrentSession:(id)sender
{
    PTYSession* session = [self currentSession];
    if (!session) {
        return;
    }
    [self editSession:session makeKey:YES];
}

- (IBAction)editSessionNote:(id)sender {
    [[self currentSession] textViewEditSessionNote];
}

- (void)editSession:(PTYSession *)session makeKey:(BOOL)makeKey {
    Profile* bookmark = [session profile];
    if (!bookmark) {
        return;
    }
    NSString *newGuid = [session divorceAddressBookEntryFromPreferences];
    [session willOpenEditSessionSettings];
    [iTermSettingsRouter editSessionProfileWithGuid:newGuid
                                   selectGeneralTab:makeKey
                                               tmux:session.isTmuxClient
                                              scope:session.variablesScope
                                            makeKey:makeKey];
}

- (void)menuForEvent:(NSEvent *)theEvent menu:(NSMenu *)theMenu
{
    // Constructs the context menu for right-clicking on a terminal when
    // right click does not paste.
    int nextIndex = 0;
    NSMenuItem *aMenuItem;

    if (theMenu == nil) {
        return;
    }

    // Bookmarks
    [theMenu insertItemWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.NewWindow", nil, [NSBundle mainBundle], @"New Window", @"Dock/context menu item to open a new window")
                          action:nil
                   keyEquivalent:@""
                         atIndex:nextIndex++];
    [theMenu insertItemWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.NewTab", nil, [NSBundle mainBundle], @"New Tab", @"Dock/context menu item to open a new tab")
                          action:nil
                   keyEquivalent:@""
                         atIndex:nextIndex++];

    // Create a menu with a submenu to navigate between tabs if there are more than one
    if ([_contentView.tabView numberOfTabViewItems] > 1) {
        [theMenu insertItemWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.Select", nil, [NSBundle mainBundle], @"Select", @"Select: the heading of the tab-selection submenu, and the item that opens it")
                              action:nil
                       keyEquivalent:@""
                             atIndex:nextIndex];

        NSMenu *tabMenu = [[NSMenu alloc] initWithTitle:@""];
        int i;

        for (i = 0; i < [_contentView.tabView numberOfTabViewItems]; ++i) {
            aMenuItem = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"%@ #%d",
                                                           [[_contentView.tabView tabViewItemAtIndex: i] label],
                                                           i+1]
                                                   action:@selector(selectTab:)
                                            keyEquivalent:@""];
            [aMenuItem setRepresentedObject:[[_contentView.tabView tabViewItemAtIndex:i] identifier]];
            [aMenuItem setTarget:_contentView.tabView];
            [tabMenu addItem:aMenuItem];
            [aMenuItem release];
        }
        [theMenu setSubmenu:tabMenu forItem:[theMenu itemAtIndex:nextIndex]];
        [tabMenu release];
        ++nextIndex;
    }

    // Separator
    [theMenu insertItem:[NSMenuItem separatorItem] atIndex: nextIndex];

    // Build the bookmarks menu
    NSMenu *aMenu = [[[NSMenu alloc] init] autorelease];

    [[iTermController sharedInstance] addBookmarksToMenu:aMenu
                                               supermenu:theMenu
                                            withSelector:@selector(newSessionInWindowAtIndex:)
                                         openAllSelector:@selector(newSessionsInNewWindow:)
                                              startingAt:0];

    [theMenu setSubmenu:aMenu forItem:[theMenu itemAtIndex:0]];

    aMenu = [[[NSMenu alloc] init] autorelease];
    [[iTermController sharedInstance] addBookmarksToMenu:aMenu
                                               supermenu:theMenu
                                            withSelector:@selector(newSessionInTabAtIndex:)
                                         openAllSelector:@selector(newSessionsInWindow:)
                                              startingAt:0];

    [theMenu setSubmenu:aMenu forItem:[theMenu itemAtIndex:1]];
}

// NSTabView
- (void)tabView:(NSTabView *)tabView closeTab:(id)identifier button:(int)button {
    if (button != 2 || [iTermAdvancedSettingsModel middleClickClosesTab]) {
        [self closeTab:identifier];
    }
}

- (void)tabView:(NSTabView *)tabView willSelectTabViewItem:(NSTabViewItem *)tabViewItem
{
    if (![[self currentSession] exited]) {
        RLog(@"Clear new-output flag in %@", [self currentSession]);
        [[self currentSession] setNewOutput:NO];
    }
    // If the user is currently select-dragging the text view, stop it so it
    // doesn't keep going in the background.
    [[[self currentSession] textview] aboutToHide];
    [self.currentTab willDeselectTab];
    [self forgetFocusInTabLeftByTabView:tabView];

    if ([[autocompleteView window] isVisible]) {
        [autocompleteView close];
    }
}

- (void)enableBlur:(double)radius
{
    id window = [self window];
    if (nil != window &&
        [window respondsToSelector:@selector(enableBlur:)]) {
        [window enableBlur:radius];
    }
}

- (void)disableBlur
{
    iTermTerminalWindow *window = [self ptyWindow];
    if (nil != window &&
        [window respondsToSelector:@selector(disableBlur)]) {
        __weak __typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf reallyDisableBlurIfNeeded];
        });
    }
}

- (void)reallyDisableBlurIfNeeded {
    if (!self.currentTab.blur) {
        [self.ptyWindow disableBlur];
    }
}

- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)tabViewItem {
    RLog(@"Did select tab view %@", tabViewItem);
    if ([self tabBarIsSorted]) {
        // Selecting a tab can move it, as under Recently Used. Keep the order
        // shown while the user steps through tabs.
        [_tabBarOrder holdForSelection];
    }
    [_contentView.tabBarControl setFlashing:YES];

    if (self.autoCommandHistorySessionGuid) {
        [self hideAutoCommandHistory];
    }
    PTYTab *tab = [tabViewItem identifier];
    // Search navigation (Next Tab, Ctrl-Tab, swipes, Return) stays among the
    // shown tabs. Anything else that goes to a hidden tab, such as
    // Cmd-number, Open Quickly or a notification, ends the search so the
    // selected tab isn't invisible. Not for the same tab reselected (moving
    // the selected tab does that), and not during a drag: a tab dropped from
    // another window is selected before the drop is resolved, which needs
    // the search, and -didDonateTab: ends it afterwards.
    const BOOL selectionChanged = (tab.uniqueId != _uniqueIdOfTabAtLastDidSelect);
    _uniqueIdOfTabAtLastDidSelect = tab.uniqueId;
    if (selectionChanged) {
        // A renamed tab's new title, if it hasn't come yet, is no longer
        // something the user is looking at.
        [self forgetTabRenamedDuringSearch];
    }
    if (selectionChanged && [self tabIsHiddenByTabBarSearch:tab]) {
        if ([[PSMTabDragAssistant sharedDragAssistant] isDragging]) {
            DLog(@"Selected a tab the search hides during a drag; end the search after it");
            _endTabBarSearchAfterDrag = YES;
        } else {
            DLog(@"Selected a tab the search hides; end the tab bar search");
            [self clearTabBarSearch];
        }
    }
    // Invariant: the active tab is never inside a collapsed group. Any path that
    // selects a collapsed member (cmd-number, next/prev, close-forwarding, the
    // scripting API) funnels through here, so expand its group synchronously
    // before the bar's next display -- UNLESS a batch operation is deferring the
    // enforcement (it selects tabs transiently and settles the invariant once at
    // the end; see -tabGroupAutoExpandIsSuppressed), or a search shows the tab
    // anyway (its end expands the group of the tab selected then; see
    // -updateTabGroupsForSearch).
    if (tab.tabGroupHidden && ![self tabGroupAutoExpandIsSuppressed] && ![self isSearchingTabBar] && ![self tabBarHidesTabGroups]) {
        [self expandTabGroupsHidingTab:tab];
    }
    for (PTYSession *aSession in [tab sessions]) {
        RLog(@"Clear new-output flag in %@", aSession);
        [aSession setNewOutput:NO];

        // Background tabs' timers run infrequently so make sure the display is
        // up to date to avoid a jump when it's shown.
        [[aSession textview] requestDelegateRedraw];
        [aSession updateDisplayBecause:@"tabView:didSelectTabViewItem:"];
        aSession.active = YES;
        [self setDimmingForSession:aSession];
        [[aSession view] setBackgroundDimmed:![[self window] isKeyWindow]];
        [[aSession view] didBecomeVisible];
        // A workgroup .diff session's initial launch is deferred until it
        // is shown. Its tab was just selected, so fire the deferred
        // launch now if there are diffable changes.
        [aSession fireDeferredDiffLaunchIfVisibleNow];
        [aSession.textview updateScrollerForBackgroundColor];
    }

    for (PTYSession *session in [self allSessions]) {
        if ([[session textview] isFindingCursor]) {
            [[session textview] endFindCursor];
        }
    }
    if (!_fullScreen) {
        [tab updateLabelAttributes];
        [self setWindowTitle];
    }

    // The web browser is added after a spin of the runloop to dodge auto layout bugs.
    // While the user types a search, Next Tab or the selected tab closing
    // shouldn't send the rest of the query to the shell, so focus stays in the
    // field. Anything else, such as a click or a new tab, takes it.
    const BOOL keepFieldFocus = ([self tabBarSearchFieldHasFocus] &&
                                 (_tabBarSearchFieldKeepsFocus > 0 || _tabBarSearchFieldKeepsFocusForRemoval));
    _tabBarSearchFieldKeepsFocusForRemoval = NO;
    if (keepFieldFocus) {
        DLog(@"Keep focus in the tab bar search field");
    } else if ([[[[tabViewItem identifier] activeSession] mainResponder] window] == [self window]) {
        [[self window] makeFirstResponder:[[[tabViewItem identifier] activeSession] mainResponder]];
    }
    if ([tab blur]) {
        [self enableBlur:[tab blurRadius]];
    } else {
        [self disableBlur];
    }

    [_instantReplayWindowController updateInstantReplayView];
    // Post notifications
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermSessionBecameKey
                                                        object:[[tabViewItem identifier] activeSession]];

    PTYSession *activeSession = [self currentSession];
    for (PTYSession *s in [self allSessions]) {
        [s setFocused:(s == activeSession)];
    }
    [self showOrHideInstantReplayBar];
    [self refreshTools];
    [self updateTabColors];
    [self updateSessionProgressBarVisibility];
    [self updateToolbeltAppearance];
    [[NSNotificationCenter defaultCenter] postNotificationName:kCurrentSessionDidChange object:nil];
    [self notifyTmuxOfTabChange];
    if (iTermSettingsRouter.editSessionIsLoaded && ![iTermAdvancedSettingsModel pinEditSession]) {
        [self editSession:self.currentSession makeKey:NO];
    }
    [self updateTouchBarIfNeeded:NO];

    NSInteger darkCount = 0;
    NSInteger lightCount = 0;
    for (PTYSession *session in tab.sessions) {
        if ([[session effectiveUnprocessedBackgroundColor] perceivedBrightness] < 0.5) {
            darkCount++;
        } else {
            lightCount++;
        }
    }
    if (lightCount > darkCount) {
        // Matches bottom line color for tab bar
        _contentView.color = [NSColor colorWithSRGBRed:170/255.0 green:167/255.0 blue:170/255.0 alpha:1];
    } else {
        _contentView.color = [NSColor windowBackgroundColor];
    }
    [self updateProxyIcon];
    [_contentView layoutIfStatusBarChanged];
    if ([iTermAdvancedSettingsModel clearBellIconAggressively]) {
        [self.currentSession setBell:NO];
    }
    [self updateUseMetalInAllTabs];
    [self.scope setValue:self.currentTab.variables forVariableNamed:iTermVariableKeyWindowCurrentTab];
    [self updateForTransparency:self.ptyWindow];
    [self updateDocumentEdited];
    [[iTermFindPasteboard sharedInstance] updateObservers:nil internallyGenerated:NO];
    [self updateBackgroundImage];
    [_contentView setCurrentSessionAlpha:self.currentSession.textview.transparencyAlpha];
    if (liveResize_) {
        // During a drag tmux is told only the selected tab's size, so the newly selected tab
        // (chosen by a script, or because the selected tab closed) needs its size.
        [self notifyTmuxOfWindowResize];
    }
    [tab didSelectTab];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermSelectedTabDidChange object:tab];
    RLog(@"Finished");
}

- (void)updateUseMetalInAllTabs {
    for (PTYTab *aTab in self.tabs) {
        [aTab updateUseMetal];
    }
}

- (BOOL)proxyIconIsAllowed {
    return [iTermPreferences boolForKey:kPreferenceKeyEnableProxyIcon];
}

- (BOOL)proxyIconShouldBeVisible {
    switch ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle]) {
        case TAB_STYLE_MINIMAL:
            return NO;

        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_COMPACT:
        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
            break;
    }

    switch (self.windowType) {
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return NO;

        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
            break;
    }

    return YES;
}

- (void)updateProxyIcon {
    if (![self proxyIconIsAllowed]) {
        self.window.representedURL = nil;
        [_contentView updateProxyIcon];
        return;
    }
    if (self.currentSession.preferredProxyIcon) {
        self.window.representedURL = self.currentSession.preferredProxyIcon;
        [self updateProxyIconVisibility];
        return;
    }
    __weak __typeof(self) weakSelf = self;
    PTYSession *session = self.currentSession;
    id<iTermOrderedToken> token = [[_proxyIconOrderEnforcer newToken] autorelease];
    RLog(@"Getting current location async for prixy icon");
    [session asyncGetCurrentLocationWithCompletion:^(NSURL *url) {
        RLog(@"Got updated local pwd for proxy icon for %@: %@", session, RLogRedact(url, @"[path]"));
        if (weakSelf.currentSession != session) {
            RLog(@"Current session changed, ignore it");
            return;
        }
        if (![token commit]) {
            RLog(@"Out of order result, ignore it");
            return;
        }
        RLog(@"Assign to representedURL");
        self.window.representedURL = url;
        [self updateProxyIconVisibility];
    }];
}

- (void)notifyTmuxOfTabChange {
    if (self.currentTab.isTmuxTab) {
        [self.currentTab.tmuxController setCurrentWindow:self.currentTab.tmuxWindow];
    }
}

- (void)showOrHideInstantReplayBar
{
    PTYSession* aSession = [self currentSession];
    if ([aSession liveSession] && aSession.dvr) {
        [self setInstantReplayBarVisible:YES];
    } else {
        [self setInstantReplayBarVisible:NO];
    }
}

- (void)saveAffinitiesAndOriginsForController:(TmuxController *)tmuxController
{
    [tmuxController saveAffinities];
    [tmuxController saveWindowOrigins];
}

- (void)saveAffinitiesLater:(PTYTab *)theTab {
    // Avoid saving affinities during detach because the windows will be gone by the time it saves them.
    //    if ([theTab isTmuxTab] && !theTab.tmuxController.detaching) {
    if ([theTab isTmuxTab]) {
        PtyLog(@"Queueing call to saveAffinitiesLater from %@", [NSThread callStackSymbols]);
        [self performSelector:@selector(saveAffinitiesAndOriginsForController:)
                   withObject:[theTab tmuxController]
                   afterDelay:0];
    }
}

- (void)tabView:(NSTabView *)tabView willRemoveTabViewItem:(NSTabViewItem *)tabViewItem {
    [self saveAffinitiesLater:[tabViewItem identifier]];
}

- (void)tabView:(NSTabView *)tabView willAddTabViewItem:(NSTabViewItem *)tabViewItem {

    [self tabView:tabView willInsertTabViewItem:tabViewItem atIndex:[tabView numberOfTabViewItems]];
    [self saveAffinitiesLater:[tabViewItem identifier]];
}

- (void)tabView:(NSTabView *)tabView
    willInsertTabViewItem:(NSTabViewItem *)tabViewItem
        atIndex:(int)anIndex {
    RLog(@"%@: tabView:%@ willInsertTabViewItem:%@ atIndex:%d", self, tabView, tabViewItem, anIndex);
    PTYTab* theTab = [tabViewItem identifier];
    [theTab setParentWindow:self];
    theTab.delegate = self;
#if BETA
    [self sanityCheckTabGUIDs];
#endif
    if ([theTab isTmuxTab]) {
        [theTab recompact];
        [theTab notifyWindowChanged];
        RLog(@"Update client size");
        if (self.tabs.count > 0) {
            // When there are no tabs the size is the initial frame computed in
            // finishInitializationWithSmartLayout: so we shouldn't set it. The size should come
            // from the tmux server later based on the client size or its default size.
            [[theTab tmuxController] setSize:theTab.tmuxSize window:theTab.tmuxWindow];
        }
    }
    [self saveAffinitiesLater:[tabViewItem identifier]];
}

- (void)sanityCheckTabGUIDs {
    NSMutableSet<NSString *> *guids = [NSMutableSet set];
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        for (PTYTab *tab in term.tabs) {
            NSString *guid = tab.stringUniqueIdentifier;
            ITBetaAssert(![guids containsObject:guid], @"Duplicate tab guid found");
        }
    }
}

- (BOOL)tabView:(NSTabView*)tabView shouldCloseTabViewItem:(NSTabViewItem *)tabViewItem {
    return [self tabView:tabView shouldCloseTabViewItem:tabViewItem suppressConfirmation:NO];
}

// This isn't a delegate method, but I need the functionality with the added suppressConfirmation
// flag to avoid showing two warnings in tmux integration mode.
- (BOOL)tabView:(NSTabView*)tabView shouldCloseTabViewItem:(NSTabViewItem *)tabViewItem suppressConfirmation:(BOOL)suppressConfirmation {
    if (_layoutLocked) {
        return NO;
    }
    PTYTab *aTab = [tabViewItem identifier];
    if (aTab == nil) {
        return NO;
    }

    return [self confirmCloseTab:aTab suppressConfirmation:suppressConfirmation];
}

- (BOOL)tabView:(NSTabView*)aTabView
    shouldDragTabViewItem:(NSTabViewItem *)tabViewItem
               fromTabBar:(PSMTabBarControl *)tabBarControl
{
    if (_layoutLocked) {
        return NO;
    }
    // During a search, or with the bar sorted, a tab can be dragged out, to
    // another window or a new one, but not dropped back in this bar
    // (-tabView:shouldDropTabViewItem:...), where it snaps back.
    return YES;
}

- (BOOL)droppingTabOutsideWindowMovesWindow {
    if (self.numberOfTabs != 1) {
        return NO;
    }

    switch ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle]) {
        case TAB_STYLE_MINIMAL:
        case TAB_STYLE_COMPACT:
            break;

        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
            return NO;
    }

    if (![iTermPreferences boolForKey:kPreferenceKeyStretchTabsToFillBar]) {
        return NO;
    }

    switch ((PSMTabPosition)[iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
        case PSMTab_LeftTab:
        case PSMTab_RightTab:
            return NO;

        case PSMTab_BottomTab:
        case PSMTab_TopTab:
            break;
    }

    return YES;
}

- (BOOL)tabView:(NSTabView*)aTabView
    shouldDropTabViewItem:(NSTabViewItem *)tabViewItem
                 inTabBar:(PSMTabBarControl *)aTabBarControl
         moveSourceWindow:(BOOL *)moveSourceWindow {
    // A search hides tabs, so a tab can't be reordered among them in its own
    // bar; it snaps back. A tab from another window is welcome: it lands
    // between the shown tabs it was dropped between, and the search ends
    // (-didDonateTab:toWindowController:joiningGroupWithID:).
    id destination = aTabBarControl.delegate;
    if ([destination isKindOfClass:[PseudoTerminal class]] &&
        [(PseudoTerminal *)destination tabBarIsSorted] &&
        [[aTabBarControl tabView] indexOfTabViewItem:tabViewItem] != NSNotFound) {
        // The bar shows tabs out of the window's order, so a tab can't be
        // reordered in it; it snaps back. Tabs from another window are
        // welcome: the bar shows them in their sections, and in the window
        // they go last (-didDonateTab:toWindowController:joiningGroupWithID:).
        return NO;
    }
    if ([destination isKindOfClass:[PseudoTerminal class]] &&
        [(PseudoTerminal *)destination isSearchingTabBar] &&
        ([[aTabBarControl tabView] indexOfTabViewItem:tabViewItem] != NSNotFound ||
         [[PSMTabDragAssistant sharedDragAssistant] isDraggingTabGroup] ||
         [[PSMTabDragAssistant sharedDragAssistant] isDraggingSelectedTabs])) {
        // A whole group or several selected tabs from elsewhere are refused
        // too: where several tabs land among the shown ones is unclear.
        return NO;
    }
    if ([destination isKindOfClass:[PseudoTerminal class]] &&
        [(PseudoTerminal *)destination layoutLocked] &&
        [[PSMTabDragAssistant sharedDragAssistant] isDraggingSelectedTabs]) {
        // -tabView:dropTabViewItems:inTabBar:beforeTabViewItem: won't move
        // tabs into a locked window.
        return NO;
    }
    if (![aTabBarControl tabView]) {
        // Tab dropping outside any existing tabbar to create a new window.
        if (moveSourceWindow && [self droppingTabOutsideWindowMovesWindow]) {
            *moveSourceWindow = YES;
            return NO;
        }
        return [iTermAdvancedSettingsModel allowDragOfTabIntoNewWindow];
    } else if ([[aTabBarControl tabView] indexOfTabViewItem:tabViewItem] != NSNotFound) {
        // Dropping a tab in its own tabbar when it's the only tab causes the
        // window to disappear, so disallow that one case.
        return [[aTabBarControl tabView] numberOfTabViewItems] > 1;
    } else {
        // Drop in tab bar of another window.
        return YES;
    }
}

- (void)tabView:(NSTabView*)aTabView
    willDropTabViewItem:(NSTabViewItem *)tabViewItem
               inTabBar:(PSMTabBarControl *)aTabBarControl {
    PTYTab *aTab = [tabViewItem identifier];
    for (PTYSession* aSession in [aTab sessions]) {
        [aSession setIgnoreResizeNotifications:YES];
    }
}

- (void)setNeedsUpdateTabObjectCounts:(BOOL)needsUpdate {
    if (_needsUpdateTabObjectCounts == needsUpdate) {
        return;
    }
    if (!needsUpdate) {
        _needsUpdateTabObjectCounts = NO;
        return;
    }
    _needsUpdateTabObjectCounts = YES;
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf updateTabObjectCounts];
    });
}

- (void)updateTabObjectCounts {
    if (!_needsUpdateTabObjectCounts) {
        return;
    }
    [self setNeedsUpdateTabObjectCounts:NO];
    [self assignTabObjectCounts];
    for (PTYTab *tab in self.tabs) {
        [_contentView.tabBarControl setIsProcessing:tab.isProcessing forTabWithIdentifier:tab];
    }
}

- (void)tabView:(NSTabView*)aTabView
    didDropTabViewItem:(NSTabViewItem *)tabViewItem
              inTabBar:(PSMTabBarControl *)aTabBarControl
    joiningGroupWithID:(NSString *)groupID {
    PTYTab *aTab = [tabViewItem identifier];
    PseudoTerminal *term = (PseudoTerminal *)[aTabBarControl delegate];
    [self didDonateTab:aTab toWindowController:term joiningGroupWithID:groupID placedInDisplayOrder:YES];
}

// The terminal whose tab bar is `bar`, or nil. The bar's delegate is its
// window controller (see iTermRootTerminalView), same as the sibling
// tabView:didDropTabViewItem:inTabBar:joiningGroupWithID: above.
- (PseudoTerminal *)terminalForTabBar:(PSMTabBarControl *)bar {
    return [PseudoTerminal castFrom:[bar delegate]];
}

// Reorder a group's tabs within this window so they land contiguously before
// `anchor` (or at the end if nil). Membership is unchanged.
// The current tab order with `tabs` pulled out and reinserted as a contiguous
// block right before `anchor` (or appended when anchor is nil).
- (NSArray<PTYTab *> *)tabOrderMovingTabs:(NSArray<PTYTab *> *)tabs beforeTabViewItem:(NSTabViewItem *)anchor {
    PTYTab *anchorTab = (PTYTab *)anchor.identifier;
    NSSet<PTYTab *> *moving = [NSSet setWithArray:tabs];
    NSMutableArray<PTYTab *> *order = [NSMutableArray arrayWithCapacity:self.tabs.count];
    BOOL inserted = NO;
    for (PTYTab *tab in self.tabs) {
        if ([moving containsObject:tab]) {
            continue;  // pulled out; reinserted at the anchor below
        }
        if (anchorTab && tab == anchorTab) {
            [order addObjectsFromArray:tabs];
            inserted = YES;
        }
        [order addObject:tab];
    }
    if (!inserted) {
        [order addObjectsFromArray:tabs];  // anchor nil or not found: append
    }
    return order;
}

- (void)reorderGroupTabs:(NSArray<PTYTab *> *)tabs beforeTabViewItem:(NSTabViewItem *)anchor {
    if (tabs.count == 0) {
        return;
    }
    // Build the desired tab order: the current order with the group's tabs
    // pulled out and reinserted as a contiguous block right before `anchor`
    // (or appended when anchor is nil), then apply it with -applyTabOrder:.
    // That reorders through -[PSMTabBarControl moveTabAtIndex:toIndex:], which
    // moves the tab view item AND its cell together, so the tab bar's cell list
    // stays in sync with the tab order. Reordering the tab view items by hand
    // (with the delegate detached) leaves the cells in their old order, so the
    // group renders back at its original slot -- it snaps back.
    // Only a top-level group gets here: the drop handler sends sub-groups to
    // -moveTabGroup:toParent:order:, which settles their nesting.
    NSArray<PTYTab *> *order = [self tabOrderMovingTabs:tabs beforeTabViewItem:anchor];
    // A collapsed group dragged within its window stays collapsed: the flag rides
    // each tab, so suppress auto-expand across the reorder (which transiently
    // selects tabs) to keep the model correct, then settle from the model.
    [self performWithTabGroupAutoExpandSuppressed:^{
        [self applyTabOrder:order];
        [self tabsDidReorder];
        // -applyTabOrder: moves each tab via -moveTabAtIndex:toIndex:, whose
        // animated -update:YES starts the slide from the cells' current positions
        // -- which -restoreDraggedGroupToSource had just reset to the group's
        // ORIGINAL slot. That makes the group visibly flip back to where it
        // started and then animate to the drop location. Cancel the animation and
        // lay out the final order in one shot so it simply appears where dropped.
        [self->_contentView.tabBarControl updateWithoutAnimation];
    }];
    // Re-establish the invariant and re-push the model's collapsed flags to the
    // cells (relaid out during the drag).
    [self settleTabGroupCollapsedStateAfterReorder];
}

// If `groupID` is a sub-group and `tabs` are exactly its tabs, its parent's
// id; else nil. Dragging a sub-group's chip moves just the sub-group, even when
// it is its parent's only content: the parent then dissolves, as it does for a
// drop outside the parent in the same window. Dragging the parent's chip moves
// both. The tabs alone can't tell these apart when the parent's only content
// is one sub-group, so the caller says which group is moving.
- (NSString *)parentIDOfSubgroup:(NSString *)groupID tabs:(NSArray<PTYTab *> *)tabs {
    NSString *parentID = tabs.firstObject.tabGroupParentID;
    if (groupID.length == 0 || parentID.length == 0) {
        return nil;
    }
    for (PTYTab *tab in tabs) {
        if (![tab.tabGroupID isEqualToString:groupID] || ![tab.tabGroupParentID isEqualToString:parentID]) {
            return nil;
        }
    }
    return parentID;
}

// A sub-group leaving its window (moved or torn off) leaves its parent behind,
// so it becomes a top-level group.
- (void)detachSubgroup:(NSString *)groupID tabsLeavingWindow:(NSArray<PTYTab *> *)tabs {
    if (![self parentIDOfSubgroup:groupID tabs:tabs]) {
        return;
    }
    for (PTYTab *tab in tabs) {
        [tab clearTabGroupParent];
    }
}

- (void)tabView:(NSTabView*)aTabView
    dropGroupWithID:(NSString *)groupID
            members:(NSArray<NSTabViewItem *> *)members
           inTabBar:(PSMTabBarControl *)destTabBar
  beforeTabViewItem:(NSTabViewItem *)anchor
      parentGroupID:(NSString *)parentGroupID {
    if (_layoutLocked || members.count == 0) {
        return;
    }
    NSMutableArray<PTYTab *> *tabs = [NSMutableArray arrayWithCapacity:members.count];
    for (NSTabViewItem *item in members) {
        PTYTab *tab = [item identifier];
        if (tab) {
            [tabs addObject:tab];
        }
    }
    if (tabs.count == 0) {
        return;
    }
    PseudoTerminal *dest = [self terminalForTabBar:destTabBar];
    if (!dest) {
        return;
    }
    // A search hides tabs, so where a drop lands among them is unclear.
    if ([self isSearchingTabBar] || [dest isSearchingTabBar]) {
        return;
    }
    if ([dest tabBarIsSorted]) {
        if (dest == self) {
            // Can't be reordered among tabs shown out of the window's order.
            return;
        }
        // It goes last, as a single tab does
        // (-didDonateTab:toWindowController:joiningGroupWithID:), and with
        // its parent's tabs if it nests in a group the bar shows. With
        // sections, what it was dropped inside is a section, not a group to
        // nest under.
        anchor = nil;
        if ([dest tabBarHidesTabGroups]) {
            parentGroupID = nil;
        }
    }
    if (dest == self) {
        // Dropped inside a top-level group (possibly its current parent), the
        // group becomes that group's sub-group. A sub-group dropped outside
        // every group becomes top-level; a plain reorder would leave its parent
        // set and the canonical order would snap it back into the parent. The
        // tab bar decided this with the chips in view, which tab order alone
        // can't reproduce (e.g. a drop right after the parent's chip).
        // Ask about the dragged group, not the first tab: a parent's first
        // tab may be in one of its sub-groups.
        const BOOL draggedSubgroup = ([self parentIDOfSubgroup:groupID tabs:tabs] != nil);
        if (parentGroupID.length > 0 || draggedSubgroup) {
            [self moveTabGroup:groupID
                      toParent:(parentGroupID.length > 0 ? parentGroupID : nil)
                         order:[self tabOrderMovingTabs:tabs beforeTabViewItem:anchor]];
            return;
        }
        [self reorderGroupTabs:tabs beforeTabViewItem:anchor];
        return;
    }
    NSInteger index = anchor ? [dest->_contentView.tabView indexOfTabViewItem:anchor] : [dest numberOfTabs];
    if (index == NSNotFound) {
        index = [dest numberOfTabs];
    }
    [self moveTabGroup:groupID members:tabs toTerminal:dest atIndex:index parentGroupID:parentGroupID];
}

- (void)tabView:(NSTabView*)aTabView
    tearOffGroupWithID:(NSString *)groupID
               members:(NSArray<NSTabViewItem *> *)members
         atScreenPoint:(NSPoint)screenPoint {
    if (_layoutLocked || members.count == 0 || [self isSearchingTabBar]) {
        return;
    }
    NSMutableArray<PTYTab *> *tabs = [NSMutableArray arrayWithCapacity:members.count];
    for (NSTabViewItem *item in members) {
        PTYTab *tab = [item identifier];
        if (tab) {
            [tabs addObject:tab];
        }
    }
    if (tabs.count == 0) {
        return;
    }
    [self tearOffTabGroup:groupID members:tabs atScreenPoint:screenPoint];
}

// A non-empty `parentGroupID` names a top-level group in `dest` that the
// moved group becomes a sub-group of, where it was dropped.
- (void)moveTabGroup:(NSString *)movedGroupID
             members:(NSArray<PTYTab *> *)tabs
          toTerminal:(PseudoTerminal *)dest
             atIndex:(NSInteger)dropIndex
       parentGroupID:(NSString *)parentGroupID {
    if (dest == self || dest == nil) {
        return;
    }
    [self detachSubgroup:movedGroupID tabsLeavingWindow:tabs];
    // The group's definition (name/color/collapsed) rides each member tab, so it
    // travels to `dest` automatically; dest derives its group chip from the moved
    // tabs. The collapsed flag rides the tabs too, so suppress auto-expand across
    // the inserts (which auto-select each member) to keep the model correct, then
    // settle from the model on `dest`.
    // -insertTab: auto-selects each inserted member, so after the loop dest's
    // active tab is the last moved member. If that member is hidden (its group,
    // or a collapsed sub-group of it, is collapsed) that violates the invariant
    // that the active tab is visible. Then select the first visible moved tab so
    // the drop still takes focus, or, when the whole group is collapsed, restore
    // dest's real selection, keeping that window's focus and the group collapsed.
    // With nesting, members can differ in visibility, so no single member stands
    // for the group.
    const BOOL lastMovedTabIsHidden = tabs.lastObject.tabGroupHidden;
    PTYTab *firstVisibleMovedTab = nil;
    for (PTYTab *tab in tabs) {
        if (!tab.tabGroupHidden) {
            firstVisibleMovedTab = tab;
            break;
        }
    }
    NSTabViewItem *destSelectedItem = dest.tabView.selectedTabViewItem;
    const int startIndex = (dropIndex >= 0 && dropIndex <= [dest numberOfTabs]) ? (int)dropIndex : [dest numberOfTabs];
    // Suppress on `dest`: it is dest's -didSelectTabViewItem: that fires as each
    // member is inserted and selected there.
    [dest performWithTabGroupAutoExpandSuppressed:^{
        int index = startIndex;
        for (PTYTab *tab in tabs) {
            NSTabViewItem *item = tab.tabViewItem;
            [item retain];
            [self->_contentView.tabView removeTabViewItem:item];
            [dest insertTab:tab atIndex:index++];
            [item release];
        }
    }];
    if (lastMovedTabIsHidden) {
        if (firstVisibleMovedTab) {
            [dest.tabView selectTabViewItem:firstVisibleMovedTab.tabViewItem];
        } else if (destSelectedItem && [dest.tabView.tabViewItems containsObject:destSelectedItem]) {
            [dest.tabView selectTabViewItem:destSelectedItem];
        }
    }
    if (parentGroupID.length > 0 && movedGroupID.length > 0) {
        // Nest before dest canonicalizes its order. Until then the group sits
        // where it was dropped; as a top-level group inside the parent's run,
        // canonicalizing would push it past the parent's last tab.
        [dest moveTabGroup:movedGroupID toParent:parentGroupID order:[dest tabs]];
    }
    [dest fitWindowToTabs];
    [[dest window] makeKeyAndOrderFront:nil];
    [dest tabsDidReorder];
    // Re-establish the invariant and re-push the model's collapsed flags on dest.
    // With dest's own selection restored above, a collapsed group stays collapsed.
    [dest settleTabGroupCollapsedStateAfterReorder];
    // Inserting the members one at a time animated the destination through each
    // intermediate tab count (existing tab ballooning, group tabs popping in).
    // Snap straight to the final layout so the group simply fills the drop gap.
    [dest->_contentView.tabBarControl updateWithoutAnimation];
    // Moving the whole group out can empty this window; close it rather than
    // leaving a tabless window behind.
    if ([self numberOfTabs] == 0) {
        [[self window] close];
        return;
    }
    [self tabsDidReorder];
}

- (void)tearOffTabGroup:(NSString *)groupID
                members:(NSArray<PTYTab *> *)tabs
          atScreenPoint:(NSPoint)screenPoint {
    PTYTab *first = tabs.firstObject;
    // Decide now, while all of `tabs` are still here, but detach only once the
    // new window exists. Detaching first would leave a sub-group as a top-level
    // group in the middle of its parent if creating the window failed.
    const BOOL leavesParent = ([self parentIDOfSubgroup:groupID tabs:tabs] != nil);
    // -it_moveTabToNewWindow:ungroup: creates the window and moves the first
    // tab; it refuses when this window has fewer than two tabs (nothing to
    // tear off). ungroup:NO because this IS a whole-group move: the definition
    // rides each tab, so it comes along with `first` and the rest; the new
    // window derives the chip from them, no registry copy.
    PseudoTerminal *dest = [self it_moveTabToNewWindow:first ungroup:NO];
    if (!dest) {
        return;
    }
    if (leavesParent) {
        for (PTYTab *tab in tabs) {
            [tab clearTabGroupParent];
        }
    }
    // Suppress auto-expand on `dest` across the inserts (each auto-selects there);
    // the torn-off group is the whole new window, so it settles expanded anyway,
    // but this keeps the model consistent through the batch.
    [dest performWithTabGroupAutoExpandSuppressed:^{
        int index = 1;
        for (NSInteger i = 1; i < (NSInteger)tabs.count; i++) {
            PTYTab *tab = tabs[i];
            NSTabViewItem *item = tab.tabViewItem;
            [item retain];
            [self->_contentView.tabView removeTabViewItem:item];
            [dest insertTab:tab atIndex:index++];
            [item release];
        }
    }];
    [dest fitWindowToTabs];
    // Place the new window at the drop location (it_moveTabToNewWindow puts it at
    // a fixed offset, which is the menu-action behavior, not a drag's).
    [[dest window] setFrameTopLeftPoint:screenPoint];
    [dest tabsDidReorder];
    // The torn-off group is the whole new window, so the invariant forces it
    // expanded (its members hold the active tab); this settle also re-derives the
    // chip and cancels the per-insert add animation, so the window's first drawn
    // frame is the final group (chip + all members) rather than a single wide tab.
    [dest settleTabGroupCollapsedStateAfterReorder];
    // Tearing off the whole group can empty this window; close it rather than
    // leaving a tabless window behind.
    if ([self numberOfTabs] == 0) {
        [[self window] close];
        return;
    }
    [self tabsDidReorder];
}

// Moves `tab` to the end of the window's order, or as near it as pinning
// allows, in one move.
- (void)moveTabToEndOfWindowOrder:(PTYTab *)tab {
    NSMutableArray<PTYTab *> *order = [[self.tabs mutableCopy] autorelease];
    const NSUInteger from = [order indexOfObject:tab];
    if (from == NSNotFound) {
        return;
    }
    [order removeObjectAtIndex:from];
    [order addObject:tab];
    const NSUInteger to = [[self canonicalTabOrderFor:order] indexOfObject:tab];
    if (to != from) {
        [_contentView.tabBarControl moveTabAtIndex:from toIndex:to];
    }
}

- (void)didDonateTab:(PTYTab *)aTab
    toWindowController:(PseudoTerminal *)term
    joiningGroupWithID:(NSString *)groupID {
    [self didDonateTab:aTab toWindowController:term joiningGroupWithID:groupID placedInDisplayOrder:NO];
}

// `placedInDisplayOrder` is YES when the tab was put where it was dropped
// among the tabs the destination's bar shows, which in a sorted bar is not
// the window's order. NO means the caller chose its place in the window's
// order, as a script reordering tabs does.
- (void)didDonateTab:(PTYTab *)aTab
    toWindowController:(PseudoTerminal *)term
    joiningGroupWithID:(NSString *)groupID
  placedInDisplayOrder:(BOOL)placedInDisplayOrder {
    if ([term numberOfTabs] == 1) {
        [term fitWindowToTabs];
    } else {
        [term fitTabToWindow:aTab];
    }
    [self setNeedsUpdateTabObjectCounts:YES];

    // The tab now lives in `term`; resolve its group membership from where it
    // landed and push it (which re-derives the group chips) BEFORE the
    // synchronous -display below. The drag stripped chips for its index math, so
    // drawing before this re-derivation would flash the chip away. A single
    // tab dragged to another window keeps membership only when it lands inside
    // a group's bracket there; otherwise the resolver clears it (so a member
    // leaves its group behind, and a one-tab group's sole member dissolves its
    // group). Only whole-group (chip) drags move a group between windows.
    [term resolveDroppedTabGroupMembership:aTab
                         insideGroupWithID:groupID
                      placedInDisplayOrder:placedInDisplayOrder];
    if (placedInDisplayOrder && term != self && [term tabBarIsSorted]) {
        // Where it was dropped among tabs shown out of the window's order
        // means nothing in the window, so it goes last, as a new tab would,
        // or last in the group it joined. The bar shows it in its section or
        // group. After its group is resolved, so that a group it left can't
        // hold it back and one it joined can take it.
        [term moveTabToEndOfWindowOrder:aTab];
    }
    // Dropped into a searching bar, it might not match; end the search so
    // the user sees where it landed.
    [term endTabBarSearchForArrivingTab];
    if (term != self) {
        // Keep the destination's groups whole: a tab dropped among a group's
        // hidden tabs, which it didn't join, moves out of the group's run.
        // (The source is tidied at the end, below.)
        [term tabsDidReorder];
    }
    [term updateTabGroups];
    [term relayoutTabGroupChipsSynchronously];

    // In fullscreen mode reordering the tabs causes the tabview not to be displayed properly.
    // This seems to fix it.
    [_contentView.tabView display];

    for (PTYSession* aSession in [aTab sessions]) {
        [aSession setIgnoreResizeNotifications:NO];
    }
    [self tabsDidReorder];
}

- (void)tabView:(NSTabView *)aTabView closeWindowForLastTabViewItem:(NSTabViewItem *)tabViewItem
{
    //NSLog(@"closeWindowForLastTabViewItem: %@", [tabViewItem label]);
    [[self window] close];
}

- (NSImage *)imageFromSelectedTabView:(NSTabView *)aTabView
                          tabViewItem:(NSTabViewItem *)tabViewItem {
    NSView *tabRootView = [tabViewItem view];

    NSRect contentFrame;
    NSRect viewRect;
    contentFrame = viewRect = [tabRootView frame];
    switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
        case PSMTab_LeftTab:
        case PSMTab_RightTab:
            contentFrame.size.width += _contentView.leftTabBarWidth;
            break;

        case PSMTab_TopTab:
        case PSMTab_BottomTab:
            contentFrame.size.height += _contentView.tabBarControl.height;
            break;
    }

    // Grabs whole tabview image.
    NSImage *viewImage = [[[NSImage alloc] initWithSize:contentFrame.size] autorelease];

    PTYTab *tab = tabViewItem.identifier;
    [tab bounceMetal];

    NSImage *tabViewImage = [tabRootView it_snapshot];

    [viewImage lockFocus];
    switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
        case PSMTab_LeftTab:
            viewRect.origin.x += _contentView.leftTabBarWidth;
            viewRect.size.width -= _contentView.leftTabBarWidth;
            break;

        case PSMTab_RightTab:
            viewRect.size.width -= _contentView.leftTabBarWidth;
            break;

        case PSMTab_TopTab:
            break;

        case PSMTab_BottomTab:
            viewRect.origin.y += _contentView.tabBarControl.height;
            break;
    }

    [tabViewImage drawAtPoint:viewRect.origin
                     fromRect:NSZeroRect
                    operation:NSCompositingOperationSourceOver
                     fraction:1.0];
    [viewImage unlockFocus];

    return viewImage;
}

- (NSImage *)imageFromNonSelectedTabViewItem:(NSTabViewItem *)tabViewItem {
    NSImage *viewImage = [[tabViewItem identifier] image:YES];
    return viewImage;
}

- (BOOL)tabViewDragShouldExitWindow:(NSTabView *)tabView {
    return [iTermAdvancedSettingsModel allowDragOfTabIntoNewWindow];
}

- (NSImage *)tabView:(NSTabView *)aTabView
 imageForTabViewItem:(NSTabViewItem *)tabViewItem
           styleMask:(NSWindowStyleMask *)styleMask {
    *styleMask = self.window.styleMask;

    NSImage *viewImage;
    if (tabViewItem == [aTabView selectedTabViewItem]) {
        viewImage = [self imageFromSelectedTabView:aTabView tabViewItem:tabViewItem];
    } else {
        viewImage = [self imageFromNonSelectedTabViewItem:tabViewItem];
    }

    return viewImage;
}

- (BOOL)useSeparateStatusbarsPerPane {
    if (![iTermPreferences boolForKey:kPreferenceKeySeparateStatusBarsPerPane]) {
        return NO;
    }
    if (self.currentTab.tmuxTab) {
        return NO;
    }
    return YES;
}

- (void)tabViewDidChangeNumberOfTabViewItems:(NSTabView *)tabView {
    PtyLog(@"%s(%d):-[PseudoTerminal tabViewDidChangeNumberOfTabViewItems]", __FILE__, __LINE__);
    if (self.swipeIdentifier) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSwipeHandlerCancelSwipe
                                                            object:self.swipeIdentifier];
    }
    for (PTYSession* session in [self allSessions]) {
        [session setIgnoreResizeNotifications:NO];
    }
    [self adoptTabContentProfileFromFirstSessionIfNeeded];
    [[NSNotificationCenter defaultCenter] postNotificationName:PTYSessionsMayHaveBecomeFindableNotification
                                                        object:nil
                                                      userInfo:@{ PTYSessionsMayHaveBecomeFindableSessionsKey: [self allSessions] }];

    const BOOL willShowTabBar = ([iTermPreferences boolForKey:kPreferenceKeyHideTabBar] &&
                                 [_contentView.tabView numberOfTabViewItems] > 1 &&
                                 ([_contentView.tabBarControl isHidden] || [self rootTerminalViewShouldLeaveEmptyAreaAtTop]));
    const BOOL willHideTabBar = ([iTermPreferences boolForKey:kPreferenceKeyHideTabBar] &&
                                 [_contentView.tabView numberOfTabViewItems] == 1 &&
                                 !([_contentView.tabBarControl isHidden] || [self rootTerminalViewShouldLeaveEmptyAreaAtTop]));
    // check window size in case tabs have to be hidden or shown
    if (([_contentView.tabView numberOfTabViewItems] == 1) ||  // just decreased to 1 or increased above 1 and is hidden
        willShowTabBar) {
        // Need to change the visibility status of the tab bar control.
        PtyLog(@"tabViewDidChangeNumberOfTabViewItems - calling fitWindowToTab");

        NSTabViewItem *tabViewItem = [[_contentView.tabView tabViewItems] objectAtIndex:0];
        PTYTab *firstTab = [tabViewItem identifier];

        NSPoint originalOrigin = self.window.frame.origin;
        if (wasDraggedFromAnotherWindow_) {
            // A tab was just dragged out of another window's tabbar into its own window.
            // When this happens, it loses its size. This is our only chance to resize it.
            // So we put it in a mode where it will resize to its "ideal" size instead of
            // its incorrect current size.
            [firstTab setReportIdealSizeAsCurrent:YES];

            // Update visibility of title bars.
            const BOOL perPaneTitleBarEnabled = [iTermPreferences boolForKey:kPreferenceKeyShowPaneTitles];
            const BOOL forcePerPaneTitleBar = perPaneTitleBarEnabled && [iTermPreferences boolForKey:kPreferenceKeyShowPaneTitlesEvenIfOnlyOnePane];
            const BOOL statusBarsOnTop = ([iTermPreferences unsignedIntegerForKey:kPreferenceKeyStatusBarPosition] == iTermStatusBarPositionTop);
            const BOOL perPaneStatusBars = [self useSeparateStatusbarsPerPane];
            // A floating pane always has a title bar. Tiled panes count only tiled panes.
            const BOOL haveMultipleSessions = firstTab.tiledSessions.count > 1;
            NSArray<PTYSession *> *floatingSessions = firstTab.floatingSessions;
            for (PTYSession *session in firstTab.sessions) {
                const BOOL sessionHasStatusBar = [iTermProfilePreferences boolForKey:KEY_SHOW_STATUS_BAR inProfile:session.profile];
                const BOOL showTitleBar = ([floatingSessions containsObject:session] ||
                                           forcePerPaneTitleBar ||
                                           (perPaneTitleBarEnabled && (firstTab.isMaximized || haveMultipleSessions)));
                const BOOL showTopStatusBar = statusBarsOnTop && perPaneStatusBars && sessionHasStatusBar;
                [[session view] setShowTitle:showTitleBar || showTopStatusBar adjustScrollView:YES];
            }
        }
        // In case the tab bar will go away
        [_contentView invalidateAutomaticTabBarBackingHiding];

        const PSMTabPosition tabPosition = [iTermPreferences intForKey:kPreferenceKeyTabPosition];
        if (willShowTabBar && (tabPosition == PSMTab_LeftTab || tabPosition == PSMTab_RightTab)) {
            [_contentView willShowTabBar];
        }
        const BOOL wouldCauseExcursion = willShowTabBar && [self fittingWindowToTabsWouldCauseExcursion];
        const BOOL actuallyPreserve = [self shouldPreserveWindowSizeWhenShowingTabBar:willShowTabBar
                                                                        hidingTabBar:willHideTabBar
                                                                 wouldCauseExcursion:wouldCauseExcursion];
        const BOOL shouldResizeWindow = _windowNeedsInitialSize || !actuallyPreserve;

        if (shouldResizeWindow) {
            const BOOL neededInitialSize = _windowNeedsInitialSize;
            const NSRect frameBefore = self.window.frame;
            if (_windowNeedsInitialSize) {
                RLog(@"Perform initial fitWindowToTabs");
            }
            RLog(@"tabViewDidChangeNumberOfTabViewItems: tmuxOriginatedResizeInProgress=%d window frame before=%@",
                 tmuxOriginatedResizeInProgress_, NSStringFromRect(self.window.frame));
            // Always use lazyFitWindowToTabs here. It falls back to fitWindowToTabs when
            // no tmux tabs are present, and avoids sub-cell shrinkage when there are tmux
            // tabs — even when tmuxOriginatedResizeInProgress_ is 0 (e.g., when the
            // pre-tmux session is buried after tmux init completes). Issue 9480.
            [self lazyFitWindowToTabs];
            const NSRect frameAfter = self.window.frame;
            RLog(@"tabViewDidChangeNumberOfTabViewItems: window frame after=%@", NSStringFromRect(frameAfter));
            if (NSEqualRects(frameBefore, frameAfter) && neededInitialSize) {
                // If the initial window frame happened to exactly equal the fitWindowToTabs size
                // the session will remain at its initial size specified by its profile. It's
                // necessary to call fitTabsToWindow once during window creation, and this is where
                // it happens. This is easy to reproduce with the maximized window style in the
                // Minimal theme.
                [self fitTabsToWindow];
            }
        } else {
            [self didPreserveWindowSizeWhenShowingTabBar:willShowTabBar
                                            hidingTabBar:willHideTabBar
                                     wouldCauseExcursion:wouldCauseExcursion];
        }
        // May need to enter or exit being a titlebar accessory if its visibility changed.
        [self updateTabBarControlIsTitlebarAccessory];
        RLog(@"After updateTabBarControlIsTitlebarAccessory with %ld tabs: tabBarControl.hidden=%@ alpha=%@ frame=%@",
             (long)_contentView.tabView.numberOfTabViewItems,
             @(_contentView.tabBarControl.isHidden),
             @(_contentView.tabBarControl.alphaValue),
             NSStringFromRect(_contentView.tabBarControl.frame));
        DLog(@"View hierarchy after tab count change:\n%@", [_contentView.tabBarControl.window.contentView iterm_recursiveDescription]);

        [self repositionWidgets];
        [self notifyTmuxOfWindowResize];
        if (wasDraggedFromAnotherWindow_) {
            wasDraggedFromAnotherWindow_ = NO;
            [firstTab setReportIdealSizeAsCurrent:NO];

            // fitWindowToTabs will detect the window changed sizes and do a bogus move of it in this case.
            switch (self.windowType) {
                case WINDOW_TYPE_NORMAL:
                case WINDOW_TYPE_COMPACT:
                case WINDOW_TYPE_NO_TITLE_BAR:
                case WINDOW_TYPE_ACCESSORY:
                    [[self window] setFrameOrigin:originalOrigin];
                    break;
                case WINDOW_TYPE_BOTTOM_CELLS:
                case WINDOW_TYPE_RIGHT_CELLS:
                case WINDOW_TYPE_LEFT_CELLS:
                case WINDOW_TYPE_TOP_CELLS:
                case WINDOW_TYPE_CENTERED:
                case WINDOW_TYPE_COMPACT_CENTERED:
                case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
                case WINDOW_TYPE_BOTTOM_PERCENTAGE:
                case WINDOW_TYPE_RIGHT_PERCENTAGE:
                case WINDOW_TYPE_LEFT_PERCENTAGE:
                case WINDOW_TYPE_LION_FULL_SCREEN:
                case WINDOW_TYPE_TOP_PERCENTAGE:
                case WINDOW_TYPE_MAXIMIZED:
                case WINDOW_TYPE_COMPACT_MAXIMIZED:
                case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
                    break;
            }
        }
    }

    [self updateTabColors];
    [self updateSessionProgressBarVisibility];
    [self updateTabProgress];
    [self updateToolbeltAppearance];
    [self setNeedsUpdateTabObjectCounts:YES];
    [self updateTouchBarIfNeeded:NO];

    if (_contentView.tabView.numberOfTabViewItems == 1 &&
        _previousNumberOfTabs == 0 &&
        [iTermProfilePreferences boolForKey:KEY_OPEN_TOOLBELT inProfile:self.currentSession.profile] &&
        !_contentView.shouldShowToolbelt) {
        // This is the first tab of a new window. Open the toolbelt if that's what the profile
        // wants. You can't open the toolbelt until there is at least one session, so that's why
        // it's done here instead of in finishInitializationWithSmartLayout.
        [self toggleToolbeltVisibility:self];
    }

    _previousNumberOfTabs = _contentView.tabView.numberOfTabViewItems;

    [[NSNotificationCenter defaultCenter] postNotificationName: @"iTermNumberOfSessionsDidChange" object: self userInfo: nil];
    [self invalidateRestorableState];
    if ([iTermPreferences boolForKey:kPreferenceKeyHideTabBar] && (self.lionFullScreen || togglingLionFullScreen_)) {
        // Hiding tabbar in fullscreen on 10.14 is extra work because it's a titlebar accessory.
        [self updateTabBarStyle];
    }
}

// Decides whether showing or hiding the tab bar keeps the window's size (Settings > Appearance >
// Resizing > Preserve window size when tab bar shows or hides).
- (BOOL)shouldPreserveWindowSizeWhenShowingTabBar:(BOOL)showing
                                     hidingTabBar:(BOOL)hiding
                              wouldCauseExcursion:(BOOL)wouldCauseExcursion {
    const BOOL generallyPreserveWindowSize = [iTermPreferences boolForKey:kPreferenceKeyPreserveWindowSizeWhenTabBarVisibilityChanges];
    const BOOL preserveOnlyIfExcursion = [iTermPreferences boolForKey:kPreferenceKeyPreserveWindowSizeToKeepOnScreenWhenTabBarVisibilityChanges];
    const BOOL preserveDueToShowing = generallyPreserveWindowSize && (!preserveOnlyIfExcursion || wouldCauseExcursion);
    const BOOL preserveDueToHiding = hiding && _excursionPrevented;
    return preserveDueToHiding || preserveDueToShowing;
}

// Call after keeping the window's size because of
// -shouldPreserveWindowSizeWhenShowingTabBar:hidingTabBar:wouldCauseExcursion:.
- (void)didPreserveWindowSizeWhenShowingTabBar:(BOOL)showing
                                  hidingTabBar:(BOOL)hiding
                           wouldCauseExcursion:(BOOL)wouldCauseExcursion {
    const BOOL generallyPreserveWindowSize = [iTermPreferences boolForKey:kPreferenceKeyPreserveWindowSizeWhenTabBarVisibilityChanges];
    const BOOL preserveOnlyIfExcursion = [iTermPreferences boolForKey:kPreferenceKeyPreserveWindowSizeToKeepOnScreenWhenTabBarVisibilityChanges];
    if (showing && wouldCauseExcursion && generallyPreserveWindowSize && preserveOnlyIfExcursion) {
        RLog(@"Prevented due to excursion.");
        // Set this flag because if the tab bar goes away later we don't want it to shrink.
        _excursionPrevented = YES;
    } else if (hiding && _excursionPrevented) {
        _excursionPrevented = NO;
    }
}

- (BOOL)fittingWindowToTabsWouldCauseExcursion {
    return [self fittingWindowToFrameWouldCauseExcursion:[self frameFittingWindowToTabs]];
}

- (BOOL)fittingWindowToFrameWouldCauseExcursion:(NSRect)proposedFrame {
    if (isnan(proposedFrame.origin.x) ||
        isnan(proposedFrame.origin.y) ||
        isnan(proposedFrame.size.width) ||
        isnan(proposedFrame.size.height)) {
        return NO;
    }
    const NSRect screenFrame = self.window.screen.visibleFrame;
    RLog(@"Proposed frame is %@, current frame is %@, screen is %@ with visible frame %@",
         NSStringFromRect(proposedFrame),
         NSStringFromRect(self.window.frame),
         self.window.screen,
         NSStringFromRect(screenFrame));
    if (!NSContainsRect(screenFrame, self.window.frame)) {
        // Window didn't start in visible frame
        return NO;
    }
    if (NSContainsRect(screenFrame, proposedFrame)) {
        // End frame is in visible frame
        return NO;
    }

    RLog(@"Frame would leave the screen");
    return YES;
}

// A left or right tab bar runs top to bottom, so directional menu wording
// says “Below” where a horizontal tab bar says “to the Right”.
- (BOOL)tabBarIsVertical {
    const PSMTabPosition tabPosition = [iTermPreferences intForKey:kPreferenceKeyTabPosition];
    return tabPosition == PSMTab_LeftTab || tabPosition == PSMTab_RightTab;
}

// The appearance for context menus in the tab bar, which should match the
// window rather than the system when the two differ.
- (NSAppearance *)tabBarContextMenuAppearance {
    if (self.window.ptyWindow.it_terminalWindowUseMinimalStyle) {
        NSColor *bgColor = [self.window.ptyWindow it_terminalWindowDecorationBackgroundColor];
        NSAppearanceName appearanceName = bgColor.perceivedBrightness < 0.5 ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
        return [NSAppearance appearanceNamed:appearanceName];
    }
    return self.window.appearance;
}

- (NSMenu *)tabView:(NSTabView *)tabView menuForTabViewItem:(NSTabViewItem *)tabViewItem {
    NSMenu *rootMenu = [[[NSMenu alloc] init] autorelease];
    rootMenu.appearance = [self tabBarContextMenuAppearance];

    BOOL (^addSelect)(void) = ^{
        NSMenuItem *item;
        // Create a menu with a submenu to navigate between tabs if there are more than one
        if ([_contentView.tabView numberOfTabViewItems] > 1) {
            NSMenu *tabMenu = [[[NSMenu alloc] initWithTitle:@""] autorelease];
            NSUInteger count = 1;
            for (NSTabViewItem *aTabViewItem in [_contentView.tabView tabViewItems]) {
                NSString *title = [NSString stringWithFormat:@"%@ #%ld", [aTabViewItem label], (unsigned long)count++];
                item = [[[NSMenuItem alloc] initWithTitle:title
                                                   action:@selector(selectTab:)
                                            keyEquivalent:@""] autorelease];
                [item setRepresentedObject:[aTabViewItem identifier]];
                [item setTarget:_contentView.tabView];
                [tabMenu addItem:item];
            }

            [rootMenu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.Select", nil, [NSBundle mainBundle], @"Select", @"Select: the heading of the tab-selection submenu, and the item that opens it")
                                action:nil
                         keyEquivalent:@""];
            [rootMenu setSubmenu:tabMenu forItem:[rootMenu itemAtIndex:0]];
            [rootMenu addItem: [NSMenuItem separatorItem]];
            return YES;
        }
        return NO;
    };

    // add tasks
    BOOL (^addNewTab)(void) = ^{
        NSMenuItem *item;
        NSString *newTabTitle = [self tabBarIsVertical] ? NSLocalizedStringWithDefaultValue(@"PseudoTerminal.NewTabBelow", nil, [NSBundle mainBundle], @"New Tab Below", @"Menu item that creates a new tab below the current one, shown when the tab bar is vertical")
                                                        : NSLocalizedStringWithDefaultValue(@"PseudoTerminal.NewTabToTheRight", nil, [NSBundle mainBundle], @"New Tab to the Right", @"Menu item that creates a new tab to the right");
        item = [[[NSMenuItem alloc] initWithTitle:newTabTitle
                                           action:@selector(newTabToTheRight:)
                                    keyEquivalent:@""] autorelease];
        [item setRepresentedObject:tabViewItem];
        [rootMenu addItem:item];
        return YES;
    };

    BOOL (^addSeparator)(void) = ^{
        if (rootMenu.itemArray.count == 0 || rootMenu.itemArray.lastObject.isSeparatorItem) {
            return NO;
        }
        [rootMenu addItem: [NSMenuItem separatorItem]];
        return YES;
    };

    BOOL (^addRenameTab)(void) = ^{
        NSMenuItem *item;

        item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.RenameTab", nil, [NSBundle mainBundle], @"Rename Tab…", @"Menu item that renames a tab")
                                           action:@selector(renameTabContextualMenuAction:)
                                    keyEquivalent:@""] autorelease];
        [item setRepresentedObject:tabViewItem];
        [rootMenu addItem:item];
        return YES;
    };

    BOOL (^addEditSession)(void) = ^{
        NSMenuItem *item;

        item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.EditSession", nil, [NSBundle mainBundle], @"Edit Session…", @"Menu item that edits the session")
                                           action:@selector(editSession:)
                                    keyEquivalent:@""] autorelease];
        [item setRepresentedObject:tabViewItem];
        [rootMenu addItem:item];
        return YES;
    };

    PTYTab *theTab = [tabViewItem identifier];
    // Opened on one of several selected tabs: Close, Duplicate, Close Other
    // Tabs, Pin, Save as Window Arrangement, and Tab Color act on all of them.
    iTermTabSelectionTargets *selection = [self selectionTargetsForClickedTabViewItem:tabViewItem];
    NSArray<NSTabViewItem *> *selectedItems = selection ? [self tabViewItemsAtWindowIndexes:selection.indexes] : nil;
    const NSUInteger selectedCount = selection.indexes.count;

    BOOL (^addCloseTab)(void) = ^{
        NSMenuItem *item;

        if (selection) {
            item = [[[NSMenuItem alloc] initWithTitle:[NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseSelectedTabs", nil, [NSBundle mainBundle], @"Close %ld Tabs", @"Menu item in a tab’s context menu that closes all the selected tabs, shown when several tabs are selected. %ld is the number of selected tabs, always at least 2."), (long)selectedCount]
                                               action:@selector(closeSelectedTabs:)
                                        keyEquivalent:@""] autorelease];
            [item setRepresentedObject:selectedItems];
            [rootMenu addItem:item];
            return YES;
        }
        item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseTab", nil, [NSBundle mainBundle], @"Close Tab", @"Menu item that closes a tab")
                                           action:@selector(closeTabContextualMenuAction:)
                                    keyEquivalent:@""] autorelease];
        [item setRepresentedObject:tabViewItem];
        [rootMenu addItem:item];
        return YES;
    };

    BOOL (^addDuplicateTab)(void) = ^{
        NSMenuItem *item;
        if (selection) {
            if (!selection.canDuplicate) {
                return NO;
            }
            item = [[[NSMenuItem alloc] initWithTitle:[NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.DuplicateSelectedTabs", nil, [NSBundle mainBundle], @"Duplicate %ld Tabs", @"Menu item in a tab’s context menu that duplicates all the selected tabs, shown when several tabs are selected. %ld is the number of selected tabs, always at least 2."), (long)selectedCount]
                                               action:@selector(duplicateSelectedTabs:)
                                        keyEquivalent:@""] autorelease];
            [item setRepresentedObject:selectedItems];
            [rootMenu addItem:item];
            return YES;
        }
        if (![theTab isTmuxTab]) {
            item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.DuplicateTab", nil, [NSBundle mainBundle], @"Duplicate Tab", @"Menu item that duplicates a tab")
                                               action:@selector(duplicateTab:)
                                        keyEquivalent:@""] autorelease];
            [item setRepresentedObject:tabViewItem];
            [rootMenu addItem:item];
            return YES;
        }

        return NO;
    };

    BOOL (^addTabGroupItems)(void) = ^{
        return [self addTabGroupMenuItemsToMenu:rootMenu forTabViewItem:tabViewItem];
    };

    BOOL (^addSaveTabAsArrangement)(void) = ^{
        NSMenuItem *item;

        if (selection) {
            item = [[[NSMenuItem alloc] initWithTitle:[NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.SaveSelectedTabsAsArrangement", nil, [NSBundle mainBundle], @"Save %ld Tabs as Window Arrangement…", @"Menu item in a tab’s context menu that saves all the selected tabs as one window arrangement, after asking for its name. Shown when several tabs are selected. %ld is the number of selected tabs, always at least 2."), (long)selectedCount]
                                               action:@selector(saveSelectedTabsAsWindowArrangement:)
                                        keyEquivalent:@""] autorelease];
            [item setRepresentedObject:selectedItems];
            [rootMenu addItem:item];
            return YES;
        }
        item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.SaveTabAsArrangement", nil, [NSBundle mainBundle], @"Save Tab as Window Arrangement", @"Menu item that saves a tab as a window arrangement")
                                           action:@selector(saveTabAsWindowArrangement:)
                                    keyEquivalent:@""] autorelease];
        [item setRepresentedObject:tabViewItem];
        [rootMenu addItem:item];
        return YES;
    };

    BOOL (^addMoveToNewWindow)(void) = ^{
        NSMenuItem *item;

        // Opened on one of several selected tabs: offer to move them all. When
        // they can't move together (say a pinned tab is selected, or every
        // tab is) the item is disabled (see
        // -validateMoveSelectedTabsToNewWindowMenuItem:) rather than replaced
        // by moving this tab alone.
        if (selection) {
            iTermTabsToNewWindowPlan *plan = [self planForMovingTabsToNewWindow:[self tabsForTabViewItems:selectedItems]];
            item = [[[NSMenuItem alloc] initWithTitle:[self titleForMovingTabsToNewWindow:plan ? plan.indexes.count : selectedCount]
                                               action:@selector(moveSelectedTabsToNewWindow:)
                                        keyEquivalent:@""] autorelease];
            [item setRepresentedObject:selectedItems];
            [rootMenu addItem:item];
            return YES;
        }
        if ([_contentView.tabView numberOfTabViewItems] > 1 && !theTab.isPinned) {
            item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.MoveToNewWindow", nil, [NSBundle mainBundle], @"Move to New Window", @"Menu item that moves a tab to a new window")
                                               action:@selector(moveTabToNewWindowContextualMenuAction:)
                                        keyEquivalent:@""] autorelease];
            [item setRepresentedObject:tabViewItem];
            [rootMenu addItem:item];
            return YES;
        }
        return NO;
    };

    BOOL (^addCloseOthers)(void) = ^{
        NSMenuItem *item;

        // Check if there are unpinned tabs eligible for "Close Other" / "Close to the Right".
        BOOL hasUnpinnedOther = NO;
        BOOL hasUnpinnedToRight = NO;
        BOOL pastTarget = NO;
        for (PTYTab *t in self.tabs) {
            if (t == theTab) {
                pastTarget = YES;
                continue;
            }
            if (!t.isPinned) {
                hasUnpinnedOther = YES;
                if (pastTarget) {
                    hasUnpinnedToRight = YES;
                }
            }
        }

        BOOL added = NO;
        if (selection) {
            // Keeps every selected tab.
            hasUnpinnedOther = selection.otherIndexes.count > 0;
        }
        if (hasUnpinnedOther) {
            item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseOtherTabs", nil, [NSBundle mainBundle], @"Close Other Tabs", @"Menu item that closes every tab except the right-clicked tab, except the selected tabs when several are selected, or (in a tab group’s menu) except the group")
                                               action:selection ? @selector(closeTabsOutsideSelection:) : @selector(closeOtherTabs:)
                                        keyEquivalent:@""] autorelease];
            [item setRepresentedObject:selection ? selectedItems : tabViewItem];
            [rootMenu addItem:item];
            added = YES;
        }

        if (hasUnpinnedToRight) {
            NSString *title = [self tabBarIsVertical] ? NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseTabsBelow", nil, [NSBundle mainBundle], @"Close Tabs Below", @"Menu item that closes tabs below the current one")
                                                      : NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseTabsToTheRight", nil, [NSBundle mainBundle], @"Close Tabs to the Right", @"Menu item that closes tabs to the right");
            item = [[[NSMenuItem alloc] initWithTitle:title
                                               action:@selector(closeTabsToTheRight:)
                                        keyEquivalent:@""] autorelease];
            [item setRepresentedObject:tabViewItem];
            [rootMenu addItem:item];
            added = YES;
        }
        return added;
    };

    // pin/unpin tab (not available for tmux tabs)
    BOOL (^addPinUnpin)(void) = ^{
        NSMenuItem *item;
        if (selection) {
            if (!selection.canTogglePinned) {
                return NO;
            }
            NSString *title = (selection.pins
                               ? [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.PinSelectedTabs", nil, [NSBundle mainBundle], @"Pin %ld Tabs", @"Menu item in a tab’s context menu that pins the selected tabs, shown when several tabs are selected and the right-clicked tab isn’t pinned. %ld is the number of tabs it pins: the selected tabs that aren’t pinned yet, with the rest of their tab groups. At least 1."), (long)selection.pinChangeCount]
                               : [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.UnpinSelectedTabs", nil, [NSBundle mainBundle], @"Unpin %ld Tabs", @"Menu item in a tab’s context menu that unpins the selected tabs, shown when several tabs are selected and the right-clicked tab is pinned. %ld is the number of tabs it unpins: the selected tabs that are pinned, with the rest of their tab groups. At least 1."), (long)selection.pinChangeCount]);
            item = [[[NSMenuItem alloc] initWithTitle:title
                                               action:@selector(toggleSelectedTabsPinned:)
                                        keyEquivalent:@""] autorelease];
            [item setRepresentedObject:@{ @"tabs": selectedItems, @"clicked": tabViewItem }];
            [rootMenu addItem:item];
            return YES;
        }
        if (![theTab isTmuxTab]) {
            NSString *pinTitle = theTab.isPinned ? NSLocalizedStringWithDefaultValue(@"PseudoTerminal.UnpinTab", nil, [NSBundle mainBundle], @"Unpin Tab", @"Menu item that unpins a tab") : NSLocalizedStringWithDefaultValue(@"PseudoTerminal.PinTab", nil, [NSBundle mainBundle], @"Pin Tab", @"Menu item that pins a tab");
            item = [[[NSMenuItem alloc] initWithTitle:pinTitle
                                               action:@selector(togglePinTab:)
                                        keyEquivalent:@""] autorelease];
            [item setRepresentedObject:tabViewItem];
            [rootMenu addItem:item];
            return YES;
        }
        return NO;
    };

    // Shared with the session status tool. Only a tab with a status has
    // anything to snooze.
    BOOL (^addSnooze)(void) = ^{
        if (theTab.snoozableSessionIDs.count == 0) {
            return NO;
        }
        NSMenuItem *item = [iTermSnoozeMenu itemWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.SnoozeTab", nil, [NSBundle mainBundle], @"Snooze", @"Menu item in a tab's context menu that opens a submenu for snoozing the tab, until its status changes or for a fixed time. While snoozed, its status dims and it stops asking for attention. Shows a checkmark while snoozed.")
                                               sessionIDs:theTab.snoozableSessionIDs];
        [rootMenu addItem:item];
        return YES;
    };

    BOOL (^addTabColor)(void) = ^{
        NSMenuItem *item;

        NSSize tabColorViewSize = [ColorsMenuItemView preferredSize];
        ColorsMenuItemView *labelTrackView = [[[ColorsMenuItemView alloc]
                                               initWithFrame:NSMakeRect(0, 0, tabColorViewSize.width, tabColorViewSize.height)] autorelease];
        PTYTab *tab = [tabViewItem identifier];
        labelTrackView.currentColor = tab.activeSession.tabColor;
        labelTrackView.delegate = self;
        item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.TabColor", nil, [NSBundle mainBundle], @"Tab Color", @"Menu item that sets the color of a tab")
                                           action:@selector(changeTabColorToMenuAction:)
                                    keyEquivalent:@""] autorelease];
        [item setView:labelTrackView];
        // With a selection the color goes to every selected tab.
        [item setRepresentedObject:selection ? selectedItems : tabViewItem];
        // The picker's target (tab vs group) is captured when the picker actually
        // opens -- see colorsMenuItemViewDidRequestColorPicker -- not at menu build,
        // so an open color panel can't be retargeted by merely showing a menu.
        [rootMenu addItem:item];
        rootMenu.minimumWidth = tabColorViewSize.width;
        return YES;
    };

    // Invoke each section builder in order. These blocks capture locals
    // (self, tabViewItem, rootMenu), so they are stack blocks. Call them
    // directly while this frame is live; do NOT gather them into an
    // autoreleased NSArray first. Such an array outlives this frame, and when
    // it later drains, -[__NSArrayI dealloc] sends -release to each element --
    // by then the stack blocks' storage has been reused, so releasing the
    // dangling pointers crashes. (Blank lines group items the way the removed
    // array did, matching the separators.)
    addSelect();

    addSeparator();

    addRenameTab();
    addEditSession();

    addSeparator();

    addNewTab();
    addDuplicateTab();

    addSeparator();

    addCloseTab();
    addCloseOthers();

    addSeparator();

    addMoveToNewWindow();
    addPinUnpin();
    addSnooze();

    addSeparator();

    addTabGroupItems();

    addSeparator();

    addSaveTabAsArrangement();

    addSeparator();

    addTabColor();
    for (NSMenuItem *item in rootMenu.itemArray) {
        item.target = self;
    }

    return rootMenu;
}

- (PSMTabBarControl *)tabView:(NSTabView *)aTabView
    newTabBarForDraggedTabViewItem:(NSTabViewItem *)tabViewItem
                           atPoint:(NSPoint)point
{
    PTYTab *aTab = [tabViewItem identifier];
    if (aTab == nil) {
        return nil;
    }

    // A single tab dragged out of the tab bar becomes an ungrouped tab in its new
    // window. Only a whole-group tear-off (handled by tearOffGroupWithID:) preserves
    // group membership.
    if (aTab.tabGroupID != nil) {
        RLog(@"tabGroup: clearing group %@ from tab %@ torn off into a new window",
             aTab.tabGroupID, RLogRedact([tabViewItem label], @"[title]"));
        aTab.tabGroupID = nil;
        [self reconcileTabGroupDefinitionForTab:aTab];
    }

    NSWindowController<iTermWindowController> * term =
    [self terminalDraggedFromAnotherWindowAtPoint:point];
    switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
        case PSMTab_TopTab:
            switch ([term windowType]) {
                case WINDOW_TYPE_COMPACT:
                case WINDOW_TYPE_ACCESSORY:
                case WINDOW_TYPE_NORMAL: {
                    CGFloat contentHeight = [term.window contentRectForFrameRect:NSMakeRect(0, 0, 100, 100)].size.height;
                    CGFloat titleBarHeight = 100 - contentHeight;
                    point.y += titleBarHeight;

                    if ([iTermPreferences boolForKey:kPreferenceKeyHideTabBar]) {
                        point.y -= self.tabBarControl.frame.size.height;
                    }
                    [[term window] setFrameTopLeftPoint:point];
                    break;
                }
                case WINDOW_TYPE_NO_TITLE_BAR:
                    if ([iTermPreferences boolForKey:kPreferenceKeyHideTabBar]) {
                        point.y -= self.tabBarControl.frame.size.height;
                    }
                    [[term window] setFrameTopLeftPoint:point];
                    break;

                case WINDOW_TYPE_MAXIMIZED:
                case WINDOW_TYPE_COMPACT_MAXIMIZED:
                case WINDOW_TYPE_TOP_PERCENTAGE:
                case WINDOW_TYPE_LEFT_PERCENTAGE:
                case WINDOW_TYPE_RIGHT_PERCENTAGE:
                case WINDOW_TYPE_BOTTOM_PERCENTAGE:
                case WINDOW_TYPE_CENTERED:
                case WINDOW_TYPE_COMPACT_CENTERED:
                case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
                case WINDOW_TYPE_TOP_CELLS:
                case WINDOW_TYPE_LEFT_CELLS:
                case WINDOW_TYPE_RIGHT_CELLS:
                case WINDOW_TYPE_BOTTOM_CELLS:
                case WINDOW_TYPE_LION_FULL_SCREEN:
                case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
                    break;
            }
            break;

        case PSMTab_BottomTab:
            switch ([term windowType]) {
                case WINDOW_TYPE_NORMAL:
                case WINDOW_TYPE_ACCESSORY:
                case WINDOW_TYPE_COMPACT:
                case WINDOW_TYPE_NO_TITLE_BAR:
                    if (![iTermPreferences boolForKey:kPreferenceKeyHideTabBar]) {
                        point.y -= self.tabBarControl.frame.size.height;
                        [[term window] setFrameTopLeftPoint:point];
                    }
                    break;
                case WINDOW_TYPE_MAXIMIZED:
                case WINDOW_TYPE_COMPACT_MAXIMIZED:
                case WINDOW_TYPE_TOP_PERCENTAGE:
                case WINDOW_TYPE_LEFT_PERCENTAGE:
                case WINDOW_TYPE_RIGHT_PERCENTAGE:
                case WINDOW_TYPE_BOTTOM_PERCENTAGE:
                case WINDOW_TYPE_CENTERED:
                case WINDOW_TYPE_COMPACT_CENTERED:
                case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
                case WINDOW_TYPE_TOP_CELLS:
                case WINDOW_TYPE_LEFT_CELLS:
                case WINDOW_TYPE_RIGHT_CELLS:
                case WINDOW_TYPE_BOTTOM_CELLS:
                case WINDOW_TYPE_LION_FULL_SCREEN:
                case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
                    break;
            }
            break;

        case PSMTab_LeftTab:
        case PSMTab_RightTab:
            switch ([term windowType]) {
                case WINDOW_TYPE_COMPACT:
                case WINDOW_TYPE_NO_TITLE_BAR: {
                    [[term window] setFrameTopLeftPoint:point];
                    break;
                }

                case WINDOW_TYPE_ACCESSORY:
                case WINDOW_TYPE_NORMAL: {
                    CGFloat contentHeight = [term.window contentRectForFrameRect:NSMakeRect(0, 0, 100, 100)].size.height;
                    CGFloat titleBarHeight = 100 - contentHeight;
                    point.y += titleBarHeight;
                    [[term window] setFrameTopLeftPoint:point];
                    break;
                }
                case WINDOW_TYPE_MAXIMIZED:
                case WINDOW_TYPE_COMPACT_MAXIMIZED:
                case WINDOW_TYPE_TOP_PERCENTAGE:
                case WINDOW_TYPE_LEFT_PERCENTAGE:
                case WINDOW_TYPE_RIGHT_PERCENTAGE:
                case WINDOW_TYPE_BOTTOM_PERCENTAGE:
                case WINDOW_TYPE_CENTERED:
                case WINDOW_TYPE_COMPACT_CENTERED:
                case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
                case WINDOW_TYPE_TOP_CELLS:
                case WINDOW_TYPE_LEFT_CELLS:
                case WINDOW_TYPE_RIGHT_CELLS:
                case WINDOW_TYPE_BOTTOM_CELLS:
                case WINDOW_TYPE_LION_FULL_SCREEN:
                case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
                    break;
            }
            break;
    }

    return [term tabBarControl];
}

- (NSArray *)allowedDraggedTypesForTabView:(NSTabView *)aTabView {
    return @[ iTermMovePaneDragType ];
}

- (NSDragOperation)tabView:(NSTabView *)destinationTabView
    draggingEnteredTabBarForSender:(id<NSDraggingInfo>)draggingInfo {
    // A dropped pane becomes a tab where it's dropped, which is unclear with
    // tabs hidden or shown out of order, as for a dropped tab.
    if ([self isSearchingTabBar] || [self tabBarIsSorted]) {
        return NSDragOperationNone;
    }
    return NSDragOperationMove;
}

- (NSTabViewItem *)tabView:(NSTabView *)tabView unknownObjectWasDropped:(id<NSDraggingInfo>)sender
{
    MovePaneController *movePaneController = [MovePaneController sharedInstance];
    PTYSession *session = [movePaneController session];
    PTYTab *tab = [self tabForSession:session];
    BOOL tabSurvives = [[tab sessions] count] > 1;
    if ([session isTmuxClient] && tabSurvives) {
        // Cause the "normal" drop handle to do nothing.
        [[MovePaneController sharedInstance] clearSession];
        // Tell the server to move the pane into its own window and sets
        // an affinity to the destination window.
        [[session tmuxController] breakOutWindowPane:[session tmuxPane]
                                          toTabAside:self.terminalGuid];
        return nil;
    }
    PTYTab *tabToRemove = nil;
    if (tab.realParentWindow == self && tab.sessions.count == 1) {
        // This is an edge case brought to light in issue 4189. If you have a window with a single
        // tab and a single session and you drag the session (by holding cmd+opt+shift and dragging)
        // onto the tab bar, the window disappears. The bug describes a crash, but as of 2.9.20160107
        // it closes the window without crashing.
        //
        // The issue is that calling -removeAndClearSession closes the tab. That has a knock-on
        // effect of closing the window. In this case we must very delicately keep the tab alive
        // until the new tab has been added.
        //
        // We can't just do nothing in this case because if there are multiple tabs this is a valid
        // way to reorder tabs.
        tabToRemove = [[tab retain] autorelease];
        movePaneController.session = nil;
    } else {
        [movePaneController removeAndClearSession];
    }
    PTYTab *theTab = [[[PTYTab alloc] initWithSession:session parentWindow:self] autorelease];
    [theTab setActiveSession:session];
    theTab.delegate = self;
    NSTabViewItem *tabViewItem = [[[NSTabViewItem alloc] initWithIdentifier:(id)theTab] autorelease];
    [theTab setTabViewItem:tabViewItem];

    [theTab numberOfSessionsDidChange];
    [self saveTmuxWindowOrigins];

    if (tabToRemove) {
        [self.tabView removeTabViewItem:tabToRemove.tabViewItem];
    }

    return tabViewItem;
}

- (BOOL)tabView:(NSTabView *)tabView shouldAcceptDragFromSender:(id<NSDraggingInfo>)sender
{
    return ![self isSearchingTabBar] && ![self tabBarIsSorted];
}

- (NSString *)tabView:(NSTabView *)aTabView toolTipForTabViewItem:(NSTabViewItem *)aTabViewItem {
    if ([iTermAdvancedSettingsModel disableTabBarTooltips]) {
        return nil;
    }
    PTYSession *session = [[aTabViewItem identifier] activeSession];
    NSString *guid = session.profile[KEY_GUID];
    NSString *profileName = session.profile[KEY_NAME];
    if (guid) {
        Profile *profile = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
        if (!profile) {
            guid = session.profile[KEY_ORIGINAL_GUID];
            profile = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
        }
        if (profile[KEY_NAME]) {
            profileName = profile[KEY_NAME];
        }
    }
    return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.TabTooltip", nil, [NSBundle mainBundle], @"Name: %1$@\nProfile: %2$@\nCommand: %3$@", @"Tab tooltip; the three %@ are the tab name, profile name, and command"),
            [aTabViewItem.label removingHTMLFromTabTitleIfNeeded],
            profileName,
            [session.shell originalCommand] ?: NSLocalizedStringWithDefaultValue(@"PseudoTerminal.None", nil, [NSBundle mainBundle], @"None", @"Shown when there is no command")];
}

- (void)tabView:(NSTabView *)tabView doubleClickTabViewItem:(NSTabViewItem *)tabViewItem fromSelectionToggle:(BOOL)fromSelectionToggle {
    PTYTab *tab = [PTYTab castFrom:tabViewItem.identifier];
    if (!tab) {
        return;
    }
    // A Cmd-double-click keeps the tab selection and the tab on show, so it
    // edits the double-clicked tab where it is.
    if (!fromSelectionToggle) {
        [tabView selectTabViewItem:tabViewItem];
    }
    if ([iTermAdvancedSettingsModel doubleClickTabToEdit]) {
        [self openEditTabTitleWindowForTab:tab];
    }
}

- (IBAction)editTabTitle:(id)sender {
    // If the search hides the current tab, it ends on OK (see
    // -openEditTabTitleWindow), so Cancel keeps the query.
    [self openEditTabTitleWindow];
}

- (void)renameTabContextualMenuAction:(id)sender {
    NSTabViewItem *tabViewItem = [sender representedObject];
    PTYTab *tab = [PTYTab castFrom:tabViewItem.identifier];
    if (!tab || [self.tabs indexOfObject:tab] == NSNotFound) {
        // The tab closed while the menu was open.
        return;
    }
    // The title sheet edits the current tab, so make the clicked one current first.
    [_contentView.tabView selectTabViewItem:tabViewItem];
    [self openEditTabTitleWindow];
}

- (void)openEditTabTitleWindow {
    [self openEditTabTitleWindowForTab:self.currentTab];
}

- (void)openEditTabTitleWindowForTab:(PTYTab *)tab {
    NSTextField *titleTextField = [[[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 400, 24 * 3)] autorelease];
    // A sheet whose window closed never calls its completion, so drop any
    // delegate an earlier sheet left behind.
    [self releaseTabTitleTextFieldDelegate];
    _currentTabTitleTextFieldDelegate = [[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextTab]
                                                                                           passthrough:nil
                                                                                         functionsOnly:NO];
    titleTextField.delegate = _currentTabTitleTextFieldDelegate;
    _currentTabTitleTextFieldDelegate.canWarnAboutContextMistake = YES;
    _currentTabTitleTextFieldDelegate.contextMistakeText = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.TabTitleContextMistake", nil, [NSBundle mainBundle], @"This interpolated string is evaluated in the tab’s context, not the session’s context. To access variables in the current session, use currentSession.sessionVariableNameHere", @"Warning shown when a tab title interpolated string references session variables incorrectly");
    titleTextField.editable = YES;
    titleTextField.selectable = YES;
    titleTextField.stringValue = tab.variablesScope.tabTitleOverrideFormat ?: @"";

    iTermWarning *warning = [[[iTermWarning alloc] init] autorelease];
    warning.heading = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.SetTabTitle", nil, [NSBundle mainBundle], @"Set Tab Title", @"Title of the dialog for setting a tab title");
    warning.title = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.TabTitleHelp", nil, [NSBundle mainBundle], @"If this is empty, the tab takes the active session’s title. Variables and function calls enclosed in \\(…) will be replaced with their evaluation. This interpolated string is evaluated in the tab’s context.", @"Explanatory text in the set-tab-title dialog");
    warning.actionLabels = @[ iTermLocalizedOK(), iTermLocalizedCancel() ];
    warning.cancelLabel = iTermLocalizedCancel();
    warning.warningType = kiTermWarningTypePersistent;
    warning.accessory = titleTextField;
    warning.initialFirstResponder = titleTextField;
    warning.remoteInputs = @[ [iTermWarningRemoteInput textInputWithIdentifier:@"title"  // Localization unneeded
                                                                         label:nil
                                                                     textField:titleTextField] ];
    warning.window = self.window;
    warning.sessionGuid = tab.activeSession.guid;
    BOOL isDark;
    if ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle] == TAB_STYLE_MINIMAL) {
        isDark = self.minimalTabStyleBackgroundColor.isDark;
    } else {
        isDark = [self.window.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] == NSAppearanceNameDarkAqua;
    }
    warning.appearance = [NSAppearance appearanceNamed:isDark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    __weak __typeof(self) weakSelf = self;
    [NSApp activateIgnoringOtherApps:YES];
    [warning runModalAsync:^(iTermWarningSelection selection, iTermWarning *finishedWarning) {
        [weakSelf releaseTabTitleTextFieldDelegate];
        // Nothing to rename if the tab closed while the sheet was open.
        if (selection == kiTermWarningSelection0 && [weakSelf.tabs containsObject:tab]) {
            [titleTextField validateEditing];
            // Show the tab being renamed.
            [weakSelf endTabBarSearchIfTabIsHidden:tab];
            [weakSelf setTitle:titleTextField.stringValue ofTab:tab];
        }
    }];
}

- (void)releaseTabTitleTextFieldDelegate {
    [_currentTabTitleTextFieldDelegate release];
    _currentTabTitleTextFieldDelegate = nil;
}

- (void)setCurrentTabTitle:(NSString *)title {
    [self setTitle:title ofTab:self.currentTab];
}

- (void)setTitle:(NSString *)title ofTab:(PTYTab *)tab {
    // Only a real change to a shown tab: OK with the same title changes
    // nothing, so no new title would arrive to check.
    if (tab &&
        [self isSearchingTabBar] &&
        ![self tabIsHiddenByTabBarSearch:tab] &&
        ![title isEqualToString:tab.variablesScope.tabTitleOverrideFormat ?: @""] &&
        [self tabTitleFormat:title wouldChangeTitleOfTab:tab]) {
        _uniqueIdOfTabRenamedDuringSearch = tab.uniqueId;
        [_labelOfTabRenamedDuringSearch release];
        _labelOfTabRenamedDuringSearch = [tab.tabViewItem.label copy];
    }
    RLog(@"%@: Edit Tab Title sets tab title override", tab);
    [tab setTitleOverride:title];
}

// Whether `format` would give `tab` a different title, evaluated now. One that
// comes out the same changes no label, so no new title would arrive to check.
// A format that calls a function can't be evaluated right away, so it isn't
// checked.
- (BOOL)tabTitleFormat:(NSString *)format wouldChangeTitleOfTab:(PTYTab *)tab {
    if (format.length == 0) {
        // Clearing it: the session's title takes over, which can't be known
        // here, so assume it changes.
        return YES;
    }
    __block NSString *evaluated = nil;
    iTermExpressionEvaluator *evaluator =
        [[[iTermExpressionEvaluator alloc] initWithInterpolatedString:format
                                                                scope:tab.variablesScope] autorelease];
    // A zero timeout completes synchronously and makes no RPCs.
    [evaluator evaluateWithTimeout:0
                sideEffectsAllowed:NO
                        completion:^(iTermExpressionEvaluator *e) {
        evaluated = [[[NSString castFrom:e.value] retain] autorelease];
    }];
    return evaluated.length > 0 && ![evaluated isEqualToString:tab.title];
}

// The label of a tab the user renamed during a search arrived. If it doesn't
// match, end the search so the tab doesn't vanish from under them.
- (void)checkTabRenamedDuringSearch:(PTYTab *)tab {
    if (_uniqueIdOfTabRenamedDuringSearch == 0 || tab.uniqueId != _uniqueIdOfTabRenamedDuringSearch) {
        return;
    }
    if ([tab.tabViewItem.label isEqualToString:_labelOfTabRenamedDuringSearch]) {
        // Some other title update before the new title, which can take a
        // while to evaluate.
        return;
    }
    [self forgetTabRenamedDuringSearch];
    // The user's own rename goes by the new title, pointer or not. Only the
    // title: it stays in the snapshot with its other text as frozen, so other
    // changes to the tab wait like any other's.
    NSArray *frozen = _tabBarSearchTextSnapshot[@(tab.uniqueId)];
    if (frozen) {
        _tabBarSearchTextSnapshot[@(tab.uniqueId)] = @[ [self tabBarSearchRawTextsForTab:tab][0], frozen[1] ];
    }
    if ([self tabIsHiddenByTabBarSearch:tab]) {
        DLog(@"%@ stopped matching after the user renamed it; end the tab bar search", tab);
        [self clearTabBarSearch];
    }
}

- (void)tabViewDoubleClickTabBar:(NSTabView *)tabView {
    iTermApplicationDelegate *itad = [iTermApplication.sharedApplication delegate];
    // Note: this assume that self is the front window (it should be!). It is smart enough to create
    // a tmux tab if the user wants one (or ask if needed).
    [itad newSession:nil];
}

- (BOOL)tabViewShouldShowActivityIndicators:(NSTabView *)tabView {
    return ![iTermPreferences hideTabActivityIndicator];
}

- (void)tabView:(NSTabView *)tabView updateStateForTabViewItem:(NSTabViewItem *)tabViewItem {
    PTYTab *tab = tabViewItem.identifier;
    [_contentView.tabBarControl setIsProcessing:tab.isProcessing forTabWithIdentifier:tab];
    [_contentView.tabBarControl setProgress:(PSMProgress)tab.progress
                       forTabWithIdentifier:tab];
    [_contentView.tabBarControl setIcon:tab.icon forTabWithIdentifier:tab];
    [_contentView.tabBarControl setObjectCount:tab.objectCount forTabWithIdentifier:tab];
    [_contentView.tabBarControl setIsPinned:tab.isPinned forTabViewItem:tabViewItem];
}

// This updates the window's background color and title text color as well as the tab bar's color.
- (void)updateTabColors {
    for (PTYTab *aTab in [self tabs]) {
        NSTabViewItem *tabViewItem = [aTab tabViewItem];
        PTYSession *aSession = [aTab activeSession];
        NSColor *color = [aSession tabColor];
        [_contentView.tabBarControl setTabColor:color forTabViewItem:tabViewItem];
        if ([_contentView.tabView selectedTabViewItem] == tabViewItem) {
            NSColor* newTabColor = [_contentView.tabBarControl tabColorForTabViewItem:tabViewItem];
            if ([_contentView.tabView numberOfTabViewItems] == 1 &&
                [iTermPreferences boolForKey:kPreferenceKeyHideTabBar] &&
                newTabColor) {
                [self setBackgroundColor:newTabColor];

                [_contentView setColor:newTabColor];
            } else {
                [self setBackgroundColor:nil];
                [_contentView setColor:normalBackgroundColor];
            }
            for (PTYSession *session in aTab.sessions) {
                [session.view tabColorDidChange];
            }
        }
    }
    [_contentView updateTitleAndBorderViews];
    [self updateTabGroups];
}

// PSMTabGroupDataSource: the tab bar asks for a group's name/color by id at
// draw time. The definition lives on the member tabs (there is no registry),
// so answer from the first live tab carrying that id. Returns nil -- no chip --
// when no tab references it, so a group with no members is simply gone.
- (id<PSMTabGroup>)tabGroupWithIdentifier:(NSString *)identifier {
    if (identifier.length == 0) {
        return nil;
    }
    if ([iTermTabBarOrder isSectionIdentifier:identifier]) {
        iTermTabBarOrderSection *section = _tabBarOrderSections[identifier];
        if (!section) {
            return nil;
        }
        iTermTabGroup *group = [[[iTermTabGroup alloc] initWithUniqueIdentifier:identifier
                                                                           name:section.name
                                                                          color:[NSColor systemGrayColor]
                                                               parentIdentifier:nil] autorelease];
        group.toolTip = section.toolTip;
        group.isSectionHeading = YES;
        group.detail = section.detail;
        return group;
    }
    // A parent group may have no direct members; its definition then rides its
    // sub-groups' tabs (as their parent), so any tab inside it can answer.
    for (PTYTab *aTab in [self tabs]) {
        if ([aTab isInTabGroup:identifier]) {
            NSString *parentID = [aTab.tabGroupID isEqualToString:identifier] ? aTab.tabGroupParentID : nil;
            return [[[iTermTabGroup alloc] initWithUniqueIdentifier:identifier
                                                               name:([aTab nameOfTabGroup:identifier] ?: @"")
                                                              color:([aTab colorOfTabGroup:identifier] ?: [NSColor systemBlueColor])
                                                   parentIdentifier:parentID] autorelease];
        }
    }
    return nil;
}

// PSMTabGroupDataSource: the icon a collapsed group's chip shows in place of its
// hidden members' icons. It is the icon of the member that most needs attention,
// ranked by iTermTabGroupAttention.
- (NSImage *)tabGroupAttentionImageWithIdentifier:(NSString *)identifier {
    if (identifier.length == 0) {
        return nil;
    }
    NSMutableArray<PTYTab *> *members = [NSMutableArray array];
    NSMutableArray<iTermTabAttentionCandidate *> *candidates = [NSMutableArray array];
    for (PTYTab *aTab in [self tabs]) {
        if ([aTab.tabGroupID isEqualToString:identifier]) {
            [members addObject:aTab];
            [candidates addObject:aTab.attentionCandidate];
        }
    }
    iTermTabGroupAttentionResult *result = [iTermTabGroupAttention mostUrgent:candidates];
    if (!result) {
        return nil;
    }
    if (result.kind == iTermTabIconKindBell) {
        // The member may show a different icon, as when it died after ringing.
        return [PTYTab bellImage];
    }
    if (result.kind == iTermTabIconKindDead) {
        // A snoozed member shows its moon even after it dies.
        return [PTYTab deadImageWithAppearance:self.window.effectiveAppearance];
    }
    return members[result.index].icon;
}

// PSMTabGroupDataSource
- (BOOL)tabGroupsShowRichContent {
    return [iTermTabGroupContent showsRichContentWithConfiguration:self.tabContentConfiguration];
}

// PSMTabGroupDataSource
- (NSArray<PSMTabRichLine *> *)tabGroupRichLinesForSizing {
    // Measuring tabs asks often, and the answer depends only on the settings.
    if (!_tabGroupSizingLinesValid) {
        [_tabGroupSizingLines release];
        _tabGroupSizingLines = [[iTermTabGroupContent sizingLinesWithConfiguration:self.tabContentConfiguration] copy];
        _tabGroupSizingLinesValid = YES;
    }
    return _tabGroupSizingLines;
}

// PSMTabGroupDataSource: the members' rich content combined (see
// iTermTabGroupContent). Each member contributes its active session's lines,
// as its tab would show.
- (NSArray<PSMTabRichLine *> *)tabGroupRichLinesWithIdentifier:(NSString *)identifier {
    if (identifier.length == 0) {
        return nil;
    }
    NSMutableArray<iTermTabContentSnapshot *> *snapshots = [NSMutableArray array];
    for (PTYTab *aTab in [self tabs]) {
        if ([aTab.tabGroupID isEqualToString:identifier]) {
            iTermTabContentSnapshot *snapshot = aTab.activeSession.tabContentSnapshot;
            if (snapshot) {
                [snapshots addObject:snapshot];
            }
        }
    }
    return [iTermTabGroupContent combinedLinesForSnapshots:snapshots configuration:self.tabContentConfiguration];
}

// Push each tab's group membership to the tab bar. The window controller is
// itself the group data source; name/color come from the member tabs on
// demand (see -tabGroupWithIdentifier:), so there is nothing else to sync and
// nothing to prune -- a group with no members has no source tab and vanishes.
// Piggybacks on updateTabColors, which already runs wherever membership/order
// can change.
- (void)updateTabGroups {
    PSMTabBarControl *control = _contentView.tabBarControl;
    if (!control) {
        return;
    }
    if (control.tabGroupDataSource != (id<PSMTabGroupDataSource>)self) {
        control.tabGroupDataSource = (id<PSMTabGroupDataSource>)self;
    }
    NSArray<PTYTab *> *tabs = [self tabs];
    NSMutableArray *identifiers = [NSMutableArray arrayWithCapacity:tabs.count];
    NSMutableArray *parentIdentifiers = [NSMutableArray arrayWithCapacity:tabs.count];
    NSMutableArray<NSNumber *> *collapsedFlags = [NSMutableArray arrayWithCapacity:tabs.count];
    NSMutableArray<NSNumber *> *parentCollapsedFlags = [NSMutableArray arrayWithCapacity:tabs.count];
    NSMutableArray<NSTabViewItem *> *items = [NSMutableArray arrayWithCapacity:tabs.count];
    NSMutableArray<iTermTabBarSearchTab *> *searchTabs = [NSMutableArray arrayWithCapacity:tabs.count];
    // Gathering what tabs show isn't free, and only a search needs it.
    const BOOL searching = [self isSearchingTabBar];
    // With the pointer over the bar, keep what it shows (see
    // -tabBarSearchTextsForTab:...). Otherwise apply what tabs show now,
    // including any changes that waited for the pointer.
    const BOOL useSnapshot = searching && _contentView.tabBarControl.pointerIsHoldingTabs;
    if (!useSnapshot) {
        _tabBarSearchTextsChangedUnderPointer = NO;
    }
    for (PTYTab *aTab in tabs) {
        NSTabViewItem *item = aTab.tabViewItem;
        if (!item) {
            continue;
        }
        // A tab is hidden when its group or its group's parent is collapsed.
        [searchTabs addObject:[self tabBarSearchTabForTab:aTab includingTexts:searching useSnapshot:useSnapshot store:searching]];
        [items addObject:item];
    }
    // A search changes only what the tab bar is told, so clearing it puts
    // the groups back as they were. Only matches are shown.
    iTermTabBarSearchResult *result = [iTermTabBarSearch applyWithQuery:[self tabBarSearchQuery]
                                                                   tabs:searchTabs];
    control.searchHighlightQuery = result.isSearching ? [self tabBarSearchQuery] : nil;
    [identifiers addObjectsFromArray:result.groupIDs];
    [parentIdentifiers addObjectsFromArray:result.parentGroupIDs];
    [collapsedFlags addObjectsFromArray:result.hidden];
    [parentCollapsedFlags addObjectsFromArray:result.parentCollapsed];
    _tabBarWasSorted = [self tabBarIsSorted];
    const BOOL hidTabGroups = _tabBarHidTabGroups;
    _tabBarHidTabGroups = [self tabBarHidesTabGroups];
    if (hidTabGroups && !_tabBarHidTabGroups && !result.isSearching && ![self tabGroupAutoExpandIsSuppressed]) {
        // The bar shows groups again. A bar with sections doesn't expand the
        // selected tab's group, but the selected tab is never in a collapsed
        // group. Then start over, since what was gathered above may be out
        // of date. The flag is already clear, so this happens once.
        DLog(@"The tab bar shows groups again; expand the selected tab's");
        [self expandTabGroupsHidingTab:self.currentTab];
        [self updateTabGroups];
        return;
    }
    if (_tabBarWasSorted && !_tabBarHidTabGroups) {
        // Sorted within each group. The groups, and whether they're
        // collapsed, show as usual; only the order within each run changes.
        NSArray<PTYTab *> *itemTabs = [items mapWithBlock:^id(NSTabViewItem *item) {
            return item.identifier;
        }];
        iTermTabBarOrderResult *order = [self tabBarOrderResultForTabs:itemTabs store:YES];
        [_tabBarOrderSections release];
        _tabBarOrderSections = nil;
        control.hasSectionHeadings = NO;
        control.displayOrder = [order.order mapWithBlock:^id(NSNumber *i) {
            return items[i.integerValue];
        }];
    } else if (_tabBarWasSorted) {
        // Sections are chips, like groups' (the bar draws their headings
        // itself), shown in the order given. Nothing is collapsed, so only
        // the search hides tabs.
        NSArray<PTYTab *> *itemTabs = [items mapWithBlock:^id(NSTabViewItem *item) {
            return item.identifier;
        }];
        iTermTabBarOrderResult *order = [self tabBarOrderResultForTabs:itemTabs store:YES];
        // A section with no match goes away, as a group does. One with a
        // match keeps its hidden tabs too, so they don't split its run.
        [identifiers setArray:order.sectionIdentifiers];
        NSMutableSet<NSString *> *shownSections = [NSMutableSet set];
        for (NSUInteger i = 0; i < items.count; i++) {
            NSString *section = [NSString castFrom:identifiers[i]];
            if (section && ![result.hidden[i] boolValue]) {
                [shownSections addObject:section];
            }
        }
        for (NSUInteger i = 0; i < items.count; i++) {
            NSString *section = [NSString castFrom:identifiers[i]];
            if (section && ![shownSections containsObject:section]) {
                identifiers[i] = [NSNull null];
            }
        }
        for (NSUInteger i = 0; i < items.count; i++) {
            parentIdentifiers[i] = [NSNull null];
            parentCollapsedFlags[i] = @NO;
        }
        NSMutableDictionary<NSString *, iTermTabBarOrderSection *> *sections = [NSMutableDictionary dictionary];
        for (iTermTabBarOrderSection *section in order.sections) {
            sections[section.identifier] = section;
        }
        [_tabBarOrderSections release];
        _tabBarOrderSections = [sections copy];
        control.hasSectionHeadings = (sections.count > 0);
        control.displayOrder = [order.order mapWithBlock:^id(NSNumber *i) {
            return items[i.integerValue];
        }];
    } else {
        [_tabBarOrderSections release];
        _tabBarOrderSections = nil;
        control.hasSectionHeadings = NO;
        control.displayOrder = nil;
        // So polling sees a change when the order shows again.
        [_tabBarOrder forgetApplied];
    }
    // Number the tabs as the bar now shows them, so the numbers and shortcuts
    // stay consecutive while it's sorted and go back to the window's order after.
    [self assignTabObjectCounts];
    [control setTabGroupIdentifiers:identifiers parentIdentifiers:parentIdentifiers forTabViewItems:items];
    [control setTabGroupCollapsedFlags:collapsedFlags parentCollapsedFlags:parentCollapsedFlags forTabViewItems:items];
    // What the search shows is what Ctrl-Tab's switcher may list.
    [_contentView.tabView tabViewItemsToCycleAmongDidChange];
    // Every membership change passes through here, so this keeps tmux's copy current.
    for (TmuxController *controller in [self uniqueTmuxControllers]) {
        [controller saveTabGroups];
    }
}

// Re-derive the group chips and lay the tab bar out synchronously. The drag
// strips chips for its index math and restores them only in -finishDrag, which
// runs after the drop delegate's synchronous -display; and -setTabGroupIdentifier
// relays out with animation, which defers frame-setting to a timer. Either way a
// -display before this would draw a chip that is missing or at a zero frame,
// blinking it. Call this right before that -display.
- (void)relayoutTabGroupChipsSynchronously {
    PSMTabBarControl *control = _contentView.tabBarControl;
    [control normalizeTabGroupChipCells];
    // Cancel any in-flight animation so this lays out for real (a plain -update
    // would defer to the running timer, leaving the chip mid-animation for the
    // first drawn frame -- it jumps into place).
    [control updateWithoutAnimation];
}

// Firefox-style "Add Tab to Group" submenu: New Group, then existing
// groups (checkmarked if this tab is already in one), and a Remove item
// when the tab is grouped.
- (BOOL)addTabGroupMenuItemsToMenu:(NSMenu *)rootMenu forTabViewItem:(NSTabViewItem *)tabViewItem {
    PTYTab *theTab = [tabViewItem identifier];
    if (!theTab) {
        return NO;
    }
    // Opened on one of several Shift-selected tabs: offer to group them all.
    NSArray<NSTabViewItem *> *selectedItems = _contentView.tabBarControl.multiSelectedTabViewItems;
    if ([selectedItems containsObject:tabViewItem]) {
        [self addTabGroupMenuItemsToMenu:rootMenu forSelectedTabViewItems:selectedItems clickedTabViewItem:tabViewItem];
        return YES;
    }
    NSMenu *groupMenu = [[[NSMenu alloc] initWithTitle:@""] autorelease];

    NSMenuItem *newGroupItem = [[[NSMenuItem alloc] initWithTitle:[self titleForNewTabGroupMenuItem]
                                                           action:@selector(addTabToNewGroup:)
                                                    keyEquivalent:@""] autorelease];
    newGroupItem.representedObject = tabViewItem;
    newGroupItem.target = self;
    [groupMenu addItem:newGroupItem];

    NSArray<iTermTabGroup *> *groups = [self tabGroupsInWindow];
    if (groups.count > 0) {
        [groupMenu addItem:[NSMenuItem separatorItem]];
        for (iTermTabGroup *group in groups) {
            NSMenuItem *gi = [[[NSMenuItem alloc] initWithTitle:[self menuTitleForTabGroup:group]
                                                         action:@selector(addTabToExistingGroup:)
                                                  keyEquivalent:@""] autorelease];
            gi.representedObject = @{ @"tab": tabViewItem, @"group": group.uniqueIdentifier };
            gi.target = self;
            // Sub-groups follow their parent, indented beneath it.
            gi.indentationLevel = group.parentIdentifier.length > 0 ? 1 : 0;
            gi.state = [group.uniqueIdentifier isEqualToString:theTab.tabGroupID] ? NSControlStateValueOn
                                                                                  : NSControlStateValueOff;
            [groupMenu addItem:gi];
        }
    }

    NSMenuItem *groupRoot = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.AddTabToGroup", nil, [NSBundle mainBundle], @"Add Tab to Group", @"Menu item that adds a tab to a group")
                                                        action:nil
                                                 keyEquivalent:@""] autorelease];
    [rootMenu addItem:groupRoot];
    [rootMenu setSubmenu:groupMenu forItem:groupRoot];

    // Nesting is one level deep, so only a tab in a top-level group can start a
    // sub-group of it.
    if (theTab.tabGroupID && theTab.tabGroupParentID.length == 0) {
        NSMenuItem *subgroupItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.MoveTabToNewSubgroup", nil, [NSBundle mainBundle], @"Move Tab to New Sub-group…", @"Menu item that creates a new tab group nested inside the tab’s current group and moves the tab into it")
                                                              action:@selector(addTabToNewSubgroup:)
                                                       keyEquivalent:@""] autorelease];
        subgroupItem.representedObject = tabViewItem;
        subgroupItem.target = self;
        [rootMenu addItem:subgroupItem];
    }

    if (theTab.tabGroupID) {
        [self addRenameTabGroupMenuItemToMenu:rootMenu forTabViewItem:tabViewItem];

        NSMenuItem *removeItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.RemoveTabFromGroup", nil, [NSBundle mainBundle], @"Remove Tab from Group", @"Menu item that removes a tab from its group")
                                                             action:@selector(removeTabFromGroup:)
                                                      keyEquivalent:@""] autorelease];
        removeItem.representedObject = tabViewItem;
        removeItem.target = self;
        [rootMenu addItem:removeItem];
    }
    return YES;
}

- (NSString *)titleForNewTabGroupMenuItem {
    return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.NewGroup", nil, [NSBundle mainBundle], @"New Group…", @"Menu item that creates a new tab group");
}

- (NSString *)menuTitleForTabGroup:(iTermTabGroup *)group {
    return group.name.length > 0 ? group.name : NSLocalizedStringWithDefaultValue(@"PseudoTerminal.Untitled", nil, [NSBundle mainBundle], @"Untitled", @"Fallback title when a session or window has no name");
}

// Rename Group… for the group `tabViewItem`'s tab belongs to.
- (void)addRenameTabGroupMenuItemToMenu:(NSMenu *)rootMenu forTabViewItem:(NSTabViewItem *)tabViewItem {
    NSMenuItem *renameItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.RenameGroup", nil, [NSBundle mainBundle], @"Rename Group…", @"Menu item that renames a tab group")
                                                        action:@selector(renameTabGroup:)
                                                 keyEquivalent:@""] autorelease];
    renameItem.representedObject = tabViewItem;
    renameItem.target = self;
    [rootMenu addItem:renameItem];
}

// The tab group items of the context menu of a tab that is one of several
// Shift-selected tabs. "Add Tabs to Group" and "Remove Tabs from Group" act on
// all of `selectedItems`; Rename Group… still renames the clicked tab's group.
- (void)addTabGroupMenuItemsToMenu:(NSMenu *)rootMenu
           forSelectedTabViewItems:(NSArray<NSTabViewItem *> *)selectedItems
                clickedTabViewItem:(NSTabViewItem *)clickedItem {
    NSArray<PTYTab *> *selectedTabs = [self tabsForTabViewItems:selectedItems];
    NSMenu *groupMenu = [[[NSMenu alloc] initWithTitle:@""] autorelease];

    NSMenuItem *newGroupItem = [[[NSMenuItem alloc] initWithTitle:[self titleForNewTabGroupMenuItem]
                                                           action:@selector(addSelectedTabsToNewGroup:)
                                                    keyEquivalent:@""] autorelease];
    newGroupItem.representedObject = @{ @"tabs": selectedItems, @"clicked": clickedItem };
    newGroupItem.target = self;
    [groupMenu addItem:newGroupItem];

    NSArray<iTermTabGroup *> *groups = [self tabGroupsInWindow];
    if (groups.count > 0) {
        [groupMenu addItem:[NSMenuItem separatorItem]];
        for (iTermTabGroup *group in groups) {
            NSMenuItem *gi = [[[NSMenuItem alloc] initWithTitle:[self menuTitleForTabGroup:group]
                                                         action:@selector(addSelectedTabsToExistingGroup:)
                                                  keyEquivalent:@""] autorelease];
            gi.representedObject = @{ @"tabs": selectedItems, @"group": group.uniqueIdentifier };
            gi.target = self;
            // Sub-groups follow their parent, indented beneath it.
            gi.indentationLevel = group.parentIdentifier.length > 0 ? 1 : 0;
            // Checked when every selected tab is already in the group, a dash when
            // only some are.
            NSUInteger membersInGroup = 0;
            for (PTYTab *aTab in selectedTabs) {
                if ([aTab.tabGroupID isEqualToString:group.uniqueIdentifier]) {
                    membersInGroup++;
                }
            }
            if (membersInGroup == selectedTabs.count) {
                gi.state = NSControlStateValueOn;
            } else if (membersInGroup > 0) {
                gi.state = NSControlStateValueMixed;
            } else {
                gi.state = NSControlStateValueOff;
            }
            [groupMenu addItem:gi];
        }
    }

    NSMenuItem *groupRoot = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.AddTabsToGroup", nil, [NSBundle mainBundle], @"Add Tabs to Group", @"Menu item that adds all the selected tabs to a group. Shown in a tab’s context menu when several tabs were selected by Shift-clicking.")
                                                        action:nil
                                                 keyEquivalent:@""] autorelease];
    [rootMenu addItem:groupRoot];
    [rootMenu setSubmenu:groupMenu forItem:groupRoot];

    PTYTab *clickedTab = [clickedItem identifier];
    if (clickedTab.tabGroupID) {
        [self addRenameTabGroupMenuItemToMenu:rootMenu forTabViewItem:clickedItem];
    }
    BOOL anyGrouped = NO;
    for (PTYTab *aTab in selectedTabs) {
        if (aTab.tabGroupID) {
            anyGrouped = YES;
            break;
        }
    }
    if (anyGrouped) {
        NSMenuItem *removeItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.RemoveTabsFromGroup", nil, [NSBundle mainBundle], @"Remove Tabs from Group", @"Menu item that removes all the selected tabs from their groups. Shown in a tab’s context menu when several tabs were selected by Shift-clicking.")
                                                             action:@selector(removeSelectedTabsFromGroup:)
                                                      keyEquivalent:@""] autorelease];
        removeItem.representedObject = selectedItems;
        removeItem.target = self;
        [rootMenu addItem:removeItem];
    }
}

- (void)addTabToNewGroup:(id)sender {
    NSTabViewItem *tabViewItem = [sender representedObject];
    [self addTab:[tabViewItem identifier] toNewGroupWithDefaultName:[tabViewItem label]];
}

// Asks for the name of a new tab group, suggesting `label` (a tab's title).
// Returns nil if the user cancelled.
- (NSString *)promptForNewTabGroupNameSuggesting:(NSString *)label {
    NSString *defaultName = label.length > 0 ? label : NSLocalizedStringWithDefaultValue(@"PseudoTerminal.Group", nil, [NSBundle mainBundle], @"Group", @"Default name for a new tab group");
    return [self promptForTabGroupName:defaultName title:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.NewTabGroup", nil, [NSBundle mainBundle], @"New Tab Group", @"Title of the dialog for creating a new tab group")];
}

- (void)addTab:(PTYTab *)theTab toNewGroupWithDefaultName:(NSString *)label {
    if (!theTab) {
        return;
    }
    NSString *name = [self promptForNewTabGroupNameSuggesting:label];
    if (!name) {
        return;  // user cancelled
    }
    [self endTabBarSearchIfTabIsHidden:theTab];
    __block NSString *gid = nil;
    [self performUserChangeToTabs:@[ theTab ] block:^{
        gid = [self addTab:theTab toNewGroupWithName:name];
    }];
    RLog(@"tabGroup: New Group %@ (%@) from tab %@", gid, RLogRedact(name, @"[name]"), RLogRedact(label, @"[title]"));
}

- (NSString *)addTab:(PTYTab *)theTab toNewGroupWithName:(NSString *)name {
    // Pick the color while the tab is still where it was: once it's in the new
    // group, that group would count as using whatever color the tab carried.
    // A brand-new group is top-level, even if the tab came from a sub-group.
    return [self groupTabs:@[ theTab ]
                  withName:name
                     color:[self nextTabGroupColorForParentGroupID:nil movingTabs:@[ theTab ]]
             parentGroupID:nil];
}

- (void)addTabToNewSubgroup:(id)sender {
    NSTabViewItem *tabViewItem = [sender representedObject];
    [self addTabToNewSubgroup:[tabViewItem identifier] label:[tabViewItem label]];
}

- (void)addTabToNewSubgroup:(PTYTab *)theTab label:(NSString *)label {
    NSString *parentID = theTab.tabGroupID;
    if (!theTab || parentID.length == 0 || theTab.tabGroupParentID.length > 0) {
        return;
    }
    NSString *defaultName = label.length > 0 ? label : NSLocalizedStringWithDefaultValue(@"PseudoTerminal.Group", nil, [NSBundle mainBundle], @"Group", @"Default name for a new tab group");
    NSString *name = [self promptForTabGroupName:defaultName title:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.NewTabSubgroup", nil, [NSBundle mainBundle], @"New Tab Sub-group", @"Title of the dialog for creating a tab group nested inside another tab group")];
    if (!name) {
        return;  // user cancelled
    }
    [self endTabBarSearchIfTabIsHidden:theTab];
    [self performUserChangeToTabs:@[ theTab ] block:^{
        [self groupTabs:@[ theTab ] withName:name color:[self nextTabGroupColorForParentGroupID:parentID movingTabs:@[ theTab ]] parentGroupID:parentID];
    }];
}

// Make `founder` the first member of a new group named `name`, then put the rest
// of `tabs` in it. The founder may be leaving another group, and the others join
// as they would an existing group, so the order is repaired afterward.
- (void)startTabGroupNamed:(NSString *)name
                   withTab:(PTYTab *)founder
                addingTabs:(NSArray<PTYTab *> *)tabs {
    founder.tabGroupID = [[NSUUID UUID] UUIDString];
    founder.tabGroupName = name;
    founder.tabGroupColor = [self nextTabGroupColorForParentGroupID:nil movingTabs:tabs];
    founder.tabGroupCollapsed = NO;
    // A brand-new group is top-level, even if the founder came from a sub-group.
    // The other tabs copy the founder's parent when they join, so clear it first.
    [founder clearTabGroupParent];
    [self addTabs:tabs toTabGroupWithID:founder.tabGroupID];
}

// The tabs of `items` that are still in this window, in the same order. A menu
// holds its items, so this guards against a tab that closed or moved away
// before the user chose one.
- (NSArray<PTYTab *> *)tabsForTabViewItems:(NSArray<NSTabViewItem *> *)items {
    NSArray<PTYTab *> *tabs = [self tabs];
    NSMutableArray<PTYTab *> *result = [NSMutableArray array];
    for (NSTabViewItem *item in items) {
        PTYTab *aTab = [item identifier];
        if (aTab && [tabs containsObject:aTab]) {
            [result addObject:aTab];
        }
    }
    return result;
}

// The tab that starts a new group made from a selection: the right-clicked one,
// as New Group… does for a single tab, or the first if that one is gone.
- (PTYTab *)founderOfNewGroupAmongTabs:(NSArray<PTYTab *> *)tabs
                    clickedTabViewItem:(NSTabViewItem *)clickedItem {
    PTYTab *clickedTab = [clickedItem identifier];
    return [tabs containsObject:clickedTab] ? clickedTab : tabs.firstObject;
}

// New Group… from the context menu of one of several Shift-selected tabs.
- (void)addSelectedTabsToNewGroup:(id)sender {
    NSDictionary *selection = [sender representedObject];
    PTYTab *founder = [self founderOfNewGroupAmongTabs:[self tabsForTabViewItems:selection[@"tabs"]]
                                    clickedTabViewItem:selection[@"clicked"]];
    if (!founder) {
        return;
    }
    NSString *name = [self promptForNewTabGroupNameSuggesting:[founder.tabViewItem label]];
    if (!name) {
        return;  // user cancelled; the tabs stay selected
    }
    // Tabs can close or move to another window while the prompt is up, so
    // which tabs to group is worked out again now.
    [self addSelectedTabs:selection toNewGroupNamed:name];
}

// `selection` is the represented object of the New Group… item: the selected
// tab view items under "tabs" and the right-clicked one under "clicked".
- (void)addSelectedTabs:(NSDictionary *)selection toNewGroupNamed:(NSString *)name {
    NSArray<PTYTab *> *tabs = [self tabsForTabViewItems:selection[@"tabs"]];
    PTYTab *founder = [self founderOfNewGroupAmongTabs:tabs clickedTabViewItem:selection[@"clicked"]];
    if (!founder) {
        return;
    }
    [self performUserChangeToTabs:tabs block:^{
        [self startTabGroupNamed:name withTab:founder addingTabs:tabs];
    }];
    RLog(@"tabGroup: New Group %@ (%@) from %@ selected tabs", founder.tabGroupID, RLogRedact(name, @"[name]"), @(tabs.count));
}

- (void)addSelectedTabsToExistingGroup:(id)sender {
    NSDictionary *rep = [sender representedObject];
    NSArray<PTYTab *> *tabs = [self tabsForTabViewItems:rep[@"tabs"]];
    NSString *groupID = rep[@"group"];
    RLog(@"tabGroup: adding %@ selected tabs to existing group %@", @(tabs.count), groupID);
    [self performUserChangeToTabs:tabs block:^{
        [self addTabs:tabs toTabGroupWithID:groupID];
    }];
}

// Put each of `tabs` in the group `groupID`, which must already have a member,
// the way -addTabToExistingGroup: puts in one tab: each takes on the group's
// name, color, collapsed state, and whether it is pinned. Then the order is
// repaired once for all of them.
- (void)addTabs:(NSArray<PTYTab *> *)tabs toTabGroupWithID:(NSString *)groupID {
    PTYTab *existingMember = [self tabsInGroup:groupID].firstObject;
    if (!existingMember) {
        [_contentView.tabBarControl clearTabMultiSelection];
        return;
    }
    // A tab whose pinned state changes to match the group moves to the pinned
    // boundary. Pinning from left to right and unpinning from right to left puts
    // each next to the one before, so the tabs keep their order (as in
    // -togglePinTab:).
    const BOOL groupIsPinned = existingMember.isPinned;
    NSArray<PTYTab *> *ordered = groupIsPinned ? tabs : tabs.reverseObjectEnumerator.allObjects;
    for (PTYTab *aTab in ordered) {
        if ([aTab.tabGroupID isEqualToString:groupID]) {
            continue;
        }
        aTab.tabGroupID = groupID;
        [self reconcileTabGroupDefinitionForTab:aTab];
    }
    [_contentView.tabBarControl clearTabMultiSelection];
    [self updateTabColors];
    [self tabsDidReorder];
    [self expandTabGroupIfSelectedTabIsCollapsed];
}

- (void)removeSelectedTabsFromGroup:(id)sender {
    NSArray<PTYTab *> *tabs = [self tabsForTabViewItems:[sender representedObject]];
    [self performUserChangeToTabs:tabs block:^{
        [self removeTabsFromTheirGroups:tabs];
    }];
}

// Take each of `tabs` out of its group, the way -removeTabFromGroup:label:
// does for one tab, and end the multiple selection.
- (void)removeTabsFromTheirGroups:(NSArray<PTYTab *> *)tabs {
    for (PTYTab *aTab in tabs) {
        if (!aTab.tabGroupID) {
            continue;
        }
        RLog(@"tabGroup: removed selected tab %@ from group %@", RLogRedact([aTab.tabViewItem label], @"[title]"), aTab.tabGroupID);
        // Leaving a sub-group puts the tab directly in the parent group; leaving
        // a top-level group ungroups it (as in -removeTabFromGroup:label:).
        aTab.tabGroupID = aTab.tabGroupParentID;
        [self reconcileTabGroupDefinitionForTab:aTab];
    }
    [_contentView.tabBarControl clearTabMultiSelection];
    [self updateTabColors];
    // Keep each group that lost members in one block (see -removeTabFromGroup:label:).
    [self tabsDidReorder];
}

- (void)addTabToExistingGroup:(id)sender {
    NSDictionary *rep = [sender representedObject];
    NSTabViewItem *tabViewItem = rep[@"tab"];
    NSString *groupID = rep[@"group"];
    PTYTab *theTab = [tabViewItem identifier];
    if (!theTab || !groupID) {
        return;
    }
    RLog(@"tabGroup: added tab %@ to existing group %@", RLogRedact([tabViewItem label], @"[title]"), groupID);
    [self performUserChangeToTabs:@[ theTab ] block:^{
        theTab.tabGroupID = groupID;
        // Copy the definition from an existing member, repair contiguity (the
        // added tab may be far from the group), and expand if the active tab
        // just joined a collapsed group so it is never hidden.
        [self finalizeTabGroupMembershipChangeForTab:theTab];
    }];
}

// Rename every tab in the group, since the name is carried per-member.
- (void)renameTabGroup:(id)sender {
    PTYTab *theTab = [(NSTabViewItem *)[sender representedObject] identifier];
    [self renameTabGroupWithID:theTab.tabGroupID];
}

// Modal name prompt for creating/renaming a group. Returns the entered string
// (may be empty -- names need not be unique or non-empty), or nil if cancelled.
- (NSString *)promptForTabGroupName:(NSString *)initialValue title:(NSString *)title {
    NSAlert *alert = [[[NSAlert alloc] init] autorelease];
    alert.messageText = title;
    alert.informativeText = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.EnterGroupName", nil, [NSBundle mainBundle], @"Enter a name for this tab group.", @"Prompt asking the user to enter a name for a tab group");
    [alert addButtonWithTitle:iTermLocalizedOK()];
    [alert addButtonWithTitle:iTermLocalizedCancel()];
    NSTextField *field = [[[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 240, 24)] autorelease];
    // Tab labels come with a trailing newline; trim so it doesn't seed the field
    // (or the resulting group name) with stray whitespace.
    NSCharacterSet *trim = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    field.stringValue = [(initialValue ?: @"") stringByTrimmingCharactersInSet:trim];
    [field selectText:nil];
    alert.accessoryView = field;
    alert.window.initialFirstResponder = field;
    // In the minimal theme the effective light/dark mode is based on the
    // terminal background color rather than the system appearance, so match the
    // alert to the window it belongs to.
    BOOL isDark;
    if ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle] == TAB_STYLE_MINIMAL) {
        isDark = self.minimalTabStyleBackgroundColor.isDark;
    } else {
        isDark = [self.window.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] == NSAppearanceNameDarkAqua;
    }
    alert.window.appearance = [NSAppearance appearanceNamed:isDark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    const NSModalResponse response = [alert runModal];
    if (response != NSAlertFirstButtonReturn) {
        return nil;
    }
    return [field.stringValue stringByTrimmingCharactersInSet:trim];
}

// Distinct tab groups in this window, derived from the member tabs (there is
// no registry). The first tab carrying each id supplies the name/color, and
// order follows first appearance in the tab order.
// A parent group is listed before its sub-groups (contiguity keeps them
// together in tab order), including a parent with no direct members.
- (NSArray<iTermTabGroup *> *)tabGroupsInWindow {
    NSMutableArray<iTermTabGroup *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (PTYTab *aTab in [self tabs]) {
        NSString *gid = aTab.tabGroupID;
        if (gid.length == 0) {
            continue;
        }
        NSString *parentID = aTab.tabGroupParentID;
        if (parentID.length > 0 && ![seen containsObject:parentID]) {
            [seen addObject:parentID];
            [result addObject:[[[iTermTabGroup alloc] initWithUniqueIdentifier:parentID
                                                                          name:(aTab.tabGroupParentName ?: @"")
                                                                         color:(aTab.tabGroupParentColor ?: [NSColor systemBlueColor])] autorelease]];
        }
        if ([seen containsObject:gid]) {
            continue;
        }
        [seen addObject:gid];
        [result addObject:[[[iTermTabGroup alloc] initWithUniqueIdentifier:gid
                                                                      name:(aTab.tabGroupName ?: @"")
                                                                     color:(aTab.tabGroupColor ?: [NSColor systemBlueColor])
                                                          parentIdentifier:(parentID.length > 0 ? parentID : nil)] autorelease]];
    }
    return result;
}

- (void)removeTabFromGroup:(id)sender {
    NSTabViewItem *tabViewItem = [sender representedObject];
    PTYTab *theTab = [tabViewItem identifier];
    if (!theTab) {
        return;
    }
    [self performUserChangeToTabs:@[ theTab ] block:^{
        [self removeTabFromGroup:theTab label:[tabViewItem label]];
    }];
}

- (void)removeTabFromGroup:(PTYTab *)theTab label:(NSString *)label {
    if (!theTab) {
        return;
    }
    RLog(@"tabGroup: removed tab %@ from group %@", RLogRedact(label, @"[title]"), theTab.tabGroupID);
    // Leaving a sub-group puts the tab directly in the parent group; leaving a
    // top-level group ungroups it.
    theTab.tabGroupID = theTab.tabGroupParentID;
    [self reconcileTabGroupDefinitionForTab:theTab];
    [self updateTabColors];
    // Removing a member from the middle of a group would otherwise leave the
    // now-ungrouped tab wedged between the remaining members, splitting them
    // into two runs. Repair the contiguity invariant so the group stays one
    // block and the removed tab lands just after it.
    [self tabsDidReorder];
}

- (void)groupTabs:(NSArray<PTYTab *> *)tabs withName:(NSString *)name {
    if (tabs.count < 2) {
        return;
    }
    [self groupTabs:tabs withName:name color:[self nextTabGroupColorForParentGroupID:nil movingTabs:tabs] parentGroupID:nil];
}

// Put `tabs` in a new group and return its id. With a `parentGroupID` the new
// group is a sub-group of that (top-level) group, which must exist in this
// window; the caller validates that.
- (NSString *)groupTabs:(NSArray<PTYTab *> *)tabs
               withName:(NSString *)name
                  color:(NSColor *)color
          parentGroupID:(NSString *)parentGroupID {
    // Capture the parent's definition before any tab changes: a tab being moved
    // into the sub-group may be the parent's only carrier.
    PTYTab *parentCarrier = nil;
    if (parentGroupID.length > 0) {
        for (PTYTab *aTab in [self tabs]) {
            if ([aTab isInTabGroup:parentGroupID]) {
                parentCarrier = aTab;
                break;
            }
        }
    }
    NSString *parentName = [parentCarrier nameOfTabGroup:parentGroupID];
    NSColor *parentColor = [parentCarrier colorOfTabGroup:parentGroupID];
    const BOOL parentCollapsed = [parentCarrier isTabGroupCollapsed:parentGroupID];
    const BOOL parentPinned = parentCarrier.isPinned;

    // Assigning a fresh id overwrites any prior membership, so a tab already in
    // a group is moved out of it and into the new one. The definition rides
    // every member (there is no registry), so stamp name/color on all of them.
    NSString *gid = [[NSUUID UUID] UUIDString];
    for (PTYTab *tab in tabs) {
        tab.tabGroupID = gid;
        tab.tabGroupName = name;
        tab.tabGroupColor = color;
        tab.tabGroupCollapsed = NO;
        if (parentCarrier) {
            tab.tabGroupParentID = parentGroupID;
            tab.tabGroupParentName = parentName;
            tab.tabGroupParentColor = parentColor;
            tab.tabGroupParentCollapsed = parentCollapsed;
            // A group must be entirely pinned or entirely unpinned, or it would
            // straddle the pinned boundary and split into two runs.
            if (tab.isPinned != parentPinned) {
                tab.pinned = parentPinned;
            }
        } else {
            [tab clearTabGroupParent];
        }
    }
    RLog(@"tabGroup: grouped %@ tabs into new group %@ (%@) parent=%@",
         @(tabs.count), gid, RLogRedact(name, @"[name]"), parentCarrier ? parentGroupID : @"(none)");
    [self updateTabColors];
    // The members are likely scattered (the initial tab plus tabs appended at
    // the end); repair the contiguity invariant so they become one block.
    [self tabsDidReorder];
    [self expandTabGroupIfSelectedTabIsCollapsed];
    return gid;
}

// Parallel arrays of each tab's own group and its parent, for
// iTermTabGroupNesting and iTermTabGroupOrdering.
- (void)getTabGroupIDs:(NSArray **)groupIDsOut parentIDs:(NSArray **)parentIDsOut {
    NSArray<PTYTab *> *tabs = [self tabs];
    NSMutableArray *groupIDs = [NSMutableArray arrayWithCapacity:tabs.count];
    NSMutableArray *parentIDs = [NSMutableArray arrayWithCapacity:tabs.count];
    for (PTYTab *tab in tabs) {
        [groupIDs addObject:(tab.tabGroupID ?: (id)[NSNull null])];
        [parentIDs addObject:(tab.nestedTabGroupParentID ?: (id)[NSNull null])];
    }
    *groupIDsOut = groupIDs;
    *parentIDsOut = parentIDs;
}

// Make top-level every group that both has a parent and is itself a parent
// (nesting is one level deep), keeping its own sub-groups under it. Returns YES
// if anything changed; the caller must then run -tabsDidReorder (or already be
// in it) so the order follows the repaired hierarchy.
- (BOOL)repairTabGroupNestingDepthAfter:(NSString *)context {
    NSArray *groupIDs = nil;
    NSArray *parentIDs = nil;
    [self getTabGroupIDs:&groupIDs parentIDs:&parentIDs];
    NSArray<iTermTabGroupNestingRepair *> *repairs =
        [iTermTabGroupNesting nestingDepthRepairsWithGroupIDs:groupIDs parentIDs:parentIDs];
    if (repairs.count == 0) {
        return NO;
    }
    NSMutableArray<NSString *> *hierarchy = [NSMutableArray array];
    [[self tabs] enumerateObjectsUsingBlock:^(PTYTab *tab, NSUInteger i, BOOL *stop) {
        [hierarchy addObject:[NSString stringWithFormat:@"%@/%@",
                              tab.nestedTabGroupParentID ?: @"-",
                              tab.tabGroupID ?: @"-"]];
    }];
    // This only happens when there is a bug, so the stack trace is affordable
    // and is the best clue to which operation caused it.
    RLog(@"tabGroup: nesting deeper than one level after %@; moving %@. parent/group per tab: [%@]\n%@",
         context,
         [repairs componentsJoinedByString:@", "],
         [hierarchy componentsJoinedByString:@", "],
         [[NSThread callStackSymbols] componentsJoinedByString:@"\n"]);
    for (iTermTabGroupNestingRepair *repair in repairs) {
        NSString *parentID = repair.newParentID;
        // A move under a parent copies its definition from a tab that already
        // carries it. The planner only moves a group under a parent that some
        // other tab is in, so the carrier exists.
        PTYTab *parentCarrier = nil;
        if (parentID) {
            for (PTYTab *aTab in [self tabs]) {
                if ([aTab isInTabGroup:parentID]) {
                    parentCarrier = aTab;
                    break;
                }
            }
        }
        for (PTYTab *tab in [self tabs]) {
            if (![tab.tabGroupID isEqualToString:repair.groupID]) {
                continue;
            }
            if (!parentCarrier) {
                [tab clearTabGroupParent];
                continue;
            }
            tab.tabGroupParentID = parentID;
            tab.tabGroupParentName = [parentCarrier nameOfTabGroup:parentID];
            tab.tabGroupParentColor = [parentCarrier colorOfTabGroup:parentID];
            tab.tabGroupParentCollapsed = [parentCarrier isTabGroupCollapsed:parentID];
        }
    }
    return YES;
}

// Why `groupID` can't be nested in `parentID` (nil: made top-level), or nil if
// it can. English, for the API and the log.
- (NSString *)reasonTabGroup:(NSString *)groupID cannotMoveToParent:(NSString *)parentID {
    NSArray *groupIDs = nil;
    NSArray *parentIDs = nil;
    [self getTabGroupIDs:&groupIDs parentIDs:&parentIDs];
    return [iTermTabGroupNesting refusalReasonForNestingGroup:groupID
                                                      inGroup:parentID
                                                     groupIDs:groupIDs
                                                    parentIDs:parentIDs];
}

// Make the existing group `groupID` a sub-group of the top-level group
// `parentID`, or top-level when `parentID` is nil. Its tabs move to the end of
// the parent's run (or just past their old parent's run) unless `order` gives
// the final tab order, as a drop does. Returns NO if the move isn't allowed.
- (BOOL)moveTabGroup:(NSString *)groupID toParent:(NSString *)parentID order:(NSArray<PTYTab *> *)order {
    NSString *reason = [self reasonTabGroup:groupID cannotMoveToParent:parentID];
    if (reason) {
        RLog(@"tabGroup: not moving group %@ to parent %@: %@", groupID, parentID ?: @"(none)", reason);
        return NO;
    }
    NSArray<PTYTab *> *tabs = [self tabs];
    if (!order) {
        NSArray *groupIDs = nil;
        NSArray *parentIDs = nil;
        [self getTabGroupIDs:&groupIDs parentIDs:&parentIDs];
        NSArray<NSNumber *> *indexes = [iTermTabGroupNesting orderMovingGroup:groupID
                                                                     toParent:parentID
                                                                     groupIDs:groupIDs
                                                                    parentIDs:parentIDs];
        order = [indexes mapWithBlock:^id(NSNumber *index) {
            return tabs[index.integerValue];
        }];
    }
    // Capture the parent's definition from a tab that carries it.
    PTYTab *parentCarrier = nil;
    if (parentID) {
        for (PTYTab *aTab in tabs) {
            if ([aTab isInTabGroup:parentID]) {
                parentCarrier = aTab;
                break;
            }
        }
    }
    RLog(@"tabGroup: moving group %@ to parent %@", groupID, parentID ?: @"(none)");
    for (PTYTab *tab in tabs) {
        if (![tab.tabGroupID isEqualToString:groupID]) {
            continue;
        }
        if (!parentCarrier) {
            [tab clearTabGroupParent];
            continue;
        }
        tab.tabGroupParentID = parentID;
        tab.tabGroupParentName = [parentCarrier nameOfTabGroup:parentID];
        tab.tabGroupParentColor = [parentCarrier colorOfTabGroup:parentID];
        tab.tabGroupParentCollapsed = [parentCarrier isTabGroupCollapsed:parentID];
        // A group must be entirely pinned or entirely unpinned, or it would
        // straddle the pinned boundary and split into two runs.
        if (tab.isPinned != parentCarrier.isPinned) {
            tab.pinned = parentCarrier.isPinned;
        }
    }
    [self updateTabColors];
    [self performWithTabGroupAutoExpandSuppressed:^{
        [self applyTabOrder:order];
        [self tabsDidReorder];
        [self->_contentView.tabBarControl updateWithoutAnimation];
    }];
    // Joining a collapsed parent could hide the active tab; settling expands
    // any group that holds it.
    [self settleTabGroupCollapsedStateAfterReorder];
    return YES;
}

// Finalize a tab whose group membership just changed: reconcile its carried
// definition against surviving members, refresh colors, repair the contiguity
// invariant, and make sure the active tab isn't left inside a collapsed group.
// Shared by every join/revert path (addTabToExistingGroup:, the new-tab-in-group
// path, and the workgroup entry-tab revert) so a future change to how a joining
// tab is finalized lands in one place instead of silently diverging.
- (void)finalizeTabGroupMembershipChangeForTab:(PTYTab *)tab {
    [self reconcileTabGroupDefinitionForTab:tab];
    [self updateTabColors];
    [self tabsDidReorder];
    [self expandTabGroupIfSelectedTabIsCollapsed];
}

// Capture a tab's group membership so it can be restored later (e.g. a
// workgroup grouping the entry tab, reverted on exit). "No group" is
// represented explicitly so -restoreTabGroupSnapshot:forTab: can clear
// membership. Keyed by tab (not session) so the snapshot survives even if the
// tab's original session terminates while the tab lives on via another split.
// The dictionary shape is private to this class; callers that need to compare
// a snapshot against a tab's current group use
// -tabGroupSnapshot:describesCurrentGroupOfTab: rather than reading keys.
- (NSDictionary *)tabGroupSnapshotForTab:(PTYTab *)tab {
    if (!tab) {
        return nil;
    }
    return @{ @"id": tab.tabGroupID ?: [NSNull null],
              @"name": tab.tabGroupName ?: [NSNull null],
              @"color": tab.tabGroupColor ?: [NSNull null],
              @"collapsed": @(tab.tabGroupCollapsed),
              @"parentID": tab.tabGroupParentID ?: [NSNull null],
              @"parentName": tab.tabGroupParentName ?: [NSNull null],
              @"parentColor": tab.tabGroupParentColor ?: [NSNull null],
              @"parentCollapsed": @(tab.tabGroupParentCollapsed) };
}

// YES if `tab`'s current group is the one `snapshot` recorded (its group is
// unchanged since the snapshot was taken). Keeps the snapshot representation
// private to this class so callers don't hard-code its keys.
- (BOOL)tabGroupSnapshot:(NSDictionary *)snapshot describesCurrentGroupOfTab:(PTYTab *)tab {
    NSString *snapshotID = [snapshot[@"id"] nilIfNull];
    NSString *currentID = tab.tabGroupID;
    if (!snapshotID && !currentID) {
        return YES;
    }
    return [snapshotID isEqualToString:currentID];
}

// Restore a tab's group membership captured by -tabGroupSnapshotForTab:.
// A snapshot with a null id clears the tab's group, which dissolves a group it
// was the last remaining member of (so no stray one-member chip is left).
- (void)restoreTabGroupSnapshot:(NSDictionary *)snapshot forTab:(PTYTab *)tab {
    if (!snapshot || !tab) {
        return;
    }
    tab.tabGroupID = [snapshot[@"id"] nilIfNull];
    // These three writes are load-bearing only in the narrow case where the
    // group's other members all vanished (or we're clearing to "no group"):
    // -reconcileTabGroupDefinitionForTab: below overwrites name/color/collapsed
    // from a surviving member when one exists, but with none to copy from these
    // preserve the captured definition (and a null id path clears them). Don't
    // drop them as dead writes.
    tab.tabGroupName = [snapshot[@"name"] nilIfNull];
    tab.tabGroupColor = [snapshot[@"color"] nilIfNull];
    tab.tabGroupCollapsed = [snapshot[@"collapsed"] boolValue];
    // The parent may have changed since the snapshot (nested in another group,
    // or moved to another window). Check with the tab's own parent link cleared
    // so its stale value can't take part.
    [tab clearTabGroupParent];
    NSString *parentID = [snapshot[@"parentID"] nilIfNull];
    if (parentID && tab.tabGroupID && [self canRestoreTabGroup:tab.tabGroupID inParent:parentID]) {
        tab.tabGroupParentID = parentID;
        tab.tabGroupParentName = [snapshot[@"parentName"] nilIfNull];
        tab.tabGroupParentColor = [snapshot[@"parentColor"] nilIfNull];
        tab.tabGroupParentCollapsed = [snapshot[@"parentCollapsed"] boolValue];
    }
    [self finalizeTabGroupMembershipChangeForTab:tab];
}

// A tab restored from an arrangement after the fact (undo close) brings back
// the group it was in then, which may since have moved to another window,
// been nested in another group, or been renamed. Keep what's still valid and
// adopt the group's current definition.
- (void)validateRestoredTabGroupOfTab:(PTYTab *)tab {
    NSString *groupID = tab.tabGroupID;
    if (groupID.length == 0) {
        return;
    }
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        if (term != self && [term tabsInGroup:groupID].count > 0) {
            DLog(@"Restored tab %@ leaves group %@, which lives in %@", tab, groupID, term);
            tab.tabGroupID = nil;
            break;
        }
    }
    NSString *parentID = tab.tabGroupParentID;
    if (tab.tabGroupID && parentID && ![self canRestoreTabGroup:groupID inParent:parentID]) {
        [tab clearTabGroupParent];
    }
    [self finalizeTabGroupMembershipChangeForTab:tab];
}

- (void)addTab:(PTYTab *)tab
toTabGroupWithID:(NSString *)groupID
          name:(NSString *)name
         color:(NSColor *)color
     collapsed:(BOOL)collapsed
 parentGroupID:(NSString *)parentGroupID
    parentName:(NSString *)parentName
   parentColor:(NSColor *)parentColor
parentCollapsed:(BOOL)parentCollapsed
deferringExpansion:(BOOL)deferExpansion {
    if (groupID.length == 0) {
        return;
    }
    // A group lives in one window.
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        if (term != self && [term tabsInGroup:groupID].count > 0) {
            DLog(@"Not adding %@ to group %@, which lives in %@", tab, groupID, term);
            return;
        }
    }
    if (parentGroupID && ![self canRestoreTabGroup:groupID inParent:parentGroupID]) {
        parentGroupID = nil;
    }
    NSDictionary *snapshot = @{ @"id": groupID,
                                @"name": name ?: [NSNull null],
                                @"color": color ?: [NSNull null],
                                @"collapsed": @(collapsed),
                                @"parentID": parentGroupID ?: [NSNull null],
                                @"parentName": (parentGroupID ? parentName : nil) ?: [NSNull null],
                                @"parentColor": (parentGroupID ? parentColor : nil) ?: [NSNull null],
                                @"parentCollapsed": @(parentGroupID != nil && parentCollapsed) };
    if (!deferExpansion) {
        [self restoreTabGroupSnapshot:snapshot forTab:tab];
        return;
    }
    // Like -restoreTabGroupSnapshot:forTab: but leaves a collapsed group collapsed even if it
    // now holds the active tab. The caller must call -settleTabGroupsAfterDeferredExpansion.
    tab.tabGroupID = groupID;
    tab.tabGroupName = name;
    tab.tabGroupColor = color;
    tab.tabGroupCollapsed = collapsed;
    tab.tabGroupParentID = parentGroupID;
    tab.tabGroupParentName = parentGroupID ? parentName : nil;
    tab.tabGroupParentColor = parentGroupID ? parentColor : nil;
    tab.tabGroupParentCollapsed = parentGroupID != nil && parentCollapsed;
    [self performWithTabGroupAutoExpandSuppressed:^{
        [self reconcileTabGroupDefinitionForTab:tab];
        [self updateTabColors];
        [self tabsDidReorder];
    }];
}

// Whether a restored group may be nested in `parentID`: the parent must not
// live in another window or be a sub-group here (an older iTerm2 may have
// rearranged things while it was attached to tmux).
- (BOOL)canRestoreTabGroup:(NSString *)groupID inParent:(NSString *)parentID {
    if ([parentID isEqualToString:groupID]) {
        return NO;
    }
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        if (term != self && [term tabsInGroup:parentID].count > 0) {
            DLog(@"Not nesting group %@ in %@, which lives in %@", groupID, parentID, term);
            return NO;
        }
    }
    for (PTYTab *aTab in [self tabs]) {
        if ([aTab.tabGroupID isEqualToString:parentID] && aTab.nestedTabGroupParentID) {
            DLog(@"Not nesting group %@ in %@, which is a sub-group", groupID, parentID);
            return NO;
        }
        if ([aTab.tabGroupParentID isEqualToString:groupID]) {
            DLog(@"Not nesting group %@ in %@ because it has sub-groups", groupID, parentID);
            return NO;
        }
    }
    return YES;
}

- (void)settleTabGroupsAfterDeferredExpansion {
    PTYTab *current = self.currentTab;
    // The outermost collapsed group that hides the active tab: its parent, if
    // that is collapsed, else its own group.
    NSString *parentID = current.nestedTabGroupParentID;
    NSString *groupID = (parentID && current.tabGroupParentCollapsed) ? parentID : current.tabGroupID;
    // During a search the selected tab can stay in a collapsed group; the
    // search's end expands it.
    if (groupID.length > 0 && [current isTabGroupCollapsed:groupID] && ![self isSearchingTabBar] && ![self tabBarHidesTabGroups]) {
        // Keep the group collapsed by moving the selection out of it, as collapsing it by hand
        // would. If there's nowhere to move it, the group stays expanded.
        for (PTYTab *member in [self tabsInGroup:groupID]) {
            [member setCollapsed:NO ofTabGroup:groupID];
        }
        [self collapseTabGroup:groupID animated:NO];
    }
    [self settleTabGroupCollapsedStateAfterReorder];
}

// The id of the group `groupID` is nested in, or nil for a top-level group.
- (NSString *)parentIDOfTabGroup:(NSString *)groupID {
    for (iTermTabGroup *group in [self tabGroupsInWindow]) {
        if ([group.uniqueIdentifier isEqualToString:groupID]) {
            return group.parentIdentifier;
        }
    }
    return nil;
}

// Pick a color from a small system palette that no group in the window uses
// yet, so groups look distinct. A sub-group (non-nil parentGroupID) never gets
// its parent's color.
- (NSColor *)nextTabGroupColorForParentGroupID:(NSString *)parentGroupID {
    return [self nextTabGroupColorForParentGroupID:parentGroupID movingTabs:@[]];
}

// `movingTabs` are about to join the new group. A group they are all the tabs
// of is about to vanish, so its color is free. The new group's parent keeps
// them, so it always counts.
- (NSColor *)nextTabGroupColorForParentGroupID:(NSString *)parentGroupID
                                    movingTabs:(NSArray<PTYTab *> *)movingTabs {
    static NSArray<NSColor *> *palette;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        palette = [@[
            [NSColor systemBlueColor], [NSColor systemGreenColor],
            [NSColor systemOrangeColor], [NSColor systemPurpleColor],
            [NSColor systemRedColor], [NSColor colorFromHexString:@"#50afbc"],
            [NSColor systemPinkColor],
        ] retain];
    });
    NSSet<PTYTab *> *moving = [NSSet setWithArray:movingTabs];
    NSArray<iTermTabGroup *> *groups = [[self tabGroupsInWindow] filteredArrayUsingBlock:^BOOL(iTermTabGroup *group) {
        // parentGroupID is nil for a top-level group. -isEqualToString: is
        // declared nonnull and returns NO for nil.
        if (moving.count == 0 || (parentGroupID && [group.uniqueIdentifier isEqualToString:parentGroupID])) {
            return YES;
        }
        return [[self tabsInGroup:group.uniqueIdentifier] anyWithBlock:^BOOL(PTYTab *tab) {
            return ![moving containsObject:tab];
        }];
    }];
    NSMutableArray<NSColor *> *inUse = [NSMutableArray arrayWithCapacity:groups.count];
    NSColor *parentColor = nil;
    for (iTermTabGroup *group in groups) {
        [inUse addObject:group.color];
        if (parentGroupID && [group.uniqueIdentifier isEqualToString:parentGroupID]) {
            parentColor = group.color;
        }
    }
    NSColor *color = [iTermTabGroupColorChooser colorFromPalette:palette
                                                     inUseColors:inUse
                                                     parentColor:parentColor
                                                      groupCount:groups.count];
    DLog(@"nextTabGroupColor: parent=%@ parentColor=%@ inUse=%@ -> %@", parentGroupID, parentColor, inUse, color);
    // System colors (systemBlueColor, ...) are catalog colors with no direct
    // -colorSpace; the tab color swatch view calls -colorSpace when comparing,
    // which throws for catalog colors. Store the group color in a concrete color
    // space like tab colors are, so the picker can use it safely.
    return [color it_colorInDefaultColorSpace];
}

- (BOOL)tabBarProvidesProgressVisibility {
    if (togglingLionFullScreen_ || self.anyFullScreen) {
        const BOOL result = self.shouldShowPermanentFullScreenTabBar;
        DLog(@"tabBarProvidesProgressVisibility: fullscreen path -> shouldShowPermanentFullScreenTabBar=%d", result);
        return result;
    }
    const BOOL result = self.tabBarShouldBeVisible;
    DLog(@"tabBarProvidesProgressVisibility: normal path -> tabBarShouldBeVisible=%d", result);
    return result;
}

- (BOOL)shouldShowInlineProgressBarForSession:(PTYSession *)session tabBarVisible:(BOOL)tabBarVisible {
    PTYTab *tab = [self tabForSession:session];
    if (!tab) {
        RLog(@"shouldShowInlineProgressBarForSession: no tab, return YES");
        return YES;
    }
    const BOOL hasSingleTab = (self.numberOfTabs == 1);
    const BOOL hasSplitPanes = (tab.tiledSessions.count > 1);
    const BOOL isHiddenInBar = [_contentView.tabBarControl tabIsHiddenInBarWithIdentifier:tab];
    const BOOL result = (hasSingleTab || hasSplitPanes || isHiddenInBar || !tabBarVisible);
    DLog(@"shouldShowInlineProgressBarForSession: hasSingleTab=%d hasSplitPanes=%d isHiddenInBar=%d tabBarVisible=%d -> %d",
         hasSingleTab, hasSplitPanes, isHiddenInBar, tabBarVisible, result);
    return result;
}

- (void)updateSessionProgressBarVisibility {
    const BOOL tabBarVisible = [self tabBarProvidesProgressVisibility];
    DLog(@"updateSessionProgressBarVisibility: tabBarVisible=%d sessions=%d", tabBarVisible, (int)self.allSessions.count);
    for (PTYSession *session in self.allSessions) {
        session.view.showInlineProgressBar = [self shouldShowInlineProgressBarForSession:session
                                                                           tabBarVisible:tabBarVisible];
    }
}

- (void)updateTabProgress {
    // Sync once at the end. Each sync visits every tab and then every session, so syncing for each tab made
    // adding a tab take time proportional to the cube of the number of tabs.
    PSMTabBarControl *tabBarControl = _contentView.tabBarControl;
    NSArray<PTYTab *> *tabs = [self tabs];
    for (PTYTab *tab in tabs) {
        [tabBarControl setProgress:(PSMProgress)tab.progress
              forTabWithIdentifier:tab
                           syncing:NO];
    }
    if (tabs.count > 0) {
        [tabBarControl syncTabProgressBars];
    }
}

- (void)setBackgroundColor:(nullable NSColor *)backgroundColor {
    [self setMojaveBackgroundColor:backgroundColor];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermWindowAppearanceDidChange object:self.window];
}

- (BOOL)anyPaneIsTransparent {
    if ([iTermPreferences perPaneBackgroundImage] || self.currentSession.backgroundImage == nil) {
        // Panes can have separate transparency settings
        return [self.currentTab.sessions anyWithBlock:^BOOL(PTYSession *session) {
            return session.textview.transparencyAlpha < 1;
        }];
    }

    // All panes share a transparency setting
    return self.currentSession.textview.transparencyAlpha < 1;
}

- (void)disableDeferSetAppearance {
    _deferSetAppearance = NO;
    if (_haveDesiredAppearance) {
        [self safeSetAppearance:_desiredAppearance];
    }
}

- (void)safeSetAppearance:(NSAppearance *)appearance {
    if (_deferSetAppearance) {
        RLog(@"Defer set appearance to %@", appearance.name);
        _haveDesiredAppearance = YES;
        [_desiredAppearance autorelease];
        _desiredAppearance = [appearance retain];
        return;
    }
    NSAppearance *current = self.window.appearance;
    if (current == appearance || [current.name isEqual:appearance.name]) {
        // Setting the window's appearance to its current value still causes AppKit to
        // recompute effective appearance and fire -viewDidChangeEffectiveAppearance, which
        // calls back into -refreshTerminal: and can spin for many seconds (especially in
        // traditional fullscreen, where each pass does a full-window setFrame:display:YES).
        // Skip the redundant assignment to break that feedback loop.
        RLog(@"Appearance already %@; skip redundant set", appearance.name);
        return;
    }
    RLog(@"Immediately set appearance to %@", appearance.name);
    self.window.appearance = appearance;
}

- (void)setMojaveBackgroundColor:(nullable NSColor *)backgroundColor {
    switch ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle]) {
        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_COMPACT:
        case TAB_STYLE_MINIMAL:
            [self safeSetAppearance:nil];
            break;

        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
            [self safeSetAppearance:[NSAppearance appearanceNamed:NSAppearanceNameAqua]];
            break;

        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
            [self safeSetAppearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]];
            break;
    }
    self.window.backgroundColor = self.anyPaneIsTransparent ? [[NSColor clearColor] colorWithAlphaComponent:0.01] : [NSColor windowBackgroundColor];
    self.window.titlebarAppearsTransparent = [self titleBarShouldAppearTransparent];  // Keep it from showing content from other windows behind it. Issue 7108.
}

- (BOOL)titleBarShouldAppearTransparent {
    switch (self.windowType) {
        case WINDOW_TYPE_LION_FULL_SCREEN:
            return [PseudoTerminal titleBarShouldAppearTransparentForWindowType:self.savedWindowType];
            break;

        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
            return [PseudoTerminal titleBarShouldAppearTransparentForWindowType:self.windowType];
    }
}

+ (BOOL)titleBarShouldAppearTransparentForWindowType:(iTermWindowType)windowType {
    switch (iTermThemedWindowType(windowType)) {
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            break;

        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            return YES;
    }
    return NO;
}


// Resolve a just-dropped tab's group membership from where it landed so that a
// group's tabs stay consecutive. Only the dropped tab changes: dropping it
// strictly between two members of a group joins that group; dragging a member to
// the group's edge (or elsewhere) removes it; a lone one-tab group survives.
// Neighbors are never touched, so an innocent bystander isn't absorbed.
- (void)resolveDroppedTabGroupMembership:(PTYTab *)droppedTab
                       insideGroupWithID:(NSString *)insideGroup
                    placedInDisplayOrder:(BOOL)placedInDisplayOrder {
    NSArray<PTYTab *> *tabs = [self tabs];
    const NSInteger index = [tabs indexOfObject:droppedTab];
    if (index == NSNotFound) {
        return;
    }
    NSString *resolved;
    // The drop path, which can see the group chips, passes the group whose
    // bracket the tab landed inside (the reliable signal for joining a group,
    // including a one-tab group that has no between-members gap). Outside every
    // bracket, fall back to the order-only rule, which handles leaving a group,
    // reordering within one, and keeping a lone one-tab group.
    if (placedInDisplayOrder && [self tabBarHidesTabGroups]) {
        // The bar shows sections, not groups, so the tab landed in none. The
        // group it would land inside is a section's heading.
        resolved = nil;
    } else if (insideGroup.length > 0) {
        resolved = insideGroup;
    } else if (placedInDisplayOrder && [self tabBarIsSorted]) {
        // Outside every group the bar shows. Where it is in the window's
        // order means nothing here, so the order-only rule doesn't apply.
        resolved = nil;
    } else if ([self isSearchingTabBar]) {
        // Outside every group the bar shows. The order-only rule would read
        // groups the search hides, so the tab could join one the user can't
        // see. Leave it ungrouped; the contiguity repair moves it out of any
        // hidden group's run, which keeps it between the same shown tabs.
        resolved = nil;
    } else {
        NSMutableArray *order = [NSMutableArray arrayWithCapacity:tabs.count];
        NSMutableArray *parents = [NSMutableArray arrayWithCapacity:tabs.count];
        for (PTYTab *tab in tabs) {
            [order addObject:(tab.tabGroupID ?: (id)[NSNull null])];
            [parents addObject:(tab.nestedTabGroupParentID ?: (id)[NSNull null])];
        }
        resolved = [iTermTabGroupContiguity resolvedGroupForTabAt:index order:order parents:parents];
    }
    // A tab in no group has a nil group ID. -isEqualToString: requires a
    // string, so it is asked only when the tab has a group ID.
    NSString *const currentGroup = droppedTab.tabGroupID;
    if (resolved == currentGroup || (currentGroup && [resolved isEqualToString:currentGroup])) {
        return;
    }
    RLog(@"tabGroup: dropped tab %@ membership %@ -> %@",
         RLogRedact([droppedTab.tabViewItem label], @"[title]"),
         droppedTab.tabGroupID ?: @"(none)",
         resolved ?: @"(none)");
    droppedTab.tabGroupID = resolved;
    // The definition rides each member tab, so a tab that just joined a group
    // must adopt that group's name/color; otherwise it keeps its previous
    // group's, and if it becomes the group's first tab the whole chip derives
    // the wrong definition.
    [self reconcileTabGroupDefinitionForTab:droppedTab];
}

// Make `tab`'s carried group name/color match the group it now belongs to,
// copying from any existing member. Clears them when the tab belongs to no
// group. A tab that is the sole member of its id keeps what it has (it is the
// group's definer). Call after any change to a tab's tabGroupID.
- (void)reconcileTabGroupDefinitionForTab:(PTYTab *)tab {
    NSString *gid = tab.tabGroupID;
    if (gid.length == 0) {
        tab.tabGroupName = nil;
        tab.tabGroupColor = nil;
        tab.tabGroupCollapsed = NO;
        [tab clearTabGroupParent];
        return;
    }
    // The tab may have just moved into the group that was its parent (it left a
    // sub-group); then it carries that group's definition itself.
    if ([tab.tabGroupParentID isEqualToString:gid]) {
        tab.tabGroupName = tab.tabGroupParentName;
        tab.tabGroupColor = tab.tabGroupParentColor;
        tab.tabGroupCollapsed = tab.tabGroupParentCollapsed;
        [tab clearTabGroupParent];
    }
    for (PTYTab *member in [self tabs]) {
        if (member == tab || ![member isInTabGroup:gid]) {
            continue;
        }
        if ([member.tabGroupID isEqualToString:gid]) {
            tab.tabGroupName = member.tabGroupName;
            tab.tabGroupColor = member.tabGroupColor;
            // Adopt the group's collapsed state so a tab joining a collapsed
            // group matches its siblings. The invariant is restored afterward:
            // if the joining tab is the active one, PseudoTerminal expands it.
            tab.tabGroupCollapsed = member.tabGroupCollapsed;
            // The group's parent (if it is a sub-group) rides along with it.
            tab.tabGroupParentID = member.tabGroupParentID;
            tab.tabGroupParentName = member.tabGroupParentName;
            tab.tabGroupParentColor = member.tabGroupParentColor;
            tab.tabGroupParentCollapsed = member.tabGroupParentCollapsed;
        } else {
            // `member` is in a sub-group of `gid`: the tab joins `gid` directly,
            // which is top-level (nesting is one level deep).
            tab.tabGroupName = member.tabGroupParentName;
            tab.tabGroupColor = member.tabGroupParentColor;
            tab.tabGroupCollapsed = member.tabGroupParentCollapsed;
            [tab clearTabGroupParent];
        }
        // A group must be entirely pinned or entirely unpinned, or it would
        // straddle the pinned/unpinned boundary and become non-contiguous
        // (pinned tabs live in the front zone). Match the joining tab's pinned
        // state to the group's before the caller reorders; the setter moves it
        // to the correct zone and the contiguity pass then blocks the group.
        if (tab.isPinned != member.isPinned) {
            tab.pinned = member.isPinned;
        }
        return;
    }
    // The tab is its group's only member, so it defines that group. If the group
    // is a sub-group, the parent's definition may still ride other tabs (its
    // direct members or other sub-groups) and those are current: adopt it, so a
    // parent renamed or recolored meanwhile doesn't come back stale.
    NSString *parentID = tab.tabGroupParentID;
    if (parentID.length == 0) {
        return;
    }
    for (PTYTab *carrier in [self tabs]) {
        if (carrier == tab || ![carrier isInTabGroup:parentID]) {
            continue;
        }
        tab.tabGroupParentName = [carrier nameOfTabGroup:parentID];
        tab.tabGroupParentColor = [carrier colorOfTabGroup:parentID];
        tab.tabGroupParentCollapsed = [carrier isTabGroupCollapsed:parentID];
        if (tab.isPinned != carrier.isPinned) {
            tab.pinned = carrier.isPinned;
        }
        return;
    }
}

#pragma mark - Tab group context menu

// Member tabs of `groupID`, in tab order, including the tabs of its sub-groups.
- (NSArray<PTYTab *> *)tabsInGroup:(NSString *)groupID {
    if (groupID.length == 0) {
        return @[];
    }
    NSMutableArray<PTYTab *> *result = [NSMutableArray array];
    for (PTYTab *aTab in [self tabs]) {
        if ([aTab isInTabGroup:groupID]) {
            [result addObject:aTab];
        }
    }
    return result;
}

// PSMTabViewDelegate: right-click on a group chip.
- (NSMenu *)tabView:(NSTabView *)aTabView menuForTabGroup:(NSString *)groupID {
    if ([self tabsInGroup:groupID].count == 0) {
        return nil;
    }
    NSMenu *menu = [[[NSMenu alloc] initWithTitle:@""] autorelease];
    menu.autoenablesItems = NO;  // contextual actions are always applicable
    menu.appearance = [self tabBarContextMenuAppearance];
    const BOOL collapsed = [[self tabsInGroup:groupID].firstObject isTabGroupCollapsed:groupID];
    NSString *closeAfterTitle = [self tabBarIsVertical] ? NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseTabsBelow", nil, [NSBundle mainBundle], @"Close Tabs Below", @"Menu item that closes tabs below the current one")
                                                        : NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseTabsToTheRight", nil, [NSBundle mainBundle], @"Close Tabs to the Right", @"Menu item that closes tabs to the right");
    NSArray<NSArray<NSString *> *> *specs = @[
        @[NSLocalizedStringWithDefaultValue(@"PseudoTerminal.NewTabInGroup", nil, [NSBundle mainBundle], @"New Tab in Group", @"Menu item that creates a new tab in the current group"), @"newTabInGroup:"],
        @[@"-", @""],
        collapsed ? @[NSLocalizedStringWithDefaultValue(@"PseudoTerminal.ExpandGroup", nil, [NSBundle mainBundle], @"Expand Group", @"Menu item that expands a collapsed tab group"), @"expandTabGroupFromMenu:"]
                  : @[NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CollapseGroup", nil, [NSBundle mainBundle], @"Collapse Group", @"Menu item that collapses a tab group"), @"collapseTabGroupFromMenu:"],
        @[@"-", @""],
        @[NSLocalizedStringWithDefaultValue(@"PseudoTerminal.RenameGroup", nil, [NSBundle mainBundle], @"Rename Group…", @"Menu item that renames a tab group"), @"renameTabGroupFromMenu:"],
        @[@"-", @""],
        @[NSLocalizedStringWithDefaultValue(@"PseudoTerminal.DuplicateGroup", nil, [NSBundle mainBundle], @"Duplicate Group", @"Menu item that duplicates a tab group"), @"duplicateTabGroup:"],
        @[NSLocalizedStringWithDefaultValue(@"PseudoTerminal.MoveGroupToNewWindow", nil, [NSBundle mainBundle], @"Move Group to New Window", @"Menu item that moves a tab group to a new window"), @"moveTabGroupToNewWindow:"],
        @[NSLocalizedStringWithDefaultValue(@"PseudoTerminal.SaveGroupAsArrangement", nil, [NSBundle mainBundle], @"Save Group as Window Arrangement…", @"Menu item that saves a tab group as a window arrangement"), @"saveTabGroupAsWindowArrangement:"],
        @[@"-", @""],
        @[NSLocalizedStringWithDefaultValue(@"PseudoTerminal.RemoveAllTabsFromGroup", nil, [NSBundle mainBundle], @"Remove All Tabs from Group", @"Menu item that removes all tabs from a group"), @"ungroupTabGroup:"],
        @[@"-", @""],
        @[NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseGroup", nil, [NSBundle mainBundle], @"Close Group", @"Menu item that closes a tab group"), @"closeTabGroup:"],
        @[NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseOtherTabs", nil, [NSBundle mainBundle], @"Close Other Tabs", @"Menu item that closes every tab except the right-clicked tab, except the selected tabs when several are selected, or (in a tab group’s menu) except the group"), @"closeTabsOutsideGroup:"],
        @[closeAfterTitle, @"closeTabsRightOfGroup:"],
    ];
    if ([self isSearchingTabBar]) {
        // A search shows the group expanded whatever its state, so a title
        // from its state could contradict what's shown. Leave the item out,
        // with the separator after it.
        NSMutableArray<NSArray<NSString *> *> *filtered = [[specs mutableCopy] autorelease];
        const NSUInteger i = [filtered indexOfObjectPassingTest:^BOOL(NSArray<NSString *> *spec, NSUInteger idx, BOOL *stop) {
            return [spec[1] isEqualToString:@"expandTabGroupFromMenu:"] || [spec[1] isEqualToString:@"collapseTabGroupFromMenu:"];
        }];
        if (i != NSNotFound) {
            [filtered removeObjectsInRange:NSMakeRange(i, 2)];
        }
        specs = filtered;
    }
    for (NSArray<NSString *> *spec in specs) {
        if ([spec[0] isEqualToString:@"-"]) {
            [menu addItem:[NSMenuItem separatorItem]];
            continue;
        }
        NSMenuItem *mi = [[[NSMenuItem alloc] initWithTitle:spec[0]
                                                     action:NSSelectorFromString(spec[1])
                                              keyEquivalent:@""] autorelease];
        mi.representedObject = groupID;
        mi.target = self;
        // Collapsing is impossible when the group is the whole window (no tab to
        // move the active selection to), so disable the item there.
        if ([spec[1] isEqualToString:@"collapseTabGroupFromMenu:"] &&
            [self tabGroupIsWholeWindow:groupID]) {
            mi.enabled = NO;
        }
        // A search shows every group with a match expanded, and closing
        // tabs would close ones it hides.
        if ([[self tabActionsDisabledDuringSearch] containsObject:spec[1]] && [self isSearchingTabBar]) {
            mi.enabled = NO;
        }
        [menu addItem:mi];

        // The color swatch picker (same control as Tab Color) goes right after
        // Rename, before the first separator.
        if ([spec[1] isEqualToString:@"renameTabGroupFromMenu:"]) {
            [self addTabGroupColorItemToMenu:menu forGroupID:groupID];
        }
        if ([spec[1] isEqualToString:@"moveTabGroupToNewWindow:"]) {
            [self addTabGroupNestingItemsToMenu:menu forGroupID:groupID];
        }
    }
    return menu;
}

// "Move Group Into" lists the top-level groups this one can be nested in; a
// sub-group also gets an item that makes it top-level.
- (void)addTabGroupNestingItemsToMenu:(NSMenu *)menu forGroupID:(NSString *)groupID {
    NSMenu *submenu = [[[NSMenu alloc] initWithTitle:@""] autorelease];
    for (iTermTabGroup *group in [self tabGroupsInWindow]) {
        if (group.parentIdentifier) {
            continue;
        }
        // A top-level group has no parent ID. -isEqualToString: is declared
        // nonnull and returns NO for nil.
        NSString *currentParentID = [self parentIDOfTabGroup:groupID];
        if ((currentParentID && [group.uniqueIdentifier isEqualToString:currentParentID]) ||
            [self reasonTabGroup:groupID cannotMoveToParent:group.uniqueIdentifier]) {
            continue;
        }
        NSString *title = group.name.length > 0 ? group.name : NSLocalizedStringWithDefaultValue(@"PseudoTerminal.UnnamedGroup", nil, [NSBundle mainBundle], @"Unnamed Group", @"Menu item naming a tab group that has no name");
        NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:title
                                                       action:@selector(moveTabGroupIntoGroupFromMenu:)
                                                keyEquivalent:@""] autorelease];
        item.representedObject = @{ @"group": groupID, @"parent": group.uniqueIdentifier };
        item.target = self;
        [submenu addItem:item];
    }
    if (submenu.numberOfItems > 0) {
        NSMenuItem *intoItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.MoveGroupInto", nil, [NSBundle mainBundle], @"Move Group Into", @"Submenu listing the tab groups this tab group can be nested in")
                                                           action:nil
                                                    keyEquivalent:@""] autorelease];
        [menu addItem:intoItem];
        [menu setSubmenu:submenu forItem:intoItem];
    }
    if ([self parentIDOfTabGroup:groupID]) {
        NSMenuItem *outItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.MoveGroupOutOfParent", nil, [NSBundle mainBundle], @"Move Group Out of Parent Group", @"Menu item that makes a nested tab group a top-level tab group")
                                                          action:@selector(moveTabGroupOutOfParentFromMenu:)
                                                   keyEquivalent:@""] autorelease];
        outItem.representedObject = groupID;
        outItem.target = self;
        [menu addItem:outItem];
    }
}

- (void)moveTabGroupIntoGroupFromMenu:(id)sender {
    if ([self isSearchingTabBar]) {
        // It would move members the search hides. The menu item is disabled.
        return;
    }
    NSDictionary *rep = [sender representedObject];
    [self moveTabGroup:rep[@"group"] toParent:rep[@"parent"] order:nil];
}

- (void)moveTabGroupOutOfParentFromMenu:(id)sender {
    if ([self isSearchingTabBar]) {
        // It would move members the search hides. The menu item is disabled.
        return;
    }
    [self moveTabGroup:[sender representedObject] toParent:nil order:nil];
}

- (void)addTabGroupColorItemToMenu:(NSMenu *)menu forGroupID:(NSString *)groupID {
    NSArray<PTYTab *> *members = [self tabsInGroup:groupID];
    const NSSize size = [ColorsMenuItemView preferredSize];
    ColorsMenuItemView *colorView =
        [[[ColorsMenuItemView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)] autorelease];
    // Convert to a concrete color space: a catalog color (e.g. a legacy group
    // created before this fix) makes the swatch view throw in -colorSpace.
    colorView.currentColor = [[members.firstObject colorOfTabGroup:groupID] it_colorInDefaultColorSpace];
    colorView.delegate = self;
    NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.GroupColor", nil, [NSBundle mainBundle], @"Group Color", @"Menu item that sets the color of a tab group")
                                                  action:@selector(changeTabGroupColorToMenuAction:)
                                           keyEquivalent:@""] autorelease];
    item.view = colorView;
    item.representedObject = groupID;
    item.target = self;
    // The "more colors" picker resolves its target (this group) from the menu
    // item when it opens -- see colorsMenuItemViewDidRequestColorPicker.
    [menu addItem:item];
    if (menu.minimumWidth < size.width) {
        menu.minimumWidth = size.width;
    }
}

// Preset/reset swatch chosen from the group's color picker.
- (void)changeTabGroupColorToMenuAction:(id)sender {
    NSColor *color = [(ColorsMenuItemView *)[sender view] color];
    [self setTabGroupColor:color forGroupID:[sender representedObject]];
}

// Set the color on every member of the group (the definition rides the tabs).
- (void)setTabGroupColor:(NSColor *)color forGroupID:(NSString *)groupID {
    if (groupID.length == 0) {
        return;
    }
    for (PTYTab *member in [self tabsInGroup:groupID]) {
        [member setColor:color ofTabGroup:groupID];
    }
    if (color) {
        [[iTermRecentTabColors shared] addColor:color];
    }
    [self updateTabColors];
    [self relayoutTabGroupChipsSynchronously];
}

#pragma mark - Tab group collapse

// Collapse a group: its members stay in the tab view but are hidden in the bar.
// The invariant "the active tab is never in a collapsed group" is enforced by
// first moving selection to the nearest tab outside the group. If there is no
// tab outside (the group is the whole window) collapse is refused.
- (void)collapseTabGroup:(NSString *)groupID {
    [self collapseTabGroup:groupID animated:NO];
}

// `animated`: user-initiated toggles animate the member tabs sliding shut;
// internal/invariant-enforcing callers pass NO so the layout settles
// synchronously (before a drag's or restore's next -display).
- (void)collapseTabGroup:(NSString *)groupID animated:(BOOL)animated {
    NSArray<PTYTab *> *members = [self tabsInGroup:groupID];
    if (members.count == 0) {
        return;
    }
    if ([self tabBarHidesTabGroups]) {
        // A bar with sections shows no groups, so collapsing wouldn't show,
        // but would move the selection out of the group.
        DLog(@"Ignore collapse of %@ in a tab bar with sections", groupID);
        return;
    }
    if ([self isSearchingTabBar] &&
        [members allWithBlock:^BOOL(PTYTab *member) { return [member isTabGroupCollapsed:groupID]; }]) {
        // Already collapsed. During a search the selected tab can be in it,
        // and must not be moved out for nothing.
        return;
    }
    if ([members containsObject:self.currentTab]) {
        NSArray<PTYTab *> *tabs = [self tabs];
        NSMutableArray *order = [NSMutableArray arrayWithCapacity:tabs.count];
        NSMutableArray<NSNumber *> *collapsedFlags = [NSMutableArray arrayWithCapacity:tabs.count];
        for (PTYTab *aTab in tabs) {
            // Every tab inside `groupID` (sub-groups included) counts as in it.
            NSString *gid = [aTab isInTabGroup:groupID] ? groupID : aTab.tabGroupID;
            [order addObject:(gid ?: (id)[NSNull null])];
            [collapsedFlags addObject:@(aTab.tabGroupHidden)];
        }
        NSNumber *outside = [iTermTabGroupOrdering indexOfNearestTabOutsideGroupInOrder:order
                                                                              collapsed:collapsedFlags
                                                                                 group:groupID];
        if (!outside) {
            if ([self tabGroupIsWholeWindow:groupID]) {
                // The group is the whole window: there is genuinely nowhere to move
                // the active tab, so collapse is impossible. Return silently (the
                // menu item is disabled for this and a chip click is a no-op via
                // -toggleTabGroupCollapsed), rather than beeping.
                return;
            }
            // There ARE tabs outside this group, but every one is a hidden member of
            // ANOTHER collapsed group, so the invariant-preserving move (land on a
            // visible tab) has no target. Rather than dead-end with a bare beep,
            // land on the nearest such tab and expand ITS group so the active tab
            // becomes visible; then this group can collapse. Re-run the search with
            // no collapsed tabs skipped to find that tab.
            NSNumber *hidden = [iTermTabGroupOrdering indexOfNearestTabOutsideGroupInOrder:order
                                                                                 collapsed:@[]
                                                                                     group:groupID];
            if (!hidden) {
                return;  // defensive: nothing outside at all (whole-window handled above)
            }
            PTYTab *target = tabs[hidden.integerValue];
            [self expandTabGroupsHidingTab:target];  // non-animated snap
            [_contentView.tabView selectTabViewItem:target.tabViewItem];
        } else {
            [_contentView.tabView selectTabViewItem:tabs[outside.integerValue].tabViewItem];
        }
    }
    for (PTYTab *member in members) {
        [member setCollapsed:YES ofTabGroup:groupID];
    }
    RLog(@"tabGroup: collapsed group %@ animated=%d", groupID, animated);
    [self updateTabColors];  // pushes the collapsed flags via -updateTabGroups
    if (!animated) {
        // -updateTabGroups pushed the flags with an animated -update:YES; snap
        // to the final layout instead.
        [self relayoutTabGroupChipsSynchronously];
    }
}

- (void)expandTabGroup:(NSString *)groupID {
    [self expandTabGroup:groupID animated:NO];
}

- (void)expandTabGroup:(NSString *)groupID animated:(BOOL)animated {
    NSArray<PTYTab *> *members = [self tabsInGroup:groupID];
    if (members.count == 0) {
        return;
    }
    BOOL changed = NO;
    for (PTYTab *member in members) {
        if ([member isTabGroupCollapsed:groupID]) {
            [member setCollapsed:NO ofTabGroup:groupID];
            changed = YES;
        }
    }
    if (!changed) {
        return;  // already expanded; idempotent
    }
    RLog(@"tabGroup: expanded group %@ animated=%d", groupID, animated);
    [self updateTabColors];
    if (!animated) {
        [self relayoutTabGroupChipsSynchronously];
    }
}

- (void)toggleTabGroupCollapsed:(NSString *)groupID {
    // A sorted bar's headings aren't groups. Clicking one does nothing.
    if ([iTermTabBarOrder isSectionIdentifier:groupID]) {
        DLog(@"Ignore a click on heading %@", groupID);
        return;
    }
    // A bar with sections shows no groups, so a change wouldn't show.
    if ([self tabBarHidesTabGroups]) {
        DLog(@"Ignore collapse toggle of %@ in a tab bar with sections", groupID);
        NSBeep();
        return;
    }
    // A search shows groups expanded whatever their state, so a change
    // wouldn't show, and would change what clearing the search restores.
    // Beep so the click doesn't look broken.
    if ([self isSearchingTabBar]) {
        DLog(@"Ignore collapse toggle of %@ during a search", groupID);
        NSBeep();
        return;
    }
    NSArray<PTYTab *> *members = [self tabsInGroup:groupID];
    if (members.count == 0) {
        return;
    }
    // User-initiated: animate.
    if ([members.firstObject isTabGroupCollapsed:groupID]) {
        [self expandTabGroup:groupID animated:YES];
    } else if ([self tabGroupIsWholeWindow:groupID]) {
        // Collapse is impossible when the group is the whole window (nowhere to
        // move the active tab). The menu item is disabled for this; make a chip
        // click do nothing too, rather than beep, so the two entry points match.
        return;
    } else {
        [self collapseTabGroup:groupID animated:YES];
    }
}

// YES if tab-group auto-expand is currently deferred: a batch operation is
// transiently selecting tabs (duplicate/move/tear-off/reorder, via
// -performWithTabGroupAutoExpandSuppressed:), a window is being restored, or a
// live drag is in flight. The single owner of the "don't auto-expand right now"
// decision, so a new batch path suppresses via the helper below instead of adding
// another negative flag to the -didSelectTabViewItem: guard.
- (BOOL)tabGroupAutoExpandIsSuppressed {
    return _tabGroupAutoExpandSuppressionCount > 0 ||
           _restoringWindow ||
           [[PSMTabDragAssistant sharedDragAssistant] isDragging];
}

// Run `block` with tab-group auto-expand deferred. Nestable (a counter) and
// exception-safe (@finally), so an early return or throw inside the block cannot
// leave auto-expand disabled window-wide. Callers settle the invariant afterward
// with -settleTabGroupCollapsedStateAfterReorder.
- (void)performWithTabGroupAutoExpandSuppressed:(void (NS_NOESCAPE ^)(void))block {
    _tabGroupAutoExpandSuppressionCount++;
    @try {
        block();
    } @finally {
        _tabGroupAutoExpandSuppressionCount--;
    }
}

// Restore the invariant after a selection or membership change may have left the
// active tab inside a collapsed group. Called from the tear-off/move/restore
// sites where AppKit's per-item auto-select can't be relied on.
- (void)expandTabGroupIfSelectedTabIsCollapsed {
    if ([self isSearchingTabBar] || [self tabBarHidesTabGroups]) {
        // Selecting during a search doesn't expand groups; the search's end
        // expands the selected tab's (-updateTabGroupsForSearch).
        return;
    }
    [self expandTabGroupsHidingTab:self.currentTab];
}

// Expand whichever of `tab`'s groups (its group and its group's parent) is
// collapsed, so the tab is visible in the tab bar.
- (void)expandTabGroupsHidingTab:(PTYTab *)tab {
    if (tab.tabGroupID.length == 0) {
        return;
    }
    if (tab.tabGroupParentID.length > 0 && tab.tabGroupParentCollapsed) {
        [self expandTabGroup:tab.tabGroupParentID];
    }
    if (tab.tabGroupCollapsed) {
        [self expandTabGroup:tab.tabGroupID];
    }
}

// The one settle point after a whole-group reorder/move/tear-off. The collapsed
// state rides each member tab, so with auto-expand suppressed during the mutation
// (via -performWithTabGroupAutoExpandSuppressed:) the model stays correct; this
// normalizes each group to a uniform state honoring the invariant (which also
// heals the mixed state a menu tear-off's first-tab auto-select can leave, since
// that select happens before the suppression window), then re-pushes the model's
// per-tab flags to the tab bar. This replaces the wasCollapsed snapshot +
// per-caller re-apply ritual; it is the work -draggingDidBeginOrEnd: also does.
- (void)settleTabGroupCollapsedStateAfterReorder {
    [self normalizeTabGroupCollapsedState];
    [self updateTabColors];
    [self updateTabGroups];
    [self relayoutTabGroupChipsSynchronously];
}

// Force each group to a uniform collapsed state and honor the invariant. A group
// is collapsed only if every member is collapsed AND it does not hold the active
// tab; otherwise it is fully expanded. Heals an inconsistent (mixed) group, e.g.
// on restore, or after a whole-group move/tear-off where an early per-insert
// auto-select expanded one member; it is the model-driven authority both
// -normalize... callers and -settleTabGroupCollapsedStateAfterReorder rely on.
- (void)normalizeTabGroupCollapsedState {
    PTYTab *current = self.currentTab;
    NSMutableSet<NSString *> *processed = [NSMutableSet set];
    // Every group, parents included (a parent may have no direct members).
    NSMutableArray<NSString *> *groupIDs = [NSMutableArray array];
    for (PTYTab *tab in [self tabs]) {
        for (NSString *gid in @[ tab.tabGroupParentID ?: @"", tab.tabGroupID ?: @"" ]) {
            if (gid.length > 0 && ![processed containsObject:gid]) {
                [processed addObject:gid];
                [groupIDs addObject:gid];
            }
        }
    }
    for (NSString *gid in groupIDs) {
        NSArray<PTYTab *> *members = [self tabsInGroup:gid];
        BOOL allCollapsed = YES;
        for (PTYTab *member in members) {
            if (![member isTabGroupCollapsed:gid]) {
                allCollapsed = NO;
                break;
            }
        }
        // The selected tab's group expands, except during a search, whose end
        // expands it (-updateTabGroupsForSearch).
        // Likewise in a bar with sections, which doesn't show groups.
        const BOOL holdsSelection = [members containsObject:current] && ![self isSearchingTabBar] && ![self tabBarHidesTabGroups];
        const BOOL collapsed = allCollapsed && !holdsSelection;
        for (PTYTab *member in members) {
            [member setCollapsed:collapsed ofTabGroup:gid];
        }
    }
}

// YES if collapsing `groupID` is impossible because it is the whole window.
- (BOOL)tabGroupIsWholeWindow:(NSString *)groupID {
    NSArray<PTYTab *> *members = [self tabsInGroup:groupID];
    return members.count > 0 && members.count == [self tabs].count;
}

- (void)collapseTabGroupFromMenu:(id)sender {
    if ([self isSearchingTabBar]) {
        return;
    }
    if ([self tabBarHidesTabGroups]) {
        NSBeep();
        return;
    }
    [self collapseTabGroup:[sender representedObject] animated:YES];
}

- (void)expandTabGroupFromMenu:(id)sender {
    if ([self isSearchingTabBar]) {
        return;
    }
    [self expandTabGroup:[sender representedObject] animated:YES];
}

// PSMTabBarControlDelegate: a plain click on a group chip toggles its collapse.
- (void)tabView:(NSTabView *)aTabView toggleCollapseOfTabGroup:(NSString *)groupID {
    [self toggleTabGroupCollapsed:groupID];
}

- (void)renameTabGroupFromMenu:(id)sender {
    [self renameTabGroupWithID:[sender representedObject]];
}

- (void)renameTabGroupWithID:(NSString *)groupID {
    NSArray<PTYTab *> *members = [self tabsInGroup:groupID];
    if (members.count == 0) {
        return;
    }
    NSString *name = [self promptForTabGroupName:([members.firstObject nameOfTabGroup:groupID] ?: @"") title:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.RenameTabGroupTitle", nil, [NSBundle mainBundle], @"Rename Tab Group", @"Title of the dialog for renaming a tab group")];
    if (!name) {
        return;  // cancelled
    }
    [self userRenamedTabGroup:groupID toName:name];
}

- (void)userRenamedTabGroup:(NSString *)groupID toName:(NSString *)name {
    NSArray<PTYTab *> *members = [self tabsInGroup:groupID];
    [self performUserChangeToTabs:members block:^{
        for (PTYTab *member in members) {
            [member setName:name ofTabGroup:groupID];
        }
        RLog(@"tabGroup: renamed group %@ to %@", groupID, RLogRedact(name, @"[name]"));
        [self updateTabColors];
        // The chip's width is derived from the name, so re-derive and relay out
        // the chips now; otherwise the chip keeps its old width until some later
        // relayout (e.g. switching away and back to the app).
        [self relayoutTabGroupChipsSynchronously];
    }];
}

- (void)ungroupTabGroup:(id)sender {
    if ([self isSearchingTabBar]) {
        // It would act on members the search hides. The menu item is disabled.
        return;
    }
    NSString *groupID = [sender representedObject];
    for (PTYTab *member in [self tabsInGroup:groupID]) {
        // Dissolving a sub-group leaves its tabs in the parent group; dissolving
        // a top-level group ungroups every tab in it, its sub-groups' included.
        member.tabGroupID = [member.tabGroupID isEqualToString:groupID] ? member.tabGroupParentID : nil;
        [self reconcileTabGroupDefinitionForTab:member];
    }
    [self updateTabColors];
    [self tabsDidReorder];
}

- (void)moveTabGroupToNewWindow:(id)sender {
    if ([self isSearchingTabBar]) {
        // It would act on members the search hides. The menu item is disabled.
        return;
    }
    NSString *groupID = [sender representedObject];
    NSArray<PTYTab *> *members = [self tabsInGroup:groupID];
    if (members.count == 0) {
        return;
    }
    // Reuse the drag tear-off, positioned just off this window's top-left. It
    // no-ops if the group is the whole window (nothing to tear off).
    NSRect frame = self.window.frame;
    [self tearOffTabGroup:groupID members:members atScreenPoint:NSMakePoint(NSMinX(frame) + 20, NSMaxY(frame) - 20)];
}

- (void)saveTabGroupAsWindowArrangement:(id)sender {
    if ([self isSearchingTabBar]) {
        // It would act on members the search hides. The menu item is disabled.
        return;
    }
    NSString *groupID = [sender representedObject];
    NSArray<PTYTab *> *members = [self tabsInGroup:groupID];
    if (members.count == 0) {
        return;
    }
    for (PTYTab *tab in members) {
        [tab settleUnconfirmedSSHHopsAskingUser];
    }
    NSDictionary *arrangement = [self arrangementWithTabs:members
                                        includingContents:NO
                                     representsThisWindow:NO];
    if (!arrangement) {
        return;
    }
    if ([self parentIDOfTabGroup:groupID]) {
        // A sub-group saved without its parent restores as a top-level group.
        // Keeping the parent would recreate it, so its id would live in two
        // windows.
        NSMutableDictionary *temp = [[arrangement mutableCopy] autorelease];
        temp[TERMINAL_ARRANGEMENT_TABS] = [arrangement[TERMINAL_ARRANGEMENT_TABS] mapWithBlock:^id(NSDictionary *tabArrangement) {
            return [PTYTab arrangementRemovingTabGroupParent:tabArrangement];
        }];
        arrangement = temp;
    }
    [WindowArrangements nameForNewArrangement:^(NSString *name) {
        if (name) {
            [WindowArrangements setArrangement:@[ arrangement ] withName:name];
        }
    }];
}

- (void)duplicateTabGroup:(id)sender {
    if ([self isSearchingTabBar]) {
        // It would act on members the search hides. The menu item is disabled.
        return;
    }
    if (_layoutLocked) {
        RLog(@"Layout is locked, refusing to duplicate group");
        return;
    }
    NSString *groupID = [sender representedObject];
    NSArray<PTYTab *> *members = [self tabsInGroup:groupID];
    if (members.count == 0) {
        return;
    }
    NSString *newID = [[NSUUID UUID] UUIDString];
    NSString *baseName = [members.firstObject nameOfTabGroup:groupID] ?: NSLocalizedStringWithDefaultValue(@"PseudoTerminal.Group", nil, [NSBundle mainBundle], @"Group", @"Default name for a new tab group");
    NSString *newName = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CopySuffix", nil, [NSBundle mainBundle], @"%@ copy", @"Name given to a duplicated tab group; %1$@ is the original group name"), baseName];
    NSColor *newColor = [members.firstObject colorOfTabGroup:groupID];
    // The copy keeps the source's nesting: a duplicated sub-group joins the same
    // parent, and a duplicated parent gets fresh copies of its sub-groups.
    NSMutableDictionary<NSString *, NSString *> *copiedSubgroupIDs = [NSMutableDictionary dictionary];
    // Duplicate each member (new sessions), then group the freshly created tabs.
    // Each copy is restored carrying the SOURCE group id with collapsed=YES and is
    // auto-selected. Suppress the auto-expand (they share the source id, so it
    // would expand the source group), and reassign each copy to its own (expanded)
    // group as soon as it is created -- before the next copy is made -- so a copy
    // never lingers as a hidden member of the collapsed source group (which would
    // transiently violate "active tab is never in a collapsed group").
    NSMutableSet<PTYTab *> *before = [NSMutableSet setWithArray:[self tabs]];
    [self performWithTabGroupAutoExpandSuppressed:^{
        for (PTYTab *member in members) {
            [self createDuplicateOfTab:member inTerminal:self];
            for (PTYTab *aTab in [self tabs]) {
                if ([before containsObject:aTab]) {
                    continue;
                }
                // The copies append to the end of the bar, but pinned tabs must
                // live in the front pinned zone. A duplicated group therefore
                // starts unpinned rather than becoming a mix of pinned/unpinned
                // members stranded at the end (which is an invalid state).
                [aTab setPinned:NO];
                if ([member.tabGroupID isEqualToString:groupID]) {
                    // A member of the duplicated group itself. Its parent fields
                    // (if it is a sub-group) came along with the copy.
                    aTab.tabGroupID = newID;
                    aTab.tabGroupName = newName;
                    aTab.tabGroupColor = newColor;
                    // A copied sub-group stays in its parent, so it must match the
                    // parent's pinned state or the parent splits across the pinned
                    // boundary.
                    if (aTab.tabGroupParentID.length > 0) {
                        [aTab setPinned:member.isPinned];
                    }
                } else {
                    // A member of one of the duplicated parent's sub-groups: it
                    // goes in a copy of that sub-group, under the new parent.
                    NSString *subgroupID = copiedSubgroupIDs[member.tabGroupID];
                    if (!subgroupID) {
                        subgroupID = [[NSUUID UUID] UUIDString];
                        copiedSubgroupIDs[member.tabGroupID] = subgroupID;
                    }
                    aTab.tabGroupID = subgroupID;
                    aTab.tabGroupParentID = newID;
                    aTab.tabGroupParentName = newName;
                    aTab.tabGroupParentColor = newColor;
                    aTab.tabGroupParentCollapsed = NO;
                }
                // Start expanded (the copy inherited the source's collapsed flag)
                // so the freshly-selected copy never sits inside a collapsed group.
                aTab.tabGroupCollapsed = NO;
                [before addObject:aTab];
            }
        }
    }];
    [self updateTabColors];
    [self tabsDidReorder];  // enforce contiguity so the copies form one block
}

- (void)closeTabGroup:(id)sender {
    if ([self isSearchingTabBar]) {
        // It would close tabs the search hides. The menu item is disabled.
        return;
    }
    // Close every member, including pinned ones -- the pinned tabs are the group.
    [self closeTabs:[self tabsInGroup:[sender representedObject]]
        confirmWith:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseTabGroupPrompt", nil, [NSBundle mainBundle], @"Close this tab group?", @"Confirmation prompt for closing a tab group")
      skippingPinned:NO
       alwaysConfirm:YES
       beforeClosing:nil];
}

- (void)closeTabsOutsideGroup:(id)sender {
    if ([self isSearchingTabBar]) {
        // It would close tabs the search hides. The menu item is disabled.
        return;
    }
    NSString *groupID = [sender representedObject];
    NSMutableArray<PTYTab *> *others = [NSMutableArray array];
    for (PTYTab *aTab in [self tabs]) {
        if (![aTab isInTabGroup:groupID]) {
            [others addObject:aTab];
        }
    }
    [self closeTabs:others confirmWith:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseTabsOutsideGroupPrompt", nil, [NSBundle mainBundle], @"Close all tabs outside this group?", @"Confirmation prompt for closing tabs outside a group") skippingPinned:YES alwaysConfirm:YES beforeClosing:nil];
}

- (void)closeTabsRightOfGroup:(id)sender {
    if ([self isSearchingTabBar]) {
        // It would close tabs the search hides. The menu item is disabled.
        return;
    }
    NSArray<PTYTab *> *members = [self tabsInGroup:[sender representedObject]];
    PTYTab *last = members.lastObject;
    if (!last) {
        return;
    }
    NSArray<PTYTab *> *tabs = [self tabs];
    const NSInteger lastIndex = [tabs indexOfObject:last];
    if (lastIndex == NSNotFound || lastIndex + 1 >= (NSInteger)tabs.count) {
        return;
    }
    NSArray<PTYTab *> *toRight = [tabs subarrayWithRange:NSMakeRange(lastIndex + 1, tabs.count - lastIndex - 1)];
    NSString *question = [self tabBarIsVertical] ? NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseTabsBelowGroupPrompt", nil, [NSBundle mainBundle], @"Close all tabs below this group?", @"Confirmation prompt for closing tabs below a group, shown when the tab bar is vertical")
                                                 : NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseTabsRightOfGroupPrompt", nil, [NSBundle mainBundle], @"Close all tabs to the right of this group?", @"Confirmation prompt for closing tabs to the right of a group");
    [self closeTabs:toRight confirmWith:question skippingPinned:YES alwaysConfirm:YES beforeClosing:nil];
}

// Close a batch of tabs with a single confirmation. `skipPinned` protects
// pinned tabs when closing things *around* a group or tab (Close Other / to the
// Right); Close Group passes NO so it can close its own pinned members.
// `alwaysConfirm` asks even when no tab would ask if closed on its own.
// `beforeClosing`, if not nil, runs once the user has confirmed, before the
// first tab closes.
- (void)closeTabs:(NSArray<PTYTab *> *)tabsToClose
      confirmWith:(NSString *)question
   skippingPinned:(BOOL)skipPinned
    alwaysConfirm:(BOOL)alwaysConfirm
    beforeClosing:(void (^)(void))beforeClosing {
    if (_layoutLocked) {
        RLog(@"Layout is locked, refusing to close tabs");
        return;
    }
    NSMutableArray<PTYTab *> *closable = [NSMutableArray array];
    for (PTYTab *aTab in tabsToClose) {
        if (!skipPinned || !aTab.isPinned) {
            [closable addObject:aTab];
        }
    }
    if (closable.count == 0) {
        return;
    }
    if (![self confirmCloseTabs:closable question:question alwaysConfirm:alwaysConfirm]) {
        return;
    }
    if (beforeClosing) {
        beforeClosing();
    }
    // -closeTab: won't remove a tmux tab from -tabs immediately, so iterate over our own copy.
    for (PTYTab *aTab in closable) {
        // A tab might have closed on its own while the confirmation was open.
        if (![[self tabs] containsObject:aTab]) {
            DLog(@"Tab %@ is already gone; not closing it", aTab);
            continue;
        }
        [self closeTab:aTab];
    }
}

// Reorder the tab view so `target` (a permutation of the current tabs) becomes
// the on-screen order. The target is first canonicalized (pinned prefix, then
// group contiguity within each class) so no caller can violate the tab-bar
// invariants -- e.g. a wrapped Move Tab Left/Right or a group dropped before a
// pinned tab gets clamped rather than applied verbatim. Applied as a sequence
// of single moves through the tab bar so tabView, cells, and chips stay in
// sync each step.
- (void)applyTabOrder:(NSArray<PTYTab *> *)target {
    target = [self canonicalTabOrderFor:target];
    // Moving the selected tab reselects it, which shouldn't take focus from
    // the search field.
    [self performKeepingSearchFieldFocus:^{
        for (NSInteger i = 0; i < (NSInteger)target.count; i++) {
            const NSInteger cur = [self indexOfTab:target[i]];
            if (cur != NSNotFound && cur != i) {
                [_contentView.tabBarControl moveTabAtIndex:cur toIndex:i];
            }
        }
    }];
}

// `proposed` reordered by iTermTabGroupOrdering's canonical permutation:
// pinned tabs keep a stable prefix, and each group's members are compacted
// within the pinned/unpinned class of their first member.
- (NSArray<PTYTab *> *)canonicalTabOrderFor:(NSArray<PTYTab *> *)proposed {
    NSMutableArray *groupIDs = [NSMutableArray arrayWithCapacity:proposed.count];
    NSMutableArray *parentIDs = [NSMutableArray arrayWithCapacity:proposed.count];
    NSMutableArray<NSNumber *> *pinned = [NSMutableArray arrayWithCapacity:proposed.count];
    for (PTYTab *tab in proposed) {
        [groupIDs addObject:(tab.tabGroupID ?: (id)[NSNull null])];
        [parentIDs addObject:(tab.nestedTabGroupParentID ?: (id)[NSNull null])];
        [pinned addObject:@(tab.isPinned)];
    }
    NSArray<NSNumber *> *order = [iTermTabGroupOrdering canonicalOrderForGroupIDs:groupIDs
                                                                        parentIDs:parentIDs
                                                                           pinned:pinned];
    NSMutableArray<PTYTab *> *result = [NSMutableArray arrayWithCapacity:proposed.count];
    for (NSNumber *index in order) {
        [result addObject:proposed[index.integerValue]];
    }
    return result;
}

// The invariants: pinned tabs form a prefix, and all tabs sharing a group id
// are contiguous (within their pinned class -- pinning wins when the two
// conflict). Any reorder path (keyboard, drag, Python API, ...) that funnels
// through -tabsDidReorder is made safe here: the canonical order preserves
// membership and pinning and only repairs order, and it is idempotent, so
// this is a no-op for any order that already satisfies both invariants.
- (void)enforceTabGroupContiguityInvariant {
    if (_enforcingTabGroupContiguity) {
        return;
    }
    NSArray<PTYTab *> *tabs = self.tabs;
    NSArray<PTYTab *> *target = [self canonicalTabOrderFor:tabs];
    // Identity compare: if order is unchanged there was nothing to repair.
    BOOL changed = (target.count != tabs.count);
    for (NSInteger i = 0; !changed && i < (NSInteger)tabs.count; i++) {
        if (target[i] != tabs[i]) {
            changed = YES;
        }
    }
    if (!changed) {
        return;
    }
    _enforcingTabGroupContiguity = YES;
    [self applyTabOrder:target];
    _enforcingTabGroupContiguity = NO;
}

- (void)tabsDidReorder {
    // Nesting is one level deep. Nothing should break that, so a violation here
    // means some operation has a bug: log it, then repair it before the
    // contiguity pass orders tabs by the (repaired) hierarchy.
    if (!_restoringTabsFromArrangement) {
        [self repairTabGroupNestingDepthAfter:@"a reorder"];
    }
    // Repair the group-contiguity invariant first so everything below (and the
    // persisted arrangement) sees a valid order regardless of how the reorder
    // happened.
    [self enforceTabGroupContiguityInvariant];

    // Any reorder can change tabs' physical positions, and the Cmd-N shortcut
    // numbers are assigned by position in -updateTabObjectCounts, so renumber
    // here at the single choke point every reorder funnels through. Otherwise a
    // group-membership change (e.g. removing the middle member of a group, which
    // shifts the remaining members to stay contiguous) would leave the numbers
    // glued to the old positions and the shortcuts non-consecutive.
    [self setNeedsUpdateTabObjectCounts:YES];

    TmuxController *controller = nil;
    NSMutableArray *windowIds = [NSMutableArray array];

    for (PTYTab *tab in [self tabs]) {
        TmuxController *tmuxController = tab.tmuxController;
        if (tmuxController) {
            controller = tmuxController;
            [windowIds addObject:@(tab.tmuxWindow)];
        }
    }
    [controller setPartialWindowIdOrder:windowIds];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermTabDidChangePositionInWindowNotification object:nil];
    for (PTYSession *session in self.allSessions) {
        [session didMoveSession];
    }
    BOOL anyGrouped = NO;
    for (PTYTab *tab in [self tabs]) {
        if (tab.tabGroupID) {
            anyGrouped = YES;
            break;
        }
    }
    if (anyGrouped) {
        // The reorder changed tab order; membership (source of truth) is on
        // the PTYTabs. This logs it so a stale-cell mismatch is visible.
        // RLog always evaluates its arguments, so only build the string dump
        // in windows that actually have groups.
        NSMutableArray<NSString *> *groupOrder = [NSMutableArray array];
        for (PTYTab *tab in [self tabs]) {
            NSString *gid = tab.tabGroupID;
            [groupOrder addObject:(gid ? [gid substringToIndex:MIN(4u, gid.length)] : @"-")];
        }
        RLog(@"tabGroup: tabsDidReorder tabGroupOrder=[%@]", [groupOrder componentsJoinedByString:@","]);
    }
    // Re-push membership so the tab bar's per-cell group ids track the new
    // order; the reorder path doesn't otherwise run updateTabColors, which
    // would leave cell group ids stale and gaps/chips at the wrong tabs.
    [self updateTabGroups];
}

- (PTYTabView *)tabView
{
    return _contentView.tabView;
}

static CGFloat iTermDimmingAmount(PSMTabBarControl *tabView) {
    if (tabView.window.isKeyWindow) {
        return 0;
    }
    if (![iTermPreferences dimBackgroundWindows]) {
        return 0;
    }
    if ([iTermPreferences dimOnlyText]) {
        return 0;
    }
    CGFloat value = [iTermPreferences splitPaneDimmingAmount];
    CGFloat clamped = MAX(MIN(0.9, value), 0);
    return clamped;
}

- (BOOL)shouldTweakMinimalTabOutlineAlpha {
    if (![iTermPreferences boolForKey:kPreferenceKeyDimInactiveSplitPanes]) {
        return NO;
    }
    if ([iTermPreferences dimBackgroundWindows] && !self.window.isKeyWindow) {
        // Trickery isn't needed because this kind of dimming looks fine for the minimal tabbar outline.
        return NO;
    }
    if ([iTermPreferences dimOnlyText]) {
        return NO;
    }
    // Does a dimmed pane abut the tabbar?
    NSArray<PTYSession *> *sessions = nil;
    switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
        case PSMTab_LeftTab:
            sessions = self.currentTab.sessionsAtLeft;
            break;
        case PSMTab_RightTab:
            sessions = self.currentTab.sessionsAtRight;
            break;
        case PSMTab_TopTab:
            sessions = self.currentTab.sessionsAtTop;
            break;
        case PSMTab_BottomTab:
            sessions = self.currentTab.sessionsAtBottom;
            break;
    }
    for (PTYSession *session in sessions) {
        if (session == self.currentTab.activeSession) {
            continue;
        }
        return YES;
    }
    return NO;
}

- (id)tabView:(PSMTabBarControl *)tabView valueOfOption:(PSMTabBarControlOptionKey)option {
    // Options that depend on this window. The rest come from settings alone.
    if ([option isEqualToString:PSMTabBarControlOptionMinimalBackgroundAlphaValue]) {
        return @(self.currentSession.textview.transparencyAlpha);
    } else if ([option isEqualToString:PSMTabBarControlOptionColoredMinimalOutlineStrength]) {
        const CGFloat alpha = [iTermAdvancedSettingsModel minimalTabStyleOutlineStrength];
        if ([self shouldTweakMinimalTabOutlineAlpha]) {
            const CGFloat a = [iTermPreferences splitPaneDimmingAmount] * 0.375;
            return @(1 * a + alpha * (1 - a));
        } else {
            return @(alpha);
        }
    } else if ([option isEqualToString:PSMTabBarControlOptionDimmingAmount]) {
        return @(iTermDimmingAmount(tabView));
    } else if ([option isEqualToString:PSMTabBarControlOptionDragEdgeHeight]) {
        iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
        if (![self ptyWindowIsDraggable:self.ptyWindow]) {
            return @0;
        }
        switch (preferredStyle) {
            case TAB_STYLE_MINIMAL:
                return @([iTermAdvancedSettingsModel minimalEdgeDragSize]);
            case TAB_STYLE_COMPACT:
                return @([iTermAdvancedSettingsModel compactEdgeDragSize]);
            case TAB_STYLE_LIGHT:
            case TAB_STYLE_DARK:
            case TAB_STYLE_LIGHT_HIGH_CONTRAST:
            case TAB_STYLE_DARK_HIGH_CONTRAST:
            case TAB_STYLE_AUTOMATIC:
                return @0;
        }
    } else if ([option isEqualToString:PSMTabBarControlOptionTextColor]) {
        return self.currentSession.minimalThemeTextColor;
    } else if ([option isEqualToString:PSMTabBarControlOptionPUAFontProvider]) {
        // Return self as the PUA font provider. PseudoTerminal delegates to the current
        // session's font table, so font table changes are automatically picked up.
        return self;
    }
    return [iTermTabBarSettingsOptions valueOfOption:option];
}

- (void)tabViewDidClickAddTabButton:(PSMTabBarControl *)tabView {
    if (self.currentSession.isTmuxClient) {
        [self newTmuxTab:nil];
        return;
    }
    Profile *profile = nil;
    BOOL divorced = NO;
    if ([iTermAdvancedSettingsModel addTabButtonUsesCurrentProfile]) {
        Profile *originalBookmark = self.currentSession.profile;
        profile = [ProfileModel profileForCreatingNewSessionBasedOn:originalBookmark];
        divorced = (profile != originalBookmark);
    }
    [iTermSessionLauncher launchBookmark:profile
                              inTerminal:self
                      respectTabbingMode:NO
                              completion:^(PTYSession *session) {
        if (divorced) {
            [session divorceAddressBookEntryFromPreferences];
            [session refreshOverriddenFields];
        }
    }];
}

- (BOOL)themeSupportsAlternateDragModes {
    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    switch (preferredStyle) {
        case TAB_STYLE_MINIMAL:
        case TAB_STYLE_COMPACT:
            return YES;
        case TAB_STYLE_LIGHT:
        case TAB_STYLE_DARK:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
        case TAB_STYLE_AUTOMATIC:
            return NO;
    }
    assert(NO);
}

- (BOOL)tabViewShouldDragWindow:(NSTabView *)tabView event:(NSEvent *)event {
    if (([[iTermApplication sharedApplication] it_modifierFlags] & NSEventModifierFlagOption) != 0) {
        // Pressing option converts drag to window drag.
        return YES;
    }

    // Consider automatic conversion.
    if (![self themeSupportsAlternateDragModes] && _windowType != WINDOW_TYPE_NO_TITLE_BAR) {
        // Never convert to window drag in traditional themes.
        return NO;
    }
    if (_contentView.tabBarControl.numberOfVisibleTabs > 1) {
        const NSPoint point = [_contentView.tabBarControl convertPoint:event.locationInWindow fromView:nil];
        const CGFloat height = _contentView.tabBarControl.style.edgeDragHeight;
        if (height == 0) {
            return NO;
        }
        switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
            case PSMTab_LeftTab:
            case PSMTab_RightTab:
                return NO;
            case PSMTab_TopTab:
                return (point.y < height);
            case PSMTab_BottomTab:
                return (_contentView.tabBarControl.height - point.y < height);
        }
    }
    if (![iTermAdvancedSettingsModel convertTabDragToWindowDragForSolitaryTabInCompactOrMinimalTheme]) {
        // And if the user has disabled it, then we don't do it automatically.
        return NO;
    }
    // Convert drag of a solitary tab into a window drag.
    return YES;
}

- (BOOL)tabViewShouldAllowDragOnAddTabButton:(NSTabView *)tabView {
    return [iTermAdvancedSettingsModel allowDragOnAddTabButton];
}

- (CGFloat)tabViewDesiredTabBarHeight:(NSTabView *)tabView {
    return [self desiredTabBarHeight];
}

- (BOOL)isInitialized
{
    return _contentView.tabView != nil;
}

- (void)fillPath:(NSBezierPath*)path {
    if ([_contentView.tabBarControl isHidden] && ![self anyFullScreen]) {
        [[NSColor windowBackgroundColor] set];
        [path fill];
        [[NSColor darkGrayColor] set];
        [path stroke];
    } else {
        [_contentView.tabBarControl fillPath:path];
    }
}

- (NSColor *)accessoryTextColorForMini:(BOOL)mini {
    if (mini) {
        return [self.currentSession textColorForStatusBar];
    }
    if ([_contentView.tabBarControl isHidden] && ![self anyFullScreen]) {
        return [NSColor controlTextColor];
    } else {
        return [_contentView.tabBarControl accessoryTextColor];
    }
}

- (void)openPasswordManagerToAccountName:(NSString *)name
                               inSession:(PTYSession *)session {
    [self openPasswordManagerToAccountName:name
                                 inSession:session
                                   forUser:NO
                           didSendUserName:nil];
}

- (void)openPasswordManagerToAccountName:(NSString *)name
                               inSession:(PTYSession *)session
                                 forUser:(BOOL)forUser
                         didSendUserName:(void (^)(void))didSendUserName {
    RLog(@"openPasswordManagerToAccountName:%@ inSession:%@", RLogRedact(name, @"[name]"), session);
    if (session && !session.canOpenPasswordManager) {
        RLog(@"Can't open password manager right now");
        return;
    }
    if (_passwordManagerWindowController != nil) {
        RLog(@"Password manager sheet already open");
        return;
    }
    // It would be a shame to send a focus report to a password prompt.
    PTYSession *effectiveSession = session ?: self.currentSession;
    [effectiveSession performBlockWithoutFocusReporting:^{
        [session reveal];
        RLog(@"Show the password manager as a sheet");
        _passwordManagerWindowController.delegate = nil;
        [_passwordManagerWindowController autorelease];
        if (effectiveSession.isBrowserSession) {
            _passwordManagerWindowController = [[iTermBrowserPasswordManagerWindowController alloc] init];
        } else {
            _passwordManagerWindowController = [[iTermPasswordManagerWindowController alloc] init];
        }
        _passwordManagerWindowController.sendUserByDefault = forUser;
        _passwordManagerWindowController.didSendUserName = didSendUserName;
        _passwordManagerWindowController.delegate = self;

        NSWindow *sheet = [_passwordManagerWindowController window];
        if (!sheet) {
            // -beginSheet: throws on nil. Seen when the app bundle was replaced while running, so
            // the nib could not be loaded.
            RLog(@"Password manager window failed to load");
            _passwordManagerWindowController.delegate = nil;
            [_passwordManagerWindowController autorelease];
            _passwordManagerWindowController = nil;
            return;
        }
        [self.window beginSheet:sheet completionHandler:^(NSModalResponse returnCode) {
            [[_passwordManagerWindowController window] close];
            [_passwordManagerWindowController autorelease];
            _passwordManagerWindowController = nil;
        }];

        [_passwordManagerWindowController selectAccountName:name];
        _passwordManagerWindowController.defaultAccountName = name;
    }];
}

- (BOOL)tabPasswordManagerWindowIsOpen {
    return [self.window.sheets anyWithBlock:^BOOL(__kindof NSWindow *anObject) {
        return [anObject isKindOfClass:[iTermPasswordManagerPanel class]];
    }];
}

// You can drag the window by the pane title bar if it's the only pane in the only tab and the
// window has no titlebar. Note that in this situation the only way the pane title bar would exist
// is if there's a status bar on top.
- (BOOL)tabCanDragByPaneTitleBar {
    if ([[self tabs] count] != 1) {
        return NO;
    }
    switch (self.windowType) {
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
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
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
            return NO;

        case WINDOW_TYPE_NO_TITLE_BAR:
            return YES;
    }
}

- (void)tabDidClearScrollbackBufferInSession:(PTYSession *)session {
    [(ToolCapturedOutputView *)[_contentView.toolbelts toolWithName:kCapturedOutputToolName] removeSelection];
    [(ToolCommandHistoryView *)[_contentView.toolbelts toolWithName:kCommandHistoryToolName] removeSelection];
    [self refreshTools];
}

- (void)tab:(PTYTab *)tab sessionDidRestart:(PTYSession *)session {
    [self refreshTools];
}

- (void)genericCloseSheet:(NSWindow *)sheet
               returnCode:(int)returnCode
              contextInfo:(id)contextInfo {
    [sheet close];
    [sheet release];
}

- (void)openPopupWindow:(iTermPopupWindowController *)popupWindowController {
    _openingPopupWindow = YES;
    [popupWindowController popWithDelegate:[self currentSession] inWindow:self.window];
    _openingPopupWindow = NO;
}

#pragma mark - iTermInstantReplayDelegate

- (long long)instantReplayCurrentTimestamp {
    DVR* dvr = [[self currentSession] dvr];
    DVRDecoder* decoder = nil;

    if (dvr) {
        decoder = [[self currentSession] dvrDecoder];
        return [decoder timestamp];
    }
    return -1;
}

- (long long)instantReplayFirstTimestamp {
    DVR* dvr = [[self currentSession] dvr];

    if (dvr) {
        return [dvr firstTimeStamp];
    } else {
        return -1;
    }
}

- (long long)instantReplayLastTimestamp {
    DVR* dvr = [[self currentSession] dvr];

    if (dvr) {
        return [dvr lastTimeStamp];
    } else {
        return -1;
    }
}

- (long long)instantReplayTimestampAfter:(long long)timestamp {
    DVR* dvr = [[self currentSession] dvr];
    return [dvr firstTimestampAfter:timestamp];
}

- (void)instantReplayExportFrom:(long long)start to:(long long)end {
    [iTermRecordingCodec exportRecording:self.currentSession.liveSession from:start to:end window:self.window];
}

- (void)replaceSyntheticActiveSessionWithLiveSessionIfNeeded {
    [self replaceSyntheticSessionWithLiveSessionIfNeeded:self.currentSession];
}

- (void)replaceSyntheticSessionWithLiveSessionIfNeeded:(PTYSession *)syntheticSession {
    if (syntheticSession.liveSession.screen.dvr.readOnly) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self close];
        });
    }
    if ([syntheticSession liveSession]) {
        [self showLiveSession:[syntheticSession liveSession] inPlaceOf:syntheticSession];
    }
}

- (void)instantReplaySeekTo:(float)position {
    if (![[self currentSession] liveSession]) {
        [self replaySession:[self currentSession]];
    }
    [[self currentSession] irSeekToAtLeast:[self timestampForFraction:position]];
}

- (void)instantReplayStep:(int)direction {
    [self irAdvance:direction];
    [[self window] makeFirstResponder:[[self currentSession] mainResponder]];
}

- (void)irAdvance:(int)dir {
    if (![[self currentSession] liveSession]) {
        if (dir > 0) {
            // Can't go forward in time from live view (though that would be nice!)
            RLog(@"Beep: no time travel allowed");
            NSBeep();
            return;
        }
        [self replaySession:[self currentSession]];
    }
    [[self currentSession] irAdvance:dir];
}

- (BOOL)inInstantReplay
{
    return _instantReplayWindowController != nil;
}

- (NSPoint)originForAccessoryOfSize:(NSSize)size {
    NSPoint p;
    NSRect screenRect = self.window.screen.visibleFrame;
    NSRect windowRect = self.window.frame;

    p.x = windowRect.origin.x + round((windowRect.size.width - size.width) / 2);
    if (screenRect.origin.y + size.height < windowRect.origin.y) {
        // Is there space below?
        p.y = windowRect.origin.y - size.height;
    } else if (screenRect.origin.y + screenRect.size.height >
               windowRect.origin.y + windowRect.size.height + size.height) {
        // Is there space above?
        p.y = windowRect.origin.y + windowRect.size.height;
    } else {
        p.y = [_contentView.tabView convertRect:NSMakeRect(0, 0, 0, 0) toView:nil].origin.y - size.height;
    }
    return p;
}

// Toggle instant replay bar.
- (void)showHideInstantReplay
{
    BOOL hide = [self inInstantReplay];
    if (hide) {
        [self closeInstantReplayWindow];
    } else {
        _instantReplayWindowController = [[iTermInstantReplayWindowController alloc] init];
        _instantReplayWindowController.window.appearance =
            [NSAppearance it_appearanceForSessionBackgroundColor:self.currentSession.effectiveUnprocessedBackgroundColor];
        NSPoint origin =
            [self originForAccessoryOfSize:_instantReplayWindowController.window.frame.size];
        [_instantReplayWindowController.window setFrameOrigin:origin];
        _instantReplayWindowController.delegate = self;
        [_instantReplayWindowController.window orderFront:nil];
        [_instantReplayWindowController updateInstantReplayView];
    }
    [[self window] makeFirstResponder:[[self currentSession] mainResponder]];
}

- (BOOL)closeInstantReplay:(id)sender orTerminateSession:(BOOL)orTerminateSession {
    if (!self.currentSession.liveSession.screen.dvr.readOnly) {
        [self closeInstantReplayWindow];
        return YES;
    } else if (orTerminateSession) {
        [self closeInstantReplay:self orTerminateSession:NO];
        [self closeSession:sender];
        return YES;
    } else {
        return NO;
    }
}

- (void)fitWindowToTab:(PTYTab*)tab
{
    [self fitWindowToTabSize:[tab size]];
}

- (PTYSession *)syntheticSessionForSession:(PTYSession *)oldSession {
    NSTabViewItem *tabViewItem = [_contentView.tabView selectedTabViewItem];
    if (!tabViewItem) {
        return nil;
    }
    PTYSession *newSession;

    // Initialize a new session
    Profile *preferred = oldSession.profile;
    if (oldSession.isDivorced && preferred != nil) {
        // When creating a synthetic session from a divorced profile we do not want to have two
        // sessions with the same profile GUID (that is not allowed in sessionsInstance).
        // Assign it a new GUID and add it.
        NSString *newGuid = [[NSUUID UUID] UUIDString];
        preferred = [preferred dictionaryBySettingObject:newGuid forKey:KEY_GUID];
        [[ProfileModel sessionsInstance] addBookmark:preferred];
    }
    Profile *profile = [self profileForNewSessionPreferringProfile:preferred];
    if (![iTermSessionLauncher profileIsWellFormed:profile]) {
        return nil;
    }
    newSession = [[[PTYSession alloc] initSynthetic:YES] autorelease];
    // NSLog(@"New session for IR view is at %p", newSession);

    // set our preferences
    newSession.profile = profile;

    [self setupSession:newSession withSize:nil];
    [newSession setSize:oldSession.screen.size];
    [[newSession view] setViewId:[[oldSession view] viewId]];
    [[newSession view] setShowTitle:[[oldSession view] showTitle] adjustScrollView:YES];
    [[newSession view] setShowBottomStatusBar:oldSession.view.showBottomStatusBar adjustScrollView:YES];
    [[newSession view] updateFindDriver];
    [newSession setSessionSpecificProfileValues:@{ KEY_SCROLLBACK_LINES: @0 }];

    // Add this session to our term and make it current
    PTYTab *theTab = [tabViewItem identifier];
    newSession.delegate = theTab;

    RLog(@"Live session: %@, synthetic session: %@", oldSession, newSession);
    return newSession;
}

- (void)replaySession:(PTYSession *)oldSession {
    if ([[[oldSession screen] dvr] lastTimeStamp] == 0) {
        // Nothing recorded (not enough memory for one frame, perhaps?).
        return;
    }

    PTYSession *newSession = [self syntheticSessionForSession:oldSession];

    // Snapshot the window frame before -setDvrInSession: shrinks it. Replay drops the
    // live session's chrome (peer-mode toolbar, gutter panels), so fitting the window
    // to the chrome-less synthetic makes it shorter. -showLiveSession:inPlaceOf:
    // restores this exact frame on exit. This runs once per replay: -irAdvance: only
    // calls -replaySession: when the current session has no liveSession yet.
    newSession.savedWindowFrameForInstantReplay = [NSValue valueWithRect:self.window.frame];

    [[self tabForSession:oldSession] setDvrInSession:newSession];
    if (![self inInstantReplay]) {
        [self showHideInstantReplay];
    }
}

- (void)turnOnMetalCaptureInInfoPlist {
    const iTermWarningSelection selection =
    [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.RestartToEnableFeature", nil, [NSBundle mainBundle], @"You must restart iTerm2 to turn on this feature.", @"Warning shown when a feature requires restarting iTerm2")
                               actions:@[ NSLocalizedStringWithDefaultValue(@"PseudoTerminal.RestartNow", nil, [NSBundle mainBundle], @"Restart Now", @"Button that restarts iTerm2 immediately"), iTermLocalizedCancel()]
                            identifier:@"RestartAfterMetalCaptureEnabled"
                           silenceable:kiTermWarningTypePersistent
                                window:self.window];
    if (selection == kiTermWarningSelection0) {
        [[iTermUserDefaults userDefaults] setBool:YES forKey:@"MetalCaptureEnabled"];
        [[iTermUserDefaults userDefaults] setDouble:[NSDate timeIntervalSinceReferenceDate] + 24 * 60 * 60
                                                  forKey:@"MetalCaptureEnabledDate"];
        [NSApp relaunch];
    }
}

- (BOOL)isMetalCaptureEnabled {
    NSDictionary *infoPlist = [[NSBundle mainBundle] infoDictionary];
    NSNumber *metalCaptureEnabled = infoPlist[@"MetalCaptureEnabled"];
    return metalCaptureEnabled.boolValue || [[iTermUserDefaults userDefaults] boolForKey:@"MetalCaptureEnabled"];
}

- (IBAction)captureNextMetalFrame:(id)sender {
    if (!self.isMetalCaptureEnabled) {
        [self turnOnMetalCaptureInInfoPlist];
        return;
    }
    [self captureMetalFrameInSession:self.currentSession];
}

- (void)captureMetalFrameInSession:(PTYSession *)session {
    PTYTab *tab = [self tabForSession:session];

    // Disable metal in all other sessions
    NSMutableDictionary<NSString *, id> *tokens = [NSMutableDictionary dictionary];
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        for (PTYSession *s in term.allSessions) {
            if (s == session) {
                continue;
            }
            if (s.useMetal) {
                tokens[s.guid] = [s temporarilyDisableMetal];
            }
        }
    }

    // Sleep for a second to drain the metal queue.
    [NSThread sleepForTimeInterval:1];

    // Capture the next frame the driver draws
    session.view.driver.captureDebugInfoForNextFrame = YES;

    // If the session was idle, make it draw anyway.
    session.overrideGlobalDisableMetalWhenIdleSetting = YES;
    [tab updateUseMetal];
    session.overrideGlobalDisableMetalWhenIdleSetting = NO;

    // After it is captured, re-enable metal everywhere.
    __block NSTimer *timer = nil;
    [tokens retain];
    [session retain];
    timer = [[NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) {
        if (session.view.driver.captureDebugInfoForNextFrame) {
            RLog(@"Still waiting for frame capture");
            return;
        }
        for (NSString *guid in tokens) {
            PTYSession *s = [[iTermController sharedInstance] sessionWithGUID:guid];
            [s drawFrameAndRemoveTemporarilyDisablementOfMetalForToken:tokens[guid]];
        }
        [timer invalidate];
        [timer release];
        timer = nil;
        [tokens release];
        [session release];
    }] retain];
}

- (IBAction)zoomOut:(id)sender {
    RLog(@"zoomOut:");
    if (self.currentSession.filter.length) {
        [self.currentSession stopFiltering];
    } else {
        [self replaceSyntheticActiveSessionWithLiveSessionIfNeeded];
    }
}

- (IBAction)zoomOnSelection:(id)sender {
    PTYSession *session = [self currentSession];
    iTermSelection *selection = session.textview.selection;
    iTermSubSelection *sub = [selection.allSubSelections lastObject];
    if (sub) {
        VT100GridAbsCoordRangeTryMakeRelative(sub.absRange.coordRange,
                                              session.screen.totalScrollbackOverflow,
                                              ^(VT100GridCoordRange range) {
            [self showRangeOfLines:NSMakeRange(range.start.y,
                                               range.end.y - range.start.y + 1)
                         inSession:session];
        });
    }
}


- (IBAction)toggleCopyMode:(id)sender {
    PTYSession *session = self.currentSession;
    session.copyMode = !session.copyMode;
}

- (IBAction)copyModeShortcuts:(id)sender {
    [[NSWorkspace sharedWorkspace] it_openURL:[NSURL URLWithString:@"https://iterm2.com/documentation-copymode.html"]
                                       target:nil
                                        style:iTermOpenStyleTab
                                       window:self.window];
}

- (void)showRangeOfLines:(NSRange)rangeOfLines inSession:(PTYSession *)oldSession {
    PTYSessionZoomState *state = oldSession.stateToSaveForZoom;
    PTYSession *syntheticSession = [self syntheticSessionForSession:oldSession];
    [oldSession resetMode];
    [syntheticSession.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        mutableState.cursorVisible = NO;
    }];
    [syntheticSession appendLinesInRange:rangeOfLines fromSession:oldSession];
    [[self tabForSession:oldSession] replaceActiveSessionWithSyntheticSession:syntheticSession];
    syntheticSession.savedStateForZoom = state;
}

- (void)showLiveSession:(PTYSession *)liveSession inPlaceOf:(PTYSession *)syntheticSession {
    RLog(@"showLiveSession:%@ inPlaceOf:%@", liveSession, syntheticSession);
    PTYTab *theTab = [self tabForSession:syntheticSession];
    [_instantReplayWindowController updateInstantReplayView];

    // Instant replay shrank the window on entry because the synthetic session drops the
    // live session's chrome (peer-mode toolbar, gutter panels), and fitting the window
    // to the chrome-less synthetic makes it shorter. -replaySession: snapshotted the
    // pre-replay window frame; restore it after the swap re-adds the chrome so the
    // window returns exactly to where it was (the tab then re-fits the live session to
    // it). Only instant replay sets this, so filtering and the other synthetic overlays
    // leave the window untouched. Skip when the tab is maximized: the live session's
    // screen size is stale (pre-maximize) and is re-fit to the maximized view, with the
    // proper layout restored on unmaximize.
    NSValue *savedWindowFrame = syntheticSession.savedWindowFrameForInstantReplay;
    const BOOL restoreWindowFrame = (!theTab.hasMaximizedPane && savedWindowFrame != nil);

    [syntheticSession retain];
    [theTab showLiveSession:liveSession inPlaceOf:syntheticSession];
    [liveSession restoreStateForZoom:syntheticSession.savedStateForZoom];
    [syntheticSession softTerminate];
    [syntheticSession release];
    [theTab setParentWindow:self];
    if (restoreWindowFrame) {
        [self.window setFrame:savedWindowFrame.rectValue display:YES];
    }
    if (theTab == self.currentTab) {
        // Don't take focus from the current tab, and don't make an invisible view the first
        // responder. See -[PTYTab setActiveSession:updateActivityCounter:].
        [[self window] makeFirstResponder:[[theTab activeSession] mainResponder]];
    }
}

- (void)windowSetFrameTopLeftPoint:(NSPoint)point
{
    [[self window] setFrameTopLeftPoint:point];
}

// Used by OSC 1337 SetWindowFrame, whose frame comes from terminal output, so
// keep the window at least its minimum size, no bigger than the screens, and
// reachable on a screen.
- (void)windowSetFrame:(NSRect)frame {
    NSSize minSize = NSZeroSize;
    for (PTYTab *tab in self.tabs) {
        const NSSize minTabSize = [tab minSize];
        minSize.width = MAX(minSize.width, minTabSize.width);
        minSize.height = MAX(minSize.height, minTabSize.height);
    }
    const NSSize decorationSize = [self windowDecorationSize];
    const NSSize internalDecorationSize = self.currentSession.view.internalDecorationSize;
    minSize.width += decorationSize.width + internalDecorationSize.width;
    minSize.height += decorationSize.height + internalDecorationSize.height;
    minSize = [iTermSetWindowFrameRequest minimumFrameSizeForContentMinimum:minSize
                                                              windowMinSize:self.window.minSize
                                                                  styleMask:self.window.styleMask];

    NSArray<NSValue *> *screenFrames = [[NSScreen screens] mapWithBlock:^id _Nullable(NSScreen *screen) {
        return [NSValue valueWithRect:screen.visibleFrame];
    }];
    const NSRect clamped = [iTermSetWindowFrameRequest clampedFrame:frame
                                                            minSize:minSize
                                                       screenFrames:screenFrames];
    DLog(@"Requested %@, min size %@, setting %@",
         NSStringFromRect(frame), NSStringFromSize(minSize), NSStringFromRect(clamped));
    [[self window] setFrame:clamped display:YES];
}

- (void)windowPerformMiniaturize:(id)sender {
    RLog(@"windowPerformMiniaturize: %@", self);
    [[self window] performMiniaturize:sender];
}

- (void)windowDeminiaturize:(id)sender {
    RLog(@"windowDeminiaturize: %@", self);
    [[self window] deminiaturize:sender];
}

- (void)windowOrderFront:(id)sender
{
    [[self window] orderFront:sender];
}

- (void)windowOrderBack:(id)sender
{
    [[self window] orderBack:sender];
}

- (BOOL)windowIsMiniaturized {
    const BOOL result = [[self window] isMiniaturized];
    DLog(@"windowIsMiniaturized returning %@", @(result));
    return result;
}

- (NSRect)windowFrame
{
    return [[self window] frame];
}

- (NSScreen*)windowScreen
{
    return [[self window] screen];
}

- (IBAction)irPrev:(id)sender {
    if (self.currentSession.isBrowserSession) {
        [self.currentSession.view.browserViewController startInstantReplay];
        return;
    }
    [self irAdvance:-1];
    [[self window] makeFirstResponder:[[self currentSession] mainResponder]];
    [_instantReplayWindowController updateInstantReplayView];
}

- (IBAction)irNext:(id)sender
{
    [self irAdvance:1];
    [[self window] makeFirstResponder:[[self currentSession] mainResponder]];
    [_instantReplayWindowController updateInstantReplayView];
}

- (void)_openSplitSheetForVertical:(BOOL)vertical
{
    NSString *guid = [SplitPanel showPanelWithParent:self isVertical:vertical];
    if (guid) {
        Profile *profile = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
        if (!profile) {
            return;
        }
        [self asyncSplitVertically:vertical
                            before:NO
                           profile:profile
                     targetSession:[self currentSession]
                        completion:nil
                             ready:nil];
    }
}

- (IBAction)stopCoprocess:(id)sender {
    [[self currentSession] stopCoprocess];
}

- (IBAction)runCoprocess:(id)sender {
    [self.window beginSheet:coprocesssPanel_ completionHandler:nil];

    NSArray *mru = [Coprocess mostRecentlyUsedCommands];
    [coprocessCommand_ removeAllItems];
    if (mru.count) {
        [coprocessCommand_ addItemsWithObjectValues:mru];
    }
    [coprocessIgnoreErrors_ setState:[Coprocess shouldIgnoreErrorsFromCommand:coprocessCommand_.stringValue] ? NSControlStateValueOn : NSControlStateValueOff];
    iTermRunModalForWindowAbortingIfParentCloses(coprocesssPanel_, self.window);

    [self.window endSheet:coprocesssPanel_];
    [coprocesssPanel_ orderOut:self];
}

- (IBAction)coprocessPanelEnd:(id)sender
{
    if (sender == coprocessOkButton_) {
        if ([[[coprocessCommand_ stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0) {
            RLog(@"Beep: empty coprocess");
            NSBeep();
            return;
        }
        [[self currentSession] launchCoprocessWithCommand:[coprocessCommand_ stringValue]];
        [Coprocess setSilentlyIgnoreErrors:[coprocessIgnoreErrors_ state] == NSControlStateValueOn fromCommand:[coprocessCommand_ stringValue]];
    }
    [NSApp stopModal];
}

- (IBAction)coprocessHelp:(id)sender {
    [[NSWorkspace sharedWorkspace] it_openURL:[NSURL URLWithString:@"http://www.iterm2.com/coprocesses.html"]
                                       target:nil
                                        style:iTermOpenStyleTab
                                       window:self.window];
}

- (IBAction)openSplitHorizontallySheet:(id)sender
{
    [self _openSplitSheetForVertical:NO];
}

- (IBAction)openSplitVerticallySheet:(id)sender
{
    [self _openSplitSheetForVertical:YES];
}

- (IBAction)addTrigger:(id)sender {
    [self.currentSession textViewAddTrigger:self.currentSession.selectedText ?: @""];
}

- (IBAction)editTriggers:(id)sender {
    [self.currentSession textViewEditTriggers];
}

- (IBAction)enableAllTriggers:(id)sender {
    [self.currentSession setAllTriggersEnabled:YES];
}

- (IBAction)disableAllTriggers:(id)sender {
    [self.currentSession setAllTriggersEnabled:NO];
}

- (void)toggleTriggerEnabled:(id)sender {
    [self.currentSession toggleTriggerEnabledAtIndex:[[sender representedObject] integerValue]];
}

- (IBAction)openAIChat:(id)sender {
    [[iTermChatWindowController instanceShowingErrors:YES] showChatWindow];
    [[iTermChatWindowController instanceShowingErrors:NO] revealOrCreateChatAboutSessionGuid:self.currentSession.guid
                                                                                        name:self.currentSession.name
                                                                                  isTerminal:!self.currentSession.isBrowserSession];
}

- (IBAction)openPasteHistory:(id)sender {
    if (!pbHistoryView) {
        pbHistoryView = [[PasteboardHistoryWindowController alloc] init];
    }
    [self openPopupWindow:pbHistoryView];
}

- (IBAction)openCommandHistory:(id)sender {
    if (![[iTermShellHistoryController sharedInstance] commandHistoryHasEverBeenUsed]) {
        [iTermShellHistoryController showInformationalMessageInWindow:self.window];
        return;
    }
    [self openCommandHistoryWithPrefix:[[self currentSession] currentCommand]
                   sortChronologically:NO
                    currentSessionOnly:NO];
}

- (void)openCommandHistoryWithPrefix:(NSString *)prefix
                 sortChronologically:(BOOL)sortChronologically
                  currentSessionOnly:(BOOL)currentSessionOnly {
    if (!commandHistoryPopup) {
        commandHistoryPopup = [[CommandHistoryPopupWindowController alloc] initForAutoComplete:NO];
        commandHistoryPopup.forwardKeyDown = YES;
    }
    [self openPopupWindow:commandHistoryPopup];
    NSArray<iTermCommandHistoryCommandUseMO *> *candidates =
    [commandHistoryPopup commandsForHost:[[self currentSession] currentHost]
                                                            partialCommand:prefix
                                  expand:YES];
    NSString *currentSessionGUID = self.currentSession.guid;
    NSArray<iTermCommandHistoryCommandUseMO *> *filtered;
    if (currentSessionOnly) {
        filtered = [candidates filteredArrayUsingBlock:^BOOL(iTermCommandHistoryCommandUseMO *commandUse) {
            return [commandUse.mark.sessionGuid isEqual:currentSessionGUID];
        }];
    } else {
        filtered = candidates;
    }
    [commandHistoryPopup loadCommands:filtered
                       partialCommand:prefix
                  sortChronologically:sortChronologically];
}

- (BOOL)commandHistoryIsOpenForSession:(PTYSession *)session {
    return self.currentSession == session && [[commandHistoryPopup window] isVisible];
}

- (void)closeCommandHistory {
    [commandHistoryPopup close];
}

- (IBAction)openDirectories:(id)sender {
    if (!_directoriesPopupWindowController) {
        _directoriesPopupWindowController = [[DirectoriesPopupWindowController alloc] init];
    }
    if ([[iTermShellHistoryController sharedInstance] commandHistoryHasEverBeenUsed]) {
        [self openPopupWindow:_directoriesPopupWindowController];
        [_directoriesPopupWindowController loadDirectoriesForHost:[[self currentSession] currentHost]];
    } else {
        [iTermShellHistoryController showInformationalMessageInWindow:self.window];
    }
}

- (void)hideAutoCommandHistory {
    [commandHistoryPopup close];
    self.autoCommandHistorySessionGuid = nil;
}

- (BOOL)autoCommandHistoryEnabledForSession:(PTYSession *)session {
    // The GUID is nil while no session shows the auto command history.
    // -isEqualToString: is declared nonnull and returns NO for nil.
    NSString *autoCommandHistorySessionGuid = self.autoCommandHistorySessionGuid;
    return ((autoCommandHistorySessionGuid && [session.guid isEqualToString:autoCommandHistorySessionGuid]) ||
            [iTermPreferences boolForKey:kPreferenceAutoCommandHistory]);
}

- (void)hideAutoCommandHistoryForSession:(PTYSession *)session {
    // The GUID is nil while no session shows the auto command history.
    // -isEqualToString: is declared nonnull and returns NO for nil.
    NSString *autoCommandHistorySessionGuid = self.autoCommandHistorySessionGuid;
    if (autoCommandHistorySessionGuid && [session.guid isEqualToString:autoCommandHistorySessionGuid]) {
        [self hideAutoCommandHistory];
        RLog(@"ACH Cancel delayed perform of show ACH window");
        [NSObject cancelPreviousPerformRequestsWithTarget:self
                                                 selector:@selector(reallyShowAutoCommandHistoryForSession:)
                                                   object:session];
    }
}

- (BOOL)wantsCommandHistoryUpdatesFromSession:(PTYSession *)session {
    // The GUID is nil while no session shows the auto command history.
    // -isEqualToString: is declared nonnull and returns NO for nil.
    NSString *autoCommandHistorySessionGuid = self.autoCommandHistorySessionGuid;
    if (autoCommandHistorySessionGuid && [session.guid isEqualToString:autoCommandHistorySessionGuid]) {
        return YES;
    }
    if (_autocompleteCandidateListItem && session == self.currentSession) {
        return YES;
    }
    return NO;
}

// NOTE: If you change the conditions under which action is taken here also
// update wantsCommandHistoryUpdatesFromSession:
- (void)updateAutoCommandHistoryForPrefix:(NSString *)prefix
                                inSession:(PTYSession *)session
                              popIfNeeded:(BOOL)popIfNeeded {
    // prefix is the partial command line the user is typing; keep it out of the ring.
    RLog(@"ACH prefix=%@ session=%@ popIfNeeded=%@", RLogRedact(prefix, @(prefix.length)), session, @(popIfNeeded));
    // The GUID is nil while no session shows the auto command history.
    // -isEqualToString: is declared nonnull and returns NO for nil.
    NSString *autoCommandHistorySessionGuid = self.autoCommandHistorySessionGuid;
    if (autoCommandHistorySessionGuid && [session.guid isEqualToString:autoCommandHistorySessionGuid]) {
        if (!commandHistoryPopup) {
            commandHistoryPopup = [[CommandHistoryPopupWindowController alloc] initForAutoComplete:YES];
        }
        NSArray<iTermCommandHistoryCommandUseMO *> *commands = [commandHistoryPopup commandsForHost:[session currentHost]
                                                                                     partialCommand:prefix
                                                                                             expand:NO];
        // commands are prior shell command lines (with directories); keep them out of the ring.
        RLog(@"ACH commands=%@", RLogRedact(commands, @(commands.count)));
        if (commands.count) {
            if (popIfNeeded) {
                RLog(@"ACH Pop");
                [commandHistoryPopup popWithDelegate:session inWindow:self.window];
            }
        } else {
            RLog(@"ACH no commands");
            [commandHistoryPopup close];
            return;
        }
        if ([commands count] == 1) {
            iTermCommandHistoryCommandUseMO *commandUse = commands[0];
            if ([commandUse.command isEqualToString:prefix]) {
                RLog(@"ACH one command that equals prefix");
                [commandHistoryPopup close];
                return;
            }
        }
        if (![[commandHistoryPopup window] isVisible]) {
            RLog(@"ACH show");
            [self showAutoCommandHistoryForSession:session];
        }
        RLog(@"ACH load commands");
        [commandHistoryPopup loadCommands:commands
                           partialCommand:prefix
                      sortChronologically:NO];
    }
    if (_autocompleteCandidateListItem && session == self.currentSession) {
        iTermShellHistoryController *history = [iTermShellHistoryController sharedInstance];
        NSArray<NSString *> *commands = [[history commandHistoryEntriesWithPrefix:prefix onHost:[session currentHost]] mapWithBlock:^id(iTermCommandHistoryEntryMO *anObject) {
            return anObject.command;
        }];
        // candidates are shell-history command lines; keep them out of the ring.
        RLog(@"ACH Set candidates=%@", RLogRedact(commands, @(commands.count)));
        [_autocompleteCandidateListItem setCandidates:commands ?: @[]
                                     forSelectedRange:NSMakeRange(0, prefix.length)
                                             inString:prefix];
    }

}

- (void)showAutoCommandHistoryForSession:(PTYSession *)session {
    if ([iTermPreferences boolForKey:kPreferenceAutoCommandHistory]) {
        // Use a delay so we don't get a flurry of windows appearing when restoring arrangements.
        RLog(@"ACH show after 0.2 second delay for session %@", session);
        [self performSelector:@selector(reallyShowAutoCommandHistoryForSession:)
                   withObject:session
                   afterDelay:0.2];
    }
}

- (void)reallyShowAutoCommandHistoryForSession:(PTYSession *)session {
    RLog(@"ACH session=%@ currentSession=%@ window.isKey=%@ currentCommand=%@ eligible=%@",
         session,
         self.currentSession,
         @(self.window.isKeyWindow),
         RLogRedact(session.currentCommand, @(session.currentCommand.length)),
         @(session.eligibleForAutoCommandHistory));
    if ([self currentSession] == session &&
        [[self window] isKeyWindow] &&
        [[session currentCommand] length] > 0 &&
        session.eligibleForAutoCommandHistory) {
        self.autoCommandHistorySessionGuid = session.guid;
        [self updateAutoCommandHistoryForPrefix:[session currentCommand]
                                      inSession:session
                                    popIfNeeded:YES];
    }
}

- (BOOL)autoCommandHistoryIsOpenForSession:(PTYSession *)session {
    return [[commandHistoryPopup window] isVisible] && [self.autoCommandHistorySessionGuid isEqualToString:session.guid];
}

- (IBAction)openAutocomplete:(id)sender {
    if (self.currentSession.isBrowserSession) {
        [self.currentSession.view.browserViewController openAutocomplete];
        return;
    }
    if (!autocompleteView) {
        autocompleteView = [[AutocompleteView alloc] init];
    }
    if ([[autocompleteView window] isVisible]) {
        RLog(@"more");
        [autocompleteView more];
    } else {
        RLog(@"Will open popup");
        [self openPopupWindow:autocompleteView];
        NSString *currentCommand = [[self currentSession] currentCommand];
        [autocompleteView addCommandEntries:[[self currentSession] autocompleteSuggestionsForCurrentCommand]
                                    context:currentCommand];
    }
}

- (BOOL)canSplitPaneVertically:(BOOL)isVertical withBookmark:(Profile *)theBookmark {
    if ([self inInstantReplay]) {
        // Things get very complicated in this case. Just disallow it.
        RLog(@"In instant replay");
        return NO;
    }
    NSFont* asciiFont = [ITAddressBookMgr fontWithDesc:[theBookmark objectForKey:KEY_NORMAL_FONT]
                                      ligaturesEnabled:[iTermProfilePreferences boolForKey:KEY_ASCII_LIGATURES
                                                                                 inProfile:theBookmark]];
    NSFont* nonAsciiFont = [ITAddressBookMgr fontWithDesc:[theBookmark objectForKey:KEY_NON_ASCII_FONT]
                                         ligaturesEnabled:[iTermProfilePreferences boolForKey:KEY_NON_ASCII_LIGATURES
                                                                                    inProfile:theBookmark]];
    NSSize asciiCharSize = [PTYTextView charSizeForFont:asciiFont
                                      horizontalSpacing:[iTermProfilePreferences doubleForKey:KEY_HORIZONTAL_SPACING inProfile:theBookmark]
                                        verticalSpacing:[iTermProfilePreferences doubleForKey:KEY_VERTICAL_SPACING inProfile:theBookmark]];
    NSSize nonAsciiCharSize = [PTYTextView charSizeForFont:nonAsciiFont
                                         horizontalSpacing:[iTermProfilePreferences doubleForKey:KEY_HORIZONTAL_SPACING inProfile:theBookmark]
                                           verticalSpacing:[iTermProfilePreferences doubleForKey:KEY_VERTICAL_SPACING inProfile:theBookmark]];
    NSSize charSize = NSMakeSize(MAX(asciiCharSize.width, nonAsciiCharSize.width),
                                 MAX(asciiCharSize.height, nonAsciiCharSize.height));
    NSSize newSessionSize = NSMakeSize(charSize.width * kVT100ScreenMinColumns + [iTermPreferences sideMargins] * 2,
                                       charSize.height * kVT100ScreenMinRows + [iTermPreferences topBottomMargins] * 2);

    return [[self currentTab] canSplitVertically:isVertical withSize:newSessionSize];
}

- (void)toggleMaximizeActivePane {
    [self.currentTab toggleMaximizeSession:self.currentTab.activeSession];
}

- (void)newWindowWithBookmarkGuid:(NSString*)guid
{
    Profile* bookmark = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
    if (bookmark) {
        [iTermSessionLauncher launchBookmark:bookmark
                                  inTerminal:nil
                          respectTabbingMode:NO
                                  completion:nil];
    }
}

- (void)newTabWithBookmarkGuid:(NSString *)guid {
    Profile* bookmark = [[ProfileModel sharedInstance] bookmarkWithGuid:guid];
    if (bookmark) {
        [iTermSessionLauncher launchBookmark:bookmark
                                  inTerminal:self
                          respectTabbingMode:NO
                                  completion:nil];
    }
}


- (void)recreateTab:(PTYTab *)tab
    withArrangement:(NSDictionary *)arrangement
           sessions:(NSArray *)sessions
           archives:(iTermUndoCloseArchives *)archives
             revive:(BOOL)revive {
    RLog(@"Re-create tab");
    if (archives) {
        arrangement = [archives tabArrangementBySubstitutingArchivesIn:arrangement];
    }
    NSInteger tabIndex = [_contentView.tabView indexOfTabViewItemWithIdentifier:tab];
    if (tabIndex == NSNotFound) {
        RLog(@"The requested tab does not exist any more");
        [self addTabsForArchives:archives];
        return;
    }
    RLog(@"OK");
    // Revived sessions that were floats go back as floats. Only the tiled layout is rebuilt from
    // the arrangement, and live floats are left alone.
    NSMutableArray<PTYSession *> *floatingRevived = [NSMutableArray array];
    NSMutableArray<PTYSession *> *tiledRevived = [NSMutableArray array];
    for (PTYSession *session in sessions) {
        if ([PTYTab floatingPaneRecordForSessionWithGUID:session.guid inArrangement:arrangement]) {
            [floatingRevived addObject:session];
        } else {
            [tiledRevived addObject:session];
        }
    }
    NSDictionary *fullArrangement = arrangement;
    arrangement = [PTYTab arrangementWithoutFloatingPanes:arrangement];
    sessions = tiledRevived;
    void (^restoreFloats)(void) = ^{
        for (PTYSession *session in floatingRevived) {
            if (revive) {
                [session revive];
            }
            [tab addRevivedFloatingSession:session fromArrangement:fullArrangement];
        }
    };
    // Floats whose undo window ran out are gone. Each comes back as a float made from the archive
    // in its record.
    NSMutableArray<NSString *> *archivedFloatGUIDs = [NSMutableArray array];
    for (NSString *guid in archives.sessionGUIDs) {
        if ([PTYTab floatingPaneRecordForSessionWithGUID:guid inArrangement:fullArrangement]) {
            [archivedFloatGUIDs addObject:guid];
        }
    }
    if (tiledRevived.count == 0 && (floatingRevived.count > 0 || archivedFloatGUIDs.count > 0)) {
        RLog(@"Only floating panes come back; the tiled layout is unchanged");
        restoreFloats();
        NSMutableSet<NSString *> *restoredGUIDs = [NSMutableSet set];
        for (NSString *guid in archivedFloatGUIDs) {
            RLog(@"Restore archived float %@", guid);
            if ([tab addArchivedFloatingSessionWithGUID:guid fromArrangement:fullArrangement]) {
                [restoredGUIDs addObject:guid];
            }
        }
        // Other archives, and floats that could not be restored, get tabs of their own.
        [self addTabsForArchives:archives excludingSessionGUIDs:restoredGUIDs];
        return;
    }
    NSMutableArray *allSessions = [NSMutableArray array];
    [allSessions addObjectsFromArray:sessions];
    // Floating panes are not rebuilt from the arrangement; they stay as they are.
    [allSessions addObjectsFromArray:[tab tiledSessions]];
    NSDictionary<NSString *, PTYSession *> *theMap = [PTYTab sessionMapWithArrangement:arrangement
                                                                              sessions:allSessions];

    BOOL ok = (theMap != nil);
    if (ok) {
        RLog(@"Found session map");
        // Make sure the proposed tab has at least all the sessions already in the current tab.
        for (PTYSession *sessionInExistingTab in [tab tiledSessions]) {
            BOOL found = NO;
            for (PTYSession *sessionInProposedTab in [theMap allValues]) {
                if (sessionInProposedTab == sessionInExistingTab) {
                    RLog(@"A session in the tab matches a session in the map");
                    found = YES;
                    break;
                }
            }
            if (!found) {
                RLog(@"No session in the tab matches any session in the map");
                ok = NO;
                break;
            }
        }
    }
    if (!ok) {
        RLog(@"Can't do it. Just add each session as its own tab.");
        for (PTYSession *session in sessions) {
            if (revive) {
                [session revive];
            }
            [self addRevivedSession:session];
        }
        restoreFloats();
        [self addTabsForArchives:archives];
        return;
    }
    if (revive) {
        for (PTYSession *session in sessions) {
            assert([session revive]);
        }
    }

    RLog(@"Replace tab with temporary tab");
    PTYSession *originalActiveSession = [tab activeSession];
    PTYTab *temporaryTab = [PTYTab tabWithArrangement:arrangement
                                                named:nil
                                           inTerminal:nil
                                      hasFlexibleView:NO
                                              viewMap:nil
                                           sessionMap:theMap
                                       tmuxController:nil
                                   partialAttachments:nil
                                     reservedTabGUIDs:[self tabGUIDs]
                                              options:nil];
    [tab replaceWithContentsOfTab:temporaryTab];
    [tab updatePaneTitles];
    [tab setActiveSession:nil];
    [tab setActiveSession:originalActiveSession];
    restoreFloats();
}

- (void)addTabWithArrangement:(NSDictionary *)arrangement
                     uniqueId:(int)tabUniqueId
                     sessions:(NSArray *)sessions
                     archives:(iTermUndoCloseArchives *)archives
                 predecessors:(NSArray *)predecessors {
    RLog(@"Begin with %@ sessions", @(sessions.count));
    if (archives) {
        arrangement = [archives tabArrangementBySubstitutingArchivesIn:arrangement];
    }
    DLog(@"construct session map with sessions: %@\nArrangement:\n%@", sessions, arrangement);
    NSDictionary<NSString *, PTYSession *> *sessionMap = [PTYTab sessionMapWithArrangement:arrangement
                                                                                  sessions:sessions];
    if (!sessionMap) {
        RLog(@"Failed to create a session map");
        // Can't do it. Just add each session as its own tab.
        for (PTYSession *session in sessions) {
            RLog(@"Revive %@", session);
            if ([session revive]) {
                RLog(@"Succeeded. Add revived session as a tab");
                [self addRevivedSession:session];
            }
        }
        [self addTabsForArchives:archives];
        return;
    }

    RLog(@"Creating a tab to receive the arrangement");
    PTYTab *tab = [PTYTab tabWithArrangement:arrangement
                                       named:nil
                                  inTerminal:self
                             hasFlexibleView:NO
                                     viewMap:nil
                                  sessionMap:sessionMap
                              tmuxController:nil
                          partialAttachments:nil
                            reservedTabGUIDs:[self tabGUIDs]
                                     options:nil];
    tab.uniqueId = tabUniqueId;
    for (NSString *theKey in sessionMap) {
        PTYSession *session = sessionMap[theKey];
        RLog(@"Revive %@", session);
        [session revive];
    }

    [self insertTab:tab atIndex:[self indexForTabWithPredecessors:predecessors]];
    [tab didAddToTerminal:self withArrangement:arrangement];
    [self validateRestoredTabGroupOfTab:tab];
}

- (void)addTabsForArchives:(iTermUndoCloseArchives *)archives {
    [self addTabsForArchives:archives excludingSessionGUIDs:[NSSet set]];
}

- (void)addTabsForArchives:(iTermUndoCloseArchives *)archives
     excludingSessionGUIDs:(NSSet<NSString *> *)excludedGUIDs {
    for (NSDictionary *arrangement in [archives standaloneTabArrangementsExcludingSessionGUIDs:excludedGUIDs]) {
        RLog(@"Add a tab for an archived session");
        PTYTab *tab = [PTYTab tabWithArrangement:arrangement
                                           named:nil
                                      inTerminal:self
                                 hasFlexibleView:NO
                                         viewMap:nil
                                      sessionMap:nil
                                  tmuxController:nil
                              partialAttachments:nil
                                reservedTabGUIDs:[self tabGUIDs]
                                         options:nil];
        if (!tab) {
            continue;
        }
        [self insertTab:tab atIndex:[self numberOfTabs]];
        [tab didAddToTerminal:self withArrangement:arrangement];
        [self validateRestoredTabGroupOfTab:tab];
    }
}

- (NSUInteger)indexOfTabWithUniqueId:(int)uniqueId {
    NSUInteger i = 0;
    for (PTYTab *tab in self.tabs) {
        if (tab.uniqueId == uniqueId) {
            return i;
        }
        i++;
    }
    return NSNotFound;
}

- (int)indexForTabWithPredecessors:(NSArray *)predecessors {
    int index = 0;
    for (NSNumber *uniqueIdNumber in predecessors) {
        int uniqueId = [uniqueIdNumber intValue];
        NSUInteger theIndex = [self indexOfTabWithUniqueId:uniqueId];
        if (theIndex != NSNotFound && theIndex + 1 > index) {
            index = theIndex + 1;
        }
    }
    return index;
}

// newSession is either a newly created session (if performSetup is YES) or an existing session that is joining a new split pane.
- (void)splitVertically:(BOOL)isVertical
                 before:(BOOL)before
          addingSession:(PTYSession *)newSession
          targetSession:(PTYSession *)targetSession
           performSetup:(BOOL)performSetup {
    RLog(@"splitVertically:%@ before:%@ addingSession:%@ targetSession:%@ performSetup:%@ self=%@",
         @(isVertical), @(before), newSession, targetSession, @(performSetup), self);
    // Callers of this method cannot be refused (the session already exists), so a split aimed at a
    // floating pane is redirected.
    targetSession = [[self tabForSession:targetSession] splitTargetForSession:targetSession] ?: targetSession;
    // The relayout must not let the pane under a still pointer take focus.
    [[iTermPaneFocusFollowsMouse shared] freeze];
    NSColor *tabColor;
    PTYTab *tab = [self tabForSession:targetSession] ?: [self currentTab];
    if (newSession.tabColor) {
        // The new session came with a tab color of its own so don't inherit.
        tabColor = newSession.tabColor;
    } else {
        // Inherit from tab.
        tabColor = [[[_contentView.tabBarControl tabColorForTabViewItem:[tab tabViewItem]] retain] autorelease];
    }
    SessionView *originalNewSessionView = [[newSession.view retain] autorelease];

    // This assigns to newSession.view
    [tab splitVertically:isVertical
              newSession:newSession
                  before:before
           targetSession:targetSession];

    NSSize size = [newSession.view frame].size;
    if (performSetup) {
        // Adding a newly created session into a new split
        [self setupSession:newSession withSize:&size];
    } else {
        // Moving an existing session (newSession) into a new split
        [newSession setScrollViewDocumentView];

        // SessionView doesn't have any state that survives being moved except the browser view & view controller
        // and progress bar state.
        newSession.view.progress = originalNewSessionView.progress;
        newSession.view.enableProgressBars = originalNewSessionView.enableProgressBars;
        newSession.view.progressBarHeight = originalNewSessionView.progressBarHeight;
        newSession.view.progressBarColorScheme = originalNewSessionView.progressBarColorScheme;
        if (originalNewSessionView.browserViewController) {
            [newSession.view setBrowserViewController:originalNewSessionView.browserViewController
                                           initialURL:nil
                                      restorableState:nil];
        }
    }
    if (!performSetup) {
        [newSession.view.scrollview setFrameSize:[newSession.view frame].size];
    }
    [self fitTabsToWindow];

    if (targetSession == [[self currentTab] activeSession] && [self newPaneTakesFocus]) {
        [[self currentTab] setActiveSession:newSession];
    }
    [tab recheckBlur];
    [tab numberOfSessionsDidChange];
    [self setDimmingForSessions];
    for (PTYSession *session in self.currentTab.sessions) {
        [session.view updateDim];
    }
    if ([[ProfileModel sessionsInstance] bookmarkWithGuid:newSession.profile[KEY_GUID]] &&
        targetSession.isDivorced) {
        // We know the GUID is unique and in sessions instance and the original guid is already set.
        // This might be possible to do earlier, but I'm afraid of introducing bugs.
        // Only inherit if targetSession is actually divorced - otherwise we'd clear newSession's
        // overriddenFields, breaking the invariant that a divorced session's GUID is in sessionsInstance.
        [newSession inheritDivorceFrom:targetSession
                                decree:[NSString stringWithFormat:@"Split vertically with guid %@",
                                        newSession.profile[KEY_GUID]]];
    }
    if (![newSession.tabColor isEqual:tabColor] && newSession.tabColor != tabColor) {
        newSession.tabColor = tabColor;
        [self updateTabColors];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermNumberOfSessionsDidChange"
                                                        object:self
                                                      userInfo:nil];
}

- (void)willSplitTmuxPane {
    for (PTYSession *session in self.allSessions) {
        session.sessionIsSeniorToTmuxSplitPane = YES;
    }
}

- (void)didFailToSplitTmuxPane {
    for (PTYSession *session in self.allSessions) {
        session.sessionIsSeniorToTmuxSplitPane = NO;
    }
}

- (iTermSessionFactory *)sessionFactory {
    if (!_sessionFactory) {
        _sessionFactory = [[iTermSessionFactory alloc] init];
    }
    return _sessionFactory;
}

- (void)asyncSplitVertically:(BOOL)isVertical
                      before:(BOOL)before
                     profile:(Profile *)theBookmark
               targetSession:(PTYSession *)targetSession
                  completion:(void (^)(PTYSession *, BOOL ok))completion
                       ready:(void (^)(PTYSession *, BOOL ok))ready {
    [self asyncSplitVertically:isVertical
                        before:before
                       profile:theBookmark
                 targetSession:targetSession
                       command:nil
                   environment:nil
                     directory:nil
                    completion:completion
                         ready:ready];
}

- (void)asyncSplitVertically:(BOOL)isVertical
                      before:(BOOL)before
                     profile:(Profile *)theBookmark
               targetSession:(PTYSession *)targetSession
                     command:(NSString *)command
                 environment:(NSDictionary<NSString *, NSString *> *)environment
                   directory:(NSString *)directory
                  completion:(void (^)(PTYSession *, BOOL ok))completion
                       ready:(void (^)(PTYSession *, BOOL ok))ready {
    if (_layoutLocked) {
        RLog(@"Layout is locked, refusing to split");
        if (ready) {
            ready(nil, NO);
        }
        if (completion) {
            completion(nil, NO);
        }
        return;
    }
    if ([targetSession isTmuxClient]) {
        [self willSplitTmuxPane];
        TmuxController *controller = [targetSession tmuxController];
        [controller selectPane:targetSession.tmuxPane];
        [controller splitWindowPane:[targetSession tmuxPane]
                         vertically:isVertical
                              scope:[[self tabForSession:targetSession] variablesScope]
                   initialDirectory:[iTermInitialDirectory initialDirectoryFromProfile:targetSession.profile objectType:iTermPaneObject]
                         completion:^(int wp) {
            if (wp < 0) {
                [self didFailToSplitTmuxPane];
                if (completion) {
                    completion(nil, NO);
                }
                if (ready) {
                    ready(nil, NO);
                }
                return;
            }

            [controller whenPaneRegistered:wp call:^(PTYSession *newSession) {
                if (completion) {
                    completion(newSession, YES);
                }
                if (ready) {
                    ready(newSession, YES);
                }
            }];
        }];
        return;
    }

    // A pointer binding for a split with a profile that has since been deleted passes nil, and
    // profileIsWellFormed: accepts nil. -[iTermSessionFactory newSessionWithProfile:parent:]
    // asserts it is nonnil.
    if (!theBookmark || ![iTermSessionLauncher profileIsWellFormed:theBookmark]) {
        RLog(@"Refusing to split with profile %@", RLogRedact(theBookmark[KEY_NAME], @"[name]"));
        if (ready) {
            ready(nil, NO);
        }
        if (completion) {
            completion(nil, NO);
        }
        return;
    }
    targetSession = [[self tabForSession:targetSession] splitTargetForSession:targetSession] ?: targetSession;
    PTYSession *currentSession = [self currentSession];
    if (directory) {
        PTYSession *session = [self splitVertically:isVertical
                                             before:before
                                            profile:theBookmark
                                      targetSession:targetSession
                                            command:command
                                        environment:environment
                                             oldCWD:directory
                                     forceUseOldCWD:YES
                                        parentScope:currentSession.variablesScope
                                         completion:ready];
        if (completion) {
            completion(session, YES);
        }
        return;
    }
    if (currentSession) {
        [currentSession asyncInitialDirectoryForNewSessionBasedOnCurrentDirectoryWithSSHIdentity:theBookmark.sshIdentity
                                                                                       completion:^(NSString *oldCWD) {
            RLog(@"Get local pwd so I can split: %@", RLogRedact(oldCWD, @"[path]"));
            PTYSession *session = [self splitVertically:isVertical
                                                 before:before
                                                profile:theBookmark
                                          targetSession:targetSession
                                                command:command
                                            environment:environment
                                                 oldCWD:oldCWD
                                         forceUseOldCWD:NO
                                            parentScope:currentSession.variablesScope
                                             completion:ready];
            if (completion) {
                completion(session, YES);
            }
        }];
        return;
    }

    ITBetaAssert(NO, @"This should be impossible! Splitting without a current session.");
    PTYSession *session = [self splitVertically:isVertical
                                         before:before
                                        profile:theBookmark
                                  targetSession:targetSession
                                        command:command
                                    environment:environment
                                         oldCWD:nil
                                 forceUseOldCWD:NO
                                     parentScope:nil
                                     completion:ready];
    if (completion) {
        completion(session, YES);
    }
}

- (PTYSession *)splitVertically:(BOOL)isVertical
                         before:(BOOL)before
                        profile:(Profile *)theBookmark
                  targetSession:(PTYSession *)targetSession
                        command:(NSString *)command
                    environment:(NSDictionary<NSString *, NSString *> *)environment
                         oldCWD:(NSString *)oldCWD
                 forceUseOldCWD:(BOOL)forceUseOldCWD
                    parentScope:(iTermVariableScope *)parentScope
                     completion:(void (^)(PTYSession *, BOOL))completion {
    if ([targetSession isTmuxClient]) {
        [self willSplitTmuxPane];
        TmuxController *controller = [targetSession tmuxController];
        [controller selectPane:targetSession.tmuxPane];
        [controller splitWindowPane:[targetSession tmuxPane]
                         vertically:isVertical
                              scope:[[self tabForSession:targetSession] variablesScope]
                   initialDirectory:[iTermInitialDirectory initialDirectoryFromProfile:targetSession.profile objectType:iTermPaneObject]
                         completion:nil];
        if (completion) {
            completion(nil, NO);
        }
        return nil;
    }
    RLog(@"--------- splitVertically -----------");
    targetSession = [[self tabForSession:targetSession] splitTargetForSession:targetSession] ?: targetSession;
    // An async split looks up the working directory before it gets here, and the target can leave
    // this window in the meantime (closed, or moved to another window). Splitting the current tab
    // instead would trip PTYTab's assertion that the target is in its split tree.
    PTYTab *targetTab = [self tabForSession:targetSession];
    if (!targetTab || ![self.tabs containsObject:targetTab]) {
        RLog(@"Not splitting because target session %@ is not in this window", targetSession);
        if (completion) {
            completion(nil, NO);
        }
        return nil;
    }
    if (![self canSplitPaneVertically:isVertical withBookmark:theBookmark]) {
        RLog(@"Beep: can't split");
        NSBeep();
        return nil;
    }

    if ([[ProfileModel sessionsInstance] bookmarkWithGuid:theBookmark[KEY_GUID]]) {
        // We were given a profile that belongs to an existing divorced session.
        //
        // Don't want to have two divorced sessions with the same guid. Allocate a new sessions
        // instance bookmark with a unique GUID. The isDivorced flag gets set later,
        // by splitVertically:before:...
        NSMutableDictionary *temp = [[theBookmark mutableCopy] autorelease];
        temp[KEY_GUID] = [ProfileModel freshGuid];
        Profile *originalBookmark = targetSession.originalProfile;
        temp[KEY_ORIGINAL_GUID] = [[originalBookmark[KEY_GUID] copy] autorelease];
        [[ProfileModel sessionsInstance] addBookmark:temp];
        theBookmark = temp;
    }
    PTYSession* newSession = [[self.sessionFactory newSessionWithProfile:theBookmark
                                                                  parent:targetSession] autorelease];
    [self splitVertically:isVertical
                   before:before
            addingSession:newSession
            targetSession:targetSession
             performSetup:YES];
    // it2 clone's own split brings the state already.
    if (!environment[iTermCloneSessionBuiltInFunction.environmentVariable]) {
        [[iTermCloneHint shared] paneWasSplitFrom:targetSession into:newSession vertically:isVertical];
    }

    __weak __typeof(self) weakSelf = self;
    iTermSessionAttachOrLaunchRequest *launchRequest =
    [iTermSessionAttachOrLaunchRequest launchRequestWithSession:newSession
                                                      canPrompt:YES
                                                     objectType:iTermPaneObject
                                            hasServerConnection:NO
                                               serverConnection:(iTermGeneralServerConnection){}
                                                      urlString:nil
                                                   allowURLSubs:NO
                                                    environment:environment ?: @{}
                                                    customShell:[ITAddressBookMgr customShellForProfile:theBookmark]
                                                         oldCWD:oldCWD
                                                 forceUseOldCWD:forceUseOldCWD
                                                        command:command
                                                         isUTF8:nil
                                                  substitutions:nil
                                               windowController:self
                                                          ready:^(BOOL ok) {
        if (!ok) {
            RLog(@"Launch failed");
            [newSession terminate];
            [[weakSelf tabForSession:newSession] removeSession:newSession];
        }
    }
                                                     completion:completion];
    [self.sessionFactory attachOrLaunchWithRequest:launchRequest];
    return newSession;
}

#pragma mark - Floating panes

// A mouse-down anywhere in a floating pane (its text, title bar, scroller or resize band) raises
// it before any view handles the event, so a drag-selection in a covered float happens in front.
- (void)ptyWindow:(NSWindow *)window willDeliverMouseDown:(NSEvent *)event {
    NSView *frameView = window.contentView.superview ?: window.contentView;
    NSView *hit = [frameView hitTest:event.locationInWindow];
    for (NSView *view = hit; view; view = view.superview) {
        if ([view isKindOfClass:[iTermFloatingPaneView class]]) {
            iTermFloatingPaneView *pane = (iTermFloatingPaneView *)view;
            for (PTYTab *tab in self.tabs) {
                if ([tab.floatingPanes containsObject:pane]) {
                    [tab bringFloatingPaneToFront:pane];
                    return;
                }
            }
            return;
        }
    }
}

- (BOOL)canCreateFloatingPane {
    return self.currentSession != nil && [self canCreateFloatingPaneInTab:self.currentTab];
}

- (BOOL)canCreateFloatingPaneInTab:(PTYTab *)tab {
    return (tab != nil &&
            !_layoutLocked &&
            (![tab isTmuxTab] || tab.tmuxController.supportsFloatingPanes) &&
            ![self inInstantReplay]);
}

- (BOOL)canInstallNativeFloatingPane {
    return [PseudoTerminal canInstallNativeFloatingPaneWhenFloatsAllowed:[self canCreateFloatingPane]
                                                        currentTabIsTmux:self.currentTab.isTmuxTab];
}

- (BOOL)canInstallNativeFloatingPaneInTab:(PTYTab *)tab {
    return [PseudoTerminal canInstallNativeFloatingPaneWhenFloatsAllowed:[self canCreateFloatingPaneInTab:tab]
                                                        currentTabIsTmux:tab.isTmuxTab];
}

// A tmux tab's layout is rebuilt from tmux's pane ids, so a session tmux doesn't know about can't
// live there, even as a float. Callers that are refused open the session elsewhere, such as in a
// new tab.
+ (BOOL)canInstallNativeFloatingPaneWhenFloatsAllowed:(BOOL)canCreateFloatingPane
                                     currentTabIsTmux:(BOOL)currentTabIsTmux {
    return canCreateFloatingPane && !currentTabIsTmux;
}

// The next tmux layout change would remove a session tmux doesn't know about from a tmux tab.
// Callers that are refused open the session elsewhere, such as in a new tab.
- (BOOL)canInstallNativeSplitPane {
    return !self.currentTab.isTmuxTab;
}

- (IBAction)newFloatingPaneWithCurrentProfile:(id)sender {
    [self newFloatingPaneWithProfile:[self profileForSplittingCurrentSession]];
}

- (void)newFloatingPaneWithProfile:(Profile *)profile {
    if (![self canCreateFloatingPane]) {
        RLog(@"Can't create a floating pane");
        NSBeep();
        return;
    }
    if (self.currentTab.isTmuxTab) {
        // tmux creates, places and sizes it, with the session's own settings rather than a profile.
        [self.currentTab.tmuxController newFloatingPaneNearPane:self.currentSession.tmuxPane];
        return;
    }
    if (![iTermSessionLauncher profileIsWellFormed:profile]) {
        return;
    }
    PTYTab *tab = [self currentTab];
    PTYSession *currentSession = [self currentSession];
    __weak __typeof(self) weakSelf = self;
    [currentSession asyncInitialDirectoryForNewSessionBasedOnCurrentDirectoryWithSSHIdentity:profile.sshIdentity
                                                                                   completion:^(NSString *oldCWD) {
        [weakSelf addFloatingPaneToTab:tab
                               profile:profile
                         parentSession:currentSession
                                oldCWD:oldCWD
                            completion:nil];
    }];
}

- (iTermFloatingPaneView *)activeFloatingPane {
    return [self.currentTab floatingPaneForSession:self.currentSession];
}

- (IBAction)bringFloatingPaneToFront:(id)sender {
    iTermFloatingPaneView *pane = [self activeFloatingPane];
    if (pane) {
        [self.currentTab bringFloatingPaneToFront:pane];
    }
}

- (IBAction)sendFloatingPaneToBack:(id)sender {
    iTermFloatingPaneView *pane = [self activeFloatingPane];
    if (pane) {
        [self.currentTab sendFloatingPaneToBack:pane];
    }
}

// A synthetic session (instant replay, filter, zoom) is swapped in for the float's own, so the
// float cannot leave its wrapper until it ends.
- (BOOL)sessionMayChangeForm:(PTYSession *)session inTab:(PTYTab *)tab {
    return (session != nil &&
            tab != nil &&
            !_layoutLocked &&
            !session.locked &&
            session.liveSession == nil &&
            ![self inInstantReplay] &&
            [tab tmuxAllowsChangingFloatingPanes] &&
            [tab tmuxAllowsChangingWhichPanesFloat]);
}

- (BOOL)canDockFloatingSession:(PTYSession *)session {
    PTYTab *tab = [self tabForSession:session];
    return ([self sessionMayChangeForm:session inTab:tab] &&
            [tab floatingPaneForSession:session] != nil);
}

// Moves the active float into the tiled layout.
- (IBAction)dockFloatingPane:(id)sender {
    [self dockFloatingSession:self.currentSession];
}

// Moves a float into the tiled layout, to the right of the tiled pane used most recently.
- (void)dockFloatingSession:(PTYSession *)session {
    if (![self canDockFloatingSession:session]) {
        return;
    }
    PTYTab *tab = [self tabForSession:session];
    DLog(@"Dock %@ (tmux pane %d) in %@", session, session.tmuxPane, tab);
    if (tab.isTmuxTab) {
        // tmux decides where it goes.
        [tab.tmuxController tileFloatingPane:session.tmuxPane];
        return;
    }
    PTYSession *target = [tab mostRecentlyActiveTiledSession];
    if (!target) {
        return;
    }
    DLog(@"Dock next to %@", target);
    const BOOL wasActive = (tab.activeSession == session);
    [[session retain] autorelease];
    [[session.view retain] autorelease];
    [tab removeSessionForReinstallation:session];
    [self splitVertically:YES
                   before:NO
            addingSession:session
            targetSession:target
             performSetup:NO];
    [tab fitSessionToCurrentViewSize:session];
    if ([self reinstalledSessionTakesFocus:wasActive]) {
        [tab setActiveSessionRestoringFocus:session];
    }
}

// A tiled pane must be left behind, natively and in tmux, although tmux itself allows a window with
// only floats. A workgroup member must not become a float, the rule a drop or a swap that would
// float one also follows; floats cannot enter a workgroup, so docking needs no such check.
- (BOOL)canFloatTiledSession:(PTYSession *)session {
    PTYTab *tab = [self tabForSession:session];
    return ([self sessionMayChangeForm:session inTab:tab] &&
            ![tab sessionIsFloating:session] &&
            session.workgroupInstance == nil &&
            tab.tiledSessions.count >= 2 &&
            (!tab.isTmuxTab || session.isTmuxClient));
}

// Whether a pane the user just made takes focus. Not with focus follows mouse, where the pointer
// decides, unless the advanced setting says so.
- (BOOL)newPaneTakesFocus {
    return (![iTermPreferences boolForKey:kPreferenceKeyFocusFollowsMouse] ||
            [iTermAdvancedSettingsModel focusNewSplitPaneWithFocusFollowsMouse]);
}

// Whether a pane that changed form, from tiled to float or back, has focus afterward. It keeps focus
// if it had it, and otherwise takes it by the rule for a new pane. The same rule for both directions.
- (BOOL)reinstalledSessionTakesFocus:(BOOL)wasActive {
    return wasActive || [self newPaneTakesFocus];
}

// Makes the active tiled pane a float in its own tab.
- (IBAction)moveSessionToFloatingPane:(id)sender {
    [self floatTiledSession:self.currentSession];
}

// Lifts a tiled session out of the layout into a new float, sized and placed like a new one.
- (void)floatTiledSession:(PTYSession *)session {
    if (![self canFloatTiledSession:session]) {
        return;
    }
    PTYTab *tab = [self tabForSession:session];
    DLog(@"Float %@ (tmux pane %d) in %@", session, session.tmuxPane, tab);
    // The user asked to see this pane as a float, whether or not it takes focus.
    tab.floatingPanesHidden = NO;
    if (tab.isTmuxTab) {
        // tmux decides where it goes.
        [tab.tmuxController floatTiledPane:session.tmuxPane];
        return;
    }
    // The relayout must not let the pane under a still pointer take focus. Docking needs no such
    // call, since the split it goes through makes it.
    [[iTermPaneFocusFollowsMouse shared] freeze];
    const BOOL wasActive = (tab.activeSession == session);
    [[session retain] autorelease];
    [[session.view retain] autorelease];
    // This unmaximizes the tab if it was maximized.
    [tab removeSessionForReinstallation:session];
    iTermFloatingPaneView *pane = [tab installNewlyPlacedFloatingSession:session];
    [tab didInstallFloatingPane:pane session:session activate:[self reinstalledSessionTakesFocus:wasActive]];
}

// The float to activate next: the frontmost when a tiled pane is active, otherwise the one after the
// active float in back-to-front order, wrapping around. The chosen float is raised where z-order can
// change, which keeps the active float at the front; where it can't (tmux 3.7) the order is fixed and
// the index still visits every float. Nil if there is no other. Floats hidden with the toggle count:
// like Next Pane and cmd-opt-N, this can land on one, and focus entering a float shows the floats.
// Floats tmux hides (while its window is zoomed) don't, since activating one would not show it.
- (PTYSession *)nextFloatingSessionToSelect {
    PTYTab *tab = self.currentTab;
    if (tab == nil) {
        return nil;
    }
    NSArray<PTYSession *> *floats = [tab.floatingSessions filteredArrayUsingBlock:^BOOL(PTYSession *session) {
        return ![tab floatingPaneForSession:session].isHiddenByTmux;
    }];
    if (floats.count == 0) {
        return nil;
    }
    PTYSession *current = self.currentSession;
    const NSUInteger index = [floats indexOfObject:current];
    PTYSession *session = (index == NSNotFound) ? floats.lastObject : floats[(index + 1) % floats.count];
    return session == current ? nil : session;
}

- (IBAction)selectNextFloatingPane:(id)sender {
    PTYSession *session = [self nextFloatingSessionToSelect];
    if (!session) {
        return;
    }
    // Raise it, where z-order can change, so the active float is on top. Plain activation: a float
    // that shows while a pane is maximized stays visible, natively and in tmux (a float tmux shows
    // over its zoom), and setActiveSessionPreservingMaximization: would unzoom and then zoom the
    // float itself.
    PTYTab *tab = self.currentTab;
    [tab bringFloatingPaneToFront:[tab floatingPaneForSession:session]];
    [tab setActiveSession:session];
}

- (IBAction)toggleFloatingPanesHidden:(id)sender {
    PTYTab *tab = self.currentTab;
    tab.floatingPanesHidden = !tab.floatingPanesHidden;
}

- (void)moveActiveFloatingPaneByColumns:(int)columns rows:(int)rows {
    iTermFloatingPaneView *pane = [self activeFloatingPane];
    if (!pane || _layoutLocked || self.currentSession.locked || ![self.currentTab tmuxAllowsChangingFloatingPanes]) {
        return;
    }
    if (self.currentTab.isTmuxTab) {
        [self.currentTab.tmuxController moveFloatingPane:self.currentSession.tmuxPane byColumns:columns rows:rows];
        return;
    }
    [iTermFloatingPaneLayout moveFloatingPane:pane session:self.currentSession columns:columns rows:rows];
    [self.currentTab floatingPanesDidChange];
}

- (IBAction)moveFloatingPaneUp:(id)sender {
    [self moveActiveFloatingPaneByColumns:0 rows:-1];
}

- (IBAction)moveFloatingPaneDown:(id)sender {
    [self moveActiveFloatingPaneByColumns:0 rows:1];
}

- (IBAction)moveFloatingPaneLeft:(id)sender {
    [self moveActiveFloatingPaneByColumns:-1 rows:0];
}

- (IBAction)moveFloatingPaneRight:(id)sender {
    [self moveActiveFloatingPaneByColumns:1 rows:0];
}

// Creates a session, adds it to `tab` as a floating pane in front of the others, makes it active,
// and launches it.
- (PTYSession *)addFloatingPaneToTab:(PTYTab *)tab
                             profile:(Profile *)profile
                       parentSession:(PTYSession *)parentSession
                              oldCWD:(NSString *)oldCWD
                          completion:(void (^)(PTYSession *, BOOL))completion {
    return [self addFloatingPaneToTab:tab
                              profile:profile
                        parentSession:parentSession
                               oldCWD:oldCWD
                       forceUseOldCWD:NO
                              command:nil
                          environment:@{}
                           completion:completion];
}

- (PTYSession *)addFloatingPaneToTab:(PTYTab *)tab
                             profile:(Profile *)profile
                       parentSession:(PTYSession *)parentSession
                             command:(NSString *)command
                         environment:(NSDictionary<NSString *, NSString *> *)environment
                           directory:(NSString *)directory
                          completion:(void (^)(PTYSession *, BOOL))completion {
    return [self addFloatingPaneToTab:tab
                              profile:profile
                        parentSession:parentSession
                               oldCWD:directory
                       forceUseOldCWD:directory != nil
                              command:command
                          environment:environment ?: @{}
                           completion:completion];
}

- (PTYSession *)addFloatingPaneToTab:(PTYTab *)tab
                             profile:(Profile *)profile
                       parentSession:(PTYSession *)parentSession
                              oldCWD:(NSString *)oldCWD
                      forceUseOldCWD:(BOOL)forceUseOldCWD
                             command:(NSString *)command
                         environment:(NSDictionary<NSString *, NSString *> *)environment
                          completion:(void (^)(PTYSession *, BOOL))completion {
    if (![self.tabs containsObject:tab]) {
        RLog(@"Tab %@ is gone; not adding a floating pane", tab);
        return nil;
    }
    if ([[ProfileModel sessionsInstance] bookmarkWithGuid:profile[KEY_GUID]]) {
        // Same as splitting: don't let two divorced sessions share a guid.
        NSMutableDictionary *temp = [[profile mutableCopy] autorelease];
        temp[KEY_GUID] = [ProfileModel freshGuid];
        temp[KEY_ORIGINAL_GUID] = [[parentSession.originalProfile[KEY_GUID] copy] autorelease];
        [[ProfileModel sessionsInstance] addBookmark:temp];
        profile = temp;
    }
    PTYSession *newSession = [[self.sessionFactory newSessionWithProfile:profile
                                                                  parent:parentSession] autorelease];
    [self installNewFloatingSession:newSession inTab:tab parentSession:parentSession];

    __weak __typeof(self) weakSelf = self;
    iTermSessionAttachOrLaunchRequest *launchRequest =
    [iTermSessionAttachOrLaunchRequest launchRequestWithSession:newSession
                                                      canPrompt:YES
                                                     objectType:iTermPaneObject
                                            hasServerConnection:NO
                                               serverConnection:(iTermGeneralServerConnection){}
                                                      urlString:nil
                                                   allowURLSubs:NO
                                                    environment:environment
                                                    customShell:[ITAddressBookMgr customShellForProfile:profile]
                                                         oldCWD:oldCWD
                                                 forceUseOldCWD:forceUseOldCWD
                                                        command:command
                                                         isUTF8:nil
                                                  substitutions:nil
                                               windowController:self
                                                          ready:^(BOOL ok) {
        if (!ok) {
            RLog(@"Launch of floating pane failed");
            [newSession terminate];
            [[weakSelf tabForSession:newSession] removeSession:newSession];
        }
    }
                                                     completion:completion];
    [self.sessionFactory attachOrLaunchWithRequest:launchRequest];
    return newSession;
}

- (void)installNewFloatingSession:(PTYSession *)newSession
                            inTab:(PTYTab *)tab
                    parentSession:(PTYSession *)parentSession {
    [self setupSession:newSession withSize:nil];
    iTermFloatingPaneView *pane = [tab installNewlyPlacedFloatingSession:newSession];
    [tab didInstallFloatingPane:pane session:newSession activate:[self newPaneTakesFocus]];
    if ([[ProfileModel sessionsInstance] bookmarkWithGuid:newSession.profile[KEY_GUID]] &&
        parentSession.isDivorced) {
        [newSession inheritDivorceFrom:parentSession
                                decree:[NSString stringWithFormat:@"New floating pane with guid %@",
                                        newSession.profile[KEY_GUID]]];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermNumberOfSessionsDidChange"
                                                        object:self
                                                      userInfo:nil];
}

- (Profile *)profileForSplittingCurrentSession {
    return [self.currentSession profileForSplit] ?: [[ProfileModel sharedInstance] defaultBookmark];
}

- (IBAction)splitVertically:(id)sender {
    [self asyncSplitVertically:YES
                        before:NO
                       profile:[self profileForSplittingCurrentSession]
                 targetSession:[[self currentTab] activeSession]
                    completion:nil
                         ready:nil];
}

- (IBAction)splitHorizontally:(id)sender {
    [self asyncSplitVertically:NO
                        before:NO
                       profile:[self profileForSplittingCurrentSession]
                 targetSession:[[self currentTab] activeSession]
                    completion:nil
                         ready:nil];
}

- (void)tabActiveSessionDidChange {
    if (self.autoCommandHistorySessionGuid) {
        [self hideAutoCommandHistory];
    }
    [_contentView.toolbelts refreshTools];

    [[NSNotificationCenter defaultCenter] postNotificationName:iTermSnippetsTagsDidChange object:nil];
    [[NSNotificationCenter defaultCenter] postNotificationName:kCurrentSessionDidChange object:nil];
    if (iTermSettingsRouter.editSessionIsLoaded && ![iTermAdvancedSettingsModel pinEditSession]) {
        [self editSession:self.currentSession makeKey:NO];
    }
    if ([iTermAdvancedSettingsModel clearBellIconAggressively]) {
        [self.currentSession setBell:NO];
    }
    [self updateTouchBarIfNeeded:NO];
    [self updateProxyIcon];
    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    if (preferredStyle == TAB_STYLE_MINIMAL) {
        [self.contentView setNeedsDisplay:YES];
        [self.tabBarControl setNeedsDisplay:YES];
    }
    [self updateForTransparency:self.ptyWindow];
    [_contentView layoutIfStatusBarChanged];
    [self updateToolbeltAppearance];
    [[iTermFindPasteboard sharedInstance] updateObservers:nil internallyGenerated:NO];
    for (PTYSession *session in self.currentTab.sessions) {
        [session updateViewBackgroundImage];
    }
    [_contentView setCurrentSessionAlpha:self.currentSession.textview.transparencyAlpha];
    [self updateTabProgress];
}

- (NSRect)frameFittingWindowToTabs {
    return [self frameFittingWindowToTabsExcludingTmuxTabs:NO preservingHeight:NO];
}
- (void)fitWindowToTabs {
    [self fitWindowToTabsExcludingTmuxTabs:NO preservingHeight:NO];
}

- (NSRect)frameFittingWindowToTabsExcludingTmuxTabs:(BOOL)excludeTmux {
    return [self frameFittingWindowToTabsExcludingTmuxTabs:excludeTmux preservingHeight:NO];
}

- (void)fitWindowToTabsExcludingTmuxTabs:(BOOL)excludeTmux {
    [self fitWindowToTabsExcludingTmuxTabs:excludeTmux preservingHeight:NO];
}

typedef NS_ENUM(NSUInteger, PseudoTerminalTabSizeExclusion) {
    PseudoTerminalTabSizeExclusionNone,
    PseudoTerminalTabSizeExclusionTmux,
    PseudoTerminalTabSizeExclusionRegular  // exclude non-tmux
};

- (NSSize)sizeOfLargestTabWithExclusion:(PseudoTerminalTabSizeExclusion)exclusion {
    // Determine the size of the largest tab.
    NSSize maxTabSize = NSZeroSize;
    RLog(@"Finding the biggest tab:");
    for (NSTabViewItem* item in [_contentView.tabView tabViewItems]) {
        PTYTab* tab = [item identifier];
        switch (exclusion) {
            case PseudoTerminalTabSizeExclusionTmux:
                if (tab.isTmuxTab) {
                    continue;
                }
                break;
            case PseudoTerminalTabSizeExclusionNone:
                break;
            case PseudoTerminalTabSizeExclusionRegular:
                if (!tab.isTmuxTab) {
                    continue;
                }
                break;
        }
        if (![self tabShouldSizeWindow:tab]) {
            DLog(@"Ignoring %@ during a live resize", tab);
            continue;
        }
        NSSize tabSize = [tab currentSize];
        PtyLog(@"The natural size of this tab is %@", NSStringFromSize(tabSize));
        if (tabSize.width > maxTabSize.width) {
            maxTabSize.width = tabSize.width;
        }
        if (tabSize.height > maxTabSize.height) {
            maxTabSize.height = tabSize.height;
        }

        tabSize = [tab minSize];
        PtyLog(@"The min size of this tab is %@", NSStringFromSize(tabSize));
        if (tabSize.width > maxTabSize.width) {
            maxTabSize.width = tabSize.width;
        }
        if (tabSize.height > maxTabSize.height) {
            maxTabSize.height = tabSize.height;
        }
    }
    RLog(@"Max tab size is %@", NSStringFromSize(maxTabSize));
    return maxTabSize;
}

- (NSRect)frameFittingWindowToTabsExcludingTmuxTabs:(BOOL)excludeTmux preservingHeight:(BOOL)preserveHeight {
    return [self frameFittingWindowToTabsExcludingTmuxTabs:excludeTmux
                                          preservingHeight:preserveHeight
                                          sizeOfLargestTab:[self sizeOfLargestTabWithExclusion:excludeTmux ? PseudoTerminalTabSizeExclusionTmux : PseudoTerminalTabSizeExclusionNone]];
}

- (void)fitWindowToTabsExcludingTmuxTabs:(BOOL)excludeTmux preservingHeight:(BOOL)preserveHeight {
    [self fitWindowToTabsExcludingTmuxTabs:excludeTmux
                          preservingHeight:preserveHeight
                          sizeOfLargestTab:[self sizeOfLargestTabWithExclusion:excludeTmux ? PseudoTerminalTabSizeExclusionTmux : PseudoTerminalTabSizeExclusionNone]];
}

- (NSRect)frameFittingWindowToTabsExcludingTmuxTabs:(BOOL)excludeTmux
                                   preservingHeight:(BOOL)preserveHeight
                                   sizeOfLargestTab:(NSSize)maxTabSize {
    if (togglingFullScreen_) {
        return NSMakeRect(NAN, NAN, NAN, NAN);
    }
    if (NSEqualSizes(NSZeroSize, maxTabSize)) {
        return NSMakeRect(NAN, NAN, NAN, NAN);
    }
    NSNumber *preferredHeight = preserveHeight ? @(self.window.frame.size.height) : nil;
    return [self frameFittingWindowToTabSize:maxTabSize preferredHeight:preferredHeight];
}

- (void)fitWindowToTabsExcludingTmuxTabs:(BOOL)excludeTmux
                        preservingHeight:(BOOL)preserveHeight
                        sizeOfLargestTab:(NSSize)maxTabSize {
    RLog(@"fitWindowToTabsExcludingTmuxTabs:%@ preservingHeight:%@ sizeOfLargestTab:%@",
         @(excludeTmux), @(preserveHeight), NSStringFromSize(maxTabSize));
    DLog(@"%@", [NSThread callStackSymbols]);

    _windowNeedsInitialSize = NO;
    if (togglingFullScreen_) {
        RLog(@"Toggling full screen, abort");
        return;
    }

    if (NSEqualSizes(NSZeroSize, maxTabSize)) {
        // all tabs are tmux tabs.
        RLog(@"max tab size is zero, abort");
        return;
    }
    RLog(@"fitWindowToTabs - calling fitWindowToTabSize");
    NSNumber *preferredHeight = preserveHeight ? @(self.window.frame.size.height) : nil;
    if (![self fitWindowToTabSize:maxTabSize preferredHeight:preferredHeight]) {
        // Sometimes the window doesn't resize but widgets need to be moved. For example, when toggling
        // the scrollbar.
        [self repositionWidgets];
    }
}

- (NSRect)frameFittingWindowToTabSize:(NSSize)tabSize {
    return [self frameFittingWindowToTabSize:tabSize preferredHeight:nil];
}

- (BOOL)fitWindowToTabSize:(NSSize)tabSize {
    return [self fitWindowToTabSize:tabSize preferredHeight:nil];
}

typedef struct {
    BOOL ok;
    NSRect frame;
    BOOL mustResizeTabs;
} PseudoTerminalWindowFrameInfo;

- (PseudoTerminalWindowFrameInfo)windowFrameForTabSize:(NSSize)tabSize
                                       preferredHeight:(NSNumber *)preferredHeight {
    RLog(@"fitWindowToTabSize:%@ preferredHeight:%@", NSStringFromSize(tabSize), preferredHeight);
    PseudoTerminalWindowFrameInfo result = {
        .ok = NO,
        .mustResizeTabs = NO,
    };
    if ([self anyFullScreen]) {
        RLog(@"Full screen - fit tabs to window instead.");
        [self fitTabsToWindow];
        return result;
    }
    // Set the window size to be large enough to encompass that tab plus its decorations.
    NSSize decorationSize = [self windowDecorationSize];
    RLog(@"decorationSize=%@", NSStringFromSize(decorationSize));
    NSSize winSize = tabSize;
    winSize.width += decorationSize.width;
    winSize.height += decorationSize.height;

    if (preferredHeight && preferredHeight.doubleValue > winSize.height) {
        RLog(@"Respecting preferred height %@", preferredHeight);
        winSize.height = preferredHeight.doubleValue;
    } else {
        RLog(@"Ignoring preferred height %@ with winSize.height %@", preferredHeight, @(winSize.height));
    }

    result.frame = [[self window] frame];
    RLog(@"Original frame: %@ maxy=%@", NSStringFromRect(result.frame), @(NSMaxY(result.frame)));

    if ([_contentView rightToolbeltIsVisible]) {
        winSize.width += floor(_contentView.toolbeltWidth);
    }

    // Not [self maxFrame], which leaves out area the canonical frame may cover, such as the Dock
    // under a floating hotkey window (issue 13253).
    NSSize maxFrameSize = self.maxWindowSize;
    PtyLog(@"maxFrameSize=%@, screens=%@", [NSValue valueWithSize:maxFrameSize], [NSScreen screens]);
    if (maxFrameSize.width <= 0 || maxFrameSize.height <= 0) {
        // This can happen when scrollers are changing while no monitors are
        // attached (e.g., plug in mouse+keyboard and external display into
        // clamshell simultaneously)
        RLog(@"* max frame size was not positive; aborting fitWindowToTabSize");
        return result;
    }
    if (winSize.width > maxFrameSize.width ||
        winSize.height > maxFrameSize.height) {
        result.mustResizeTabs = YES;
    }
    winSize.width = MIN(winSize.width, maxFrameSize.width);
    winSize.height = MIN(winSize.height, maxFrameSize.height);

    CGFloat heightChange = winSize.height - [[self window] frame].size.height;
    RLog(@"Existing height is %@. heightChange is %@", @([[self window] frame].size.height), @(heightChange));
    result.frame.size = winSize;
    result.frame.origin.y -= heightChange;

    // Set the frame for X-of-screen windows. The size doesn't change
    // for _PARTIAL window types.
    RLog(@"fitWindowToTabSize using screen number %@ with frame %@", @([[NSScreen screens] indexOfObject:self.screen]),
         NSStringFromRect(self.screen.frame));

    // Update the frame for the window style, but don't mess with the size we've computed except
    // as needed (e.g., for edge-spanning x-of-screen windows).
    result.frame = [self canonicalFrameForScreen:self.screen
                                     windowFrame:result.frame
                                          sizing:iTermFrameCanonicalizerSizingFitContent];
    if (result.frame.size.width <= 0 || result.frame.size.height <= 0) {
        // A percentage of a screen with no size, as can happen briefly around sleep.
        RLog(@"* canonical frame %@ is empty; aborting fitWindowToTabSize", NSStringFromRect(result.frame));
        return result;
    }
    result.ok = YES;
    return result;
}

- (NSView *)addBugfixView:(NSUInteger *)savedMaskPtr {
    NSView *bugFixView = nil;
    // The following code doesn't play nicely with the constraints that are
    // unfortunately added by the system in 10.10 when using title bar
    // accessories. The addition of title bar accessories forces a bunch of
    // constraints to exist. There was a bug where when creating a tmux window
    // we'd set the window frame to one value (e.g., 378pt tall);
    // windowDidResize would be called for 378pt. Then constraints would decide
    // that's not cool and windowDidResize would be called again (e.g., with
    // 399pt). No matter how many times you call setFrame:display:,
    // windowDidResize would get called twice, and you literally couldn't set
    // the window to certain heights. It was related to this bugfix view,
    // somehow. Better not to have it and live with screwed up title colors.
    BOOL workAroundBugFix = YES;
    if (_shortcutAccessoryViewController) {
        workAroundBugFix = NO;
    }
    if (workAroundBugFix) {
        // Ok, so some silly things are happening here. Issue 2096 reported that
        // when a session-initiated resize grows a window, the window's background
        // color becomes almost solid (it's actually a very gentle gradient between
        // two almost identical grays). For reasons that escape me, this happens if
        // the window's content view does not have a subview with an autoresizing
        // mask or autoresizing is off for the content view. I'm sure this isn't
        // the best fix, but it's all I could find: I turn off the autoresizing
        // mask for the _contentView.tabView (which I really don't want autoresized--it needs to
        // be done by hand in fitTabToWindow), and add a silly view
        // that lives just long enough to be resized in this function. I don't know
        // why it works but it does.
        // Fill the content view rather than being one pixel. A sizable view's
        // margins become a minimum window size if the layout engine is ever
        // engaged, and that floor clamps the setFrame:display: this view
        // surrounds. With no margins there is no floor. Issue 13118.
        bugFixView = [[[NSView alloc] initWithFrame:[[[self window] contentView] bounds]] autorelease];
        bugFixView.autoresizingMask = (NSViewWidthSizable | NSViewHeightSizable);
        [[[self window] contentView] addSubview:bugFixView];
        *savedMaskPtr = _contentView.tabView.autoresizingMask;
        _contentView.tabView.autoresizingMask = 0;
    }

    return bugFixView;
}

// This is like fitWindowToTabSize but it avoids shrinking the window by less than one cell.
- (void)lazyFitWindowToTabSize:(NSSize)tabSize cellSize:(NSSize)cellSize {
    RLog(@"lazyFitWindowToTabSize:%@ cellSize:%@ window frame:%@",
         NSStringFromSize(tabSize), NSStringFromSize(cellSize),
         NSStringFromRect(self.window.frame));
    DLog(@"%@", [NSThread callStackSymbols]);
    PseudoTerminalWindowFrameInfo frameInfo = [self windowFrameForTabSize:tabSize
                                                          preferredHeight:nil];
    if (!frameInfo.ok) {
        RLog(@"lazyFitWindowToTabSize: frameInfo not ok, bailing");
        return;
    }
    const NSSize currentSize = self.window.frame.size;
    const CGFloat dw = frameInfo.frame.size.width - currentSize.width;
    const CGFloat dh = frameInfo.frame.size.height - currentSize.height;
    // Allow the resize if any dimension is growing or shrinking by more than one cell.
    // Block the resize only when every dimension's change is a sub-cell shrink (or zero).
    const BOOL widthNeedsResize = (dw > 0 || -dw > cellSize.width);
    const BOOL heightNeedsResize = (dh > 0 || -dh > cellSize.height);
    RLog(@"lazyFitWindowToTabSize: proposed frame=%@ dw=%f dh=%f cellSize=%@ widthNeedsResize=%@ heightNeedsResize=%@ -> %@",
         NSStringFromRect(frameInfo.frame), dw, dh, NSStringFromSize(cellSize),
         @(widthNeedsResize), @(heightNeedsResize),
         (widthNeedsResize || heightNeedsResize) ? @"RESIZE" : @"SKIP");
    if (widthNeedsResize || heightNeedsResize) {
        [self fitWindowToTabSize:tabSize preferredHeight:nil];
    }
}

// Like fitWindowToTabs but avoids shrinking the window by less than one cell for tmux tabs.
- (void)lazyFitWindowToTabs {
    RLog(@"begin");
    DLog(@"%@", [NSThread callStackSymbols]);
    NSSize cellSize = NSZeroSize;
    for (PTYTab *tab in self.tabs) {
        if (tab.isTmuxTab) {
            cellSize = [PTYTab cellSizeForBookmark:[tab.tmuxController profileForWindow:tab.tmuxWindow]];
            break;
        }
    }
    if (NSEqualSizes(cellSize, NSZeroSize)) {
        RLog(@"lazyFitWindowToTabs: no tmux tabs, falling back to fitWindowToTabs");
        [self fitWindowToTabs];
        return;
    }
    NSSize maxTabSize = [self sizeOfLargestTabWithExclusion:PseudoTerminalTabSizeExclusionNone];
    RLog(@"lazyFitWindowToTabs: cellSize=%@ maxTabSize=%@", NSStringFromSize(cellSize), NSStringFromSize(maxTabSize));
    if (NSEqualSizes(NSZeroSize, maxTabSize)) {
        RLog(@"lazyFitWindowToTabs: max tab size is zero, bailing");
        return;
    }
    [self lazyFitWindowToTabSize:maxTabSize cellSize:cellSize];
}

- (NSRect)frameFittingWindowToTabSize:(NSSize)tabSize preferredHeight:(NSNumber *)preferredHeight {
    PseudoTerminalWindowFrameInfo frameInfo = [self windowFrameForTabSize:tabSize
                                                          preferredHeight:preferredHeight];
    if (!frameInfo.ok) {
        return NSMakeRect(NAN, NAN, NAN, NAN);
    }
    return frameInfo.frame;
}

// NOTE: The preferred height is respected only if it would be larger than the height the window would
// otherwise be set to and is less than the max height (self.maxWindowSize.height).
- (BOOL)fitWindowToTabSize:(NSSize)tabSize preferredHeight:(NSNumber *)preferredHeight {
    PseudoTerminalWindowFrameInfo frameInfo = [self windowFrameForTabSize:tabSize
                                                          preferredHeight:preferredHeight];
    if (!frameInfo.ok) {
        return NO;
    }
    const NSRect frame = frameInfo.frame;
    NSUInteger savedMask = 0;
    NSView *bugFixView = [self addBugfixView:&savedMask];
    const BOOL didResize = !NSEqualRects([[self window] frame], frame);
    RLog(@"Set window frame to %@", NSStringFromRect(frame));

    self.contentView.autoresizesSubviews = NO;
    _windowDidResize = NO;
    RLog(@"Call self.window.setFrame:%@", NSStringFromRect(frame));
    [[self window] setFrame:frame display:YES];
    self.contentView.autoresizesSubviews = YES;
    if (_windowDidResize) {
        // This is mostly paranoia. Showing or hiding the tabbar causes this
        // method to be called. When the window is resized, the tabbar hasn't
        // been added yet so everything grows because of autoresizing. Then,
        // windowDidResize: gets called and it does layoutSubviews. That causes
        // everything to return to the proper size. In order to avoid this
        // problem, I want the layout to be updated explicitly via
        // layoutSubviews only. That *ought* to happen in windowDidResize:. But
        // I do not trust Cocoa, so this is a backstop to ensure we don't end
        // up with a screwy layout in case it doesn't get called in som edge
        // case.
        RLog(@"Using backstop - windowDidResize DID NOT RUN");
        [self repositionWidgets];
    }

    if (bugFixView) {
        // Restore _contentView.tabView's autoresizingMask and remove the stupid bugFixView.
        _contentView.tabView.autoresizingMask = savedMask;
        [bugFixView removeFromSuperview];
    }
    [[[self window] contentView] setAutoresizesSubviews:YES];

    PtyLog(@"fitWindowToTabs - refresh textview");
    for (PTYSession* session in [[self currentTab] sessions]) {
        [[session textview] requestDelegateRedraw];
    }
    PtyLog(@"fitWindowToTabs - update tab bar");
    [_contentView.tabBarControl updateFlashing];
    PtyLog(@"fitWindowToTabs - return.");

    if (frameInfo.mustResizeTabs) {
        [self fitTabsToWindow];
    }

    return didResize;
}

- (IBAction)selectPaneLeft:(id)sender
{
    PTYSession* session = [[self currentTab] sessionLeftOf:[[self currentTab] activeSession]];
    if (session) {
        [[self currentTab] setActiveSession:session];
    }
}

- (IBAction)selectPaneRight:(id)sender
{
    PTYSession* session = [[self currentTab] sessionRightOf:[[self currentTab] activeSession]];
    if (session) {
        [[self currentTab] setActiveSession:session];
    }
}

- (IBAction)selectPaneUp:(id)sender
{
    PTYSession* session = [[self currentTab] sessionAbove:[[self currentTab] activeSession]];
    if (session) {
        [[self currentTab] setActiveSession:session];
    }
}

- (IBAction)selectPaneDown:(id)sender
{
    PTYSession* session = [[self currentTab] sessionBelow:[[self currentTab] activeSession]];
    if (session) {
        [[self currentTab] setActiveSession:session];
    }
}

- (IBAction)movePaneDividerRight:(id)sender {
    [[self currentTab] moveCurrentSessionDividerBy:1
                                      horizontally:YES];
}

- (IBAction)movePaneDividerLeft:(id)sender {
    [[self currentTab] moveCurrentSessionDividerBy:-1
                                      horizontally:YES];
}

- (IBAction)movePaneDividerDown:(id)sender {
    [[self currentTab] moveCurrentSessionDividerBy:1
                                      horizontally:NO];
}

- (IBAction)movePaneDividerUp:(id)sender {
    [[self currentTab] moveCurrentSessionDividerBy:-1
                                      horizontally:NO];
}

- (void)swapPaneLeft {
    PTYSession* session = [[self currentTab] sessionLeftOf:[[self currentTab] activeSession]];
    if (session) {
        [[self currentTab] swapSession:[[self currentTab] activeSession] withSession:session];
    }
}

- (void)swapPaneRight {
    PTYSession* session = [[self currentTab] sessionRightOf:[[self currentTab] activeSession]];
    if (session) {
        [[self currentTab] swapSession:[[self currentTab] activeSession] withSession:session];
    }
}

- (void)swapPaneUp {
    PTYSession* session = [[self currentTab] sessionAbove:[[self currentTab] activeSession]];
    if (session) {
        [[self currentTab] swapSession:[[self currentTab] activeSession] withSession:session];
    }
}

- (void)swapPaneDown {
    PTYSession* session = [[self currentTab] sessionBelow:[[self currentTab] activeSession]];
    if (session) {
        [[self currentTab] swapSession:[[self currentTab] activeSession] withSession:session];
    }
}

- (IBAction)addNoteAtCursor:(id)sender {
    [[self currentSession] addNoteAtCursor];
}

- (IBAction)annotateSelection:(id)sender {
    [[self currentSession] addNoteToSelection];
}

- (IBAction)nextMark:(id)sender {
    [[self currentSession] nextMark];
}

- (IBAction)previousMark:(id)sender {
    [[self currentSession] previousMark];
}

- (IBAction)nextAnnotation:(id)sender {
    [[self currentSession] nextAnnotation];
}

- (IBAction)previousAnnotation:(id)sender {
    [[self currentSession] previousAnnotation];
}

- (IBAction)toggleAlertOnNextMark:(id)sender {
    PTYSession *currentSession = [self currentSession];
    currentSession.alertOnNextMark = !currentSession.alertOnNextMark;
}

- (void)sessionWasRemoved
{
    // This works around an apparent bug in NSSplitView that causes dividers'
    // cursor rects to survive after the divider is gone.
    [[self window] resetCursorRects];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermNumberOfSessionsDidChange" object: self userInfo: nil];
}

- (float)minWidth
{
    // Pick 400 as an absolute minimum just to be safe. This is rather arbitrary and hacky.
    float minWidth = 400;
    for (NSTabViewItem* tabViewItem in [_contentView.tabView tabViewItems]) {
        PTYTab* theTab = [tabViewItem identifier];
        minWidth = MAX(minWidth, [theTab minSize].width);
    }
    return minWidth;
}

- (PTYTab *)openTabWithArrangement:(NSDictionary *)arrangement
                             named:(NSString *)arrangementName
                   hasFlexibleView:(BOOL)hasFlexible
                           viewMap:(NSDictionary<NSNumber *, SessionView *> *)viewMap
                        sessionMap:(NSDictionary<NSString *, PTYSession *> *)sessionMap
                partialAttachments:(NSDictionary *)partialAttachments
                           options:(NSDictionary *)options {
    PTYTab *theTab = [PTYTab tabWithArrangement:arrangement
                                          named:arrangementName
                                     inTerminal:self
                                hasFlexibleView:hasFlexible
                                        viewMap:viewMap
                                     sessionMap:sessionMap
                                 tmuxController:nil
                             partialAttachments:partialAttachments
                               reservedTabGUIDs:[self tabGUIDs]
                                        options:options];
    if ([[theTab sessionViews] count] == 0) {
        return nil;
    }

    if (hasFlexible) {
        // Tmux tab
        [self appendTab:theTab];
    } else {
        NSNumber *insertionIndex = options[iTermOpenTabArrangementInsertionIndexKey];
        if (insertionIndex != nil) {
            [self insertTab:theTab atIndex:MIN((int)self.numberOfTabs, insertionIndex.intValue)];
        } else {
            [self addTabAtAutomaticallyDeterminedLocation:theTab];
        }
    }
    [theTab didAddToTerminal:self
             withArrangement:arrangement];
    return theTab;
}

- (NSSet<NSString *> *)tabGUIDs {
    return [NSSet setWithArray:[self.tabs mapWithBlock:^id(PTYTab *tab) {
        return tab.stringUniqueIdentifier;
    }]];
}

- (void)appendTab:(PTYTab*)aTab {
    [self appendTab:aTab openInBackground:NO];
}

- (void)appendTab:(PTYTab*)aTab openInBackground:(BOOL)openInBackground {
    [self insertTab:aTab
            atIndex:[_contentView.tabView numberOfTabViewItems]
   openInBackground:openInBackground];
}

- (void)addTabAtAutomaticallyDeterminedLocation:(PTYTab *)tab {
    [self addTabAtAutomaticallyDeterminedLocation:tab openInBackground:NO];
}

- (void)addTabAtAutomaticallyDeterminedLocation:(PTYTab *)tab
                               openInBackground:(BOOL)openInBackground {
    const BOOL atEnd = self.newTabsOpenAtEnd;
    [self insertTab:tab
            atIndex:self.indexForNewTabAtAutomaticallyDeterminedLocation
   openInBackground:openInBackground];
    if (!atEnd && tab.isTmuxTab) {
        [self tabsDidReorder];
    }
}

- (NSArray<PTYTab *> *)tabs {
    int n = [_contentView.tabView numberOfTabViewItems];
    NSMutableArray<PTYTab *> *tabs = [NSMutableArray arrayWithCapacity:n];
    for (int i = 0; i < n; ++i) {
        NSTabViewItem* theItem = [_contentView.tabView tabViewItemAtIndex:i];
        [tabs addObject:[theItem identifier]];
    }
    return tabs;
}

- (NSDate *)lastResizeTime
{
    return [NSDate dateWithTimeIntervalSince1970:lastResizeTime_];
}

- (BroadcastMode)broadcastMode {
    return _broadcastInputHelper.broadcastMode;
}

- (void)setBroadcastingSessions:(NSArray<NSArray<PTYSession *> *> *)domains {
    NSSet<NSSet<NSString *> *> *stringDomains = [NSSet setWithArray:[domains mapWithBlock:^id(NSArray<PTYSession *> *sessions) {
        return [NSSet setWithArray:[sessions mapWithBlock:^id(PTYSession *session) {
            return session.guid;
        }]];
    }]];
    _broadcastInputHelper.broadcastDomains = stringDomains;
}

- (void)setBroadcastMode:(BroadcastMode)mode {
    RLog(@"setBroadcastMode:%@ self=%@", @(mode), self);
    _broadcastInputHelper.broadcastMode = mode;
}

- (void)toggleBroadcastingInputToSession:(PTYSession *)session {
    [_broadcastInputHelper toggleSession:session.guid];
}

- (void)setSplitSelectionMode:(BOOL)mode excludingSession:(PTYSession *)session move:(BOOL)move {
    // Things would get really complicated if you could do this in IR, so just
    // close it.
    [self closeInstantReplay:nil orTerminateSession:NO];
    // A float is never a place to move a session into, and floats would cover the panes that are,
    // so they are hidden while picking. For a swap, floats are fair targets and stay visible. A
    // float being moved stays visible: it shows which pane is moving and is where to click to
    // cancel.
    // For a swap, a float being swapped is translucent and lets clicks through, so the floats and
    // panes it covers can be picked.
    for (PTYTab *tab in self.tabs) {
        tab.floatingSessionShownWhileTemporarilyHidden = (mode && move) ? session : nil;
        tab.floatingPanesTemporarilyHidden = (mode && move);
        for (iTermFloatingPaneView *pane in tab.floatingPanes) {
            pane.isSourceOfSwapPicking = (mode && !move && [tab sessionForSessionView:pane.sessionView] == session);
        }
    }
    for (PTYSession *aSession in [self allSessions]) {
        if (mode && move && aSession != session && [[self tabForSession:aSession] sessionIsFloating:aSession]) {
            continue;
        }
        if (mode) {
            [aSession setSplitSelectionMode:(aSession != session) ? kSplitSelectionModeOn : kSplitSelectionModeCancel
                                       move:move];
        } else {
            [aSession setSplitSelectionMode:kSplitSelectionModeOff
                                       move:move];
        }
    }
}

- (IBAction)moveTabLeft:(id)sender {
    if (_layoutLocked) {
        // A key binding can get here with the menu item disabled. Nothing
        // moves, so the search stays.
        return;
    }
    [self endTabBarSearchIfCurrentTabIsHidden];
    [self moveCurrentTabByOffset:-1];
}

// Keyboard tab reordering moves a single tab one position at a time. When the
// tab belongs to a group the group is NOT moved as a unit: the tab slides within
// the group until it reaches an edge, then a further move in that direction pops
// it out of the group (membership -> nil) in place. Conversely an ungrouped tab
// that would cross into an adjacent group joins that group in place, unless the
// group is across the pinned boundary (joining would change the tab's pinned
// state), in which case the tab stays where it is. With no
// groups this behaves exactly like the old single-tab swap (including wrap at the
// ends). The membership decision and target order come from
// iTermTabGroupOrdering.singleTabMove; -applyTabOrder: then canonicalizes so the
// pinned-left invariant is preserved (a move that would break it is clamped into
// the legal zone).
- (void)moveCurrentTabByOffset:(NSInteger)offset {
    if (_layoutLocked) {
        RLog(@"Layout is locked, refusing to move tab");
        return;
    }
    NSArray<PTYTab *> *tabs = self.tabs;
    if (tabs.count < 2) {
        return;
    }
    const NSInteger sel = [_contentView.tabView indexOfTabViewItem:[_contentView.tabView selectedTabViewItem]];
    if (sel < 0 || sel >= (NSInteger)tabs.count) {
        return;
    }
    if ([self tabBarIsSorted]) {
        [self moveTab:tabs[sel] inSortedTabBarByOffset:offset];
        return;
    }
    if ([self tabNavigationFollowsSearch]) {
        [self moveTab:tabs[sel] amongVisibleTabsByOffset:offset];
        return;
    }

    // Inside a top-level group's run, sub-groups are handled first: a tab passes
    // a sub-group as a unit and leaves its own sub-group at the sub-group's edge.
    // Otherwise top-level groups are the units: entering or leaving one makes the
    // tab a direct member of it or ungroups it.
    NSMutableArray *groupIDs = [NSMutableArray arrayWithCapacity:tabs.count];
    NSMutableArray<NSNumber *> *pinned = [NSMutableArray arrayWithCapacity:tabs.count];
    NSMutableArray *ownGroupIDs = [NSMutableArray arrayWithCapacity:tabs.count];
    NSMutableArray *parentIDs = [NSMutableArray arrayWithCapacity:tabs.count];
    for (PTYTab *tab in tabs) {
        [groupIDs addObject:(tab.tabGroupTopLevelID ?: (id)[NSNull null])];
        [ownGroupIDs addObject:(tab.tabGroupID ?: (id)[NSNull null])];
        [parentIDs addObject:(tab.nestedTabGroupParentID ?: (id)[NSNull null])];
        [pinned addObject:@(tab.isPinned)];
    }
    // Nested moves stay inside one top-level group, whose members share a
    // pinned state, so only the top-level step needs to consider pinning.
    iTermSingleTabMove *move = [iTermTabGroupOrdering nestedSingleTabMoveForGroupIDs:ownGroupIDs
                                                                          parentIDs:parentIDs
                                                                      selectedIndex:sel
                                                                             offset:offset];
    if (!move) {
        move = [iTermTabGroupOrdering singleTabMoveForGroupIDs:groupIDs
                                                        pinned:pinned
                                                 selectedIndex:sel
                                                        offset:offset];
    }

    if (move.changesMembership) {
        // Enter or leave a group in place (no reorder). Copy the group's
        // definition to a joining tab (or clear it on leaving), repair
        // contiguity, refresh colors, and keep the active tab out of a
        // collapsed group -- exactly what a menu-driven membership change does.
        tabs[sel].tabGroupID = move.newGroupID;
        [self finalizeTabGroupMembershipChangeForTab:tabs[sel]];
        return;
    }

    // A pure reorder. -applyTabOrder: canonicalizes the target, so a wrapped
    // move that would break the pinned-left invariant is clamped into the legal
    // zone instead of aborting.
    NSMutableArray<PTYTab *> *target = [NSMutableArray arrayWithCapacity:tabs.count];
    for (NSNumber *index in move.order) {
        [target addObject:tabs[index.integerValue]];
    }
    [self applyTabOrder:target];
    [self setNeedsUpdateTabObjectCounts:YES];
    [self tabsDidReorder];
}

// While a search hides tabs, a move goes by what the bar shows, one step at a
// time: past the next shown group (or sub-group) as a whole, or trading places
// with the nearest shown tab in the same group, wrapping around at the ends. It
// never joins or leaves a group (see +[iTermTabBarSearch
// moveOrderWithGroupKeys:...]).
// In a sorted bar, a tab trades places with the nearest shown tab in its
// section (or with the same status), or with no grouping in its run of tabs
// that share a group, wrapping around at the ends, so the bar
// shows it move one step (see +[iTermTabBarOrder moveOrderWithResult:...]).
- (void)moveTab:(PTYTab *)tab inSortedTabBarByOffset:(NSInteger)offset {
    NSArray<PTYTab *> *tabs = self.tabs;
    if ([tabs indexOfObject:tab] == NSNotFound) {
        return;
    }
    NSArray<NSNumber *> *order = [self sortedTabBarMoveOrderForTab:tab offset:offset];
    DLog(@"Move %@ by %@ in a sorted tab bar: new order %@", tab, @(offset), order);
    if (!order) {
        NSBeep();
        return;
    }
    NSArray<PTYTab *> *target = [order mapWithBlock:^id(NSNumber *i) {
        return tabs[i.integerValue];
    }];
    [self applyTabOrder:target];
    [self setNeedsUpdateTabObjectCounts:YES];
    [self tabsDidReorder];
}

- (void)moveTab:(PTYTab *)tab amongVisibleTabsByOffset:(NSInteger)offset {
    NSArray<PTYTab *> *tabs = self.tabs;
    const NSInteger index = [tabs indexOfObject:tab];
    if (index == NSNotFound) {
        return;
    }
    iTermTabBarSearchResult *result = [self tabBarSearchResultForTabs:tabs];
    NSMutableArray<NSNumber *> *pinned = [NSMutableArray array];
    NSMutableArray<NSNumber *> *visible = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)tabs.count; i++) {
        [pinned addObject:@(tabs[i].isPinned)];
        [visible addObject:@(![result.hidden[i] boolValue])];
    }
    NSArray<NSNumber *> *order = [iTermTabBarSearch moveOrderWithGroupKeys:[result groupKeysWithPinned:pinned]
                                                                    visible:visible
                                                              selectedIndex:index
                                                                     offset:offset];
    DLog(@"Move %@ by %@ among visible tabs: new order %@", tab, @(offset), order);
    if (!order) {
        // Nowhere to go without leaving its group or crossing pinned tabs.
        NSBeep();
        return;
    }
    NSArray<PTYTab *> *target = [order mapWithBlock:^id(NSNumber *i) {
        return tabs[i.integerValue];
    }];
    [self applyTabOrder:target];
    [self setNeedsUpdateTabObjectCounts:YES];
    [self tabsDidReorder];
}

- (void)moveTabAtIndex:(NSInteger)selectedIndex toIndex:(NSInteger)destinationIndex {
    if (_layoutLocked) {
        RLog(@"Layout is locked, refusing to move tab");
        return;
    }
    if (destinationIndex < 0) {
        destinationIndex = [_contentView.tabView numberOfTabViewItems] - 1;
    }
    if (selectedIndex == destinationIndex) {
        return;
    }

    // Enforce pinned/unpinned boundary.
    NSArray<PTYTab *> *tabs = self.tabs;
    if (selectedIndex >= 0 && selectedIndex < (NSInteger)tabs.count) {
        PTYTab *movingTab = tabs[selectedIndex];
        // destinationIndex is an index after movingTab is removed, where the
        // other pinned tabs occupy [0, otherPinnedCount). Counting them (rather
        // than taking the last pinned index in the current order) stays correct
        // when movingTab sits left of the boundary, as it does mid-unpin.
        NSInteger otherPinnedCount = 0;
        for (PTYTab *aTab in tabs) {
            if (aTab != movingTab && aTab.isPinned) {
                otherPinnedCount++;
            }
        }
        if (movingTab.isPinned) {
            // Pinned tab cannot move past the unpinned zone.
            if (destinationIndex > otherPinnedCount) {
                destinationIndex = otherPinnedCount;
            }
        } else {
            // Unpinned tab cannot move into the pinned zone.
            if (destinationIndex < otherPinnedCount) {
                destinationIndex = otherPinnedCount;
            }
        }
        if (destinationIndex >= (NSInteger)tabs.count) {
            DLog(@"Clamping out-of-range destination %@ for %@ tabs", @(destinationIndex), @(tabs.count));
            destinationIndex = tabs.count - 1;
        }
        if (selectedIndex == destinationIndex) {
            return;
        }
    }

    DLog(@"Move tab from %@ to %@ of %@", @(selectedIndex), @(destinationIndex), @(tabs.count));
    // Moving the selected tab reselects it, which shouldn't take focus from
    // the search field.
    [self performKeepingSearchFieldFocus:^{
        [_contentView.tabBarControl moveTabAtIndex:selectedIndex toIndex:destinationIndex];
    }];
    [self setNeedsUpdateTabObjectCounts:YES];
    [self tabsDidReorder];
}

- (IBAction)moveTabRight:(id)sender {
    if (_layoutLocked) {
        // A key binding can get here with the menu item disabled. Nothing
        // moves, so the search stays.
        return;
    }
    [self endTabBarSearchIfCurrentTabIsHidden];
    [self moveCurrentTabByOffset:1];
}

- (IBAction)increaseHeight:(id)sender {
    [self increaseHeightOfSession:self.currentSession];
}

- (IBAction)decreaseHeight:(id)sender {
    [self decreaseHeightOfSession:self.currentSession];
}

- (IBAction)increaseWidth:(id)sender {
    [self increaseWidthOfSession:self.currentSession];
}

- (IBAction)decreaseWidth:(id)sender {
    [self decreaseWidthOfSession:self.currentSession];
}


// The Increase and Decrease Height and Width commands resize the window. With a float as the
// receiver, they act on the tiled layout instead of the float.
- (PTYSession *)windowResizeSessionForSession:(PTYSession *)session {
    PTYTab *tab = [self tabForSession:session];
    if ([tab sessionIsFloating:session]) {
        return [tab mostRecentlyActiveTiledSession] ?: session;
    }
    return session;
}

- (IBAction)increaseHeightOfSession:(PTYSession *)session {
    session = [self windowResizeSessionForSession:session];
    [self sessionInitiatedResize:session
                           width:session.columns
                          height:session.rows+1];
}

- (IBAction)decreaseHeightOfSession:(PTYSession *)session {
    session = [self windowResizeSessionForSession:session];
    [self sessionInitiatedResize:session
                           width:session.columns
                          height:session.rows-1];
}

- (IBAction)increaseWidthOfSession:(PTYSession *)session {
    session = [self windowResizeSessionForSession:session];
    [self sessionInitiatedResize:session
                           width:session.columns+1
                          height:session.rows];
}

- (IBAction)decreaseWidthOfSession:(PTYSession *)session {
    session = [self windowResizeSessionForSession:session];
    [self sessionInitiatedResize:session
                           width:session.columns-1
                          height:session.rows];

}

// This adjusts the window size to fit tabs by requesting tabs to compute their "ideal" size. The
// ideal size is the smallest size that fits all panes without requiring any to shrink, although some
// may need to grow. For tmux tabs, their existing sizes are preserved exactly and the window grows
// as needed (probably leaving "holes" if there are split panes present).
- (void)fitWindowToIdealizedTabsPreservingHeight:(BOOL)preserveHeight {
    for (PTYTab *aTab in [self tabs]) {
        [aTab setReportIdealSizeAsCurrent:YES];
        if ([aTab isTmuxTab]) {
            [aTab reloadTmuxLayout];
        }
    }
    [self fitWindowToTabsExcludingTmuxTabs:NO preservingHeight:preserveHeight];
    for (PTYTab *aTab in [self tabs]) {
        [aTab setReportIdealSizeAsCurrent:NO];
    }
}

- (void)setDimmingForSession:(PTYSession *)aSession
{
    BOOL canDim = [iTermPreferences boolForKey:kPreferenceKeyDimInactiveSplitPanes];
    if (!canDim) {
        [[aSession view] setDimmed:NO];
    } else if (aSession == [[self tabForSession:aSession] activeSession]) {
        [[aSession view] setDimmed:NO];
    } else if (![self broadcastInputToSession:aSession fromSessionWithGUID:self.currentSession.guid]) {
        // Session is not the active session and we're not broadcasting to it.
        [[aSession view] setDimmed:YES];
    } else if ([self broadcastInputToSession:[self currentSession] fromSessionWithGUID:self.currentSession.guid]) {
        // Session is not active, we are broadcasting to it, and the current
        // session is also broadcasting.
        [[aSession view] setDimmed:NO];
    } else {
        // Session is is not active, we are broadcasting to it, but we are not
        // broadcasting to the current session.
        [[aSession view] setDimmed:YES];
    }
    [[aSession view] setNeedsDisplay:YES];
}

- (void)setDimmingForSessions
{
    for (PTYSession *aSession in [self allSessions]) {
        [self setDimmingForSession:aSession];
    }
}

- (int)_screenAtPoint:(NSPoint)p
{
    int i = 0;
    for (NSScreen* screen in [NSScreen screens]) {
        if (NSPointInRect(p, [screen frame])) {
            return i;
        }
        i++;
    }

    RLog(@"Point %lf,%lf not in any screen", p.x, p.y);
    return 0;
}

- (void)updateWindowNumberVisibility:(NSNotification *)aNotification {
    // This is if displaying of window number was toggled in prefs.
    if (_shortcutAccessoryViewController) {
        _shortcutAccessoryViewController.view.hidden = ![iTermPreferences boolForKey:kPreferenceKeyShowWindowNumber];
    } else {
        [self setWindowTitle];
    }
    [self repositionWidgets];
}

static BOOL iTermApproximatelyEqualRects(NSRect lhs, NSRect rhs, double epsilon) {
    if (fabs(NSMinX(lhs) - NSMinX(rhs)) > epsilon) {
        return NO;
    }
    if (fabs(NSMaxX(lhs) - NSMaxX(rhs)) > epsilon) {
        return NO;
    }
    if (fabs(NSMinY(lhs) - NSMinY(rhs)) > epsilon) {
        return NO;
    }
    if (fabs(NSMaxY(lhs) - NSMaxY(rhs)) > epsilon) {
        return NO;
    }
    return YES;
}

- (void)scrollerStyleDidChange:(NSNotification *)notification {
    RLog(@"scrollerStyleDidChange %@", @([NSScroller preferredScrollerStyle]));
    [self scrollerStyleOrRightExtraDidChange];
}

- (void)setWindow:(NSWindow *)window {
    DLog(@"self=%@ %@", self, [NSThread callStackSymbols]);
    [super setWindow:window];
}

- (void)scrollerStyleOrRightExtraDidChange {
    RLog(@"scrollerStyleOrRightExtraDidChange");
    [self updateSessionScrollbars];
    if ([self anyFullScreen]) {
        [self fitTabsToWindow];
    } else {
        // The scrollbar has already been added so tabs' current sizes are wrong.
        // Use ideal sizes instead, to fit to the session dimensions instead of
        // the existing pixel dimensions of the tabs.

        // Resize the window only if doing so would not cause it to lose maximized state.
        RLog(@"screen visibleFrame is %@, window frame is %@",
             NSStringFromRect(self.window.screen.visibleFrame),
             NSStringFromRect(self.window.frame));
        if (fabs(NSMaxX(self.window.screen.visibleFrame) - NSMaxX(self.window.frame)) > 0.5) {
            RLog(@"Fit window to idealized tabs preserving height");
            [self fitWindowToIdealizedTabsPreservingHeight:YES];
        } else {
            RLog(@"Window's frame matches screen's visible frame so not adjusting window size due to scroller style change");
        }
        [self fitTabsToWindow];
        for (TmuxController *controller in [self uniqueTmuxControllers]) {
            [controller fitLayoutToWindows];
        }
    }
}

- (void)rememberFrameBeforeTabDrag {
    _haveFrameBeforeTabDrag = (!_windowNeedsInitialSize && !togglingFullScreen_ && ![self anyFullScreen]);
    if (!_haveFrameBeforeTabDrag) {
        return;
    }
    _frameBeforeTabDrag = self.window.frame;
    _frameAfterTabDragBegan = _frameBeforeTabDrag;
    _numberOfTabsBeforeTabDrag = self.numberOfTabs;
    _excursionPreventedBeforeTabDrag = _excursionPrevented;
    RLog(@"Remember frame %@ with %@ tabs before tab drag",
         NSStringFromRect(_frameBeforeTabDrag), @(_numberOfTabsBeforeTabDrag));
}

// Undoes the size change the drag made by showing the tab bar. If the window moved during the
// drag (dropping its lone tab on the desktop moves it), it keeps that move. Returns NO if this
// doesn't apply, for example because a tab was dragged into or out of this window or something
// else resized it; then the usual refit decides its size, as it would without a drag.
- (BOOL)restoreFrameFromBeforeTabDrag {
    if (!_haveFrameBeforeTabDrag) {
        return NO;
    }
    _haveFrameBeforeTabDrag = NO;
    if (togglingFullScreen_ || [self anyFullScreen]) {
        RLog(@"Not restoring frame from before tab drag: full screen");
        return NO;
    }
    if (self.numberOfTabs != _numberOfTabsBeforeTabDrag) {
        RLog(@"Not restoring frame from before tab drag: tab count went from %@ to %@",
             @(_numberOfTabsBeforeTabDrag), @(self.numberOfTabs));
        return NO;
    }
    const NSRect currentFrame = self.window.frame;
    if (!NSEqualSizes(currentFrame.size, _frameAfterTabDragBegan.size)) {
        RLog(@"Not restoring frame from before tab drag: size changed from %@ to %@ during the drag",
             NSStringFromRect(_frameAfterTabDragBegan), NSStringFromRect(currentFrame));
        return NO;
    }
    NSRect frame = _frameBeforeTabDrag;
    frame.origin.x += NSMinX(currentFrame) - NSMinX(_frameAfterTabDragBegan);
    frame.origin.y += NSMinY(currentFrame) - NSMinY(_frameAfterTabDragBegan);
    RLog(@"Restore frame %@ (%@ before tab drag, %@ after it began). Current frame is %@",
         NSStringFromRect(frame),
         NSStringFromRect(_frameBeforeTabDrag),
         NSStringFromRect(_frameAfterTabDragBegan),
         NSStringFromRect(currentFrame));
    _excursionPrevented = _excursionPreventedBeforeTabDrag;
    [self.window setFrame:frame display:YES];
    [self repositionWidgets];
    [self fitTabsToWindow];
    [self notifyTmuxOfWindowResize];
    return YES;
}

// refreshTerminal: runs when settings change, including the tab bar showing or hiding because the
// tab bar visibility setting changed or a tab drag began or ended. This applies the
// preserve-window-size setting to those, as tabViewDidChangeNumberOfTabViewItems: does when the
// tab count changes. Returns YES if the window should keep its size.
- (BOOL)shouldPreserveWindowSizeInRefreshWhenTabBarWasVisible:(BOOL)tabBarWasVisible
                                             sizeOfLargestTab:(NSSize)sizeOfLargestTab {
    if (_windowNeedsInitialSize || togglingFullScreen_ || [self anyFullScreen]) {
        return NO;
    }
    const BOOL tabBarIsVisible = [self tabBarShouldBeVisibleWithAdditionalTabs:0];
    if (tabBarIsVisible == tabBarWasVisible) {
        return NO;
    }
    const BOOL showing = tabBarIsVisible;
    const BOOL hiding = !tabBarIsVisible;
    const NSRect proposedFrame = [self frameFittingWindowToTabsExcludingTmuxTabs:NO
                                                                preservingHeight:NO
                                                                sizeOfLargestTab:sizeOfLargestTab];
    const BOOL wouldCauseExcursion = showing && [self fittingWindowToFrameWouldCauseExcursion:proposedFrame];
    if (![self shouldPreserveWindowSizeWhenShowingTabBar:showing
                                            hidingTabBar:hiding
                                     wouldCauseExcursion:wouldCauseExcursion]) {
        return NO;
    }
    [self didPreserveWindowSizeWhenShowingTabBar:showing
                                    hidingTabBar:hiding
                             wouldCauseExcursion:wouldCauseExcursion];
    return YES;
}

- (void)refreshTerminal:(NSNotification *)aNotification {
    RLog(@"refreshTerminal: trigger=%@ effective=%@ desiredAppearance=%@ fullScreen=%@ lionFullScreen=%@ key=%@ main=%@ appActive=%@",
         aNotification ? aNotification.name : @"(nil/internal)",
         self.window.effectiveAppearance.name,
         self.window.appearance.name,
         @(self.fullScreen), @(self.lionFullScreen),
         @(self.window.isKeyWindow), @(self.window.isMainWindow), @(NSApp.isActive));
    PtyLog(@"refreshTerminal - calling fitWindowToTabs");
    if (_settingStyleMask) {
        RLog(@"Prevent re-entrant style mask setting");
        dispatch_async(dispatch_get_main_queue(), ^{
            [self refreshTerminal:nil];
        });
        return;
    }
    if (aNotification) {
        // A settings change, such as to how tab titles read HTML, can change
        // what rich tab content shows. This calls back with nil if it does.
        [self reloadTabContentConfiguration];
    }
    const BOOL hideTabBarSuppressedDuringDrag = [iTermPreferences hideTabBarSuppressedDuringDrag];
    const BOOL tabDragBegan = hideTabBarSuppressedDuringDrag && !_sawHideTabBarSuppressedDuringDrag;
    const BOOL tabDragEnded = !hideTabBarSuppressedDuringDrag && _sawHideTabBarSuppressedDuringDrag;
    _sawHideTabBarSuppressedDuringDrag = hideTabBarSuppressedDuringDrag;
    if (tabDragBegan) {
        [self rememberFrameBeforeTabDrag];
    }
    const BOOL tabBarWasVisible = _tabBarWasVisibleAtLastUpdate;

    if (self.windowType != _windowType) {
        [self updateWindowType];
    }
    // Save the size of the largest tab before adding or removing tabbar accessories. We want to
    // preserve the tab size when we update the window size below. Modifying the title bar
    // accessories synchronously changes the tabs' sizes, causing the window not to resize when
    // the tab bar shows or hides.
    const NSSize tabSizeBeforeUpdatingTitleBarAccessories = [self sizeOfLargestTabWithExclusion:PseudoTerminalTabSizeExclusionNone];

    [self updateTabBarStyle];
    [self safelySetStyleMask:self.styleMask];
    [self updateProxyIcon];
    [self updateForTransparency:self.ptyWindow];
    [self updateWindowMenu];
    // If hiding of menu bar changed.
    if ([self fullScreen] && ![self lionFullScreen]) {
        if ([[self window] isKeyWindow]) {
            // This is only used when changing broadcast mode; otherwise, the kRefreshTerminalNotification
            // notif is never posted when this window is key.
            [[iTermPresentationController sharedInstance] update];
        }
        [self.window setFrame:[self traditionalFullScreenFrame] display:YES];
    }

    if (tabDragEnded && [self restoreFrameFromBeforeTabDrag]) {
        RLog(@"refreshTerminal: restored frame from before tab drag");
    } else if ([self shouldPreserveWindowSizeInRefreshWhenTabBarWasVisible:tabBarWasVisible
                                                          sizeOfLargestTab:tabSizeBeforeUpdatingTitleBarAccessories]) {
        RLog(@"refreshTerminal: preserving window size as tab bar visibility changes");
        [self repositionWidgets];
        [self fitTabsToWindow];
        [self notifyTmuxOfWindowResize];
    } else {
        [self fitWindowToTabsExcludingTmuxTabs:NO
                              preservingHeight:NO
                              sizeOfLargestTab:tabSizeBeforeUpdatingTitleBarAccessories];
    }

    // If tab style or position changed.
    [self repositionWidgets];

    // In case scrollbars came or went:
    for (PTYTab *aTab in [self tabs]) {
        for (PTYSession *aSession in [aTab sessions]) {
            [aTab fitSessionToCurrentViewSize:aSession];
            // Theme change affects scrollbar color.
            [aSession.textview updateScrollerForBackgroundColor];
            // In case separate separate bg images per pane changed.
            [aSession updateViewBackgroundImage];
        }
        // Theme change could affect tab icons
        [aTab updateIcon];
    }

    // Assign counts to each session. This causes tabs to show their tab number,
    // called an objectCount. When the "compact tab" pref is toggled, this makes
    // formerly countless tabs show their counts.
    BOOL needResize = NO;
    [self assignTabObjectCounts];
    for (int i = 0; i < [_contentView.tabView numberOfTabViewItems]; ++i) {
        PTYTab *aTab = [[_contentView.tabView tabViewItemAtIndex:i] identifier];
        if ([aTab updatePaneTitles]) {
            needResize = YES;
        }

        // Update activity indicator.
        [aTab setIsProcessing:[aTab realIsProcessing]];

        // Update dimmed status of inactive sessions in split panes in case the preference changed.
        for (PTYSession* aSession in [aTab sessions]) {
            [self setDimmingForSession:aSession];
            [[aSession view] setBackgroundDimmed:![[self window] isKeyWindow]];

            // In case dimming amount slider moved update the dimming amount.
            [[aSession view] updateDim];
            [aSession updateStatusBarStyle];
        }
    }

    // If updatePaneTitles caused any session to change dimensions, then tell tmux
    // controllers that our capacity has changed.
    if (needResize) {
        RLog(@"refreshTerminal needs resize");
        NSArray *tmuxControllers = [self uniqueTmuxControllers];
        for (TmuxController *c in tmuxControllers) {
            [c windowDidResize:self];
        }
        if (tmuxControllers.count) {
            for (PTYTab *aTab in [self tabs]) {
                [aTab recompact];
            }
            [self fitWindowToTabs];
        }
    }
    // Update whether the backing view is visible
    [_contentView invalidateAutomaticTabBarBackingHiding];
    [_contentView setCurrentSessionAlpha:self.currentSession.textview.transparencyAlpha];
    // If the theme changed from light to dark make sure split pane dividers redraw.
    [_contentView.tabView setNeedsDisplay:YES];
    if (tabDragBegan && _haveFrameBeforeTabDrag) {
        _frameAfterTabDragBegan = self.window.frame;
    }
}

- (BOOL)rootTerminalViewShowsRichTabContent {
    return _tabContentConfiguration.enabled;
}

- (BOOL)rootTerminalViewWindowNumberLabelShouldBeVisible {
    iTermWindowType effectiveWindowType = self.windowType;
    if (exitingLionFullscreen_) {
        effectiveWindowType = self.savedWindowType;
    } else {
        if (self.lionFullScreen || togglingLionFullScreen_) {
            return NO;
        }
    }
    switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
        case PSMTab_LeftTab:
        case PSMTab_RightTab:
        case PSMTab_TopTab:
            break;
        case PSMTab_BottomTab:
            return NO;
    }
    if (![iTermPreferences boolForKey:kPreferenceKeyShowWindowNumber]) {
        return NO;
    }
    if (iTermWindowTypeIsCompact(effectiveWindowType)) {
        return YES;
    }

    return NO;
}

- (NSColor *)rootTerminalViewTabBarBackgroundColorIgnoringTabColor:(BOOL)ignoreTabColor {
    // This is for the fake title bar and for the status bar background color.
    return [[iTermTheme sharedInstance] tabBarBackgroundColorForTabColor:ignoreTabColor ? nil : self.currentSession.tabColor
                                                                   style:_contentView.tabBarControl.style
                                                       transparencyAlpha:self.currentSession.textview.transparencyAlpha];
}

- (NSColor *)windowDecorationColor {
    // There is no selected item while the window is initialized, before it
    // has a tab. -indexOfTabViewItem: is declared nonnull, and with nil it
    // returns NSNotFound, so nil counts as not the first tab. A nil tab view
    // would give 0, which is kept.
    NSTabViewItem *selectedItem = self.tabView.selectedTabViewItem;
    const BOOL firstTabSelected = (selectedItem ?
                                   [self.tabView indexOfTabViewItem:selectedItem] == 0 :
                                   self.tabView == nil);
    const BOOL fakeWindowTitleBar = (firstTabSelected &&
                            !self.tabBarAlwaysVisible);
    if (self.currentSession.tabColor &&
        fakeWindowTitleBar &&
        [iTermAdvancedSettingsModel minimalTabStyleTreatLeftInsetAsPartOfFirstTab]) {
        // The window number will be displayed over the tab color.
        // Use text color of first tab when the first tab is selected.
        return [_contentView.tabBarControl.style textColorForCell:_contentView.tabBarControl.cells.firstObject];
    }
    
    // The window number will be displayed over the tabbar color. For non-key windows, use the
    // non-selected tab text color because that more closely matches the titlebar color.
    const BOOL mainAndActive = (self.window.isMainWindow && NSApp.isActive);
    NSColor *color;
    color = [_contentView.tabBarControl.style textColorDefaultSelected:mainAndActive
                                                       backgroundColor:fakeWindowTitleBar ? self.currentSession.tabColor : nil
                                            windowIsMainAndAppIsActive:mainAndActive];
    if (mainAndActive) {
        return [color colorWithAlphaComponent:0.65];
    }
    return color;
}

- (NSColor *)rootTerminalViewTabBarTextColorForWindowNumber {
    return [self windowDecorationColor];
}

- (NSColor *)rootTerminalViewTabBarTextColorForTitle {
    return [self windowDecorationColor];
}

- (void)rootTerminalViewDidChangeEffectiveAppearance {
    RLog(@"rootTerminalViewDidChangeEffectiveAppearance -> refreshTerminal: (effective=%@)",
         self.window.effectiveAppearance.name);
    [self refreshTerminal:nil];
}

- (BOOL)shouldHaveTallTabBar {
    const PSMTabPosition tabPosition = [iTermPreferences intForKey:kPreferenceKeyTabPosition];
    if (tabPosition == PSMTab_LeftTab || tabPosition == PSMTab_RightTab) {
        return NO;
    }
    if (!iTermWindowTypeIsCompact(self.windowType) &&
        !iTermWindowTypeIsCompact(self.savedWindowType)) {
        return NO;
    }

    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    if (preferredStyle != TAB_STYLE_MINIMAL) {
        return NO;
    }
    return YES;
}

- (CGFloat)desiredTabBarHeight {
    const CGFloat value = [self _desiredTabBarHeight];
    _titlebarAccessoryNanny.defaultHeight = value;
    return value;
}

- (CGFloat)_desiredTabBarHeight {
    // Rich tab content needs room for every line in its layout. This is a
    // minimum: the bar never gets shorter than it would be without it. For a
    // vertical bar the value is the height of each tab.
    const CGFloat classic = [self classicTabBarHeight];
    // Deliberately the same whether or not the tab bar is visible. The window
    // is fitted to the bar's height before a newly visible bar is laid out, so
    // a height that changed with visibility would leave the session a row
    // short, and the bar revealed on hover in full screen would be too short.
    // A compact window that draws its title in place of a hidden tab bar uses
    // -rootTerminalViewHeightOfWindowTitleInPlaceOfTabBar: for that instead.
    if (!_tabContentConfiguration.enabled) {
        return classic;
    }
    const CGFloat cellHeight = [_tabContentConfiguration minimumTabHeightForStyle:_contentView.tabBarControl.style];
    return MAX(classic, cellHeight + [self tabBarVerticalInsetsForRichContent]);
}

// minimumTabHeight is a cell height. A horizontal bar's cells are the bar less
// its top and bottom insets (see -genericCellRectWithOverflow:). Avoids
// -tabBarInsets in compact windows, where the vertical insets are always 0 and
// computing the rest measures and caches the window name's width out of order,
// and before the window loads, when the value is provisional anyway.
- (CGFloat)tabBarVerticalInsetsForRichContent {
    const PSMTabPosition position = [iTermPreferences intForKey:kPreferenceKeyTabPosition];
    if (position != PSMTab_TopTab && position != PSMTab_BottomTab) {
        return 0;
    }
    if (iTermWindowTypeIsCompact(self.windowType) ||
        iTermWindowTypeIsCompact(self.savedWindowType) ||
        !self.isWindowLoaded) {
        return 0;
    }
    const NSEdgeInsets insets = [self tabBarInsets];
    return insets.top + insets.bottom;
}

- (CGFloat)classicTabBarHeight {
    if ([self shouldHaveTallTabBar]) {
        return [iTermAdvancedSettingsModel compactMinimalTabBarHeight];
    }
    // For left/right tab bars in the Minimal theme, grow each tab to the same
    // height as a top Minimal tab bar. For a vertical tab bar this value is
    // used as the per-tab height, and the standard height is too short to hold
    // a subtitle without looking cramped. We intentionally do not go through
    // shouldHaveTallTabBar here: that path is about making room for the window
    // title and stoplights in a compact top bar (and drives stoplight
    // positioning), neither of which applies to a side tab bar.
    {
        const PSMTabPosition tabPosition = [iTermPreferences intForKey:kPreferenceKeyTabPosition];
        const iTermPreferencesTabStyle tabStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
        if (tabStyle == TAB_STYLE_MINIMAL &&
            (tabPosition == PSMTab_LeftTab || tabPosition == PSMTab_RightTab)) {
            return [iTermAdvancedSettingsModel compactMinimalTabBarHeight];
        }
    }
    {
        if (iTermWindowTypeIsCompact(self.windowType) ||
            iTermWindowTypeIsCompact(self.savedWindowType)) {
            return [iTermAdvancedSettingsModel defaultTabBarHeight];
        }
        if (@available(macOS 26, *)) {
            if (![iTermAdvancedSettingsModel useSequoiaStyleTabs]) {
                return PSMTahoeTabStyle.horizontalTabBarHeight;
            }
        }
        return [iTermAdvancedSettingsModel defaultTabBarHeight];
    }
}

- (CGFloat)rootTerminalViewHeightOfTabBar:(iTermRootTerminalView *)sender {
    return [self desiredTabBarHeight];
}

// Rich tab content makes the tab bar taller, but a window title has no use for
// the extra room, so it gets the height the tab bar would have without it.
- (CGFloat)rootTerminalViewHeightOfWindowTitleInPlaceOfTabBar:(iTermRootTerminalView *)sender {
    return [self classicTabBarHeight];
}

- (CGFloat)rootTerminalViewStoplightButtonsOffset:(iTermRootTerminalView *)sender {
    if ([self shouldHaveTallTabBar]) {
        return ([iTermAdvancedSettingsModel compactMinimalTabBarHeight] - 25) / 2.0;
    } else {
        return 0;
    }
}

- (NSImage *)rootTerminalViewCurrentTabIcon {
    return self.currentSession.shouldShowTabGraphic ? self.currentSession.tabGraphic : nil;
}

- (NSString *)rootTerminalViewCurrentTabSubtitle {
    const iTermWindowType windowType = exitingLionFullscreen_ ? _savedWindowType : _windowType;
    switch (windowType) {
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_CENTERED:
            return nil;

        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return self.currentSession.subtitle;
    }
}

- (id<PSMPUAFontProvider>)rootTerminalViewPUAFontProvider {
    return self;
}

#pragma mark - PSMPUAFontProvider

- (NSFont *)fontForPUACodePoint:(UTF32Char)codePoint {
    return [self.currentSession.textview.fontTable fontForPUACodePoint:codePoint];
}

- (BOOL)rootTerminalViewShouldRevealStandardWindowButtons {
    return [self shouldRevealStandardWindowButtons];
}

- (BOOL)shouldRevealStandardWindowButtons {
    if (self.enteringLionFullscreen) {
        return YES;
    }
    const iTermWindowType windowType = exitingLionFullscreen_ ? _savedWindowType : _windowType;
    switch (windowType) {
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            return NO;

        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_ACCESSORY:
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return YES;
    }
}

- (void)updateProxyIconVisibility {
    const BOOL hideProxy = ([self proxyIconIsAllowed] &&
                            ![self proxyIconShouldBeVisible]);
    [[self.window standardWindowButton:NSWindowDocumentIconButton] setHidden:hideProxy];
    [_contentView updateProxyIcon];
}

- (BOOL)rootTerminalViewShouldDrawStoplightButtons {
    [self updateProxyIconVisibility];

    if (self.enteringLionFullscreen) {
        return NO;
    }
    if (self.exitingLionFullscreen) {
        switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
            case PSMTab_TopTab:
            case PSMTab_LeftTab:
            case PSMTab_RightTab:
                switch (_savedWindowType) {
                    case WINDOW_TYPE_TOP_PERCENTAGE:
                    case WINDOW_TYPE_LEFT_PERCENTAGE:
                    case WINDOW_TYPE_RIGHT_PERCENTAGE:
                    case WINDOW_TYPE_BOTTOM_PERCENTAGE:
                    case WINDOW_TYPE_CENTERED:
                    case WINDOW_TYPE_TOP_CELLS:
                    case WINDOW_TYPE_LEFT_CELLS:
                    case WINDOW_TYPE_NO_TITLE_BAR:
                    case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
                    case WINDOW_TYPE_RIGHT_CELLS:
                    case WINDOW_TYPE_BOTTOM_CELLS:
                    case WINDOW_TYPE_LION_FULL_SCREEN:
                    case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
                    case WINDOW_TYPE_NORMAL:
                    case WINDOW_TYPE_MAXIMIZED:
                    case WINDOW_TYPE_ACCESSORY:
                        return NO;
                    case WINDOW_TYPE_COMPACT:
                    case WINDOW_TYPE_COMPACT_MAXIMIZED:
                    case WINDOW_TYPE_COMPACT_CENTERED:
                        return YES;
                }
            case PSMTab_BottomTab:
                return NO;
        }
        return NO;
    }
    if (self.anyFullScreen) {
        return NO;
    }
    return iTermWindowTypeIsCompact(self.windowType);
}

- (iTermStatusBarViewController *)rootTerminalViewSharedStatusBarViewController {
    if ([self useSeparateStatusbarsPerPane]) {
        return nil;
    }
    return self.currentSession.statusBarViewController;
}

// Returns YES when the tab bar accessory in fullscreen overlaps the content area.
// This happens when the window uses NSWindowStyleMaskFullSizeContentView, which
// causes the content view to extend under the title bar area.
//
// This is used by tabViewFrameByShrinkingForFullScreenTabBar to determine if
// frame shrinking is needed. It is mutually exclusive with
// rootTerminalViewShouldLeaveEmptyAreaAtTop, which handles the transitional state.
- (BOOL)rootTerminalViewFullScreenTabBarAccessoryOverlapsContent {
    // Check the actual window's styleMask rather than savedWindowType, because
    // during window transitions the styleMask is the authoritative source.
    return (self.window.styleMask & NSWindowStyleMaskFullSizeContentView) == NSWindowStyleMaskFullSizeContentView;
}

// Returns YES when empty space should be reserved at the top of the content area
// for a tab bar that is "on loan" to the titlebar accessory system but is not
// yet positioned as an accessory.
//
// This handles the transitional state during fullscreen entry/exit when:
// 1. The tab bar control has been borrowed (tabBarControlOnLoan == YES)
// 2. But it's not yet (or no longer) being shown as a titlebar accessory
//
// This is mutually exclusive with tabViewFrameByShrinkingForFullScreenTabBar,
// which handles the case when the tab bar IS a functioning accessory.
- (BOOL)rootTerminalViewShouldLeaveEmptyAreaAtTop {
    if ([PseudoTerminal windowTypeHasFullSizeContentView:self.windowType]) {
        DLog(@"YES because window type %@ has full size content view", @(self.windowType));
        return YES;
    }
    if (!self.anyFullScreen) {
        DLog(@"NO because not any full screen");
        return NO;
    }
    BOOL topTabBar = ([iTermPreferences intForKey:kPreferenceKeyTabPosition] == PSMTab_TopTab);
    if (!topTabBar) {
        DLog(@"NO because tabbar not on top");
        return NO;
    }

    if (@available(macOS 13.0, *)) {
        // macOS 13+: We need to leave an empty area at the top only if the tabbar is NOT
        // a titlebar accessory (i.e., it's part of the content view instead).
        const BOOL result = ![self tabBarShouldBeAccessory];
        DLog(@"macOS 13+: tabBarShouldBeAccessory=%@ so returning %@", @([self tabBarShouldBeAccessory]), @(result));
        return result;
    } else {
        // macOS 12: Preserve old behavior to avoid requiring testing on this deprecated OS.
        // This had a bug where Minimal and Regular themes behaved differently, but we're
        // leaving it as-is since macOS 12 support will be dropped eventually.
        if ([PseudoTerminal windowTypeHasFullSizeContentView:self.savedWindowType]) {
            DLog(@"macOS 12: YES because saved window type %@ has full size content view", @(self.savedWindowType));
            return YES;
        }
        DLog(@"macOS 12: NO because saved window type %@ does not have full size content view", @(self.savedWindowType));
        return NO;
    }
}

// Generally yes, but not when a fake titlebar is shown *and* the window has transparency.
// Fake titlebars need a background because transparent windows won't give you one for free.
- (BOOL)rootTerminalViewShouldHideTabBarBackingWhenTabBarIsHidden {
    if (![PseudoTerminal windowTypeHasFullSizeContentView:self.windowType]) {
        // No full size content view? Then there won't be a fake title bar that needs backing.
        return YES;
    }
    if (![self rootTerminalViewShouldDrawWindowTitleInPlaceOfTabBar]) {
        // There is no fake title bar, so it doesn't need backing.
        return YES;
    }
    if ([self anyFullScreen]) {
        // Full screen is special w/r/t the tab bar.
        return YES;
    }
    if ([iTermPreferences intForKey:kPreferenceKeyTabStyle] == TAB_STYLE_MINIMAL) {
        return YES;
    }
    return NO;
}

- (void)rootTerminalViewWillLayoutSubviews {
    const iTermShouldHaveTitleSeparator shouldHave =
    [self terminalWindowShouldHaveTitlebarSeparator] ?
        iTermShouldHaveTitleSeparatorYes : iTermShouldHaveTitleSeparatorNo;
    if (shouldHave != _previousTerminalWindowShouldHaveTitlebarSeparator) {
        [self forceUpdateTitlebarSeparator];
        _previousTerminalWindowShouldHaveTitlebarSeparator = shouldHave;
    }
}

- (BOOL)rootTerminalViewIsZooming {
    return zooming_;
}

- (void)rootTerminalViewDidLayoutSubviews {
    for (PTYSession *session in self.allSessions) {
        [session.view updateActivePaneBorder];
    }
}

- (void)forceUpdateTitlebarSeparator {
    NSTitlebarSeparatorStyle saved = self.window.titlebarSeparatorStyle;
    self.window.titlebarSeparatorStyle = (saved == NSTitlebarSeparatorStyleAutomatic) ? NSTitlebarSeparatorStyleNone : NSTitlebarSeparatorStyleAutomatic;
    self.window.titlebarSeparatorStyle = saved;
}

- (VT100GridSize)rootTerminalViewCurrentSessionSize {
    PTYSession *session = self.currentSession;
    VT100GridSize size = VT100GridSizeMake(session.columns, session.rows);
    return size;
}

- (NSString *)rootTerminalViewWindowSizeViewDetailString {
    if (_sizeLocked && [self windowTypeSupportsSizeLock]) {
        return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.WindowSizeLocked", nil, [NSBundle mainBundle], @"Window size locked", @"Shown with the window’s dimensions while resizing when its size is locked");
    }
    switch (self.windowType) {
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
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
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
            break;


        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
            return NSLocalizedStringWithDefaultValue(@"PseudoTerminal.FixedSizeWindow", nil, [NSBundle mainBundle], @"Fixed-size window", @"Shown with the window’s dimensions when the window is of a kind that cannot be resized");
    }
    return nil;
}
- (void)updateTabBarStyle {
    RLog(@"begin");
    DLog(@"%@\n%@", self, [NSThread callStackSymbols]);
    id<PSMTabStyle> style = [[iTermTheme sharedInstance] tabStyleWithDelegate:self
                                                          effectiveAppearance:self.window.effectiveAppearance];
    [_contentView.tabBarControl setStyle:style];
    [_contentView.tabBarControl setTabsHaveCloseButtons:[iTermPreferences boolForKey:kPreferenceKeyTabsHaveCloseButton]];
    // PTYTab.isProcessing depends on the Hide Activity Indicator setting and is only pushed when
    // the tab's real processing state changes, so re-push it in case the setting changed.
    for (PTYTab *tab in self.tabs) {
        [_contentView.tabBarControl setIsProcessing:tab.isProcessing forTabWithIdentifier:tab];
    }
    [_contentView.tabBarControl updateActivityIndicators];
    [_contentView.tabBarControl updateHeightWithDefault:[self desiredTabBarHeight]];

    [[self currentTab] recheckBlur];
    [self updateTabColors];
    [self updateToolbeltAppearance];
    [self updateTabBarControlIsTitlebarAccessory];
    self.tabBarControl.insets = [self tabBarInsets];

    [self addShortcutAccessorViewControllerToTitleBarIfNeeded];
}

- (void)setFrameSize:(NSSize)newSize
{
    NSSize size = [self windowWillResize:[self window] toSize:newSize];
    NSRect frame = [[self window] frame];
    [[self window] setFrame:NSMakeRect(frame.origin.x,
                                       frame.origin.y,
                                       size.width,
                                       size.height)
                    display:YES];
}

// Show or hide instant replay bar.
- (void)setInstantReplayBarVisible:(BOOL)visible
{
    if ([self inInstantReplay] != visible) {
        [self showHideInstantReplay];
    }
}

- (BOOL)enteringLionFullscreen {
    return togglingLionFullScreen_;
}

- (BOOL)exitingLionFullscreen {
    return exitingLionFullscreen_;
}

- (BOOL)isDark {
    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    switch ([self.window.effectiveAppearance it_tabStyle:preferredStyle]) {
        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_COMPACT:
        case TAB_STYLE_MINIMAL:
            assert(NO);
        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
            return NO;
        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
            return YES;
    }
}

- (BOOL)shouldShowBorder {
    if (![iTermPreferences boolForKey:kPreferenceKeyShowWindowBorder]) {
        return NO;
    }
    if (self.anyPaneIsTransparent) {
        return YES;
    }
    if ([iTermAdvancedSettingsModel bordersOnlyInLightMode]) {
        return !self.isDark;
    }
    return YES;
}

- (BOOL)haveLeftBorder {
    BOOL leftTabBar = ([iTermPreferences intForKey:kPreferenceKeyTabPosition] == PSMTab_LeftTab);
    if (!self.shouldShowBorder) {
        return NO;
    } else if ([self anyFullScreen] ||
               self.windowType == WINDOW_TYPE_LEFT_PERCENTAGE ||
               (leftTabBar && [self tabBarShouldBeVisible])) {
        return NO;
    } else {
        return YES;
    }
}

- (BOOL)haveBottomBorder {
    BOOL tabBarVisible = [self tabBarShouldBeVisible];
    BOOL bottomTabBar = ([iTermPreferences intForKey:kPreferenceKeyTabPosition] == PSMTab_BottomTab);
    if (!self.shouldShowBorder) {
        return NO;
    }
    if ([self anyFullScreen] ||
        self.windowType == WINDOW_TYPE_BOTTOM_PERCENTAGE) {
        return NO;
    }
    if (!bottomTabBar) {
        // Nothing on the bottom, so need a border.
        return YES;
    }
    if (!tabBarVisible) {
        // Invisible bottom tab bar
        return YES;
    }
    // Visible bottom tab bar with light style. It's light enough so it doesn't need a border.
    return NO;
}

- (BOOL)haveTopBorder {
    if (!self.shouldShowBorder) {
        return NO;
    }
    if (iTermWindowTypeIsCompact(self.windowType)) {
        return YES;
    }
    BOOL tabBarVisible = [self tabBarShouldBeVisible];
    BOOL topTabBar = ([iTermPreferences intForKey:kPreferenceKeyTabPosition] == PSMTab_TopTab);
    BOOL visibleTopTabBar = (tabBarVisible && topTabBar);
    BOOL windowTypeCompatibleWithTopBorder = (self.windowType == WINDOW_TYPE_BOTTOM_PERCENTAGE ||
                                              self.windowType == WINDOW_TYPE_NO_TITLE_BAR ||
                                              self.windowType == WINDOW_TYPE_CENTERED_NO_TITLE_BAR ||
                                              self.windowType == WINDOW_TYPE_BOTTOM_CELLS);
    return (!visibleTopTabBar &&
            windowTypeCompatibleWithTopBorder);
}

- (BOOL)haveRightBorderRegardlessOfScrollBar {
    BOOL rightTabBar = ([iTermPreferences intForKey:kPreferenceKeyTabPosition] == PSMTab_RightTab);
    if (!self.shouldShowBorder) {
        return NO;
    } else if ([self anyFullScreen] ||
               self.windowType == WINDOW_TYPE_RIGHT_PERCENTAGE ||
               (rightTabBar && [self tabBarShouldBeVisible])) {
        return NO;
    }
    return YES;
}

- (BOOL)haveRightBorder {
    if (![self haveRightBorderRegardlessOfScrollBar]) {
        return NO;
    }
    if (![[[[self currentSession] view] scrollview] isLegacyScroller] ||
        ![self scrollbarShouldBeVisible]) {
        // hidden scrollbar
        return YES;
    } else {
        // visible scrollbar
        return NO;
    }
}

- (BOOL)shouldPlaceStatusBarOutsideTabview {
    return (![self useSeparateStatusbarsPerPane] &&
            self.currentSession.statusBarViewController != nil);
}

- (BOOL)tabBarIsVisibleInTitleBarAccessory {
    return _contentView.tabBarControlOnLoan;
}

// Returns YES during the transitional state when the tab bar is about to stop
// being a titlebar accessory.
//
// This happens when:
// 1. tabBarShouldBeAccessory returns NO (tab bar should NOT be an accessory)
// 2. BUT tabBarControlOnLoan is YES (tab bar IS currently loaned to accessory system)
//
// This transitional state occurs when:
// - Going from 2+ tabs to 1 tab in fullscreen (tab bar will hide)
// - Exiting fullscreen (tab bar will return to normal position)
//
// During this state, we need to compensate in window size calculations because
// the tab bar is still physically present as an accessory but should not be
// counted in the window's decoration size.
//
// See also: rootTerminalViewShouldLeaveEmptyAreaAtTop (handles layout during transition)
// See also: windowDecorationSize (uses this to adjust decoration height)
- (BOOL)shouldCompensateForDisappearingTabBarAccessory {
    return (!self.tabBarShouldBeAccessory && _contentView.tabBarControlOnLoan);
}

// Returns the size of the stuff outside the tabview.
- (NSSize)windowDecorationSize {
    NSSize decorationSize = NSZeroSize;

    if (!_contentView.tabBarControl.flashing &&
        [self tabBarShouldBeVisibleWithAdditionalTabs:tabViewItemsBeingAdded]) {
        switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
            case PSMTab_TopTab:
            case PSMTab_BottomTab:
                if (![self tabBarIsVisibleInTitleBarAccessory]) {
                    decorationSize.height += _contentView.tabBarControl.height;
                }
                break;
            case PSMTab_LeftTab:
            case PSMTab_RightTab:
                if (self.tabs.count == 1 && self.tabs.firstObject.reportIdeal) {
                    // Initial setup. Do this so we can get the initial session's desired number of columns. Issue 8365.
                    decorationSize.width += _contentView.leftTabBarPreferredWidth;
                } else {
                    decorationSize.width += _contentView.leftTabBarWidth;
                }
                break;
        }
    } else if ([self rootTerminalViewShouldDrawWindowTitleInPlaceOfTabBar]) {
        decorationSize.height += [self rootTerminalViewHeightOfWindowTitleInPlaceOfTabBar:_contentView];
    }

    if (self.divisionViewShouldBeVisible) {
        ++decorationSize.height;
    }
    if ([self shouldPlaceStatusBarOutsideTabview]) {
        decorationSize.height += iTermGetStatusBarHeight();
    }
    NSSize result = [[self window] frameRectForContentRect:NSMakeRect(0, 0, decorationSize.width, decorationSize.height)].size;
    if (self.shouldCompensateForDisappearingTabBarAccessory) {
        // Tab bar is currently an accessory but is about to go away and should not be included.
        // We can't remove it before measuring in this case because then the tabview grows to fill
        // the space, causing -fitWindowToTabs to keep the window the same size instead of shrinking
        // it by the height of the tab bar. This code path should only be taken when the last tab
        // disappears and tabView:didChangeNumberOfTabViewItems: calls -fitWindowToSize.
        result.height -= _contentView.tabBarControl.frame.size.height;
    }
    return result;
}

- (void)flagsChanged:(NSEvent *)theEvent
{
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermFlagsChanged"
                                                        object:theEvent
                                                      userInfo:nil];

    NSUInteger modifierFlags = [theEvent it_modifierFlags];
    if (!(modifierFlags & NSEventModifierFlagCommand) &&
        [[[self currentSession] textview] isFindingCursor]) {
        // The cmd key was let up while finding the cursor

        if ([[NSDate date] timeIntervalSinceDate:[NSDate dateWithTimeIntervalSince1970:findCursorStartTime_]] > kFindCursorHoldTime) {
            // The time for it to hide automatically has passed, so just hide it
            [[[self currentSession] textview] endFindCursor];
        } else {
            // Hide it after the minimum time
            [[[self currentSession] textview] placeFindCursorOnAutoHide];
        }
    }

    _contentView.tabBarControl.cmdPressed = ((modifierFlags & NSEventModifierFlagCommand) == NSEventModifierFlagCommand);
}

// Change position of window widgets.
- (void)repositionWidgets {
    [_contentView layoutSubviews];
}

// Returns the width of characters in pixels in the session with the widest
// characters. Fills in *numChars with the number of columns in that session.
- (float)maxCharWidth:(int*)numChars
{
    float max=0;
    for (int i = 0; i < [_contentView.tabView numberOfTabViewItems]; ++i) {
        PTYTab *tab = [[_contentView.tabView tabViewItemAtIndex:i] identifier];
        for (PTYSession* session in [tab sessions]) {
            float w =[[session textview] charWidth];
            PtyLog(@"maxCharWidth - session %d has %dx%d, chars are %fx%f",
                   i, [session columns], [session rows], [[session textview] charWidth],
                   [[session textview] lineHeight]);
            if (w > max) {
                max = w;
                if (numChars) {
                    *numChars = [session columns];
                }
            }
        }
    }
    return max;
}

// Returns the height of characters in pixels in the session with the tallest
// characters. Fills in *numChars with the number of rows in that session.
- (float)maxCharHeight:(int*)numChars
{
    float max=0;
    for (int i = 0; i < [_contentView.tabView numberOfTabViewItems]; ++i) {
        PTYTab *tab = [[_contentView.tabView tabViewItemAtIndex:i] identifier];
        for (PTYSession* session in [tab sessions]) {
            float h =[[session textview] lineHeight];
            PtyLog(@"maxCharHeight - session %d has %dx%d, chars are %fx%f", i, [session columns],
                   [session rows], [[session textview] charWidth], [[session textview] lineHeight]);
            if (h > max) {
                max = h;
                if (numChars) {
                    *numChars = [session rows];
                }
            }
        }
    }
    return max;
}

// Returns the width of characters in pixels in the overall widest session.
// Fills in *numChars with the number of columns in that session.
- (float)widestSessionWidth:(int*)numChars
{
    float max=0;
    float ch=0;
    for (int i = 0; i < [_contentView.tabView numberOfTabViewItems]; ++i) {
        PTYTab *tab = [[_contentView.tabView tabViewItemAtIndex:i] identifier];
        for (PTYSession* session in [tab sessions]) {
            float w = [[session textview] charWidth];
            PtyLog(@"widestSessionWidth - session %d has %dx%d, chars are %fx%f", i,
                   [session columns], [session rows], [[session textview] charWidth],
                   [[session textview] lineHeight]);
            if (w * [session columns] > max) {
                max = w;
                ch = [[session textview] charWidth];
                *numChars = [session columns];
            }
        }
    }
    return ch;
}

// Returns the height of characters in pixels in the overall tallest session.
// Fills in *numChars with the number of rows in that session.
- (float)tallestSessionHeight:(int*)numChars
{
    float max=0;
    float ch=0;
    for (int i = 0; i < [_contentView.tabView numberOfTabViewItems]; ++i) {
        PTYTab *tab = [[_contentView.tabView tabViewItemAtIndex:i] identifier];
        for (PTYSession* session in [tab sessions]) {
            float h = [[session textview] lineHeight];
            PtyLog(@"tallestSessionheight - session %d has %dx%d, chars are %fx%f", i, [session columns], [session rows], [[session textview] charWidth], [[session textview] lineHeight]);
            if (h * [session rows] > max) {
                max = h * [session rows];
                ch = [[session textview] lineHeight];
                *numChars = [session rows];
            }
        }
    }
    return ch;
}

// Copy state from 'other' to this terminal.
- (void)copySettingsFrom:(PseudoTerminal*)other
{
    if ([other inInstantReplay]) {
        [other closeInstantReplayWindow];
        [self showHideInstantReplay];
    }
}

- (Profile *)profileForNewSessionPreferringProfile:(Profile *)preferred {
    // set some default parameters
    if (preferred == nil) {
        Profile *tempPrefs = [[ProfileModel sharedInstance] defaultBookmark];
        if (tempPrefs != nil) {
            // Use the default bookmark. This path is taken with applescript's
            // "make new session at the end of sessions" command.
            return tempPrefs;
        } else {
            // get the hardcoded defaults
            NSMutableDictionary* dict = [[[NSMutableDictionary alloc] init] autorelease];
            [ITAddressBookMgr setDefaultsInBookmark:dict];
            [dict setObject:[ProfileModel freshGuid] forKey:KEY_GUID];
            return dict;
        }
    } else {
        return preferred;
    }
}

// Set the session's profile dictionary and initialize its screen and name. Sets the
// window title to the session's name. If size is not nil then the session is initialized to fit
// a view of that size; otherwise the size is derived from the existing window if there is already
// an open tab, or its bookmark's preference if it's the first session in the window.
- (void)setupSession:(PTYSession *)aSession
            withSize:(NSSize *)size {
    [self setupSessionImpl:aSession
                screenSize:[self screenFrame].size
                  withSize:size];
}

- (IBAction)toggleSizeLocked:(id)sender {
    _sizeLocked = !_sizeLocked;
    if (_sizeLocked) {
        // Lock Size and Lock Layout are alternatives; only one applies at a time.
        _layoutLocked = NO;
    }
}

- (BOOL)sizeLocked {
    return _sizeLocked;
}

- (BOOL)layoutLocked {
    return _layoutLocked;
}

- (IBAction)toggleLayoutLocked:(id)sender {
    _layoutLocked = !_layoutLocked;
    if (_layoutLocked) {
        // Lock Size and Lock Layout are alternatives; only one applies at a time.
        _sizeLocked = NO;
    }
}

#pragma mark - Location Lock

- (BOOL)locationLocked {
    return _locationLockController.isLocked;
}

- (IBAction)toggleLocationLocked:(id)sender {
    [_locationLockController toggle];
}

// Called the moment the displays change, well before -screenParametersDidChange
// acts on it.
- (void)locationLockDisplaysDidChange {
    [_locationLockController displaysDidChange];
}

#pragma mark - iTermWindowLocationLockControllerDelegate

- (NSWindow<PTYWindow> *)windowForLocationLock {
    return self.ptyWindow;
}

- (iTermWindowType)locationLockWindowType {
    return self.windowType;
}

- (int)locationLockProfileScreenPreference {
    return _windowPositioner.screenNumberFromFirstProfile;
}

- (BOOL)locationLockWindowStateOwnsFrame {
    if (_fullScreen || togglingFullScreen_ || self.lionFullScreen || togglingLionFullScreen_) {
        return YES;
    }
    iTermProfileHotKey *profileHotKey =
        [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self];
    if (profileHotKey &&
        (![profileHotKey isRevealed] || profileHotKey.rollingIn || profileHotKey.rollingOut)) {
        // A hidden or animating hotkey window is parked wherever its roll in or
        // roll out needs it to be.
        return YES;
    }
    return NO;
}

- (void)locationLockMoveToScreen:(NSScreen *)screen {
    [self moveToScreen:screen];
}

- (IBAction)moveSessionToWindow:(id)sender {
    [[MovePaneController sharedInstance] moveSessionToNewWindow:[self currentSession]
                                                        atPoint:[[self window] pointToScreenCoords:NSMakePoint(10, -10)]];

}

- (IBAction)moveSessionToTab:(id)sender {
    NSString *sessionID = [NSString castFrom:[[NSMenuItem castFrom:sender] representedObject]];
    PTYSession *session = [[iTermController sharedInstance] sessionWithGUID:sessionID] ?: self.currentSession;
    [[MovePaneController sharedInstance] moveSessionToTab:session];

}

// Max window frame size that fits on screens.
- (NSRect)maxFrame
{
    NSRect visibleFrame = NSZeroRect;
    for (NSScreen* screen in [NSScreen screens]) {
        visibleFrame = NSUnionRect(visibleFrame, [screen visibleFrame]);
    }
    return visibleFrame;
}

// Push a size change to a session (and on to its shell) but clamps the size to
// reasonable minimum and maximum limits.
- (void)safelySetSessionSize:(PTYSession*)aSession rows:(int)rows columns:(int)columns {
    if ([aSession exited]) {
        return;
    }
    PtyLog(@"safelySetSessionSize %dx%d\n%@", columns, rows, [NSThread callStackSymbols]);
    BOOL hasScrollbar = [self scrollbarShouldBeVisible];
    if (![self anyFullScreen]) {
        int width = columns;
        int height = rows;
        if (width < 20) {
            width = 20;
        }
        if (height < 2) {
            height = 2;
        }

        // With split panes it is very difficult to directly compute the maximum size of any
        // given pane. However, any growth in a pane can be taken up by the window as a whole.
        // We compute the maximum amount the window can grow and ensure that the rows and columns
        // won't cause the window to exceed the max size.

        // 1. Figure out how big the tabview can get assuming window decoration remains unchanged.
        NSSize maxFrame = self.maxWindowSize;
        NSSize decoration = [self windowDecorationSize];
        NSSize maxTabSize;
        maxTabSize.width = maxFrame.width - decoration.width;
        maxTabSize.height = maxFrame.height - decoration.height;

        // 2. Figure out how much the window could grow by in rows and columns.
        NSSize currentSize = [_contentView.tabView frame].size;
        if ([_contentView.tabView numberOfTabViewItems] == 0) {
            currentSize = NSZeroSize;
        }
        NSSize maxGrowth;
        maxGrowth.width = maxTabSize.width - currentSize.width;
        maxGrowth.height = maxTabSize.height - currentSize.height;
        int maxNewRows = maxGrowth.height / [[aSession textview] lineHeight];

        // 3. Compute the number of rows and columns we're trying to grow by.
        int newRows = rows - [aSession rows];
        // 4. Cap growth if it exceeds the maximum. Do nothing if it's shrinking.
        if (newRows > maxNewRows) {
            int error = newRows - maxNewRows;
            height -= error;
        }
        PtyLog(@"safelySetSessionSize - set to %dx%d", width, height);
        // Note that this typically gets deferred. See the comment in sessionInitiatedResize:width:height:.
        [aSession setSize:VT100GridSizeMake(width, height)];
        [[aSession.view scrollview] setHasVerticalScroller:hasScrollbar];
        [[aSession.view scrollview] setLineScroll:[[aSession textview] lineHeight]];
        [[aSession.view scrollview] setPageScroll:2*[[aSession textview] lineHeight]];
        if ([aSession backgroundImagePath]) {
            [aSession setBackgroundImagePath:[aSession backgroundImagePath]];
        }
    }
}

// Adjust the tab's size for a new window size.
- (void)fitTabToWindow:(PTYTab *)aTab {
    NSSize size = [_contentView.tabView contentRect].size;
    PtyLog(@"fitTabToWindow calling setSize for content size of %@", [NSValue valueWithSize:size]);
    [aTab setSize:size];
}

// Add a tab to the tabview.
- (void)insertTab:(PTYTab*)aTab atIndex:(int)anIndex {
    [self insertTab:aTab atIndex:anIndex openInBackground:NO];
}

- (void)insertTab:(PTYTab*)aTab
          atIndex:(int)anIndex
 openInBackground:(BOOL)openInBackground {
    PtyLog(@"insertTab:atIndex:%d", anIndex);
    assert(aTab);
    if ([_contentView.tabView indexOfTabViewItemWithIdentifier:aTab] == NSNotFound) {
        for (PTYSession* aSession in [aTab sessions]) {
            [aSession setIgnoreResizeNotifications:YES];
        }
        NSTabViewItem* aTabViewItem = [[NSTabViewItem alloc] initWithIdentifier:(id)aTab];
        [aTabViewItem setLabel:@""];
        assert(aTabViewItem);
        [aTab setTabViewItem:aTabViewItem];
        PtyLog(@"insertTab:atIndex - calling [_contentView.tabView insertTabViewItem:atIndex]");
        const int safeIndex = MAX(0, MIN(_contentView.tabView.tabViewItems.count, anIndex));
        [_contentView.tabView insertTabViewItem:aTabViewItem atIndex:safeIndex];
        [aTabViewItem release];
        BOOL selectNewTab = (_automaticallySelectNewTabs ||
                             _contentView.tabView.tabViewItems.count == 1);
        if (openInBackground && _contentView.tabView.tabViewItems.count > 1) {
            // The caller asked to open in the background. Leave the currently
            // selected tab focused.
            selectNewTab = NO;
        }
        if (selectNewTab) {
            [_contentView.tabView selectTabViewItemAtIndex:safeIndex];
        }
        // A new tab might not match a search, and whether it does isn't known
        // until its title comes, so end the search; otherwise it could be
        // selected but invisible, or arrive unseen in the background. If it's
        // selected, this comes after, so the group of the tab it replaces
        // isn't expanded. A background tab, which may open with no action by
        // the user (tmux, a trigger, a script), doesn't wipe out a query the
        // user is typing; it shows if it matches.
        if (selectNewTab || ![self tabBarSearchFieldHasFocus]) {
            [self endTabBarSearchForArrivingTab];
        }
        if (self.windowInitialized && !_restoringWindow) {
            if (self.tabs.count == 1) {
                // It's important to do this before makeKeyAndOrderFront because API clients need
                // to know the window exists before learning that it has focus.
                [[NSNotificationCenter defaultCenter] postNotificationName:iTermDidCreateTerminalWindowNotification object:self];
            }
        }
        if (self.windowInitialized && !_fullScreen && !_restoringWindow) {
            RLog(@"insertTab: window is initialized, not full screen, and we are not restoring windows.");
            if (self.isHotKeyWindow && self.window.alphaValue == 0) {
                RLog(@"This appears to be an invisible hotkey window %@", self);
                iTermProfileHotKey *profileHotkey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self];
                if (!profileHotkey.rollingIn && profileHotkey.windowController.weaklyReferencedObject == self) {
                    RLog(@"not already rolling in. show it");
                    [profileHotkey showHotKeyWindow];
                } else {
                    RLog(@"already rolling in or still being created - no need to do anything");
                }
            } else if (openInBackground) {
                RLog(@"Opening in background. Reveal the window without taking key focus.");
                NSWindow *keyWindow = NSApp.keyWindow;
                if (keyWindow && keyWindow != self.window) {
                    [self.window orderWindow:NSWindowBelow relativeTo:keyWindow.windowNumber];
                } else {
                    [[self window] orderFront:self];
                }
            } else if (_automaticallyOrderFrontNewTabs || self.tabs.count == 1) {
                RLog(@"not a hidden hotkey window. Just order front.");
                [[self window] makeKeyAndOrderFront:self];
            }
        } else {
            PtyLog(@"window not initialized, is fullscreen, or is being restored. Stack:\n%@", [NSThread callStackSymbols]);
        }
        if (!openInBackground &&
            (_automaticallyOrderFrontNewTabs || self.tabs.count == 1)) {
            // A background tab (automaticallyOrderFrontNewTabs == NO), or a tab
            // the caller asked to open in the background, should not become the
            // current terminal: doing so moves iTerm's current-window pointer to
            // it, which clients observe as a focus/window steal even though the
            // window itself was not ordered front above.
            if (_suppressMakeCurrentTerminal == iTermSuppressMakeCurrentTerminalNone) {
                [[iTermController sharedInstance] setCurrentTerminal:self];
            } else if (_suppressMakeCurrentTerminal == iTermSuppressMakeCurrentTerminalLoadingArrangement) {
                RLog(@"Deferring make-current until the arrangement is loaded");
                _makeCurrentTerminalDeferred = YES;
            }
        }
    }
}

- (void)setRestoringWindow:(BOOL)restoringWindow {
    RLog(@"%@ -> %@", @(_restoringWindow), @(restoringWindow));
    DLog(@"%@", [NSThread callStackSymbols]);
    if (_restoringWindow != restoringWindow) {
        _restoringWindow = restoringWindow;
        if (restoringWindow) {
            self.restorableStateDecodePending = YES;
        }
    }
}
// Add a session to the tab view.
- (PTYTab *)insertSession:(PTYSession *)aSession atIndex:(int)anIndex {
    PtyLog(@"-[PseudoTerminal insertSession: %p atIndex: %d]", aSession, anIndex);

    if (aSession == nil) {
        return nil;
    }

    if ([[self allSessions] indexOfObject:aSession] != NSNotFound) {
        return [self tabForSession:aSession];
    }
    // create a new tab
    PTYTab *aTab = [[PTYTab alloc] initWithSession:aSession
                                      parentWindow:self];
    [aSession setIgnoreResizeNotifications:YES];
    if ([self numberOfTabs] == 0) {
        [aTab setReportIdealSizeAsCurrent:YES];
    }
    [self insertTab:aTab atIndex:anIndex];
    [aTab setReportIdealSizeAsCurrent:NO];
    [aTab release];
    return aTab;
}

- (NSString *)undecoratedWindowTitle {
    if ([self.scope valueForVariableName:iTermVariableKeyWindowTitleOverrideFormat] &&
        self.scope.windowTitleOverrideFormat.length > 0) {
        return self.scope.windowTitleOverride;
    }
    if (![self tabBarShouldBeVisible] && ![iTermAdvancedSettingsModel showWindowTitleWhenTabBarInvisible]) {
        return self.currentSession.nameController.presentationSessionTitle ?: NSLocalizedStringWithDefaultValue(@"PseudoTerminal.Untitled", nil, [NSBundle mainBundle], @"Untitled", @"Fallback title when a session or window has no name");
    }
    return self.currentSession.nameController.presentationWindowTitle ?: NSLocalizedStringWithDefaultValue(@"PseudoTerminal.Untitled", nil, [NSBundle mainBundle], @"Untitled", @"Fallback title when a session or window has no name");
}

- (void)setName:(NSString *)theSessionName forSession:(PTYSession *)aSession {
    [aSession setLocalName:theSessionName];
}

// Reset all state associated with the terminal.
- (void)reset:(id)sender {
    for (PTYSession *session in [self sessionsToSendCommand:iTermBroadcastCommandReset]) {
        [session userInitiatedReset];
    }
}

- (IBAction)resetCharset:(id)sender {
    [self.currentSession.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [terminal resetCharset];
    }];
}

typedef NS_ENUM(NSUInteger, iTermBroadcastCommand) {
    iTermBroadcastCommandClear,
    iTermBroadcastCommandReset
};

- (NSArray<PTYSession *> *)sessionsToSendCommand:(iTermBroadcastCommand)command {
    NSArray<PTYSession *> *broadcast = [self broadcastSessions];
    if (broadcast.count < 2) {
        return @[ self.currentSession ];
    }
    // Build a complete localized sentence per command rather than injecting a translated verb, and
    // key the suppression identifier off a stable (non-localized) token so a remembered choice does
    // not change meaning when the UI language changes.
    NSString *title;
    NSString *allButton;
    NSString *currentButton;
    NSString *heading;
    NSString *identifier;
    switch (command) {
    case iTermBroadcastCommandClear:
        title = [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.ClearBroadcastConfirm", nil, [NSBundle mainBundle], @"Clear all sessions to which input is broadcast? This will affect %ld sessions.", @"Confirmation title for clearing broadcasted-to sessions; %ld is the session count"), (long)broadcast.count];
        allButton = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.ClearAll", nil, [NSBundle mainBundle], @"Clear All", @"Button to clear all broadcasted-to sessions");
        currentButton = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.ClearCurrentOnly", nil, [NSBundle mainBundle], @"Clear Current Session Only", @"Button to clear only the current session");
        heading = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.ClearBroadcastHeading", nil, [NSBundle mainBundle], @"Clear in All Broadcasted-to Sessions?", @"Warning heading for clearing broadcasted-to sessions");
        identifier = @"NoSyncClearAllBroadcast";
        break;
    case iTermBroadcastCommandReset:
        title = [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.ResetBroadcastConfirm", nil, [NSBundle mainBundle], @"Reset all sessions to which input is broadcast? This will affect %ld sessions.", @"Confirmation title for resetting broadcasted-to sessions; %ld is the session count"), (long)broadcast.count];
        allButton = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.ResetAll", nil, [NSBundle mainBundle], @"Reset All", @"Button to reset all broadcasted-to sessions");
        currentButton = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.ResetCurrentOnly", nil, [NSBundle mainBundle], @"Reset Current Session Only", @"Button to reset only the current session");
        heading = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.ResetBroadcastHeading", nil, [NSBundle mainBundle], @"Reset in All Broadcasted-to Sessions?", @"Warning heading for resetting broadcasted-to sessions");
        identifier = @"NoSyncResetAllBroadcast";
        break;
    }
    const iTermWarningSelection selection =
    [iTermWarning showWarningWithTitle:title
                               actions:@[ allButton,
                                          currentButton,
                                          iTermLocalizedCancel() ]
                             accessory:nil
                            identifier:identifier
                           silenceable:kiTermWarningTypePermanentlySilenceable
                               heading:heading
                                window:self.window];
    if (selection == kiTermWarningSelection0) {
        return broadcast;
    }
    if (selection == kiTermWarningSelection1) {
        return @[ self.currentSession ];
    }
    return @[];
}

// Clear the buffer of the current session (Edit>Clear Buffer).
- (void)clearBuffer:(id)sender {
    for (PTYSession *session in [self sessionsToSendCommand:iTermBroadcastCommandClear]) {
        [session clearBuffer];
    }
}

// Erase the scrollback buffer of the current session.
- (void)clearScrollbackBuffer:(id)sender {
    [[self currentSession] clearScrollbackBuffer];
}

- (IBAction)clearToStartOfSelection:(id)sender {
    const long long line = self.currentSession.textview.selection.firstAbsRange.coordRange.start.y;
    [self.currentSession resetMode];
    @autoreleasepool {
        [self.currentSession.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                                                    VT100ScreenMutableState *mutableState,
                                                                    id<VT100ScreenDelegate> delegate) {
            @autoreleasepool {
                [mutableState clearFromAbsoluteLineToEnd:line];
            }
        }];
    }
}

- (IBAction)clearInstantReplay:(id)sender {
    [self.currentSession clearInstantReplay];
}

- (IBAction)clearToLastMark:(id)sender {
    [self.currentSession.screen clearToLastMark];
}

- (IBAction)saveContents:(id)sender {
    NSDateFormatter *dateFormatter = [[[NSDateFormatter alloc] init] autorelease];
    dateFormatter.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"yyyyMMMd"
                                                               options:0
                                                                locale:[NSLocale currentLocale]];
    NSDateFormatter *timeFormatter = [[[NSDateFormatter alloc] init] autorelease];
    timeFormatter.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"hh.mm.ss"
                                                               options:0
                                                                locale:[NSLocale currentLocale]];

    NSDate *now = [NSDate date];
    NSString *suggestedFilename = [NSString stringWithFormat:@"iTerm2 Session %@ at %@.txt",
                                   [dateFormatter stringFromDate:now],
                                   [timeFormatter stringFromDate:now]];
    // The localized time format uses colons as separators (e.g. “1:49:43 PM”)
    // regardless of the dot-separated template above. Colons and slashes are
    // both problematic in filenames on macOS (a colon is the legacy path
    // separator and is shown as “/” by the save panel and Finder), so replace
    // them with filename-safe characters.
    suggestedFilename = [[suggestedFilename stringByReplacingOccurrencesOfString:@":" withString:@"."]
                         stringByReplacingOccurrencesOfString:@"/" withString:@"-"];

    __weak __typeof(self) weakSelf = self;
    [iTermSavePanel asyncShowWithOptions:kSavePanelOptionFileFormatAccessory | kSavePanelOptionIncludeTimestampsAccessory | kSavePanelOptionDefaultToLocalhost
                              identifier:@"SaveContents"
                        initialDirectory:NSHomeDirectory()
                         defaultFilename:suggestedFilename
                        allowedFileTypes:@[ @"txt", @"rtf" ]
                                  window:self.window
                              completion:^(iTermModernSavePanel *pane, iTermSavePanel *savePanel) {
        [weakSelf reallySaveContents:savePanel item:pane.item];
    }];
}

- (void)reallySaveContents:(iTermSavePanel *)savePanel item:(iTermSavePanelItem *)item {
    if (!item) {
        return;
    }
    if ([item.pathExtension isEqualToString:@"rtf"]) {
        NSAttributedString *attributedString = [self.currentSession.textview contentWithAttributes:YES
                                                                                        timestamps:savePanel.timestamps];
        NSData *data = [attributedString dataFromRange:NSMakeRange(0, attributedString.length)
                                    documentAttributes:@{NSDocumentTypeDocumentAttribute: NSRTFTextDocumentType}
                                                 error:NULL];
        [data writeToSaveItem:item completionHandler:^(NSError *error) { }];
    } else {
        id content = [self.currentSession.textview contentWithAttributes:NO timestamps:savePanel.timestamps];
        [content writeToSaveItem:item completionHandler:^(NSError *error) {
            if (!error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [item revealInFinderIfLocal];
                });
            }
        }];
    }
}

- (IBAction)exportRecording:(id)sender {
    [iTermRecordingCodec exportRecording:self.currentSession window:self.window];
}

- (IBAction)startStopLogging:(id)sender {
    if (self.currentSession.logging) {
        [[self currentSession] logStop];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[self retain] autorelease];  // Prevent self from getting dealloc'ed during modal panel.
            [[self currentSession] logStart];
        });
    }
}

- (void)addRevivedSession:(PTYSession *)session {
    [self insertSession:session atIndex:[self numberOfTabs]];
    [[self currentTab] numberOfSessionsDidChange];
}


// Returns true if the given menu item is selectable.
// Actions on groups or many tabs that a search would make act on tabs it
// hides, or on groups it shows differently from how they are.
- (NSSet<NSString *> *)tabActionsDisabledDuringSearch {
    static NSSet<NSString *> *actions;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        actions = [[NSSet alloc] initWithArray:@[ @"collapseTabGroupFromMenu:",
                                                  @"expandTabGroupFromMenu:",
                                                  @"closeTabGroup:",
                                                  @"closeTabsOutsideGroup:",
                                                  @"closeTabsRightOfGroup:",
                                                  @"closeOtherTabs:",
                                                  @"closeTabsToTheRight:",
                                                  @"moveTabGroupToNewWindow:",
                                                  @"duplicateTabGroup:",
                                                  @"saveTabGroupAsWindowArrangement:",
                                                  @"ungroupTabGroup:",
                                                  @"moveTabGroupIntoGroupFromMenu:",
                                                  @"moveTabGroupOutOfParentFromMenu:",
                                                  // Pins a tab's whole group, hidden members
                                                  // included, and a pinned tab is searched by
                                                  // its label alone, so it could vanish.
                                                  @"togglePinTab:",
                                                  @"toggleSelectedTabsPinned:",
                                                  @"closeTabsOutsideSelection:" ]];
    });
    return actions;
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action && [[self tabActionsDisabledDuringSearch] containsObject:NSStringFromSelector(item.action)] &&
        [self isSearchingTabBar]) {
        return NO;
    }
    if ([self tabBarIsSorted] && item.action == @selector(closeTabsToTheRight:)) {
        // The tabs after it in the window aren't the ones below it in a
        // sorted bar.
        return NO;
    }
    if ([self tabBarHidesTabGroups] &&
        (item.action == @selector(togglePinTab:) || item.action == @selector(toggleSelectedTabsPinned:))) {
        // Pinning acts on the tab's whole group, which a bar with sections
        // doesn't show.
        return NO;
    }
    if (_layoutLocked) {
        const SEL action = [item action];
        if (action == @selector(closeCurrentTab:) ||
            action == @selector(closeCurrentSession:) ||
            action == @selector(closeTabContextualMenuAction:) ||
            action == @selector(closeSelectedTabs:) ||
            action == @selector(splitVertically:) ||
            action == @selector(splitHorizontally:) ||
            action == @selector(openSplitHorizontallySheet:) ||
            action == @selector(openSplitVerticallySheet:) ||
            action == @selector(moveTabLeft:) ||
            action == @selector(moveTabRight:) ||
            action == @selector(moveTabToNewWindow:) ||
            action == @selector(moveTabToNewWindowContextualMenuAction:) ||
            action == @selector(moveSessionToWindow:) ||
            action == @selector(moveSessionToTab:) ||
            action == @selector(duplicateTab:) ||
            action == @selector(duplicateSelectedTabs:) ||
            action == @selector(newTabToTheRight:) ||
            action == @selector(closeOtherTabs:) ||
            action == @selector(closeTabsOutsideSelection:) ||
            action == @selector(closeTabsToTheRight:) ||
            action == @selector(newFloatingPaneWithCurrentProfile:) ||
            action == @selector(dockFloatingPane:)) {
            return NO;
        }
    }
    {
        const SEL action = [item action];
        if (action == @selector(newFloatingPaneWithCurrentProfile:)) {
            return [self canCreateFloatingPane];
        }
        if (action == @selector(bringFloatingPaneToFront:) ||
            action == @selector(sendFloatingPaneToBack:)) {
            return [self activeFloatingPane] != nil && [self.currentTab tmuxAllowsChangingFloatingPanes];
        }
        if (action == @selector(dockFloatingPane:)) {
            return [self canDockFloatingSession:self.currentSession];
        }
        if (action == @selector(moveSessionToFloatingPane:)) {
            return [self canFloatTiledSession:self.currentSession];
        }
        if (action == @selector(selectNextFloatingPane:)) {
            return [self nextFloatingSessionToSelect] != nil;
        }
        if (action == @selector(moveFloatingPaneUp:) ||
            action == @selector(moveFloatingPaneDown:) ||
            action == @selector(moveFloatingPaneLeft:) ||
            action == @selector(moveFloatingPaneRight:)) {
            return ([self activeFloatingPane] != nil &&
                    !_layoutLocked &&
                    !self.currentSession.locked &&
                    [self.currentTab tmuxAllowsChangingFloatingPanes]);
        }
        if (action == @selector(toggleFloatingPanesHidden:)) {
            item.state = self.currentTab.floatingPanesHidden ? NSControlStateValueOn : NSControlStateValueOff;
            return self.currentTab.floatingPanes.count > 0;
        }
        // A native float holds one session, so the menu items that split the current session are
        // disabled while one is active. tmux 3.8 makes another float; 3.7 can't split one.
        if ((action == @selector(splitVertically:) ||
             action == @selector(splitHorizontally:) ||
             action == @selector(openSplitHorizontallySheet:) ||
             action == @selector(openSplitVerticallySheet:)) &&
            (!self.currentTab.isTmuxTab || ![self.currentTab tmuxAllowsChangingFloatingPanes]) &&
            [self.currentTab sessionIsFloating:self.currentSession]) {
            return NO;
        }
    }
    BOOL result = YES;
    if ([item action] == @selector(detachTmux:) ||
        [item action] == @selector(newTmuxWindow:) ||
        [item action] == @selector(newTmuxTab:) ||
        [item action] == @selector(forceDetachTmux:)) {
        return [[iTermController sharedInstance] haveTmuxConnection];
    } else if (item.action == @selector(closeCurrentTab:)) {
        return YES;
    } else if (item.action == @selector(toggleTmuxPausePane:)) {
        const BOOL ok = (self.currentSession.isTmuxClient &&
                         self.currentSession.tmuxController.gateway.pauseModeEnabled);
        if (ok) {
            item.state = self.currentSession.tmuxPaused ? NSControlStateValueOn : NSControlStateValueOff;
        }
        return ok;
    } else if ([item action] == @selector(setDefaultToolbeltWidth:)) {
        return _contentView.shouldShowToolbelt;
    } else if ([item action] == @selector(toggleToolbeltVisibility:)) {
        [item setState:_contentView.shouldShowToolbelt ? NSControlStateValueOn : NSControlStateValueOff];
        // A visible toolbelt can always be hidden, even if it has no tools to show.
        return (_contentView.shouldShowToolbelt ||
                [[iTermToolbeltView availableConfiguredToolsForProfileType:self.currentSession.profile.profileType] count] > 0);
    } else if ([item action] == @selector(toggleNotifyOnStatusChange:)) {
        const BOOL armed = [[iTermNotifyOnStatusChangeController instance] isWindowArmedForGuid:self.terminalGuid];
        [item setState:armed ? NSControlStateValueOn : NSControlStateValueOff];
        return YES;
    } else if ([item action] == @selector(toggleSizeLocked:)) {
        [item setState:_sizeLocked ? NSControlStateValueOn : NSControlStateValueOff];
        return self.windowTypeSupportsSizeLock;
    } else if ([item action] == @selector(toggleLayoutLocked:)) {
        [item setState:_layoutLocked ? NSControlStateValueOn : NSControlStateValueOff];
        return YES;
    } else if ([item action] == @selector(toggleLocationLocked:)) {
        [item setState:_locationLockController.isLocked ? NSControlStateValueOn : NSControlStateValueOff];
        // canLock gates taking a new lock. Releasing one you already have must
        // always be reachable, including while the window is full screen and the
        // lock is dormant, or it becomes impossible to turn off.
        return _locationLockController.isLocked || _locationLockController.canLock;
    } else if ([item action] == @selector(moveSessionToWindow:)) {
        if (self.currentSession.locked) {
            return NO;
        }
        result = ([[self allSessions] count] > 1);
    } else if ([item action] == @selector(moveSessionToTab:)) {
        if (self.currentSession.locked) {
            return NO;
        }
        result = [self tabForSession:self.currentSession].sessions.count > 1;
    } else if ([item action] == @selector(openSplitHorizontallySheet:) ||
               [item action] == @selector(openSplitVerticallySheet:)) {
        result = ![[self currentTab] isTmuxTab];
    } else if ([item action] == @selector(jumpToSavedScrollPosition:)) {
        result = [self hasSavedScrollPosition];
    } else if ([item action] == @selector(editTabTitle:)) {
        return self.numberOfTabs > 0;
    } else if ([item action] == @selector(moveTabLeft:)) {
        result = [self canMoveCurrentTabByOffset:-1];
    } else if ([item action] == @selector(moveTabRight:)) {
        result = [self canMoveCurrentTabByOffset:1];
    } else if ([item action] == @selector(addTabToNewGroupAction:)) {
        result = [self currentTab] != nil;
    } else if ([item action] == @selector(addTabToNewSubgroupAction:)) {
        // Nesting is one level deep, so only a tab in a top-level group qualifies.
        PTYTab *tab = [self currentTab];
        result = tab.tabGroupID != nil && tab.tabGroupParentID.length == 0;
    } else if ([item action] == @selector(removeTabFromGroupAction:)) {
        result = [self currentTab].tabGroupID != nil;
    } else if ([item action] == @selector(toggleBroadcastingToCurrentSession:)) {
        result = ![[self currentSession] exited];
    } else if (item.action == @selector(enableSendInputToAllTabs:)) {
        item.state = (_broadcastInputHelper.broadcastMode == BROADCAST_TO_ALL_TABS) ? NSControlStateValueOn : NSControlStateValueOff;
    } else if (item.action == @selector(enableSendInputToAllPanes:)) {
        item.state = (_broadcastInputHelper.broadcastMode == BROADCAST_TO_ALL_PANES) ? NSControlStateValueOn : NSControlStateValueOff;
    } else if (item.action == @selector(disableBroadcasting:)) {
        item.state = (_broadcastInputHelper.broadcastMode == BROADCAST_OFF) ? NSControlStateValueOn : NSControlStateValueOff;
    } else if (item.action == @selector(toggleBroadcastSource:)) {
        if (!self.currentSession.exited && [_broadcastInputHelper shouldBroadcastToSessionWithID:self.currentSession.guid
                                                                             fromSessionWithGUID:nil]) {
            item.state = [_broadcastInputHelper.sources containsObject:self.currentSession.guid] ? NSControlStateValueOn : NSControlStateValueOff;
            item.enabled = YES;
        } else {
            item.enabled = NO;
        }
    } else if ([item action] == @selector(runCoprocess:)) {
        if (self.currentSession.isBrowserSession) {
            return NO;
        }
        result = ![[self currentSession] hasCoprocess];
    } else if ([item action] == @selector(stopCoprocess:)) {
        result = [[self currentSession] hasCoprocess];
    } else if ([item action] == @selector(startStopLogging:)) {
        PTYSession *session = self.currentSession;
        if (!session || session.exited || session.isBrowserSession) {
            item.state = NSControlStateValueOff;
            return NO;
        }
        item.state = session.logging ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    } else if ([item action] == @selector(irPrev:)) {
        result = ![[self currentSession] liveSession] && [[self currentSession] canInstantReplayPrev];
    } else if ([item action] == @selector(irNext:)) {
        result = [[self currentSession] canInstantReplayNext];
    } else if ([item action] == @selector(toggleCursorGuide:)) {
        PTYSession *session = [self currentSession];
        if (session.isBrowserSession) {
            return NO;
        }
        [item setState:session.highlightCursorLine ? NSControlStateValueOn : NSControlStateValueOff];
        result = YES;
    } else if ([item action] == @selector(editSessionNote:)) {
        PTYSession *session = [self currentSession];
        [item setState:session.view.isSessionNoteVisible ? NSControlStateValueOn : NSControlStateValueOff];
        return session != nil;
    } else if ([item action] == @selector(toggleShowClippings:)) {
        PTYSession *session = [self currentSession];
        [item setState:(session != nil && session.clippingsVisible) ? NSControlStateValueOn : NSControlStateValueOff];
        return session != nil;
    } else if ([item action] == @selector(toggleShowInlineChat:)) {
        PTYSession *session = [self currentSession];
        const BOOL hasInlineChat = (session != nil && session.inlineChatID != nil);
        [item setState:session.inlineChatEffectivelyVisible ? NSControlStateValueOn : NSControlStateValueOff];
        if (![iTermAdvancedSettingsModel generativeAIAllowed]) {
            // iTermAIMenuItemVisibilityController hides this item.
            return NO;
        }
        // Enable when a chat is already bound (just toggle visibility) or
        // when AI is configured (the action will pick a recent chat for
        // this session or create one).
        return hasInlineChat || (session != nil && [iTermAITermGatekeeper checkSilently:YES]);
    } else if ([item action] == @selector(toggleSelectionRespectsSoftBoundaries:)) {
        [item setState:[[iTermController sharedInstance] selectionRespectsSoftBoundaries] ? NSControlStateValueOn : NSControlStateValueOff];
        result = YES;
    } else if ([item action] == @selector(toggleAutoCommandHistory:)) {
        if (self.currentSession.isBrowserSession) {
            return NO;
        }
        result = [[iTermShellHistoryController sharedInstance] commandHistoryHasEverBeenUsed];
        if (result) {
            if ([item respondsToSelector:@selector(setState:)]) {
                [item setState:[iTermPreferences boolForKey:kPreferenceAutoCommandHistory] ? NSControlStateValueOn : NSControlStateValueOff];
            }
        } else {
            [item setState:NSControlStateValueOff];
        }
    } else if ([item action] == @selector(toggleAutoComposer:)) {
        if (self.currentSession.isBrowserSession) {
            return NO;
        }
        result = [[iTermShellHistoryController sharedInstance] commandHistoryHasEverBeenUsed];
        if (result) {
            if ([item respondsToSelector:@selector(setState:)]) {
                [item setState:[iTermPreferences boolForKey:kPreferenceAutoComposer] ? NSControlStateValueOn : NSControlStateValueOff];
            }
        } else {
            [item setState:NSControlStateValueOff];
        }
    } else if ([item action] == @selector(toggleAlertOnNextMark:)) {
        PTYSession *currentSession = [self currentSession];
        if (currentSession.isBrowserSession) {
            return NO;
        }
        if ([item respondsToSelector:@selector(setState:)]) {
            [item setState:currentSession.alertOnNextMark ? NSControlStateValueOn : NSControlStateValueOff];
        }
        result = (currentSession != nil);
    } else if (item.action == @selector(nextMark:) || item.action == @selector(previousMark:)) {
        if (self.currentSession.isBrowserSession) {
            return NO;
        }
        NSResponder *firstResponder = self.window.firstResponder;
        const BOOL isTextView = [firstResponder isKindOfClass:[NSTextView class]];
        result = !isTextView;
    } else if ([item action] == @selector(selectPaneUp:) ||
               [item action] == @selector(selectPaneDown:) ||
               [item action] == @selector(selectPaneLeft:) ||
               [item action] == @selector(selectPaneRight:)) {
        // Directional navigation is among tiled panes, and does nothing from a float.
        result = ([[[self currentTab] tiledSessions] count] > 1 &&
                  ![[self currentTab] sessionIsFloating:self.currentSession]);
    } else if ([item action] == @selector(closeCurrentSession:)) {
        NSWindowController* controller = [[NSApp keyWindow] windowController];
        if (controller) {
            // Any object whose window controller implements this selector is closed by
            // cmd-w: pseudoterminal (closes a pane), preferences, bookmarks
            // window. Notably, not expose, various modal windows, etc.
            result = [controller respondsToSelector:@selector(closeCurrentSession:)];
        } else {
            result = NO;
        }
    } else if ([item action] == @selector(restartSession:)) {
        return [[self currentSession] isRestartable];
    } else if ([item action] == @selector(duplicateSession:)) {
        return self.currentSession != nil && [self canDuplicateSession:self.currentSession];
    } else if ([item action] == @selector(cloneSessionInNewWindow:)) {
        // The Clone Session items are enabled even when the session can't be cloned: choosing one
        // asks for consent or says why. They're disabled only where the new session can't go.
        return self.currentSession != nil && !self.currentSession.isBrowserSession;
    } else if ([item action] == @selector(cloneSessionInNewTab:)) {
        return (self.currentSession != nil &&
                !self.currentSession.isBrowserSession &&
                !_layoutLocked);
    } else if ([item action] == @selector(cloneSessionSplitVertically:) ||
               [item action] == @selector(cloneSessionSplitHorizontally:)) {
        // Like Split Vertically and Split Horizontally, not from a floating pane.
        return (self.currentSession != nil &&
                !self.currentSession.isBrowserSession &&
                !_layoutLocked &&
                ![self.currentTab sessionIsFloating:self.currentSession]);
    } else if ([item action] == @selector(cloneSessionInFloatingPane:)) {
        return !self.currentSession.isBrowserSession && [self canCreateFloatingPane];
    } else if ([item action] == @selector(resetCharset:)) {
        result = ![[[self currentSession] screen] allCharacterSetPropertiesHaveDefaultValues];
    } else if ([item action] == @selector(openCommandHistory:)) {
        if (![[iTermShellHistoryController sharedInstance] commandHistoryHasEverBeenUsed]) {
            return YES;
        }
        id<VT100RemoteHostReading> host = [[self currentSession] currentHost] ?: [VT100RemoteHost localhost];
        return [[iTermShellHistoryController sharedInstance] haveCommandsForHost:host];
    } else if ([item action] == @selector(openDirectories:)) {
        if (![[iTermShellHistoryController sharedInstance] commandHistoryHasEverBeenUsed]) {
            return YES;
        }
        return [[iTermShellHistoryController sharedInstance] haveDirectoriesForHost:[[self currentSession] currentHost]];
    } else if ([item action] == @selector(movePaneDividerDown:)) {
        return [[self currentTab] canMoveCurrentSessionDividerBy:1
                                                    horizontally:NO];
    } else if ([item action] == @selector(movePaneDividerUp:)) {
        return [[self currentTab] canMoveCurrentSessionDividerBy:-1
                                                    horizontally:NO];
    } else if ([item action] == @selector(movePaneDividerRight:)) {
        return [[self currentTab] canMoveCurrentSessionDividerBy:1
                                                    horizontally:YES];
    } else if ([item action] == @selector(movePaneDividerLeft:)) {
        return [[self currentTab] canMoveCurrentSessionDividerBy:-1
                                                    horizontally:YES];
    } else if ([item action] == @selector(duplicateTab:)) {
        return ![[self currentTab] isTmuxTab];
    } else if ([item action] == @selector(saveTabAsWindowArrangement:)) {
        return YES;
    } else if ([item action] == @selector(zoomOnSelection:)) {
        return ![self inInstantReplay] && [[self currentSession] hasSelection];
    } else if ([item action] == @selector(jumpToSelection:)) {
        return self.currentSession.hasSelection;
    } else if ([item action] == @selector(findPrevious:) ||
               [item action] == @selector(findNext:) ||
               [item action] == @selector(findUrls:)) {
        result = ([self currentSession] != nil);
    } else if ([item action] == @selector(openSelection:)) {
        result = [[self currentSession] hasSelection];
    } else if ([item action] == @selector(zoomOut:)) {
        return self.currentSession.textViewIsZoomedIn || self.currentSession.textViewIsFiltered;
    } else if (item.action == @selector(captureNextMetalFrame:)) {
        const BOOL enabled = self.currentSession.canProduceMetalFramecap;
        if (!self.isMetalCaptureEnabled) {
            item.title = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.EnableGPUFrameCapture", nil, [NSBundle mainBundle], @"Enable GPU Frame Capture", @"Menu item title to enable GPU frame capture");
        } else {
            item.title = NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CaptureGPUFrame", nil, [NSBundle mainBundle], @"Capture GPU Frame", @"Menu item title to capture a GPU frame");
        }
        return enabled;
    } else if (item.action == @selector(exportRecording:)) {
        if (self.currentSession.isBrowserSession) {
            return NO;
        }
        return !self.currentSession.screen.dvr.empty;
    } else if (item.action == @selector(toggleSizeChangesAffectProfile:)) {
        item.state = [iTermPreferences boolForKey:kPreferenceKeySizeChangesAffectProfile] ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    } else if (item.action == @selector(performClose:)) {
        return YES;
    } else if (item.action == @selector(changeTabColorToMenuAction:)) {
        iTermTabColorMenuItem *colorMenuItem = [iTermTabColorMenuItem castFrom:item];
        colorMenuItem.colorsView.currentColor = self.currentSession.tabColor;
        return self.currentSession != nil;
    } else if (item.action == @selector(setWindowStyle:)) {
        iTermWindowType normalized = iTermWindowTypeNormalized(self.windowType);
        // For backward compatibility the main menu still makes a distinction between full-width/height
        // and non-full-width/height edge-attached windows. This tries to map between that legacy
        // concept and the present interpretation, which is more flexible.
        switch (normalized) {
            case WINDOW_TYPE_TOP_CELLS:
            case WINDOW_TYPE_TOP_PERCENTAGE:
                if (round(_percentage.width) == 100.0) {
                    normalized = WINDOW_TYPE_TOP_PERCENTAGE;
                } else {
                    normalized = WINDOW_TYPE_TOP_CELLS;
                }
                break;
            case WINDOW_TYPE_BOTTOM_CELLS:
            case WINDOW_TYPE_BOTTOM_PERCENTAGE:
                if (round(_percentage.width) == 100.0) {
                    normalized = WINDOW_TYPE_BOTTOM_PERCENTAGE;
                } else {
                    normalized = WINDOW_TYPE_BOTTOM_CELLS;
                }
                break;
            case WINDOW_TYPE_LEFT_CELLS:
            case WINDOW_TYPE_LEFT_PERCENTAGE:
                if (round(_percentage.height) == 100.0) {
                    normalized =WINDOW_TYPE_LEFT_PERCENTAGE;
                } else {
                    normalized = WINDOW_TYPE_LEFT_CELLS;
                }
                break;
            case WINDOW_TYPE_RIGHT_CELLS:
            case WINDOW_TYPE_RIGHT_PERCENTAGE:
                if (round(_percentage.height) == 100.0) {
                    normalized = WINDOW_TYPE_RIGHT_PERCENTAGE;
                } else {
                    normalized = WINDOW_TYPE_RIGHT_CELLS;
                }
                break;
            default:
                break;
        }
        item.state = (normalized == item.tag) ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    } else if (item.action == @selector(enableAllTriggers:)) {
        return [[self currentSession] anyTriggerCanBeEnabled];
    } else if (item.action == @selector(disableAllTriggers:)) {
        return [[self currentSession] anyTriggerCanBeDisabled];
    } else if (item.action == @selector(toggleTriggerEnabled:)) {
        return YES;
    } else if (item.action == @selector(clearScrollbackBuffer:)) {
        return self.currentSession.screen.numberOfScrollbackLines > 0;
    } else if (item.action == @selector(clearToLastMark:)) {
        return self.currentSession.screen.lastMark != nil;
    } else if (item.action == @selector(clearToStartOfSelection:)) {
        return self.currentSession.hasSelection;
    } else if (item.action == @selector(clearInstantReplay:)) {
        if (self.currentSession.isBrowserSession) {
            return self.currentSession.view.browserViewController.instantReplayAvailable;
        }
        return (![[self currentSession] liveSession] &&
                self.currentSession.screen.dvr.canClear);
    } else if (item.action == @selector(compose:)) {
        return self.currentSession != nil && !self.currentSession.shouldShowAutoComposer;
    } else if (item.action == @selector(reset:)) {
        return self.currentSession != nil && !self.currentSession.view.isBrowser;
    } else if (item.action == @selector(addNamedMark:)) {
        return self.currentSession != nil && [self.currentSession canAddNamedMark];
    } else if (item.action == @selector(annotateSelection:)) {
        return !self.currentSession.isBrowserSession && self.currentSession.hasSelection;
    } else if (item.action == @selector(clearBuffer:) ||
               item.action == @selector(clearScrollbackBuffer:) ||
               item.action == @selector(clearToStartOfSelection:) ||
               item.action == @selector(clearToLastMark:) ||
               item.action == @selector(toggleCursorGuide:) ||
               item.action == @selector(findCursor:) ||
               item.action == @selector(filter:) ||
               item.action == @selector(saveScrollPosition:) ||
               item.action == @selector(jumpToSavedScrollPosition:) ||
               item.action == @selector(addNoteAtCursor:) ||
               item.action == @selector(nextAnnotation:) ||
               item.action == @selector(previousAnnotation:) ||
               item.action == @selector(clearBuffer:)) {
        return !self.currentSession.isBrowserSession;
    } else if (item.action == @selector(moveTabToNewWindow:)) {
        return [_contentView.tabView numberOfTabViewItems] > 1;
    } else if (item.action == @selector(moveSelectedTabsToNewWindow:)) {
        return [self validateMoveSelectedTabsToNewWindowMenuItem:item];
    } else if (item.action == @selector(exitWorkgroup:)) {
        return self.currentSession.workgroupInstance != nil;
    }

    return result;
}

- (IBAction)mergeAllWindows:(id)sender {
    // Tabs arrive, which ends a search. End it first: each arriving tab is
    // selected before its group is resolved, and that needs to see the real
    // groups, not the ones the search shows.
    [self endTabBarSearchForArrivingTab];
    for (PseudoTerminal *term in [[[[iTermController sharedInstance] terminals] copy] autorelease]) {
        if (term == self) {
            continue;
        }

        while (term.tabs.count) {
            [MovePaneController moveTab:term.tabs.firstObject toWindow:self atIndex:self.tabs.count];
        }
    }
}

- (IBAction)toggleSizeChangesAffectProfile:(id)sender {
    [iTermAdjustFontSizeHelper toggleSizeChangesAffectProfile];
}
- (IBAction)biggerFont:(id)sender {
    [iTermAdjustFontSizeHelper biggerFont:self.currentSession];
}
- (IBAction)smallerFont:(id)sender {
    [iTermAdjustFontSizeHelper smallerFont:self.currentSession];
}
- (IBAction)returnToDefaultSize:(id)sender {
    [iTermAdjustFontSizeHelper returnToDefaultSize:self.currentSession
                                     resetRowsCols:[sender isAlternate]];
}

- (IBAction)toggleAutoCommandHistory:(id)sender {
    [iTermPreferences setBool:![iTermPreferences boolForKey:kPreferenceAutoCommandHistory]
                       forKey:kPreferenceAutoCommandHistory];
}

- (IBAction)toggleAutoComposer:(id)sender {
    [iTermPreferences setBool:![iTermPreferences boolForKey:kPreferenceAutoComposer]
                       forKey:kPreferenceAutoComposer];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermAutoComposerDidChangeNotification
                                                        object:nil];
}

// Turn on/off sending of input to all sessions. This causes a bunch of UI
// to update in addition to flipping the flag.
- (IBAction)enableSendInputToAllPanes:(id)sender {
    if (_broadcastInputHelper.broadcastMode == BROADCAST_TO_ALL_PANES) {
        [self setBroadcastMode:BROADCAST_OFF];
        return;
    }
    [self setBroadcastMode:BROADCAST_TO_ALL_PANES];

    // Post a notification to reload menus
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermWindowBecameKey"
                                                        object:self
                                                      userInfo:nil];
    [self setWindowTitle];
}

- (IBAction)toggleBroadcastSource:(id)sender {
    PTYSession *session = self.currentSession;
    NSString *sessionID = session.guid;

    // Start by removing every session in this domain from broadcast sources.
    NSSet<NSString *> *sources = _broadcastInputHelper.sources;
    const BOOL wasSender = [sources containsObject:sessionID];
    NSSet<NSString *> *domainMembers = [_broadcastInputHelper domainContainingSession:sessionID];
    sources = [sources it_setBySubtractingSet:domainMembers];

    if (!wasSender) {
        // Make this session the sender.
        sources = [sources setByAddingObject:self.currentSession.guid];
    }
    session.variablesScope.isBroadcastSource = !wasSender;

    _broadcastInputHelper.sources = sources;
}

- (IBAction)disableBroadcasting:(id)sender {
    [self setBroadcastMode:BROADCAST_OFF];

    // Post a notification to reload menus
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermWindowBecameKey"
                                                        object:self
                                                      userInfo:nil];
    [self setWindowTitle];
}

// Turn on/off sending of input to all sessions. This causes a bunch of UI
// to update in addition to flipping the flag.
- (IBAction)enableSendInputToAllTabs:(id)sender {
    if (_broadcastInputHelper.broadcastMode == BROADCAST_TO_ALL_TABS) {
        [self setBroadcastMode:BROADCAST_OFF];
        return;
    }
    [self setBroadcastMode:BROADCAST_TO_ALL_TABS];

    // Post a notification to reload menus
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermWindowBecameKey"
                                                        object:self
                                                      userInfo:nil];
    [self setWindowTitle];
}

// Push size changes to all sessions so they are all as large as possible while
// still fitting in the window.
- (void)fitTabsToWindow {
    PtyLog(@"fitTabsToWindow begins");
    for (int i = 0; i < [_contentView.tabView numberOfTabViewItems]; ++i) {
        [self fitTabToWindow:[[_contentView.tabView tabViewItemAtIndex:i] identifier]];
    }
    PtyLog(@"fitTabsToWindow returns");
}

- (void)fitNonTmuxTabsToWindow {
    RLog(@"fitNonTmuxTabsToWindow starting");
    for (PTYTab *tab in self.tabs) {
        if (tab.tmuxTab) {
            continue;
        }
        [self fitTabToWindow:tab];
    }
    RLog(@"fitNonTmuxTabsToWindow returning");
}

// Show a dialog confirming close. Returns YES if the window should be closed.
- (BOOL)showCloseWindow {
    const BOOL hasLockedSession = [self.allSessions anyWithBlock:^BOOL(PTYSession *session) {
        return session.locked;
    }];
    return ([self confirmCloseForSessions:[self allSessions]
                                  subject:hasLockedSession ? iTermCloseSubjectWindowLocked : iTermCloseSubjectWindow
                               closeTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseWindowTitle", nil, [NSBundle mainBundle], @"Close Window #%d?", @"Close-confirmation title for a window; %d is the window number"), number_+1]]);
}

- (PSMTabBarControl*)tabBarControl
{
    return _contentView.tabBarControl;
}

// Called when the "Close tab" contextual menu item is clicked.
- (void)closeTabContextualMenuAction:(id)sender {
    PTYTab *tabToClose = (PTYTab *)[(NSTabViewItem *)[sender representedObject] identifier];
    if ([self tabView:_contentView.tabView shouldCloseTabViewItem:tabToClose.tabViewItem]) {
        [self closeTab:tabToClose];
    }
}

// togglePinTab: is in PseudoTerminal.swift

- (IBAction)newTabToTheRight:(id)sender {
    PTYTab *tab = [PTYTab castFrom:[(NSTabViewItem *)[sender representedObject] identifier]];
    if (!tab) {
        return;
    }
    const NSUInteger index = [self.tabs indexOfObject:tab];
    if (index == NSNotFound) {
        return;
    }
    // A tab created directly to the right of a grouped tab joins that group:
    // "next to X" means "with X". nil groupID (ungrouped reference) just
    // creates a normal tab.
    [self newTabAtIndex:index + 1 joiningGroup:tab.tabGroupID];
}

// Create a new tab that joins `groupID` (from the tab group context menu),
// placed right after the group's last member so it extends the block.
- (void)newTabInGroup:(id)sender {
    NSString *groupID = [sender representedObject];
    NSArray<PTYTab *> *members = [self tabsInGroup:groupID];
    if (members.count == 0) {
        return;
    }
    const NSInteger lastIndex = [self indexOfTab:members.lastObject];
    if (lastIndex == NSNotFound) {
        return;
    }
    [self newTabAtIndex:lastIndex + 1 joiningGroup:groupID];
}

// Create a new tab at `index` and, once it exists, add it to `groupID`. The
// grouping runs in the creation completion on the exact new session, so there
// is no shared state to leak: the launcher hands back the session with its tab
// already inserted. A nil/empty groupID just creates the tab.
- (void)newTabAtIndex:(NSInteger)index joiningGroup:(NSString *)groupID {
    __weak __typeof(self) weakSelf = self;
    [[[iTermApplication sharedApplication] delegate]
        newTabAtIndex:@(index)
        didMakeSession:groupID.length == 0 ? nil : ^(PTYSession *session) {
            [weakSelf addTabForSession:session toGroupWithID:groupID];
        }];
}

// The group a plain "new tab" should inherit: the current tab's group, but
// only when the new tab will land immediately after it (so it extends the
// group's run). `index` is the resolved insertion index, or nil for the
// default position. Returns nil when there is nothing to inherit. Pure query;
// used by the app delegate to decide whether to pass a grouping completion.
- (NSString *)groupIDToInheritForNewTabAtIndex:(NSNumber *)index {
    PTYTab *current = self.currentTab;
    if (!current || current.tabGroupID.length == 0) {
        return nil;
    }
    const NSInteger currentIndex = [self indexOfTab:current];
    if (currentIndex == NSNotFound) {
        return nil;
    }
    const NSInteger effective = index ? index.integerValue : [self indexForNewTab];
    return (effective == currentIndex + 1) ? current.tabGroupID : nil;
}

// Add the just-created tab hosting `session` to `groupID`. The tab was inserted
// next to a member of the group, so it is already contiguous; reconcile copies
// the group's name/color/collapsed onto it and tabsDidReorder keeps the block
// valid. No-op if the group vanished or the session has no tab here.
- (void)addTabForSession:(PTYSession *)session toGroupWithID:(NSString *)groupID {
    if (groupID.length == 0 || !session) {
        return;
    }
    PTYTab *tab = [self tabForSession:session];
    if (!tab || [self tabsInGroup:groupID].count == 0) {
        return;
    }
    RLog(@"tabGroup: new tab %@ joins group %@", tab, groupID);
    tab.tabGroupID = groupID;
    [self finalizeTabGroupMembershipChangeForTab:tab];
}

- (NSUInteger)indexForNewTab {
    if ([iTermPreferences boolForKey:kPreferenceKeyNewTabsOpenAtEndOfTabBar] || ![self currentTab]) {
        return [_contentView.tabView numberOfTabViewItems];
    }
    return [self indexOfTab:[self currentTab]] + 1;
}

- (IBAction)duplicateTab:(id)sender {
    if (_layoutLocked) {
        RLog(@"Layout is locked, refusing to duplicate tab");
        return;
    }
    [self createDuplicateOfTab:(PTYTab *)[(NSTabViewItem *)[sender representedObject] identifier]];
}

- (IBAction)duplicateWindow:(id)sender {
    const BOOL lionFullScreen = self.lionFullScreen;
    __weak __typeof(self) weakSelf = self;
    [PseudoTerminal performWhenWindowCreationIsSafeForLionFullScreen:lionFullScreen
                                                               block:^{
        [weakSelf reallyDuplicateWindow];
    }];
}

- (void)reallyDuplicateWindow {
    [[iTermController sharedInstance] tryOpenArrangement:[self arrangementForDuplicateWindow]
                                                   named:nil
                                          asTabsInWindow:nil];
}

- (NSDictionary *)arrangementForDuplicateWindow {
    NSArray<PTYTab *> *tabs = [self tabsToEncodeExcludingTmux:NO];
    for (PTYTab *tab in tabs) {
        [tab settleUnconfirmedSSHHopsAskingUser];
    }
    // The copy is a different window, so it must not take this one's Lock Location. Locked to
    // this window's frame, it would open on top of it and snap back there when moved.
    return [self arrangementWithTabs:tabs
                   includingContents:NO
                representsThisWindow:NO];
}

- (void)createDuplicateOfTab:(PTYTab *)theTab {
    RLog(@"Duplicate tab %@", theTab);
    if (!theTab) {
        theTab = [self currentTab];
    }
    PseudoTerminal *destinationTerminal =
    [[iTermController sharedInstance] windowControllerForNewTabWithProfile:self.currentSession.profile
                                                                 candidate:self
                                                        respectTabbingMode:NO];
    PTYTab *duplicate = [self createDuplicateOfTab:theTab inTerminal:destinationTerminal];
    // A duplicated tab inherits the source tab's group membership from its
    // arrangement. When it lands in the same window it must become a proper,
    // contiguous member of that group -- not a stray same-id tab appended at the
    // end of the bar. Otherwise the group is left non-contiguous (an invalid
    // state) that renders as a phantom one-tab group and, sharing the id with the
    // original, gets torn down together with it by Close Group. Finalizing
    // reconciles the group definition onto the copy and repairs contiguity, the
    // same path New Tab in Group and drag-into-group use. (#13014)
    if (duplicate.tabGroupID.length > 0 && duplicate.realParentWindow == self) {
        [self finalizeTabGroupMembershipChangeForTab:duplicate];
    }
}

- (PTYTab *)createDuplicateOfTab:(PTYTab *)theTab inTerminal:(PseudoTerminal *)destinationTerminal {
    if (destinationTerminal == nil) {
        PTYTab *copyOfTab = [[theTab copy] autorelease];
        // The copy opens alone in a brand-new window, where the source's group
        // does not exist, so it must not carry a group id (which would leave a
        // phantom one-member group named after an unrelated window's group).
        copyOfTab.tabGroupID = nil;
        copyOfTab.tabGroupName = nil;
        copyOfTab.tabGroupColor = nil;
        copyOfTab.tabGroupCollapsed = NO;
        [copyOfTab clearTabGroupParent];
        [copyOfTab updatePaneTitles];
        [iTermSessionLauncher launchBookmark:self.currentSession.profile
                                  inTerminal:nil
                                       style:iTermOpenStyleTab
                                     withURL:nil
                            hotkeyWindowType:iTermHotkeyWindowTypeNone
                                     makeKey:YES
                                 canActivate:YES
                          respectTabbingMode:NO
                                       index:nil
                                     command:nil
                                 makeSession:^(Profile *profile, PseudoTerminal *term, void (^makeSessionCompletion)(PTYSession *)) {
            // Keep session size stable.
            for (PTYSession* aSession in [copyOfTab sessions]) {
                [aSession setIgnoreResizeNotifications:YES];
            }
            
            // This prevents the tab from getting resized to fit the window.
            [copyOfTab setReportIdealSizeAsCurrent:YES];
            
            // Add the tab to the empty window and resize the window.
            [term appendTab:copyOfTab];
            [term fitWindowToTabs];
            
            // Undo the prep work we've done.
            [copyOfTab setReportIdealSizeAsCurrent:NO];
            
            for (PTYSession* aSession in [copyOfTab sessions]) {
                [aSession setIgnoreResizeNotifications:NO];
            }
            makeSessionCompletion(copyOfTab.activeSession);
        }
                              didMakeSession:nil
                                  completion:nil];
        // The tab is created asynchronously in the block above; there is no
        // synchronous duplicate to return (and a new-window duplicate never joins
        // a group anyway).
        return nil;
    } else {
        NSMutableDictionary *options = [@{ PTYSessionArrangementOptionsForDuplication: @YES } mutableCopy];
        // Place the copy immediately to the right of the original tab (rather
        // than wherever the general new-tab placement setting would put it) when
        // the duplicate lands in the source's own window. Tmux tabs are always
        // appended by openTabWithArrangement:, so they are excluded. (#13039)
        if (destinationTerminal == self &&
            !theTab.isTmuxTab &&
            [iTermAdvancedSettingsModel duplicatedTabsOpenAdjacentToOriginal]) {
            const NSInteger sourceIndex = [self indexOfTab:theTab];
            if (sourceIndex != NSNotFound) {
                options[iTermOpenTabArrangementInsertionIndexKey] = @(sourceIndex + 1);
            }
        }
        return [destinationTerminal openTabWithArrangement:theTab.arrangementForDuplication
                                                     named:nil
                                           hasFlexibleView:theTab.isTmuxTab
                                                   viewMap:nil
                                                sessionMap:nil
                                        partialAttachments:nil
                                                   options:options];
    }
}

- (void)saveTabAsWindowArrangement:(id)sender {
    PTYTab *theTab = (PTYTab *)[(NSTabViewItem *)[sender representedObject] identifier];
    if (!theTab) {
        theTab = [self currentTab];
    }
    [theTab settleUnconfirmedSSHHopsAskingUser];
    NSDictionary *arrangement = [self arrangementWithTabs:@[ theTab ]
                                        includingContents:NO
                                     representsThisWindow:NO];
    [WindowArrangements nameForNewArrangement:^(NSString *name) {
        if (name) {
            [WindowArrangements setArrangement:@[ arrangement ] withName:name];
        }
    }];
}

- (void)closeOtherTabs:(id)sender {
    if ([self isSearchingTabBar]) {
        // It would close tabs the search hides. The menu item is disabled.
        return;
    }
    NSTabViewItem *aTabViewItem = [sender representedObject];
    PTYTab *tabToKeep = [aTabViewItem identifier];
    NSMutableArray<PTYTab *> *tabsToRemove = [[[self tabs] mutableCopy] autorelease];
    [tabsToRemove removeObject:tabToKeep];
    [self closeTabs:tabsToRemove
        confirmWith:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseOtherTabsPrompt", nil, [NSBundle mainBundle], @"Close all other tabs?", @"Confirmation prompt for closing every tab except the one that was clicked, or except the selected tabs when several are selected")
     skippingPinned:YES
      alwaysConfirm:NO
      beforeClosing:nil];
}

- (void)closeTabsToTheRight:(id)sender {
    if ([self isSearchingTabBar] || [self tabBarIsSorted]) {
        // It would close tabs the search hides, or in a sorted bar, tabs
        // that aren't below it. The menu item is disabled.
        return;
    }
    NSTabViewItem *aTabViewItem = [sender representedObject];
    PTYTab *tabToKeep = [aTabViewItem identifier];
    NSArray<PTYTab *> *tabs = [self tabs];
    const NSUInteger index = [tabs indexOfObject:tabToKeep];
    if (index == NSNotFound || index + 1 >= tabs.count) {
        return;
    }
    NSArray<PTYTab *> *tabsToRemove = [tabs subarrayWithRange:NSMakeRange(index + 1, tabs.count - index - 1)];
    NSString *question = [self tabBarIsVertical] ? NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseTabsBelowPrompt", nil, [NSBundle mainBundle], @"Close all tabs below this one?", @"Confirmation prompt for closing tabs below the one that was clicked, shown when the tab bar is vertical")
                                                 : NSLocalizedStringWithDefaultValue(@"PseudoTerminal.CloseTabsToTheRightPrompt", nil, [NSBundle mainBundle], @"Close all tabs to the right of this one?", @"Confirmation prompt for closing tabs to the right of the one that was clicked");
    [self closeTabs:tabsToRemove confirmWith:question skippingPinned:YES alwaysConfirm:NO beforeClosing:nil];
}

- (IBAction)exitWorkgroup:(id)sender {
    [iTermWorkgroupController.instance exitOn:self.currentSession];
}

// Move a tab to a new window due to a context menu selection.
- (void)moveTabToNewWindowContextualMenuAction:(id)sender {
    NSTabViewItem *aTabViewItem = [sender representedObject];
    PTYTab *aTab = [aTabViewItem identifier];
    [self it_moveTabToNewWindow:aTab];
}

- (PseudoTerminal *)it_moveTabToNewWindow:(PTYTab *)aTab {
    // A single tab moved to a new window becomes ungrouped, exactly like the
    // drag tear-off path: only a whole-group move preserves membership.
    // Without this, the menu/Python paths clone the group (same UUID live in
    // two windows, names and colors silently diverging).
    return [self it_moveTabToNewWindow:aTab ungroup:YES];
}

// `ungroup:NO` keeps the tab's group, for moves that take the whole group along:
// -tearOffTabGroup:members:atScreenPoint: and -moveTabsToNewWindow: move the
// FIRST tab this way so the rest of its group can follow it into the new window.
- (PseudoTerminal *)it_moveTabToNewWindow:(PTYTab *)aTab ungroup:(BOOL)ungroup {
    if (_layoutLocked) {
        RLog(@"Layout is locked, refusing to move tab to a new window");
        return nil;
    }
    if (aTab == nil) {
        return nil;
    }
    if (self.tabs.count < 2) {
        return nil;
    }
    ITAssertWithMessage([self.tabs containsObject:aTab], @"Called on wrong window");
    if (ungroup && aTab.tabGroupID != nil) {
        RLog(@"tabGroup: clearing group %@ from tab %@ moved to a new window",
             aTab.tabGroupID, RLogRedact([aTab.tabViewItem label], @"[title]"));
        aTab.tabGroupID = nil;
        [self reconcileTabGroupDefinitionForTab:aTab];
    }
    NSTabViewItem *aTabViewItem = aTab.tabViewItem;
    NSPoint point = [[self window] frame].origin;
    point.x += 10;
    point.y += 10;
    NSWindowController<iTermWindowController> *term = [self terminalDraggedFromAnotherWindowAtPoint:point];
    if (term == nil) {
        return nil;
    }

    // temporarily retain the tabViewItem
    [aTabViewItem retain];

    // remove from our window
    [_contentView.tabView removeTabViewItem:aTabViewItem];

    // add the session to the new terminal
    [term insertTab:aTab atIndex:0];
    PtyLog(@"moveTabToNewWindowContextMenuAction - call fitWindowToTabs");
    [term fitWindowToTabs];

    // release the tabViewItem
    [aTabViewItem release];

    return [PseudoTerminal castFrom:term];
}

// Change the tab color to the selected menu color
- (IBAction)changeTabColorToMenuAction:(id)sender {
    // If we got here because you right clicked on a tab, use the represented
    // object: that tab, or the selected tabs if it was one of several.
    id representedObject = [sender representedObject];
    NSArray<PTYTab *> *tabs;
    if ([representedObject isKindOfClass:[NSArray class]]) {
        tabs = [self tabsForTabViewItems:representedObject];
    } else {
        PTYTab *aTab = [(NSTabViewItem *)representedObject identifier];
        if (!aTab) {
            // Must have selected it from the view menu.
            [self endTabBarSearchIfCurrentTabIsHidden];
            aTab = [self currentTab];
        }
        tabs = aTab ? @[ aTab ] : @[];
    }

    ColorsMenuItemView *menuItem = (ColorsMenuItemView *)[sender view];
    NSColor *color = menuItem.color;
    for (PTYTab *aTab in tabs) {
        for (PTYSession *aSession in [aTab sessions]) {
            [aSession setTabColor:color];
        }
    }
    if (color) {
        [[iTermRecentTabColors shared] addColor:color];
    }
    [self updateTabColors];
}

- (IBAction)compose:(id)sender {
    [self.currentSession compose];
}

// Close this window.
- (IBAction)closeWindow:(id)sender {
    [[self window] performClose:sender];
}

- (void)reloadBookmarks
{
    for (PTYTab *tab in self.tabs) {
        [tab setDeferFontChanges:YES];
    }
    for (PTYSession* session in [self allSessions]) {
        Profile *oldBookmark = [session profile];
        NSString* oldName = [[[oldBookmark objectForKey:KEY_NAME] copy] autorelease];
        NSString* guid = [oldBookmark objectForKey:KEY_GUID];
        if ([session reloadProfile]) {
            [[self tabForSession:session] recheckBlur];
            NSDictionary *profile = [session profile];
            if (![[profile objectForKey:KEY_NAME] isEqualToString:oldName]) {
                [session profileNameDidChangeTo:profile[KEY_NAME]];
            }
            if ([session isDivorced] &&
                [iTermSettingsRouter.editSessionProfileGuid isEqualToString:guid] &&
                iTermSettingsRouter.editSessionIsLoaded) {
                [iTermSettingsRouter editSessionProfileDidChange];
            }
        }
        [session updateStatusBarStyle];
    }
    for (PTYTab *tab in self.tabs) {
        [tab setDeferFontChanges:NO];
        [tab updatePaneTitles];
    }
    if (self.isHotKeyWindow) {
        iTermProfileHotKey *profileHotKey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self];
        Profile *profile = profileHotKey.profile;
        if (profile) {
            int screenNumber = [iTermProfilePreferences intForKey:KEY_SCREEN inProfile:profile];
            _windowPositioner.screenNumberFromFirstProfile = screenNumber;
            [_locationLockController profileScreenPreferenceDidChange];
            screenNumber = [PseudoTerminal screenNumberForPreferredScreenNumber:screenNumber
                                                                     windowType:self.windowType
                                                                  defaultScreen:[[self window] screen]];
            [self anchorToScreenNumber:screenNumber];
            RLog(@"Change hotkey window's anchored screen to %@ (isAnchored=%@) for %@",
                 @([_windowPositioner getAnchoredScreenNumber]), @(_windowPositioner.isAnchoredToScreen), self);
        }
    }
    [self reloadTabContentConfiguration];
    [self updateTouchBarIfNeeded:NO];
    [(iTermToolSnippets *)[_contentView.toolbelts toolWithName:kSnippetsToolName] currentSessionDidChange];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermSnippetsTagsDidChange object:nil];
}

// Return the timestamp for a slider position in [0, 1] for the current session.
- (long long)timestampForFraction:(float)f
{
    DVR* dvr = [[self currentSession] dvr];
    long long range = [dvr lastTimeStamp] - [dvr firstTimeStamp];
    long long offset = range * f;
    return [dvr firstTimeStamp] + offset;
}

- (NSArray<PTYSession *> *)allSessions {
    NSMutableArray* result = [NSMutableArray arrayWithCapacity:[_contentView.tabView numberOfTabViewItems]];
    for (NSTabViewItem* item in [_contentView.tabView tabViewItems]) {
        PTYTab *tab = [item identifier];
        [result addObjectsFromArray:[tab sessions]];
    }
    return result;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wpartial-availability"
- (NSFontPanelModeMask)validModesForFontPanel:(NSFontPanel *)fontPanel
{
    return kValidModesForFontPanel;
}
#pragma clang diagnostic pop

- (BOOL)incrementBadge {
    return [[iTermDockBadgeController sharedInstance] incrementBellCount];
}

- (void)sessionHostDidChange:(PTYSession *)session to:(id<VT100RemoteHostReading>)host {
    if ([self currentSession] == session) {
        [self refreshTools];
    }
}

#pragma mark - iTermTabBarControlViewDelegate

- (BOOL)eligibleForFullScreenTabBarToFlash {
    return ([self anyFullScreen] &&
            !exitingLionFullscreen_ &&
            ![iTermPreferences boolForKey:kPreferenceKeyShowFullscreenTabBar] &&
            ![[[self currentSession] textview] isFindingCursor]);
}

- (BOOL)iTermTabBarShouldFlashAutomatically {
    return ([iTermPreferences boolForKey:kPreferenceKeyFlashTabBarInFullscreen] &&
            [self eligibleForFullScreenTabBarToFlash]);
}

- (void)iTermTabBarWillBeginFlash {
    [_contentView.tabBarControl setAlphaValue:0 animated:NO];
    _contentView.tabBarControl.hidden = NO;
    [self repositionWidgets];
    [self updateUseMetalInAllTabs];
}

- (void)iTermTabBarDidFinishFlash {
    [_contentView.tabBarControl setAlphaValue:1 animated:NO];
    _contentView.tabBarControl.hidden = YES;
    [self repositionWidgets];
    [self updateUseMetalInAllTabs];
}

- (BOOL)iTermTabBarWindowIsFullScreen {
    return self.anyFullScreen;
}

- (BOOL)iTermTabBarCanDragWindow {
    return iTermWindowTypeIsCompact(self.windowType);
}

// PSMTabBarControlDelegate
- (BOOL)tabViewShowsRichTabContent:(NSTabView *)tabView {
    return _tabContentConfiguration.enabled;
}

- (CGFloat)iTermTabBarMinimumRichContentTabHeightForStyle:(id<PSMTabStyle>)style {
    return [_tabContentConfiguration minimumTabHeightForStyle:style];
}

- (BOOL)iTermTabBarShouldHideBacking {
    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    if (preferredStyle != TAB_STYLE_MINIMAL) {
        return YES;
    }
    if ([iTermPreferences intForKey:kPreferenceKeyTabPosition] == PSMTab_TopTab &&
        self.anyFullScreen &&
        ![self tabBarShouldBeVisible] &&
        !_contentView.tabBarControlOnLoan) {
        // Code path taken big Big Sur workaround for issue #9199
        return YES;
    }
    return NO;
}

- (void)iTermTabBarDidUpdateProgressBars {
    [self updateSessionProgressBarVisibility];
}

- (PTYSession *)sessionForDirectoryRecycling {
    // Get active session's directory
    PTYSession* currentSession = [[[iTermController sharedInstance] currentTerminal] currentSession];
    if (currentSession.isTmuxClient) {
        return currentSession.tmuxGatewaySession;
    }
    return currentSession;
}

- (void)openSplitPaneWithURL:(NSURL *)url
                      target:(NSString *)target
                 baseProfile:(Profile *)base
             nearSessionGuid:(NSString *)sessionGuid
                    vertical:(BOOL)vertical {
    PTYSession *sessionToSplit = [[iTermController sharedInstance] sessionWithGUID:sessionGuid];
    if (!sessionToSplit) {
        return;
    }
    MutableProfile *profile = [[base mutableCopy] autorelease];
    profile[KEY_CUSTOM_COMMAND] = kProfilePreferenceCommandTypeBrowserValue;
    profile[KEY_INITIAL_URL] = url.absoluteString;

    [self asyncSplitVertically:vertical
                        before:NO
                       profile:profile
                 targetSession:sessionToSplit
                    completion:^(PTYSession *session, BOOL ok) {
        session.browserTarget = target;
    }
                         ready:nil];
}

- (void)openFloatingPaneWithURL:(NSURL *)url
                         target:(NSString *)target
                    baseProfile:(Profile *)base {
    PTYTab *tab = self.currentTab;
    if (!tab || ![self canInstallNativeFloatingPane]) {
        return;
    }
    MutableProfile *profile = [[base mutableCopy] autorelease];
    profile[KEY_CUSTOM_COMMAND] = kProfilePreferenceCommandTypeBrowserValue;
    profile[KEY_INITIAL_URL] = url.absoluteString;
    PTYSession *session = [self addFloatingPaneToTab:tab
                                             profile:profile
                                       parentSession:self.currentSession
                                              oldCWD:nil
                                          completion:nil];
    session.browserTarget = target;
}

- (iTermBrowserWebView *)openTabWithURL:(NSURL *)url
                            baseProfile:(Profile *)base
                        nearSessionGuid:(NSString *)sessionGuid
                          configuration:(WKWebViewConfiguration *)configuration {
    MutableProfile *profile = [[base mutableCopy] autorelease];
    profile[KEY_CUSTOM_COMMAND] = kProfilePreferenceCommandTypeBrowserValue;
    profile[KEY_INITIAL_URL] = url.absoluteString;

    NSNumber *tabIndex = nil;
    PTYTab *originTab = nil;
    for (NSInteger i = 0; i < self.tabs.count; i++) {
        if ([[self.tabs[i].sessions mapWithBlock:^id _Nullable(PTYSession *s) { return s.guid; }] containsObject:sessionGuid]) {
            tabIndex = @(i + 1);
            originTab = self.tabs[i];
            break;
        }
    }
    // A tab opened from a link in a grouped tab lands immediately after it, so it
    // joins that tab's group: same rule as "new tab to the right". Without this the
    // new tab would be an ungrouped tab sitting inside the group's run, which also
    // breaks the group's contiguity. Only when we found the origin tab; otherwise
    // the new tab goes to the end of the tab bar and has nothing to be adjacent to.
    NSString *groupIDToJoin = tabIndex ? originTab.tabGroupID : nil;
    PTYSession *(^makeSession)(Profile *, PseudoTerminal *) =
    ^PTYSession *(Profile *profile, PseudoTerminal *term) {
        profile = [profile dictionaryBySettingObject:kProfilePreferenceCommandTypeBrowserValue
                                              forKey:KEY_CUSTOM_COMMAND];
        profile = [profile dictionaryBySettingObject:url.absoluteString
                                              forKey:KEY_INITIAL_URL];

        PTYSession *aSession = [[term.sessionFactory newSessionWithProfile:profile
                                                                    parent:nil] autorelease];
        [term addSession:aSession inTabAtIndex:tabIndex];
        iTermSessionAttachOrLaunchRequest *launchRequest =
        [iTermSessionAttachOrLaunchRequest launchRequestWithSession:aSession
                                                          canPrompt:YES
                                                         objectType:iTermWindowObject
                                                hasServerConnection:NO
                                                   serverConnection:(iTermGeneralServerConnection){}
                                                          urlString:nil
                                                       allowURLSubs:NO
                                                        environment:nil
                                                        customShell:nil
                                                             oldCWD:nil
                                                     forceUseOldCWD:NO
                                                            command:nil
                                                             isUTF8:nil
                                                      substitutions:nil
                                                   windowController:term
                                                              ready:nil
                                                         completion:^(PTYSession *session, BOOL ok) {
            if (!ok) {
                return;
            }
        }];
        launchRequest.webViewConfiguration = configuration;
        [term.sessionFactory attachOrLaunchWithRequest:launchRequest];
        [term customizeCollectionBehaviorForProfile:profile];
        return aSession;
    };
    PTYSession *theSession = [iTermSessionLauncher synchronouslyLaunchProfile:profile
                                                                   inTerminal:self
                                                                      withURL:nil
                                                             hotkeyWindowType:iTermHotkeyWindowTypeNone
                                                                      makeKey:YES
                                                                  canActivate:YES
                                                           respectTabbingMode:NO
                                                                        index:nil
                                                                      command:url.absoluteString
                                                                  makeSession:makeSession];
    [self addTabForSession:theSession toGroupWithID:groupIDToJoin];

    return theSession.view.browserViewController.webView;
}

- (void)asyncCreateTabWithProfile:(Profile *)profile
                      withCommand:(NSString *)command
                      environment:(NSDictionary *)environment
                         tabIndex:(NSNumber *)tabIndex
                   didMakeSession:(void (^)(PTYSession *session))didMakeSession
                       completion:(void (^)(PTYSession *, BOOL ok))completion {
    [self asyncCreateTabWithProfile:profile
                        withCommand:command
                        environment:environment
                          directory:nil
                           tabIndex:tabIndex
                     didMakeSession:didMakeSession
                         completion:completion];
}

- (void)asyncCreateTabWithProfile:(Profile *)profile
                      withCommand:(NSString *)command
                      environment:(NSDictionary *)environment
                        directory:(NSString *)directory
                         tabIndex:(NSNumber *)tabIndex
                   didMakeSession:(void (^)(PTYSession *session))didMakeSession
                       completion:(void (^)(PTYSession *, BOOL ok))completion {
    PTYSession *currentSession = [self sessionForDirectoryRecycling];
    if (directory || !currentSession) {
        // Either the directory is known or there is no session to take it from.
        PTYSession *newSession = [self createTabWithProfile:profile
                                                withCommand:command
                                                environment:environment
                                                   tabIndex:tabIndex
                                          previousDirectory:directory
                                             forceDirectory:directory != nil
                                                     parent:currentSession
                                                 completion:completion];
        if (didMakeSession) {
            didMakeSession(newSession);
        }
        return;
    }

    __weak __typeof(self) weakSelf = self;
    [currentSession asyncInitialDirectoryForNewSessionBasedOnCurrentDirectoryWithSSHIdentity:profile.sshIdentity
                                                                                   completion:^(NSString *pwd) {
        RLog(@"Got local pwd so I can create a tab: %@", RLogRedact(pwd, @"[path]"));
        PseudoTerminal *strongSelf = [[weakSelf retain] autorelease];
        if (!strongSelf) {
            return;
        }
        PTYSession *newSession = [strongSelf createTabWithProfile:profile
                                                      withCommand:command
                                                      environment:environment
                                                         tabIndex:tabIndex
                                                previousDirectory:pwd
                                                           parent:currentSession
                                                       completion:completion];
        if (didMakeSession) {
            didMakeSession(newSession);
        }
    }];
}

- (PTYSession *)createTabWithProfile:(Profile *)profile
                         withCommand:(NSString *)command
                         environment:(NSDictionary *)environment
                            tabIndex:(NSNumber *)tabIndex
                   previousDirectory:(NSString *)previousDirectory
                              parent:(PTYSession *)parent
                          completion:(void (^)(PTYSession *, BOOL ok))completion {
    return [self createTabWithProfile:profile
                          withCommand:command
                          environment:environment
                             tabIndex:tabIndex
                    previousDirectory:previousDirectory
                       forceDirectory:NO
                               parent:parent
                           completion:completion];
}

// With forceDirectory, the session starts in previousDirectory whatever its profile's directory
// setting, this once: the profile itself is not changed.
- (PTYSession *)createTabWithProfile:(Profile *)profile
                         withCommand:(NSString *)command
                         environment:(NSDictionary *)environment
                            tabIndex:(NSNumber *)tabIndex
                   previousDirectory:(NSString *)previousDirectory
                      forceDirectory:(BOOL)forceDirectory
                              parent:(PTYSession *)parent
                          completion:(void (^)(PTYSession *, BOOL ok))completion {
    iTermObjectType objectType;
    if ([_contentView.tabView numberOfTabViewItems] == 0) {
        objectType = iTermWindowObject;
    } else {
        objectType = iTermTabObject;
    }
    // When the layout is locked, refuse to add a tab to a window that already
    // has one (a frozen layout can't grow). The first tab of a brand-new window
    // (objectType == iTermWindowObject) is still allowed.
    if (_layoutLocked && objectType == iTermTabObject) {
        RLog(@"Layout is locked, refusing to add a tab");
        if (completion) {
            completion(nil, NO);
        }
        return nil;
    }
    if (command) {
        profile = [[profile
                    dictionaryBySettingObject:kProfilePreferenceCommandTypeCustomValue forKey:KEY_CUSTOM_COMMAND]
                   dictionaryBySettingObject:command forKey:KEY_COMMAND_LINE];

    }

    // Initialize a new session
    PTYSession *aSession = [[self.sessionFactory newSessionWithProfile:profile
                                                                parent:parent] autorelease];

    // Add this session to our term and make it current
    [self addSession:aSession inTabAtIndex:tabIndex];

    iTermSessionAttachOrLaunchRequest *launchRequest =
    [iTermSessionAttachOrLaunchRequest launchRequestWithSession:aSession
                                                      canPrompt:YES
                                                     objectType:objectType
                                               hasServerConnection:NO
                                                  serverConnection:(iTermGeneralServerConnection){}
                                                      urlString:nil
                                                   allowURLSubs:NO
                                                    environment:environment
                                                    customShell:[ITAddressBookMgr customShellForProfile:profile]
                                                         oldCWD:previousDirectory
                                                 forceUseOldCWD:forceDirectory
                                                        command:nil
                                                         isUTF8:nil
                                                  substitutions:nil
                                               windowController:self
                                                          ready:nil
                                                     completion:^(PTYSession * _Nullable newSession, BOOL ok) {
        if (completion) {
            completion(newSession, ok);
        }
    }];
    [self.sessionFactory attachOrLaunchWithRequest:launchRequest];

    // On Lion, a window that can join all spaces can't go fullscreen.
    if ([self numberOfTabs] == 1) {
        [self customizeCollectionBehaviorForProfile:profile];
    }

    return aSession;
}

- (void)customizeCollectionBehaviorForProfile:(Profile *)profile {
    _spaceSetting = [profile[KEY_SPACE] intValue];
    switch (_spaceSetting) {
        case iTermProfileJoinsAllSpaces:
            self.window.collectionBehavior = [self desiredWindowCollectionBehavior];
        case iTermProfileOpenInCurrentSpace:
        default:
            break;
    }
}

- (void)restoreState:(PseudoTerminalState *)state {
    [self restoreArrangement:state.arrangement];
}

- (void)asyncRestoreState:(PseudoTerminalState *)state
                  timeout:(void (^)(NSArray *))timeout
               completion:(void (^)(void))completion {
    [self asyncRestoreArrangement:state.arrangement
                          timeout:timeout
             largeContentProvider:state.largeContentProvider
                       completion:completion];
}

- (void)restoreArrangement:(NSDictionary *)arrangement {
    _sessionRestorationCount++;
    [self loadArrangement:arrangement
                    named:nil
                 sessions:nil
       partialAttachments:nil
     largeContentProvider:nil];
    self.restorableStateDecodePending = NO;
    [self decrementSessionRestorationCount];
}

- (void)asyncRestoreArrangement:(NSDictionary *)arrangement
                        timeout:(void (^)(NSArray *))timeout
           largeContentProvider:(id<iTermLargeContentProvider>)largeContentProvider
                     completion:(void (^)(void))completion {
    RLog(@"asyncRestoreArrangement: begin");
    _sessionRestorationCount++;
    [self openPartialAttachmentsForArrangement:arrangement
                                       timeout:timeout
                                    completion:^(NSDictionary *partialAttachments) {
        DLog(@"asyncRestoreArrangement: ready:\n%@", partialAttachments);
        [self loadArrangement:arrangement
                        named:nil
                     sessions:nil
           partialAttachments:partialAttachments
         largeContentProvider:largeContentProvider];
        self.restorableStateDecodePending = NO;
        // No more tabs will be restored, and in doing so deminiaturize the window.
        _suppressMakeCurrentTerminal &= ~iTermSuppressMakeCurrentTerminalMiniaturized;
        [self decrementSessionRestorationCount];
        completion();
    }];
}

// The timeout block is called when we get a response after having timed out and called completion.
// It can be called more than once: for each child we discover after the deadline.
- (void)openPartialAttachmentsForArrangement:(NSDictionary *)arrangement
                                     timeout:(void (^)(NSArray *))timeout
                                  completion:(void (^)(NSDictionary *))completion {
    RLog(@"PseudoTerminal.openPartialAttachmentsForArrangement: begin");
    __block BOOL haveNotified = NO;
    NSMutableDictionary *result = [[NSMutableDictionary alloc] init];
    dispatch_group_t group = dispatch_group_create();
    // Gives up only when no session in any window has heard back from its server for the whole
    // interval. Windows restore at the same time and usually share a server, so one window's
    // sessions may wait behind another's; a restore that is slow but still making progress is
    // not cut short.
    iTermProgressTimeout *progressTimeout =
        [[[iTermProgressTimeout alloc] initWithInterval:[iTermAdvancedSettingsModel timeoutForDaemonAttachment]
                                   progressNotification:iTermSessionDidReattachToServerNotification
                                                handler:^{
        RLog(@"PseudoTerminal.openPartialAttachmentsForArrangement: timeout");
        haveNotified = YES;
        completion([result autorelease]);
    }] autorelease];
    for (NSDictionary *tabArrangement in arrangement[TERMINAL_ARRANGEMENT_TABS]) {
        dispatch_group_enter(group);
        RLog(@"PseudoTerminal.openPartialAttachmentsForArrangement: request for tab");
        [PTYTab openPartialAttachmentsForArrangement:tabArrangement
                                          completion:^(NSDictionary *tabResult) {
            // Results may arrive on a session's job manager queue. The state below belongs to
            // the main queue.
            dispatch_async(dispatch_get_main_queue(), ^{
                RLog(@"PseudoTerminal.openPartialAttachmentsForArrangement: got result for tab");
                if (haveNotified) {
                    // Timed out.
                    timeout([tabResult allValues]);
                } else {
                    [result it_mergeFrom:tabResult];
                }
                dispatch_group_leave(group);
            });
        }];
    }

    [progressTimeout start];
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        RLog(@"PseudoTerminal.openPartialAttachmentsForArrangement: got results for all tabs");
        dispatch_release(group);
        if (haveNotified) {
            // result was freed by the timeout handler.
            return;
        }
        haveNotified = YES;
        [progressTimeout cancel];
        completion([result autorelease]);
    });
}

- (void)window:(NSWindow *)window didDecodeRestorableState:(NSCoder *)state {
    NSDictionary *arrangement = [state decodeObjectForKey:kTerminalWindowStateRestorationWindowArrangementKey];
    if ([iTermAdvancedSettingsModel logRestorableStateSize]) {
        NSString *log = [arrangement sizeInfo];
        [log writeToFile:[NSString stringWithFormat:@"/tmp/statesize.window-%p.txt", self] atomically:NO encoding:NSUTF8StringEncoding error:nil];
    }
    [self restoreArrangement:arrangement];
}

- (void)setRestorableStateDecodePending:(BOOL)restorableStateDecodePending {
    RLog(@"%@ -> %@", @(restorableStateDecodePending), @(restorableStateDecodePending));
    DLog(@"%@", [NSThread callStackSymbols]);
    if (_restorableStateDecodePending != restorableStateDecodePending) {
        _restorableStateDecodePending = restorableStateDecodePending;
        if (!restorableStateDecodePending) {
            [[NSNotificationCenter defaultCenter] postNotificationName:iTermDidDecodeWindowRestorableStateNotification object:self];
        }
    }
}

- (BOOL)allTabsAreTmuxTabs
{
    for (PTYTab *aTab in [self tabs]) {
        if (![aTab isTmuxTab]) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)windowRestorationEnabled {
    if (self.isHotKeyWindow) {
        // Hotkey windows are restored unconditionally. See -application:didDecodeRestorableState:.
        // That's not necessarily a good idea, but I don't want to half-break it.
        return YES;
    }
    if ([iTermPreferences boolForKey:kPreferenceKeyOpenArrangementAtStartup] ||
        [iTermPreferences boolForKey:kPreferenceKeyOpenNoWindowsAtStartup]) {
        return NO;
    }
    return YES;
}

- (BOOL)shouldSaveRestorableStateLegacy:(BOOL)legacy {
    if (doNotSetRestorableState_) {
        // The window has been destroyed beyond recognition at this point and
        // there is nothing to save.
        return NO;
    }
    if (![self windowRestorationEnabled]) {
        [[self ptyWindow] setRestoreState:nil];
        return NO;
    }
    // Don't save and restore the hotkey window. The OS only restores windows that are in the window
    // order, and hotkey windows may be ordered in or out, depending on whether they were in use. So
    // they get a special path for restoration where the arrangement is saved in user defaults.
    if (legacy && [self isHotKeyWindow]) {
        return NO;
    }

    // Don't restore tmux windows since their canonical state is on the server.
    if ([self allTabsAreTmuxTabs]) {
        [[self ptyWindow] setRestoreState:nil];
        return NO;
    }

    return YES;
}

- (void)window:(NSWindow *)window willEncodeRestorableState:(NSCoder *)state {
    if ([iTermAdvancedSettingsModel storeStateInSqlite]) {
        [state encodeObject:self.terminalGuid forKey:iTermWindowStateKeyGUID];
        return;
    }
    if (![self shouldSaveRestorableStateLegacy:YES]) {
        [[self ptyWindow] setRestoreState:nil];
        if ([self isHotKeyWindow]) {
            [[[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:self] saveHotKeyWindowState];
        }
        return;
    }

    if (_wellFormed) {
        [lastArrangement_ release];
        NSTimeInterval start = [NSDate timeIntervalSinceReferenceDate];
        BOOL includeContents = [iTermAdvancedSettingsModel restoreWindowContents];
        RLog(@"Encoding restorable state for %@", self);
        lastArrangement_ = [[self arrangementExcludingTmuxTabs:YES
                                             includingContents:includeContents] retain];
        NSTimeInterval end = [NSDate timeIntervalSinceReferenceDate];
        RLog(@"Time to encode state for window %@: %@", self, @(end - start));
    }
    // For whatever reason, setting the value in the coder here doesn't work but
    // doing it in PTYWindow immediately after this method's caller returns does
    // work.
    [[self ptyWindow] setRestoreState:lastArrangement_];
}

- (NSApplicationPresentationOptions)window:(NSWindow *)window
      willUseFullScreenPresentationOptions:(NSApplicationPresentationOptions)proposedOptions {
    return proposedOptions;
}

- (void)addSessionInNewTab:(PTYSession *)session {
    [self addSession:session inTabAtIndex:nil];
}

- (void)addSession:(PTYSession *)session inTabAtIndex:(NSNumber *)tabIndex {
    if (![iTermSessionLauncher profileIsWellFormed:session.profile]) {
        return;
    }
    PtyLog(@"PseudoTerminal: -addSessionInNewTab: %p", session);
    // Increment tabViewItemsBeingAdded so that the maximum content size will
    // be calculated with the tab bar if it's about to open.
    ++tabViewItemsBeingAdded;
    [self setupSession:session withSize:nil];
    tabViewItemsBeingAdded--;
    if ([session screen]) {  // screen initialized ok
        PTYTab *tab = nil;
        tab = [self insertSession:session atIndex:tabIndex ? tabIndex.unsignedIntegerValue : [self indexForNewTab]];
        if (!tab.tmuxTab &&
            [iTermProfilePreferences boolForKey:KEY_USE_CUSTOM_TAB_TITLE inProfile:session.profile]) {
            RLog(@"%@: applying profile custom tab title to new tab", tab);
            [tab setTitleOverride:[iTermProfilePreferences stringForKey:KEY_CUSTOM_TAB_TITLE
                                                               inProfile:session.profile]];
        }
    }
    [[self currentTab] numberOfSessionsDidChange];
}

- (void)sessionDidTerminate:(PTYSession *)session {
    if (pbHistoryView.delegate == session) {
        pbHistoryView.delegate = nil;
    }
    if (autocompleteView.delegate == session) {
        autocompleteView.delegate = nil;
    }
    if (commandHistoryPopup.delegate == session) {
        commandHistoryPopup.delegate = nil;
    }
    if (_directoriesPopupWindowController.delegate == session) {
        _directoriesPopupWindowController.delegate = nil;
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:kCurrentSessionDidChange object:nil];
    if (iTermSettingsRouter.editSessionIsLoaded) {
        if ([iTermAdvancedSettingsModel pinEditSession] &&
            ![NSObject object:session.profile[KEY_GUID] isEqualToObject:iTermSettingsRouter.editSessionProfileGuid]) {
            // Some other session closed while pinned
            return;
        }
        if (self.currentSession) {
            [self editSession:self.currentSession makeKey:NO];
        } else {
            [iTermSettingsRouter closeEditSession];
        }
    }
}

- (IBAction)openSelection:(id)sender {
    [[self currentSession] openSelection];
}

- (void)moveToPreferredScreen {
    if (_windowPositioner.screenNumberFromFirstProfile == -2) {
        // Return screen with cursor
        NSPoint cursor = [NSEvent mouseLocation];
        [[NSScreen screens] enumerateObjectsUsingBlock:^(NSScreen * _Nonnull screen, NSUInteger i, BOOL * _Nonnull stop) {
            if (NSPointInRect(cursor, screen.frame)) {
                [_windowPositioner setAnchoredScreenNumber:i];
                RLog(@"Move window to screen %d %@", (int)i, NSStringFromRect(screen.frame));
                *stop = YES;
            }
        }];
    }
}

- (IBAction)toggleTmuxPausePane:(id)sender {
    [self.currentSession toggleTmuxPausePane];
}

#pragma mark - Find

// findNext and findPrevious are reversed here because in the search UI next
// goes backwards and previous goes forwards.
// Internally, next=forward and prev=backwards.
- (IBAction)findPrevious:(id)sender {
    if ([iTermAdvancedSettingsModel swapFindNextPrevious]) {
        [[self currentSession] searchNext];
    } else {
        [[self currentSession] searchPrevious];
    }
}

- (IBAction)findNext:(id)sender {
    if ([iTermAdvancedSettingsModel swapFindNextPrevious]) {
        [[self currentSession] searchPrevious];
    } else {
        [[self currentSession] searchNext];
    }
}
- (IBAction)jumpToSelection:(id)sender {
    PTYSession *session = self.currentSession;
    if (session.isBrowserSession) {
        [session.view.browserViewController jumpToSelection];
        return;
    }
    PTYTextView *textView = [session textview];
    if (textView) {
        RLog(@"jump to selection");
        [textView scrollToSelection];
    } else {
        RLog(@"Beep: no text view to jump in");
        NSBeep();
    }
}

#pragma mark - iTermPasswordManagerDelegate

- (BOOL)iTermPasswordManagerCanEnterPassword {
    PTYSession *session = [self currentSession];
    return session && ![session exited];
}

- (BOOL)iTermPasswordManagerCanBroadcast {
    return self.broadcastSessions.count > 1;
}

- (void)iTermPasswordManagerWillClose {
    [self.currentSession incrementDisableFocusReporting:1];
}

- (void)iTermPasswordManagerDidClose {
    [self.currentSession incrementDisableFocusReporting:-1];
}

- (void)broadcastPassword:(NSString *)password {
    [iTermBroadcastPasswordHelper tryToSendPassword:password
                                         toSessions:self.broadcastSessions
                                         completion:
     ^NSArray<PTYSession *> * _Nonnull(NSArray<PTYSession *> * _Nonnull okSessions,
                                       NSArray<PTYSession *> * _Nonnull problemSessions) {
         if (problemSessions.count == 0) {
             return okSessions;
         }
         NSArray<NSString *> *names = [problemSessions mapWithBlock:^id(PTYSession *session) {
             return session.nameController.presentationSessionTitle;
         }];
         NSString *message;
         if (names.count < 2) {
             message = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.SessionNotAtPasswordPrompt", nil, [NSBundle mainBundle], @"The session named “%@” does not appear to be at a password prompt.", @"Warning message; %@ is the session name"), names.firstObject];
         } else {
             message = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.SessionsNotAtPasswordPrompt", nil, [NSBundle mainBundle], @"The following sessions to which input is broadcast do not appear to be at a password prompt: %@", @"Warning message; %@ is a list of session names"), [names componentsJoinedWithOxfordComma]];
         }
         NSArray *actions;
         if (okSessions.count > 0) {
             actions = @[ iTermLocalizedCancel(), NSLocalizedStringWithDefaultValue(@"PseudoTerminal.EnterPasswordInSessions", nil, [NSBundle mainBundle], @"Enter Password in Sessions at Prompt", @"Button that enters the password only in sessions currently at a password prompt") ];
         } else {
             actions = @[ iTermLocalizedOK() ];
         }
         iTermWarningSelection selection = [iTermWarning showWarningWithTitle:message
                                                                      actions:actions
                                                                    accessory:nil
                                                                   identifier:nil
                                                                  silenceable:kiTermWarningTypePersistent
                                                                      heading:NSLocalizedStringWithDefaultValue(@"PseudoTerminal.NotAllAtPasswordPrompt", nil, [NSBundle mainBundle], @"Not all sessions at password prompt", @"Warning heading shown when some broadcast sessions are not at a password prompt")
                                                                       window:self.window];
         switch (selection) {
             case kiTermWarningSelection0:
                 return @[];
             case kiTermWarningSelection1:
                 return okSessions;
             default:
                 break;  // shouldn't happen
         }
         return @[];
     }];
}

- (void)iTermPasswordManagerEnterPassword:(NSString *)password broadcast:(BOOL)broadcast {
    if (broadcast) {
        [self broadcastPassword:password];
    } else {
        [[self currentSession] enterPassword:password];
    }
}

- (BOOL)iTermPasswordManagerCanEnterUserName {
    return YES;
}

- (void)iTermPasswordManagerEnterUserName:(NSString *)username broadcast:(BOOL)broadcast {
    if (broadcast) {
        for (PTYSession *session in self.broadcastSessions) {
            [session enterUsername:username];
        }
    } else {
        [[self currentSession] enterUsername:username];
    }
}


#pragma mark - PTYTabDelegate

- (void)tab:(PTYTab *)tab didChangeProcessingStatus:(BOOL)isProcessing {
    [_contentView.tabBarControl setIsProcessing:isProcessing forTabWithIdentifier:tab];
}

#pragma mark - Rich tab content

// The values a tab content configuration is made from, and the GUID of the
// profile to follow. That's under its own key, not KEY_GUID, because a
// restored window's KEY_GUID decides where the window positioner puts it.
+ (NSDictionary *)tabContentProfileFromProfile:(Profile *)profile {
    NSMutableDictionary *result = [[[profile dictionaryKeepingOnlyKeys:iTermTabContentConfiguration.profileKeys] mutableCopy] autorelease];
    NSString *guid = profile[iTermTabContentFollowedProfileGUIDKey] ?: [self followableGUIDOfProfile:profile];
    if (guid) {
        result[iTermTabContentFollowedProfileGUIDKey] = guid;
    }
    return result;
}

// A profile that's a modified copy of a shared one, such as a divorced
// session's, follows the shared one.
+ (NSString *)followableGUIDOfProfile:(Profile *)profile {
    NSString *guid = profile[KEY_GUID];
    if (guid && [[ProfileModel sharedInstance] bookmarkWithGuid:guid]) {
        return guid;
    }
    NSString *originalGUID = profile[KEY_ORIGINAL_GUID];
    if (originalGUID && [[ProfileModel sharedInstance] bookmarkWithGuid:originalGUID]) {
        return originalGUID;
    }
    return guid;
}

- (NSString *)richTabContentProfileGUID {
    return _tabContentProfile[iTermTabContentFollowedProfileGUIDKey];
}

- (iTermTabContentConfiguration *)tabContentConfiguration {
    // Never nil, since Swift callers can't take nil.
    return _tabContentConfiguration ?: iTermTabContentConfiguration.disabled;
}

// Takes the followed profile's current values, if it still exists, and makes
// the configuration from them. Returns whether the configuration changed.
- (BOOL)loadTabContentConfiguration {
    NSString *guid = _tabContentProfile[iTermTabContentFollowedProfileGUIDKey];
    Profile *live = guid ? [[ProfileModel sharedInstance] bookmarkWithGuid:guid] : nil;
    if (live) {
        NSDictionary *updated = [PseudoTerminal tabContentProfileFromProfile:live];
        if (![updated isEqual:_tabContentProfile]) {
            [_tabContentProfile release];
            _tabContentProfile = [updated retain];
        }
    }
    iTermTabContentConfiguration *configuration =
        [[[iTermTabContentConfiguration alloc] initWithProfile:_tabContentProfile] autorelease];
    if ([configuration isEqual:_tabContentConfiguration]) {
        return NO;
    }
    DLog(@"Tab content configuration for %@ is now %@", self, configuration);
    [_tabContentConfiguration release];
    _tabContentConfiguration = [configuration retain];
    [_tabGroupSizingLines release];
    _tabGroupSizingLines = nil;
    _tabGroupSizingLinesValid = NO;
    return YES;
}

// A window made without a profile (for a revived or undone session), or
// restored from an arrangement saved before rich tab content was a window
// setting, doesn't know which profile to follow. It follows its first
// session's.
- (void)adoptTabContentProfileFromFirstSessionIfNeeded {
    if (_tabContentProfile[iTermTabContentFollowedProfileGUIDKey]) {
        return;
    }
    Profile *sessionProfile = self.tabs.firstObject.activeSession.originalProfile;
    // Its values too, in case that profile no longer exists.
    NSDictionary *adopted = [PseudoTerminal tabContentProfileFromProfile:sessionProfile ?: @{}];
    if (!adopted[iTermTabContentFollowedProfileGUIDKey]) {
        return;
    }
    DLog(@"%@ follows its first session's profile %@ for rich tab content",
         self, adopted[iTermTabContentFollowedProfileGUIDKey]);
    [_tabContentProfile release];
    _tabContentProfile = [adopted copy];
    [self reloadTabContentConfiguration];
}

- (void)reloadTabContentConfiguration {
    if (![self loadTabContentConfiguration]) {
        return;
    }
    for (PTYSession *session in [self allSessions]) {
        [session updateTabContent];
    }
    // The tab bar's height depends on the rich content layout.
    [self refreshTerminal:nil];
}

- (void)statusPrioritiesDidChange:(NSNotification *)notification {
    [_contentView.tabBarControl setNeedsDisplay:YES];
    // The Status order's sort and headings come from the list. Held
    // priorities are stale even if the bar isn't sorted right now.
    [_tabBarOrder statusPrioritiesDidChange];
}

- (void)tab:(PTYTab *)tab didChangeIcon:(NSImage *)icon {
    [_contentView.tabBarControl setIcon:icon forTabWithIdentifier:tab];
    if (tab.tabGroupID.length > 0 && tab.tabGroupCollapsed) {
        // The tab's own cell isn't drawn while its group is collapsed. Its icon
        // shows on the group's chip instead (-tabGroupAttentionImageWithIdentifier:),
        // so redraw the chip.
        [_contentView.tabBarControl tabGroupAttentionDidChangeForIdentifier:tab.tabGroupID];
    }
}

- (void)tab:(PTYTab *)tab didChangeObjectCount:(NSInteger)objectCount {
    [_contentView.tabBarControl setObjectCount:objectCount forTabWithIdentifier:tab];
}

- (void)tabInvalidateProxyIcon:(PTYTab *)tab {
    if (tab == self.currentTab) {
        [self updateProxyIcon];
    }
}

- (void)tabDidChangeRichContent:(PTYTab *)tab {
    [self tabBarSearchTextDidChange];
    if ([iTermAdvancedSettingsModel useUnevenTabs]) {
        // Tabs, and collapsed groups' chips, are sized to their content,
        // which just changed.
        [(id<PSMTabBarControlProtocol>)_contentView.tabBarControl update:NO];
        return;
    }
    [_contentView.tabBarControl richContentDidChangeForTabWithIdentifier:tab];
    if (tab.tabGroupID.length > 0 && tab.tabGroupCollapsed) {
        // The tab is hidden, but its group's chip shows its content.
        [_contentView.tabBarControl tabGroupAttentionDidChangeForIdentifier:tab.tabGroupID];
    }
}

- (void)tabDidChangeGraphic:(PTYTab *)tab shouldShow:(BOOL)shouldShow image:(NSImage *)image {
    [_contentView.tabBarControl graphicDidChangeForTabWithIdentifier:tab];
    [_contentView setWindowTitleIcon:shouldShow ? image : nil];
}

- (void)tabDidChangeTmuxLayout:(PTYTab *)tab {
    [self setWindowTitle];
    if (tab == self.currentTab && [[iTermController sharedInstance] currentTerminal] == self) {
        // tmux zooms and unzooms in a layout change, after Maximize Pane has already updated
        // its menu item.
        [[iTermApplication.sharedApplication delegate] updateMaximizePaneMenuItem];
    }
}

- (void)tabRemoveTab:(PTYTab *)tab {
    if ([_contentView.tabView numberOfTabViewItems] <= 1 && self.windowInitialized) {
        [[self window] close];
    } else {
        NSTabViewItem *tabViewItem = [tab tabViewItem];
        [_contentView.tabView removeTabViewItem:tabViewItem];
        PtyLog(@"tabRemoveTab - calling lazyFitWindowToTabs");
        // Use lazyFitWindowToTabs so that burying the pre-tmux session after a tmux -CC
        // attach does not shrink the window by a sub-cell amount. Falls back to
        // fitWindowToTabs when no tmux tabs remain. Issue 9480.
        [self lazyFitWindowToTabs];
    }
}

- (void)tabKeyLabelsDidChangeForSession:(PTYSession *)session {
    [self updateTouchBarFunctionKeyLabels];
    [self invalidateRestorableState];
}

- (void)tabSessionDidChangeBackgroundColor:(PTYTab *)tab {
    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    if (preferredStyle == TAB_STYLE_MINIMAL) {
        [self.contentView setNeedsDisplay:YES];
        [_contentView.tabBarControl backgroundColorWillChange];
        [self updateTabColors];
    }
    [self updateToolbeltAppearance];
    [self updateForTransparency:self.ptyWindow];
}

- (void)tab:(PTYTab *)tab didChangeToState:(PTYTabState)newState {
    if (self.numberOfTabs == 1) {
        [self setWindowTitle];
    }
}

- (void)tabDidChangeTabStatus:(PTYTab *)tab {
    [_contentView.tabBarControl setNeedsDisplay:YES];
    // Snoozing comes here too. Only the Status order depends on status.
    if ([self tabBarIsSorted] && _tabBarOrder.mode == iTermTabBarOrderModeStatus) {
        [_tabBarOrder inputsDidChange];
    }
}

- (void)tab:(PTYTab *)tab didSetMetalEnabled:(BOOL)useMetal {
    [self updateContentViewExpectsMetal];
}

- (BOOL)tabCanUseMetal:(PTYTab *)tab reason:(out iTermMetalUnavailableReason *)reason {
    if (_contentView.tabBarControl.flashing) {
        if (reason) {
            *reason = iTermMetalUnavailableReasonTabBarTemporarilyVisible;
        }
        return NO;
    }
    return YES;
}

- (void)tabDidChangeMetalViewVisibility:(PTYTab *)tab {
    [self updateContentViewExpectsMetal];
}

- (void)updateContentViewExpectsMetal {
    [_contentView setUseMetal:[self.currentTab.sessions allWithBlock:^BOOL(PTYSession *anObject) {
        iTermMTKView *metalView = anObject.view.metalView;
        return !metalView.isHidden && metalView.alphaValue == 1;
    }]];
}

- (BOOL)tabShouldUseTransparency:(PTYTab *)tab {
    return self.useTransparency;
}

- (BOOL)tabAnyDragInProgress:(PTYTab *)tab {
    return [PSMTabBarControl isAnyDragInProgress];
}

- (void)currentSessionWordAtCursorDidBecome:(NSString *)word {
    // The first word has no previous one to compare with.
    if (word == _previousTouchBarWord ||
        (_previousTouchBarWord != nil && [word isEqualToString:_previousTouchBarWord])) {
        return;
    }
    [_previousTouchBarWord release];
    _previousTouchBarWord = [word copy];
    if (_touchBarRateLimitedUpdate == nil) {
        _touchBarRateLimitedUpdate = [[iTermRateLimitedIdleUpdate alloc] initWithName:@"Touch bar update word"
                                                                      minimumInterval:0.5];
    }
    [_touchBarRateLimitedUpdate performRateLimitedBlock:^{
        RLog(@"Called");
        [self updateTouchBarWithWordAtCursor:word];
    }];
}

- (void)numberOfSessionsDidChangeInTab:(PTYTab *)tab {
    [self updateSessionProgressBarVisibility];
    if (tab == self.currentTab) {
        [self updateUseTransparency];
    }
}

- (void)tabDidInvalidateStatusBar:(PTYTab *)tab {
    [_contentView layoutSubviews];
}

- (iTermVariables *)tabWindowVariables:(PTYTab *)tab {
    return self.variables;
}

- (void)tabDidSetWindowTitle:(PTYTab *)tab to:(NSString *)title {
    if (![iTermPreferences boolForKey:kPreferenceKeySeparateWindowTitlePerTab]) {
        for (PTYSession *session in self.allSessions) {
            [session setWindowTitle:title];
        }
    }
}

- (void)tabHasNontrivialJobDidChange:(PTYTab *)tab {
    if (tab == self.currentTab) {
        [self updateDocumentEdited];
    }
}

- (void)updateDocumentEdited {
    if ([iTermAdvancedSettingsModel disableDocumentedEditedIndicator]) {
        self.window.documentEdited = NO;
        return;
    }
    self.window.documentEdited = [self.currentTab.sessions anyWithBlock:^BOOL(PTYSession *session) {
        if ([[iTermProfilePreferences stringForKey:KEY_CUSTOM_COMMAND inProfile:session.profile] isEqualToString:kProfilePreferenceCommandTypeCustomValue] ||
            [[iTermProfilePreferences stringForKey:KEY_CUSTOM_COMMAND inProfile:session.profile] isEqualToString:kProfilePreferenceCommandTypeSSHValue]) {
            return NO;
        }
        return session.hasNontrivialJob;
    }];
}

- (NSSize)tabExpectedSize {
    NSSize size = _contentView.tabView.frame.size;
    if (self.shouldCompensateForDisappearingTabBarAccessory) {
        // See the note in windowDecorationSize about this hack.
        size.height += _contentView.tabBarControl.frame.size.height;
    }
    return size;
}

#pragma mark - Toolbelt

- (void)updateToolbeltAppearance {
    switch ((iTermPreferencesTabStyle)[iTermPreferences intForKey:kPreferenceKeyTabStyle]) {
        case TAB_STYLE_MINIMAL: {
            NSAppearance *appearance;
            if (self.minimalTabStyleBackgroundColor.isDark) {
                appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
            } else {
                appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
            }
            _contentView.toolbelts.appearance = appearance;
            if (!self.useSeparateStatusbarsPerPane) {
                self.contentView.statusBarViewController.view.appearance = appearance;
            }
            break;
        }
            
        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
        case TAB_STYLE_COMPACT:
            _contentView.toolbelts.appearance = nil;
            if (!self.useSeparateStatusbarsPerPane) {
                self.contentView.statusBarViewController.view.appearance = nil;
            }
            break;
    }
    [self updateTabBarSearchFieldAppearance];
}

- (void)toolbeltUpdateMouseCursor {
    [[[self currentSession] textview] updateCursor:[[NSApplication sharedApplication] currentEvent]];
}

- (void)toolbeltInsertText:(NSString *)text {
    [[[self currentSession] textview] insertText:text];
    [[self currentSession] takeFocus];
}

- (id<VT100RemoteHostReading>)toolbeltCurrentHost {
    return [[self currentSession] currentHost];
}

- (NSString *)toolbeltCurrentSessionGUID {
    return self.currentSession.guid;
}

- (BOOL)toolbeltCurrentSessionIsBrowser {
    return self.currentSession.isBrowserSession;
}

- (NSArray<id<iTermGenericNamedMarkReading>> *)toolbeltNamedMarks {
    return self.currentSession.namedMarks;
}

- (pid_t)toolbeltCurrentShellProcessId {
    return self.currentSession.variablesScope.effectiveRootPid.intValue;
}

- (id<ProcessInfoProvider>)toolbeltCurrentShellProcessInfoProvider {
    return self.currentSession.processInfoProvider;
}

- (id<VT100ScreenMarkReading>)toolbeltLastCommandMark {
    return self.currentSession.screen.lastCommandMark;
}

- (void)toolbeltDidSelectMark:(id<iTermMark>)mark {
    [self.currentSession scrollToMark:mark];
    [self.currentSession takeFocus];
}

- (void)toolbeltDidSelectNamedMark:(id<iTermGenericNamedMarkReading>)mark {
    [self.currentSession scrollToNamedMark:mark];
    [self.currentSession takeFocus];
}

- (void)toolbeltActivateTriggerForCapturedOutputInCurrentSession:(CapturedOutput *)capturedOutput {
    [self.currentSession performActionForCapturedOutput:capturedOutput];
}

- (void)toolbeltSetState:(BOOL)state
        ofCapturedOutput:(CapturedOutput *)capturedOutput
                  inMark:(id<VT100ScreenMarkReading>)mark {
    [self.currentSession.screen setState:state ofCapturedOutput:capturedOutput inMark:mark];
}

- (BOOL)toolbeltCurrentSessionHasGuid:(NSString *)guid {
    return [self.currentSession.guid isEqualToString:guid];
}

- (void)toolbeltApplyActionToCurrentSession:(iTermAction *)action {
    [self.currentSession applyAction:action];
}

- (void)toolbeltOpenAdvancedPasteWithString:(NSString *)text escaping:(iTermSendTextEscaping)escaping {
    [self.currentSession openAdvancedPasteWithText:text escaping:escaping];
}

- (void)toolbeltOpenComposerWithString:(NSString *)text escaping:(iTermSendTextEscaping)escaping {
    [self.currentSession openComposerWithString:text escaping:escaping];
}

- (iTermSessionNoteModel *)toolbeltCurrentSessionNoteModel {
    return self.currentSession.sessionNoteModel;
}

- (iTermSessionNoteModel *)toolbeltEnsureCurrentSessionNoteModel {
    PTYSession *session = self.currentSession;
    if (!session) {
        return nil;
    }
    if (!session.sessionNoteModel) {
        session.sessionNoteModel = [[[iTermSessionNoteModel alloc] init] autorelease];
    }
    return session.sessionNoteModel;
}

- (NSArray<iTermCommandHistoryCommandUseMO *> *)toolbeltCommandUsesForCurrentSession {
    return [self.currentSession commandUses];
}

- (void)toolbeltAddNamedMark {
    [self addNamedMark:nil];
}

- (void)toolbeltRemoveNamedMark:(id<iTermGenericNamedMarkReading>)mark {
    [self.currentSession removeNamedMark:mark];
}

- (void)toolbeltRenameNamedMark:(id<VT100ScreenMarkReading>)mark to:(NSString *)newName {
    __weak PTYSession *session = self.currentSession;
    if (!newName) {
        [iTermBookmarkDialogViewController showInWindow:self.window
                                        withDefaultName:mark.name ?: @""
                                             completion:^(NSString * _Nonnull name) {
            [session renameMark:mark to:name];
        }];
    } else {
        [session renameMark:mark to:newName];
    }
}

- (NSArray<NSString *> *)toolbeltSnippetTags {
    return [self currentSnippetTags];
}

- (NSArray<NSString *> *)currentSnippetTags {
    return [iTermProfilePreferences objectForKey:KEY_SNIPPETS_FILTER inProfile:self.currentSession.profile];
}

- (void)toolbeltMakeCurrentSessionFirstResponder {
    [[self window] makeFirstResponder:[[self currentSession] mainResponder]];
    [[self currentTab] recheckBlur];
}

- (ProfileType)toolbeltProfileType {
    return self.currentSession.profile.profileType;
}

- (BOOL)toolbeltWindowContainsSessionWithGUID:(NSString *)guid {
    return [self.allSessions anyWithBlock:^BOOL(PTYSession *session) {
        if ([session.guid isEqualToString:guid]) {
            return YES;
        }
        return [session.peerPort containsPeerWithGUID:guid];
    }];
}

#pragma mark - Quick Look panel support

- (BOOL)acceptsPreviewPanelControl:(QLPreviewPanel *)panel {
    return self.currentSession.quickLookController != nil;
}

- (void)beginPreviewPanelControl:(QLPreviewPanel *)panel {
    [self.currentSession.quickLookController beginPreviewPanelControl:panel];
}

- (void)endPreviewPanelControl:(QLPreviewPanel *)panel {
    [self.currentSession.quickLookController endPreviewPanelControl:panel];
}

#pragma mark - NSComboBoxDelegate

- (void)controlTextDidChange:(NSNotification *)aNotification {
    if ([aNotification object] == coprocessCommand_) {
        [coprocessIgnoreErrors_ setState:[Coprocess shouldIgnoreErrorsFromCommand:coprocessCommand_.stringValue] ? NSControlStateValueOn : NSControlStateValueOff];
    }
    if ([[self superclass] instancesRespondToSelector:_cmd]) {
        [super controlTextDidChange:aNotification];
    }
}

- (void)tabEditActions:(PTYTab *)tab {
    [iTermSettingsRouter revealSettingWithKey:kPreferenceKeyActions];
}

- (void)tabEditSnippets:(PTYTab *)tab {
    [iTermSettingsRouter revealSettingWithKey:kPreferenceKeySnippets];
}

- (void)updateBackgroundImage {
    if ([iTermPreferences perPaneBackgroundImage]) {
        return;
    }
    [self setSharedBackgroundImage:self.currentSession.backgroundImage
                              mode:self.currentSession.backgroundImageMode
                   backgroundColor:self.currentSession.processedBackgroundColor];
}

- (void)tab:(PTYTab *)tab
setBackgroundImage:(iTermImageWrapper *)image
       mode:(iTermBackgroundImageMode)imageMode
backgroundColor:(NSColor *)backgroundColor {
    if (tab != self.currentTab) {
        RLog(@"Inactive tab tried to set the background image. Ignore it.");
        return;
    }
    if ([iTermPreferences perPaneBackgroundImage]) {
        RLog(@"Using per-pane backbround images. Ignore.");
        return;
    }
    [self setSharedBackgroundImage:image mode:imageMode backgroundColor:backgroundColor];
}

- (void)setSharedBackgroundImage:(iTermImageWrapper *)image
                            mode:(iTermBackgroundImageMode)imageMode
                 backgroundColor:(NSColor *)backgroundColor {
    RLog(@"setSharedBackgroundImage:%@", image);
    _contentView.backgroundImage.image = image;
    _contentView.backgroundImage.contentMode = imageMode;
    _contentView.backgroundImage.backgroundColor = backgroundColor;
    _contentView.backgroundImage.hidden = !iTermTextIsMonochrome() || (image == nil);
    for (PTYSession *session in self.allSessions) {
        [session.view setNeedsDisplay:YES];
    }
}

- (iTermImageWrapper *)tabBackgroundImage {
    return self.currentSession.backgroundImage;
}

- (iTermBackgroundImageMode)tabBackgroundImageMode {
    return self.currentSession.backgroundImageMode;
}

- (CGFloat)tabBlend {
    return self.currentSession.desiredBlend;
}

- (void)tabActiveSessionDidUpdatePreferencesFromProfile:(PTYTab *)tab {
    if ([iTermPreferences perPaneBackgroundImage]) {
        return;
    }
    if (!tab.activeSession.backgroundImage) {
        return;
    }
    if (tab == self.currentTab) {
        // Update background color views
        for (PTYSession *session in tab.sessions) {
            [session invalidateBlend];
        }
        // Update top-level image view
        [self updateForTransparency:self.ptyWindow];
    }
}

- (BOOL)tabIsSwiping {
    return _swipeContainerView != nil;
}

- (void)tabActiveSessionDidResize:(PTYTab *)tab {
    if (tab == self.currentTab) {
        [_contentView windowDidResize];
    }
}

- (void)tabEndSyntheticSession:(PTYSession *)syntheticSession {
    [self replaceSyntheticSessionWithLiveSessionIfNeeded:syntheticSession];
}

- (void)tab:(PTYTab *)tab didChangePinnedState:(BOOL)pinned { 
    [self _tab:tab didChangePinnedState:pinned];
}


#pragma mark - PSMMinimalTabStyleDelegate

- (NSColor *)minimalTabStyleBackgroundColor {
    DLog(@"Getting bg color for session %@, colormap %@", self.currentSession, self.currentSession.screen.colorMap);
    return self.currentSession.effectiveUnprocessedBackgroundColor;
}

#pragma mark - iTermBroadcastInputHelperDelegate

- (NSArray<NSString *> *)broadcastInputHelperSessionsInCurrentTab:(iTermBroadcastInputHelper *)helper
                                                    includeExited:(BOOL)includeExited {
    return [self.currentTab.sessions mapWithBlock:^id(PTYSession *session) {
        if (!includeExited && session.exited) {
            return nil;
        }
        return session.guid;
    }];
}

- (NSArray<NSString *> *)broadcastInputHelper:(iTermBroadcastInputHelper *)helper
                     sessionsInTabWithSession:(NSString *)guid
                                includeExited:(BOOL)includeExited {
    PTYTab *tab = [[self tabs] it_objectPassingTest:^BOOL(PTYTab *tab, NSUInteger index, BOOL *stop) {
        return [tab.sessions anyWithBlock:^BOOL(PTYSession *session) {
            return [session.guid isEqual:guid];
        }];
    }];
    return [tab.sessions mapWithBlock:^id _Nullable(PTYSession *session) {
        if (!includeExited && session.exited) {
            return nil;
        }
        return session.guid;
    }];
}

- (NSArray<NSString *> *)broadcastInputHelperSessionsInAllTabs:(iTermBroadcastInputHelper *)helper
                                                 includeExited:(BOOL)includeExited {
    return [self.allSessions mapWithBlock:^id(PTYSession *session) {
        if (!includeExited && session.exited) {
            return nil;
        }
        return session.guid;
    }];
}

- (NSString *)broadcastInputHelperCurrentSession:(iTermBroadcastInputHelper *)helper {
    return self.currentSession.guid;
}

- (void)broadcastInputHelperDidUpdate:(iTermBroadcastInputHelper *)helper {
    RLog(@"broadcastInputHelperDidUpdate");
    for (PTYTab *tab in [self tabs]) {
        for (PTYSession *session in tab.sessions) {
            [session.view setNeedsDisplay:YES];
        }
    }
    // Update dimming of panes.
    [self refreshTerminal:nil];
    [self setDimmingForSessions];
    
    // Post a notification to reload menus
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermWindowBecameKey"
                                                        object:self
                                                      userInfo:nil];
    [self setWindowTitle];
}

- (BOOL)broadcastInputHelperCurrentTabIsBroadcasting:(iTermBroadcastInputHelper *)helper {
    return self.currentTab.isBroadcasting;
}

- (BOOL)broadcastInputHelperAnyTabIsBroadcasting:(iTermBroadcastInputHelper *)helper {
    return [self.tabs anyWithBlock:^BOOL(PTYTab *anObject) {
        return anObject.isBroadcasting;
    }];
}

- (void)broadcastInputHelperSetNoTabBroadcasting:(iTermBroadcastInputHelper *)helper {
    for (PTYTab *tab in self.tabs) {
        tab.broadcasting = NO;
    }
}

- (void)broadcastInputHelper:(iTermBroadcastInputHelper *)helper setCurrentTabBroadcasting:(BOOL)broadcasting {
    self.currentTab.broadcasting = broadcasting;
}

- (NSWindow *)broadcastInputHelperWindowForWarnings:(iTermBroadcastInputHelper *)helper {
    return self.window;
}

#pragma mark - iTermObject

- (iTermBuiltInFunctions *)objectMethodRegistry {
    if (!_methods) {
        _methods = [[iTermBuiltInFunctions alloc] init];
        iTermBuiltInMethod *method;
        method = [[iTermBuiltInMethod alloc] initWithName:@"set_title"
                                            defaultValues:@{}
                                                    types:@{ @"title": [NSString class] }
                                        optionalArguments:[NSSet set]
                                                  context:iTermVariablesSuggestionContextSession
                                   sideEffectsPlaceholder:@"[set_title]"
                                                   target:self
                                                   action:@selector(setTitleWithCompletion:title:)];
        [_methods registerFunction:method namespace:@"iterm2"];

        // Tab group membership methods (Python API). These are window-scoped
        // because the contiguity invariant is enforced by reordering this
        // window's tabs, and because they act on tabs whose window is known at
        // call time. The by-id mutators (rename/recolor/collapse) instead live
        // in iTermTabGroupBuiltInFunctions as app-scope functions so they follow
        // a group that has been dragged to another window. Colors are passed as
        // hex strings (as -[NSColor hexStringPreservingColorSpace] produces); an
        // empty color string means "pick the next palette color".
        method = [[iTermBuiltInMethod alloc] initWithName:@"create_tab_group"
                                            defaultValues:@{}
                                                    types:@{ @"tab_ids": [NSArray class],
                                                             @"name": [NSString class],
                                                             @"color": [NSString class],
                                                             @"parent_group_id": [NSString class] }
                                        optionalArguments:[NSSet setWithObject:@"parent_group_id"]
                                                  context:iTermVariablesSuggestionContextWindow
                                   sideEffectsPlaceholder:@"[create_tab_group]"
                                                   target:self
                                                   action:@selector(apiCreateTabGroupWithCompletion:tab_ids:name:color:parent_group_id:)];
        [_methods registerFunction:method namespace:@"iterm2"];

        method = [[iTermBuiltInMethod alloc] initWithName:@"add_tab_to_group"
                                            defaultValues:@{}
                                                    types:@{ @"tab_id": [NSString class],
                                                             @"group_id": [NSString class] }
                                        optionalArguments:[NSSet set]
                                                  context:iTermVariablesSuggestionContextWindow
                                   sideEffectsPlaceholder:@"[add_tab_to_group]"
                                                   target:self
                                                   action:@selector(apiAddTabToGroupWithCompletion:tab_id:group_id:)];
        [_methods registerFunction:method namespace:@"iterm2"];

        method = [[iTermBuiltInMethod alloc] initWithName:@"remove_tab_from_group"
                                            defaultValues:@{}
                                                    types:@{ @"tab_id": [NSString class] }
                                        optionalArguments:[NSSet set]
                                                  context:iTermVariablesSuggestionContextWindow
                                   sideEffectsPlaceholder:@"[remove_tab_from_group]"
                                                   target:self
                                                   action:@selector(apiRemoveTabFromGroupWithCompletion:tab_id:)];
        [_methods registerFunction:method namespace:@"iterm2"];
    }
    return _methods;
}

#pragma mark - Tab group API methods

// Resolve a tab_id (the stringified uniqueId reported by ListSessions) to a tab
// in THIS window. Returns nil if no such tab is here, which is also how the
// same-window invariant is enforced: a tab in another window won't be found.
// Parse a color argument. An empty string means "no color specified"; the caller
// decides the fallback (a palette color for create). *ok is set to NO only on a
// non-empty string that fails to parse.
- (NSColor *)apiColorFromString:(NSString *)string ok:(BOOL *)ok {
    *ok = YES;
    if (string.length == 0) {
        return nil;
    }
    NSColor *color = [NSColor colorPreservingColorspaceFromString:string];
    if (!color) {
        *ok = NO;
    }
    return color;
}

- (NSError *)apiTabGroupErrorWithReason:(NSString *)reason {
    return [NSError errorWithDomain:@"com.iterm2.tab-group"
                               code:1
                           userInfo:@{ NSLocalizedDescriptionKey: reason }];
}

// Members of the group in this window, or nil after invoking completion with the
// standard "no such group" error. Lets each handler bail out in one line.
- (NSArray<PTYTab *> *)apiMembersOfGroup:(NSString *)groupID
                    orElseCallCompletion:(void (^)(id, NSError *))completion {
    NSArray<PTYTab *> *members = [self tabsInGroup:groupID];
    if (members.count == 0) {
        completion(nil, [self apiTabGroupErrorWithReason:@"No such tab group in this window"]);
        return nil;
    }
    return members;
}

- (void)apiCreateTabGroupWithCompletion:(void (^)(id, NSError *))completion
                                 tab_ids:(NSArray *)tabIDs
                                   name:(NSString *)name
                                  color:(NSString *)colorString
                        parent_group_id:(id)parentGroupID {
    if (tabIDs.count == 0) {
        completion(nil, [self apiTabGroupErrorWithReason:@"No tabs given"]);
        return;
    }
    // An optional argument skips the type check, so check it here. Empty means
    // "no parent" (a top-level group).
    if (parentGroupID && ![parentGroupID isKindOfClass:[NSString class]]) {
        completion(nil, [self apiTabGroupErrorWithReason:@"parent_group_id must be a string"]);
        return;
    }
    NSString *parentID = [parentGroupID length] > 0 ? parentGroupID : nil;
    if (parentID) {
        NSArray<PTYTab *> *parentMembers = [self tabsInGroup:parentID];
        if (parentMembers.count == 0) {
            completion(nil, [self apiTabGroupErrorWithReason:@"No such parent tab group in this window"]);
            return;
        }
        // Nesting is one level deep: the parent must be a top-level group.
        for (PTYTab *member in parentMembers) {
            if ([member.tabGroupID isEqualToString:parentID] && member.tabGroupParentID.length > 0) {
                completion(nil, [self apiTabGroupErrorWithReason:@"The parent tab group is itself a sub-group; tab groups nest only one level deep"]);
                return;
            }
        }
    }
    NSMutableArray<PTYTab *> *tabs = [NSMutableArray array];
    for (id tabID in tabIDs) {
        if (![tabID isKindOfClass:[NSString class]]) {
            completion(nil, [self apiTabGroupErrorWithReason:@"tab_ids must be strings"]);
            return;
        }
        PTYTab *tab = [self tabWithUniqueId:[tabID intValue]];
        if (!tab) {
            completion(nil, [self apiTabGroupErrorWithReason:[NSString stringWithFormat:@"No tab with id %@ in this window", tabID]]);
            return;
        }
        [tabs addObject:tab];
    }
    BOOL ok = YES;
    NSColor *color = [self apiColorFromString:colorString ok:&ok];
    if (!ok) {
        completion(nil, [self apiTabGroupErrorWithReason:@"Invalid color"]);
        return;
    }
    if (!color) {
        color = [self nextTabGroupColorForParentGroupID:parentID movingTabs:tabs];
    }
    // Assigning a fresh id overwrites any prior membership, so a tab already in a
    // group is moved out of it and into the new one, and the members are
    // compacted into one block (inside the parent's run for a sub-group).
    NSString *gid = [self groupTabs:tabs withName:name color:color parentGroupID:parentID];
    RLog(@"tabGroup: API created group %@ (%@) from %@ tabs", gid, RLogRedact(name, @"[name]"), @(tabs.count));
    completion(gid, nil);
}

- (void)apiAddTabToGroupWithCompletion:(void (^)(id, NSError *))completion
                                 tab_id:(NSString *)tabID
                               group_id:(NSString *)groupID {
    PTYTab *tab = [self tabWithUniqueId:tabID.intValue];
    if (!tab) {
        completion(nil, [self apiTabGroupErrorWithReason:@"No such tab in this window"]);
        return;
    }
    if (![self apiMembersOfGroup:groupID orElseCallCompletion:completion]) {
        return;
    }
    tab.tabGroupID = groupID;
    RLog(@"tabGroup: API added tab %@ to group %@", tabID, groupID);
    // Copy the definition from an existing member, repair contiguity (the added
    // tab may be far from the group), and expand if the active tab just joined a
    // collapsed group so it is never hidden.
    [self finalizeTabGroupMembershipChangeForTab:tab];
    completion(nil, nil);
}

- (void)apiRemoveTabFromGroupWithCompletion:(void (^)(id, NSError *))completion
                                      tab_id:(NSString *)tabID {
    PTYTab *tab = [self tabWithUniqueId:tabID.intValue];
    if (!tab) {
        completion(nil, [self apiTabGroupErrorWithReason:@"No such tab in this window"]);
        return;
    }
    [self removeTabFromGroup:tab label:[[tab tabViewItem] label]];
    completion(nil, nil);
}

- (void)apiSetTabGroupNameWithCompletion:(void (^)(id, NSError *))completion
                                 group_id:(NSString *)groupID
                                    name:(NSString *)name {
    NSArray<PTYTab *> *members = [self apiMembersOfGroup:groupID orElseCallCompletion:completion];
    if (!members) {
        return;
    }
    // The name rides every member (there is no registry), so fan it out.
    for (PTYTab *member in members) {
        [member setName:name ofTabGroup:groupID];
    }
    RLog(@"tabGroup: API renamed group %@ to %@", groupID, RLogRedact(name, @"[name]"));
    [self updateTabColors];
    // The chip's width is derived from the name, so re-derive and relay out now.
    [self relayoutTabGroupChipsSynchronously];
    completion(nil, nil);
}

- (void)apiSetTabGroupColorWithCompletion:(void (^)(id, NSError *))completion
                                  group_id:(NSString *)groupID
                                    color:(NSString *)colorString {
    if (![self apiMembersOfGroup:groupID orElseCallCompletion:completion]) {
        return;
    }
    BOOL ok = YES;
    NSColor *color = [self apiColorFromString:colorString ok:&ok];
    if (!ok) {
        completion(nil, [self apiTabGroupErrorWithReason:@"Invalid color"]);
        return;
    }
    if (!color) {
        color = [self nextTabGroupColorForParentGroupID:[self parentIDOfTabGroup:groupID]];
    }
    [self setTabGroupColor:color forGroupID:groupID];
    completion(nil, nil);
}

- (void)apiSetTabGroupParentWithCompletion:(void (^)(id, NSError *))completion
                                  group_id:(NSString *)groupID
                           parent_group_id:(NSString *)parentGroupID {
    NSString *parentID = parentGroupID.length > 0 ? parentGroupID : nil;
    NSString *reason = [self reasonTabGroup:groupID cannotMoveToParent:parentID];
    if (reason) {
        completion(nil, [self apiTabGroupErrorWithReason:reason]);
        return;
    }
    [self moveTabGroup:groupID toParent:parentID order:nil];
    completion(nil, nil);
}

- (void)apiSetTabGroupCollapsedWithCompletion:(void (^)(id, NSError *))completion
                                      group_id:(NSString *)groupID
                                    collapsed:(NSNumber *)collapsed {
    if (![self apiMembersOfGroup:groupID orElseCallCompletion:completion]) {
        return;
    }
    if ([self isSearchingTabBar]) {
        // As in the UI: a search shows groups expanded whatever their state,
        // and ending it restores that state.
        completion(nil, [self apiTabGroupErrorWithReason:@"Tab groups can't be collapsed or expanded while the tab bar is being searched"]);
        return;
    }
    if ([self tabBarHidesTabGroups]) {
        completion(nil, [self apiTabGroupErrorWithReason:@"Tab groups can't be collapsed or expanded while the tab bar is grouped by status or directory"]);
        return;
    }
    if (collapsed.boolValue) {
        // Collapse can be refused (e.g. the group is the whole window, so there
        // is nowhere to move the active tab). Report the resulting state.
        [self collapseTabGroup:groupID animated:NO];
    } else {
        [self expandTabGroup:groupID animated:NO];
    }
    const BOOL nowCollapsed = [[self tabsInGroup:groupID].firstObject isTabGroupCollapsed:groupID];
    completion(@(nowCollapsed), nil);
}

- (void)setTitleWithCompletion:(void (^)(id, NSError *))completion
                         title:(NSString *)title {
    [self.scope setValue:title.length ? title : nil
        forVariableNamed:iTermVariableKeyWindowTitleOverrideFormat];
    completion(nil, nil);
}

- (iTermVariableScope *)objectScope {
    return self.scope;
}

#pragma mark - iTermSubscribable

- (NSString *)subscribableIdentifier {
    return self.terminalGuid;
}

// Only variable-changed notifications are relevant for windows. Everything else is just for sessions.
// Variable-changed notifs are handled before this is called.
- (ITMNotificationResponse *)handleAPINotificationRequest:(ITMNotificationRequest *)request
                                            connectionKey:(NSString *)connectionKey {
    ITMNotificationResponse *response = [[[ITMNotificationResponse alloc] init] autorelease];
    response.status = ITMNotificationResponse_Status_RequestMalformed;
    return response;
}

#pragma mark - iTermPresentationControllerManagedWindowController

- (BOOL)presentationControllerManagedWindowControllerIsFullScreen:(out BOOL *)lionFullScreen {
    if (![self anyFullScreen]) {
        *lionFullScreen = NO;
        return NO;
    }
    *lionFullScreen = [self lionFullScreen];
    return YES;
}

- (NSWindow *)presentationControllerManagedWindowControllerWindow {
    return self.window;
}

#pragma mark - iTermSwipeHandler

// The tabs a swipe goes among: during a search, only those shown, like
// Next Tab.
- (NSArray<PTYTab *> *)swipeTabs {
    if (_swipeTabs) {
        // A swipe is in progress. A title change could change what the
        // search shows, but the swipe's tabs are already laid out.
        return _swipeTabs;
    }
    NSArray<PTYTab *> *tabs = self.tabs;
    if (![self tabNavigationFollowsSearch]) {
        return tabs;
    }
    iTermTabBarSearchResult *result = [self tabBarSearchResultForTabs:tabs];
    // In a sorted bar, in the order it shows.
    NSArray<NSNumber *> *order = [self tabBarIsSorted] ? [self tabBarOrderResultForTabs:tabs store:NO].order : nil;
    NSArray<NSNumber *> *navigable = result.navigable;
    NSMutableArray<PTYTab *> *shown = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)tabs.count; i++) {
        const NSInteger idx = order ? order[i].integerValue : i;
        PTYTab *aTab = tabs[idx];
        // The selected tab may not match, but the swipe starts from it.
        if ([navigable[idx] boolValue] || aTab == self.currentTab) {
            [shown addObject:aTab];
        }
    }
    return shown;
}

- (BOOL)swipeHandlerShouldBeginNewSwipe {
    return [self swipeTabs].count > 1;
}

- (id)swipeHandlerBeginSessionAtOffset:(CGFloat)offset identifier:(nonnull id)identifier {
    RLog(@"swipeHandlerBeginSessionAtOffset:%@ identifier:%@", @(offset), identifier);

    assert(!_swipeContainerView);
    self.swipeIdentifier = identifier;
    
    [_swipeTabs release];
    _swipeTabs = nil;
    _swipeTabs = [[self swipeTabs] copy];
    NSArray<PTYTab *> *swipeTabs = _swipeTabs;
    NSRect frame = NSZeroRect;
    frame.origin.x = offset;
    frame.size.width = swipeTabs.firstObject.realRootView.frame.size.width * swipeTabs.count;
    frame.size.height = swipeTabs.firstObject.realRootView.frame.size.height;
    _swipeContainerView = [[[NSView alloc] initWithFrame:frame] autorelease];
    [self updateUseMetalInAllTabs];
    const CGFloat width = self.swipeHandlerParameters.width;
    
    [swipeTabs enumerateObjectsUsingBlock:^(PTYTab * _Nonnull tab, NSUInteger idx, BOOL * _Nonnull stop) {
        NSView *view = tab.realRootView;
        NSRect frame = view.frame;
        frame.origin.x = idx * width;
        frame.origin.y = 0;
        frame.size.width = width;
        NSView *clipView = [[[NSView alloc] initWithFrame:frame] autorelease];
        [clipView addSubview:view];
        view.frame = clipView.bounds;
        [_swipeContainerView addSubview:clipView];
    }];
    [self.contentView.tabView addSubview:_swipeContainerView];
    
    return @{};
}

- (iTermSwipeHandlerParameters)swipeHandlerParameters {
    NSArray<PTYTab *> *swipeTabs = [self swipeTabs];
    return (iTermSwipeHandlerParameters){
        .count = swipeTabs.count,
        .currentIndex = [swipeTabs indexOfObject:self.currentTab],
        .width = NSWidth(_contentView.tabView.frame)
    };
}

- (CGFloat)truncatedSwipeOffset:(CGFloat)x {
    const iTermSwipeHandlerParameters params = self.swipeHandlerParameters;
    const CGFloat maxWiggle = params.width * 0.25;
    const CGFloat upperBound = MAX(0, ((NSInteger)params.count) - 1) * params.width;
    return iTermSquash(x, upperBound, maxWiggle);
}

- (void)swipeHandlerSetOffset:(CGFloat)rawOffset forSession:(id)session {
    RLog(@"setOffset:%@ forSession:%@", @(rawOffset), session);

    NSRect frame = _swipeContainerView.frame;
    const CGFloat offset = -[self truncatedSwipeOffset:-rawOffset];
    frame.origin.x = offset;
    
    RLog(@"_swipeContainerView.frame=%@", NSStringFromRect(frame));
    _swipeContainerView.frame = frame;
    
    DLog(@"After setting frame:\n%@", [self.window.contentView iterm_recursiveDescription]);
}

- (void)swipeHandlerEndSession:(id)session atIndex:(NSInteger)index {
    RLog(@"swipeHandlerEndSession:%@ atIndex:%@", session, @(index));
    self.swipeIdentifier = nil;
    [_contentView.tabView addSubview:self.currentTab.realRootView];
    self.currentTab.realRootView.frame = _contentView.tabView.bounds;
    [_swipeContainerView removeFromSuperview];
    [self updateUseMetalInAllTabs];
    _swipeContainerView = nil;
    if (index == NSNotFound) {
        [_swipeTabs release];
        _swipeTabs = nil;
        [self.tabView selectTabViewItem:self.currentTab.tabViewItem];
        return;
    }
    NSArray<PTYTab *> *swipeTabs = [[[self swipeTabs] retain] autorelease];
    [_swipeTabs release];
    _swipeTabs = nil;
    // A tab may have closed during the swipe.
    if (index >= 0 && index < (NSInteger)swipeTabs.count && [self.tabs containsObject:swipeTabs[index]]) {
        [self.tabView selectTabViewItem:swipeTabs[index].tabViewItem];
    } else if (self.tabs.count) {
        [self.tabView selectLastTabViewItem:nil];
    }
    [[self window] makeFirstResponder:[[self currentSession] mainResponder]];
    [[self currentTab] recheckBlur];
}

#pragma mark - iTermGraphCodable

- (BOOL)encodeGraphWithEncoder:(iTermGraphEncoder *)encoder {
    // NOTE: The well-formedness check is not in -shouldSaveRestorableState because I'm afraid of
    // breaking something in the legacy code. Once it is gone, it can move in.
    if (![self shouldSaveRestorableStateLegacy:NO] || !_wellFormed) {
        return NO;
    }
    NSArray<PTYTab *> *tabs = [self tabsToEncodeExcludingTmux:YES];
    const BOOL includeContents = [iTermAdvancedSettingsModel restoreWindowContents];
    iTermGraphEncoderAdapter *adapter = [[[iTermGraphEncoderAdapter alloc] initWithGraphEncoder:encoder] autorelease];
    const BOOL commit = [self populateArrangementWithTabs:tabs
                                        includingContents:includeContents
                                                  encoder:adapter];
    [encoder encodeNumber:@(self.window.miniaturized) forKey:TERMINAL_ARRANGEMENT_MINIATURIZED];
    [encoder encodeNumber:@(_sizeLocked) forKey:TERMINAL_ARRANGEMENT_SIZE_LOCKED];
    [encoder encodeNumber:@(_layoutLocked) forKey:TERMINAL_ARRANGEMENT_LAYOUT_LOCKED];
    [_locationLockController populateInArrangement:adapter];
    return commit;
}

#pragma mark - iTermUniquelyIdentifiable

- (NSString *)stringUniqueIdentifier {
    return self.terminalGuid;
}

#pragma mark - iTermRestorableWindowController

- (void)didFinishRestoringWindow {
    RLog(@"%@ widthAdjustment=%@", self, @(_widthAdjustment));
    // System window restoration doesn't go through -loadArrangement:, so this is
    // where a restored location lock gets its first enforcement. Before the early
    // return below, which is about width adjustment and not about the lock.
    [_locationLockController enforce];
    if (_widthAdjustment == 0) {
        return;
    }
    RLog(@"windowType=%@", @(self.windowType));
    NSRect rect = [self rectByAdjustingWidth:self.window.frame];
    if (!NSEqualRects(rect, self.window.frame)) {
        RLog(@"Change window frame for width adjustment");
        [self.window setFrame:rect display:YES];
        [self fitTabsToWindow];
    }
    
    RLog(@"Set width adjustment to 0 for %@", self);
    _widthAdjustment = 0;
}

- (NSRect)rectByAdjustingWidth:(NSRect)rect {
    RLog(@"%@: Computing width adjustment for window type %@ rect %@ widthAdjustment %@",
         self, @(self.windowType), NSStringFromRect(rect), @(_widthAdjustment));
    switch (self.windowType) {
        case WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
        case WINDOW_TYPE_LION_FULL_SCREEN:
        case WINDOW_TYPE_TOP_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_PERCENTAGE:
        case WINDOW_TYPE_MAXIMIZED:
        case WINDOW_TYPE_COMPACT_MAXIMIZED:
            RLog(@"No width adjustment because of window type");
            return rect;
            
        case WINDOW_TYPE_CENTERED:
        case WINDOW_TYPE_COMPACT_CENTERED:
        case WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
        case WINDOW_TYPE_NORMAL:
        case WINDOW_TYPE_LEFT_PERCENTAGE:
        case WINDOW_TYPE_RIGHT_PERCENTAGE:
        case WINDOW_TYPE_BOTTOM_CELLS:
        case WINDOW_TYPE_TOP_CELLS:
        case WINDOW_TYPE_LEFT_CELLS:
        case WINDOW_TYPE_RIGHT_CELLS:
        case WINDOW_TYPE_NO_TITLE_BAR:
        case WINDOW_TYPE_COMPACT:
        case WINDOW_TYPE_ACCESSORY: {
            RLog(@"Will apply width adjustment of %@", @(_widthAdjustment));
            rect.size.width += _widthAdjustment;
            RLog(@"Return %@", NSStringFromRect(rect));
            return rect;
        }
    }
    assert(NO);
    return rect;
}

#pragma mark - iTermSessionRestorationStatusProtocol

- (BOOL)isPerformingSessionRestoration {
    return _sessionRestorationCount > 0;
}

- (void)decrementSessionRestorationCount {
    _sessionRestorationCount--;
    if (_sessionRestorationCount == 0) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermSessionRestorationDidCompleteNotification object:self];
    }
}

@end
