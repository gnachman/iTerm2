//
//  PseudoTerminal+Private.h
//  iTerm2
//
//  Created by George Nachman on 2/20/17.
//
//

#import "PseudoTerminal.h"

@class iTermRootTerminalView;
@class iTermWindowShortcutLabelTitlebarAccessoryViewController;
@class iTermTitlebarAccessoryNanny;
@class iTermWindowInitialPositioner;
@class iTermWindowLocationLockController;
@class iTermTabBarOrderController;
@class iTermTabBarOrderResult;
@class iTermTabBarSearchResult;

// Constants for saved window arrangement key names.
extern NSString *const TERMINAL_ARRANGEMENT_OLD_X_ORIGIN;
extern NSString *const TERMINAL_ARRANGEMENT_OLD_Y_ORIGIN;
extern NSString *const TERMINAL_ARRANGEMENT_OLD_WIDTH;
extern NSString *const TERMINAL_ARRANGEMENT_OLD_HEIGHT;
extern NSString *const TERMINAL_ARRANGEMENT_X_ORIGIN;
extern NSString *const TERMINAL_ARRANGEMENT_Y_ORIGIN;
extern NSString *const TERMINAL_ARRANGEMENT_WIDTH;
extern NSString *const TERMINAL_ARRANGEMENT_HEIGHT;
extern NSString *const TERMINAL_ARRANGEMENT_EDGE_SPANNING_OFF;
extern NSString *const TERMINAL_ARRANGEMENT_TABS;
extern NSString *const TERMINAL_ARRANGEMENT_FULLSCREEN;
extern NSString *const TERMINAL_ARRANGEMENT_LION_FULLSCREEN;
extern NSString *const TERMINAL_ARRANGEMENT_WINDOW_TYPE;
extern NSString *const TERMINAL_ARRANGEMENT_SAVED_WINDOW_TYPE;
extern NSString *const TERMINAL_ARRANGEMENT_SELECTED_TAB_INDEX;
extern NSString *const TERMINAL_ARRANGEMENT_SCREEN_INDEX;
extern NSString *const TERMINAL_ARRANGEMENT_HIDE_AFTER_OPENING;
extern NSString *const TERMINAL_ARRANGEMENT_DESIRED_COLUMNS;
extern NSString *const TERMINAL_ARRANGEMENT_DESIRED_ROWS;
extern NSString *const TERMINAL_ARRANGEMENT_DESIRED_SCREEN_HEIGHT_PERCENTAGE;
extern NSString *const TERMINAL_ARRANGEMENT_DESIRED_SCREEN_WIDTH_PERCENTAGE;
extern NSString *const TERMINAL_ARRANGEMENT_IS_HOTKEY_WINDOW;
extern NSString *const TERMINAL_ARRANGEMENT_INITIAL_PROFILE;
extern NSString *const TERMINAL_GUID;
extern NSString *const TERMINAL_ARRANGEMENT_HAS_TOOLBELT;
extern NSString *const TERMINAL_ARRANGEMENT_HIDING_TOOLBELT_SHOULD_RESIZE_WINDOW;
extern NSString *const TERMINAL_ARRANGEMENT_USE_TRANSPARENCY;
extern NSString *const TERMINAL_ARRANGEMENT_TOOLBELT_PROPORTIONS;
extern NSString *const TERMINAL_ARRANGEMENT_TITLE_OVERRIDE;
extern NSString *const TERMINAL_ARRANGEMENT_TOOLBELT;
extern NSString *const TERMINAL_ARRANGEMENT_SCROLLER_WIDTH;
extern NSString *const TERMINAL_ARRANGEMENT_MINIATURIZED;
extern NSString *const TERMINAL_ARRANGEMENT_SIZE_LOCKED;
extern NSString *const TERMINAL_ARRANGEMENT_LAYOUT_LOCKED;

@interface PseudoTerminal() {
    // Is this a full screen window?
    BOOL _fullScreen;

    // This is set while toggling full screen. It prevents windowDidResignMain
    // from trying to exit fullscreen mode in the midst of toggling it.
    BOOL togglingFullScreen_;

    // True while entering lion fullscreen (the animation is going on)
    BOOL togglingLionFullScreen_;

    // In 10.7 style full screen mode
    BOOL lionFullScreen_;

    BOOL exitingLionFullscreen_;

    NSInteger _fullScreenRetryCount;

