//
//  iTermGlobalSearchWindowController.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/22/20.
//

#import "iTermGlobalSearchWindowController.h"

#import "FindContext.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermController.h"
#import "NSAppearance+iTerm.h"
#import "iTermFocusReportingTextField.h"
#import "iTermGlobalSearchEngine.h"
#import "iTermSearchFieldCell.h"
#import "iTermUserDefaults.h"
#import "NSArray+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSTextField+iTerm.h"
#import "PTYSession.h"
#import "PTYTab.h"
#import "PseudoTerminal.h"
#import "SearchResult.h"
#import "VT100Screen.h"


@interface iTermGlobalSearchWindowController ()<
    iTermFocusReportingSearchFieldDelegate,
    NSOutlineViewDelegate,
    NSOutlineViewDataSource,
    NSWindowDelegate>
@end

@implementation iTermGlobalSearchWindowController {
    iTermGlobalSearchEngine *_engine;
    NSMutableDictionary<NSString *, NSMutableArray<id<iTermGlobalSearchResultProtocol>> *> *_results;
    // Session GUID to the row that says its matches were cut off. Not part of _results, which
    // holds only results.
    NSMutableDictionary<NSString *, iTermGlobalSearchTruncationNotice *> *_truncationNotices;
    IBOutlet iTermFocusReportingSearchField *_searchField;
    IBOutlet NSPopUpButton *_findType;
    IBOutlet NSOutlineView *_outlineView;
    IBOutlet NSPanel *_panel;
    BOOL _ignoreClick;

    // Fades out the progress indicator.
    NSTimer *_animationTimer;
    NSMutableDictionary<NSString *, NSNumber *> *_state;
}

- (instancetype)init {
    self = [super initWithWindowNibName:@"iTermGlobalSearch"];
    if (self) {
        _state = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)windowDidLoad {
    self.window.delegate = self;
    self.window.level = NSFloatingWindowLevel;
    [_outlineView expandItem:nil expandChildren:YES];
    _panel.becomesKeyOnlyIfNeeded = YES;
    [_findType selectItemWithTag:[iTermUserDefaults globalSearchMode]];
    _outlineView.target = self;
    _outlineView.action = @selector(didClick:);

    // Make never-before-made-visible webviews load their URLs or interaction state so they will be searchable. This is a race
    // because they won't be searchable until the document starts and they won't be usefully searchable until "enough" of the
    // document loads (which could take infinite time, oh well)
    [[[iTermController sharedInstance] terminals] enumerateObjectsUsingBlock:^(PseudoTerminal *term, NSUInteger idx, BOOL *stop) {
        for (PTYSession *session in [PTYSession sessionsToSearchGloballyInTabs:term.allSessions]) {
            if (session.isBrowserSession) {
                [session.view.browserViewController performDeferredInitializationInWindow:term.window];
            }
        }
    }];
}

- (void)windowWillClose:(NSNotification *)notification {
    [self restoreAlternateScreensWithAnnouncement:YES];
}

- (void)dealloc {
    [self restoreAlternateScreensWithAnnouncement:YES];
}

- (NSArray<PTYSession *> *)sessions {
    NSArray<PTYSession *> *tabSessions = [[[iTermController sharedInstance] terminals] flatMapWithBlock:^NSArray *(PseudoTerminal *terminal) {
        return [terminal.tabs flatMapWithBlock:^NSArray *(PTYTab *tab) {
            return tab.sessions;
        }];
    }];
    return [PTYSession sessionsToSearchGloballyInTabs:tabSessions];
}

- (void)setFraction:(double)progress {
    iTermSearchFieldCell *cell = [iTermSearchFieldCell castFrom:_searchField.cell];
    if (round(progress * 100) != round(cell.fraction * 100)) {
        [_searchField setNeedsDisplay:YES];
    }

    [cell setFraction:progress];
    if (cell.needsAnimation && !_animationTimer) {
        _animationTimer = [NSTimer scheduledTimerWithTimeInterval:1/60.0
                                                           target:self
                                                         selector:@selector(redrawSearchField:)
                                                         userInfo:nil
                                                          repeats:YES];
        _animationTimer.tolerance = 1.0 / 600.0;
    }
}

- (void)redrawSearchField:(NSTimer *)timer {
    iTermSearchFieldCell *cell = [iTermSearchFieldCell castFrom:_searchField.cell];
    [cell willAnimate];
    if (!cell.needsAnimation) {
        [_animationTimer invalidate];
        _animationTimer = nil;
    }
    [_searchField setNeedsDisplay:YES];
}

- (void)addResults:(NSArray<id<iTermGlobalSearchResultProtocol>> *)results
        forSession:(PTYSession *)session
          progress:(double)progress {
    if (!session) {
        // Finished searching.
        [self setFraction:1];
        return;
    }
    [self setFraction:progress];
    if (!results.count) {
        [self addTruncationNoticeIfNeededForSession:session];
        return;
    }
    if (!_results) {
        _results = [NSMutableDictionary dictionary];
    }
    NSMutableArray<id<iTermGlobalSearchResultProtocol>> *sessionResults = _results[session.guid];
    [_outlineView beginUpdates];
    BOOL isNew = (sessionResults == nil);
    if (!sessionResults) {
        sessionResults = [NSMutableArray array];
        _results[(NSString * _Nonnull)session.guid] = sessionResults;
    }
    NSIndexSet *indexes = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(sessionResults.count, results.count)];
    [sessionResults addObjectsFromArray:results];
    BOOL expand = NO;
    if (isNew) {
        const NSUInteger i = [self.sortedNonEmptyResultSessionGUIDs indexOfObject:session.guid];
        if (i != NSNotFound) {
            [_outlineView insertItemsAtIndexes:[NSIndexSet indexSetWithIndex:i]
                                      inParent:nil
                                 withAnimation:NO];
            expand = YES;
        }
    }
    [_outlineView insertItemsAtIndexes:indexes
                              inParent:session.guid
                         withAnimation:NO];
    if (expand) {
        [_outlineView expandItem:session.guid expandChildren:YES];
    }
    [_outlineView endUpdates];
    [self addTruncationNoticeIfNeededForSession:session];
    [_searchField setNeedsDisplay:YES];
}

