//
//  PSMTabBarControl.h
//  PSMTabBarControl
//
//  Created by John Pannell on 10/13/05.
//  Copyright 2005 Positive Spin Media. All rights reserved.
//

#import <Cocoa/Cocoa.h>

#import "PSMCachedTitle.h"
#import "PSMProgressIndicator.h"
#import "PSMTabGroup.h"

NS_ASSUME_NONNULL_BEGIN

// Set to 1 to enable drag performance debugging (timestamp overlay and NSLog statements)
#define PSM_DEBUG_DRAG_PERFORMANCE 0

extern NSString *const kPSMModifierChangedNotification;
extern NSString *const kPSMTabModifierKey;  // Key for user info dict in modifier changed notification

extern NSString *const PSMTabDragDidEndNotification;
extern NSString *const PSMTabDragDidBeginNotification;

// internal cell border
extern const CGFloat kSPMTabBarCellInternalXMargin;

// padding between objects
extern const CGFloat kPSMTabBarCellPadding;
extern const CGFloat kPSMTabBarCellIconPadding;
// fixed size objects
extern const CGFloat kPSMMinimumTitleWidth;
extern const CGFloat kPSMTabBarIndicatorWidth;
extern const CGFloat kPSMTabBarIconWidth;
// How long after the pointer last moved over the bar it stops holding tabs.
extern const NSTimeInterval PSMTabBarPointerHoldInterval;
extern const CGFloat kPSMHideAnimationSteps;
extern const CGSize PSMTabBarGraphicSize;
extern const CGFloat PSMTabBarGraphicMargin;

// Value used in _currentStep to indicate that resizing operation is not in progress
extern const NSInteger kPSMIsNotBeingResized;

// Value used in _currentStep when a resizing operation has just been started
extern const NSInteger kPSMStartResizeAnimation;

@class PSMRolloverButton;
@class PSMTabBarCell;
@class PSMTabRichLine;
@class PSMTabBarControl;
@protocol PSMTabStyle;

typedef NSString *PSMTabBarControlOptionKey NS_EXTENSIBLE_STRING_ENUM;
extern PSMTabBarControlOptionKey PSMTabBarControlOptionColoredSelectedTabOutlineStrength;  // NSNumber in 0-3
extern PSMTabBarControlOptionKey PSMTabBarControlOptionMinimalStyleBackgroundColorDifference;  // Number in 0-1
extern PSMTabBarControlOptionKey PSMTabBarControlOptionMinimalBackgroundAlphaValue;  // Number in 0-1
extern PSMTabBarControlOptionKey PSMTabBarControlOptionMinimalTextLegibilityAdjustment;  // Number >= 0
extern PSMTabBarControlOptionKey PSMTabBarControlOptionColoredMinimalOutlineStrength;  // Number in 0-1
extern PSMTabBarControlOptionKey PSMTabBarControlOptionColoredUnselectedTabTextProminence;  // NSNumber in 0-0.5
extern PSMTabBarControlOptionKey PSMTabBarControlOptionDimmingAmount;  // Double in 0-1
extern PSMTabBarControlOptionKey PSMTabBarControlOptionMinimalStyleTreatLeftInsetAsPartOfFirstTab;  // Boolean
extern PSMTabBarControlOptionKey PSMTabBarControlOptionMinimumSpaceForLabel;  // NSNumber CFGloat points
extern PSMTabBarControlOptionKey PSMTabBarControlOptionHighVisibility;  // NSNumber boolean
extern PSMTabBarControlOptionKey PSMTabBarControlOptionColoredDrawBottomLineForHorizontalTabBar;  // NSNumber boolean
extern PSMTabBarControlOptionKey PSMTabBarControlOptionFontSizeOverride;  // NSNumber double
extern PSMTabBarControlOptionKey PSMTabBarControlOptionMinimalSelectedTabUnderlineProminence;  // NSNumber double in 0-1
extern PSMTabBarControlOptionKey PSMTabBarControlOptionDragEdgeHeight;  // NSNumber CGFloat
extern PSMTabBarControlOptionKey PSMTabBarControlOptionAttachedToTitleBar;  // NSNumber bool, 10.16+
extern PSMTabBarControlOptionKey PSMTabBarControlOptionHTMLTitleMode;  // NSNumber PSMHTMLTitleMode
extern PSMTabBarControlOptionKey PSMTabBarControlOptionMinimalNonSelectedColoredTabAlpha;  // NSNumber CGFloat in 0-1
extern PSMTabBarControlOptionKey PSMTabBarControlOptionTextColor;  // NSColor
extern PSMTabBarControlOptionKey PSMTabBarControlOptionLightModeInactiveTabDarkness;  // NSNumber in 0-1
extern PSMTabBarControlOptionKey PSMTabBarControlOptionDarkModeInactiveTabDarkness;  // NSNumber in 0-1
extern PSMTabBarControlOptionKey PSMTabBarControlOptionPUAFontProvider;  // id<PSMPUAFontProvider> for Private Use Area characters
// NSNumber bool. When the bar is too short for a subtitle line, whether a style shows the subtitle on
// the title line (YES, the default when nil) or not at all (NO).
extern PSMTabBarControlOptionKey PSMTabBarControlOptionFoldsSubtitleIntoTitle;

