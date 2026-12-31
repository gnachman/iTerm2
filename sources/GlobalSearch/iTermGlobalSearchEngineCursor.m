//
//  iTermGlobalSearchEngineCursor.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/22/20.
//

#import "iTermGlobalSearchEngineCursor.h"
#import "NSArray+iTerm.h"
#import "NSMutableAttributedString+iTerm.h"
#import "PTYSession.h"
#import "SessionView.h"
#import "VT100Screen.h"
#import "VT100Screen+Search.h"
#import "iTerm2SharedARC-Swift.h"

static NSDictionary *iTermGlobalSearchSnippetMatchAttributes(void) {
    return @{
        NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle),
        NSBackgroundColorAttributeName: [NSColor colorWithRed:1 green:1 blue:0 alpha:0.35],
        NSFontAttributeName: [NSFont systemFontOfSize:[NSFont systemFontSize]]
    };
}

static NSDictionary *iTermGlobalSearchSnippetRegularAttributes(void) {
    return @{
        NSFontAttributeName: [NSFont systemFontOfSize:[NSFont systemFontSize]]
    };
}

@interface iTermGlobalSearchEngineCursor()<iTermSearchEngineDelegate>
// Diagnostics only: scrollback overflow captured when the search began, so a
// per-result log can show how far the buffer scrolled between find time and
// snippet-extraction time (the drift suspected behind empty snippets).
@property (nonatomic) long long searchStartOverflow;
@property (nonatomic) long long searchStartNumberOfLines;
@end

@implementation iTermGlobalSearchEngineCursor

@synthesize maxResults = _maxResults;

- (instancetype)initWithQuery:(NSString *)query
                         mode:(iTermFindMode)mode
                      session:(PTYSession *)session {
    iTermGlobalSearchEngineCursorPass pass;
    if (session.screen.showingAlternateScreen) {
        pass = iTermGlobalSearchEngineCursorPassMainScreen;
    } else {
        pass = iTermGlobalSearchEngineCursorPassCurrentScreen;
    }
    return [self initWithQuery:query mode:mode session:session pass:pass];
}

- (instancetype)initWithQuery:(NSString *)query
                         mode:(iTermFindMode)mode
                      session:(PTYSession *)session
                         pass:(iTermGlobalSearchEngineCursorPass)pass {
    self = [super init];
    if (self) {
        VT100Screen *screen = session.screen;
        iTermSearchEngine *searchEngine = [[iTermSearchEngine alloc] initWithDataSource:nil syncDistributor:nil];
        // Don't synchronize. Global search just searches a snapshot of state at the time it began.
        searchEngine.automaticallySynchronize = NO;
        searchEngine.dataSource = screen;
        searchEngine.delegate = self;
        // Avoid blocking the main queue for too long
        searchEngine.maxConsumeCount = 128;

        NSRange range;
        switch (pass) {
            case iTermGlobalSearchEngineCursorPassMainScreen: {
                // The main screen starts at the last line in the line buffer and extends
                // for numberOfLines. Calculate the range carefully to avoid negative lengths.
                const long long lastLineStart = [session.screen absLineNumberOfLastLineInLineBuffer];
                const long long numberOfLines = session.screen.numberOfLines;
                const long long length = MAX(0, numberOfLines - lastLineStart);
                range = NSMakeRange(lastLineStart, length);
                break;
            }
            case iTermGlobalSearchEngineCursorPassCurrentScreen: {
                const long long offset = session.screen.totalScrollbackOverflow;
                range = NSMakeRange(offset, session.screen.numberOfLines);
                break;
            }
        }

        iTermSearchRequest *request = [[iTermSearchRequest alloc] initWithQuery:query
                                                                           mode:mode
                                                                     startCoord:VT100GridCoordMake(0, screen.numberOfLines + 1)
                                                                         offset:0
                                                                        options:FindOptBackwards | FindMultipleResults
                                                                forceMainScreen:(pass == iTermGlobalSearchEngineCursorPassMainScreen)
                                                                  startPosition:nil];
        [request setAbsLineRange:range];
        [searchEngine search:request];

        self.session = session;
        self.searchEngine = searchEngine;
        self.pass = pass;
        self.query = query;
        self.mode = mode;
        self.currentScreenIsAlternate = screen.showingAlternateScreen;
        self.searchStartOverflow = screen.totalScrollbackOverflow;
        self.searchStartNumberOfLines = screen.numberOfLines;
        _maxResults = NSUIntegerMax;
    }
    return self;
}