- (void)addTruncationNoticeIfNeededForSession:(PTYSession *)session {
    NSString *guid = session.guid;
    if (_truncationNotices[guid] || ![_engine resultsWereTruncatedForSession:session]) {
        return;
    }
    const NSUInteger count = _results[guid].count;
    if (count == 0) {
        // The session has no row to put the notice under.
        return;
    }
    if (!_truncationNotices) {
        _truncationNotices = [NSMutableDictionary dictionary];
    }
    _truncationNotices[guid] =
        [[iTermGlobalSearchTruncationNotice alloc] initWithLimit:_engine.limitPerSession];
    [_outlineView insertItemsAtIndexes:[NSIndexSet indexSetWithIndex:count]
                              inParent:guid
                         withAnimation:NO];
}

static double Square(double n) {
    return n * n;
}

static double EuclideanDistance(NSPoint p1, NSPoint p2) {
    return sqrt(Square(p1.x - p2.x) + Square(p1.y - p2.y));
}

- (void)revealSelection {
    [_searchField setNeedsDisplay:YES];
    id item = [_outlineView itemAtRow:_outlineView.selectedRow];
    NSString *guid = [NSString castFrom:item];
    if (guid) {
        PTYSession *session = [[iTermController sharedInstance] anySessionWithGUID:guid];
        [self restoreAlternateScreensWithAnnouncement:YES];
        [session revealForGlobalSearch];
        return;
    }
    id<iTermGlobalSearchResultProtocol> result;
    if (![item conformsToProtocol:@protocol(iTermGlobalSearchResultProtocol)]) {
        [self restoreAlternateScreensWithAnnouncement:YES];
        return;
    }
    result = (id<iTermGlobalSearchResultProtocol>)item;

    // If this is a fold group, just toggle expand — don't reveal/unfold.
    if ([item isKindOfClass:[iTermGlobalSearchFoldGroup class]]) {
        if ([_outlineView isItemExpanded:item]) {
            [_outlineView collapseItem:item];
        } else {
            [_outlineView expandItem:item];
        }
        return;
    }

    [result.session revealForGlobalSearch];
    __weak __typeof(self) weakSelf = self;
    [result revealWithState:_state completion:^(NSRect hull) {
        if (hull.size.width > 0 && hull.size.height > 0) {
            [weakSelf movePanelAwayFromRect:hull];
        }
    }];
}