// Tab views controlled by the tab bar may expect this protocol to be conformed to by their delegate.
@protocol PSMTabViewDelegate<NSTabViewDelegate>
- (void)tabView:(NSTabView *)tabView willRemoveTabViewItem:(NSTabViewItem *)tabViewItem;
- (void)tabView:(NSTabView *)tabView willAddTabViewItem:(NSTabViewItem *)tabViewItem;
- (void)tabView:(NSTabView *)tabView willInsertTabViewItem:(NSTabViewItem *)tabViewItem atIndex:(int)index;
// See PSMTabBarControlDelegate.
- (void)tabView:(NSTabView *)tabView doubleClickTabViewItem:(NSTabViewItem *)tabViewItem fromSelectionToggle:(BOOL)fromSelectionToggle;
- (NSDragOperation)tabView:(NSTabView *)tabView draggingEnteredTabBarForSender:(id<NSDraggingInfo>)sender;
- (BOOL)tabView:(NSTabView *)tabView shouldAcceptDragFromSender:(id<NSDraggingInfo>)sender;
- (nullable NSTabViewItem *)tabView:(NSTabView *)tabView unknownObjectWasDropped:(id <NSDraggingInfo>)sender;
@optional
// Outlines `tabViewItem` to show it is the one a tab switcher will select, or removes the
// outline if it is nil.
- (void)tabView:(NSTabView *)tabView setPreviewedTabViewItem:(nullable NSTabViewItem *)tabViewItem;
// Where the tab bar is on screen, so a tab switcher can avoid covering it, or NSZeroRect if it is
// not showing.
- (NSRect)tabBarScreenFrameForTabView:(NSTabView *)tabView;
// Closes `tabViewItem` as its close button would, including any confirmation.
- (void)tabView:(NSTabView *)tabView closeTabViewItemWithConfirmation:(NSTabViewItem *)tabViewItem;
@end

// These methods are KVO-observed.
@protocol PSMTabBarControlRepresentedObjectIdentifierProtocol<NSObject>
@optional
- (BOOL)isProcessing;
- (void)setIsProcessing:(BOOL)processing;
- (nullable NSImage *)icon;
- (void)setIcon:(nullable NSImage *)icon;
- (int)objectCount;
- (void)setObjectCount:(int)objectCount;
- (nullable NSImage *)psmTabGraphic;
- (nullable NSColor *)psmTabStatusSubtitleColor;
// Rich content lines to draw in place of the title and subtitle, or nil to draw
// those as usual.
- (nullable NSArray<PSMTabRichLine *> *)psmTabRichLines;
@end

@protocol PSMTabBarControlDelegate<NSTabViewDelegate>
// Set object count, icon, etc.
- (void)tabView:(NSTabView *)tabView updateStateForTabViewItem:(NSTabViewItem *)tabViewItem;
@optional
- (NSDragOperation)tabView:(NSTabView *)aTabView
    draggingEnteredTabBarForSender:(id<NSDraggingInfo>)tabView;
- (BOOL)tabView:(NSTabView *)tabView shouldAcceptDragFromSender:(id<NSDraggingInfo>)sender;

// The pointer stopped holding the tab bar (see pointerIsHoldingTabs): it left
// the bar or stopped moving over it. A search or sort may hold back changes
// to what the bar shows while the pointer holds it, so nothing moves under it.
- (void)tabViewPointerDidReleaseTabBar:(NSTabView *)tabView;

// Return NO to hide every tab's activity indicator, whether it would show
// the busy state or progress. Defaults to YES. Call
// -updateActivityIndicators when the answer changes.
- (BOOL)tabViewShouldShowActivityIndicators:(NSTabView *)tabView;

//Standard NSTabView methods
- (BOOL)tabView:(NSTabView *)aTabView shouldCloseTabViewItem:(NSTabViewItem *)tabViewItem;
- (void)tabView:(NSTabView *)aTabView didCloseTabViewItem:(NSTabViewItem *)tabViewItem;

//"Spring-loaded" tabs methods
- (NSArray *)allowedDraggedTypesForTabView:(NSTabView *)aTabView;
- (void)tabView:(NSTabView *)aTabView acceptedDraggingInfo:(id <NSDraggingInfo>)draggingInfo onTabViewItem:(NSTabViewItem *)tabViewItem;

//Contextual menu method
- (nullable NSMenu *)tabView:(NSTabView *)aTabView menuForTabViewItem:(NSTabViewItem *)tabViewItem;
// Contextual menu for a right-click on a tab group's chip (checked with
// -respondsToSelector:, like the other methods here).
- (nullable NSMenu *)tabView:(NSTabView *)aTabView menuForTabGroup:(NSString *)tabGroupIdentifier;
// A single click on a tab group's chip: toggle the group's collapsed state
// (checked with -respondsToSelector:).
- (void)tabView:(NSTabView *)aTabView toggleCollapseOfTabGroup:(NSString *)tabGroupIdentifier;
// Whether dragging a group's chip may start. YES if unimplemented.
- (BOOL)tabView:(NSTabView *)aTabView shouldDragTabGroup:(NSString *)tabGroupIdentifier;

//Drag and drop methods
- (BOOL)tabView:(NSTabView *)aTabView shouldDragTabViewItem:(NSTabViewItem *)tabViewItem fromTabBar:(PSMTabBarControl *)tabBarControl;
- (BOOL)tabView:(NSTabView *)aTabView shouldDropTabViewItem:(NSTabViewItem *)tabViewItem inTabBar:(nullable PSMTabBarControl *)tabBarControl moveSourceWindow:(nullable BOOL *)moveSourceWindow;
- (void)tabView:(NSTabView*)aTabView willDropTabViewItem:(NSTabViewItem *)tabViewItem inTabBar:(PSMTabBarControl *)tabBarControl;
// `groupID` is the tab group whose bracket the drop landed inside (the tab
// should join it), or nil when it landed outside every group. Passed
// explicitly so the delegate never has to read drop context back out of the
// shared drag assistant.
- (void)tabView:(NSTabView*)aTabView
    didDropTabViewItem:(NSTabViewItem *)tabViewItem
              inTabBar:(PSMTabBarControl *)tabBarControl
    joiningGroupWithID:(nullable NSString *)groupID;
// A whole tab group was dropped onto `destTabBar` (this window's or another's)
// during a chip drag. `members` are the group's member tabs in order; insert them
// before `anchor` (or at the end if nil), carrying the group's definition. The
// delegate must move the whole block, not resolve per-tab membership. A non-nil
// `parentGroupID` is the top-level group the drop landed inside, which the
// dropped group becomes a sub-group of.
- (void)tabView:(NSTabView*)aTabView
    dropGroupWithID:(NSString *)groupID
            members:(NSArray<NSTabViewItem *> *)members
           inTabBar:(PSMTabBarControl *)destTabBar
  beforeTabViewItem:(nullable NSTabViewItem *)anchor
      parentGroupID:(nullable NSString *)parentGroupID;
