//
//  VT100ScreenState.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/10/21.
//

#import "VT100ScreenState.h"
#import "VT100ScreenState+Private.h"

#import "DebugLogging.h"
#import "IntervalTree.h"
#import "Interval+Additions.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermEchoProbe.h"
#import "iTermImageMark.h"
#import "iTermOrderEnforcer.h"
#import "iTermTextExtractor.h"
#import "LineBuffer.h"
#import "NSArray+iTerm.h"
#import "VT100Grid.h"
#import "NSDictionary+iTerm.h"
#import "VT100RemoteHost.h"
#import "VT100WorkingDirectory.h"
#import "iTerm2SharedARC-Swift.h"

// State restoration dictionary keys
NSString *const kScreenStateKey = @"Screen State";

NSString *const kScreenStateTabStopsKey = @"Tab Stops";
NSString *const kScreenStateTerminalKey = @"Terminal State";
NSString *const kScreenStateLineDrawingModeKey = @"Line Drawing Modes";
NSString *const kScreenStateCurrentGridIsPrimaryKey = @"Showing Primary Grid";
NSString *const kScreenStateIntervalTreeKey = @"Interval Tree";
NSString *const kScreenStateSavedIntervalTreeKey = @"Saved Interval Tree";
NSString *const kScreenStateCommandStartXKey = @"Command Start X";
NSString *const kScreenStateCommandStartYKey = @"Command Start Y";
NSString *const kScreenStateNextCommandOutputStartKey = @"Output Start";
NSString *const kScreenStateCursorVisibleKey = @"Cursor Visible";
NSString *const kScreenStateTrackCursorLineMovementKey = @"Track Cursor Line";
NSString *const kScreenStateLastCommandOutputRangeKey = @"Last Command Output Range";
NSString *const kScreenStateShellIntegrationInstalledKey = @"Shell Integration Installed";
NSString *const kScreenStateLastCommandMarkKey = @"Last Command Mark";
NSString *const kScreenStatePrimaryGridStateKey = @"Primary Grid State";
NSString *const kScreenStateAlternateGridStateKey = @"Alternate Grid State";
NSString *const kScreenStateProtectedMode = @"Protected Mode";
NSString *const kScreenStateExfiltratedEnvironmentKey = @"Client Environment";
NSString *const kScreenStatePromptStateKey = @"Prompt State";
NSString *const kScreenStateBlockStartAbsLineKey = @"Block start lines";
NSString *const kScreenStateKittyImageDrawsKey = @"Kitty Image Draws";
NSString *const kScreenStateProgressKey = @"Progress Bar State";
NSString *const kScreenStateOpenAidStackKey = @"Open Aid Stack";

NSString *VT100ScreenTerminalStateKeyVT100Terminal = @"VT100Terminal";
NSString *VT100ScreenTerminalStateKeySavedColors = @"SavedColors";
NSString *VT100ScreenTerminalStateKeyTabStops = @"TabStops";
NSString *VT100ScreenTerminalStateKeyLineDrawingCharacterSets = @"LineDrawingCharacterSets";
NSString *VT100ScreenTerminalStateKeyRemoteHost = @"RemoteHost";
NSString *VT100ScreenTerminalStateKeyPath = @"Path";

@implementation VT100ScreenState {
    id<iTermMarkCacheReading> _markCache;
    NSString *_rcGuid;
}

@synthesize openAidStack = _openAidStack;
@synthesize printBuffer = _printBuffer;
@synthesize lastBell = _lastBell;
@synthesize pasteboardString = _pasteboardString;
@synthesize intervalTree = _intervalTree;
@synthesize primaryGrid = _primaryGrid;
@synthesize altGrid = _altGrid;
@synthesize currentGrid = _currentGrid;
@synthesize realCurrentGrid = _realCurrentGrid;
@synthesize savedIntervalTree = _savedIntervalTree;
@synthesize wraparoundMode = _wraparoundMode;
@synthesize ansi = _ansi;
@synthesize insert = _insert;
@synthesize unlimitedScrollback = _unlimitedScrollback;
@synthesize scrollbackOverflow = _scrollbackOverflow;
@synthesize commandStartCoord = _commandStartCoord;
@synthesize maxScrollbackLines = _maxScrollbackLines;
@synthesize tabStops = _tabStops;
@synthesize charsetUsesLineDrawingMode = _charsetUsesLineDrawingMode;
@synthesize lastCharacter = _lastCharacter;
@synthesize lastCharacterIsDoubleWidth = _lastCharacterIsDoubleWidth;
@synthesize lastExternalAttribute = _lastExternalAttribute;
@synthesize saveToScrollbackInAlternateScreen = _saveToScrollbackInAlternateScreen;
@synthesize cursorVisible = _cursorVisible;
@synthesize shellIntegrationInstalled = _shellIntegrationInstalled;
@synthesize lastCommandOutputRange = _lastCommandOutputRange;
@synthesize currentPromptRange = _currentPromptRange;
@synthesize startOfRunningCommandOutput = _startOfRunningCommandOutput;
@synthesize protectedMode = _protectedMode;
@synthesize initialSize = _initialSize;
@synthesize cumulativeScrollbackOverflow = _cumulativeScrollbackOverflow;
@synthesize linebuffer = _linebuffer;
@synthesize trackCursorLineMovement = _trackCursorLineMovement;
@synthesize appendToScrollbackWithStatusBar = _appendToScrollbackWithStatusBar;
@synthesize normalization = _normalization;
@synthesize intervalTreeObserver = _intervalTreeObserver;
@synthesize lastCommandMark = _lastCommandMark;
@synthesize colorMap = _colorMap;
@synthesize temporaryDoubleBuffer = _temporaryDoubleBuffer;
@synthesize fakePromptDetectedAbsLine = _fakePromptDetectedAbsLine;
@synthesize lastPromptLine = _lastPromptLine;
@synthesize shouldExpectPromptMarks = _shouldExpectPromptMarks;
@synthesize hasSeenPromptMark = _hasSeenPromptMark;
@synthesize shouldExpectWorkingDirectoryUpdates = _shouldExpectWorkingDirectoryUpdates;
@synthesize echoProbeIsActive = _echoProbeIsActive;
@synthesize terminalSoftAlternateScreenMode = _terminalSoftAlternateScreenMode;
@synthesize terminalMouseMode = _terminalMouseMode;
@synthesize terminalEncoding = _terminalEncoding;
@synthesize terminalSendReceiveMode = _terminalSendReceiveMode;
@synthesize terminalOutput = _terminalOutput;
@synthesize terminalAllowPasteBracketing = _terminalAllowPasteBracketing;
@synthesize terminalBracketedPasteMode = _terminalBracketedPasteMode;
@synthesize terminalSendModifiers = _terminalSendModifiers;
@synthesize terminalKeyReportingFlags = _terminalKeyReportingFlags;
@synthesize terminalReportFocus = _terminalReportFocus;
@synthesize terminalEmulationLevel = _terminalEmulationLevel;
@synthesize terminalLiteralMode = _terminalLiteralMode;
@synthesize terminalReportKeyUp = _terminalReportKeyUp;
@synthesize terminalCursorMode = _terminalCursorMode;
@synthesize terminalKeypadMode = _terminalKeypadMode;
@synthesize terminalReceivingFile = _terminalReceivingFile;
@synthesize terminalMetaSendsEscape = _terminalMetaSendsEscape;
@synthesize terminalReverseVideo = _terminalReverseVideo;
@synthesize terminalAlternateScrollMode = _terminalAlternateScrollMode;
@synthesize terminalAutorepeatMode = _terminalAutorepeatMode;
@synthesize terminalSendResizeNotifications = _terminalSendResizeNotifications;
@synthesize terminalCharset = _terminalCharset;
@synthesize terminalPreviousMouseMode = _terminalPreviousMouseMode;
@synthesize terminalForegroundColorCode = _terminalForegroundColorCode;
@synthesize terminalBackgroundColorCode = _terminalBackgroundColorCode;
@synthesize terminalState = _terminalState;
@synthesize config = _config;
@synthesize exfiltratedEnvironment = _exfiltratedEnvironment;
@synthesize kittyImageDraws = _kittyImageDraws;
@synthesize kittyPlaceholderLinesOfHiddenScreen = _kittyPlaceholderLinesOfHiddenScreen;
@synthesize promptStateDictionary = _promptStateDictionary;
@synthesize namedMarks = _namedMarks;
@synthesize blockStartAbsLine = _blockStartAbsLine;
@synthesize blocksGeneration = _blocksGeneration;
@synthesize progress = _progress;

- (instancetype)initForMutationOnQueue:(dispatch_queue_t)queue {
    self = [super init];
    if (self) {
        _commandStartCoord = VT100GridAbsCoordMake(-1, -1);
        _markCache = [[iTermMarkCache alloc] init];
        _maxScrollbackLines = -1;
        _tabStops = [[NSMutableSet alloc] init];
        _charsetUsesLineDrawingMode = [NSMutableSet set];
        _cursorVisible = YES;
        _lastCommandOutputRange = VT100GridAbsCoordRangeMake(-1, -1, -1, -1);
        _startOfRunningCommandOutput = VT100GridAbsCoordMake(-1, -1);
        _initialSize = VT100GridSizeMake(-1, -1);
        _linebuffer = [[LineBuffer alloc] init];
        _linebuffer.maintainBidiInfo = YES;
        _colorMap = [[iTermColorMap alloc] init];
        _temporaryDoubleBuffer = [[iTermTemporaryDoubleBufferedGridController alloc] initWithQueue:queue];
        _namedMarks = [[iTermMutableArrayOfWeakObjects alloc] init];
        // OSC 133 aid stack: shared between base and mutable subclass via
        // self.openAidStack. Initialized here so subclass init can mutate
        // the array through the property getter.
        _openAidStack = [NSMutableArray array];
        _blockStartAbsLine = [NSMutableDictionary dictionary];
        _fakePromptDetectedAbsLine = -1;
        // Generate a fresh main-thread RC pool guid. Subclasses
        // (VT100ScreenMutableState) override -rcGuid to return their
        // mutation-thread uniqueIdentifier instead; this ivar then goes
        // unused on the subclass but is harmless.
        _rcGuid = [[[NSUUID UUID] UUIDString] copy];
    }
    return self;
}

