//
//  PSMTabBarControl.m
//  PSMTabBarControl
//
//  Created by John Pannell on 10/13/05.
//  Copyright 2005 Positive Spin Media. All rights reserved.
//

#import "PSMTabBarControl.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermPreferences.h"
#import "NSBezierPath+iTerm.h"
#import "PSMTabBarCell.h"
#import "PSMOverflowPopUpButton.h"
#import "PSMRolloverButton.h"
#import "PSMTabStyle.h"
#import "PSMYosemiteTabStyle.h"
#import "PSMTabDragAssistant.h"
#import "PSMTabDragWindow.h"
#import "PSMTabGroupChipView.h"
#import "PTYTask.h"
#import "NSColor+PSM.h"
#import "NSWindow+PSM.h"
#import <QuartzCore/QuartzCore.h>
#import <os/signpost.h>

#if PSM_DEBUG_DRAG_PERFORMANCE
static os_log_t PSMTabBarLog(void) {
    static os_log_t log;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        log = os_log_create("com.iterm2.tabbar", "drawing");
    });
    return log;
}
#endif

NSString *const kPSMModifierChangedNotification = @"kPSMModifierChangedNotification";
NSString *const kPSMTabModifierKey = @"TabModifier";
NSString *const PSMTabDragDidEndNotification = @"PSMTabDragDidEndNotification";
NSString *const PSMTabDragDidBeginNotification = @"PSMTabDragDidBeginNotification";
const CGFloat kSPMTabBarCellInternalXMargin = 6;
const CGFloat PSMTabBarProgressBarHeight = 2;

const CGFloat kPSMTabBarCellPadding = 4;
const CGFloat kPSMTabBarCellIconPadding = 4;
// fixed size objects
const CGFloat kPSMMinimumTitleWidth = 30;
const CGFloat kPSMTabBarIndicatorWidth = 16.0;
const CGFloat kPSMTabBarIconWidth = 16.0;
const NSTimeInterval PSMTabBarPointerHoldInterval = 2.0;
const CGFloat kPSMHideAnimationSteps = 2.0;
const CGSize PSMTabBarGraphicSize = { 16.0, 16.0 };
const CGFloat PSMTabBarGraphicMargin = 2;

// Value used in _currentStep to indicate that resizing operation is not in progress
const NSInteger kPSMIsNotBeingResized = -1;

// Value used in _currentStep when a resizing operation has just been started
const NSInteger kPSMStartResizeAnimation = 0;

PSMTabBarControlOptionKey PSMTabBarControlOptionColoredSelectedTabOutlineStrength = @"PSMTabBarControlOptionColoredSelectedTabOutlineStrength";
PSMTabBarControlOptionKey PSMTabBarControlOptionMinimalStyleBackgroundColorDifference =
    @"PSMTabBarControlOptionMinimalStyleBackgroundColorDifference";
PSMTabBarControlOptionKey PSMTabBarControlOptionMinimalBackgroundAlphaValue =
    @"PSMTabBarControlOptionMinimalBackgroundAlphaValue";
PSMTabBarControlOptionKey PSMTabBarControlOptionMinimalTextLegibilityAdjustment =
    @"PSMTabBarControlOptionMinimalTextLegibilityAdjustment";
PSMTabBarControlOptionKey PSMTabBarControlOptionColoredMinimalOutlineStrength =
    @"PSMTabBarControlOptionColoredMinimalOutlineStrength";
PSMTabBarControlOptionKey PSMTabBarControlOptionColoredUnselectedTabTextProminence = @"PSMTabBarControlOptionColoredUnselectedTabTextProminence";
PSMTabBarControlOptionKey PSMTabBarControlOptionDimmingAmount = @"PSMTabBarControlOptionDimmingAmount";
PSMTabBarControlOptionKey PSMTabBarControlOptionMinimalStyleTreatLeftInsetAsPartOfFirstTab = @"PSMTabBarControlOptionMinimalStyleTreatLeftInsetAsPartOfFirstTab";
PSMTabBarControlOptionKey PSMTabBarControlOptionMinimumSpaceForLabel =
    @"PSMTabBarControlOptionMinimumSpaceForLabel";
PSMTabBarControlOptionKey PSMTabBarControlOptionHighVisibility = @"PSMTabBarControlOptionHighVisibility";
PSMTabBarControlOptionKey PSMTabBarControlOptionColoredDrawBottomLineForHorizontalTabBar =
    @"PSMTabBarControlOptionColoredDrawBottomLineForHorizontalTabBar";
PSMTabBarControlOptionKey PSMTabBarControlOptionFontSizeOverride =
    @"PSMTabBarControlOptionFontSizeOverride";
PSMTabBarControlOptionKey PSMTabBarControlOptionMinimalSelectedTabUnderlineProminence = @"PSMTabBarControlOptionMinimalSelectedTabUnderlineProminence";
PSMTabBarControlOptionKey PSMTabBarControlOptionDragEdgeHeight = @"PSMTabBarControlOptionDragEdgeHeight";
PSMTabBarControlOptionKey PSMTabBarControlOptionAttachedToTitleBar = @"PSMTabBarControlOptionAttachedToTitleBar";
PSMTabBarControlOptionKey PSMTabBarControlOptionHTMLTitleMode = @"PSMTabBarControlOptionHTMLTitleMode";
PSMTabBarControlOptionKey PSMTabBarControlOptionMinimalNonSelectedColoredTabAlpha = @"PSMTabBarControlOptionMinimalNonSelectedColoredTabAlpha";
PSMTabBarControlOptionKey PSMTabBarControlOptionTextColor = @"PSMTabBarControlOptionTextColor";
PSMTabBarControlOptionKey PSMTabBarControlOptionLightModeInactiveTabDarkness = @" PSMTabBarControlOptionLightModeInactiveTabDarkness";
PSMTabBarControlOptionKey PSMTabBarControlOptionDarkModeInactiveTabDarkness = @" PSMTabBarControlOptionDarkModeInactiveTabDarkness";
PSMTabBarControlOptionKey PSMTabBarControlOptionPUAFontProvider = @"PSMTabBarControlOptionPUAFontProvider";
PSMTabBarControlOptionKey PSMTabBarControlOptionFoldsSubtitleIntoTitle = @"PSMTabBarControlOptionFoldsSubtitleIntoTitle";

@interface PSMToolTip: NSObject
@property (nonatomic, readonly) NSRect rect;
@property (nonatomic, weak, readonly) id owner;
@property (nonatomic, copy, readonly) NSData *data;
@property (nonatomic, strong) NSNumber *tag;

+ (instancetype)toolTipWithRect:(NSRect)rect owner:(id)owner userData:(NSData *)data tag:(NSNumber *)tag;
@end

@implementation PSMToolTip

+ (instancetype)toolTipWithRect:(NSRect)rect owner:(id)owner userData:(NSData *)data tag:(NSNumber *)tag {
    return [[[self alloc] initWithRect:rect owner:owner userData:data tag:tag] autorelease];
}

- (instancetype)initWithRect:(NSRect)rect owner:(id)owner userData:(NSData *)data tag:(NSNumber *)tag {
    self = [super init];
    if (self) {
        _rect = rect;
        _owner = owner;
        _data = [data copy];
        _tag = [tag retain];
    }
    return self;
}

- (void)dealloc {
    [_data release];
    [_tag release];
    [super dealloc];
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p rect=%@ owner=%@ tag=%@>",
            NSStringFromClass([self class]), self, NSStringFromRect(_rect), _owner, _tag];
}
- (BOOL)isEqual:(id)object {
    if (![object isKindOfClass:[PSMToolTip class]]) {
        return NO;
    }
    PSMToolTip *other = object;
    if (!NSEqualRects(self.rect, other.rect)) {
        return NO;
    }
    if (self.owner != other.owner && ![self.owner isEqual:other.owner]) {
        return NO;
    }
    if (self.data != other.data && ![self.data isEqual:other.data]) {
        return NO;
    }
    // Don't compare tags because we might not know what they are yet.
    return YES;
}

@end

@interface PSMTabBarControl ()<PSMTabBarControlProtocol, NSMenuItemValidation, NSViewToolTipOwner>
// The height of one line of heading text.
@property(nonatomic, readonly) CGFloat sectionHeadingLineHeight;
- (void)removeTabProgressBarForCell:(PSMTabBarCell *)cell;
- (id<PSMTabGroup>)sectionHeadingGroupForChip:(PSMTabBarCell *)chip;
- (void)drawSectionHeadingsInRect:(NSRect)dirtyRect;
// Hit-test a group chip (chips are invisible to -cellForPoint:).
- (PSMTabBarCell *)chipForPoint:(NSPoint)point;
- (void)clearPreDragSelection;
- (void)setPreDragSelectedTabViewItem:(NSTabViewItem *)item;
- (BOOL)tabViewItemIsHiddenInBar:(NSTabViewItem *)item;
@end

// How long a drag must rest over a tab before that tab is selected.
static const NSTimeInterval PSMTabBarSpringLoadingDelay = 0.6;

@implementation PSMTabBarControl {
    // The tab a tab switcher has highlighted, drawn with an outline.
    __weak NSTabViewItem *_previewedTabViewItem;

    // Multiple selection made by Shift- and Cmd-clicking (see
    // -multiSelectedTabViewItems). It holds its tabs weakly and has no order;
    // bar order comes from _cells. Emptied when the selection ends. It also
    // remembers the last Cmd-click, so the second click of a Cmd-double-click
    // can undo it; that is forgotten on the next single click.
    iTermTabMultiSelection *_multiSelection;
    // Whether the last mouse-down was a Cmd-click that toggles a tab in the
    // multiple selection, decided then so the mouse-up agrees with it.
    BOOL _mouseDownTogglesTabSelection;

    // The tab a drag is resting over, which will be selected if it stays there. Not retained: it
    // is checked against _cells before use.
    PSMTabBarCell *_springLoadingCell;
    // Where the last spring-load fired. Selecting a tab can move the others,
    // as during a search, so another tab may now be under the mouse. Don't
    // spring-load it until the mouse moves.
    NSPoint _springLoadedPoint;
    BOOL _haveSpringLoadedPoint;

    // A tab drag entered while locked to another tab bar, so it was refused. It is
    // let in once it unlocks.
    BOOL _tabDragEntryDeferred;

    // control basics
    NSMutableArray<PSMTabBarCell *> *_cells; // the cells that draw the tabs
    NSButton *_overflowPopUpButton; // for too many tabs
    PSMRolloverButton *_addTabButton;
    // The delegate's last answer to -tabViewShouldShowActivityIndicators:, negated so the default
    // (NO) matches the default answer (YES).
    BOOL _activityIndicatorsHidden;

    // drawing style
    NSTimer *_animationTimer;
    float _animationDelta;
    // One-shot: the next horizontal layout is a collapse/expand and should run
    // the dedicated collapse animator (below). Set by a collapse/expand toggle
    // and consumed by -reallyUpdate:. A scrollable bar otherwise never animates
    // width, and a non-scrollable bar's default animation is the width-only
    // -_animateCells, so this scopes the collapse animator to collapse/expand.
    BOOL _collapseExpandPending;

    // Collapse/expand animation. This is a dedicated frame interpolator (not the
    // width-only _animateCells): it interpolates each cell's width from a start
    // to a target array and re-lays-out via -_setupCells: each frame so the bar
    // stays contiguous with correct cross-axis, scroll, and chip height. While it
    // runs, -_setupCells: lays out collapsed members with their (shrinking) width
    // instead of zeroing them, so they animate rather than snap.
    NSTimer *_collapseAnimTimer;
    NSArray<NSNumber *> *_collapseStartWidths;
    NSArray<NSNumber *> *_collapseTargetWidths;
    CGFloat _collapseAnimT;         // 0..1 progress
    BOOL _collapseAnimating;        // a collapse/expand slide is running
    NSSize _collapseAnimBounds;     // bar size at slide start; a change cancels it
    // Vertical variant: a vertical bar can't slide via -_setupCells: (the style's
    // -adjustedCellRect: normalizes every row to a uniform height), so the frames
    // are set directly. The start/target arrays above then hold HEIGHTS, and these
    // hold the shared cell x/width (all vertical rows share them).
    BOOL _collapseVertical;
    CGFloat _collapseVerticalCellX;
    CGFloat _collapseVerticalCellWidth;
    CGFloat _collapseVerticalGap;   // divider gap: slot advance minus drawn height
    // From the last committed horizontal layout: the narrowest chip that
    // shares the tabs' width, or 0 if none. A chip gets MAX(own, share), so
    // MAX(own, this) is any sharing chip's width. For sizing such chips when no
    // laid-out tab is around to copy (see
    // -settledWidthOfCollapsedTabGroupChipWithWidth:cells:).
    CGFloat _lastSharedTabWidth;

    // vertical tab resizing
    BOOL _resizing;

    // How far the tab bar is scrolled along its scroll axis (y for a vertical bar, x for a horizontal
    // one), in points. 0 means the first tab is at the leading edge. Only meaningful when the
    // scrollable tab bar is enabled; otherwise tabs that don't fit go into the overflow menu.
    CGFloat _scrollOffset;

    // End of the last layout walk along the scroll axis (leading margin + total tab extent), cached by
    // reallyUpdate: so maximumScrollOffset works with variable-width horizontal cells.
    CGFloat _scrollContentExtent;

    // When set, reallyUpdate: scrolls the selected tab into view after each layout. Set when a tab is
    // added or selected (its title, hence width, may settle over several layouts) and cleared when the
    // user scrolls manually.
    BOOL _keepSelectedTabInView;
    // Guards against reallyUpdate: -> scrollSelectedTabIntoView -> update: -> reallyUpdate: recursion.
    BOOL _adjustingScrollForSelection;
    // YES while tab cells are in displayOrder rather than tab view order.
    BOOL _cellsAreInDisplayOrder;


    // animation for hide/show
    int _currentStep;
    BOOL _isHidden;
    BOOL _hideIndicators;
    NSView *partnerView; // gets resized when hide/show
    BOOL _awakenedFromNib;
    int _tabBarWidth;

    // drag and drop
    NSEvent *_lastMouseDownEvent; // keep this for dragging reference
    NSEvent *_lastMiddleMouseDownEvent;
    BOOL _haveInitialDragLocation;
    NSPoint _initialDragLocation;
    BOOL _didDrag;
    // A drag that began on a group chip was refused; swallow the rest of it.
    BOOL _chipDragRefused;
    BOOL _closeClicked;
    // Covers the whole bar, to learn when the pointer leaves it or moves
    // over it.
    NSTrackingArea *_pointerTrackingArea;
    // systemUptime when the pointer last entered or moved over the bar, or 0.
    NSTimeInterval _lastPointerMoveTime;
    // Whether pointerIdleTimerDidFire is scheduled. Moves, clicks, drags, and
    // scrolls over the bar all count as the pointer moving.
    BOOL _pointerIdleTimerScheduled;

    // iTerm2 additions
    NSUInteger _modifier;
    BOOL _hasCloseButton;
    BOOL _needsUpdateAnimate;
    BOOL _needsUpdate;
    NSInteger _preDragSelectedTabIndex;  // or NSNotFound
    // The tab that was active when the current drag began, retained, but only
    // when the drag started on a BACKGROUND (non-active) tab; nil when the
    // dragged tab was itself the active one. Unlike the index above (which the
    // out-of-bar restore in -dragWillExitTabBar consumes), this survives a
    // re-entry so an in-bar drop into a collapsed group can restore it. Set in
    // -mouseDown:, cleared when the drag ends (-dragDidFinish) or on a plain
    // -mouseUp:.
    NSTabViewItem *_preDragSelectedTabViewItem;
    NSMapTable<PSMTabBarCell *, NSView *> *_tabProgressBars;
    NSMutableArray<PSMToolTip *> *_tooltips;
    NSInteger _toolTipCoalescing;
}

#pragma mark -
#pragma mark Characteristics

+ (NSBundle *)bundle {
    static NSBundle *bundle = nil;
    if (!bundle) bundle = [NSBundle bundleForClass:[PSMTabBarControl class]];
    return bundle;
}

+ (BOOL)isAnyDragInProgress {
    return [[PSMTabDragAssistant sharedDragAssistant] isDragging];
}

- (float)availableCellWidthWithOverflow:(BOOL)withOverflow {
    float width = [self frame].size.width;
    const CGFloat rightMargin = [_style rightMarginForTabBarControlWithOverflow:withOverflow
                                                                   addTabButton:self.showAddTabButton];
    const CGFloat leftMargin = [_style leftMarginForTabBarControl];
    width = width - leftMargin - rightMargin;
    return width;
}

- (NSRect)genericCellRectWithOverflow:(BOOL)withOverflow {
    NSRect aRect = [self frame];
    aRect.origin.x = [_style leftMarginForTabBarControl];
    aRect.origin.y = self.insets.top;
    aRect.size.width = [self availableCellWidthWithOverflow:withOverflow];
    if (_orientation == PSMTabBarHorizontalOrientation) {
        aRect.size.height = self.height - self.insets.top - self.insets.bottom;
    } else {
        aRect.size.height = self.height;
    }
    return aRect;
}

#pragma mark -
#pragma mark Constructor/destructor

- (id)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        // Initialization
        _cells = [[NSMutableArray alloc] initWithCapacity:10];
        _multiSelection = [[iTermTabMultiSelection alloc] init];
        _animationTimer = nil;
        const CGFloat defaultHeight = 24;
        _height = defaultHeight;

        // default config
        _currentStep = kPSMIsNotBeingResized;
        _orientation = PSMTabBarHorizontalOrientation;
        _useOverflowMenu = YES;
        _allowsBackgroundTabClosing = YES;
        _allowsResizing = YES;
        _cellMinWidth = 100;
        _cellMaxWidth = 280;
        _cellOptimumWidth = 130;
        _scrollableTabWidth = 120;
        _pinnedTabWidth = [iTermAdvancedSettingsModel pinnedTabWidth];
        _minimumTabDragDistance = 10;
        _hasCloseButton = YES;
        _tabLocation = PSMTab_TopTab;
        if (@available(macOS 26, *)) {
            if (![iTermAdvancedSettingsModel useSequoiaStyleTabs]) {
                _style = [[PSMTahoeTabStyle alloc] init];
            } else {
                _style = [[PSMYosemiteTabStyle alloc] init];
            }
        } else {
            _style = [[PSMYosemiteTabStyle alloc] init];
        }
        _preDragSelectedTabIndex = NSNotFound;
        _tabProgressBars = [[NSMapTable strongToStrongObjectsMapTable] retain];

        // the overflow button/menu
        [self setupButtons];

        [self registerForDraggedTypes:[NSArray arrayWithObjects:@"com.iterm2.psm.controlitem", nil]];

        // resize
        [self setPostsFrameChangedNotifications:YES];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(frameDidChange:) name:NSViewFrameDidChangeNotification object:self];

        // window status
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(windowStatusDidChange:) name:NSWindowDidBecomeKeyNotification object:[self window]];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(windowStatusDidChange:) name:NSWindowDidResignKeyNotification object:[self window]];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(windowDidMove:) name:NSWindowDidMoveNotification object:[self window]];

        // modifier for changing tabs changed (iTerm2 addon)
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(modifierChanged:)
                                                     name:kPSMModifierChangedNotification
                                                   object:nil];
        _tooltips = [[NSMutableArray alloc] init];
    }
    [self setTarget:self];
    return self;
}

- (void)setupButtons {
    if (@available(macOS 26, *)) {
        if (![iTermAdvancedSettingsModel useSequoiaStyleTabs]) {
            NSRect overflowButtonRect = [_style frameForOverflowButtonWithAddTabButton:self.showAddTabButton
                                                                         enclosureSize:self.frame.size
                                                                        standardHeight:self.height];
            [_overflowPopUpButton autorelease];
            [_overflowPopUpButton removeFromSuperview];
            _overflowPopUpButton = [[self.style makeOverflowButtonWithFrame:overflowButtonRect] retain];
            if (_overflowPopUpButton) {
                // configure
                [_overflowPopUpButton setAutoresizingMask:NSViewNotSizable|NSViewMinXMargin];
                _overflowPopUpButton.accessibilityLabel = @"More tabs";
            }

            // new tab button
            NSRect addTabButtonRect = NSMakeRect([self frame].size.width - [_style rightMarginForTabBarControlWithOverflow:YES
                                                                                                              addTabButton:self.showAddTabButton],
                                                 3,
                                                 23,
                                                 22);
            [_addTabButton autorelease];
            [_addTabButton removeFromSuperview];
            _addTabButton = [[_style makeAddTabButtonWithFrame:addTabButtonRect] retain];
            if (_showAddTabButton) {
                [_addTabButton setHidden:NO];
            } else {
                [_addTabButton setHidden:YES];
            }
            [_addTabButton setNeedsDisplay:YES];
            _addTabButton.action = @selector(addTab:);
            _addTabButton.target = self;
            return;
        }
    }
    NSRect overflowButtonRect = NSMakeRect([self frame].size.width - [_style rightMarginForTabBarControlWithOverflow:YES
                                                                                                        addTabButton:self.showAddTabButton] + 1,
                                           0,
                                           [_style rightMarginForTabBarControlWithOverflow:YES
                                                                              addTabButton:self.showAddTabButton] - 1,
                                           [self frame].size.height);
    [_overflowPopUpButton autorelease];
    [_overflowPopUpButton removeFromSuperview];
    _overflowPopUpButton = [[PSMOverflowPopUpButton alloc] initWithFrame:overflowButtonRect pullsDown:YES];
    if (_overflowPopUpButton) {
        // configure
        [_overflowPopUpButton setAutoresizingMask:NSViewNotSizable|NSViewMinXMargin];
        _overflowPopUpButton.accessibilityLabel = @"More tabs";
    }

    NSRect addTabButtonRect = NSMakeRect([self frame].size.width - [_style rightMarginForTabBarControlWithOverflow:YES
                                                                                                      addTabButton:self.showAddTabButton],
                                         3,
                                         23,
                                         22);
    [_addTabButton removeFromSuperview];
    [_addTabButton autorelease];
    _addTabButton = [[PSMRolloverButton alloc] initWithFrame:addTabButtonRect];
    if (_addTabButton) {
        NSImage *newButtonImage = [_style addTabButtonImage];
        if (newButtonImage) {
            [_addTabButton setUsualImage:newButtonImage];
        }
        newButtonImage = [_style addTabButtonPressedImage];
        if (newButtonImage) {
            [_addTabButton setAlternateImage:newButtonImage];
        }
        newButtonImage = [_style addTabButtonRolloverImage];
        if (newButtonImage) {
            [_addTabButton setRolloverImage:newButtonImage];
        }
        [_addTabButton setTitle:@""];
        [_addTabButton setImagePosition:NSImageOnly];
        [_addTabButton setButtonType:NSButtonTypeMomentaryChange];
        [_addTabButton setBordered:NO];
        [_addTabButton setBezelStyle:NSBezelStyleShadowlessSquare];
        if (_showAddTabButton){
            [_addTabButton setHidden:NO];
        } else {
            [_addTabButton setHidden:YES];
        }
        [_addTabButton setNeedsDisplay:YES];
        _addTabButton.action = @selector(addTab:);
        _addTabButton.target = self;
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_topAccessoryView release];
    [_searchHighlightQuery release];
    [_displayOrder release];
    [_pointerIsHoldingTabsForTesting release];
    [_pointerIsInsideForTesting release];
    [_windowIsKeyForTesting release];
    [_pressedMouseButtonsForTesting release];
    [_pointerClockForTesting release];
    [_pointerIdleTimerSchedulerForTesting release];
    if (_pointerTrackingArea) {
        [self removeTrackingArea:_pointerTrackingArea];
        [_pointerTrackingArea release];
    }
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(springLoadingTimerDidFire)
                                               object:nil];


    // Remove bindings.
    NSArray *temp = [[_cells copy] autorelease];
    for (PSMTabBarCell *cell in temp) {
        [cell retain];
        [self removeTabForCell:cell];
        cell.controlView = nil;
        [cell release];
    }

    for (NSView *progressBar in _tabProgressBars.objectEnumerator) {
        [progressBar removeFromSuperview];
    }
    [_tabProgressBars release];
    [_overflowPopUpButton release];
    [_cells release];
    [_tabView release];
    [_multiSelection release];
    [_preDragSelectedTabViewItem release];
    [_addTabButton release];
    [partnerView release];
    [_lastMouseDownEvent release];
    [_lastMiddleMouseDownEvent release];
    [_style release];
    [_tooltips release];
    _tooltips = nil;
    [_collapseAnimTimer invalidate];
    [_collapseStartWidths release];
    [_collapseTargetWidths release];

    [self unregisterDraggedTypes];

    [super dealloc];
}

- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    [super viewWillMoveToWindow:newWindow];
    if (!newWindow) {
        // The repeating animation timers retain self (target:self). When the view
        // is detached (window closing), stop them so the last strong reference is
        // dropped and -dealloc can run, rather than the timer continuing to fire
        // -_animateCollapse:/-_animateCells: against a tearing-down tabView.
        [self cancelCollapseAnimation];
        if (_animationTimer) {
            [_animationTimer invalidate];
            _animationTimer = nil;
        }
        // The pending idle check retains self too, and a pointer in a
        // closed window isn't holding anything.
        [self cancelPointerIdleTimer];
    }
}

- (void)setHeight:(CGFloat)height {
    _height = height;
}

- (void)awakeFromNib
{
    // build cells from existing tab view items
    NSArray *existingItems = [_tabView tabViewItems];
    for (NSTabViewItem *item in existingItems) {
        if (![[self representedTabViewItems] containsObject:item]) {
            [self addTabViewItem:item];
        }
    }
}

- (void)sanityCheckFailedWithCallsite:(NSString *)callsite reason:(NSString *)reason {
    ILog(@"Sanity check failed from %@ for reason %@. Cells=%@. tabView.tabViewItems=%@ stack:\n%@",
         callsite,
         reason,
         self.cells,
         self.tabView.tabViewItems,
         [NSThread callStackSymbols]);
}

- (void)sanityCheck:(NSString *)callsite {
    [self sanityCheck:callsite force:NO];
}

- (void)sanityCheck:(NSString *)callsite force:(BOOL)force {
    if (!force && [[PSMTabDragAssistant sharedDragAssistant] isDragging]) {
        ILog(@"Skip sanity check during drag from callsite %@", callsite);
        return;
    }
    NSString *reason = [self sanityCheckFailureReason];
    if (reason) {
        [self sanityCheckFailedWithCallsite:callsite reason:reason];
    } else {
        DLog(@"Sanity check passed. cells=%@. tabView.tabViewITems=%@", self.cells, self.tabView.tabViewItems);
    }
}

- (nullable NSString *)sanityCheckFailureReason {
    // Compare only tab cells to the tab view; chip cells are not tabs. Cells
    // shown in a display order are compared in tab view order.
    NSArray<PSMTabBarCell *> *tabCells = _cellsAreInDisplayOrder ? [self tabCells:_cells sortedBy:_tabView.tabViewItems] : nil;
    if (!tabCells) {
        NSMutableArray<PSMTabBarCell *> *cells = [NSMutableArray array];
        for (PSMTabBarCell *cell in self.cells) {
            if (![cell isTabGroupChip]) {
                [cells addObject:cell];
            }
        }
        tabCells = cells;
    }
    if (self.tabView.tabViewItems.count != tabCells.count) {
        return @"count mismatch";
    }
    for (NSInteger i = 0; i < tabCells.count; i++) {
        if (tabCells[i].representedObject != self.tabView.tabViewItems[i]) {
            return @"cells[i].representedObject != tabView.tabViewItems[i].representedObject";
        }
    }
    return nil;
}

#pragma mark -
#pragma mark Accessors

- (NSMutableArray *)cells
{
    return _cells;
}

- (NSEvent *)lastMouseDownEvent
{
    return _lastMouseDownEvent;
}

- (void)setLastMouseDownEvent:(NSEvent *)event
{
    [event retain];
    [_lastMouseDownEvent release];
    _lastMouseDownEvent = event;
}

- (NSEvent *)lastMiddleMouseDownEvent
{
    return _lastMiddleMouseDownEvent;
}

- (void)setLastMiddleMouseDownEvent:(NSEvent *)event
{
    [event retain];
    [_lastMiddleMouseDownEvent release];
    _lastMiddleMouseDownEvent = event;
}

- (void)setDelegate:(id<PSMTabBarControlDelegate>)object {
    _delegate = object;

    NSMutableArray *types = [NSMutableArray arrayWithObject:@"com.iterm2.psm.controlitem"];

    //Update the allowed drag types
    if ([[self delegate] respondsToSelector:@selector(allowedDraggedTypesForTabView:)]) {
        [types addObjectsFromArray:[[self delegate] allowedDraggedTypesForTabView:_tabView]];
    }
    [self unregisterDraggedTypes];
    [self registerForDraggedTypes:types];
    _addTabButton.allowDrags = [object tabViewShouldAllowDragOnAddTabButton:_tabView];
}

- (NSString *)styleName {
    return [_style name];
}

- (void)setStyle:(id <PSMTabStyle>)newStyle {
    [_style autorelease];
    _style = [newStyle retain];
    _style.tabBar = self;
    // The style can place the top accessory view.
    [self layoutTopAccessoryView];

    // restyle add tab button
    if (_addTabButton) {
        [self setupButtons];
    }

    [self update:_automaticallyAnimates];
    [self backgroundColorWillChange];
}

- (void)setOrientation:(PSMTabBarOrientation)value {
    PSMTabBarOrientation lastOrientation = _orientation;
    _orientation = value;
    [self layoutTopAccessoryView];

    if (_tabBarWidth < 10) {
        _tabBarWidth = 120;
    }

    if (lastOrientation != _orientation) {
        [self update];
    }
}

- (void)setDisableTabClose:(BOOL)value {
    _disableTabClose = value;
    [self setNeedsUpdate:YES animate:YES];
}

- (void)setHideForSingleTab:(BOOL)value {
    _hideForSingleTab = value;
    [self update];
}

- (void)setShowAddTabButton:(BOOL)value {
    _showAddTabButton = value;
    [self setNeedsUpdate:YES];
}

- (void)setCellMinWidth:(int)value {
    _cellMinWidth = value;
    [self setNeedsUpdate:YES animate:YES];
}

- (void)setCellMaxWidth:(int)value {
    _cellMaxWidth = value;
    [self setNeedsUpdate:YES animate:YES];
}

- (void)setCellOptimumWidth:(int)value {
    _cellOptimumWidth = value;
    [self setNeedsUpdate:YES animate:YES];
}

- (void)setScrollableTabWidth:(int)value {
    _scrollableTabWidth = value;
    [self setNeedsUpdate:YES animate:YES];
}

- (void)setSizeCellsToFit:(BOOL)value {
    _sizeCellsToFit = value;
    [self setNeedsUpdate:YES animate:YES];
}

- (void)setStretchCellsToFit:(BOOL)value {
    _stretchCellsToFit = value;
    [self setNeedsUpdate:YES animate:YES];
}

- (void)setUseOverflowMenu:(BOOL)value {
    _useOverflowMenu = value;
    [self update];
}

- (PSMRolloverButton *)addTabButton {
    return _addTabButton;
}

- (void)setTabLocation:(int)value {
    _tabLocation = value;
    switch (value) {
        case PSMTab_TopTab:
        case PSMTab_BottomTab:
            [self setOrientation:PSMTabBarHorizontalOrientation];
            break;

        case PSMTab_LeftTab:
        case PSMTab_RightTab:
            [self setOrientation:PSMTabBarVerticalOrientation];
            break;
    }
}

- (void)setAllowsBackgroundTabClosing:(BOOL)value {
    _allowsBackgroundTabClosing = value;
    [self update];
}

- (BOOL)pointIsInEdgeDragArea:(NSPoint)point {
    const CGFloat edgeDragHeight = self.style.edgeDragHeight;
    if (edgeDragHeight <= 0) {
        return NO;
    }
    switch (_tabLocation) {
        case PSMTab_TopTab:
            return (point.y < edgeDragHeight);

        case PSMTab_BottomTab:
            return (point.y > self.bounds.size.height - edgeDragHeight);

        case PSMTab_LeftTab:
        case PSMTab_RightTab:
            break;
    }
    return NO;
}

// The last cell that occupies space in the bar. A member of a collapsed group
// is hidden and gets a zero-size frame at its chip's origin, so when the group
// ends the bar, measuring from it would put the end of the bar at the start of
// the chip, and a click on the chip would drag the window instead.
- (PSMTabBarCell *)lastCellTakingUpSpace {
    for (PSMTabBarCell *cell in [_cells reverseObjectEnumerator]) {
        if (!cell.isCollapsedHidden) {
            return cell;
        }
    }
    return nil;
}

- (BOOL)wantsMouseDownAtPoint:(NSPoint)point {
    if ([self orientation] == PSMTabBarHorizontalOrientation) {
        if ([self pointIsInEdgeDragArea:point]) {
            return NO;
        }
        if (point.x < self.insets.left) {
            return NO;
        }
        PSMTabBarCell *lastCell = [self lastCellTakingUpSpace];
        if (!lastCell) {
            return NO;
        }
        if (lastCell.isInOverflowMenu) {
            return YES;
        }
        const CGFloat maxX = NSMaxX(lastCell.frame);
        return point.x < maxX;
    } else {
        if (point.y < self.insets.top) {
            return NO;
        }
        PSMTabBarCell *lastCell = [self lastCellTakingUpSpace];
        if (!lastCell) {
            return NO;
        }
        if (lastCell.isInOverflowMenu) {
            return YES;
        }
        const CGFloat maxY = NSMaxY(lastCell.frame);
        return point.y < maxY;
    }
}

#pragma mark -
#pragma mark Functionality

// Returns the leading `length` characters of `title` for the smart-truncation
// heuristic, but first skips a leading run of decoration (whitespace, symbols,
// and punctuation). Some tab titles begin with an animated status glyph, most
// notably a Claude Code spinner such as “⠐ ”, “⠂ ”, or “✳ ” that ticks about
// once a second at an independent phase in each tab. Those glyphs are Unicode
// symbols, so if they were part of the prefix the count of unique prefixes
// would jitter as the spinners drift in and out of phase, flipping the whole
// tab bar between head and tail truncation. Keying off the stable text after
// the decoration keeps the direction steady. Enumerates by composed character
// sequence so a multi-scalar glyph (for example an emoji spinner) is treated as
// a unit rather than half-stripped. Falls back to the raw prefix when the title
// is entirely decoration.
static NSString *PSMSmartTruncationPrefix(NSString *title, NSInteger length) {
    static NSCharacterSet *content;  // the complement of the decoration set
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableCharacterSet *decoration = [[NSMutableCharacterSet alloc] init];
        [decoration formUnionWithCharacterSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        [decoration formUnionWithCharacterSet:[NSCharacterSet symbolCharacterSet]];
        [decoration formUnionWithCharacterSet:[NSCharacterSet punctuationCharacterSet]];
        content = [[decoration invertedSet] retain];
        [decoration release];
    });
    __block NSUInteger start = 0;
    [title enumerateSubstringsInRange:NSMakeRange(0, title.length)
                              options:NSStringEnumerationByComposedCharacterSequences
                           usingBlock:^(NSString *substring, NSRange substringRange, NSRange enclosingRange, BOOL *stop) {
        if ([substring rangeOfCharacterFromSet:content].location != NSNotFound) {
            *stop = YES;
            return;
        }
        start = NSMaxRange(substringRange);
    }];
    const NSUInteger remaining = title.length - start;
    if (remaining == 0) {
        // Nothing but decoration; there is no stable text to key on so fall back
        // to the raw prefix.
        return [title substringToIndex:(NSUInteger)length];
    }
    return [title substringWithRange:NSMakeRange(start, MIN((NSUInteger)length, remaining))];
}

static NSInteger const kPSMSmartTruncationPrefixOrSuffixLength = 5;

// What smart truncation counts for one title: its prefix, its suffix, and its suffix ignoring a
// trailing parenthetical (NSNull if it has none). Empty for a title too short to count.
- (NSArray *)smartTruncationKeyForTitle:(NSString *)title {
    const NSInteger length = kPSMSmartTruncationPrefixOrSuffixLength;
    if (title.length < length) {
        return @[];
    }
    NSString *prefix = PSMSmartTruncationPrefix(title, length);
    NSString *suffix = [title substringFromIndex:(NSInteger)title.length - length];
    id suffixIgnoringParenthesizedPart = [NSNull null];
    if (self.ignoreTrailingParentheticalsForSmartTruncation && [title hasSuffix:@")"]) {
        NSInteger openParen = [title rangeOfString:@" (" options:NSBackwardsSearch].location;
        if (openParen != NSNotFound && openParen > length) {
            suffixIgnoringParenthesizedPart = [title substringWithRange:NSMakeRange(openParen - length, length)];
        }
    }
    return @[ prefix, suffix, suffixIgnoringParenthesizedPart ];
}

// Also records on each cell what it counted, for -smartTruncationMayHaveChangedForCell:.
- (NSLineBreakMode)truncationStyle {
    if (_cells.count <= 1 || !self.smartTruncation) {
        return NSLineBreakByTruncatingTail;
    }
    NSCountedSet *prefixCounts = [[[NSCountedSet alloc] init] autorelease];
    NSCountedSet *suffixCounts = [[[NSCountedSet alloc] init] autorelease];
    NSCountedSet *suffixIgnoringParenthesizedPartCounts = [[[NSCountedSet alloc] init] autorelease];
    BOOL anyCounted = NO;
    for (PSMTabBarCell *cell in _cells) {
        NSArray *key = [self smartTruncationKeyForTitle:[cell title]];
        cell.smartTruncationKey = key;
        if (key.count == 0) {
            continue;
        }
        anyCounted = YES;
        [prefixCounts addObject:key[0]];
        [suffixCounts addObject:key[1]];
        if (key[2] != [NSNull null]) {
            [suffixIgnoringParenthesizedPartCounts addObject:key[2]];
        }
    }
    if (!anyCounted) {
        return NSLineBreakByTruncatingTail;
    }

    NSUInteger suffixCount = MAX(suffixCounts.count,
                                 suffixIgnoringParenthesizedPartCounts.count);
    if (prefixCounts.count >= suffixCount) {
        return NSLineBreakByTruncatingTail;
    } else {
        return NSLineBreakByTruncatingHead;
    }
}

// Recounting every tab is slow with many tabs, and a title that animates changes often, usually
// without changing what smart truncation counts.
- (BOOL)smartTruncationMayHaveChangedForCell:(PSMTabBarCell *)cell {
    if (!self.smartTruncation) {
        return NO;
    }
    if (cell.smartTruncationKey && [cell.smartTruncationKey isEqual:[self smartTruncationKeyForTitle:[cell title]]]) {
        return NO;
    }
    return cell.truncationStyle != [self truncationStyle];
}