// A whole tab group was dropped outside any tab bar: tear it off into a new
// window positioned at `screenPoint` (top-left), carrying the group's definition.
- (void)tabView:(NSTabView*)aTabView
    tearOffGroupWithID:(NSString *)groupID
               members:(NSArray<NSTabViewItem *> *)members
         atScreenPoint:(NSPoint)screenPoint;
// Whether a drag that starts on one of `items`, the multiple selection in bar
// order, should take them all along. When this returns NO the drag moves only
// the pressed tab. Not implementing it means YES.
- (BOOL)tabView:(NSTabView *)aTabView
    shouldDragTabViewItems:(NSArray<NSTabViewItem *> *)items
                fromTabBar:(PSMTabBarControl *)tabBarControl
    NS_SWIFT_NAME(tabView(_:shouldDragTabViewItems:fromTabBar:));
// Several selected tabs were dragged together and dropped onto `destTabBar`
// (this window's or another's). `items` are in bar order. They should end up
// next to each other, in that order, before `anchor` (or at the end if nil).
// When the drop lands inside a tab group, `groupID` names it and they all join
// it, as a single tab dropped there would. A multiple selection is dragged as
// one only when the delegate implements this and the next method.
- (void)tabView:(NSTabView *)aTabView
    dropTabViewItems:(NSArray<NSTabViewItem *> *)items
            inTabBar:(PSMTabBarControl *)destTabBar
   beforeTabViewItem:(nullable NSTabViewItem *)anchor
  joiningGroupWithID:(nullable NSString *)groupID
    NS_SWIFT_NAME(tabView(_:dropTabViewItems:inTabBar:beforeTabViewItem:joiningGroupWithID:));
// Several selected tabs were dragged together and dropped outside any tab bar:
// move them, in order, to a new window positioned at `screenPoint` (top-left).
- (void)tabView:(NSTabView *)aTabView
    tearOffTabViewItems:(NSArray<NSTabViewItem *> *)items
          atScreenPoint:(NSPoint)screenPoint
    NS_SWIFT_NAME(tabView(_:tearOffTabViewItems:atScreenPoint:));

//Tear-off tabs methods
- (nullable NSImage *)tabView:(NSTabView *)aTabView imageForTabViewItem:(NSTabViewItem *)tabViewItem styleMask:(NSWindowStyleMask *)styleMask;
- (nullable PSMTabBarControl *)tabView:(NSTabView *)aTabView newTabBarForDraggedTabViewItem:(NSTabViewItem *)tabViewItem atPoint:(NSPoint)point;
- (void)tabView:(NSTabView *)aTabView closeWindowForLastTabViewItem:(NSTabViewItem *)tabViewItem;
- (BOOL)tabViewDragShouldExitWindow:(NSTabView *)tabView;

//Overflow menu validation
- (BOOL)tabView:(NSTabView *)aTabView validateOverflowMenuItem:(NSMenuItem *)menuItem forTabViewItem:(NSTabViewItem *)tabViewItem;

//tab bar hiding methods
- (void)tabView:(NSTabView *)aTabView tabBarDidHide:(PSMTabBarControl *)tabBarControl;
- (void)tabView:(NSTabView *)aTabView tabBarDidUnhide:(PSMTabBarControl *)tabBarControl;

//tooltips
- (nullable NSString *)tabView:(NSTabView *)aTabView toolTipForTabViewItem:(NSTabViewItem *)tabViewItem;

//accessibility
- (NSString *)accessibilityStringForTabView:(NSTabView *)aTabView objectCount:(int)objectCount;

- (void)tabView:(NSTabView *)tabView willRemoveTabViewItem:(NSTabViewItem *)tabViewItem;
- (void)tabView:(NSTabView *)tabView willAddTabViewItem:(NSTabViewItem *)tabViewItem;
- (void)tabView:(NSTabView *)tabView willInsertTabViewItem:(NSTabViewItem *)tabViewItem atIndex:(int) index;
- (void)tabViewDidChangeNumberOfTabViewItems:(NSTabView *)tabView;

// iTerm add-on
- (void)setTabColor:(nullable NSColor *)aColor forTabViewItem:(NSTabViewItem *) tabViewItem;
- (nullable NSColor*)tabColorForTabViewItem:(NSTabViewItem*)tabViewItem;
// `fromSelectionToggle` is YES for a Cmd-double-click: its first click toggled
// the tab in the multiple selection, and the bar has already put the selection
// back as it was, whether or not Cmd is still down.
- (void)tabView:(NSTabView *)tabView doubleClickTabViewItem:(NSTabViewItem *)tabViewItem fromSelectionToggle:(BOOL)fromSelectionToggle;
- (void)tabViewDoubleClickTabBar:(NSTabView *)tabView;
- (void)setModifier:(int)mask;
- (void)fillPath:(NSBezierPath*)path;
- (void)tabView:(NSTabView *)tabView closeTab:(id)identifier button:(int)button;
- (nullable NSTabViewItem *)tabView:(NSTabView *)tabView unknownObjectWasDropped:(id <NSDraggingInfo>)sender;
- (nullable id)tabView:(PSMTabBarControl *)tabView valueOfOption:(PSMTabBarControlOptionKey)option;
- (void)tabViewDidClickAddTabButton:(PSMTabBarControl *)tabView;
- (BOOL)tabViewShouldDragWindow:(NSTabView *)tabView event:(NSEvent *)event;
- (BOOL)tabViewShouldAllowDragOnAddTabButton:(NSTabView *)tabView;
// tabView is nil while the bar is set up, before it has a tab view.
- (CGFloat)tabViewDesiredTabBarHeight:(nullable NSTabView *)tabView;
// Whether tabs show rich content (see -psmTabRichLines), which changes their
// shape in some styles.
- (BOOL)tabViewShowsRichTabContent:(NSTabView *)tabView;

@end

enum {
    PSMTab_SelectedMask = 1 << 1,
    PSMTab_LeftIsSelectedMask = 1 << 2,
    PSMTab_RightIsSelectedMask = 1 << 3,
    PSMTab_PositionLeftMask = 1 << 4,
    PSMTab_PositionMiddleMask = 1 << 5,
    PSMTab_PositionRightMask = 1 << 6,
    PSMTab_PositionSingleMask = 1 << 7
};