// Always returns the inherited _rcGuid ivar, even when called on
// VT100ScreenMutableState (which overrides -rcGuid in
// VT100ScreenState+RCDataSource to return its uniqueIdentifier). Lets
// the immutable-snapshot init path carry the stable main-thread pool
// guid across snapshots — see initWithState:predecessor:.
//
// The iTermResilientCoordinateDataSource protocol methods (rcGuid,
// rcWidth, rcNumberOfLines, rcScrollbackOverflow) are implemented in
// VT100ScreenState+RCDataSource.m. -rcGuid there forwards to this
// getter.
- (NSString *)mainThreadPoolGuid {
    return _rcGuid;
}

- (id<iTermMarkCacheReading>)markCache {
    return _markCache;
}

- (iTermMarkCache *)mutableMarkCache {
    [self doesNotRecognizeSelector:_cmd];
    return nil;
}

- (id<VT100ScreenMarkReading>)cachedLastCommandMark {
    return _lastCommandMark;
}

- (void)copyFastStuffFrom:(VT100ScreenMutableState *)source {
    _printBuffer = [source.printBuffer copy];
    _lastBell = source.lastBell;
    _wraparoundMode = source.wraparoundMode;
    _ansi = source.ansi;
    _insert = source.insert;
    _unlimitedScrollback = source.unlimitedScrollback;
    _scrollbackOverflow = source.scrollbackOverflow;
    _commandStartCoord = source.commandStartCoord;
    _maxScrollbackLines = source.maxScrollbackLines;
    _lastCharacter = source.lastCharacter;
    _lastCharacterIsDoubleWidth = source.lastCharacterIsDoubleWidth;
    _lastExternalAttribute = source.lastExternalAttribute;
    _saveToScrollbackInAlternateScreen = source.saveToScrollbackInAlternateScreen;
    _cursorVisible = source.cursorVisible;
    _shellIntegrationInstalled = source.shellIntegrationInstalled;
    _lastCommandOutputRange = source.lastCommandOutputRange;
    _currentPromptRange = source.currentPromptRange;
    _startOfRunningCommandOutput = source.startOfRunningCommandOutput;
    _protectedMode = source.protectedMode;
    _initialSize = source.initialSize;
    _cumulativeScrollbackOverflow = source.cumulativeScrollbackOverflow;
    _trackCursorLineMovement = source.trackCursorLineMovement;
    _appendToScrollbackWithStatusBar = source.appendToScrollbackWithStatusBar;
    _normalization = source.normalization;
    _fakePromptDetectedAbsLine = source.fakePromptDetectedAbsLine;
    _lastPromptLine = source.lastPromptLine;
    _intervalTreeObserver = source.intervalTreeObserver;
    _lastCommandMark = [source.cachedLastCommandMark doppelganger];
    _lastCommandMarkGeneration = source.lastCommandMarkGeneration;
    // Let the read-only snapshot recompute -lastRemoteHost lazily rather than
    // copy the mutation thread's cached mark across the doppelganger boundary
    // (which would require reaching into another instance's protected ivars).
    // The read-only side queries this cold (state encoding), so an occasional
    // rescan is fine.
    _lastRemoteHostCacheValid = NO;
    _shouldExpectPromptMarks = source.shouldExpectPromptMarks;
    _hasSeenPromptMark = source.hasSeenPromptMark;
    _shouldExpectWorkingDirectoryUpdates = source.shouldExpectWorkingDirectoryUpdates;
    _echoProbeIsActive = source.echoProbe.isActive;
    _terminalSoftAlternateScreenMode = source.terminalSoftAlternateScreenMode;
    _terminalMouseMode = source.terminalMouseMode;
    _terminalEncoding = source.terminalEncoding;
    _terminalSendReceiveMode = source.terminalSendReceiveMode;
    _terminalOutput = [source.terminalOutput copy];
    _terminalAllowPasteBracketing = source.terminalAllowPasteBracketing;
    _terminalBracketedPasteMode = source.terminalBracketedPasteMode;
    _terminalSendModifiers = source.terminalSendModifiers;
    _terminalKeyReportingFlags = source.terminalKeyReportingFlags;
    _terminalReportFocus = source.terminalReportFocus;
    _terminalEmulationLevel = source.terminalEmulationLevel;
    _terminalLiteralMode = source.terminalLiteralMode;
    _terminalReportKeyUp = source.terminalReportKeyUp;
    _terminalCursorMode = source.terminalCursorMode;
    _terminalKeypadMode = source.terminalKeypadMode;
    _terminalReceivingFile = source.terminalReceivingFile;
    _terminalMetaSendsEscape = source.terminalMetaSendsEscape;
    _terminalReverseVideo = source.terminalReverseVideo;
    _terminalAlternateScrollMode = source.terminalAlternateScrollMode;
    _terminalAutorepeatMode = source.terminalAutorepeatMode;
    _terminalSendResizeNotifications = source.terminalSendResizeNotifications;
    _terminalCharset = source.terminalCharset;
    _terminalPreviousMouseMode = source.terminalPreviousMouseMode;
    _terminalForegroundColorCode = source.terminalForegroundColorCode;
    _terminalBackgroundColorCode = source.terminalBackgroundColorCode;
    _pasteboardString = [source.pasteboardString copy];
    _intervalTree = source.mutableIntervalTree.derivative;
    _savedIntervalTree = source.mutableSavedIntervalTree.derivative;
    _tabStops = [source.tabStops copy];
    _charsetUsesLineDrawingMode = [source.charsetUsesLineDrawingMode copy];
    _config = source.config;
    _exfiltratedEnvironment = [source.exfiltratedEnvironment copy];
    _kittyImageDraws = [source.kittyImageDraws copy];
    _kittyPlaceholderLinesOfHiddenScreen = source.kittyPlaceholderLinesOfHiddenScreen;
    _promptStateDictionary = [source.promptStateDictionary copy];
    if (source.blocksGeneration > _blocksGeneration) {
        _blocksGeneration = source.blocksGeneration;
        _blockStartAbsLine = [source.blockStartAbsLine copy];
    }
    _progress = source.progress;
    // OSC 133 aid: deep copy the stack so the main-thread view (used by the
    // encoder for kScreenStateOpenAidStackKey) doesn't share storage with
    // the mutation-thread NSMutableArray that setPromptStartLine: / D-close
    // paths mutate. Strings are immutable so a shallow copy is fine for
    // their contents.
    _openAidStack = [source.openAidStack copy];
    if (source.namedMarksDirty) {
        _namedMarks = [source.namedMarks compactMap:^NSObject * _Nonnull(NSObject * _Nonnull obj) {
            id<VT100ScreenMarkReading> mark = (id<VT100ScreenMarkReading>)obj;
            return [mark doppelganger];
        }];
    }
}

- (void)copySlowStuffFrom:(VT100ScreenMutableState *)source {
    if (!_markCache || source.mutableMarkCache.dirty) {
        DLog(@"Mark cache is dirty. Update copy in read-only state.");
        _markCache = source.mutableMarkCache.readOnlyCopy;
    }
    if (!_colorMap) {
        _colorMap = [source.colorMap copy];
    }
    if (!_temporaryDoubleBuffer || source.unconditionalTemporaryDoubleBuffer.dirty) {
        _temporaryDoubleBuffer = [source.unconditionalTemporaryDoubleBuffer copy];
        _temporaryDoubleBuffer.queue = dispatch_get_main_queue();
    }
    _primaryGrid.delegate = self;
    _altGrid.delegate = self;
    if (source.currentGrid == source.primaryGrid) {
        _currentGrid = _primaryGrid;
    } else {
        _currentGrid = _altGrid;
    }
}

static NSRange NSRangeFromBounds(NSInteger lowerBound, NSInteger upperBound) {
    NSInteger location = MAX(0, lowerBound);
    NSInteger length = MAX(0, upperBound - location);
    return NSMakeRange(location, length);
}

// Release the images that were on screen at the last sync (in this instance, which hasn't merged
// `updated` yet) and have since been drawn over. An image is in use if a cell of it is on screen,
// or if one ever entered history, where it can't be drawn over. Neither check reads history, so
// a burst of output costs nothing extra. `previousOverflow` is this instance's
// cumulativeScrollbackOverflow from before the merge began, since copyFastStuffFrom: has already
// replaced it.
- (void)releaseOverwrittenImagesIn:(VT100ScreenMutableState *)updated
                  previousOverflow:(long long)previousOverflow {
    DLog(@"Start");
    if (self.width != updated.width || self.height != updated.height) {
        // It's way too complicated to check if an image was overwritten when the grid resizes.
        // These will stay in memory until they exit scrollback history.
        DLog(@"Size changed %dx%d -> %dx%d", self.width, self.height, updated.width, updated.height);
        return;
    }
    if (!updated.currentGrid.hasChanged) {
        DLog(@"Don't scan for overwritten images because current grid remains unchanged");
        return;
    }
    const long long previousTopOfScreen = previousOverflow + self.numberOfScrollbackLines;
    Interval *topOfScreen = [self intervalForGridAbsCoordRange:VT100GridAbsCoordRangeMake(0, previousTopOfScreen,
                                                                                          0, previousTopOfScreen)];
    NSMutableArray<iTermImageMark *> *candidates = [NSMutableArray array];
    [_intervalTree enumerateLimitsAfter:topOfScreen.location
                                  block:^(id<IntervalTreeObject> object, BOOL *stop) {
        DLog(@"Consider %@", object);
        iTermImageMark *imageMark = [iTermImageMark castFrom:object];
        if (!imageMark || !imageMark.imageCode) {
            DLog(@"Not an image");
            return;
        }
        [candidates addObject:imageMark];
    }];
    if (candidates.count == 0) {
        return;
    }
    // A mark sits on the line below its image, but it stays put when a scroll region, inserted
    // lines, or DECCRA move or copy the image's cells, so look for each image's code anywhere on
    // screen rather than just above its mark.
    NSIndexSet *codesOnScreen = [updated.currentGrid imageCodesOnScreen];
    NSIndexSet *codesInHistory = updated.imageCodesInHistory;
    DLog(@"Image codes on screen: %@, in history: %@", codesOnScreen, codesInHistory);
    const int height = self.height;
    NSMutableArray<iTermMark *> *marksToRemove = [NSMutableArray array];
    for (iTermImageMark *imageMark in candidates) {
        iTermMark *progenitor = imageMark.progenitor;
        if (progenitor == nil) {
            continue;
        }
        const int code = imageMark.imageCode.intValue;
        iTermImageInfo *imageInfo = [[iTermImageRegistry sharedInstance] infoForCode:code];
        if (imageInfo != nil) {
            if ([codesOnScreen containsIndex:code] || [codesInHistory containsIndex:code]) {
                continue;
            }
            const long long markAbsY = [self absCoordRangeForInterval:imageMark.entry.interval].end.y;
            if ([updated anyFoldInAbsRange:NSRangeFromBounds(markAbsY - height, markAbsY)
                         containsImageMark:imageMark]) {
                continue;
            }
            // History loaded by session restoration isn't in codesInHistory. No cell of an image
            // can be more than max(its height, the screen's height) lines above its mark, so look
            // there too. This reads only that many lines, and only for an image about to be
            // released.
            const int depth = MAX((int)imageInfo.size.height, height);
            if ([updated imageCode:code isInHistoryInAbsRange:NSRangeFromBounds(markAbsY - depth, markAbsY + 1)]) {
                continue;
            }
        } else {
            RLog(@"No image info with code %d", code);
        }
        DLog(@"Not in use. Add to delete list.");
        [marksToRemove addObject:progenitor];
    }
    for (iTermMark *mark in marksToRemove) {
        DLog(@"Remove %@", mark);
        [[updated mutableIntervalTree] removeObject:mark];
    }
}

