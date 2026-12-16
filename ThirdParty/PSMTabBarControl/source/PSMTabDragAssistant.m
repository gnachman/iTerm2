//
//  PSMTabDragAssistant.m
//  PSMTabBarControl
//
//  Created by John Pannell on 4/10/06.
//  Copyright 2006 Positive Spin Media. All rights reserved.
//

#import "PSMTabDragAssistant.h"

#import "DebugLogging.h"
#import "PSMTabBarCell.h"
#import "PSMTabStyle.h"
#import "PSMTabDragWindow.h"
#import <os/signpost.h>
#import <sys/time.h>

NSString *const PSMTabDragIsGroupPasteboardType = @"com.iterm2.psm.tabgroup";
NSString *const PSMTabDragIsSelectionPasteboardType = @"com.iterm2.psm.tabselection";

#if PSM_DEBUG_DRAG_PERFORMANCE
static os_log_t PSMTabDragLog(void) {
    static os_log_t log;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        log = os_log_create("com.iterm2.tabdrag", "animation");
    });
    return log;
}
#endif

@interface PSMTabDragAssistant()
@property (nonatomic, retain) PSMTabBarControl *sourceTabBar;
@property (nonatomic, retain) PSMTabBarControl *destinationTabBar;
@property (nonatomic, retain) PSMTabBarCell *draggedCell;
@property (nonatomic) int draggedCellIndex;   // for snap back
@property (nonatomic) BOOL isDragging;
@property (nonatomic) NSPoint currentMouseLoc;
@property (nonatomic, retain) PSMTabBarCell *targetCell;

// While the last tab in a window is being dragged, the window is hidden so
// that you can drop the tab on targets beneath the window. Setting the
// window's alpha to 0 is not sufficient to allow this, unfortunately. So we
// orderOut: the window temporarily until the drag operation is complete and
// then order it back in. This property remembers the window and keeps a
// reference to it.
@property (nonatomic, retain) NSWindow *temporarilyHiddenWindow;

// Mid-drag group-chip helpers (defined below; declared here so the earlier
// -calculateDragAnimationForTabBar: can call them without an implicit warning).
- (void)reinsertDragChipsInTabBar:(PSMTabBarControl *)control;
- (PSMTabBarCell *)nonChipNeighborInCells:(NSArray *)cells
                                  atIndex:(NSInteger)index
                                direction:(NSInteger)direction;
- (PSMTabBarCell *)dropTargetForUnhitPoint:(NSPoint)point
                                 inControl:(PSMTabBarControl *)control
                                     cells:(NSArray *)cells;
@end

@implementation PSMTabDragAssistant {
    PSMTabBarControl *_destinationTabBar;
    NSMutableSet *_participatingTabBars;

    // A window that shows the tab while it's being dragged.
    PSMTabDragWindow *_dragTabWindow;

    // A window that shows a ghost pane while a tab is being dragged out of its tab bar
    PSMTabDragWindow *_dragViewWindow;
    NSSize _dragWindowOffset;
    NSTimer *_fadeTimer;

    // Animation
    NSTimer *_animationTimer;
    NSMutableArray *_sineCurveWidths;
    NSPoint _currentMouseLoc;
    PSMTabBarCell *_targetCell;
    NSSize _dragTabOffset;

    // Group drag: when a whole tab group is dragged by its chip, the drag runs
    // through the same placeholder/animation/session path as a single tab, but
    // the dragged unit is the group's block: one wide placeholder stands in for
    // the chip + member cells. _draggedGroupID is nil for a normal single-tab
    // drag. _draggedGroupMembers are the group's member tab cells (draggedCell is
    // members.firstObject); held so the drop can restore them to the source bar.
    NSString *_draggedGroupID;
    // The dragged group's parent when it is a sub-group (it may then be dropped
    // inside its parent's run), else nil.
    NSString *_draggedGroupParentID;
    // Whether the dragged group may be dropped inside another group to become
    // its sub-group (it has no sub-groups of its own).
    BOOL _draggedGroupCanNest;
    NSArray<PSMTabBarCell *> *_draggedGroupMembers;

    // Selection drag: the tabs of a multiple selection dragged together. It
    // runs as a group drag with no group: _draggedGroupMembers holds the
    // selected cells in bar order, and draggedCell is the one the drag began
    // on. They need not be next to each other, so each one's tab index before
    // the drag (ascending, chips not counted) is kept to put it back.
    BOOL _draggingSelection;
    NSArray<NSNumber *> *_draggedSelectionIndexes;
    // The source's tab on show when a selection drag began, if it is one of the
    // dragged tabs. The source bar shows another tab while the drag is out of
    // it, so this one is shown again before the tabs move (which keeps it on
    // show where they land) or snap back.
    NSTabViewItem *_draggedSelectionShownItem;
    // Where the drag image's leading corner was in the source bar. The dragged
    // cell isn't at the image's start, so the tear-off preview places the
    // image from here.
    NSPoint _dragImageOriginInSourceBar;

    // Where the mouse was when -slotInGapAroundPlaceholder:... last chose a slot
    // in a gap with several join slots. The choice holds until the mouse moves,
    // because the slots open at slightly different places and a relayout alone
    // would otherwise flip it back and forth under a still mouse.
    NSPoint _gapChoiceMouse;
    BOOL _haveGapChoiceMouse;

    // While the cursor is over a COLLAPSED group's chip during a single-tab drag,
    // the id of that group. It drives the chip highlight and the join-on-drop
    // regardless of which side of the midpoint the cursor is on -- the midpoint
    // only decides whether the group visually slides yet (see the chip-hover
    // handling in -calculateDragAnimationForTabBar:). Recomputed every tick; nil
    // when not over a collapsed chip.
    NSString *_collapsedGroupJoinTargetID;

    // The along-axis mouse location when the collapsed-group drop target was last
    // recomputed. Used only to tell whether the mouse has paused (moved < ~0.5pt
    // since): the between/before gap opens on that pause and then stays open while
    // the same slot remains the target (see _collapsedOpenSlotTarget). The target
    // itself no longer freezes at a steady mouse -- the settled-origin hit-test keeps
    // the pill-under-cursor stable -- so this is a gap-open signal only.
    // NSNotFound.x marks "unset".
    NSPoint _collapsedDragLastTargetMouseLoc;

    // Debounce for WHICH collapsed pill (if any) the cursor is over. The pill frames
    // can be repositioned BETWEEN drag ticks (the displayed/settled layout is stable,
    // but the frame the hit-test reads is transiently shifted for a single tick),
    // which for one frame flips the pill under the cursor to a neighbor -- or off all
    // pills entirely. The former blips the join highlight to the wrong pill; the
    // latter recomputes a POSITIONAL target, opening a drop slot before the group
    // that shoves the whole run sideways and snaps back (the visible "jitter"). So
    // any CHANGE to the pill under the cursor -- to a different pill OR to none -- is
    // held for one tick and only applied once seen for TWO consecutive ticks.
    // _committedChipGid is the pill we are acting on (nil = acting on "no pill").
    // _pendingChipGid + _chipChangePending track a candidate change seen once
    // (_pendingChipGid nil with _chipChangePending YES means "pending no pill").
    NSString *_committedChipGid;
    NSString *_pendingChipGid;
    BOOL _chipChangePending;

    // Whether the collapsed-adjacent between/before drop slot may open this tick. A
    // drop slot beside a collapsed run (the "between two groups" or "drop before the
    // group" slot) must stay closed while the cursor is SWEEPING -- an opening gap
    // there shoves the pill run and snaps back (the field jitter) -- but SHOULD open
    // once the cursor settles in that zone, to show where the tab will land.
    // (Front/end join-detector slots never open regardless: a collapsed group signals
    // a join by highlighting its chip.)
    //
    // The open decision is keyed to the TARGET's identity, not to mouse stillness: a
    // hard threshold on mouse motion is wrong in both directions -- sub-pixel tremor
    // toggles it (jitter) and a slow deliberate move across the threshold toggles it
    // (stutter). Instead the gap OPENS when the mouse pauses (steady) over an openable
    // target, and then STAYS open as long as that SAME target cell remains the target
    // -- so a slow move within the zone holds it open, tremor holds it open, and a
    // fast sweep-through (which never pauses) never opens it (no run-away).
    // _collapsedOpenSlotTarget is the cell currently latched open (nil = none);
    // unretained, cleared in finishDrag and only ever compared by pointer against the
    // live cells, never dereferenced stale. Both are destination-only state that must
    // persist across ticks; a non-destination bar's per-frame tick must NOT reset
    // them (see -calculateDragAnimationForTabBar:).
    BOOL _collapsedDropSettled;
    PSMTabBarCell *_collapsedOpenSlotTarget;

    // Drag auto-scroll for a SCROLLABLE destination bar: when the targeted
    // drop slot opens past the visible viewport, the animation walk shifts
    // this bar's cells left by _dragScrollNudge so the slot is revealed
    // (grown until the slot's trailing edge is inside the viewport; sticky
    // for the rest of the hover; reset when the bar stops being a drag
    // destination). Purely drag-transient: the bar's real _scrollOffset is
    // never touched. Unretained; the participating set retains the bar.
    PSMTabBarControl *_dragScrollBar;
    CGFloat _dragScrollNudge;

    // The drag window stays at its initial position along the cross-axis
    // (Y for horizontal tab bars, X for vertical) until movement exceeds a threshold.
    NSPoint _initialDragWindowOrigin;
    BOOL _dragThresholdExceeded;
    BOOL _dragWindowOriginInitialized;

    // Until the threshold is exceeded the drag is locked to its source tab bar: it
    // can only reorder, wherever it is released. Off when the source has one tab,
    // since there is nothing to reorder.
    BOOL _dragCanLockToSourceTabBar;

    // AppKit reported the pointer leaving the source tab bar while the drag was
    // locked to it. The exit is replayed when the drag unlocks.
    BOOL _deferredSourceTabBarExit;
    // Not retained; compared only. See -setRefusingTabBar:.
    PSMTabBarControl *_refusingTabBar;
    // The not-allowed cursor is up because a bar refuses the drag.
    BOOL _showingNotAllowedCursor;

    NSPoint _lastPolledMouseLocation;

#if PSM_DEBUG_DRAG_PERFORMANCE
    // Performance instrumentation: track timer fire times over the last 5 seconds.
    NSMutableArray<NSNumber *> *_timerFireTimes;

    int _pollingEventCount;
    CFAbsoluteTime _pollingFirstEventTime;
    CFAbsoluteTime _pollingLastEventTime;
    // Timestamp overlay window for debugging
    NSWindow *_timestampWindow;
    NSTextField *_timestampLabel;
#endif
}

#pragma mark -
#pragma mark Creation/Destruction

+ (PSMTabDragAssistant *)sharedDragAssistant {
    static dispatch_once_t onceToken;
    static PSMTabDragAssistant *sharedDragAssistant = nil;
    dispatch_once(&onceToken, ^{
        sharedDragAssistant = [[PSMTabDragAssistant alloc] init];
    });
    return sharedDragAssistant;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _participatingTabBars = [[NSMutableSet alloc] init];
        _sineCurveWidths = [[NSMutableArray alloc] initWithCapacity:kPSMTabDragAnimationSteps];
        // The "unset" sentinel for the steadiness baseline. Without this the ivar is
        // zero-initialized to (0,0) on the FIRST drag (before any finishDrag has
        // seeded it), so mouseSteady would compare against (0,0) and could spuriously
        // report "steady" for a cursor near along-axis 0 on the very first tick.
        _collapsedDragLastTargetMouseLoc = NSMakePoint(NSNotFound, 0);
#if PSM_DEBUG_DRAG_PERFORMANCE
        _timerFireTimes = [[NSMutableArray alloc] init];
#endif
    }

    return self;
}

- (NSRect)dragTabWindowFrame {
    if (!_dragTabWindow) {
        return NSZeroRect;
    }
    return [_dragTabWindow frame];
}

- (id<PSMTabDragSessionDriver>)dragSessionDriver {
    if (!_dragSessionDriver) {
        _dragSessionDriver = [[PSMAppKitTabDragSessionDriver alloc] init];
    }
    return _dragSessionDriver;
}

- (void)dealloc {
    [_dragSessionDriver stopMouseTracking];
    [_dragSessionDriver release];
    [_sourceTabBar release];
    [_destinationTabBar release];
    [_participatingTabBars release];
    [_draggedCell release];
    [_animationTimer release];
    [_sineCurveWidths release];
    [_targetCell release];
    [_draggedGroupID release];
    [_draggedGroupParentID release];
    [_draggedGroupMembers release];
    [_draggedSelectionIndexes release];
    [_draggedSelectionShownItem release];
    [_temporarilyHiddenWindow release];
#if PSM_DEBUG_DRAG_PERFORMANCE
    [_timerFireTimes release];
#endif
    [super dealloc];
}

// YES if `item` is the tab currently being dragged out, or (for a group drag)
// one of the group's members. Used to decide whether a drag's source window
// needs to move its selection off a leaving tab.
- (BOOL)isDraggingTabViewItem:(NSTabViewItem *)item {
    if (item == nil) {
        return NO;
    }
    if ([[self draggedCell] representedObject] == item) {
        return YES;
    }
    for (PSMTabBarCell *member in _draggedGroupMembers) {
        if ([member representedObject] == item) {
            return YES;
        }
    }
    return NO;
}

#pragma mark -
#pragma mark Functionality

- (void)addSineCurveWidthsWithOrientation:(PSMTabBarOrientation)orientation size:(NSSize)size {
    // Use a cosine-based curve where width[i] + width[N-i] = cellWidth.
    // This ensures that when one placeholder shrinks and another grows during a target change,
    // the total width remains constant, preventing tabs from stuttering/shifting.
    const int cellWidth = (orientation == PSMTabBarHorizontalOrientation) ? (int)size.width : (int)size.height;
    const int steps = kPSMTabDragAnimationSteps;
    for (int i = 0; i < steps; i++) {
        // Formula: cellWidth * (1 - cos(π * i / (steps-1))) / 2
        // This gives 0 at i=0, cellWidth at i=steps-1, and width[i] + width[steps-1-i] = cellWidth
        const double fraction = (1.0 - cos(PI * (double)i / (double)(steps - 1))) / 2.0;
        const int thisWidth = (int)round(cellWidth * fraction);
        [_sineCurveWidths addObject:@(thisWidth)];
    }
}

- (CGFloat)dragScrollNudgeForTabBar:(PSMTabBarControl *)tabBar {
    return (tabBar == _dragScrollBar) ? _dragScrollNudge : 0;
}

// Ratio between the dragged unit's on-drop extent in `control` and its extent
// in the source bar (which sized the sine animation table). A FOREIGN bar's
// drop slots open at the size the unit will actually occupy there: dragging a
// group from a wide window to a narrow stretch-to-fit one must not punch a
// wide-window-sized hole in the narrow bar. The source bar keeps 1.0 (the
// unit returns there at its own size on cancel).
- (CGFloat)dropSlotScaleForTabBar:(PSMTabBarControl *)control {
    if (control == [self sourceTabBar] ||
        [control orientation] != PSMTabBarHorizontalOrientation) {
        return 1.0;
    }
    const CGFloat sourceExtent =
        (_sineCurveWidths.count > 0) ? [[_sineCurveWidths lastObject] floatValue] : 0;
    if (sourceExtent <= 0) {
        return 1.0;
    }
    const NSInteger tabCount = (_draggedGroupMembers.count > 0)
        ? (NSInteger)_draggedGroupMembers.count
        : 1;
    CGFloat chipWidth = 0;
    if (_draggedGroupID.length > 0) {
        NSString *name =
            [[[[self sourceTabBar] tabGroupDataSource] tabGroupWithIdentifier:_draggedGroupID] name] ?: @"";
        chipWidth = [control chipCellWidthForGroupName:name];
    }
    const CGFloat destExtent = [control expectedDropExtentForIncomingTabCount:tabCount
                                                                    chipWidth:chipWidth];
    if (destExtent <= 0) {
        return 1.0;
    }
    return destExtent / sourceExtent;
}

- (void)startAnimation {
#if PSM_DEBUG_DRAG_PERFORMANCE
    NSLog(@"[PSMTabDrag] Starting animation timer at 30 FPS");
    [_timerFireTimes removeAllObjects];
#endif
    // The timer must run in the event-tracking mode: during an active
    // NSDraggingSession the main run loop sits in that mode, and a timer
    // scheduled only for the default mode starves. Drop slots then advance
    // only during stray default-mode excursions (a short burst right after
    // entering a bar) and freeze while the user aims -- the gap in another
    // window's bar never visibly opens even though the target is correct.
    _animationTimer = [NSTimer timerWithTimeInterval:1.0 / 30.0
                                              target:self
                                            selector:@selector(animateDrag:)
                                            userInfo:nil
                                             repeats:YES];
    [[NSRunLoop currentRunLoop] addTimer:_animationTimer forMode:NSRunLoopCommonModes];
    [[NSRunLoop currentRunLoop] addTimer:_animationTimer forMode:NSEventTrackingRunLoopMode];
}

- (CGFloat)height {
    if (self.sourceTabBar) {
        return self.sourceTabBar.height;
    } else if (self.destinationTabBar) {
        return self.destinationTabBar.height;
    } else {
        return 24;
    }
}

- (void)startAnimationWithOrientation:(PSMTabBarOrientation)orientation width:(CGFloat)width {
    if (_sineCurveWidths.count == 0) {
        [self addSineCurveWidthsWithOrientation:orientation
                                           size:NSMakeSize(width, self.height)];
    }
    [self startAnimation];
}

- (void)startDraggingCell:(PSMTabBarCell *)cell
               fromTabBar:(PSMTabBarControl *)control
       withMouseDownEvent:(NSEvent *)event {
    _refusingTabBar = nil;
    [self setIsDragging:YES];
    [self setSourceTabBar:control];
    [self setDestinationTabBar:control];
    [_participatingTabBars addObject:control];
    [self setDraggedCell:cell];
    // _draggedCellIndex and everything downstream run in a pure tab-cell world
    // (chips are re-derived in -finishDrag). Compute that index as the cell's
    // position among the non-chip cells WITHOUT stripping chips from _cells
    // here: stripping now and reinserting later in -distributePlaceholders...
    // leaves a window where a synchronous redraw (e.g. -dragImage's
    // cacheDisplayInRect:) draws the bar with the chip missing, flickering it.
    // -distributePlaceholders... strips and re-derives chips atomically.
    NSArray *startCells = [control cells];
    const NSInteger rawIndex = [startCells indexOfObject:cell];
    [self setDraggedCellIndex:(int)[PSMTabBarControl tabIndexForCellIndex:rawIndex
                                                                  inCells:startCells]];

    NSRect cellFrame = [cell frame];
    // list of widths for animation
    [self addSineCurveWidthsWithOrientation:[control orientation] size:cellFrame.size];

    // hide UI buttons
    [[control overflowPopUpButton] setHidden:YES];
    [[control addTabButton] setHidden:YES];

    [[NSCursor closedHandCursor] set];

    // The plain-tab drag image must not include the group run decoration (chip +
    // enclosing outline) the bar draws over grouped tabs. Suppress it just for the
    // offscreen capture; the live bar keeps its decoration so groups stay visible
    // as drop targets during the drag.
    [control setSuppressTabGroupRunDecoration:YES];
    NSImage *dragImage = [cell dragImage];
    [control setSuppressTabGroupRunDecoration:NO];
    [[cell indicator] removeFromSuperview];
    [self distributePlaceholdersInTabBar:control withDraggedCell:cell];

    // Set the initial mouse location so the first animation frame can correctly
    // track the target cell.
    [self setCurrentMouseLoc:[control convertPoint:[event locationInWindow] fromView:nil]];

    if ([control isFlipped]) {
        cellFrame.origin.y += cellFrame.size.height;
    }
    [cell setHighlighted:NO];
    // Lay the cells out once synchronously before the first draw. The animation
    // timer's first tick is ~1/30s away, and until then the bar would draw the
    // reinserted chip at the stale origin it inherited from its neighbor, making
    // it appear to jump/blink at drag start. Doing it now positions the chip
    // (and everything else) correctly for the very first frame.
    [self calculateDragAnimationForTabBar:control];
    [control setNeedsDisplay:YES];
    [self startAnimation];

    [[NSNotificationCenter defaultCenter] postNotificationName:PSMTabDragDidBeginNotification
                                                        object:nil];

    [self beginDragSessionForControl:control
                                cell:cell
                               image:dragImage
                      mouseDownEvent:event
                           cellFrame:cellFrame];
}

// Shared tail of a drag start (single tab or whole group): builds the floating
// drag window, computes _dragTabOffset, begins the AppKit dragging session, and
// starts the drag driver's pointer polling. `cellFrame` is the dragged unit's frame
// already adjusted for a flipped bar.
- (void)beginDragSessionForControl:(PSMTabBarControl *)control
                              cell:(PSMTabBarCell *)cell
                             image:(NSImage *)dragImage
                    mouseDownEvent:(NSEvent *)event
                         cellFrame:(NSRect)cellFrame {
    // Retain the control in case the drag operation causes the control to be released
    [control retain];

    _dragCanLockToSourceTabBar = [[control tabView] numberOfTabViewItems] > 1;
    _deferredSourceTabBarExit = NO;

    NSPasteboardItem *pbItem = [[[NSPasteboardItem alloc] init] autorelease];
    [pbItem setString:[@([[control cells] indexOfObject:cell]) stringValue]
              forType:@"com.iterm2.psm.controlitem"];
    // Mark whole-group and selection drags so a drop target can tell them
    // apart from a single tab by inspecting the pasteboard, without reaching
    // into this assistant.
    if (_draggedGroupID != nil) {
        [pbItem setString:_draggedGroupID forType:PSMTabDragIsGroupPasteboardType];
    }
    if (_draggingSelection) {
        [pbItem setString:[@(_draggedGroupMembers.count) stringValue]
                  forType:PSMTabDragIsSelectionPasteboardType];
    }

    NSImage *imageToDrag;
    NSRect draggingRect;

    _dragTabWindow = [[PSMTabDragWindow dragWindowWithTabBarCell:cell
                                                           image:dragImage
                                                       styleMask:NSWindowStyleMaskBorderless] retain];
    [_dragTabWindow setAlphaValue:kPSMTabDragWindowAlpha];
    [_dragTabWindow orderFront:nil];

    cellFrame.origin.y -= cellFrame.size.height;

    imageToDrag = [[[NSImage alloc] initWithSize:NSMakeSize(1, 1)] autorelease];
    draggingRect = NSMakeRect(cellFrame.origin.x,
                              cellFrame.origin.y,
                              1,
                              1);

    NSDraggingItem *dragItem = [[[NSDraggingItem alloc] initWithPasteboardWriter:pbItem] autorelease];
    [dragItem setDraggingFrame:draggingRect contents:imageToDrag];
    NSPoint windowCoord = event.locationInWindow;
    NSPoint cellOriginInWindow = [control convertPoint:cellFrame.origin toView:nil];
    _dragTabOffset = NSMakeSize(windowCoord.x - cellOriginInWindow.x,
                                windowCoord.y - cellOriginInWindow.y);
    [self.dragSessionDriver startDragSessionWithItems:@[ dragItem ]
                                                event:event
                                             inTabBar:control];

    // Set up high-frequency polling timer to track mouse position during drag
    // This bypasses the throttled NSDraggingSession callbacks
#if PSM_DEBUG_DRAG_PERFORMANCE
    _pollingEventCount = 0;
    _pollingFirstEventTime = 0;
    _pollingLastEventTime = 0;
#endif
    _lastPolledMouseLocation = NSZeroPoint;

    // Ask the driver for display-synchronized pointer updates.
#if PSM_DEBUG_DRAG_PERFORMANCE
    NSLog(@"[PSMTabDrag] Starting mouse tracking");
#endif
    // __block, so the block does not retain self: self owns the driver, the
    // driver owns this handler. Tracking never outlives the assistant (a
    // singleton), and -stopMouseTracking drops the handler.
    __block __typeof(self) unretainedSelf = self;
    [self.dragSessionDriver startMouseTrackingWithHandler:^{
        [unretainedSelf displayLinkDidFire];
    }];

#if PSM_DEBUG_DRAG_PERFORMANCE
    // Create timestamp overlay window for debugging
    [self createTimestampWindow];
#endif

    [control release];
}

// Start dragging a whole tab group by its chip. Runs through the same
// placeholder/animation/session path as -startDraggingCell:, but the dragged
// unit is the group's block (chip + members): one wide placeholder (group width)
// stands in for the run, the drag image is a snapshot of the run, and the drop is
// handled by the group branches in -reallyPerformDragOperation:/-draggedImageEndedAt:.
// The frame of a dragged group's whole run: its chip, its tabs, and its
// sub-groups' chips. A collapsed sub-group's chip can end the run, past every
// visible tab.
- (NSRect)frameOfRunWithChip:(PSMTabBarCell *)chip
                     members:(NSArray<PSMTabBarCell *> *)members
                    inTabBar:(PSMTabBarControl *)control {
    NSRect runFrame = [chip frame];
    for (PSMTabBarCell *c in members) {
        runFrame = NSUnionRect(runFrame, [c frame]);
    }
    NSString *gid = chip.tabGroupIdentifier;
    for (PSMTabBarCell *c in [control cells]) {
        if (c != chip && c.isTabGroupChip && [c.tabGroupParentIdentifier isEqualToString:gid]) {
            runFrame = NSUnionRect(runFrame, [c frame]);
        }
    }
    return runFrame;
}

