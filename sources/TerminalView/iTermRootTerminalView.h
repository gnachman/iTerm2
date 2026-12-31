//
//  iTermRootTerminalView.h
//  iTerm2
//
//  Created by George Nachman on 7/3/15.
//
//

#import <Cocoa/Cocoa.h>
#import "SolidColorView.h"
#import "VT100GridTypes.h"
#import "iTermLayoutCalculatorTypes.h"

@class iTermImageView;
@class iTermRootTerminalView;
@class iTermStatusBarViewController;
@protocol iTermSwipeHandler;
@class iTermTabBarControlView;
@protocol iTermTabBarControlViewDelegate;
@class iTermDragHandleView;
@class iTermToolbelts;
@protocol iTermToolbeltViewDelegate;
@protocol PSMTabBarControlDelegate;
@protocol PSMPUAFontProvider;
@class PTYTabView;

@protocol iTermRootTerminalViewDelegate<iTermTabBarControlViewDelegate, iTermSwipeHandler>
- (void)repositionWidgets;
- (void)rootTerminalViewDidResizeContentArea;
// The user moved, closed or added a tool while the toolbelt is shown. If that
// made the right toolbelt appear or disappear, the window should grow or shrink
// as it does when the toolbelt is shown or hidden.
- (void)rootTerminalViewUserDidChangeTools:(BOOL)rightToolbeltChanged;
- (BOOL)haveTopBorder;
- (BOOL)haveBottomBorder;
- (BOOL)haveLeftBorder;
- (BOOL)haveRightBorder;
- (BOOL)haveRightBorderRegardlessOfScrollBar;
- (BOOL)anyFullScreen;
- (BOOL)tabBarAlwaysVisible;
- (NSEdgeInsets)tabBarInsets;
- (BOOL)exitingLionFullscreen;
- (BOOL)enteringLionFullscreen;
- (BOOL)lionFullScreen;
- (BOOL)fullScreen;  // non-native full screen
- (BOOL)divisionViewShouldBeVisible;
- (NSWindow *)window;
- (BOOL)enableStoplightHotbox;
// Whether a session decoration with clickable controls, such as a toolbar or
// status bar, overlaps `rect`, which is in window coordinates.
- (BOOL)rootTerminalViewClickableSessionDecorationIntersectsRect:(NSRect)rect;
- (void)rootTerminalViewDidChangeEffectiveAppearance;
- (CGFloat)rootTerminalViewHeightOfTabBar:(iTermRootTerminalView *)sender;
// Height of the window title drawn where a hidden tab bar would be (see
// -rootTerminalViewShouldDrawWindowTitleInPlaceOfTabBar).
- (CGFloat)rootTerminalViewHeightOfWindowTitleInPlaceOfTabBar:(iTermRootTerminalView *)sender;
- (CGFloat)rootTerminalViewStoplightButtonsOffset:(iTermRootTerminalView *)sender;
- (NSColor *)rootTerminalViewTabBarTextColorForTitle;
- (NSColor *)rootTerminalViewTabBarTextColorForWindowNumber;
- (NSColor *)rootTerminalViewTabBarBackgroundColorIgnoringTabColor:(BOOL)ignoreTabColor;
- (BOOL)rootTerminalViewWindowNumberLabelShouldBeVisible;
// Whether the window's tabs show rich content.
- (BOOL)rootTerminalViewShowsRichTabContent;
- (BOOL)rootTerminalViewShouldDrawWindowTitleInPlaceOfTabBar;
// The tab bar was just laid out hidden.
- (void)rootTerminalViewDidLayOutHiddenTabBar;

// The window name to show beside the tabs, or nil when it should not be shown.
// Compact and minimal themes have no title bar, so without this the window name
// is only visible when the tab bar is hidden and the title takes its place.
- (NSString *)rootTerminalViewWindowNameBesideTabs;