// Whether a cell of image `code` is in a line of history in the given range of absolute lines.
- (BOOL)imageCode:(int)code isInHistoryInAbsRange:(NSRange)absRange {
    const long long overflow = self.cumulativeScrollbackOverflow;
    const long long first = MAX(0, (long long)absRange.location - overflow);
    const long long limit = MIN((long long)NSMaxRange(absRange) - overflow, (long long)self.numberOfScrollbackLines);
    if (first >= limit) {
        return NO;
    }
    __block BOOL found = NO;
    [self enumerateLinesInRange:NSMakeRange(first, limit - first)
                          block:^(int line,
                                  ScreenCharArray *sca,
                                  iTermImmutableMetadata metadata,
                                  BOOL *stop) {
        const int width = sca.length;
        const screen_char_t *chars = sca.line;
        for (int i = 0; i < width; i++) {
            if (chars[i].image && !chars[i].virtualPlaceholder && chars[i].code == code) {
                found = YES;
                *stop = YES;
                return;
            }
        }
    }];
    return found;
}

- (BOOL)anyFoldInAbsRange:(NSRange)lineRange containsImageMark:(iTermImageMark *)imageMark {
    if (!imageMark.imageCode) {
        return NO;
    }
    NSArray<iTermFoldMark *> *foldMarks = [self foldMarksInRange:lineRange max:NSUIntegerMax];
    return [foldMarks anyWithBlock:^BOOL(iTermFoldMark *foldMark) {
        return [foldMark foldedContentUsesImageWithCode:imageMark.imageCode.intValue];
    }];
}


- (BOOL)mergeFrom:(VT100ScreenMutableState *)source {
    const long long previousOverflow = _cumulativeScrollbackOverflow;
    [self copyFastStuffFrom:source];
    [self releaseOverwrittenImagesIn:source previousOverflow:previousOverflow];
    if ([iTermPreferences bidiEnabled]) {
        [source populateRTLStateIfNeeded];
    }

    const BOOL lineBufferDirty = (!_linebuffer || source.linebuffer.dirty);
    if (lineBufferDirty) {
        DLog(@"line buffer is dirty");
        [source.linebuffer seal];
        [_linebuffer mergeFrom:source.linebuffer];
    } else {
        DLog(@"line buffer not dirty");
    }
    //  NSString *mine = [_linebuffer debugString];
    //  NSString *theirs = [source.linebuffer debugString];
    //  assert([mine isEqual:theirs]);

    BOOL changed = lineBufferDirty;
    if ([_primaryGrid copyDirtyFromGrid:source.primaryGrid didScroll:source.primaryGrid.haveScrolled]) {
        changed = YES;
    }
    [source.primaryGrid markAllCharsDirty:NO updateTimestamps:NO];

    if (_altGrid && source.altGrid) {
        if ([_altGrid copyDirtyFromGrid:source.altGrid didScroll:source.altGrid.haveScrolled]) {
            changed = YES;
        }
    } else {
        if (_altGrid != source.altGrid) {
            changed = YES;
        }
        _altGrid = [source.altGrid copy];
    }
    [source.altGrid markAllCharsDirty:NO updateTimestamps:NO];
    if (!_terminalState || source.terminal.dirty) {
        source.terminal.dirty = NO;
        _terminalState = [source.terminalState copy];
        changed = YES;
    }

    [self copySlowStuffFrom:source];
    return changed;
}

- (instancetype)initWithState:(VT100ScreenMutableState *)source
                  predecessor:(VT100ScreenState *)predecessor {
    self = [super init];
    if (self) {
        _linebuffer = [source.linebuffer copy];
        _primaryGrid = [source.primaryGrid copy];
        _altGrid = [source.altGrid copy];
        _terminalState = [source.terminalState copy];

        [self copyFastStuffFrom:source];
        [self copySlowStuffFrom:source];
        // Carry the main-thread RC pool guid across snapshots. The
        // predecessor (if any) already holds the stable guid; otherwise
        // inherit from the mutable source's own main-thread pool guid.
        // Stays distinct from source.uniqueIdentifier (mutation pool).
        _rcGuid = [(predecessor.mainThreadPoolGuid ?: source.mainThreadPoolGuid) copy];
        DLog(@"Copy mutable to immutable");
    }
    return self;
}

- (void)dealloc {
    [_temporaryDoubleBuffer reset];
}

#pragma mark - Grid

- (int)cursorY {
    return self.currentGrid.cursorY + 1;
}

- (int)cursorX {
    return self.currentGrid.cursorX + 1;
}

- (int)width {
    return self.currentGrid.size.width;
}

- (int)height {
    return self.currentGrid.size.height;
}

- (BOOL)cursorOutsideLeftRightMargin {
    // A cursor with a wrap pending at the right margin is on the margin, not right of it.
    const int x = self.currentGrid.pendingWrapAwareCursorX;
    return (self.currentGrid.useScrollRegionCols && (x < self.currentGrid.leftMargin ||
                                                     x > self.currentGrid.rightMargin));
}

- (BOOL)cursorOutsideTopBottomMargin {
    return (self.currentGrid.cursorY < self.currentGrid.topMargin ||
            self.currentGrid.cursorY > self.currentGrid.bottomMargin);
}


- (int)lineNumberOfCursor {
    return self.numberOfLines - self.height + self.currentGrid.cursorY;
}

#pragma mark - Scollback

- (int)numberOfScrollbackLines {
    return [self.linebuffer numLinesWithWidth:self.currentGrid.size.width];
}

#pragma mark - Interval Tree

- (id<IntervalTreeReading>)intervalTree {
    return _intervalTree;
}

- (id<IntervalTreeReading>)savedIntervalTree {
    return _savedIntervalTree;
}

- (VT100GridAbsCoordRange)absCoordRangeForInterval:(Interval *)interval {
    return [interval absCoordRangeForWidth:self.width];
}

- (VT100GridCoordRange)coordRangeForInterval:(Interval *)interval {
    VT100GridCoordRange result;
    const int w = self.width + 1;
    result.start.y = interval.location / w - self.cumulativeScrollbackOverflow;
    result.start.x = interval.location % w;
    result.end.y = interval.limit / w - self.cumulativeScrollbackOverflow;
    result.end.x = interval.limit % w;

    if (result.start.y < 0) {
        result.start.y = 0;
        result.start.x = 0;
    }
    if (result.start.x == self.width) {
        result.start.y += 1;
        result.start.x = 0;
    }
    return result;
}

- (VT100GridRange)lineNumberRangeOfInterval:(Interval *)interval {
    VT100GridCoordRange range = [self coordRangeForInterval:interval];
    return VT100GridRangeMake(range.start.y, range.end.y - range.start.y + 1);
}

- (Interval *)intervalForGridAbsCoordRange:(VT100GridAbsCoordRange)range {
    return [self intervalForGridAbsCoordRange:range
                                        width:self.width];
}

- (Interval *)intervalForGridCoordRange:(VT100GridCoordRange)range {
    return [self intervalForGridAbsCoordRange:VT100GridAbsCoordRangeFromCoordRange(range, self.cumulativeScrollbackOverflow)
                                        width:self.width];
}

- (Interval *)intervalForGridAbsCoordRange:(VT100GridAbsCoordRange)absRange
                                     width:(int)width {
    return [Interval intervalForGridAbsCoordRange:absRange width:width];
}

- (__kindof id<IntervalTreeImmutableObject>)objectOnOrBeforeLine:(int)line ofClass:(Class)cls {
    long long pos = [self intervalForGridCoordRange:VT100GridCoordRangeMake(0,
                                                                            line + 1,
                                                                            0,
                                                                            line + 1)].location;
    if (pos < 0) {
        return nil;
    }
    NSEnumerator *enumerator = [self.intervalTree reverseEnumeratorAt:pos];
    NSArray *objects;
    do {
        objects = [enumerator nextObject];
        objects = [objects objectsOfClasses:@[ cls ]];
    } while (objects && !objects.count);
    if (objects.count) {
        // We want the last object because they are sorted chronologically.
        return [objects lastObject];
    } else {
        return nil;
    }
}

- (NSArray<id<IntervalTreeImmutableObject>> *)objectsOnLine:(int)line ofClass:(Class)cls {
    Interval *queryInterval = [self intervalForGridCoordRange:VT100GridCoordRangeMake(0,
                                                                                      line,
                                                                                      self.width + 1,
                                                                                      line)];
    if (!queryInterval) {
        return @[];
    }
    NSArray<id<IntervalTreeImmutableObject>> *objects = [self.intervalTree objectsInInterval:queryInterval];
    return [objects filteredArrayUsingBlock:^BOOL(id<IntervalTreeImmutableObject> anObject) {
        return [anObject isKindOfClass:cls];
    }];
}

- (id<VT100RemoteHostReading>)remoteHostOnLine:(int)line {
    return (id<VT100RemoteHostReading>)[self objectOnOrBeforeLine:line ofClass:[VT100RemoteHost class]];
}

