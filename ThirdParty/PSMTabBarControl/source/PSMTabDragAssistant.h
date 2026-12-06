//
//  PSMTabDragAssistant.h
//  PSMTabBarControl
//
//  Created by John Pannell on 4/10/06.
//  Copyright 2006 Positive Spin Media. All rights reserved.
//

/*
 This class is a sigleton that manages the details of a tab drag and drop.  The details were beginning to overwhelm me when keeping all of this in the control and cells :-)
 */

#import <Cocoa/Cocoa.h>
#import "PSMTabBarControl.h"
#import "PSMTabDragSessionDriver.h"
@class PSMTabBarCell;
@class PSMTabDragWindow;

#define kPSMTabDragAnimationSteps 8
#define kPSMTabDragWindowAlpha 0.75
#define PI 3.1417

// Present on a tab-bar drag's pasteboard when the dragged unit is a whole tab
// group rather than a single tab. A drop target can read group-ness off the
// NSDraggingInfo instead of querying the shared drag assistant.
extern NSString *const PSMTabDragIsGroupPasteboardType;

// Present on a tab-bar drag's pasteboard when several selected tabs are being
// dragged together. Like PSMTabDragIsGroupPasteboardType, it lets a drop target
// that can take only one tab refuse the drag.
extern NSString *const PSMTabDragIsSelectionPasteboardType;

@interface PSMTabDragAssistant : NSObject

@property (nonatomic, readonly) BOOL dropping;

// The live AppKit services a drag uses: the NSDraggingSession and the pointer
// polling. Defaults to a PSMAppKitTabDragSessionDriver. Tests substitute a fake
// so that no real dragging session is ever armed in the test process; see the
// comment on PSMTabDragSessionDriver for why a real one is fatal there.
@property (nonatomic, retain) id<PSMTabDragSessionDriver> dragSessionDriver;

// Frame of the floating window that carries the dragged tab's image, or
// NSZeroRect when no drag is in flight. Exposed so tests driving a simulated
// drag can assert that the image tracks the pointer.
@property (nonatomic, readonly) NSRect dragTabWindowFrame;

// YES while a tab drag is locked to its source tab bar because the pointer hasn't
// moved far enough across the bar to mean anything but a reorder. Other drop
// targets must refuse a tab drag while this is YES; releasing it anywhere drops the
// tab into the source bar. Brings the lock up to date with the pointer first.
@property (nonatomic, readonly) BOOL dragIsLockedToSourceTabBar;

// Creation/destruction
+ (PSMTabDragAssistant *)sharedDragAssistant;

// Extra leftward shift applied to `tabBar`'s cells mid-drag so a drop slot
// past a scrollable bar's viewport is revealed (drag auto-scroll), else 0.
// The bar's drawRect reads this so its scroll clipping tracks the shift.
- (CGFloat)dragScrollNudgeForTabBar:(PSMTabBarControl *)tabBar;

// Accessors
- (PSMTabBarControl *)sourceTabBar;
- (void)setSourceTabBar:(PSMTabBarControl *)tabBar;
- (PSMTabBarControl *)destinationTabBar;
- (void)setDestinationTabBar:(PSMTabBarControl *)tabBar;
- (PSMTabBarCell *)draggedCell;
- (void)setDraggedCell:(PSMTabBarCell *)cell;
- (int)draggedCellIndex;
- (void)setDraggedCellIndex:(int)value;
- (BOOL)isDragging;
- (void)setIsDragging:(BOOL)value;
// YES if `item` is the tab being dragged (or a member of the dragged group).
- (BOOL)isDraggingTabViewItem:(NSTabViewItem *)item;
- (NSPoint)currentMouseLoc;
- (void)setCurrentMouseLoc:(NSPoint)point;
- (PSMTabBarCell *)targetCell;
- (void)setTargetCell:(PSMTabBarCell *)cell;
// The id of the collapsed group the cursor is currently over during a single-tab
// drag (drives the chip highlight and join-on-drop), or nil. See the ivar.
- (NSString *)collapsedGroupJoinTargetIdentifier;

