//
//  iTermGlobalSearchEngine.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/22/20.
//

#import "iTermGlobalSearchEngine.h"

#import "NSArray+iTerm.h"

#import "NSTimer+iTerm.h"
#import "PTYSession.h"
#import "SearchResult.h"
#import "VT100Screen.h"
#import "VT100Screen+Search.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermGlobalSearchEngineCursor.h"
#import "iTermTextExtractor.h"

@implementation iTermGlobalSearchEngine {
    NSTimer *_timer;
    NSMutableArray<id<iTermGlobalSearchEngineCursorProtocol>> *_cursors;
    NSUInteger _retiredLines;
    NSUInteger _expectedLines;
    // Session GUID to the lines expected and retired for that session, so that a session whose
    // search stops early at its limit can count as exactly done.
    NSMutableDictionary<NSString *, NSNumber *> *_expectedLinesBySession;
    NSMutableDictionary<NSString *, NSNumber *> *_retiredLinesBySession;
    iTermGlobalSearchResultBudget *_budget;
}

- (instancetype)initWithQuery:(NSString *)query
                     sessions:(NSArray<PTYSession *> *)sessions
                         mode:(iTermFindMode)mode
                      handler:(void (^)(PTYSession *,
                                        NSArray<id<iTermGlobalSearchResultProtocol>> *,
                                        double))handler {
    return [self initWithQuery:query
                      sessions:sessions
                          mode:mode
               limitPerSession:iTermGlobalSearchResultBudget.defaultLimitPerSession
                       handler:handler];
}

- (instancetype)initWithQuery:(NSString *)query
                     sessions:(NSArray<PTYSession *> *)sessions
                          mode:(iTermFindMode)mode
               limitPerSession:(NSInteger)limitPerSession
                       handler:(void (^)(PTYSession *,
                                         NSArray<id<iTermGlobalSearchResultProtocol>> *,
                                         double))handler {
    self = [super init];
    if (self) {
        _query = [query copy];
        _handler = [handler copy];
        _mode = mode;
        _budget = [[iTermGlobalSearchResultBudget alloc] initWithLimitPerSession:limitPerSession];
        _expectedLinesBySession = [NSMutableDictionary dictionary];
        _retiredLinesBySession = [NSMutableDictionary dictionary];
        __weak __typeof(self) weakSelf = self;
        _cursors = [[sessions flatMapWithBlock:^NSArray *(PTYSession *session) {
            NSMutableArray *cursors = [NSMutableArray array];
            long long expectedLines = 0;
            if (session.isBrowserSession) {
                iTermGlobalSearchEngineBrowserCursor *cursor = [[iTermGlobalSearchEngineBrowserCursor alloc] initWithQuery:query mode:mode session:session];
                expectedLines += 1000;
                [cursors addObject:cursor];
            } else {
                iTermGlobalSearchEngineCursor *cursor = [[iTermGlobalSearchEngineCursor alloc] initWithQuery:query mode:mode session:session];
                cursor.willPause = ^(iTermGlobalSearchEngineCursor *cursor) {
                    [weakSelf drain:cursor];
                };
                expectedLines += cursor.expectedLines;
                [cursors addObject:cursor];

                iTermGlobalSearchEngineFoldCursor *foldCursor =
                    [[iTermGlobalSearchEngineFoldCursor alloc] initWithQuery:query
                                                                        mode:mode
                                                                     session:session
                                                                  maxResults:[_budget maxResultsToProduceForSessionGUID:session.guid]];
                expectedLines += foldCursor.expectedLines;
                [cursors addObject:foldCursor];
            }
            _expectedLines += expectedLines;
            _expectedLinesBySession[session.guid] = @(expectedLines);
            return cursors;
        }] mutableCopy];
        _timer = [NSTimer it_scheduledWeakTimerWithTimeInterval:0
                                                         target:self
                                                       selector:@selector(searchMore:)
                                                       userInfo:nil
                                                        repeats:YES];
    }
    return self;
}

- (NSInteger)limitPerSession {
    return _budget.limitPerSession;
}

- (BOOL)resultsWereTruncatedForSession:(PTYSession *)session {
    return [_budget isTruncatedForSessionGUID:session.guid];
}