- (NSArray<iTermTerminalButtonPlace *> *)buttonsInRange:(VT100GridRange)range {
    NSMutableArray<iTermTerminalButtonPlace *> *places = [NSMutableArray array];
    const long long offset = self.cumulativeScrollbackOverflow;
    Interval *interval =
    [self intervalForGridCoordRange:VT100GridCoordRangeMake(0,
                                                            range.location,
                                                            0,
                                                            range.location)];
    for (NSArray *objects in [self.intervalTree forwardLimitEnumeratorAt:interval.location]) {
        for (id<IntervalTreeObject> obj in objects) {
            VT100GridAbsCoordRange objRange = [self absCoordRangeForInterval:obj.entry.interval];
            if (objRange.start.y >= range.location + range.length + offset) {
                return places;
            }
            if ([obj isKindOfClass:[iTermButtonMark class]]) {
                iTermButtonMark *buttonMark = (iTermButtonMark *)obj;
                iTermTerminalButtonPlace *place = [[iTermTerminalButtonPlace alloc] initWithMark:buttonMark coord:objRange.start];
                [places addObject:place];
            }
        }
    }
    return places;
}

- (VT100GridCoordRange)rangeOfBlockWithID:(NSString *)blockID {
    id<iTermBlockMarkReading> mark = [self blockMarkWithID:blockID];
    if (!mark) {
        return VT100GridCoordRangeMake(-1, -1, -1, -1);
    }
    return [self coordRangeForInterval:mark.entry.interval];
}

- (NSDictionary<NSString *, iTermRange *> *)blockMarkDictionaryOnLine:(long long)y {
    const long long overflow = self.cumulativeScrollbackOverflow;
    if (y < overflow) {
        return nil;
    }
    const int start = y - overflow;

    NSMutableDictionary<NSString *, iTermRange *> *blockMarks = nil;
    for (iTermBlockMark *blockMark in [self objectsOnLine:start ofClass:[iTermBlockMark class]]) {
        if (!blockMarks) {
            blockMarks = [NSMutableDictionary dictionary];
        }
        blockMarks[blockMark.blockID] = [iTermRange rangeWithLocation:0 length:1];
    }
    return blockMarks;
}

- (iTermBlockMark *)blockMarkWithID:(NSString *)blockID {
    if (!blockID) {
        // A line in no block passes nil. -objectForKeyedSubscript: is declared
        // nonnull and finds nothing for nil, so this returned nil below.
        return nil;
    }
    NSNumber *n = self.blockStartAbsLine[blockID];
    if (!n) {
        return nil;
    }
    const long long line = n.longLongValue;
    Interval *interval = [self intervalForGridAbsCoordRange:VT100GridAbsCoordRangeMake(0, line, 0, line)];
    BOOL foundBlock = NO;
    for (NSArray *objects in [self.intervalTree forwardLocationEnumeratorAt:interval.limit]) {
        for (id<IntervalTreeObject> obj in objects) {
            iTermBlockMark *candidate = [iTermBlockMark castFrom:obj];
            if (!candidate) {
                continue;
            }
            if ([candidate.blockID isEqualToString:blockID]) {
                return candidate;
            }
            foundBlock = YES;
        }
        if (foundBlock) {
            // Already found a different block.
            break;
        }
    }
    return nil;
}

- (BOOL)haveFoldsInRange:(NSRange)absLineRange {
    return [self foldMarksInRange:absLineRange max:1].count > 0;
}

- (NSArray<iTermFoldMark *> *)foldMarksInRange:(NSRange)absLineRange max:(NSUInteger)maxCount {
    return [self marksInRange:absLineRange max:maxCount ofClass:[iTermFoldMark class]];
}

- (NSArray<iTermImageMark *> *)imageMarksInRange:(NSRange)absLineRange max:(NSUInteger)maxCount {
    return [self marksInRange:absLineRange max:maxCount ofClass:[iTermImageMark class]];
}

- (id<VT100ScreenMarkReading>)firstCommandMarkWithCommandInRange:(NSRange)absLineRange {
    Interval *interval = [self intervalForGridAbsCoordRange:VT100GridAbsCoordRangeMake(0,
                                                                                       absLineRange.location,
                                                                                       0,
                                                                                       NSMaxRange(absLineRange))];
    const long long stopLocation = interval.limit;
    for (NSArray<id<IntervalTreeObject>> *objects in [self.intervalTree forwardLocationEnumeratorAt:interval.location]) {
        if (objects.firstObject.entry.interval.location >= stopLocation) {
            break;
        }
        for (id<IntervalTreeObject> obj in objects) {
            VT100ScreenMark *mark = [VT100ScreenMark castFrom:obj];
            if (mark && mark.firstLineOfCommand != nil) {
                return mark;
            }
        }
    }
    return nil;
}

- (id<VT100ScreenMarkReading>)lastCommandMarkWithCommandInRange:(NSRange)absLineRange {
    Interval *interval = [self intervalForGridAbsCoordRange:VT100GridAbsCoordRangeMake(0,
                                                                                       absLineRange.location,
                                                                                       0,
                                                                                       NSMaxRange(absLineRange))];
    const long long startLocation = interval.location;
    for (NSArray<id<IntervalTreeObject>> *objects in [self.intervalTree reverseEnumeratorAt:interval.limit]) {
        if (objects.firstObject.entry.interval.location < startLocation) {
            break;
        }
        for (id<IntervalTreeObject> obj in objects) {
            VT100ScreenMark *mark = [VT100ScreenMark castFrom:obj];
            if (mark && mark.firstLineOfCommand != nil) {
                return mark;
            }
        }
    }
    return nil;
}

- (NSArray *)marksInRange:(NSRange)absLineRange
                      max:(NSUInteger)maxCount
                  ofClass:(Class)theClass {
    NSMutableArray *results = [NSMutableArray array];
    Interval *interval = [self intervalForGridAbsCoordRange:VT100GridAbsCoordRangeMake(0,
                                                                                       absLineRange.location,
                                                                                       0,
                                                                                       NSMaxRange(absLineRange))];
    const long long stopLocation = interval.limit;
    for (NSArray<id<IntervalTreeObject>> *objects in [self.intervalTree forwardLocationEnumeratorAt:interval.location]) {
        if (objects.firstObject.entry.interval.location >= stopLocation) {
            return results;
        }
        for (id<IntervalTreeObject> obj in objects) {
            id candidate = [theClass castFrom:obj];
            if (candidate) {
                [results addObject:candidate];
                if (results.count == maxCount) {
                    return results;
                }
            }
        }
    }
    return results;
}

#pragma mark - Combined Grid And Scrollback

- (int)numberOfLines {
    return [self.linebuffer numLinesWithWidth:self.currentGrid.size.width] + self.currentGrid.size.height;
}

- (iTermImmutableMetadata)metadataOnLine:(int)lineNumber {
    ITBetaAssert(lineNumber >= 0, @"Negative index to getLineAtIndex");
    const int width = self.currentGrid.size.width;
    int numLinesInLineBuffer = [self.linebuffer numLinesWithWidth:width];
    if (lineNumber >= numLinesInLineBuffer) {
        return [self.currentGrid immutableMetadataAtLineNumber:lineNumber - numLinesInLineBuffer];
    } else {
        return [self.linebuffer metadataForLineNumber:lineNumber width:width];
    }
}

- (iTermBidiDisplayInfo *)bidiInfoForLine:(int)lineNumber {
    if (lineNumber < 0) {
        return nil;
    }
    const int width = self.currentGrid.size.width;
    int numLinesInLineBuffer = [self.linebuffer numLinesWithWidth:width];
    if (lineNumber >= numLinesInLineBuffer) {
        if (!self.terminalSoftAlternateScreenMode || !iTermAdvancedSettingsModel.disableBidiInAlternateScreen) {
            return [self.currentGrid bidiInfoForLine:lineNumber - numLinesInLineBuffer];
        } else {
            return nil;
        }
    } else {
        return [self.linebuffer bidiInfoForLine:lineNumber width:width];
    }
}

- (const screen_char_t *)getLineAtIndex:(int)theIndex {
    return [self getLineAtIndex:theIndex
                    destination:[self.currentGrid resultLineData]
                          width:self.currentGrid.size.width];
}

// `buffer` must be width+1 cells large. The extra one holds the continuation mark.
- (const screen_char_t *)getLineAtIndex:(int)theIndex withBuffer:(screen_char_t *)buffer {
    const int numLinesInLineBuffer = [self.linebuffer numLinesWithWidth:self.currentGrid.size.width];
    if (theIndex >= numLinesInLineBuffer) {
        // NSMutableData always copies, so don't make one when the line comes from the grid.
        return [self.currentGrid immutableScreenCharsAtLineNumber:theIndex - numLinesInLineBuffer];
    }
    return [self getLineAtIndex:theIndex
                    destination:[NSMutableData dataWithBytesNoCopy:buffer
                                                            length:(self.currentGrid.size.width + 1) * sizeof(screen_char_t)
                                                      freeWhenDone:NO]
                          width:self.currentGrid.size.width];
}

// `dataBuffer` must be width+1 cells large. The extra one holds the continuation mark.
- (const screen_char_t *)getLineAtIndex:(int)theIndex
                            destination:(NSMutableData *)dataBuffer
                                  width:(int)width {
    ITBetaAssert(theIndex >= 0, @"Negative index to getLineAtIndex");
    assert(dataBuffer.length >= (width + 1) * sizeof(screen_char_t));
    int numLinesInLineBuffer = [self.linebuffer numLinesWithWidth:self.currentGrid.size.width];
    screen_char_t *buffer = dataBuffer.mutableBytes;
    if (theIndex >= numLinesInLineBuffer) {
        // Get a line from the circular screen buffer
        return [self.currentGrid immutableScreenCharsAtLineNumber:(theIndex - numLinesInLineBuffer)];
    } else {
        // Get a line from the scrollback buffer.
        screen_char_t continuation;
        ITAssertWithMessage(width == self.currentGrid.size.width,
                            @"width is %@, data length is %@, current grid %@ has width %@",
                            @(width), @(dataBuffer.length), self.currentGrid, @(self.currentGrid.size.width));
        int cont = [self.linebuffer copyLineToData:dataBuffer
                                             width:width
                                           lineNum:theIndex
                                      continuation:&continuation];
        if (cont == EOL_SOFT &&
            theIndex == numLinesInLineBuffer - 1 &&
            self.currentGrid.size.width > 1 &&
            (ScreenCharIsDWC_RIGHT([self.currentGrid immutableScreenCharsAtLineNumber:0][1]) ||
             (ScreenCharIsDWL_SPACER([self.currentGrid immutableScreenCharsAtLineNumber:0][1]) &&
              self.currentGrid.size.width > 2 &&
              ScreenCharIsDWC_RIGHT([self.currentGrid immutableScreenCharsAtLineNumber:0][2]))) &&
            buffer[self.currentGrid.size.width - 1].code == 0) {
            // The last line in the scrollback buffer is actually a split DWC
            // if the first char on the screen is double-width and the buffer is soft-wrapped without
            // a last char.
            cont = EOL_DWC;
        }
        if (cont == EOL_DWC) {
            ScreenCharSetDWC_SKIP(&buffer[self.currentGrid.size.width - 1]);
        }
        buffer[self.currentGrid.size.width] = continuation;
        buffer[self.currentGrid.size.width].code = cont;

        return buffer;
    }
}