- (void)startDraggingGroupWithChip:(PSMTabBarCell *)chip
                           members:(NSArray<PSMTabBarCell *> *)members
                        fromTabBar:(PSMTabBarControl *)control
                withMouseDownEvent:(NSEvent *)event {
    _refusingTabBar = nil;
    if (members.count == 0) {
        return;
    }
    PSMTabBarCell *first = members.firstObject;
    [self setIsDragging:YES];
    [self setSourceTabBar:control];
    [self setDestinationTabBar:control];
    [_participatingTabBars addObject:control];
    [self setDraggedCell:first];
    [_draggedGroupID release];
    _draggedGroupID = [[chip tabGroupIdentifier] copy];
    [_draggedGroupParentID release];
    _draggedGroupParentID = [[chip tabGroupParentIdentifier] copy];
    [_draggedGroupMembers release];
    _draggedGroupMembers = [members copy];
    // Members of the group's own sub-groups carry their sub-group's id. A group
    // with sub-groups can't itself be nested (one level deep).
    _draggedGroupCanNest = YES;
    for (PSMTabBarCell *member in members) {
        if (![member.tabGroupIdentifier isEqualToString:_draggedGroupID]) {
            _draggedGroupCanNest = NO;
            break;
        }
    }

    // draggedCellIndex = first member's position among non-chip cells.
    NSArray *startCells = [control cells];
    const NSInteger rawIndex = [startCells indexOfObject:first];
    [self setDraggedCellIndex:(int)[PSMTabBarControl tabIndexForCellIndex:rawIndex
                                                                  inCells:startCells]];

    // The dragged unit is the whole run: chip + members. Its frame drives the
    // placeholder width (via the sine curve) so every drop slot opens to group
    // width, and it is the drag image.
    NSRect runFrame = [self frameOfRunWithChip:chip members:members inTabBar:control];
    [self addSineCurveWidthsWithOrientation:[control orientation] size:runFrame.size];

    [[control overflowPopUpButton] setHidden:YES];
    [[control addTabButton] setHidden:YES];
    [[NSCursor closedHandCursor] set];

    // Drag image = snapshot of the run WITH its decoration (chip + outline), so
    // the floating image looks like the group. The group pill's outline is outset
    // past the run frame on BOTH horizontal edges (see -drawTabGroupRun /
    // -drawCollapsedTabGroupChip), so the capture must grow by the outset on each
    // side or the floating image clips the outline. The right outset is the style
    // constant; the left is neighbor-aware (0 when the preceding cell already
    // covers the shared inter-group gap, which also avoids grabbing that neighbor's
    // outline). Both collapsed and expanded runs outset identically. Growing the
    // LEFT moves the capture origin, so the drag anchor (cellFrame, below) shifts
    // by the same amount to keep the group under the cursor. Round out and clamp.
    id<PSMTabStyle> dragStyle = [control style];
    CGFloat leftOut = 0;
    if ([dragStyle respondsToSelector:@selector(tabGroupChipLeftOutsetForChip:bar:)]) {
        leftOut = ceil([dragStyle tabGroupChipLeftOutsetForChip:chip bar:control]);
    }
    const CGFloat rightOut = ceil([control effectiveTabGroupRunOutset]) + 1;  // +1 px round-up slack
    NSRect capture = NSIntegralRect(runFrame);
    capture.origin.x -= leftOut;
    capture.size.width += leftOut + rightOut;
    capture.size.height += 1;
    capture = NSIntersectionRect(capture, [control bounds]);
    NSBitmapImageRep *rep = [control bitmapImageRepForCachingDisplayInRect:capture];
    // Only the dragged group's decoration: a sub-group's image must not carry
    // its parent's outline.
    control.onlyTabGroupRunDecorationIdentifier = _draggedGroupID;
    [control cacheDisplayInRect:capture toBitmapImageRep:rep];
    control.onlyTabGroupRunDecorationIdentifier = nil;
    NSImage *dragImage = [[[NSImage alloc] initWithSize:capture.size] autorelease];
    [dragImage addRepresentation:rep];

    [[first indicator] removeFromSuperview];
    [self distributePlaceholdersInTabBar:control withDraggedGroupMembers:members chip:chip];

    [self setCurrentMouseLoc:[control convertPoint:[event locationInWindow] fromView:nil]];

    NSRect cellFrame = runFrame;
    // The drag anchor must sit at the captured image's left edge, which the left
    // outset moved leftward (and bounds-clamping may have pulled back). Match it so
    // the floating image stays aligned under the cursor.
    cellFrame.origin.x = capture.origin.x;
    if ([control isFlipped]) {
        cellFrame.origin.y += cellFrame.size.height;
    }
    [self calculateDragAnimationForTabBar:control];
    [control setNeedsDisplay:YES];
    [self startAnimation];

    [[NSNotificationCenter defaultCenter] postNotificationName:PSMTabDragDidBeginNotification
                                                        object:nil];

    [self beginDragSessionForControl:control
                                cell:first
                               image:dragImage
                      mouseDownEvent:event
                           cellFrame:cellFrame];
}

// Start dragging the tabs of a multiple selection together. Runs as a group
// drag with no group (see _draggingSelection): one placeholder as wide as all
// the selected tabs stands in for them, and the drag image is their images
// side by side, placed so the pressed tab's part stays under the pointer.
- (void)startDraggingSelectedCells:(NSArray<PSMTabBarCell *> *)members
                       pressedCell:(PSMTabBarCell *)pressedCell
                        fromTabBar:(PSMTabBarControl *)control
                withMouseDownEvent:(NSEvent *)event {
    _refusingTabBar = nil;
    if (members.count < 2 || ![members containsObject:pressedCell]) {
        return;
    }
    // Each tab's index before the drag, in the chip-free world the drag runs
    // in, so -restoreDraggedGroupToSource can put it back where it was.
    NSArray *startCells = [control cells];
    NSMutableArray<NSNumber *> *indexes = [NSMutableArray array];
    for (PSMTabBarCell *member in members) {
        const NSInteger rawIndex = [startCells indexOfObject:member];
        if (rawIndex == NSNotFound) {
            return;
        }
        [indexes addObject:@([PSMTabBarControl tabIndexForCellIndex:rawIndex inCells:startCells])];
    }
    [self setIsDragging:YES];
    [self setSourceTabBar:control];
    [self setDestinationTabBar:control];
    [_participatingTabBars addObject:control];
    [self setDraggedCell:pressedCell];
    _draggingSelection = YES;
    [_draggedSelectionIndexes release];
    _draggedSelectionIndexes = [indexes copy];
    NSTabViewItem *shown = control.tabView.selectedTabViewItem;
    BOOL shownIsDragged = NO;
    for (PSMTabBarCell *member in members) {
        if (member.representedObject == shown) {
            shownIsDragged = YES;
            break;
        }
    }
    [_draggedSelectionShownItem release];
    _draggedSelectionShownItem = shownIsDragged ? [shown retain] : nil;
    [_draggedGroupMembers release];
    _draggedGroupMembers = [members copy];
    _draggedGroupCanNest = NO;
    [self setDraggedCellIndex:indexes.firstObject.intValue];

    // The drop slot is as long as the selected tabs together.
    const BOOL horizontal = ([control orientation] == PSMTabBarHorizontalOrientation);
    NSRect slotFrame = [self dropSlotFrameForSelectedCells:members
                                               pressedCell:pressedCell
                                                horizontal:horizontal];
    [self addSineCurveWidthsWithOrientation:[control orientation] size:slotFrame.size];

    [[control overflowPopUpButton] setHidden:YES];
    [[control addTabButton] setHidden:YES];
    [[NSCursor closedHandCursor] set];

    // The drag image is each tab's own image, without group decorations as for
    // a single tab, side by side (stacked, first on top, in a vertical bar).
    [control setSuppressTabGroupRunDecoration:YES];
    NSMutableArray<NSImage *> *images = [NSMutableArray array];
    for (PSMTabBarCell *member in members) {
        [images addObject:[member dragImage]];
    }
    [control setSuppressTabGroupRunDecoration:NO];
    CGFloat extent = 0;
    CGFloat thickness = 0;
    CGFloat extentBeforePressed = 0;
    for (NSUInteger i = 0; i < members.count; i++) {
        const NSSize size = images[i].size;
        if (members[i] == pressedCell) {
            extentBeforePressed = extent;
        }
        extent += horizontal ? size.width : size.height;
        thickness = MAX(thickness, horizontal ? size.height : size.width);
    }
    const NSSize imageSize = horizontal ? NSMakeSize(extent, thickness) : NSMakeSize(thickness, extent);
    NSImage *dragImage = [[[NSImage alloc] initWithSize:imageSize] autorelease];
    [dragImage lockFocus];
    CGFloat along = 0;
    for (NSImage *image in images) {
        NSRect destination;
        if (horizontal) {
            destination = NSMakeRect(along, imageSize.height - image.size.height, image.size.width, image.size.height);
            along += image.size.width;
        } else {
            along += image.size.height;
            destination = NSMakeRect(0, imageSize.height - along, image.size.width, image.size.height);
        }
        [image drawInRect:destination
                 fromRect:NSZeroRect
                operation:NSCompositingOperationSourceOver
                 fraction:1];
    }
    [dragImage unlockFocus];

    for (PSMTabBarCell *member in members) {
        [[member indicator] removeFromSuperview];
    }
    // The image starts before the pressed tab by the images of the tabs before
    // it. The bar is flipped, so in a vertical bar they are above it.
    NSRect cellFrame = pressedCell.frame;
    if (horizontal) {
        cellFrame.origin.x -= extentBeforePressed;
    } else {
        cellFrame.origin.y -= extentBeforePressed;
    }
    cellFrame.size = imageSize;
    _dragImageOriginInSourceBar = cellFrame.origin;

    [self distributePlaceholdersInTabBar:control
                    withDraggedSelection:members
                             pressedCell:pressedCell
                               slotFrame:slotFrame];

    [self setCurrentMouseLoc:[control convertPoint:[event locationInWindow] fromView:nil]];
    if ([control isFlipped]) {
        cellFrame.origin.y += cellFrame.size.height;
    }
    [pressedCell setHighlighted:NO];
    [self calculateDragAnimationForTabBar:control];
    [control setNeedsDisplay:YES];
    [self startAnimation];

    [[NSNotificationCenter defaultCenter] postNotificationName:PSMTabDragDidBeginNotification
                                                        object:nil];

    [self beginDragSessionForControl:control
                                cell:pressedCell
                               image:dragImage
                      mouseDownEvent:event
                           cellFrame:cellFrame];
}

// Where the pressed tab is, as long as all the selected tabs together.
- (NSRect)dropSlotFrameForSelectedCells:(NSArray<PSMTabBarCell *> *)members
                            pressedCell:(PSMTabBarCell *)pressedCell
                             horizontal:(BOOL)horizontal {
    NSRect frame = pressedCell.frame;
    CGFloat extent = 0;
    for (PSMTabBarCell *member in members) {
        extent += horizontal ? member.frame.size.width : member.frame.size.height;
    }
    if (horizontal) {
        frame.size.width = extent;
    } else {
        frame.size.height = extent;
    }
    return frame;
}

- (void)draggingEnteredTabBar:(PSMTabBarControl *)control atPoint:(NSPoint)mouseLoc {
    if (!_animationTimer) {
        [self startAnimation];
    }
    [self setDestinationTabBar:control];
    [self setCurrentMouseLoc:mouseLoc];
    if (control == [self sourceTabBar]) {
        _deferredSourceTabBarExit = NO;
    }
    // hide UI buttons
    [[control overflowPopUpButton] setHidden:YES];
    [[control addTabButton] setHidden:YES];
    // Distribute drop slots on the first entry of this drag. Key on actual
    // participation, not on cells[0] being a placeholder: a stale placeholder
    // left behind by an earlier aborted drag would make that check skip
    // distribution, leaving the bar with no slots -- no gap ever opens and the
    // drop falls back to appending at the end.
    if (![_participatingTabBars containsObject:control]) {
        [self removeAllPlaceholdersFromTabBar:control];
        [self distributePlaceholdersInTabBar:control];
        // Keep this bar's own chips visible while a foreign tab is dragged in.
        [self reinsertDragChipsInTabBar:control];
        RLog(@"tabGroup: dragEntered %p distributed slots (group=%@) cells=%d barW=%.0f scrollable=%d avail=%.0f",
             control, _draggedGroupID ?: @"-", (int)[[control cells] count],
             control.frame.size.width, (int)[control tabBarIsScrollable],
             [control availableCellWidthWithOverflow:NO]);
        // Distributing slots + reinserting chips does NOT run the position walk, so
        // the cells still hold inconsistent pre-distribute frames. Run one animation
        // pass NOW -- before this bar is drawn -- so its first frame is the settled
        // layout, not a transient with the run shoved a pill-width sideways that
        // snaps back on the next tick (the entry "jitter"). -beginDragForTabBar:
        // does the same for the source bar; the destination needs it too.
        [self calculateDragAnimationForTabBar:control];
        [control setNeedsDisplay:YES];
    }
    [_participatingTabBars addObject:control];

    // Tell the drag window to display only the header if there is one.
    if (_dragViewWindow) {
        if (_fadeTimer) {
            [_fadeTimer invalidate];
        }

        [_dragTabWindow orderFront:nil];
        _fadeTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 30.0 target:self selector:@selector(fadeOutDragWindow:) userInfo:nil repeats:YES];
    }
}

- (void)draggingUpdatedInTabBar:(PSMTabBarControl *)control atPoint:(NSPoint)mouseLoc {
    if ([self destinationTabBar] != control) {
        [self setDestinationTabBar:control];
    }
    [self setCurrentMouseLoc:mouseLoc];
}

// All the singleton collapsed-group drag/debounce/latch state, cleared together.
// This is per-DESTINATION-bar state (which pill the cursor committed to, the join
// id, the gap-open latch, the last-recompute mouse position). It must be cleared
// whenever the destination bar goes away, not only at drag end -- otherwise it leaks
// across a bar exit and into the next bar entered, producing a 1-2 frame wrong-
// target / spurious-gap glitch there (the committed pill, join id, and mouse
// baseline all belong to the previous bar).
- (void)resetCollapsedDragTargetingState {
    [_collapsedGroupJoinTargetID release];
    _collapsedGroupJoinTargetID = nil;
    _collapsedDragLastTargetMouseLoc = NSMakePoint(NSNotFound, 0);
    [_committedChipGid release];
    _committedChipGid = nil;
    [_pendingChipGid release];
    _pendingChipGid = nil;
    _chipChangePending = NO;
    _collapsedDropSettled = NO;
    _collapsedOpenSlotTarget = nil;
}

- (void)draggingExitedTabBar:(PSMTabBarControl *)control {
    [self setDestinationTabBar:nil];
    [self setCurrentMouseLoc:NSMakePoint(-1.0, -1.0)];
    // Leaving this bar ends its collapsed-drop targeting; clear the per-bar state so
    // it can't bleed into the next bar the cursor enters (or a re-entry of this one).
    [self resetCollapsedDragTargetingState];

    if (_fadeTimer) {
        [_fadeTimer invalidate];
        _fadeTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 30.0
                                                      target:self
                                                    selector:@selector(fadeInDragWindow:)
                                                    userInfo:nil
                                                     repeats:YES];
    } else if (_dragTabWindow) {
        if ([self draggedCell].isPinned) {
            // Pinned tabs cannot be dragged out to a new window. Unpin first.
            return;
        }
        if (![control.delegate tabViewDragShouldExitWindow:control.tabView]) {
            return;
        }
        // create a new floating drag window
        if (!_dragViewWindow) {
            NSImage *viewImage = nil;
            NSWindowStyleMask styleMask = NSWindowStyleMaskBorderless;

            if ([control delegate] &&
                [[control delegate] respondsToSelector:@selector(tabView:imageForTabViewItem:styleMask:)]) {
                // get a custom image representation of the view to drag from the delegate
                NSImage *tabImage = [[_dragTabWindow contentView] image];
                NSPoint drawPoint;
                _dragWindowOffset = NSZeroSize;
                viewImage = [[control delegate] tabView:[control tabView]
                                    imageForTabViewItem:[[self draggedCell] representedObject]
                                              styleMask:&styleMask];
                // Where the drag image starts. For a selection that's before the
                // dragged cell, by the tabs before it.
                NSRect draggedCellFrame = self.draggedCell.frame;
                if (_draggingSelection) {
                    draggedCellFrame.origin = _dragImageOriginInSourceBar;
                }
                NSPoint drawOffset = [control convertPoint:draggedCellFrame.origin toView:nil];
                drawOffset.y = control.window.frame.size.height - drawOffset.y;
                const NSRect controlFrameInWindowCoords = [control convertRect:control.bounds toView:nil];
                
                NSSize distanceFromWindowTopLeftToControlTopLeft;
                if ([control orientation] == PSMTabBarHorizontalOrientation) {
                    distanceFromWindowTopLeftToControlTopLeft =
                        NSMakeSize(controlFrameInWindowCoords.origin.x,
                                   control.window.frame.size.height - NSMaxY(controlFrameInWindowCoords)/* - control.frame.size.height*/);
                } else {
                    distanceFromWindowTopLeftToControlTopLeft = NSZeroSize;
                }
                _dragWindowOffset = NSMakeSize(draggedCellFrame.origin.x +  // Position of cell relative to tab bar
                                               _dragTabOffset.width +
                                               distanceFromWindowTopLeftToControlTopLeft.width,
                                               draggedCellFrame.origin.y -
                                               _dragTabOffset.height +
                                               distanceFromWindowTopLeftToControlTopLeft.height);

                // _dragWindowOffset.height gives distance from top of window to mouse
                [viewImage lockFocus];

                // draw the tab into the returned window, that way we don't have two windows being
                // dragged (this assumes the tab will be on the window)
                drawPoint = NSMakePoint(drawOffset.x,
                                        [viewImage size].height - drawOffset.y);

                if ([control orientation] == PSMTabBarHorizontalOrientation) {
                    switch (control.tabLocation) {
                        case PSMTab_TopTab:
                        case PSMTab_LeftTab:
                        case PSMTab_RightTab:
                            // Use the dragged image's own height, not the dragged
                            // cell's: a collapsed group's dragged cell is its first
                            // member, which is a zero-height hidden cell, so using
                            // its height would draw the chip entirely off the top of
                            // the tear-off preview (nothing shows for the group).
                            drawPoint.y = viewImage.size.height - [tabImage size].height;
                            break;
                        case PSMTab_BottomTab:
                            drawPoint.y = 0;
                            break;
                    }
                } else {
                    drawPoint.x += [control frame].size.width - [tabImage size].width;
                    drawPoint.y -= control.insets.top;
                }

                [tabImage drawAtPoint:drawPoint
                             fromRect:NSZeroRect
                            operation:NSCompositingOperationSourceOver
                             fraction:1];

                [viewImage unlockFocus];
            } else {
                // The delegate doesn't give a custom image, so use an image of the view.
                NSView *tabView = [[[self draggedCell] representedObject] view];
                viewImage = [[[NSImage alloc] initWithSize:[tabView frame].size] autorelease];
                [viewImage lockFocus];
                [tabView drawRect:[tabView bounds]];
                [viewImage unlockFocus];
            }

            if (self.sourceTabBar.tabLocation == PSMTab_LeftTab || self.sourceTabBar.tabLocation == PSMTab_RightTab) {
                _dragWindowOffset.height += self.height;
            } else if (styleMask & NSWindowStyleMaskFullSizeContentView) {
               _dragWindowOffset.height += self.draggedCell.frame.size.height;
            }

            // For right-side tab bars the dragged tab cell is drawn near the
            // right edge of viewImage (because the new window will also have
            // its tab bar on the right). Shift the new window left by that
            // distance so the tab cell sits under the mouse instead of the
            // snapshot. topLeftPointOfDragViewWindowForMouseLocation: subtracts
            // _dragWindowOffset.width from the mouse position, so we add here.
            if (self.sourceTabBar.tabLocation == PSMTab_RightTab) {
                NSImage *tabImage = [[_dragTabWindow contentView] image];
                _dragWindowOffset.width += (viewImage.size.width - tabImage.size.width);
            }

            _dragViewWindow = [[PSMTabDragWindow dragWindowWithTabBarCell:[self draggedCell]
                                                                    image:viewImage
                                                                styleMask:NSWindowStyleMaskBorderless] retain];
            [_dragViewWindow setAlphaValue:0.0];
            // Select the tab that was selected before dragging began.
            [[self sourceTabBar] dragWillExitTabBar];
        }

        const NSPoint bottomLeftOfTabWindow = [_dragTabWindow frame].origin;
        const NSPoint windowOrigin = NSMakePoint(bottomLeftOfTabWindow.x + _dragWindowOffset.width,
                                                 bottomLeftOfTabWindow.y + _dragWindowOffset.height);

        [_dragViewWindow setFrameTopLeftPoint:windowOrigin];
        [_dragViewWindow orderWindow:NSWindowBelow relativeTo:[_dragTabWindow windowNumber]];

        // Set the window's alpha mask to zero if the last tab is being dragged.
        // Don't fade out the old window if the delegate doesn't respond to the new tab bar method,
        // just to be safe.
        if ([[[self sourceTabBar] tabView] numberOfTabViewItems] == 1 &&
            [self sourceTabBar] == control &&
            [[[self sourceTabBar] delegate] respondsToSelector:@selector(tabView:newTabBarForDraggedTabViewItem:atPoint:)]) {

            [[[self sourceTabBar] window] setAlphaValue:0.0];
            self.temporarilyHiddenWindow = [[self sourceTabBar] window];
            [self.temporarilyHiddenWindow orderOut:nil];
            [_dragViewWindow setAlphaValue:kPSMTabDragWindowAlpha];
        } else {
            _fadeTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 30.0
                                                          target:self
                                                        selector:@selector(fadeInDragWindow:)
                                                        userInfo:nil
                                                         repeats:YES];
        }
    }
}

- (void)performDragOperation:(id<NSDraggingInfo>)sender {
    _dropping = YES;
    [self reallyPerformDragOperation:sender];
    _dropping = NO;
}

// Put the dragged group's member cells back into the source bar at their
// original position, undoing the wide-placeholder swap, so the source's cells
// match its tabViewItems before the delegate performs the real (tabViewItem
// level) move. Runs in the pure tab-cell world (chips stripped, then re-derived).
- (void)restoreDraggedGroupToSource {
    PSMTabBarControl *source = [self sourceTabBar];
    if (!source || _draggedGroupMembers.count == 0) {
        return;
    }
    [self removeAllPlaceholdersFromTabBar:source];
    [source removeTabGroupChipCellsKeepingOrder];
    NSMutableArray *cells = [source cells];
    if (_draggingSelection) {
        // Each selected tab goes back to its own index. They are ascending, so
        // putting them back in order rebuilds the bar as it was.
        for (NSUInteger k = 0; k < _draggedGroupMembers.count && k < _draggedSelectionIndexes.count; k++) {
            const NSInteger idx = MIN(MAX(0, _draggedSelectionIndexes[k].integerValue), (NSInteger)cells.count);
            [cells insertObject:_draggedGroupMembers[k] atIndex:idx];
        }
        [source normalizeTabGroupChipCells];
        return;
    }
    NSInteger idx = [self draggedCellIndex];
    if (idx < 0) {
        idx = 0;
    }
    if (idx > (NSInteger)cells.count) {
        idx = (NSInteger)cells.count;
    }
    for (NSInteger i = 0; i < (NSInteger)_draggedGroupMembers.count; i++) {
        [cells insertObject:_draggedGroupMembers[i] atIndex:(idx + i)];
    }
    [source normalizeTabGroupChipCells];
}

// A group was dropped onto a tab bar (this window's or another's). Find the tab
// the group should land before (the drop anchor), restore the source, and let the
// delegate do the actual move (which handles same-window reorder, cross-window
// move + group-def transfer).
// The tab a dragged block (a group or a selection) lands before in
// `destination`: the first real tab at or after the target slot that isn't
// being dragged. Nil means the end.
- (NSTabViewItem *)dropAnchorInTabBar:(PSMTabBarControl *)destination {
    NSTabViewItem *anchor = nil;
    if (destination) {
        NSArray *dcells = [destination cells];
        NSInteger tIdx = [dcells indexOfObject:[self targetCell]];
        if (tIdx == NSNotFound) {
            // No live target slot (the drop can race a relayout that removed
            // it). Fall past the end so the block appends, rather than
            // snapping to the front of the bar.
            tIdx = (NSInteger)dcells.count;
        }
        for (NSInteger i = tIdx; i < (NSInteger)dcells.count; i++) {
            PSMTabBarCell *c = dcells[i];
            if ([c isTabGroupChip] || [c isPlaceholder] || [_draggedGroupMembers containsObject:c]) {
                continue;
            }
            if ([c representedObject]) {
                anchor = [c representedObject];
                break;
            }
        }
    }
    return anchor;
}

// The tab view items of a dragged block's tabs, in order.
- (NSArray<NSTabViewItem *> *)draggedMemberTabViewItems {
    NSMutableArray<NSTabViewItem *> *items = [NSMutableArray array];
    for (PSMTabBarCell *c in _draggedGroupMembers) {
        if ([c representedObject]) {
            [items addObject:[c representedObject]];
        }
    }
    return items;
}

