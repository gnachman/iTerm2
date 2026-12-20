//
//  PSMTabBarCell.h
//  PSMTabBarControl
//
//  Created by John Pannell on 10/13/05.
//  Copyright 2005 Positive Spin Media. All rights reserved.
//

#import <Cocoa/Cocoa.h>
#import "PSMTabBarControl.h"
#import "PSMProgressIndicator.h"

@class PSMTabBarCell;
@class PSMTabBarControl;
@protocol PSMTabStyle;

@protocol PSMTabBarControlProtocol <NSObject>
- (void)tabClick:(id)sender;
// 0=left, 1=right, 2=middle
- (void)closeTabClick:(id)sender button:(int)button;
- (id<PSMTabStyle>)style;
- (void)update:(BOOL)animate;
- (BOOL)automaticallyAnimates;
- (PSMTabBarOrientation)orientation;
- (id<PSMTabBarControlDelegate>)delegate;
- (NSTabView *)tabView;
- (BOOL)supportsMultiLineLabels;
- (BOOL)shouldShowActivityIndicators;
// A cell with a progress bar of the control's own keeps its indicator hidden.
- (BOOL)shouldShowCustomProgressBarForTabCell:(PSMTabBarCell *)cell;
- (BOOL)layoutDependsOnContentsOfCell:(PSMTabBarCell *)cell;
// Redraws whatever shows the cell's contents.
- (void)redrawCell:(PSMTabBarCell *)cell;
@end

@interface PSMTabBarCell : NSActionCell <NSCoding>
// Is this the last cell? Only valid while drawing.
@property(nonatomic, assign) BOOL isLast;
@property(nonatomic, assign) BOOL isCloseButtonSuppressed;
@property(nonatomic, readonly) BOOL closeButtonVisible;
@property(nonatomic, assign) int tabState;
@property(nonatomic, assign) NSRect frame;
@property(nonatomic, assign) BOOL isInOverflowMenu;
@property(nonatomic, assign) BOOL closeButtonPressed;
@property(nonatomic, assign) BOOL closeButtonOver;
@property(nonatomic, assign) BOOL hasCloseButton;
@property(nonatomic, assign) BOOL hasIcon;
@property(nonatomic, assign) int count;
@property(nonatomic, assign) BOOL isPlaceholder;
// A tab-group chip cell: a first-class cell in the control's cell list
// that heads a contiguous run of same-group tabs. Like a placeholder it
// has no representedObject/tab (so it's inert to selection/close/drop),
// but unlike a placeholder it is persistent. Its group is tabGroupIdentifier;
// name/color come from the control's tabGroupDataSource at draw time.
@property(nonatomic, assign) BOOL isTabGroupChip;
// A real tab cell whose group is collapsed: it stays in the control's cell list
// and in the NSTabView (so every select/close/move path keeps working), but is
// given a zero-size frame, no intercell spacing, and is skipped by every
// draw/count/hit-test/accessibility loop. Unlike isInOverflowMenu it never gets
// an overflow "..." menu item, so a collapsed member is truly hidden.
@property(nonatomic, assign) BOOL isCollapsedHidden;
// A collapsed member that has finished collapsing: zero width in a horizontal
// bar, zero height in a vertical one. It must not be drawn. Mid-animation it
// still has some size and draws.
@property(nonatomic, readonly) BOOL isHiddenByCollapse;
@property(nonatomic, assign) int currentStep;
@property(nonatomic, copy) NSString *modifierString;
@property(nonatomic, retain) NSColor *tabColor;
// Identifier of the tab group this cell belongs to, or nil. The control
// uses runs of equal identifiers to place group chips; attributes come
// from the control's tabGroupDataSource, not from the cell. (No
// nullability specifier: this header has no NS_ASSUME_NONNULL region and
// annotating one pointer would force annotating them all.)
@property(nonatomic, copy) NSString *tabGroupIdentifier;
// The parent of this cell's group when that group is a sub-group, else nil.
// Nesting is one level deep. On a chip cell it marks a sub-group's chip, which
// the control draws inside its parent's run (the parent's run spans its direct
// members, its sub-groups' chips, and their members).
@property(nonatomic, copy) NSString *tabGroupParentIdentifier;
// YES on a real tab cell whose group's PARENT is collapsed (the cell is then
// also isCollapsedHidden). Lets the control tell "hidden because my sub-group
// is collapsed" from "hidden because the enclosing group is collapsed", which
// decides whether the sub-group's chip is hidden too.
@property(nonatomic, assign) BOOL isTabGroupParentCollapsed;
// YES if the cell belongs to `groupID` directly or as a member of one of its
// sub-groups. For a chip cell: YES for its own group and for its parent.
- (BOOL)isInTabGroup:(NSString *)groupID;
// YES if this cell, found after the chip of `groupID`, continues that group's
// run: a tab cell in the group (directly or through a sub-group), or the chip
// of one of its sub-groups. Says nothing about placeholders.
- (BOOL)continuesRunOfTabGroup:(NSString *)groupID;
// For a tab cell in the run of `groupID`: YES if it is hidden by `groupID`'s OWN
// collapsed state (as opposed to a collapsed sub-group of it).
- (BOOL)isCollapsedByTabGroup:(NSString *)groupID;
// This cell's group path, outermost first: @[] when ungrouped, @[gid] for a
// top-level group, @[parent, gid] for a sub-group. For a chip, the path of its
// group.
- (NSArray<NSString *> *)tabGroupPath;
// For a drag drop-slot placeholder that sits just after a group's last member:
// the id of the group a tab dropped here should join (its "end of group" slot).
// nil on every non-slot cell and on slots that don't join a group.
@property(nonatomic, copy) NSString *joinsTabGroupIdentifier;
// When joinsTabGroupIdentifier is a sub-group, its parent. The slot is inside
// the parent's run too, so the parent's outline grows over it.
@property(nonatomic, copy) NSString *joinsTabGroupParentIdentifier;
// YES for a drag drop-slot placeholder that joins a COLLAPSED group (its
// front-of-group or end-of-group slot). Such a group draws no member cells, so
// the drag code uses this flag to recognize when the cursor is over a collapsed
// group's chip: hovering it (either side of the chip's midpoint) highlights the
// chip and makes a drop join the group, while the midpoint still governs whether
// the group has visually slid aside yet. Its group id is carried in
// joinsTabGroupIdentifier. NO on every other cell.
@property(nonatomic, assign) BOOL isCollapsedGroupJoinSlot;
// The cell's width when drop-slot placeholders were distributed for the
// current drag; 0 outside a drag. The drag animation shrinks real tabs
// proportionally from this base when an expanding drop slot needs room in a
// full (stretch-to-fit) bar, so repeated ticks never compound the shrink.
@property(nonatomic, assign) CGFloat dragBaseWidth;
@property(nonatomic, readonly) PSMProgressIndicator *indicator;
@property(nonatomic, readonly) PSMCachedTitle *cachedTitle;
@property(nonatomic, readonly) PSMCachedTitle *cachedSubtitle;
@property(nonatomic, readonly) NSSize stringSize;
@property(nonatomic, readonly) float width;
@property(nonatomic, readonly) float minimumWidthOfCell;
@property(nonatomic, readonly) float desiredWidthOfCell;
@property(nonatomic, readonly) id<PSMTabStyle> style;
@property(nonatomic, assign) NSLineBreakMode truncationStyle;  // How to truncate title.
// The parts of the title that smart truncation counted when it last chose truncationStyle, so a
// title change that leaves them alone can skip recounting every tab. nil if it hasn't counted them.
@property(nonatomic, copy) NSArray *smartTruncationKey;
@property(nonatomic, readonly) NSAccessibilityElement *element;
@property(nonatomic, copy) NSString *subtitleString;
@property(nonatomic, readonly) CGFloat highlightAmount;
@property(nonatomic) PSMProgress progress;
@property(nonatomic) BOOL isProcessing;
@property(nonatomic, assign) BOOL isPinned;