typedef NS_ENUM(int, PSMTabPosition) {
    PSMTab_TopTab = 0,
    PSMTab_BottomTab = 1,
    PSMTab_LeftTab = 2,
    PSMTab_RightTab = 3,
};

extern const CGFloat PSMTabBarProgressBarHeight;

// This view provides a control interface to manage a regular NSTabView.  It looks and works like
// the tabbed browsing interface of many popular browsers.
@interface PSMTabBarControl : NSControl<
  NSDraggingSource,
  NSAccessibilityGroup,
  PSMProgressIndicatorDelegate,
  PSMTabViewDelegate>

// control configuration
@property(nonatomic, assign) BOOL disableTabClose;
// Set transiently while capturing the plain-tab drag image so the bar-level run
// decoration (chip + enclosing outline) is left out of it. The live bar keeps
// its decoration during the drag so groups remain visible as drop targets.
@property(nonatomic, assign) BOOL suppressTabGroupRunDecoration;

// Whether any chip may head a section (see -[PSMTabGroup isSectionHeading]).
// When NO, the bar doesn't ask the data source while drawing.
@property(nonatomic, assign) BOOL hasSectionHeadings;
// How tall a section heading is: one line of text and a little room.
@property(nonatomic, readonly) CGFloat sectionHeadingHeight;
// The point size of section headings: that of the tab titles.
@property(nonatomic, readonly) CGFloat sectionHeadingFontSize;
// How far a vertical bar's tabs under a section heading sit in from its
// leading edge.
@property(nonatomic, readonly) CGFloat sectionTabIndent;
// How far in from a section heading's leading edge its text starts and the
// guide line beside its tabs runs. At most sectionTabIndent.
@property(nonatomic, readonly) CGFloat sectionGuideOffset;
// Set transiently while capturing a group drag image: when non-nil, only this
// group's decoration and its sub-groups' are drawn. A sub-group's image then
// leaves out the outline of the parent it sits in.
@property(nonatomic, copy, nullable) NSString *onlyTabGroupRunDecorationIdentifier;
// YES while a collapse/expand slide is running. A style can clip each cell's
// drawing to its frame during the slide so a shrinking member's title cannot
// overflow past the group outline.
@property(nonatomic, readonly) BOOL collapseAnimating;
@property(nonatomic, assign) PSMTabBarOrientation orientation;
@property(nonatomic, retain) id<PSMTabStyle> style;
@property(nonatomic, assign) BOOL hideForSingleTab;
@property(nonatomic, assign) BOOL showAddTabButton;
@property(nonatomic, assign) int cellMinWidth;
@property(nonatomic, assign) int cellMaxWidth;
@property(nonatomic, assign) int cellOptimumWidth;
// Tab width used when the bar is scrollable: the fixed width for equal-sized tabs, and the minimum
// width for uneven tabs. Distinct from cellOptimumWidth, which applies to the non-scrollable bar.
@property(nonatomic, assign) int scrollableTabWidth;
@property(nonatomic, assign) int pinnedTabWidth;
@property(nonatomic, assign) BOOL sizeCellsToFit;
@property(nonatomic, assign) BOOL stretchCellsToFit;
@property(nonatomic, assign) BOOL useOverflowMenu;
@property(nonatomic, assign) BOOL allowsBackgroundTabClosing;
@property(nonatomic, assign) BOOL allowsResizing;
@property(nonatomic, assign) BOOL selectsTabsOnMouseDown;
@property(nonatomic, assign) BOOL automaticallyAnimates;
@property(nonatomic, assign) int tabLocation;
@property(nonatomic, assign) int minimumTabDragDistance;
@property(nonatomic, readonly) BOOL lainOutWithOverflow;

// If off (the default) always ellipsize the ends of tab titles that don't fit.
// Of on, ellipsize the start if more tabs share a prefix than a suffix.
@property(nonatomic, assign) BOOL smartTruncation;

@property(nonatomic, retain, nullable) IBOutlet NSTabView *tabView;
@property(nonatomic, weak, nullable) id<PSMTabBarControlDelegate> delegate;
// Supplies tab-group definitions (name/color by identifier) for chip
// rendering. Owned by the window controller; held weakly here.
@property(nonatomic, weak, nullable) id<PSMTabGroupDataSource> tabGroupDataSource;
@property(nonatomic, retain, nullable) id partnerView;
@property(nonatomic, readonly, nullable) NSButton *overflowPopUpButton;
@property(nonatomic, assign) BOOL ignoreTrailingParentheticalsForSmartTruncation;

// control characteristics
+ (NSBundle *)bundle;
+ (BOOL)isAnyDragInProgress;

- (void)changeIdentifier:(nullable id)newIdentifier atIndex:(int)theIndex;
- (void)moveTabAtIndex:(NSInteger)i1 toIndex:(NSInteger)i2;

// the buttons
- (nullable PSMRolloverButton *)addTabButton;

// tab information
- (NSMutableArray *)representedTabViewItems;
- (int)numberOfVisibleTabs;
// The bar's cells, including group chips and pinned cells. Exposed so a test can
// populate a window-free bar without going through the KVO binding that
// -addTabViewItem: sets up.
- (NSMutableArray *)cells;

// Multiple selection. Shift-clicking a tab selects every tab from the active
// tab through the clicked tab. Cmd-clicking a tab in the key window adds it to
// the selection or takes it out; in a background window it just switches tabs.
// Neither changes the active tab. A Shift-clicked range always includes it, but
// Cmd-clicking it takes it out of the selection (or puts it back) while it
// stays the tab on show. A new selection starts from the active tab. A
// Cmd-double-click is a double-click and leaves the selection as it was. Any
// change of the active tab, a click without Shift or Cmd, moving a tab, or
// fewer than two selected tabs ends it. Collapsing a group deselects its tabs.
//
// The selected tabs in bar order, which may or may not include the active tab.
// Empty unless at least two tabs are selected. A tab in the overflow menu or
// hidden in a collapsed group never counts, so it is never acted on unseen.
@property(nonatomic, readonly) NSArray<NSTabViewItem *> *multiSelectedTabViewItems;
// The cells drawn with the selection tint: every selected tab in view, the
// active tab included when it is selected. Public for tests.
@property(nonatomic, readonly) NSArray<PSMTabBarCell *> *multiSelectionTintedCells;
- (void)clearTabMultiSelection;
// The tab cells from `anchor` through `target` inclusive, in bar order, leaving
// out group chips, placeholders, and cells not drawn in the bar. Empty if either
// cell is not in the bar.
- (NSArray<PSMTabBarCell *> *)selectableTabCellsFromCell:(PSMTabBarCell *)anchor
                                                  toCell:(PSMTabBarCell *)target
    NS_SWIFT_NAME(selectableTabCells(from:to:));