- (void)performGroupDropOntoBar {
    PSMTabBarControl *destination = [self destinationTabBar];
    NSTabViewItem *anchor = [self dropAnchorInTabBar:destination];
    NSArray<NSTabViewItem *> *items = [self draggedMemberTabViewItems];
    RLog(@"tabGroup: groupDrop dest=%p target=%p tIdx=%ld anchor=%@",
         destination, [self targetCell],
         (long)(destination ? (NSInteger)[[destination cells] indexOfObject:[self targetCell]] : -1),
         anchor ? [anchor label] : @"(end)");
    NSString *gid = [[_draggedGroupID retain] autorelease];
    // Decide nesting while the chips are still in place.
    NSString *parentID = nil;
    if (destination && _draggedGroupCanNest) {
        parentID = [self parentGroupForGroupDropAtTarget:[self targetCell]
                                                 inCells:[destination cells]
                                               excluding:_draggedGroupMembers];
    }
    RLog(@"tabGroup: groupDrop parent=%@", parentID ?: @"(none)");
    [self restoreDraggedGroupToSource];

    id delegate = [[self sourceTabBar] delegate];
    if (items.count > 0 && destination &&
        [delegate respondsToSelector:@selector(tabView:dropGroupWithID:members:inTabBar:beforeTabViewItem:parentGroupID:)]) {
        [delegate tabView:[[self sourceTabBar] tabView]
          dropGroupWithID:gid
                  members:items
                 inTabBar:destination
        beforeTabViewItem:anchor
            parentGroupID:parentID];
    }
    [self finishDrag];
}

// While a dragged selection was out of the source bar, the bar showed some
// other tab. Show the dragged tab that was on show when the drag began again,
// so that the delegate sees it on show and keeps it so where the tabs land, and
// so a snap-back leaves the window as it was. Does nothing for other drags.
- (void)showDraggedSelectionShownItemInSource {
    NSTabView *tabView = [[self sourceTabBar] tabView];
    NSTabViewItem *shown = _draggedSelectionShownItem;
    if (shown && tabView.selectedTabViewItem != shown &&
        [tabView indexOfTabViewItem:shown] != NSNotFound) {
        [tabView selectTabViewItem:shown];
    }
}

// Selected tabs were dropped onto a tab bar (this window's or another's). Put
// the source back as it was and let the delegate move them, together, before
// the anchor, into the group they were dropped inside, if any.
- (void)performSelectionDropOntoBar {
    PSMTabBarControl *destination = [self destinationTabBar];
    NSTabViewItem *anchor = [self dropAnchorInTabBar:destination];
    NSArray<NSTabViewItem *> *items = [self draggedMemberTabViewItems];
    // Before the source is put back, while the destination still has its
    // chips and drop slots.
    NSString *groupID = destination ? [self groupContainingDropOfCell:[self draggedCell] inTabBar:destination] : nil;
    RLog(@"Selection drop of %@ into %p before %@ joining %@",
         @(items.count), destination, anchor ? [anchor label] : @"(end)", groupID ?: @"(no group)");
    [self restoreDraggedGroupToSource];
    [self showDraggedSelectionShownItemInSource];
    id delegate = [[self sourceTabBar] delegate];
    if (items.count > 0 && destination &&
        [delegate respondsToSelector:@selector(tabView:dropTabViewItems:inTabBar:beforeTabViewItem:joiningGroupWithID:)]) {
        [delegate tabView:[[self sourceTabBar] tabView]
         dropTabViewItems:items
                 inTabBar:destination
        beforeTabViewItem:anchor
       joiningGroupWithID:groupID];
    }
    [self finishDrag];
}

// Selected tabs were dropped outside any tab bar: put the source back and let
// the delegate move them to a new window at `origin`.
- (void)performSelectionTearOffAtScreenPoint:(NSPoint)origin {
    NSArray<NSTabViewItem *> *items = [self draggedMemberTabViewItems];
    [self restoreDraggedGroupToSource];
    [self showDraggedSelectionShownItemInSource];
    id delegate = [[self sourceTabBar] delegate];
    if (items.count > 0 &&
        [delegate respondsToSelector:@selector(tabView:tearOffTabViewItems:atScreenPoint:)]) {
        [delegate tabView:[[self sourceTabBar] tabView]
      tearOffTabViewItems:items
            atScreenPoint:origin];
    }
}

- (void)reallyPerformDragOperation:(id<NSDraggingInfo>)sender {
    if (_draggingSelection) {
        [self performSelectionDropOntoBar];
        return;
    }
    // A group drag moves the whole block, not a single cell: hand it off.
    if (_draggedGroupID) {
        [self performGroupDropOntoBar];
        return;
    }
    // Capture the destination's active tab NOW, before the move below selects the
    // dropped tab there: a background tab dropped cross-window into a collapsed group
    // must keep it collapsed by restoring THIS destination's own active tab (the
    // source's pre-drag tab lives in another window). See -keepCollapsedAfterInBarDropOf:.
    NSTabViewItem *destinationPreDropSelection =
        [[[[[self destinationTabBar] tabView] selectedTabViewItem] retain] autorelease];
    // With chips still present, decide whether the dragged tab landed inside a
    // group's bracket (right after its chip, or between/among members) so the
    // drop handler can join it -- including a one-tab group, which has no
    // "between two members" gap. Must run before the chips are stripped below.
    // Passed to the delegate explicitly with didDrop, never stored.
    NSString *droppedInsideGroupID =
        [self groupContainingDropOfCell:[self draggedCell]
                               inTabBar:[self destinationTabBar]];
    RLog(@"tabGroup: reallyPerformDrop draggedGid=%@ droppedInsideGroupID=%@ sameBar=%d",
         [[self draggedCell] tabGroupIdentifier] ?: @"-", droppedInsideGroupID ?: @"(none)",
         (int)([self sourceTabBar] == [self destinationTabBar]));

    // The chips were reinserted only so they'd stay visible mid-drag. Strip
    // them so all the index math below runs in the pure tab/placeholder world it
    // was written for; -finishDrag re-derives chips from the settled tab order.
    [[self sourceTabBar] removeTabGroupChipCellsKeepingOrder];
    [[self destinationTabBar] removeTabGroupChipCellsKeepingOrder];

    // Move cell.
    int destinationIndex = [[[self destinationTabBar] cells] indexOfObject:[self targetCell]];
    RLog(@"tabGroup: drop draggedCell=%@ destinationIndex=%d (draggedGroup=%@ targetGroup=%@ sameBar=%d)",
         [[self draggedCell] representedObject] ? [(NSTabViewItem *)[[self draggedCell] representedObject] label] : @"?",
         destinationIndex,
         [[self draggedCell] tabGroupIdentifier],
         [[self targetCell] tabGroupIdentifier],
         [self sourceTabBar] == [self destinationTabBar]);

    //there is the slight possibility of the targetCell now being set properly, so avoid errors
    if (destinationIndex >= [[[self destinationTabBar] cells] count])  {
        destinationIndex = [[[self destinationTabBar] cells] count] - 1;
    }

    // Clamp to valid range. The pinned/unpinned boundary is enforced below
    // for same-tab-bar drags (after placeholders are removed).
    int cellCount = (int)[[[self destinationTabBar] cells] count];
    if (cellCount == 0) {
        return;
    }
    if (destinationIndex < 0) {
        destinationIndex = 0;
    } else if (destinationIndex >= cellCount) {
        destinationIndex = cellCount - 1;
    }

    if (![self draggedCell]) {
        // Find the index of where the dragged object was just dropped.
        int i;
        int insertIndex = 0;
        NSArray *cells = [[self destinationTabBar] cells];
        PSMTabBarCell *before = nil;
        if (destinationIndex > 0) {
            before = [cells objectAtIndex:destinationIndex - 1];
        }
        PSMTabBarCell *after = nil;
        if (destinationIndex < [cells count] - 1) {
            after = [cells objectAtIndex:destinationIndex + 1];
        }

        NSTabViewItem *newTabViewItem = [[[self destinationTabBar] delegate] tabView:[[self destinationTabBar] tabView]
                                                             unknownObjectWasDropped:sender];
        cells = [[self destinationTabBar] cells];
        if (!after) {
            insertIndex = [cells count];
        } else if (!before) {
            insertIndex = 0;
        } else {
            for (i = 0; i < [cells count]; i++) {
                if ([cells objectAtIndex:i] == before) {
                    insertIndex = i + 1;
                    break;
                } else if ([cells objectAtIndex:i] == after) {
                    insertIndex = i;
                    break;
                }
            }
        }

        // If newTabViewItem is nil then simply cancel the drop.
        if (newTabViewItem) {
            [[[self destinationTabBar] tabView] insertTabViewItem:newTabViewItem atIndex:insertIndex];
            [[[self destinationTabBar] tabView] indexOfTabViewItem:newTabViewItem];
            // I'm not sure why, but calling -bindPropertiesForCell:andTabViewItem:
            // here causes there to be an extra binding. It seems to have its
            // bindings set when it's added to the control. Other paths through this
            // function do explicitly set the bindings.

            // Select the newly moved item in the destination tab view.
            [[[self destinationTabBar] tabView] selectTabViewItem:newTabViewItem];
        }
    } else {
        [[[self destinationTabBar] cells] replaceObjectAtIndex:destinationIndex withObject:[self draggedCell]];
        [[self draggedCell] setControlView:[self destinationTabBar]];

        // move actual NSTabViewItem
        if ([self sourceTabBar] != [self destinationTabBar]) {
            //remove the tracking rects and bindings registered on the old tab
            [self.draggedCell removeCloseButtonTrackingRectFrom:self.sourceTabBar];
            [self.draggedCell removeCellTrackingRectFrom:self.sourceTabBar];
            [[self sourceTabBar] removeTabForCell:[self draggedCell]];

            int i, insertIndex;
            NSArray *cells = [[self destinationTabBar] cells];

            //find the index of where the dragged cell was just dropped
            for (i = 0, insertIndex = 0; (i < [cells count]) && ([cells objectAtIndex:i] != [self draggedCell]); i++, insertIndex++) {
                if ([[cells objectAtIndex:i] isPlaceholder]) {
                    insertIndex--;
                }
            }

            if ([[[self sourceTabBar] delegate] respondsToSelector:@selector(tabView:willDropTabViewItem:inTabBar:)]) {
                [[[self sourceTabBar] delegate] tabView:[[self sourceTabBar] tabView]
                                    willDropTabViewItem:[[self draggedCell] representedObject]
                                               inTabBar:[self destinationTabBar]];
            }

            [[[self sourceTabBar] tabView] removeTabViewItem:[[self draggedCell] representedObject]];
            [[[self destinationTabBar] tabView] insertTabViewItem:[[self draggedCell] representedObject] atIndex:insertIndex];

            //rebind the cell to the new control
            [[self destinationTabBar] initializeStateForCell:[self draggedCell]];
            [[self destinationTabBar] bindPropertiesForCell:[self draggedCell] andTabViewItem:[[self draggedCell] representedObject]];

            //select the newly moved item in the destination tab view
            [[[self destinationTabBar] tabView] selectTabViewItem:[[self draggedCell] representedObject]];
        } else {
            //have to do this before checking the index of a cell otherwise placeholders will be counted
            [self removeAllPlaceholdersFromTabBar:[self sourceTabBar]];

            //rearrange the tab view items
            NSTabView *tabView = [[self sourceTabBar] tabView];
            NSTabViewItem *item = [[self draggedCell] representedObject];
            BOOL reselect = ([tabView selectedTabViewItem] == item);
            int theIndex;
            NSArray *cells = [[self sourceTabBar] cells];

            // Find the index of where the dragged cell was just dropped
            for (theIndex = 0; theIndex < [cells count] && cells[theIndex] != [self draggedCell]; theIndex++) {
                ;
            }

            // Enforce pinned/unpinned boundary (placeholders are already removed here).
            {
                int pinnedCount = 0;
                for (PSMTabBarCell *c in cells) {
                    if (c.isPinned) {
                        pinnedCount++;
                    }
                }
                if (pinnedCount > 0 && pinnedCount < (int)[cells count]) {
                    int clampedIndex = theIndex;
                    if ([[self draggedCell] isPinned]) {
                        if (clampedIndex >= pinnedCount) {
                            clampedIndex = pinnedCount - 1;
                        }
                    } else {
                        if (clampedIndex < pinnedCount) {
                            clampedIndex = pinnedCount;
                        }
                    }
                    if (clampedIndex != theIndex) {
                        NSMutableArray *mutCells = [[self sourceTabBar] cells];
                        [mutCells removeObjectAtIndex:theIndex];
                        [mutCells insertObject:[self draggedCell] atIndex:clampedIndex];
                        theIndex = clampedIndex;
                    }
                }
            }

            if ([[[self sourceTabBar] cells] indexOfObject:[self draggedCell]] != _draggedCellIndex &&
                [[[self sourceTabBar] delegate] respondsToSelector:@selector(tabView:willDropTabViewItem:inTabBar:)]) {

                [[[self sourceTabBar] delegate] tabView:[[self sourceTabBar] tabView]
                                    willDropTabViewItem:[[self draggedCell] representedObject]
                                               inTabBar:[self destinationTabBar]];
            }
            //temporarily disable the delegate in order to move the tab to a different index
            id tempDelegate = [tabView delegate];
            [tabView setDelegate:nil];
            [item retain];
            [tabView removeTabViewItem:item];
            [tabView insertTabViewItem:item atIndex:theIndex];
            [item release];
            if (reselect) {
                [tabView selectTabViewItem:item];
            }
            [tabView setDelegate:tempDelegate];
        }

        // Fire didDrop when the position changed OR when group membership will
        // change (even at an unchanged tab index): joining a group (ungrouped
        // tab dropped inside a bracket) or leaving one (grouped tab dropped
        // outside its group, e.g. a group's first member dropped just before
        // the chip). A no-move drop that also keeps its membership (dropping a
        // grouped tab back onto its own slot) fires nothing, matching the
        // pre-group behavior for ungrouped tabs.
        NSString *draggedGid = [[self draggedCell] tabGroupIdentifier];
        NSString *droppedGid = droppedInsideGroupID;
        const BOOL membershipChanged = !((draggedGid.length == 0 && droppedGid.length == 0) ||
                                         (droppedGid != nil && [draggedGid isEqualToString:droppedGid]));
        if (([self sourceTabBar] != [self destinationTabBar] ||
             [[[self sourceTabBar] cells] indexOfObject:[self draggedCell]] != _draggedCellIndex ||
             membershipChanged) &&
            [[[self sourceTabBar] delegate] respondsToSelector:@selector(tabView:didDropTabViewItem:inTabBar:joiningGroupWithID:)]) {

            [[[self sourceTabBar] delegate] tabView:[[self sourceTabBar] tabView]
                                 didDropTabViewItem:[[self draggedCell] representedObject]
                                           inTabBar:[self destinationTabBar]
                                 joiningGroupWithID:droppedGid];
        }
    }

    PSMTabBarControl *destination = [[[self destinationTabBar] retain] autorelease];
    PSMTabBarControl *source = [[[self sourceTabBar] retain] autorelease];

    if (_draggedCell && [destination.cells containsObject:_draggedCell]) {
        NSTabViewItem *droppedItem = [_draggedCell representedObject];
        // A background tab dropped into a collapsed group keeps the group collapsed:
        // do not select the dropped tab (selecting it would make it the active tab,
        // forcing the group to expand since a collapsed group can't hold the active
        // tab). In every other case -- the active tab was dragged, or the drop did
        // not land in a collapsed group -- select the dropped tab as before. The
        // decision reads the SOURCE bar's pre-drag active tab, so it is correct for a
        // cross-window drop too (source != destination).
        //
        // ORDERING INVARIANT: keepCollapsed decides via -tabViewItemIsHiddenInBar:,
        // so the dropped tab's collapsed/hidden flag must already be set here. It is:
        // the didDropTabViewItem: delegate call above drives the app's group
        // reconciliation (PseudoTerminal: didDonateTab -> updateTabGroups ->
        // setTabGroupCollapsedFlags) synchronously before this point. If that donate
        // ordering ever changes so the collapse flag is applied AFTER this call, a
        // cross-window background drop would read droppedHidden = NO and wrongly
        // expand the group. (The unit tests set the collapsed flag directly and so
        // cannot catch such a reordering -- it would need an end-to-end drop test.)
        if (![destination keepCollapsedAfterInBarDropOf:droppedItem
                                          draggedFromBar:source
                             destinationPreDropSelection:destinationPreDropSelection]) {
            [destination.tabView selectTabViewItem:droppedItem];
        }
    }
    [self finishDrag];

    [destination sanityCheck:@"destination performDragOperation"];
    [source sanityCheck:@"source performDragOperation"];
}

- (BOOL)shouldCreateNewWindowOnDrop:(BOOL *)moveWindow {
    if ([self draggedCell].isPinned) {
        return NO;
    }
    id sourceDelegate = [[self sourceTabBar] delegate];
    return ([self destinationTabBar] == nil &&
            [sourceDelegate respondsToSelector:@selector(tabView:shouldDropTabViewItem:inTabBar:moveSourceWindow:)] &&
            [sourceDelegate tabView:[[self sourceTabBar] tabView]
              shouldDropTabViewItem:[[self draggedCell] representedObject]
                           inTabBar:nil
                   moveSourceWindow:moveWindow] &&
            [sourceDelegate respondsToSelector:@selector(tabView:newTabBarForDraggedTabViewItem:atPoint:)]);
}

- (void)createNewWindowWithTabBar:(PSMTabBarControl *)control height:(CGFloat)height origin:(const NSPoint)origin {
    id sourceDelegate = [[self sourceTabBar] delegate];
    if (!control) {
        ELog(@"Delegate returned no control to add to.");
        [self cancelDrag];
        [[self sourceTabBar] sanityCheck:@"delegate returned no control to add to"];
        // There's nowhere to move the tab, so it stays where it was.
        return;
    }

    if ([sourceDelegate respondsToSelector:@selector(tabView:willDropTabViewItem:inTabBar:)]) {
        [sourceDelegate tabView:[[self sourceTabBar] tabView]
            willDropTabViewItem:[[self draggedCell] representedObject]
                       inTabBar:control];
    }
    // Add the dragged tab to the new window.
    [[control cells] insertObject:[self draggedCell] atIndex:0];

    // Remove the tracking rects and bindings registered on the old tab.
    [self.draggedCell removeCloseButtonTrackingRectFrom:self.sourceTabBar];
    [self.draggedCell removeCellTrackingRectFrom:self.sourceTabBar];
    [[self sourceTabBar] removeTabForCell:[self draggedCell]];

    //rebind the cell to the new control
    [control initializeStateForCell:[self draggedCell]];
    [control bindPropertiesForCell:[self draggedCell] andTabViewItem:[[self draggedCell] representedObject]];

    [[self draggedCell] setControlView:control];

    [[[self sourceTabBar] tabView] removeTabViewItem:[[self draggedCell] representedObject]];

    void (^fixOriginBlock)(void) = nil;
    switch (self.sourceTabBar.tabLocation) {
        case PSMTab_BottomTab: {
            NSPoint bottomLeft = origin;
            bottomLeft.y -= height;
            fixOriginBlock = ^{
                [control.window setFrameOrigin:bottomLeft];
            };
            break;
        }
        case PSMTab_LeftTab:
        case PSMTab_RightTab:
        case PSMTab_TopTab: {
            NSPoint topLeft = control.window.frame.origin;
            topLeft.y += control.window.frame.size.height;
            fixOriginBlock = ^{
                [control.window setFrameTopLeftPoint:topLeft];
            };
            break;
        }
    }

    // This could cause an already correctly positioned window to resize.
    [[control tabView] addTabViewItem:[[self draggedCell] representedObject]];

    if (fixOriginBlock) {
        fixOriginBlock();
    }

    [[control window] makeKeyAndOrderFront:nil];

    if ([sourceDelegate respondsToSelector:@selector(tabView:didDropTabViewItem:inTabBar:joiningGroupWithID:)]) {
        [sourceDelegate tabView:[[self sourceTabBar] tabView]
             didDropTabViewItem:[[self draggedCell] representedObject]
                       inTabBar:control
             joiningGroupWithID:nil];
    }
    [control sanityCheck:@"add dragged tab to new window"];
}

- (void)cancelDrag {
    if (_draggedGroupMembers.count > 0) {
        // Group snap-back: restore the whole block to the source.
        [self restoreDraggedGroupToSource];
        [self showDraggedSelectionShownItemInSource];
    } else {
        // _draggedCellIndex was captured in the chip-free world at drag start;
        // strip the mid-drag chips so the snap-back insert lands at that same
        // index. -finishDrag re-derives chips afterward. The drop slots go too,
        // or the index would count them.
        [self removeAllPlaceholdersFromTabBar:[self sourceTabBar]];
        [[self sourceTabBar] removeTabGroupChipCellsKeepingOrder];
        // Clamp in case tabs closed during the drag.
        NSMutableArray *cells = [[self sourceTabBar] cells];
        const NSUInteger index = MIN((NSUInteger)MAX(0, [self draggedCellIndex]), cells.count);
        [cells insertObject:[self draggedCell] atIndex:index];
    }
    [[[self sourceTabBar] window] setAlphaValue:1];  // Make the window visible again.
    [[[self sourceTabBar] window] orderFront:nil];
    [[self sourceTabBar] dragDidFinish];
}

// A group was dropped outside any tab bar: tear it off into a new window at the
// drop origin (or snap back if a new window isn't warranted).
- (void)performGroupTearOffAtScreenPoint:(NSPoint)origin {
    NSMutableArray<NSTabViewItem *> *items = [NSMutableArray array];
    for (PSMTabBarCell *c in _draggedGroupMembers) {
        if ([c representedObject]) {
            [items addObject:[c representedObject]];
        }
    }
    NSString *gid = [[_draggedGroupID retain] autorelease];
    [self restoreDraggedGroupToSource];
    id delegate = [[self sourceTabBar] delegate];
    if (items.count > 0 &&
        [delegate respondsToSelector:@selector(tabView:tearOffGroupWithID:members:atScreenPoint:)]) {
        [delegate tabView:[[self sourceTabBar] tabView]
       tearOffGroupWithID:gid
                  members:items
            atScreenPoint:origin];
    }
}

- (void)draggedImageEndedAt:(NSPoint)aPoint operation:(NSDragOperation)operation {
    if (![self isDragging]) {
        // There was not a successful drop (performDragOperation).
        return;
    }
    const BOOL releasedNearSourceBar = _deferredSourceTabBarExit && [self dragIsLockedToSourceTabBar];
    // Right by the source bar with no slot to drop into, as when it refused
    // the tab and then stopped, snaps back too. Keep in sync with
    // -releaseWouldSnapBack.
    if (_refusingTabBar ||
        (releasedNearSourceBar && ([self sourceTabBarRefusesDrop] || ![self destinationTabBar]))) {
        // Released over, or right by, a bar that won't take the tab. Put it
        // back where it was.
        DLog(@"Drop refused by %p; snapping back", _refusingTabBar ?: [self sourceTabBar]);
        _deferredSourceTabBarExit = NO;
        PSMTabBarControl *source = [[[self sourceTabBar] retain] autorelease];
        [self cancelDrag];
        [[NSNotificationCenter defaultCenter] postNotificationName:PSMTabDragDidEndNotification object:nil];
        [self finishDrag];
        [source sanityCheck:@"draggedImageEndedAt - refused"];
        return;
    }
    if (releasedNearSourceBar) {
        // Released off the source bar but too close to it to mean anything but a
        // reorder. Every other drop target refused the tab, so AppKit calls this a
        // failed drop. Drop the tab into the slot it was tracking instead.
        _deferredSourceTabBarExit = NO;
        [self performDragOperation:nil];
        return;
    }
    PSMTabBarControl *destination = [[[self destinationTabBar] retain] autorelease];
    PSMTabBarControl *source = [[[self sourceTabBar] retain] autorelease];
    id sourceDelegate = [[self sourceTabBar] delegate];

    const NSPoint origin = [self topLeftPointOfDragViewWindowForMouseLocation:aPoint];
    BOOL moveSourceWindow = NO;
    if (_draggingSelection && [self draggedSelectionIsWholeSourceBar]) {
        // Every tab in the window was dragged out of it. A new window would
        // leave this one empty, so move this one there instead, as for a
        // window's only tab. Snap back where its tab would.
        if ([self shouldCreateNewWindowOnDrop:&moveSourceWindow] || moveSourceWindow) {
            DLog(@"Whole-window selection dropped outside any bar; moving the window");
            [self cancelDragMovingWindowTo:origin];
        } else {
            [self cancelDrag];
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:PSMTabDragDidEndNotification object:nil];
        [self finishDrag];
        [source sanityCheck:@"draggedImageEndedAt - whole-window selection"];
        return;
    }
    if (_draggedGroupID || _draggingSelection) {
        // A group or a selection dropped outside any bar: tear it off whole,
        // else snap back.
        if ([self shouldCreateNewWindowOnDrop:&moveSourceWindow]) {
            if (_draggingSelection) {
                [self performSelectionTearOffAtScreenPoint:origin];
            } else {
                [self performGroupTearOffAtScreenPoint:origin];
            }
        } else {
            [self cancelDrag];
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:PSMTabDragDidEndNotification object:nil];
        [self finishDrag];
        [source sanityCheck:@"draggedImageEndedAt - group source"];
        [destination sanityCheck:@"draggedImageEndedAt - group destination"];
        return;
    }
    if ([self shouldCreateNewWindowOnDrop:&moveSourceWindow]) {
        const CGFloat height = _dragViewWindow.frame.size.height;
        PSMTabBarControl *control = [sourceDelegate tabView:[[self sourceTabBar] tabView]
                             newTabBarForDraggedTabViewItem:[[self draggedCell] representedObject]
                                                    atPoint:origin];

        [self createNewWindowWithTabBar:control height:height origin:origin];

    } else if (moveSourceWindow) {
        [self cancelDragMovingWindowTo:origin];
    } else {
        [self cancelDrag];
    }

    [[NSNotificationCenter defaultCenter] postNotificationName:PSMTabDragDidEndNotification object:nil];

    [self finishDrag];

    [source sanityCheck:@"draggedImageEndedAt - source"];
    [destination sanityCheck:@"draggedImageEndedAt - destination"];
}