// creation/destruction
- (id)initWithControlView:(PSMTabBarControl *)controlView;
- (id)initPlaceholderWithFrame:(NSRect)frame expanded:(BOOL)value inControlView:(PSMTabBarControl *)controlView;

// accessors
- (void)setStringValue:(NSString *)aString;

// component attributes
- (NSRect)indicatorRectForFrame:(NSRect)cellFrame;
- (NSRect)closeButtonRectForFrame:(NSRect)cellFrame;

// drawing
- (void)drawWithFrame:(NSRect)cellFrame inView:(NSView *)controlView;
- (void)drawPostHocDecorationsOnSelectedCell:(PSMTabBarCell *)cell
                               tabBarControl:(PSMTabBarControl *)bar;

// drag support
- (NSImage *)dragImage;

// iTerm additions
- (void)updateForStyle;
- (void)updateHighlight;
- (void)updateIndicators;

- (void)removeCloseButtonTrackingRectFrom:(NSView *)view;
- (void)removeCellTrackingRectFrom:(NSView *)view;

- (void)setCellTrackingRect:(NSRect)rect
                   userData:(NSDictionary *)data
               assumeInside:(BOOL)flag
                       view:(NSView *)view;

- (void)setCloseButtonTrackingRect:(NSRect)rect
                          userData:(NSDictionary *)data
                      assumeInside:(BOOL)flag
                              view:(NSView *)view;
// Moves the close button's tracking rect, if it has one, to rect, and
// highlights the button if mouseLocation (in view's coordinates) is over it.
// Moving it generates no mouse entered or exited events.
- (void)moveCloseButtonTrackingRectTo:(NSRect)rect
                               inView:(NSView *)view
                        mouseLocation:(NSPoint)mouseLocation;

@end