- (void)addTabViewItem:(NSTabViewItem *)item atIndex:(NSUInteger)i {
    // create cell
    PSMTabBarCell *cell = [[PSMTabBarCell alloc] initWithControlView:self];
    cell.truncationStyle = [self truncationStyle];
    [cell setRepresentedObject:item];
    [cell setModifierString:[self _modifierString]];

    // add to collection
    [_cells insertObject:cell atIndex:i];

    // bind it up
    [self initializeStateForCell:cell];
    [self bindPropertiesForCell:cell andTabViewItem:item];
    [cell release];
}

- (void)addTabViewItem:(NSTabViewItem *)item {
    [self addTabViewItem:item atIndex:[_cells count]];
}

- (void)removeTabForCell:(PSMTabBarCell *)cell {
    // unbind
    [cell unbind:@"title"];

    // remove indicator. A placeholder cell has none. -containsObject: is declared nonnull and
    // returns NO for nil.
    PSMProgressIndicator *indicator = [cell indicator];
    if (indicator && [[self subviews] containsObject:indicator]) {
        [[cell indicator] setDelegate:nil];
        [[cell indicator] removeFromSuperview];
    }
    // remove tracking
    [[NSNotificationCenter defaultCenter] removeObserver:cell];

    [cell removeCloseButtonTrackingRectFrom:self];
    [cell removeCellTrackingRectFrom:self];
    [self removeAllToolTips];
    [self removeTabProgressBarForCell:cell];

    // pull from collection
    [_cells removeObject:cell];
}

- (BOOL)shouldShowCustomProgressBarForTabCell:(PSMTabBarCell *)cell {
    return NO;
}

- (NSView *)customProgressBarViewForTabCell:(PSMTabBarCell *)cell {
    return nil;
}

- (void)configureCustomProgressBarView:(NSView *)view forTabCell:(PSMTabBarCell *)cell {
}

- (void)removeTabProgressBarForCell:(PSMTabBarCell *)cell {
    NSView *progressBar = [_tabProgressBars objectForKey:cell];
    if (!progressBar) {
        return;
    }
    [progressBar removeFromSuperview];
    [_tabProgressBars removeObjectForKey:cell];
}

// The custom progress bars are repositioned only by -syncTabProgressBars (once
// per settled layout), not per animation frame, so during a collapse/expand slide
// they would sit at stale positions and then jump. Hide them for the duration; the
// slide ends with -update:NO, which re-runs -syncTabProgressBars and restores them
// at their final positions.
- (void)hideTabProgressBarsForCollapseAnimation {
    for (NSView *progressBar in _tabProgressBars.objectEnumerator.allObjects) {
        progressBar.hidden = YES;
    }
}

NSRect PSMRectInLayerCoordinates(NSRect rect, NSRect subviewFrame) {
    return NSMakeRect(NSMinX(rect) - NSMinX(subviewFrame),
                      NSHeight(subviewFrame) + NSMinY(subviewFrame) - NSMaxY(rect),
                      NSWidth(rect),
                      NSHeight(rect));
}

BOOL PSMVisibleAccessoryInterval(CGFloat accessoryMin, CGFloat accessoryMax,
                                 CGFloat cellMin, CGFloat cellMax,
                                 CGFloat leading, CGFloat trailing,
                                 CGFloat *outMin, CGFloat *outMax) {
    // The rule is per edge: a cell that lies inside the region does not get its accessory clipped on
    // that side, and a cell that crosses the boundary gets it clipped exactly there.
    //
    // Not clipping a cell that fits is what keeps the first and last tab's ring whole. The Tahoe
    // progress ring is outset past the pill by progressRingWidth on every side so it can draw around
    // it (see -progressBarRectForTabCell:), and that outset lands in the gutter the style reserves
    // for it, so an edge tab's ring reaches past the margin while the tab itself is fully in view.
    // Clipping a cell that does not fit at the boundary is what keeps a tab that has really scrolled
    // under the decorations from painting its ring into the band beyond, and matches where -drawRect:
    // cuts the cell off.
    //
    // Compare with a tolerance: a cell that fits exactly does not land on the boundary exactly. Widths
    // come from a per-tab division rounded to device pixels and are then accumulated through
    // -floatValue in -_setupCells:, so the last cell's edge lands within a fraction of a point of the
    // viewport rather than on it. -cellWidthsForHorizontalArrangementWithOverflow: allows itself the
    // same half point (its fitTolerance) for the same reason. Without this a full-width bar would drop
    // the last tab's ring cap or keep it depending on the window width.
    const CGFloat edgeTolerance = 0.5;
    const CGFloat regionMin = (cellMin >= leading - edgeTolerance) ? accessoryMin : leading;
    const CGFloat regionMax = (cellMax <= trailing + edgeTolerance) ? accessoryMax : trailing;
    const CGFloat visibleMin = MAX(accessoryMin, regionMin);
    const CGFloat visibleMax = MIN(accessoryMax, regionMax);
    if (visibleMax <= visibleMin) {
        return NO;
    }
    if (outMin) {
        *outMin = visibleMin;
    }
    if (outMax) {
        *outMax = visibleMax;
    }
    return YES;
}

// The part of an accessory's frame that is inside the scrollable region, in the tab bar's
// coordinates, or NSZeroRect when none of it is.
- (NSRect)visiblePartOfAccessoryFrame:(NSRect)accessoryFrame ofCell:(PSMTabBarCell *)cell {
    if (![self tabBarIsScrollable]) {
        return accessoryFrame;
    }
    const NSRect cellFrame = [cell frame];
    const BOOL vertical = [self isVerticalOrientation];
    CGFloat visibleMin;
    CGFloat visibleMax;
    if (!PSMVisibleAccessoryInterval(vertical ? NSMinY(accessoryFrame) : NSMinX(accessoryFrame),
                                     vertical ? NSMaxY(accessoryFrame) : NSMaxX(accessoryFrame),
                                     vertical ? NSMinY(cellFrame) : NSMinX(cellFrame),
                                     vertical ? NSMaxY(cellFrame) : NSMaxX(cellFrame),
                                     [self scrollLeadingMargin],
                                     [self scrollViewportLength],
                                     &visibleMin,
                                     &visibleMax)) {
        return NSZeroRect;
    }
    NSRect visible = accessoryFrame;
    if (vertical) {
        visible.origin.y = visibleMin;
        visible.size.height = visibleMax - visibleMin;
    } else {
        visible.origin.x = visibleMin;
        visible.size.width = visibleMax - visibleMin;
    }
    return visible;
}

// A path from the tab bar's flipped coordinate system as a shape layer in the non-flipped coordinate
// system of a subview's layer, ready to use as (or inside) that subview's mask.
static CAShapeLayer *PSMMaskShapeForPath(NSBezierPath *path, NSRect subviewFrame) {
    NSAffineTransformStruct s = {
        .m11 = 1,
        .m12 = 0,
        .m21 = 0,
        .m22 = -1,
        .tX = -subviewFrame.origin.x,
        .tY = subviewFrame.size.height + subviewFrame.origin.y
    };
    NSAffineTransform *transform = [[NSAffineTransform alloc] init];
    [transform setTransformStruct:s];
    NSBezierPath *localPath = [transform transformBezierPath:path];
    [transform release];

    CAShapeLayer *shape = [CAShapeLayer layer];
    shape.path = [localPath iterm_CGPath];
    // Even-odd so a clip path with a nested subpath (e.g. the Tahoe ring around the pill) punches out
    // its interior. Harmless for single-subpath clip paths, where it matches nonzero.
    shape.fillRule = kCAFillRuleEvenOdd;
    return shape;
}

// The style's clip path for a progress bar, or nil when the style doesn't clip its progress bars.
- (CAShapeLayer *)progressBarShapeMaskForCell:(PSMTabBarCell *)cell frame:(NSRect)frame {
    if (![self.style respondsToSelector:@selector(progressBarClipPathForTabCell:)]) {
        return nil;
    }
    NSBezierPath *clipPath = [self.style progressBarClipPathForTabCell:cell];
    if (!clipPath) {
        return nil;
    }
    return PSMMaskShapeForPath(clipPath, frame);
}

// The shape accessories must stay inside, in the bar's coordinates, or nil when the style has none.
// Read once per pass and handed to -maskShapesForAccessoryFrame:...: it is the same path for every
// accessory in the bar, and building it involves a style call and a fresh rounded-rect path.
- (NSBezierPath *)accessoryClipPath {
    if (![self.style respondsToSelector:@selector(accessoryClipPathForTabBar:)]) {
        return nil;
    }
    return [self.style accessoryClipPathForTabBar:self];
}

// Masks an accessory view to the intersection of `shapes` (paths already converted to the view's own
// coordinates, outermost first; may be empty) and `clipRect` (the part of the view inside the
// scrollable region, in the same coordinates; a rect containing the view's bounds clips nothing).
//
// AppKit has no bezier path intersection, and even-odd winding gives symmetric difference rather than
// intersection, so the shapes are chained instead: each layer's own mask is the next one, and a mask
// is rendered as a layer tree whose alpha is what shows through, so the alpha that survives the chain
// is exactly the intersection. The rect goes on the outside as a container that masksToBounds.
- (void)setMaskOfAccessory:(NSView *)view
                  toShapes:(NSArray<CAShapeLayer *> *)shapes
                 clippedTo:(NSRect)clipRect {
    // NSContainsRect is NO for an empty second rect, so an accessory with nothing to draw would ask
    // for a container mask it has no use for. Callers drop empty accessories before getting here, but
    // the predicate should not read backwards for one.
    const BOOL clips = !NSIsEmptyRect(view.bounds) && !NSContainsRect(clipRect, view.bounds);
    if (shapes.count == 0 && !clips) {
        view.layer.mask = nil;
        return;
    }
    view.wantsLayer = YES;
    for (NSUInteger i = 0; i + 1 < shapes.count; i++) {
        shapes[i].mask = shapes[i + 1];
    }
    // Only the outermost layer is positioned. A nested one is placed in the coordinate system of the
    // layer it masks, which is the view's own, the same system its path is already in.
    CAShapeLayer *outermost = shapes.firstObject;
    if (!clips) {
        view.layer.mask = outermost;
        return;
    }
    CALayer *container = [CALayer layer];
    container.frame = clipRect;
    container.masksToBounds = YES;
    if (outermost) {
        // The path is in the view's coordinates, so shift the shape layer by the container's origin to
        // keep the two registered.
        outermost.frame = NSMakeRect(-NSMinX(clipRect),
                                     -NSMinY(clipRect),
                                     NSWidth(view.bounds),
                                     NSHeight(view.bounds));
        [container addSublayer:outermost];
    } else {
        // With no shape the container is the entire mask, so it has to be opaque to let anything
        // through at all.
        container.backgroundColor = CGColorGetConstantColor(kCGColorBlack);
    }
    view.layer.mask = container;
}

// The shapes an accessory at `frame` must stay inside: the style's clip path for that kind of
// accessory (nil for an indicator, which has none), then the bar's own accessory clip.
//
// `accessoryClipPath` is shared across the pass, but the layer built from it is not: each accessory's
// mask lives in that accessory's own coordinate system, so the path is converted per accessory.
- (NSArray<CAShapeLayer *> *)maskShapesForAccessoryFrame:(NSRect)frame
                                              styleShape:(CAShapeLayer *)styleShape
                                       accessoryClipPath:(NSBezierPath *)accessoryClipPath {
    NSMutableArray<CAShapeLayer *> *shapes = [NSMutableArray array];
    if (styleShape) {
        [shapes addObject:styleShape];
    }
    if (accessoryClipPath) {
        [shapes addObject:PSMMaskShapeForPath(accessoryClipPath, frame)];
    }
    return shapes;
}

- (void)syncTabProgressBars {
    NSBezierPath *accessoryClipPath = [self accessoryClipPath];
    NSMutableSet<PSMTabBarCell *> *visibleCells = [NSMutableSet set];
    for (PSMTabBarCell *cell in _cells) {
        if (![self shouldShowCustomProgressBarForTabCell:cell]) {
            [self removeTabProgressBarForCell:cell];
            continue;
        }
        [visibleCells addObject:cell];
        NSView *progressBar = [_tabProgressBars objectForKey:cell];
        if (!progressBar) {
            progressBar = [self customProgressBarViewForTabCell:cell];
            if (!progressBar) {
                continue;
            }
            [_tabProgressBars setObject:progressBar forKey:cell];
        }
        const NSRect frame = [self.style progressBarRectForTabCell:cell];
        progressBar.frame = frame;
        [self configureCustomProgressBarView:progressBar forTabCell:cell];
        // Clip here rather than in -clipAccessoriesToScrollRegion: this is where the bar's frame is
        // decided, and -setProgress:forTabWithIdentifier: syncs without a following layout pass,
        // which would otherwise leave a bar unclipped until the next -update:.
        const NSRect visible = [self visiblePartOfAccessoryFrame:frame ofCell:cell];
        if (NSIsEmptyRect(visible)) {
            progressBar.layer.mask = nil;
            progressBar.hidden = YES;
        } else {
            CAShapeLayer *ring = [self progressBarShapeMaskForCell:cell frame:frame];
            [self setMaskOfAccessory:progressBar
                            toShapes:[self maskShapesForAccessoryFrame:frame
                                                            styleShape:ring
                                                     accessoryClipPath:accessoryClipPath]
                           clippedTo:PSMRectInLayerCoordinates(visible, frame)];
            progressBar.hidden = NO;
        }
        if (progressBar.superview != self) {
            [self addSubview:progressBar];
        }
        cell.indicator.hidden = YES;
        cell.indicator.animate = NO;
        [cell.indicator removeFromSuperview];
    }

    for (PSMTabBarCell *cell in _tabProgressBars.keyEnumerator.allObjects) {
        if (![visibleCells containsObject:cell]) {
            NSView *progressBar = [_tabProgressBars objectForKey:cell];
            [progressBar removeFromSuperview];
            [_tabProgressBars removeObjectForKey:cell];
        }
    }
}

- (void)setPreDragSelectedTabViewItem:(NSTabViewItem *)item {
    if (item == _preDragSelectedTabViewItem) {
        return;
    }
    [_preDragSelectedTabViewItem release];
    _preDragSelectedTabViewItem = [item retain];
}

// Forget everything about the pre-drag selection (both the index the out-of-bar
// restore uses and the retained item the in-bar-drop restore uses).
- (void)clearPreDragSelection {
    _preDragSelectedTabIndex = NSNotFound;
    [self setPreDragSelectedTabViewItem:nil];
}

- (void)dragDidFinish {
    [self clearPreDragSelection];
}

- (NSTabViewItem *)preDragSelectedTabViewItem {
    return _preDragSelectedTabViewItem;
}

// After an in-bar drop of `droppedItem`: when the tab landed hidden inside a
// collapsed group AND the drag began on a BACKGROUND (not the active) tab, keep the
// group collapsed and return YES. Returns NO when the caller should instead select
// the dropped tab: it did not land in a collapsed group, or it WAS the active tab
// (so selecting it expands the group -- a collapsed group can't hold the active
// tab). `sourceBar` is the bar the tab was dragged FROM (== self same-window); its
// pre-drag active tab (recorded in -mouseDown:) tells whether the dragged tab was a
// background tab. Reading the SOURCE, not self, is what makes this correct for a
// cross-window drop, where self (the destination) never recorded this drag.
- (BOOL)keepCollapsedAfterInBarDropOf:(NSTabViewItem *)droppedItem
                       draggedFromBar:(PSMTabBarControl *)sourceBar
          destinationPreDropSelection:(NSTabViewItem *)destinationPreDropSelection {
    const BOOL droppedHidden = [self tabViewItemIsHiddenInBar:droppedItem];
    PSMTabBarControl *origin = sourceBar ?: self;
    const BOOL sameWindow = (origin == self);
    NSTabViewItem *sourceActive = [[[origin preDragSelectedTabViewItem] retain] autorelease];
    RLog(@"tabGroup: keepCollapsed dropped=%@ droppedHidden=%d sameBar=%d sourcePreDrag=%@ destPreDrop=%@",
         [droppedItem label] ?: @"-", (int)droppedHidden, (int)sameWindow,
         [sourceActive label] ?: @"(nil)", [destinationPreDropSelection label] ?: @"(nil)");
    if (!droppedHidden) {
        return NO;  // did not land in a collapsed group -> select the dropped tab
    }
    if (sourceActive == nil || sourceActive == droppedItem) {
        return NO;  // dragged the ACTIVE tab -> select it (expands the group)
    }
    // A BACKGROUND tab landed hidden in a collapsed group: keep the group collapsed
    // by making the RIGHT tab active (so the dropped tab is not). The drop machinery
    // has ALREADY selected the dropped tab in this bar (see -reallyPerformDragOperation:
    // cross-window select, and same-window mouse-down), so restore explicitly:
    //   same-window  -> the tab that was active before the drag (source == self)
    //   cross-window -> this bar's OWN active tab from just before the drop
    NSTabViewItem *restore = sameWindow ? sourceActive : destinationPreDropSelection;
    if (restore == nil || restore == droppedItem ||
        ![[self.tabView tabViewItems] containsObject:restore] ||
        [self tabViewItemIsHiddenInBar:restore]) {
        return NO;  // nothing valid to restore -> let the caller select the dropped tab
    }
    if (self.tabView.selectedTabViewItem != restore) {
        [self.tabView selectTabViewItem:restore];
    }
    RLog(@"tabGroup: keepCollapsed restored selection to %@", [restore label] ?: @"-");
    [origin clearPreDragSelection];
    return YES;
}

// YES if `item`'s cell is currently hidden in the bar (overflowed or its group
// is collapsed), so it should not be chosen as the source window's selection.
- (BOOL)tabViewItemIsHiddenInBar:(NSTabViewItem *)item {
    for (PSMTabBarCell *cell in _cells) {
        if ([cell representedObject] == item) {
            return ![self cellIsDrawnInBar:cell];
        }
    }
    return NO;
}

// YES if `cell` is actually drawn in the bar: not scrolled into the overflow
// menu and not hidden inside a collapsed group. The single owner of the
// "is this cell visible in the bar" test (the cell-level companion to
// -tabViewItemIsHiddenInBar:); route cell loops that mean "drawn"/"not drawn"
// (isLast, hit-test tracking rects, and similar) through it rather than
// re-spelling `!isInOverflowMenu && !isCollapsedHidden`, so a future addition to
// the definition of "drawn" lands everywhere. (Loops that additionally exclude
// chips or placeholders express a DIFFERENT concept -- a real drawable tab cell
// -- and intentionally do not funnel through here.)
- (BOOL)cellIsDrawnInBar:(PSMTabBarCell *)cell {
    return ![cell isInOverflowMenu] && ![cell isCollapsedHidden];
}

// Whether changing the title or icon of a cell could move any cell or show somewhere other than in
// the cell itself.
- (BOOL)layoutDependsOnContentsOfCell:(PSMTabBarCell *)cell {
    if (cell.isInOverflowMenu) {
        // The overflow menu's items are built from titles during layout.
        return YES;
    }
    if (cell.isCollapsedHidden) {
        // Its collapsed group's chip may show its contents, but they don't change the chip's size.
        // Smart truncation counts hidden tabs too, though.
        return [self smartTruncationMayHaveChangedForCell:cell];
    }
    if (NSIsEmptyRect(cell.frame)) {
        // Not laid out yet.
        return YES;
    }
    if (_orientation == PSMTabBarHorizontalOrientation && self.sizeCellsToFit) {
        return YES;
    }
    // A rename can change which end of every title the bar truncates.
    if ([self smartTruncationMayHaveChangedForCell:cell]) {
        return YES;
    }
    PSMProgressIndicator *indicator = [cell indicator];
    if (!indicator.isHidden && !_hideIndicators) {
        const NSRect frame = [cell indicatorRectForFrame:cell.frame];
        if (indicator.superview == self) {
            // A spinner keeps its old frame if the tab moves while the spinner is hidden.
            if (!NSEqualRects(indicator.frame, frame)) {
                return YES;
            }
        } else if (!NSIsEmptyRect([self visiblePartOfAccessoryFrame:frame ofCell:cell])) {
            // A missing spinner needs layout only if it would be in view.
            return YES;
        }
    }
    return NO;
}

- (void)redrawCell:(PSMTabBarCell *)cell {
    if ([_cells containsObject:cell] && [self cellIsDrawnInBar:cell] && !NSIsEmptyRect(cell.frame)) {
        [self setNeedsDisplayInRect:[_style dirtyFrameForCell:cell]];
    } else {
        // A collapsed group's chip may show it, or it isn't laid out yet.
        [self setNeedsDisplay:YES];
    }
}

// NSCell calls these when its value changes. NSControl redraws all of itself, but a tab bar only
// needs to redraw the one tab.
- (void)updateCell:(NSCell *)cell {
    if ([cell isKindOfClass:[PSMTabBarCell class]]) {
        [self redrawCell:(PSMTabBarCell *)cell];
    } else {
        [super updateCell:cell];
    }
}

- (void)updateCellInside:(NSCell *)cell {
    if ([cell isKindOfClass:[PSMTabBarCell class]]) {
        [self redrawCell:(PSMTabBarCell *)cell];
    } else {
        [super updateCellInside:cell];
    }
}

- (void)dragWillExitTabBar {
    const NSInteger count = self.tabView.tabViewItems.count;
    if (count <= 1) {
        _preDragSelectedTabIndex = NSNotFound;  // clear it on every exit, like the paths below
        return;
    }
    // Only move the selection if the tab that is leaving IS the selected one.
    // A group drag whose members don't include the active tab (the common case
    // of dragging a collapsed group while some other tab is active) must not
    // yank selection onto an arbitrary -- possibly collapsed/hidden -- neighbor.
    NSTabViewItem *selected = self.tabView.selectedTabViewItem;
    if (![[PSMTabDragAssistant sharedDragAssistant] isDraggingTabViewItem:selected]) {
        _preDragSelectedTabIndex = NSNotFound;
        return;
    }
    // Prefer the pre-drag selection if it's still a real, visible tab.
    if (_preDragSelectedTabIndex != NSNotFound && _preDragSelectedTabIndex >= 0 &&
        _preDragSelectedTabIndex < count) {
        NSTabViewItem *item = self.tabView.tabViewItems[_preDragSelectedTabIndex];
        if (![self tabViewItemIsHiddenInBar:item] &&
            ![[PSMTabDragAssistant sharedDragAssistant] isDraggingTabViewItem:item]) {
            [self.tabView selectTabViewItem:item];
            _preDragSelectedTabIndex = NSNotFound;
            return;
        }
    }
    // Otherwise pick the nearest visible tab that is neither leaving nor hidden.
    // If every remaining tab is hidden (all neighbors are collapsed members or in
    // the overflow menu), fall back to the nearest hidden non-leaving tab: leaving
    // the selection on the tab being torn out would let AppKit auto-select an
    // arbitrary neighbor after removal. When the fallback is a collapsed member the
    // drag-end heal (-expandTabGroupIfSelectedTabIsCollapsed via
    // -draggingDidBeginOrEnd:) expands its group and restores the invariant.
    const NSInteger currentIndex = [self.tabView indexOfTabViewItem:selected];
    if (currentIndex != NSNotFound) {
        NSTabViewItem *hiddenFallback = nil;  // nearest non-leaving tab, even if hidden
        for (NSInteger delta = 1; delta < count; delta++) {
            for (NSInteger sign = 1; sign >= -1; sign -= 2) {
                const NSInteger idx = currentIndex + sign * delta;
                if (idx < 0 || idx >= count) {
                    continue;
                }
                NSTabViewItem *item = self.tabView.tabViewItems[idx];
                if ([[PSMTabDragAssistant sharedDragAssistant] isDraggingTabViewItem:item]) {
                    continue;  // this one is leaving with the drag
                }
                if (![self tabViewItemIsHiddenInBar:item]) {
                    [self.tabView selectTabViewItem:item];
                    _preDragSelectedTabIndex = NSNotFound;
                    return;
                }
                if (!hiddenFallback) {
                    hiddenFallback = item;  // nearest hidden candidate, kept as last resort
                }
            }
        }
        if (hiddenFallback) {
            [self.tabView selectTabViewItem:hiddenFallback];
            _preDragSelectedTabIndex = NSNotFound;
            return;
        }
    }
    _preDragSelectedTabIndex = NSNotFound;
}

#pragma mark -
#pragma mark Hide/Show

- (void)hideTabBar:(BOOL)hide animate:(BOOL)animate {
    if (!_awakenedFromNib || (_isHidden && hide) || (!_isHidden && !hide) || (_currentStep != kPSMIsNotBeingResized)) {
        return;
    }

    [[self subviews] makeObjectsPerformSelector:@selector(removeFromSuperview)];
    _hideIndicators = YES;

    _isHidden = hide;
    _currentStep = 0;
    if (!animate)
        _currentStep = (int)kPSMHideAnimationSteps;

    float partnerOriginalSize, partnerOriginalOrigin, myOriginalSize, myOriginalOrigin, partnerTargetSize, partnerTargetOrigin, myTargetSize, myTargetOrigin;

    // target values for partner
    if ([self orientation] == PSMTabBarHorizontalOrientation) {
        // current (original) values
        myOriginalSize = [self frame].size.height;
        myOriginalOrigin = [self frame].origin.y;
        if (partnerView) {
            partnerOriginalSize = [partnerView frame].size.height;
            partnerOriginalOrigin = [partnerView frame].origin.y;
        } else {
            partnerOriginalSize = [[self window] frame].size.height;
            partnerOriginalOrigin = [[self window] frame].origin.y;
        }

        if (partnerView) {
            // above or below me?
            if ((myOriginalOrigin - 22) > partnerOriginalOrigin) {
                // partner is below me
                if (_isHidden) {
                    // I'm shrinking
                    myTargetOrigin = myOriginalOrigin + 21;
                    myTargetSize = myOriginalSize - 21;
                    partnerTargetOrigin = partnerOriginalOrigin;
                    partnerTargetSize = partnerOriginalSize + 21;
                } else {
                    // I'm growing
                    myTargetOrigin = myOriginalOrigin - 21;
                    myTargetSize = myOriginalSize + 21;
                    partnerTargetOrigin = partnerOriginalOrigin;
                    partnerTargetSize = partnerOriginalSize - 21;
                }
            } else {
                // partner is above me
                if (_isHidden) {
                    // I'm shrinking
                    myTargetOrigin = myOriginalOrigin;
                    myTargetSize = myOriginalSize - 21;
                    partnerTargetOrigin = partnerOriginalOrigin - 21;
                    partnerTargetSize = partnerOriginalSize + 21;
                } else {
                    // I'm growing
                    myTargetOrigin = myOriginalOrigin;
                    myTargetSize = myOriginalSize + 21;
                    partnerTargetOrigin = partnerOriginalOrigin + 21;
                    partnerTargetSize = partnerOriginalSize - 21;
                }
            }
        } else {
            // for window movement
            if (_isHidden) {
                // I'm shrinking
                myTargetOrigin = myOriginalOrigin;
                myTargetSize = myOriginalSize - 21;
                partnerTargetOrigin = partnerOriginalOrigin + 21;
                partnerTargetSize = partnerOriginalSize - 21;
            } else {
                // I'm growing
                myTargetOrigin = myOriginalOrigin;
                myTargetSize = myOriginalSize + 21;
                partnerTargetOrigin = partnerOriginalOrigin - 21;
                partnerTargetSize = partnerOriginalSize + 21;
            }
        }
    } else {
        // current (original) values
        myOriginalSize = [self frame].size.width;
        myOriginalOrigin = [self frame].origin.x;
        if (partnerView) {
            partnerOriginalSize = [partnerView frame].size.width;
            partnerOriginalOrigin = [partnerView frame].origin.x;
        } else {
            partnerOriginalSize = [[self window] frame].size.width;
            partnerOriginalOrigin = [[self window] frame].origin.x;
        }

        if (partnerView) {
            //to the left or right?
            if (myOriginalOrigin < partnerOriginalOrigin + partnerOriginalSize) {
                // partner is to the left
                if (_isHidden) {
                    // I'm shrinking
                    myTargetOrigin = myOriginalOrigin;
                    myTargetSize = 1;
                    partnerTargetOrigin = partnerOriginalOrigin - myOriginalSize + 1;
                    partnerTargetSize = partnerOriginalSize + myOriginalSize - 1;
                    _tabBarWidth = myOriginalSize;
                } else {
                    // I'm growing
                    myTargetOrigin = myOriginalOrigin;
                    myTargetSize = myOriginalSize + _tabBarWidth;
                    partnerTargetOrigin = partnerOriginalOrigin + _tabBarWidth;
                    partnerTargetSize = partnerOriginalSize - _tabBarWidth;
                }
            } else {
                // partner is to the right
                if (_isHidden) {
                    // I'm shrinking
                    myTargetOrigin = myOriginalOrigin + myOriginalSize;
                    myTargetSize = 1;
                    partnerTargetOrigin = partnerOriginalOrigin;
                    partnerTargetSize = partnerOriginalSize + myOriginalSize;
                    _tabBarWidth = myOriginalSize;
                } else {
                    // I'm growing
                    myTargetOrigin = myOriginalOrigin - _tabBarWidth;
                    myTargetSize = myOriginalSize + _tabBarWidth;
                    partnerTargetOrigin = partnerOriginalOrigin;
                    partnerTargetSize = partnerOriginalSize - _tabBarWidth;
                }
            }
        } else {
            // for window movement
            if (_isHidden) {
                // I'm shrinking
                myTargetOrigin = myOriginalOrigin;
                myTargetSize = 1;
                partnerTargetOrigin = partnerOriginalOrigin + myOriginalSize - 1;
                partnerTargetSize = partnerOriginalSize - myOriginalSize + 1;
                _tabBarWidth = myOriginalSize;
            } else {
                // I'm growing
                myTargetOrigin = myOriginalOrigin;
                myTargetSize = _tabBarWidth;
                partnerTargetOrigin = partnerOriginalOrigin - _tabBarWidth + 1;
                partnerTargetSize = partnerOriginalSize + _tabBarWidth - 1;
            }
        }
    }

    NSDictionary *userInfo = [NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithFloat:myOriginalOrigin], @"myOriginalOrigin", [NSNumber numberWithFloat:partnerOriginalOrigin], @"partnerOriginalOrigin", [NSNumber numberWithFloat:myOriginalSize], @"myOriginalSize", [NSNumber numberWithFloat:partnerOriginalSize], @"partnerOriginalSize", [NSNumber numberWithFloat:myTargetOrigin], @"myTargetOrigin", [NSNumber numberWithFloat:partnerTargetOrigin], @"partnerTargetOrigin", [NSNumber numberWithFloat:myTargetSize], @"myTargetSize", [NSNumber numberWithFloat:partnerTargetSize], @"partnerTargetSize", nil];
    [NSTimer scheduledTimerWithTimeInterval:(1.0/20.0) target:self selector:@selector(animateShowHide:) userInfo:userInfo repeats:YES];
}

- (void)animateShowHide:(NSTimer *)timer
{
    // moves the frame of the tab bar and window (or partner view) linearly to hide or show the tab bar
    NSRect myFrame = [self frame];
    NSDictionary *userInfo = [timer userInfo];
    float myCurrentOrigin = ([[userInfo objectForKey:@"myOriginalOrigin"] floatValue] + (([[userInfo objectForKey:@"myTargetOrigin"] floatValue] - [[userInfo objectForKey:@"myOriginalOrigin"] floatValue]) * (_currentStep/kPSMHideAnimationSteps)));
    float myCurrentSize = ([[userInfo objectForKey:@"myOriginalSize"] floatValue] + (([[userInfo objectForKey:@"myTargetSize"] floatValue] - [[userInfo objectForKey:@"myOriginalSize"] floatValue]) * (_currentStep/kPSMHideAnimationSteps)));
    float partnerCurrentOrigin = ([[userInfo objectForKey:@"partnerOriginalOrigin"] floatValue] + (([[userInfo objectForKey:@"partnerTargetOrigin"] floatValue] - [[userInfo objectForKey:@"partnerOriginalOrigin"] floatValue]) * (_currentStep/kPSMHideAnimationSteps)));
    float partnerCurrentSize = ([[userInfo objectForKey:@"partnerOriginalSize"] floatValue] + (([[userInfo objectForKey:@"partnerTargetSize"] floatValue] - [[userInfo objectForKey:@"partnerOriginalSize"] floatValue]) * (_currentStep/kPSMHideAnimationSteps)));

    NSRect myNewFrame;
    if ([self orientation] == PSMTabBarHorizontalOrientation) {
        myNewFrame = NSMakeRect(myFrame.origin.x, myCurrentOrigin, myFrame.size.width, myCurrentSize);
    } else {
        myNewFrame = NSMakeRect(myCurrentOrigin, myFrame.origin.y, myCurrentSize, myFrame.size.height);
    }

    if (partnerView) {
        // resize self and view
        NSRect resizeRect;
        if ([self orientation] == PSMTabBarHorizontalOrientation) {
            resizeRect = NSMakeRect([partnerView frame].origin.x, partnerCurrentOrigin, [partnerView frame].size.width, partnerCurrentSize);
        } else {
            resizeRect = NSMakeRect(partnerCurrentOrigin, [partnerView frame].origin.y, partnerCurrentSize, [partnerView frame].size.height);
        }
        [partnerView setFrame:resizeRect];
        [partnerView setNeedsDisplay:YES];
        [self setFrame:myNewFrame];
    } else {
        // resize self and window
        NSRect resizeRect;
        if ([self orientation] == PSMTabBarHorizontalOrientation) {
            resizeRect = NSMakeRect([[self window] frame].origin.x, partnerCurrentOrigin, [[self window] frame].size.width, partnerCurrentSize);
        } else {
            resizeRect = NSMakeRect(partnerCurrentOrigin, [[self window] frame].origin.y, partnerCurrentSize, [[self window] frame].size.height);
        }
        [[self window] setFrame:resizeRect display:YES];
        [self setFrame:myNewFrame];
    }

    // next
    _currentStep++;
    if (_currentStep == kPSMHideAnimationSteps + 1) {
        _currentStep = kPSMIsNotBeingResized;
        [self viewDidEndLiveResize];
        _hideIndicators = NO;
        [self update];

        // send the delegate messages
        if (_isHidden) {
            if ([[self delegate] respondsToSelector:@selector(tabView:tabBarDidHide:)]) {
                [[self delegate] tabView:[self tabView] tabBarDidHide:self];
            }
        } else {
            if ([[self delegate] respondsToSelector:@selector(tabView:tabBarDidUnhide:)]) {
                [[self delegate] tabView:[self tabView] tabBarDidUnhide:self];
            }
        }

        [timer invalidate];
    }
    [[self window] display];
}

- (BOOL)isTabBarHidden
{
    return _isHidden;
}

- (id)partnerView
{
    return partnerView;
}

- (void)setPartnerView:(id)view
{
    [partnerView release];
    [view retain];
    partnerView = view;
}

- (void)backgroundColorWillChange {
    _overflowPopUpButton.appearance = _style.accessoryAppearance;
    _addTabButton.appearance = _style.accessoryAppearance;
}

#pragma mark -
#pragma mark Drawing

- (BOOL)isFlipped
{
    return YES;
}

// In sonoma, rect can be larger than the bounds and filling can cause other views to be drawn over. WTF
- (void)drawRect:(NSRect)insaneRect {
#if PSM_DEBUG_DRAG_PERFORMANCE
    static int drawCount = 0;
    static CFAbsoluteTime lastDrawTime = 0;

    os_signpost_interval_begin(PSMTabBarLog(), OS_SIGNPOST_ID_EXCLUSIVE, "drawRect", "");
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
#endif

    const NSRect rect = NSIntersectionRect(self.bounds, insaneRect);
    for (PSMTabBarCell *cell in [self cells]) {
        [cell setIsLast:NO];
    }
    // The cell's isLast property is read ONLY by the cmd-9 "last tab" number badge
    // (the right-edge divider computes its own `cell == cells.lastObject` locally),
    // and cmd-9 always selects the last LOGICAL tab. So mark the last non-chip cell
    // even if it is overflowed or collapsed: the draw loop skips a non-drawn cell,
    // so the badge simply is not painted then (matching the pre-group behavior).
    // Targeting the last DRAWN cell instead would paint "9" on a tab cmd-9 does not
    // select (or on a trailing group chip, which draws no badge, hiding the hint).
    PSMTabBarCell *lastTab = nil;
    for (PSMTabBarCell *cell in [self cells]) {
        if (![cell isTabGroupChip]) {
            lastTab = cell;
        }
    }
    [lastTab setIsLast:YES];

    // A scrollable bar's cells run from the leading edge (under the window decorations -- stoplights,
    // window number, shortcut indicator -- when scrolled there) to the trailing edge (the right margin
    // where the add-tab button is pinned, on a horizontal bar). Clip the cell drawing to that region
    // and repaint the bar background in the excluded strips, so scrolled cells neither show under the
    // decorations nor draw over the button, and the strips still read as bar background. This is a pure
    // drawing clip -- no clipsToBounds (which forces layer backing and makes the bar render opaque) and
    // no background fill of our own that would break the bar's transparency.
    const BOOL scrollable = [self tabBarIsScrollable];
    const BOOL vertical = [self isVerticalOrientation];
    const BOOL horizontalFlag = (_orientation == PSMTabBarHorizontalOrientation);
    const CGFloat width = self.bounds.size.width;
    const CGFloat height = self.bounds.size.height;
    const CGFloat fullLength = vertical ? height : width;
    const CGFloat leadingMargin = scrollable ? [self scrollLeadingMargin] : 0;
    const CGFloat dragNudge = [self scrollDragNudge];
    const CGFloat effectiveOffset = _scrollOffset + dragNudge;
    const BOOL cutOffDecorationBand = (scrollable && effectiveOffset > 0 && leadingMargin > 0);
    const BOOL needClip = [self tabDrawingIsClipped];
    const CGFloat leadingClip = cutOffDecorationBand ? leadingMargin : 0;
    const CGFloat trailingClip = [self tabDrawingTrailingClip];

    // Paint the bar background in the leading decoration band and the trailing add-button margin, and
    // the tabs in the region between. Each strip goes through the style's own tab-bar drawing (clipped
    // to the strip, with no cells in the margins), so shaped/style-specific backgrounds come out right.
    // The three clips are disjoint, so the background is drawn once everywhere (transparency-safe) and
    // cells appear only between the margins.
    if (cutOffDecorationBand) {
        [self drawScrollMarginBackgroundClippedTo:(vertical ? NSMakeRect(0, 0, width, leadingMargin)
                                                            : NSMakeRect(0, 0, leadingMargin, height))];
    }
    if (needClip && trailingClip < fullLength) {
        [self drawScrollMarginBackgroundClippedTo:(vertical ? NSMakeRect(0, trailingClip, width, fullLength - trailingClip)
                                                            : NSMakeRect(trailingClip, 0, fullLength - trailingClip, height))];
    }

    if (needClip) {
        [NSGraphicsContext saveGraphicsState];
        const NSRect clip = vertical ? NSMakeRect(0, leadingClip, width, trailingClip - leadingClip)
                                     : NSMakeRect(leadingClip, 0, trailingClip - leadingClip, height);
        NSRectClip(clip);
    }
    [_style drawTabBar:self
                inRect:self.bounds
              clipRect:rect
            horizontal:horizontalFlag
          withOverflow:_lainOutWithOverflow];
    if (!NSIsEmptyRect(rect)) {
        [self drawSectionHeadingsInRect:rect];
    }
    [self drawMultiSelectionHighlights];
    [self drawPreviewedTabOutline];
    if (needClip) {
        [NSGraphicsContext restoreGraphicsState];
    }

#if PSM_DEBUG_DRAG_PERFORMANCE
    CFAbsoluteTime end = CFAbsoluteTimeGetCurrent();
    drawCount++;

    // Log every 10th draw during drag, or if it takes > 1ms
    BOOL isDragging = [[PSMTabDragAssistant sharedDragAssistant] isDragging];
    if (isDragging) {
        double elapsed = (end - start) * 1000;
        double sinceLast = lastDrawTime > 0 ? (start - lastDrawTime) * 1000 : 0;
        if (drawCount % 10 == 0 || elapsed > 1.0) {
            NSLog(@"[PSMTabBar] drawRect #%d took %.2fms (%.1fms since last draw, %d cells)",
                  drawCount, elapsed, sinceLast, (int)[[self cells] count]);
        }
    }
    lastDrawTime = start;

    os_signpost_interval_end(PSMTabBarLog(), OS_SIGNPOST_ID_EXCLUSIVE, "drawRect", "");
#endif
}