- (iTermStringLine *)stringLineAsStringAtAbsoluteLineNumber:(long long)absoluteLineNumber
                                                   startPtr:(long long *)startAbsLineNumber {
    long long lineNumber = absoluteLineNumber - self.totalScrollbackOverflow;
    if (lineNumber < 0) {
        return nil;
    }
    if (lineNumber >= self.numberOfLines) {
        return nil;
    }
    // Search backward for start of line
    int i;
    NSMutableData *data = [NSMutableData data];
    *startAbsLineNumber = self.totalScrollbackOverflow;

    // Max radius of lines to search above and below absoluteLineNumber
    const int kMaxRadius = [iTermAdvancedSettingsModel triggerRadius];
    BOOL foundStart = NO;
    const int numLines = [self numberOfLines];
    for (i = MIN(numLines, lineNumber) - 1; i >= 0 && i >= lineNumber - kMaxRadius; i--) {
        const screen_char_t *line = [self getLineAtIndex:i];
        if (line[self.width].code == EOL_HARD) {
            *startAbsLineNumber = i + self.totalScrollbackOverflow + 1;
            foundStart = YES;
            break;
        }
        [data replaceBytesInRange:NSMakeRange(0, 0)
                        withBytes:line
                           length:self.width * sizeof(screen_char_t)];
    }
    if (!foundStart) {
        *startAbsLineNumber = i + self.totalScrollbackOverflow + 1;
    }
    BOOL done = NO;
    for (i = lineNumber; !done && i < self.numberOfLines && i < lineNumber + kMaxRadius; i++) {
        const screen_char_t *line = [self getLineAtIndex:i];
        int length = self.width;
        done = line[length].code == EOL_HARD;
        if (done) {
            // Remove trailing newlines
            while (length > 0 && line[length - 1].code == 0 && !line[length - 1].complexChar) {
                --length;
            }
        }
        [data appendBytes:line length:length * sizeof(screen_char_t)];
    }

    return [[iTermStringLine alloc] initWithScreenChars:data.mutableBytes
                                                 length:data.length / sizeof(screen_char_t)];
}

- (void)enumerateLinesInRange:(NSRange)range
                        block:(void (^)(int,
                                        ScreenCharArray *,
                                        iTermImmutableMetadata,
                                        BOOL *))block {
    NSInteger i = range.location;
    const NSInteger lastLine = NSMaxRange(range);
    const NSInteger numLinesInLineBuffer = [self.linebuffer numLinesWithWidth:self.currentGrid.size.width];
    const int width = self.width;
    while (i < lastLine) {
        if (i < numLinesInLineBuffer) {
            [self.linebuffer enumerateLinesInRange:NSMakeRange(i, MAX(0, MIN(numLinesInLineBuffer, lastLine) - i))
                                             width:width
                                             block:block];
            i = numLinesInLineBuffer;
            continue;
        }
        BOOL stop = NO;
        const int screenIndex = i - numLinesInLineBuffer;
        block(i,
              [self screenCharArrayAtScreenIndex:screenIndex],
              [self.currentGrid immutableMetadataAtLineNumber:screenIndex],
              &stop);
        if (stop) {
            return;
        }
        i += 1;
    }
}

- (int)numberOfLinesDroppedWhenEncodingContentsIncludingGrid:(BOOL)includeGrid
                                                     encoder:(id<iTermEncoderAdapter>)encoder
                                              intervalOffset:(long long *)intervalOffsetPtr
                                                   unlimited:(BOOL)unlimited {
    // We want 10k lines of history at 80 cols, and fewer for small widths, to keep the size
    // reasonable.
    const int maxLines80 = [iTermAdvancedSettingsModel maxHistoryLinesToRestore];
    const int effectiveWidth = self.width ?: 80;
    const int maxArea = maxLines80 * (includeGrid ? 80 : effectiveWidth);
    const int maxLines = MAX(1000, maxArea / effectiveWidth);

    // Make a copy of the last blocks of the line buffer; enough to contain at least |maxLines|.
    LineBuffer *temp;
    if (unlimited) {
        temp = [self.linebuffer copy];
    } else {
        temp = [self.linebuffer copyWithMinimumLines:maxLines
                                             atWidth:effectiveWidth];
    }

    // Offset for intervals so 0 is the first char in the provided contents.
    int linesDroppedForBrevity = ([self.linebuffer numLinesWithWidth:effectiveWidth] -
                                  [temp numLinesWithWidth:effectiveWidth]);
    long long intervalOffset =
    -(linesDroppedForBrevity + self.cumulativeScrollbackOverflow) * (self.width + 1);

    if (includeGrid) {
        int numLines;
        if ([iTermAdvancedSettingsModel runJobsInServers]) {
            numLines = self.currentGrid.size.height;
        } else {
            numLines = [self.currentGrid numberOfLinesUsed];
        }
        [self.currentGrid appendLines:numLines toLineBuffer:temp];
    }
    [temp commitLastBlock];
    [temp encode:encoder maxLines:maxLines80];
    *intervalOffsetPtr = intervalOffset;
    return linesDroppedForBrevity;
}

#pragma mark - Shell Integration

- (id<VT100ScreenMarkReading>)lastCommandMark {
    DLog(@"Searching for last command mark...");
    if (_lastCommandMark) {
        DLog(@"Return cached mark %@", _lastCommandMark);
        return _lastCommandMark;
    }
    NSEnumerator *enumerator = [self.intervalTree reverseLimitEnumerator];
    NSArray *objects = [enumerator nextObject];
    int numChecked = 0;
    while (objects && numChecked < 500) {
        for (id<IntervalTreeObject> obj in objects) {
            if ([obj isKindOfClass:[VT100ScreenMark class]]) {
                id<VT100ScreenMarkReading> mark = (id<VT100ScreenMarkReading>)obj;
                if (mark.firstLineOfCommand) {
                    DLog(@"Found mark %@ in line number range %@", mark,
                         VT100GridRangeDescription([self lineNumberRangeOfInterval:obj.entry.interval]));
                    // Fill the cache directly: the mutable state's setter would queue an update for
                    // the main thread, which does this same search itself and gets the cached value
                    // at the next sync anyway.
                    _lastCommandMark = mark;
                    return mark;
                }
            }
            ++numChecked;
        }
        objects = [enumerator nextObject];
    }

    DLog(@"No last command mark found");
    return nil;
}

// Range from start of last command to the cursor.
- (VT100GridCoordRange)commandRange {
    const long long offset = self.cumulativeScrollbackOverflow;
    if (self.commandStartCoord.x < 0) {
        return VT100GridCoordRangeMake(-1, -1, -1, -1);
    } else {
        return VT100GridCoordRangeMake(self.commandStartCoord.x,
                                       MAX(0, self.commandStartCoord.y - offset),
                                       self.currentGrid.cursorX,
                                       self.currentGrid.cursorY + self.numberOfScrollbackLines);
    }
}

- (VT100GridCoordRange)extendedCommandRange {
    const VT100GridCoordRange basicRange = [self commandRange];
    if (basicRange.start.x < 0) {
        return basicRange;
    }

    iTermTextExtractor *extractor = [[iTermTextExtractor alloc] initWithDataSource:self];
    const VT100GridCoord firstNull = [extractor searchFrom:basicRange.end forward:YES forCharacterMatchingFilter:^BOOL(screen_char_t c, VT100GridCoord coord) {
        return c.code == 0 && !c.complexChar && !c.image;
    }];
    if (firstNull.x < 0) {
        return basicRange;
    }
    return (VT100GridCoordRange) {
        .start = basicRange.start,
        .end = firstNull
    };
}

- (BOOL)haveCommandInRange:(VT100GridCoordRange)range {
    if (range.start.x == -1) {
        return NO;
    }

    // If semantic history goes nuts and the end-of-command code isn't received (which seems to be a
    // common problem, probably because of buggy old versions of SH scripts) , the command can grow
    // without bound. We'll limit the length of a command to avoid performance problems.
    const int kMaxLines = 50;
    if (range.end.y - range.start.y > kMaxLines) {
        range.end.y = range.start.y + kMaxLines;
    }
    const int width = self.width;
    range.end.x = MIN(range.end.x, width - 1);
    range.start.x = MIN(range.start.x, width - 1);

    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:self];
    return [extractor haveNonWhitespaceInFirstLineOfRange:VT100GridWindowedRangeMake(range, 0, 0)];
}

// Where `mark`'s output begins: the coordinate recorded at FTCS C, or failing that the line after
// the mark. The mark covers only the prompt's first line, so the fallback can land on a later prompt
// line or a command continuation line.
- (VT100GridCoord)startOfOutputForCommandMark:(id<VT100ScreenMarkReading>)mark {
    BOOL ok = NO;
    const VT100GridCoord outputStart = VT100GridCoordFromAbsCoord(mark.outputStart, self.cumulativeScrollbackOverflow, &ok);
    if (ok) {
        return outputStart;
    }
    VT100GridCoord start = [self coordRangeForInterval:mark.entry.interval].end;
    start.x = 0;
    start.y++;
    return start;
}

- (VT100GridCoordRange)rangeOfOutputForCommandMark:(id<VT100ScreenMarkReading>)mark {
    id<VT100ScreenMarkReading> nextScreenMark = [self nextNonDescendantPromptMarkAfter:mark];
    if (nextScreenMark) {
        VT100GridCoordRange range;
        range.start = [self startOfOutputForCommandMark:mark];
        range.end = [self coordRangeForInterval:nextScreenMark.entry.interval].start;
        if (nextScreenMark.lineStyle) {
            DLog(@"Move end up one line for line-style mark at next prompt");
            range.end.y -= 1;
        }
        // Ensure end is not before start to avoid negative range lengths.
        if (range.end.y < range.start.y) {
            range.end.y = range.start.y;
            range.end.x = range.start.x;
        }
        return range;
    }

    // Command must still be running with no subsequent prompt.
    VT100GridCoordRange range;
    range.start = [self startOfOutputForCommandMark:mark];
    range.end.x = 0;
    range.end.y = self.numberOfLines - self.height + [self.currentGrid numberOfLinesUsed];
    return range;
}