- (void)cancelDragMovingWindowTo:(const NSPoint)origin {
    const CGFloat height = _dragViewWindow.frame.size.height;
    NSWindow *window = self.sourceTabBar.window;
    [self cancelDrag];

    switch (self.sourceTabBar.tabLocation) {
        case PSMTab_BottomTab: {
            NSPoint bottomLeft = origin;
            bottomLeft.y -= height;
            [window setFrameOrigin:bottomLeft];
            break;
        }
        case PSMTab_LeftTab:
        case PSMTab_RightTab:
        case PSMTab_TopTab: {
            NSPoint topLeft = origin;
            [window setFrameTopLeftPoint:topLeft];
            break;
        }
    }
}

- (BOOL)isDraggingTabGroup {
    return _draggedGroupID != nil;
}

- (BOOL)isDraggingSelectedTabs {
    return _draggingSelection;
}

// Whether the selection being dragged is every tab in its window.
- (BOOL)draggedSelectionIsWholeSourceBar {
    const NSInteger count = [[[self sourceTabBar] tabView] numberOfTabViewItems];
    return _draggingSelection && count > 0 && (NSInteger)_draggedGroupMembers.count >= count;
}

// Whether a release now would snap back: over a bar that refuses the tab, or
// right by its own bar while that refuses it (see -draggedImageEndedAt:...).
- (BOOL)releaseWouldSnapBack {
    return (_refusingTabBar != nil ||
            (_deferredSourceTabBarExit &&
             [self dragIsLockedToSourceTabBar] &&
             ([self sourceTabBarRefusesDrop] || ![self destinationTabBar])));
}

// Shows the not-allowed cursor while a release would snap back, so it isn't
// a surprise, and the closed hand otherwise.
- (void)updateRefusalCursor {
    if ([self releaseWouldSnapBack]) {
        // Set on every update, since something else may have set it since.
        [[NSCursor operationNotAllowedCursor] set];
        _showingNotAllowedCursor = YES;
    } else if (_showingNotAllowedCursor) {
        _showingNotAllowedCursor = NO;
        [[NSCursor closedHandCursor] set];
    }
}

- (void)setRefusingTabBar:(PSMTabBarControl *)control {
    if (control == _refusingTabBar) {
        [self updateRefusalCursor];
        // Called on every drag update while a bar refuses; act once.
        return;
    }
    _refusingTabBar = control;
    [self updateRefusalCursor];
    if (control && _dragViewWindow) {
        // A release here snaps back, so don't promise a new window.
        [_fadeTimer invalidate];
        _fadeTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 30.0
                                                      target:self
                                                    selector:@selector(fadeOutDragWindow:)
                                                    userInfo:nil
                                                     repeats:YES];
    }
    if (control && control == [self destinationTabBar]) {
        // Don't open a gap in a bar that won't take the tab. Its placeholders
        // close as if the drag had left it, but there's no tear-off preview:
        // a release here snaps back.
        [self setDestinationTabBar:nil];
        [self setCurrentMouseLoc:NSMakePoint(-1.0, -1.0)];
        [self resetCollapsedDragTargetingState];
    }
}

- (void)clearRefusingTabBar:(PSMTabBarControl *)control {
    if (_refusingTabBar == control) {
        _refusingTabBar = nil;
        [self updateRefusalCursor];
    }
}

- (BOOL)draggedTabIsAloneInSourceBar {
    return [[[self sourceTabBar] tabView] numberOfTabViewItems] <= 1;
}

// Whether the source bar refuses its own tab, as during a tab bar search: the
// tab can leave it but not be reordered in it.
- (BOOL)sourceTabBarRefusesDrop {
    if ([self draggedTabIsAloneInSourceBar]) {
        // Declined because there's nowhere to put it, not refused: dragging
        // a window's only tab moves the window.
        return NO;
    }
    id delegate = [[self sourceTabBar] delegate];
    return ([delegate respondsToSelector:@selector(tabView:shouldDropTabViewItem:inTabBar:moveSourceWindow:)] &&
            ![delegate tabView:[[self sourceTabBar] tabView]
         shouldDropTabViewItem:[[self draggedCell] representedObject]
                      inTabBar:[self sourceTabBar]
              moveSourceWindow:nil]);
}

- (void)finishDrag {
    ILog(@"Drag of %p finished from\n%@", [self sourceTabBar], [NSThread callStackSymbols]);
    _refusingTabBar = nil;
    if (_showingNotAllowedCursor) {
        _showingNotAllowedCursor = NO;
        [[NSCursor arrowCursor] set];
    }
    _dragScrollBar = nil;
    _dragScrollNudge = 0;

#if PSM_DEBUG_DRAG_PERFORMANCE
    // Close timestamp overlay
    [self closeTimestampWindow];
#endif

#if PSM_DEBUG_DRAG_PERFORMANCE
    double elapsed = _pollingFirstEventTime > 0 ? (CACurrentMediaTime() - _pollingFirstEventTime) : 0;
    double avgRate = elapsed > 0 ? (_pollingEventCount / elapsed) : 0;
    NSLog(@"[PSMTabDrag] Stopping mouse tracking. Total updates: %d over %.2fs (avg %.1f updates/sec)",
          _pollingEventCount, elapsed, avgRate);
#endif
    [self.dragSessionDriver stopMouseTracking];

    [[self sourceTabBar] dragDidFinish];
    if ([[[self sourceTabBar] tabView] numberOfTabViewItems] == 0 &&
        [[[self sourceTabBar] delegate] respondsToSelector:@selector(tabView:closeWindowForLastTabViewItem:)]) {
        [[[self sourceTabBar] delegate] tabView:[[self sourceTabBar] tabView]
                  closeWindowForLastTabViewItem:[[self draggedCell] representedObject]];
    }

    if (_dragTabWindow) {
        [_dragTabWindow orderOut:nil];
        [_dragTabWindow release];
        _dragTabWindow = nil;
    }

    if (_dragViewWindow) {
        [_dragViewWindow orderOut:nil];
        [_dragViewWindow release];
        _dragViewWindow = nil;
    }

    const BOOL wasDragging = self.isDragging;
    [self setIsDragging:NO];
    _dragWindowOriginInitialized = NO;
    _dragCanLockToSourceTabBar = NO;
    _deferredSourceTabBarExit = NO;
    [self removeAllPlaceholdersFromTabBar:[self sourceTabBar]];
    // The drag ran chip-free (see distributePlaceholdersInTabBar:); now
    // that the reorder is committed, re-derive chip cells from the new tab
    // order and relayout.
    [[self sourceTabBar] normalizeTabGroupChipCells];
    [[self sourceTabBar] update];
    [self setSourceTabBar:nil];
    [self setDestinationTabBar:nil];
    for (PSMTabBarControl *tabBar in _participatingTabBars) {
        [self removeAllPlaceholdersFromTabBar:tabBar];
        [tabBar normalizeTabGroupChipCells];
        [tabBar update];
    }
    [_participatingTabBars removeAllObjects];
    [self setDraggedCell:nil];
    [_draggedGroupID release];
    _draggedGroupID = nil;
    [_draggedGroupParentID release];
    _draggedGroupParentID = nil;
    [_draggedGroupMembers release];
    _draggedGroupMembers = nil;
    _draggedGroupCanNest = NO;
    _draggingSelection = NO;
    [_draggedSelectionIndexes release];
    _draggedSelectionIndexes = nil;
    [_draggedSelectionShownItem release];
    _draggedSelectionShownItem = nil;
    _haveGapChoiceMouse = NO;
    [self resetCollapsedDragTargetingState];
#if PSM_DEBUG_DRAG_PERFORMANCE
    NSLog(@"[PSMTabDrag] Stopping animation timer. Final FPS stats: %d frames recorded", (int)_timerFireTimes.count);
#endif
    [_animationTimer invalidate];
    _animationTimer = nil;
    [_sineCurveWidths removeAllObjects];
    [self setTargetCell:nil];
    self.temporarilyHiddenWindow = nil;
    [[self sourceTabBar] sanityCheck:@"finishDrag source"];
    [[self destinationTabBar] sanityCheck:@"finishDrag destination"];
    if (wasDragging) {
        [[NSNotificationCenter defaultCenter] postNotificationName:PSMTabDragDidEndNotification object:nil];
    }
}

- (NSString *)collapsedGroupJoinTargetIdentifier {
    return _collapsedGroupJoinTargetID;
}

- (void)moveDragTabWindowForMouseLocation:(NSPoint)aPoint {
    [_dragTabWindow setFrameTopLeftPoint:NSMakePoint(aPoint.x - _dragTabOffset.width,
                                                     aPoint.y - _dragTabOffset.height)];
}

- (void)draggingBeganAt:(NSPoint)aPoint {
    ILog(@"Drag of %p began with current event %@ in window with frame %@ from\n%@", [self sourceTabBar], [NSApp currentEvent], NSStringFromRect(self.sourceTabBar.window.frame), [NSThread callStackSymbols]);
    if (_dragTabWindow) {
        // Remember the initial drag window origin so it can stay stable along the
        // cross-axis until movement exceeds a threshold.
        _initialDragWindowOrigin = NSMakePoint(aPoint.x - _dragTabOffset.width,
                                               aPoint.y - _dragTabOffset.height);
        _dragThresholdExceeded = NO;
        _dragWindowOriginInitialized = YES;

        [self moveDragTabWindowForMouseLocation:aPoint];

        if ([[[self sourceTabBar] tabView] numberOfTabViewItems] == 1) {
            [self draggingExitedTabBar:[self sourceTabBar]];
            [_dragTabWindow setAlphaValue:0.0];
        }
    }
}

- (NSPoint)topLeftPointOfDragViewWindowForMouseLocation:(NSPoint)mouseLocation {
    NSPoint aPoint = mouseLocation;
    aPoint.y -= [_dragTabWindow frame].size.height;
    aPoint.x -= _dragWindowOffset.width;
    aPoint.y += _dragWindowOffset.height;
    return aPoint;
}

// How far the pointer must move across the tab bar (Y for horizontal bars, X for
// vertical) before the drag leaves its rails. A drag that can lock to its source
// bar gets a generous allowance so a sloppy reorder doesn't tear the tab off or
// drop it into a pane. Such a drag also gets this allowance past its window's
// edges along the bar.
- (CGFloat)dragThreshold {
    if ([[self sourceTabBar] orientation] == PSMTabBarHorizontalOrientation) {
        return _dragCanLockToSourceTabBar ? 40.0 : 20.0;
    }
    return 40.0;
}

- (void)updateDragThresholdForMouseLocation:(NSPoint)mouseLocation {
    // Pinned tabs never exceed the threshold, so they can never be dragged out to a
    // new window.
    if (_dragThresholdExceeded || !_dragWindowOriginInitialized || [[self draggedCell] isPinned]) {
        return;
    }
    const NSPoint windowOrigin = NSMakePoint(mouseLocation.x - _dragTabOffset.width,
                                             mouseLocation.y - _dragTabOffset.height);
    PSMTabBarControl *source = [self sourceTabBar];
    // A source bar with no window (its window closed mid-drag) gives a zero frame,
    // so the drag almost always unlocks, which is all it can sensibly do.
    const NSRect windowFrame = source.window.frame;
    const CGFloat threshold = [self dragThreshold];
    CGFloat deviation;
    CGFloat pastWindowEdge;
    if ([source orientation] == PSMTabBarHorizontalOrientation) {
        deviation = fabs(windowOrigin.y - _initialDragWindowOrigin.y);
        pastWindowEdge = _dragCanLockToSourceTabBar ? MAX(NSMinX(windowFrame) - mouseLocation.x, mouseLocation.x - NSMaxX(windowFrame)) : 0;
    } else {
        deviation = fabs(windowOrigin.x - _initialDragWindowOrigin.x);
        pastWindowEdge = _dragCanLockToSourceTabBar ? MAX(NSMinY(windowFrame) - mouseLocation.y, mouseLocation.y - NSMaxY(windowFrame)) : 0;
    }
    // The bar ends at its window's edges, so a drag that goes well past them along
    // the bar is not a reorder either. Otherwise a tab dragged straight off the end
    // of a vertical bar toward a window above or below could never leave. The same
    // allowance as across the bar keeps a small overshoot a reorder. A drag that
    // can't lock has nothing to free, so this leaves it alone.
    if (deviation <= threshold && pastWindowEdge <= threshold) {
        return;
    }
    DLog(@"Tab drag exceeded its threshold with deviation %f, %f past the window edge", deviation, pastWindowEdge);
    _dragThresholdExceeded = YES;
    [self replayDeferredSourceTabBarExit];
}

// The drag just unlocked. If AppKit said the pointer left the source bar while it
// was locked, act on that now.
- (void)replayDeferredSourceTabBarExit {
    if (!_deferredSourceTabBarExit) {
        return;
    }
    _deferredSourceTabBarExit = NO;
    PSMTabBarControl *source = [self sourceTabBar];
    const NSPoint pointInWindow = [source.window convertPointFromScreen:self.dragSessionDriver.currentMouseLocation];
    if (NSPointInRect([source convertPoint:pointInWindow fromView:nil], source.bounds)) {
        DLog(@"Pointer is back over the source tab bar; not replaying its exit");
        return;
    }
    DLog(@"Replaying deferred exit from source tab bar %@", source);
    [self draggingExitedTabBar:source];
}

- (BOOL)dragIsLockedToSourceTabBar {
    if (![self isDragging] || !_dragCanLockToSourceTabBar) {
        return NO;
    }
    [self updateDragThresholdForMouseLocation:self.dragSessionDriver.currentMouseLocation];
    return !_dragThresholdExceeded;
}

- (BOOL)shouldDeferDraggingExitFromTabBar:(PSMTabBarControl *)control {
    if (control != [self sourceTabBar] || ![self dragIsLockedToSourceTabBar]) {
        return NO;
    }
    DLog(@"Deferring exit from source tab bar %@ because the drag is locked to it", control);
    _deferredSourceTabBarExit = YES;
    return YES;
}

// Adjusts the mouse location to keep the drag window stable along the cross-axis
// (Y for horizontal tab bars, X for vertical) until movement exceeds a threshold.
- (NSPoint)adjustedMouseLocationForDrag:(NSPoint)mouseLocation {
    [self updateDragThresholdForMouseLocation:mouseLocation];
    if (_dragThresholdExceeded) {
        return mouseLocation;
    }

    // Clamp to initial position along the cross-axis.
    if ([[self sourceTabBar] orientation] == PSMTabBarHorizontalOrientation) {
        mouseLocation.y = _initialDragWindowOrigin.y + _dragTabOffset.height;
    } else {
        mouseLocation.x = _initialDragWindowOrigin.x + _dragTabOffset.width;
    }
    return mouseLocation;
}

#if PSM_DEBUG_DRAG_PERFORMANCE
- (void)createTimestampWindow {
    // Create a small overlay window to show the current timestamp with microsecond precision
    // Position it at top-left of main screen, below menu bar
    NSScreen *mainScreen = [NSScreen mainScreen];
    CGFloat screenHeight = mainScreen.frame.size.height;
    CGFloat windowWidth = 280;
    CGFloat windowHeight = 30;
    // Position near top-left, accounting for menu bar (~25px)
    NSRect frame = NSMakeRect(20, screenHeight - windowHeight - 50, windowWidth, windowHeight);

    _timestampWindow = [[NSWindow alloc] initWithContentRect:frame
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    [_timestampWindow setLevel:NSStatusWindowLevel + 1];
    [_timestampWindow setOpaque:NO];
    [_timestampWindow setBackgroundColor:[NSColor colorWithCalibratedWhite:0.0 alpha:0.8]];
    [_timestampWindow setIgnoresMouseEvents:YES];

    _timestampLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(5, 5, 270, 20)];
    [_timestampLabel setBezeled:NO];
    [_timestampLabel setDrawsBackground:NO];
    [_timestampLabel setEditable:NO];
    [_timestampLabel setSelectable:NO];
    [_timestampLabel setTextColor:[NSColor greenColor]];
    [_timestampLabel setFont:[NSFont monospacedSystemFontOfSize:14 weight:NSFontWeightMedium]];
    [_timestampLabel setAlignment:NSTextAlignmentCenter];

    [[_timestampWindow contentView] addSubview:_timestampLabel];
    [_timestampWindow orderFront:nil];

    [self updateTimestampDisplay];
}

- (void)updateTimestampDisplay {
    if (!_timestampWindow) return;

    // Get current time with microsecond precision
    struct timeval tv;
    gettimeofday(&tv, NULL);

    // Format as HH:MM:SS.microseconds
    time_t rawtime = tv.tv_sec;
    struct tm *timeinfo = localtime(&rawtime);

    NSString *timestamp = [NSString stringWithFormat:@"%02d:%02d:%02d.%06d",
                          timeinfo->tm_hour,
                          timeinfo->tm_min,
                          timeinfo->tm_sec,
                          tv.tv_usec];

    [_timestampLabel setStringValue:timestamp];
}

- (void)closeTimestampWindow {
    if (_timestampWindow) {
        [_timestampWindow orderOut:nil];
        [_timestampLabel release];
        _timestampLabel = nil;
        [_timestampWindow release];
        _timestampWindow = nil;
    }
}
#endif

- (void)displayLinkDidFire {
    if (self.isDragging) {
        // Entering or leaving the area right by a refusing source bar.
        [self updateRefusalCursor];
    }
    if (!self.isDragging || !_dragTabWindow || !_dragWindowOriginInitialized) {
        return;
    }

#if PSM_DEBUG_DRAG_PERFORMANCE
    // Update timestamp display
    [self updateTimestampDisplay];
#endif

    // Current pointer location in screen coordinates -- the same coordinate
    // system used by draggingSession:movedToPoint:. Comes from the driver so a
    // simulated drag can supply positions no pointer ever visited.
    NSPoint screenPoint = self.dragSessionDriver.currentMouseLocation;

    // Skip if mouse hasn't moved
    if (NSEqualPoints(screenPoint, _lastPolledMouseLocation)) {
        return;
    }
    _lastPolledMouseLocation = screenPoint;

#if PSM_DEBUG_DRAG_PERFORMANCE
    CFAbsoluteTime now = CACurrentMediaTime();
    _pollingEventCount++;

    if (_pollingFirstEventTime == 0) {
        _pollingFirstEventTime = now;
    }

    double sinceLast = _pollingLastEventTime > 0 ? (now - _pollingLastEventTime) * 1000 : 0;
    double elapsed = now - _pollingFirstEventTime;
    double avgRate = elapsed > 0 ? (_pollingEventCount / elapsed) : 0;

    // Log every 60th update, or first 3
    if (_pollingEventCount <= 3 || _pollingEventCount % 60 == 0) {
        NSLog(@"[PSMTabDrag] DisplayLink #%d: interval=%.1fms, avg=%.1f updates/sec, pos=(%.0f, %.0f)",
              _pollingEventCount, sinceLast, avgRate, screenPoint.x, screenPoint.y);
    }
    _pollingLastEventTime = now;
#endif

    // Apply the cross-axis clamping logic and update window positions
    NSPoint adjustedPoint = [self adjustedMouseLocationForDrag:screenPoint];
    [self moveDragTabWindowForMouseLocation:adjustedPoint];

    if (_deferredSourceTabBarExit) {
        // The pointer is off the source bar but the drag is still locked to it, so
        // AppKit no longer reports positions over the bar. Follow the pointer along
        // the bar so the drop slot keeps tracking it.
        PSMTabBarControl *source = [self sourceTabBar];
        const NSPoint pointInWindow = [source.window convertPointFromScreen:adjustedPoint];
        [self setCurrentMouseLoc:[source convertPoint:pointInWindow fromView:nil]];
    }

    if (_dragViewWindow) {
        [_dragViewWindow setFrameTopLeftPoint:[self topLeftPointOfDragViewWindowForMouseLocation:adjustedPoint]];
    }
}

- (void)draggingMovedTo:(NSPoint)aPoint {
#if PSM_DEBUG_DRAG_PERFORMANCE
    static CFAbsoluteTime lastMoveTime = 0;
    static int moveCount = 0;
    CFAbsoluteTime now = CACurrentMediaTime();

    if (lastMoveTime > 0) {
        CFAbsoluteTime interval = now - lastMoveTime;
        moveCount++;
        // Log every 30th call to avoid spam
        if (moveCount % 30 == 0) {
            NSLog(@"[PSMTabDrag] draggingMovedTo interval: %.2fms (call #%d)", interval * 1000, moveCount);
        }
    }
    lastMoveTime = now;

    os_signpost_interval_begin(PSMTabDragLog(), OS_SIGNPOST_ID_EXCLUSIVE, "draggingMovedTo", "");
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
#endif

    if (_dragTabWindow) {
        // Don't update window position here - the polling timer handles it with
        // fresher coordinates. The NSDraggingSession callbacks are severely throttled
        // and provide stale positions that would cause the window to jump back.
        //
        // The polling timer in pollMouseLocation: uses [NSEvent mouseLocation] which
        // returns current coordinates, unlike the lagging draggingSession:movedToPoint:.
    }

#if PSM_DEBUG_DRAG_PERFORMANCE
    CFAbsoluteTime end = CFAbsoluteTimeGetCurrent();
    if ((end - start) * 1000 > 1.0) {  // Only log if > 1ms
        NSLog(@"[PSMTabDrag] draggingMovedTo took %.2fms", (end - start) * 1000);
    }
    os_signpost_interval_end(PSMTabDragLog(), OS_SIGNPOST_ID_EXCLUSIVE, "draggingMovedTo", "");
#endif
}

- (void)fadeInDragWindow:(NSTimer *)timer {
    float value = [_dragViewWindow alphaValue];
    if (value >= kPSMTabDragWindowAlpha || _dragTabWindow == nil) {
        [timer invalidate];
        _fadeTimer = nil;
    } else {
        [_dragTabWindow setAlphaValue:[_dragTabWindow alphaValue] - 0.15];
        [_dragViewWindow setAlphaValue:value + 0.15];
    }
}

- (void)fadeOutDragWindow:(NSTimer *)timer {
    float value = [_dragViewWindow alphaValue];
    if (value <= 0.0) {
        [_dragViewWindow setAlphaValue:0.0];
        [_dragTabWindow setAlphaValue:kPSMTabDragWindowAlpha];

        [timer invalidate];
        _fadeTimer = nil;
    } else {
        if ([_dragTabWindow alphaValue] < kPSMTabDragWindowAlpha) {
            [_dragTabWindow setAlphaValue:[_dragTabWindow alphaValue] + 0.15];
        }
        [_dragViewWindow setAlphaValue:value - 0.15];
    }
}

#pragma mark -
#pragma mark Animation

- (void)animateDrag:(NSTimer *)timer {
#if PSM_DEBUG_DRAG_PERFORMANCE
    os_signpost_interval_begin(PSMTabDragLog(), OS_SIGNPOST_ID_EXCLUSIVE, "animateDrag", "");
    CFAbsoluteTime overallStart = CFAbsoluteTimeGetCurrent();

    // Track frame rate over the last 5 seconds.
    CFAbsoluteTime now = CACurrentMediaTime();
    [_timerFireTimes addObject:@(now)];
    const CFAbsoluteTime windowSeconds = 5.0;
    while (_timerFireTimes.count > 0 && (now - _timerFireTimes.firstObject.doubleValue) > windowSeconds) {
        [_timerFireTimes removeObjectAtIndex:0];
    }
    if (_timerFireTimes.count > 1) {
        CFAbsoluteTime windowStart = _timerFireTimes.firstObject.doubleValue;
        CFAbsoluteTime elapsed = now - windowStart;
        double fps = (_timerFireTimes.count - 1) / elapsed;
        NSLog(@"[PSMTabDrag] Timer effective FPS over last %.1fs: %.1f (%d frames)",
              elapsed, fps, (int)_timerFireTimes.count);
    }
#endif

    // Heartbeat: proves the animation is actually ticking during a live drag
    // (the timer starves if it is not registered for the tracking run-loop
    // mode). Sampled to stay cheap; RLog always records.
    static int animTickCount = 0;
    if ((++animTickCount % 30) == 1) {
        DLog(@"tabGroup: animTick #%d participating=%lu dest=%p src=%p",
             animTickCount, (unsigned long)_participatingTabBars.count,
             [self destinationTabBar], [self sourceTabBar]);
    }
    NSArray* objects = [_participatingTabBars allObjects];
    for (int i = 0; i < [objects count]; ++i) {
        PSMTabBarControl* tabBar = [objects objectAtIndex:i];
        if ([_participatingTabBars containsObject:tabBar]) {
#if PSM_DEBUG_DRAG_PERFORMANCE
            CFAbsoluteTime calcStart = CFAbsoluteTimeGetCurrent();
#endif
            [self calculateDragAnimationForTabBar:tabBar];
#if PSM_DEBUG_DRAG_PERFORMANCE
            CFAbsoluteTime calcEnd = CFAbsoluteTimeGetCurrent();
            NSLog(@"[PSMTabDrag] calculateDragAnimationForTabBar took %.2f ms", (calcEnd - calcStart) * 1000);

            CFAbsoluteTime displayStart = CFAbsoluteTimeGetCurrent();
#endif
            [[NSRunLoop currentRunLoop] performSelector:@selector(display)
                                                 target:tabBar
                                               argument:nil
                                                  order:1
                                                  modes:@[ NSEventTrackingRunLoopMode, NSDefaultRunLoopMode ]];
#if PSM_DEBUG_DRAG_PERFORMANCE
            CFAbsoluteTime displayEnd = CFAbsoluteTimeGetCurrent();
            NSLog(@"[PSMTabDrag] display scheduling took %.2f ms", (displayEnd - displayStart) * 1000);
#endif
        }
    }

#if PSM_DEBUG_DRAG_PERFORMANCE
    CFAbsoluteTime overallEnd = CFAbsoluteTimeGetCurrent();
    NSLog(@"[PSMTabDrag] animateDrag total took %.2f ms", (overallEnd - overallStart) * 1000);
    os_signpost_interval_end(PSMTabDragLog(), OS_SIGNPOST_ID_EXCLUSIVE, "animateDrag", "");
#endif
}