#pragma mark - Section headings

- (void)setHasSectionHeadings:(BOOL)hasSectionHeadings {
    if (hasSectionHeadings == _hasSectionHeadings) {
        return;
    }
    _hasSectionHeadings = hasSectionHeadings;
    [self setNeedsDisplay:YES];
}

// One line of heading text with room above and below. It doesn't depend on
// the tabs' height, so a heading stays a label even over tall rich tabs.
- (CGFloat)sectionHeadingHeight {
    return self.sectionHeadingLineHeight + 10;
}

- (CGFloat)sectionHeadingLineHeight {
    NSFont *font = [self sectionHeadingFontWithWeight:NSFontWeightSemibold];
    return ceil(font.ascender - font.descender + font.leading);
}

- (CGFloat)sectionTabIndent {
    const CGFloat gap = [_style respondsToSelector:@selector(sectionGuideGap)] ? MAX(0, [_style sectionGuideGap]) : 0;
    return self.sectionGuideOffset + gap;
}

- (CGFloat)sectionGuideOffset {
    return 12;
}

// The tab titles' size: a tab with rich content draws its title as its first
// line, scaled. Lines' sizes are the same for every tab, so the first tab
// with lines tells.
- (CGFloat)sectionHeadingFontSize {
    NSFont *baseFont = [NSFont systemFontOfSize:_style.fontSize];
    for (PSMTabBarCell *cell in _cells) {
        if ([cell isTabGroupChip]) {
            continue;
        }
        id identifier = [(NSTabViewItem *)[cell representedObject] identifier];
        if (![identifier respondsToSelector:@selector(psmTabRichLines)]) {
            continue;
        }
        PSMTabRichLine *title = [[identifier psmTabRichLines] firstObject];
        if (title) {
            return [PSMTabRichContentRenderer fontForLine:title baseFont:baseFont].pointSize;
        }
    }
    return baseFont.pointSize;
}

- (NSFont *)sectionHeadingFontWithWeight:(NSFontWeight)weight {
    return [NSFont systemFontOfSize:self.sectionHeadingFontSize weight:weight];
}

// The group for a chip that heads a section, or nil for a group's chip.
- (id<PSMTabGroup>)sectionHeadingGroupForChip:(PSMTabBarCell *)chip {
    if (![chip isTabGroupChip]) {
        return nil;
    }
    return [self sectionHeadingGroupWithIdentifier:chip.tabGroupIdentifier];
}

// How far in a cell's frame is: a tab under a section heading in a vertical
// bar is indented, and nothing else is.
- (CGFloat)sectionIndentForCell:(PSMTabBarCell *)cell {
    if ([self orientation] != PSMTabBarVerticalOrientation || ![self tabCellIsInSection:cell]) {
        return 0;
    }
    return self.sectionTabIndent;
}

// Whether a tab is under a section heading.
- (BOOL)tabCellIsInSection:(PSMTabBarCell *)cell {
    return ![cell isTabGroupChip] && [self sectionHeadingGroupWithIdentifier:cell.tabGroupIdentifier] != nil;
}

- (id<PSMTabGroup>)sectionHeadingGroupWithIdentifier:(NSString *)gid {
    if (!_hasSectionHeadings || gid.length == 0) {
        return nil;
    }
    id<PSMTabGroup> group = [self.tabGroupDataSource tabGroupWithIdentifier:gid];
    if ([group respondsToSelector:@selector(isSectionHeading)] && group.isSectionHeading) {
        return group;
    }
    return nil;
}

// A heading reads as the parent of the tabs under it: its text starts over the
// guide line that runs down their leading edge, then a faint rule goes to the
// trailing edge. The detail before the name is dimmer, so a directory reads as
// its path with its own name standing out. A long path loses its start, never
// the name.
- (void)drawSectionHeadingsInRect:(NSRect)dirtyRect {
    // A drag's image capture draws without decorations, or only one group's.
    if (!_hasSectionHeadings || self.suppressTabGroupRunDecoration || self.onlyTabGroupRunDecorationIdentifier) {
        return;
    }
    const BOOL mainAndActive = self.windowIsMainAndAppIsActive;
    NSColor *textColor = [_style textColorDefaultSelected:NO
                                          backgroundColor:nil
                                windowIsMainAndAppIsActive:mainAndActive];
    NSColor *nameColor = [textColor colorWithAlphaComponent:textColor.alphaComponent * 0.8];
    NSColor *dimColor = [textColor colorWithAlphaComponent:textColor.alphaComponent * 0.45];
    NSColor *ruleColor = [textColor colorWithAlphaComponent:textColor.alphaComponent * 0.25];
    NSColor *guideColor = [textColor colorWithAlphaComponent:textColor.alphaComponent * 0.35];
    NSFont *nameFont = [self sectionHeadingFontWithWeight:NSFontWeightSemibold];
    NSMutableParagraphStyle *paragraph = [[[NSMutableParagraphStyle alloc] init] autorelease];
    paragraph.lineBreakMode = NSLineBreakByTruncatingHead;
    NSDictionary *nameAttributes = @{
        NSFontAttributeName: nameFont,
        NSForegroundColorAttributeName: nameColor,
        NSParagraphStyleAttributeName: paragraph
    };
    NSDictionary *detailAttributes = @{
        NSFontAttributeName: [self sectionHeadingFontWithWeight:NSFontWeightRegular],
        NSForegroundColorAttributeName: dimColor,
        NSParagraphStyleAttributeName: paragraph
    };
    [self fillSectionBackgroundsInRect:dirtyRect];
    const CGFloat hairline = 1.0 / MAX(1, self.window.backingScaleFactor);
    const CGFloat guideOffset = self.sectionGuideOffset;
    const CGFloat trailing = 10;
    const CGFloat textGap = 8;
    for (PSMTabBarCell *cell in [self cells]) {
        if (![self cellIsDrawnInBar:cell] || NSIsEmptyRect(cell.frame)) {
            continue;
        }
        const NSRect frame = cell.frame;
        if (!NSIntersectsRect(frame, dirtyRect)) {
            continue;
        }
        id<PSMTabGroup> group = [self sectionHeadingGroupForChip:cell];
        if (!group) {
            continue;
        }
        // The guide line's x, so the line drops from under the text.
        const CGFloat textX = NSMinX(frame) + guideOffset;
        const CGFloat midY = round(NSMidY(frame));
        NSMutableAttributedString *text = [[[NSMutableAttributedString alloc] init] autorelease];
        NSString *detail = [group respondsToSelector:@selector(detail)] ? group.detail : nil;
        if (detail.length > 0) {
            [text appendAttributedString:[[[NSAttributedString alloc] initWithString:detail
                                                                          attributes:detailAttributes] autorelease]];
        }
        [text appendAttributedString:[[[NSAttributedString alloc] initWithString:group.name ?: @""
                                                                      attributes:nameAttributes] autorelease]];
        const CGFloat available = MAX(0, NSMaxX(frame) - trailing - textX);
        const NSSize textSize = [text size];
        const CGFloat lineHeight = ceil(textSize.height);
        const NSRect textRect = NSMakeRect(textX,
                                           round(NSMidY(frame) - lineHeight / 2),
                                           available,
                                           lineHeight);
        [text drawWithRect:textRect options:NSStringDrawingUsesLineFragmentOrigin];

        // The rule after the text, if there's room for one worth drawing.
        const CGFloat ruleMinX = textX + ceil(MIN(textSize.width, available)) + textGap;
        const CGFloat ruleMaxX = NSMaxX(frame) - trailing;
        if (ruleMaxX - ruleMinX >= 8) {
            [ruleColor set];
            NSRectFillUsingOperation(NSMakeRect(ruleMinX, midY, ruleMaxX - ruleMinX, hairline),
                                     NSCompositingOperationSourceOver);
        }
    }
    [self drawSectionGuidesInRect:dirtyRect color:guideColor];
}

// Has the style fill each heading, and the strip beside each indented tab,
// down to the next cell, if it wants to.
- (void)fillSectionBackgroundsInRect:(NSRect)dirtyRect {
    if (![_style respondsToSelector:@selector(drawSectionBackgroundInRect:)]) {
        return;
    }
    NSArray<PSMTabBarCell *> *cells = [[self cells] filteredArrayUsingBlock:^BOOL(PSMTabBarCell *cell) {
        return [self cellIsDrawnInBar:cell] && !NSIsEmptyRect(cell.frame);
    }];
    CGFloat headingMinX = 0;
    for (NSUInteger i = 0; i < cells.count; i++) {
        PSMTabBarCell *cell = cells[i];
        const NSRect frame = cell.frame;
        const CGFloat bottom = (i + 1 < cells.count) ? NSMinY(cells[i + 1].frame) : NSMaxY(frame);
        NSRect fill = NSZeroRect;
        if ([self sectionHeadingGroupForChip:cell]) {
            headingMinX = NSMinX(frame);
            fill = NSMakeRect(NSMinX(frame), NSMinY(frame), NSWidth(frame), bottom - NSMinY(frame));
        } else if ([self tabCellIsInSection:cell]) {
            // A point past the tab's edge, where the guide is drawn: a tab's
            // background can start a point in (Minimal's does), and the bar's
            // background showing there would make the guide look uneven.
            // A colored tab fills its whole frame, so leave it alone.
            const CGFloat overlap = cell.tabColor ? 0 : 1;
            fill = NSMakeRect(headingMinX, NSMinY(frame), NSMinX(frame) - headingMinX + overlap, bottom - NSMinY(frame));
        }
        fill = NSIntersectionRect(fill, dirtyRect);
        if (!NSIsEmptyRect(fill)) {
            [_style drawSectionBackgroundInRect:fill];
        }
    }
}

// A line down the leading edge of each section's tabs, from just under its
// heading's text to the bottom of its last tab. The selected tab's stretch
// is drawn thicker in the accent color, unless the style says not to.
- (void)drawSectionGuidesInRect:(NSRect)dirtyRect color:(NSColor *)color {
    const CGFloat guideWidth = 1;
    const CGFloat selectedWidth = 2;
    const BOOL marksSelection = (![_style respondsToSelector:@selector(sectionGuideMarksSelectedTab)] ||
                                 [_style sectionGuideMarksSelectedTab]);
    NSTabViewItem *selectedItem = marksSelection ? [_tabView selectedTabViewItem] : nil;
    // The section being walked: where its guide is and how far it goes.
    BOOL inSection = NO;
    CGFloat guideX = 0;
    CGFloat top = 0;
    CGFloat bottom = 0;
    NSRect selectedFrame = NSZeroRect;
    NSArray<PSMTabBarCell *> *cells = [self cells];
    for (NSUInteger i = 0; i <= cells.count; i++) {
        PSMTabBarCell *cell = i < cells.count ? cells[i] : nil;
        if (cell && (![self cellIsDrawnInBar:cell] || NSIsEmptyRect(cell.frame))) {
            continue;
        }
        if (cell && inSection && [self tabCellIsInSection:cell]) {
            bottom = NSMaxY(cell.frame);
            if ([cell.representedObject isEqual:selectedItem]) {
                selectedFrame = cell.frame;
            }
            continue;
        }
        // The section ended: draw its guide.
        if (inSection && bottom > top) {
            const NSRect guide = NSMakeRect(guideX, top, selectedWidth, bottom - top);
            if (NSIntersectsRect(guide, dirtyRect)) {
                [color set];
                NSRectFillUsingOperation(NSMakeRect(guideX, top, guideWidth, bottom - top),
                                         NSCompositingOperationSourceOver);
                if (!NSIsEmptyRect(selectedFrame)) {
                    [[NSColor controlAccentColor] set];
                    NSRectFillUsingOperation(NSMakeRect(guideX,
                                                        NSMinY(selectedFrame),
                                                        selectedWidth,
                                                        NSHeight(selectedFrame)),
                                             NSCompositingOperationSourceOver);
                }
            }
        }
        inSection = NO;
        selectedFrame = NSZeroRect;
        if (cell && [self sectionHeadingGroupForChip:cell]) {
            inSection = YES;
            guideX = NSMinX(cell.frame) + self.sectionGuideOffset;
            // The text is one line, centered, so this starts 2 under it.
            // Not from the frame's bottom, which some styles shorten.
            top = round(NSMidY(cell.frame) + self.sectionHeadingLineHeight / 2) + 2;
            bottom = top;
        }
    }
}

- (void)moveTabAtIndex:(NSInteger)sourceIndex toIndex:(NSInteger)destIndex
{
    DLog(@"moveTabAtIndex:%@ toIndex:%@ tabViewItems=%@ cells=%@",
         @(sourceIndex), @(destIndex), @(_tabView.numberOfTabViewItems), _cells);
    NSTabViewItem *theItem = [_tabView tabViewItemAtIndex:sourceIndex];
    BOOL reselect = ([_tabView selectedTabViewItem] == theItem);

    // Moving one tab would leave the rest of a multiple selection behind (or,
    // for the active tab, end it as a side effect of reselecting it), so any
    // move ends the selection, as a drag does.
    [self clearTabMultiSelection];

    id<NSTabViewDelegate> tempDelegate = [_tabView delegate];
    [_tabView setDelegate:nil];
    [theItem retain];
    [_tabView removeTabViewItem:theItem];
    [_tabView insertTabViewItem:theItem atIndex:destIndex];
    [theItem release];

    // sourceIndex/destIndex are tab-view indices. Strip chip cells so the
    // _cells move uses those indices directly (cell index == tab index in a
    // pure tab-cell list), then re-derive chips from the new order.
    [self removeAllTabGroupChipCells];
    id cell = [_cells objectAtIndex:sourceIndex];
    [cell retain];
    [_cells removeObjectAtIndex:sourceIndex];
    [_cells insertObject:cell atIndex:destIndex];
    [cell release];
    [self normalizeTabGroupChipCells];

    [_tabView setDelegate:tempDelegate];

    if (reselect) {
        [_tabView selectTabViewItem:theItem];
    }

    [self update:YES];
}

- (void)update {
    [self update:NO];
}

// Lay out immediately, canceling any in-flight width animation. -update:NO alone
// still takes the animated branch while _animationTimer is running (e.g. right
// after a membership change animates in a chip), which defers frame-setting to
// the timer. Use this when a caller needs final frames before the next draw.
- (void)updateWithoutAnimation {
    if (_animationTimer) {
        [_animationTimer invalidate];
        _animationTimer = nil;
    }
    // Explicit "I need final frames now" (drag, restore, invariant enforcement):
    // stop any collapse/expand slide so -update:NO settles to final frames.
    [self cancelCollapseAnimation];
    [self update:NO];
}

- (void)setFrame:(NSRect)frame {
    [super setFrame:frame];
    [self layoutTopAccessoryView];
    // A resize moves the trailing edge of the scroll region, so accessories need re-clipping against
    // it rather than waiting for the next -update:. The cells have NOT been laid out for the new size
    // yet, though -- that happens in the -_setupCells: to come -- so an accessory that measures as
    // entirely outside right now may just be sitting at its old position. Mask it away (reversible,
    // and the coming layout pass will mask it back) instead of pulling it out of the bar, which only
    // -_setupCells: can undo.
    [self syncTabProgressBars];
    [self clipAccessoriesToScrollRegionRemovingInvisible:NO];
}

#pragma mark - Top accessory

- (void)setInsets:(NSEdgeInsets)insets {
    _insets = insets;
    [self layoutTopAccessoryView];
}

- (void)setTopAccessoryView:(NSView *)view {
    if (view == _topAccessoryView) {
        return;
    }
    [_topAccessoryView removeFromSuperview];
    [_topAccessoryView release];
    _topAccessoryView = [view retain];
    if (view) {
        [self addSubview:view];
    }
    [self layoutTopAccessoryView];
}

- (void)setSearchHighlightQuery:(NSString *)query {
    // _searchHighlightQuery is nil while no search is going on. -isEqualToString: is declared
    // nonnull and returns NO for nil.
    if (query == _searchHighlightQuery ||
        (_searchHighlightQuery && [query isEqualToString:_searchHighlightQuery])) {
        return;
    }
    [_searchHighlightQuery release];
    _searchHighlightQuery = [query copy];
    [self setNeedsDisplay:YES];
}

- (void)setTopAccessoryBandHeight:(CGFloat)height {
    _topAccessoryBandHeight = height;
    [self layoutTopAccessoryView];
}

- (void)layoutTopAccessoryView {
    if (!_topAccessoryView) {
        return;
    }
    _topAccessoryView.hidden = (_orientation != PSMTabBarVerticalOrientation);
    if (_topAccessoryView.hidden) {
        return;
    }
    CGFloat left = _insets.left + 8;
    CGFloat right = _insets.right + 8;
    // When the style lines the view up with something of its own, it is the
    // view's alignment rect (what it looks like it spans) that lines up.
    BOOL alignsToStyle = NO;
    if ([_style respondsToSelector:@selector(topAccessoryViewSideMarginForVerticalTabBarControl)]) {
        const CGFloat margin = [_style topAccessoryViewSideMarginForVerticalTabBarControl];
        if (margin >= 0) {
            left = right = margin;
            alignsToStyle = YES;
        }
    }
    const CGFloat height = NSHeight(_topAccessoryView.frame);
    const CGFloat bandTop = _insets.top - _topAccessoryBandHeight;
    NSRect frame = NSMakeRect(left,
                              bandTop + round((_topAccessoryBandHeight - height) / 2.0),
                              MAX(0, NSWidth(self.bounds) - left - right),
                              height);
    if (alignsToStyle) {
        const NSEdgeInsets alignmentInsets = _topAccessoryView.alignmentRectInsets;
        frame.origin.x -= alignmentInsets.left;
        frame.size.width = MAX(0, NSWidth(frame) + alignmentInsets.left + alignmentInsets.right);
    }
    _topAccessoryView.frame = frame;
}

#pragma mark - Scrollable tab bar

// When this is on, tabs that don't fit stay in the bar and scrolling moves through them instead of the
// extras going into the overflow menu. Applies to whichever orientation is in use; the scroll axis is
// chosen from _orientation.
- (BOOL)tabBarIsScrollable {
    return [iTermPreferences boolForKey:kPreferenceKeyScrollableSideTabBar];
}

- (BOOL)isVerticalOrientation {
    return _orientation == PSMTabBarVerticalOrientation;
}

// Scroll position along the scroll axis (y for a vertical bar, x for a horizontal one), in points.
- (CGFloat)scrollOffset {
    return _scrollOffset;
}

// The inset before the first tab -- top for a vertical bar, left for a horizontal one. This is the
// band the window decorations (stoplights, window number, shortcut indicator) sit in.
- (CGFloat)scrollLeadingMargin {
    return ([self isVerticalOrientation]
            ? [[self style] topMarginForTabBarControl]
            : [[self style] leftMarginForTabBarControl]);
}

// Length of the scrollable tab region along the scroll axis. For a horizontal bar this stops at the
// right margin, where the add-tab button is pinned, so the last tab can scroll fully into the area to
// its left rather than under the button.
- (CGFloat)scrollViewportLength {
    if ([self isVerticalOrientation]) {
        return [self verticalTabAreaEnd];
    }
    const CGFloat rightMargin = [_style rightMarginForTabBarControlWithOverflow:NO
                                                                    addTabButton:self.showAddTabButton];
    return [self frame].size.width - rightMargin;
}

// Where a vertical bar's tabs must end: its height, less any bottom margin the style keeps clear.
- (CGFloat)verticalTabAreaEnd {
    CGFloat margin = 0;
    if ([_style respondsToSelector:@selector(bottomMarginForVerticalTabBarControl)]) {
        margin = [_style bottomMarginForVerticalTabBarControl];
    }
    return MAX(0, [self frame].size.height - margin);
}

// Height of one vertical tab cell. Every tab in a vertical bar is the same height; a group header can be
// shorter (see -heightOfTabGroupChipCell:). (Horizontal cells have variable widths, so there is no equivalent.)
- (CGFloat)verticalCellHeight {
    return [self genericCellRectWithOverflow:_showAddTabButton].size.height;
}

// Drag auto-scroll (revealing a drop slot past the viewport) shifts cells
// left without touching _scrollOffset, so the clip logic includes it or
// the shifted leading cells draw under the window decorations.
- (CGFloat)scrollDragNudge {
    if (![self tabBarIsScrollable]) {
        return 0;
    }
    return [[PSMTabDragAssistant sharedDragAssistant] dragScrollNudgeForTabBar:self];
}

// Only clip when tabs actually overflow the bar; with everything visible there is nothing to clip.
- (BOOL)tabDrawingIsClipped {
    return ([self tabBarIsScrollable] && ([self maximumScrollOffset] > 0 || [self scrollDragNudge] > 0));
}

- (CGFloat)tabDrawingTrailingClip {
    if (![self tabDrawingIsClipped]) {
        return [self isVerticalOrientation] ? self.bounds.size.height : self.bounds.size.width;
    }
    // The viewport clip stops at the last tab. A group's enclosing pill extends a
    // little past its tabs, so widen the trailing edge by that outset (into the
    // add-button margin, which has room) or the last group's outline is clipped.
    return [self scrollViewportLength] + [self effectiveTabGroupRunOutset];
}

// How far you can scroll before the last tab reaches the trailing edge; 0 when everything fits.
// _scrollContentExtent is the end of the layout walk, cached by reallyUpdate:.
- (CGFloat)maximumScrollOffset {
    return MAX(0, _scrollContentExtent - [self scrollViewportLength]);
}

- (void)clampScrollOffset {
    _scrollOffset = MAX(0, MIN([self maximumScrollOffset], _scrollOffset));
}

// Paints the bar's own background (and chrome, but no cells) into a scroll-margin strip by asking the
// style to draw the whole tab bar clipped to the strip with an empty cell clip rect. Going through the
// style keeps its background exactly right -- Tahoe's rounded bar excludes the add-button gap, the top
// line spans, etc. -- rather than a hand-rolled fill that would draw a background where the style
// deliberately leaves none.
- (void)drawScrollMarginBackgroundClippedTo:(NSRect)clipRect {
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(clipRect);
    [_style drawTabBar:self
                inRect:self.bounds
              clipRect:NSZeroRect
            horizontal:(_orientation == PSMTabBarHorizontalOrientation)
          withOverflow:_lainOutWithOverflow];
    [NSGraphicsContext restoreGraphicsState];
}

- (void)scrollWheel:(NSEvent *)event {
    [self pointerDidMove];
    if (![self tabBarIsScrollable] || [self maximumScrollOffset] <= 0) {
        // Not scrollable, or everything fits: let the event go on to whatever is behind us.
        [super scrollWheel:event];
        return;
    }
    CGFloat delta;
    CGFloat lineStep;
    if ([self isVerticalOrientation]) {
        // The view is flipped, so scrolling content down means decreasing the offset.
        delta = event.scrollingDeltaY;
        lineStep = [self verticalCellHeight];
    } else {
        // A horizontal bar scrolls on a horizontal swipe or on a vertical wheel, so a mouse with only a
        // vertical wheel can reach tabs past the edge.
        if (event.scrollingDeltaX != 0) {
            delta = event.scrollingDeltaX;
        } else if (event.scrollingDeltaY != 0) {
            delta = event.scrollingDeltaY;
        } else {
            [super scrollWheel:event];
            return;
        }
        lineStep = _cellOptimumWidth;
    }
    // Precise deltas (trackpad, Magic Mouse) are already in points. Line-based deltas (a notched
    // wheel) are in lines, so scale them to about one tab per line.
    if (!event.hasPreciseScrollingDeltas) {
        delta *= lineStep;
    }
    const CGFloat clamped = MAX(0, MIN([self maximumScrollOffset], _scrollOffset - delta));
    if (clamped == _scrollOffset) {
        return;
    }
    _scrollOffset = clamped;
    // Manual scrolling takes over from the auto-scroll-to-selected behavior.
    _keepSelectedTabInView = NO;
    [self update:NO];
    // Cells moved under a stationary cursor, so tracking areas didn't fire. Re-sync hover/highlight
    // state to the cells now under the mouse.
    [self updateTrackingAreas];
}

// Keeps the active tab on screen -- e.g. after cmd-shift-[ walks past the leading edge, or when a tab
// is selected from somewhere other than the bar. Reads the cell's current (scrolled) frame so it works
// for either orientation and any cell size.
- (void)scrollSelectedTabIntoView {
    if (![self tabBarIsScrollable]) {
        return;
    }
    const NSInteger index = [_cells indexOfObjectPassingTest:^BOOL(PSMTabBarCell *cell, NSUInteger i, BOOL *stop) {
        return [[cell representedObject] isEqualTo:[self->_tabView selectedTabViewItem]];
    }];
    // A hidden tab, as during a search, has no place to scroll to.
    if (index == NSNotFound || [[_cells objectAtIndex:index] isCollapsedHidden]) {
        return;
    }
    const BOOL vertical = [self isVerticalOrientation];
    const NSRect frame = [[_cells objectAtIndex:index] frame];
    // The on-screen leading edge is (contentPos - offset), so contentPos = frame's leading edge + offset.
    const CGFloat contentPos = (vertical ? NSMinY(frame) : NSMinX(frame)) + _scrollOffset;
    const CGFloat cellLength = (vertical ? NSHeight(frame) : NSWidth(frame));
    const CGFloat leadingMargin = [self scrollLeadingMargin];
    const CGFloat viewportLength = [self scrollViewportLength];

    CGFloat offset = _scrollOffset;
    // The region not hidden by the window decorations is [leadingMargin, viewportLength]. Bring the
    // whole cell into it so an activated tab ends up fully visible rather than tucked under them.
    if (contentPos - offset < leadingMargin) {
        offset = contentPos - leadingMargin;
    } else if ((contentPos + cellLength) - offset > viewportLength) {
        offset = (contentPos + cellLength) - viewportLength;
    } else {
        return;
    }
    offset = MAX(0, MIN([self maximumScrollOffset], offset));
    if (offset == _scrollOffset) {
        return;
    }
    _scrollOffset = offset;
    [self update:NO];
    // Cells moved under a stationary cursor, so tracking areas didn't fire. Re-sync hover/highlight.
    [self updateTrackingAreas];
}

// Per-cell accessory subviews (the activity spinner, custom download progress bars) draw on top of
// drawRect:, so the drawRect clip cannot cover them. Nor can a clipping container: clipsToBounds on
// the bar forces layer backing, which makes it render opaque over a transparent window. So instead,
// after every layout pass has positioned its subviews, mask each accessory to the part of it inside
// the scrollable region. Masking rather than hiding outright matters for a cell that is only partly
// scrolled under the decorations: its accessory should be cut off at the margin, not vanish. Runs
// last so nothing added or moved after _setupCells can leak one out of the scrollable region.
//
// Progress bars are clipped by -syncTabProgressBars, which runs just before this and already has the
// style's clip path in hand; only the indicators are left to do here.
//
// An indicator outlives many layout passes and keeps whatever mask it was last given, so this runs
// even when the bar is not scrollable: -visiblePartOfAccessoryFrame:ofCell: reports everything as
// visible in that case, which is what clears a mask left over from when it was scrollable.
//
// `removeInvisible` is for a caller whose cell frames are current: an indicator with nothing visible
// is taken out of the bar and its spinner stopped, which is cheaper than keeping an invisible view
// animating, but only -_setupCells: puts it back. A caller working against a stale layout passes NO
// and gets a mask covering the whole indicator instead, which the next pass undoes by itself.
- (void)clipAccessoriesToScrollRegionRemovingInvisible:(BOOL)removeInvisible {
    NSBezierPath *accessoryClipPath = [self accessoryClipPath];
    for (PSMTabBarCell *cell in _cells) {
        PSMProgressIndicator *indicator = [cell indicator];
        if (indicator.superview != self) {
            continue;
        }
        const NSRect visible = [self visiblePartOfAccessoryFrame:indicator.frame ofCell:cell];
        if (NSIsEmptyRect(visible) && removeInvisible) {
            indicator.layer.mask = nil;
            indicator.animate = NO;
            [indicator removeFromSuperview];
            continue;
        }
        [self setMaskOfAccessory:indicator
                        toShapes:[self maskShapesForAccessoryFrame:indicator.frame
                                                        styleShape:nil
                                                 accessoryClipPath:accessoryClipPath]
                       clippedTo:PSMRectInLayerCoordinates(visible, indicator.frame)];
    }
}

- (void)update:(BOOL)animate {
    // This method handles all of the cell layout, and is called when something changes to require
    // the refresh.  This method is not called during drag and drop. See the PSMTabDragAssistant's
    // calculateDragAnimationForTabBar: method, which does layout in that case.

    // Make sure all of our tabs are accounted for before updating. Count
    // only tab cells; chip cells are extra cells with no tab view item.
    NSUInteger tabCellCount = 0;
    for (PSMTabBarCell *cell in _cells) {
        if (![cell isTabGroupChip]) {
            tabCellCount++;
        }
    }
    if ((NSUInteger)[_tabView numberOfTabViewItems] != tabCellCount) {
        // The pending collapse/expand flag is consumed only inside -reallyUpdate:,
        // which this early return skips. Clear it here or it would survive to the
        // next ordinary relayout (a title/activity refresh) and spuriously launch a
        // collapse slide from unrelated frame state.
        _collapseExpandPending = NO;
        return;
    }

    // Hide or show? These do nothing if already in the desired state.
    if ((_hideForSingleTab) && ([_cells count] <= 1)) {
        [self hideTabBar:YES animate:YES];
    } else {
        [self hideTabBar:NO animate:YES];
    }

    [self coalesceToolTipUpdates:^{
        [self reallyUpdate:animate];
    }];
}

- (void)coalesceToolTipUpdates:(void (^)(void))block {
    NSArray<PSMToolTip *> *before = [[_tooltips copy] autorelease];
    _toolTipCoalescing += 1;
    block();
    _toolTipCoalescing -= 1;
    if (_toolTipCoalescing > 0) {
        return;
    }
    if ([_tooltips isEqual:before]) {
        // Copy old objects back so we can have the tags set.
        [_tooltips removeAllObjects];
        [_tooltips addObjectsFromArray:before];
        return;
    }
    [super removeAllToolTips];
    [_tooltips enumerateObjectsUsingBlock:^(PSMToolTip * _Nonnull tip, NSUInteger idx, BOOL * _Nonnull stop) {
        const NSToolTipTag tag = [super addToolTipRect:tip.rect owner:tip.owner userData:tip.data];
        tip.tag = @(tag);
    }];
}

- (void)removeAllToolTips {
    [_tooltips removeAllObjects];
    if (!_toolTipCoalescing) {
        [super removeAllToolTips];
    }
}

- (NSToolTipTag)addToolTipRect:(NSRect)rect owner:(id)owner userData:(nullable void *)data {
    NSNumber *tagNumber = nil;
    if (!_toolTipCoalescing) {
        const NSToolTipTag tag = [super addToolTipRect:rect owner:owner userData:data];
        tagNumber = @(tag);
    }
    [_tooltips addObject:[PSMToolTip toolTipWithRect:rect owner:owner userData:data tag:tagNumber]];
    return tagNumber.integerValue;
}

- (void)removeToolTip:(NSToolTipTag)tag {
    NSUInteger index = [_tooltips indexOfObjectPassingTest:^BOOL(PSMToolTip * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        return obj.tag != nil && obj.tag.integerValue == tag;
    }];
    if (index != NSNotFound) {
        [_tooltips removeObjectAtIndex:index];
    }

    if (!_toolTipCoalescing) {
        [super removeToolTip:tag];
    }
}

- (void)reallyUpdate:(BOOL)animate {
    [self _removeCellTrackingRects];

    NSLineBreakMode truncationStyle = [self truncationStyle];

    // Update cells' settings in case they changed.
    for (PSMTabBarCell *cell in _cells) {
        cell.truncationStyle = truncationStyle;
        cell.hasCloseButton = _hasCloseButton;
        [cell updateForStyle];
        cell.isCloseButtonSuppressed = [self disableTabClose];
        // Remove highlight if cursor is no longer in cell. Could happen if
        // cell moves because of added/removed tab. Tracking rects aren't smart
        // enough to handle this.
        [cell updateHighlight];
        [cell updateIndicators];
    }

    // Calculate number of cells to fit in the control and cell widths.
    const NSInteger cellCount = [_cells count];
    // A collapse/expand toggle -- or a chip cell being inserted/removed -- asks
    // (once) for the dedicated collapse animator, which lays out every frame via
    // -_setupCells: (correct per-frame positions, unlike -_animateCells:) and
    // handles both scrollable and non-scrollable horizontal bars.
    const BOOL collapseExpand = _collapseExpandPending;
    _collapseExpandPending = NO;
    if (_collapseAnimating && !collapseExpand) {
        if ((NSInteger)_cells.count == (NSInteger)_collapseStartWidths.count &&
            NSEqualSizes(self.bounds.size, _collapseAnimBounds)) {
            // An incidental relayout arrived mid-slide with the SAME cell set and
            // the SAME bar size -- e.g. a revealed member's session refreshing its
            // title/activity fires a plain -update. Keep the slide going: re-apply
            // the current frame so nothing snaps. Explicit snaps (drag, restore,
            // invariant) come via -updateWithoutAnimation, which cancels the slide
            // first, so they don't reach here. (This is why expand -- which reveals
            // tabs -- used to jump to its final frame while collapse never did.)
            [self layoutCollapseAnimationFrame];
            return;
        }
        // The cell set changed (tab added/removed/reordered) or the bar's size
        // changed (window resize, fullscreen, toolbelt): the slide's captured
        // start/target widths no longer fit, so cancel and let the layout below
        // settle to the new geometry.
        [self cancelCollapseAnimation];
    }
    if ([self orientation] == PSMTabBarHorizontalOrientation) {
        if ([self tabBarIsScrollable]) {
            [self layoutScrollableHorizontalTabsWithCellCount:cellCount animate:collapseExpand];
        } else if (collapseExpand && cellCount > 0) {
            // Animate toward the POST-toggle arrangement. _lainOutWithOverflow
            // still holds the PRE-toggle overflow state (it is only written when a
            // layout completes, see finishUpdateWithRegularWidths:), and the two
            // overflow variants differ (withOverflow reserves a wider right margin
            // and drops tail cells). Reusing the cached flag would slide toward the
            // wrong widths while the settle lands on the other variant, snapping
            // tail tabs into the overflow menu at the end. Pick the variant the
            // settle will choose.
            [self startCollapseAnimationWithTargetWidths:[self settledHorizontalCellWidths]];
            return;
        } else if ((animate || _animationTimer != nil) && cellCount > 0) {
            // Animate only on horizontal tab bars.
            if (_animationTimer) {
                [_animationTimer invalidate];
            }

            _animationDelta = 0.0f;
            _animationTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 30.0
                                                               target:self
                                                             selector:@selector(_animateCells:)
                                                             userInfo:[self cellWidthsForHorizontalArrangementWithOverflow:_lainOutWithOverflow]
                                                              repeats:YES];
            return;
        } else {
            [self finishUpdateWithRegularWidths:[self cellWidthsForHorizontalArrangementWithOverflow:NO]
                             widthsWithOverflow:[self cellWidthsForHorizontalArrangementWithOverflow:YES]];
        }
    } else {
        // Vertical orientation
        if (collapseExpand && cellCount > 0) {
            [self startVerticalCollapseAnimation];
            return;
        }
        CGFloat currentOrigin = [[self style] topMarginForTabBarControl];
        NSRect cellRect = [self genericCellRectWithOverflow:(NO || _showAddTabButton)];
        const CGFloat tabHeight = cellRect.size.height;
        NSMutableArray *newOrigins = [NSMutableArray arrayWithCapacity:cellCount];

        if ([self tabBarIsScrollable]) {
            // Give every cell an origin, shifted up by the scroll offset. Cells above or below the
            // visible rect just get off-screen frames and are clipped when drawn (see the drawRect:
            // clip), so nothing lands in the overflow menu -- the scroll wheel reaches them instead.
            // Group chip cells are short; everything else uses the tab height.
            CGFloat totalHeight = 0;
            for (int i = 0; i < cellCount; ++i) {
                PSMTabBarCell *cell = _cells[i];
                if (cell.isCollapsedHidden) {
                    continue;  // hidden by a collapsed group: no height
                }
                totalHeight += cell.isTabGroupChip ? [self heightOfTabGroupChipCellAtIndex:i] : tabHeight;
            }
            _scrollContentExtent = [[self style] topMarginForTabBarControl] + totalHeight;
            [self clampScrollOffset];
            currentOrigin -= _scrollOffset;
            for (int i = 0; i < cellCount; ++i) {
                [newOrigins addObject:@(currentOrigin)];
                if (_cells[i].isCollapsedHidden) {
                    continue;  // zero height: keep this origin but don't advance
                }
                currentOrigin += _cells[i].isTabGroupChip ? [self heightOfTabGroupChipCellAtIndex:i] : tabHeight;
            }
        } else {
            for (int i = 0; i < cellCount; ++i) {
                if (_cells[i].isCollapsedHidden) {
                    // Zero height, index-aligned origin, never breaks the walk.
                    [newOrigins addObject:@(currentOrigin)];
                    continue;
                }
                const CGFloat h = _cells[i].isTabGroupChip ? [self heightOfTabGroupChipCellAtIndex:i] : tabHeight;
                if (currentOrigin + h <= [self verticalTabAreaEnd]) {
                    [newOrigins addObject:@(currentOrigin)];
                    currentOrigin += h;
                } else {
                    // Out of room; the rest go into overflow. Reclaim a drawn
                    // cell-height for the bottom-pinned overflow button. A trailing
                    // collapsed member has zero height, so removing it frees no
                    // vertical space (the last visible cell would still end at
                    // currentOrigin and overlap the overflow control): pop past any
                    // trailing collapsed members to the last real origin.
                    if ([newOrigins count] > 0 && [self verticalTabAreaEnd] - currentOrigin < h) {
                        [PSMTabBarControl reclaimRowForOverflowButtonInOrigins:newOrigins
                                                                           end:currentOrigin
                                                                     available:[self verticalTabAreaEnd]
                                                                     rowHeight:tabHeight];
                    }
                    break;
                }
            }
        }
        [self finishUpdateWithRegularWidths:newOrigins widthsWithOverflow:newOrigins];
    }

    [self syncTabProgressBars];
    [self clipAccessoriesToScrollRegionRemovingInvisible:YES];
    if (_keepSelectedTabInView && !_adjustingScrollForSelection) {
        // Re-check after each layout so a tab whose width settles asynchronously ends up fully visible.
        _adjustingScrollForSelection = YES;
        [self scrollSelectedTabIntoView];
        _adjustingScrollForSelection = NO;
    }
    [self setNeedsDisplay:YES];
}