- (instancetype)instanceForNextPass {
    switch (self.pass) {
        case iTermGlobalSearchEngineCursorPassMainScreen:
            return [[iTermGlobalSearchEngineCursor alloc] initWithQuery:self.query
                                                                   mode:self.mode
                                                                session:self.session
                                                                   pass:iTermGlobalSearchEngineCursorPassCurrentScreen];
        case iTermGlobalSearchEngineCursorPassCurrentScreen:
            return nil;
    }
}

- (void)cancel {
    self.willPause = nil;
    [self.searchEngine cancel];
}

- (long long)expectedLines {
    if (self.session.screen.showingAlternateScreen) {
        const long long lastLineY = [self.session.screen absLineNumberOfLastLineInLineBuffer] - self.session.screen.totalScrollbackOverflow;
        return self.session.screen.height + self.session.screen.numberOfLines - lastLineY;
    } else {
        return self.session.screen.numberOfLines;
    }
}

#pragma mark - iTermGlobalSearchEngineCursorProtocol

typedef struct iTermGlobalSearchEngineCursorSearchOutput {
    NSArray<id<iTermGlobalSearchResultProtocol>> *results;
    BOOL more;
    NSUInteger retiredLines;
} iTermGlobalSearchEngineCursorSearchOutput;

- (void)drainFully:(void (^ NS_NOESCAPE)(NSArray<id<iTermGlobalSearchResultProtocol>> *, NSUInteger))handler {
    // maxResults drops to zero when the session goes over its limit partway through.
    while (self.searchEngine.havePendingResults && self.maxResults > 0) {
        iTermGlobalSearchEngineCursorSearchOutput output = [self search];
        handler(output.results, output.retiredLines);
    }
}

- (BOOL)consumeAvailable:(void (^ NS_NOESCAPE)(NSArray<id<iTermGlobalSearchResultProtocol>> *, NSUInteger))handler {
    iTermGlobalSearchEngineCursorSearchOutput output = [self search];
    handler(output.results, output.retiredLines);
    return output.more;
}