// YES if the placeholder at `index` touches a COLLAPSED group's run -- i.e. the
// nearest non-placeholder cell on either side (a collapsed group draws no visible
// members, so its run is the chip plus zero-width collapsed members) is a
// collapsed chip or a collapsed member. Such a slot must never animate open: a gap
// beside a collapsed pill shoves the pill run sideways (the field jitter). Slots
// between two real/expanded cells are unaffected and still open normally.
- (BOOL)placeholderAtIndex:(NSInteger)index isAdjacentToCollapsedRunInCells:(NSArray *)cells {
    const NSInteger count = (NSInteger)cells.count;
    // Scan right, skipping other placeholders, to the first non-placeholder cell.
    for (NSInteger j = index + 1; j < count; j++) {
        PSMTabBarCell *c = cells[j];
        if ([c isPlaceholder]) {
            continue;
        }
        if ([c isTabGroupChip] ? [self chipLeadsCollapsedRunInCells:cells atIndex:j]
                               : [self hiddenCell:c atIndex:j isInCollapsedRunInCells:cells]) {
            return YES;
        }
        break;  // a real tab or an expanded group's chip: not collapsed-adjacent
    }
    // Scan left similarly.
    for (NSInteger j = index - 1; j >= 0; j--) {
        PSMTabBarCell *c = cells[j];
        if ([c isPlaceholder]) {
            continue;
        }
        if ([c isTabGroupChip] ? [self chipLeadsCollapsedRunInCells:cells atIndex:j]
                               : [self hiddenCell:c atIndex:j isInCollapsedRunInCells:cells]) {
            return YES;
        }
        break;
    }
    return NO;
}

// The group that hides a hidden tab cell: its parent when that's collapsed,
// else its own group. Nil for a tab a search hides outside any group.
- (NSString *)groupHidingCell:(PSMTabBarCell *)cell {
    return cell.isTabGroupParentCollapsed ? cell.tabGroupParentIdentifier : cell.tabGroupIdentifier;
}

// Whether `cell` is a hidden member of a collapsed group (a pill). A tab bar
// search also hides tabs that are ungrouped, or in a group that shows others;
// those aren't part of a pill.
- (BOOL)hiddenCell:(PSMTabBarCell *)cell atIndex:(NSInteger)index isInCollapsedRunInCells:(NSArray *)cells {
    if (![cell isCollapsedHidden]) {
        return NO;
    }
    NSString *gid = [self groupHidingCell:cell];
    if (gid.length == 0) {
        return NO;
    }
    for (NSInteger k = index - 1; k >= 0; k--) {
        PSMTabBarCell *c = cells[k];
        if ([c isTabGroupChip] && [c.tabGroupIdentifier isEqualToString:gid]) {
            return [self chipLeadsCollapsedRunInCells:cells atIndex:k];
        }
    }
    return NO;
}

// YES if the group chip at `chipIndex` heads a COLLAPSED run: its run leads with a
// collapsed-group front slot (or a collapsed member) before any visible member.
- (BOOL)chipLeadsCollapsedRunInCells:(NSArray *)cells atIndex:(NSInteger)chipIndex {
    // Collapsed means every one of the group's tabs is hidden. A tab bar search
    // can hide some and show others, so the first tab alone doesn't tell.
    // A tab counts only if hidden by THIS group: a collapsed sub-group's tabs
    // are hidden though its parent may be expanded.
    NSString *gid = [cells[chipIndex] tabGroupIdentifier];
    const NSInteger count = (NSInteger)cells.count;
    BOOL sawMember = NO;
    BOOL passedSubgroupChip = NO;
    for (NSInteger k = chipIndex + 1; k < count; k++) {
        PSMTabBarCell *c = cells[k];
        if (c.isCollapsedGroupJoinSlot && !passedSubgroupChip) {
            return YES;  // this group's own front slot marks it collapsed
        }
        if ([c isPlaceholder]) {
            continue;
        }
        if (![c continuesRunOfTabGroup:gid]) {
            break;
        }
        if ([c isTabGroupChip]) {
            passedSubgroupChip = YES;  // a sub-group's chip inside this run
            continue;
        }
        if (![c isCollapsedByTabGroup:gid]) {
            return NO;  // a member this group doesn't hide -> expanded
        }
        sawMember = YES;
    }
    return sawMember;
}

// Along-axis origin (x on a horizontal bar) at which to hit-test a collapsed
// pill: its live origin with the drop slots BETWEEN it and its left-adjacent pill
// treated as CLOSED. Drop slots open and close as the target changes and
// physically shove the pills along the bar, so hit-testing the LIVE frames would
// feed back: opening the between gap slides the right pill off the cursor, flips
// the target, closes the gap, slides it back -- a moving-mouse jitter. Hit-testing
// the SETTLED origin instead keeps the pill-under-cursor stable no matter what the
// gaps do. Absorbing the placeholder extent between two ADJACENT pills pins their
// shared boundary so that feedback can't move it.
//
// But absorb ONLY back to the left-adjacent pill: a leading drop slot before the
// FIRST pill (or a slot before a pill whose left neighbor is a real tab) is a
// legitimate "drop before" position, and swallowing it would map the gap onto the
// pill and make dropping before the group impossible. With no left pill, hit-test
// the live frame (WYSIWYG) so the cursor can reach the gap to the pill's left.
- (CGFloat)settledAlongOriginForChipAtIndex:(NSInteger)chipIndex
                                    inCells:(NSArray *)cells
                                    control:(PSMTabBarControl *)control {
    PSMTabBarCell *chip = cells[chipIndex];
    const BOOL horizontal = ([control orientation] == PSMTabBarHorizontalOrientation);
    const CGFloat live = horizontal ? chip.frame.origin.x : chip.frame.origin.y;
    const NSInteger leftPill = [self collapsedGroupChipAtIndex:chipIndex adjacentPillChipIndexInCells:cells direction:-1];
    if (leftPill == NSNotFound) {
        return live;
    }
    const CGFloat intercellSpacing = [[control style] intercellSpacing];
    const CGFloat slotScale = [self dropSlotScaleForTabBar:control];
    const CGFloat fullExtent = ((_sineCurveWidths.count > 0)
                                ? [[_sineCurveWidths lastObject] floatValue]
                                : 0) * slotScale;
    CGFloat displacement = 0;
    for (NSInteger j = leftPill + 1; j < chipIndex; j++) {
        PSMTabBarCell *c = cells[j];
        if ([c isPlaceholder]) {
            const CGFloat w = horizontal ? c.frame.size.width : c.frame.size.height;
            displacement += w;
            if (fullExtent > 0) {
                displacement += intercellSpacing * MIN(1.0, w / fullExtent);
            }
        }
    }
    return live - displacement;
}

- (void)calculateDragAnimationForTabBar:(PSMTabBarControl *)control {
#if PSM_DEBUG_DRAG_PERFORMANCE
    os_signpost_interval_begin(PSMTabDragLog(), OS_SIGNPOST_ID_EXCLUSIVE, "calculateDragAnimation", "");
    CFAbsoluteTime targetCellStart = CFAbsoluteTimeGetCurrent();
#endif

    BOOL removeFlag = YES;
    // NOTE: _collapsedDropSettled is a persistent Schmitt-trigger latch updated in
    // the target section below; it must NOT be reset per tick here or the latch is
    // destroyed (it would re-arm every steady tick and jitter). It is only read by
    // the reposition loop for the destination bar's target cell, so a stale value on
    // a non-destination bar is harmless (no cell there equals the target).
    NSArray *cells = [control cells];
    int i, cellCount = [cells count];
    // A scrollable bar starts its layout shifted by the scroll offset (up for a vertical bar, left for
    // a horizontal one), so the dragged cells line up with the scrolled positions reallyUpdate: gave
    // the rest. scrollOffset is 0 when scrolling is off, so this is a no-op there.
    const float leadingMargin = ([control orientation] == PSMTabBarHorizontalOrientation
                                 ? [[control style] leftMarginForTabBarControl]
                                 : [[control style] topMarginForTabBarControl]);
    float position = leadingMargin - [control scrollOffset];
    if (control == _dragScrollBar) {
        // Auto-scroll: shift the walk so the targeted drop slot is revealed.
        position -= _dragScrollNudge;
    }

    // identify target cell
    // mouse at beginning of tabs
    NSPoint mouseLoc = [self currentMouseLoc];
    PSMTabBarCell *proposedTarget = nil;
    NSRect overCellRect = NSZeroRect;
    PSMTabBarCell *overCell = nil;

    if ([self destinationTabBar] == control) {
        removeFlag = NO;
        // -cellForPoint: skips chips, so a chip hover is handled explicitly below.
        const BOOL horizontalAxis = ([control orientation] == PSMTabBarHorizontalOrientation);
        // Which collapsed chip is under the cursor NOW. Hit-test against the pill's
        // SETTLED position (all drop slots closed), NOT its live frame, so a gap
        // opening beside a pill can't slide it out from under the cursor and feed
        // back: the pill-under-cursor stays put at a fixed mouse without any target
        // freeze. Along-axis only: on a horizontal bar the pill spans the full
        // height, and cross-axis jitter must never perturb the decision.
        PSMTabBarCell *chipUnderMouse = nil;
        PSMTabBarCell *settledOriginChip = nil;    // the chip chipUnderMouseSettledOrigin is for
        CGFloat chipUnderMouseSettledOrigin = 0;   // reused by the thirds branch below
        const CGFloat alongMouse = horizontalAxis ? mouseLoc.x : mouseLoc.y;
        // Memoize each chip's settled origin: the loop needs it for the chip itself
        // AND for its right-neighbor pill (the seam extension), so without this each
        // pill's origin is computed twice per frame (once as a neighbor, once when the
        // loop reaches it). settledCellCount guards the C arrays.
        const NSInteger settledCellCount = (NSInteger)cells.count;
        CGFloat *chipSettled = malloc(MAX(1, settledCellCount) * sizeof(CGFloat));
        BOOL *chipSettledValid = calloc(MAX(1, settledCellCount), sizeof(BOOL));
#define PSM_SETTLED_ORIGIN(i) (chipSettledValid[(i)] ? chipSettled[(i)] : \
    (chipSettledValid[(i)] = YES, chipSettled[(i)] = [self settledAlongOriginForChipAtIndex:(i) inCells:cells control:control]))
        for (NSInteger idx = 0; idx < settledCellCount; idx++) {
            PSMTabBarCell *c = cells[idx];
            if (![c isTabGroupChip]) {
                continue;
            }
            const CGFloat lo = PSM_SETTLED_ORIGIN(idx);
            const CGFloat len = horizontalAxis ? c.frame.size.width : c.frame.size.height;
            CGFloat hi = lo + len;
            // Adjacent collapsed pills are separated only by zero-width members and
            // the (settled-closed) between slot, plus a little intercell spacing --
            // a thin SEAM between their drawn frames. Extend this pill's hit region
            // to abut the next pill so the cursor can't fall into the seam (which
            // would drop to the positional fallback and flip the target as the
            // between gap opens). The seam lies past the pill's drawn width, so it
            // reads as this pill's far third -> "between", matching the boundary.
            // Only a pill gets the extension: an expanded group's chip would
            // swallow its whole run, up to the next pill.
            const NSInteger rightPill = ([self chipLeadsCollapsedRunInCells:cells atIndex:idx]
                                         ? [self collapsedGroupChipAtIndex:idx adjacentPillChipIndexInCells:cells direction:1]
                                         : NSNotFound);
            if (rightPill != NSNotFound && rightPill < settledCellCount) {
                hi = MAX(hi, PSM_SETTLED_ORIGIN(rightPill));
            }
            if (alongMouse >= lo && alongMouse < hi) {
                chipUnderMouse = c;
                settledOriginChip = c;
                chipUnderMouseSettledOrigin = lo;   // hoist for the thirds branch
                break;
            }
        }
#undef PSM_SETTLED_ORIGIN
        free(chipSettled);
        free(chipSettledValid);
        // Debounce WHICH pill (if any) the cursor is over (see _committedChipGid). The
        // frames the hit-test reads can be stale or transient for a single tick -- on
        // the FIRST tick after the drag enters (cells hold pre-drag positions until
        // the first layout pass repacks them) and mid-drag if the run is repositioned
        // between ticks. Any CHANGE (to a different pill, or off all pills) is held
        // for one tick and applied only when seen for TWO consecutive ticks:
        //   * a one-tick flip to a NEIGHBOR pill would blip the join highlight;
        //   * a one-tick flip to NONE would recompute a POSITIONAL target, opening a
        //     drop slot before the group that shoves the run sideways and snaps back
        //     (the visible "jitter").
        // While a change is pending we act on the still-committed pill (nil = "no
        // pill"), so the held state is what's applied. chipDebounce: 0=stable,
        // 1=just applied a change (recompute), 2=change pending (hold).
        NSString *rawChipGid = [chipUnderMouse tabGroupIdentifier];
        // nil stands for no pill. -isEqualToString: is declared nonnull and returns NO for nil,
        // so a nil that failed the pointer test differs.
        const BOOL rawEqualsCommitted = (rawChipGid == _committedChipGid) ||
            (_committedChipGid && [rawChipGid isEqualToString:_committedChipGid]);
        const BOOL rawEqualsPending = _chipChangePending &&
            ((rawChipGid == _pendingChipGid) ||
             (_pendingChipGid && [rawChipGid isEqualToString:_pendingChipGid]));
        NSInteger chipDebounce;
        if (rawEqualsCommitted) {
            // Stable on the committed pill (or stably off all pills): clear any
            // pending change and act on the committed state.
            _chipChangePending = NO;
            [_pendingChipGid release]; _pendingChipGid = nil;
            chipDebounce = 0;
        } else if (rawEqualsPending) {
            // The same change seen a SECOND consecutive tick: apply it (the new
            // committed pill may be nil, meaning the cursor really left all pills).
            [_committedChipGid release]; _committedChipGid = [rawChipGid copy];
            _chipChangePending = NO;
            [_pendingChipGid release]; _pendingChipGid = nil;
            chipDebounce = 1;
        } else {
            // First sighting of a change: remember it but keep acting on the committed
            // pill this tick (override the raw hit-test back to it).
            [_pendingChipGid release]; _pendingChipGid = [rawChipGid copy];
            _chipChangePending = YES;
            chipDebounce = 2;
            PSMTabBarCell *committed = nil;
            if (_committedChipGid != nil) {
                for (PSMTabBarCell *c in cells) {
                    if ([c isTabGroupChip] && [[c tabGroupIdentifier] isEqualToString:_committedChipGid]) {
                        committed = c;
                        break;
                    }
                }
            }
            chipUnderMouse = committed;
        }
        // Along-axis mouse motion since the target was last recomputed. Used only to
        // decide when the between/before gap may OPEN (it opens once the mouse pauses
        // -- see the gap latch after the target is finalized). Compare ONLY the
        // along-axis (x on a horizontal bar): cross-axis jitter, which a real mouse
        // always has, must not count as movement.
        const CGFloat alongNow = horizontalAxis ? mouseLoc.x : mouseLoc.y;
        const CGFloat alongPrev = horizontalAxis ? _collapsedDragLastTargetMouseLoc.x : _collapsedDragLastTargetMouseLoc.y;
        const BOOL mouseSteady = (_collapsedDragLastTargetMouseLoc.x != NSNotFound &&
                                  fabs(alongNow - alongPrev) < 0.5);
        // Refresh the steadiness baseline EVERY tick (not only on recompute ticks) so
        // mouseSteady always means "the mouse barely moved since LAST tick" = paused.
        // Updating only on recompute left a held tick comparing against a two-tick-old
        // position, mis-reporting steadiness if the mouse moved during the hold.
        // Track it whether or not this bar has collapsed-group join slots: a group
        // drag has none, yet the slots beside a collapsed group still open only
        // once the mouse pauses.
        _collapsedDragLastTargetMouseLoc = mouseLoc;
        // HOLD the current target only while a pill change is pending (debounce=2:
        // don't act on an unconfirmed one-tick reading -- this absorbs the one-frame
        // slot-before-group jitter). Otherwise recompute every tick: the settled
        // hit-test above makes the pill-under-cursor stable against an opening gap, so
        // a fixed mouse already recomputes the same target without needing a freeze.
        const BOOL holdTarget = (chipDebounce == 2 && [self targetCell] != nil);
        if (holdTarget) {
            proposedTarget = [self targetCell];
            // Keep the join id from naming a pill we are no longer committed to. The
            // recompute branch below is skipped while holding, so _collapsedGroupJoinTargetID
            // keeps last tick's value; if that no longer matches the committed
            // (debounced) pill -- e.g. the cursor moved off the pill or across to
            // another -- clear it, so a drop landing on this held frame can't join a
            // group the cursor has left. (We only ever CLEAR a mismatch, never
            // fabricate a join: a held between-zone target legitimately has no join
            // id, and must keep it nil.)
            // With no committed pill (nil) it is a mismatch: -isEqualToString: is declared
            // nonnull and returns NO for nil.
            if (_collapsedGroupJoinTargetID != nil &&
                (!_committedChipGid || ![_collapsedGroupJoinTargetID isEqualToString:_committedChipGid])) {
                [_collapsedGroupJoinTargetID release];
                _collapsedGroupJoinTargetID = nil;
            }
        } else {
        // Recompute below; the collapsed-group join highlight is set only while the
        // cursor is over a collapsed chip.
        [_collapsedGroupJoinTargetID release];
        _collapsedGroupJoinTargetID = nil;
        if (chipUnderMouse) {
            const NSInteger ci = [cells indexOfObject:chipUnderMouse];
            PSMTabBarCell *frontSlot = (ci + 1 < (NSInteger)cells.count) ? cells[ci + 1] : nil;
            const CGFloat mid = horizontalAxis ? NSMidX([chipUnderMouse frame]) : NSMidY([chipUnderMouse frame]);
            const CGFloat along = horizontalAxis ? mouseLoc.x : mouseLoc.y;
            DLog(@"tabGroup: chipHover gid=%@ ci=%ld frontSlotPH=%d frontSlotCollapsedJoin=%d frontSlotJoinGid=%@ along=%.1f mid=%.1f",
                 chipUnderMouse.tabGroupIdentifier ?: @"-", (long)ci,
                 (int)frontSlot.isPlaceholder, (int)frontSlot.isCollapsedGroupJoinSlot,
                 frontSlot.joinsTabGroupIdentifier ?: @"-", along, mid);
            if (frontSlot.isCollapsedGroupJoinSlot) {
                // COLLAPSED group: split the pill into THIRDS. The center third is
                // always a JOIN. An edge third is a "drop between" (a gap opens on
                // that side) ONLY when the neighbor on that side is another pill;
                // otherwise (a tab neighbor, or none) it too is a JOIN -- dropping
                // between a pill and a tab is done by hovering the TAB, not the pill.
                // SETTLED origin (see -settledAlongOriginForChip:): the thirds must
                // be pinned to where the pill rests, not to a frame the between gap
                // is currently shoving around, or the zone boundaries jitter too.
                // Reuse the value already computed in the hit-test loop when this is
                // the same chip (the common case); recompute only if the debounce
                // above swapped chipUnderMouse to a different (committed) pill.
                const CGFloat lo = (chipUnderMouse == settledOriginChip)
                    ? chipUnderMouseSettledOrigin
                    : [self settledAlongOriginForChipAtIndex:ci inCells:cells control:control];
                const CGFloat len = horizontalAxis ? NSWidth([chipUnderMouse frame]) : NSHeight([chipUnderMouse frame]);
                const CGFloat oneThird = lo + len / 3.0;
                const CGFloat twoThirds = lo + 2.0 * len / 3.0;
                // An edge third is a "between two pills" zone only when the neighbor
                // on that side is another pill. Resolve BOTH sides of a shared
                // boundary to the SAME slot -- the LEFT group's after-run slot --
                // else A's right third and B's left third target different slots and
                // fight (the layout oscillates as the cursor flips between them).
                NSInteger leftChipForBetween = NSNotFound;   // chip whose after-run slot is the gap
                // A collapsed sub-group that ends its parent's run: its right
                // third drops the tab into the parent as its last tab. Nothing
                // else reaches that slot, because the sub-group's tabs are hidden
                // and the gap after it holds only one join slot, so it isn't split.
                PSMTabBarCell *parentEndSlot = nil;
                if (along < oneThird) {
                    const NSInteger leftPill = [self collapsedGroupChipAtIndex:ci adjacentPillChipIndexInCells:cells direction:-1];
                    if (leftPill != NSNotFound) {
                        leftChipForBetween = leftPill;   // gap = slot after the LEFT group's run
                    }
                } else if (along >= twoThirds) {
                    parentEndSlot = [self parentEndSlotAfterCollapsedSubgroupAtChipIndex:ci inCells:cells];
                    if (!parentEndSlot &&
                        [self collapsedGroupChipAtIndex:ci adjacentPillChipIndexInCells:cells direction:1] != NSNotFound) {
                        leftChipForBetween = ci;         // gap = slot after THIS (left) group's run
                    }
                }
                const BOOL doJoin = (leftChipForBetween == NSNotFound && !parentEndSlot);
                if (parentEndSlot) {
                    proposedTarget = parentEndSlot;
                } else if (doJoin) {
                    // Highlight this pill; NO slot opens on or beside it.
                    [_collapsedGroupJoinTargetID release];
                    _collapsedGroupJoinTargetID = [chipUnderMouse.tabGroupIdentifier copy];
                    if ([self sourceTabBar] == [self destinationTabBar]) {
                        // Same window: freeze the drop gap where it is (the dragged
                        // tab's origin) so the layout holds.
                        proposedTarget = [self targetCell] ?: [self nonChipNeighborInCells:cells atIndex:ci direction:-1];
                    } else {
                        // From another window there is no origin gap. Target the
                        // front slot, which is kept CLOSED (see the animation loop),
                        // so NO gap opens -- neither on the pill nor before the first
                        // pill (an earlier anchor-before-the-pill grew a spurious
                        // "drop before" gap and shoved the pills right). The highlight
                        // holds even if this pill packs to a new resting position
                        // because the hit-test above uses settled origins, so the
                        // cursor keeps resolving to this same pill. On drop the tab
                        // joins as the group's first member.
                        proposedTarget = frontSlot;
                    }
                } else {
                    // Drop BETWEEN two adjacent pills. Both A's right third and B's
                    // left third resolve to the SAME slot -- the slot after the LEFT
                    // group's run -- so hovering either side opens one stable gap
                    // instead of two competing ones. (Identity, not geometry: the
                    // pills abut, so a point "just past" a pill lands inside its
                    // neighbor.)
                    //
                    // Fallback if that between-slot can't be found (a degenerate
                    // mid-drag layout): the slot BEFORE the left group -- a cell
                    // OUTSIDE the group's bracket, so the drop resolves as a non-join.
                    // NOT frontSlot: it sits inside the bracket, so the drop would be
                    // mis-classified as "join as the first member" -- the opposite of
                    // the "between" the user asked for.
                    proposedTarget = [self slotAfterCollapsedGroupRunAtChipIndex:leftChipForBetween inCells:cells]
                        ?: [self nonChipNeighborInCells:cells atIndex:leftChipForBetween direction:-1];
                }
            } else if (along < mid) {
                // Expanded group: split on the chip's midpoint, like dragging a tab
                // over an adjacent tab. Left half -> the slot before the group;
                // right half -> the front-of-group slot (drop among the members).
                proposedTarget = [self nonChipNeighborInCells:cells atIndex:ci direction:-1];
            } else if (frontSlot.isPlaceholder) {
                proposedTarget = frontSlot;
            } else {
                proposedTarget = [self nonChipNeighborInCells:cells atIndex:ci direction:1];
            }
            DLog(@"tabGroup: chipHover -> proposedTarget=%@ isPH=%d collapsedJoin=%d joinGid=%@",
                 proposedTarget ? NSStringFromClass([proposedTarget class]) : @"nil",
                 (int)proposedTarget.isPlaceholder, (int)proposedTarget.isCollapsedGroupJoinSlot,
                 proposedTarget.joinsTabGroupIdentifier ?: @"-");
        } else if (mouseLoc.x < [[control style] leftMarginForTabBarControl]) {
            proposedTarget = [cells objectAtIndex:0];
        } else {
            overCell = [control cellForPoint:mouseLoc cellFrame:&overCellRect];
            if (overCell) {
                const NSInteger overIndex = [cells indexOfObject:overCell];
                if ([overCell isPlaceholder]) {
                    // mouse among cells - placeholder
                    proposedTarget = [self slotInGapAroundPlaceholder:overCell
                                                              inCells:cells
                                                              atMouse:mouseLoc
                                                           horizontal:([control orientation] == PSMTabBarHorizontalOrientation)];
                } else if ([overCell isTabGroupChip]) {
                    // Over the group chip: aim for the drop slot just before the
                    // group. Chips are inert, never a drop target themselves.
                    proposedTarget = [self nonChipNeighborInCells:cells atIndex:overIndex direction:-1];
                } else {
                    // Over a real tab: pick the collapsed placeholder on the side
                    // the mouse favors, skipping any chip glued to the tab.
                    const BOOL horizontal = ([control orientation] == PSMTabBarHorizontalOrientation);
                    const CGFloat midpoint = (horizontal
                                              ? overCellRect.origin.x + overCellRect.size.width / 2.0
                                              : overCellRect.origin.y + overCellRect.size.height / 2.0);
                    const CGFloat mouseAlong = horizontal ? mouseLoc.x : mouseLoc.y;
                    const NSInteger direction = (mouseAlong < midpoint) ? -1 : 1;
                    proposedTarget = [self nonChipNeighborInCells:cells atIndex:overIndex direction:direction];
                }
                if (proposedTarget == nil) {
                    proposedTarget = overCell;
                }
            } else {
                // cellForPoint returns nil not just past the last tab but also
                // over a chip or the intercell gap around one (neither is
                // hit-tested). Treating any of those as "past the end" flings the
                // target to the last placeholder, which slides the chip back
                // under the mouse -> a jitter loop. Resolve positionally instead.
                proposedTarget = [self dropTargetForUnhitPoint:mouseLoc inControl:control cells:cells];
            }
        }
        }  // end: recompute target (else of the debounce-pending hold)

        // Apply hysteresis around the real tab's midpoint, not the collapsed placeholder edge.
        // Exempt an "end of group" join slot: it shares the gap past the last
        // member with the after-group slot, and hysteresis toward the after-group
        // slot would otherwise keep the join slot from ever opening when the group
        // is approached from the right (the last member's leading half jumps
        // straight to the between-members slot, skipping it). Let it open eagerly.
        PSMTabBarCell *currentTarget = [self targetCell];
        // The dead zone only makes sense when the current and proposed targets are
        // the two slots FLANKING overCell (the pair you toggle between as you cross
        // its midpoint). If the current target is elsewhere -- e.g. frozen on the
        // far side of a collapsed group while the cursor was over its pill -- then
        // holding it would strand the drop gap away from the cursor (the "no slot
        // opens to the left of the group" bug), so require that the current target
        // is overCell's flanking slot on the side the cursor is coming FROM.
        const NSInteger overIndexForHysteresis = overCell ? [cells indexOfObject:overCell] : NSNotFound;
        if (proposedTarget != currentTarget && currentTarget != nil && proposedTarget != nil &&
            overCell != nil && ![overCell isPlaceholder] &&
            proposedTarget.joinsTabGroupIdentifier.length == 0) {
            const CGFloat hysteresis = 8.0; // pixels of dead zone around the tab center
            const NSInteger proposedIndex = [cells indexOfObject:proposedTarget];
            const NSInteger currentIndex = [cells indexOfObject:currentTarget];
            const BOOL movingForward = proposedIndex > currentIndex;
            PSMTabBarCell *cameFromFlank = [self nonChipNeighborInCells:cells
                                                                atIndex:overIndexForHysteresis
                                                              direction:(movingForward ? -1 : 1)];
            if (cameFromFlank != nil && currentTarget != cameFromFlank) {
                // Current target isn't overCell's opposite flank: don't resist. But a
                // NIL flank means overCell is the FIRST/LAST tab (no cell on the
                // outward side), not a stranded far target -- there, keep the ordinary
                // dead-zone damping the pre-collapsed-group code applied, or the drop
                // target can flip a frame early at the bar ends.
            } else if ([control orientation] == PSMTabBarHorizontalOrientation) {
                const CGFloat boundary = overCellRect.origin.x + overCellRect.size.width / 2.0;
                if ((movingForward && mouseLoc.x < boundary + hysteresis) ||
                    (!movingForward && mouseLoc.x > boundary - hysteresis)) {
                    proposedTarget = currentTarget;
                }
            } else {
                const CGFloat boundary = overCellRect.origin.y + overCellRect.size.height / 2.0;
                if ((movingForward && mouseLoc.y < boundary + hysteresis) ||
                    (!movingForward && mouseLoc.y > boundary - hysteresis)) {
                    proposedTarget = currentTarget;
                }
            }
        }

        // Enforce pinned/unpinned boundary: don't show a drop spot in a prohibited zone.
        if (proposedTarget && ![proposedTarget isPlaceholder]) {
            NSInteger proposedIndex = [cells indexOfObject:proposedTarget];
            PSMTabBarCell *draggedCell = [self draggedCell];
            if (proposedIndex != NSNotFound && draggedCell) {
                // Find the last pinned cell index.
                NSInteger lastPinnedIndex = -1;
                for (NSInteger idx = 0; idx < (NSInteger)[cells count]; idx++) {
                    if ([[cells objectAtIndex:idx] isPinned]) {
                        lastPinnedIndex = idx;
                    }
                }
                if ([draggedCell isPinned]) {
                    // Pinned tab: clamp to the pinned zone.
                    if (proposedIndex > lastPinnedIndex + 1) {
                        proposedTarget = [cells objectAtIndex:lastPinnedIndex + 1];
                    }
                } else {
                    // Unpinned tab: keep out of the pinned zone.
                    if (lastPinnedIndex >= 0 && proposedIndex <= lastPinnedIndex) {
                        proposedTarget = [cells objectAtIndex:lastPinnedIndex + 1];
                    }
                }
            }
        }

        // A chip is inert and must never be the drop target (e.g. if a clamp or
        // lastVisibleTab landed on one); fall back to the slot just before it.
        if ([proposedTarget isTabGroupChip]) {
            proposedTarget = [self nonChipNeighborInCells:cells
                                                  atIndex:[cells indexOfObject:proposedTarget]
                                                direction:-1];
        }

        // A whole group can be dropped inside an expanded top-level group to
        // become its sub-group, if it has no sub-groups of its own. Any other
        // group's interior is off limits; snap the slot to that group's near edge.
        // A selection targets like a single tab: dropped inside a group, its
        // tabs join it.
        if (_draggedGroupID.length > 0 && proposedTarget) {
            proposedTarget = [self groupDropTargetForProposedTarget:proposedTarget
                                                            inCells:cells
                                                            atMouse:mouseLoc
                                                         horizontal:([control orientation] == PSMTabBarHorizontalOrientation)
                                                    draggedParentID:_draggedGroupParentID
                                                             canNest:_draggedGroupCanNest];
        }

        if (proposedTarget != [self targetCell]) {
            DLog(@"tabGroup: target -> %@ idx=%ld ph=%d in bar=%p (group=%@ mouse=%d,%d)",
                 proposedTarget ? NSStringFromClass([proposedTarget class]) : @"nil",
                 (long)(proposedTarget ? [cells indexOfObject:proposedTarget] : -1),
                 (int)[proposedTarget isPlaceholder], control, _draggedGroupID ?: @"-",
                 (int)mouseLoc.x, (int)mouseLoc.y);
        }
        [self setTargetCell:proposedTarget];

        // Decide whether the between/before gap may open, keyed to TARGET IDENTITY
        // (not mouse motion). It OPENS when the mouse pauses (steady) over an
        // openable collapsed-adjacent slot, and STAYS open while that same target
        // cell remains the target. So: a fast sweep-through never pauses -> never
        // opens (no run-away); a slow move within the zone keeps the same target ->
        // stays open (no stutter); tremor keeps the same target -> stays open (no
        // jitter). Front/end join-detector slots are excluded (join = highlight).
        PSMTabBarCell *finalTarget = [self targetCell];
        BOOL openable = NO;
        if (finalTarget != nil && [finalTarget isPlaceholder] &&
            !finalTarget.isCollapsedGroupJoinSlot) {
            const NSInteger ti = [cells indexOfObject:finalTarget];
            openable = (ti != NSNotFound &&
                        [self placeholderAtIndex:ti isAdjacentToCollapsedRunInCells:cells]);
        }
        if (!openable) {
            _collapsedDropSettled = NO;
            _collapsedOpenSlotTarget = nil;
        } else if (mouseSteady || (_collapsedDropSettled && finalTarget == _collapsedOpenSlotTarget)) {
            _collapsedDropSettled = YES;
            _collapsedOpenSlotTarget = finalTarget;
        } else {
            _collapsedDropSettled = NO;
            _collapsedOpenSlotTarget = nil;
        }
    } else {
        [self setTargetCell:nil];
        // Do NOT reset the gap-open latch here. This branch runs for every
        // NON-destination participating bar every frame (e.g. the SOURCE bar of a
        // cross-window drag, which -animateDrag: also ticks). The latch is
        // destination-only state that must persist across ticks (the "stays open"
        // test reads last tick's value); resetting it here would let the source
        // bar's per-frame tick wipe what the destination just set, reviving the
        // between-slot stutter. finishDrag clears it at drag end.
    }