// special effects
- (void)hideTabBar:(BOOL)hide animate:(BOOL)animate;
- (BOOL)isTabBarHidden;

// internal bindings methods also used by the tab drag assistant
- (void)bindPropertiesForCell:(PSMTabBarCell *)cell andTabViewItem:(NSTabViewItem *)item;
- (void)removeTabForCell:(PSMTabBarCell *)cell;

// How far the scrollable tab bar is scrolled along its scroll axis (y for a vertical bar, x for a
// horizontal one), in points. 0 unless the scrollable tab bar is enabled and in use. The tab drag
// assistant reads this so it lays cells out at the same scrolled positions reallyUpdate: gives them.
@property(nonatomic, readonly) CGFloat scrollOffset;

// Length of the scrollable tab region along the scroll axis. For a horizontal bar this stops short of
// the pinned add-tab button on the right; a tab whose frame extends past this length is (partly) in the
// button margin. Styles read it to decide how to draw a tab that straddles that edge.
@property(nonatomic, readonly) CGFloat scrollViewportLength;

// Where drawing tabs is clipped along the scroll axis, on the trailing side: past it, nothing a style
// draws for the tabs shows. The bar's full length when tabs aren't clipped, as when they all fit.
@property(nonatomic, readonly) CGFloat tabDrawingTrailingClip;

#pragma mark - iTerm add-ons

// Internal inset. Ensures nothing but background is drawn in this are.
@property(nonatomic, assign) NSEdgeInsets insets;
@property(nonatomic) CGFloat height;

// A view shown at the top of a vertical bar, such as a search field. It is
// centered in a band of topAccessoryBandHeight points at the bottom of
// insets.top, so whoever sets the insets reserves the band by including it.
// Hidden on a horizontal bar.
@property(nonatomic, retain, nullable) NSView *topAccessoryView;
@property(nonatomic) CGFloat topAccessoryBandHeight;

// While a search is active, its query. Styles highlight matches in the text
// they draw for tabs (see PSMTabSearchHighlight).
@property(nonatomic, copy, nullable) NSString *searchHighlightQuery;

// The order to show tabs in, when it isn't the tab view's, or nil. It
// changes only where cells are drawn: the tab view's order is unchanged.
// Items not listed are shown after the rest, in tab view order. Drags should
// be refused while it is set, since a drop position means a tab view index.
@property(nonatomic, copy, nullable) NSArray<NSTabViewItem *> *displayOrder;

// Whether the pointer is over the bar, in a window that's frontmost there,
// and either a mouse button is down or it has moved (or clicked, dragged, or
// scrolled) within the last PSMTabBarPointerHoldInterval seconds. A
// pointer resting over the bar doesn't hold tabs in place, or the bar could
// go on showing stale state indefinitely.
@property(nonatomic, readonly) BOOL pointerIsHoldingTabs;
// For tests: overrides pointerIsHoldingTabs when not nil.
@property(nonatomic, retain, nullable) NSNumber *pointerIsHoldingTabsForTesting;
// For tests of the hold logic itself. Each replaces one input when set: the
// hit test for whether the pointer is over the bar, NSEvent's pressed mouse
// buttons, the clock (seconds, like systemUptime), and scheduling the idle
// check (the block gets the delay; the test calls pointerIdleTimerDidFire).
@property(nonatomic, retain, nullable) NSNumber *pointerIsInsideForTesting;
@property(nonatomic, retain, nullable) NSNumber *pressedMouseButtonsForTesting;
@property(nonatomic, copy, nullable) NSTimeInterval (^pointerClockForTesting)(void);
@property(nonatomic, copy, nullable) void (^pointerIdleTimerSchedulerForTesting)(NSTimeInterval delay);
// For tests: the multiple selection. Setting it replaces the selection with
// `items` without clicking; reading it gives multiSelectedTabViewItems.
@property(nonatomic, copy) NSArray<NSTabViewItem *> *multiSelectedTabViewItemsForTesting;
// For tests: whether the tabs' window counts as key (or main in the active
// app), which decides whether a Cmd-click toggles a tab in the multiple
// selection, when not nil. A test host that isn't the active app has no key
// window.
@property(nonatomic, retain, nullable) NSNumber *windowIsKeyForTesting;
// Draw as in the active window whatever window the bar is in. For a picture of
// a tab bar, such as the theme preview in Settings.
@property(nonatomic) BOOL drawsAsIfInActiveWindow;
// Whether to draw as in the active window: the bar's window is main in the
// active app, or drawsAsIfInActiveWindow is set.
@property(nonatomic, readonly) BOOL windowIsMainAndAppIsActive;
// Like windowIsMainAndAppIsActive, but for what only the key window gets.
@property(nonatomic, readonly) BOOL windowIsKeyForDrawing;
// The pointer entered, moved, clicked, dragged, or scrolled over the bar.
- (void)pointerDidMove;
// The idle check. Public for tests.
- (void)pointerIdleTimerDidFire;

- (void)setTabColor:(nullable NSColor *)aColor forTabViewItem:(NSTabViewItem *) tabViewItem;
- (nullable NSColor*)tabColorForTabViewItem:(NSTabViewItem*)tabViewItem;
// Push every tab's group membership at once: identifiers[i] is the group id
// (NSString) of the tab represented by tabViewItems[i], or NSNull for no
// group. Cells are matched by tab view item, never by position -- mid-drag
// the dragged tab's cell is a placeholder and absent, so positional pairing
// would shift every later tab's id. The control groups contiguous cells
// sharing an identifier into one run and draws that run's chip using
// attributes from tabGroupDataSource. Chips are re-derived and the bar
// relaid out at most once per call.
- (void)setTabGroupIdentifiers:(NSArray *)identifiers
               forTabViewItems:(NSArray<NSTabViewItem *> *)tabViewItems;