// Functionality
- (void)startAnimationWithOrientation:(PSMTabBarOrientation)orientation width:(CGFloat)width;
- (void)startDraggingCell:(PSMTabBarCell *)cell fromTabBar:(PSMTabBarControl *)control withMouseDownEvent:(NSEvent *)event;
// Start dragging a whole tab group by its chip (the group's block flows through
// the same machinery as a single tab). `members` are the group's member tab cells.
- (void)startDraggingGroupWithChip:(PSMTabBarCell *)chip
                           members:(NSArray<PSMTabBarCell *> *)members
                        fromTabBar:(PSMTabBarControl *)control
                withMouseDownEvent:(NSEvent *)event;
// Start dragging the tabs of a multiple selection together. `members` are
// their cells in bar order (at least two, none pinned) and `pressedCell` is the
// one the drag began on, which stays under the pointer. They are dropped next
// to each other, joining the tab group they land inside, if any (see the
// delegate's -tabView:dropTabViewItems:inTabBar:beforeTabViewItem:joiningGroupWithID:).
- (void)startDraggingSelectedCells:(NSArray<PSMTabBarCell *> *)members
                       pressedCell:(PSMTabBarCell *)pressedCell
                        fromTabBar:(PSMTabBarControl *)control
                withMouseDownEvent:(NSEvent *)event;
- (void)draggingEnteredTabBar:(PSMTabBarControl *)control atPoint:(NSPoint)mouseLoc;
- (void)draggingUpdatedInTabBar:(PSMTabBarControl *)control atPoint:(NSPoint)mouseLoc;
- (void)draggingExitedTabBar:(PSMTabBarControl *)control;
// AppKit says the pointer left `control`. Returns YES if the exit should be ignored
// for now because the drag is locked to `control`; it is replayed if the drag
// unlocks while the pointer is still outside.
- (BOOL)shouldDeferDraggingExitFromTabBar:(PSMTabBarControl *)control;
// The tab bar under the drag refuses the dragged tab (as during a tab bar
// search), or nil. A release while one does snaps the tab back, rather than
// tearing it off as a release over no bar would.
- (void)setRefusingTabBar:(PSMTabBarControl *)control;
// The drag left `control`, so it no longer refuses it.
- (void)clearRefusingTabBar:(PSMTabBarControl *)control;
// Whether the source bar refuses its own tab, as during a tab bar search.
- (BOOL)sourceTabBarRefusesDrop;
// Whether the dragged tab is its window's only tab. Its bar declines it, but
// that isn't a refusal: dragging it moves the window.
- (BOOL)draggedTabIsAloneInSourceBar;
- (void)performDragOperation:(id<NSDraggingInfo>)sender;
- (void)draggedImageEndedAt:(NSPoint)aPoint operation:(NSDragOperation)operation;
- (void)finishDrag;

- (void)draggingBeganAt:(NSPoint)aPoint;
- (void)draggingMovedTo:(NSPoint)aPoint;

// Animation
- (void)animateDrag:(NSTimer *)timer;
- (void)calculateDragAnimationForTabBar:(PSMTabBarControl *)control;

// Placeholder
- (void)distributePlaceholdersInTabBar:(PSMTabBarControl *)control withDraggedCell:(PSMTabBarCell *)cell;
- (void)distributePlaceholdersInTabBar:(PSMTabBarControl *)control;
- (void)removeAllPlaceholdersFromTabBar:(PSMTabBarControl *)control;

// Re-derive chip cells (plus the front-of-group and end-of-group join slots)
// into a chips-stripped, placeholder-laden cell list mid-drag. Exposed for
// unit tests of the slot layout.
- (void)reinsertDragChipsInTabBar:(PSMTabBarControl *)control;

