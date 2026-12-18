/*
 **  ProfileListView.h
 **  iTerm
 **
 **  Created by George Nachman on 8/26/10.
 **  Project: iTerm
 **
 **  Description: Custom view that shows a search field and table of profiles
 **    and integrates them.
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
 */

#import <Cocoa/Cocoa.h>
#import "ProfileModel.h"
#import "ProfileTableView.h"
#import "FutureMethods.h"

@class ProfileListView;
@class ProfileModelWrapper;
@class ProfileTableRow;
@class ProfileTableView;
@class ProfileTagsView;
@class iTermSearchField;

// Post this after deleting a profile. It will call -reloadData.
extern NSString *const kProfileWasDeletedNotification;

@protocol ProfileListViewDelegate <NSObject>
@optional
- (void)profileTableSelectionDidChange:(id)profileTable;

- (void)profileTableSelectionWillChange:(id)profileTable;

- (void)profileTableRowSelected:(id)profileTable;

- (NSMenu*)profileTable:(id)profileTable menuForEvent:(NSEvent*)theEvent;

- (void)profileTableFilterDidChange:(ProfileListView *)profileListView;

- (void)profileTableTagsVisibilityDidChange:(ProfileListView *)profileListView;
@end

@interface ProfileListView : NSView <
  NSSplitViewDelegate,
  NSTextFieldDelegate,
  NSTableViewDataSource,
  NSTableViewDelegate,
  ProfileTableMenuHandler>

@property(nonatomic, readonly) BOOL tagsVisible;
@property(nonatomic) CGFloat tagsFraction;
@property(nonatomic, weak) IBOutlet id<ProfileListViewDelegate> delegate;
@property(nonatomic, readonly) NSInteger numberOfRows;
@property(nonatomic, readonly) NSSet<NSString*> *selectedGuids;
@property(nonatomic, readonly) BOOL hasSelection;

// Don't use these if you've called allowMultipleSelections.
@property(nonatomic, readonly) NSInteger selectedRow;
@property(nonatomic, readonly) NSString *selectedGuid;
@property(nonatomic, readonly) NSDictionary *restorableState;
@property(nonatomic) ProfileType profileTypes;
// The filter field. Normally at the top of this view.
@property(nonatomic, readonly) NSSearchField *searchField;
// When YES, the search field has been moved to another view, which lays it out, and the list
// fills this view.
@property(nonatomic) BOOL searchFieldPlacedElsewhere;
// When YES, the tags are shown above the list rather than beside it.
@property(nonatomic) BOOL tagsAbove;
// When YES, the default profile's star is at the right of its row rather than before its name.
@property(nonatomic) BOOL defaultStarAtTrailingEdge;
// Holds the tags and the profiles.
@property(nonatomic, readonly) NSSplitView *tagsSplitView;

- (instancetype)initWithFrame:(NSRect)frameRect model:(ProfileModel*)dataSource;
- (instancetype)initWithFrame:(NSRect)frameRect model:(ProfileModel*)dataSource font:(NSFont *)font;
- (instancetype)initWithFrame:(NSRect)frameRect model:(ProfileModel*)dataSource font:(NSFont *)font profileTypes:(ProfileType)profileTypes;
- (ProfileModelWrapper*)dataSource;
- (void)setUnderlyingDatasource:(ProfileModel*)dataSource;
- (void)focusSearchField;
- (BOOL)searchFieldHasText;
- (void)forceOverlayScroller;

- (void)reloadData;
- (void)selectRowIndex:(int)theIndex;
- (void)selectRowByGuid:(NSString*)guid;
- (void)clearSearchField;
- (void)allowEmptySelection;
- (void)allowMultipleSelections;
- (void)deselectAll;
- (void)multiColumns;

- (NSArray *)orderedSelectedGuids;
- (void)dataChangeNotification:(id)sender;
- (void)onDoubleClick:(id)sender;
- (void)eraseQuery;
- (void)resizeSubviewsWithOldSize:(NSSize)oldBoundsSize;
- (void)turnOnDebug;
- (NSTableView*)tableView;
// The table listing tags.
- (NSTableView *)tagsTableView;

- (void)setFont:(NSFont *)theFont;
- (void)disableArrowHandler;

- (void)toggleTags;
- (void)setTagsOpen:(BOOL)open animated:(BOOL)animated;

// Keep the currently selected profile in the list and selected even if it no longer matches the
// filter.
- (void)lockSelection;
- (void)selectLockedSelection;
- (void)unlockSelection;
- (void)restoreFromState:(NSDictionary *)state;

@end