// Like -setTabGroupIdentifiers:forTabViewItems:, also pushing each tab's
// parent group (NSString, or NSNull for a top-level group or no group).
// Nesting is one level deep: a sub-group's run, headed by its own chip, is
// drawn inside its parent's run. A nil `parentIdentifiers` leaves parents
// untouched.
- (void)setTabGroupIdentifiers:(NSArray *)identifiers
             parentIdentifiers:(nullable NSArray *)parentIdentifiers
               forTabViewItems:(NSArray<NSTabViewItem *> *)tabViewItems;

// Push per-tab collapsed state (parallel to setTabGroupIdentifiers:). A
// collapsed member stays in the cell list and the tab view but is hidden in the
// bar. `flags` are NSNumber booleans matched to `tabViewItems` by identity.
- (void)setTabGroupCollapsedFlags:(NSArray<NSNumber *> *)flags
                  forTabViewItems:(NSArray<NSTabViewItem *> *)tabViewItems;
// Like -setTabGroupCollapsedFlags:forTabViewItems:, also pushing whether each
// tab's PARENT group is collapsed (NSNumber booleans; a nil array leaves them
// untouched). `flags` must already be YES for such a tab; this flag only
// decides that the sub-group's chip is hidden along with its tabs.
- (void)setTabGroupCollapsedFlags:(NSArray<NSNumber *> *)flags
             parentCollapsedFlags:(nullable NSArray<NSNumber *> *)parentFlags
                  forTabViewItems:(NSArray<NSTabViewItem *> *)tabViewItems;

// Enumerate each fully collapsed group's chip with its (derived) member count.
- (void)enumerateCollapsedTabGroupChipsWithBlock:(void (NS_NOESCAPE ^)(PSMTabBarCell *chip,
                                                                       NSInteger memberCount,
                                                                       NSString *groupID))block
    NS_SWIFT_NAME(enumerateCollapsedTabGroupChips(block:));

// The icon a collapsed group's chip shows for its hidden members, from the
// tabGroupDataSource, or nil. Styles call this while drawing a collapsed chip.
- (nullable NSImage *)attentionImageForTabGroupIdentifier:(NSString *)groupID;

// The rich content lines a collapsed group's chip shows below its name, from
// the tabGroupDataSource, or nil to show only the name, as when the style
// doesn't show lines on collapsed chips.
- (nullable NSArray<PSMTabRichLine *> *)richLinesForTabGroupIdentifier:(NSString *)groupID;

// Call when the attention icon of a group may have changed (a member's icon
// changed while the group is collapsed). Redraws the group's chip.
- (void)tabGroupAttentionDidChangeForIdentifier:(NSString *)groupID;

// The id of the collapsed group the in-flight drag would join if dropped now, or
// nil. Styles highlight that group's chip as the drop target (a collapsed group
// draws no member cells, so the opening-slot affordance is invisible).
- (nullable NSString *)collapsedTabGroupDropTargetIdentifier;

// Pure helpers for making group chips first-class cells (window-free, so
// they're unit-tested directly).
//
// Insert a chip cell before each contiguous run of tab cells that share a
// non-nil tabGroupIdentifier. `tabCells` must contain only tab cells (no
// chips); returns a new array of tab + chip cells.
+ (NSArray<PSMTabBarCell *> *)cellsByInsertingTabGroupChipsInto:(NSArray<PSMTabBarCell *> *)tabCells
                                                   controlView:(nullable PSMTabBarControl *)controlView
    NS_SWIFT_NAME(cellsByInsertingTabGroupChips(into:controlView:));
// Like cellsByInsertingTabGroupChipsInto:, but tolerates a cell list that
// already contains placeholder cells mid-drag: placeholders are copied through
// untouched and are transparent when detecting contiguous runs (a group split
// only by placeholders stays one run), and any stray chip cells are dropped and
// re-derived. Used to keep chips visible during a drag without disturbing the
// pure tab/placeholder index math the drag relies on.
+ (NSArray<PSMTabBarCell *> *)cellsByInsertingDragChipsInto:(NSArray<PSMTabBarCell *> *)cells
                                                controlView:(nullable PSMTabBarControl *)controlView
    NS_SWIFT_NAME(cellsByInsertingDragChips(into:controlView:));

// Enumerate each tab-group run for drawing: for every chip cell, the union
// rect of its run and the run's first tab cell. Placeholders are transparent
// to run detection (a group split only by drag placeholders stays one run);
// an "end of group" join slot past the last member is unioned in so the
// outline encloses the slot it drops into; the run ends at another chip, an
// overflowed cell, or a different group id. `rectForCell` maps a cell to the
// rect unioned for it (styles differ, e.g. Tahoe insets to the background
// rect); nil uses raw frames. Runs with no member tabs are skipped. This is
// the single authority for run detection so styles and drag code cannot
// drift.
- (void)enumerateTabGroupRunsWithRect:(NSRect (^ _Nullable)(PSMTabBarCell *cell))rectForCell
                                block:(void (NS_NOESCAPE ^)(PSMTabBarCell *chip,
                                                            NSRect tabsRect,
                                                            PSMTabBarCell *firstTab,
                                                            NSString *groupID))block
    NS_SWIFT_NAME(enumerateTabGroupRuns(rectForCell:block:));

// YES if the real cell immediately before `chip` (skipping placeholders) belongs
// to a group, so that group's right outset already covers the shared inter-group
// gap and `chip`'s group must NOT also outset its left edge. Computed over the
// cells directly (no NSArray->Swift bridge) so the draw path can call it per run
// per frame without allocating.
- (BOOL)cellPrecedingChipCoversInterGroupGap:(PSMTabBarCell *)chip
    NS_SWIFT_NAME(cellPrecedingChipCoversInterGroupGap(_:));