+ (NSArray<PSMTabBarCell *> *)cellsByInsertingTabGroupChipsInto:(NSArray<PSMTabBarCell *> *)tabCells
                                                   controlView:(PSMTabBarControl *)controlView {
    // On a placeholder-free cell list the drag variant's placeholder branch
    // never fires, so the two entry points share one implementation and the
    // chip-minting rules cannot drift between the normalized and mid-drag
    // worlds.
    return [self cellsByInsertingDragChipsInto:tabCells controlView:controlView];
}

// Append a chip for every level of `path` below the prefix it shares with
// `currentPath`, so a run entering a sub-group gets the sub-group's chip (and,
// when it also enters the parent, the parent's chip first). A sub-group's chip
// is hidden when the cell that opens it sits in a collapsed parent.
static void PSMAppendChipsForPath(NSArray<NSString *> *path,
                                  NSArray<NSString *> *currentPath,
                                  PSMTabBarCell *cell,
                                  PSMTabBarControl *controlView,
                                  NSMutableArray<PSMTabBarCell *> *result) {
    NSUInteger shared = 0;
    while (shared < path.count && shared < currentPath.count &&
           [path[shared] isEqualToString:currentPath[shared]]) {
        shared++;
    }
    for (NSUInteger level = shared; level < path.count; level++) {
        PSMTabBarCell *chip = [[[PSMTabBarCell alloc] initWithControlView:controlView] autorelease];
        [chip setIsTabGroupChip:YES];
        [chip setTabGroupIdentifier:path[level]];
        if (level > 0) {
            [chip setTabGroupParentIdentifier:path[level - 1]];
            [chip setIsCollapsedHidden:cell.isTabGroupParentCollapsed];
        }
        [result addObject:chip];
    }
}

+ (NSArray<PSMTabBarCell *> *)cellsByInsertingDragChipsInto:(NSArray<PSMTabBarCell *> *)cells
                                                controlView:(PSMTabBarControl *)controlView {
    NSMutableArray<PSMTabBarCell *> *result = [NSMutableArray array];
    // The group path of the run being built. With nesting a run is a path: a
    // sub-group's run sits inside its parent's, so leaving the sub-group for a
    // direct member of the parent continues the parent's run without a new chip.
    NSArray<NSString *> *runPath = @[];
    for (PSMTabBarCell *cell in cells) {
        if ([cell isTabGroupChip]) {
            // Stray chip from a prior pass: drop it, we re-derive below.
            continue;
        }
        if ([cell isPlaceholder]) {
            // Placeholders are transparent to run detection so a group split
            // only by placeholders (e.g. the dragged tab's gap) stays one run.
            // Exception: the dragged member's drop-slot placeholder carries its
            // group id, so it anchors the run (and its chip) at that slot rather
            // than letting the chip jump past it to the next real member.
            if ([cell tabGroupIdentifier].length > 0) {
                NSArray<NSString *> *path = [cell tabGroupPath];
                PSMAppendChipsForPath(path, runPath, cell, controlView, result);
                runPath = path;
            }
            [result addObject:cell];
            continue;
        }
        NSArray<NSString *> *path = [cell tabGroupPath];
        PSMAppendChipsForPath(path, runPath, cell, controlView, result);
        runPath = path;
        [result addObject:cell];
    }
    return result;
}

+ (NSInteger)cellIndexForTabIndex:(NSInteger)tabIndex inCells:(NSArray<PSMTabBarCell *> *)cells {
    NSInteger tab = -1;
    for (NSInteger i = 0; i < (NSInteger)cells.count; i++) {
        if ([cells[i] isTabGroupChip]) {
            continue;
        }
        tab++;
        if (tab == tabIndex) {
            return i;
        }
    }
    return (NSInteger)cells.count;
}

+ (NSInteger)tabIndexForCellIndex:(NSInteger)cellIndex inCells:(NSArray<PSMTabBarCell *> *)cells {
    if (cellIndex < 0 || cellIndex >= (NSInteger)cells.count) {
        return NSNotFound;
    }
    if ([cells[cellIndex] isTabGroupChip]) {
        return NSNotFound;
    }
    NSInteger tab = -1;
    for (NSInteger i = 0; i <= cellIndex; i++) {
        if (![cells[i] isTabGroupChip]) {
            tab++;
        }
    }
    return tab;
}

// Lays out a horizontal bar in scrollable mode. If the tabs at their natural widths overflow the bar,
// give every cell its natural width and scroll (no overflow menu, no width animation). If they fit,
// fall back to the normal fit layout so the bar looks exactly as it does without scrolling.
- (void)layoutScrollableHorizontalTabsWithCellCount:(NSInteger)cellCount
                                            animate:(BOOL)animate {
    if (_animationTimer && !animate) {
        // A width animation from a prior state would fight the scroll layout,
        // unless we are the ones starting a collapse/expand animation now.
        [_animationTimer invalidate];
        _animationTimer = nil;
    }
    NSArray<NSNumber *> *widths = [self naturalHorizontalCellWidths];
    const CGFloat spacing = _style.intercellSpacing;
    CGFloat sum = 0;
    for (NSNumber *w in widths) {
        sum += w.doubleValue;
    }
    // Collapsed members contribute 0 width (naturalHorizontalCellWidths) and no
    // intercell spacing, so count only non-collapsed cells for the spacing budget.
    const NSInteger visibleCellCount = [self numberOfCellsContributingIntercellSpacing];
    const CGFloat totalTabWidth = sum + spacing * MAX(0, (CGFloat)(visibleCellCount - 1));
    NSArray<NSNumber *> *targetWidths;
    NSArray<NSNumber *> *overflowWidths;
    if (cellCount > 0 && totalTabWidth > [self availableCellWidthWithOverflow:NO]) {
        // Overflows: natural widths + scroll.
        _scrollContentExtent = [[self style] leftMarginForTabBarControl] + totalTabWidth;
        [self clampScrollOffset];
        targetWidths = widths;
        overflowWidths = widths;
    } else {
        // Everything fits: keep the normal look (stretch/optimal), no scroll.
        _scrollContentExtent = 0;
        [self clampScrollOffset];
        targetWidths = [self cellWidthsForHorizontalArrangementWithOverflow:NO];
        overflowWidths = [self cellWidthsForHorizontalArrangementWithOverflow:YES];
    }
    if (animate && cellCount > 0) {
        [self startCollapseAnimationWithTargetWidths:targetWidths];
    } else {
        [self finishUpdateWithRegularWidths:targetWidths widthsWithOverflow:overflowWidths];
    }
}

// Begin (or retarget) the collapse/expand width animation. Interpolates each
// cell's width from its current value to `targetWidths` and re-lays-out via
// -_setupCells: each frame, so scroll, chip height, cross-axis, and contiguity
// stay correct. Chip cells snap to their target width immediately: a group chip
// is a label, not a tab, and tweening its width oversizes the colored area
// beside the name mid-slide. The single target array (which already reflects the
// post-change fit/stretch layout) makes the group shrink and the survivors grow
// in one pass rather than two.
- (void)startCollapseAnimationWithTargetWidths:(NSArray<NSNumber *> *)targetWidths {
    // Cancel any width animation from the other animator so they don't fight.
    if (_animationTimer) {
        [_animationTimer invalidate];
        _animationTimer = nil;
    }
    NSMutableArray<NSNumber *> *start = [NSMutableArray arrayWithCapacity:_cells.count];
    for (NSInteger i = 0; i < (NSInteger)_cells.count; i++) {
        [start addObject:@(NSWidth(_cells[i].frame))];
    }
    NSMutableArray<NSNumber *> *target = [[targetWidths mutableCopy] autorelease];
    // The caller's width array is an index-aligned PREFIX of _cells: on a
    // non-scrollable bar that overflows it stops at the fit boundary (the tail
    // goes to the "..." menu). The remap below and the per-frame interpolation
    // index it by full _cells position, so pad it to _cells.count to avoid an
    // out-of-range access. A cell past the boundary is not shown, so its
    // interpolation target is 0; the settled layout is recomputed fresh at
    // -finishCollapseAnimation (via -update:NO), which maps the tail back into
    // the overflow menu.
    while ((NSInteger)target.count < (NSInteger)_cells.count) {
        [target addObject:@0];
    }

    // The chip tweens its width like any other cell: its start is its current
    // frame (the WIDE collapsed width when expanding, the NARROW expanded width
    // when collapsing) and its target is the settled width the caller supplied
    // (narrow when expanding, wide when collapsing). So a chip gradually shrinks as
    // its members grow out of it (expand) and gradually grows as they shrink in
    // (collapse), with the group's total width continuous at both endpoints -- no
    // solid-chip snap, and no delta remap that would also wrongly resize sibling
    // groups the whole-bar relayout happens to be shrinking. Mid-slide the chip is
    // wider than its name needs, so the group-color band between the name and the
    // first tab is briefly wider; it narrows to its settled size as the slide ends.

    // MRR: retain-on-assign (copy), releasing any previous arrays first. The
    // settled layout is recomputed fresh by -finishCollapseAnimation (via
    // -update:NO), so there is nothing else to stash here.
    [_collapseStartWidths release];
    _collapseStartWidths = [start copy];
    [_collapseTargetWidths release];
    _collapseTargetWidths = [target copy];
    _collapseAnimT = 0.0;
    _collapseAnimating = YES;
    _collapseAnimBounds = self.bounds.size;
    if (_collapseAnimTimer) {
        [_collapseAnimTimer invalidate];
    }
    [self hideTabProgressBarsForCollapseAnimation];
    // Lay out the first (t=0) frame immediately so nothing blinks, then tick.
    [self layoutCollapseAnimationFrame];
    _collapseAnimTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 60.0
                                                          target:self
                                                        selector:@selector(_animateCollapse:)
                                                      userInfo:nil
                                                       repeats:YES];
}

// Smoothstep ease so the slide starts and ends gently.
static CGFloat PSMCollapseEase(CGFloat t) {
    if (t <= 0) {
        return 0;
    }
    if (t >= 1) {
        return 1;
    }
    return t * t * (3.0 - 2.0 * t);
}

- (void)layoutCollapseAnimationFrame {
    if (_collapseVertical) {
        [self layoutVerticalCollapseFrame];
        return;
    }
    const CGFloat eased = PSMCollapseEase(_collapseAnimT);
    NSMutableArray<NSNumber *> *widths = [NSMutableArray arrayWithCapacity:_cells.count];
    for (NSInteger i = 0; i < (NSInteger)_cells.count; i++) {
        // Interpolate every cell (including the chip) from its current width to
        // the target. The chip's start width is its current frame -- collapsed
        // (wide, with the count+chevron room) when expanding, expanded (narrow)
        // when collapsing -- so the slide begins at the true starting size and no
        // neighbor jumps: expand shrinks the chip as members grow, collapse widens
        // it as members shrink, both monotonic.
        const CGFloat a = (i < (NSInteger)_collapseStartWidths.count) ? _collapseStartWidths[i].doubleValue : 0;
        const CGFloat b = (i < (NSInteger)_collapseTargetWidths.count) ? _collapseTargetWidths[i].doubleValue : 0;
        [widths addObject:@(a + (b - a) * eased)];
    }
    if ([self tabBarIsScrollable]) {
        // The interpolated widths differ from the settled extent that
        // -layoutScrollableHorizontalTabs... clamped to before the slide, so keep
        // the scroll geometry valid each frame (mirrors the vertical path); a bar
        // scrolled to the right would otherwise gap or jump mid-slide.
        CGFloat sum = 0;
        NSInteger laidOut = 0;
        for (NSInteger i = 0; i < (NSInteger)_cells.count; i++) {
            const CGFloat w = widths[i].doubleValue;
            sum += w;
            // A collapsed member with a zero interpolated width is not laid out
            // (no cell, no intercell spacing); everything else advances.
            if (!(_cells[i].isCollapsedHidden && w <= 0)) {
                laidOut++;
            }
        }
        const CGFloat spacing = _style.intercellSpacing;
        _scrollContentExtent = [[self style] leftMarginForTabBarControl] + sum +
                               spacing * MAX(0, (CGFloat)(laidOut - 1));
        [self clampScrollOffset];
    }
    // The interpolated width > 0 keeps a collapsing member laid out (not zeroed)
    // by -_setupCells: so it slides shut/open.
    [self _setupCells:widths];
    // -_setupCells: just moved the indicators, and an accessory's mask is in its own coordinates, so
    // it still describes where that indicator was. Re-clip every tick, or a partly clipped spinner
    // stays sliced for the length of the slide: -finishCollapseAnimation settles only the last
    // frame. Pass NO because a member interpolating through zero width would otherwise be pulled out
    // of the bar, and only -_setupCells: puts one back. Progress bars need nothing here, being
    // hidden for the duration by -hideTabProgressBarsForCollapseAnimation.
    [self clipAccessoriesToScrollRegionRemovingInvisible:NO];
    [self setNeedsDisplay:YES];
}

- (void)_animateCollapse:(NSTimer *)timer {
    // A drag lays the bar out itself (the drag assistant inserts placeholder
    // cells and sets frames); if a drag started mid-slide, keeping the timer
    // running would re-set every frame each tick and fight it. Stop the slide as
    // soon as a drag is in progress. This covers both the source bar and a
    // drop-target bar, without settling (the drag's own layout takes over).
    if ([[PSMTabDragAssistant sharedDragAssistant] isDragging]) {
        [self cancelCollapseAnimation];
        return;
    }
    // ~0.18s total (1/60s per tick).
    _collapseAnimT += (1.0 / 60.0) / 0.18;
    if (_collapseAnimT >= 1.0) {
        [self finishCollapseAnimation];
        return;
    }
    [self layoutCollapseAnimationFrame];
}

// Vertical collapse/expand. A vertical bar's cells are a uniform-width column
// stacked by origin; only the member heights change. -adjustedCellRect: would
// clobber a partial height, so the frames are set directly here (no tracking
// rects -- a full layout at -finish restores them). Chips interpolate too: a
// collapsed chip showing rich content lines is taller than an expanded one (see
// -heightOfTabGroupChipCell:collapsed:). It's still a straight height
// interpolation with no first-member remap.
// The x and width the settled layout gives a vertical bar's rows before any
// is indented under a section heading.
- (NSRect)unindentedVerticalRow {
    const NSRect generic = [self genericCellRectWithOverflow:_showAddTabButton];
    return [_style adjustedCellRect:NSMakeRect(0, 0, NSWidth(self.frame), NSHeight(generic))
                            generic:generic];
}

- (void)startVerticalCollapseAnimation {
    if (_animationTimer) {
        [_animationTimer invalidate];
        _animationTimer = nil;
    }
    const CGFloat tabHeight = [self verticalCellHeight];  // full slot advance for a tab
    // Reference geometry from a settled, visible tab: shared x/width (all vertical
    // rows share them) plus the DRAWN height, which -adjustedCellRect: makes
    // shorter than the slot advance. That difference is the inter-cell divider gap
    // the settled layout leaves; matching it keeps static cells perfectly still
    // and makes the finish seam-free.
    // Where an unindented row goes, worked out as the settled layout does
    // rather than from a tab, which may be indented under a section heading.
    // Each row is indented as it's laid out.
    const NSRect row = [self unindentedVerticalRow];
    const CGFloat refX = NSMinX(row);
    const CGFloat refW = NSWidth(row);
    CGFloat refDrawnH = tabHeight;
    const NSRect refCell = [PSMTabBarControl firstFullSizeTabCellFrameInCells:_cells];
    if (!NSIsEmptyRect(refCell)) {
        refDrawnH = NSHeight(refCell);
    }
    _collapseVerticalGap = MAX(0.0, tabHeight - refDrawnH);
    // Interpolate SLOT advances (not drawn heights): a visible cell's slot is its
    // full advance, a collapsed member's is 0. Start is keyed on whether the cell
    // is currently visible, target on its post-change collapsed state -- so a
    // STATIC cell (visible before and after) has start == target and does not move
    // or resize while another group animates. The drawn height each frame is the
    // slot minus the divider gap.
    NSMutableArray<NSNumber *> *start = [NSMutableArray arrayWithCapacity:_cells.count];
    NSMutableArray<NSNumber *> *target = [NSMutableArray arrayWithCapacity:_cells.count];
    for (NSInteger i = 0; i < (NSInteger)_cells.count; i++) {
        PSMTabBarCell *cell = _cells[i];
        if (cell.isTabGroupChip) {
            // A collapsed chip can be taller than an expanded one (see
            // -heightOfTabGroupChipCell:collapsed:), so it grows or shrinks
            // too. Start from the slot it has now: its drawn height plus the
            // divider gap.
            const PSMTabGroupRun run = [self tabGroupRunAfterChipAtIndex:i];
            const BOOL isCollapsed = run.memberCount > 0 && run.allCollapsed;
            [start addObject:@((NSHeight(cell.frame) > 0) ? NSHeight(cell.frame) + _collapseVerticalGap : 0.0)];
            [target addObject:@(cell.isCollapsedHidden ? 0.0 : [self heightOfTabGroupChipCell:cell collapsed:isCollapsed])];
            continue;
        }
        [start addObject:@((NSHeight(cell.frame) > 0) ? tabHeight : 0.0)];
        [target addObject:@(cell.isCollapsedHidden ? 0.0 : tabHeight)];
    }
    [_collapseStartWidths release];
    _collapseStartWidths = [start copy];
    [_collapseTargetWidths release];
    _collapseTargetWidths = [target copy];
    _collapseVerticalCellX = refX;
    _collapseVerticalCellWidth = refW;
    _collapseVertical = YES;
    _collapseAnimT = 0.0;
    _collapseAnimating = YES;
    _collapseAnimBounds = self.bounds.size;
    if (_collapseAnimTimer) {
        [_collapseAnimTimer invalidate];
    }
    [self hideTabProgressBarsForCollapseAnimation];
    [self layoutCollapseAnimationFrame];
    _collapseAnimTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 60.0
                                                          target:self
                                                        selector:@selector(_animateCollapse:)
                                                          userInfo:nil
                                                         repeats:YES];
}

- (void)layoutVerticalCollapseFrame {
    const CGFloat eased = PSMCollapseEase(_collapseAnimT);
    const NSInteger n = _cells.count;
    NSMutableArray<NSNumber *> *slots = [NSMutableArray arrayWithCapacity:n];
    CGFloat total = 0;
    for (NSInteger i = 0; i < n; i++) {
        const CGFloat a = (i < (NSInteger)_collapseStartWidths.count) ? _collapseStartWidths[i].doubleValue : 0;
        const CGFloat b = (i < (NSInteger)_collapseTargetWidths.count) ? _collapseTargetWidths[i].doubleValue : 0;
        const CGFloat slot = a + (b - a) * eased;
        [slots addObject:@(slot)];
        total += slot;
    }
    // Track the interpolated content height so the scroll offset stays valid as
    // the column grows/shrinks under a scrolled vertical bar.
    _scrollContentExtent = [[self style] topMarginForTabBarControl] + total;
    [self clampScrollOffset];
    CGFloat origin = [[self style] topMarginForTabBarControl] - _scrollOffset;
    for (NSInteger i = 0; i < n; i++) {
        const CGFloat slot = slots[i].doubleValue;
        // Advance by the full slot (matching the settled layout), but draw the
        // cell one divider-gap shorter, so the settled frames are reproduced
        // exactly at the end and static cells never move.
        const CGFloat drawnH = MAX(0.0, slot - _collapseVerticalGap);
        if (drawnH <= 0 && _cells[i].isCollapsedHidden) {
            // Nothing left to show, as with members of groups that were
            // already collapsed. Match the settled layout's empty frame so it
            // doesn't look sized.
            [_cells[i] setFrame:NSMakeRect(_collapseVerticalCellX, origin, 0, 0)];
        } else {
            const CGFloat indent = MIN([self sectionIndentForCell:_cells[i]], _collapseVerticalCellWidth);
            [_cells[i] setFrame:NSMakeRect(_collapseVerticalCellX + indent,
                                           origin,
                                           _collapseVerticalCellWidth - indent,
                                           drawnH)];
        }
        origin += slot;
    }
    [self setNeedsDisplay:YES];
}

- (BOOL)collapseAnimating {
    return _collapseAnimating;
}

// Stop the collapse/expand slide immediately WITHOUT settling the layout. The
// caller is expected to lay out right after (e.g. -updateWithoutAnimation snaps
// to final frames). Safe to call when no animation is running.
- (void)cancelCollapseAnimation {
    [_collapseAnimTimer invalidate];
    _collapseAnimTimer = nil;
    _collapseAnimating = NO;
    _collapseVertical = NO;
    [_collapseStartWidths release];
    _collapseStartWidths = nil;
    [_collapseTargetWidths release];
    _collapseTargetWidths = nil;
}

- (void)finishCollapseAnimation {
    // Same teardown as -cancelCollapseAnimation (one owner of the release/reset of
    // the collapse-animation state), then settle. Reuse it so a future field added
    // to that state is torn down in one place, not two.
    [self cancelCollapseAnimation];
    // Settle to the true final layout with a fresh non-animated relayout. This
    // recomputes the settled widths -- including BOTH the fit and with-overflow
    // variants for a non-scrollable bar, so the last tab can't overlap the
    // overflow chevron when an expand pushes the bar into overflow -- and the
    // scroll geometry for a scrollable bar. With _collapseAnimating now NO,
    // -_setupCells: zeroes collapsed members again. (The horizontal slide set
    // frames via -_setupCells:, the vertical directly; either way this re-lays
    // out from the settled state.)
    [self update:NO];
    [self setNeedsDisplay:YES];
}

// Widths for a horizontal bar in scrollable mode. Pinned cells get the pinned width. For the rest, the
// scrollable tab width governs the size: when uneven tab widths are allowed (sizeCellsToFit) each cell
// gets its natural (content) width, clamped to [scrollableTabWidth, cellMaxWidth]; otherwise every cell
// gets the uniform scrollableTabWidth. This is a separate setting from the non-scrollable bar's optimum
// width, so a scrollable bar can use narrower tabs. Always _cells.count entries, so nothing overflows.
// Whether any first-class group chip cell is present. When true, a
// horizontal bar uses the natural-width (scrollable) layout rather than
// shrink-to-fit, so chip cells slot into the per-cell width array without
// threading through the fit-distribution math.
- (BOOL)hasTabGroupChipCells {
    for (PSMTabBarCell *cell in _cells) {
        if (cell.isTabGroupChip) {
            return YES;
        }
    }
    return NO;
}

- (CGFloat)effectiveTabGroupRunOutset {
    if (![self hasTabGroupChipCells]) {
        return 0;
    }
    if (![_style respondsToSelector:@selector(tabGroupRunOutset)]) {
        return 0;
    }
    return [_style tabGroupRunOutset];
}

// Measured chip sizes keyed by style class + group name. The measurement
// (Core Text sizing) runs inside layout passes that ask for each chip's size
// several times per update; the size depends only on the style and the name,
// so cache it. A rename produces a different key, so nothing to invalidate.
static NSCache<NSString *, NSNumber *> *PSMChipSizeCache(void) {
    static NSCache<NSString *, NSNumber *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 512;
    });
    return cache;
}

// One scanner for the contiguous run of same-group members after the chip at
// `chipIndex` -- collapse detection, chip-width sizing, chip enumeration, and the
// collapse animator all call this so the "skip placeholders, break on a chip or a
// different group id" traversal stays in lockstep. `firstMember` is -1 when there
// are none.
typedef struct {
    NSInteger firstMember;
    NSInteger memberCount;
    BOOL allCollapsed;   // every member is collapsed-hidden
    BOOL anyCollapsed;   // at least one member is collapsed-hidden
    BOOL anySized;       // at least one member has a nonzero-size frame (mid-slide)
} PSMTabGroupRun;

- (PSMTabGroupRun)tabGroupRunAfterChipAtIndex:(NSInteger)chipIndex {
    PSMTabGroupRun run = { -1, 0, YES, NO, NO };
    if (chipIndex < 0 || chipIndex >= (NSInteger)_cells.count) {
        return run;
    }
    PSMTabBarCell *chip = _cells[chipIndex];
    NSString *gid = chip.tabGroupIdentifier;
    if (![chip isTabGroupChip] || gid.length == 0) {
        return run;
    }
    for (NSInteger j = chipIndex + 1; j < (NSInteger)_cells.count; j++) {
        PSMTabBarCell *c = _cells[j];
        if (c.isPlaceholder) {
            continue;
        }
        if (![c continuesRunOfTabGroup:gid]) {
            break;
        }
        if (c.isTabGroupChip) {
            // A sub-group's chip inside this run: not a member itself, but its
            // tabs that follow are.
            continue;
        }
        if (run.firstMember < 0) {
            run.firstMember = j;
        }
        run.memberCount++;
        if ([c isCollapsedByTabGroup:gid]) {
            run.anyCollapsed = YES;
        } else {
            run.allCollapsed = NO;
        }
        if (NSWidth(c.frame) > 0 && NSHeight(c.frame) > 0) {
            run.anySized = YES;
        }
    }
    return run;
}

// YES if `chip` heads a fully collapsed run (all its members are hidden), and
// fills in the member count. Mirrors -enumerateCollapsedTabGroupChipsWithBlock:
// for the layout paths that need to size a chip before drawing.
// Width of a horizontal group-chip cell at `index` (its name, via the data
// source). A collapsed chip is wider: it also shows a member-count badge and a
// chevron. Index-based so the layout loops, which already have the index in hand,
// don't pay an -indexOfObject: rescan (which made each width pass O(cells^2)).
- (CGFloat)widthOfTabGroupChipCellAtIndex:(NSInteger)index {
    PSMTabBarCell *cell = _cells[index];
    const PSMTabGroupRun run = [self tabGroupRunAfterChipAtIndex:index];
    return [self widthOfTabGroupChipCellForIdentifier:cell.tabGroupIdentifier
                                            collapsed:(run.memberCount > 0 && run.allCollapsed)
                                          memberCount:run.memberCount
                                               nested:(cell.tabGroupParentIdentifier.length > 0)];
}

// Chip width from explicit group state, so a SYNTHESIZED chip (a drag chip that
// is not in _cells, and so cannot be found by index) can still be sized at its
// COLLAPSED width -- the collapsed chip reserves member-count badge + chevron room
// and is wider than the name-only expanded chip, so sizing it name-only makes the
// dragged group jump wider on drop.
- (CGFloat)widthOfTabGroupChipCellForIdentifier:(NSString *)identifier
                                      collapsed:(BOOL)collapsed
                                    memberCount:(NSInteger)memberCount
                                         nested:(BOOL)nested {
    id<PSMTabGroup> group = [self.tabGroupDataSource tabGroupWithIdentifier:identifier];
    NSString *name = group ? group.name : @"";
    if (collapsed && memberCount > 0) {
        const CGFloat width = [self collapsedChipCellWidthForGroupName:name memberCount:memberCount nested:nested];
        if (![self collapsedTabGroupChipsShowRichContent]) {
            return width;
        }
        // The chip also shows its members' rich content lines, so it's sized
        // like a tab. When tabs share one width, the layout gives the chip that
        // width too (see -tabGroupChipSharesTabWidthAtIndex:), with this as its
        // minimum. Otherwise it fits its lines.
        if (!self.sizeCellsToFit) {
            return width;
        }
        NSArray<PSMTabRichLine *> *lines = [self richLinesForTabGroupIdentifier:identifier];
        if (lines.count == 0 || ![self.style respondsToSelector:@selector(tabGroupCollapsedChipWidthForRichLines:)]) {
            return width;
        }
        const CGFloat linesWidth = [self.style tabGroupCollapsedChipWidthForRichLines:lines];
        return MAX(width, MIN(linesWidth, self.cellMaxWidth));
    }
    return [self chipCellWidthForGroupName:name];
}

// Whether the chip at `index` takes the same width as a tab on a horizontal
// bar: a collapsed chip showing rich content lines stands in for its tabs, so
// when tabs share one width it gets that width too (at least its own), rather
// than having a width reserved for it.
- (BOOL)tabGroupChipSharesTabWidthAtIndex:(NSInteger)index {
    if (self.sizeCellsToFit || ![_cells[index] isTabGroupChip] || ![self collapsedTabGroupChipsShowRichContent]) {
        return NO;
    }
    const PSMTabGroupRun run = [self tabGroupRunAfterChipAtIndex:index];
    return run.memberCount > 0 && run.allCollapsed;
}

- (CGFloat)settledWidthOfCollapsedTabGroupChipWithWidth:(CGFloat)width
                                                  cells:(NSArray<PSMTabBarCell *> *)cells {
    if (self.sizeCellsToFit || ![self collapsedTabGroupChipsShowRichContent]) {
        return width;
    }
    // Tabs share one width, so any laid-out tab has it.
    for (PSMTabBarCell *cell in cells) {
        if (!cell.isTabGroupChip && !cell.isPlaceholder && !cell.isPinned && !cell.isCollapsedHidden &&
            !cell.isInOverflowMenu && NSWidth(cell.frame) > 0) {
            return MAX(width, NSWidth(cell.frame));
        }
    }
    // None to copy, as in a bar of collapsed groups: use the committed layout's.
    if (_lastSharedTabWidth > 0) {
        return MAX(width, _lastSharedTabWidth);
    }
    if ([self tabBarIsScrollable]) {
        return MAX(width, _scrollableTabWidth);
    }
    return width;
}

- (CGFloat)widthOfTabGroupChipCell:(PSMTabBarCell *)cell {
    const NSInteger idx = [_cells indexOfObject:cell];
    if (idx == NSNotFound) {
        id<PSMTabGroup> group = [self.tabGroupDataSource tabGroupWithIdentifier:cell.tabGroupIdentifier];
        return [self chipCellWidthForGroupName:(group ? group.name : @"")];
    }
    return [self widthOfTabGroupChipCellAtIndex:idx];
}

// Width of a collapsed group-chip cell, in this bar's style.
- (CGFloat)collapsedChipCellWidthForGroupName:(NSString *)name
                                  memberCount:(NSInteger)count
                                       nested:(BOOL)nested {
    name = name ?: @"";
    NSString *key = [NSString stringWithFormat:@"WC:%@:%ld:%d:%@",
                     [(NSObject *)self.style class], (long)count, (int)nested, name];
    NSNumber *cached = [PSMChipSizeCache() objectForKey:key];
    if (cached) {
        return cached.doubleValue;
    }
    CGFloat width;
    if ([self.style respondsToSelector:@selector(tabGroupCollapsedChipCellWidthForName:memberCount:nested:)]) {
        width = [self.style tabGroupCollapsedChipCellWidthForName:name memberCount:count nested:nested];
    } else {
        // Fallback: the name-only width (the count/chevron may crowd, but the
        // basic styles don't draw a collapsed chip anyway).
        width = [self chipCellWidthForGroupName:name];
    }
    [PSMChipSizeCache() setObject:@(width) forKey:key];
    return width;
}

// Width of a chip cell for a group with the given name, in this bar's style.
// Split from -widthOfTabGroupChipCell: so a drag can size an INCOMING group's
// chip (whose definition rides tabs in another window and is unknown to this
// bar's data source).
- (CGFloat)chipCellWidthForGroupName:(NSString *)name {
    name = name ?: @"";
    NSString *key = [NSString stringWithFormat:@"W:%@:%@", [(NSObject *)self.style class], name];
    NSNumber *cached = [PSMChipSizeCache() objectForKey:key];
    if (cached) {
        return cached.doubleValue;
    }
    // A style that draws its own run decoration (e.g. Tahoe) reserves extra
    // width for the name capsule plus the colored area between it and the first
    // tab; others use the basic chip width.
    CGFloat width;
    if ([self.style respondsToSelector:@selector(tabGroupChipCellWidthForName:)]) {
        width = [self.style tabGroupChipCellWidthForName:name];
    } else {
        width = [PSMTabGroupChipView preferredWidthForName:name];
    }
    [PSMChipSizeCache() setObject:@(width) forKey:key];
    return width;
}

// The width `tabCount` incoming tabs (plus a group chip of `chipWidth`, 0 for
// a single tab) would occupy once dropped into this horizontal bar. Used to
// size the drop-slot preview: a unit dragged from a wide window must open a
// slot at THIS bar's on-drop size, not the size it had at home.
- (CGFloat)expectedDropExtentForIncomingTabCount:(NSInteger)tabCount
                                       chipWidth:(CGFloat)chipWidth {
    if (tabCount <= 0 || _orientation != PSMTabBarHorizontalOrientation) {
        return 0;
    }
    CGFloat perTab;
    if ([self tabBarIsScrollable]) {
        // Scrollable bars give every tab the uniform scrollable width (the
        // fit-to-content variant still clamps to at least this).
        perTab = _scrollableTabWidth;
    } else {
        NSInteger existing = 0;
        for (PSMTabBarCell *cell in _cells) {
            // A collapsed-hidden member contributes 0 width and 0 intercell
            // spacing to the real layout (like every other width builder), so it
            // must not count here or the reserved spacing and per-tab denominator
            // inflate and the drop slot comes out narrower than the settled size.
            if (![cell isTabGroupChip] && ![cell isPlaceholder] && ![cell isCollapsedHidden]) {
                existing++;
            }
        }
        const CGFloat spacing = _style.intercellSpacing;
        const CGFloat available = MAX(0, [self availableCellWidthWithOverflow:NO] - chipWidth -
                                      spacing * (CGFloat)(existing + tabCount));
        perTab = available / (CGFloat)MAX((NSInteger)1, existing + tabCount);
        if (!self.stretchCellsToFit) {
            perTab = MIN(perTab, _cellOptimumWidth);
        }
        perTab = MAX(_cellMinWidth, perTab);
    }
    return chipWidth + perTab * (CGFloat)tabCount;
}

// Removes cells from the end of a vertical bar's origins until a full row is
// free below them for the overflow button. Collapsed members have no height,
// so removing one frees nothing; a group header can be shorter than a row.
// `end` is where the last cell ends.
+ (void)reclaimRowForOverflowButtonInOrigins:(NSMutableArray<NSNumber *> *)origins
                                         end:(CGFloat)end
                                   available:(CGFloat)available
                                   rowHeight:(CGFloat)rowHeight {
    while (origins.count > 0 && available - end < rowHeight) {
        end = origins.lastObject.doubleValue;
        [origins removeLastObject];
    }
}

// Height reserved for a group chip cell on a vertical bar (style-aware, like
// -widthOfTabGroupChipCell: for horizontal).
- (CGFloat)heightOfTabGroupChipCell:(PSMTabBarCell *)cell {
    const NSInteger idx = [_cells indexOfObject:cell];
    if (idx == NSNotFound) {
        return [self heightOfTabGroupChipCell:cell collapsed:NO];
    }
    return [self heightOfTabGroupChipCellAtIndex:idx];
}

// Index-based so layout loops, which have the index in hand, don't rescan.
- (CGFloat)heightOfTabGroupChipCellAtIndex:(NSInteger)index {
    const PSMTabGroupRun run = [self tabGroupRunAfterChipAtIndex:index];
    return [self heightOfTabGroupChipCell:_cells[index]
                                collapsed:(run.memberCount > 0 && run.allCollapsed)];
}

// Whether collapsed groups' chips show their members' rich content lines.
- (BOOL)collapsedTabGroupChipsShowRichContent {
    id<PSMTabGroupDataSource> dataSource = self.tabGroupDataSource;
    if (![dataSource respondsToSelector:@selector(tabGroupsShowRichContent)] ||
        ![dataSource tabGroupsShowRichContent]) {
        return NO;
    }
    // A style can draw a collapsed chip without them, at its usual size.
    return (![self.style respondsToSelector:@selector(showsRichContentOnCollapsedTabGroupChips)] ||
            [self.style showsRichContentOnCollapsedTabGroupChips]);
}

- (CGFloat)heightOfTabGroupChipCell:(PSMTabBarCell *)cell collapsed:(BOOL)collapsed {
    if ([self sectionHeadingGroupForChip:cell]) {
        return self.sectionHeadingHeight;
    }
    // A collapsed chip showing its members' rich content lines below its name
    // takes a whole row, like the tabs it stands for.
    if (collapsed && [self collapsedTabGroupChipsShowRichContent]) {
        // Taller, if the style's name band and the lines need more room than
        // a tab's height (which counts the title and subtitle lines the chip
        // doesn't show) leaves.
        // The lines' text doesn't affect the height, so size with lines that
        // describe the layout rather than combining the members' content.
        const CGFloat row = [self verticalCellHeight];
        id<PSMTabGroupDataSource> dataSource = self.tabGroupDataSource;
        NSArray<PSMTabRichLine *> *lines =
            [dataSource respondsToSelector:@selector(tabGroupRichLinesForSizing)] ? [dataSource tabGroupRichLinesForSizing] : nil;
        if (lines.count == 0 ||
            ![self.style respondsToSelector:@selector(tabGroupCollapsedChipHeightForRichLines:headerHeight:)]) {
            return row;
        }
        const CGFloat header = [self heightOfTabGroupChipCell:cell collapsed:NO];
        return MAX(row, ceil([self.style tabGroupCollapsedChipHeightForRichLines:lines headerHeight:header]));
    }
    // A style that draws its own run decoration renders the chip as a one-row
    // header band, so on a vertical bar it should be exactly as tall as a normal
    // tab row. Using the style's name-based height (sized for the horizontal
    // name capsule) would make the header dwarf the tabs. Rows made taller for
    // rich tab content are an exception: the header holds only the name, so it
    // stays the style's normal row height rather than leaving a band of group
    // color under the name.
    if ([self.style respondsToSelector:@selector(usesExternalTabGroupDecoration)] &&
        [self.style usesExternalTabGroupDecoration]) {
        const CGFloat rowHeight = [self verticalCellHeight];
        const CGFloat normalHeight = ([self.style respondsToSelector:@selector(verticalTabGroupHeaderHeight)]
                                      ? self.style.verticalTabGroupHeaderHeight
                                      : self.style.tabBarHeight);
        // A style with no opinion reports 0.
        return normalHeight > 0 ? MIN(rowHeight, normalHeight) : rowHeight;
    }
    id<PSMTabGroup> group = [self.tabGroupDataSource tabGroupWithIdentifier:cell.tabGroupIdentifier];
    NSString *name = group ? group.name : @"";
    NSString *key = [NSString stringWithFormat:@"H:%@:%@", [(NSObject *)self.style class], name];
    NSNumber *cached = [PSMChipSizeCache() objectForKey:key];
    if (cached) {
        return cached.doubleValue;
    }
    CGFloat height;
    if ([self.style respondsToSelector:@selector(tabGroupChipCellHeightForName:)]) {
        height = [self.style tabGroupChipCellHeightForName:name];
    } else {
        height = [PSMTabGroupChipView verticalChipHeight];
    }
    [PSMChipSizeCache() setObject:@(height) forKey:key];
    return height;
}