#if PSM_DEBUG_DRAG_PERFORMANCE
    CFAbsoluteTime targetCellEnd = CFAbsoluteTimeGetCurrent();
    CFAbsoluteTime cellLoopStart = CFAbsoluteTimeGetCurrent();
    int cellsProcessed = 0;
#endif

    const CGFloat intercellSpacing = [[control style] intercellSpacing];
    // A placeholder stands in for a tab slot, so it should carry trailing
    // spacing scaled by how expanded it is: a full-width drop slot contributes
    // the same spacing the real tab did (so cells to the right don't shift left
    // by one spacing when the drag begins), while a collapsed one contributes
    // ~none (so there's no 1-point jump as it grows). fullExtent is the fully
    // expanded placeholder size along the layout axis.
    // Drop slots in a foreign bar open at the size the dragged unit will have
    // THERE, not at its source size; the sine table (sized for the source) is
    // scaled per bar.
    const CGFloat slotScale = [self dropSlotScaleForTabBar:control];
    const CGFloat fullExtent = ((_sineCurveWidths.count > 0)
                                ? [[_sineCurveWidths lastObject] floatValue]
                                : 0) * slotScale;

    // A full (stretch-to-fit) bar has no slack: its tabs occupy the whole
    // width, so an expanding drop slot would grow past the trailing edge where
    // it is invisible. Shrink the real tabs proportionally from their
    // snapshotted base widths (see -distributePlaceholdersInTabBar:) so the
    // slot carves a visible gap instead. Placeholder widths use the previous
    // tick's frames (one tick of lag, converges). Horizontal non-scrollable
    // bars only: a scrollable bar scrolls instead of squeezing.
    CGFloat squeeze = 1.0;
    if ([control orientation] == PSMTabBarHorizontalOrientation &&
        ![control tabBarIsScrollable]) {
        CGFloat phTotal = 0, baseTotal = 0, fixedTotal = 0, spacingTotal = 0;
        for (PSMTabBarCell *c in cells) {
            if ([c isInOverflowMenu]) {
                break;
            }
            if ([c isPlaceholder]) {
                phTotal += c.frame.size.width;
                if (fullExtent > 0) {
                    spacingTotal += intercellSpacing * MIN(1.0, c.frame.size.width / fullExtent);
                }
            } else if ([c isTabGroupChip]) {
                fixedTotal += c.frame.size.width;
                // A hidden cell takes no spacing in the walk below.
                if (!c.isCollapsedHidden) {
                    spacingTotal += intercellSpacing;
                }
            } else {
                baseTotal += (c.dragBaseWidth > 0 ? c.dragBaseWidth : c.frame.size.width);
                if (!c.isCollapsedHidden) {
                    spacingTotal += intercellSpacing;
                }
            }
        }
        const CGFloat available = [control availableCellWidthWithOverflow:NO];
        if (baseTotal > 0 && baseTotal + fixedTotal + phTotal + spacingTotal > available) {
            squeeze = MAX(0.3, (available - fixedTotal - phTotal - spacingTotal) / baseTotal);
        }
    }

    // Precompute collapsed-run adjacency for every cell in ONE O(n) pass, so the loop
    // below stays O(n) instead of re-scanning the whole array per placeholder (which
    // made it O(n^2) per frame). runCell[k]: cell k is a collapsed-run cell (a
    // collapsed member, or a chip that leads a collapsed run). collapsedAdjacent[k]:
    // a placeholder at k has such a cell as its nearest non-placeholder neighbor on
    // either side -- the same answer as -placeholderAtIndex:isAdjacentToCollapsedRunInCells:,
    // computed once. (chipLeadsCollapsedRun scans only within each chip's own run, so
    // the whole first pass is O(n) across non-overlapping runs.)
    BOOL *runCell = calloc(MAX(1, cellCount), sizeof(BOOL));
    BOOL *collapsedAdjacent = calloc(MAX(1, cellCount), sizeof(BOOL));
    // A chip precedes its members, so remember each chip's answer for them
    // (see -hiddenCell:atIndex:isInCollapsedRunInCells:).
    NSMutableDictionary<NSString *, NSNumber *> *chipLeadsCollapsedRun = [NSMutableDictionary dictionary];
    for (NSInteger k = 0; k < cellCount; k++) {
        PSMTabBarCell *ck = cells[k];
        if ([ck isTabGroupChip]) {
            runCell[k] = [self chipLeadsCollapsedRunInCells:cells atIndex:k];
            if (ck.tabGroupIdentifier.length > 0) {
                chipLeadsCollapsedRun[ck.tabGroupIdentifier] = @(runCell[k]);
            }
        } else if (![ck isPlaceholder] && [ck isCollapsedHidden]) {
            NSString *gid = [self groupHidingCell:ck];
            runCell[k] = gid.length > 0 && [chipLeadsCollapsedRun[gid] boolValue];
        }
    }
    NSInteger leftNonPH = -1;
    for (NSInteger k = 0; k < cellCount; k++) {
        if (![cells[k] isPlaceholder]) { leftNonPH = k; continue; }
        if (leftNonPH >= 0 && runCell[leftNonPH]) { collapsedAdjacent[k] = YES; }
    }
    NSInteger rightNonPH = -1;
    for (NSInteger k = cellCount - 1; k >= 0; k--) {
        if (![cells[k] isPlaceholder]) { rightNonPH = k; continue; }
        if (rightNonPH >= 0 && runCell[rightNonPH]) { collapsedAdjacent[k] = YES; }
    }

    for (i = 0; i < cellCount; i++) {
        PSMTabBarCell *cell = [cells objectAtIndex:i];
        NSRect newRect = [cell frame];
        if (![cell isInOverflowMenu]) {
#if PSM_DEBUG_DRAG_PERFORMANCE
            cellsProcessed++;
#endif
            if([cell isPlaceholder]){
                // A drop slot adjacent to a COLLAPSED group's run must not open while
                // the cursor is SWEEPING: a gap opening beside a pill (its front/end
                // slot, the between slot separating it from an adjacent collapsed
                // group, or the slot just before its chip) shoves the pill run
                // sideways while the layout is still settling -- the pill "runs away"
                // from the approaching cursor and snaps back (the field jitter). So:
                //  * front/end join-detector slots NEVER open (a collapsed group
                //    signals a join by highlighting its chip, not by opening a gap);
                //  * the "between two groups" and "drop before the group" slots open
                //    ONLY when they are the target AND the drop has SETTLED there,
                //    giving a landing affordance when the cursor stops in that zone
                //    without shoving the run during a sweep.
                // (isCollapsedGroupJoinSlot marks the front/end detector slots; the
                // broader collapsedAdjacent[] test also catches the unmarked
                // between/before slots.)
                const BOOL isDetectorSlot = cell.isCollapsedGroupJoinSlot;
                const BOOL isCollapsedAdjacent = isDetectorSlot || collapsedAdjacent[i];
                BOOL mayOpen;
                if (!isCollapsedAdjacent) {
                    mayOpen = (cell == [self targetCell]);
                } else if (isDetectorSlot) {
                    mayOpen = NO;
                } else {
                    mayOpen = (cell == [self targetCell] && _collapsedDropSettled);
                }
                if (mayOpen) {
                    NSInteger newStep = [cell currentStep] + 1;
                    if (newStep >= kPSMTabDragAnimationSteps) {
                        newStep = kPSMTabDragAnimationSteps - 1;
                    }
                    [cell setCurrentStep:newStep];
                } else {
                    NSInteger newStep = [cell currentStep] - 1;
                    if (newStep < 0) {
                        newStep = 0;
                    }
                    [cell setCurrentStep:newStep];
                    if([cell currentStep] > 0){
                        removeFlag = NO;
                    }
                }

                if ([control orientation] == PSMTabBarHorizontalOrientation) {
                    newRect.size.width = round([[_sineCurveWidths objectAtIndex:[cell currentStep]] intValue] * slotScale);
                } else {
                    newRect.size.height = [[_sineCurveWidths objectAtIndex:[cell currentStep]] intValue];
                }
            } else if (![cell isTabGroupChip] && cell.dragBaseWidth > 0 &&
                       [control orientation] == PSMTabBarHorizontalOrientation &&
                       ![control tabBarIsScrollable]) {
                // Real tab mid-drag: width derives from the snapshotted base
                // and the current squeeze (1.0 restores the base exactly).
                newRect.size.width = round(cell.dragBaseWidth * squeeze);
            }
        } else {
            break;
        }

        if ([control orientation] == PSMTabBarHorizontalOrientation) {
            newRect.origin.x = position;
            position += newRect.size.width;
            if (![cell isPlaceholder]) {
                // A hidden cell takes no room, as in the bar's own layout.
                if (!cell.isCollapsedHidden) {
                    position += intercellSpacing;
                }
            } else if (fullExtent > 0) {
                position += intercellSpacing * MIN(1.0, newRect.size.width / fullExtent);
            }
        } else {
            newRect.origin.y = position;
            position += newRect.size.height;
            if (![cell isPlaceholder]) {
                if (!cell.isCollapsedHidden) {
                    position += intercellSpacing;
                }
            } else if (fullExtent > 0) {
                position += intercellSpacing * MIN(1.0, newRect.size.height / fullExtent);
            }
        }
        [cell setFrame:newRect];
        if([cell indicator])
            [[cell indicator] setFrame:[[control style] indicatorRectForTabCell:cell]];
    }
    free(runCell);
    free(collapsedAdjacent);

#if PSM_DEBUG_DRAG_PERFORMANCE
    CFAbsoluteTime cellLoopEnd = CFAbsoluteTimeGetCurrent();
    NSLog(@"[PSMTabDrag] calculateDragAnimation breakdown: targetCell=%.2fms, cellLoop=%.2fms (%d cells)",
          (targetCellEnd - targetCellStart) * 1000,
          (cellLoopEnd - cellLoopStart) * 1000,
          cellsProcessed);
#endif

    // Auto-scroll a SCROLLABLE destination bar to reveal the targeted drop
    // slot: a scrollable bar never squeezes its tabs, so a slot opening past
    // the last tab lies beyond the visible viewport and would be invisible.
    // Target-driven and bidirectional: grow the nudge by the target's overhang
    // past the trailing edge, and give it back when the target sits before the
    // leading edge (hovering the trailing slot scrolls left; retargeting the
    // leading slot scrolls back right). Each correction is exactly the
    // target's overhang, so this converges per target instead of drifting.
    if ([self destinationTabBar] == control &&
        [control orientation] == PSMTabBarHorizontalOrientation &&
        [control tabBarIsScrollable]) {
        PSMTabBarCell *tgt = [self targetCell];
        if ([tgt isPlaceholder] && [cells containsObject:tgt]) {
            const CGFloat over = NSMaxX([tgt frame]) - [control scrollViewportLength];
            const CGFloat under = [[control style] leftMarginForTabBarControl] - NSMinX([tgt frame]);
            if (over > 0.5) {
                if (_dragScrollBar != control) {
                    _dragScrollBar = control;
                    _dragScrollNudge = 0;
                }
                _dragScrollNudge += over;
                RLog(@"tabGroup: dragScroll nudge=%.0f bar=%p (slot maxX=%.0f viewport=%.0f)",
                     _dragScrollNudge, control, NSMaxX([tgt frame]),
                     [control scrollViewportLength]);
                [control setNeedsDisplay:YES];
            } else if (under > 0.5 && control == _dragScrollBar && _dragScrollNudge > 0) {
                _dragScrollNudge = MAX(0, _dragScrollNudge - under);
                RLog(@"tabGroup: dragScroll nudge=%.0f bar=%p (reveal leading; slot minX=%.0f)",
                     _dragScrollNudge, control, NSMinX([tgt frame]));
                [control setNeedsDisplay:YES];
            }
        }
    }

    // Per-tick telemetry for the destination bar, sampled: target slot
    // geometry, squeeze, and layout mode. With the animTick heartbeat and the
    // draw-side slotIndicator log this pins down exactly where a missing drop
    // gap dies: not ticking, not expanding, not squeezing, or not drawing.
    if ([self destinationTabBar] == control) {
        static int calcSampleCount = 0;
        if ((++calcSampleCount % 30) == 1) {
            PSMTabBarCell *tgt = [self targetCell];
            DLog(@"tabGroup: calc bar=%p scrollable=%d barW=%.0f avail=%.0f squeeze=%.2f slotScale=%.2f tgtStep=%d tgtFrame=%@ cells=%d",
                 control, (int)[control tabBarIsScrollable], control.frame.size.width,
                 [control availableCellWidthWithOverflow:NO], squeeze, slotScale,
                 tgt ? [tgt currentStep] : -1,
                 tgt ? NSStringFromRect([tgt frame]) : @"(none)",
                 (int)cells.count);
        }
    }

    if (removeFlag) {
        RLog(@"tabGroup: strip placeholders bar=%p (no longer a drag destination)", control);
        if (control == _dragScrollBar) {
            _dragScrollBar = nil;
            _dragScrollNudge = 0;
        }
        [_participatingTabBars removeObject:control];
        [self removeAllPlaceholdersFromTabBar:control];
    }
#if PSM_DEBUG_DRAG_PERFORMANCE
    os_signpost_interval_end(PSMTabDragLog(), OS_SIGNPOST_ID_EXCLUSIVE, "calculateDragAnimation", "");
#endif
}

#pragma mark -
#pragma mark Placeholders

