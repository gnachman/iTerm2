
#import "VT100Screen.h"
#import "iTermLoggingHelper.h"
#import <stdatomic.h>
#import "VT100Screen+Private.h"
#import "VT100Screen+Search.h"
#import "VT100ScreenMutableState+RCDataSource.h"

#import "CapturedOutput.h"
#import "DebugLogging.h"
#import "DVR.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermEncoderAdapter.h"
#import "iTermColorMap.h"
#import "iTermExternalAttributeIndex.h"
#import "iTermGCD.h"
#import "iTermNotificationController.h"
#import "iTermImage.h"
#import "iTermImageInfo.h"
#import "iTermImageMark.h"
#import "iTermIntervalTreeObserver.h"
#import "iTermOrderEnforcer.h"
#import "iTermPreferences.h"
#import "iTermSelection.h"
#import "iTermShellHistoryController.h"
#import "iTermTextExtractor.h"
#import "iTermTemporaryDoubleBufferedGridController.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSData+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSImage+iTerm.h"
#import "PTYTextView.h"
#import "RegexKitLite.h"
#import "SearchResult.h"
#import "TmuxStateParser.h"
#import "VT100LineInfo.h"
#import "VT100RemoteHost.h"
#import "VT100ScreenMark.h"
#import "VT100WorkingDirectory.h"
#import "VT100DCSParser.h"
#import "VT100ScreenMutableState+Resizing.h"
#import "VT100ScreenConfiguration.h"
#import "VT100Token.h"
#import "VT100ScreenState.h"

#import <apr-1/apr_base64.h>

int kVT100ScreenMinColumns = 2;
int kVT100ScreenMinRows = 2;

const NSInteger VT100ScreenBigFileDownloadThreshold = 1024 * 1024 * 1024;


#if BETA
// A tree's generation promises that what it encodes is unchanged. Objects that track their own
// generations give a cheap way to catch a change that bypassed the tree.
typedef struct {
    NSInteger treeGeneration;
    NSUInteger count;
    NSInteger maximumObjectGeneration;
    NSUInteger reuses;
} VT100ScreenIntervalTreeSaveAudit;

static void VT100ScreenIntervalTreeFingerprint(id<IntervalTreeReading> tree,
                                               NSUInteger *countOut,
                                               NSInteger *maximumObjectGenerationOut) {
    NSArray<id<IntervalTreeImmutableObject>> *objects = tree.allObjects;
    NSInteger maximum = 0;
    for (id<IntervalTreeImmutableObject> object in objects) {
        if ([object respondsToSelector:@selector(generation)]) {
            maximum = MAX(maximum, [(id)object generation]);
        }
    }
    *countOut = objects.count;
    *maximumObjectGenerationOut = maximum;
}

// Call after encoding `tree`. Walking the tree costs as much as encoding it, so a reused tree is
// checked only on some saves.
static void VT100ScreenAuditIntervalTreeSave(id<IntervalTreeReading> tree,
                                             NSString *name,
                                             VT100ScreenIntervalTreeSaveAudit *audit) {
    const NSInteger treeGeneration = tree.generation;
    if (treeGeneration != audit->treeGeneration) {
        audit->treeGeneration = treeGeneration;
        audit->reuses = 0;
        VT100ScreenIntervalTreeFingerprint(tree, &audit->count, &audit->maximumObjectGeneration);
        return;
    }
    audit->reuses += 1;
    if (audit->reuses % 16 != 0) {
        return;
    }
    NSUInteger count = 0;
    NSInteger maximumObjectGeneration = 0;
    VT100ScreenIntervalTreeFingerprint(tree, &count, &maximumObjectGeneration);
    ITBetaAssert(count == audit->count && maximumObjectGeneration == audit->maximumObjectGeneration,
                 @"%@ changed without a new generation: count %@ -> %@, max object generation %@ -> %@",
                 name, @(audit->count), @(count), @(audit->maximumObjectGeneration), @(maximumObjectGeneration));
}
#endif

@implementation VT100Screen {
    // Read on the main thread, added to on the read thread.
    _Atomic(long long) _bytesReceived;
    iTermExecutorUpdateTickerClient *_executorUpdateClient;
    // Used for recording instant replay.
    // This is an inherently shared mutable data structure. I don't think it can be easily moved into
    // the VT100ScreenState model. Instad it will need lots of mutexes :(
    DVR* dvr_;
    NSMutableIndexSet *_animatedLines;
    // If positive, _state is a sanitizing adapter of _mutableState. Changes to the current grid are immediately reflected in the mutable state.
    NSInteger _sharedStateCount;

    // If YES, we reset dirty on a shared grid and the grid must be merged regardless of its dirty bits.
    BOOL _forceMergeGrids;

    // Automatically tells objects when a sync is going to happen so they can break any dependencies on the current state.
    iTermSyncDistributor *_syncDistributor;

    // The offset the main interval tree was last encoded with. Saved intervals depend on it.
    long long _lastIntervalTreeEncodingOffset;
#if BETA
    VT100ScreenIntervalTreeSaveAudit _intervalTreeSaveAudit;
    VT100ScreenIntervalTreeSaveAudit _savedIntervalTreeSaveAudit;
#endif
}

@synthesize dvr = dvr_;
@synthesize delegate = delegate_;

- (instancetype)init {
    return [self initWithOptionalMutationQueue:nil ownsQueue:NO];
}

- (instancetype)initWithMutationQueue:(dispatch_queue_t)queue ownsQueue:(BOOL)ownsQueue {
    return [self initWithOptionalMutationQueue:queue ownsQueue:ownsQueue];
}

// A nil queue means the default, and then ownsQueue is ignored.
- (instancetype)initWithOptionalMutationQueue:(dispatch_queue_t _Nullable)queue ownsQueue:(BOOL)ownsQueue {
    self = [super init];
    if (self) {
        _mutableState = queue ? [[VT100ScreenMutableState alloc] initWithSideEffectPerformer:self queue:queue ownsQueue:ownsQueue]
                              : [[VT100ScreenMutableState alloc] initWithSideEffectPerformer:self];
        _lastIntervalTreeEncodingOffset = LLONG_MIN;
        if (_mutableState.ownsQueue) {
            // Sessions on the shared queue keep sending updates with their own timers.
            __weak __typeof(self) weakSelf = self;
            _executorUpdateClient = [iTermExecutorUpdateTicker.shared makeClientWithFire:^{
                [weakSelf deliverExecutorUpdate];
            }];
            _mutableState.executorUpdateClient = _executorUpdateClient;
        }
        _animatedLines = [[NSMutableIndexSet alloc] init];
        _state = [_mutableState copy];
        _mutableState.mainThreadCopy = _state;
        // Wire the main-thread RC pool's dataSource onto the interval trees
        // so their add/mutate side effects can bind unresolved RCs on
        // doppelgangers without each call site reaching for mainThreadCopy.
        // VT100ScreenState conforms to iTermResilientCoordinateDataSource
        // (declared in VT100ScreenState.h).
        _mutableState.mutableIntervalTree.mainThreadDataSource =
            (id<iTermResilientCoordinateDataSource>)_state;
        // Mutation-pool DS: wired so mutate/add hooks can bind unbound
        // RCs on the progenitor side without each setter site having to
        // pass a DS by hand. VT100ScreenMutableState conforms to
        // iTermResilientCoordinateDataSource.
        _mutableState.mutableIntervalTree.mutationThreadDataSource =
            (id<iTermResilientCoordinateDataSource>)_mutableState;
        // Saved-tree DSes: give the saved interval tree its OWN RC
        // pool guids so the resize broadcast (built against
        // self.linebuffer, i.e. primary content) doesn't invalidate
        // alt-content marks that live in the saved tree. The saved
        // tree's broadcast uses altScreenLineBuffer; both broadcasts
        // share the same backing widths / overflow, but route to
        // different observer sets via the distinct guids.
        // VT100Screen.m is in the non-ARC target; the alloc's +1 must
        // be balanced. The strong setter retains for us, so autorelease
        // here so the +1 is paired and we don't leak the data source
        // (and its guid string) for every session.
        _mutableState.savedTreeMutationThreadDataSource =
            [[[iTermSavedTreeRCDataSource alloc] initWithGuid:[[NSUUID UUID] UUIDString]
                                                      backing:(id<iTermResilientCoordinateDataSource>)_mutableState] autorelease];
        _mutableState.savedTreeMainThreadDataSource =
            [[[iTermSavedTreeRCDataSource alloc] initWithGuid:[[NSUUID UUID] UUIDString]
                                                      backing:(id<iTermResilientCoordinateDataSource>)_state] autorelease];
        _mutableState.mutableSavedIntervalTree.mainThreadDataSource =
            _mutableState.savedTreeMainThreadDataSource;
        _mutableState.mutableSavedIntervalTree.mutationThreadDataSource =
            _mutableState.savedTreeMutationThreadDataSource;
        _syncDistributor = [[iTermSyncDistributor alloc] init];
        _searchEngine = [[iTermSearchEngine alloc] initWithDataSource:self syncDistributor:_syncDistributor];

        [iTermNotificationController sharedInstance];

        dvr_ = [DVR alloc];
        [dvr_ initWithBufferCapacity:[iTermPreferences intForKey:kPreferenceKeyInstantReplayMemoryMegabytes] * 1024 * 1024];
    }
    return self;
}

- (void)dealloc {
    [dvr_ release];
    [_state release];
    [_mutableState release];
    [_animatedLines release];
    [_searchBuffer release];
    [_searchEngine release];
    [_syncDistributor release];

    [super dealloc];
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p grid:%@ mutableState:%p>", [self class], self, _state.currentGrid, _mutableState];
}

#pragma mark - APIs

- (BOOL)shouldExpectPromptMarks {
    return _state.shouldExpectPromptMarks;
}

- (BOOL)hasSeenPromptMark {
    return _state.hasSeenPromptMark;
}

- (BOOL)shouldExpectWorkingDirectoryUpdates {
    return _state.shouldExpectWorkingDirectoryUpdates;
}

- (void)userDidPressReturn {
    DLog(@"userDidPressReturn");
    [self mutateAsynchronously:^(VT100Terminal * _Nonnull terminal,
                                 VT100ScreenMutableState * _Nonnull mutableState,
                                 id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"mutableState.fakePromptDetectedAbsLine=%@", @(mutableState.fakePromptDetectedAbsLine));
        if (mutableState.fakePromptDetectedAbsLine >= 0) {
            [mutableState didInferEndOfCommand];
        }
    }];
}

- (void)inputWillBeWrittenToTask {
    // Called on every write, so only hop to the mutation queue when there's a
    // window to close. Not -mutateAsynchronously:, which would also exit copy mode
    // and the like for writes that don't come from a keypress.
    if (![_mutableState verifiedOSC7WindowIsOpen]) {
        return;
    }
    [_mutableState performBlockAsynchronously:^(VT100Terminal * _Nullable terminal,
                                                VT100ScreenMutableState * _Nonnull mutableState,
                                                id<VT100ScreenDelegate>  _Nonnull delegate) {
        [mutableState inputWasWrittenToTask];
    }];
}

- (void)setTerminalEnabled:(BOOL)enabled {
    if (_terminalEnabled == enabled) {
        return;
    }
    _terminalEnabled = enabled;
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        mutableState.terminalEnabled = enabled;
    }];
}

- (void)setSize:(VT100GridSize)size {
    [self.delegate screenEnsureDefaultMode];
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState setSize:size delegate:delegate];
    }];
}

- (VT100GridSize)size {
    return _state.currentGrid.size;
}

- (NSSize)viewSize {
    NSSize cellSize = [delegate_ screenCellSize];
    VT100GridSize gridSize = self.size;
    return NSMakeSize(cellSize.width * gridSize.width, cellSize.height * gridSize.height);
}

- (BOOL)allCharacterSetPropertiesHaveDefaultValues {
    for (int i = 0; i < NUM_CHARSETS; i++) {
        if ([_state.charsetUsesLineDrawingMode containsObject:@(i)]) {
            return NO;
        }
    }
    if (_state.terminalCharset) {
        return NO;
    }
    return YES;
}

- (VT100GridAbsCoord)commandStartCoord {
    return _state.commandStartCoord;
}

- (void)setColorsFromDictionary:(NSDictionary<NSNumber *, id> *)dict harmonize:(BOOL)harmonize {
    // Reentrant-safe because AppKit can spontaneously fire
    // viewDidChangeEffectiveAppearance during a window/tab operation that
    // runs as a side effect (see the long-form comment in
    // -[VT100ScreenMutableState mutateColorMap:]). That can re-enter here via
    // sessionViewDidChangeEffectiveAppearance → loadColorsFromProfile while
    // performingSideEffect is YES, where a plain join would assert.
    [self performBlockWithJoinedThreadsReentrantSafe:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState setColorsFromDictionary:dict harmonize:harmonize];
        [mutableState restorePendingEscapeSequenceColors];
    }];
}

- (void)setColor:(NSColor *)color forKey:(int)key {
    [self performBlockWithJoinedThreadsReentrantSafe:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState setColor:color forKey:key];
        [mutableState restorePendingEscapeSequenceColors];
    }];
}

- (void)destructivelySetScreenWidth:(int)width
                             height:(int)height
                       mutableState:(VT100ScreenMutableState *)mutableState {
    [self.delegate screenEnsureDefaultMode];
    [_searchEngine cancel];
    [mutableState destructivelySetScreenWidth:MAX(width, kVT100ScreenMinColumns)
                                       height:MAX(height, kVT100ScreenMinRows)];
}

- (iTermSyncDistributor *)syncDistributor {
    return _syncDistributor;
}