- (iTermGlobalSearchEngineCursorSearchOutput)search {
    NSMutableArray<SearchResult *> *results = [NSMutableArray array];
    NSString *query = [self.searchEngine.query copy];
    const iTermFindMode mode = self.searchEngine.mode;
    NSRange range;
    const BOOL more = [self.searchEngine continueFindAllResults:results
                                                       rangeOut:&range
                                                   absLineRange:NSMakeRange(0, 0)
                                                  rangeSearched:NULL];
    // Extract snippets from the exact snapshot the search engine ran against, not
    // a freshly taken one. The results index into coordinates recorded when the
    // search began; re-snapshotting can drift out from under them (e.g. a
    // main-screen search whose primary grid has since been emptied), producing
    // out-of-bounds coordinates and blank snippets. Fall back to the live screen
    // only if the engine has no snapshot (no active search), which shouldn't
    // happen while there are results to render.
    iTermTerminalContentSnapshot *snapshot = self.searchEngine.searchedSnapshot;
    iTermTextExtractor *extractor =
        [[iTermTextExtractor alloc] initWithDataSource:snapshot ?: (id<iTermTextDataSource>)self.session.screen];
    id<ExternalSearchResultsController> esrc = self.session.externalSearchResultsController;
    NSArray<iTermExternalSearchResult *> *externals =
        [esrc externalSearchResultsForQuery:query
                                       mode:mode];
    NSArray<SearchResult *> *wrapped =
    [externals mapEnumeratedWithBlock:^id(NSUInteger i,
                                          iTermExternalSearchResult *external,
                                          BOOL *stop) {
        return [SearchResult searchResultFromExternal:external index:i];
    }];
    if (wrapped.count) {
        [results addObjectsFromArray:wrapped];
        [results sortUsingComparator:^NSComparisonResult(SearchResult *lhs, SearchResult *rhs) {
            return [lhs compare:rhs];
        }];
    }
    NSDictionary *matchAttributes = [self matchAttributes];
    NSDictionary *regularAttributes = [self regularAttributes];
    const long long gridStartAbsY = self.session.screen.numberOfScrollbackLines + self.session.screen.totalScrollbackOverflow;
    // Building a result is costly (a snippet and two resilient coordinates), so stop at the limit.
    // The rest of this batch is dropped, which is fine because the engine stops searching a
    // session once a cursor produces more results than it has room for.
    const NSUInteger maxResults = self.maxResults;
    __block NSUInteger count = 0;
    NSArray<id<iTermGlobalSearchResultProtocol>> *mapped = [results mapEnumeratedWithBlock:^id(NSUInteger i, SearchResult *anObject, BOOL *stop) {
        if (count >= maxResults) {
            *stop = YES;
            return nil;
        }
        if (self.currentScreenIsAlternate &&
            self.pass == iTermGlobalSearchEngineCursorPassMainScreen &&
            anObject.safeAbsEndY < gridStartAbsY) {
            // Drop main screen results that are entirely in the linebuffer.
            // Switching to the main screen is confusing.
            return nil;
        }
        iTermGlobalSearchResult *result = [[iTermGlobalSearchResult alloc] init];
        result.session = self.session;
        result.result = anObject;
        if (anObject.isExternal) {
            result.snippet =
            [esrc snippetFromExternalSearchResult:anObject.externalResult
                                  matchAttributes:matchAttributes
                                regularAttributes:regularAttributes];
        } else {
            result.snippet = [self snippetFromExtractor:extractor
                                                 result:anObject];
            result.resilientStart =
                [[iTermResilientCoordinate alloc] initWithDataSource:self.session.screen.resilientCoordinateDataSource
                                                        absCoord:VT100GridAbsCoordMake(anObject.internalStartX,
                                                                                        anObject.internalAbsStartY)];
            result.resilientEnd =
                [[iTermResilientCoordinate alloc] initWithDataSource:self.session.screen.resilientCoordinateDataSource
                                                        absCoord:VT100GridAbsCoordMake(anObject.internalEndX,
                                                                                        anObject.internalAbsEndY)];
        }
        if (self.pass == iTermGlobalSearchEngineCursorPassMainScreen) {
            result.onMainScreen = YES;
        } else {
            result.onMainScreen = !self.currentScreenIsAlternate;
        }
        // Diagnostics only: heartbeat for every result so we can confirm this
        // path is exercised, measure the empty-snippet rate, and correlate an
        // empty snippet with find-time state. deltaOverflow/deltaLines show how
        // far the buffer moved since the search began (the suspected drift).
        const long long nowOverflow = self.session.screen.totalScrollbackOverflow;
        const long long nowLines = self.session.screen.numberOfLines;
        DLog(@"GS RESULT pass=%@ alt=%@ external=%@ absMatch=(%d,%lld)-(%d,%lld) gridStartAbsY=%lld "
             @"snippetLen=%@ snippet=\"%@\" searchStartOverflow=%lld nowOverflow=%lld deltaOverflow=%lld "
             @"searchStartLines=%lld nowLines=%lld deltaLines=%lld",
             self.pass == iTermGlobalSearchEngineCursorPassMainScreen ? @"main" : @"current",
             self.currentScreenIsAlternate ? @"Y" : @"N",
             anObject.isExternal ? @"Y" : @"N",
             anObject.internalStartX, anObject.internalAbsStartY,
             anObject.internalEndX, anObject.internalAbsEndY,
             gridStartAbsY,
             @(result.snippet.length),
             [result.snippet.string stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"] ?: @"",
             self.searchStartOverflow, nowOverflow, nowOverflow - self.searchStartOverflow,
             self.searchStartNumberOfLines, nowLines, nowLines - self.searchStartNumberOfLines);
        count += 1;
        return result;
    }];
    return (iTermGlobalSearchEngineCursorSearchOutput){
        .results = mapped,
        .more = more,
        .retiredLines = more ? 0 : self.session.screen.numberOfLines
    };
}

- (NSDictionary *)matchAttributes {
    return iTermGlobalSearchSnippetMatchAttributes();
}

- (NSDictionary *)regularAttributes {
    return iTermGlobalSearchSnippetRegularAttributes();
}

- (NSAttributedString *)snippetFromExtractor:(iTermTextExtractor *)extractor result:(SearchResult *)result {
    assert(!result.isExternal);

    const VT100GridAbsCoordRange range = VT100GridAbsCoordRangeMake(result.internalStartX,
                                                                    result.internalAbsStartY,
                                                                    result.internalEndX + 1,
                                                                    result.internalAbsEndY);
    return [extractor attributedStringForSnippetForRange:range
                                       regularAttributes:self.regularAttributes
                                         matchAttributes:self.matchAttributes
                                     maximumPrefixLength:20
                                     maximumSuffixLength:256];
}

- (long long)approximateLinesSearched {
    return self.searchEngine.progress * self.session.screen.numberOfLines;
}

#pragma mark - iTermSearchEngineDelegate

// If this is a performance problem it can be removed.
- (void)searchEngineWillPause:(iTermSearchEngine *)searchEngine {
    if (self.willPause && searchEngine == self.searchEngine) {
        self.willPause(self);
    }
}
@end

@implementation iTermGlobalSearchEngineFoldCursor {
    iTermFoldSearchEngine *_engine;
    NSMutableArray<id<iTermGlobalSearchResultProtocol>> *_pendingResults;
    BOOL _searchComplete;
    long long _totalFoldLines;
    // Matches in _pendingResults, which counts against maxResults.
    NSUInteger _pendingMatchCount;
}

// The background search finds every match in a fold, but only as many as maxResults allows are
// built into results here.
@synthesize maxResults = _maxResults;

- (instancetype)initWithQuery:(NSString *)query
                         mode:(iTermFindMode)mode
                      session:(PTYSession *)session
                   maxResults:(NSUInteger)maxResults {
    self = [super init];
    if (self) {
        _maxResults = maxResults;
        self.query = query;
        self.mode = mode;
        self.session = session;
        _pendingResults = [NSMutableArray array];
        _engine = [[iTermFoldSearchEngine alloc] init];

        VT100Screen *screen = session.screen;
        const int width = screen.width;
        const int totalLines = screen.numberOfLines;
        VT100GridRange range = VT100GridRangeMake(0, totalLines);
        NSArray<id<iTermFoldMarkReading>> *foldMarks = [screen foldMarksInRange:range];
        if (foldMarks.count == 0) {
            _searchComplete = YES;
            return self;
        }

        NSMutableArray<id<iTermFoldMarkReading>> *marks = [NSMutableArray array];
        NSMutableArray<NSNumber *> *absLines = [NSMutableArray array];
        for (id<iTermFoldMarkReading> mark in foldMarks) {
            Interval *interval = mark.entry.interval;
            if (!interval) {
                continue;
            }
            VT100GridAbsCoordRange absRange = [screen absCoordRangeForInterval:interval];
            [marks addObject:mark];
            [absLines addObject:@(absRange.start.y)];
            _totalFoldLines += mark.savedLines.count;
        }

        if (marks.count == 0) {
            _searchComplete = YES;
            return self;
        }

        NSDictionary *matchAttributes = iTermGlobalSearchSnippetMatchAttributes();
        NSDictionary *regularAttributes = iTermGlobalSearchSnippetRegularAttributes();

        __weak __typeof(self) weakSelf = self;

        [_engine searchForQuery:query
                           mode:mode
                      foldMarks:marks
                       absLines:absLines
                          width:width
                     maxResults:(NSInteger)MIN(maxResults, (NSUInteger)NSIntegerMax)
                        results:^(NSArray<iTermExternalSearchResult *> *results, NSInteger matchCount) {
            __typeof(self) strongSelf = weakSelf;
            if (!strongSelf || results.count == 0) {
                return;
            }
            const NSUInteger maxResults = strongSelf.maxResults;
            if (strongSelf->_pendingMatchCount >= maxResults) {
                return;
            }
            const NSUInteger allowance = maxResults - strongSelf->_pendingMatchCount;
            NSAttributedString *groupSnippet =
                [[NSAttributedString alloc] initWithString:[NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"GlobalSearch.FoldedRegionMatches", nil, [NSBundle mainBundle], @"Folded region (%ld matches)", @"Label for a folded region of search results; %ld is the number of matches"), (long)matchCount]
                                                attributes:regularAttributes];
            iTermGlobalSearchFoldGroup *group =
                [[iTermGlobalSearchFoldGroup alloc] initWithSession:strongSelf.session
                                                             snippet:groupSnippet];
            NSUInteger built = 0;
            for (iTermExternalSearchResult *externalResult in results) {
                if (built >= allowance) {
                    break;
                }
                built += 1;
                iTermFoldSearchResult *foldResult = (iTermFoldSearchResult *)externalResult;
                iTermGlobalFoldSearchResult *globalResult = [[iTermGlobalFoldSearchResult alloc] init];
                globalResult.session = strongSelf.session;
                globalResult.foldResult = foldResult;
                globalResult.snippet = [strongSelf snippetFromFoldResult:foldResult
                                                         matchAttributes:matchAttributes
                                                       regularAttributes:regularAttributes];

                // Create resilient coordinates anchored to the fold mark.
                iTermFoldMark *foldMark = (iTermFoldMark *)foldResult.foldMark;
                if (foldMark) {
                    globalResult.resilientStart =
                        [[iTermResilientCoordinate alloc] initWithDataSource:strongSelf.session.screen.resilientCoordinateDataSource
                                                           enclosingFold:foldMark
                                                                   coord:VT100GridCoordMake(foldResult.startX,
                                                                                            foldResult.startY)];
                    globalResult.resilientEnd =
                        [[iTermResilientCoordinate alloc] initWithDataSource:strongSelf.session.screen.resilientCoordinateDataSource
                                                           enclosingFold:foldMark
                                                                   coord:VT100GridCoordMake(foldResult.endX,
                                                                                            foldResult.endY)];
                }

                [group addResult:globalResult];
            }
            strongSelf->_pendingMatchCount += built;
            [strongSelf->_pendingResults addObject:group];
        }
                       finished:^{
            __typeof(self) strongSelf = weakSelf;
            if (strongSelf) {
                strongSelf->_searchComplete = YES;
            }
        }];
    }
    return self;
}