// The first real cell after `chip`'s run that is NOT a member of `groupID` (a
// chip, or a differently-grouped/ungrouped tab), skipping placeholders; nil if
// the run reaches the end. Used to clamp a vertical run's pill bottom. Computed
// over the cells directly (no NSArray->Swift bridge).
- (nullable PSMTabBarCell *)firstNonMemberCellAfterChip:(PSMTabBarCell *)chip
                                                groupID:(NSString *)groupID
    NS_SWIFT_NAME(firstNonMemberCell(afterChip:groupID:));

// Per-cell widths for a horizontal, non-scrollable bar (exposed for unit
// tests of the chip-aware layout).
- (nullable NSArray<NSNumber *> *)cellWidthsForHorizontalArrangementWithOverflow:(BOOL)withOverflow
    NS_SWIFT_NAME(cellWidths(forHorizontalArrangementWithOverflow:));

// Width of a chip cell for a group with the given name, in this bar's style
// (for sizing an incoming group's chip whose definition this bar's data
// source does not know).
- (CGFloat)chipCellWidthForGroupName:(NSString *)name;

// The width `tabCount` incoming tabs (plus a group chip of `chipWidth`, 0
// for a single tab) would occupy once dropped into this horizontal bar; 0
// for vertical bars. Sizes the drop-slot preview at the destination's
// on-drop size rather than the dragged unit's size in its source bar.
- (CGFloat)expectedDropExtentForIncomingTabCount:(NSInteger)tabCount
                                       chipWidth:(CGFloat)chipWidth;

// The largest insets.left at which the cell area still fits every cell at its
// minimum width, for a bar `width` points wide holding its current cells. Below
// it the bar degrades: tail cells move into the overflow menu, or the bar
// scrolls when the scrollable tab bar is on.
//
// Takes the width rather than reading self.frame because the caller that needs
// this computes insets before -setTabBarFrame: runs, when the frame still holds
// the previous layout pass's width.
- (CGFloat)maximumLeftInsetFittingAllCellsMinimallyForWidth:(CGFloat)width;

// The largest insets.left that still leaves the bar usable, which is the
// question a decoration competing for the strip actually has. For a
// non-scrollable bar that is the same as fitting every cell minimally, because
// anything past it pushes tabs into the overflow menu. A scrollable bar reaches
// its tabs by scrolling instead, so cells beyond the first cost the decoration
// nothing and it only insists on room for one tab.
- (CGFloat)maximumLeftInsetLeavingTabsUsableForWidth:(CGFloat)width;

// The style's tab-group run outset when any chip cell is present, else 0.
// The scrollable bar widens its trailing clip by this so a group's enclosing
// pill is not cut off; with no groups the clip stays exactly at the viewport.
- (CGFloat)effectiveTabGroupRunOutset;
// The frame of the first full-size real tab cell in `cells` (skips chips and
// zero-frame collapsed members), or NSZeroRect if there is none. Used to seed a
// chip's cross-axis from a settled tab. Class method so the drag assistant can
// pass its own synthesized cell array.
+ (NSRect)firstFullSizeTabCellFrameInCells:(NSArray<PSMTabBarCell *> *)cells;
// Width of a horizontal group-chip cell (its name, via the data source).
- (CGFloat)widthOfTabGroupChipCell:(PSMTabBarCell *)cell;
// Width of a horizontal group-chip cell from explicit state, for a synthesized
// chip (e.g. a drag chip not in the control's cells): a collapsed chip is wider
// (member-count badge + chevron). `nested` is YES for a sub-group's chip.
- (CGFloat)widthOfTabGroupChipCellForIdentifier:(NSString *)identifier
                                      collapsed:(BOOL)collapsed
                                    memberCount:(NSInteger)memberCount
                                         nested:(BOOL)nested;
// Removes cells from the end of a vertical bar's origins until `rowHeight` is
// free between `end` (or the last removed origin) and `available`.
+ (void)reclaimRowForOverflowButtonInOrigins:(NSMutableArray<NSNumber *> *)origins
                                         end:(CGFloat)end
                                   available:(CGFloat)available
                                   rowHeight:(CGFloat)rowHeight;
// Height of a vertical group-chip cell. An expanded group's chip is a
// one-row header band. A collapsed chip showing rich content lines is at
// least a tab row tall, and taller if its lines need it.
- (CGFloat)heightOfTabGroupChipCell:(PSMTabBarCell *)cell;
- (CGFloat)heightOfTabGroupChipCell:(PSMTabBarCell *)cell collapsed:(BOOL)collapsed;

// The width a collapsed chip whose own width is `width` gets when laid out
// among `cells` on a horizontal bar. It differs only when the chip shares the
// tabs' width because it shows rich content lines. For paths that size a chip
// outside a full layout, such as a drag.
- (CGFloat)settledWidthOfCollapsedTabGroupChipWithWidth:(CGFloat)width
                                                  cells:(NSArray<PSMTabBarCell *> *)cells;
// Map an NSTabView index to the index of the corresponding tab cell in a
// cell list that includes chip cells (returns cells.count if past the end).
+ (NSInteger)cellIndexForTabIndex:(NSInteger)tabIndex inCells:(NSArray<PSMTabBarCell *> *)cells;
// Map a cell-list index back to its NSTabView index, skipping chip cells;
// NSNotFound if the cell at that index is itself a chip or out of range.
+ (NSInteger)tabIndexForCellIndex:(NSInteger)cellIndex inCells:(NSArray<PSMTabBarCell *> *)cells;