- (iTermTerminalContentSnapshot *)snapshotForcingPrimaryGrid:(BOOL)forcePrimary {
    if (forcePrimary) {
        return [[[iTermTerminalContentSnapshot alloc] initWithLineBuffer:_state.linebuffer
                                                                    grid:_state.primaryGrid
                                                      cumulativeOverflow:_state.cumulativeScrollbackOverflow] autorelease];
    }
    return [[[iTermTerminalContentSnapshot alloc] initWithLineBuffer:_state.linebuffer
                                                                grid:_state.currentGrid
                                                  cumulativeOverflow:_state.cumulativeScrollbackOverflow] autorelease];

}

- (LineBufferPosition *)positionForTailSearchOfScreen {
    return _state.linebuffer.lastPosition;
}

- (NSString *)wordBefore:(VT100GridCoord)coord
additionalWordCharacters:(NSString *)additionalWordCharacters
                   range:(VT100GridWindowedRange *)rangePtr {
    return [self wordWithCoord:coord
                   predecessor:YES
      additionalWordCharacters:additionalWordCharacters
                         range:rangePtr];
}


- (NSString *)wordWithCoord:(VT100GridCoord)coord
                predecessor:(BOOL)predecessor
   additionalWordCharacters:(NSString *)additionalWordCharacters
                      range:(VT100GridWindowedRange *)rangePtr {
    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:self];
    iTermSelectionWordMode mode = [iTermPreferences unsignedIntegerForKey:kPreferenceKeyCharactersConsideredPartOfAWordForSelectionMode];

    const VT100GridCoord adjustedCoord = predecessor ? [extractor predecessorOfCoord:coord] : coord;
    const VT100GridWindowedRange range = [extractor rangeForWordAt:adjustedCoord
                                                     maximumLength:kReasonableMaximumWordLength
                                                               big:NO
                                          additionalWordCharacters:additionalWordCharacters
                                                              mode:mode];

    if (rangePtr) {
        *rangePtr = range;
    }
    NSString *s = [extractor contentInRange:range
                          attributeProvider:nil
                                 nullPolicy:kiTermTextExtractorNullPolicyFromStartToFirst
                                        pad:NO
                         includeLastNewline:NO
                     trimTrailingWhitespace:NO
                               cappedAtSize:-1
                               truncateTail:YES
                          continuationChars:nil
                                     coords:nil
                          deduplicateDECDHL:NO];
    return s;
}

- (NSString *)wordEndingAt:(VT100GridCoord)coord
                     range:(VT100GridWindowedRange *)rangePtr {
    return [self wordWithCoord:coord
                   predecessor:NO
      additionalWordCharacters:nil
                         range:rangePtr];
}

#pragma mark - PTYTextViewDataSource

- (id<iTermTextDataSource>)snapshotDataSource {
    return [[[iTermTerminalContentSnapshot alloc] initWithLineBuffer:_state.linebuffer
                                                                grid:_state.currentGrid
                                                  cumulativeOverflow:_state.cumulativeScrollbackOverflow] autorelease];
}

- (id<iTermTextDataSource>)snapshotWithPrimaryGrid {
    return [[[iTermTerminalContentSnapshot alloc] initWithLineBuffer:_state.linebuffer
                                                                grid:_state.primaryGrid
                                                  cumulativeOverflow:_state.cumulativeScrollbackOverflow] autorelease];
}

- (void)replaceRange:(VT100GridAbsCoordRange)range
        withPorthole:(id<Porthole>)porthole
            ofHeight:(int)numLines {
    [self.delegate screenEnsureDefaultMode];
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState replaceRange:range withPorthole:porthole ofHeight:numLines];
    }];
}

- (BOOL)removeFoldsInRange:(NSRange)absRange completion:(void (^)(BOOL))completion {
    [self.delegate screenEnsureDefaultMode];
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        const BOOL ok = [mutableState removeFoldsInRange:absRange];
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(ok);
            });
        }
    }];
    return [_state haveFoldsInRange:absRange];
}

- (NSIndexSet *)foldsInRange:(VT100GridRange)range {
    return [_state foldsInRange:range];
}

- (NSArray<id<iTermFoldMarkReading>> *)foldMarksInRange:(VT100GridRange)range {
    return [_state foldMarksInRange:range];
}

- (NSDictionary<NSString *, iTermRange *> *)blockMarkDictionaryOnLine:(long long)y {
    return [_state blockMarkDictionaryOnLine:y];
}

- (void)replaceRange:(VT100GridAbsCoordRange)range
            withLine:(ScreenCharArray *)line 
        promptLength:(NSInteger)promptLength {
    [self.delegate screenEnsureDefaultMode];
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState replaceRange:range withLine:line promptLength:promptLength];
    }];
}

- (void)replaceRange:(VT100GridAbsCoordRange)range
            withLine:(ScreenCharArray *)line
        promptLength:(NSInteger)promptLength
          blockMarks:(NSDictionary<NSString *, iTermRange *> *)blockMarks {
    [self.delegate screenEnsureDefaultMode];
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState replaceRange:range
                         withLines:@[line]
                      promptLength:promptLength
                        blockMarks:blockMarks];
    }];
}

- (void)replaceRange:(VT100GridAbsCoordRange)range
            withLines:(NSArray<ScreenCharArray *> *)lines
        promptLength:(NSInteger)promptLength
          blockMarks:(NSDictionary<NSString *, iTermRange *> *)blockMarks {
    [self.delegate screenEnsureDefaultMode];
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState replaceRange:range
                         withLines:lines
                      promptLength:promptLength
                        blockMarks:blockMarks];
    }];
}

- (void)replaceMark:(id<iTermMark>)mark
          withLines:(NSArray<ScreenCharArray *> *)lines
          savedITOs:(NSArray<iTermSavedIntervalTreeObject *> *)savedITOs {
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState replaceMark:mark.progenitor withLines:lines savedITOs:savedITOs];
    }];
}

- (void)addSavedIntervalTreeObjects:(NSArray<iTermSavedIntervalTreeObject *> *)savedITOs
                           baseLine:(long long)baseLine {
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState addSavedIntervalTreeObjects:savedITOs baseLine:baseLine];
    }];
}

- (void)changeHeightOfMark:(id<iTermMark>)mark to:(int)newHeight {
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState changeHeightOfMark:mark.progenitor to:newHeight];
    }];
}

- (void)resetDirty {
    if (_sharedStateCount && !_forceMergeGrids && _state.currentGrid.isAnyCharDirty) {
        // We're resetting dirty in a grid shared by mutable & immutable state. That means when sync
        // ends the mutable grid won't be synced over, leaving the immutable one out-of-date. Set
        // this flag to ensure that doesn't happen.
        _forceMergeGrids = YES;
    }
    [_state.currentGrid markAllCharsDirty:NO updateTimestamps:NO];
}

- (void)performBlockWithSavedGrid:(void (^)(id<PTYTextViewSynchronousUpdateStateReading> _Nullable))block {
    [_state performBlockWithSavedGrid:block];
}

- (BOOL)showingAlternateScreen {
    return _state.currentGrid == _state.altGrid;
}

- (NSOrderedSet<NSString *> *)sgrCodesForChar:(screen_char_t)c externalAttributes:(iTermExternalAttribute *)ea {
    return [VT100Terminal sgrCodesForCharacter:c externalAttributes:ea];
}

// NOTE: If you change this you probably want to change -haveCommandInRange:, too.
- (NSString *)commandInRange:(VT100GridCoordRange)range {
    return [_state commandInRange:range];
}

- (NSString *)currentCommandText {
    return [_state currentCommandText];
}

- (BOOL)haveCommandInRange:(VT100GridCoordRange)range {
    return [_state haveCommandInRange:range];
}

// This is a wee hack until PTYTextView breaks its direct dependence on PTYSession
- (PTYSession *)session {
    return (PTYSession *)delegate_;
}

// Returns the number of lines in scrollback plus screen height.
- (int)numberOfLines {
    return _state.numberOfLines;
}

- (int)width {
    return _state.currentGrid.size.width;
}

- (int)height {
    return _state.currentGrid.size.height;
}

- (int)cursorX {
    return _state.cursorX;
}

- (int)cursorY {
    return _state.cursorY;
}

- (void)enumerateLinesInRange:(NSRange)range block:(void (^)(int, ScreenCharArray *, iTermImmutableMetadata, BOOL *))block {
    [_state enumerateLinesInRange:range block:block];
}

- (ScreenCharArray *)screenCharArrayForLine:(int)line {
    return [_state screenCharArrayForLine:line];
}

- (ScreenCharArray *)screenCharArrayIgnoringLineAttributeForLine:(int)line {
    return [_state screenCharArrayIgnoringLineAttributeForLine:line];
}

- (iTermRowContentIdentity)contentIdentityForLine:(int)line {
    return [_state contentIdentityForLine:line];
}

- (ScreenCharArray *)screenCharArrayForLine:(int)line
                            contentIdentity:(out iTermRowContentIdentity *)identity {
    return [_state screenCharArrayForLine:line contentIdentity:identity];
}

- (NSDate *)dateForLine:(int)line {
    return [_state dateForLine:line];
}

- (ScreenCharArray *)screenCharArrayAtScreenIndex:(int)index {
    return [_state screenCharArrayAtScreenIndex:index];
}

- (id)fetchLine:(int)line block:(id (^ NS_NOESCAPE)(ScreenCharArray *))block {
    return [_state fetchLine:line block:block];
}

- (iTermImmutableMetadata)metadataOnLine:(int)lineNumber {
    return [_state metadataOnLine:lineNumber];
}

- (BOOL)isFirstLineOfBlock:(int)lineNumber {
    return [_state isFirstLineOfBlock:lineNumber];
}

- (iTermImmutableMetadata)metadataAtScreenIndex:(int)index {
    return [_state.currentGrid immutableMetadataAtLineNumber:index];
}

- (id<iTermExternalAttributeIndexReading>)externalAttributeIndexForLine:(int)y {
    return [_state externalAttributeIndexForLine:y];
}

// theIndex = 0 for first line in history; for sufficiently large values, it pulls from the current
// grid.
// `buffer` must be width+1 cells large. The extra one holds the continuation mark.
- (const screen_char_t *)getLineAtIndex:(int)theIndex withBuffer:(screen_char_t*)buffer {
    return [_state getLineAtIndex:theIndex withBuffer:buffer];
}

- (NSArray<ScreenCharArray *> *)gridLinesInRange:(const NSRange)range {
    const int width = _state.currentGrid.size.width;
    const int numLinesInLineBuffer = [_state.linebuffer numLinesWithWidth:width];
    NSMutableArray<ScreenCharArray *> *result = [NSMutableArray array];
    for (NSInteger i = range.location; i < NSMaxRange(range); i++) {
        const screen_char_t *line = [_state.currentGrid immutableScreenCharsAtLineNumber:i - numLinesInLineBuffer];
        ScreenCharArray *array = [[[ScreenCharArray alloc] initWithLine:line
                                                                 length:width
                                                           continuation:line[width]] autorelease];
        [result addObject:array];
    }
    return result;
}

- (NSArray<ScreenCharArray *> *)historyLinesInRange:(const NSRange)range {
    return [_state.linebuffer wrappedLinesFromIndex:range.location width:_state.currentGrid.size.width count:range.length];
}

- (NSArray<ScreenCharArray *> *)linesInRange:(NSRange)range {
    const int numLinesInLineBuffer = [_state.linebuffer numLinesWithWidth:_state.currentGrid.size.width];
    const NSRange gridRange = NSMakeRange(numLinesInLineBuffer, _state.currentGrid.size.height);
    const NSRange historyRange = NSMakeRange(0, numLinesInLineBuffer);
    const NSRange rangeForGrid = NSIntersectionRange(range, gridRange);

    NSArray<ScreenCharArray *> *gridLines = nil;
    if (rangeForGrid.length > 0) {
        gridLines = [self gridLinesInRange:rangeForGrid];
    } else {
        gridLines = @[];
    }
    const NSRange rangeForHistory = NSIntersectionRange(range, historyRange);
    NSArray<ScreenCharArray *> *historyLines = nil;
    if (rangeForHistory.length > 0) {
        historyLines = [self historyLinesInRange:rangeForHistory];
    } else {
        historyLines = @[];
    }

    return [historyLines arrayByAddingObjectsFromArray:gridLines];
}

- (int)numberOfScrollbackLines {
    return _state.numberOfScrollbackLines;
}

- (long long)absLineNumberOfLastLineInLineBuffer {
    const int lengthOfLastLine = [_state.linebuffer numberOfWrappedLinesAtPartialEndforWidth:self.width];
    return self.numberOfScrollbackLines - lengthOfLastLine + self.totalScrollbackOverflow;
}

- (int)scrollbackOverflow {
    return _state.scrollbackOverflow;
}

- (long long)totalScrollbackOverflow {
    return _state.cumulativeScrollbackOverflow;
}

- (long long)absoluteLineNumberOfCursor
{
    return _state.cumulativeScrollbackOverflow + _state.numberOfLines - _state.height + _state.currentGrid.cursorY;
}

- (int)lineNumberOfCursor {
    return _state.lineNumberOfCursor;
}

- (NSString *)debugString {
    return [_state.currentGrid debugString];
}

- (NSString *)compactLineDumpWithHistory {
    NSMutableString *string = [NSMutableString stringWithString:[_state.linebuffer compactLineDumpWithWidth:_state.width
                                                                                       andContinuationMarks:NO]];
    if ([string length]) {
        [string appendString:@"\n"];
    }
    [string appendString:[_state.currentGrid compactLineDump]];
    return string;
}