- (void)movePanelAwayFromRect:(NSRect)hull {
    const NSRect windowRect = _panel.frame;
    if (!NSIntersectsRect(windowRect, hull)) {
        return;
    }

    // Move it above, below, left, or right. Pick the option where the least amount of the
    // window falls off the screen.
    NSRect candidates[] = {
        NSMakeRect(NSMinX(hull) - NSWidth(windowRect),  // left
                   NSMinY(windowRect),
                   NSWidth(windowRect),
                   NSHeight(windowRect)),
        NSMakeRect(NSMaxX(hull),  // right
                   NSMinY(windowRect),
                   NSWidth(windowRect),
                   NSHeight(windowRect)),
        NSMakeRect(NSMinX(windowRect),  // down
                   NSMaxY(hull),
                   NSWidth(windowRect),
                   NSHeight(windowRect)),
        NSMakeRect(NSMinX(windowRect),  // up
                   NSMinY(hull) - NSHeight(windowRect),
                   NSWidth(windowRect),
                   NSHeight(windowRect)),
    };
    const NSRect screenFrame = _panel.screen.visibleFrame;
    const CGFloat totalArea = NSWidth(_panel.frame) * NSHeight(_panel.frame);
    CGFloat bestAreaOffScreen = INFINITY;
    CGFloat bestDistance = INFINITY;
    int bestIndex = -1;
    for (int i = 0; i < sizeof(candidates) / sizeof(*candidates); i++) {
        const NSRect onScreenRect = NSIntersectionRect(candidates[i], screenFrame);
        const CGFloat areaOffScreen = totalArea - (onScreenRect.size.width * onScreenRect.size.height);
        const CGFloat distance = EuclideanDistance(_panel.frame.origin, candidates[i].origin);
        if (bestAreaOffScreen > areaOffScreen) {
            bestAreaOffScreen = areaOffScreen;
            bestDistance = distance;
            bestIndex = i;
        } else if (bestAreaOffScreen == areaOffScreen && bestDistance > distance) {
            bestDistance = distance;
            bestIndex = i;
        }
    }
    if (bestIndex != -1) {
        [_panel setFrame:candidates[bestIndex] display:YES animate:YES];
    }
}

- (void)activate {
    // The controller is created once and reused, so the appearance is updated
    // each time it is shown to follow the current theme and session.
    PTYSession *session = [[iTermController sharedInstance] currentTerminal].currentSession;
    self.window.appearance = [NSAppearance it_appearanceForSessionBackgroundColor:session.effectiveUnprocessedBackgroundColor];
    DLog(@"Global search appearance set to %@", self.window.appearance.name);
    [self.window makeKeyAndOrderFront:nil];
    [_searchField.window makeFirstResponder:_searchField];
}

- (IBAction)closeCurrentSession:(id)sender {
    [self close];
}

- (void)closeWindow:(id)sender {
    [self close];
}

- (BOOL)autoHidesHotKeyWindow {
    return NO;
}

#pragma mark - NSWindowDelegate

- (void)windowDidBecomeKey:(NSNotification *)notification {
    [self.window makeFirstResponder:_searchField];
}

#pragma mark - Actions

- (IBAction)modeDidChange:(id)sender {
    [self search:nil];
    [iTermUserDefaults setGlobalSearchMode:_findType.selectedTag];
}

- (iTermFindMode)mode {
    return _findType.selectedTag;
}

- (IBAction)search:(id)sender {
    [_engine stop];
    _results = [NSMutableDictionary dictionary];
    _truncationNotices = [NSMutableDictionary dictionary];
    [self setFraction:0];
    [_outlineView reloadData];
    if (_searchField.stringValue.length == 0) {
        return;
    }
    __weak __typeof(self) weakSelf = self;
    _engine = [[iTermGlobalSearchEngine alloc] initWithQuery:_searchField.stringValue
                                                    sessions:self.sessions
                                                        mode:self.mode
                                                     handler:^(PTYSession *session,
                                                               NSArray<id<iTermGlobalSearchResultProtocol>> *results,
                                                               double progress) {
        [weakSelf addResults:results forSession:session progress:progress];
    }];
}

- (void)didClick:(id)sender {
    if (_ignoreClick) {
        return;
    }
    // The notice can't be selected, so a click on it would otherwise reveal the selected result.
    if ([[_outlineView itemAtRow:_outlineView.clickedRow] isKindOfClass:[iTermGlobalSearchTruncationNotice class]]) {
        return;
    }
    [self revealSelection];
}

#pragma mark - iTermFocusReportingSearchFieldDelegate

- (void)focusReportingSearchFieldWillBecomeFirstResponder:(iTermFocusReportingSearchField *)sender {
}

- (NSInteger)focusReportingSearchFieldNumberOfResults:(iTermFocusReportingSearchField *)sender {
    __block NSInteger count = 0;
    [_results enumerateKeysAndObjectsUsingBlock:^(NSString * _Nonnull key, NSMutableArray<id<iTermGlobalSearchResultProtocol>> * _Nonnull obj, BOOL * _Nonnull stop) {
        count += obj.count;
    }];
    return count;
}