    NSMutableArray<void (^)(BOOL)> *_toggleFullScreenModeCompletionBlocks;

    // Is there a pending delayed-perform of enterFullScreen:? Used to figure
    // out if it's safe to toggle Lion full screen since only one can go at a time.
    BOOL _haveDelayedEnterFullScreenMode;

    // In the process of zooming in Lion or later.
    BOOL zooming_;

    // windowDidResize: ignored a resize because zooming_ was set. If the zoom
    // was not a live resize, nothing else replays it, so resetting the zoom
    // must. Issue 13213.
    BOOL _resizeIgnoredWhileZooming;

    // When you enter full-screen mode the old frame size is saved here. When
    // full-screen mode is exited that frame is restored.
    NSRect oldFrame_;
    BOOL oldFrameSizeIsBogus_;  // If set, the size in oldFrame_ shouldn't be used.
    NSRect _forceFrame;
    NSTimeInterval _forceFrameUntil;
    NSArray *_screenConfigurationAtTimeOfForceFrame;

    BOOL _willClose;

    // DO NOT ACCESS DIRECTLY - USE ACCESSORS INSTEAD
    iTermWindowType _windowType;
    iTermPercentage _percentage;
    
    // DO NOT ACCESS DIRECTLY - USE ACCESSORS INSTEAD
    // Window type before entering fullscreen. Only relevant if in/entering fullscreen.
    iTermWindowType _savedWindowType;
    BOOL _updatingWindowType;  // updateWindowType is not reentrant

    iTermWindowShortcutLabelTitlebarAccessoryViewController *_shortcutAccessoryViewController;

    // When you enter fullscreen mode, the old use transparency setting is
    // saved, and then restored when you exit FS unless it was changed
    // by the user.
    BOOL oldUseTransparency_;
    BOOL restoreUseTransparency_;
    // Is the transparency setting respected?
    BOOL useTransparency_;

    BOOL _settingStyleMask;
    iTermTitlebarAccessoryNanny *_titlebarAccessoryNanny;
    iTermWindowInitialPositioner *_windowPositioner;

    // When YES, the window cannot be resized by the user.
    BOOL _sizeLocked;

    // When YES, the window’s layout is frozen: tabs and panes can’t be added,
    // closed, reordered, dragged, or moved between windows. Mutually exclusive
    // with _sizeLocked.
    BOOL _layoutLocked;

    // Owns Lock Location for this window: whether it is on, where the window
    // belongs, and when to put it back. Independent of _sizeLocked and
    // _layoutLocked; all three can be on at once.
    iTermWindowLocationLockController *_locationLockController;
}

@property (nonatomic, retain) NSCustomTouchBarItem *tabsTouchBarItem;
@property (nonatomic, retain) NSCandidateListTouchBarItem<NSString *> *autocompleteCandidateListItem;
@property(nonatomic, readonly) BOOL wellFormed;
@property(nonatomic, readwrite) BOOL isReplacingWindow;
@property(nonatomic, copy) NSString *swipeIdentifier;

// Called when entering fullscreen has finished.
// Used to make restoring fullscreen windows work on 10.11.
@property(nonatomic, copy) void (^didEnterLionFullscreen)(PseudoTerminal *);

// This is a reference to the window's content view, here for convenience because it has
// the right type.
@property (nonatomic, readonly) __unsafe_unretained iTermRootTerminalView *contentView;

- (void)returnTabBarToContentView;
- (void)updateForTransparency:(NSWindow<PTYWindow> *)window;
- (void)updateVariables;
- (NSSize)preferredWindowFrameToPerfectlyFitCurrentSessionInInitialConfiguration;
- (void)addShortcutAccessorViewControllerToTitleBarIfNeeded;
- (void)updateTabBarControlIsTitlebarAccessory;
- (NSSize)windowDecorationSize;
- (void)fitTabsToWindow;
- (void)updateUseTransparency;
- (BOOL)updateSessionScrollbars;
- (void)saveTmuxWindowOrigins;
- (void)updateUseMetalInAllTabs;
- (void)updateWindowMenu;
- (void)notifyTmuxOfWindowResize;
- (BOOL)shouldRevealStandardWindowButtons;
- (void)hideStandardWindowButtonsAndTitlebarAccessories;
- (NSArray *)screenConfiguration;
- (void)safelySetSessionSize:(PTYSession*)aSession rows:(int)rows columns:(int)columns;