// The window name beside the tabs was double-clicked. Opens the rename dialog
// that Window > Edit Window Title opens, which is otherwise the only way there.
- (void)rootTerminalViewDidRequestEditWindowName;
- (NSImage *)rootTerminalViewCurrentTabIcon;
- (BOOL)rootTerminalViewShouldDrawStoplightButtons;
- (BOOL)rootTerminalViewShouldRevealStandardWindowButtons;
- (iTermStatusBarViewController *)rootTerminalViewSharedStatusBarViewController;

// Returns YES when the tab bar is a titlebar accessory in fullscreen AND the window
// uses NSWindowStyleMaskFullSizeContentView, meaning the content view extends under
// the title bar. In this case, the tab bar accessory overlaps the content area and
// we must shrink frames to compensate.
- (BOOL)rootTerminalViewFullScreenTabBarAccessoryOverlapsContent;

// Returns YES when we should leave empty space at the top of the content area for
// where the tab bar WILL be, even though it's not currently visible or positioned there.
// This handles the transitional state when the tab bar is "on loan" to the titlebar
// accessory system but hasn't yet been positioned as an accessory.
- (BOOL)rootTerminalViewShouldLeaveEmptyAreaAtTop;
- (BOOL)rootTerminalViewShouldHideTabBarBackingWhenTabBarIsHidden;
- (VT100GridSize)rootTerminalViewCurrentSessionSize;
- (NSString *)rootTerminalViewWindowSizeViewDetailString;
- (void)rootTerminalViewWillLayoutSubviews;
- (void)rootTerminalViewDidLayoutSubviews;
// YES while the window is zooming. Layout passes are skipped then, and an
// animated zoom posts no resize notification until its last frame.
- (BOOL)rootTerminalViewIsZooming;
- (NSString *)rootTerminalViewCurrentTabSubtitle;
- (id<PSMPUAFontProvider>)rootTerminalViewPUAFontProvider;
@end

extern const NSInteger iTermRootTerminalViewWindowNumberLabelMargin;
extern const NSInteger iTermRootTerminalViewWindowNumberLabelWidth;

@interface iTermRootTerminalView : SolidColorView

// TODO: Get rid of this
@property(nonatomic, weak) id<iTermRootTerminalViewDelegate> delegate;

// The tabview occupies almost the entire window. Each tab has an identifier
// which is a PTYTab.
@property(nonatomic, readonly) PTYTabView *tabView;

// This is a sometimes-visible control that shows the tabs and lets the user
// change which is visible.
@property(nonatomic, readonly) iTermTabBarControlView *tabBarControl;

// Gray line dividing tab/title bar from content. Will be nil if a division
// view isn't needed such as for fullscreen windows or windows without a
// title bar (e.g., top-of-screen).
@property(nonatomic, readonly) NSView<iTermSolidColorView> *divisionView;

// The window's toolbelts: one at the right edge and one below a left tab bar.
@property(nonatomic, readonly) iTermToolbelts *toolbelts;

// Should the toolbelt be visible?
@property(nonatomic) BOOL shouldShowToolbelt;

// How wide the toolbelt should be. User may drag it to change.
// ALWAYS USE THE FLOOR OF THIS VALUE!
@property(nonatomic) CGFloat toolbeltWidth;

@property(nonatomic, readonly) BOOL scrollbarShouldBeVisible;

@property(nonatomic, readonly) BOOL tabBarShouldBeVisible;
@property(nonatomic, readonly) BOOL tabBarShouldBeVisibleEvenWhenOnLoan;

@property(nonatomic, readonly) CGFloat leftTabBarWidth;
@property(nonatomic, readonly) CGFloat leftTabBarPreferredWidth;

@property(nonatomic) BOOL useMetal;
@property(nonatomic, readonly) BOOL tabBarControlOnLoan;
@property(nonatomic, strong, readonly) iTermStatusBarViewController *statusBarViewController;
@property(nonatomic, readonly) iTermImageView *backgroundImage;
// Excludes the window number
@property(nonatomic, readonly) NSString *windowTitle;