- (NSAttributedString *)snippetFromFoldResult:(iTermFoldSearchResult *)foldResult
                              matchAttributes:(NSDictionary *)matchAttributes
                            regularAttributes:(NSDictionary *)regularAttributes {
    NSString *text = foldResult.snippetText;
    if (text.length == 0) {
        return [[NSAttributedString alloc] initWithString:@"" attributes:regularAttributes];
    }
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] initWithString:text
                                                                              attributes:regularAttributes];
    NSRange matchRange = foldResult.snippetMatchRange;
    if (matchRange.location <= result.length &&
        matchRange.length <= result.length - matchRange.location) {
        [result addAttributes:matchAttributes range:matchRange];
    }
    return result;
}

- (long long)expectedLines {
    return _totalFoldLines;
}

- (void)cancel {
    [_engine cancel];
}

- (void)drainFully:(void (^ NS_NOESCAPE)(NSArray<id<iTermGlobalSearchResultProtocol>> *, NSUInteger))handler {
    if (_pendingResults.count > 0) {
        NSArray *results = [_pendingResults copy];
        [_pendingResults removeAllObjects];
        _pendingMatchCount = 0;
        handler(results, _totalFoldLines);
    }
}

- (BOOL)consumeAvailable:(void (^ NS_NOESCAPE)(NSArray<id<iTermGlobalSearchResultProtocol>> *, NSUInteger))handler {
    NSArray *results = [_pendingResults copy];
    [_pendingResults removeAllObjects];
    _pendingMatchCount = 0;
    handler(results, _searchComplete ? _totalFoldLines : 0);
    return !_searchComplete;
}