- (NSString *)compactLineDumpWithDividedHistoryAndContinuationMarks {
    NSMutableString *string = [NSMutableString stringWithString:[_state.linebuffer compactLineDumpWithWidth:_state.width
                                                                                       andContinuationMarks:YES]];
    if ([string length]) {
        [string appendString:@"\n--\n"];
    }
    [string appendString:[_state.currentGrid compactLineDumpWithContinuationMarks]];
    return string;
}

- (NSString *)compactLineDumpWithHistoryAndContinuationMarks {
    NSMutableString *string = [NSMutableString stringWithString:[_state.linebuffer compactLineDumpWithWidth:_state.width
                                                                                       andContinuationMarks:YES]];
    if ([string length]) {
        [string appendString:@"\n"];
    }
    [string appendString:[_state.currentGrid compactLineDumpWithContinuationMarks]];
    return string;
}

- (NSString *)compactLineDumpWithContinuationMarks {
    return [_state.currentGrid compactLineDumpWithContinuationMarks];
}

- (NSString *)compactLineDumpWithHistoryAndContinuationMarksAndLineNumbers {
    return [_state compactLineDumpWithHistoryAndContinuationMarksAndLineNumbers];
}


- (NSString *)compactLineDump {
    return [_state.currentGrid compactLineDump];
}

- (id<VT100GridReading>)currentGrid {
    return _state.currentGrid;
}

- (BOOL)isAllDirty {
    return _state.currentGrid.isAllDirty;
}

- (void)setRangeOfCharsAnimated:(NSRange)range onLine:(int)line {
    // TODO: Store range
    [_animatedLines addIndex:line];
}

- (void)resetAnimatedLines {
    [_animatedLines removeAllIndexes];
}

- (BOOL)isDirtyAtX:(int)x Y:(int)y {
    return [_state.currentGrid isCharDirtyAt:VT100GridCoordMake(x, y)];
}

- (NSIndexSet *)dirtyIndexesOnLine:(int)line {
    return [_state.currentGrid dirtyIndexesOnLine:line];
}

- (void)saveToDvr:(NSIndexSet *)cleanLines {
    if (!dvr_) {
        return;
    }

    DVRFrameInfo info;
    info.cursorX = _state.currentGrid.cursorX;
    info.cursorY = _state.currentGrid.cursorY;
    info.height = _state.currentGrid.size.height;
    info.width = _state.currentGrid.size.width;

    // DVR lengths are ints. A huge grid (a browser session's 1x1 cells in a pane tens of
    // thousands of points across) would overflow one and fail an assertion in the encoder.
    // Frames that big are skipped, like any frame too large for the buffer.
    const long long length = (long long)sizeof(screen_char_t) * (info.width + 1) * info.height;
    if (length > INT_MAX) {
        DLog(@"Not saving %@x%@ frame to DVR: %@ bytes", @(info.width), @(info.height), @(length));
        return;
    }
    [dvr_ appendFrame:[_state.currentGrid orderedLines]
               length:(int)length
             metadata:[_state.currentGrid metadataArray]
           cleanLines:cleanLines
                 info:&info];
}

- (BOOL)shouldSendContentsChangedNotification {
    return [delegate_ screenShouldSendContentsChangedNotification];
}

- (VT100GridRange)dirtyRangeForLine:(int)y {
    return [_state.currentGrid dirtyRangeForLine:y];
}

- (NSDate *)timestampForLine:(int)y {
    int numLinesInLineBuffer = [_state.linebuffer numLinesWithWidth:_state.currentGrid.size.width];
    NSTimeInterval interval;
    if (y >= numLinesInLineBuffer) {
        interval = [_state.currentGrid timestampForLine:y - numLinesInLineBuffer];
    } else {
        interval = [_state.linebuffer metadataForLineNumber:y width:_state.currentGrid.size.width].timestamp;
    }
    return [NSDate dateWithTimeIntervalSinceReferenceDate:interval];
}

- (VT100GridCoord)predecessorOfCoord:(VT100GridCoord)coord {
    coord.x--;
    while (coord.x < 0) {
        coord.x += _state.width;
        coord.y--;
        if (coord.y < 0) {
            coord.y = 0;
            return coord;
        }
    }
    return coord;
}

- (id)objectOnOrBeforeLine:(int)line ofClass:(Class)cls {
    return [_state objectOnOrBeforeLine:line ofClass:cls];
}

- (id<VT100RemoteHostReading>)remoteHostOnLine:(int)line {
    return [_state remoteHostOnLine:line];
}

- (SCPPath *)scpPathForFile:(NSString *)filename onLine:(int)line {
    DLog(@"Figuring out path for %@ on line %d", filename, line);
    id<VT100RemoteHostReading> remoteHost = [self remoteHostOnLine:line];
    DLog(@"Remote host is %@", remoteHost);
    if (!remoteHost.username || !remoteHost.hostname) {
        DLog(@"nil username or hostname; return nil");
        return nil;
    }
    if (remoteHost.isLocalhost) {
        DLog(@"Is localhost; return nil");
        return nil;
    }
    NSString *workingDirectory = [self workingDirectoryOnLine:line];
    if (!workingDirectory) {
        DLog(@"No working directory; return nil");
        return nil;
    }
    NSString *path;
    if ([filename hasPrefix:@"/"] || [filename hasPrefix:@"~"]) {
        DLog(@"Filename is absolute path or home directory, so that's easy");
        path = filename;
    } else {
        DLog(@"Use working directory of %@", workingDirectory);
        path = [workingDirectory stringByAppendingPathComponent:filename];
    }
    DLog(@"path=%@", path);
    SCPPath *scpPath = [[[SCPPath alloc] init] autorelease];
    scpPath.path = path;
    scpPath.hostname = remoteHost.hostname;
    scpPath.username = remoteHost.username;
    return scpPath;
}

- (NSString *)workingDirectoryOnLine:(int)line {
    return [_state workingDirectoryOnLine:line];
}

- (void)removeAnnotation:(id<PTYAnnotationReading>)annotation {
    PTYAnnotation *progenitor = (PTYAnnotation *)annotation.progenitor;
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState removeAnnotation:progenitor];
    }];
}

- (void)setState:(BOOL)state
ofCapturedOutput:(id<CapturedOutputReading>)capturedOutput
          inMark:(id<VT100ScreenMarkReading>)mark {
    id<VT100ScreenMarkReading> progenitor = (id<VT100ScreenMarkReading>)[(iTermMark *)mark progenitor];
    if (!progenitor) {
        return;
    }
    // Optimistically set the main-thread copy so the UI updates now. The mutation sets it again
    // when it replays.
    ((CapturedOutput *)capturedOutput).state = state;
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState setState:state ofCapturedOutput:capturedOutput inMark:progenitor];
    }];
}

- (void)setStringValueOfAnnotation:(id<PTYAnnotationReading>)annotation to:(NSString *)stringValue {
    id<PTYAnnotationReading> progenitor = annotation.progenitor;
    if (!progenitor) {
        return;
    }
    DLog(@"Optimistically set main-thread copy of %@ to %@", annotation, stringValue);
    // Optimistically set it in the doppelganger. This will be overwritten at the next sync.
    ((PTYAnnotation *)annotation).stringValue = stringValue;
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState setStringValueOfAnnotation:progenitor to:stringValue];
    }];
}

- (BOOL)markIsValid:(iTermMark *)mark {
    return [_state.intervalTree containsObject:mark];
}

- (VT100GridCoordRange)coordRangeOfAnnotation:(id<IntervalTreeImmutableObject>)note {
    return [_state coordRangeForInterval:note.entry.interval];
}

- (VT100GridCoordRange)coordRangeOfPorthole:(id<Porthole>)porthole {
    id<PortholeMarkReading> mark = [[PortholeRegistry instance] markForKey:porthole.uniqueIdentifier];
    if (!mark) {
        return VT100GridCoordRangeInvalid;
    }
    if (!mark.entry.interval) {
        return VT100GridCoordRangeInvalid;
    }
    return [_state coordRangeForInterval:mark.entry.interval];
}

- (VT100ScreenProgress)progress {
    return _state.progress;
}

- (BOOL)isAtCommandPrompt {
    id<VT100ScreenMarkReading> mark = [self screenMarkAtOrBeforeAbsLine:self.numberOfLines + _state.totalScrollbackOverflow + 1];
    if (!mark) {
        DLog(@"No preceding mark");
        return NO;
    }
    const VT100GridAbsCoordRange zero = VT100GridAbsCoordRangeMake(0, 0, 0, 0);
    const BOOL runningCommand = VT100GridAbsCoordRangeEquals(_state.currentPromptRange, zero);
    return !runningCommand;
}

- (iTermOffscreenCommandLine *)offscreenCommandLineBefore:(int)line {
    DLog(@"offscreenCommandLineBefore:%@ numberOfScrollbackLines=%@ terminalSoftAlternateScreenMode=%@",
         @(line), @(_state.numberOfScrollbackLines), @(_state.terminalSoftAlternateScreenMode));
    if (line >= _state.numberOfScrollbackLines && _state.terminalSoftAlternateScreenMode) {
        return nil;
    }
    id<VT100ScreenMarkReading> mark = [self screenMarkAtOrBeforeAbsLine:line + _state.totalScrollbackOverflow];
    DLog(@"mark=%@ hasCode=%@", mark, @(mark.hasCode));
    if (!mark) {
        return nil;
    }
    if (!mark.hasCode && ![self.delegate screenOffscreenCommandLineShouldBeVisibleForCurrentCommand]) {
        return nil;
    }
    const long long absLine = mark.commandRange.start.y;
    DLog(@"absLine=%@ totalScrollbackOverflow=%@ numberOfScrollbackLines=%@",
         @(absLine), @(_state.totalScrollbackOverflow), @(_state.numberOfScrollbackLines));
    if (absLine >= _state.totalScrollbackOverflow + _state.numberOfScrollbackLines) {
        return nil;
    }
    if (absLine < _state.totalScrollbackOverflow) {
        return nil;
    }
    if (absLine - _state.totalScrollbackOverflow == line) {
        return nil;
    }
    const VT100GridCoordRange range = [self rangeOfOutputForCommandMark:mark];
    DLog(@"range=%@", VT100GridCoordRangeDescription(range));
    if (VT100GridCoordRangeHeight(range) <= 3) {
        // The UI will cover up the command output so it's counterproductive to show it.
        return nil;
    }
    const int commandLineNumber = absLine - _state.totalScrollbackOverflow;
    ScreenCharArray *sca = [_state screenCharArrayForLine:commandLineNumber];
    if (sca.lengthExcludingTrailingWhitespaceAndNulls == 0) {
        DLog(@"Empty offscreen command line at absY=%@", @(commandLineNumber));
        return nil;
    }
    NSDate *date = nil;
    const NSTimeInterval timestamp = [_state metadataOnLine:commandLineNumber].timestamp;
    if (timestamp) {
        date = [NSDate dateWithTimeIntervalSinceReferenceDate:timestamp];
    }
    DLog(@"commandLineNumber=%@ sca=%@ date=%@", @(commandLineNumber), sca, date);
    return [[[iTermOffscreenCommandLine alloc] initWithCharacters:sca
                                               absoluteLineNumber:absLine
                                                             date:date
                                                             mark:mark] autorelease];
}

- (NSArray<iTermTerminalButtonPlace *> *)buttonsInRange:(VT100GridRange)range {
    return [_state buttonsInRange:range];
}

- (VT100GridCoordRange)rangeOfBlockWithID:(NSString *)blockID {
    return [_state rangeOfBlockWithID:blockID];
}

- (NSArray<iTermKittyImageDraw *> *)kittyImageDraws {
    return [_state kittyImageDraws];
}

- (iTermKittyLineSet *)kittyPlaceholderLinesOfHiddenScreen {
    return [_state kittyPlaceholderLinesOfHiddenScreen];
}

- (NSInteger)numberOfCellsUsedInRange:(VT100GridRange)range {
    VT100GridRange historyRange;
    VT100GridRange screenRange;

    const NSInteger numberOfScrollbackLines = self.numberOfScrollbackLines;
    if (range.location < numberOfScrollbackLines) {
        historyRange.location = range.location;
        historyRange.length = MIN(range.length, numberOfScrollbackLines - range.location);

        screenRange.location = 0;
        screenRange.length = range.length - historyRange.length;
    } else {
        historyRange = VT100GridRangeMake(0, 0);

        screenRange.location = range.location - numberOfScrollbackLines;
        screenRange.length = range.length;
    }

    return ([_state.linebuffer numberOfCellsUsedInWrappedLineRange:historyRange width:self.width] +
            [self.currentGrid numberOfCellsUsedInRange:screenRange]);
}

- (NSInteger)numberOfRawLinesInRange:(VT100GridRange)range {
    LineBuffer *temp = [_state.linebuffer copy];
    [temp seal];
    [_state.currentGrid appendLines:_state.currentGrid.size.height
                       toLineBuffer:temp];
    return [temp numberOfUnwrappedLinesInRange:range width:_state.width];
}

- (NSArray *)charactersWithNotesOnLine:(int)line {
    NSMutableArray *result = [NSMutableArray array];
    Interval *interval = [_state intervalForGridCoordRange:VT100GridCoordRangeMake(0,
                                                                                   line,
                                                                                   0,
                                                                                   line + 1)];
    NSArray *objects = [_state.intervalTree objectsInInterval:interval];
    for (id<IntervalTreeObject> object in objects) {
        if ([object isKindOfClass:[PTYAnnotation class]]) {
            VT100GridCoordRange range = [_state coordRangeForInterval:object.entry.interval];
            VT100GridRange gridRange;
            if (range.start.y < line) {
                gridRange.location = 0;
            } else {
                gridRange.location = range.start.x;
            }
            if (range.end.y > line) {
                gridRange.length = _state.width + 1 - gridRange.location;
            } else {
                gridRange.length = range.end.x - gridRange.location;
            }
            [result addObject:[NSValue valueWithGridRange:gridRange]];
        }
    }
    return result;
}