// Re-derive group-chip cells into a placeholder-laden cell list so the chip
// stays visible during the drag. Runs after the pure placeholder/index math is
// set up; the chips are stripped again before any drop/cancel index math (and
// re-normalized in -finishDrag), so this only affects what's drawn mid-drag.
- (void)reinsertDragChipsInTabBar:(PSMTabBarControl *)control {
    NSMutableArray *cells = [control cells];
    NSArray *withChips = [PSMTabBarControl cellsByInsertingDragChipsInto:cells controlView:control];
    // Rebuilding the cell array frees the old placeholders. _collapsedOpenSlotTarget
    // is an unretained pointer compared by identity against live cells; drop it (and
    // the settled latch) so a freed address reused for a new placeholder can't false-
    // match and open a between/before gap a tick early. The next mouse pause re-arms.
    _collapsedOpenSlotTarget = nil;
    _collapsedDropSettled = NO;
    [cells setArray:withChips];
    const BOOL horizontal = ([control orientation] == PSMTabBarHorizontalOrientation);
    // A reference cell for the cross-axis (y/height for a horizontal bar): every
    // real tab shares the bar's cell height. A COLLAPSED group's members are
    // zero-frame, so seeding a chip from such a member would give it a zero-size
    // cross-axis and draw it shifted. Use any non-chip cell with a real size:
    // an ordinary tab, or (when every group in the bar is collapsed, so there is
    // no full-size tab) the dragged unit's own wide placeholder, which carries
    // the bar's cell height. Chips are excluded since they are what we're sizing.
    NSRect reference = [PSMTabBarControl firstFullSizeTabCellFrameInCells:cells];
    for (NSInteger i = 0; i < (NSInteger)cells.count; i++) {
        PSMTabBarCell *chip = cells[i];
        if (![chip isTabGroupChip]) {
            continue;
        }
        // Size the chip from its run's first tab (the next non-chip cell); the
        // animation loop fixes the origin, so only the size matters here. Tally the
        // run's members and whether they are all collapsed so the chip is sized at
        // its COLLAPSED width when appropriate: this chip is freshly synthesized and
        // is NOT in the control's cells, so the index-based width query cannot find
        // it (it would fall back to the narrower name-only width, and the group
        // would jump wider on drop). The local index is in hand, so this also avoids
        // the O(cells^2) -indexOfObject: rescan.
        NSRect frame = NSZeroRect;
        NSInteger memberCount = 0;
        BOOL allCollapsed = YES;
        for (NSInteger j = i + 1; j < (NSInteger)cells.count; j++) {
            PSMTabBarCell *c = cells[j];
            if (c.isPlaceholder) {
                continue;  // a drop slot is transparent to the run (as elsewhere)
            }
            if (![c continuesRunOfTabGroup:chip.tabGroupIdentifier]) {
                break;
            }
            if ([c isTabGroupChip]) {
                continue;  // a sub-group's chip inside this run
            }
            if (memberCount == 0) {
                frame = [c frame];
            }
            memberCount++;
            if (![c isCollapsedByTabGroup:chip.tabGroupIdentifier]) {
                allCollapsed = NO;
            }
        }
        const BOOL collapsedRun = (memberCount > 0 && allCollapsed);
        if (horizontal) {
            // The first member may be a zero-height collapsed cell; take the
            // cross-axis (y + height) from the reference so the chip is full height.
            if (!NSIsEmptyRect(reference)) {
                frame.origin.y = reference.origin.y;
                frame.size.height = reference.size.height;
            }
            frame.size.width = [control widthOfTabGroupChipCellForIdentifier:chip.tabGroupIdentifier
                                                                   collapsed:collapsedRun
                                                                 memberCount:memberCount
                                                                      nested:(chip.tabGroupParentIdentifier.length > 0)];
            if (collapsedRun) {
                // A chip showing rich content lines shares the tabs' width.
                frame.size.width = [control settledWidthOfCollapsedTabGroupChipWithWidth:frame.size.width
                                                                                   cells:cells];
            }
        } else {
            if (!NSIsEmptyRect(reference)) {
                frame.origin.x = reference.origin.x;
                frame.size.width = reference.size.width;
            }
            frame.size.height = [control heightOfTabGroupChipCell:chip collapsed:collapsedRun];
        }
        if (chip.isCollapsedHidden) {
            // A sub-group's chip inside a collapsed parent takes no room, as in
            // the bar's own layout.
            frame.size = NSZeroSize;
        }
        [chip setFrame:frame];
    }

    // Add a persistent drop slot BETWEEN each chip and its first member -- the
    // "drop into the group at its front" target. It coexists with the slot to
    // the left of the chip (drop before the group), and animates like any other
    // placeholder (targeted when the mouse is over the first member's leading
    // half; -nonChipNeighborInCells:atIndex:direction: naturally returns it since
    // it sits immediately before the member). Collapsed by default so it adds no
    // width until targeted.
    NSMutableArray *withSlots = [NSMutableArray arrayWithCapacity:cells.count];
    for (NSInteger i = 0; i < (NSInteger)cells.count; i++) {
        PSMTabBarCell *c = cells[i];
        [withSlots addObject:c];
        // The front-of-group and end-of-group slots are "join this group"
        // affordances. A whole-group drag gets them only for expanded top-level
        // groups, and only when the dragged group can be nested. A selection
        // gets them as a single tab does.
        const BOOL draggingGroup = (_draggedGroupID.length > 0);
        if ([c isTabGroupChip]) {
            // A group that can be nested may drop at the front of an expanded
            // top-level group, which is the only interior slot of a one-tab group.
            if (draggingGroup && _draggedGroupCanNest && c.tabGroupParentIdentifier.length == 0 &&
                [self tabGroupChipAtIndex:i hasExpandedMemberInCells:cells]) {
                NSRect slotFrame = [c frame];
                for (NSInteger j = i + 1; j < (NSInteger)cells.count; j++) {
                    if (![cells[j] isTabGroupChip]) {
                        slotFrame = [cells[j] frame];
                        break;
                    }
                }
                [withSlots addObject:[[[PSMTabBarCell alloc] initPlaceholderWithFrame:slotFrame
                                                                             expanded:NO
                                                                        inControlView:control] autorelease]];
            }
            if (!draggingGroup) {
                // Front-of-group slot, sized to the first member.
                NSRect slotFrame = [c frame];
                for (NSInteger j = i + 1; j < (NSInteger)cells.count; j++) {
                    if (![cells[j] isTabGroupChip]) {
                        slotFrame = [cells[j] frame];
                        break;
                    }
                }
                // Whether this group is collapsed: test its first real member (skip
                // placeholders, including a drop slot sitting between the chip and the
                // member). A collapsed group draws no member cells. STOP at a chip or
                // at any cell of a different group -- do NOT skip a foreign chip into
                // the NEXT group (as the run-tally loop above also stops there):
                // otherwise a group whose only member is gone from the array (e.g. its
                // sole member is being dragged, leaving just a gid-carrying
                // placeholder anchor before the next group's chip) would inherit the
                // NEIGHBOR group's collapse state. No own member found -> NO.
                NSString *chipGid = c.tabGroupIdentifier;
                // Every member must be hidden by this group: a tab bar search
                // can hide some of a group's tabs and show others.
                BOOL allMembersCollapsed = NO;
                for (NSInteger j = i + 1; j < (NSInteger)cells.count; j++) {
                    PSMTabBarCell *cj = cells[j];
                    if ([cj isPlaceholder]) {
                        continue;
                    }
                    if (![cj continuesRunOfTabGroup:chipGid]) {
                        break;  // reached the next group -> this group has no member here
                    }
                    if ([cj isTabGroupChip]) {
                        continue;  // a sub-group's chip; its tabs are this group's too
                    }
                    // A sub-group's tab is hidden by THIS group only when its
                    // parent (this group) is collapsed.
                    if (![cj isCollapsedByTabGroup:chipGid]) {
                        allMembersCollapsed = NO;
                        break;
                    }
                    allMembersCollapsed = YES;
                }
                PSMTabBarCell *slot = [[[PSMTabBarCell alloc] initPlaceholderWithFrame:slotFrame
                                                                             expanded:NO
                                                                        inControlView:control] autorelease];
                // A collapsed group draws no member cells. Mark its front slot ONLY
                // as a detector so the chip-hover logic recognizes the cursor is
                // over a collapsed group (the whole pill is the drop target). It
                // carries NO joinsTabGroupIdentifier: the join comes from hovering
                // the pill (the drag assistant's join target), so the join zone is
                // exactly the pill -- landing on the slot that opens to the pill's
                // RIGHT once you advance past it must NOT join.
                if (allMembersCollapsed) {
                    slot.isCollapsedGroupJoinSlot = YES;
                }
                RLog(@"tabGroup: reinsert frontSlot for chip gid=%@ allMembersCollapsed=%d slotFrame=%@",
                     c.tabGroupIdentifier ?: @"-", (int)allMembersCollapsed, NSStringFromRect(slotFrame));
                [withSlots addObject:slot];
            }
            continue;
        }
        if (draggingGroup) {
            // A group that can be nested may also drop at the end of an
            // expanded top-level group: after the last cell of its run, which
            // may be a sub-group's tab.
            if (_draggedGroupCanNest && ![c isPlaceholder]) {
                NSString *topGid = [self topLevelTabGroupEndingRunAtIndex:i inCells:cells];
                if (topGid && ![self gapAfterIndex:i inCells:cells holdsOwnSlotOfTabGroup:topGid]) {
                    PSMTabBarCell *endSlot = [[[PSMTabBarCell alloc] initPlaceholderWithFrame:[c frame]
                                                                                    expanded:NO
                                                                               inControlView:control] autorelease];
                    endSlot.joinsTabGroupIdentifier = topGid;
                    [withSlots addObject:endSlot];
                }
            }
            continue;
        }
        // Only real member tabs end a run. The dragged cell's own drop slot is
        // a placeholder that carries the group id (to anchor the chip); giving
        // it an end slot too would put two adjacent join slots with conflicting
        // semantics at the group's trailing edge.
        if ([c isPlaceholder]) {
            continue;
        }
        // End-of-group slot: after a group's LAST member add a slot tagged to
        // join that group. It shares the gap with the ordinary slot to its right
        // (drop after the group); the two are distinguished visually because
        // -drawTabGroupRunDecorations... grows the group outline over this one.
        // Over the last member's trailing half the cursor picks this slot (join);
        // over the next tab's leading half it picks the one after (drop after).
        NSString *gid = c.tabGroupIdentifier;
        if (gid.length == 0) {
            continue;
        }
        BOOL isLastMember = YES;
        for (NSInteger j = i + 1; j < (NSInteger)cells.count; j++) {
            if ([cells[j] isPlaceholder]) {
                continue;
            }
            isLastMember = ([cells[j] isTabGroupChip] ||
                            ![[cells[j] tabGroupIdentifier] isEqualToString:gid]);
            break;
        }
        if (isLastMember) {
            PSMTabBarCell *endSlot = [[[PSMTabBarCell alloc] initPlaceholderWithFrame:[c frame]
                                                                            expanded:NO
                                                                       inControlView:control] autorelease];
            // The end-of-group join slot is meaningful only for an EXPANDED group
            // (drop among its visible members at the end). A COLLAPSED group is a
            // single pill drop target -- joining happens by hovering the pill, not
            // via a slot to its side -- so its end slot gets no join, or landing on
            // the slot that opens once you advance past the pill would join with no
            // highlight (the join zone would extend past the visible pill).
            if (![c isCollapsedHidden]) {
                endSlot.joinsTabGroupIdentifier = gid;
                endSlot.joinsTabGroupParentIdentifier = c.tabGroupParentIdentifier;
            }
            [withSlots addObject:endSlot];
        }
        // When a sub-group ends its parent's run, the parent gets an end slot
        // too, just past the sub-group's, so a tab can join the parent as its
        // last member. Not when the dragged tab's own slot, which already
        // keeps it in the parent, sits in this gap.
        NSString *parentGid = c.tabGroupParentIdentifier;
        if (parentGid.length > 0 &&
            [[self topLevelTabGroupEndingRunAtIndex:i inCells:cells] isEqualToString:parentGid] &&
            ![self gapAfterIndex:i inCells:cells holdsOwnSlotOfTabGroup:parentGid]) {
            PSMTabBarCell *parentEndSlot = [[[PSMTabBarCell alloc] initPlaceholderWithFrame:[c frame]
                                                                                  expanded:NO
                                                                             inControlView:control] autorelease];
            parentEndSlot.joinsTabGroupIdentifier = parentGid;
            [withSlots addObject:parentEndSlot];
        }
    }
    // Slots sized from a collapsed group's hidden tabs have no cross-axis
    // extent, so they would open invisibly and the mouse could never hit them.
    // The animation sets their size along the axis.
    const NSRect slotReference = NSIsEmptyRect(reference) ? [control bounds] : reference;
    for (PSMTabBarCell *slot in withSlots) {
        if (!slot.isPlaceholder) {
            continue;
        }
        NSRect frame = slot.frame;
        if (horizontal && NSHeight(frame) <= 0) {
            frame.origin.y = slotReference.origin.y;
            frame.size.height = slotReference.size.height;
        } else if (!horizontal && NSWidth(frame) <= 0) {
            frame.origin.x = slotReference.origin.x;
            frame.size.width = slotReference.size.width;
        }
        slot.frame = frame;
    }
    [cells setArray:withSlots];
}

// If the tab at `index` is the last cell of an expanded top-level group's run
// (its own group's, or its parent's when it's in a sub-group), that group's id;
// otherwise nil. Placeholders are transparent.
- (NSString *)topLevelTabGroupEndingRunAtIndex:(NSInteger)index
                                       inCells:(NSArray<PSMTabBarCell *> *)cells {
    PSMTabBarCell *c = cells[index];
    if ([c isTabGroupChip] || [c isPlaceholder]) {
        return nil;
    }
    NSString *topGid = c.tabGroupParentIdentifier.length > 0 ? c.tabGroupParentIdentifier : c.tabGroupIdentifier;
    if (topGid.length == 0 || [c isCollapsedByTabGroup:topGid]) {
        return nil;
    }
    for (NSInteger j = index + 1; j < (NSInteger)cells.count; j++) {
        if ([cells[j] isPlaceholder]) {
            continue;
        }
        if ([cells[j] continuesRunOfTabGroup:topGid]) {
            return nil;
        }
        break;
    }
    return topGid;
}

// Whether the placeholders right after `index` include a dragged tab's own slot
// in `gid` (a placeholder carrying that group id).
- (BOOL)gapAfterIndex:(NSInteger)index
              inCells:(NSArray<PSMTabBarCell *> *)cells
holdsOwnSlotOfTabGroup:(NSString *)gid {
    for (NSInteger j = index + 1; j < (NSInteger)cells.count; j++) {
        PSMTabBarCell *c = cells[j];
        if (![c isPlaceholder]) {
            return NO;
        }
        if ([c.tabGroupIdentifier isEqualToString:gid]) {
            return YES;
        }
    }
    return NO;
}

// When the mouse is over an open slot in a gap holding more than one join
// slot (the end of a sub-group that also ends its parent), split the gap into
// equal zones, one per choice in order: each join slot (or dragged tab's own
// slot), then the slot after the group. Otherwise returns `slot`. The slots
// open at slightly different places (a sub-group's is inside its outline's
// padding), so the zones shift as they trade width; the choice therefore
// holds until the mouse moves.
- (PSMTabBarCell *)slotInGapAroundPlaceholder:(PSMTabBarCell *)slot
                                      inCells:(NSArray<PSMTabBarCell *> *)cells
                                      atMouse:(NSPoint)mouseLoc
                                   horizontal:(BOOL)horizontal {
    const NSInteger idx = [cells indexOfObject:slot];
    if (idx == NSNotFound || ![slot isPlaceholder]) {
        return slot;
    }
    NSInteger lo = idx;
    while (lo > 0 && [cells[lo - 1] isPlaceholder]) {
        lo--;
    }
    NSInteger hi = idx;
    while (hi + 1 < (NSInteger)cells.count && [cells[hi + 1] isPlaceholder]) {
        hi++;
    }
    NSMutableArray<PSMTabBarCell *> *choices = [NSMutableArray array];
    NSRect gap = cells[lo].frame;
    for (NSInteger k = lo; k <= hi; k++) {
        PSMTabBarCell *c = cells[k];
        gap = NSUnionRect(gap, c.frame);
        if (!c.isCollapsedGroupJoinSlot &&
            (c.joinsTabGroupIdentifier.length > 0 || c.tabGroupIdentifier.length > 0)) {
            [choices addObject:c];
        }
    }
    if (choices.count < 2) {
        return slot;
    }
    if (choices.lastObject != cells[hi]) {
        [choices addObject:cells[hi]];
    }
    PSMTabBarCell *current = [self targetCell];
    const CGFloat kStillMouseSlop = 2;
    if (current && [choices containsObject:current] && _haveGapChoiceMouse &&
        fabs(mouseLoc.x - _gapChoiceMouse.x) <= kStillMouseSlop &&
        fabs(mouseLoc.y - _gapChoiceMouse.y) <= kStillMouseSlop) {
        return current;
    }
    _gapChoiceMouse = mouseLoc;
    _haveGapChoiceMouse = YES;
    const CGFloat start = horizontal ? NSMinX(gap) : NSMinY(gap);
    const CGFloat length = horizontal ? NSWidth(gap) : NSHeight(gap);
    if (length <= 0) {
        return slot;
    }
    const CGFloat along = (horizontal ? mouseLoc.x : mouseLoc.y) - start;
    const NSInteger zone = (NSInteger)floor(along / (length / choices.count));
    return choices[MAX(0, MIN((NSInteger)choices.count - 1, zone))];
}

// Whether the group whose chip is at `chipIndex` shows any member in `cells`
// (so it isn't collapsed, and its tabs aren't all being dragged).
- (BOOL)tabGroupChipAtIndex:(NSInteger)chipIndex hasExpandedMemberInCells:(NSArray<PSMTabBarCell *> *)cells {
    NSString *gid = cells[chipIndex].tabGroupIdentifier;
    for (NSInteger j = chipIndex + 1; j < (NSInteger)cells.count; j++) {
        PSMTabBarCell *c = cells[j];
        if ([c isPlaceholder]) {
            continue;
        }
        if (![c continuesRunOfTabGroup:gid]) {
            return NO;
        }
        if (![c isTabGroupChip] && ![c isCollapsedByTabGroup:gid]) {
            return YES;
        }
    }
    return NO;
}

// With chips still present in `control`, return the group id whose bracket the
// just-dropped `cell` fell inside, or nil if it landed outside every group. The
// group's run of cells is [chip, member1..memberK]; the "inside" gaps are those
// strictly within it: right after the chip, and between adjacent members. So the
// drop is inside group G iff the dragged cell's left neighbor is in G's run (its
// chip or a member) AND its right neighbor is a member of G. Dropping after the
// last member (left is a member, right is not) or before the chip (right is the
// chip, not a member) is outside. Placeholders are skipped.
- (NSString *)groupContainingDropOfCell:(PSMTabBarCell *)cell
                               inTabBar:(PSMTabBarControl *)control {
    // The tab lands at the target slot, so the first real (non-placeholder,
    // non-dragged) cell at/after it is the drop's right neighbor and the first
    // one before it is the left neighbor. There is no drop slot between a chip
    // and its first member, so a "front of group" drop lands right before the
    // chip; joining sets the membership and -normalizeTabGroupChipCells then
    // re-derives the chip to the left of the new member, giving [chip, X, m1].
    // Dropping while the cursor is over a collapsed group's chip joins that
    // group, whichever side of the chip's midpoint the cursor is on (the midpoint
    // only governs whether the group has slid aside yet, not the outcome).
    if (_collapsedGroupJoinTargetID.length > 0) {
        RLog(@"tabGroup: groupContainingDrop -> join %@ (collapsed chip hover)", _collapsedGroupJoinTargetID);
        return _collapsedGroupJoinTargetID;
    }
    PSMTabBarCell *target = [self targetCell];
    RLog(@"tabGroup: groupContainingDrop target=%@ isPH=%d collapsedJoin=%d joinGid=%@ targetGid=%@",
         target ? NSStringFromClass([target class]) : @"nil",
         (int)target.isPlaceholder, (int)target.isCollapsedGroupJoinSlot,
         target.joinsTabGroupIdentifier ?: @"-", target.tabGroupIdentifier ?: @"-");
    // An "end of group" slot names the group to join outright: a tab dropped
    // there lands in the group at its end (its right neighbor is not a member,
    // so the bracket test below would otherwise call it "outside").
    if (target.joinsTabGroupIdentifier.length > 0) {
        RLog(@"tabGroup: groupContainingDrop -> join %@ (joins slot)", target.joinsTabGroupIdentifier);
        return target.joinsTabGroupIdentifier;
    }
    // The dragged cell's own drop slot carries its group id (set in
    // -distributePlaceholdersInTabBar:withDraggedCell: to keep the chip
    // anchored). Dropping back onto it returns the tab to the spot it came
    // from, so membership is unchanged: report the original group. Without
    // this, a no-move drop of a group's LAST member falls through to the
    // bracket test, which sees the ungrouped right neighbor and silently
    // ejects the tab from its group.
    if (target.isPlaceholder && target.tabGroupIdentifier.length > 0) {
        return target.tabGroupIdentifier;
    }
    NSArray *cells = [control cells];
    const NSInteger idx = target ? [cells indexOfObject:target] : NSNotFound;
    if (idx == NSNotFound) {
        return nil;
    }
    PSMTabBarCell *afterReal = nil;
    for (NSInteger k = idx; k < (NSInteger)cells.count; k++) {
        PSMTabBarCell *c = cells[k];
        if (c != [self draggedCell] && ![c isPlaceholder]) {
            afterReal = c;
            break;
        }
    }
    PSMTabBarCell *beforeReal = nil;
    for (NSInteger k = idx - 1; k >= 0; k--) {
        PSMTabBarCell *c = cells[k];
        if (c != [self draggedCell] && ![c isPlaceholder]) {
            beforeReal = c;
            break;
        }
    }
    RLog(@"tabGroup: dropCtx targetIdx=%ld targetPH=%d afterChip=%d afterGid=%@ beforeChip=%d beforeGid=%@",
         (long)idx, (int)target.isPlaceholder,
         (int)afterReal.isTabGroupChip, afterReal.tabGroupIdentifier ?: @"-",
         (int)beforeReal.isTabGroupChip, beforeReal.tabGroupIdentifier ?: @"-");
    // The per-cell dump allocates a string per cell; RLog always evaluates its
    // arguments, so only build it when debug logging is on.
    if (gDebugLogging) {
        NSMutableString *dump = [NSMutableString string];
        for (NSInteger k = 0; k < (NSInteger)cells.count; k++) {
            PSMTabBarCell *c = cells[k];
            NSString *tg = c.isTabGroupChip ? @"CHIP" : (c.isPlaceholder ? @"ph" : @"tab");
            NSString *gid = c.tabGroupIdentifier;
            NSString *gidPrefix = gid ? [gid substringToIndex:MIN(2, gid.length)] : @"-";
            [dump appendFormat:@"%ld%@%@%@ ", (long)k, (c == target ? @"*" : @":"), tg, gidPrefix];
        }
        RLog(@"tabGroup: dropCells %@", dump);
    }

    // Join iff the drop lands inside a group's bracket: the next real cell is a
    // member of G and the previous real cell is in G's run (its chip -- the front
    // slot -- or another member -- between members). Landing before the chip
    // (next real cell is the chip) is outside, so the "drop before the group"
    // slot doesn't join.
    //
    // With nested groups each side is a group path and the drop joins the
    // deepest group both sides share. The cell after a drop slot contributes the
    // groups the slot is INSIDE of: a tab, its full path; a sub-group's chip, only
    // its parent (landing just before a sub-group's chip is inside the parent but
    // not the sub-group); a top-level chip, nothing. The cell before contributes
    // its full path, a chip included (landing just after a chip is inside it).
    return [[self groupPathEnclosingDropBetween:beforeReal and:afterReal] lastObject];
}

// The groups, outermost first, that a drop between `beforeReal` and `afterReal`
// lands inside (see -groupContainingDropOfCell:inTabBar:).
- (NSArray<NSString *> *)groupPathEnclosingDropBetween:(PSMTabBarCell *)beforeReal
                                                   and:(PSMTabBarCell *)afterReal {
    if (!afterReal || !beforeReal) {
        return @[];
    }
    NSArray<NSString *> *afterPath = [afterReal tabGroupPath];
    if (afterReal.isTabGroupChip && afterPath.count > 0) {
        // Only the groups that enclose the chip, not the chip's own group.
        afterPath = [afterPath subarrayWithRange:NSMakeRange(0, afterPath.count - 1)];
    }
    NSArray<NSString *> *beforePath = [beforeReal tabGroupPath];
    NSUInteger shared = 0;
    while (shared < MIN(afterPath.count, beforePath.count) &&
           [afterPath[shared] isEqualToString:beforePath[shared]]) {
        shared++;
    }
    return [afterPath subarrayWithRange:NSMakeRange(0, shared)];
}

// For a whole-group drag, the top-level group a drop at `target` lands inside,
// which the dragged group becomes a sub-group of, or nil if it lands outside
// every group. Cells in `excluded` (the dragged group's own) and placeholders
// are transparent.
- (NSString *)parentGroupForGroupDropAtTarget:(PSMTabBarCell *)target
                                      inCells:(NSArray<PSMTabBarCell *> *)cells
                                    excluding:(NSArray<PSMTabBarCell *> *)excluded {
    const NSInteger idx = target ? [cells indexOfObject:target] : NSNotFound;
    if (idx == NSNotFound) {
        return nil;
    }
    if (target.joinsTabGroupIdentifier.length > 0) {
        // The slot at the end of a group, inside it.
        return target.joinsTabGroupIdentifier;
    }
    if (target.tabGroupIdentifier.length > 0) {
        // A sub-group's own slot, which carries its parent's id. It may be the
        // parent's only content, leaving no neighbor inside the parent.
        return target.tabGroupIdentifier;
    }
    PSMTabBarCell *(^neighbor)(NSInteger, NSInteger) = ^PSMTabBarCell *(NSInteger start, NSInteger step) {
        for (NSInteger k = start; k >= 0 && k < (NSInteger)cells.count; k += step) {
            PSMTabBarCell *c = cells[k];
            if (![c isPlaceholder] && ![excluded containsObject:c]) {
                return c;
            }
        }
        return nil;
    };
    // Nesting is one level deep, so a drop inside a sub-group still nests in
    // that sub-group's parent. Targeting keeps such drops out, so this is a
    // backstop.
    return [[self groupPathEnclosingDropBetween:neighbor(idx - 1, -1)
                                            and:neighbor(idx, 1)] firstObject];
}

// The nearest cell to one side of the given index that is not a group chip
// (chips are inert mid-drag: never a drop target, transparent to neighbor
// lookups). Returns nil if the edge is reached first.
- (PSMTabBarCell *)nonChipNeighborInCells:(NSArray *)cells
                                  atIndex:(NSInteger)index
                                direction:(NSInteger)direction {
    NSInteger i = index + direction;
    while (i >= 0 && i < (NSInteger)cells.count && [cells[i] isTabGroupChip]) {
        i += direction;
    }
    if (i < 0 || i >= (NSInteger)cells.count) {
        return nil;
    }
    return cells[i];
}

// The drop slot immediately AFTER a collapsed group's run (chip at `ci`), i.e.
// the "drop after this group" position. Found by identity, not geometry: a
// collapsed group's members are zero-width and its pill abuts the next group's
// pill, so a point "just past the pill" would land inside the neighbor. Walk the
// group's run -- its front (detector) slot, its collapsed members, and any
// placeholders interleaved among them -- and return the first placeholder past
// the last member. Returns nil if the run is followed immediately by a chip with
// no slot between (shouldn't happen mid-drag) or the bar ends.
// The chip index of the COLLAPSED group adjacent to the group whose chip is at
// `ci`, on the given side (direction -1 = left, +1 = right), or NSNotFound if the
// neighbor is a plain tab / nothing / an EXPANDED group (whose visible members
// read as tabs here). Used to decide whether a pill's edge third is a "drop
// between two pills" zone, and to resolve BOTH sides of a shared boundary to the
// SAME between-slot (the left group's after-run slot) so they can't fight.
- (NSInteger)collapsedGroupChipAtIndex:(NSInteger)ci
          adjacentPillChipIndexInCells:(NSArray<PSMTabBarCell *> *)cells
                             direction:(NSInteger)direction {
    NSString *gid = [cells[ci] tabGroupIdentifier];
    const NSInteger count = (NSInteger)cells.count;
    const NSInteger step = (direction >= 0) ? 1 : -1;
    for (NSInteger j = ci + step; j >= 0 && j < count; j += step) {
        PSMTabBarCell *c = cells[j];
        if ([c isPlaceholder]) {
            continue;
        }
        // Scanning right, cells still in THIS group's run are not the neighbor.
        if (step > 0 && [c continuesRunOfTabGroup:gid]) {
            continue;
        }
        if ([c isTabGroupChip]) {
            // Another group's chip: a pill iff it leads a collapsed run. Delegate to
            // the single definition (-chipLeadsCollapsedRunInCells:atIndex:) so this
            // and the settled-origin/adjacency logic can never disagree about what a
            // collapsed pill is.
            return [self chipLeadsCollapsedRunInCells:cells atIndex:j] ? j : NSNotFound;
        }
        // A real tab: a collapsed member is part of a pill (find that group's chip
        // to its left); a visible tab is not a pill.
        if (![c isCollapsedHidden]) {
            return NSNotFound;
        }
        // The pill is the outermost collapsed group: the parent when it is the
        // one collapsed.
        NSString *neighborGid = c.isTabGroupParentCollapsed ? c.tabGroupParentIdentifier : c.tabGroupIdentifier;
        for (NSInteger k = j - 1; k >= 0; k--) {
            if ([cells[k] isTabGroupChip] && [cells[k].tabGroupIdentifier isEqualToString:neighborGid]) {
                // A search can hide this tab while the group shows others.
                return [self chipLeadsCollapsedRunInCells:cells atIndex:k] ? k : NSNotFound;
            }
        }
        return NSNotFound;
    }
    return NSNotFound;
}