- (VT100GridRange)lineRangeOfOutputForCoordRange:(VT100GridCoordRange)coordRange {
    // The coord range is half-open. When it ends at column 0, which is where
    // the next prompt begins, its last line holds none of the output. Output
    // with no trailing newline shares that line with the prompt and is not
    // counted, which matches what Copy Output selects.
    const int location = MAX(0, coordRange.start.y);
    const int endY = coordRange.end.x > 0 ? coordRange.end.y + 1 : coordRange.end.y;
    const int length = MAX(0, endY - location);
    return VT100GridRangeMake(location, length);
}

- (NSIndexSet *)foldsInRange:(VT100GridRange)gridRange {
    const NSRange absLineRange = NSMakeRange(gridRange.location + self.cumulativeScrollbackOverflow,
                                             gridRange.length);
    NSArray<iTermFoldMark *> *foldMarks = [self foldMarksInRange:absLineRange max:NSUIntegerMax];
    NSMutableIndexSet *indexSet = [NSMutableIndexSet indexSet];
    [foldMarks enumerateObjectsUsingBlock:^(iTermFoldMark *foldMark, NSUInteger idx, BOOL * _Nonnull stop) {
        const int line = [self coordRangeForInterval:foldMark.entry.interval].start.y;
        if (line >= 0) {
            [indexSet addIndex:line];
        }
    }];
    return indexSet;
}

- (NSArray<id<iTermFoldMarkReading>> *)foldMarksInRange:(VT100GridRange)range {
    return [self foldMarksInRange:NSMakeRange(MAX(0, range.location) + self.cumulativeScrollbackOverflow, range.length)
                              max:NSUIntegerMax];
}

- (NSArray<id<iTermImageMarkReading>> *)imageMarksInRange:(VT100GridRange)range {
    return [self imageMarksInRange:NSMakeRange(MAX(0, range.location) + self.cumulativeScrollbackOverflow, range.length)
                              max:NSUIntegerMax];
}

- (id<VT100ScreenMarkReading> _Nullable)screenMarkOnLine:(int)line {
    return [VT100ScreenMark castFrom:self.markCache[self.cumulativeScrollbackOverflow + line]];
}

- (id<iTermMark>)drawableMarkOnLine:(int)line {
    id obj = self.markCache[self.cumulativeScrollbackOverflow + line];
    if (!obj) {
        return nil;
    }
    if ([obj isKindOfClass:[VT100ScreenMark class]]) {
        return obj;
    }
    return nil;
}

- (id<VT100ScreenMarkReading>)penultimateCommandMark {
    int skip = 1;
    for (NSArray *objects in [self.intervalTree reverseEnumerator]) {
        id<VT100ScreenMarkReading> mark = [objects it_objectPassingTest:^BOOL(id element, NSUInteger index, BOOL *stop) {
            if (![element conformsToProtocol:@protocol(VT100ScreenMarkReading)]) {
                return NO;
            }
            id<VT100ScreenMarkReading> temp = element;
            return temp.isPrompt;
        }];
        if (mark) {
            if (skip == 0) {
                return mark;
            } else {
                skip -= 1;
            }
        }
    }
    return nil;
}

- (id<VT100ScreenMarkReading>)commandMarkAtOrBeforeLine:(int)line {
    const int width = self.width;
    long long pos = [self intervalForGridCoordRange:VT100GridCoordRangeMake(width - 1,
                                                                            line,
                                                                            width - 1,
                                                                            line)].location;
    if (pos < 0) {
        return nil;
    }
    for (NSArray *objects in [self.intervalTree reverseEnumeratorAt:pos]) {
        id<VT100ScreenMarkReading> mark = [objects it_objectPassingTest:^BOOL(id element, NSUInteger index, BOOL *stop) {
            if (![element conformsToProtocol:@protocol(VT100ScreenMarkReading)]) {
                return NO;
            }
            id<VT100ScreenMarkReading> temp = element;
            return temp.isPrompt;
        }];
        if (mark) {
            return mark;
        }
    }
    return nil;
}

- (NSArray<id<PTYAnnotationReading>> *)annotationsOnAbsLine:(long long)absLine {
    return [[self.intervalTree objectsInInterval:[self intervalForGridAbsCoordRange:VT100GridAbsCoordRangeMake(0, absLine, self.width, absLine)]] filteredArrayUsingBlock:^BOOL(id<IntervalTreeImmutableObject> anObject) {
        return [anObject conformsToProtocol:@protocol(PTYAnnotationReading)];
    }];
}

- (id<VT100ScreenMarkReading>)promptMarkAfterScreenMark:(id<VT100ScreenMarkReading>)predecessor {
    if (!predecessor) {
        return nil;
    }
    const long long pos = MAX(0, predecessor.entry.interval.limit);

    for (NSArray *objects in [self.intervalTree forwardLocationEnumeratorAt:pos]) {
        id<VT100ScreenMarkReading> mark = [objects it_objectPassingTest:^BOOL(id element, NSUInteger index, BOOL *stop) {
            if (![element conformsToProtocol:@protocol(VT100ScreenMarkReading)]) {
                return NO;
            }
            id<VT100ScreenMarkReading> temp = element;
            return temp.isPrompt;
        }];
        if (mark) {
            return mark;
        }
    }
    return nil;
}

- (id<VT100ScreenMarkReading>)nextNonDescendantPromptMarkAfter:(id<VT100ScreenMarkReading>)anchor {
    if (!anchor) {
        return nil;
    }
    NSString *anchorAid = anchor.aid;
    if (!anchorAid) {
        // Anchor has no aid: nothing to filter by. Match legacy behavior.
        return [self promptMarkAfterScreenMark:anchor];
    }
    // Each prompt mark carries its full ancestor chain (captured at A time),
    // so descendant testing is a direct membership check. No need to walk
    // the interval tree to dereference parents, which means folds and
    // ancestor pruning don't break the answer.
    const long long pos = MAX(0, anchor.entry.interval.limit);
    for (NSArray *objects in [self.intervalTree forwardLocationEnumeratorAt:pos]) {
        for (id element in objects) {
            if (![element conformsToProtocol:@protocol(VT100ScreenMarkReading)]) {
                continue;
            }
            id<VT100ScreenMarkReading> candidate = element;
            if (!candidate.isPrompt) {
                continue;
            }
            if ([candidate.ancestorAids containsObject:anchorAid]) {
                continue;
            }
            return candidate;
        }
    }
    return nil;
}

- (id<VT100ScreenMarkReading>)screenMarkAfterScreenMark:(id<VT100ScreenMarkReading>)predecessor {
    if (!predecessor) {
        return nil;
    }
    const long long pos = MAX(0, predecessor.entry.interval.limit);

    for (NSArray *objects in [self.intervalTree forwardLocationEnumeratorAt:pos]) {
        id<VT100ScreenMarkReading> mark = [objects it_objectPassingTest:^BOOL(id element, NSUInteger index, BOOL *stop) {
            return [element conformsToProtocol:@protocol(VT100ScreenMarkReading)];
        }];
        if (mark) {
            return mark;
        }
    }
    return nil;
}

- (id<VT100ScreenMarkReading> _Nullable)screenMarkBeforeScreenMark:(id<VT100ScreenMarkReading>)successor {
    if (!successor) {
        return nil;
    }
    const long long pos = MAX(1, successor.entry.interval.location) - 1;

    for (NSArray *objects in [self.intervalTree reverseEnumeratorAt:pos]) {
        id<VT100ScreenMarkReading> mark = [objects it_objectPassingTest:^BOOL(id element, NSUInteger index, BOOL *stop) {
            return [element conformsToProtocol:@protocol(VT100ScreenMarkReading)];
        }];
        if (mark) {
            return mark;
        }
    }
    return nil;
}

// If mustHaveCommand is NO then a prompt with a not-yet-run command is sufficient.
- (id<VT100ScreenMarkReading>)commandMarkAt:(VT100GridCoord)coord
                            mustHaveCommand:(BOOL)mustHaveCommand
                                      range:(out VT100GridWindowedRange *)rangeOut {
    if (coord.y < 0 || coord.y >= self.numberOfLines) {
        return nil;
    }

    id<VT100ScreenMarkReading> mark = [self screenMarkOnLine:coord.y];
    if (!mark) {
        return nil;
    }

    IntervalTreeEntry *entry = mark.entry;
    if (!entry || !entry.interval) {
        return nil;
    }

    const VT100GridCoordRange range = [self coordRangeForInterval:entry.interval];
    if (mustHaveCommand && mark.firstLineOfCommand == nil) {
        return nil;
    }
    if (mark.promptRange.start.x >= 0 && VT100GridCoordRangeContainsCoord(range, coord)) {
        if (rangeOut) {
            rangeOut->columnWindow = VT100GridRangeMake(-1, -1);
            rangeOut->coordRange = VT100GridCoordRangeFromAbsCoordRange(mark.promptRange, self.cumulativeScrollbackOverflow);
        }
        return mark;
    }
    return nil;
}

- (id<iTermPathMarkReading>)pathMarkAt:(VT100GridCoord)coord {
    NSArray<id<IntervalTreeImmutableObject>> *objects = [self intervalTreeObjectsAtCoord:VT100GridAbsCoordFromCoord(coord, self.cumulativeScrollbackOverflow)];
    for (id<IntervalTreeImmutableObject> object in objects) {
        if ([object conformsToProtocol:@protocol(iTermPathMarkReading)]) {
            return (id<iTermPathMarkReading>)object;
        }
    }
    return nil;
}

- (NSArray<id<IntervalTreeImmutableObject>> *)intervalTreeObjectsAtCoord:(VT100GridAbsCoord)coord {
    const VT100GridAbsCoordRange absRange = VT100GridAbsCoordRangeMake(coord.x, coord.y, coord.x + 1, coord.y);
    Interval *interval = [self intervalForGridAbsCoordRange:absRange];
    return [_intervalTree objectsInInterval:interval];
}

- (NSString *)commandInRange:(VT100GridCoordRange)range {
    return [self commandInRange:range maxLines:50];
}

- (NSString *)currentCommandText {
    const VT100GridCoordRange commandRange = self.commandRange;
    if (commandRange.start.x < 0) {
        return nil;
    }
    return [self commandInRange:commandRange];
}