- (NSArray<id<PTYAnnotationReading>> *)annotationsInRange:(VT100GridCoordRange)range {
    Interval *interval = [_state intervalForGridCoordRange:range];
    NSArray *objects = [_state.intervalTree objectsInInterval:interval];
    NSMutableArray<id<PTYAnnotationReading>> *notes = [NSMutableArray array];
    for (id<IntervalTreeObject> o in objects) {
        if ([o isKindOfClass:[PTYAnnotation class]]) {
            [notes addObject:(id<PTYAnnotationReading>)o];
        }
    }
    return notes;
}

- (id<VT100ScreenMarkReading>)lastPromptMark {
    return [_state lastPromptMark];
}

- (id<VT100ScreenMarkReading>)lastScreenMark {
    return [_state lastScreenMark];
}

- (id<VT100ScreenMarkReading>)firstPromptMark {
    return [_state firstPromptMark];
}

- (id<VT100ScreenMarkReading>)firstScreenMark {
    return [_state firstScreenMark];
}

- (id<VT100ScreenMarkReading>)promptMarkWithGUID:(NSString *)guid {
    NSEnumerator *enumerator = [_state.intervalTree reverseLimitEnumerator];
    NSArray *objects = [enumerator nextObject];
    while (objects) {
        for (id obj in objects) {
            id<VT100ScreenMarkReading> screenMark = [VT100ScreenMark castFrom:obj];
            if (!screenMark) {
                continue;
            }
            if (!screenMark.isPrompt) {
                continue;
            }
            if ([screenMark.guid isEqualToString:guid]) {
                return screenMark;
            }
        }
        objects = [enumerator nextObject];
    }
    return nil;
}

- (id<VT100ScreenMarkReading>)namedMarkWithGUID:(NSString *)guid {
    for (id<VT100ScreenMarkReading> mark in _state.namedMarks.strongObjects) {
        if ([mark.guid isEqualToString:guid]) {
            return mark;
        }
    }
    return nil;
}

- (void)enumerateObservableMarks:(void (^ NS_NOESCAPE)(iTermIntervalTreeObjectType, NSInteger, id<IntervalTreeObject>))block {
    const NSInteger overflow = _state.cumulativeScrollbackOverflow;
    for (NSArray *objects in _state.intervalTree.forwardLimitEnumerator) {
        for (id<IntervalTreeObject> obj in objects) {
            const iTermIntervalTreeObjectType type = iTermIntervalTreeObjectTypeForObject(obj);
            if (type == iTermIntervalTreeObjectTypeUnknown) {
                continue;
            }
            NSInteger line = [_state coordRangeForInterval:obj.entry.interval].start.y + overflow;
            block(type, line, obj);
        }
    }
}

- (void)enumeratePromptsFrom:(NSString *)maybeFirst
                          to:(NSString *)maybeLast
                       block:(void (^ NS_NOESCAPE)(id<VT100ScreenMarkReading> mark))block {
    NSEnumerator *enumerator = [_state.intervalTree forwardLimitEnumerator];
    NSArray *objects = [enumerator nextObject];
    BOOL foundFirst = (maybeFirst == nil);
    while (objects) {
        for (id obj in objects) {
            id<VT100ScreenMarkReading> screenMark = [VT100ScreenMark castFrom:obj];
            if (!screenMark) {
                continue;
            }
            if (!screenMark.isPrompt) {
                continue;
            }
            if (!foundFirst) {
                if (![screenMark.guid isEqualToString:maybeFirst]) {
                    continue;
                }
                foundFirst = YES;
            }
            block(screenMark);
            if (maybeLast && [screenMark.guid isEqualToString:maybeLast]) {
                return;
            }
        }
        objects = [enumerator nextObject];
    }
}

- (void)enumeratePromptsBackward:(void (^ NS_NOESCAPE)(id<VT100ScreenMarkReading> mark, BOOL *stop))block {
    NSEnumerator *enumerator = [_state.intervalTree reverseLimitEnumerator];
    NSArray *objects = [enumerator nextObject];
    while (objects) {
        // reverseLimitEnumerator yields groups newest-first, but within a group
        // the objects are in forward (oldest-first) order, so reverse each group
        // to honor the newest-first contract when a limit group holds a tie.
        for (id obj in [objects reverseObjectEnumerator]) {
            id<VT100ScreenMarkReading> screenMark = [VT100ScreenMark castFrom:obj];
            if (!screenMark) {
                continue;
            }
            if (!screenMark.isPrompt) {
                continue;
            }
            BOOL stop = NO;
            block(screenMark, &stop);
            if (stop) {
                return;
            }
        }
        objects = [enumerator nextObject];
    }
}

- (void)enumeratePortholes:(void (^ NS_NOESCAPE)(id<PortholeMarkReading> mark))block {
    for (NSArray<id<IntervalTreeImmutableObject>> *objects in _state.intervalTree.forwardLimitEnumerator) {
        for (id<IntervalTreeImmutableObject> object in objects) {
            PortholeMark *mark = [PortholeMark castFrom:object];
            if (!mark) {
                continue;
            }
            block(mark);
        }
    }
}

- (void)clearToLastMark {
    [self.delegate screenEnsureDefaultMode];
    const long long overflow = self.totalScrollbackOverflow;
    const int cursorLine = self.currentGrid.cursor.y + _state.numberOfScrollbackLines;
    id<VT100ScreenMarkReading> lastMark = [self lastMarkPassingTest:^BOOL(__kindof id<IntervalTreeObject> obj) {
        if (![obj isKindOfClass:[VT100ScreenMark class]]) {
            return NO;
        }
        id<VT100ScreenMarkReading> mark = obj;
        const VT100GridCoord intervalStart = [_state coordRangeForInterval:mark.entry.interval].start;
        if (intervalStart.y >= _state.numberOfScrollbackLines + self.currentGrid.cursor.y) {
            return NO;
        }
        // Found a screen mark above the cursor.
        const VT100GridAbsCoord cursorAbsCoord = VT100GridAbsCoordFromCoord(intervalStart,
                                                                            self.totalScrollbackOverflow);
        if (VT100GridAbsCoordRangeContainsAbsCoord(_state.currentPromptRange, cursorAbsCoord)) {
            // Mark is within the current command's range.
            return NO;
        }
        return YES;
    }];
    long long line = overflow;
    if (lastMark) {
        const VT100GridCoordRange range = [_state coordRangeForInterval:lastMark.entry.interval];
        line = overflow + range.end.y;
        if (range.end.y != cursorLine - 1) {
            // Unless we're erasing exactly the line above the cursor, preserve the line with the mark.
            line += 1;
        }
    }
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState clearFromAbsoluteLineToEnd:line];
    }];
}

- (id<VT100ScreenMarkReading>)lastMark {
    return [self lastMarkMustBePrompt:NO class:[VT100ScreenMark class]];
}

- (id<VT100RemoteHostReading>)lastRemoteHost {
    return [_state lastRemoteHost];
}

- (id)lastMarkMustBePrompt:(BOOL)wantPrompt class:(Class)theClass {
    return [_state lastMarkMustBePrompt:wantPrompt class:theClass];
}

- (__kindof id<IntervalTreeObject>)lastMarkPassingTest:(BOOL (^)(__kindof id<IntervalTreeObject>))block {
    NSEnumerator *enumerator = [_state.intervalTree reverseLimitEnumerator];
    NSArray *objects = [enumerator nextObject];
    while (objects) {
        for (id obj in objects) {
            if (block(obj)) {
                return obj;
            }
        }
        objects = [enumerator nextObject];
    }
    return nil;
}

- (id<iTermMark>)drawableMarkOnLine:(int)line {
    return [_state drawableMarkOnLine:line];
}

- (id<VT100ScreenMarkReading>)screenMarkOnLine:(int)line {
    return [_state screenMarkOnLine:line];
}

- (void)pauseAtNextPrompt:(void (^)(void))paused {
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState pauseAtNextPrompt:paused];
    }];
}

// TODO: This is mighty similar to -[VT100ScreenState rangeOfOutputForCommandMark:] and is implemented quite differently!
- (VT100GridAbsCoordRange)rangeOfCommandAndOutputForMark:(id<VT100ScreenMarkReading>)mark
                                  includeSucessorDivider:(BOOL)includeSucessorDivider {
    VT100GridAbsCoordRange range;
    range.start = [self absCoordRangeForInterval:mark.entry.interval].start;

    id<VT100ScreenMarkReading> successor = [_state nextNonDescendantPromptMarkAfter:mark];
    if (successor) {
        range.end = [self absCoordRangeForInterval:successor.entry.interval].start;
        range.end.y -= 1;
        if (successor.lineStyle && !includeSucessorDivider) {
            range.end.y -= 1;
        }
        if (range.end.y < range.start.y) {
            range.end.y = range.start.y;
        }
    } else {
        range.end = VT100GridAbsCoordMake(self.width - 1, self.numberOfLines + self.totalScrollbackOverflow);
    }
    return range;
}

- (id<VT100ScreenMarkReading>)commandMarkAt:(VT100GridCoord)coord 
                            mustHaveCommand:(BOOL)mustHaveCommand
                                      range:(out VT100GridWindowedRange *)range {
    return [_state commandMarkAt:coord
                 mustHaveCommand:mustHaveCommand
                           range:range];
}

- (id<iTermPathMarkReading>)pathMarkAt:(VT100GridCoord)coord {
    return [_state pathMarkAt:coord];
}

- (id<VT100ScreenMarkReading>)commandMarkAtOrBeforeLine:(int)line {
    return [_state commandMarkAtOrBeforeLine:line];
}

- (id<VT100ScreenMarkReading>)screenMarkAfterScreenMark:(id<VT100ScreenMarkReading>)predecessor {
    return [_state screenMarkAfterScreenMark:predecessor];
}

- (id<VT100ScreenMarkReading>)promptMarkAfterScreenMark:(id<VT100ScreenMarkReading>)predecessor {
    return [_state promptMarkAfterScreenMark:predecessor];
}

- (id<VT100ScreenMarkReading>)firstCommandMarkWithCommandInRange:(NSRange)absLineRange {
    return [_state firstCommandMarkWithCommandInRange:absLineRange];
}

- (id<VT100ScreenMarkReading>)lastCommandMarkWithCommandInRange:(NSRange)absLineRange {
    return [_state lastCommandMarkWithCommandInRange:absLineRange];
}

- (id<VT100ScreenMarkReading>)screenMarkBeforeScreenMark:(id<VT100ScreenMarkReading>)predecessor {
    return [_state screenMarkBeforeScreenMark:predecessor];
}

- (void)removeNamedMark:(id<VT100ScreenMarkReading>)mark {
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState removeNamedMark:(VT100ScreenMark *)mark.progenitor];
    }];
}

- (NSArray<id<VT100ScreenMarkReading>> *)lastMarks {
    NSEnumerator *enumerator = [_state.intervalTree reverseLimitEnumerator];
    return [self firstMarkBelongingToAnyClassIn:@[ [VT100ScreenMark class] ]
                                usingEnumerator:enumerator];
}

- (NSArray<id<VT100ScreenMarkReading>> *)firstMarks {
    NSEnumerator *enumerator = [_state.intervalTree forwardLimitEnumerator];
    return [self firstMarkBelongingToAnyClassIn:@[ [VT100ScreenMark class] ]
                                usingEnumerator:enumerator];
}

- (NSArray<id<PTYAnnotationReading>> *)lastAnnotations {
    NSEnumerator *enumerator = [_state.intervalTree reverseLimitEnumerator];
    return [self firstMarkBelongingToAnyClassIn:@[ [PTYAnnotation class] ]
                                usingEnumerator:enumerator];
}

- (NSArray<id<PTYAnnotationReading>> *)firstAnnotations {
    NSEnumerator *enumerator = [_state.intervalTree forwardLimitEnumerator];
    return [self firstMarkBelongingToAnyClassIn:@[ [PTYAnnotation class] ]
                                usingEnumerator:enumerator];
}

- (NSArray *)firstMarkBelongingToAnyClassIn:(NSArray<Class> *)allowedClasses
                            usingEnumerator:(NSEnumerator *)enumerator {
    NSArray *objects;
    do {
        objects = [enumerator nextObject];
        objects = [objects objectsOfClasses:allowedClasses];
    } while (objects && !objects.count);
    return objects;
}

- (id<VT100ScreenMarkReading>)screenMarkAtOrBeforeAbsLine:(long long)absLine {
    Interval *interval = [_state intervalForGridAbsCoordRange:VT100GridAbsCoordRangeMake(0, absLine, 0, absLine)];
    return (id<VT100ScreenMarkReading>)[[_state.markCache findAtOrBeforeLocation:interval.location] it_objectPassingTest:^BOOL(id<iTermMark> element, NSUInteger index, BOOL *stop) {
        return [element isKindOfClass:[VT100ScreenMark class]];
    }];
}

- (id<VT100ScreenMarkReading>)screenMarkBeforeAbsLine:(long long)absLine {
    Interval *interval = [_state intervalForGridAbsCoordRange:VT100GridAbsCoordRangeMake(0, absLine, 0, absLine)];
    return (id<VT100ScreenMarkReading>)[[_state.markCache findBeforeLocation:interval.location] it_objectPassingTest:^BOOL(id<iTermMark> element, NSUInteger index, BOOL *stop) {
        return [element isKindOfClass:[VT100ScreenMark class]];
    }];
}