- (id<iTermGlobalSearchEngineCursorProtocol>)instanceForNextPass {
    return nil;
}

- (long long)approximateLinesSearched {
    return _searchComplete ? _totalFoldLines : 0;
}

@end

@implementation iTermGlobalSearchEngineBrowserCursor {
    BOOL _done;
    iTermBrowserGlobalSearchResultStream *_stream;
}

// Browser results are cheap (no resilient coordinates) and arrive in batches from the page, so
// this cursor doesn't stop early. The engine drops whatever is over the limit.
@synthesize maxResults = _maxResults;

- (instancetype)initWithQuery:(NSString *)query
                         mode:(iTermFindMode)mode
                      session:(PTYSession *)session {
    self = [super init];
    if (self) {
        self.query = query;
        self.mode = mode;
        self.session = session;
        _stream = [self.session.view.browserViewController executeGlobalSearch:self.query
                                                                          mode:self.mode];
        _maxResults = NSUIntegerMax;
    }
    return self;
}

- (void)drainFully:(void (^ NS_NOESCAPE)(NSArray<id<iTermGlobalSearchResultProtocol>> *, NSUInteger))handler {
    if (_done) {
        return;
    }
    NSArray<id<iTermGlobalSearchResultProtocol>> *results = [_stream.consume mapWithBlock:^id _Nullable(iTermBrowserFindResult *findResult) {
        iTermGlobalBrowserSearchResult *gsr = [[iTermGlobalBrowserSearchResult alloc] init];
        gsr.session = self.session;
        gsr.snippet = [self snippetForResult:findResult];
        gsr.findResult = findResult;
        return gsr;
    }];
    _done = _stream.done;
    handler(results, 1000);
}