// For PseudoTerminal+Toolbelts.swift.
// If set, hiding the right toolbelt should shrink the window by the toolbelt's width.
@property(nonatomic) BOOL hidingToolbeltShouldResizeWindow;
- (BOOL)toolbeltMayResizeWindow;
// Grows the window for the right toolbelt, if it can. Returns whether it did.
- (BOOL)showToolbeltNotFullScreen;
- (void)repositionWidgets;

// For the window size limit in PseudoTerminal.swift.
- (NSRect)maxFrame;
- (NSRect)visibleFrameForScreen:(NSScreen *)screen NS_SWIFT_NAME(visibleFrame(forScreen:));
- (NSRect)screenFrameForEdgeSpanningWindows:(NSScreen *)screen NS_SWIFT_NAME(screenFrameForEdgeSpanningWindows(_:));

// For the multi-tab selection actions in PseudoTerminal+MultiTabActions.swift.
- (NSArray<PTYTab *> *)tabsForTabViewItems:(NSArray<NSTabViewItem *> *)items NS_SWIFT_NAME(tabsForTabViewItems(_:));
- (void)reconcileTabGroupDefinitionForTab:(PTYTab *)tab NS_SWIFT_NAME(reconcileTabGroupDefinition(for:));
- (void)expandTabGroupIfSelectedTabIsCollapsed;
- (void)settleTabGroupCollapsedStateAfterReorder;
- (void)performWithTabGroupAutoExpandSuppressed:(void (NS_NOESCAPE ^)(void))block NS_SWIFT_NAME(performWithTabGroupAutoExpandSuppressed(_:));
- (void)closeTabs:(NSArray<PTYTab *> *)tabsToClose
      confirmWith:(NSString *)question
   skippingPinned:(BOOL)skipPinned
    alwaysConfirm:(BOOL)alwaysConfirm
    beforeClosing:(void (^)(void))beforeClosing NS_SWIFT_NAME(closeTabs(_:confirmWith:skippingPinned:alwaysConfirm:beforeClosing:));
- (NSDictionary *)arrangementWithTabs:(NSArray<PTYTab *> *)tabs
                    includingContents:(BOOL)includeContents
                 representsThisWindow:(BOOL)representsThisWindow;
- (PTYTab *)openTabWithArrangement:(NSDictionary *)arrangement
                             named:(NSString *)arrangementName
                   hasFlexibleView:(BOOL)hasFlexible
                           viewMap:(NSDictionary<NSNumber *, SessionView *> *)viewMap
                        sessionMap:(NSDictionary<NSString *, PTYSession *> *)sessionMap
                partialAttachments:(NSDictionary *)partialAttachments
                           options:(NSDictionary *)options;
- (PseudoTerminal *)it_moveTabToNewWindow:(PTYTab *)aTab ungroup:(BOOL)ungroup NS_SWIFT_NAME(it_moveTab(toNewWindow:ungroup:));
// For dragging several selected tabs together.
- (NSArray<PTYTab *> *)tabOrderMovingTabs:(NSArray<PTYTab *> *)tabs beforeTabViewItem:(NSTabViewItem *)anchor NS_SWIFT_NAME(tabOrder(moving:before:));
- (void)applyTabOrder:(NSArray<PTYTab *> *)target;
- (PseudoTerminal *)terminalForTabBar:(PSMTabBarControl *)bar NS_SWIFT_NAME(terminal(forTabBar:));
- (void)resolveDroppedTabGroupMembership:(PTYTab *)droppedTab
                       insideGroupWithID:(NSString *)insideGroup
                    placedInDisplayOrder:(BOOL)placedInDisplayOrder;
// The vertical tab bar's order (see TabBarOrder).
- (iTermTabBarOrderController *)tabBarOrderController;
- (iTermTabBarOrderResult *)tabBarOrderResultForTabs:(NSArray<PTYTab *> *)tabs store:(BOOL)store;
- (iTermTabBarSearchResult *)tabBarSearchResultForTabs:(NSArray<PTYTab *> *)tabs;
// -duplicateSession:offeringHints: once the session's local directory has been looked up.
- (void)duplicateSessionNow:(PTYSession *)session offeringHints:(BOOL)offeringHints NS_SWIFT_NAME(duplicateSessionNow(_:offeringHints:));

@end

// An -openTabWithArrangement:... option: the window index at which to insert
// the tab.
extern NSString *const iTermOpenTabArrangementInsertionIndexKey;


