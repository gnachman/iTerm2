//
//  iTermLayoutCalculatorTypes.h
//  iTerm2
//
//  The inputs and outputs of iTermLayoutCalculator and the tab position
//  constants, shared by the calculator and iTermRootTerminalView.
//

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/// Input parameters for layout calculation.
/// All dimensions are in points.
typedef struct {
    /// Size of the window's content view
    CGFloat contentViewWidth;
    CGFloat contentViewHeight;

    /// Tab bar dimensions
    CGFloat tabBarHeight;
    CGFloat leftTabBarWidth;

    /// Toolbelt dimensions
    CGFloat toolbeltWidth;
    BOOL shouldShowToolbelt;

    /// The left toolbelt holds the tools assigned to the left side. It shares
    /// the left column with the tab bar, below the tabs.
    BOOL shouldShowLeftToolbelt;
    /// Fraction (0.1-0.9) of the left column's height given to the left toolbelt.
    CGFloat leftToolbeltFraction;

    /// Status bar
    CGFloat statusBarHeight;
    BOOL hasStatusBar;
    BOOL statusBarOnTop;  // YES for top, NO for bottom

    /// Tab bar state flags
    BOOL tabBarVisible;
    BOOL tabBarOnLoan;
    BOOL tabBarFlashing;
    BOOL tabBarShouldBeAccessory;
    BOOL tabBarAccessoryOverlapsContent;

    /// Fullscreen state
    BOOL enteringFullscreen;
    BOOL inFullscreen;

    /// Tab position (PSMTab_TopTab, PSMTab_BottomTab, PSMTab_LeftTab, PSMTab_RightTab)
    int tabPosition;

    /// Division view
    BOOL divisionViewVisible;
    CGFloat divisionViewHeight;

    /// Notch inset (for MacBooks with notch in fullscreen)
    CGFloat notchInset;

    /// Whether to leave empty area at top for transitional tab bar state
    BOOL shouldLeaveEmptyAreaAtTop;

    /// Whether to draw window title in place of tab bar
    BOOL drawWindowTitleInPlaceOfTabBar;

    /// Height of the window title drawn in place of the tab bar. It can be
    /// less than tabBarHeight, which leaves room for rich tab content.
    CGFloat windowTitleInPlaceOfTabBarHeight;
} iTermLayoutInputs;

/// Output frame rects from layout calculation.
typedef struct {
    /// Frame for the tab view (main content area)
    CGRect tabViewFrame;

    /// Frame for the status bar container
    CGRect statusBarFrame;

    /// Frame for the toolbelt
    CGRect toolbeltFrame;

    /// Frame for the tab bar
    CGRect tabBarFrame;

    /// Decoration heights (space consumed by decorations at top/bottom)
    CGFloat decorationHeightTop;
    CGFloat decorationHeightBottom;
} iTermLayoutOutputs;

// Tab position constants (matching PSMTabBarControl)
extern const int kLayoutTabPositionTop;
extern const int kLayoutTabPositionBottom;
extern const int kLayoutTabPositionLeft;
extern const int kLayoutTabPositionRight;

NS_ASSUME_NONNULL_END