// If the chip at `ci` is a collapsed sub-group's that ends its parent's run,
// the parent's end slot in the gap after it; else nil.
- (PSMTabBarCell *)parentEndSlotAfterCollapsedSubgroupAtChipIndex:(NSInteger)ci
                                                          inCells:(NSArray<PSMTabBarCell *> *)cells {
    PSMTabBarCell *chip = cells[ci];
    NSString *gid = chip.tabGroupIdentifier;
    NSString *parentGid = chip.tabGroupParentIdentifier;
    if (gid.length == 0 || parentGid.length == 0) {
        return nil;
    }
    NSInteger j = ci + 1;
    // Its tabs, and the slots among and before them.
    while (j < (NSInteger)cells.count &&
           ([cells[j] isPlaceholder] ? ![cells[j].joinsTabGroupIdentifier isEqualToString:parentGid]
                                     : (![cells[j] isTabGroupChip] && [cells[j].tabGroupIdentifier isEqualToString:gid]))) {
        j++;
    }
    if (j < (NSInteger)cells.count && [cells[j] isPlaceholder] && !cells[j].isCollapsedGroupJoinSlot) {
        return cells[j];
    }
    return nil;
}

- (PSMTabBarCell *)slotAfterCollapsedGroupRunAtChipIndex:(NSInteger)ci
                                                 inCells:(NSArray<PSMTabBarCell *> *)cells {
    NSString *gid = [cells[ci] tabGroupIdentifier];
    for (NSInteger j = ci + 1; j < (NSInteger)cells.count; j++) {
        PSMTabBarCell *c = cells[j];
        if ([c isTabGroupChip] && ![c continuesRunOfTabGroup:gid]) {
            return nil;  // hit the next group's chip with no between-slot
        }
        if (c.isCollapsedGroupJoinSlot) {
            continue;  // this group's front/detector slot
        }
        if (![c isPlaceholder] && [c continuesRunOfTabGroup:gid]) {
            continue;  // a member of this group
        }
        if ([c isPlaceholder]) {
            // Interior placeholder (still a member ahead before the run ends) vs the
            // after-run slot.
            BOOL memberAhead = NO;
            for (NSInteger k = j + 1; k < (NSInteger)cells.count; k++) {
                PSMTabBarCell *cc = cells[k];
                if ([cc isTabGroupChip] && ![cc continuesRunOfTabGroup:gid]) {
                    break;
                }
                if (![cc isPlaceholder] && [cc continuesRunOfTabGroup:gid]) {
                    memberAhead = YES;
                    break;
                }
                if (![cc isPlaceholder]) {
                    break;
                }
            }
            if (memberAhead) {
                continue;
            }
            return c;  // the after-group slot
        }
        return c;  // a foreign real cell right after the run
    }
    return nil;
}

// Where a whole-group drag may land. If `proposed` (a drop-slot placeholder)
// sits in a group's interior -- strictly between its chip and its last member --
// that the dragged group may not enter, snap it to that group's near edge: the
// slot before the chip when the mouse is in the group's leading half, else the
// slot after the last member. The dragged group may enter its own parent, and,
// when `canNest`, any expanded top-level group (to become its sub-group). A
// sub-group's interior is always off limits since nesting is one level deep.
// Slots at a run's edges, and everywhere outside a run, are returned unchanged.
- (PSMTabBarCell *)groupDropTargetForProposedTarget:(PSMTabBarCell *)proposed
                                            inCells:(NSArray<PSMTabBarCell *> *)cells
                                            atMouse:(NSPoint)mouseLoc
                                         horizontal:(BOOL)horizontal
                                    draggedParentID:(NSString *)draggedParentID
                                            canNest:(BOOL)canNest {
    const NSInteger p = [cells indexOfObject:proposed];
    if (p == NSNotFound) {
        return proposed;
    }
    for (NSInteger c = 0; c < (NSInteger)cells.count; c++) {
        if (![cells[c] isTabGroupChip]) {
            continue;
        }
        NSString *gid = cells[c].tabGroupIdentifier;
        if (draggedParentID.length > 0 && [gid isEqualToString:draggedParentID]) {
            // A sub-group may move around inside its own parent's run.
            continue;
        }
        NSInteger last = c;
        BOOL expanded = NO;
        for (NSInteger j = c + 1; j < (NSInteger)cells.count; j++) {
            if ([cells[j] isPlaceholder]) {
                continue;
            }
            if (![cells[j] continuesRunOfTabGroup:gid]) {
                break;
            }
            last = j;
            if (![cells[j] isTabGroupChip] && ![cells[j] isCollapsedByTabGroup:gid]) {
                expanded = YES;
            }
        }
        if (canNest && expanded && cells[c].tabGroupParentIdentifier.length == 0) {
            // It may become this group's sub-group.
            continue;
        }
        // Interior slots are those strictly inside the run: c < p <= last (the
        // slot after the last member, at last+1, is the run's trailing edge).
        if (c < p && p <= last) {
            // Every cell of the run: its last cell may be a collapsed
            // sub-group's hidden tab, with an empty frame.
            NSRect runRect = [cells[c] frame];
            for (NSInteger k = c + 1; k <= last; k++) {
                runRect = NSUnionRect(runRect, [cells[k] frame]);
            }
            const CGFloat mid = horizontal ? NSMidX(runRect) : NSMidY(runRect);
            const CGFloat along = horizontal ? mouseLoc.x : mouseLoc.y;
            if (along < mid && c - 1 >= 0 && [cells[c - 1] isPlaceholder]) {
                return cells[c - 1];
            }
            if (last + 1 < (NSInteger)cells.count && [cells[last + 1] isPlaceholder]) {
                return cells[last + 1];
            }
            return proposed;
        }
    }
    return proposed;
}

// Resolve a drop target for a point that -cellForPoint: didn't hit. That
// happens both past the last tab and over a chip / the intercell gap around one
// (chips and gaps aren't hit-tested). Only a point outside the bar or right of
// every tab is "past the end"; otherwise map it to the collapsed placeholder
// just before the next tab (skipping the chip glued to it) so the target stays
// put instead of flinging to the last placeholder.
- (PSMTabBarCell *)dropTargetForUnhitPoint:(NSPoint)point
                                 inControl:(PSMTabBarControl *)control
                                     cells:(NSArray *)cells {
    if (!NSPointInRect(point, [control bounds])) {
        return [control lastVisibleTab];
    }
    const BOOL horizontal = ([control orientation] == PSMTabBarHorizontalOrientation);
    const CGFloat along = horizontal ? point.x : point.y;
    for (NSInteger i = 0; i < (NSInteger)cells.count; i++) {
        PSMTabBarCell *cell = cells[i];
        if ([cell isInOverflowMenu]) {
            break;
        }
        if ([cell isPlaceholder] || [cell isTabGroupChip]) {
            continue;
        }
        const CGFloat start = horizontal ? cell.frame.origin.x : cell.frame.origin.y;
        if (start >= along) {
            PSMTabBarCell *slot = [self nonChipNeighborInCells:cells atIndex:i direction:-1];
            return slot ?: cell;
        }
    }
    return [control lastVisibleTab];
}

- (void)distributePlaceholdersInTabBar:(PSMTabBarControl *)control
                       withDraggedCell:(PSMTabBarCell *)cell {
    // called upon first drag - must distribute placeholders
    [self distributePlaceholdersInTabBar:control];
    // replace dragged cell with a placeholder, and clean up surrounding cells
    int cellIndex = [[control cells] indexOfObject:cell];
    PSMTabBarCell *pc = [[[PSMTabBarCell alloc] initPlaceholderWithFrame:[[self draggedCell] frame] expanded:YES inControlView:control] autorelease];
    pc.truncationStyle = cell.truncationStyle;
    // Carry the dragged cell's group id on its drop-slot placeholder so run
    // detection keeps the group's chip anchored before this slot. Without it,
    // dragging a group's FIRST member turns its slot into a group-less
    // placeholder, the chip re-derives before the second member, and the slot
    // jumps from right of the chip to left of it with no animation.
    pc.tabGroupIdentifier = cell.tabGroupIdentifier;
    pc.tabGroupParentIdentifier = cell.tabGroupParentIdentifier;
    // A group's edge member keeps the flanking placeholder on its outward side:
    // the chip anchors before pc (above), so that placeholder becomes the "drop
    // before/after the group" slot. Removing it, as for every other cell, would
    // leave nothing outside the group to target from that side, so the first
    // member could only be dropped out in front (and the last member out behind)
    // by overshooting past the group.
    NSString *draggedGid = cell.tabGroupIdentifier;
    BOOL keepLeadingPlaceholder = NO;
    BOOL keepTrailingPlaceholder = NO;
    if (draggedGid.length > 0) {
        NSArray *baseCells = [control cells];
        const NSInteger prev = cellIndex - 2;  // previous tab cell (skip the flanking placeholder)
        keepLeadingPlaceholder =
            (prev < 0 ||
             ![[[baseCells objectAtIndex:prev] tabGroupIdentifier] isEqualToString:draggedGid]);
        const NSInteger next = cellIndex + 2;  // next tab cell (skip the flanking placeholder)
        keepTrailingPlaceholder =
            (next >= (NSInteger)baseCells.count ||
             ![[[baseCells objectAtIndex:next] tabGroupIdentifier] isEqualToString:draggedGid]);
    }
    [[control cells] replaceObjectAtIndex:cellIndex withObject:pc];
    if (!keepTrailingPlaceholder) {
        [[control cells] removeObjectAtIndex:(cellIndex + 1)];
    }
    if (!keepLeadingPlaceholder) {
        [[control cells] removeObjectAtIndex:(cellIndex - 1)];
    }
    // Set the expanded placeholder as the initial target to prevent the first
    // animation frame from picking the wrong target when currentMouseLoc hasn't
    // been set yet.
    [self setTargetCell:pc];
    // Now that the pure placeholder math is done, put the chips back so they
    // stay visible during the drag.
    [self reinsertDragChipsInTabBar:control];
    [self latchDragOriginSlotOpen];
    ILog(@"distributePlaceholdersInTabBar:withDraggedCell:%@", cell);
    return;
}

// Group variant of -distributePlaceholdersInTabBar:withDraggedCell:. After the
// base 2*i stride (chips stripped), replace the whole contiguous run of `members`
// with ONE expanded placeholder sized to the group, and collapse the run's
// interior + flanking stride placeholders into it -- the block analogue of the
// single-cell cellIndex±1 removal. This yields one drop slot for the group plus
// one before each remaining tab, exactly like a single tab drag.
- (void)distributePlaceholdersInTabBar:(PSMTabBarControl *)control
               withDraggedGroupMembers:(NSArray<PSMTabBarCell *> *)members
                                  chip:(PSMTabBarCell *)chip {
    // Snapshot the run's frame BEFORE stripping chips. -distributePlaceholdersInTabBar:
    // calls -removeAllTabGroupChipCells, which drops the control's only strong
    // reference to `chip` -- PSMTabBarCell is ARC, and the MRR drag callers hold
    // `chip` unretained, so it is deallocated by the strip. Reading [chip frame]
    // afterward is a use-after-free. Members are tab cells, not chips, so they
    // survive the strip and stay valid below.
    NSRect runFrame = [self frameOfRunWithChip:chip members:members inTabBar:control];
    // Read before the strip frees `chip`. Not from a member: a group's first
    // member may be in one of its sub-groups, whose parent is the group itself.
    NSString *parentGid = [[chip.tabGroupParentIdentifier copy] autorelease];
    [self distributePlaceholdersInTabBar:control];
    NSMutableArray *cells = [control cells];
    const NSInteger cA = [cells indexOfObject:members.firstObject];
    const NSInteger cB = [cells indexOfObject:members.lastObject];
    // The members collapse into one wide placeholder, which requires them to be a
    // single contiguous run in the (chip-stripped, placeholder-strided) cell list:
    // positions cA, cA+2, ... cB, i.e. cB - cA == 2*(count-1). A group that isn't
    // contiguous -- e.g. a mix of pinned and unpinned tabs, which the layout
    // segregates to opposite ends -- can't be one block, so bail rather than run
    // the removal off the end of the array.
    if (cA == NSNotFound || cB == NSNotFound || cB < cA ||
        (cB - cA) != 2 * ((NSInteger)members.count - 1)) {
        [self reinsertDragChipsInTabBar:control];
        return;
    }
    PSMTabBarCell *pc = [[[PSMTabBarCell alloc] initPlaceholderWithFrame:runFrame
                                                               expanded:YES
                                                          inControlView:control] autorelease];
    pc.truncationStyle = members.firstObject.truncationStyle;
    // A sub-group's slot stays inside its parent: it carries the parent's id,
    // like a dragged member's slot carries its group's, so the parent's chip
    // stays before it and its outline encloses it. Dropping it back there
    // leaves the sub-group where it was. At the parent's edge, keep the
    // flanking placeholder on the outward side as the "drop outside the
    // parent" slot, as for a group's edge member in a single-tab drag.
    BOOL keepLeadingPlaceholder = NO;
    BOOL keepTrailingPlaceholder = NO;
    if (parentGid.length > 0) {
        pc.tabGroupIdentifier = parentGid;
        BOOL (^inParent)(NSInteger) = ^BOOL(NSInteger k) {
            return k >= 0 && k < (NSInteger)cells.count && [cells[k] isInTabGroup:parentGid];
        };
        keepLeadingPlaceholder = !inParent(cA - 2);
        keepTrailingPlaceholder = !inParent(cB + 2);
    }
    [cells replaceObjectAtIndex:cA withObject:pc];
    // Remove the members' interior + the placeholder after the last member.
    const NSInteger lastRemoved = keepTrailingPlaceholder ? cB : cB + 1;
    for (NSInteger i = lastRemoved; i >= cA + 1; i--) {
        [cells removeObjectAtIndex:i];
    }
    // Remove the placeholder before the first member.
    if (cA - 1 >= 0 && !keepLeadingPlaceholder) {
        [cells removeObjectAtIndex:(cA - 1)];
    }
    [self setTargetCell:pc];
    [self reinsertDragChipsInTabBar:control];
    [self latchDragOriginSlotOpen];
}

// Selection variant of -distributePlaceholdersInTabBar:withDraggedCell:. The
// selected tabs needn't be next to each other. After the base 2*i stride
// (chips stripped), each one but the pressed tab goes with the slot after it,
// which leaves one slot in its gap. The pressed tab is replaced by one
// placeholder as long as all of them, as a single tab is, so the slot the
// drag starts from is the one under the pointer.
- (void)distributePlaceholdersInTabBar:(PSMTabBarControl *)control
                  withDraggedSelection:(NSArray<PSMTabBarCell *> *)members
                           pressedCell:(PSMTabBarCell *)first
                             slotFrame:(NSRect)slotFrame {
    [self distributePlaceholdersInTabBar:control];
    NSMutableArray *cells = [control cells];
    for (PSMTabBarCell *member in [members reverseObjectEnumerator]) {
        if (member == first) {
            continue;
        }
        const NSInteger i = [cells indexOfObject:member];
        if (i == NSNotFound) {
            continue;
        }
        if (i + 1 < (NSInteger)cells.count && [cells[i + 1] isPlaceholder]) {
            [cells removeObjectAtIndex:i + 1];
        }
        [cells removeObjectAtIndex:i];
    }
    const NSInteger i = [cells indexOfObject:first];
    if (i == NSNotFound) {
        [self reinsertDragChipsInTabBar:control];
        return;
    }
    PSMTabBarCell *pc = [[[PSMTabBarCell alloc] initPlaceholderWithFrame:slotFrame
                                                               expanded:YES
                                                          inControlView:control] autorelease];
    pc.truncationStyle = first.truncationStyle;
    // As for a single tab, the slot carries the pressed tab's group so the
    // group's run stays in one piece around it. Dropped back here, the
    // selection joins that group.
    pc.tabGroupIdentifier = first.tabGroupIdentifier;
    pc.tabGroupParentIdentifier = first.tabGroupParentIdentifier;
    // Also as for a single tab, a pressed tab at the edge of its group keeps
    // the placeholder on its outward side, the slot just outside the group.
    // Without it the selection couldn't be dropped there from this side.
    // The other members and their trailing placeholders are gone, so the
    // cells still alternate: the neighboring tabs are at i - 2 and i + 2.
    NSString *gid = first.tabGroupIdentifier;
    BOOL keepLeadingPlaceholder = NO;
    BOOL keepTrailingPlaceholder = NO;
    if (gid.length > 0) {
        const NSInteger prev = i - 2;
        keepLeadingPlaceholder = (prev < 0 || ![[cells[prev] tabGroupIdentifier] isEqualToString:gid]);
        const NSInteger next = i + 2;
        keepTrailingPlaceholder = (next >= (NSInteger)cells.count ||
                                   ![[cells[next] tabGroupIdentifier] isEqualToString:gid]);
    }
    [cells replaceObjectAtIndex:i withObject:pc];
    if (!keepTrailingPlaceholder && i + 1 < (NSInteger)cells.count && [cells[i + 1] isPlaceholder]) {
        [cells removeObjectAtIndex:i + 1];
    }
    if (!keepLeadingPlaceholder && i - 1 >= 0 && [cells[i - 1] isPlaceholder]) {
        [cells removeObjectAtIndex:i - 1];
    }
    [self setTargetCell:pc];
    [self reinsertDragChipsInTabBar:control];
    [self latchDragOriginSlotOpen];
}

// The slot a drag starts from is already open. A slot beside a collapsed group
// otherwise opens only once the mouse pauses on it (see _collapsedDropSettled),
// so without this the origin slot would close as soon as the mouse moved,
// shoving the tabs after it and back. It stays open while it is the target.
- (void)latchDragOriginSlotOpen {
    PSMTabBarCell *origin = [self targetCell];
    _collapsedOpenSlotTarget = origin;
    _collapsedDropSettled = (origin != nil);
}

- (void)distributePlaceholdersInTabBar:(PSMTabBarControl *)control {
    // Run the whole drag in a pure tab-cell world: strip group chip cells
    // so the placeholder stride (2*i) and every cell<->tab index below
    // aren't thrown off by non-tab cells. Chips are re-derived in
    // -finishDrag. (Cross-window add/remove re-derives via the reconciler.)
    // A bar shown in a display order (sorted) stays in it: putting its cells
    // in tab view order would show the tabs in another order for the length
    // of the drag, with a section heading for each run.
    [control removeTabGroupChipCellsKeepingOrder];
    // Snapshot every real cell's width so the drag animation can shrink tabs
    // proportionally (and restore them) when an expanding drop slot needs room
    // in a full bar; see -calculateDragAnimationForTabBar:.
    for (PSMTabBarCell *baseCell in [control cells]) {
        baseCell.dragBaseWidth = baseCell.frame.size.width;
    }
    int i;
    int numVisibleTabs = [control numberOfVisibleTabs];
    PSMTabBarCell *draggedCell = [self draggedCell];
    NSRect draggedCellFrame;
    NSLineBreakMode truncationStyle;
    if (draggedCell) {
        draggedCellFrame = [draggedCell frame];
        truncationStyle = draggedCell.truncationStyle;
    } else {
        draggedCellFrame = [[[control cells] objectAtIndex:0] frame];
        truncationStyle = [[[control cells] objectAtIndex:0] truncationStyle];
    }
    // A collapsed group's first member has a zero frame. Slots sized from it
    // would have no cross-axis extent, so the mouse could never hit one and
    // targeting would fall back to positional guesses. Take the cross-axis
    // from a full-size tab instead.
    const BOOL horizontalBar = ([control orientation] == PSMTabBarHorizontalOrientation);
    if (horizontalBar ? NSHeight(draggedCellFrame) <= 0 : NSWidth(draggedCellFrame) <= 0) {
        NSRect reference = [PSMTabBarControl firstFullSizeTabCellFrameInCells:[control cells]];
        if (NSIsEmptyRect(reference)) {
            // Every tab is collapsed: use the bar itself.
            reference = [control bounds];
        }
        if (horizontalBar) {
            draggedCellFrame.origin.y = reference.origin.y;
            draggedCellFrame.size.height = reference.size.height;
        } else {
            draggedCellFrame.origin.x = reference.origin.x;
            draggedCellFrame.size.width = reference.size.width;
        }
    }
    for (i = 0; i < numVisibleTabs; i++) {
        PSMTabBarCell *pc = [[[PSMTabBarCell alloc] initPlaceholderWithFrame:draggedCellFrame expanded:NO inControlView:control] autorelease];
        pc.truncationStyle = truncationStyle;
        [[control cells] insertObject:pc atIndex:(2 * i)];
    }

    PSMTabBarCell *pc = [[[PSMTabBarCell alloc] initPlaceholderWithFrame:draggedCellFrame expanded:NO inControlView:control] autorelease];
    pc.truncationStyle = truncationStyle;
    if ([[control cells] count] > (2 * numVisibleTabs)) {
        [[control cells] insertObject:pc atIndex:(2 * numVisibleTabs)];
    } else {
        [[control cells] addObject:pc];
    }
    ILog(@"distributePlaceholdersInTabBar draggedCell=%@", draggedCell);
}

- (void)removeAllPlaceholdersFromTabBar:(PSMTabBarControl *)control {
    int i, cellCount = [[control cells] count];
    for (i = (cellCount - 1); i >= 0; i--) {
        PSMTabBarCell *cell = [[control cells] objectAtIndex:i];
        if ([cell isPlaceholder]) {
            [control removeCell:cell];
        } else {
            cell.dragBaseWidth = 0;  // out of the drag: the real layout owns widths again
        }
    }
    // redraw. control is nil when the drag has no source tab bar any more (finishDrag after
    // the source was cleared). The target is declared nonnull; a request with a nil target
    // raises nothing and is never delivered to any object.
    if (!control) {
        return;
    }
    [[NSRunLoop currentRunLoop] performSelector:@selector(update)
                                         target:control
                                       argument:nil
                                          order:1
                                          modes:@[ NSEventTrackingRunLoopMode, NSDefaultRunLoopMode ]];
    [[NSRunLoop currentRunLoop] performSelector:@selector(display)
                                         target:control
                                       argument:nil
                                          order:1
                                          modes:@[ NSEventTrackingRunLoopMode, NSDefaultRunLoopMode ]];
}

#pragma mark -
#pragma mark Archiving

- (void)encodeWithCoder:(NSCoder *)aCoder {
    if ([aCoder allowsKeyedCoding]) {
        [aCoder encodeObject:_sourceTabBar forKey:@"sourceTabBar"];
        [aCoder encodeObject:_destinationTabBar forKey:@"destinationTabBar"];
        [aCoder encodeObject:_participatingTabBars forKey:@"participatingTabBars"];
        [aCoder encodeObject:_draggedCell forKey:@"draggedCell"];
        [aCoder encodeInt:_draggedCellIndex forKey:@"draggedCellIndex"];
        [aCoder encodeBool:_isDragging forKey:@"isDragging"];
        [aCoder encodeObject:_animationTimer forKey:@"animationTimer"];
        [aCoder encodeObject:_sineCurveWidths forKey:@"sineCurveWidths"];
        [aCoder encodePoint:_currentMouseLoc forKey:@"currentMouseLoc"];
        [aCoder encodeObject:_targetCell forKey:@"targetCell"];
    }
}

- (id)initWithCoder:(NSCoder *)aDecoder {
    self = [super init];
    if (self) {
        if ([aDecoder allowsKeyedCoding]) {
            _sourceTabBar = [[aDecoder decodeObjectForKey:@"sourceTabBar"] retain];
            _destinationTabBar = [[aDecoder decodeObjectForKey:@"destinationTabBar"] retain];
            _participatingTabBars = [[aDecoder decodeObjectForKey:@"participatingTabBars"] retain];
            _draggedCell = [[aDecoder decodeObjectForKey:@"draggedCell"] retain];
            _draggedCellIndex = [aDecoder decodeIntForKey:@"draggedCellIndex"];
            _isDragging = [aDecoder decodeBoolForKey:@"isDragging"];
            _animationTimer = [[aDecoder decodeObjectForKey:@"animationTimer"] retain];
            _sineCurveWidths = [[aDecoder decodeObjectForKey:@"sineCurveWidths"] retain];
            _currentMouseLoc = [aDecoder decodePointForKey:@"currentMouseLoc"];
            _targetCell = [[aDecoder decodeObjectForKey:@"targetCell"] retain];
        }
    }
    return self;
}

@end