- (long long)lineNumberOfMarkBeforeAbsLine:(long long)absLine {
    id<VT100ScreenMarkReading> mark = [self screenMarkBeforeAbsLine:absLine];
    if (!mark) {
        return -1;
    }
    return [_state absCoordRangeForInterval:mark.entry.interval].start.y;
}

- (long long)lineNumberOfMarkAfterAbsLine:(long long)absLine {
    const long long overflow = self.totalScrollbackOverflow;
    const long long line = absLine - overflow;
    if (line < 0 || line > INT_MAX) {
        return -1;
    }
    Interval *interval = [_state intervalForGridCoordRange:VT100GridCoordRangeMake(0, line + 1, 0, line + 1)];
    NSEnumerator *enumerator = [_state.intervalTree forwardLimitEnumeratorAt:interval.limit];
    NSArray *objects = [enumerator nextObject];
    while (objects) {
        for (id object in objects) {
            if ([object isKindOfClass:[VT100ScreenMark class]]) {
                id<VT100ScreenMarkReading> mark = object;
                return overflow + [_state coordRangeForInterval:mark.entry.interval].end.y;
            }
        }
        objects = [enumerator nextObject];
    }
    return -1;
}

- (id<VT100ScreenMarkReading>)screenMarkBefore:(Interval *)location {
    return [[self marksOfAnyClassIn:@[ [VT100ScreenMark class] ] before:location] firstObject];
}

- (NSArray *)marksOfAnyClassIn:(NSArray<Class> *)allowedClasses
                        before:(Interval *)location {
    NSEnumerator *enumerator = [_state.intervalTree reverseLimitEnumeratorAt:location.limit];
    return [self firstObjectsFoundWithEnumerator:enumerator
                                    ofAnyClassIn:allowedClasses];
}

- (NSArray *)marksOfAnyClassIn:(NSArray<Class> *)allowedClasses
                         after:(Interval *)location {
    NSEnumerator *enumerator = [_state.intervalTree forwardLimitEnumeratorAt:location.limit];
    return [self firstObjectsFoundWithEnumerator:enumerator
                                    ofAnyClassIn:allowedClasses];
}

- (NSArray *)firstObjectsFoundWithEnumerator:(NSEnumerator *)enumerator
                                ofAnyClassIn:(NSArray<Class> *)allowedClasses {
    NSArray *objects;
    do {
        objects = [enumerator nextObject];
        objects = [objects objectsOfClasses:allowedClasses];
    } while (objects && !objects.count);
    return objects;
}

- (NSArray *)marksOrNotesBefore:(Interval *)location {
    NSArray<Class> *classes = @[ [PTYAnnotation class],
                                 [VT100ScreenMark class] ];
    return [self marksOfAnyClassIn:classes before:location];
}

- (NSArray *)marksOrNotesAfter:(Interval *)location {
    NSArray<Class> *classes = @[ [PTYAnnotation class],
                                 [VT100ScreenMark class] ];
    return [self marksOfAnyClassIn:classes after:location];
}

- (NSArray *)marksBefore:(Interval *)location {
    NSArray<Class> *classes = @[ [VT100ScreenMark class] ];
    return [self marksOfAnyClassIn:classes before:location];
}

- (NSArray *)marksAfter:(Interval *)location {
    NSArray<Class> *classes = @[ [VT100ScreenMark class] ];
    return [self marksOfAnyClassIn:classes after:location];
}

- (NSArray *)annotationsBefore:(Interval *)location {
    NSArray<Class> *classes = @[ [PTYAnnotation class] ];
    return [self marksOfAnyClassIn:classes before:location];
}

- (NSArray *)annotationsAfter:(Interval *)location {
    NSArray<Class> *classes = @[ [PTYAnnotation class] ];
    return [self marksOfAnyClassIn:classes after:location];
}

- (BOOL)containsMark:(id<iTermMark>)mark {
    for (id obj in [_state.intervalTree objectsInInterval:mark.entry.interval]) {
        if (obj == mark) {
            return YES;
        }
    }
    return NO;
}

- (VT100GridCoordRange)coordRangeForInterval:(Interval *)interval {
    return [_state coordRangeForInterval:interval];
}

- (Interval *)intervalForGridAbsCoordRange:(VT100GridAbsCoordRange)absCoordRange {
    return [_state intervalForGridAbsCoordRange:absCoordRange];
}

- (VT100GridAbsCoordRange)absCoordRangeForInterval:(Interval *)interval {
    return [_state absCoordRangeForInterval:interval];
}

- (VT100GridRange)lineNumberRangeOfInterval:(Interval *)interval {
    return [_state lineNumberRangeOfInterval:interval];
}

- (VT100GridCoordRange)textViewRangeOfOutputForCommandMark:(id<VT100ScreenMarkReading>)mark {
    return [self rangeOfOutputForCommandMark:mark];
}

- (VT100GridCoordRange)rangeOfOutputForCommandMark:(id<VT100ScreenMarkReading>)mark {
    return [_state rangeOfOutputForCommandMark:mark];
}

- (VT100GridRange)lineRangeOfOutputForCommandMark:(id<VT100ScreenMarkReading>)mark {
    return [self lineRangeOfOutputForCoordRange:[self rangeOfOutputForCommandMark:mark]];
}

- (VT100GridRange)lineRangeOfOutputForCoordRange:(VT100GridCoordRange)coordRange {
    return [_state lineRangeOfOutputForCoordRange:coordRange];
}

- (NSInteger)numberOfCellsUsedInOutputForCommandMark:(id<VT100ScreenMarkReading>)mark {
    const VT100GridCoordRange coordRange = [self rangeOfOutputForCommandMark:mark];
    const VT100GridRange lineRange = [self lineRangeOfOutputForCoordRange:coordRange];
    const NSInteger count = [self numberOfCellsUsedInRange:lineRange];
    if (lineRange.length == 0 || coordRange.end.x != 0) {
        return count;
    }
    const int lastLine = VT100GridRangeMax(lineRange);
    if (coordRange.end.y != lastLine + 1) {
        return count;
    }
    const NSInteger padding = [self numberOfPromptSPCellsOnLine:lastLine];
    DLog(@"Output for %@ has %@ cells including %@ of PROMPT_SP padding",
         mark, @(count), @(padding));
    return MAX(0, count - padding);
}

// When output does not end in a newline, zsh's PROMPT_SP writes its inverse
// eol mark (% or #) after it and then pads with spaces until the line wraps,
// so the next prompt begins on a new line. That leaves the output's last line
// soft-wrapped into the prompt's line, ending in the mark and the padding.
// Returns the number of those cells on |line|, or 0 if it does not look like
// that. Spaces before the mark belong to the output and are not included.
- (NSInteger)numberOfPromptSPCellsOnLine:(int)line {
    ScreenCharArray *sca = [self screenCharArrayForLine:line];
    if (sca.eol != EOL_SOFT) {
        return 0;
    }
    const screen_char_t *chars = sca.line;
    NSInteger result = 0;
    int i = sca.length - 1;
    // Skip the padding. Nulls are not counted as used cells, so they are
    // skipped without being included.
    while (i >= 0 && !chars[i].complexChar && !chars[i].image && (chars[i].code == ' ' || chars[i].code == 0)) {
        if (chars[i].code == ' ') {
            result += 1;
        }
        i -= 1;
    }
    if (i < 0) {
        return 0;
    }
    const screen_char_t c = chars[i];
    const BOOL isEOLMark = (c.inverse &&
                            !c.complexChar &&
                            !c.image &&
                            (c.code == '%' || c.code == '#'));
    if (!isEOLMark) {
        // Without the mark, the spaces could be the command's own output.
        return 0;
    }
    return result + 1;
}

- (iTermStringLine *)stringLineAsStringAtAbsoluteLineNumber:(long long)absoluteLineNumber
                                                   startPtr:(long long *)startAbsLineNumber {
    return [_state stringLineAsStringAtAbsoluteLineNumber:absoluteLineNumber startPtr:startAbsLineNumber];
}

#pragma mark - Private

- (BOOL)isAnyCharDirty {
    return [_state.currentGrid isAnyCharDirty];
}

// NSLog the screen contents for debugging.
- (void)dumpScreen {
    NSLog(@"%@", [self debugString]);
}

- (BOOL)useColumnScrollRegion {
    return _state.currentGrid.useScrollRegionCols;
}

- (void)blink {
    if ([_state.currentGrid isAnyCharDirty]) {
        [delegate_ screenNeedsRedraw];
    }
}

- (id<VT100ScreenMarkReading>)lastCommandMark {
    return [_state lastCommandMark];
}

- (id<VT100ScreenMarkReading>)penultimateCommandMark {
    return [_state penultimateCommandMark];
}

- (iTermAsyncFilter *)newAsyncFilterWithDestination:(id<iTermFilterDestination>)destination
                                              query:(NSString *)query
                                               mode:(iTermFindMode)mode
                                           refining:(iTermAsyncFilter *)refining
                                       absLineRange:(NSRange)absLineRange
                                           progress:(void (^)(double))progress {
    [self.delegate screenEnsureDefaultMode];
    return [[iTermAsyncFilter alloc] initWithQuery:query
                                        lineBuffer:_state.linebuffer
                                              grid:self.currentGrid
                                              mode:mode
                                       destination:destination
                                           cadence:1.0 / 60.0
                                          refining:refining
                                      absLineRange:absLineRange
                                cumulativeOverflow:_state.cumulativeScrollbackOverflow
                                          progress:progress];
}

// Deprecated
- (int)numberOfLinesDroppedWhenEncodingLegacyFormatWithEncoder:(id<iTermEncoderAdapter>)encoder
                                                intervalOffset:(long long *)intervalOffsetPtr {
    if (gDebugLogging) {
        DLog(@"Saving state with width=%@", @(_state.width));
        for (id<IntervalTreeObject> object in _state.intervalTree.allObjects) {
            if (![object isKindOfClass:[PTYAnnotation class]]) {
                continue;
            }
            DLog(@"Save note with coord range %@", VT100GridCoordRangeDescription([_state coordRangeForInterval:object.entry.interval]));
        }
    }
    return [_state numberOfLinesDroppedWhenEncodingContentsIncludingGrid:YES
                                                                 encoder:encoder
                                                          intervalOffset:intervalOffsetPtr
                                                               unlimited:NO];
}

- (int)numberOfLinesDroppedWhenEncodingModernFormatWithEncoder:(id<iTermEncoderAdapter>)encoder
                                                intervalOffset:(long long *)intervalOffsetPtr
                                                     unlimited:(BOOL)unlimited {
    __block int linesDropped = 0;
    [encoder encodeDictionaryWithKey:@"LineBuffer"
                          generation:iTermGenerationAlwaysEncode
                               block:^BOOL(id<iTermEncoderAdapter>  _Nonnull subencoder) {
        linesDropped = [_state numberOfLinesDroppedWhenEncodingContentsIncludingGrid:NO
                                                                             encoder:subencoder
                                                                      intervalOffset:intervalOffsetPtr
                                                                           unlimited:unlimited];
        return YES;
    }];
    // Gate the (large) grid cell data on the grid's content generation so an
    // unchanged grid is not rewritten on every save. See VT100Grid contentGeneration.
    // New keys (…V2): the pre-3.x nodes were AlwaysEncode; using a new key orphans
    // them on upgrade instead of colliding with the content-generation namespace.
    [encoder encodeDictionaryWithKey:@"PrimaryGridV2"
                          generation:_state.primaryGrid.contentGeneration
                               block:^BOOL(id<iTermEncoderAdapter>  _Nonnull subencoder) {
        [_state.primaryGrid encode:subencoder];
        return YES;
    }];
    if (_state.altGrid) {
        [encoder encodeDictionaryWithKey:@"AltGridV2"
                              generation:_state.altGrid.contentGeneration
                                   block:^BOOL(id<iTermEncoderAdapter>  _Nonnull subencoder) {
            [_state.altGrid encode:subencoder];
            return YES;
        }];
    }
    return linesDropped;
}

