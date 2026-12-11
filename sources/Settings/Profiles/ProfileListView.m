/*
 **  ProfileListView.m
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

#import "ProfileListView.h"

#import "SFSymbolEnum/SFSymbolEnum.h"
#import "DebugLogging.h"
#import "iTermSplitViewAnimation.h"
#import "ITAddressBookMgr.h"
#import "NSDictionary+Profile.h"
#import "NSArray+iTerm.h"
#import "NSMutableAttributedString+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSStringITerm.h"
#import "NSTableView+iTerm.h"
#import "NSTextField+iTerm.h"
#import "PTYSession.h"
#import "ProfileModel.h"
#import "ProfileModelWrapper.h"
#import "ProfileTableRow.h"
#import "ProfileTableView.h"
#import "ProfileTagsView.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermSearchField.h"
#import "NSView+RecursiveDescription.h"
#import "NSWindow+iTerm.h"
#import "NSWorkspace+iTerm.h"

#define kProfileTableViewDataType @"com.googlecode.iterm2.iTerm2ProfileGuid"

// NSAttributedString attribute keys
static NSString *const iTermProfileListViewRestorableStateTagsVisible = @"iTermProfileListViewRestorableStateTagsVisible";
static NSString *const iTermProfileListViewRestorableStateTagsFraction = @"iTermProfileListViewRestorableStateTagsFraction";

NSString *const kProfileWasDeletedNotification = @"kProfileWasDeletedNotification";

const int kSearchWidgetHeight = 22;
const int kInterWidgetMargin = 10;
const CGFloat kTagsViewWidth = 0;  // TODO: remember this for each superview
const CGFloat kDefaultTagsWidth = 80;
// The tags' height when they're above the list.
const CGFloat kDefaultTagsHeight = 120;

@interface ProfileListView () <NSSearchFieldDelegate, ProfileTagsViewDelegate>
@end

@implementation ProfileListView {
    BOOL tagsViewIsCollapsed_;
    NSScrollView* scrollView_;
    iTermSearchField* searchField_;
    ProfileTableView* tableView_;
    NSTableColumn* tableColumn_;
    NSTableColumn* commandColumn_;
    NSTableColumn* shortcutColumn_;
    NSTableColumn* tagsColumn_;
    id<ProfileListViewDelegate> delegate_;
    NSSet* selectedGuids_;
    BOOL debug;
    ProfileModelWrapper *dataSource_;
    int margin_;
    ProfileTagsView *tagsView_;
    // The tags are opening (from nothing), so their size isn't a request to hide them.
    BOOL _openingTags;
    // How wide (or tall, above the list) the tags were when last closed; 0 until then.
    CGFloat _lastTagsExtent;
    // The size they last opened at, which may be smaller than _lastTagsExtent to fit.
    CGFloat _openedTagsExtent;
    NSSplitView *splitView_;
    NSMutableDictionary<NSNumber *, NSNumber *> *_savedHeights;

    // Cached row height info
    BOOL _haveHeights;
    CGFloat _heightWithTags;
    CGFloat _heightWithoutTags;
    NSFont *_font;
    NSInteger _restoringSelection;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    return [self initWithFrame:frameRect model:[ProfileModel sharedInstance]];
}


- (instancetype)initWithFrame:(NSRect)frameRect model:(ProfileModel*)dataSource {
    return [self initWithFrame:frameRect model:dataSource font:nil];
}

- (instancetype)initWithFrame:(NSRect)frameRect model:(ProfileModel *)dataSource font:(NSFont *)font {
    return [self initWithFrame:frameRect model:dataSource font:font profileTypes:ProfileTypeAll];
}

- (instancetype)initWithFrame:(NSRect)frameRect model:(ProfileModel*)dataSource font:(NSFont *)font profileTypes:(ProfileType)profileTypes {
    self = [super initWithFrame:frameRect];
    if (self) {
        _profileTypes = profileTypes;
        _savedHeights = [[NSMutableDictionary alloc] init];
        margin_ = kInterWidgetMargin;
        [self setUnderlyingDatasource:dataSource];
        debug = NO;

        NSRect frame = [self frame];
        NSRect searchFieldFrame;
        searchFieldFrame.origin.x = 0;
        searchFieldFrame.origin.y = frame.size.height - kSearchWidgetHeight;
        searchFieldFrame.size.height = kSearchWidgetHeight;
        searchFieldFrame.size.width = frame.size.width;
        searchField_ = [[iTermSearchField alloc] initWithFrame:searchFieldFrame];
        [self _addTags:[[dataSource_ underlyingModel] allTags] toSearchField:searchField_];
        ITERM_IGNORE_PARTIAL_BEGIN
        [searchField_ setDelegate:self];
        ITERM_IGNORE_PARTIAL_END
        [self addSubview:searchField_];
        self.delegate = nil;

        // Split view ------------------------------------------------------------------------------
        NSRect splitViewFrame = NSMakeRect(0,
                                           0,
                                           frame.size.width,
                                           frame.size.height - kSearchWidgetHeight - margin_);
        splitView_ = [[[NSSplitView alloc] initWithFrame:splitViewFrame] autorelease];
        splitView_.vertical = YES;
        splitView_.autoresizesSubviews = NO;
        splitView_.delegate = self;
        [self addSubview:splitView_];

        // Scroll view -----------------------------------------------------------------------------
        NSRect scrollViewFrame;
        scrollViewFrame.origin.x = kTagsViewWidth + kInterWidgetMargin;
        scrollViewFrame.origin.y = 0;
        scrollViewFrame.size.width = frame.size.width - scrollViewFrame.origin.x;
        scrollViewFrame.size.height = splitViewFrame.size.height;
        scrollView_ = [[NSScrollView alloc] initWithFrame:scrollViewFrame];
        [scrollView_ setHasVerticalScroller:YES];

        // Table view ------------------------------------------------------------------------------
        NSRect tableViewFrame;
        tableViewFrame.origin.x = 0;
        tableViewFrame.origin.y = 0;

        tableViewFrame.size =
            [NSScrollView contentSizeForFrameSize:scrollViewFrame.size
                          horizontalScrollerClass:nil
                            verticalScrollerClass:[scrollView_.verticalScroller class]
                                       borderType:scrollView_.borderType
                                      controlSize:NSControlSizeRegular
                                    scrollerStyle:scrollView_.verticalScroller.scrollerStyle];

        tableView_ = [[ProfileTableView alloc] initWithFrame:tableViewFrame];
        tableView_.style = NSTableViewStyleInset;

        [tableView_ setMenuHandler:self];
        [tableView_ registerForDraggedTypes:[NSArray arrayWithObject:kProfileTableViewDataType]];
        [tableView_ setSelectionHighlightStyle:NSTableViewSelectionHighlightStyleRegular];
        [tableView_ setAllowsColumnResizing:YES];
        [tableView_ setAllowsColumnReordering:YES];
        [tableView_ setAllowsColumnSelection:NO];
        [tableView_ setAllowsEmptySelection:YES];
        [tableView_ setAllowsMultipleSelection:NO];
        [tableView_ setAllowsTypeSelect:NO];

        tableColumn_ =
            [[NSTableColumn alloc] initWithIdentifier:@"name"];
        [tableColumn_ setEditable:NO];
        [tableView_ addTableColumn:tableColumn_];

        [scrollView_ setDocumentView:tableView_];
        scrollView_.borderType = NSLineBorder;

        selectedGuids_ = [[NSMutableSet alloc] init];

        [tableView_ setDoubleAction:@selector(onDoubleClick:)];

        tableColumn_.title = NSLocalizedStringWithDefaultValue(@"ProfileListView.ProfileNameColumn", nil, [NSBundle mainBundle], @"Profile Name", @"Header for the column showing profile names");

        [tableView_ sizeLastColumnToFit];

        [searchField_ setArrowHandler:tableView_];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(reloadData)
                                                     name:kProfileWasDeletedNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(dataChangeNotification:)
                                                     name:kReloadAddressBookNotification
                                                   object:nil];

        // Tags view -------------------------------------------------------------------------------
        NSRect tagsViewFrame = NSMakeRect(0, 0, kTagsViewWidth, splitViewFrame.size.height);
        tagsViewIsCollapsed_ = tagsViewFrame.size.width > 0;
        tagsView_ = [[[ProfileTagsView alloc] initWithFrame:tagsViewFrame] autorelease];
        tagsView_.delegate = self;
        [splitView_ addSubview:tagsView_];
        [splitView_ addSubview:scrollView_];

        if (font) {
            [self setFont:font];
        }
        [tableView_ setDataSource:self];
        [tableView_ setDelegate:self];
    }
    return self;
}

// NSUndoManager holds targets unretained. This view registers reorder undo
// (setRowOrder:) with target:self on [self undoManager], which resolves to the
// WINDOW's shared undo manager. If this view is torn down while the window
// lives (e.g. the Profiles toolbelt tool is removed), that registration would
// dangle and crash, or (before the view deallocates) undo would mutate a view
// no longer on screen. Scrub our actions as we leave the window. Mirrors the
// same guard on iTermToolActions/iTermToolSnippets.
- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    if (newWindow != self.window) {
        [self.window.undoManager removeAllActionsWithTarget:self];
    }
    [super viewWillMoveToWindow:newWindow];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_savedHeights release];
    [dataSource_ release];
    [selectedGuids_ release];
    // These if statements are pure paranoia because this thing gets used all
    // over the place and is pretty old.
    if (tableView_.delegate == self) {
        tableView_.delegate = nil;
    }
    if (tableView_.dataSource == self) {
        tableView_.dataSource = nil;
    }
    [_font release];
    [super dealloc];
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    DLog(@"ProfileListView: performKeyEquivalent: %@", event);
    BOOL result = [super performKeyEquivalent:event];
    DLog(@"ProfileListView: performKeyEquivalent: returns %@", @(result));
    return result;
}

- (void)forceOverlayScroller {
    scrollView_.scrollerStyle = NSScrollerStyleOverlay;
    tagsView_.scrollView.scrollerStyle = NSScrollerStyleOverlay;
}

- (void)focusSearchField
{
    [[self window] makeFirstResponder:searchField_];
}

- (NSSearchField *)searchField {
    return searchField_;
}

- (void)setSearchFieldPlacedElsewhere:(BOOL)searchFieldPlacedElsewhere {
    _searchFieldPlacedElsewhere = searchFieldPlacedElsewhere;
    [self resizeSubviewsWithOldSize:self.frame.size];
}

- (BOOL)searchFieldHasText
{
    return [[searchField_ stringValue] length] > 0;
}

#pragma mark -  Drag drop

- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row {
    NSPasteboardItem *pbItem = [[[NSPasteboardItem alloc] init] autorelease];
    [pbItem setData:[self dataForRow:row]
            forType:kProfileTableViewDataType];
    return pbItem;
}

- (NSData *)dataForRow:(NSInteger)rowIndex {
    // Copy guid to pboard
    NSMutableSet *guids = [[[NSMutableSet alloc] init] autorelease];
    if (rowIndex != NSNotFound) {
        Profile *profile = [dataSource_ profileAtIndex:rowIndex];
        NSString *guid = [profile objectForKey:KEY_GUID];
        [guids addObject:guid];
    }

    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:guids
                                         requiringSecureCoding:NO
                                                         error:nil];
    return data;
}

- (NSDragOperation)tableView:(NSTableView *)aTableView
                validateDrop:(id<NSDraggingInfo>)info
                 proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)operation {
    if ([info draggingSource] != aTableView) {
        return NSDragOperationNone;
    }

    // Add code here to validate the drop
    switch (operation) {
        case NSTableViewDropOn:
            return NSDragOperationNone;

        case NSTableViewDropAbove:
            return NSDragOperationMove;

        default:
            return NSDragOperationNone;
    }
}

- (BOOL)tableView:(NSTableView *)aTableView
       acceptDrop:(id <NSDraggingInfo>)info
              row:(NSInteger)row
    dropOperation:(NSTableViewDropOperation)operation {
    [[self undoManager] registerUndoWithTarget:self
                                      selector:@selector(setRowOrder:)
                                        object:[self rowOrder]];

    NSMutableSet<NSString *> *guids = [NSMutableSet set];
    [info enumerateDraggingItemsWithOptions:0
                                    forView:aTableView
                                    classes:@[ [NSPasteboardItem class]]
                              searchOptions:@{}
                                 usingBlock:^(NSDraggingItem * _Nonnull draggingItem, NSInteger idx, BOOL * _Nonnull stop) {
        NSPasteboardItem *item = draggingItem.item;
        NSData *rowData = [item dataForType:kProfileTableViewDataType];
        NSError *error = nil;
        NSKeyedUnarchiver *unarchiver = [[[NSKeyedUnarchiver alloc] initForReadingFromData:rowData error:&error] autorelease];
        if (error) {
            return;
        }
        NSSet<NSString *> *itemGUIDs = [unarchiver decodeObjectOfClasses:[NSSet setWithArray:@[ [NSSet class], [NSString class] ]]
                                                                  forKey:NSKeyedArchiveRootObjectKey];
        if (!guids) {
            return;
        }
        [guids unionSet:itemGUIDs];
    }];
    if (!guids.count) {
        return NO;
    }
    NSMutableDictionary* map = [[[NSMutableDictionary alloc] init] autorelease];

    for (NSString* guid in guids) {
        [map setObject:guid forKey:[NSNumber numberWithInt:[dataSource_ indexOfProfileWithGuid:guid]]];
    }
    NSArray* sortedIndexes = [map allKeys];
    sortedIndexes = [sortedIndexes sortedArrayUsingSelector:@selector(compare:)];
    for (NSNumber* mapIndex in sortedIndexes) {
        NSString* guid = [map objectForKey:mapIndex];

        [dataSource_ moveBookmarkWithGuid:guid toIndex:row];
        row = [dataSource_ indexOfProfileWithGuid:guid] + 1;
    }

    // Save the (perhaps partial) order of the current view in the underlying
    // model.
    [dataSource_ pushOrderToUnderlyingModel];

    // Remove the sorting order so that our change is not lost when data is
    // reloaded. This will cause a sync so it must be done after pushing the
    // local ordering to the underlying model.
    if ([[tableView_ sortDescriptors] count] > 0) {
        [tableView_ setSortDescriptors:@[]];
    }

    // The underlying model doesn't post a change notification for each bookmark
    // move because it would be overwhelming so we must do it ourselves. This
    // makes all other table views sync with the new order. First, add commands
    // to rebuild the menus.
    [self syncTableViewsWithSelectedGuids:[guids allObjects]];
    return YES;
}

- (void)syncTableViewsWithSelectedGuids:(NSArray *)guids
{
    [[dataSource_ underlyingModel] rebuildMenus];
    [[dataSource_ underlyingModel] postChangeNotification];

    [self selectGuids:guids];

    [self reloadData];
}

- (void)selectGuids:(NSArray *)guids {
    NSMutableIndexSet* newIndexes = [[[NSMutableIndexSet alloc] init] autorelease];
    for (NSString* guid in guids) {
        int row = [dataSource_ indexOfProfileWithGuid:guid];
        [newIndexes addIndex:row];
    }
    [tableView_ selectRowIndexes:newIndexes byExtendingSelection:NO];
}

// End Drag drop -------------------------------

- (void)_addTag:(id)sender {
    int itemTag = [sender tag];
    NSArray* allTags = [[[dataSource_ underlyingModel] allTags] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    NSString* tag = [allTags objectAtIndex:itemTag];

    NSString *trimmedSearchString = [[searchField_ stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *searchStringPlusTag = [NSString stringWithFormat:@"%@ tag:%@", trimmedSearchString, tag];
    [searchField_ setStringValue:[searchStringPlusTag stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
    [self controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:nil]];
}

- (void)_addTags:(NSArray*)tags toSearchField:(NSSearchField*)searchField
{
    NSMenu *cellMenu = [[[NSMenu alloc] initWithTitle:@"Search Menu"]
                        autorelease];
    NSMenuItem *item;

    item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"ProfileListView.TagsMenuItem", nil, [NSBundle mainBundle], @"Tags", @"Menu item heading for the list of profile tags")
                                       action:nil
                                keyEquivalent:@""] autorelease];
    [item setTarget:self];
    [item setTag:-1];
    [cellMenu insertItem:item atIndex:0];

    NSArray* sortedTags = [tags sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    for (int i = 0; i < [sortedTags count]; ++i) {
        item = [[[NSMenuItem alloc] initWithTitle:[sortedTags objectAtIndex:i]
                                           action:@selector(_addTag:)
                                    keyEquivalent:@""] autorelease];
        [item setTarget:self];
        [item setTag:i];
        [cellMenu insertItem:item atIndex:i+1];
    }

    [cellMenu insertItem:[NSMenuItem separatorItem] atIndex:cellMenu.numberOfItems];
    // Targeted: the field may be outside this view, and so outside its responder chain.
    NSMenuItem *helpItem = [cellMenu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"ProfileListView.SearchSyntaxHelp", nil, [NSBundle mainBundle], @"Search Syntax Help", @"Menu item that opens help about search syntax") action:@selector(openHowToSearchHelp:) keyEquivalent:@""];
    helpItem.target = self;

    id searchCell = [searchField cell];
    [searchCell setSearchMenuTemplate:cellMenu];

}

- (void)openHowToSearchHelp:(id)sender {
    [[NSWorkspace sharedWorkspace] it_openURL:[NSURL URLWithString:@"https://iterm2.com/search_syntax.html"]
                                       target:nil
                                        style:iTermOpenStyleTab
                                       window:self.window];
}

- (void)setUnderlyingDatasource:(ProfileModel*)dataSource {
    [dataSource_ autorelease];
    dataSource_ = [[ProfileModelWrapper alloc] initWithModel:dataSource profileTypes:_profileTypes];
}

- (ProfileModelWrapper*)dataSource
{
    return dataSource_;
}

- (void)lockSelection {
    dataSource_.lockedGuid = [self selectedGuid];
}

- (void)selectLockedSelection {
    NSInteger theIndex = [dataSource_ indexOfProfileWithGuid:dataSource_.lockedGuid];
    if (theIndex < 0) {
        return;
    }
    [tableView_ selectRowIndexes:[NSIndexSet indexSetWithIndex:theIndex] byExtendingSelection:NO];
}

- (void)unlockSelection {
    dataSource_.lockedGuid = nil;
}

#pragma mark BookmarkTableView menu handler

- (NSMenu *)menuForEvent:(NSEvent *)theEvent
{
    if ([self.delegate respondsToSelector:@selector(profileTable:menuForEvent:)]) {
        return [self.delegate profileTable:self menuForEvent:theEvent];
    }
    return nil;
}

#pragma mark Undo

- (NSArray *)orderedGuids
{
    NSMutableArray* result = [[[NSMutableArray alloc] init] autorelease];
    for (int i = 0; i < [tableView_ numberOfRows]; i++) {
        Profile* profile = [dataSource_ profileAtIndex:i];
        if (profile) {
            [result addObject:[profile objectForKey:KEY_GUID]];
        }
    }
    return result;
}

- (NSDictionary *)rowOrderWithSortDescriptors:(NSArray *)descriptors
{
    NSMutableDictionary *rowOrder = [NSMutableDictionary dictionary];
    if (descriptors) {
        [rowOrder setObject:descriptors forKey:@"descriptors"];
    }
    [rowOrder setObject:[self orderedGuids] forKey:@"guids"];
    return rowOrder;
}

- (NSDictionary *)rowOrder
{
    return [self rowOrderWithSortDescriptors:[tableView_ sortDescriptors]];
}

- (void)setRowOrder:(NSDictionary *)rowOrder
{
    [[self undoManager] registerUndoWithTarget:self
                                      selector:@selector(setRowOrder:)
                                        object:[self rowOrder]];
    NSArray *selectedGuids = [[self selectedGuids] allObjects];
    NSArray *descriptors = [rowOrder objectForKey:@"descriptors"];
    if (descriptors) {
        [tableView_ setSortDescriptors:descriptors];
    }
    NSArray *guids = [rowOrder objectForKey:@"guids"];
    for (int i = 0; i < [guids count]; i++) {
        [[dataSource_ underlyingModel] moveGuid:[guids objectAtIndex:i] toRow:i];
    }
    // Saved, as a drop's order is (pushOrderToUnderlyingModel), so undoing a move isn't lost.
    [[dataSource_ underlyingModel] recordSortOrder];
    [[dataSource_ underlyingModel] flush];
    [self syncTableViewsWithSelectedGuids:selectedGuids];
}

#pragma mark NSTableView data source
- (NSInteger)numberOfRowsInTableView:(NSTableView *)aTableView
{
    return [dataSource_ numberOfBookmarks];
}

- (void)tableView:(NSTableView *)aTableView sortDescriptorsDidChange:(NSArray *)oldDescriptors
{
    [[self undoManager] registerUndoWithTarget:self
                                      selector:@selector(setRowOrder:)
                                        object:[self rowOrderWithSortDescriptors:oldDescriptors]];

    [dataSource_ setSortDescriptors:[aTableView sortDescriptors]];
    [dataSource_ sort];
    [dataSource_ pushOrderToUnderlyingModel];
    [[dataSource_ underlyingModel] postChangeNotification];

    // Update the sort indicator image for all columns.
    NSArray* sortDescriptors = [dataSource_ sortDescriptors];
    for (NSTableColumn* col in [aTableView tableColumns]) {
        [aTableView setIndicatorImage:nil inTableColumn:col];
    }
    if ([sortDescriptors count] > 0) {
        NSSortDescriptor* primarySortDesc = [sortDescriptors objectAtIndex:0];
        [aTableView setIndicatorImage:([primarySortDesc ascending] ?
                                       [NSImage imageNamed:@"NSAscendingSortIndicator"] :
                                       [NSImage imageNamed:@"NSDescendingSortIndicator"])
                        inTableColumn:[aTableView tableColumnWithIdentifier:[primarySortDesc key]]];
    }

    [self reloadData];
}

- (CGFloat)tableView:(NSTableView *)tableView heightOfRow:(NSInteger)rowIndex {
    NSView *view = [self tableView:tableView viewForTableColumn:tableView.tableColumns[0] row:rowIndex];
    const CGFloat height = [view fittingSize].height;
    _savedHeights[@(rowIndex)] = @(height);
    return height;
}

- (NSFont *)mainFont {
    return _font ?: [NSFont systemFontOfSize:[NSFont systemFontSize]];
}

- (NSFont *)tagFont {
    CGFloat reduction = 0;
    if (self.mainFont.pointSize <= [NSFont smallSystemFontSize]) {
        reduction = 2;
    } else {
        reduction = 3;
    }
    return [NSFont systemFontOfSize:self.mainFont.pointSize - reduction];
}

- (BOOL)lightTheme {
    return ![self.window.appearance.name isEqual:NSAppearanceNameVibrantDark];
}

- (NSAttributedString *)attributedStringForName:(NSString *)name
                                           tags:(NSArray *)tags
                                       selected:(BOOL)selected
                                      isDefault:(BOOL)isDefault
                                      isBrowser:(BOOL)isBrowser
                                      isDynamic:(BOOL)isDynamic
                                         filter:(NSString *)filter {
    NSColor *highlightedBackgroundColor = [NSColor colorWithCalibratedRed:1 green:1 blue:0 alpha:0.4];

    NSMutableParagraphStyle *paragraphStyle = [[[NSMutableParagraphStyle alloc] init] autorelease];
    paragraphStyle.lineBreakMode = NSLineBreakByTruncatingTail;

    NSDictionary* plainAttributes = @{ NSParagraphStyleAttributeName: paragraphStyle,
                                       NSFontAttributeName: self.mainFont };
    NSDictionary* highlightedNameAttributes = @{ NSParagraphStyleAttributeName: paragraphStyle,
                                                 NSBackgroundColorAttributeName: highlightedBackgroundColor,
                                                 NSFontAttributeName: self.mainFont };
    NSDictionary* smallAttributes = @{ NSParagraphStyleAttributeName: paragraphStyle,
                                       NSFontAttributeName: self.tagFont };
    NSDictionary* highlightedSmallAttributes = @{ NSParagraphStyleAttributeName: paragraphStyle,
                                                  NSBackgroundColorAttributeName: highlightedBackgroundColor,
                                                  NSFontAttributeName: self.tagFont };
    NSMutableAttributedString *theAttributedString =
        [[[ProfileModel attributedStringForName:name
                   highlightingMatchesForFilter:filter
                              defaultAttributes:plainAttributes
                          highlightedAttributes:highlightedNameAttributes] mutableCopy] autorelease];

    if (isDefault && !isBrowser) {
        // Localization unneeded
        NSAttributedString *star = [[[NSAttributedString alloc] initWithString:@"★ "
                                                                    attributes:plainAttributes] autorelease];
        [theAttributedString insertAttributedString:star atIndex:0];
    }
    if (isBrowser) {
        NSAttributedString *browserIcon;
        NSTextAttachment *attachment = [[[NSTextAttachment alloc] init] autorelease];
        NSString *imageName = isDefault ? SFSymbolGetString(SFSymbolSafariFill) : SFSymbolGetString(SFSymbolSafari);
        NSImage *image = [NSImage imageWithSystemSymbolName:imageName accessibilityDescription:nil];
        image.size = NSMakeSize(16, 16);
        attachment.image = image;
        NSAttributedString *safari = [NSAttributedString attributedStringWithAttachment:attachment];
        NSAttributedString *space = [[[NSAttributedString alloc] initWithString:@" "
                                                       attributes:plainAttributes] autorelease];
        browserIcon = [safari attributedStringByAppendingAttributedString:space];
        [theAttributedString insertAttributedString:browserIcon atIndex:0];
    }
    if (isDynamic) {
        NSTextAttachment *attachment = [[[NSTextAttachment alloc] init] autorelease];
        NSString *imageName = SFSymbolGetString(SFSymbolTrayAndArrowDown);
        NSColor *color = [[NSColor labelColor] colorWithAlphaComponent:0.75];
        NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithHierarchicalColor:color];
        NSImage *image = [[NSImage imageWithSystemSymbolName:imageName accessibilityDescription:nil]
                          imageWithSymbolConfiguration:config];
        image.size = NSMakeSize(16, 16);
        attachment.image = image;
        NSAttributedString *dynamicIcon = [NSAttributedString attributedStringWithAttachment:attachment];
        NSMutableAttributedString *dynamicIconWithAttr = [[dynamicIcon mutableCopy] autorelease];
        [dynamicIconWithAttr addAttribute:iTermDynamicProfileSymbolName
                                    value:imageName
                                    range:NSMakeRange(0, dynamicIconWithAttr.length)];
        NSAttributedString *space = [[[NSAttributedString alloc] initWithString:@" "
                                                                     attributes:plainAttributes] autorelease];
        NSMutableAttributedString *spaceWithIcon = [[[NSMutableAttributedString alloc] initWithAttributedString:space] autorelease];
        [spaceWithIcon appendAttributedString:dynamicIconWithAttr];
        [theAttributedString appendAttributedString:spaceWithIcon];
    }
    if (tags.count) {
        NSAttributedString *newline = [[[NSAttributedString alloc] initWithString:@"\n"
                                                                       attributes:plainAttributes] autorelease];
        [theAttributedString appendAttributedString:newline];

        NSArray *attributedTags = [ProfileModel attributedTagsForTags:tags
                                         highlightingMatchesForFilter:filter
                                                    defaultAttributes:smallAttributes
                                                highlightedAttributes:highlightedSmallAttributes];
        NSAttributedString *comma =
            [[[NSAttributedString alloc] initWithString:@", " attributes:smallAttributes] autorelease];
        for (NSAttributedString *attributedTag in attributedTags) {
            [theAttributedString appendAttributedString:attributedTag];
            if (attributedTag != attributedTags.lastObject) {
                [theAttributedString appendAttributedString:comma];
            }
        }
    }

    return theAttributedString;
}

- (NSAttributedString *)attributedStringForCommand:(NSString *)command
                                          selected:(BOOL)selected
                                            filter:(NSString *)filter {
    NSColor *highlightedBackgroundColor = [NSColor colorWithCalibratedRed:1 green:1 blue:0 alpha:0.4];

    NSMutableParagraphStyle *paragraphStyle = [[[NSMutableParagraphStyle alloc] init] autorelease];
    paragraphStyle.lineBreakMode = NSLineBreakByTruncatingTail;

    NSDictionary* plainAttributes = @{ NSParagraphStyleAttributeName: paragraphStyle,
                                       NSFontAttributeName: self.mainFont };
    NSDictionary* highlightedNameAttributes = @{ NSParagraphStyleAttributeName: paragraphStyle,
                                                 NSBackgroundColorAttributeName: highlightedBackgroundColor,
                                                 NSFontAttributeName: self.mainFont };
    return [[[ProfileModel attributedStringForCommand:command
                         highlightingMatchesForFilter:filter
                                    defaultAttributes:plainAttributes
                                highlightedAttributes:highlightedNameAttributes] mutableCopy] autorelease];
}

- (NSAttributedString *)attributedStringForString:(NSString *)string selected:(BOOL)selected {
    NSMutableParagraphStyle *paragraphStyle = [[[NSMutableParagraphStyle alloc] init] autorelease];
    paragraphStyle.lineBreakMode = NSLineBreakByTruncatingTail;

    NSDictionary *attributes = @{ NSFontAttributeName: [NSFont systemFontOfSize:[NSFont systemFontSize]],
                                  NSParagraphStyleAttributeName: paragraphStyle };
    return [[[NSAttributedString alloc] initWithString:string ?: @"" attributes:attributes] autorelease];
}

- (NSSplitView *)tagsSplitView {
    return splitView_;
}

// The profile's name, and its tags in capsules under it (iTermProfileListCellView).
- (NSView *)cellForProfileAtRow:(NSInteger)row {
    Profile *profile = [dataSource_ profileAtIndex:(int)row];
    const BOOL isBrowser = [profile[KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeBrowserValue];
    NSString *guid = profile[KEY_GUID];
    // The list's own model, which may not be the shared one.
    ProfileModel *model = [dataSource_ underlyingModel];
    const BOOL isDefault = (iTermObjectIsEqualToString(guid, [model defaultBookmark][KEY_GUID]) ||
                            iTermObjectIsEqualToString(guid, [model defaultBrowserProfile][KEY_GUID]));
    // A default browser profile has a filled icon instead of the star.
    const BOOL starAtRight = _defaultStarAtTrailingEdge && isDefault && !isBrowser;
    NSString *filter = [searchField_ stringValue];
    NSAttributedString *name = [self attributedStringForName:profile[KEY_NAME] ?: @""
                                                        tags:nil
                                                    selected:[[tableView_ selectedRowIndexes] containsIndex:row]
                                                   isDefault:isDefault && !starAtRight
                                                   isBrowser:isBrowser
                                                   isDynamic:profile.profileIsDynamic
                                                      filter:filter];
    NSArray<NSString *> *tags = [NSArray castFrom:profile[KEY_TAGS]] ?: @[];
    return [[[iTermProfileListCellView alloc] initWithName:name
                                                      tags:tags
                                                    filter:filter ?: @""
                                                   tagFont:self.tagFont
                                                 showsStar:starAtRight] autorelease];
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    static NSString *const identifier = @"ProfileListViewIdentifier";
    if (tableColumn == tableColumn_) {
        return [self cellForProfileAtRow:row];
    }
    BOOL multiline = NO;
    id value = [self stringOrAttributedStringForColumn:tableColumn row:row multiline:&multiline];
    NSTableCellView *result;
    if ([value isKindOfClass:[NSAttributedString class]]) {
        result = [[tableView newTableCellViewWithTextFieldUsingIdentifier:identifier attributedString:value] autorelease];
        result.textField.toolTip = [value string];
    } else {
        result = [[tableView newTableCellViewWithTextFieldUsingIdentifier:identifier font:_font string:value] autorelease];
        result.textField.toolTip = value;
    }
    return result;
}

- (id)stringOrAttributedStringForColumn:(NSTableColumn *)aTableColumn
                                    row:(NSInteger)rowIndex
                              multiline:(BOOL *)multilinePtr {
    Profile* bookmark = [dataSource_ profileAtIndex:rowIndex];

    *multilinePtr = 0;
    if (aTableColumn == tableColumn_) {
        DLog(@"Getting name of profile at row %d. The dictionary's address is %p. Its name is %@",
             (int)rowIndex, bookmark, bookmark[KEY_NAME]);
        Profile *defaultProfile = [[ProfileModel sharedInstance] defaultBookmark];
        Profile *defaultBrowserProfile = [[ProfileModel sharedInstance] defaultBrowserProfile];
        *multilinePtr = [(NSArray *)bookmark[KEY_TAGS] count] > 0;
        // Either default profile can be missing; the helper gives what -isEqualToString:
        // gave for nil.
        return [self attributedStringForName:bookmark[KEY_NAME] ?: @""
                                        tags:bookmark[KEY_TAGS]
                                    selected:[[tableView_ selectedRowIndexes] containsIndex:rowIndex]
                                   isDefault:iTermObjectIsEqualToString(bookmark[KEY_GUID], defaultProfile[KEY_GUID]) || iTermObjectIsEqualToString(bookmark[KEY_GUID], defaultBrowserProfile[KEY_GUID])
                                   isBrowser:[bookmark[KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeBrowserValue]
                                   isDynamic:bookmark.profileIsDynamic
                                      filter:[searchField_ stringValue]];
    } else if (aTableColumn == commandColumn_) {
        NSString *theString = nil;
        NSString *customCommand = bookmark[KEY_CUSTOM_COMMAND];
        if ([customCommand isEqualToString:kProfilePreferenceCommandTypeCustomValue] ||
            [customCommand isEqualToString:kProfilePreferenceCommandTypeCustomShellValue]) {
            theString = [bookmark objectForKey:KEY_COMMAND_LINE];
        } else if ([customCommand isEqualToString:kProfilePreferenceCommandTypeSSHValue]) {
            // Localization unneeded
            theString = [NSString stringWithFormat:@"ssh %@", bookmark[KEY_COMMAND_LINE]];
        } else if ([customCommand isEqualToString:kProfilePreferenceCommandTypeLoginShellValue]) {
            theString = NSLocalizedStringWithDefaultValue(@"ProfileListView.LoginShell", nil, [NSBundle mainBundle], @"Login shell", @"Command type indicating the profile launches a login shell");
        } else if ([customCommand isEqualToString:kProfilePreferenceCommandTypeBrowserValue]) {
            theString = NSLocalizedStringWithDefaultValue(@"ProfileListView.URLCommandType", nil, [NSBundle mainBundle], @"URL", @"Command type indicating the profile opens a URL");
        }
        return [self attributedStringForCommand:theString
                                       selected:[[tableView_ selectedRowIndexes] containsIndex:rowIndex]
                                         filter:searchField_.stringValue];
    } else if (aTableColumn == shortcutColumn_) {
        NSString* key = [bookmark objectForKey:KEY_SHORTCUT];
        if ([key length]) {
            NSString *theString = [NSString stringWithFormat:@"^⌘%@", [bookmark objectForKey:KEY_SHORTCUT]];
            return [self attributedStringForString:theString
                                          selected:[[tableView_ selectedRowIndexes] containsIndex:rowIndex]];
        } else {
            return @"";
        }
    } else {
        return nil;
    }

    return @"";
}

// Delegate methods
- (void)tableView:(NSTableView *)aTableView didClickTableColumn:(NSTableColumn *)aTableColumn {
    NSMutableArray* newSortDescriptors = [NSMutableArray arrayWithArray:[tableView_ sortDescriptors]];
    BOOL done = NO;
    BOOL ascending = YES;
    // Find the existing sort descriptor for the clicked-on column and move it
    // to the front.
    for (int i = 0; i < [newSortDescriptors count]; ++i) {
        NSSortDescriptor* desc = [newSortDescriptors objectAtIndex:i];
        if ([[desc key] isEqualToString:[aTableColumn identifier]]) {
            ascending = ![desc ascending];
            [newSortDescriptors removeObjectAtIndex:i];
            [newSortDescriptors insertObject:[[[NSSortDescriptor alloc] initWithKey:[aTableColumn identifier]
                                                                          ascending:ascending] autorelease]
                                     atIndex:0];
            done = YES;
            break;
        }
    }

    if (!done) {
        // This column was not previously sorted. Add it to the head of the array.
        [newSortDescriptors insertObject:[[[NSSortDescriptor alloc] initWithKey:[aTableColumn identifier]
                                                                      ascending:YES] autorelease]
                                 atIndex:0];
    }
    [tableView_ setSortDescriptors:newSortDescriptors];

    [aTableView reloadData];
}

- (BOOL)selectionShouldChangeInTableView:(NSTableView *)aTableView
{
    if (self.delegate && [self.delegate respondsToSelector:@selector(profileTableSelectionWillChange:)]) {
        [self.delegate profileTableSelectionWillChange:self];
    }
    return YES;
}

- (void)tableViewSelectionIsChanging:(NSNotification *)aNotification
{
    // Mouse is being dragged across rows
    if (self.delegate && [self.delegate respondsToSelector:@selector(profileTableSelectionDidChange:)]) {
        [self.delegate profileTableSelectionDidChange:self];
    }
    [selectedGuids_ release];
    selectedGuids_ = [self selectedGuids];
    [selectedGuids_ retain];
}

- (void)setHasSelection:(BOOL)value
{
    // Placeholder for key-value observation
}

- (BOOL)hasSelection
{
    return [tableView_ numberOfSelectedRows] > 0;
}

- (void)tableViewSelectionDidChange:(NSNotification *)aNotification
{
    if (_restoringSelection) {
        // After reloadData, setting selection back to what it was.
        return;
    }

    // There was a click on a row. The old profile's lock goes first, so the delegate can lock
    // the new one.
    dataSource_.lockedGuid = nil;
    if (self.delegate && [self.delegate respondsToSelector:@selector(profileTableSelectionDidChange:)]) {
        [self.delegate profileTableSelectionDidChange:self];
    }
    [selectedGuids_ release];
    selectedGuids_ = [self selectedGuids];
    [selectedGuids_ retain];
    // tweak key value observation
    [self setHasSelection:[selectedGuids_ count] > 0];
}

- (NSInteger)selectedRow {
    return [tableView_ selectedRow];
}

- (void)reloadData {
    DLog(@"ProfileListView reloadData called");
    [self _addTags:[[dataSource_ underlyingModel] allTags] toSearchField:searchField_];
    [dataSource_ sync];
    DLog(@"calling reloadData on the profile tableview");
    [tableView_ reloadData];
    NSSet *newSelectedGuids = [NSSet setWithArray:[selectedGuids_.allObjects filteredArrayUsingBlock:^BOOL(id guid) {
        return ([dataSource_ indexOfProfileWithGuid:guid] != -1);
    }]];
    if (self.delegate && [selectedGuids_ isEqualToSet:newSelectedGuids]) {
        // No change to selection. Don't tell the delegate.
        _restoringSelection++;
        [self selectGuids:newSelectedGuids.allObjects];
        _restoringSelection--;
    } else {
        if (self.delegate && ![selectedGuids_ isEqualToSet:newSelectedGuids]) {
            // Selection is changing.
            [selectedGuids_ release];
            selectedGuids_ = newSelectedGuids;
            [selectedGuids_ retain];
            if ([self.delegate respondsToSelector:@selector(profileTableSelectionDidChange:)]) {
                [self.delegate profileTableSelectionDidChange:self];
            }
        }

        // Selection changed or there is no delegate.
        [self selectGuids:newSelectedGuids.allObjects];
     }
}

- (void)selectRowIndex:(int)theRow {
    if (theRow >= (int)tableView_.numberOfRows) {
        return;
    }
    NSIndexSet* indexes = [NSIndexSet indexSetWithIndex:theRow];
    // Make sure the rowview exists so its background style can be known when
    // the NSTableCellView is created.
    [tableView_ rowViewAtRow:theRow makeIfNecessary:YES];
    [tableView_ selectRowIndexes:indexes byExtendingSelection:NO];
    [tableView_ scrollRowToVisible:theRow];
}

- (void)selectRowByGuid:(NSString*)guid
{
    int theRow = [dataSource_ indexOfProfileWithGuid:guid];
    if (theRow == -1) {
        [self deselectAll];
        return;
    }
    [self selectRowIndex:theRow];
}

- (NSInteger)numberOfRows {
    return [dataSource_ numberOfBookmarks];
}

- (void)clearSearchField {
    [searchField_ setStringValue:@""];
    [self updateResultsForSearch];
}

- (void)allowEmptySelection
{
    [tableView_ setAllowsEmptySelection:YES];
}

- (void)allowMultipleSelections
{
    [tableView_ setAllowsMultipleSelection:YES];
}

- (void)deselectAll
{
    [tableView_ deselectAll:self];
}

- (NSString*)selectedGuid
{
    int row = [self selectedRow];
    if (row < 0) {
        return nil;
    }
    Profile* bookmark = [dataSource_ profileAtIndex:row];
    if (!bookmark) {
        return nil;
    }
    return [bookmark objectForKey:KEY_GUID];
}

- (NSArray *)orderedSelectedGuids
{
    NSMutableArray* result = [[[NSMutableArray alloc] init] autorelease];
    NSIndexSet* indexes = [tableView_ selectedRowIndexes];
    NSUInteger theIndex = [indexes firstIndex];
    while (theIndex != NSNotFound) {
        Profile* bookmark = [dataSource_ profileAtIndex:theIndex];
        if (bookmark) {
            [result addObject:[bookmark objectForKey:KEY_GUID]];
        }

        theIndex = [indexes indexGreaterThanIndex:theIndex];
    }
    return result;
}

- (NSSet*)selectedGuids
{
    return [NSSet setWithArray:[self orderedSelectedGuids]];
}

- (void)controlTextDidChange:(NSNotification *)aNotification {
    dataSource_.lockedGuid = nil;
    [self updateResultsForSearch];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
    if (commandSelector == @selector(cancelOperation:)) {
        if (searchField_.stringValue.length == 0) {
            return NO;
        }
        searchField_.stringValue = @"";
        dataSource_.lockedGuid = nil;
        [self updateResultsForSearch];
        return YES;
    }
    if (commandSelector == @selector(insertNewline:) &&
        (self.numberOfRows == 1 || tableView_.selectedRow != -1) &&
        [self.delegate respondsToSelector:@selector(profileTableRowSelected:)]) {
        if (tableView_.selectedRow == -1) {
            [tableView_ selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        }
        [self.delegate profileTableRowSelected:self];
        return YES;
    }
    return NO;
}


- (NSArray *)control:(NSControl *)control
            textView:(NSTextView *)textView
         completions:(NSArray *)words
 forPartialWordRange:(NSRange)charRange
 indexOfSelectedItem:(NSInteger *)index {
    return @[];
}

- (void)updateResultsForSearch
{
    // search field changed
    [dataSource_ setFilter:[searchField_ stringValue]];
    [self reloadData];
    if ([self selectedRow] < 0 && [self numberOfRows] > 0) {
        [self selectRowIndex:0];
        [tableView_ scrollRowToVisible:0];
    }
    if ([self.delegate respondsToSelector:@selector(profileTableFilterDidChange:)]) {
        [self.delegate profileTableFilterDidChange:self];
    }
}

- (void)setProfileTypes:(ProfileType)profileTypes {
    _profileTypes = profileTypes;
    dataSource_.profileTypes = profileTypes;
    [self reloadData];
}

- (void)multiColumns
{
    shortcutColumn_ = [[NSTableColumn alloc] initWithIdentifier:@"shortcut"];
    [shortcutColumn_ setEditable:NO];
    [shortcutColumn_ setWidth:50];
    [tableView_ addTableColumn:shortcutColumn_];

    commandColumn_ = [[NSTableColumn alloc] initWithIdentifier:@"command"];
    [commandColumn_ setEditable:NO];
    [tableView_ addTableColumn:commandColumn_];

    [tableColumn_ setWidth:250];

    shortcutColumn_.title = NSLocalizedStringWithDefaultValue(@"ProfileListView.ShortcutColumn", nil, [NSBundle mainBundle], @"Shortcut", @"Header for the column showing a profile's keyboard shortcut");
    commandColumn_.title = NSLocalizedStringWithDefaultValue(@"ProfileListView.CommandColumn", nil, [NSBundle mainBundle], @"Command", @"Header for the column showing a profile's command");
    [tableView_ sizeLastColumnToFit];
}

- (void)dataChangeNotification:(id)sender {
    DLog(@"Scheduling a delayed perform of reloadData");
    // Use a delayed perform so the underlying model has a chance to parse its journal.
    [self performSelector:@selector(reloadData)
               withObject:nil
               afterDelay:0];
}

- (void)onDoubleClick:(id)sender
{
    if (self.delegate && [self.delegate respondsToSelector:@selector(profileTableRowSelected:)]) {
        [self.delegate profileTableRowSelected:self];
    }
}

- (void)eraseQuery {
    [searchField_ setStringValue:@""];
    [self controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification
                                                             object:nil]];
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldBoundsSize {
    NSRect frame = [self frame];

    if (_searchFieldPlacedElsewhere) {
        // The search field is laid out by whoever moved it; the list fills this view.
        splitView_.frame = NSMakeRect(0, 0, frame.size.width, frame.size.height);
    } else {
        NSRect searchFieldFrame;
        searchFieldFrame.origin.x = 0;
        searchFieldFrame.origin.y = frame.size.height - kSearchWidgetHeight;
        searchFieldFrame.size.height = kSearchWidgetHeight;
        searchFieldFrame.size.width = frame.size.width;
        [searchField_ setFrame:searchFieldFrame];

        NSRect splitViewFrame = NSMakeRect(0,
                                           0,
                                           frame.size.width,
                                           frame.size.height - kSearchWidgetHeight - margin_);
        splitView_.frame = splitViewFrame;
    }

    if (tableView_.delegate && frame.size.width != oldBoundsSize.width) {
        NSMutableIndexSet *rowsWithHeightChange = [NSMutableIndexSet indexSet];
        for (NSInteger i = 0; i < self.numberOfRows; i++) {
            CGFloat savedHeight = [_savedHeights[@(i)] doubleValue];
            CGFloat height = [self tableView:tableView_ heightOfRow:i];
            if (round(height) != round(savedHeight)) {
                [rowsWithHeightChange addIndex:i];
            }
        }
        if (rowsWithHeightChange.count > 0) {
            [tableView_ noteHeightOfRowsWithIndexesChanged:rowsWithHeightChange];
        }
    }
}

- (void)turnOnDebug
{
    NSLog(@"Debugging object at %p. Current count is %d", (void*)self, (int)[self retainCount]);
    debug=YES;
}

- (NSTableView*)tableView
{
    return tableView_;
}

- (void)setFont:(NSFont *)theFont
{
    _haveHeights = NO;
    [_font autorelease];
    _font = [theFont retain];

    if ([theFont pointSize] < 13) {
        [[searchField_ cell] setFont:theFont];
        [[searchField_ cell] setControlSize:NSControlSizeSmall];
        [searchField_ sizeToFit];

        margin_ = 5;
        [self resizeSubviewsWithOldSize:self.frame.size];
    }
    [tagsView_ setFont:theFont];
    [tableView_ reloadData];
}

- (void)disableArrowHandler
{
    [searchField_ setArrowHandler:nil];
}

- (void)toggleTags {
    [self setTagsOpen:!self.tagsVisible animated:YES];
}

- (void)setTagsOpen:(BOOL)open animated:(BOOL)animated {
    if (open == self.tagsVisible) {
        return;
    }

    if (open) {
        const CGFloat newTagsWidth = [self extentForOpeningTags];
        _openedTagsExtent = newTagsWidth;
        // A hidden subview may keep its old size, so start from nothing.
        _openingTags = YES;
        [splitView_ setPosition:0 ofDividerAtIndex:0];
        [self setTagsHidden:NO];
        if (animated) {
            [[[[iTermSplitViewAnimation alloc] initWithSplitView:splitView_
                                                  dividerAtIndex:0
                                                            from:0
                                                              to:newTagsWidth
                                                        duration:0.125
                                                      completion:^{
                _openingTags = NO;
            }] autorelease] startAnimation];
        } else {
            [splitView_ setPosition:newTagsWidth ofDividerAtIndex:0];
            _openingTags = NO;
        }
    } else {
        const CGFloat oldDividerPosition = [self tagsExtent];
        // Remember a size the user chose, not one squeezed to fit a short window.
        if (oldDividerPosition >= 4 && fabs(oldDividerPosition - _openedTagsExtent) > 1) {
            _lastTagsExtent = oldDividerPosition;
        }
        if (animated) {
            [[[[iTermSplitViewAnimation alloc] initWithSplitView:splitView_
                                                  dividerAtIndex:0
                                                            from:oldDividerPosition
                                                              to:0
                                                        duration:0.125
                                                      completion:^{
                [self setTagsHidden:YES];
            }] autorelease] startAnimation];
        } else {
            [splitView_ setPosition:0 ofDividerAtIndex:0];
            [self setTagsHidden:YES];
        }
    }
}

// The size the tags open at: what they were left at, or the default the first time, leaving the
// list room to show some profiles.
- (CGFloat)extentForOpeningTags {
    const CGFloat preferred = _lastTagsExtent > 0 ? _lastTagsExtent : (_tagsAbove ? kDefaultTagsHeight : kDefaultTagsWidth);
    const CGFloat available = (_tagsAbove ? NSHeight(splitView_.frame) : NSWidth(splitView_.frame)) - splitView_.dividerThickness;
    const CGFloat minimumListExtent = 60;
    return MAX(0, MIN(preferred, MAX(available - minimumListExtent, available / 2)));
}

- (NSTableView *)tagsTableView {
    return [NSTableView castFrom:tagsView_.scrollView.documentView];
}

// Shows or hides the tags, and says so if that changes whether they're visible.
- (void)setTagsHidden:(BOOL)hidden {
    tagsView_.hidden = hidden;
    if (hidden) {
        // Without its divider (see splitView:shouldHideDividerAtIndex:).
        [splitView_ adjustSubviews];
        splitView_.needsDisplay = YES;
    }
    if (tagsViewIsCollapsed_ != hidden) {
        tagsViewIsCollapsed_ = hidden;
        if ([self.delegate respondsToSelector:@selector(profileTableTagsVisibilityDidChange:)]) {
            [self.delegate profileTableTagsVisibilityDidChange:self];
        }
        [self.window invalidateRestorableState];
    }
}

- (BOOL)tagsVisible {
    return !tagsView_.isHidden;
}

// The tags' width, or their height when they're above the list.
- (CGFloat)tagsExtent {
    return _tagsAbove ? NSHeight(tagsView_.frame) : NSWidth(tagsView_.frame);
}

- (void)setTagsAbove:(BOOL)tagsAbove {
    if (tagsAbove == _tagsAbove) {
        return;
    }
    // A collapsed tags view is collapsed in its width; it would get the whole height.
    const BOOL collapsed = tagsView_.isHidden || [self tagsExtent] < 4;
    _tagsAbove = tagsAbove;
    // A remembered width isn't a height.
    _lastTagsExtent = 0;
    splitView_.vertical = !tagsAbove;
    if (collapsed) {
        NSRect frame = tagsView_.frame;
        if (tagsAbove) {
            frame.size.height = 0;
            frame.size.width = NSWidth(splitView_.frame);
        } else {
            frame.size.width = 0;
            frame.size.height = NSHeight(splitView_.frame);
        }
        tagsView_.frame = frame;
        tagsView_.hidden = YES;
        tagsViewIsCollapsed_ = YES;
    }
    [splitView_ adjustSubviews];
}

- (CGFloat)tagsFraction {
    if (_tagsAbove) {
        return NSHeight(tagsView_.frame) / NSHeight(splitView_.frame);
    }
    return tagsView_.frame.size.width / splitView_.frame.size.width;
}

- (void)setTagsFraction:(CGFloat)tagsFraction {
    if (_tagsAbove) {
        [splitView_ setPosition:tagsFraction * NSHeight(splitView_.frame) ofDividerAtIndex:0];
        return;
    }
    NSRect rect = tagsView_.frame;
    rect.size.width = tagsFraction * splitView_.frame.size.width;
    tagsView_.frame = rect;

    rect = scrollView_.frame;
    rect.origin.x = NSMaxX(tagsView_.frame) + splitView_.dividerThickness;
    rect.size.width = NSWidth(splitView_.frame) - NSMinX(rect);
    scrollView_.frame = rect;
    
    [splitView_ adjustSubviews];
}

- (NSDictionary *)restorableState {
    return @{ iTermProfileListViewRestorableStateTagsVisible: @(self.tagsVisible),
              iTermProfileListViewRestorableStateTagsFraction: @(self.tagsFraction) };
}

- (void)restoreFromState:(NSDictionary *)state {
    if (!state) {
        return;
    }
    const CGFloat fraction = [NSNumber castFrom:state[iTermProfileListViewRestorableStateTagsFraction]].doubleValue;
    if ([state[iTermProfileListViewRestorableStateTagsVisible] boolValue] && fraction > 0 & fraction <= 1) {
        [self setTagsOpen:YES animated:NO];
        self.tagsFraction = fraction;
    }
}

#pragma mark - ProfileTagsViewDelegate

- (void)profileTagsViewSelectionDidChange:(ProfileTagsView *)profileTagsView {
    searchField_.stringValue =
        [[profileTagsView.selectedTags mapWithBlock:^id(NSString *tag) {
            return [@"tag:" stringByAppendingString:tag];
        }] componentsJoinedByString:@" "];
    [self updateResultsForSearch];
}

#pragma mark - NSSplitViewDelegate

// With the tags hidden, no divider: it would leave a gap (with a grip) beside the list.
- (BOOL)splitView:(NSSplitView *)splitView shouldHideDividerAtIndex:(NSInteger)dividerIndex {
    return tagsView_.isHidden;
}

- (void)splitViewDidResizeSubviews:(NSNotification *)notification {
    // Dragging the divider (nearly) closed hides the tags. Not while they're opening, which
    // starts from nothing.
    if (!_openingTags && !tagsView_.isHidden && [self tagsExtent] < 4) {
        [self setTagsHidden:YES];
    } else if (tagsView_.isHidden != tagsViewIsCollapsed_) {
        // Something else showed or hid them (the split view can uncollapse a hidden subview).
        [self setTagsHidden:tagsView_.isHidden];
    } else if (!tagsView_.isHidden) {
        // Their size changed (dragging the divider, say), and the window saves it (tagsFraction).
        [self.window invalidateRestorableState];
    }
}

@end