- (NSArray<NSNumber *> *)naturalHorizontalCellWidths {
    const BOOL uniform = !self.sizeCellsToFit;
    const CGFloat scrollableWidth = _scrollableTabWidth;
    NSMutableArray<NSNumber *> *widths = [NSMutableArray arrayWithCapacity:_cells.count];
    for (NSInteger cellIdx = 0; cellIdx < (NSInteger)_cells.count; cellIdx++) {
        PSMTabBarCell *cell = _cells[cellIdx];
        CGFloat width;
        if (cell.isCollapsedHidden) {
            width = 0;  // hidden by a collapsed group; keeps index alignment
        } else if (cell.isTabGroupChip) {
            width = [self widthOfTabGroupChipCellAtIndex:cellIdx];
            if ([self tabGroupChipSharesTabWidthAtIndex:cellIdx]) {
                width = MAX(width, scrollableWidth);
            }
        } else if (cell.isPinned) {
            width = _pinnedTabWidth;
        } else if (uniform) {
            width = scrollableWidth;
        } else {
            width = MAX(scrollableWidth, MIN((CGFloat)_cellMaxWidth, [cell desiredWidthOfCell]));
        }
        [widths addObject:@(width)];
    }
    return widths;
}

// Tab widths may vary. Calculate the widths and see if this will work. Only allow sizes to
// vary if all tabs fit in the allotted space.

- (NSUInteger)numberOfPinnedCells {
    NSUInteger count = 0;
    for (PSMTabBarCell *cell in _cells) {
        if (cell.isPinned) {
            count++;
        }
    }
    return count;
}

// The number of cells that occupy space in the bar: everything EXCEPT
// collapsed-hidden members, which get zero width and no intercell spacing. The
// single owner of the spacing-budget count (N such cells have N-1 gaps); every
// horizontal width builder must use this rather than the raw cell count, or a
// phantom gap per collapsed member inflates the total and can flip a bar that
// really fits into scroll mode / inflate _scrollContentExtent.
- (NSInteger)numberOfCellsContributingIntercellSpacing {
    NSInteger count = 0;
    for (PSMTabBarCell *cell in _cells) {
        if (!cell.isCollapsedHidden) {
            count++;
        }
    }
    return count;
}

- (CGFloat)totalPinnedSpaceForPinnedCount:(NSUInteger)pinnedCount unpinnedCount:(NSUInteger)unpinnedCount {
    if (pinnedCount == 0) {
        return 0;
    }
    const CGFloat spacing = _style.intercellSpacing;
    // Width of pinned tabs themselves
    const CGFloat pinnedWidth = pinnedCount * _pinnedTabWidth;
    // Spacing between pinned tabs
    CGFloat pinnedSpacing = (pinnedCount - 1) * spacing;
    // Spacing between pinned and unpinned groups
    if (unpinnedCount > 0) {
        pinnedSpacing += spacing;
    }
    return pinnedWidth + pinnedSpacing;
}

- (NSArray<NSNumber *> *)variableCellWidthsWithOverflow:(BOOL)withOverflow {
    const CGFloat availableWidth = [self availableCellWidthWithOverflow:withOverflow];
    CGFloat totalDesiredWidth = 0.0;
    NSMutableArray *desiredWidths = [NSMutableArray array];
    for (NSInteger cellIdx = 0; cellIdx < (NSInteger)_cells.count; cellIdx++) {
        PSMTabBarCell *cell = _cells[cellIdx];
        CGFloat width;
        if (cell.isCollapsedHidden) {
            width = 0;  // hidden by a collapsed group; keeps index alignment
        } else if (cell.isTabGroupChip) {
            width = [self widthOfTabGroupChipCellAtIndex:cellIdx];
        } else if (cell.isPinned) {
            width = _pinnedTabWidth;
        } else {
            width = MAX(_cellMinWidth, MIN([cell desiredWidthOfCell], _cellMaxWidth));
        }
        [desiredWidths addObject:@(width)];
        totalDesiredWidth += width;
        if (totalDesiredWidth > availableWidth) {
            // Stop this expensive calculation as soon as it fails.
            break;
        }
    }

    // If all cells get their "desired" width, do they fit?
    if (totalDesiredWidth <= availableWidth) {
        return desiredWidths;
    } else {
        return nil;
    }
}

- (BOOL)shouldUseOptimalWidthWithOverflow:(BOOL)withOverflow {
    const CGFloat availableWidth = [self availableCellWidthWithOverflow:withOverflow];
    const NSUInteger pinnedCount = [self numberOfPinnedCells];
    const NSUInteger unpinnedCount = _cells.count - pinnedCount;
    const CGFloat pinnedSpace = [self totalPinnedSpaceForPinnedCount:pinnedCount unpinnedCount:unpinnedCount];
    const CGFloat unpinnedAvailable = availableWidth - pinnedSpace;
    BOOL canFitAllCellsOptimally = (self.cellOptimumWidth * unpinnedCount <= unpinnedAvailable);
    return !self.stretchCellsToFit && canFitAllCellsOptimally;
}

// Fit/stretch layout when group chip cells are present. Chip (and pinned)
// cells keep their fixed width; the remaining space is shared among the
// tab cells, which stretch to fill when stretchCellsToFit is on. Kept
// separate from the pinned-centric path below so the (well-tested)
// no-chips case is untouched. Returns a contiguous prefix; anything that
// doesn't fit goes to the overflow menu.
- (NSArray<NSNumber *> *)cellWidthsForHorizontalArrangementWithChipsWithOverflow:(BOOL)withOverflow {
    // Honor fit-to-content exactly like the no-chips path below: when every
    // cell (chips at their fixed width) fits at its desired width, use those.
    // Creating a group must not silently switch the bar to uniform widths.
    if (self.sizeCellsToFit) {
        NSArray<NSNumber *> *widths = [self variableCellWidthsWithOverflow:withOverflow];
        if (widths) {
            return widths;
        }
    }
    const CGFloat available = [self availableCellWidthWithOverflow:withOverflow];
    const CGFloat spacing = _style.intercellSpacing;
    // Collapsed members are hidden: they get no width and no intercell spacing,
    // so count only non-collapsed cells for the spacing budget.
    const NSInteger visibleCellCount = [self numberOfCellsContributingIntercellSpacing];
    const CGFloat totalSpacing = spacing * MAX(0, (CGFloat)(visibleCellCount - 1));

    CGFloat reserved = 0;  // fixed width for chip + pinned cells
    NSInteger tabCount = 0;
    // Chips that share the tabs' width (see -tabGroupChipSharesTabWidthAtIndex:),
    // with their own minimum widths.
    NSMutableDictionary<NSNumber *, NSNumber *> *sharingChipWidths = [NSMutableDictionary dictionary];
    for (NSInteger cellIdx = 0; cellIdx < (NSInteger)_cells.count; cellIdx++) {
        PSMTabBarCell *cell = _cells[cellIdx];
        if (cell.isCollapsedHidden) {
            continue;  // hidden by a collapsed group: no reserved width, not a tab
        }
        if (cell.isTabGroupChip) {
            const CGFloat chipWidth = [self widthOfTabGroupChipCellAtIndex:cellIdx];
            if ([self tabGroupChipSharesTabWidthAtIndex:cellIdx]) {
                sharingChipWidths[@(cellIdx)] = @(chipWidth);
                tabCount++;
            } else {
                reserved += chipWidth;
            }
        } else if (cell.isPinned) {
            reserved += _pinnedTabWidth;
        } else {
            tabCount++;
        }
    }

    CGFloat perTab = 0;
    // A sharing chip never goes below its own width. When the tabs' share is
    // less, it reserves its own width instead, and the tabs split what's left.
    // Each pass moves at least one chip, so this ends.
    while (tabCount > 0) {
        perTab = MAX(0, available - reserved - totalSpacing) / (CGFloat)tabCount;
        if (!self.stretchCellsToFit) {
            // Match the no-chips path: when not stretching, cells grow to their
            // optimum but no further. When stretching, they fill the bar with no
            // upper cap (the non-chip path's computeCellFramesInContainerOfWidth
            // has no cellMaxWidth cap either).
            perTab = MIN(perTab, self.cellOptimumWidth);
        }
        perTab = MAX(self.cellMinWidth, perTab);
        NSMutableArray<NSNumber *> *wider = [NSMutableArray array];
        for (NSNumber *key in sharingChipWidths) {
            if (sharingChipWidths[key].doubleValue > perTab) {
                [wider addObject:key];
            }
        }
        if (wider.count == 0) {
            break;
        }
        for (NSNumber *key in wider) {
            reserved += sharingChipWidths[key].doubleValue;
            [sharingChipWidths removeObjectForKey:key];
            tabCount--;
        }
    }

    NSMutableArray<NSNumber *> *result = [NSMutableArray array];
    CGFloat used = 0;
    // Whether a non-collapsed cell has been emitted yet. Used (instead of
    // result.count) to decide the leading intercell gap so a collapsed cell at
    // the front reserves no phantom leading spacing.
    BOOL emittedVisible = NO;
    // perTab is chosen so the tab cells fill `available` exactly, so the running
    // sum lands right at `available` for the last cell. Allow a sub-point
    // tolerance so floating-point rounding across the per-tab divisions doesn't
    // spuriously push the last tab into the overflow menu, which would leave a
    // full tab-width of empty space on the right.
    const CGFloat fitTolerance = 0.5;
    for (NSInteger cellIdx = 0; cellIdx < (NSInteger)_cells.count; cellIdx++) {
        PSMTabBarCell *cell = _cells[cellIdx];
        if (cell.isCollapsedHidden) {
            // Keep the index-aligned prefix contract: emit a zero-width entry
            // with no spacing and never break here, so a collapsed member in the
            // middle of the bar doesn't misalign later cells' frames.
            [result addObject:@(0)];
            continue;
        }
        CGFloat width;
        if (cell.isTabGroupChip) {
            width = [self widthOfTabGroupChipCellAtIndex:cellIdx];
            if ([self tabGroupChipSharesTabWidthAtIndex:cellIdx]) {
                width = MAX(width, perTab);
            }
        } else if (cell.isPinned) {
            width = _pinnedTabWidth;
        } else {
            width = perTab;
        }
        const CGFloat need = width + (emittedVisible ? spacing : 0);
        if (emittedVisible && used + need > available + fitTolerance) {
            break;  // out of room; the rest overflow
        }
        [result addObject:@(width)];
        used += need;
        emittedVisible = YES;
    }
    return result;
}

// The single owner of the overflow-variant choice: YES if a settled layout with
// these no-overflow widths must fall back to the with-overflow variant (some
// cells did not fit, so the array is shorter than _cells, or the add-tab button
// needs reserved room). Shared by -finishUpdateWithRegularWidths: (which settles)
// and -settledHorizontalCellWidths (which targets the collapse animation at that
// same settled layout) so the rule is written once; if the two derived it
// independently, a future change to one would make the slide land on a different
// variant than the settle, popping tail tabs into/out of the overflow menu.
- (BOOL)shouldUseOverflowVariantForRegularWidths:(NSArray *)regularWidths {
    return _showAddTabButton || regularWidths.count < _cells.count;
}

// The horizontal cell widths the next settled layout will adopt: the same choice
// finishUpdateWithRegularWidths: makes between the no-overflow and with-overflow
// variants. Used to target the collapse animation at the correct post-toggle
// arrangement instead of the stale _lainOutWithOverflow flag.
- (NSArray<NSNumber *> *)settledHorizontalCellWidths {
    NSArray<NSNumber *> *regularWidths = [self cellWidthsForHorizontalArrangementWithOverflow:NO];
    if ([self shouldUseOverflowVariantForRegularWidths:regularWidths]) {
        return [self cellWidthsForHorizontalArrangementWithOverflow:YES];
    }
    return regularWidths;
}

// Width the cell area needs for every cell to be laid out at its minimum with
// none dropped. Mirrors the three branches of the width builder below -- chips,
// pinned, plain -- so the two must be edited together or the reservation this
// feeds will disagree with the layout it is meant to predict.
//
// Uneven (sizeCellsToFit) and optimum sizing deliberately have no branch here.
// -variableCellWidthsWithOverflow: returns nil unless every cell fits at its
// desired width, and desired is already at least cellMinWidth;
// -shouldUseOptimalWidthWithOverflow: is only true when optimum already fits.
// Neither can overflow a bar that this expression says fits, so the overflow
// threshold is a cellMinWidth question in every branch.
- (CGFloat)minimumCellAreaWidth {
    const CGFloat spacing = _style.intercellSpacing;
    const CGFloat minWidth = self.cellMinWidth;

    if ([self hasTabGroupChipCells]) {
        // Collapsed members are hidden: no width and no intercell spacing, which
        // is exactly why a raw tab count overstates what the tabs need.
        const NSInteger visibleCellCount = [self numberOfCellsContributingIntercellSpacing];
        CGFloat reserved = 0;
        NSInteger tabCount = 0;
        for (NSInteger i = 0; i < (NSInteger)_cells.count; i++) {
            PSMTabBarCell *cell = _cells[i];
            if (cell.isCollapsedHidden) {
                continue;
            }
            if (cell.isTabGroupChip) {
                const CGFloat chipWidth = [self widthOfTabGroupChipCellAtIndex:i];
                reserved += [self tabGroupChipSharesTabWidthAtIndex:i] ? MAX(chipWidth, minWidth) : chipWidth;
            } else if (cell.isPinned) {
                reserved += _pinnedTabWidth;
            } else {
                tabCount++;
            }
        }
        return reserved + (CGFloat)tabCount * minWidth + spacing * MAX(0.0, (CGFloat)visibleCellCount - 1.0);
    }

    // Floor at one cell: _cells is briefly empty during teardown, and a zero
    // minimum would hand a caller the entire bar for a frame.
    const NSUInteger cellCount = MAX((NSUInteger)1, _cells.count);
    const NSUInteger pinnedCount = [self numberOfPinnedCells];
    if (pinnedCount > 0) {
        const NSUInteger unpinnedCount = cellCount - pinnedCount;
        return ([self totalPinnedSpaceForPinnedCount:pinnedCount unpinnedCount:unpinnedCount] +
                (CGFloat)unpinnedCount * minWidth +
                spacing * MAX(0.0, (CGFloat)unpinnedCount - 1.0));
    }
    return (CGFloat)cellCount * minWidth + spacing * MAX(0.0, (CGFloat)cellCount - 1.0);
}

- (CGFloat)maximumLeftInsetFittingAllCellsMinimallyForWidth:(CGFloat)width {
    return [self maximumLeftInsetLeavingCellArea:[self minimumCellAreaWidth] forWidth:width];
}

// The largest insets.left that leaves `cellArea` for the cells.
- (CGFloat)maximumLeftInsetLeavingCellArea:(CGFloat)cellArea forWidth:(CGFloat)width {
    const CGFloat leftMargin = [_style leftMarginForTabBarControl];
    if ([_style respondsToSelector:@selector(leftMarginFollowsInsets)] && ![_style leftMarginFollowsInsets]) {
        // The inset doesn't move the tabs (Tahoe on macOS 27 lines them up with
        // its track instead), so the only room that never overlaps them is the
        // margin before the first one.
        return leftMargin;
    }
    // -availableCellWidthWithOverflow: is frame width less both margins, so the
    // largest inset that still fits is whatever remains once the margins and the
    // cells' area are taken out. Asking for the no-overflow right margin is the
    // point: this answers whether the bar fits *without* degrading.
    //
    // The left margin is not simply insets.left: Yosemite returns it unchanged
    // but Tahoe before macOS 27 returns it plus 2. Subtracting self.insets.left
    // leaves only that per-style constant, which is what a caller about to
    // choose a new inset needs. Do not simplify either half away -- alone, one
    // reads a stale inset and the other silently drops the style's own padding.
    const CGFloat stylePadding = leftMargin - self.insets.left;
    const CGFloat rightMargin = [_style rightMarginForTabBarControlWithOverflow:NO
                                                                   addTabButton:self.showAddTabButton];
    return width - stylePadding - rightMargin - cellArea;
}

// What the bar must keep of its cell area to stay usable. A scrollable bar does
// not shrink its cells to fit -- every tab keeps -scrollableTabWidth and the
// ones that do not fit are scrolled to -- so insisting on room for all of them
// reserves space that no tab would ever be laid out in. One tab's worth is what
// it actually needs; the rest are a scroll away either way.
//
// Never more than the non-scrollable answer, so a caller can only gain room by
// the bar being scrollable, never lose it.
- (CGFloat)minimumUsableCellAreaWidth {
    const CGFloat fittingAll = [self minimumCellAreaWidth];
    if (![self tabBarIsScrollable] || _orientation != PSMTabBarHorizontalOrientation) {
        return fittingAll;
    }
    return MIN(fittingAll, (CGFloat)_scrollableTabWidth);
}

- (CGFloat)maximumLeftInsetLeavingTabsUsableForWidth:(CGFloat)width {
    return [self maximumLeftInsetLeavingCellArea:[self minimumUsableCellAreaWidth] forWidth:width];
}

- (NSArray<NSNumber *> *)cellWidthsForHorizontalArrangementWithOverflow:(BOOL)withOverflow {
    if ([self hasTabGroupChipCells]) {
        return [self cellWidthsForHorizontalArrangementWithChipsWithOverflow:withOverflow];
    }
    const NSUInteger cellCount = _cells.count;
    const CGFloat availableWidth = [self availableCellWidthWithOverflow:withOverflow];
    const CGFloat intercellSpacing = _style.intercellSpacing;
    const NSUInteger pinnedCount = [self numberOfPinnedCells];
    const NSUInteger unpinnedCount = cellCount - pinnedCount;

    if (self.sizeCellsToFit) {
        NSArray<NSNumber *> *widths = [self variableCellWidthsWithOverflow:withOverflow];
        if (widths) {
            return widths;
        }
    }

    if (pinnedCount == 0) {
        // No pinned cells
        NSMutableArray<NSNumber *> *newWidths = [NSMutableArray array];
        if ([self shouldUseOptimalWidthWithOverflow:withOverflow]) {
            for (int i = 0; i < cellCount; i++) {
                [newWidths addObject:@(_cellOptimumWidth)];
            }
        } else {
            const BOOL canFitAllCellsMinimally = (self.cellMinWidth * cellCount + intercellSpacing * MAX(0, (cellCount - 1)) <= availableWidth);
            NSInteger numberOfVisibleCells;
            if (canFitAllCellsMinimally) {
                numberOfVisibleCells = cellCount;
            } else {
                numberOfVisibleCells = availableWidth / _cellMinWidth;
                while (numberOfVisibleCells >= 0 && numberOfVisibleCells * _cellMinWidth + intercellSpacing > availableWidth) {
                    numberOfVisibleCells -= 1;
                }
            }
            [self computeCellFramesInContainerOfWidth:availableWidth
                                 numberOfVisibleCells:numberOfVisibleCells
                                     intercellSpacing:intercellSpacing
                                                scale:2.0
                                               frames:newWidths];
        }
        return newWidths;
    }

    // There are pinned cells. Give them fixed width and distribute remaining space to unpinned.
    const CGFloat pinnedSpaceWithSpacing = [self totalPinnedSpaceForPinnedCount:pinnedCount unpinnedCount:unpinnedCount];
    const CGFloat unpinnedContainerWidth = MAX(0, availableWidth - pinnedSpaceWithSpacing);

    NSMutableArray<NSNumber *> *unpinnedWidths = [NSMutableArray array];
    NSInteger numberOfVisibleUnpinned = 0;

    if (unpinnedCount > 0 && unpinnedContainerWidth > 0) {
        if ([self shouldUseOptimalWidthWithOverflow:withOverflow]) {
            numberOfVisibleUnpinned = unpinnedCount;
            for (NSUInteger i = 0; i < unpinnedCount; i++) {
                [unpinnedWidths addObject:@(_cellOptimumWidth)];
            }
        } else {
            const BOOL canFitAllUnpinned = (self.cellMinWidth * unpinnedCount +
                intercellSpacing * MAX(0, (NSInteger)(unpinnedCount - 1)) <= unpinnedContainerWidth);
            if (canFitAllUnpinned) {
                numberOfVisibleUnpinned = unpinnedCount;
            } else {
                numberOfVisibleUnpinned = unpinnedContainerWidth / _cellMinWidth;
                while (numberOfVisibleUnpinned >= 0 &&
                       numberOfVisibleUnpinned * _cellMinWidth + intercellSpacing > unpinnedContainerWidth) {
                    numberOfVisibleUnpinned -= 1;
                }
                numberOfVisibleUnpinned = MAX(0, numberOfVisibleUnpinned);
            }
            if (numberOfVisibleUnpinned > 0) {
                [self computeCellFramesInContainerOfWidth:unpinnedContainerWidth
                                     numberOfVisibleCells:numberOfVisibleUnpinned
                                         intercellSpacing:intercellSpacing
                                                    scale:2.0
                                                   frames:unpinnedWidths];
            }
        }
    }

    // Build the result array.  _setupCells: maps result[i] to _cells[i], so the
    // array must be a contiguous prefix of _cells.  Once any cell doesn't fit we
    // must stop; everything after that goes to the overflow menu.
    NSMutableArray<NSNumber *> *result = [NSMutableArray array];
    NSUInteger unpinnedIndex = 0;
    CGFloat usedWidth = 0;
    for (PSMTabBarCell *cell in _cells) {
        if (cell.isPinned) {
            CGFloat needed = _pinnedTabWidth + (result.count > 0 ? intercellSpacing : 0);
            if (usedWidth + needed > availableWidth) {
                break;  // No room for this pinned tab; stop here.
            }
            [result addObject:@((CGFloat)_pinnedTabWidth)];
            usedWidth += needed;
        } else {
            if (unpinnedIndex >= (NSUInteger)numberOfVisibleUnpinned || unpinnedIndex >= unpinnedWidths.count) {
                break;  // No room for more unpinned tabs.
            }
            [result addObject:unpinnedWidths[unpinnedIndex]];
            unpinnedIndex++;
        }
    }
    return result;
}

- (void)computeCellFramesInContainerOfWidth:(CGFloat)containerWidth
                       numberOfVisibleCells:(NSInteger)n
                           intercellSpacing:(CGFloat)intercellSpacing
                                      scale:(CGFloat)scale
                                     frames:(NSMutableArray<NSNumber *> *)outWidths {
    if (n <= 0) {
        return;
    }

    // Work in whole device pixels.
    const NSInteger totalPx = llround(containerWidth * scale);
    const NSInteger gapPx = llround(intercellSpacing * scale);

    const NSInteger totalGapsPx = (n - 1) * gapPx;
    const NSInteger contentPx = MAX(0, totalPx - totalGapsPx);

    // Base width for each button and leftover pixels to distribute.
    NSInteger basePx = contentPx / n;
    NSInteger remPx = contentPx % n;

    for (NSInteger i = 0; i < n; i++) {
        NSInteger wPx = basePx + (i < remPx ? 1 : 0);

        CGFloat w = ((CGFloat)wPx) / scale;

        [outWidths addObject:@(w)];
    }
}

- (void)removeCell:(PSMTabBarCell *)cell {
    [cell removeCloseButtonTrackingRectFrom:self];
    [cell removeCellTrackingRectFrom:self];
    [self removeTabProgressBarForCell:cell];
    [[self cells] removeObject:cell];
}

- (void)_removeCellTrackingRects {
    // size all cells appropriately and create tracking rects
    // nuke old tracking rects
    int i, cellCount = [_cells count];

    for (i = 0; i < cellCount; i++) {
        id cell = [_cells objectAtIndex:i];
        [cell removeCloseButtonTrackingRectFrom:self];
        [cell removeCellTrackingRectFrom:self];
    }

    //remove all tooltip rects
    [self removeAllToolTips];
}

- (void)_animateCells:(NSTimer *)timer {
    NSArray *targetWidths = [timer userInfo];
    int i, numberOfVisibleCells = [targetWidths count];
    float totalChange = 0.0f;
    BOOL updated = NO;

    if ([_cells count] > 0) {
        //compare our target widths with the current widths and move towards the target
        for (i = 0; i < [_cells count]; i++) {
            PSMTabBarCell *currentCell = [_cells objectAtIndex:i];
            NSRect cellFrame = [currentCell frame];
            cellFrame.origin.x += totalChange;

            if (i < numberOfVisibleCells) {
                float target = [[targetWidths objectAtIndex:i] floatValue];

                if (currentCell.isPinned) {
                    // Pinned cells snap to target width immediately - no gradual animation.
                    totalChange += target - cellFrame.size.width;
                    cellFrame.size.width = target;
                    [currentCell setFrame:cellFrame];
                } else if (fabs(cellFrame.size.width - target) < _animationDelta) {
                    cellFrame.size.width = target;
                    totalChange += cellFrame.size.width - target;
                    [currentCell setFrame:cellFrame];
                } else if (cellFrame.size.width > target) {
                    cellFrame.size.width -= _animationDelta;
                    totalChange -= _animationDelta;
                    updated = YES;
                } else if (cellFrame.size.width < target) {
                    cellFrame.size.width += _animationDelta;
                    totalChange += _animationDelta;
                    [currentCell setFrame:cellFrame];
                    updated = YES;
                }
            }

            [currentCell setFrame:cellFrame];
        }

        _animationDelta += 4.0f;
    }

    if (!updated) {
        [self finishUpdateWithRegularWidths:targetWidths
                         widthsWithOverflow:targetWidths];
        // -_setupCells: has just moved the cells, and the indicators with them, to the settled
        // layout, but an accessory's mask is in its own coordinates and was computed for where it
        // used to be. The synchronous layout paths re-clip at the end of -reallyUpdate:; this timer
        // bypasses that, so without this the last tab keeps whatever clip it had before the tabs
        // widened. -finishCollapseAnimation settles the other animator the same way, via -update:.
        [self syncTabProgressBars];
        [self clipAccessoriesToScrollRegionRemovingInvisible:YES];
        [timer invalidate];
        _animationTimer = nil;
    }

    [self setNeedsDisplay:YES];
}

- (void)finishUpdateWithRegularWidths:(NSArray *)regularWidths
                   widthsWithOverflow:(NSArray *)widthsWithOverflow {
    // Set up overflow menu.
    NSArray *newValues;
    if ([self shouldUseOverflowVariantForRegularWidths:regularWidths]) {
        newValues = widthsWithOverflow;
    } else {
        newValues = regularWidths;
    }
    NSMenu *overflowMenu = [self _setupCells:newValues];
    if (_orientation == PSMTabBarHorizontalOrientation) {
        _lastSharedTabWidth = 0;
        for (NSInteger i = 0; i < (NSInteger)newValues.count && i < (NSInteger)_cells.count; i++) {
            const CGFloat width = [newValues[i] doubleValue];
            if (width > 0 && [self tabGroupChipSharesTabWidthAtIndex:i]) {
                _lastSharedTabWidth = (_lastSharedTabWidth > 0) ? MIN(_lastSharedTabWidth, width) : width;
            }
        }
    }

    _lainOutWithOverflow = (overflowMenu != nil || _showAddTabButton);
    if (overflowMenu) {
        [self _setupOverflowMenu:overflowMenu];
    }

    [_overflowPopUpButton setHidden:(overflowMenu == nil)];

    // Set up add tab button. A scrollable bar has no overflow menu. A vertical one has nowhere to put
    // the button (it would sit past the bottom), so hide it; a horizontal one keeps it pinned in the
    // right margin while the tabs scroll to its left.
    const BOOL scrollingOverflow = ([self tabBarIsScrollable] && [self maximumScrollOffset] > 0);
    const BOOL addTabButtonWouldBeOffscreen = (scrollingOverflow && [self isVerticalOrientation]);
    if (!overflowMenu && _showAddTabButton && !addTabButtonWouldBeOffscreen) {
        NSRect cellRect = [self genericCellRectWithOverflow:YES];
        cellRect.size = [_addTabButton frame].size;

        if ([self orientation] == PSMTabBarHorizontalOrientation) {
            cellRect = [self.style frameForAddTabButtonWithCellWidths:newValues height:self.bounds.size.height];
            if (scrollingOverflow && NSMaxX(cellRect) > self.bounds.size.width) {
                // The style placed the button after the last tab, which is now scrolled off the right
                // edge. Pull it back into the right margin. Styles that already pin it in-bounds (e.g.
                // Tahoe) are left exactly where they put it.
                cellRect.origin.x = self.bounds.size.width -
                    [_style rightMarginForTabBarControlWithOverflow:NO addTabButton:self.showAddTabButton];
            }
        } else {
            cellRect.origin.x = 0;
            cellRect.origin.y = [[newValues lastObject] floatValue];
        }

        [self _setupAddTabButton:cellRect];
    } else {
        [_addTabButton setHidden:YES];
    }
}

// The trailing intercell gap for cell `i` during a horizontal collapse slide.
// A collapsed member laid out with a nonzero interpolated width also injects a
// full intercell gap in the x-walk, but the SETTLED layout excludes collapsed
// members from both width and spacing. Unless the gap sheds in lockstep with the
// width, every survivor to the right of the group snaps left by
// (memberCount * intercellSpacing) at the end of the slide (2pt/member on Tahoe).
// Scale the gap by the member's presence (current width / expanded width) so it
// reaches 0 exactly when the width does. Non-animating or non-member cells get
// the full gap.
- (CGFloat)collapseTrailingSpacingForCellAtIndex:(NSInteger)i
                                interpolatedWidth:(CGFloat)w
                                 intercellSpacing:(CGFloat)intercellSpacing {
    if (!_collapseAnimating || _collapseVertical ||
        i < 0 || i >= (NSInteger)_cells.count || !_cells[i].isCollapsedHidden) {
        return intercellSpacing;
    }
    const CGFloat full = (i < (NSInteger)_collapseStartWidths.count &&
                          i < (NSInteger)_collapseTargetWidths.count)
        ? MAX(_collapseStartWidths[i].doubleValue, _collapseTargetWidths[i].doubleValue)
        : 0;
    if (full <= 0) {
        return 0;
    }
    return intercellSpacing * MIN(1.0, MAX(0.0, w / full));
}

// A hidden cell isn't laid out, but its selection must stay current, both for
// drawing (state) and for accessibility (the tab state's selected bit).
- (void)updateSelectionOfHiddenCell:(PSMTabBarCell *)cell {
    const BOOL selected = [[cell representedObject] isEqualTo:[_tabView selectedTabViewItem]];
    [cell setState:selected ? NSControlStateValueOn : NSControlStateValueOff];
    int tabState = [cell tabState] & ~(PSMTab_SelectedMask | PSMTab_LeftIsSelectedMask | PSMTab_RightIsSelectedMask);
    if (selected) {
        tabState |= PSMTab_SelectedMask;
    }
    [cell setTabState:tabState];
}

- (NSMenu *)_setupCells:(NSArray *)newValues {
    const int cellCount = [_cells count];
    const int numberOfVisibleCells = [newValues count];
    NSRect cellRect = [self genericCellRectWithOverflow:(_showAddTabButton || cellCount > numberOfVisibleCells)];
    const NSRect generic = cellRect;
    NSMenu *overflowMenu = nil;
    const CGFloat intercellSpacing = _style.intercellSpacing;

    // A scrolled horizontal bar starts its x-walk shifted left by the scroll offset, so every cell
    // lands at its scrolled on-screen position (the horizontal analogue of the vertical origins the
    // scrollable branch bakes the offset into). Vertical bars already have the offset in newValues.
    if ([self orientation] == PSMTabBarHorizontalOrientation &&
        [self tabBarIsScrollable] && [self maximumScrollOffset] > 0) {
        cellRect.origin.x -= _scrollOffset;
    }

    // Set up cells with frames and rects
    const BOOL horizontalLayout = ([self orientation] == PSMTabBarHorizontalOrientation);
    for (int i = 0; i < cellCount; i++) {
        PSMTabBarCell *cell = [_cells objectAtIndex:i];
        int tabState = 0;
        if (i < numberOfVisibleCells) {
            // A collapsed member is zeroed unless a slide is actively sizing it.
            // On a horizontal bar that shows up as a nonzero interpolated WIDTH in
            // newValues; on a vertical bar newValues holds ORIGINS (not sizes) and
            // there is no width-driven slide, so it always zeroes -- otherwise a
            // non-first collapsed member (origin > 0) would slip through and take a
            // full height.
            const BOOL animatingSize = (horizontalLayout &&
                                        [[newValues objectAtIndex:i] doubleValue] > 0);
            if (cell.isCollapsedHidden && !animatingSize) {
                // Hidden by a collapsed group: give it a zero-size frame, drop
                // its tracking rects and indicator, keep it out of the overflow
                // menu, and do NOT advance the x-origin (the `continue` skips the
                // intercell-gap advance below) so the bar closes up around it.
                // Keyed on the requested width, not a global flag, so ONLY the
                // group being animated (whose collapsed members get a nonzero
                // interpolated width) slides; every other collapsed group stays
                // fully zeroed and renders as its self-contained chip.
                [cell setFrame:NSMakeRect(cellRect.origin.x, cellRect.origin.y, 0, 0)];
                [cell removeCellTrackingRectFrom:self];
                [cell removeCloseButtonTrackingRectFrom:self];
                [[cell indicator] removeFromSuperview];
                [cell setIsInOverflowMenu:NO];
                // Keep its selected state current though it isn't drawn: a
                // tab bar search can hide the selected tab, and a stale "on"
                // would make it look selected after another tab is.
                [self updateSelectionOfHiddenCell:cell];
                continue;
            }
            // set cell frame
            if ([self orientation] == PSMTabBarHorizontalOrientation) {
                // Chip cells' width comes from the widths array like any
                // other cell; there is no separate gap to reserve now.
                cellRect.size.width = [[newValues objectAtIndex:i] floatValue];
            } else {
                cellRect.size.width = [self frame].size.width;
                // Chip cells reserve their own (style-aware) height; tabs use the generic height.
                cellRect.size.height = cell.isTabGroupChip ? [self heightOfTabGroupChipCellAtIndex:i]
                                                           : generic.size.height;
                cellRect.origin.y = [[newValues objectAtIndex:i] floatValue];
                cellRect.origin.x = 0;
            }
            cellRect = [_style adjustedCellRect:cellRect generic:generic];
            {
                // In from the heading over it, with room for the guide line.
                const CGFloat indent = MIN([self sectionIndentForCell:cell], NSWidth(cellRect));
                cellRect.origin.x += indent;
                cellRect.size.width -= indent;
            }
            [cell setFrame:cellRect];

            // close button tracking rect
            if ([cell hasCloseButton] && !cell.isPinned &&
                ([[cell representedObject] isEqualTo:[_tabView selectedTabViewItem]] ||
                 [self allowsBackgroundTabClosing])) {
                    NSPoint mousePoint =
                    [self convertPoint:[[self window] pointFromScreenCoords:[NSEvent mouseLocation]]
                              fromView:nil];
                    NSRect closeRect = [cell closeButtonRectForFrame:cellRect];

                    // Add the tracking rect for the close button highlight.
                    [cell removeCloseButtonTrackingRectFrom:self];
                    [cell setCloseButtonTrackingRect:closeRect userData:nil assumeInside:NO view:self];

                    // highlight the close button if the currently selected tab has the mouse over it
                    // this will happen if the user clicks a close button in a tab and all the tabs are
                    // rearranged
                    if ([[cell representedObject] isEqualTo:[_tabView selectedTabViewItem]] &&
                        [[NSApp currentEvent] type] != NSEventTypeLeftMouseDown &&
                        NSMouseInRect(mousePoint, closeRect, [self isFlipped])) {
                        [cell setCloseButtonOver:YES];
                    }
                } else {
                    [cell setCloseButtonOver:NO];
                }

            // Add entire-tab tracking rect.
            [cell removeCellTrackingRectFrom:self];
            [cell setCellTrackingRect:cellRect userData:nil assumeInside:NO view:self];
            [cell setEnabled:YES];

            //add the tooltip tracking rect
            [self addToolTipRect:cellRect owner:self userData:nil];

            // selected? set tab states...
            if ([[cell representedObject] isEqualTo:[_tabView selectedTabViewItem]]) {
                [cell setState:NSControlStateValueOn];
                tabState |= PSMTab_SelectedMask;
                // previous cell
                if (i > 0) {
                    [[_cells objectAtIndex:i-1] setTabState:([(PSMTabBarCell *)[_cells objectAtIndex:i-1] tabState] | PSMTab_RightIsSelectedMask)];
                }
                // next cell - see below
            } else {
                [cell setState:NSControlStateValueOff];
                // see if prev cell was selected
                if (i > 0) {
                    if ([[_cells objectAtIndex:i-1] state] == NSControlStateValueOn){
                        tabState |= PSMTab_LeftIsSelectedMask;
                    }
                }
            }
            // more tab states
            if (cellCount == 1) {
                tabState |= PSMTab_PositionLeftMask | PSMTab_PositionRightMask | PSMTab_PositionSingleMask;
            } else if (i == 0) {
                tabState |= PSMTab_PositionLeftMask;
            } else if (i-1 == cellCount) {
                tabState |= PSMTab_PositionRightMask;
            }
            [cell setTabState:tabState];
            [cell setIsInOverflowMenu:NO];

            // indicator (accessories outside the scroll region are clipped or dropped later by
            // -clipAccessoriesToScrollRegionRemovingInvisible:)
            if (![[cell indicator] isHidden] && !_hideIndicators) {
                [[cell indicator] setFrame:[cell indicatorRectForFrame:cellRect]];
                if (![[self subviews] containsObject:[cell indicator]]) {
                    [self addSubview:[cell indicator]];
                    [[cell indicator] setAnimate:YES];
                }
            }

            // next...
            const CGFloat advanceWidth = [[newValues objectAtIndex:i] floatValue];
            cellRect.origin.x += advanceWidth +
                [self collapseTrailingSpacingForCellAtIndex:i
                                          interpolatedWidth:advanceWidth
                                           intercellSpacing:intercellSpacing];

        } else {
            if (cell.isTabGroupChip) {
                // A chip is not a tab: it gets no overflow menu item (its
                // member tabs each get their own) and must not become a
                // blank row whose action would select a nil tab view item.
                [cell setIsInOverflowMenu:YES];
                [[cell indicator] removeFromSuperview];
                continue;
            }
            if (cell.isCollapsedHidden) {
                // A collapsed member that fell past the visible prefix: hidden,
                // and never added to the overflow "..." menu (that would defeat
                // collapse).
                [cell setIsInOverflowMenu:YES];
                [[cell indicator] removeFromSuperview];
                [self updateSelectionOfHiddenCell:cell];
                continue;
            }
            // set up menu items
            NSMenuItem *menuItem;
            if (overflowMenu == nil) {
                overflowMenu = [[[NSMenu alloc] initWithTitle:@"TITLE"] autorelease];
                // A pull-down NSPopUpButton uses the item at index 0 as its
                // (hidden) label rather than showing it in the popped menu, so
                // insert a throwaway placeholder there to keep the first real
                // tab from being swallowed. Gate on the button's actual state
                // rather than the OS version: a macOS 26 special-case here used
                // to skip this on the false assumption that the Tahoe overflow
                // button was not a pull-down, which dropped the first overflowed
                // tab from the menu.
                if ([_overflowPopUpButton isKindOfClass:[NSPopUpButton class]] &&
                    [(NSPopUpButton *)_overflowPopUpButton pullsDown]) {
                    [overflowMenu insertItemWithTitle:@"FIRST" action:nil keyEquivalent:@"" atIndex:0];
                }
            }
            const PSMHTMLTitleMode htmlMode = [PSMTitleMarkup modeForRawValue:[[self.delegate tabView:self valueOfOption:PSMTabBarControlOptionHTMLTitleMode] integerValue]];
            NSString *title = [PSMTitleMarkup visibleTextFor:[[cell attributedStringValue] string] ?: @""
                                                        mode:htmlMode];
            menuItem = [[NSMenuItem alloc] initWithTitle:title action:@selector(overflowMenuAction:) keyEquivalent:@""];
            [menuItem setTarget:self];
            [menuItem setRepresentedObject:[cell representedObject]];
            [cell setIsInOverflowMenu:YES];
            [[cell indicator] removeFromSuperview];
            if ([[cell representedObject] isEqualTo:[_tabView selectedTabViewItem]]) {
                [menuItem setState:NSControlStateValueOn];
            }

            if ([cell hasIcon]) {
                [menuItem setImage:(NSImage *)[(id)[(NSTabViewItem *)[cell representedObject] identifier] icon]];
            }

            if ([cell count] > 0) {
                [menuItem setTitle:[[menuItem title] stringByAppendingFormat:@" (%d)", [cell count]]];
            }

            [overflowMenu addItem:menuItem];
            [menuItem release];
        }
    }

    return overflowMenu;
}