- (BOOL)encodeContents:(id<iTermEncoderAdapter>)encoder
          linesDropped:(int *)linesDroppedOut
             unlimited:(BOOL)unlimited {
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        // Interval tree
        long long capturedIntervalOffset;
        if ([iTermAdvancedSettingsModel useNewContentFormat]) {
            long long intervalOffset = 0;
            const int linesDroppedForBrevity = [self numberOfLinesDroppedWhenEncodingModernFormatWithEncoder:encoder
                                                                                              intervalOffset:&intervalOffset
                                                                                                   unlimited:unlimited];
            capturedIntervalOffset = intervalOffset;
            if (linesDroppedOut) {
                *linesDroppedOut = linesDroppedForBrevity;
            }
            // Positions are saved relative to the first saved line, as the interval tree's are.
            [mutableState encodeKittyGraphicsWithEncoder:encoder
                                              lineOffset:linesDroppedForBrevity + _state.cumulativeScrollbackOverflow];
        } else {
            long long intervalOffset = 0;
            const int linesDroppedForBrevity = [self numberOfLinesDroppedWhenEncodingLegacyFormatWithEncoder:encoder
                                                                                              intervalOffset:&intervalOffset];
            capturedIntervalOffset = intervalOffset;
            if (linesDroppedOut) {
                *linesDroppedOut = linesDroppedForBrevity;
            }
        }

        // Encode the mutation thread's interval trees. Each one's generation covers everything that
        // changes its encoding, which lets a save reuse an unchanged tree's record without visiting
        // its objects. Their objects change only while threads are joined, as they are now.
        IntervalTree *intervalTree = mutableState.mutableIntervalTree;
        IntervalTree *savedIntervalTree = mutableState.mutableSavedIntervalTree;
        if (capturedIntervalOffset != _lastIntervalTreeEncodingOffset) {
            // Saved intervals are relative to this offset, so the tree's encoding changed.
            _lastIntervalTreeEncodingOffset = capturedIntervalOffset;
            [intervalTree noteContentsChanged];
        }

        [encoder encodeDictionaryWithKey:kScreenStateKey
                              generation:iTermGenerationAlwaysEncode
                                   block:^BOOL(id<iTermEncoderAdapter>  _Nonnull encoder) {
            NSDictionary *dict =
            @{ kScreenStateTabStopsKey: [_state.tabStops allObjects] ?: @[],
               kScreenStateTerminalKey: _state.terminalState ?: @{},
               kScreenStateLineDrawingModeKey: @[ @([_state.charsetUsesLineDrawingMode containsObject:@0]),
                                                  @([_state.charsetUsesLineDrawingMode containsObject:@1]),
                                                  @([_state.charsetUsesLineDrawingMode containsObject:@2]),
                                                  @([_state.charsetUsesLineDrawingMode containsObject:@3]) ],
               kScreenStateCurrentGridIsPrimaryKey: @(_state.primaryGrid == _state.currentGrid),
               kScreenStateCommandStartXKey: @(_state.commandStartCoord.x),
               kScreenStateCommandStartYKey: @(_state.commandStartCoord.y),
               kScreenStateNextCommandOutputStartKey: [NSDictionary dictionaryWithGridAbsCoord:_state.startOfRunningCommandOutput],
               kScreenStateCursorVisibleKey: @(_state.cursorVisible),
               kScreenStateTrackCursorLineMovementKey: @(_state.trackCursorLineMovement),
               kScreenStateLastCommandOutputRangeKey: [NSDictionary dictionaryWithGridAbsCoordRange:_state.lastCommandOutputRange],
               kScreenStateShellIntegrationInstalledKey: @(_state.shellIntegrationInstalled),
               kScreenStateLastCommandMarkKey: _state.lastCommandMark.guid ?: [NSNull null],
               kScreenStatePrimaryGridStateKey: _state.primaryGrid.dictionaryValue ?: @{},
               kScreenStateAlternateGridStateKey: _state.altGrid.dictionaryValue ?: [NSNull null],
               kScreenStateProtectedMode: @(_state.protectedMode),
               kScreenStatePromptStateKey: _state.promptStateDictionary ?: [NSNull null],
               kScreenStateBlockStartAbsLineKey: _state.blockStartAbsLine ?: @{},
               kScreenStateProgressKey: @(_state.progress),
               // OSC 133 aid plumbing: persist the stack of currently-open
               // aids. We rebuild marksByAid from this on restore rather
               // than walking the tree for "endDate==nil" marks, which is
               // unreliable. Empty for shells that don't emit aid.
               kScreenStateOpenAidStackKey: _state.openAidStack ?: @[],
            };
            dict = [dict dictionaryByRemovingNullValues];
            [encoder mergeDictionary:dict];

            // Encode interval trees using graph encoding for efficient delta encoding of large marks
            [encoder encodeDictionaryWithKey:kScreenStateIntervalTreeKey
                                  generation:intervalTree.generation
                                       block:^BOOL(id<iTermEncoderAdapter> subencoder) {
                [intervalTree encodeWithEncoder:subencoder offset:capturedIntervalOffset];
                return YES;
            }];
#if BETA
            VT100ScreenAuditIntervalTreeSave(intervalTree, @"Interval tree", &_intervalTreeSaveAudit);
#endif
            if (savedIntervalTree.count > 0) {
                [encoder encodeDictionaryWithKey:kScreenStateSavedIntervalTreeKey
                                      generation:savedIntervalTree.generation
                                           block:^BOOL(id<iTermEncoderAdapter> subencoder) {
                    [savedIntervalTree encodeWithEncoder:subencoder offset:0];
                    return YES;
                }];
#if BETA
                VT100ScreenAuditIntervalTreeSave(savedIntervalTree, @"Saved interval tree", &_savedIntervalTreeSaveAudit);
#endif
            }
            return YES;
        }];
    }];
    return YES;
}

- (id<iTermTemporaryDoubleBufferedGridControllerReading>)temporaryDoubleBuffer {
    if ([delegate_ screenShouldReduceFlicker] ||
        _state.temporaryDoubleBuffer.appliesWithoutReduceFlicker) {
        return _state.temporaryDoubleBuffer;
    } else {
        return nil;
    }
}

- (iTermBidiDisplayInfo *)bidiInfoForLine:(int)line {
    return [_state bidiInfoForLine:line];
}

#pragma mark - Mutation Wrappers

- (void)performLightweightBlockWithJoinedThreads:(void (^ NS_NOESCAPE)(VT100ScreenMutableState *mutableState))block {
    DLog(@"begin");
    [_mutableState performLightweightBlockWithJoinedThreads:block];
}

// Like performBlockWithJoinedThreads:, but may also be called from inside one of this screen's
// unpaused side effects, where that method asserts. If already joined, the block runs right away.
//
// Why the other method forbids it: a normal join first runs every side effect still waiting in the
// queue, then runs its block against the newest state. A join made from inside a side effect can't
// do that (side effects don't nest, so the waiting ones stay queued until the current one returns),
// so its block runs before side effects that were queued earlier. Anything the block does on the
// main thread therefore happens ahead of them. The join itself also runs ahead of them: on the way
// out it syncs the main-thread copy to the newest state (screenRestoreState:), syncs expect, and may
// call screenUpdateDisplay:. The waiting side effects then run against that newer state.
//
// The rules for a block passed here:
// 1. It may change mutable state. For example, mutableState.echoProbeDelegate = delegate.
// 2. It may enqueue side effects. They go to the back of the queue and run in order. For example,
//    -[VT100ScreenMutableState setColor:forKey:] changes the mutation-queue color map and enqueues a
//    side effect that updates the main-thread copy.
// 3. It must not act on the main thread directly: no calls to the delegate, the session, views,
//    windows or other UI, and nothing that posts notifications or redraws. For example, calling
//    [delegate screenSetWindowTitle:] here could set a title that a waiting side effect then
//    overwrites with an older one. Enqueue a side effect instead.
// 4. It must not read mutableState.mainThreadCopy expecting it to reflect the waiting side effects.
//    They haven't run yet. (Reads through the screen see the shared mutable state during the block.)
//
// Callers today: setColorsFromDictionary:harmonize:, setColor:forKey: (AppKit can change the
// appearance during a side effect), and setEchoProbeDelegate: (broadcast password input, issue
// 11914).
- (void)performBlockWithJoinedThreadsReentrantSafe:(void (^ NS_NOESCAPE)(VT100Terminal *terminal,
                                                                         VT100ScreenMutableState *mutableState,
                                                                         id<VT100ScreenDelegate> delegate))block {
    DLog(@"%@", [NSThread callStackSymbols]);
    if (self.performingUnpausedSideEffect) {
        DLog(@"Joining from inside an unpaused side effect");
    }
    // The join can drop the last owner of this screen's session.
    [[self retain] autorelease];
    [_mutableState performBlockWithJoinedThreads:block];
    [self assertStateRestoredAfterJoin];
}

- (BOOL)performingUnpausedSideEffect {
    return _mutableState.performingSideEffect && !_mutableState.performingPausedSideEffect;
}

- (NSInteger)escapeSequenceColorGeneration {
    return _mutableState.escapeSequenceColorState.generation;
}

- (BOOL)hasPendingEscapeSequenceColorOperations {
    return _mutableState.escapeSequenceColorState.hasPendingOperations;
}

- (BOOL)takeDroppedEscapeSequenceColorOperations {
    return [_mutableState.escapeSequenceColorState takeDroppedOperations];
}

- (void)invalidateEscapeSequenceColorSnapshot {
    [_mutableState.escapeSequenceColorState invalidate];
}

// Once this screen's outermost join ends, the delegate must have switched the main-thread copy back
// from the shared state. Otherwise main keeps reading mutable state that its queue is changing.
- (void)assertStateRestoredAfterJoin {
    if (!_mutableState.performingJoinedBlock) {
        ITAssertWithMessage(_sharedStateCount == 0, @"Delegate did not restore state after a joined block");
    }
}

- (void)performBlockWithJoinedThreads:(void (^ NS_NOESCAPE)(VT100Terminal *terminal,
                                                            VT100ScreenMutableState *mutableState,
                                                            id<VT100ScreenDelegate> delegate))block {
    DLog(@"%@", [NSThread callStackSymbols]);
    // We don't want to allow joining inside a side-effect because the block would run ahead of
    // side-effects that were queued earlier and haven't run yet. See
    // performBlockWithJoinedThreadsReentrantSafe: for details.
    assert(!self.performingUnpausedSideEffect);
    // The join can drop the last owner of this screen's session.
    [[self retain] autorelease];
    [_mutableState performBlockWithJoinedThreads:block];
    [self assertStateRestoredAfterJoin];
}

- (void)mutateAsynchronously:(void (^)(VT100Terminal *terminal,
                                       VT100ScreenMutableState *mutableState,
                                       id<VT100ScreenDelegate> delegate))block {
    [self.delegate screenEnsureDefaultMode];
    [_mutableState performBlockAsynchronously:block];
}

- (void)mutateAsynchronouslyKeepingMode:(void (^)(VT100Terminal *terminal,
                                                  VT100ScreenMutableState *mutableState,
                                                  id<VT100ScreenDelegate> delegate))block {
    [_mutableState performBlockAsynchronously:block];
}

- (VT100ScreenState *)immutableState {
    return _state;
}

- (id<iTermResilientCoordinateDataSource>)resilientCoordinateDataSource {
    // _state is the main-thread VT100ScreenState wired as the main-thread
    // interval tree's RC pool data source (see -commonInit). Its rcGuid is the
    // mainThreadPoolGuid the resize / fold / clear broadcasts target.
    return (id<iTermResilientCoordinateDataSource>)_state;
}

- (BOOL)stateIsShared {
    return _sharedStateCount > 0;
}

- (VT100ScreenState *)switchToSharedState {
    ++_sharedStateCount;
    DLog(@"switch to shared state. count becomes %@", @(_sharedStateCount));
    VT100ScreenState *savedState = [_state autorelease];
    _state = [[_mutableState sanitizingAdapter] retain];
    return savedState;
}

- (void)restoreState:(VT100ScreenState *)state {
    --_sharedStateCount;
    DLog(@"restore state. count becomes %@", @(_sharedStateCount));
    [_state autorelease];
    _state = [state retain];
    BOOL resetDirty = NO;
    if (_forceMergeGrids) {
        DLog(@"merge grids");
        _forceMergeGrids = NO;
        resetDirty = _mutableState.currentGrid.isAnyCharDirty;
        [_mutableState.primaryGrid markAllCharsDirty:YES updateTimestamps:NO];
        [_mutableState.altGrid markAllCharsDirty:YES updateTimestamps:NO];
    }
    if ([_state mergeFrom:_mutableState]) {
        _syncedContentChangeCount += 1;
    }

    // This is important during resizing since the search buffer has to be kept in lockstep with the readonly line buffer.
    [self updateSearchBuffer:YES];
    //if (_searchBuffer) {
    //    assert([_searchBuffer isEqual:_state.linebuffer]);
    //}
    if (resetDirty) {
        DLog(@"reset dirty");
        // More cells in the mutable grid were marked dirty since the last refresh.
        [_state.currentGrid markAllCharsDirty:YES updateTimestamps:NO];
    }
}

- (VT100SyncResult)synchronizeWithConfig:(VT100MutableScreenConfiguration *)sourceConfig
                                  expect:(iTermExpect *)maybeExpect
                           checkTriggers:(VT100ScreenTriggerCheckType)checkTriggers
                           resetOverflow:(BOOL)resetOverflow
                            mutableState:(VT100ScreenMutableState *)mutableState {
    return [self synchronizeWithConfig:sourceConfig
                                expect:maybeExpect
                         checkTriggers:checkTriggers
                         resetOverflow:resetOverflow
                          mutableState:mutableState
                   afterApplyingConfig:nil];
}