// Strip all chip cells from the cell list (leaving only tab cells) and
// re-derive one chip before each contiguous run. The drag assistant strips
// chips when a drag begins so its placeholder/index math runs in a pure
// tab-cell world, and re-normalizes when the drag ends.
- (void)removeAllTabGroupChipCells;
// Strip all chip cells but leave the tab cells in the order they're shown,
// which differs from tab view order when a display order is set. A drag
// uses this: its slots and the indexes it records are positions in the bar
// as shown, and -normalizeTabGroupChipCells re-derives the chips afterwards.
- (void)removeTabGroupChipCellsKeepingOrder;
- (void)normalizeTabGroupChipCells;
- (void)update;
- (void)updateWithoutAnimation;
- (void)setIsPinned:(BOOL)pinned forTabViewItem:(NSTabViewItem *)tabViewItem;
- (BOOL)isPinnedForTabViewItem:(NSTabViewItem *)tabViewItem;
- (void)setModifier:(NSUInteger)mask;
- (NSString*)_modifierString;
- (void)fillPath:(NSBezierPath*)path;
- (nullable NSTabViewItem *)tabView:(NSTabView *)tabView unknownObjectWasDropped:(id <NSDraggingInfo>)sender;

- (NSColor *)accessoryTextColor;

- (void)initializeStateForCell:(PSMTabBarCell *)cell;

- (void)setIsProcessing:(BOOL)isProcessing forTabWithIdentifier:(nullable id)identifier;
- (void)setProgress:(PSMProgress)progress forTabWithIdentifier:(nullable id)identifier;
// Like -setProgress:forTabWithIdentifier:, but if `sync` is NO it doesn't sync the progress bars. To set the
// progress of several tabs, pass NO for each and then call -syncTabProgressBars once: each sync visits
// every tab.
- (void)setProgress:(PSMProgress)progress forTabWithIdentifier:(nullable id)identifier syncing:(BOOL)sync;
- (BOOL)shouldShowCustomProgressBarForTabCell:(PSMTabBarCell *)cell;
- (nullable NSView *)customProgressBarViewForTabCell:(PSMTabBarCell *)cell;
- (void)configureCustomProgressBarView:(NSView *)view forTabCell:(PSMTabBarCell *)cell;
// YES if the tab is not drawn in the bar (scrolled into the overflow menu OR
// hidden inside a collapsed group), so a caller should fall back to the inline
// (in-session) progress bar. NO for an unknown identifier.
- (BOOL)tabIsHiddenInBarWithIdentifier:(nullable id)identifier;

// YES if `cell` is actually drawn in the bar: not in the overflow menu and not
// hidden inside a collapsed group. The single owner of the "is this cell visible
// in the bar" test; route cell loops that mean "drawn"/"not drawn" through it.
- (BOOL)cellIsDrawnInBar:(PSMTabBarCell *)cell;
- (void)setIcon:(nullable NSImage *)icon forTabWithIdentifier:(nullable id)identifier;
- (void)setObjectCount:(NSInteger)objectCount forTabWithIdentifier:(nullable id)identifier;
- (void)graphicDidChangeForTabWithIdentifier:(nullable id)identifier;
// Call when a tab's rich content lines change. Redraws the tab and moves its
// activity indicator, whose place depends on whether the tab has lines.
- (void)richContentDidChangeForTabWithIdentifier:(nullable id)identifier;

// Whether the delegate says tabs show rich content.
@property(nonatomic, readonly) BOOL showsRichTabContent;

- (void)setTabsHaveCloseButtons:(BOOL)tabsHaveCloseButtons;
// Re-asks the delegate whether to show activity indicators and updates the
// cells if the answer changed.
- (void)updateActivityIndicators;

// Safely remove a cell.
- (void)removeCell:(PSMTabBarCell *)cell;

// Is there anything useful at this point or just background? Useful if you can
// drag the window by dragging the background.
- (BOOL)wantsMouseDownAtPoint:(NSPoint)point;
- (void)moveTabAtIndex:(NSInteger)sourceIndex
              toTabBar:(PSMTabBarControl *)destinationTabBar
               atIndex:(NSInteger)destinationIndex;
- (void)backgroundColorWillChange;
- (nullable id)cellForPoint:(NSPoint)point
                  cellFrame:(nullable NSRectPointer)outFrame;
- (void)dragWillExitTabBar;
- (void)dragDidFinish;
// See the implementation: keeps a collapsed group collapsed after a BACKGROUND tab
// is dropped into it. `sourceBar` is the bar the tab was dragged FROM (== self for
// a same-window drag); its pre-drag active tab tells whether the dragged tab was a
// background tab. `destinationPreDropSelection` is THIS bar's active tab from just
// before the drop completed (the drop machinery has since selected the dropped tab),
// used to restore the right tab in the cross-window case. YES if the group should
// stay collapsed (this method has restored the correct selection and the caller must
// NOT select the dropped tab); NO if the caller should select the dropped tab as
// usual (it did not land in a collapsed group, or the dragged tab was the active
// one).
- (BOOL)keepCollapsedAfterInBarDropOf:(NSTabViewItem *)droppedItem
                        draggedFromBar:(nullable PSMTabBarControl *)sourceBar
           destinationPreDropSelection:(nullable NSTabViewItem *)destinationPreDropSelection
    NS_SWIFT_NAME(keepCollapsed(afterInBarDropOf:draggedFromBar:destinationPreDropSelection:));
// The tab that was active when a drag began on this bar (recorded in -mouseDown:),
// or nil if the active tab itself was clicked/dragged. Consulted by keep-collapsed.
- (nullable NSTabViewItem *)preDragSelectedTabViewItem;
- (void)syncTabProgressBars;

@end

NS_ASSUME_NONNULL_END

BOOL PSMShouldExtendTransparencyIntoMinimalTabBar(void);

// Converts a rect in the tab bar's flipped coordinate system to the non-flipped coordinate system of
// a subview's layer, given that subview's frame. Declared here so it can be unit-tested.
NSRect PSMRectInLayerCoordinates(NSRect rect, NSRect subviewFrame);

// The part of the interval [accessoryMin, accessoryMax] -- one axis of a per-cell accessory's frame,
// along the scroll axis -- that is inside a scrollable bar's [leading, trailing] region, given the
// same axis of the cell the accessory belongs to. NO when none of it is; see the implementation for
// why the cell's extent is a parameter at all. Declared here so it can be unit-tested.
BOOL PSMVisibleAccessoryInterval(CGFloat accessoryMin, CGFloat accessoryMax,
                                 CGFloat cellMin, CGFloat cellMax,
                                 CGFloat leading, CGFloat trailing,
                                 CGFloat * _Nullable outMin, CGFloat * _Nullable outMax);