- (NSString *)commandInRange:(VT100GridCoordRange)range maxLines:(int)maxLines {
    if (range.start.x == -1) {
        return nil;
    }
    if (range.end.y - range.start.y > maxLines) {
        range.end.y = range.start.y + maxLines;
    }
    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:self];
    NSString *command = [extractor contentInRange:VT100GridWindowedRangeMake(range, 0, 0)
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
    NSRange newline = [command rangeOfString:@"\n"];
    if (newline.location != NSNotFound) {
        command = [command substringToIndex:newline.location];
    }

    return [command it_stringByTrimmingLeadingWhitespace];
}

- (id<IntervalTreeImmutableObject>)lastMarkMustBePrompt:(BOOL)wantPrompt class:(Class)theClass {
    NSEnumerator *enumerator = [self.intervalTree reverseLimitEnumerator];
    NSArray *objects = [enumerator nextObject];
    while (objects) {
        for (id obj in objects) {
            if ([obj isKindOfClass:theClass]) {
                if (wantPrompt && [obj isPrompt]) {
                    return obj;
                } else if (!wantPrompt) {
                    return obj;
                }
            }
        }
        objects = [enumerator nextObject];
    }
    return nil;
}

- (id<IntervalTreeImmutableObject>)firstMarkMustBePrompt:(BOOL)wantPrompt class:(Class)theClass {
    NSEnumerator *enumerator = [self.intervalTree forwardLocationEnumeratorAt:0];
    NSArray *objects = [enumerator nextObject];
    while (objects) {
        for (id obj in objects) {
            if ([obj isKindOfClass:theClass]) {
                if (wantPrompt && [obj isPrompt]) {
                    return obj;
                } else if (!wantPrompt) {
                    return obj;
                }
            }
        }
        objects = [enumerator nextObject];
    }
    return nil;
}

- (NSString *)workingDirectoryOnLine:(int)line {
    id<VT100WorkingDirectoryReading> workingDirectory =
        [self objectOnOrBeforeLine:line ofClass:[VT100WorkingDirectory class]];
    return workingDirectory.workingDirectory;
}

- (id<VT100RemoteHostReading>)lastRemoteHost {
    // -lastRemoteHost runs on every OSC 133 prompt (via addMarksForPathsInRange:).
    // lastMarkMustBePrompt: scans the whole interval tree when no mark of the
    // class is present, and on a local session there is never a VT100RemoteHost
    // mark, so the uncached version walked every mark on every prompt. Cache the
    // result, including the nil ("no host") case. Only adding or removing a
    // VT100RemoteHost mark can change the answer, so the cache survives the
    // prompt/screen-mark churn of a redrawing TUI; a removed cached mark is
    // detected by its niled entry. See issue 12992.
    if (_lastRemoteHostCacheValid &&
        (_cachedLastRemoteHost == nil || _cachedLastRemoteHost.entry != nil)) {
        return _cachedLastRemoteHost;
    }
    _cachedLastRemoteHost =
        (id<VT100RemoteHostReading>)[self lastMarkMustBePrompt:NO class:[VT100RemoteHost class]];
    _lastRemoteHostCacheValid = YES;
    return _cachedLastRemoteHost;
}

- (id<VT100ScreenMarkReading>)lastPromptMark {
    return (id<VT100ScreenMarkReading>)[self lastMarkMustBePrompt:YES class:[VT100ScreenMark class]];
}

- (id<VT100ScreenMarkReading>)firstPromptMark {
    return (id<VT100ScreenMarkReading>)[self firstMarkMustBePrompt:YES class:[VT100ScreenMark class]];
}

- (id<VT100ScreenMarkReading>)firstScreenMark {
    return (id<VT100ScreenMarkReading>)[self firstMarkMustBePrompt:NO class:[VT100ScreenMark class]];
}

- (id<VT100ScreenMarkReading>)lastScreenMark {
    return (id<VT100ScreenMarkReading>)[self lastMarkMustBePrompt:NO class:[VT100ScreenMark class]];
}

#pragma mark - Colors

- (int)colorMapKeyForTerminalColorIndex:(VT100TerminalColorIndex)n {
    switch (n) {
        case VT100TerminalColorIndexText:
            return kColorMapForeground;
        case VT100TerminalColorIndexBackground:
            return kColorMapBackground;
        case VT100TerminalColorIndexCursor:
            return kColorMapCursor;
        case VT100TerminalColorIndexSelectionBackground:
            return kColorMapSelection;
        case VT100TerminalColorIndexSelectionForeground:
            return kColorMapSelectedText;
        case VT100TerminalColorIndexFirst8BitColorIndex:
        case VT100TerminalColorIndexLast8BitColorIndex:
            break;
    }
    if (n < 0 || n > 255) {
        return -1;
    } else {
        return kColorMap8bitBase + n;
    }
}

#pragma mark - Double Buffer

- (iTermTemporaryDoubleBufferedGridController *)temporaryDoubleBuffer {
    if (!self.config.reduceFlicker && !_temporaryDoubleBuffer.appliesWithoutReduceFlicker) {
        return nil;
    }
    return _temporaryDoubleBuffer;
}

- (iTermTemporaryDoubleBufferedGridController *)unconditionalTemporaryDoubleBuffer {
    return _temporaryDoubleBuffer;
}

- (void)performBlockWithSavedGrid:(void (^)(id<PTYTextViewSynchronousUpdateStateReading> _Nullable state))block {
    if (!self.realCurrentGrid && self.temporaryDoubleBuffer.savedState) {
        // Swap in saved state.
        self.realCurrentGrid = self.currentGrid;
        self.currentGrid = self.temporaryDoubleBuffer.savedState.grid;

        block(self.temporaryDoubleBuffer.savedState);

        // Restore original state.
        self.currentGrid = self.realCurrentGrid;
        self.realCurrentGrid = nil;
        return;
    }

    // Regular behavior.
    block(nil);
}

#pragma mark - Advanced Prefs

- (BOOL)terminalIsTrusted {
    const BOOL result = ![iTermAdvancedSettingsModel disablePotentiallyInsecureEscapeSequences];
    DLog(@"terminalIsTrusted returning %@", @(result));
    return result;
}

#pragma mark - SSH State

- (NSDictionary *)savedState {
    NSSet *tabStops = self.tabStops ?: [NSSet set];
    NSSet *lineDrawingCharacterSets = self.charsetUsesLineDrawingMode ?: [NSSet set];

    return [@{ VT100ScreenTerminalStateKeyVT100Terminal: self.terminalState ?: @{},
               VT100ScreenTerminalStateKeySavedColors: self.colorMap.savedColorsSlot.plist ?: @{},
               VT100ScreenTerminalStateKeyTabStops: [tabStops allObjects],
               VT100ScreenTerminalStateKeyLineDrawingCharacterSets: [lineDrawingCharacterSets allObjects],
               VT100ScreenTerminalStateKeyRemoteHost: (self.lastRemoteHost ?: [VT100RemoteHost localhost]).dictionaryValue,
               VT100ScreenTerminalStateKeyPath: [self currentWorkingDirectory] ?: [NSNull null],
    } dictionaryByRemovingNullValues];
}

- (NSString *)currentWorkingDirectory {
    return [self workingDirectoryOnLine:self.numberOfLines];
}

#pragma mark - Development

- (NSString *)compactLineDumpWithHistoryAndContinuationMarksAndLineNumbers {
    NSMutableString *string =
        [NSMutableString stringWithString:[self.linebuffer compactLineDumpWithWidth:self.width andContinuationMarks:YES]];
    NSMutableArray *lines = [[string componentsSeparatedByString:@"\n"] mutableCopy];
    long long absoluteLineNumber = self.totalScrollbackOverflow;
    if (string.length) {
        for (int i = 0; i < lines.count; i++) {
            lines[i] = [NSString stringWithFormat:@"%8lld:        %@", absoluteLineNumber++, lines[i]];
        }

        [lines addObject:@"- end of history -"];
    }
    NSString *gridDump = [self.currentGrid compactLineDumpWithContinuationMarks];
    NSArray *gridLines = [gridDump componentsSeparatedByString:@"\n"];
    for (int i = 0; i < gridLines.count; i++) {
        [lines addObject:[NSString stringWithFormat:@"%8lld (%04d): %@", absoluteLineNumber++, i, gridLines[i]]];
    }
    return [lines componentsJoinedByString:@"\n"];
}

- (NSString *)compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects {
    NSMutableString *string =
        [NSMutableString stringWithString:[self.linebuffer compactLineDumpWithWidth:self.width andContinuationMarks:YES]];
    NSMutableArray *lines = [[string componentsSeparatedByString:@"\n"] mutableCopy];
    long long absoluteLineNumber = self.totalScrollbackOverflow;
    if (string.length) {
        for (int i = 0; i < lines.count; i++) {
            NSString *ito = [self debugStringForIntervalTreeObjectsOnLine:i];
            NSString *ea = [self debugStringForExtendedAttributesOnLine:i];
            lines[i] = [NSString stringWithFormat:@"%8lld:        %@%@%@", absoluteLineNumber++, lines[i], ito, ea];
        }

        [lines addObject:@"- end of history -"];
    }
    NSString *gridDump = [self.currentGrid compactLineDumpWithContinuationMarks];
    NSArray *gridLines = [gridDump componentsSeparatedByString:@"\n"];
    for (int i = 0; i < gridLines.count; i++) {
        NSString *ito = [self debugStringForIntervalTreeObjectsOnLine:i + self.numberOfScrollbackLines];
        NSString *ea = [self debugStringForExtendedAttributesOnLine:i + self.numberOfScrollbackLines];
        [lines addObject:[NSString stringWithFormat:@"%8lld (%04d): %@%@%@", absoluteLineNumber++, i, gridLines[i], ito, ea]];
    }
    return [lines componentsJoinedByString:@"\n"];
}

- (NSString *)debugStringForIntervalTreeObjectsOnLine:(int)line {
    const long long offset = self.cumulativeScrollbackOverflow;
    NSMutableArray<NSString *> *strings = [NSMutableArray array];
    const VT100GridAbsCoordRange absRange = VT100GridAbsCoordRangeMake(0, line + offset, self.width, line + offset);
    Interval *interval = [self intervalForGridAbsCoordRange:absRange];
    for (id<IntervalTreeImmutableObject> object in [_intervalTree objectsInInterval:interval]) {
        [strings addObject:[object shortDebugDescription]];
    }
    if (strings.count == 0) {
        return @"";
    }
    return [NSString stringWithFormat:@"ITOs: %@", [strings componentsJoinedByString:@", "]];
}

- (NSString *)debugStringForExtendedAttributesOnLine:(int)line {
    iTermExternalAttributeIndex *eaindex = [self externalAttributeIndexForLine:line];
    if (!eaindex) {
        return @"";
    }
    return [@" " stringByAppendingString:eaindex.description];
}