- (void)_setupOverflowMenu:(NSMenu *)overflowMenu {
    _overflowPopUpButton.frame = [_style frameForOverflowButtonWithAddTabButton:self.showAddTabButton
                                                                  enclosureSize:self.frame.size
                                                                 standardHeight:self.height];

    if (![[self subviews] containsObject:_overflowPopUpButton]) {
        [self addSubview:_overflowPopUpButton];
    }

    if (overflowMenu) {
        // Have a candidate for new overflow menu. Does it contain the same information as the current one?
        // If they're equal, we don't want to update the menu since this happens several times per second
        // while the user is visiting the menu. But reading it is fine.
        BOOL equal = YES;
        equal = [_overflowPopUpButton menu] && [[_overflowPopUpButton menu] numberOfItems ] == [overflowMenu numberOfItems];
        for (int i = 0; equal && i < [overflowMenu numberOfItems]; i++) {
            NSMenuItem *currentItem = [[_overflowPopUpButton menu] itemAtIndex:i];
            NSMenuItem *newItem = [overflowMenu itemAtIndex:i];
            if (([newItem state] != [currentItem state]) ||
                    ([[newItem title] compare:[currentItem title]] != NSOrderedSame) ||
                    ([newItem image] != [currentItem image])) {
                equal = NO;
            }
        }

        if (!equal) {
            [_overflowPopUpButton setMenu:overflowMenu];
        }
    }
}

- (void)_setupAddTabButton:(NSRect)frame {
    if (![[self subviews] containsObject:_addTabButton]) {
        [self addSubview:_addTabButton];
    }

    if ([_addTabButton isHidden] && _showAddTabButton) {
        [_addTabButton setHidden:NO];
    }

    NSImage *image = [_style addTabButtonImage];
    if (image) {
        [_addTabButton setImage:image];
    }
    [_addTabButton setFrame:frame];
    [_addTabButton setNeedsDisplay:YES];
}

#pragma mark -
#pragma mark Mouse Tracking

- (BOOL)mouseDownCanMoveWindow
{
    return NO;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)theEvent
{
    return YES;
}

- (void)otherMouseDown:(NSEvent *)theEvent {
    [self pointerDidMove];
    if ([theEvent buttonNumber] == 2) {
        [self setLastMiddleMouseDownEvent:theEvent];
    }
}

- (void)mouseDown:(NSEvent *)theEvent {
    [self pointerDidMove];
    _didDrag = NO;
    _chipDragRefused = NO;

    // keep for dragging
    [self setLastMouseDownEvent:theEvent];
    _mouseDownTogglesTabSelection = [self eventTogglesTabSelection:theEvent];
    if (theEvent.clickCount == 1) {
        [_multiSelection forgetToggle];
    }
    // what cell?
    NSPoint mousePt = [self convertPoint:[theEvent locationInWindow] fromView:nil];
    NSRect frame = [self frame];

    const BOOL mouseIsOverVerticalResizeHandle = (_tabLocation == PSMTab_RightTab) ? (mousePt.x < 3) : (mousePt.x > frame.size.width - 3);
    if ([self orientation] == PSMTabBarVerticalOrientation && [self allowsResizing] && partnerView && mouseIsOverVerticalResizeHandle) {
        _resizing = YES;
    }

    NSRect cellFrame;
    PSMTabBarCell *cell = [self cellForPoint:mousePt cellFrame:&cellFrame];
    if (cell) {
        BOOL overClose = NSMouseInRect(mousePt, [cell closeButtonRectForFrame:cellFrame], [self isFlipped]);
        if (overClose &&
            cell.closeButtonVisible &&
            ([self allowsBackgroundTabClosing] || [[cell representedObject] isEqualTo:[_tabView selectedTabViewItem]])) {
            [cell setCloseButtonOver:NO];
            [cell setCloseButtonPressed:YES];
            _closeClicked = YES;
        } else {
            [cell setCloseButtonPressed:NO];
            if ([theEvent clickCount] == 1) {
                const NSEventModifierFlags mask = NSEventModifierFlagOption;
                const BOOL plainClick = ((theEvent.modifierFlags & mask) == 0);
                // Record the pre-drag active tab for the keep-a-collapsed-group-
                // collapsed behavior on EVERY single-click that starts a potential
                // drag, INDEPENDENT of both select-on-mouse-down AND the Option
                // modifier (a drag is initiated in -mouseDragged: regardless of
                // Option, so an Option-drag of a background tab must keep the group
                // collapsed too). A cross-window drop reads the SOURCE bar's value.
                // nil means the ACTIVE tab was clicked (dragging it expands the group).
                [self setPreDragSelectedTabViewItem:(cell.state != NSControlStateValueOn
                                                     ? self.tabView.selectedTabViewItem
                                                     : nil)];
                // A Cmd-click toggles the tab in the multiple selection. That
                // isn't idempotent, so it happens once, on the way up. Pressing
                // a tab in the selection waits for the mouse-up too, so a drag
                // can take the whole selection along; without one, the click
                // on the way up selects just that tab.
                const BOOL pressedSelectedTab =
                    (![self eventExtendsTabSelection:theEvent] &&
                     [[self multiSelectedTabViewItems] containsObject:cell.representedObject]);
                if (_selectsTabsOnMouseDown && plainClick && !_mouseDownTogglesTabSelection && !pressedSelectedTab) {
                    // _preDragSelectedTabIndex drives restoring the selection if the
                    // drag is cancelled -- a select-on-mouse-down concern only, so it
                    // stays gated on that setting (unlike the item above).
                    _preDragSelectedTabIndex = (cell.state != NSControlStateValueOn
                                                ? [[self tabView] indexOfTabViewItem:self.tabView.selectedTabViewItem]
                                                : NSNotFound);
                    [self tabClick:cell extendingSelection:[self eventExtendsTabSelection:theEvent]];
                }
            }
        }
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseDragged:(NSEvent *)theEvent {
    [self pointerDidMove];
    if (_chipDragRefused) {
        return;
    }
    if ([self lastMouseDownEvent] == nil) {
        if (!_addTabButton.allowDrags) {
            [super mouseDragged:theEvent];
        }
        return;
    }
    if (!_haveInitialDragLocation) {
        _initialDragLocation = [theEvent locationInWindow];
        _haveInitialDragLocation = YES;
        return;
    }

    NSPoint currentPoint = [self convertPoint:[theEvent locationInWindow] fromView:nil];

    if (_resizing) {
        NSRect frame = [self frame];
        float resizeAmount = [theEvent deltaX];
        if (_tabLocation == PSMTab_RightTab) {
            resizeAmount = -resizeAmount;
        }
        const BOOL shouldResize = (_tabLocation == PSMTab_RightTab) ?
            ((currentPoint.x < 0 && resizeAmount > 0) || (currentPoint.x > 0 && resizeAmount < 0)) :
            ((currentPoint.x > frame.size.width && resizeAmount > 0) || (currentPoint.x < frame.size.width && resizeAmount < 0));
        if (shouldResize) {
            [[NSCursor resizeLeftRightCursor] push];

            NSRect partnerFrame = [partnerView frame];

            //do some bounds checking
            if ((frame.size.width + resizeAmount > [self cellMinWidth]) && (frame.size.width + resizeAmount < [self cellMaxWidth])) {
                if (_tabLocation == PSMTab_RightTab) {
                    frame.origin.x -= resizeAmount;
                    frame.size.width += resizeAmount;
                    partnerFrame.size.width -= resizeAmount;
                } else {
                    frame.size.width += resizeAmount;
                    partnerFrame.size.width -= resizeAmount;
                    partnerFrame.origin.x += resizeAmount;
                }

                [self setFrame:frame];
                [partnerView setFrame:partnerFrame];
                [[self superview] setNeedsDisplay:YES];
            }
        }
        return;
    }

    NSRect cellFrame;
    NSPoint trackingStartPoint = [self convertPoint:_initialDragLocation fromView:nil];

    // A drag that begins on a group chip moves the whole group as a block through
    // the same drag machinery as a single tab (the group is the dragged unit).
    // Chips are invisible to -cellForPoint:, so dispatch this before the
    // single-tab path (which would find no cell under the chip) and before the
    // window-drag conversion below (a chip sits in the top edge strip that would
    // otherwise be read as "drag the window").
    PSMTabBarCell *chip = nil;
    if (!_didDrag && ![[PSMTabDragAssistant sharedDragAssistant] isDragging]) {
        chip = [self chipForPoint:trackingStartPoint];
        if (chip) {
            const CGFloat dx = currentPoint.x - trackingStartPoint.x;
            const CGFloat dy = currentPoint.y - trackingStartPoint.y;
            if (sqrt(dx * dx + dy * dy) >= self.minimumTabDragDistance) {
                NSArray<PSMTabBarCell *> *members = [self tabGroupMemberCellsForChip:chip];
                const BOOL allowed = (![[self delegate] respondsToSelector:@selector(tabView:shouldDragTabGroup:)] ||
                                      [[self delegate] tabView:_tabView shouldDragTabGroup:chip.tabGroupIdentifier]);
                // A refused drag still isn't a click: don't let mouse-up
                // toggle the group, and don't let later drag events move the
                // window instead.
                _didDrag = YES;
                if (!(members.count > 0 && allowed)) {
                    _chipDragRefused = YES;
                }
                if (members.count > 0 && allowed) {
                    // As for a single tab, a drag ends the multiple selection.
                    [self clearTabMultiSelection];
                    [[PSMTabDragAssistant sharedDragAssistant] startDraggingGroupWithChip:chip
                                                                                 members:members
                                                                              fromTabBar:self
                                                                      withMouseDownEvent:[self lastMouseDownEvent]];
                }
            }
            return;
        }
    }

    if (!chip &&
        [self.delegate respondsToSelector:@selector(tabViewShouldDragWindow:event:)] &&
        [self.delegate tabViewShouldDragWindow:_tabView event:theEvent]) {
        [self.window makeKeyAndOrderFront:nil];
        [self.window performWindowDragWithEvent:theEvent];
        return;
    }

    PSMTabBarCell *cell = [self cellForPoint:trackingStartPoint cellFrame:&cellFrame];
    if (cell) {
        //check to see if the close button was the target in the clicked cell
        //highlight/unhighlight the close button as necessary
        NSRect iconRect = [cell closeButtonRectForFrame:cellFrame];

        if (_closeClicked && NSMouseInRect(trackingStartPoint, iconRect, [self isFlipped]) &&
                ([self allowsBackgroundTabClosing] || [[cell representedObject] isEqualTo:[_tabView selectedTabViewItem]])) {
            [cell setCloseButtonPressed:NSMouseInRect(currentPoint, iconRect, [self isFlipped])];
            [self setNeedsDisplay:YES];
            return;
        }

        float dx = fabs(currentPoint.x - trackingStartPoint.x);
        float dy = fabs(currentPoint.y - trackingStartPoint.y);
        float distance = sqrt(dx * dx + dy * dy);

        if (distance >= self.minimumTabDragDistance && !_didDrag && ![[PSMTabDragAssistant sharedDragAssistant] isDragging] &&
                [[self delegate] respondsToSelector:@selector(tabView:shouldDragTabViewItem:fromTabBar:)] &&
                [[self delegate] tabView:_tabView shouldDragTabViewItem:[cell representedObject] fromTabBar:self]) {
            _didDrag = YES;
            // Dragging a tab in the multiple selection takes the whole
            // selection along. Otherwise a drag moves only the dragged tab,
            // which would leave the rest of the selection behind. Either way
            // the drag ends the selection.
            NSArray<PSMTabBarCell *> *selectedCells = [self selectedCellsToDragWithCell:cell];
            [self clearTabMultiSelection];
            ILog(@"Start dragging with mouse down event %@ in window %p with frame %@", [self lastMouseDownEvent], self.window, NSStringFromRect(self.window.frame));
            if (selectedCells) {
                [[PSMTabDragAssistant sharedDragAssistant] startDraggingSelectedCells:selectedCells
                                                                          pressedCell:cell
                                                                           fromTabBar:self
                                                                   withMouseDownEvent:[self lastMouseDownEvent]];
            } else {
                [[PSMTabDragAssistant sharedDragAssistant] startDraggingCell:cell fromTabBar:self withMouseDownEvent:[self lastMouseDownEvent]];
            }
        }
    }
}

// The cells of the multiple selection in bar order, when a drag that starts
// on `cell` should move them all: `cell` is selected, no selected tab is
// pinned (pinned tabs stay at the front of the bar, and can't go to a new
// window), and the delegate can move several tabs at once and agrees to move
// these. Otherwise nil.
- (NSArray<PSMTabBarCell *> *)selectedCellsToDragWithCell:(PSMTabBarCell *)cell {
    NSArray<NSTabViewItem *> *items = [self multiSelectedTabViewItems];
    if (![items containsObject:cell.representedObject] ||
        ![[self delegate] respondsToSelector:@selector(tabView:dropTabViewItems:inTabBar:beforeTabViewItem:joiningGroupWithID:)] ||
        ![[self delegate] respondsToSelector:@selector(tabView:tearOffTabViewItems:atScreenPoint:)]) {
        return nil;
    }
    NSMutableArray<PSMTabBarCell *> *result = [NSMutableArray array];
    for (PSMTabBarCell *candidate in _cells) {
        if (![self cellIsSelectableTab:candidate] || ![items containsObject:candidate.representedObject]) {
            continue;
        }
        if (candidate.isPinned) {
            return nil;
        }
        [result addObject:candidate];
    }
    if (result.count < 2) {
        return nil;
    }
    if ([[self delegate] respondsToSelector:@selector(tabView:shouldDragTabViewItems:fromTabBar:)]) {
        NSMutableArray<NSTabViewItem *> *resultItems = [NSMutableArray array];
        for (PSMTabBarCell *selected in result) {
            [resultItems addObject:selected.representedObject];
        }
        if (![[self delegate] tabView:_tabView shouldDragTabViewItems:resultItems fromTabBar:self]) {
            return nil;
        }
    }
    return result;
}

#pragma mark - Group (chip) drag

- (PSMTabBarCell *)chipForPoint:(NSPoint)point {
    for (PSMTabBarCell *cell in _cells) {
        if (![cell isTabGroupChip]) {
            continue;
        }
        // An overflowed chip keeps a stale on-bar frame; hit-testing it would let a
        // click near the right edge toggle a group that is not actually drawn there.
        // Only match chips that are drawn in the bar.
        if (![self cellIsDrawnInBar:cell]) {
            continue;
        }
        if (NSPointInRect(point, [cell frame])) {
            return cell;
        }
    }
    return nil;
}

// The contiguous member tab cells (same group id, including the tabs of its
// sub-groups) that follow `chip`.
- (NSArray<PSMTabBarCell *> *)tabGroupMemberCellsForChip:(PSMTabBarCell *)chip {
    const NSInteger chipIdx = [_cells indexOfObject:chip];
    if (chipIdx == NSNotFound) {
        return @[];
    }
    NSString *gid = chip.tabGroupIdentifier;
    NSMutableArray<PSMTabBarCell *> *members = [NSMutableArray array];
    for (NSInteger j = chipIdx + 1; j < (NSInteger)_cells.count; j++) {
        PSMTabBarCell *c = _cells[j];
        if (![c continuesRunOfTabGroup:gid]) {
            break;
        }
        if (!c.isTabGroupChip) {
            [members addObject:c];
        }
    }
    return members;
}


- (void)otherMouseUp:(NSEvent *)theEvent
{
    [self pointerDidMove];
    // Middle click closes a tab, even if the click is not on the close button.
    if ([theEvent buttonNumber] == 2 && !_resizing) {
        NSPoint mousePt = [self convertPoint:[theEvent locationInWindow] fromView:nil];
        NSRect cellFrame;
        PSMTabBarCell *cell = [self cellForPoint:mousePt cellFrame:&cellFrame];
        NSRect mouseDownCellFrame;
        PSMTabBarCell *mouseDownCell = [self cellForPoint:[self convertPoint:[[self lastMiddleMouseDownEvent] locationInWindow] fromView:nil]
                                                cellFrame:&mouseDownCellFrame];
        if (cell && cell == mouseDownCell) {
            [self closeTabClick:cell button:theEvent.buttonNumber];
        }
    }
}

- (void)mouseUp:(NSEvent *)theEvent {
    [self pointerDidMove];
    // A refused chip drag ends here. Reset before any early return so a later
    // drag that doesn't start with this bar's mouse-down isn't swallowed.
    _chipDragRefused = NO;
    [self clearPreDragSelection];
    _haveInitialDragLocation = NO;
    if (_resizing) {
        _resizing = NO;
        [[NSCursor arrowCursor] set];
        return;
    }

    [self handleMouseUp:theEvent];

    _closeClicked = NO;
}

- (void)handleMouseUp:(NSEvent * _Nonnull)theEvent {
    const NSPoint clickPoint = [self convertPoint:[theEvent locationInWindow] fromView:nil];
    NSRect cellFrame;
    PSMTabBarCell *const cell = [self cellForPoint:clickPoint cellFrame:&cellFrame];

    NSRect mouseDownCellFrame;
    PSMTabBarCell *mouseDownCell = [self cellForPoint:[self convertPoint:[[self lastMouseDownEvent] locationInWindow] fromView:nil] cellFrame:&mouseDownCellFrame];
    const NSRect iconRect = [mouseDownCell closeButtonRectForFrame:mouseDownCellFrame];
    const BOOL clickedInCloseButton = NSMouseInRect(clickPoint, iconRect, [self isFlipped]);

    if (clickedInCloseButton &&
        cell.closeButtonVisible &&
        cell.hasCloseButton &&
        [mouseDownCell closeButtonPressed]) {
        // Clicked on close button
        [self closeTabClick:cell button:theEvent.buttonNumber];
        return;
    }

    if (cell == nil && [theEvent clickCount] == 2) {
        [self tabBarDoubleClick];
    }

    const BOOL mouseUpInSameCellAsMouseDown = (mouseDownCell != nil &&
                                               NSMouseInRect(clickPoint, [self hitRectForCell:mouseDownCell], [self isFlipped]));
    const NSPoint trackingStartPoint = [self convertPoint:[[self lastMouseDownEvent] locationInWindow] fromView:nil];
    const BOOL mouseDownWasInCloseButton = NSMouseInRect(trackingStartPoint, [cell closeButtonRectForFrame:cellFrame], [self isFlipped]);
    const BOOL closeButtonDoesNotInterfere = (!mouseDownWasInCloseButton ||
                                              [self disableTabClose] ||
                                              ![self allowsBackgroundTabClosing]);

    if (mouseUpInSameCellAsMouseDown && closeButtonDoesNotInterfere) {
        // Is a valid click on the tab.
        [mouseDownCell setCloseButtonPressed:NO];
        switch (theEvent.clickCount) {
            case 1: {
                // Whether Shift extends the selection is decided when the button
                // goes down, so letting go of Shift before the button doesn't
                // turn a Shift-click into a plain one on the way up.
                NSEvent *const downEvent = [self lastMouseDownEvent] ?: theEvent;
                if (_mouseDownTogglesTabSelection) {
                    [self toggleTabMultiSelectionForCell:cell];
                    return;
                }
                [self tabClick:cell extendingSelection:[self eventExtendsTabSelection:downEvent]];
                return;
            }

            case 2: {
                // A Cmd-double-click is a double-click. If its first click
                // toggled this tab, put the selection back. That click decides,
                // not this one, so letting go of Cmd before the second click
                // still undoes the toggle, and the delegate is told so it can
                // leave the selection and the tab on show alone.
                const BOOL fromSelectionToggle = [self undoTabMultiSelectionToggleOf:cell];
                [self tabDoubleClick:cell fromSelectionToggle:fromSelectionToggle];
                return;
            }

            default:
                return;
        }
    }

    // A plain click on a group chip (no drag) toggles its collapsed state. Chips
    // are invisible to -cellForPoint:, so `cell` is nil here; resolve the chip at
    // both the down and up points so a click that starts on one chip and ends on
    // another does nothing. A chip DRAG (group move) sets _didDrag and is handled
    // elsewhere, so gate on !_didDrag -- the two are mutually exclusive.
    if (cell == nil && !_didDrag && theEvent.clickCount == 1) {
        PSMTabBarCell *downChip = [self chipForPoint:trackingStartPoint];
        PSMTabBarCell *upChip = [self chipForPoint:clickPoint];
        if (downChip != nil && downChip == upChip &&
            upChip.tabGroupIdentifier.length > 0 &&
            [[self delegate] respondsToSelector:@selector(tabView:toggleCollapseOfTabGroup:)]) {
            [[self delegate] tabView:_tabView toggleCollapseOfTabGroup:upChip.tabGroupIdentifier];
            return;
        }
    }

    // Weird cases we don't care about, like mouse down in one cell and mouse up in another.
    [mouseDownCell setCloseButtonPressed:NO];
    [self tabNothing:cell];
}

- (NSMenu *)menuForEvent:(NSEvent *)event
{
    NSMenu *menu = nil;
    const NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
    NSTabViewItem *item = [[self cellForPoint:point cellFrame:nil] representedObject];

    if (item && [[self delegate] respondsToSelector:@selector(tabView:menuForTabViewItem:)]) {
        menu = [[self delegate] tabView:_tabView menuForTabViewItem:item];
    }
    else if (!item) {
        // A right-click on a group chip (chips are invisible to -cellForPoint:)
        // gets the group's contextual menu.
        PSMTabBarCell *chip = [self chipForPoint:point];
        if (chip.tabGroupIdentifier.length > 0 &&
            [[self delegate] respondsToSelector:@selector(tabView:menuForTabGroup:)]) {
            menu = [[self delegate] tabView:_tabView menuForTabGroup:chip.tabGroupIdentifier];
        }
        // when the "LSUIElement hack" (issue #954) is enabled, the menu bar is inaccessible,
        // so show it as a context menu when right-clicking empty tabBar region
        if (!menu && [[[NSBundle mainBundle] infoDictionary] objectForKey:@"LSUIElement"]) {
            menu = [NSApp mainMenu];
        }
    }
    return menu;
}

- (void)resetCursorRects
{
    [super resetCursorRects];
    if ([self orientation] == PSMTabBarVerticalOrientation) {
        NSRect frame = [self frame];
        const CGFloat cursorX = (_tabLocation == PSMTab_RightTab) ? 0 : frame.size.width - 2;
        [self addCursorRect:NSMakeRect(cursorX, 0, 2, frame.size.height) cursor:[NSCursor resizeLeftRightCursor]];
    } else {
        const CGFloat edgeDragHeight = self.style.edgeDragHeight;
        if (edgeDragHeight == 0) {
            return;
        }
        switch (_tabLocation) {
            case PSMTab_TopTab:
                [self addCursorRect:NSMakeRect(0, 0, self.bounds.size.width, edgeDragHeight)
                             cursor:[NSCursor openHandCursor]];
                break;
            case PSMTab_BottomTab:
                [self addCursorRect:NSMakeRect(0,
                                               self.bounds.size.height - edgeDragHeight,
                                               self.bounds.size.width,
                                               edgeDragHeight)
                             cursor:[NSCursor openHandCursor]];
                break;

            case PSMTab_LeftTab:
            case PSMTab_RightTab:
                break;
        }
    }
}

#pragma mark -
#pragma mark Drag and Drop

- (BOOL)shouldDelayWindowOrderingForEvent:(NSEvent *)theEvent
{
    return YES;
}

#pragma mark NSDraggingSource

- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event source:(id<NSDraggingSource>)source {
    ILog(@"Begin dragging tab bar control %p with event %@ source from\n%@",
         self, event, [NSThread callStackSymbols]);
    return [super beginDraggingSessionWithItems:items event:event source:source];
}

- (BOOL)ignoreModifierKeysForDraggingSession:(NSDraggingSession *)session {
    return YES;
}

// File-level statics for tracking drag move frequency
#if PSM_DEBUG_DRAG_PERFORMANCE
static int gDragMoveCount = 0;
static CFAbsoluteTime gDragMoveLastTime = 0;
static CFAbsoluteTime gDragMoveFirstTime = 0;
#endif

- (void)draggingSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)screenPoint {
#if PSM_DEBUG_DRAG_PERFORMANCE
    // Reset drag move tracking
    gDragMoveCount = 0;
    gDragMoveLastTime = 0;
    gDragMoveFirstTime = 0;
    NSLog(@"[PSMTabBar] draggingSession:willBeginAtPoint: - drag session started");
#endif
    [[PSMTabDragAssistant sharedDragAssistant] draggingBeganAt:screenPoint];
}

- (void)draggingSession:(NSDraggingSession *)session movedToPoint:(NSPoint)screenPoint {
#if PSM_DEBUG_DRAG_PERFORMANCE
    CFAbsoluteTime now = CACurrentMediaTime();
    gDragMoveCount++;

    if (gDragMoveFirstTime == 0) {
        gDragMoveFirstTime = now;
    }

    // Log every call to see actual frequency
    double sinceLast = gDragMoveLastTime > 0 ? (now - gDragMoveLastTime) * 1000 : 0;
    double elapsed = now - gDragMoveFirstTime;
    double avgFps = elapsed > 0 ? (gDragMoveCount / elapsed) : 0;

    // Log every 10th call, or first few calls
    NSLog(@"[PSMTabBar] draggingSession:movedToPoint: #%d, interval=%.1fms, avg=%.1f calls/sec",
          gDragMoveCount, sinceLast, avgFps);
    gDragMoveLastTime = now;
#endif

    [[PSMTabDragAssistant sharedDragAssistant] draggingMovedTo:screenPoint];
}

#pragma mark NSDraggingDestination

// [sender draggingLocation] is throttled and can be stale during tab drags
// (fresh and stale positions interleave, flapping the drop target between two
// spots); use the live mouse position instead, same workaround as
// SessionView's draggingUpdated:.
- (NSPoint)freshDragMouseLocation {
    return [self convertPoint:[self.window convertPointFromScreen:[NSEvent mouseLocation]]
                     fromView:nil];
}

- (NSDragOperation)draggingEntered:(id <NSDraggingInfo>)sender {
    if ([[[sender draggingPasteboard] types] indexOfObject:@"com.iterm2.psm.controlitem"] != NSNotFound) {
        PSMTabDragAssistant *assistant = [PSMTabDragAssistant sharedDragAssistant];
        // A drag locked to its own bar can't enter this one yet, so whether
        // this one would refuse it doesn't matter yet.
        if (self != [assistant sourceTabBar] && [assistant dragIsLockedToSourceTabBar]) {
            _tabDragEntryDeferred = YES;
            return NSDragOperationNone;
        }
        if ([[self delegate] respondsToSelector:@selector(tabView:shouldDropTabViewItem:inTabBar:moveSourceWindow:)] &&
            ![[self delegate] tabView:[[sender draggingSource] tabView]
                shouldDropTabViewItem:[[[PSMTabDragAssistant sharedDragAssistant] draggedCell] representedObject]
                             inTabBar:self
                     moveSourceWindow:nil]) {
            if (self != [assistant sourceTabBar] || ![assistant draggedTabIsAloneInSourceBar]) {
                [assistant setRefusingTabBar:self];
            } else {
                // It may have become alone mid-drag, after a refusal.
                [assistant clearRefusingTabBar:self];
            }
            return NSDragOperationNone;
        }

        [assistant draggingEnteredTabBar:self atPoint:[self freshDragMouseLocation]];
        return NSDragOperationMove;
    } else if ([[self delegate] respondsToSelector:@selector(tabView:draggingEnteredTabBarForSender:)]) {
        NSDragOperation op = [[self delegate] tabView:_tabView draggingEnteredTabBarForSender:sender];
        if (op != NSDragOperationNone) {
            [self updateSpringLoading];
            [[PSMTabDragAssistant sharedDragAssistant] startAnimationWithOrientation:_orientation width:_cellOptimumWidth];
            [[PSMTabDragAssistant sharedDragAssistant] draggingEnteredTabBar:self atPoint:[self convertPoint:[sender draggingLocation] fromView:nil]];
        }
        return op;
    } else {
        return NSDragOperationNone;
    }
}

- (NSDragOperation)draggingUpdated:(id <NSDraggingInfo>)sender {
    PSMTabBarCell *cell = [self cellForPoint:[self convertPoint:[sender draggingLocation] fromView:nil] cellFrame:nil];

    if ([[[sender draggingPasteboard] types] indexOfObject:@"com.iterm2.psm.controlitem"] != NSNotFound) {
        PSMTabDragAssistant *assistant = [PSMTabDragAssistant sharedDragAssistant];
        if (self != [assistant sourceTabBar] && [assistant dragIsLockedToSourceTabBar]) {
            return NSDragOperationNone;
        }
        if ([[self delegate] respondsToSelector:@selector(tabView:shouldDropTabViewItem:inTabBar:moveSourceWindow:)] &&
            ![[self delegate] tabView:[[sender draggingSource] tabView]
                shouldDropTabViewItem:[[[PSMTabDragAssistant sharedDragAssistant] draggedCell] representedObject]
                             inTabBar:self
                     moveSourceWindow:nil]) {
            if (self != [assistant sourceTabBar] || ![assistant draggedTabIsAloneInSourceBar]) {
                [assistant setRefusingTabBar:self];
            } else {
                // It may have become alone mid-drag, after a refusal.
                [assistant clearRefusingTabBar:self];
            }
            return NSDragOperationNone;
        }
        // It may have refused until now, as before a search ended.
        [assistant clearRefusingTabBar:self];
        if (_tabDragEntryDeferred) {
            _tabDragEntryDeferred = NO;
            [assistant draggingEnteredTabBar:self atPoint:[self freshDragMouseLocation]];
            return NSDragOperationMove;
        }

        [assistant draggingUpdatedInTabBar:self atPoint:[self freshDragMouseLocation]];
        return NSDragOperationMove;
    } else if ([[self delegate] respondsToSelector:@selector(tabView:shouldAcceptDragFromSender:)]) {
        if (![[self delegate] tabView:_tabView shouldAcceptDragFromSender:sender]) {
            // Declined for now (as during a tab bar search). Resting over a
            // tab still selects it, so the drag can drop into that tab's
            // content, but don't select whatever tab is under the drag.
            [self updateSpringLoading];
            return NSDragOperationNone;
        }
        [self updateSpringLoading];
        [[PSMTabDragAssistant sharedDragAssistant] draggingUpdatedInTabBar:self atPoint:[self convertPoint:[sender draggingLocation] fromView:nil]];
        return NSDragOperationMove;
    } else if (cell) {
        //something that was accepted by the delegate was dragged on
        [_tabView selectTabViewItem:[cell representedObject]];
        return NSDragOperationCopy;
    }

    return NSDragOperationNone;
}

// A drop the bar declined doesn't reach -performDragOperation:, so stop any
// pending spring-load here, or it could select a tab after the drag is over.
- (void)draggingEnded:(id<NSDraggingInfo>)sender {
    [self cancelSpringLoading];
    _haveSpringLoadedPoint = NO;
}

- (void)draggingExited:(id <NSDraggingInfo>)sender {
    [self cancelSpringLoading];
    _haveSpringLoadedPoint = NO;
    [[PSMTabDragAssistant sharedDragAssistant] clearRefusingTabBar:self];
    if (_tabDragEntryDeferred) {
        // It was never let in, so there is nothing to exit.
        _tabDragEntryDeferred = NO;
        return;
    }
    PSMTabDragAssistant *assistant = [PSMTabDragAssistant sharedDragAssistant];
    if ([assistant shouldDeferDraggingExitFromTabBar:self]) {
        return;
    }
    [assistant draggingExitedTabBar:self];
}

#pragma mark Spring loading

// A pane or other non-tab drag that rests over a tab selects that tab, so it can be dropped into
// that tab's content. Tab drags are not spring-loaded: they rearrange the bar.
- (void)updateSpringLoading {
    const NSPoint point = [self freshDragMouseLocation];
    if (_haveSpringLoadedPoint) {
        // A few points of slop, since a held drag jitters.
        if (fabs(point.x - _springLoadedPoint.x) < 4 && fabs(point.y - _springLoadedPoint.y) < 4) {
            return;
        }
        _haveSpringLoadedPoint = NO;
    }
    PSMTabBarCell *cell = [self cellForPoint:point cellFrame:nil];
    if (cell.isPlaceholder ||
        cell.representedObject == nil ||
        cell.representedObject == [_tabView selectedTabViewItem]) {
        cell = nil;
    }
    if (cell == _springLoadingCell) {
        return;
    }
    [self cancelSpringLoading];
    _springLoadingCell = cell;
    if (cell) {
        // A drag session runs the run loop in event tracking mode.
        [self performSelector:@selector(springLoadingTimerDidFire)
                   withObject:nil
                   afterDelay:PSMTabBarSpringLoadingDelay
                      inModes:@[ NSRunLoopCommonModes ]];
    }
}

- (void)cancelSpringLoading {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(springLoadingTimerDidFire)
                                               object:nil];
    _springLoadingCell = nil;
}

- (void)springLoadingTimerDidFire {
    PSMTabBarCell *cell = _springLoadingCell;
    _springLoadingCell = nil;
    if (!cell || ![_cells containsObject:cell]) {
        return;
    }
    const NSPoint point = [self freshDragMouseLocation];
    if ([self cellForPoint:point cellFrame:nil] != cell) {
        DLog(@"The drag left the tab before it sprang");
        return;
    }
    _springLoadedPoint = point;
    _haveSpringLoadedPoint = YES;
    NSTabViewItem *item = [cell representedObject];
    if ([[_tabView tabViewItems] containsObject:item]) {
        DLog(@"Spring-load tab %@", item);
        [_tabView selectTabViewItem:item];
        [self markSelectedCellWithoutLayout];
    }
}

// During a drag the drag assistant lays out the bar and -update doesn't run, so a tab selected
// meanwhile, as by spring-loading, has to be marked selected here.
- (void)markSelectedCellWithoutLayout {
    NSTabViewItem *selected = [_tabView selectedTabViewItem];
    PSMTabBarCell *previous = nil;
    for (PSMTabBarCell *cell in _cells) {
        const BOOL isSelected = (selected != nil && [[cell representedObject] isEqualTo:selected]);
        [cell setState:isSelected ? NSControlStateValueOn : NSControlStateValueOff];
        int tabState = [cell tabState] & ~(PSMTab_SelectedMask | PSMTab_LeftIsSelectedMask | PSMTab_RightIsSelectedMask);
        if (isSelected) {
            tabState |= PSMTab_SelectedMask;
            if (previous) {
                [previous setTabState:[previous tabState] | PSMTab_RightIsSelectedMask];
            }
        }
        if ([previous state] == NSControlStateValueOn) {
            tabState |= PSMTab_LeftIsSelectedMask;
        }
        [cell setTabState:tabState];
        previous = cell;
    }
    [self setNeedsDisplay:YES];
}

- (BOOL)prepareForDragOperation:(id <NSDraggingInfo>)sender {
    // validate the drag operation only if there's a valid tab bar to drop into
    BOOL badType = [[[sender draggingPasteboard] types] indexOfObject:@"com.iterm2.psm.controlitem"] == NSNotFound;
    if (badType && [[self delegate] respondsToSelector:@selector(tabView:shouldAcceptDragFromSender:)] &&
        ![[self delegate] tabView:_tabView shouldAcceptDragFromSender:sender]) {
        badType = YES;
    }
    return badType ||
           [[PSMTabDragAssistant sharedDragAssistant] destinationTabBar] != nil;
}

- (BOOL)_delegateAcceptsSender:(id <NSDraggingInfo>)sender {
    return [[self delegate] respondsToSelector:@selector(tabView:shouldAcceptDragFromSender:)] &&
           [[self delegate] tabView:_tabView shouldAcceptDragFromSender:sender];
}

- (BOOL)performDragOperation:(id <NSDraggingInfo>)sender {
    _haveInitialDragLocation = NO;
    [self cancelSpringLoading];
    if ([[[sender draggingPasteboard] types] indexOfObject:@"com.iterm2.psm.controlitem"] != NSNotFound ||
        [self _delegateAcceptsSender:sender]) {
        [[PSMTabDragAssistant sharedDragAssistant] performDragOperation:sender];
    } else if ([[self delegate] respondsToSelector:@selector(tabView:acceptedDraggingInfo:onTabViewItem:)]) {
        //forward the drop to the delegate
        [[self delegate] tabView:_tabView acceptedDraggingInfo:sender onTabViewItem:[[self cellForPoint:[self convertPoint:[sender draggingLocation] fromView:nil] cellFrame:nil] representedObject]];
    }
    return YES;
}

- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)aPoint operation:(NSDragOperation)operation {
#if PSM_DEBUG_DRAG_PERFORMANCE
    // Log drag move summary
    CFAbsoluteTime elapsed = gDragMoveFirstTime > 0 ? (CACurrentMediaTime() - gDragMoveFirstTime) : 0;
    double avgFps = elapsed > 0 ? (gDragMoveCount / elapsed) : 0;
    NSLog(@"[PSMTabBar] draggingSession:endedAtPoint: - drag ended. Total moves: %d over %.2fs (avg %.1f calls/sec)",
          gDragMoveCount, elapsed, avgFps);
#endif

    _haveInitialDragLocation = NO;
    if (operation != NSDragOperationNone) {
        [self removeTabForCell:[[PSMTabDragAssistant sharedDragAssistant] draggedCell]];
        [[PSMTabDragAssistant sharedDragAssistant] finishDrag];
    } else {
        [[PSMTabDragAssistant sharedDragAssistant] draggedImageEndedAt:aPoint operation:operation];
    }
}

#pragma mark -
#pragma mark Actions

- (void)overflowMenuAction:(id)sender {
    [_tabView selectTabViewItem:[sender representedObject]];
    [self update];
}

- (void)closeTabClick:(id)sender button:(int)button {
    NSTabViewItem *item = [sender representedObject];
    [[sender retain] autorelease];
    [[item retain] autorelease];

    if ([[self delegate] respondsToSelector:@selector(tabView:shouldCloseTabViewItem:)]){
        if (![[self delegate] tabView:_tabView shouldCloseTabViewItem:item]){
            // fix mouse downed close button
            [sender setCloseButtonPressed:NO];
            return;
        }
    }

    if ([[self delegate] respondsToSelector:@selector(tabView:closeTab:button:)]) {
        [[self delegate] tabView:[self tabView] closeTab:[item identifier] button:button];
    }
}

- (void)tabClick:(id)sender {
    [self tabClick:sender extendingSelection:NO];
}

- (BOOL)eventExtendsTabSelection:(NSEvent *)event {
    return (event.modifierFlags & NSEventModifierFlagShift) != 0;
}

// Cmd-click adds a tab to the multiple selection or takes it out. With Shift as
// well it is a Shift-click. In a background window, Cmd-click is how macOS
// clicks without raising the window, so there it stays a plain tab switch.
- (BOOL)eventTogglesTabSelection:(NSEvent *)event {
    const NSEventModifierFlags flags = event.modifierFlags;
    return ((flags & NSEventModifierFlagCommand) != 0 &&
            (flags & NSEventModifierFlagShift) == 0 &&
            [self windowIsKey]);
}

- (BOOL)windowIsMainAndAppIsActive {
    return _drawsAsIfInActiveWindow || (self.window.isMainWindow && NSApp.isActive);
}

- (BOOL)windowIsKeyForDrawing {
    return _drawsAsIfInActiveWindow || self.window.isKeyWindow;
}

// Whether the window the tabs belong to is the one the user is working in. Ask
// the tab view's window, not the bar's: in full screen the bar can be lent to
// the title bar, which lives in a window of AppKit's that is never key. Main
// counts too, so a key panel of the app's own (Find, say) doesn't make the
// terminal window a background one.
- (BOOL)windowIsKey {
    if (_windowIsKeyForTesting) {
        return _windowIsKeyForTesting.boolValue;
    }
    NSWindow *const window = _tabView.window ?: self.window;
    return window.isKeyWindow || (window.isMainWindow && NSApp.isActive);
}

// A click on a tab. A plain click selects just that tab. A Shift-click selects
// the range from the active tab through it (see -extendTabMultiSelectionToCell:).
// With select-on-mouse-down a click arrives here twice, on the down and on the
// up; both handlers are idempotent, so the second does nothing new.
- (void)tabClick:(PSMTabBarCell *)cell extendingSelection:(BOOL)extend {
    NSTabViewItem *item = [cell representedObject];
    if (!item) {
        return;
    }
    if (extend) {
        [self extendTabMultiSelectionToCell:cell];
    } else {
        // Clicking the tab that is already active changes nothing in the tab
        // view, so -tabView:didSelectTabViewItem: would not end the selection.
        [self clearTabMultiSelection];
        [_tabView selectTabViewItem:item];
    }
    [self update];
}

#pragma mark - Multiple selection

- (NSArray<NSTabViewItem *> *)multiSelectedTabViewItems {
    if (_multiSelection.count < 2) {
        return @[];
    }
    NSMutableArray<NSTabViewItem *> *result = [NSMutableArray array];
    for (PSMTabBarCell *cell in _cells) {
        if ([self cellIsSelectableTab:cell] && [_multiSelection containsItem:cell.representedObject]) {
            [result addObject:cell.representedObject];
        }
    }
    // Members can be hidden after they were selected (say, the window got
    // narrower and they moved into the overflow menu). What is left is only a
    // multiple selection if two remain.
    if (result.count < 2) {
        return @[];
    }
    return result;
}

- (void)clearTabMultiSelection {
    if (_multiSelection.count == 0) {
        return;
    }
    [_multiSelection removeAll];
    [self setNeedsDisplay:YES];
}

- (NSArray<NSTabViewItem *> *)multiSelectedTabViewItemsForTesting {
    return [self multiSelectedTabViewItems];
}

- (void)setMultiSelectedTabViewItemsForTesting:(NSArray<NSTabViewItem *> *)items {
    [_multiSelection replaceWithItems:items];
    [self multiSelectionDidChange];
}

// A real tab the user can see and click: not a group chip, not a drag
// placeholder, and drawn in the bar.
- (BOOL)cellIsSelectableTab:(PSMTabBarCell *)cell {
    return (cell.representedObject != nil &&
            !cell.isTabGroupChip &&
            !cell.isPlaceholder &&
            [self cellIsDrawnInBar:cell]);
}

- (NSArray<PSMTabBarCell *> *)selectableTabCellsFromCell:(PSMTabBarCell *)anchor
                                                  toCell:(PSMTabBarCell *)target {
    const NSUInteger anchorIndex = [_cells indexOfObjectIdenticalTo:anchor];
    const NSUInteger targetIndex = [_cells indexOfObjectIdenticalTo:target];
    if (anchorIndex == NSNotFound || targetIndex == NSNotFound) {
        return @[];
    }
    const NSUInteger first = MIN(anchorIndex, targetIndex);
    const NSUInteger last = MAX(anchorIndex, targetIndex);
    NSMutableArray<PSMTabBarCell *> *result = [NSMutableArray array];
    for (NSUInteger i = first; i <= last; i++) {
        PSMTabBarCell *cell = _cells[i];
        if ([self cellIsSelectableTab:cell]) {
            [result addObject:cell];
        }
    }
    return result;
}

- (PSMTabBarCell *)cellForTabViewItem:(NSTabViewItem *)item {
    if (!item) {
        return nil;
    }
    for (PSMTabBarCell *cell in _cells) {
        if (cell.representedObject == item && !cell.isTabGroupChip) {
            return cell;
        }
    }
    return nil;
}

// Shift-click on `cell`: select every tab from the active tab through `cell`.
// The active tab stays as it is, so it is always one end of the range and a
// second Shift-click grows or shrinks the range from it.
- (void)extendTabMultiSelectionToCell:(PSMTabBarCell *)cell {
    PSMTabBarCell *anchorCell = [self cellForTabViewItem:_tabView.selectedTabViewItem];
    NSArray<PSMTabBarCell *> *range = nil;
    if (anchorCell && [self cellIsSelectableTab:anchorCell] && [self cellIsSelectableTab:cell]) {
        range = [self selectableTabCellsFromCell:anchorCell toCell:cell];
    }
    if (range.count < 2) {
        // Nothing to extend from (or Shift-clicking the active tab itself), so
        // this is an ordinary click.
        [self clearTabMultiSelection];
        [_tabView selectTabViewItem:[cell representedObject]];
        return;
    }
    NSMutableArray<NSTabViewItem *> *members = [NSMutableArray array];
    for (PSMTabBarCell *member in range) {
        [members addObject:member.representedObject];
    }
    [_multiSelection replaceWithItems:members];
    DLog(@"Multiple selection now %@ anchored at %@", [self multiSelectedTabViewItems], anchorCell.representedObject);
    [self setNeedsDisplay:YES];
}

// Cmd-click on `cell`: add it to the multiple selection or take it out (see
// iTermTabMultiSelectionToggle for the rules). The active tab stays the tab on
// show, even when the click takes it out of the selection.
- (void)toggleTabMultiSelectionForCell:(PSMTabBarCell *)cell {
    if (![self cellIsSelectableTab:cell]) {
        return;
    }
    NSMutableArray<NSTabViewItem *> *barOrder = [NSMutableArray array];
    for (PSMTabBarCell *candidate in _cells) {
        if ([self cellIsSelectableTab:candidate]) {
            [barOrder addObject:candidate.representedObject];
        }
    }
    if (![_multiSelection toggleItem:cell.representedObject
                            barOrder:barOrder
                               shown:[self multiSelectedTabViewItems]
                              active:_tabView.selectedTabViewItem]) {
        return;
    }
    [self multiSelectionDidChange];
    DLog(@"Cmd-click on %@: multiple selection now %@", cell.representedObject, [self multiSelectedTabViewItems]);
}

// Put the multiple selection back as it was before the last Cmd-click toggled
// `cell`. Does nothing and returns NO if that click toggled another tab.
- (BOOL)undoTabMultiSelectionToggleOf:(PSMTabBarCell *)cell {
    NSTabViewItem *item = cell.representedObject;
    if (!item || ![_multiSelection undoToggleOfItem:item]) {
        return NO;
    }
    [self multiSelectionDidChange];
    DLog(@"Cmd-double-click on %@: multiple selection back to %@", item, [self multiSelectedTabViewItems]);
    return YES;
}

- (void)multiSelectionDidChange {
    [self update];
    [self setNeedsDisplay:YES];
}

- (NSArray<PSMTabBarCell *> *)multiSelectionTintedCells {
    NSArray<NSTabViewItem *> *items = [self multiSelectedTabViewItems];
    if (items.count == 0) {
        return @[];
    }
    NSMutableArray<PSMTabBarCell *> *result = [NSMutableArray array];
    for (PSMTabBarCell *cell in _cells) {
        // A cell can be left without a tab, as while one is being removed.
        id item = cell.representedObject;
        if (item &&
            [items containsObject:item] &&
            [self cellIsSelectableTab:cell] &&
            !NSIsEmptyRect(cell.frame)) {
            [result addObject:cell];
        }
    }
    return result;
}

// Tint the selected tabs, the active one too when it is selected, so an active
// tab in the selection looks different from one left out of it. Drawn over the
// cells, in the shape the style gives a tab, so it works with every style
// without each one knowing about multiple selection.
- (void)drawMultiSelectionHighlights {
    NSArray<PSMTabBarCell *> *cells = [self multiSelectionTintedCells];
    if (cells.count == 0) {
        return;
    }
    NSColor *fillColor = [[NSColor controlAccentColor] colorWithAlphaComponent:0.25];
    for (PSMTabBarCell *cell in cells) {
        NSBezierPath *path = nil;
        if ([_style respondsToSelector:@selector(previewOutlinePathForTabCell:lineWidth:)]) {
            path = [_style previewOutlinePathForTabCell:cell lineWidth:0];
        }
        if (!path) {
            path = [NSBezierPath bezierPathWithRect:cell.frame];
        }
        [fillColor set];
        [path fill];
    }
}

- (void)tabDoubleClick:(id)sender fromSelectionToggle:(BOOL)fromSelectionToggle {
    if ([[self delegate] respondsToSelector:@selector(tabView:doubleClickTabViewItem:fromSelectionToggle:)]) {
        [[self delegate] tabView:[self tabView] doubleClickTabViewItem:[sender representedObject] fromSelectionToggle:fromSelectionToggle];
    }
}

- (void)tabBarDoubleClick {
    if ([[self delegate] respondsToSelector:@selector(tabViewDoubleClickTabBar:)]) {
        [[self delegate] tabViewDoubleClickTabBar:[self tabView]];
    }
}

- (void)addTab:(id)sender {
    if ([self.delegate respondsToSelector:@selector(tabViewDidClickAddTabButton:)]) {
        [self.delegate tabViewDidClickAddTabButton:self];
    }
}

- (void)tabNothing:(id)sender {
    [self update];  // takes care of highlighting based on state
}

- (BOOL)supportsMultiLineLabels {
    return [_style supportsMultiLineLabels];
}

- (void)frameDidChange:(NSNotification *)notification {
    //figure out if the new frame puts the control in the way of the resize widget
    NSRect resizeWidgetFrame = [[[self window] contentView] frame];
    resizeWidgetFrame.origin.x += resizeWidgetFrame.size.width - 22;
    resizeWidgetFrame.size.width = 22;
    resizeWidgetFrame.size.height = 22;

    [self update];
    // trying to address the drawing artifacts for the progress indicators - hackery follows
    // this one fixes the "blanking" effect when the control hides and shows itself
    for (PSMTabBarCell *cell in _cells) {
        [[cell indicator] setAnimate:NO];
        [[cell indicator] setAnimate:YES];
    }
    [self setNeedsDisplay:YES];
}

- (void)viewWillStartLiveResize {
    for (PSMTabBarCell *cell in _cells) {
        [[cell indicator] setAnimate:NO];
    }
    [self setNeedsDisplay:YES];
}

-(void)viewDidEndLiveResize {
    for (PSMTabBarCell *cell in _cells) {
        [[cell indicator] setAnimate:YES];
    }
    [self setNeedsDisplay:YES];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (!_pointerTrackingArea) {
        // In the visible rect, so it follows the bar's size by itself.
        _pointerTrackingArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                            options:(NSTrackingMouseEnteredAndExited |
                                                                     NSTrackingMouseMoved |
                                                                     NSTrackingActiveAlways |
                                                                     NSTrackingInVisibleRect)
                                                              owner:self
                                                           userInfo:nil];
        [self addTrackingArea:_pointerTrackingArea];
    }

    // Rebuild tracking areas for all visible cells based on their current frames.
    // This ensures tracking areas stay valid after view lifecycle events like
    // moving to a different window, display sleep/wake, etc.
    const NSPoint mousePoint = [self convertPoint:[[self window] pointFromScreenCoords:[NSEvent mouseLocation]]
                                         fromView:nil];

    for (PSMTabBarCell *cell in _cells) {
        if (![self cellIsDrawnInBar:cell]) {
            continue;
        }

        const NSRect cellFrame = [cell frame];

        // Rebuild cell tracking rect.
        [cell removeCellTrackingRectFrom:self];
        [cell setCellTrackingRect:cellFrame userData:nil assumeInside:NO view:self];

        // Update highlight state based on current mouse position.
        // This clears highlight if cursor is no longer in cell.
        [cell updateHighlight];
        if (NSMouseInRect(mousePoint, cellFrame, [self isFlipped])) {
            [cell setHighlighted:YES];
        }

        // Always remove close button tracking rect first.
        [cell removeCloseButtonTrackingRectFrom:self];

        // Rebuild close button tracking rect if applicable.
        if ([cell hasCloseButton] &&
            ([[cell representedObject] isEqualTo:[_tabView selectedTabViewItem]] ||
             [self allowsBackgroundTabClosing])) {
            const NSRect closeRect = [cell closeButtonRectForFrame:cellFrame];

            [cell setCloseButtonTrackingRect:closeRect userData:nil assumeInside:NO view:self];

            // Update close button highlight state for the selected tab only.
            if ([[cell representedObject] isEqualTo:[_tabView selectedTabViewItem]] &&
                [[NSApp currentEvent] type] != NSEventTypeLeftMouseDown &&
                NSMouseInRect(mousePoint, closeRect, [self isFlipped])) {
                [cell setCloseButtonOver:YES];
            } else {
                [cell setCloseButtonOver:NO];
            }
        } else {
            [cell setCloseButtonOver:NO];
        }
    }

    [self setNeedsDisplay:YES];
}

- (BOOL)pointerIsHoldingTabs {
    if (_pointerIsHoldingTabsForTesting) {
        return _pointerIsHoldingTabsForTesting.boolValue;
    }
    if ([self pressedMouseButtons] != 0) {
        // A click or drag in progress holds the bar however long it takes,
        // since mouse-up finds its target by position. A button held down
        // sends mouseDragged: rather than mouseMoved:, if anything.
        const BOOL inside = [self pointerIsInside];
        if (inside) {
            // A drag that began outside the bar (such as a selection in the
            // terminal) sends the bar no events at all, not even mouseUp:.
            // Count this as a move so the idle timer is armed and the
            // delegate hears of the release once the pointer rests.
            [self pointerDidMove];
        }
        return inside;
    }
    const NSTimeInterval idle = [self pointerClock] - _lastPointerMoveTime;
    if (_lastPointerMoveTime == 0 || idle >= PSMTabBarPointerHoldInterval) {
        DLog(@"Pointer last moved over the bar %@ seconds ago, so it isn't holding tabs",
             _lastPointerMoveTime == 0 ? @"never" : @(idle));
        return NO;
    }
    return [self pointerIsInside];
}

- (NSTimeInterval)pointerClock {
    if (_pointerClockForTesting) {
        return _pointerClockForTesting();
    }
    return [[NSProcessInfo processInfo] systemUptime];
}

- (NSUInteger)pressedMouseButtons {
    if (_pressedMouseButtonsForTesting) {
        return _pressedMouseButtonsForTesting.unsignedIntegerValue;
    }
    return [NSEvent pressedMouseButtons];
}

- (BOOL)pointerIsInside {
    if (_pointerIsInsideForTesting) {
        return _pointerIsInsideForTesting.boolValue;
    }
    NSWindow *window = self.window;
    if (!window.isVisible) {
        return NO;
    }
    const NSPoint screenPoint = [NSEvent mouseLocation];
    if ([NSWindow windowNumberAtPoint:screenPoint belowWindowWithWindowNumber:0] != window.windowNumber) {
        return NO;
    }
    const NSPoint windowPoint = [window convertPointFromScreen:screenPoint];
    const NSPoint point = [self convertPoint:windowPoint fromView:nil];
    if (!NSMouseInRect(point, self.visibleRect, self.isFlipped)) {
        return NO;
    }
    // Whatever is under the pointer must be the bar or in it, not something
    // drawn over it, such as the window's buttons. The frame view's
    // coordinates are the window's.
    NSView *frameView = window.contentView.superview ?: window.contentView;
    NSView *hit = [frameView hitTest:windowPoint];
    const BOOL inside = (hit == nil || [hit isDescendantOf:self]);
    DLog(@"Pointer at %@ in the bar's visible rect %@; the view under it is %@, so inside=%@",
         NSStringFromPoint(point), NSStringFromRect(self.visibleRect), hit, @(inside));
    return inside;
}

- (void)mouseEntered:(NSEvent *)event {
    if (event.trackingArea == _pointerTrackingArea) {
        [self pointerDidMove];
        return;
    }
    [super mouseEntered:event];
}

- (void)mouseExited:(NSEvent *)event {
    if (event.trackingArea == _pointerTrackingArea) {
        _lastPointerMoveTime = 0;
        [self notifyDelegatePointerDidRelease];
        return;
    }
    [super mouseExited:event];
}

// Sent by _pointerTrackingArea. Not passed up the responder chain: the bar
// didn't get these before it tracked them, so nothing above expects them.
- (void)mouseMoved:(NSEvent *)event {
    [self pointerDidMove];
}

- (void)pointerDidMove {
    _lastPointerMoveTime = [self pointerClock];
    if (!_pointerIdleTimerScheduled) {
        [self schedulePointerIdleTimerAfter:PSMTabBarPointerHoldInterval];
    }
}

// The pending request retains self until it fires or is canceled.
- (void)schedulePointerIdleTimerAfter:(NSTimeInterval)delay {
    _pointerIdleTimerScheduled = YES;
    if (_pointerIdleTimerSchedulerForTesting) {
        _pointerIdleTimerSchedulerForTesting(delay);
        return;
    }
    [self performSelector:@selector(pointerIdleTimerDidFire)
               withObject:nil
               afterDelay:delay];
}

- (void)cancelPointerIdleTimer {
    _pointerIdleTimerScheduled = NO;
    _lastPointerMoveTime = 0;
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(pointerIdleTimerDidFire)
                                               object:nil];
}

// Rather than rescheduling on every move, check when the earliest possible
// idle moment arrives and wait out the rest if the pointer moved since.
- (void)pointerIdleTimerDidFire {
    _pointerIdleTimerScheduled = NO;
    if (_lastPointerMoveTime == 0) {
        // It left, and the delegate already heard.
        return;
    }
    if ([self pressedMouseButtons] != 0 && [self pointerIsInside]) {
        // Still holding the bar. Mouse-up counts as a move, so the idle
        // period starts over when the button is released. A button held
        // down somewhere else doesn't count: the pointer may have left
        // without an exit (onto the window's buttons, or under another
        // window), and the bar shouldn't be kept waiting for it.
        DLog(@"Pointer is idle over the tab bar but a mouse button is down; keep holding");
        [self schedulePointerIdleTimerAfter:PSMTabBarPointerHoldInterval];
        return;
    }
    const NSTimeInterval remaining = _lastPointerMoveTime + PSMTabBarPointerHoldInterval - [self pointerClock];
    if (remaining > 0 && [self pressedMouseButtons] == 0) {
        [self schedulePointerIdleTimerAfter:remaining];
        return;
    }
    DLog(@"Pointer stopped holding the tab bar");
    _lastPointerMoveTime = 0;
    [self notifyDelegatePointerDidRelease];
}

- (void)notifyDelegatePointerDidRelease {
    id delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(tabViewPointerDidReleaseTabBar:)]) {
        [delegate tabViewPointerDidReleaseTabBar:_tabView];
    }
}

- (void)windowDidMove:(NSNotification *)aNotification {
    [self setNeedsDisplay:YES];
}

- (void)windowStatusDidChange:(NSNotification *)notification {
    // hide? must readjust things if I'm not supposed to be showing
    // this block of code only runs when the app launches
    if ([self hideForSingleTab] && ([_cells count] <= 1) && !_awakenedFromNib) {
        // must adjust frames now before display
        NSRect myFrame = [self frame];
        if ([self orientation] == PSMTabBarHorizontalOrientation) {
            if (partnerView) {
                NSRect partnerFrame = [partnerView frame];
                // above or below me?
                if (myFrame.origin.y - 22 > [partnerView frame].origin.y) {
                    // partner is below me
                    [self setFrame:NSMakeRect(myFrame.origin.x, myFrame.origin.y + 21, myFrame.size.width, myFrame.size.height - 21)];
                    [partnerView setFrame:NSMakeRect(partnerFrame.origin.x, partnerFrame.origin.y, partnerFrame.size.width, partnerFrame.size.height + 21)];
                } else {
                    // partner is above me
                    [self setFrame:NSMakeRect(myFrame.origin.x, myFrame.origin.y, myFrame.size.width, myFrame.size.height - 21)];
                    [partnerView setFrame:NSMakeRect(partnerFrame.origin.x, partnerFrame.origin.y - 21, partnerFrame.size.width, partnerFrame.size.height + 21)];
                }
                [partnerView setNeedsDisplay:YES];
                [self setNeedsDisplay:YES];
            } else {
                // for window movement
                NSRect windowFrame = [[self window] frame];
                [[self window] setFrame:NSMakeRect(windowFrame.origin.x, windowFrame.origin.y + 21, windowFrame.size.width, windowFrame.size.height - 21) display:YES];
                [self setFrame:NSMakeRect(myFrame.origin.x, myFrame.origin.y, myFrame.size.width, myFrame.size.height - 21)];
            }
        } else {
            if (partnerView) {
                NSRect partnerFrame = [partnerView frame];
                //to the left or right?
                if (myFrame.origin.x < [partnerView frame].origin.x){
                    // partner is to the left
                    [self setFrame:NSMakeRect(myFrame.origin.x, myFrame.origin.y, 1, myFrame.size.height)];
                    [partnerView setFrame:NSMakeRect(partnerFrame.origin.x - myFrame.size.width + 1, partnerFrame.origin.y, partnerFrame.size.width + myFrame.size.width - 1, partnerFrame.size.height)];
                } else {
                    // partner to the right
                    [self setFrame:NSMakeRect(myFrame.origin.x + myFrame.size.width, myFrame.origin.y, 1, myFrame.size.height)];
                    [partnerView setFrame:NSMakeRect(partnerFrame.origin.x, partnerFrame.origin.y, partnerFrame.size.width + myFrame.size.width, partnerFrame.size.height)];
                }
                _tabBarWidth = myFrame.size.width;
                [partnerView setNeedsDisplay:YES];
                [self setNeedsDisplay:YES];
            } else {
                // for window movement
                NSRect windowFrame = [[self window] frame];
                [[self window] setFrame:NSMakeRect(windowFrame.origin.x + myFrame.size.width - 1, windowFrame.origin.y, windowFrame.size.width - myFrame.size.width + 1, windowFrame.size.height) display:YES];
                [self setFrame:NSMakeRect(myFrame.origin.x, myFrame.origin.y, 1, myFrame.size.height)];
            }
        }

        _isHidden = YES;

        if ([[self delegate] respondsToSelector:@selector(tabView:tabBarDidHide:)]) {
            [[self delegate] tabView:[self tabView] tabBarDidHide:self];
        }
    }

    [self setNeedsDisplay:YES];
     _awakenedFromNib = YES;
    [self update];
}

#pragma mark -
#pragma mark Menu Validation

- (BOOL)validateMenuItem:(NSMenuItem *)sender {
    return [[self delegate] respondsToSelector:@selector(tabView:validateOverflowMenuItem:forTabViewItem:)] ?
        [[self delegate] tabView:[self tabView] validateOverflowMenuItem:sender forTabViewItem:[sender representedObject]] : YES;
}

#pragma mark -
#pragma mark NSTabView Delegate

- (void)tabView:(NSTabView *)aTabView willAddTabViewItem:(NSTabViewItem *)tabViewItem {
    if ([[self delegate] respondsToSelector:@selector(tabView:willAddTabViewItem:)]){
        [[self delegate] tabView:aTabView willAddTabViewItem:tabViewItem];
    }
}

- (void)tabView:(NSTabView *)aTabView willInsertTabViewItem:(NSTabViewItem *)tabViewItem atIndex:(int)anIndex {
    if ([[self delegate] respondsToSelector:@selector(tabView:willInsertTabViewItem:atIndex:)]) {
        [[self delegate] tabView:aTabView willInsertTabViewItem:tabViewItem atIndex:anIndex];
    }
}

- (void)tabView:(NSTabView *)tabView setPreviewedTabViewItem:(NSTabViewItem *)tabViewItem {
    if (_previewedTabViewItem == tabViewItem) {
        return;
    }
    _previewedTabViewItem = tabViewItem;
    [self setNeedsDisplay:YES];
}

- (NSRect)tabBarScreenFrameForTabView:(NSTabView *)tabView {
    if (!self.window || self.isHiddenOrHasHiddenAncestor || NSIsEmptyRect(self.bounds)) {
        return NSZeroRect;
    }
    return [self.window convertRectToScreen:[self convertRect:self.bounds toView:nil]];
}

- (void)tabView:(NSTabView *)tabView closeTabViewItemWithConfirmation:(NSTabViewItem *)tabViewItem {
    [[tabViewItem retain] autorelease];
    if ([[self delegate] respondsToSelector:@selector(tabView:shouldCloseTabViewItem:)] &&
        ![[self delegate] tabView:_tabView shouldCloseTabViewItem:tabViewItem]) {
        return;
    }
    if ([[self delegate] respondsToSelector:@selector(tabView:closeTab:button:)]) {
        [[self delegate] tabView:_tabView closeTab:[tabViewItem identifier] button:0];
    }
}

- (void)drawPreviewedTabOutline {
    NSTabViewItem *item = _previewedTabViewItem;
    if (!item) {
        return;
    }
    for (PSMTabBarCell *cell in [self cells]) {
        if (cell.representedObject != item) {
            continue;
        }
        if (cell.isInOverflowMenu || cell.isCollapsedHidden || cell.isTabGroupChip || NSIsEmptyRect(cell.frame)) {
            return;
        }
        const CGFloat lineWidth = 2;
        NSBezierPath *path = nil;
        if ([_style respondsToSelector:@selector(previewOutlinePathForTabCell:lineWidth:)]) {
            path = [_style previewOutlinePathForTabCell:cell lineWidth:lineWidth];
        }
        if (!path) {
            path = [NSBezierPath bezierPathWithRect:NSInsetRect(cell.frame, lineWidth / 2, lineWidth / 2)];
        }
        path.lineWidth = lineWidth;
        [[NSColor controlAccentColor] set];
        [path stroke];
        return;
    }
}

- (void)tabView:(NSTabView *)aTabView willRemoveTabViewItem:(NSTabViewItem *)tabViewItem {
    if ([[self delegate] respondsToSelector:@selector(tabView:willRemoveTabViewItem:)]) {
        [[self delegate] tabView:aTabView willRemoveTabViewItem:tabViewItem];
    }
}


- (void)tabView:(NSTabView *)aTabView didSelectTabViewItem:(NSTabViewItem *)tabViewItem {
    // here's a weird one - this message is sent before the "aDidChangeNumberOfTabViewItems"
    // message, thus I can end up updating when there are no cells, if no tabs were (yet) present
    // Selecting a tab any other way (a key, a menu, closing the active tab)
    // ends a multiple selection, as a plain click does.
    [self clearTabMultiSelection];
    if ([_cells count] > 0) {
        _keepSelectedTabInView = YES;
        [self update];
    }
    if ([[self delegate] respondsToSelector:@selector(tabView:didSelectTabViewItem:)]) {
        [[self delegate] tabView:aTabView didSelectTabViewItem:tabViewItem];
    }

    NSAccessibilityPostNotification(self, NSAccessibilityValueChangedNotification);
}

- (void)tabView:(NSTabView *)tabView doubleClickTabViewItem:(NSTabViewItem *)tabViewItem fromSelectionToggle:(BOOL)fromSelectionToggle {
}

- (BOOL)tabView:(NSTabView *)aTabView shouldSelectTabViewItem:(NSTabViewItem *)tabViewItem {
    if ([[self delegate] respondsToSelector:@selector(tabView:shouldSelectTabViewItem:)]) {
        return (BOOL)[[self delegate] tabView:aTabView shouldSelectTabViewItem:tabViewItem];
    } else {
        return YES;
    }
}

- (void)tabView:(NSTabView *)aTabView willSelectTabViewItem:(NSTabViewItem *)tabViewItem {
    if ([[self delegate] respondsToSelector:@selector(tabView:willSelectTabViewItem:)]) {
        [[self delegate] tabView:aTabView willSelectTabViewItem:tabViewItem];
    }
}

- (void)tabViewDidChangeNumberOfTabViewItems:(NSTabView *)aTabView {
    // Reconcile in a pure tab-cell world: strip chip cells so the
    // representedObject matching and addTabViewItem:atIndex: (which uses
    // tabView indices) aren't thrown off by non-tab cells. Chips are
    // re-derived from the reconciled tab cells at the end.
    [self removeAllTabGroupChipCells];
    NSArray *tabItems = [_tabView tabViewItems];
    // go through cells, remove any whose representedObjects are not in [tabView tabViewItems]
    NSMutableArray *cellsToRemove = [NSMutableArray array];
    for (PSMTabBarCell *cell in _cells) {
        // A drag's drop slots have no tab. They go too: a tab dropped from
        // another window is added to the tab view while they're in the bar.
        NSTabViewItem *item = [cell representedObject];
        if (!item || ![tabItems containsObject:item]) {
            [cellsToRemove addObject:cell];
        }
    }
    for (PSMTabBarCell *cell in cellsToRemove) {
        NSTabViewItem *item = [cell representedObject];
        if (item) {
            if ([[self delegate] respondsToSelector:@selector(tabView:didCloseTabViewItem:)]) {
                [[self delegate] tabView:aTabView didCloseTabViewItem:item];
            }
            // A tab that leaves (closed, or moved to another window) leaves the
            // multiple selection too, so it is not selected if it comes back.
            [_multiSelection removeItem:item];
        }

        [self removeTabForCell:cell];
    }

    // go through tab view items, add cell for any not present
    NSMutableArray *cellItems = [self representedTabViewItems];
    int i = 0;
    for (NSTabViewItem *item in tabItems) {
        if (![cellItems containsObject:item]) {
            [self addTabViewItem:item atIndex:i];
        }
        i++;
    }

    // Re-derive chip cells now that the tab cells match the tab view.
    [self normalizeTabGroupChipCells];

    // A newly created tab is selected before its cell exists, and its title (hence width) may be set
    // asynchronously afterward. Flag it to be scrolled into view; reallyUpdate: re-checks each layout
    // until the tab settles, and manual scrolling releases the flag.
    _keepSelectedTabInView = YES;
    [self update];

    // pass along for other delegate responses
    if ([[self delegate] respondsToSelector:@selector(tabViewDidChangeNumberOfTabViewItems:)]) {
        [[self delegate] tabViewDidChangeNumberOfTabViewItems:aTabView];
    }
}

- (NSDragOperation)tabView:(NSTabView *)tabView draggingEnteredTabBarForSender:(id<NSDraggingInfo>)tagViewItem {
    return NSDragOperationNone;
}

- (BOOL)tabView:(NSTabView *)tabView shouldAcceptDragFromSender:(id<NSDraggingInfo>)tagViewItem {
    return NO;
}

- (NSTabViewItem *)tabView:(NSTabView *)tabView unknownObjectWasDropped:(id <NSDraggingInfo>)sender {
    return nil;
}

#pragma mark -
#pragma mark Tooltips

- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)userData
{
    // Schedule updating the tooltip window's appearance after it's created
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateTooltipAppearance];
    });

    // A group chip has no tab view item, so the per-tab tooltip (Name/Profile/
    // Command) would read a nil session. Show the group's name instead, or no
    // tooltip if it is unnamed.
    PSMTabBarCell *chip = [self chipForPoint:point];
    if (chip) {
        id<PSMTabGroup> group = [self.tabGroupDataSource tabGroupWithIdentifier:chip.tabGroupIdentifier];
        if ([group respondsToSelector:@selector(toolTip)] && group.toolTip.length > 0) {
            return group.toolTip;
        }
        return group.name.length > 0 ? group.name : @"";
    }

    if ([[self delegate] respondsToSelector:@selector(tabView:toolTipForTabViewItem:)]) {
        return [[self delegate] tabView:[self tabView] toolTipForTabViewItem:[[self cellForPoint:point cellFrame:nil] representedObject]];
    }
    return @"";
}

- (void)updateTooltipAppearance {
    NSAppearance *desiredAppearance = _style.accessoryAppearance;
    if (!desiredAppearance) {
        return;
    }

    // Tooltips just use the system light/dark mode, not that of the view that created them.
    // Since you generally only have one tooltip at a time, go find the one we assume is ours and
    // set its appearance properly.
    for (NSWindow *window in [NSApp windows]) {
        if ([[window className] isEqualToString:@"NSToolTipPanel"]) {
            window.appearance = desiredAppearance;
            break;
        }
    }
}


#pragma mark -
#pragma mark IB Palette

- (NSSize)minimumFrameSizeFromKnobPosition:(int)position {
    return NSMakeSize(100.0, 22.0);
}

- (NSSize)maximumFrameSizeFromKnobPosition:(int)knobPosition {
    return NSMakeSize(10000.0, 22.0);
}

- (void)placeView:(NSRect)newFrame {
    // this is called any time the view is resized in IB
    [self setFrame:newFrame];
    [self update];
}

- (void)changeIdentifier:(id)newIdentifier atIndex:(int)theIndex {
    NSTabViewItem *tabViewItem = [_tabView tabViewItemAtIndex:theIndex];
    assert(tabViewItem);
    for (PSMTabBarCell *cell in _cells) {
        if ([cell representedObject] == tabViewItem) {
            [tabViewItem setIdentifier:newIdentifier];
            return;
        }
    }
    assert(false);
}

#pragma mark -
#pragma mark Convenience

- (PSMTabBarCell *)cellWithIdentifier:(id)identifier {
    for (PSMTabBarCell *cell in _cells) {
        if ([(NSTabViewItem *)cell.representedObject identifier] == identifier) {
            return cell;
        }
    }
    return nil;
}

- (void)setIsProcessing:(BOOL)isProcessing forTabWithIdentifier:(id)identifier {
    PSMTabBarCell *cell = [self cellWithIdentifier:identifier];
    cell.isProcessing = isProcessing;
}

- (void)setProgress:(PSMProgress)progress forTabWithIdentifier:(id)identifier {
    [self setProgress:progress forTabWithIdentifier:identifier syncing:YES];
}

- (void)setProgress:(PSMProgress)progress forTabWithIdentifier:(id)identifier syncing:(BOOL)sync {
    PSMTabBarCell *cell = [self cellWithIdentifier:identifier];
    cell.progress = progress;
    if (sync) {
        [self syncTabProgressBars];
    }
}

- (BOOL)tabIsHiddenInBarWithIdentifier:(id)identifier {
    PSMTabBarCell *cell = [self cellWithIdentifier:identifier];
    // "Hidden in bar" = not drawn: in the overflow menu OR inside a collapsed
    // group. Keying on isInOverflowMenu alone missed a horizontal collapsed member
    // (zero frame, isInOverflowMenu==NO), so its inline progress fallback never
    // fired. A missing cell is treated as drawn (returns NO), as before.
    return cell != nil && ![self cellIsDrawnInBar:cell];
}

- (void)graphicDidChangeForTabWithIdentifier:(id)identifier {
    PSMTabBarCell *cell = [self cellWithIdentifier:identifier];
    [self setNeedsDisplayInRect:cell.frame];
}

- (BOOL)showsRichTabContent {
    id<PSMTabBarControlDelegate> delegate = self.delegate;
    return ([delegate respondsToSelector:@selector(tabViewShowsRichTabContent:)] &&
            [delegate tabViewShowsRichTabContent:self.tabView]);
}

- (void)richContentDidChangeForTabWithIdentifier:(id)identifier {
    PSMTabBarCell *cell = [self cellWithIdentifier:identifier];
    if (!cell) {
        return;
    }
    // Where the indicator and close button go can depend on the rich content.
    // -update: positions the indicator view and the close button's tracking
    // rect. Move them here too, since this change doesn't otherwise cause an
    // update.
    const NSPoint mouseLocation = [self convertPoint:[[self window] pointFromScreenCoords:[NSEvent mouseLocation]]
                                            fromView:nil];
    [cell moveCloseButtonTrackingRectTo:[cell closeButtonRectForFrame:cell.frame]
                                 inView:self
                          mouseLocation:mouseLocation];
    PSMProgressIndicator *indicator = cell.indicator;
    if (indicator.superview == self) {
        const NSRect frame = [cell indicatorRectForFrame:cell.frame];
        if (!NSEqualRects(frame, indicator.frame)) {
            indicator.frame = frame;
            [self clipAccessoriesToScrollRegionRemovingInvisible:NO];
        }
    }
    [self setNeedsDisplayInRect:cell.frame];
}