// Whether the chip at `chipIndex` leads a collapsed group: one whose tabs are
// all hidden. Exposed for unit tests.
- (BOOL)chipLeadsCollapsedRunInCells:(NSArray *)cells atIndex:(NSInteger)chipIndex;

// The chip index of the collapsed group beside the group whose chip is at
// `ci` (direction -1 = before, +1 = after), or NSNotFound. Exposed for unit
// tests.
- (NSInteger)collapsedGroupChipAtIndex:(NSInteger)ci
          adjacentPillChipIndexInCells:(NSArray<PSMTabBarCell *> *)cells
                             direction:(NSInteger)direction;

// Whether a drop slot at `index` is next to a collapsed group, so it opens
// only once the drag settles. Exposed for unit tests.
- (BOOL)placeholderAtIndex:(NSInteger)index isAdjacentToCollapsedRunInCells:(NSArray *)cells;

// Whether the drag is of a whole tab group (by its chip).
- (BOOL)isDraggingTabGroup;
// Whether the drag is of several selected tabs together.
- (BOOL)isDraggingSelectedTabs;

// With chips present in `control`, the group id the just-dropped cell landed
// inside, or nil if it landed outside every group. Reads targetCell and
// draggedCell. Exposed for unit tests of drop-membership resolution.
- (NSString *)groupContainingDropOfCell:(PSMTabBarCell *)cell
                               inTabBar:(PSMTabBarControl *)control
    NS_SWIFT_NAME(groupContainingDrop(of:inTabBar:));

// For a whole-group drag, the top-level group a drop at `target` lands inside
// (the dragged group becomes its sub-group), or nil. Cells in `excluded` and
// placeholders are transparent. Exposed for unit tests.
- (NSString *)parentGroupForGroupDropAtTarget:(PSMTabBarCell *)target
                                               inCells:(NSArray<PSMTabBarCell *> *)cells
                                             excluding:(NSArray<PSMTabBarCell *> *)excluded
    NS_SWIFT_NAME(parentGroupForGroupDrop(at:in:excluding:));

// If the tab at `index` ends an expanded top-level group's run (counting its
// sub-groups' tabs), that group's id; otherwise nil. A nestable group drag gets
// a slot after it that drops at the end of the group, inside it.
- (NSString *)topLevelTabGroupEndingRunAtIndex:(NSInteger)index
                                       inCells:(NSArray<PSMTabBarCell *> *)cells
    NS_SWIFT_NAME(topLevelTabGroupEndingRun(at:in:));

// The slot to target when the mouse is over the open placeholder `slot`. A gap
// holding more than one join slot is split into one zone per choice.
- (PSMTabBarCell *)slotInGapAroundPlaceholder:(PSMTabBarCell *)slot
                                      inCells:(NSArray<PSMTabBarCell *> *)cells
                                      atMouse:(NSPoint)mouseLoc
                                   horizontal:(BOOL)horizontal
    NS_SWIFT_NAME(slotInGap(around:in:atMouse:horizontal:));

// Where a whole-group drag may land given the proposed slot: interior slots of
// groups it may not enter snap to that group's near edge. Exposed for unit tests.
- (PSMTabBarCell *)groupDropTargetForProposedTarget:(PSMTabBarCell *)proposed
                                            inCells:(NSArray<PSMTabBarCell *> *)cells
                                            atMouse:(NSPoint)mouseLoc
                                         horizontal:(BOOL)horizontal
                                    draggedParentID:(NSString *)draggedParentID
                                            canNest:(BOOL)canNest;

@end

@interface PSMTabBarControl (DragAccessors)

- (id<PSMTabStyle>)style;
- (NSMutableArray *)cells;
- (void)setControlView:(id)view;
- (id)cellForPoint:(NSPoint)point cellFrame:(NSRectPointer)outFrame;
- (PSMTabBarCell *)lastVisibleTab;
- (int)numberOfVisibleTabs;
- (float)availableCellWidthWithOverflow:(BOOL)withOverflow;
- (BOOL)tabBarIsScrollable;

@end