- (NSInteger)focusReportingSearchFieldCurrentIndex:(iTermFocusReportingSearchField *)sender {
    const NSInteger row = [_outlineView selectedRow];
    if (row == NSNotFound) {
        return 0;
    }
    id item = [_outlineView itemAtRow:row];
    id<iTermGlobalSearchResultProtocol>result = [iTermGlobalSearchResult castFrom:item];
    if (!result) {
        return 0;
    }
    NSInteger i = 0;
    for (NSString *guid in [self sortedNonEmptyResultSessionGUIDs]) {
        if (![guid isEqualToString:result.session.guid]) {
            i += _results[guid].count;
        } else {
            const NSInteger subindex = [_results[guid] indexOfObject:result];
            if (subindex == NSNotFound) {
                return 0;
            }
            i += subindex;
            return i + 1;
        }
    }
    return 0;
}

#pragma mark - NSOutlineViewDelegate

// A reused cell holding a line of text centered vertically.
- (NSTableCellView *)textCellInOutlineView:(NSOutlineView *)outlineView
                                identifier:(NSString *)identifier
                                      font:(NSFont *)font
                                     color:(nullable NSColor *)color {
    NSTableCellView *view = [outlineView makeViewWithIdentifier:identifier owner:self];
    if (view) {
        return view;
    }
    view = [[NSTableCellView alloc] init];

    NSTextField *textField = [NSTextField it_textFieldForTableViewWithIdentifier:identifier];
    textField.translatesAutoresizingMaskIntoConstraints = NO;
    textField.font = font;
    if (color) {
        textField.textColor = color;
    }
    view.textField = textField;
    [view addSubview:textField];
    [view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-0-[textField]-0-|"
                                                                 options:0
                                                                 metrics:nil
                                                                   views:@{ @"textField": textField }]];
    [view addConstraint:[NSLayoutConstraint constraintWithItem:textField
                                                     attribute:NSLayoutAttributeCenterY
                                                     relatedBy:NSLayoutRelationEqual
                                                        toItem:view
                                                     attribute:NSLayoutAttributeCenterY
                                                    multiplier:1
                                                      constant:0]];
    textField.frame = view.bounds;
    textField.autoresizingMask = (NSViewWidthSizable | NSViewHeightSizable);
    return view;
}

- (nullable NSView *)outlineView:(NSOutlineView *)outlineView
              viewForTableColumn:(nullable NSTableColumn *)tableColumn
                            item:(id)item {
    NSString *guid = [NSString castFrom:item];
    if (guid) {
        // Session
        NSTableCellView *view = [self textCellInOutlineView:outlineView
                                                 identifier:@"GlobalSearchSessionIdentifier"
                                                       font:[NSFont systemFontOfSize:[NSFont systemFontSize]]
                                                      color:nil];
        view.textField.stringValue = [[[[iTermController sharedInstance] anySessionWithGUID:guid] name] removingHTMLFromTabTitleIfNeeded] ?: @"Session";
        return view;
    }

    iTermGlobalSearchTruncationNotice *notice = [iTermGlobalSearchTruncationNotice castFrom:item];
    if (notice) {
        NSTableCellView *view = [self textCellInOutlineView:outlineView
                                                 identifier:@"GlobalSearchTruncationNoticeIdentifier"
                                                       font:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]
                                                      color:[NSColor secondaryLabelColor]];
        view.textField.stringValue = notice.text;
        return view;
    }

    iTermGlobalSearchFoldGroup *foldGroup = [iTermGlobalSearchFoldGroup castFrom:item];
    if (foldGroup) {
        NSString *identifier = @"GlobalSearchFoldGroupIdentifier";
        NSTableCellView *view = [outlineView makeViewWithIdentifier:identifier owner:self];
        if (!view) {
            view = [[NSTableCellView alloc] init];

            NSImageView *imageView = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"rectangle.compress.vertical"
                                                                                      accessibilityDescription:@"Folded region"]];
            imageView.translatesAutoresizingMaskIntoConstraints = NO;
            imageView.contentTintColor = [NSColor secondaryLabelColor];
            [imageView setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
            view.imageView = imageView;
            [view addSubview:imageView];

            NSTextField *textField = [NSTextField it_textFieldForTableViewWithIdentifier:identifier];
            textField.translatesAutoresizingMaskIntoConstraints = NO;
            textField.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
            view.textField = textField;
            [view addSubview:textField];

            NSDictionary *views = @{ @"icon": imageView, @"textField": textField };
            [view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-0-[icon]-4-[textField]-0-|"
                                                                         options:0
                                                                         metrics:nil
                                                                           views:views]];
            [view addConstraint:[NSLayoutConstraint constraintWithItem:imageView
                                                             attribute:NSLayoutAttributeCenterY
                                                             relatedBy:NSLayoutRelationEqual
                                                                toItem:view
                                                             attribute:NSLayoutAttributeCenterY
                                                            multiplier:1
                                                              constant:0]];
            [view addConstraint:[NSLayoutConstraint constraintWithItem:textField
                                                             attribute:NSLayoutAttributeCenterY
                                                             relatedBy:NSLayoutRelationEqual
                                                                toItem:view
                                                             attribute:NSLayoutAttributeCenterY
                                                            multiplier:1
                                                              constant:0]];
        }
        view.textField.attributedStringValue = foldGroup.snippet;
        return view;
    }

    ITAssertWithMessage([item conformsToProtocol:@protocol(iTermGlobalSearchResultProtocol)], @"Bad item %@", item);
    id<iTermGlobalSearchResultProtocol> result = item;

    // Search result
    NSString *identifier = @"GlobalSearchResultIdentifier";
    NSTableCellView *view = [outlineView makeViewWithIdentifier:identifier owner:self];
    if (!view) {
        view = [[NSTableCellView alloc] init];

        NSTextField *textField = [NSTextField it_textFieldForTableViewWithIdentifier:identifier];
        textField.translatesAutoresizingMaskIntoConstraints = NO;
        view.textField = textField;
        [view addSubview:textField];
        [view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-0-[textField]-0-|"
                                                                     options:0
                                                                     metrics:nil
                                                                       views:@{ @"textField": textField }]];
        [view addConstraint:[NSLayoutConstraint constraintWithItem:textField
                                                         attribute:NSLayoutAttributeBottom
                                                         relatedBy:NSLayoutRelationEqual
                                                            toItem:view
                                                         attribute:NSLayoutAttributeBottom
                                                        multiplier:1
                                                          constant:0]];
        textField.frame = view.bounds;
        textField.autoresizingMask = (NSViewWidthSizable | NSViewHeightSizable);
    }
    view.textField.attributedStringValue = result.snippet;
    return view;

}