- (instancetype)initWithFrame:(NSRect)frame
                        color:(NSColor *)color
               tabBarDelegate:(id<iTermTabBarControlViewDelegate, PSMTabBarControlDelegate>)tabBarDelegate
                     delegate:(id<iTermRootTerminalViewDelegate, iTermToolbeltViewDelegate>)delegate;  // TODO: This should hopefully go away

// Update the division view's frame and set it visible/hidden per |shouldBeVisible|.
- (void)updateDivisionViewAndWindowNumberLabel;

// Perform a layout pass on the toolbelt, and hide/show it as needed.
- (void)updateToolbeltFrameForWindow:(NSWindow *)thisWindow;
- (void)updateToolbeltForWindow:(NSWindow *)thisWindow;

// TODO: Don't expose this
- (void)constrainToolbeltWidth;

- (void)shutdown;

- (void)layoutSubviews;
- (void)layoutIfStatusBarChanged;

- (BOOL)tabBarShouldBeVisibleWithAdditionalTabs:(int)numberOfAdditionalTabs;

- (void)willShowTabBar;

- (void)didChangeCompactness;

- (void)windowTitleDidChangeTo:(NSString *)title;
- (void)windowNumberDidChangeTo:(NSNumber *)number;
- (void)setWindowTitleIcon:(NSImage *)icon;
- (iTermTabBarControlView *)borrowTabBarControl;
- (void)returnTabBarControlView:(iTermTabBarControlView *)tabBarControl;
- (CGFloat)maximumToolbeltWidthForViewWidth:(CGFloat)viewWidth;
- (void)updateToolbeltProportionsIfNeeded;
- (void)setToolbeltProportions:(NSDictionary *)proportions;
- (void)invalidateAutomaticTabBarBackingHiding;
- (void)setShowsWindowSize:(BOOL)showsWindowSize;
- (void)windowDidResize;
- (CGFloat)leftTabBarWidthForPreferredWidth:(CGFloat)preferredWidth contentWidth:(CGFloat)contentWidth;
// Sets the width a left or right tab bar should have when the window is wide
// enough. Doesn't change the setting.
- (void)setLeftTabBarPreferredWidthWithoutLayout:(CGFloat)preferredWidth;
- (void)updateTitleAndBorderViews;
- (void)setSubtitle:(NSString *)subtitle;
- (void)setCurrentSessionAlpha:(CGFloat)alpha;
- (void)updateProxyIcon;
- (CGFloat)compactProxyIconWidthIncludingMargin;

// Space a compact window's left or right tab bar reserves at its top for the
// stoplight buttons (left only), proxy icon, and window number. 0 for a right
// tab bar with no proxy icon or window number to show.
- (CGFloat)topInsetForCompactVerticalTabBar;

// Horizontal space the window name beside the tabs occupies, including its
// margins, or 0 when it is not shown. The tab bar's left inset must reserve it.
- (CGFloat)windowNameBesideTabsWidthIncludingMargin;

// Width the tab bar's left inset reserves before the window name: stoplight
// buttons, proxy icon, and the window number's box or its stand-in padding.
// The name's own frame comes from this too, so the space reserved and the
// position drawn cannot diverge.
- (CGFloat)widthOfDecorationsBeforeWindowNameBesideTabs;

// Re-reads the window name from the delegate and lays it out if it changed.
- (void)updateWindowNameBesideTabs;

#pragma mark - For iTermRootTerminalView+Toolbelts.swift

// Fraction (0.1-0.9) of the left column's height given to the left toolbelt.
@property(nonatomic) CGFloat leftToolbeltFraction;
// Horizontal handle between the left tab bar and the left toolbelt.
@property(nonatomic, strong) iTermDragHandleView *leftToolbeltDragHandle;
// Set while sizing a new window whose toolbelt is about to open, so the size
// accounts for a tab bar that the left tools will keep visible.
@property(nonatomic) BOOL toolbeltWillOpen;

- (iTermLayoutInputs)layoutInputsForWindow:(NSWindow *)thisWindow;
- (NSRect)toolbeltFrameInWindow:(NSWindow *)thisWindow;

@end