#pragma mark - iTermTextDataSource

// Whether the grid's first line begins with a double-width-character right half
// (or a spacer preceding one), which the last scrollback line is rendered joined
// with. Consumed by both screenCharArrayForLine: and contentIdentityForLine: so
// they agree on that boundary row's content and its identity.
- (BOOL)gridTopIsDWCEligible {
    const screen_char_t *firstGridLine = [self.currentGrid immutableScreenCharsAtLineNumber:0];
    const int gridWidth = self.currentGrid.size.width;
    return (firstGridLine != nil &&
            gridWidth > 1 &&
            (ScreenCharIsDWC_RIGHT(firstGridLine[1]) ||
             (ScreenCharIsDWL_SPACER(firstGridLine[1]) &&
              gridWidth > 2 &&
              ScreenCharIsDWC_RIGHT(firstGridLine[2]))));
}

- (ScreenCharArray *)screenCharArrayForLine:(int)line {
    return [self screenCharArrayForLine:line deriveLineAttribute:YES];
}

- (void)enumerateEOLsOfLinesInRange:(NSRange)range block:(void (^ NS_NOESCAPE)(int))block {
    const int width = self.width;
    const NSInteger numLinesInLineBuffer = [self.linebuffer numLinesWithWidth:self.currentGrid.size.width];
    __block NSInteger line = range.location;
    const NSInteger end = NSMaxRange(range);
    if (line < numLinesInLineBuffer) {
        // See -screenCharArrayForLine:deriveLineAttribute:, which pads the last line of the
        // scrollback and so can change its EOL.
        const BOOL eligibleForDWC = [self gridTopIsDWCEligible];
        const NSInteger count = MIN(end, numLinesInLineBuffer) - line;
        [self.linebuffer enumerateEOLsOfLinesInRange:NSMakeRange(line, count)
                                               width:width
                                               block:^(int eol, int length, BOOL *stop) {
            if (line == numLinesInLineBuffer - 1 && eligibleForDWC && eol == EOL_SOFT && length < width) {
                block(EOL_DWC);
            } else {
                block(eol);
            }
            line += 1;
        }];
    }
    for (; line < end; line++) {
        block([self screenCharArrayIgnoringLineAttributeForLine:line].eol);
    }
}

- (ScreenCharArray *)screenCharArrayIgnoringLineAttributeForLine:(int)line {
    return [self screenCharArrayForLine:line deriveLineAttribute:NO];
}

// A grid row's external attributes cover only that row, so deriving its line attribute is cheap
// and grid rows always get it.
- (ScreenCharArray *)screenCharArrayForLine:(int)line deriveLineAttribute:(BOOL)deriveLineAttribute {
    const NSInteger numLinesInLineBuffer = [self.linebuffer numLinesWithWidth:self.currentGrid.size.width];
    if (line < numLinesInLineBuffer) {
        const BOOL eligibleForDWC = (line == numLinesInLineBuffer - 1) && [self gridTopIsDWCEligible];
        return [self.linebuffer screenCharArrayForLine:line
                                                 width:self.width
                                              paddedTo:self.width
                                        eligibleForDWC:eligibleForDWC
                                   deriveLineAttribute:deriveLineAttribute];
    }
    return [self screenCharArrayAtScreenIndex:line - numLinesInLineBuffer];
}

- (iTermRowContentIdentity)contentIdentityForLine:(int)line {
    // Use one width for both the range check and the lookup so they can't
    // disagree and produce a bogus identity.
    const int width = self.width;
    const NSInteger numLinesInLineBuffer = [self.linebuffer numLinesWithWidth:width];
    if (line < numLinesInLineBuffer) {
        int64_t generation = 0;
        int64_t mutationCount = 0;
        int remainder = 0;
        if (![self.linebuffer getGeneration:&generation mutationCount:&mutationCount remainder:&remainder forLine:line width:width]) {
            // Should be unreachable given the range check above. Fall back to the
            // uncacheable sentinel (generation 0) rather than a bogus identity
            // that could collide with another failed lookup.
            DLog(@"getGeneration failed for line %@ of %@", @(line), @(numLinesInLineBuffer));
            return (iTermRowContentIdentity){ .source = iTermRowContentSourceHistory, .generation = 0, .mutationCount = 0, .remainder = 0 };
        }
        // The last scrollback row is rendered joined with the grid's leading DWC
        // (see screenCharArrayForLine:), so its content depends on the grid-top
        // DWC state even though the block is unchanged. Fold that into its identity.
        const BOOL eligibleForDWC = (line == numLinesInLineBuffer - 1) && [self gridTopIsDWCEligible];
        return (iTermRowContentIdentity){
            .source = iTermRowContentSourceHistory,
            .generation = generation,
            .mutationCount = mutationCount,
            .remainder = remainder,
            .width = width,
            .eligibleForDWC = eligibleForDWC
        };
    }
    return (iTermRowContentIdentity){
        .source = iTermRowContentSourceGrid,
        .generation = [self.currentGrid generationForLine:(int)(line - numLinesInLineBuffer)],
        .mutationCount = 0,
        .remainder = 0,
        .width = width
    };
}

// Returns the row AND its content identity in a single pass. Equivalent to calling
// screenCharArrayForLine: and contentIdentityForLine: back to back, but for a
// scrollback line it resolves the containing block once instead of twice (and
// computes numLinesWithWidth: and gridTopIsDWCEligible once). Used by the per-row
// draw cache's row build, which needs both.
- (ScreenCharArray *)screenCharArrayForLine:(int)line
                            contentIdentity:(out iTermRowContentIdentity *)identityOut {
    const int width = self.width;
    const NSInteger numLinesInLineBuffer = [self.linebuffer numLinesWithWidth:width];
    if (line < numLinesInLineBuffer) {
        const BOOL eligibleForDWC = (line == numLinesInLineBuffer - 1) && [self gridTopIsDWCEligible];
        int64_t generation = 0;
        int64_t mutationCount = 0;
        int remainder = 0;
        ScreenCharArray *sca = [self.linebuffer screenCharArrayForLine:line
                                                                 width:width
                                                              paddedTo:width
                                                        eligibleForDWC:eligibleForDWC
                                                            generation:&generation
                                                         mutationCount:&mutationCount
                                                             remainder:&remainder];
        if (identityOut) {
            if (!sca) {
                // Matches contentIdentityForLine:'s fallback: uncacheable sentinel
                // rather than a bogus identity that could collide.
                *identityOut = (iTermRowContentIdentity){ .source = iTermRowContentSourceHistory, .generation = 0, .mutationCount = 0, .remainder = 0 };
            } else {
                *identityOut = (iTermRowContentIdentity){
                    .source = iTermRowContentSourceHistory,
                    .generation = generation,
                    .mutationCount = mutationCount,
                    .remainder = remainder,
                    .width = width,
                    .eligibleForDWC = eligibleForDWC
                };
            }
        }
        return sca;
    }
    const int screenIndex = (int)(line - numLinesInLineBuffer);
    if (identityOut) {
        *identityOut = (iTermRowContentIdentity){
            .source = iTermRowContentSourceGrid,
            .generation = [self.currentGrid generationForLine:screenIndex],
            .mutationCount = 0,
            .remainder = 0,
            .width = width
        };
    }
    return [self screenCharArrayAtScreenIndex:screenIndex];
}

- (ScreenCharArray *)screenCharArrayAtScreenIndex:(int)index {
    const screen_char_t *line = [self.currentGrid immutableScreenCharsAtLineNumber:index];
    const int width = self.width;
    ScreenCharArray *array = [[ScreenCharArray alloc] initWithLine:line
                                                            length:width
                                                          metadata:[self.currentGrid immutableMetadataAtLineNumber:index]
                                                      continuation:line[width]
                                                          bidiInfo:[self.currentGrid bidiInfoForLine:index]];
    return array;
}

- (id<iTermExternalAttributeIndexReading>)externalAttributeIndexForLine:(int)y {
    iTermImmutableMetadata metadata = [self metadataOnLine:y];
    return iTermImmutableMetadataGetExternalAttributesIndex(metadata);
}

- (id)fetchLine:(int)line block:(id (^ NS_NOESCAPE)(ScreenCharArray *))block {
    ScreenCharArray *sca = [self screenCharArrayForLine:line];
    return block(sca);
}

- (long long)totalScrollbackOverflow {
    return self.cumulativeScrollbackOverflow;
}

- (NSDate *)dateForLine:(int)line {
    const NSInteger numLinesInLineBuffer = [self.linebuffer numLinesWithWidth:self.currentGrid.size.width];
    if (line < numLinesInLineBuffer) {
        const NSTimeInterval timestamp = [self.linebuffer metadataForLineNumber:line width:self.currentGrid.size.width].timestamp;
        if (!timestamp) {
            return nil;
        }
        return [NSDate dateWithTimeIntervalSinceReferenceDate:timestamp];
    }
    const NSTimeInterval timestamp = [self.currentGrid timestampForLine:line - numLinesInLineBuffer];
    if (!timestamp) {
        return nil;
    }
    return [NSDate dateWithTimeIntervalSinceReferenceDate:timestamp];
}

- (BOOL)isFirstLineOfBlock:(int)line {
    const NSInteger numLinesInLineBuffer = [self.linebuffer numLinesWithWidth:self.currentGrid.size.width];
    if (line >= numLinesInLineBuffer) {
        // Lines in the current grid are not part of any block.
        return NO;
    }
    return [self.linebuffer isFirstLineOfBlock:line width:self.currentGrid.size.width];
}

#pragma mark - VT100GridDelgate

- (iTermUnicodeNormalization)gridUnicodeNormalizationForm {
    return self.normalization;
}

- (void)gridCursorDidChangeLineFrom:(int)previous {
}

- (void)gridDidResize {
}

- (iTermExternalAttribute *)gridDefaultExternalAttribute {
    // Read-only state never fills cells.
    return nil;
}

- (void)gridDidAppendImageCodes:(NSIndexSet *)codes toLineBuffer:(LineBuffer *)lineBuffer {
    // Only the mutable state tracks images in history. A read-only grid appends to a line buffer
    // only to build a temporary copy.
}

- (void)gridWillScrollUpRowsFrom:(int)top
                         through:(int)bottom
                            grid:(VT100Grid *)grid
                  intoLineBuffer:(BOOL)intoLineBuffer {
    // Only the mutable state owns kitty graphics placements.
}

@end