- (void)setIcon:(NSImage *)icon forTabWithIdentifier:(id)identifier {
    PSMTabBarCell *cell = [self cellWithIdentifier:identifier];
    cell.hasIcon = (icon != nil);
}

- (void)setObjectCount:(NSInteger)objectCount forTabWithIdentifier:(id)identifier {
    PSMTabBarCell *cell = [self cellWithIdentifier:identifier];
    cell.count = objectCount;
}

- (void)initializeStateForCell:(PSMTabBarCell *)cell {
    [[cell indicator] setHidden:YES];
    [cell setHasIcon:NO];
    [cell setCount:0];
}

- (void)bindPropertiesForCell:(PSMTabBarCell *)cell andTabViewItem:(NSTabViewItem *)item {
    // bind my string value to the label on the represented tab
    // cell.title <- item.label
    [cell bind:@"title" toObject:item withKeyPath:@"label" options:nil];
    [_delegate tabView:_tabView updateStateForTabViewItem:item];
}

- (NSMutableArray *)representedTabViewItems {
    NSMutableArray *temp = [NSMutableArray arrayWithCapacity:[_cells count]];
    for (PSMTabBarCell *cell in _cells) {
        if ([cell representedObject]) {
            [temp addObject:[cell representedObject]];
        }
    }
    return temp;
}

// Where a click goes to a cell: its frame, and for a tab indented under a
// section heading, the strip beside it too.
- (NSRect)hitRectForCell:(PSMTabBarCell *)cell {
    NSRect hitRect = [cell frame];
    const CGFloat indent = NSIsEmptyRect(hitRect) ? 0 : [self sectionIndentForCell:cell];
    hitRect.origin.x -= indent;
    hitRect.size.width += indent;
    return hitRect;
}

- (id)cellForPoint:(NSPoint)point
         cellFrame:(NSRectPointer)outFrame {
    if ([self orientation] == PSMTabBarHorizontalOrientation &&
        !NSPointInRect(point, [self genericCellRectWithOverflow:_lainOutWithOverflow])) {
        return nil;
    }

    int i, cnt = [_cells count];
    for (i = 0; i < cnt; i++) {
        PSMTabBarCell *cell = [_cells objectAtIndex:i];

        // Chip cells are not tabs: they're not clickable, draggable, or a
        // drop target, so hit-testing skips them (a click over a chip is
        // treated as "no cell", e.g. so it doesn't suppress window drag).
        // Collapsed members are hidden (zero frame) and must not be hit either.
        if ([cell isTabGroupChip] || [cell isCollapsedHidden]) {
            continue;
        }
        if (NSPointInRect(point, [self hitRectForCell:cell])) {
            if (outFrame) {
                *outFrame = [cell frame];
            }
            return cell;
        }
    }
    return nil;
}

// The last visible tab-or-placeholder cell. Chip cells are not tabs: callers
// use this as a drop target or selection anchor, so a chip (which represents
// no tab view item) must never be returned. Placeholders do count -- during a
// drag the trailing placeholder is the “past the end” drop slot.
- (PSMTabBarCell *)lastVisibleTab
{
    PSMTabBarCell *last = nil;
    for (PSMTabBarCell *cell in _cells) {
        if ([cell isInOverflowMenu]) {
            break;
        }
        if ([cell isTabGroupChip] || [cell isCollapsedHidden]) {
            continue;
        }
        last = cell;
    }
    return last;
}

// Number of visible tab cells. Chip cells are excluded: a window whose sole
// tab is in a one-tab group still has exactly one tab (the solitary-tab
// window-drag conversion keys off this).
- (int)numberOfVisibleTabs
{
    int count = 0;
    for (PSMTabBarCell *cell in _cells) {
        if ([cell isInOverflowMenu]) {
            break;
        }
        // A collapsed member is hidden in the bar but is still a real tab: this
        // count is the structural tab count (it drives the drag's one-placeholder-
        // per-tab distribution and the solitary-tab window-drag gate), NOT the
        // number drawn, so collapsed members must be counted. Only chips (which
        // are not tabs) are excluded.
        if (![cell isTabGroupChip]) {
            count++;
        }
    }
    return count;
}

#pragma mark -
#pragma mark Accessibility

- (NSString*)accessibilityRole {
    return NSAccessibilityTabGroupRole;
}

- (NSArray*)accessibilityChildren {
    NSMutableArray *childElements = [NSMutableArray array];
    for (PSMTabBarCell *cell in _cells) {
        if ([cell isInOverflowMenu]) {
            break;
        }
        if ([cell isTabGroupChip] || [cell isCollapsedHidden]) {
            // Chips represent no tab; collapsed members are off-screen. Either
            // one published here would create a phantom or invisible AX tab.
            // (Collapsed members remain in -accessibilityTabs, the full logical
            // list, exactly like overflowed tabs.)
            continue;
        }
        [childElements addObject:cell.element];
    }
    if (![_overflowPopUpButton isHidden]) {
        [childElements addObject:_overflowPopUpButton];
    }
    if (![_addTabButton isHidden]) {
        [childElements addObject:_addTabButton];
    }
    return childElements;
}

- (NSArray*)accessibilityTabs {
    NSMutableArray *tabElements = [NSMutableArray array];
    for (PSMTabBarCell *cell in _cells) {
        if ([cell isTabGroupChip]) {
            continue;
        }
        [tabElements addObject:cell.element];
    }
    return tabElements;
}

- (id)accessibilityHitTest:(NSPoint)point {
    for (id child in self.accessibilityChildren) {
        if (NSPointInRect(point, [child accessibilityFrame])) {
            return [child accessibilityHitTest:point];
        }
    }
    return self;
}

#pragma mark - iTerm Add On

- (void)setTabColor:(NSColor *)aColor forTabViewItem:(NSTabViewItem *)tabViewItem {
    BOOL updated = NO;

    for (PSMTabBarCell *cell in _cells) {
        if ([cell representedObject] == tabViewItem) {
            if ([cell tabColor] != aColor) {
                updated = YES;
                [cell setTabColor:aColor];
            }
        }
    }

    if (updated) {
        [self update: NO];
    }
}

- (NSColor*)tabColorForTabViewItem:(NSTabViewItem*)tabViewItem {
    for (PSMTabBarCell *cell in _cells) {
        if ([cell representedObject] == tabViewItem) {
            return [cell tabColor];
        }
    }
    return nil;
}

- (void)setTabGroupIdentifiers:(NSArray *)identifiers
               forTabViewItems:(NSArray<NSTabViewItem *> *)tabViewItems {
    [self setTabGroupIdentifiers:identifiers parentIdentifiers:nil forTabViewItems:tabViewItems];
}

- (void)setTabGroupIdentifiers:(NSArray *)identifiers
             parentIdentifiers:(NSArray *)parentIdentifiers
               forTabViewItems:(NSArray<NSTabViewItem *> *)tabViewItems {
    // Match strictly by tab view item: a cell whose item is not listed (or a
    // tab whose cell is absent, e.g. the dragged tab mid-drag) is left alone.
    // Re-derive chips and relayout at most once, however many memberships
    // changed.
    NSMapTable *gidByItem = [NSMapTable mapTableWithKeyOptions:(NSMapTableObjectPointerPersonality |
                                                                NSMapTableStrongMemory)
                                                  valueOptions:NSMapTableStrongMemory];
    NSMapTable *parentByItem = [NSMapTable mapTableWithKeyOptions:(NSMapTableObjectPointerPersonality |
                                                                   NSMapTableStrongMemory)
                                                     valueOptions:NSMapTableStrongMemory];
    const NSUInteger count = MIN(identifiers.count, tabViewItems.count);
    for (NSUInteger i = 0; i < count; i++) {
        [gidByItem setObject:identifiers[i] forKey:tabViewItems[i]];
        if (i < parentIdentifiers.count) {
            [parentByItem setObject:parentIdentifiers[i] forKey:tabViewItems[i]];
        }
    }
    BOOL changed = NO;
    for (PSMTabBarCell *cell in _cells) {
        if ([cell isTabGroupChip] || [cell isPlaceholder]) {
            continue;
        }
        id item = [cell representedObject];
        id value = item ? [gidByItem objectForKey:item] : nil;
        if (!value) {
            continue;
        }
        NSString *gid = [value isKindOfClass:[NSString class]] ? value : nil;
        // gid and parent are nil for a value that is not a string (NSNull
        // stands for no group or no parent). -isEqualToString: is declared nonnull and
        // returns NO for nil, so a nil that passed the pointer test differs.
        if (cell.tabGroupIdentifier != gid &&
            (!gid || ![cell.tabGroupIdentifier isEqualToString:gid])) {
            RLog(@"tabGroup: cell %p group %@ -> %@",
                 cell, cell.tabGroupIdentifier, gid);
            cell.tabGroupIdentifier = gid;
            changed = YES;
        }
        id parentValue = [parentByItem objectForKey:item];
        if (parentValue) {
            NSString *parent = [parentValue isKindOfClass:[NSString class]] ? parentValue : nil;
            if (cell.tabGroupParentIdentifier != parent &&
                (!parent || ![cell.tabGroupParentIdentifier isEqualToString:parent])) {
                RLog(@"tabGroup: cell %p parent group %@ -> %@",
                     cell, cell.tabGroupParentIdentifier, parent);
                cell.tabGroupParentIdentifier = parent;
                changed = YES;
            }
        }
    }
    if (changed) {
        const NSUInteger cellCountBefore = _cells.count;
        [self normalizeTabGroupChipCells];
        if (_cells.count != cellCountBefore) {
            // A chip cell was inserted or removed. Route the relayout through the
            // dedicated collapse animator, which lays out every frame via
            // -_setupCells: so the new/removed chip is positioned correctly
            // throughout and its width tweens in lockstep with the other tabs
            // shrinking/growing. -_animateCells: (the default width animator) shifts
            // origins by accumulated width delta and never repositions a freshly
            // inserted cell, so the chip sits at its seed position for the whole
            // slide and snaps into place only at the end (space opens, then the chip
            // pops in).
            _collapseExpandPending = YES;
        }
        [self update:YES];
    }
}

- (void)setTabGroupCollapsedFlags:(NSArray<NSNumber *> *)flags
                  forTabViewItems:(NSArray<NSTabViewItem *> *)tabViewItems {
    [self setTabGroupCollapsedFlags:flags parentCollapsedFlags:nil forTabViewItems:tabViewItems];
}

- (void)setTabGroupCollapsedFlags:(NSArray<NSNumber *> *)flags
             parentCollapsedFlags:(NSArray<NSNumber *> *)parentFlags
                  forTabViewItems:(NSArray<NSTabViewItem *> *)tabViewItems {
    // Mirror -setTabGroupIdentifiers:forTabViewItems:: match strictly by tab
    // view item and relayout at most once. Collapse doesn't change chip
    // derivation (that depends only on the group identifiers), so no
    // re-normalize; only a sub-group chip's visibility follows its parent.
    NSMapTable *flagByItem = [NSMapTable mapTableWithKeyOptions:(NSMapTableObjectPointerPersonality |
                                                                NSMapTableStrongMemory)
                                                   valueOptions:NSMapTableStrongMemory];
    NSMapTable *parentFlagByItem = [NSMapTable mapTableWithKeyOptions:(NSMapTableObjectPointerPersonality |
                                                                       NSMapTableStrongMemory)
                                                         valueOptions:NSMapTableStrongMemory];
    const NSUInteger count = MIN(flags.count, tabViewItems.count);
    for (NSUInteger i = 0; i < count; i++) {
        [flagByItem setObject:flags[i] forKey:tabViewItems[i]];
        if (i < parentFlags.count) {
            [parentFlagByItem setObject:parentFlags[i] forKey:tabViewItems[i]];
        }
    }
    BOOL changed = NO;
    for (PSMTabBarCell *cell in _cells) {
        if ([cell isTabGroupChip] || [cell isPlaceholder]) {
            continue;
        }
        id item = [cell representedObject];
        NSNumber *value = item ? [flagByItem objectForKey:item] : nil;
        if (!value) {
            continue;
        }
        const BOOL collapsed = value.boolValue;
        if (cell.isCollapsedHidden != collapsed) {
            cell.isCollapsedHidden = collapsed;
            if (collapsed) {
                // Collapsing a group deselects its tabs, so expanding it later
                // doesn't bring back a selection the user can no longer see.
                [_multiSelection removeItem:item];
            }
            changed = YES;
        }
        NSNumber *parentValue = [parentFlagByItem objectForKey:item];
        if (parentValue && cell.isTabGroupParentCollapsed != parentValue.boolValue) {
            cell.isTabGroupParentCollapsed = parentValue.boolValue;
            changed = YES;
        }
    }
    if ([self syncSubgroupChipVisibility]) {
        changed = YES;
    }
    if (changed) {
        // Ask the next horizontal layout to run the dedicated collapse animator.
        // A non-animated caller snaps right after (via -updateWithoutAnimation),
        // cancelling it.
        _collapseExpandPending = YES;
        [self update:YES];
    }
}

// A sub-group's chip is hidden exactly when its parent is collapsed, which the
// sub-group's tab cells record in isTabGroupParentCollapsed. Returns YES if any
// chip changed.
- (BOOL)syncSubgroupChipVisibility {
    BOOL changed = NO;
    for (NSInteger i = 0; i < (NSInteger)_cells.count; i++) {
        PSMTabBarCell *chip = _cells[i];
        if (!chip.isTabGroupChip || chip.tabGroupParentIdentifier.length == 0) {
            continue;
        }
        BOOL hidden = chip.isCollapsedHidden;
        for (NSInteger j = i + 1; j < (NSInteger)_cells.count; j++) {
            PSMTabBarCell *c = _cells[j];
            if (c.isPlaceholder) {
                continue;
            }
            if (!c.isTabGroupChip && [c.tabGroupIdentifier isEqualToString:chip.tabGroupIdentifier]) {
                hidden = c.isTabGroupParentCollapsed;
            }
            break;
        }
        if (hidden != chip.isCollapsedHidden) {
            chip.isCollapsedHidden = hidden;
            changed = YES;
        }
    }
    return changed;
}

// While a group drag image is captured, only the dragged group and its own
// sub-groups are decorated. A dragged sub-group still leaves out its parent.
- (BOOL)tabGroupChipPassesDecorationFilter:(PSMTabBarCell *)chip {
    // A section heading isn't decorated as a group; the bar draws it.
    if ([self sectionHeadingGroupForChip:chip]) {
        return NO;
    }
    NSString *only = self.onlyTabGroupRunDecorationIdentifier;
    if (!only) {
        return YES;
    }
    return ([chip.tabGroupIdentifier isEqualToString:only] ||
            [chip.tabGroupParentIdentifier isEqualToString:only]);
}

// Enumerate each FULLY collapsed tab group: a chip whose following same-group
// members all exist and are all collapsed-hidden. The member count is derived
// from _cells (the members are still there), so no data-source round trip is
// needed. Used by the styles to draw the self-contained collapsed chip.
- (void)enumerateCollapsedTabGroupChipsWithBlock:(void (NS_NOESCAPE ^)(PSMTabBarCell *chip,
                                                                       NSInteger memberCount,
                                                                       NSString *gid))block {
    for (NSInteger i = 0; i < (NSInteger)_cells.count; i++) {
        PSMTabBarCell *chip = _cells[i];
        if (![chip isTabGroupChip] || chip.tabGroupIdentifier.length == 0) {
            continue;
        }
        if (![self tabGroupChipPassesDecorationFilter:chip]) {
            continue;
        }
        // A chip that fell past the fit boundary is marked in-overflow but keeps a
        // stale on-bar frame (its members keep zero-width frames). Drawing its
        // collapsed pill there would ghost near the right edge over the last visible
        // tab and the "..." chevron; the expanded-run enumerator already excludes
        // overflowed groups (its member scan breaks on isInOverflowMenu). Skip a
        // chip that is not drawn in the bar.
        if (![self cellIsDrawnInBar:chip]) {
            continue;
        }
        const PSMTabGroupRun run = [self tabGroupRunAfterChipAtIndex:i];
        // Skip a group whose members are mid-collapse-slide (any still has a
        // width): the run enumeration draws its enclosing outline, and the
        // self-contained chip only takes over once the slide settles and its
        // members are zeroed. Other, settled collapsed groups still draw here.
        if (run.memberCount > 0 && run.allCollapsed && !run.anySized) {
            block(chip, run.memberCount, chip.tabGroupIdentifier);
        }
    }
}

- (nullable NSImage *)attentionImageForTabGroupIdentifier:(NSString *)groupID {
    if (groupID.length == 0) {
        return nil;
    }
    id<PSMTabGroupDataSource> dataSource = self.tabGroupDataSource;
    if (![dataSource respondsToSelector:@selector(tabGroupAttentionImageWithIdentifier:)]) {
        return nil;
    }
    return [dataSource tabGroupAttentionImageWithIdentifier:groupID];
}

- (nullable NSArray<PSMTabRichLine *> *)richLinesForTabGroupIdentifier:(NSString *)groupID {
    if (groupID.length == 0 || ![self collapsedTabGroupChipsShowRichContent]) {
        return nil;
    }
    id<PSMTabGroupDataSource> dataSource = self.tabGroupDataSource;
    if (![dataSource respondsToSelector:@selector(tabGroupRichLinesWithIdentifier:)]) {
        return nil;
    }
    return [dataSource tabGroupRichLinesWithIdentifier:groupID];
}

- (void)tabGroupAttentionDidChangeForIdentifier:(NSString *)groupID {
    if (groupID.length == 0) {
        return;
    }
    for (PSMTabBarCell *cell in _cells) {
        if (cell.isTabGroupChip && [cell.tabGroupIdentifier isEqualToString:groupID]) {
            // Styles draw a collapsed chip a little outside its frame (its
            // outline and drop ring), so redraw a margin around it.
            [self setNeedsDisplayInRect:NSInsetRect(cell.frame, -4, -4)];
            return;
        }
    }
}

// The id of the collapsed group the in-flight drag would join if dropped now, or
// nil. A collapsed group draws no member cells, so the opening-slot affordance is
// invisible; styles use this to highlight the group's chip as the drop target
// instead. Only meaningful while this bar is the drag destination.
- (NSString *)collapsedTabGroupDropTargetIdentifier {
    PSMTabDragAssistant *assistant = [PSMTabDragAssistant sharedDragAssistant];
    if (![assistant isDragging] || [assistant destinationTabBar] != self) {
        return nil;
    }
    return [assistant collapsedGroupJoinTargetIdentifier];
}

// Like NSUnionRect, but a zero-WIDTH rect still contributes its x-position.
// NSUnionRect treats any zero-width/height rect as empty and returns the other
// operand, so unioning two zero-width member rects yields NSZeroRect -- collapsing
// the run's origin to (0,0). During a collapse/expand slide members really are
// zero-width for a frame, so use this to keep the run anchored at their x.
static NSRect PSMRunUnionRect(NSRect a, NSRect b) {
    const CGFloat minX = MIN(NSMinX(a), NSMinX(b));
    const CGFloat maxX = MAX(NSMaxX(a), NSMaxX(b));
    const CGFloat minY = MIN(NSMinY(a), NSMinY(b));
    const CGFloat maxY = MAX(NSMaxY(a), NSMaxY(b));
    return NSMakeRect(minX, minY, maxX - minX, maxY - minY);
}

- (void)enumerateTabGroupRunsWithRect:(NSRect (^)(PSMTabBarCell *))rectForCell
                                block:(void (NS_NOESCAPE ^)(PSMTabBarCell *,
                                                            NSRect,
                                                            PSMTabBarCell *,
                                                            NSString *))block {
    NSArray<PSMTabBarCell *> *cells = [self cells];
    NSRect (^rect)(PSMTabBarCell *) = rectForCell ?: ^NSRect(PSMTabBarCell *c) {
        return c.frame;
    };
    for (NSInteger i = 0; i < (NSInteger)cells.count; i++) {
        PSMTabBarCell *chip = cells[i];
        NSString *gid = chip.tabGroupIdentifier;
        if (![chip isTabGroupChip] || gid.length == 0) {
            continue;
        }
        if (![self tabGroupChipPassesDecorationFilter:chip]) {
            continue;
        }
        NSRect tabsRect = NSZeroRect;
        PSMTabBarCell *firstTab = nil;
        BOOL any = NO;
        if (chip.isCollapsedHidden) {
            // A sub-group chip inside a collapsed parent draws nothing.
            continue;
        }
        for (NSInteger j = i + 1; j < (NSInteger)cells.count; j++) {
            PSMTabBarCell *c = cells[j];
            // A sub-group's chip inside this run belongs to the run's extent
            // (when visible); its tabs follow and are members via their parent.
            if (c.isTabGroupChip && [c.tabGroupParentIdentifier isEqualToString:gid] &&
                !c.isInOverflowMenu) {
                if (!c.isCollapsedHidden && NSWidth(c.frame) > 0) {
                    tabsRect = any ? PSMRunUnionRect(tabsRect, rect(c)) : rect(c);
                    // When the run opens with a sub-group, the parent's
                    // decoration hugs that sub-group's chip as its first cell.
                    if (!firstTab) {
                        firstTab = c;
                    }
                    any = YES;
                }
                continue;
            }
            // A collapsed member is hidden (zero frame): skip it so it never
            // enters the run's rect. A fully-collapsed run then leaves any==NO,
            // so no enclosing pill is drawn (the collapsed chip draws its own).
            // Exception: while a collapse slide runs, a collapsed member still has
            // a (shrinking) width, so keep it in the run and the outline encloses
            // it as it slides shut -- matching expand's growing outline.
            if (c.isHiddenByCollapse) {
                continue;
            }
            // A drag interleaves placeholder cells between real ones; they're
            // transparent to the run, so skip (not break) so the run still
            // spans the group's members and grows to enclose the open drop
            // slot when a tab is dragged into the group. Two slot kinds are
            // unioned explicitly: an "end of group" join slot past the last
            // member, and the dragged member's OWN slot (it carries the
            // group's id; dropping there keeps membership, so the outline
            // must keep enclosing it rather than snapping down at drag start
            // and shrinking only as the slot collapses).
            if (c.isPlaceholder) {
                if ([c isInTabGroup:gid]) {
                    // The dragged member's own slot counts as part of the run
                    // (it can even BE the run, e.g. the first or sole member
                    // is being dragged and no real member precedes it).
                    tabsRect = any ? NSUnionRect(tabsRect, rect(c)) : rect(c);
                    any = YES;
                } else if (any && ([c.joinsTabGroupIdentifier isEqualToString:gid] ||
                                   [c.joinsTabGroupParentIdentifier isEqualToString:gid])) {
                    tabsRect = NSUnionRect(tabsRect, rect(c));
                }
                continue;
            }
            if (c.isTabGroupChip || c.isInOverflowMenu || ![c isInTabGroup:gid]) {
                break;
            }
            tabsRect = any ? PSMRunUnionRect(tabsRect, rect(c)) : rect(c);
            if (!firstTab) {
                firstTab = c;
            }
            any = YES;
        }
        if (any) {
            block(chip, tabsRect, firstTab, gid);
        }
    }
}

- (BOOL)cellPrecedingChipCoversInterGroupGap:(PSMTabBarCell *)chip {
    const NSInteger idx = [_cells indexOfObject:chip];
    if (idx == NSNotFound) {
        return NO;
    }
    for (NSInteger j = idx - 1; j >= 0; j--) {
        PSMTabBarCell *c = _cells[j];
        if (c.isPlaceholder) {
            continue;
        }
        // Previous real cell: a grouped tab -- or a (zero-frame) collapsed member
        // of the group before this one -- already outsets its right edge into the
        // shared gap. A plain (ungrouped) tab or a chip does not cover the gap.
        return !c.isTabGroupChip && c.tabGroupIdentifier.length > 0;
    }
    return NO;  // chip is first in the bar: outset normally
}

// The frame of the first full-size real tab cell in `cells`: skips chips and
// collapsed (zero-frame) members, requiring a nonzero width and height. Used to
// seed a chip's cross-axis and a vertical slide's reference geometry from a
// settled tab (every tab shares the bar's cell size). NSZeroRect if there is none
// (a bar of only collapsed groups). Shared so the "what is a valid reference cell"
// rule lives in one place.
+ (NSRect)firstFullSizeTabCellFrameInCells:(NSArray<PSMTabBarCell *> *)cells {
    for (PSMTabBarCell *c in cells) {
        if (![c isTabGroupChip] && ![c isCollapsedHidden] &&
            NSWidth(c.frame) > 0 && NSHeight(c.frame) > 0) {
            return c.frame;
        }
    }
    return NSZeroRect;
}

- (PSMTabBarCell *)firstNonMemberCellAfterChip:(PSMTabBarCell *)chip
                                       groupID:(NSString *)groupID {
    const NSInteger idx = [_cells indexOfObject:chip];
    if (idx == NSNotFound) {
        return nil;
    }
    for (NSInteger k = idx + 1; k < (NSInteger)_cells.count; k++) {
        PSMTabBarCell *c = _cells[k];
        if (c.isPlaceholder) {
            continue;
        }
        if (![c continuesRunOfTabGroup:groupID]) {
            if (c.isHiddenByCollapse) {
                // Takes no room, as when a tab bar search hides an ungrouped
                // tab, and its stale origin can sit inside the group.
                continue;
            }
            return c;
        }
    }
    return nil;
}

// Rebuild _cells so exactly one chip cell precedes each contiguous run of
// same-group tabs, derived from the tab cells' tabGroupIdentifier. Call
// after any change to the tab set, order, or membership. Idempotent.
- (void)normalizeTabGroupChipCells {
    NSMutableArray<PSMTabBarCell *> *tabCells = [NSMutableArray array];
    if (_displayOrder) {
        // Start from tab view order (see -removeAllTabGroupChipCells), so
        // unlisted cells land in a predictable place.
        NSArray<PSMTabBarCell *> *inTabOrder = _cellsAreInDisplayOrder ? [self tabCells:_cells sortedBy:_tabView.tabViewItems] : _cells;
        [tabCells addObjectsFromArray:[self tabCells:inTabOrder sortedBy:_displayOrder]];
        _cellsAreInDisplayOrder = YES;
    } else if (_cellsAreInDisplayOrder) {
        [tabCells addObjectsFromArray:[self tabCells:_cells sortedBy:_tabView.tabViewItems]];
        _cellsAreInDisplayOrder = NO;
    } else {
        for (PSMTabBarCell *cell in _cells) {
            if (![cell isTabGroupChip]) {
                [tabCells addObject:cell];
            }
        }
    }
    NSArray<PSMTabBarCell *> *normalized =
        [PSMTabBarControl cellsByInsertingTabGroupChipsInto:tabCells controlView:self];
    if ([normalized isEqualToArray:_cells]) {
        return;
    }
    [_cells setArray:normalized];
    // Seed each freshly created chip with a valid frame from its run's first tab
    // (correct height/position), placed just before it. cellsByInserting... makes
    // chips with a zero frame, and an animated relayout only tweaks width, so a
    // draw before the next full layout would otherwise show the chip collapsed to
    // zero height, blinking it.
    const BOOL horizontal = (_orientation == PSMTabBarHorizontalOrientation);
    // A COLLAPSED group's first member is a zero-frame cell, so seeding a chip
    // from it would give the chip a zero cross-axis (height on a horizontal bar)
    // and draw it shifted/degenerate. Take the cross-axis from any real-size cell
    // instead (every tab shares the bar's cell size).
    NSRect reference = [PSMTabBarControl firstFullSizeTabCellFrameInCells:_cells];
    if (NSIsEmptyRect(reference)) {
        // Every real cell is collapsed (a bar of only collapsed groups). Use the
        // standard cell rect for the cross-axis.
        reference = [self genericCellRectWithOverflow:_showAddTabButton];
    }
    for (NSInteger i = 0; i < (NSInteger)_cells.count; i++) {
        PSMTabBarCell *chip = _cells[i];
        if (![chip isTabGroupChip]) {
            continue;
        }
        for (NSInteger j = i + 1; j < (NSInteger)_cells.count; j++) {
            if ([_cells[j] isTabGroupChip]) {
                continue;
            }
            NSRect frame = [_cells[j] frame];
            if (horizontal) {
                frame.origin.y = reference.origin.y;
                frame.size.height = reference.size.height;
                // The chip index `i` is already in hand; use the index-based query
                // so this synchronous seeding pass stays O(cells) instead of the
                // O(cells^2) an -indexOfObject: rescan per chip would reintroduce.
                frame.size.width = [self widthOfTabGroupChipCellAtIndex:i];
                if ([self tabGroupChipSharesTabWidthAtIndex:i]) {
                    frame.size.width = [self settledWidthOfCollapsedTabGroupChipWithWidth:frame.size.width
                                                                                    cells:_cells];
                }
            } else {
                // Not the reference tab's, which may be indented.
                const NSRect row = [self unindentedVerticalRow];
                frame.origin.x = NSMinX(row);
                frame.size.width = NSWidth(row);
                frame.size.height = [self heightOfTabGroupChipCellAtIndex:i];
            }
            [chip setFrame:frame];
            break;
        }
    }
}

// Remove every chip cell from _cells, leaving the tab cells in the order
// they're shown.
- (void)removeTabGroupChipCellsKeepingOrder {
    NSIndexSet *chipIndexes = [_cells indexesOfObjectsPassingTest:^BOOL(PSMTabBarCell *cell, NSUInteger idx, BOOL *stop) {
        return [cell isTabGroupChip];
    }];
    if (chipIndexes.count > 0) {
        [_cells removeObjectsAtIndexes:chipIndexes];
    }
}

// Remove every chip cell from _cells (leaving only tab cells), used before
// tab<->cell index reconciliation runs. That needs cell index == tab index,
// so tab cells go back to tab view order too.
// -normalizeTabGroupChipCells puts them back in display order.
- (void)removeAllTabGroupChipCells {
    [self removeTabGroupChipCellsKeepingOrder];
    if (_cellsAreInDisplayOrder) {
        [_cells setArray:[self tabCells:_cells sortedBy:_tabView.tabViewItems]];
        _cellsAreInDisplayOrder = NO;
    }
}

// Tab cells (not chips) in the order of `items`, followed by any whose items
// aren't listed, in their current order.
- (NSArray<PSMTabBarCell *> *)tabCells:(NSArray<PSMTabBarCell *> *)cells
                              sortedBy:(NSArray<NSTabViewItem *> *)items {
    NSMapTable<NSTabViewItem *, NSNumber *> *positions =
        [NSMapTable mapTableWithKeyOptions:(NSMapTableObjectPointerPersonality | NSMapTableStrongMemory)
                              valueOptions:NSMapTableStrongMemory];
    [items enumerateObjectsUsingBlock:^(NSTabViewItem *item, NSUInteger idx, BOOL *stop) {
        [positions setObject:@(idx) forKey:item];
    }];
    NSMutableArray<PSMTabBarCell *> *tabCells = [NSMutableArray array];
    for (PSMTabBarCell *cell in cells) {
        if (![cell isTabGroupChip]) {
            [tabCells addObject:cell];
        }
    }
    // Unlisted cells sort after listed ones, keeping their current order.
    NSMapTable<PSMTabBarCell *, NSNumber *> *keys =
        [NSMapTable mapTableWithKeyOptions:(NSMapTableObjectPointerPersonality | NSMapTableStrongMemory)
                              valueOptions:NSMapTableStrongMemory];
    [tabCells enumerateObjectsUsingBlock:^(PSMTabBarCell *cell, NSUInteger idx, BOOL *stop) {
        NSNumber *position = cell.representedObject ? [positions objectForKey:cell.representedObject] : nil;
        [keys setObject:@(position ? position.unsignedIntegerValue : items.count + idx) forKey:cell];
    }];
    return [tabCells sortedArrayUsingComparator:^NSComparisonResult(PSMTabBarCell *lhs, PSMTabBarCell *rhs) {
        return [[keys objectForKey:lhs] compare:[keys objectForKey:rhs]];
    }];
}

- (void)setDisplayOrder:(NSArray<NSTabViewItem *> *)displayOrder {
    // _displayOrder is nil until an order is first set. -isEqualToArray: is declared nonnull
    // and returns NO for nil.
    if (displayOrder == _displayOrder ||
        (_displayOrder && [displayOrder isEqualToArray:_displayOrder])) {
        return;
    }
    DLog(@"Display order changes to %@", displayOrder);
    [_displayOrder release];
    _displayOrder = [displayOrder copy];
    [self removeAllTabGroupChipCells];
    [self normalizeTabGroupChipCells];
    [self update:NO];
}

- (void)setIsPinned:(BOOL)pinned forTabViewItem:(NSTabViewItem *)tabViewItem {
    BOOL updated = NO;

    for (PSMTabBarCell *cell in _cells) {
        if ([cell representedObject] == tabViewItem) {
            if ([cell isPinned] != pinned) {
                updated = YES;
                [cell setIsPinned:pinned];
            }
        }
    }

    if (updated) {
        [self update:YES];
    }
}

- (BOOL)isPinnedForTabViewItem:(NSTabViewItem *)tabViewItem {
    for (PSMTabBarCell *cell in _cells) {
        if ([cell representedObject] == tabViewItem) {
            return [cell isPinned];
        }
    }
    return NO;
}

- (void)modifierChanged:(NSNotification *)aNotification {
    NSUInteger mask = ([[[aNotification userInfo] objectForKey:kPSMTabModifierKey] unsignedIntegerValue]);
    if (mask == NSUIntegerMax) {
        mask = 0;
    }
    [self setModifier:mask];
}

- (NSString*)_modifierString {
    NSString *str = @"";
    if (_modifier & NSEventModifierFlagCommand) {
        str = [NSString stringWithFormat:@"⌘%@", str];
    }
    if (_modifier & NSEventModifierFlagShift) {
        str = [NSString stringWithFormat:@"⇧%@", str];
    }
    if (_modifier & NSEventModifierFlagOption) {
        str = [NSString stringWithFormat:@"⌥%@", str];
    }
    if (_modifier & NSEventModifierFlagControl) {
        str = [NSString stringWithFormat:@"^%@", str];
    }
    return str;
}

- (void)setModifier:(NSUInteger)mask {
    _modifier = mask;
    NSString *str = [self _modifierString];

    for (PSMTabBarCell *cell in _cells) {
        [cell setModifierString:str];
    }
    [self setNeedsDisplay:YES];
}

- (void)fillPath:(NSBezierPath*)path {
  [_style fillPath:path];
}

- (NSColor *)accessoryTextColor {
    return [_style accessoryTextColor] ?: [NSColor blackColor];
}

- (BOOL)shouldShowActivityIndicators {
    if ([self.delegate respondsToSelector:@selector(tabViewShouldShowActivityIndicators:)]) {
        return [self.delegate tabViewShouldShowActivityIndicators:_tabView];
    }
    return YES;
}

- (void)updateActivityIndicators {
    const BOOL hidden = ![self shouldShowActivityIndicators];
    if (hidden == _activityIndicatorsHidden) {
        return;
    }
    _activityIndicatorsHidden = hidden;
    for (PSMTabBarCell *cell in _cells) {
        [cell updateIndicators];
    }
    [self update:NO];
}

- (void)setTabsHaveCloseButtons:(BOOL)tabsHaveCloseButtons {
    _hasCloseButton = tabsHaveCloseButtons;

    for (PSMTabBarCell *cell in _cells) {
        [cell setHasCloseButton:tabsHaveCloseButtons];
    }
}

- (void)moveTabAtIndex:(NSInteger)sourceIndex toTabBar:(PSMTabBarControl *)destinationTabBar atIndex:(NSInteger)destinationIndex {
    assert(destinationTabBar != self);
    // sourceIndex/destinationIndex are tab indices. Chip cells make _cells no
    // longer 1:1 with tabs, so strip them from both bars, do the move in
    // pure tab-index space, then re-derive the chips.
    [self removeAllTabGroupChipCells];
    [destinationTabBar removeAllTabGroupChipCells];
    PSMTabBarCell *movingCell = _cells[sourceIndex];
    [destinationTabBar.cells insertObject:movingCell atIndex:destinationIndex];
    [movingCell setControlView:destinationTabBar];

    // Remove the tracking rects and bindings registered on the old tab.
    [movingCell removeCloseButtonTrackingRectFrom:self];
    [movingCell removeCellTrackingRectFrom:self];
    [self removeTabForCell:movingCell];

    if ([self.delegate respondsToSelector:@selector(tabView:willDropTabViewItem:inTabBar:)]) {
        [self.delegate tabView:self.tabView
           willDropTabViewItem:movingCell.representedObject
                      inTabBar:destinationTabBar];
    }

    [self.tabView removeTabViewItem:[movingCell representedObject]];
    [[destinationTabBar tabView] insertTabViewItem:[movingCell representedObject] atIndex:destinationIndex];

    // Rebind the cell to the new control.
    [destinationTabBar initializeStateForCell:movingCell];
    [destinationTabBar bindPropertiesForCell:movingCell andTabViewItem:[movingCell representedObject]];

    // Select the newly moved item in the destination tab view.
    [[destinationTabBar tabView] selectTabViewItem:[movingCell representedObject]];

    if ([self.delegate respondsToSelector:@selector(tabView:didDropTabViewItem:inTabBar:joiningGroupWithID:)]) {
        [self.delegate tabView:self.tabView
            didDropTabViewItem:movingCell.representedObject
                      inTabBar:destinationTabBar
            joiningGroupWithID:nil];
    }
    if ([self.tabView numberOfTabViewItems] == 0 &&
        [self.delegate respondsToSelector:@selector(tabView:closeWindowForLastTabViewItem:)]) {
        [self.delegate tabView:self.tabView closeWindowForLastTabViewItem:[movingCell representedObject]];
    }
    // Re-derive chip cells now that both bars' tab runs have settled.
    [self normalizeTabGroupChipCells];
    [self update];
    [destinationTabBar normalizeTabGroupChipCells];
    [destinationTabBar update];
}

- (void)setNeedsUpdate:(BOOL)needsUpdate {
    [self setNeedsUpdate:needsUpdate animate:NO];
}

- (void)setNeedsUpdate:(BOOL)needsUpdate animate:(BOOL)animate {
    _needsUpdateAnimate = _needsUpdateAnimate && animate;
    if (_needsUpdate == needsUpdate) {
        return;
    }
    if (!needsUpdate) {
        _needsUpdate = NO;
        return;
    }
    _needsUpdate = YES;
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf updateIfNeeded];
    });
}

- (void)updateIfNeeded {
    if (!_needsUpdate) {
        return;
    }
    [self setNeedsUpdate:_needsUpdateAnimate];
    [self update];
}


#pragma mark - NSDraggingSource

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    switch (context) {
        case NSDraggingContextWithinApplication:
            return NSDragOperationEvery;

        case NSDraggingContextOutsideApplication:
        default:
            return NSDragOperationNone;
    }
}

#pragma mark - PSMProgressIndicatorDelegate

- (void)progressIndicatorNeedsUpdate {
    [self setNeedsUpdate:YES];
}

@end