- (BOOL)consumeAvailable:(void (^ NS_NOESCAPE)(NSArray<id<iTermGlobalSearchResultProtocol>> *, NSUInteger))handler {
    [self drainFully:handler];
    return !_done;
}

- (id<iTermGlobalSearchEngineCursorProtocol> _Nullable)instanceForNextPass {
    return nil;
}

- (void)cancel {
    // The page's search finishes on its own. Its results are no longer asked for.
    _done = YES;
}

- (long long)approximateLinesSearched {
    return _done ? 0 : 1000;
}

- (NSAttributedString *)snippetForResult:(iTermBrowserFindResult *)result {
    NSAttributedString *matchString = [[NSAttributedString alloc] initWithString:result.matchedText
                                                                      attributes:[self matchAttributes]];
    NSString *prefix = [(result.contextBefore ?: @"") stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    NSString *suffix = [(result.contextAfter ?: @"") stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    NSAttributedString *attributedPrefix = [[NSAttributedString alloc] initWithString:prefix
                                                                           attributes:self.regularAttributes];
    NSAttributedString *attributedSuffix = [[NSAttributedString alloc] initWithString:suffix
                                                                           attributes:self.regularAttributes];
    return [@[attributedPrefix, matchString, attributedSuffix] it_componentsJoinedBySeparator:nil];
}

- (NSDictionary *)matchAttributes {
    return iTermGlobalSearchSnippetMatchAttributes();
}

- (NSDictionary *)regularAttributes {
    return iTermGlobalSearchSnippetRegularAttributes();
}


@end