- (void)drain:(id<iTermGlobalSearchEngineCursorProtocol>)cursor {
    if ([self resultsWereTruncatedForSession:cursor.session]) {
        return;
    }
    cursor.maxResults = [_budget maxResultsToProduceForSessionGUID:cursor.session.guid];
    [cursor drainFully:^(NSArray<id<iTermGlobalSearchResultProtocol>> *results, NSUInteger retired) {
        [self deliverResults:results retired:retired fromCursor:cursor];
    }];
}

// Passes on the results that fit within the session's limit. Once a session is over its limit,
// the cursor builds nothing more.
- (void)deliverResults:(NSArray<id<iTermGlobalSearchResultProtocol>> *)results
               retired:(NSUInteger)retired
            fromCursor:(id<iTermGlobalSearchEngineCursorProtocol>)cursor {
    NSString *guid = cursor.session.guid;
    _retiredLines += retired;
    _retiredLinesBySession[guid] = @(_retiredLinesBySession[guid].longLongValue + retired);
    NSArray<id<iTermGlobalSearchResultProtocol>> *admitted = [_budget admitResults:results forSessionGUID:guid];
    cursor.maxResults = [_budget maxResultsToProduceForSessionGUID:guid];
    self.handler(cursor.session, admitted, [self progressIncludingCursor:cursor]);
}

// Stops searching a session that is over its limit. All of its expected lines count as done so
// progress neither stalls nor overshoots.
- (void)removeCursorsForSession:(PTYSession *)session
                  currentCursor:(id<iTermGlobalSearchEngineCursorProtocol>)currentCursor {
    [currentCursor cancel];
    NSIndexSet *indexes = [_cursors indexesOfObjectsPassingTest:^BOOL(id<iTermGlobalSearchEngineCursorProtocol> cursor,
                                                                      NSUInteger idx,
                                                                      BOOL *stop) {
        return cursor.session == session;
    }];
    [[_cursors objectsAtIndexes:indexes] makeObjectsPerformSelector:@selector(cancel)];
    [_cursors removeObjectsAtIndexes:indexes];

    NSString *guid = session.guid;
    const long long expected = _expectedLinesBySession[guid].longLongValue;
    const long long retired = _retiredLinesBySession[guid].longLongValue;
    if (expected > retired) {
        _retiredLines += expected - retired;
        _retiredLinesBySession[guid] = @(expected);
    }
}

- (void)stop {
    self.handler(nil, nil, 1);
    [_timer invalidate];
    _timer = nil;
}

- (void)searchMore:(NSTimer *)timer {
    id<iTermGlobalSearchEngineCursorProtocol> cursor = _cursors.firstObject;
    if (!cursor) {
        [self stop];
        return;
    }
    [_cursors removeObjectAtIndex:0];
    // A session can go over its limit while this cursor waits its turn, when another of its
    // cursors drains early.
    BOOL more = NO;
    if (![self resultsWereTruncatedForSession:cursor.session]) {
        cursor.maxResults = [_budget maxResultsToProduceForSessionGUID:cursor.session.guid];
        more = [cursor consumeAvailable:^(NSArray<id<iTermGlobalSearchResultProtocol>> *results, NSUInteger retired) {
            [self deliverResults:results retired:retired fromCursor:cursor];
        }];
    }
    if ([self resultsWereTruncatedForSession:cursor.session]) {
        [self removeCursorsForSession:cursor.session currentCursor:cursor];
        if (_cursors.count == 0) {
            [self stop];
        }
        return;
    }
    if (more) {
        [_cursors addObject:cursor];
        return;
    }
    cursor = [cursor instanceForNextPass];
    if (cursor) {
        [_cursors addObject:cursor];
        return;
    }
    if (_cursors.count == 0) {
        [self stop];
    }
}

- (double)progressIncludingCursor:(id<iTermGlobalSearchEngineCursorProtocol>)additionalCursor {
    double done = _retiredLines;

    for (id<iTermGlobalSearchEngineCursorProtocol> cursor in [_cursors arrayByAddingObject:additionalCursor]) {
        done += cursor.approximateLinesSearched;
    }
    return MIN(1, MAX(0, done / _expectedLines));
}

@end