- (VT100SyncResult)synchronizeWithConfig:(VT100MutableScreenConfiguration *)sourceConfig
                                  expect:(iTermExpect *)maybeExpect
                           checkTriggers:(VT100ScreenTriggerCheckType)checkTriggers
                           resetOverflow:(BOOL)resetOverflow
                            mutableState:(VT100ScreenMutableState *)mutableState
                     afterApplyingConfig:(void (^ NS_NOESCAPE)(VT100ScreenMutableState *mutableState))afterConfig {
    if (_sharedStateCount > 0) {
        DLog(@"Short-circuiting sync because there is shared state between threads.\n%@", [NSThread callStackSymbols]);
        return (VT100SyncResult) {
            .overflow = 0,
            .haveScrolled = mutableState.currentGrid.haveScrolled
        };
    }
    DLog(@"Begin %@", self);
    [self.delegate screenWillSynchronize];
    [mutableState willSynchronize];

    id<iTermUnpauser> unpauser = [_syncDistributor pause];

    switch (checkTriggers) {
        case VT100ScreenTriggerCheckTypeNone:
            break;
        case VT100ScreenTriggerCheckTypePartialLines:
            // It's ok for this to run before syncing; although it would be slightly sad for
            // self.config to have changed and this not to pick it up, it's not *wrong* because
            // there's an inherent race between changing config and applying it to input (which can
            // be resolved by using a paused side-effect).
            [mutableState performPeriodicTriggerCheck];
            break;
        case VT100ScreenTriggerCheckTypeFullLines:
            // This intentionally runs before updating VT100Screen.state because it's done prior
            // to changing profiles and we want to activate triggers on the old profile.
            [mutableState forceCheckTriggers];
            break;
    }
    if (sourceConfig.isDirty) {
        DLog(@"source config is dirty");
        // Prevents reentrant sync from setting config more than once.
        sourceConfig.isDirty = NO;
        mutableState.config = sourceConfig;
    }
    if (maybeExpect) {
        DLog(@"update expect");
        [mutableState updateExpectFrom:maybeExpect];
    }
    if (afterConfig) {
        afterConfig(mutableState);
    }
    const int overflow = [mutableState scrollbackOverflow];
    if (resetOverflow) {
        [mutableState resetScrollbackOverflow];
    }
    const BOOL namedMarksChanged = mutableState.namedMarksDirty;
    if (_state) {
        DLog(@"%@: merge state", self);
        const BOOL mutableStateLineBufferWasDirty = mutableState.linebuffer.dirty;
        if ([_state mergeFrom:mutableState]) {
            _syncedContentChangeCount += 1;
        }
        mutableState.namedMarksDirty = NO;

        [self updateSearchBuffer:mutableStateLineBufferWasDirty];
    } else {
        DLog(@"copy state");
        [_state autorelease];
        _state = [mutableState copy];
        _syncedContentChangeCount += 1;

        [_searchBuffer release];
        _searchBuffer = nil;
        if (_wantsSearchBuffer) {
            _searchBuffer = [_state.linebuffer copy];
            DLog(@"Initialize searchBuffer to fresh copy");
        } else {
            DLog(@"nil out searchBuffer");
        }
    }
    _wantsSearchBuffer = NO;
    [unpauser unpause];
    [self.delegate screenDidSynchronize];
    // Capture before -didSynchronize: clears it on the mutable grid. The
    // immutable _state.currentGrid is a deep copy whose _haveScrolled is never
    // propagated, so reading it there would always return NO.
    const BOOL haveScrolled = mutableState.currentGrid.haveScrolled;
    [mutableState didSynchronize:resetOverflow];
    DLog(@"%@: End overflow=%@ haveScrolled=%@", self, @(overflow), @(haveScrolled));
    return (VT100SyncResult) {
        .overflow = overflow,
        .haveScrolled = haveScrolled,
        .namedMarksChanged = namedMarksChanged
    };
}

- (NSString *)intervalTreeDump {
    return [_state.intervalTree debugString];
}

- (void)updateSearchBuffer:(BOOL)force {
    if (!_state) {
        return;
    }
    if (!_wantsSearchBuffer) {
        [_searchBuffer release];
        _searchBuffer = nil;
        DLog(@"nil out searchBuffer");
    } else if (!_searchBuffer) {
        _searchBuffer = [_state.linebuffer copy];
        //assert([_searchBuffer isEqual:_state.linebuffer]);
        DLog(@"Initialize searchBuffer to fresh copy");
    } else {
        if (force) {
            // forceMergeFrom: is necessary because _state.linebuffer will
            // not be marked dirty since it hasn't been mutated. Because it
            // has an old copy, the merge did mutate it but linebuffer
            // doesn't know that the copy will be merged so it doesn't get
            // marked dirty.
            [_searchBuffer forceMergeFrom:_state.linebuffer];
            //assert([_searchBuffer isEqual:_state.linebuffer]);
        } else {
            DLog(@"Line buffer wasn't dirty so leaving searchBuffer alone");
        }
    }
}

- (void)setTmuxInputBudget:(iTermByteBudget *)budget {
    // Atomic, and only read by the mutation queue when it hands tmux lines to main.
    _mutableState.tmuxInputBudget = budget;
}

- (void)injectData:(NSData *)data {
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState injectData:data];
    }];
}

// Warning: this is called on PTYTask's thread.
- (void)threadedReadTask:(char *)buffer length:(int)length {
    [self threadedReadTask:buffer length:length rawLogger:nil];
}

// Warning: this is called on PTYTask's thread.
- (void)threadedReadTask:(char *)buffer length:(int)length rawLogger:(nullable iTermLoggingHelper *)rawLogger {
    atomic_fetch_add_explicit(&_bytesReceived, length, memory_order_relaxed);
    [_mutableState threadedReadTask:buffer length:length rawLogger:rawLogger];
}

- (long long)bytesReceived {
    return atomic_load_explicit(&_bytesReceived, memory_order_relaxed);
}

- (BOOL)threadedHasTokenCapacity {
    return _mutableState.tokenExecutor.hasTokenCapacity;
}

- (void)threadedNotifyWhenTokenCapacityAvailableOnQueue:(dispatch_queue_t)queue block:(void (^)(void))block {
    [_mutableState.tokenExecutor notifyWhenTokenCapacityAvailableOnQueue:queue block:block];
}

- (void)threadedLogTokenStallAfter:(NSTimeInterval)seconds {
    [_mutableState.tokenExecutor logStallAfter:seconds];
}

- (long long)lastPromptLine {
    return _state.lastPromptLine;
}

- (void)setForegroundJobAncestorsForTriggerFiltering:(NSArray<NSString *> *)ancestors {
    [self.mutableState setForegroundJobAncestorsForTriggerFiltering:ancestors];
}

- (void)beginEchoProbeWithBackspace:(NSData *)backspace
                           password:(NSString *)password
                           delegate:(id<iTermEchoProbeDelegate>)echoProbeDelegate {
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                             VT100ScreenMutableState *mutableState,
                                             id<VT100ScreenDelegate> delegate) {
        mutableState.echoProbeDelegate = echoProbeDelegate;
        [mutableState.echoProbe beginProbeWithBackspace:backspace
                                               password:password];
    }];
}

- (void)sendPasswordInEchoProbe {
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                          VT100ScreenMutableState *mutableState,
                                          id<VT100ScreenDelegate> delegate) {
        [mutableState.echoProbe enterPassword];
    }];
}

- (void)setEchoProbeDelegate:(id<iTermEchoProbeDelegate>)echoProbeDelegate {
    [self performBlockWithJoinedThreadsReentrantSafe:^(VT100Terminal *terminal,
                                                       VT100ScreenMutableState *mutableState,
                                                       id<VT100ScreenDelegate> delegate) {
        mutableState.echoProbeDelegate = echoProbeDelegate;
    }];
}

- (void)resetEchoProbe {
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                             VT100ScreenMutableState *mutableState,
                                             id<VT100ScreenDelegate> delegate) {
        [mutableState.echoProbe reset];
    }];
}

- (BOOL)echoProbeIsActive {
    return _state.echoProbeIsActive;
}

- (long long)fakePromptDetectedAbsLine {
    return _state.fakePromptDetectedAbsLine;
}

- (void)clearBuffer {
    [self.delegate screenEnsureDefaultMode];
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState clearBufferWithoutTriggersSavingPrompt:YES];
    }];
}

- (void)restoreFromDictionary:(NSDictionary *)dictionary
     includeRestorationBanner:(BOOL)includeRestorationBanner
                   reattached:(BOOL)reattached
                    isArchive:(BOOL)isArchive
         largeContentProvider:(id<iTermLargeContentProvider>)largeContentProvider {
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                          VT100ScreenMutableState *mutableState,
                                          id<VT100ScreenDelegate> delegate) {
        [mutableState restoreFromDictionary:dictionary
                   includeRestorationBanner:includeRestorationBanner
                                 reattached:reattached
                                  isArchive:isArchive
                       largeContentProvider:largeContentProvider];
    }];
}

- (iTermSearchEngine *)searchEngine {
    return _searchEngine;
}

- (void)addNote:(PTYAnnotation *)note
        inRange:(VT100GridCoordRange)range
          focus:(BOOL)focus
        visible:(BOOL)visible {
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState addAnnotation:note inRange:range focus:focus visible:visible];
    }];
}

- (void)resetTimestamps {
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState.primaryGrid resetTimestamps];
        [mutableState.altGrid resetTimestamps];
    }];
}

- (NSDictionary<NSString *, NSString *> *)exfiltratedEnvironmentVariables:(NSArray<NSString *> *)names {
    NSMutableDictionary<NSString *, NSString *> *result = [NSMutableDictionary dictionary];
    [_state.exfiltratedEnvironment enumerateObjectsUsingBlock:^(iTermTuple<NSString *,NSString *> * _Nonnull tuple, NSUInteger idx, BOOL * _Nonnull stop) {
        if (!names || [names containsObject:tuple.firstObject]) {
            result[tuple.firstObject] = tuple.secondObject;
        }
    }];
    return result;
}

- (NSArray<id<VT100ScreenMarkReading>> *)namedMarks {
    return (NSArray<id<VT100ScreenMarkReading>> *)_state.namedMarks.strongObjects;
}

- (long long)startAbsLineForBlock:(NSString *)blockID {
    NSNumber *line = _state.blockStartAbsLine[blockID];
    if (!line) {
        return -1;
    }
    return line.longLongValue;
}

#pragma mark - Accessors

- (BOOL)terminalSoftAlternateScreenMode {
    return _state.terminalSoftAlternateScreenMode;
}

- (MouseMode)terminalMouseMode {
    return _state.terminalMouseMode;
}

- (NSStringEncoding)terminalEncoding {
    return _state.terminalEncoding;
}

- (BOOL)terminalSendReceiveMode {
    return _state.terminalSendReceiveMode;
}

- (VT100Output *)terminalOutput {
    return _state.terminalOutput;
}

- (BOOL)terminalAllowPasteBracketing {
    return _state.terminalAllowPasteBracketing;
}

- (BOOL)terminalBracketedPasteMode {
    return _state.terminalBracketedPasteMode;
}

- (NSArray<NSNumber *> *)terminalSendModifiers {
    return _state.terminalSendModifiers;
}

- (VT100TerminalKeyReportingFlags)terminalKeyReportingFlags {
    return _state.terminalKeyReportingFlags;
}

- (BOOL)terminalLiteralMode {
    return _state.terminalLiteralMode;
}

- (iTermEmulationLevel)terminalEmulationLevel {
    return _state.terminalEmulationLevel;
}
- (BOOL)terminalReportFocus {
    return _state.terminalReportFocus;
}

- (BOOL)terminalReportKeyUp {
    return _state.terminalReportKeyUp;
}

- (BOOL)terminalCursorMode {
    return _state.terminalCursorMode;
}

- (BOOL)terminalKeypadMode {
    return _state.terminalKeypadMode;
}

- (BOOL)terminalReceivingFile {
    return _state.terminalReceivingFile;
}

- (BOOL)terminalMetaSendsEscape {
    return _state.terminalMetaSendsEscape;
}

- (BOOL)terminalReverseVideo {
    return _state.terminalReverseVideo;
}

- (BOOL)terminalAlternateScrollMode {
    return _state.terminalAlternateScrollMode;
}

- (BOOL)terminalSendResizeNotifications {
    return _state.terminalSendResizeNotifications;
}

- (BOOL)terminalAutorepeatMode {
    return _state.terminalAutorepeatMode;
}

- (int)terminalCharset {
    return _state.terminalCharset;
}

- (void)restoreSavedState:(NSDictionary *)savedState {
    [self mutateAsynchronously:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        [mutableState restoreFromSavedState:savedState];
    }];
}

- (VT100GridCoordRange)commandRange {
    return _state.commandRange;
}

- (VT100GridCoordRange)extendedCommandRange {
    return _state.extendedCommandRange;
}

- (void)dropStaleExcludedSubrangesOfLastPromptMark {
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                          VT100ScreenMutableState *mutableState,
                                          id<VT100ScreenDelegate> delegate) {
        [mutableState dropStaleExcludedSubrangesOfLastPromptMark];
    }];
}

- (id<VT100ScreenConfiguration>)config {
    return _state.config;
}

- (VT100GridAbsCoord)startOfRunningCommandOutput {
    return _state.startOfRunningCommandOutput;
}

- (id<iTermColorMapReading>)colorMap {
    return _state.colorMap;
}

- (id<iTermIntervalTreeObserver>)intervalTreeObserver {
    return _state.intervalTreeObserver;
}

- (void)setIntervalTreeObserver:(id<iTermIntervalTreeObserver>)intervalTreeObserver {
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        mutableState.intervalTreeObserver = intervalTreeObserver;
    }];
}

- (iTermUnicodeNormalization)normalization {
    return _state.normalization;
}

- (BOOL)shellIntegrationInstalled {
    return _state.shellIntegrationInstalled;
}

- (BOOL)appendToScrollbackWithStatusBar {
    return _state.appendToScrollbackWithStatusBar;
}

- (BOOL)trackCursorLineMovement {
    return _state.trackCursorLineMovement;
}

- (void)setTrackCursorLineMovement:(BOOL)trackCursorLineMovement {
    [self performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        _mutableState.trackCursorLineMovement = trackCursorLineMovement;
    }];
}

- (VT100GridAbsCoordRange)lastCommandOutputRange {
    return _state.lastCommandOutputRange;
}

- (BOOL)saveToScrollbackInAlternateScreen {
    return _state.saveToScrollbackInAlternateScreen;
}

- (unsigned int)maxScrollbackLines {
    return _state.maxScrollbackLines;
}

- (BOOL)unlimitedScrollback {
    return _state.unlimitedScrollback;
}

- (NSIndexSet *)animatedLines {
    return _animatedLines;
}

- (BOOL)sendingIsBlocked {
    return _mutableState.sendingIsBlocked;
}

#pragma mark - VT100ScreenSideEffectPerforming

// THis is accessed by both main and mutation queues and it must be atomic.
// Main queue, called by the shared executor update ticker. Not a side effect, since the delegate
// might join.
- (void)deliverExecutorUpdate {
    [self.delegate screenExecutorDidUpdate:[_mutableState forkExecutorUpdate]];
}