- (void)restoreAlternateScreensWithAnnouncement:(BOOL)announce {
    [iTermGlobalSearchResult restoreAlternateScreensWithAnnouncement:announce state:_state];
}

- (BOOL)outlineView:(NSOutlineView *)outlineView shouldSelectItem:(id)item {
    return ![item isKindOfClass:[iTermGlobalSearchTruncationNotice class]];
}

- (void)outlineViewSelectionDidChange:(NSNotification *)notification {
    _ignoreClick = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_ignoreClick = NO;
    });
    [self revealSelection];
}

#pragma mark -  NSOutlineViewDataSource

- (NSDictionary<NSString *, NSMutableArray<id<iTermGlobalSearchResultProtocol>> *> *)nonEmptyResults {
    return [_results filteredWithBlock:^BOOL(NSString *key, NSMutableArray<id<iTermGlobalSearchResultProtocol>> *value) {
        return value.count > 0;
    }];
}

- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(nullable id)item {
    if (item == nil) {
        return self.nonEmptyResults.count;
    }
    if ([item isKindOfClass:[NSString class]]) {
        return [_results[item] count] + (_truncationNotices[item] ? 1 : 0);
    }
    iTermGlobalSearchFoldGroup *group = [iTermGlobalSearchFoldGroup castFrom:item];
    if (group) {
        return group.results.count;
    }
    return 0;
}

- (NSArray<NSString *> *)sortedNonEmptyResultSessionGUIDs {
    return [self.nonEmptyResults.allKeys sortedArrayUsingSelector:@selector(compare:)];
}
// An item is either nil (the root), a string (a session), a fold group, or a search result.
- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(nullable id)item {
    if (item == nil) {
        NSArray<NSString *> *sortedKeys = self.sortedNonEmptyResultSessionGUIDs;
        return sortedKeys[index];
    }
    if ([item isKindOfClass:[NSString class]]) {
        NSArray<id<iTermGlobalSearchResultProtocol>> *results = _results[item];
        assert(results);
        assert(index >= 0);
        if (index == results.count && _truncationNotices[item]) {
            return _truncationNotices[item];
        }
        assert(index < results.count);
        return results[index];
    }
    iTermGlobalSearchFoldGroup *group = [iTermGlobalSearchFoldGroup castFrom:item];
    if (group) {
        return group.results[index];
    }
    assert(false);
    return nil;
}

- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item {
    if (item == nil) {
        return YES;
    }
    if ([item isKindOfClass:[NSString class]]) {
        return YES;
    }
    if ([item isKindOfClass:[iTermGlobalSearchFoldGroup class]]) {
        return YES;
    }
    return NO;
}

@end