// Main queue, when the user presses a key. The executor update that reports the echo goes to the
// main thread right away rather than waiting out the throttle, so the redraw isn't delayed.
- (void)expediteExecutorUpdate {
    [_executorUpdateClient expedite];
}

- (id<VT100ScreenDelegate>)sideEffectPerformingScreenDelegate {
    return self.delegate;
}

- (id<iTermIntervalTreeObserver>)sideEffectPerformingIntervalTreeObserver {
    [iTermGCD assertMainQueueSafe];
    return _state.intervalTreeObserver;
}

#pragma mark - Event Triggers

- (void)fireEventTrigger:(Trigger *)trigger
         capturedStrings:(NSArray<NSString *> *)capturedStrings
        useInterpolation:(BOOL)useInterpolation {
    [iTermGCD assertMainQueueSafe];
    DLog(@"[%@] fireEventTrigger: %@ capturedStrings=%@ useInterpolation=%@",
         self.delegate, trigger.action, capturedStrings, @(useInterpolation));

    // Use values from _state (immutable, safe to read from main thread)
    long long absoluteLineNumber = _state.numberOfScrollbackLines +
                                   _state.cursorY - 1 +
                                   _state.cumulativeScrollbackOverflow;

    long long startAbsLineNumber = 0;
    iTermStringLine *stringLine = [_state stringLineAsStringAtAbsoluteLineNumber:absoluteLineNumber
                                                                        startPtr:&startAbsLineNumber];
    if (!stringLine) {
        DLog(@"[%@] No string line at absoluteLineNumber %lld, using empty string", self.delegate, absoluteLineNumber);
        stringLine = [iTermStringLine stringLineWithString:@""];
    }

    // Build captured ranges (all at position 0 since there's no real match)
    NSRange ranges[capturedStrings.count ?: 1];
    for (NSUInteger i = 0; i < (capturedStrings.count ?: 1); i++) {
        ranges[i] = NSMakeRange(0, 0);
    }

    BOOL stop = NO;
    DLog(@"[%@] Performing event trigger action at absLine %lld", self.delegate, startAbsLineNumber);
    [trigger performActionWithCapturedStrings:capturedStrings.count ? capturedStrings : @[@""]
                               capturedRanges:ranges
                                    inSession:self
                                     onString:stringLine
                         atAbsoluteLineNumber:startAbsLineNumber
                             useInterpolation:useInterpolation
                                         stop:&stop];
    DLog(@"[%@] Event trigger action completed, stop=%@", self.delegate, @(stop));
}

#pragma mark - iTermTriggerSession (Event Triggers)

// Event triggers run entirely on the main thread. These methods implement iTermTriggerSession
// by either calling the delegate directly or using mutateAsynchronously: for state changes.

- (void)triggerSessionRingBell:(Trigger *)trigger {
    [self.delegate screenActivateBellAudibly:YES visibly:YES showIndicator:YES quell:NO];
}

- (void)triggerSessionShowCapturedOutputTool:(Trigger *)trigger {
    ITCriticalError(NO, @"triggerSessionShowCapturedOutputTool: should not be called for event triggers");
}

- (BOOL)triggerSessionIsShellIntegrationInstalled:(Trigger *)trigger {
    return _state.shellIntegrationInstalled;
}

- (void)triggerSessionShowShellIntegrationRequiredAnnouncement:(Trigger *)trigger {
    [self.delegate triggerSideEffectShowShellIntegrationRequiredAnnouncement];
}

- (void)triggerSession:(Trigger *)trigger didCaptureOutput:(CapturedOutput *)capturedOutput {
    ITCriticalError(NO, @"triggerSession:didCaptureOutput: should not be called for event triggers");
}

- (void)triggerSessionShowCapturedOutputToolNotVisibleAnnouncementIfNeeded:(Trigger *)trigger {
    ITCriticalError(NO, @"triggerSessionShowCapturedOutputToolNotVisibleAnnouncementIfNeeded: should not be called for event triggers");
}

- (void)triggerSession:(Trigger *)trigger
launchCoprocessWithCommand:(NSString *)command
            identifier:(NSString * _Nullable)identifier
                silent:(BOOL)silent {
    NSString *triggerTitle = [NSString stringWithFormat:@"%@ trigger", [[trigger.class title] stringByRemovingSuffix:@"…"]];
    [self.delegate triggerSideEffectLaunchCoprocessWithCommand:command
                                                    identifier:identifier
                                                        silent:silent
                                                  triggerTitle:triggerTitle];
}

- (id<iTermTriggerScopeProvider>)triggerSessionVariableScopeProvider:(Trigger *)trigger {
    return self;
}

#pragma mark - iTermTriggerScopeProvider

- (void)performBlockWithScope:(void (^)(iTermVariableScope * _Nullable scope, id<iTermObject> _Nullable object))block {
    // For event triggers on main thread, we can call directly. PTYSession holds event trigger
    // fires until the screen has a delegate and stops them when it terminates, but if one gets
    // through anyway the block gets a nil scope and rejects the interpolated value.
    id<VT100ScreenDelegate> delegate = self.delegate;
    if (!delegate) {
        RLog(@"No delegate to provide a variable scope for an event trigger");
    }
    block([delegate triggerSideEffectVariableScope], (id<iTermObject>)delegate);
}

- (id<iTermTriggerCallbackScheduler>)triggerCallbackScheduler {
    return self;
}

#pragma mark - iTermTriggerCallbackScheduler

- (void)scheduleTriggerCallback:(void (^)(void))block {
    // For event triggers on main thread, execute immediately
    block();
}

- (BOOL)triggerSessionShouldUseInterpolatedStrings:(Trigger *)trigger {
    return _state.config.triggerParametersUseInterpolatedStrings;
}

- (void)triggerSession:(Trigger *)trigger postUserNotificationWithMessage:(NSString *)message rateLimit:(iTermRateLimitedUpdate *)rateLimit {
    const BOOL sessionEnded = trigger.matchType == iTermTriggerMatchTypeEventSessionEnded;
    [rateLimit performRateLimitedBlock:^{
        [self.delegate triggerSideEffectPostUserNotificationWithMessage:message sessionEnded:sessionEnded];
    }];
}

- (void)triggerSession:(Trigger *)trigger
  highlightTextInRange:(NSRange)rangeInScreenChars
          absoluteLine:(long long)lineNumber
                colors:(NSDictionary<NSString *, NSColor *> *)colors {
    ITCriticalError(NO, @"triggerSession:highlightTextInRange:absoluteLine:colors: should not be called for event triggers");
}

- (void)triggerSession:(Trigger *)trigger
              setRange:(NSRange)range
          absoluteLine:(long long)absoluteLineNumber
                   sgr:(CSIParam)csi {
    ITCriticalError(NO, @"triggerSession:setRange:absoluteLine:sgr: should not be called for event triggers");
}

- (void)triggerSession:(Trigger *)trigger saveCursorLineAndStopScrolling:(BOOL)stopScrolling {
    const long long line = _state.cumulativeScrollbackOverflow + _state.numberOfScrollbackLines + _state.currentGrid.cursorY;
    [self mutateAsynchronously:^(VT100Terminal *terminal,
                                  VT100ScreenMutableState *mutableState,
                                  id<VT100ScreenDelegate> delegate) {
        [mutableState saveCursorLine];
    }];
    if (stopScrolling) {
        [self.delegate triggerSideEffectStopScrollingAtLine:line];
    }
}

- (void)triggerSession:(Trigger *)trigger openPasswordManagerToAccountName:(NSString *)accountName {
    [self.delegate triggerSideEffectOpenPasswordManagerToAccountName:accountName];
}

- (void)triggerSession:(Trigger *)trigger
            runCommand:(NSString *)command
        withRunnerPool:(iTermBackgroundCommandRunnerPool *)pool {
    [self.delegate triggerSideEffectRunBackgroundCommand:command pool:pool];
}

- (void)triggerSession:(Trigger *)trigger writeText:(NSString *)text {
    [self.delegate triggerWriteTextWithoutBroadcasting:text];
}

- (void)triggerSession:(Trigger *)trigger setRemoteHostName:(NSString *)remoteHost {
    ITCriticalError(NO, @"triggerSession:setRemoteHostName: should not be called for event triggers");
}

- (void)triggerSession:(Trigger *)trigger setCurrentDirectory:(NSString *)currentDirectory {
    ITCriticalError(NO, @"triggerSession:setCurrentDirectory: should not be called for event triggers");
}

- (void)triggerSession:(Trigger *)trigger didChangeNameTo:(NSString *)newName {
    [self.delegate triggerSideEffectSetTitle:newName];
}

- (void)triggerSession:(Trigger *)trigger didDetectPromptAtAbsLine:(long long)lineNumber range:(NSRange)wrappedRange {
    ITCriticalError(NO, @"triggerSession:didDetectPromptAtAbsLine:range: should not be called for event triggers");
}

- (void)triggerSession:(Trigger *)trigger
    makeHyperlinkToURL:(NSURL *)url
               inRange:(NSRange)rangeInString
                  line:(long long)lineNumber {
    ITCriticalError(NO, @"triggerSession:makeHyperlinkToURL:inRange:line: should not be called for event triggers");
}

- (void)triggerSession:(Trigger *)trigger
                invoke:(NSString *)invocation
         withVariables:(NSDictionary *)temporaryVariables
              captures:(NSArray<NSString *> *)captureStringArray {
    [self.delegate triggerSideEffectInvokeFunctionCall:invocation
                                         withVariables:temporaryVariables
                                              captures:captureStringArray
                                               trigger:trigger];
}

- (id<PTYAnnotationReading>)triggerSession:(Trigger *)trigger
                     makeAnnotationInRange:(NSRange)rangeInScreenChars
                                      line:(long long)lineNumber {
    ITCriticalError(NO, @"triggerSession:makeAnnotationInRange:line: should not be called for event triggers");
    return nil;
}

- (void)triggerSession:(Trigger *)trigger
         setAnnotation:(id<PTYAnnotationReading>)annotation
              stringTo:(NSString *)stringValue {
    ITCriticalError(NO, @"triggerSession:setAnnotation:stringTo: should not be called for event triggers");
}

- (void)triggerSession:(Trigger *)trigger
       highlightLineAt:(VT100GridAbsCoord)absCoord
                colors:(NSDictionary *)colors {
    [self mutateAsynchronously:^(VT100Terminal *terminal,
                                  VT100ScreenMutableState *mutableState,
                                  id<VT100ScreenDelegate> delegate) {
        id<iTermTriggerSession> session = (id<iTermTriggerSession>)mutableState;
        [session triggerSession:trigger highlightLineAt:absCoord colors:colors];
    }];
}

- (void)triggerSession:(Trigger *)trigger injectData:(NSData *)data {
    [self mutateAsynchronously:^(VT100Terminal *terminal,
                                  VT100ScreenMutableState *mutableState,
                                  id<VT100ScreenDelegate> delegate) {
        [mutableState injectData:data];
    }];
}

- (void)triggerSession:(Trigger *)trigger setVariableNamed:(NSString *)name toValue:(id)value {
    [self.delegate triggerSideEffectSetValue:value forVariableNamed:name];
}

- (void)triggerSession:(Trigger *)trigger
    setSessionSpecificProfileBool:(BOOL)value
                           forKey:(NSString *)profileKey {
    [self.delegate triggerSideEffectSetSessionSpecificProfileBool:value forKey:profileKey];
}

- (void)triggerSession:(Trigger *)trigger setTabStatus:(VT100TabStatusUpdate *)status {
    [self.delegate screenSetTabStatus:status];
}

- (void)triggerSession:(Trigger *)trigger
    enterWorkgroupWithIdentifier:(NSString *)workgroupUniqueIdentifier {
    [self.delegate triggerSideEffectEnterWorkgroupWithIdentifier:workgroupUniqueIdentifier];
}

- (void)triggerSessionExitWorkgroup:(Trigger *)trigger leaderOnly:(BOOL)leaderOnly {
    [self.delegate triggerSideEffectExitWorkgroupLeaderOnly:leaderOnly];
}

- (void)triggerSession:(Trigger *)trigger
  showAlertWithMessage:(NSString *)message
             rateLimit:(iTermRateLimitedUpdate *)rateLimit
               disable:(void (^)(void))disable {
    [self.delegate triggerSideEffectShowAlertWithMessage:message
                                               rateLimit:rateLimit
                                                 disable:disable];
}

- (BOOL)triggerSessionIsInAlternateScreen {
    return _state.currentGrid == _state.altGrid;
}

- (void)triggerSession:(Trigger *)trigger
  addNamedMarkWithName:(NSString *)identifier
        atAbsoluteLine:(long long)absLine {
    [self mutateAsynchronously:^(VT100Terminal *terminal,
                                  VT100ScreenMutableState *mutableState,
                                  id<VT100ScreenDelegate> delegate) {
        id<iTermTriggerSession> session = (id<iTermTriggerSession>)mutableState;
        [session triggerSession:trigger addNamedMarkWithName:identifier atAbsoluteLine:absLine];
    }];
}

- (void)triggerSession:(Trigger *)trigger foldFromNamedMark:(NSString *)identifier toAbsoluteLine:(long long)absLine {
    [self mutateAsynchronously:^(VT100Terminal *terminal,
                                  VT100ScreenMutableState *mutableState,
                                  id<VT100ScreenDelegate> delegate) {
        id<iTermTriggerSession> session = (id<iTermTriggerSession>)mutableState;
        [session triggerSession:trigger foldFromNamedMark:identifier toAbsoluteLine:absLine];
    }];
}

- (void)triggerSetBufferInput:(Trigger *)trigger shouldBuffer:(BOOL)shouldBuffer {
    [self.delegate triggerSessionSetBufferInput:shouldBuffer];
}

@end

