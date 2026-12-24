//
//  VT100ScreenMutableState.m
//  iTerm2
//
//  Created by George Nachman on 12/28/21.
//

#import "VT100ScreenMutableState.h"
#import "VT100ScreenMutableState+Private.h"
#import "iTermLoggingHelper.h"
#import "VT100ScreenMutableState+Resizing.h"
#import "VT100ScreenMutableState+TerminalDelegate.h"
#import "VT100ScreenState+Private.h"
#import "VT100ScreenState+RCDataSource.h"
#import "VT100ScreenMutableState+RCDataSource.h"

#import <stdatomic.h>

@implementation iTermSavedTreeRCDataSource
- (instancetype)initWithGuid:(NSString *)guid
                     backing:(id<iTermResilientCoordinateDataSource>)backing {
    self = [super init];
    if (self) {
        _guid = [guid copy];
        _backing = backing;
    }
    return self;
}
@end

#import "CapturedOutput.h"
#import "DebugLogging.h"
#import "iTermRateLimitedUpdate.h"
#import "NSArray+iTerm.h"
#import "NSData+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSHost+iTerm.h"
#import "NSStringITerm.h"
#import "PTYAnnotation.h"
#import "PTYTriggerEvaluator.h"
#import "TmuxStateParser.h"
#import "TmuxWindowOpener.h"
#import "VT100LineInfo.h"
#import "VT100RemoteHost.h"
#import "VT100ScreenConfiguration.h"
#import "VT100ScreenDelegate.h"
#import "VT100ScreenStateSanitizingAdapter.h"
#import "VT100WorkingDirectory.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermGCD.h"
#import "TaskNotifier.h"
#import "iTermImageMark.h"
#import "iTermIntervalTreeObserver.h"
#import "iTermOrderEnforcer.h"
#import "iTermTextExtractor.h"
#import "iTermTuple.h"
#import "iTermURLStore.h"

#import <stdatomic.h>

static const int64_t VT100ScreenMutableStateSideEffectFlagNeedsRedraw = (1 << 0);
static const int64_t VT100ScreenMutableStateSideEffectFlagIntervalTreeVisibleRangeDidChange = (1 << 1);
const int64_t VT100ScreenMutableStateSideEffectFlagDidReceiveLineFeed = (1 << 2);
static const int64_t VT100ScreenMutableStateSideEffectFlagLineBufferDidDropLines = (1 << 3);

@interface VT100ScreenTokenExecutorUpdate()

@property (nonatomic, readonly) BOOL dirty;
// Synchronized like the other fields: the mutation queue sets it, and fork reads it on the main
// thread.
@property (nonatomic, readwrite) NSInteger estimatedThroughput;

- (void)addBytesExecutedTotal:(NSInteger)total excludingInBandSignaling:(NSInteger)excludingInBandSignaling;
- (void)didHandleInput;

// Returns a copy and resets self.
- (VT100ScreenTokenExecutorUpdate *)fork;

@end

@implementation VT100ScreenMutableState {
    NSString *_uniqueIdentifier;
    // See -colorMapForLogging.
    iTermColorMap *_colorMapForLogging;
    NSInteger _colorMapForLoggingGeneration;
    // See imageCodesInHistory.
    NSMutableIndexSet *_imageCodesInHistory;
    // While positive, lines appended to a line buffer aren't taken to have entered history.
    int _imageCodeReportSuppressionCount;
    BOOL _terminalEnabled;
    VT100Terminal *_terminal;
    BOOL _echoProbeShouldSendPassword;
    _Atomic int _executorUpdatePending;
    VT100ScreenTokenExecutorUpdate *_executorUpdate;
    // Only for sessions on the shared queue; see executorUpdateClient.
    iTermPeriodicScheduler *_executorUpdateScheduler;
    BOOL _screenNeedsUpdate;
    BOOL _alertOnNextMark;
    // Whether a frame has been asked for since kitty images in the indexed color formats were
    // last given the current colors.
    BOOL _kittyIndexedColorFrameRequested;
    BOOL _runSideEffectAfterTopJoinFinishes;
    NSMutableArray<void (^)(void)> *_postTriggerActions;
    void (^_nextPromptBlock)(void);
    // Hostname most recently pushed to the delegate via screenCurrentHostDidChange.
    // Used to fire that side effect once per session even when the new mark equals
    // the tree's last-line host, so the main-thread hostname variable can be
    // refreshed if didFinishInitialization seeded it from a stale gethostname().
    NSString *_lastPushedHostname;
    // Locality and verification most recently pushed alongside _lastPushedHostname.
    // A change to either must reach the session even when user@host is the same,
    // since that's what decides whether a paste can upload. See issue 13117.
    VT100RemoteHostLocality _lastPushedLocality;
    BOOL _lastPushedLocalityVerified;
    // Open from a verified OSC 7 (one carrying a machineID verdict) until the
    // first of 133;B, 133;C, or input written to the pty. A tokenless OSC 7 in
    // that window is a third-party precmd hook (e.g. oh-my-zsh's
    // omz_termsupport_cwd) reporting the same prompt, possibly with a stale
    // $HOST, and must not override the verified host. Atomic because the main
    // thread reads it to skip notifying us on every write. See issue 13117.
    atomic_bool _verifiedOSC7WindowOpen;
    // Held while parsing and queueing tokens, so they are queued in the order they were parsed
    // when something besides the pty's thread parses (see -flushParserAsynchronously).
    NSLock *_parseLock;
    // The raw log as of the last read. Guarded by _parseLock.
    __weak iTermLoggingHelper *_rawLogger;
}

// Implemented by the superclass (VT100ScreenState), which owns the backing
// ivar. We only redeclare it here with a covariant NSMutableArray type.
@dynamic openAidStack;

- (BOOL)performingJoinedBlock {
    return _joinState.performingJoinedBlock;
}

// Process-wide one-shot for the "AcceptOSC7 is off" warning, so restoring N
// sessions that each report OSC 7 doesn't stack N modal alerts. Synchronized
// because sessions run on separate mutation queues.
static BOOL sOSC7DisabledWarningShown;

// Returns YES for the first caller per app run. Called at presentation time,
// after the AcceptOSC7 re-check, so the token is spent only when an alert is
// actually about to be shown.
+ (BOOL)consumeOSC7DisabledWarning {
    @synchronized (self) {
        if (sOSC7DisabledWarningShown) {
            return NO;
        }
        sOSC7DisabledWarningShown = YES;
        return YES;
    }
}

+ (void)resetOSC7DisabledWarningForTesting {
    @synchronized (self) {
        sOSC7DisabledWarningShown = NO;
    }
}

- (instancetype)initWithSideEffectPerformer:(id<VT100ScreenSideEffectPerforming>)performer {
    // With task I/O monitors, a session's reads don't stall other sessions, so its token
    // execution shouldn't either: each session gets a queue of its own, and joining one doesn't
    // stop the others (issue 13141).
    const BOOL ownsQueue = [TaskNotifier usesTaskIOMonitors];
    dispatch_queue_t queue = ownsQueue ? [iTermGCD newMutationQueue] : [iTermGCD mutationQueue];
    return [self initWithSideEffectPerformer:performer queue:queue ownsQueue:ownsQueue];
}

- (instancetype)initWithSideEffectPerformer:(id<VT100ScreenSideEffectPerforming>)performer
                                      queue:(dispatch_queue_t)queue
                                  ownsQueue:(BOOL)ownsQueue {
    self = [super initForMutationOnQueue:queue];
    if (self) {
        _uniqueIdentifier = [[NSUUID UUID] UUIDString];
        _bottommostFoldAbsLine = -1;
        _restoredCursorAbsLine = -1;
        _tmuxScrolledLines = [[iTermTmuxScrolledLinesTracker alloc] init];
        // The base class's initForMutationOnQueue: already set a fresh
        // _rcGuid (main-thread pool). Don't touch it here; the override of
        // -rcGuid below returns _uniqueIdentifier so the mutation-thread
        // pool gets its own stable guid distinct from the main-thread one.
        _pendingNonInitialPromptStart = nil;
        _excludedSubrangeTexts =
            [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality
                                  valueOptions:NSPointerFunctionsStrongMemory];
        _marksByAid = [NSMutableDictionary dictionary];
        // _openAidStack is owned and initialized by the base class
        // (VT100ScreenState) so the base's openAidStack getter sees it.
        _queue = queue;
        _joinState = [iTermGCD joinStateForQueue:queue];
        _executorUpdate = [[VT100ScreenTokenExecutorUpdate alloc] init];
        _ownsQueue = ownsQueue;
        if (!ownsQueue) {
            __weak __typeof(self) weakSelf = self;
            _executorUpdateScheduler = [[iTermPeriodicScheduler alloc] initWithQueue:queue period:1 / 120.0 block:^{
                [weakSelf updateExecutor];
            }];
        }
        _derivativeIntervalTree = [[IntervalTree alloc] init];
        _derivativeSavedIntervalTree = [[IntervalTree alloc] init];
        self.intervalTree =
        [[iTermEventuallyConsistentIntervalTree alloc] initWithSideEffectPerformer:self
                                                            derivativeIntervalTree:_derivativeIntervalTree];
        self.savedIntervalTree =
        [[iTermEventuallyConsistentIntervalTree alloc] initWithSideEffectPerformer:self
                                                            derivativeIntervalTree:_derivativeSavedIntervalTree];
        _terminal = [[VT100Terminal alloc] init];
        _sideEffectPerformer = performer;
        _setWorkingDirectoryOrderEnforcer = [[iTermOrderEnforcer alloc] init];
        _currentDirectoryDidChangeOrderEnforcer = [[iTermOrderEnforcer alloc] init];
        _previousCommandRange = VT100GridCoordRangeMake(-1, -1, -1, -1);
        _triggerEvaluator = [[PTYTriggerEvaluator alloc] initWithQueue:queue];
        _postTriggerActions = [NSMutableArray array];
        _parseLock = [[NSLock alloc] init];
        _triggerEvaluator.delegate = self;
        _triggerEvaluator.dataSource = self;
        const int defaultWidth = 80;
        const int defaultHeight = 25;
        self.primaryGrid = [[VT100Grid alloc] initWithSize:VT100GridSizeMake(defaultWidth,
                                                                             defaultHeight)
                                                  delegate:self];
        self.primaryGrid.defaultChar = _terminal.defaultChar;
        self.currentGrid = self.primaryGrid;

        [self setInitialTabStops];
        _tokenExecutor = [[iTermTokenExecutor alloc] initWithTerminal:_terminal
                                                     slownessDetector:_triggerEvaluator.triggersSlownessDetector
                                                                queue:_queue
                                                            ownsQueue:ownsQueue];
        _tokenExecutor.delegate = self;
        _echoProbe = [[iTermEchoProbe alloc] initWithQueue:_queue];
        _echoProbe.delegate = self;
        _escapeSequenceColorState = [[iTermEscapeSequenceColorState alloc] init];
        self.unconditionalTemporaryDoubleBuffer.delegate = self;
        _sanitizingAdapter = (VT100ScreenState *)[[VT100ScreenStateSanitizingAdapter alloc] initWithSource:self];
        self.linebuffer.delegate = self;
        _promptStateMachine = [[iTermPromptStateMachine alloc] init];
        _promptStateMachine.delegate = self;
        _primaryKittyImageController = [[iTermKittyImageController alloc] init];
        _primaryKittyImageController.delegate = self;
        _alternateKittyImageController = [[iTermKittyImageController alloc] init];
        _alternateKittyImageController.delegate = self;
        // Every scrollback line the alternate screen did not write is the main screen's, so only
        // the alternate screen's store records the lines its screen writes.
        _alternateKittyImageController.recordsScrollbackLinesItWrites = YES;
    }
    return self;
}

// ResilientCoordinateDataSource override — the mutation-thread pool uses
// uniqueIdentifier as its rcGuid, distinct from the base class's main-thread
// _rcGuid. ObjC method dispatch (not Swift extension) is required for the
// override to participate in protocol witness selection at runtime.
- (NSString *)rcGuid {
    return _uniqueIdentifier;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p sideEffectPerformer=%@>", NSStringFromClass([self class]), self, self.sideEffectPerformer];
}

// The block will be called twice, once for the mutable-thread copy and later with the main-thread copy.
- (void)mutateColorMap:(void (^)(iTermColorMap *colorMap))block {
    DLog(@"begin");
    // Mutate mutation thread instance.
    block([self mutableColorMap]);
    [self kittyIndexedColorsMayHaveChanged];
    DLog(@"Schedule side effect");

    // Schedule a side-effect to mutate the main-thread instance. It is ordered with the other side
    // effects, so each one sees the colors that were in effect when it was scheduled.
    // We have to use a no-delegate side effect because this can run before the delegate is assigned.
    //
    // It does not pause token execution: the mutation thread already has the new colors, and
    // pausing for every color change made programs that change colors often (tmux switching
    // cursor colors between panes, for example) very slow. Issue 13305. ColorMapMirrorPauseTests
    // checks this.
    //
    // Because it is unpaused, nothing it causes on the main thread may join the mutation thread,
    // and in particular nothing may resize a session. A color change can lead to a resize like
    // this:
    // 1. A tab closes.
    // 2. The newly revealed tab's session view's viewDidChangeEffectiveAppearance is called
    //    because macOS can decide to do that just then.
    // 3. Changing appearance causes colors to change to the dark mode/light mode variant.
    // 4. Side effects are run synchronously because reallyPerformBlockWithJoinedThreads:… calls
    //    TokenExecutor.executeSideEffectsImmediately(syncFirst:).
    // 5. You get here. The main-thread color map's delegate reports the new background.
    // 6. -[PseudoTerminal updateForTransparency:] shows or hides window borders, which changes the
    //    frame of the sessions.
    // To keep step 6 out of this side effect, -[PTYSession textViewBackgroundColorDidChangeFrom:to:]
    // defers the window's reaction to the next spin of the main queue.
    // ColorMapMirrorLayoutTests checks this.
    __weak __typeof(self) weakSelf = self;
    [self addNoDelegateSideEffect:^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            DLog(@"dealloced");
            return;
        }
        DLog(@"Run color map mutation side effect");
        iTermColorMap *mainThreadColorMap = (iTermColorMap *)strongSelf.mainThreadCopy.colorMap;
        mainThreadColorMap.delegate = strongSelf;
        block(mainThreadColorMap);
    } name:@"mutateColorMap"];
}

- (VT100ScreenTokenExecutorUpdate *)forkExecutorUpdate {
    return [_executorUpdate fork];
}

// Sessions on the shared queue only.
- (void)updateExecutor {
    VT100ScreenTokenExecutorUpdate *update = [_executorUpdate fork];

    // Not a side-effect since it might join.
    dispatch_async(dispatch_get_main_queue(), ^{
        id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;
        [delegate screenExecutorDidUpdate:update];
    });
}

- (VT100Terminal *)terminal {
    if (!self.terminalEnabled) {
        DLog(@"terminal disabled");
        return nil;
    }
    return _terminal;
}

- (void)setTerminalEnabled:(BOOL)enabled {
    if (enabled == _terminalEnabled) {
        return;
    }
    RLog(@"setTerminalEnabled:%@", @(enabled));
    _terminalEnabled = enabled;
    if (enabled) {
        _terminal.delegate = self;
        self.ansi = self.terminal.isAnsi;
        self.wraparoundMode = self.terminal.wraparoundMode;
        self.insert = self.terminal.insertMode;
        _commandRangeChangeJoiner = [iTermIdempotentOperationJoiner joinerWithScheduler:_tokenExecutor];
        _terminal.delegate = self;
        _tokenExecutor.delegate = self;
    } else {
        [_commandRangeChangeJoiner invalidate];
        _commandRangeChangeJoiner = nil;
        _tokenExecutor.delegate = nil;
        _terminal.delegate = nil;
    }
}

- (id)copyWithZone:(NSZone *)zone {
    return [[VT100ScreenState alloc] initWithState:self
                                       predecessor:self.mainThreadCopy];
}

- (VT100ScreenState *)copy {
    return [self copyWithZone:nil];
}

#pragma mark - Private

- (void)assertOnMutationThread {
    [iTermGCD assertSafeForMutationQueue:_queue];
}

#pragma mark - Internal

// Don't create an unpauser yourself. If the delegate is nil, your block
// doesn't get called to unpause. Use this instead unless you really know what
// you're doing.
- (void)addPausedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser))sideEffect
                       name:(NSString *)name {
    DLog(@"[side effects] %@ Add paused side effect %@", self.config.sessionGuid, name);
    iTermTokenExecutorUnpauser *unpauser = [_tokenExecutor pauseWithReason:name];
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addSideEffect:^{
        if (!weakSelf) {
            [unpauser unpause];
            return;
        }
        [weakSelf performPausedSideEffect:unpauser block:sideEffect name:name];
    }];
}

- (void)addUrgentSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect
                       name:(NSString *)name {
    DLog(@"[side effects] %@ Add urgent side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addUrgentSideEffect:^{
        DLog(@"[side effects] %@ Execute urgent side effect %@", weakSelf.config.sessionGuid, name);
        [weakSelf performSideEffect:sideEffect name:name];
    }];
}

- (void)addUrgentPausedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser))sideEffect
                             name:(NSString *)name {
    DLog(@"[side effects] %@ Add urgent paused side effect %@", self.config.sessionGuid, name);
    iTermTokenExecutorUnpauser *unpauser = [_tokenExecutor pauseWithReason:name];
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addUrgentSideEffect:^{
        if (!weakSelf) {
            [unpauser unpause];
            return;
        }
        [weakSelf performPausedSideEffect:unpauser block:sideEffect name:name];
    }];
}

// Paused variant of addReportSideEffect:: pauses like addPausedSideEffect: but
// schedules via addReportSideEffect so it does not disarm skip-sync.
- (void)addPausedReportSideEffect:(void (^)(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser))sideEffect
                             name:(NSString *)name {
    DLog(@"[side effects] %@ Add paused report side effect %@", self.config.sessionGuid, name);
    iTermTokenExecutorUnpauser *unpauser = [_tokenExecutor pauseWithReason:name];
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addReportSideEffect:^{
        if (!weakSelf) {
            [unpauser unpause];
            return;
        }
        [weakSelf performPausedSideEffect:unpauser block:sideEffect name:name];
    }];
}

- (void)addDeferredSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect
                         name:(NSString *)name {
    DLog(@"[side effects] %@ Add deferred side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addDeferredSideEffect:^{
        DLog(@"[side effects] Execute deferred side effect %@", name);
        [weakSelf performSideEffect:sideEffect name:name];
    }];
}

- (void)addSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect name:(NSString *)name {
    DLog(@"[side effects] %@ Add side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addSideEffect:^{
        DLog(@"[side effects] %@ Execute side effect %@", weakSelf.config.sessionGuid, name);
        [weakSelf performSideEffect:sideEffect name:name];
    }];
}


// Like addSideEffect:name: but for purely outbound report-send side effects.
// Does not invalidate the report skip-sync flag, so a burst of report queries
// coalesces to a single joined sync instead of one per query.
- (void)addReportSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect name:(NSString *)name {
    DLog(@"[side effects] %@ Add report side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addReportSideEffect:^{
        DLog(@"[side effects] %@ Execute report side effect %@", weakSelf.config.sessionGuid, name);
        [weakSelf performSideEffect:sideEffect name:name];
    }];
}

- (void)addNoDelegateSideEffect:(void (^)(void))sideEffect name:(NSString *)name {
    DLog(@"[side effects] %@ Add side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addSideEffect:^{
        [weakSelf reallyPerformSideEffect:^(id<VT100ScreenDelegate> delegate) { sideEffect(); }
                                 delegate:nil
                                     name:name];
    }];
}

- (void)addPausedNoDelegateSideEffect:(void (^)(iTermTokenExecutorUnpauser *unpauser))sideEffect
                                 name:(NSString *)name {
    DLog(@"[side effects] %@ Add side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    iTermTokenExecutorUnpauser *unpauser = [_tokenExecutor pauseWithReason:name];
    [_tokenExecutor addSideEffect:^{
        if (!weakSelf) {
            [unpauser unpause];
            return;
        }
        [weakSelf performPausedNoDelegateSideEffect:unpauser block:sideEffect name:name];
    }];
}

// Like addPausedNoDelegateSideEffect: but urgent, and the side effect runs even if self has been
// freed by the time it executes. Use it for a block that must always run, such as one that
// settles a promise.
- (void)addUrgentPausedNoDelegateSideEffect:(void (^)(iTermTokenExecutorUnpauser *unpauser))sideEffect
                                       name:(NSString *)name {
    DLog(@"[side effects] %@ Add urgent paused no-delegate side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    iTermTokenExecutorUnpauser *unpauser = [_tokenExecutor pauseWithReason:name];
    [_tokenExecutor addUrgentSideEffect:^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            DLog(@"[side effects] %@ running after dealloc", name);
            sideEffect(unpauser);
            return;
        }
        [strongSelf performPausedNoDelegateSideEffect:unpauser block:sideEffect name:name];
    }];
}

- (void)addIntervalTreeSideEffect:(void (^)(id<iTermIntervalTreeObserver> observer))sideEffect
                             name:(NSString *)name {
    DLog(@"[side effects] %@ Add interval tree side effect %@", self.config.sessionGuid, name);
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor addSideEffect:^{
        [weakSelf performIntervalTreeSideEffect:sideEffect name:name];
    }];
}

// Called on the mutation thread.
// Runs sideEffect asynchronously.
// No more tokens will be executed until it completes.
// The main thread will be stopped while running your side effect and you can safely access both
// mutation and main-thread data in it.
- (void)addJoinedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect name:(NSString *)name {
    DLog(@"[side effects] %@ Add joined side effect %@", self.config.sessionGuid, name);
    [self addJoinedSideEffect:sideEffect name:name urgent:NO];
}

- (void)addUrgentJoinedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect name:(NSString *)name {
    DLog(@"[side effects] %@ Add urgent joined side effect %@", self.config.sessionGuid, name);
    [self addJoinedSideEffect:sideEffect name:name urgent:YES];
}

- (void)addJoinedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))sideEffect
                       name:(NSString *)name
                     urgent:(BOOL)urgent {
    __weak __typeof(self) weakSelf = self;
    void (^paused)(id<VT100ScreenDelegate>, iTermTokenExecutorUnpauser *) = ^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        __strong __typeof(self) strongSelf = weakSelf;
        DLog(@"[side effects] Begin %@", name);
        if (!strongSelf) {
            [unpauser unpause];
            DLog(@"[side effects] dealloced %@", name);
            return;
        }
        if (strongSelf.performingJoinedBlock) {
            sideEffect(delegate);
            [unpauser unpause];
            DLog(@"[side effects] Already performing %@", name);
            return;
        }
        [strongSelf performBlockWithJoinedThreads:^(VT100Terminal * _Nonnull terminal,
                                                    VT100ScreenMutableState * _Nonnull mutableState,
                                                    id<VT100ScreenDelegate>  _Nonnull delegate) {
            DLog(@"[side effects] finished %@", name);
            sideEffect(delegate);
            [unpauser unpause];
        }];
    };
    if (urgent) {
        [self addUrgentPausedSideEffect:paused name:name];
    } else {
        [self addPausedSideEffect:paused name:name];
    }
}

// This is run on the main queue.
- (void)performSideEffect:(void (^)(id<VT100ScreenDelegate>))block name:(NSString *)name {
    DLog(@"[side effects] begin side-effect %@", name);
    id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;
    if (!delegate) {
        DLog(@"[side effects] no delegate for %@", name);
        return;
    }
    [self reallyPerformSideEffect:block delegate:delegate name:name];
    DLog(@"[side effects] end side-effect %@", name);
}

- (void)reallyPerformSideEffect:(void (^)(id<VT100ScreenDelegate>))block
                       delegate:(id<VT100ScreenDelegate>)delegate
                           name:(NSString *)name {
    const BOOL saved = self.performingSideEffect;
    self.performingSideEffect = YES;
    DLog(@"[side effects] performing for delegate %@ name %@", delegate, name);
    block(delegate);
    DLog(@"[side effects] done performing %@", name);
    self.performingSideEffect = saved;
}

- (void)performPausedSideEffect:(iTermTokenExecutorUnpauser *)unpauser
                          block:(void (^)(id<VT100ScreenDelegate>, iTermTokenExecutorUnpauser *))block
                           name:(NSString *)name {
    DLog(@"[side effects] begin %@", name);
    id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;
    if (!delegate) {
        DLog(@"[side effects] dealloced");
        [unpauser unpause];
        return;
    }
    const BOOL savedSideEffect = self.performingSideEffect;
    const BOOL savedPausedSideEffect = self.performingPausedSideEffect;
    self.performingSideEffect = YES;
    self.performingPausedSideEffect = YES;
    DLog(@"[side effects] performing for delegate %@ name %@", delegate, name);
    block(delegate, unpauser);
    DLog(@"[side effects] Done performing %@", name);
    self.performingPausedSideEffect = savedPausedSideEffect;
    self.performingSideEffect = savedSideEffect;
}

- (void)performPausedNoDelegateSideEffect:(iTermTokenExecutorUnpauser *)unpauser
                                    block:(void (^)(iTermTokenExecutorUnpauser *))block
                                     name:(NSString *)name {
    DLog(@"[side effects] begin %@", name);
    const BOOL savedSideEffect = self.performingSideEffect;
    const BOOL savedPausedSideEffect = self.performingPausedSideEffect;
    self.performingSideEffect = YES;
    self.performingPausedSideEffect = YES;
    DLog(@"[side effects] performing for delegate %@ name %@", self.sideEffectPerformer.sideEffectPerformingScreenDelegate, name);
    block(unpauser);
    self.performingPausedSideEffect = savedPausedSideEffect;
    self.performingSideEffect = savedSideEffect;
    DLog(@"[side effects] done %@", name);
}

// See threading notes on performSideEffect:.
- (void)performIntervalTreeSideEffect:(void (^)(id<iTermIntervalTreeObserver>))block name:(NSString *)name {
    DLog(@"[side effects] begin %@", name);
    id<iTermIntervalTreeObserver> observer = self.sideEffectPerformer.sideEffectPerformingIntervalTreeObserver;
    if (!observer) {
        DLog(@"[side effects] no observer for %@", name);
        return;
    }
    const BOOL saved = self.performingSideEffect;
    self.performingSideEffect = YES;
    DLog(@"[side effects] perform for observer %@, name %@", observer, name);
    block(observer);
    self.performingSideEffect = saved;
    DLog(@"[side effects] end %@", name);
}

- (void)setNeedsRedraw {
    DLog(@"begin");
    [_tokenExecutor setSideEffectFlagWithValue:VT100ScreenMutableStateSideEffectFlagNeedsRedraw];
}

#pragma mark - Accessors

- (void)setForegroundJobAncestorsForTriggerFiltering:(NSArray<NSString *> *)ancestors {
    _triggerEvaluator.foregroundJobAncestors = ancestors;
}

- (void)setConfig:(VT100MutableScreenConfiguration *)config {
    DLog(@"%@ begin %@", self, config);
    assert(self.performingJoinedBlock);
    if (config.desiredComposerRows.intValue != self.config.desiredComposerRows.intValue) {
        DLog(@"desiredComposerRows <- %@", config.desiredComposerRows);
    }
    const NSSize kittyCellSizeBefore = [self kittyImageControllerCellSize];
    [super setConfig:config];
    if (!NSEqualSizes(kittyCellSizeBefore, [self kittyImageControllerCellSize])) {
        // kitty draws its placements again at once when the cell size changes.
        [_primaryKittyImageController cellSizeDidChange];
        [_alternateKittyImageController cellSizeDidChange];
        [self setNeedsRedraw];
    }
    NSSet<NSString *> *dirty = [config dirtyKeyPaths];
    if ([dirty containsObject:@"triggerProfileDicts"]) {
        [_triggerEvaluator loadFromProfileArray:config.triggerProfileDicts];
    }
    if ([dirty containsObject:@"triggerParametersUseInterpolatedStrings"]) {
        _triggerEvaluator.triggerParametersUseInterpolatedStrings = config.triggerParametersUseInterpolatedStrings;
    }
    if (!config.loggingHTML) {
        // Free the copy made for logging.
        _colorMapForLogging = nil;
    }
    static NSSet<NSString *> *colorMapKeyPaths;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        colorMapKeyPaths = [NSSet setWithArray:@[
            @"dimOnlyText",
            @"darkMode",
            @"useSeparateColorsForLightAndDarkMode",
            @"minimumContrast",
            @"faintTextAlpha",
            @"mutingAmount",
            @"dimmingAmount"
        ]];
    });
    if ([dirty containsObject:@"smartCursorColor"] || [dirty containsObject:@"selectedTextKeepsItsColor"]) {
        [self kittyIndexedColorsMayHaveChanged];
    }
    if ([dirty intersectsSet:colorMapKeyPaths]) {
        DLog(@"Will mutate colormamp. Mine is colormap=%p, main thread's is colormap=%p", [self mutableColorMap], self.mainThreadCopy.colorMap);
        [self mutateColorMap:^(iTermColorMap *colorMap) {
            colorMap.dimOnlyText = config.dimOnlyText;
            colorMap.darkMode = config.darkMode;
            colorMap.useSeparateColorsForLightAndDarkMode = config.useSeparateColorsForLightAndDarkMode;
            DLog(@"mutable state setting min contrast of colormap=%p to %f, faint=%f", colorMap, config.minimumContrast, config.faintTextAlpha);
            colorMap.minimumContrast = config.minimumContrast;
            colorMap.mutingAmount = config.mutingAmount;
            colorMap.dimmingAmount = config.dimmingAmount;
            colorMap.faintTextAlpha = config.faintTextAlpha;
        }];
    }
    if (config.maxScrollbackLines != self.maxScrollbackLines) {
        self.maxScrollbackLines = config.maxScrollbackLines;
        [self.linebuffer setMaxLines:config.maxScrollbackLines];
        if (!self.unlimitedScrollback) {
            [self incrementOverflowBy:[self.linebuffer dropExcessLinesWithWidth:self.currentGrid.size.width]];
        }
    }
    if (config.useLineStyleMarks) {
        [self movePromptUnderComposerIfNeeded];
    }
    _terminal.terminfoValues = config.terminfoValues;
    _terminal.output.optionIsMetaForSpecialKeys = config.optionIsMetaForSpecialChars;
    _alertOnNextMark = config.alertOnNextMark;
    if (!_triggerEvaluator.sessionID) {
        _triggerEvaluator.sessionID = config.sessionGuid;
    }
    _autoComposerEnabled = config.autoComposerEnabled;
    if ([dirty containsObject:@"desiredComposerRows"]) {
        [_promptStateMachine revealOrDismissComposerAgain];
    }
    _tokenExecutor.isBackgroundSession = !config.sessionIsVisible;

    [self pushStringConversionConfigWithSoftAlternateScreenMode:self.terminal.softAlternateScreenMode];
}

- (void)movePromptUnderComposerIfNeeded {
    if (self.terminal.softAlternateScreenMode) {
        return;
    }
    const int minimumNumberOfRowsToKeepBeforeComposer = 1;
    if (self.config.desiredComposerRows && self.height > minimumNumberOfRowsToKeepBeforeComposer) {
        int end = MAX(minimumNumberOfRowsToKeepBeforeComposer,
                      self.height - self.config.desiredComposerRows.intValue);
        if (end >= self.height) {
            end = self.height - 2;
        }
        if (end < 1) {
            end = 1;
        }
        [self ensureContentEndsAt:end];
    }
}

- (void)setExited:(BOOL)exited {
    RLog(@"begin %@", @(exited));
    _exited = exited;
    _triggerEvaluator.sessionExited = exited;
}

- (iTermTokenExecutorUnpauser *)pauseTokenExecutionWithReason:(NSString *)reason {
    DLog(@"pause for %@\n%@", reason, [NSThread callStackSymbols]);
    return [_tokenExecutor pauseWithReason:reason];
}

- (iTermUnicodeNormalization)normalization {
    return self.config.normalization;
}

- (BOOL)appendToScrollbackWithStatusBar {
    return self.config.appendToScrollbackWithStatusBar;
}

- (BOOL)saveToScrollbackInAlternateScreen {
    return self.config.saveToScrollbackInAlternateScreen;
}

// Whether lines that scroll off the top of `grid` go to the scrollback: always for the main
// grid, and for the alternate grid only when the user asked for it.
- (BOOL)gridKeepsScrollback:(VT100Grid *)grid {
    return grid != self.altGrid || self.saveToScrollbackInAlternateScreen;
}

- (BOOL)unlimitedScrollback {
    return self.config.unlimitedScrollback;
}

- (iTermMarkCache *)mutableMarkCache {
    return (iTermMarkCache *)self.markCache;
}

#pragma mark - Terminal State Accessors

- (BOOL)terminalSoftAlternateScreenMode {
    return self.terminal.softAlternateScreenMode;
}

- (MouseMode)terminalMouseMode {
    return self.terminal.mouseMode;
}

- (NSStringEncoding)terminalEncoding {
    return self.terminal.encoding;
}

- (BOOL)terminalSendReceiveMode {
    return self.terminal.sendReceiveMode;
}

- (VT100Output *)terminalOutput {
    return self.terminal.output;
}

- (BOOL)terminalAllowPasteBracketing {
    return self.terminal.allowPasteBracketing;
}

- (BOOL)terminalBracketedPasteMode {
    return self.terminal.bracketedPasteMode;
}

- (NSMutableArray<NSNumber *> *)terminalSendModifiers {
    return self.terminal.sendModifiers;
}

- (VT100TerminalKeyReportingFlags)terminalKeyReportingFlags {
    return self.terminal.keyReportingFlags;
}

- (BOOL)terminalLiteralMode {
    return self.terminal.literalMode;
}

- (iTermEmulationLevel)terminalEmulationLevel {
    return self.terminal.emulationLevel;
}

- (BOOL)terminalReportFocus {
    return self.terminal.reportFocus;
}

- (BOOL)terminalReportKeyUp {
    return self.terminal.reportKeyUp;
}

- (BOOL)terminalCursorMode {
    return self.terminal.cursorMode;
}

- (BOOL)terminalKeypadMode {
    return self.terminal.keypadMode;
}

- (BOOL)terminalReceivingFile {
    return self.terminal.receivingFile;
}

- (BOOL)terminalMetaSendsEscape {
    return self.terminal.metaSendsEscape;
}

- (BOOL)terminalReverseVideo {
    return self.terminal.reverseVideo;
}

- (BOOL)terminalAlternateScrollMode {
    return self.terminal.alternateScrollMode;
}

- (BOOL)terminalSendResizeNotifications {
    return self.terminal.sendResizeNotifications && !self.config.isTmuxClient;
}

- (BOOL)terminalAutorepeatMode {
    return self.terminal.autorepeatMode;
}

- (int)terminalCharset {
    return self.terminal.charset;
}

- (MouseMode)terminalPreviousMouseMode {
    return self.terminal.previousMouseMode;
}

- (screen_char_t)terminalForegroundColorCode {
    return self.terminal.foregroundColorCode;
}

- (screen_char_t)terminalBackgroundColorCode {
    return self.terminal.backgroundColorCode;
}

- (NSDictionary *)terminalState {
    return self.terminal.stateDictionary;
}

#pragma mark - Scrollback

- (void)incrementOverflowBy:(int)overflowCount {
    [_tokenExecutor setSideEffectFlagWithValue:VT100ScreenMutableStateSideEffectFlagIntervalTreeVisibleRangeDidChange];
    if (overflowCount == 0) {
        return;
    }

    DLog(@"Increment overflow by %d", overflowCount);
    self.scrollbackOverflow += overflowCount;
    assert(self.cumulativeScrollbackOverflow >= 0);
    assert(overflowCount >= 0);
    self.cumulativeScrollbackOverflow += overflowCount;
    // Lines left the scrollback, so kitty image placements on them can be removed.
    [_primaryKittyImageController scrollbackDidDropLinesWithFirstRetainedAbsLine:self.cumulativeScrollbackOverflow];
    [_alternateKittyImageController scrollbackDidDropLinesWithFirstRetainedAbsLine:self.cumulativeScrollbackOverflow];
}

#pragma mark - Terminal Fundamentals

- (void)appendLineFeed {
    VT100Grid *grid = self.currentGrid;

    LineBuffer *lineBufferToUse = self.linebuffer;
    if (![self gridKeepsScrollback:grid]) {
        // In alt grid but saving to scrollback in alt-screen is off, so pass in a nil linebuffer.
        lineBufferToUse = nil;
    }
    if (_currentBlockIDList) {
        [grid setBlockIDList:_currentBlockIDList onLine:grid.cursor.y];
    }
    const BOOL haveScrollRegion = grid.haveScrollRegion;
    const BOOL shouldMoveSelectionIfUnsent = haveScrollRegion && grid.cursor.y == VT100GridRangeMax(grid.scrollRegionRows);
    BOOL sent = NO;
    [self incrementOverflowBy:[grid moveCursorDownOneLineScrollingIntoLineBuffer:lineBufferToUse
                                                             unlimitedScrollback:self.unlimitedScrollback
                                                         useScrollbackWithRegion:self.appendToScrollbackWithStatusBar
                                                                      willScroll:nil
                                                                sentToLineBuffer:&sent]];

    if (!sent && shouldMoveSelectionIfUnsent) {
        const VT100GridRect rect = [grid scrollRegionRect];
        const long long regionAbsTop = [self absLineOfGridRow:rect.origin.y];
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            DLog(@"begin side-effect");
            [delegate screenMoveSelectionUpBy:1 inRegion:rect regionAbsTop:regionAbsTop];
        } name:@"appendLineFeed"];
    }

    // BE CAREFUL! This condition must match the implementation of -screenDidReceiveLineFeedAtLineBufferGeneration.
    // See the more detailed note there.
    if (self.config.publishing || self.config.loggingEnabled) {
        const long long lineBufferGeneration = self.linebuffer.generation;
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenDidReceiveLineFeedAtLineBufferGeneration:lineBufferGeneration];
        } name:@"append line feed"];
    } else {
        [self.tokenExecutor setSideEffectFlagWithValue:VT100ScreenMutableStateSideEffectFlagDidReceiveLineFeed];
    }
}

- (void)appendCarriageReturnLineFeed {
    [self appendLineFeed];
    self.currentGrid.cursorX = 0;
}

- (void)carriageReturn {
    if (self.currentGrid.useScrollRegionCols && self.currentGrid.cursorX < self.currentGrid.leftMargin) {
        self.currentGrid.cursorX = 0;
    } else {
        [self.currentGrid moveCursorToLeftMargin];
    }
    // Consider moving this up to the top of the function so Inject triggers can run before the cursor moves. I should audit all calls to screenTriggerableChangeDidOccur since there could be other such opportunities.
    [self clearTriggerLine];
    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

- (void)softAlternateScreenModeDidChange {
    const BOOL enabled = self.terminal.softAlternateScreenMode;
    const BOOL showing = self.currentGrid == self.altGrid;
    _triggerEvaluator.triggersSlownessDetector.enabled = enabled;
    [_triggerEvaluator.triggersSlownessDetector reset];
    [_promptStateMachine setAllowed:!enabled];
    if (enabled && !showing && !self.saveToScrollbackInAlternateScreen) {
        DLog(@"Content isn't saved to alt screen so save primary grid now");
        [self scrollScreenIntoHistoryWithLineBuffer:self.linebuffer];
    }
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenSoftAlternateScreenModeDidChangeTo:enabled showingAltScreen:showing];
    }  name:@"soft alternate screen mode did change"];

    [self pushStringConversionConfigWithSoftAlternateScreenMode:enabled];
}

- (void)performBlockWithoutTriggers:(void (^)(void))block {
    const BOOL saved = _triggerEvaluator.disableExecution;
    _triggerEvaluator.disableExecution = YES;
    block();
    _triggerEvaluator.disableExecution = saved;
}

// Appending text doesn't look for image cells, but a line being put back can hold some, and it
// can be many rows long (such as a whole wrapped paragraph). Append it in pieces of at most half
// the width, which touch at most two rows even on a double-width line or when a wide character
// wraps, and flag the cursor's row before and after each piece. Flagging before also covers a row
// that the piece scrolls into history.
- (void)appendScreenCharsFlaggingImageRows:(const screen_char_t *)line
                                    length:(int)length
                    externalAttributeIndex:(id<iTermExternalAttributeIndexReading>)externalAttributeIndex
                                  rtlFound:(BOOL)rtlFound {
    const int maxPieceLength = MAX(1, self.currentGrid.size.width / 2);
    int start = 0;
    do {
        int n = MIN(maxPieceLength, length - start);
        if (n > 1 && start + n < length && ScreenCharIsDWC_RIGHT(line[start + n])) {
            // Keep a wide character with its right half.
            n -= 1;
        }
        [self.currentGrid setMayContainImage:YES onLine:self.currentGrid.cursorY];
        [self appendScreenCharArrayAtCursor:line + start
                                     length:n
                     externalAttributeIndex:[externalAttributeIndex subAttributesFromIndex:start maximumLength:n]
                                   rtlFound:rtlFound
                                    dwcFree:NO];
        [self.currentGrid setMayContainImage:YES onLine:self.currentGrid.cursorY];
        start += n;
    } while (start < length);
}

- (void)appendScreenChars:(const screen_char_t *)line
                   length:(int)length
   externalAttributeIndex:(id<iTermExternalAttributeIndexReading>)externalAttributeIndex
             continuation:(screen_char_t)continuation
                 rtlFound:(BOOL)rtlFound
               imageFound:(BOOL)imageFound {
    [self performBlockWithoutTriggers:^{
        if (imageFound) {
            [self appendScreenCharsFlaggingImageRows:line
                                              length:length
                              externalAttributeIndex:externalAttributeIndex
                                            rtlFound:rtlFound];
        } else {
            [self appendScreenCharArrayAtCursor:line
                                         length:length
                         externalAttributeIndex:externalAttributeIndex
                                       rtlFound:rtlFound
                                        dwcFree:NO];
        }
        if (continuation.code == EOL_HARD) {
            [self carriageReturn];
            [self appendLineFeed];
        }
    }];
}

- (void)appendScreenChars:(const screen_char_t *)line
                   length:(int)length
   externalAttributeIndex:(id<iTermExternalAttributeIndexReading>)externalAttributeIndex
             continuation:(screen_char_t)continuation
                 rtlFound:(BOOL)rtlFound
               imageFound:(BOOL)imageFound
            lineAttribute:(iTermLineAttribute)lineAttribute {
    // Always set the lineAttribute on the target grid line so the append
    // code uses the correct width class. This is essential when the target
    // line had a different lineAttribute (e.g., a cleared DWL line that is
    // being overwritten with singleWidth content).
    VT100Grid *grid = self.currentGrid;
    VT100LineInfo *lineInfo = [grid lineInfoAtLineNumber:grid.cursorY];
    iTermMetadata md = lineInfo.metadata;
    const iTermLineAttribute oldLineAttribute = md.lineAttribute;
    md.lineAttribute = lineAttribute;
    lineInfo.metadata = md;
    if (oldLineAttribute != lineAttribute) {
        // lineAttribute is serialized in per-line metadata; when length == 0 nothing
        // else dirties this line. markLineDidChange: dirties it (so copyDirtyFromGrid:
        // copies the metadata into the immutable grid) and bumps the content generation.
        [grid markLineDidChange:grid.cursorY];
    }

    const screen_char_t *chars = line;
    int len = length;
    screen_char_t compactBuf[len];
    id<iTermExternalAttributeIndexReading> eaIndex = externalAttributeIndex;
    if (iTermLineAttributeIsDoubleWidth(lineAttribute)) {
        // The append below adds the spacers back. Compact the attributes along with the cells
        // or each one lands on the wrong cell when the line is expanded again.
        len = ScreenCharCompactRemovingDWLSpacers(compactBuf, chars, len);
        chars = compactBuf;
        eaIndex = [iTermExternalAttributeIndex compactedFromDoubleWidth:externalAttributeIndex
                                                         physicalLength:length];
    }
    [self appendScreenChars:chars
                     length:len
     externalAttributeIndex:eaIndex
               continuation:continuation
                   rtlFound:rtlFound
                 imageFound:imageFound];
}

- (VT100StringConversionConfig)stringConversionConfigWithSoftAlternateScreenMode:(BOOL)mode {
    return (VT100StringConversionConfig){
        .ambiguousIsDoubleWidth = self.config.treatAmbiguousCharsAsDoubleWidth,
        .normalization = self.config.normalization,
        .unicodeVersion = self.config.unicodeVersion,
        .softAlternateScreenMode = mode,
        .joinCrossCellSpacingMarks = self.config.joinCrossCellSpacingMarks,
    };
}

- (void)pushStringConversionConfigWithSoftAlternateScreenMode:(BOOL)mode {
    const VT100StringConversionConfig convConfig = [self stringConversionConfigWithSoftAlternateScreenMode:mode];
    [self.terminal.parser updateStringConversionConfig:convConfig];
}

- (void)appendStringAtCursor:(NSString *)string {
    [self appendStringAtCursor:string preconvertedData:NULL];
}

- (BOOL)canUsePreconvertedData:(PreconvertedStringData *)pre
                needColorFixup:(BOOL *)needColorFixup {
    if (!pre || !pre->valid) {
        return NO;
    }
    // Check config match field-by-field (memcmp is unsafe due to struct padding).
    const VT100StringConversionConfig currentConfig =
        [self stringConversionConfigWithSoftAlternateScreenMode:self.terminal.softAlternateScreenMode];
    if (!VT100StringConversionConfigEquals(&pre->config, &currentConfig)) {
        return NO;
    }
    // Check rendition match
    screen_char_t actualFg = [self.terminal foregroundColorCode];
    screen_char_t actualBg = [self.terminal backgroundColorCode];
    screen_char_t preFg = { 0 };
    screen_char_t preBg = { 0 };
    VT100GraphicRendition rendition = pre->rendition;
    VT100GraphicRenditionUpdateForeground(&rendition, YES, pre->protectedMode, &preFg);
    VT100GraphicRenditionUpdateBackground(&rendition, YES, &preBg);

    // Combine fg+bg from each side into a single screen_char_t for comparison,
    // since ScreenCharFGBGEqual checks all fields that CopyForeground/BackgroundColor writes.
    screen_char_t actual = { 0 };
    CopyForegroundColor(&actual, actualFg);
    CopyBackgroundColor(&actual, actualBg);
    screen_char_t expected = { 0 };
    CopyForegroundColor(&expected, preFg);
    CopyBackgroundColor(&expected, preBg);

    *needColorFixup = !ScreenCharFGBGEqual(actual, expected);
    return YES;
}

- (void)appendStringAtCursor:(NSString *)string
          preconvertedData:(PreconvertedStringData *)pre {
    int len = [string length];
    if (len < 1 || !string) {
        return;
    }

    DLog(@"appendStringAtCursor: %ld chars starting with %c at x=%d, y=%d, line=%d",
         (unsigned long)len,
         [string characterAtIndex:0],
         self.currentGrid.cursorX,
         self.currentGrid.cursorY,
         self.currentGrid.cursorY + [self.linebuffer numLinesWithWidth:self.currentGrid.size.width]);

    if (!self.terminal) {
        // The session terminated (which disables the terminal) after something like a
        // disconnection banner was queued to be appended.
        DLog(@"Not appending because the terminal is disabled");
        return;
    }

    // Check if we can use the preconverted data from the parser thread.
    BOOL needColorFixup = NO;
    if (![self canUsePreconvertedData:pre needColorFixup:&needColorFixup]) {
        [self appendStringAtCursorSlowly:string];
        return;
    }

    // Fast or medium path: use the preconverted buffer (space-augmented).
    screen_char_t *buffer = pre->buffer;
    len = pre->length;
    BOOL dwc = pre->foundDwc;
    // In BDSM explicit mode the app laid the text out visually, so the line
    // must not be flagged for reordering. This is the per-line snapshot of the mode.
    BOOL rtlFound = pre->rtlFound && [self bidiReorderingAllowedByTerminal];

    if (needColorFixup) {
        // Medium path: character codes and DWC_RIGHT markers are correct but colors differ.
        const screen_char_t actualFg = [self.terminal foregroundColorCode];
        const screen_char_t actualBg = [self.terminal backgroundColorCode];
        for (int i = 0; i < len; i++) {
            CopyForegroundColor(&buffer[i], actualFg);
            CopyBackgroundColor(&buffer[i], actualBg);
        }
    }

    // Handle combining mark predecessor fixup.
    // The preconverted buffer was augmented with a space at index 0.
    BOOL predecessorIsDoubleWidth = NO;
    const VT100GridCoord pred = [self.currentGrid coordinateBefore:self.currentGrid.cursor
                                          movedBackOverDoubleWidth:&predecessorIsDoubleWidth];
    NSString *predecessorString = pred.x >= 0 ? [self.currentGrid stringOrKittyPlaceholderStringForCharacterAt:pred] : nil;
    const BOOL hasPredecessor = predecessorString != nil;

    ssize_t bufferOffset = 0;
    if (hasPredecessor && len > 0) {
        // The preconverted buffer stands or falls on the prepended space having absorbed the
        // same prefix of `string` that the real predecessor does. UAX #29 has rules where a
        // predecessor absorbs more: GB11 (emoji ZWJ sequences), GB6-GB8 (conjoining Hangul
        // jamo) and GB12/GB13 (regional indicators). When that happens the extra content is
        // still sitting in the buffer and would be written a second time after having been
        // merged into the predecessor cell. The parser thread cannot tell -- the predecessor
        // is what it cannot see -- so it recorded what the space absorbed and the comparison
        // happens here.
        //
        // Both sides segment with -enumerateComposedCharacters:, as StringToScreenChars does,
        // not with Apple's grapheme clusters. They can disagree: Apple attaches an emoji
        // modifier to a space and to U+1F44D alike, but only the latter keeps it in the same
        // cell (issue 13079), so comparing Apple's clusters would miss the difference.
        NSString *predecessorAugmented = [predecessorString stringByAppendingString:string];
        const NSRange mergedFirstCluster = [predecessorAugmented rangeOfFirstComposedCharacterJoiningCrossCellSpacingMarks:self.config.joinCrossCellSpacingMarks];
        const NSInteger absorbedByPredecessor =
            (NSInteger)mergedFirstCluster.length - (NSInteger)predecessorString.length;
        if (absorbedByPredecessor < 0 ||
            absorbedByPredecessor != (NSInteger)pre->firstClusterLengthInString) {
            [self appendStringAtCursorSlowly:string];
            return;
        }
        // Take the first character from the predecessor-augmented string: computing it from
        // the bare `string` would give a third answer, matching neither conversion.
        NSString *augmented = [predecessorAugmented substringWithRange:mergedFirstCluster];
        // One cluster usually converts to a cell or two, but it has no length limit and
        // aggressive base-character detection gives each spacing combining mark in it its
        // own cell, so size the buffer from the cluster (issue 13073). The static buffer
        // covers any cluster no longer than a stored complex character (emoji with
        // modifiers, ZWJ sequences) so only pathological runs reach the heap.
        const NSUInteger firstCharsCapacity = iTermStringToScreenCharsCapacity(augmented.length);
        // Not zeroed: this is on the mutation thread's hot path, StringToScreenChars
        // initializes every cell it writes, and only cells below firstLen are read.
        screen_char_t firstCharsStatic[iTermStringToScreenCharsCapacity(kMaxParts)];
        screen_char_t *firstCharsDynamic = NULL;
        screen_char_t *firstChars = firstCharsStatic;
        if (firstCharsCapacity > sizeof(firstCharsStatic) / sizeof(*firstCharsStatic)) {
            firstCharsDynamic = iTermCalloc(firstCharsCapacity, sizeof(screen_char_t));
            firstChars = firstCharsDynamic;
        }
        int firstLen = 0;
        BOOL firstDwc = NO;
        // After color fixup, buffer[0] has correct fg+bg fields.
        StringToScreenChars(augmented,
                            firstChars,
                            buffer[0],
                            buffer[0],
                            &firstLen,
                            self.config.treatAmbiguousCharsAsDoubleWidth,
                            NULL,
                            &firstDwc,
                            self.config.normalization,
                            self.config.unicodeVersion,
                            self.terminal.softAlternateScreenMode,
                            self.config.joinCrossCellSpacingMarks,
                            NULL);
        const unichar predecessorCode = firstLen > 0 ? firstChars[0].code : 0;
        const BOOL predecessorComplexChar = firstLen > 0 ? firstChars[0].complexChar : NO;
        const BOOL mergedIsDoubleWidth = (firstLen > 1 && ScreenCharIsDWC_RIGHT(firstChars[1]));
        free(firstCharsDynamic);

        // If the predecessor widens by absorbing the incoming code point, its new right
        // half has to be written, and the space-augmented buffer has no DWC_RIGHT for it:
        // buffer[0] is the prepended space plus any leading marks and buffer[1] is the
        // next real character. Reconstructing the spacer here would also have to cope
        // with the predecessor being the last cell of a soft-wrapped line. Hand the whole
        // string to the slow path instead, which converts predecessor + string in one go.
        // Nothing has been mutated yet.
        if (mergedIsDoubleWidth && !predecessorIsDoubleWidth) {
            [self appendStringAtCursorSlowly:string];
            return;
        }
        [self applyRTLUpdateForWriteWithRTLFound:rtlFound toLine:pred.y];
        const screen_char_t current = [self.currentGrid characterAt:pred];
        if (current.code != predecessorCode || current.complexChar != predecessorComplexChar) {
            [self.currentGrid mutateCharactersInRange:VT100GridCoordRangeMake(pred.x, pred.y, pred.x + 1, pred.y)
                                              dwcFree:YES
                                                block:^(screen_char_t *sct,
                                                        iTermExternalAttribute *__autoreleasing *eaOut,
                                                        VT100GridCoord coord,
                                                        BOOL *stop) {
                sct->code = predecessorCode;
                sct->complexChar = predecessorComplexChar;
            }];
        }
        bufferOffset++;
        if (predecessorIsDoubleWidth && len > 1 && ScreenCharIsDWC_RIGHT(buffer[1])) {
            bufferOffset++;
        }
    } else if (!buffer[0].complexChar) {
        // No predecessor; first char is not a combining mark. Skip the prepended space.
        bufferOffset++;
    }

    if (dwc) {
        self.linebuffer.mayHaveDoubleWidthCharacter = dwc;
    }
    [self appendScreenCharArrayAtCursor:buffer + bufferOffset
                                 length:len - bufferOffset
                 externalAttributeIndex:[iTermUniformExternalAttributes withAttribute:self.terminal.externalAttributes]
                               rtlFound:rtlFound
                                dwcFree:!dwc];
}

// Convert `string` with the real predecessor prepended. Used when there is no usable
// preconverted buffer, and when the fast path finds that the predecessor widens on merge:
// the space-augmented buffer has no DWC_RIGHT for the widened cell, and converting
// predecessor + string in one go produces the whole thing correctly.
- (void)appendStringAtCursorSlowly:(NSString *)string {
    screen_char_t *buffer;
    screen_char_t *dynamicBuffer = NULL;
    BOOL dwc = NO;
    BOOL rtlFound = NO;
    const int kStaticBufferElements = 1024;
    screen_char_t staticBuffer[kStaticBufferElements];
    string = [string normalized:self.normalization];

    // `predecessorIsDoubleWidth` will be true if the cursor is over a double-width character
    // but NOT if it's over a DWC_RIGHT.
    BOOL predecessorIsDoubleWidth = NO;
    const VT100GridCoord pred = [self.currentGrid coordinateBefore:self.currentGrid.cursor
                                          movedBackOverDoubleWidth:&predecessorIsDoubleWidth];
    NSString *augmentedString = string;
    NSString *predecessorString = pred.x >= 0 ? [self.currentGrid stringOrKittyPlaceholderStringForCharacterAt:pred] : nil;
    const BOOL augmented = predecessorString != nil;
    if (augmented) {
        augmentedString = [predecessorString stringByAppendingString:string];
    } else {
    // Prepend a space so we can detect if the first character is a combining mark.
        augmentedString = [@" " stringByAppendingString:string];
    }

    // Size the buffer for what is converted, predecessor included.
    const NSUInteger capacity = iTermStringToScreenCharsCapacity(augmentedString.length);
    if (capacity > kStaticBufferElements) {
        buffer = dynamicBuffer = (screen_char_t *) iTermCalloc(capacity,
                                                               sizeof(screen_char_t));
        assert(buffer);
        if (!buffer) {
            NSLog(@"%s: Out of memory", __PRETTY_FUNCTION__);
            return;
        }
    } else {
        buffer = staticBuffer;
    }
    int len = 0;

    // Add DWC_RIGHT after each double-width character, build complex characters out of surrogates
    // and combining marks, replace private codes with replacement characters, swallow zero-
    // width spaces, and set fg/bg colors and attributes.
    StringToScreenChars(augmentedString,
                        buffer,
                        [self.terminal foregroundColorCode],
                        [self.terminal backgroundColorCode],
                        &len,
                        self.config.treatAmbiguousCharsAsDoubleWidth,
                        NULL,
                        &dwc,
                        self.config.normalization,
                        self.config.unicodeVersion,
                        self.terminal.softAlternateScreenMode,
                        self.config.joinCrossCellSpacingMarks,
                        &rtlFound);
    if (rtlFound && ![self bidiReorderingAllowedByTerminal]) {
        // BDSM explicit mode: the app laid the text out visually. See the fast path.
        rtlFound = NO;
    }
    ssize_t bufferOffset = 0;
    if (augmented && len > 0) {
        // Whether the merged character is wider than the predecessor was. `buffer` holds the
        // conversion of predecessor + string, so buffer[1] is the merged character's spacer
        // when it came out double-width.
        const BOOL mergedIsDoubleWidth = (len > 1 && ScreenCharIsDWC_RIGHT(buffer[1]));
        const BOOL predecessorWidens = (mergedIsDoubleWidth && !predecessorIsDoubleWidth);

        // In the pending-wrap state the cursor sits at x == width, still on the
        // predecessor's line, with the predecessor in the last column. A predecessor that
        // widens there no longer fits on the line, so rewind onto it and re-emit the whole
        // character rather than editing it in place: the grid's own right-margin handling
        // then writes DWC_SKIP, marks the line EOL_DWC and puts the character at the start
        // of the next line, exactly as if both halves had arrived in one write.
        const BOOL predecessorIsLastCellOfLine =
            (pred.y == self.currentGrid.cursorY &&
             pred.x + 1 == self.currentGrid.cursorX &&
             self.currentGrid.wrapPending);
        if (predecessorWidens && predecessorIsLastCellOfLine) {
            // The merged character is re-emitted from `buffer`, whose cells were built with
            // the SGR state of *this* write. Every other path here changes only code and
            // complexChar on the predecessor and leaves its colors and attributes alone, so
            // carry the predecessor's own screen_char_t over to keep the two in agreement:
            // otherwise a character whose halves arrive under different renditions silently
            // takes the later one.
            screen_char_t merged = [self.currentGrid characterAt:pred];
            merged.code = buffer[0].code;
            merged.complexChar = buffer[0].complexChar;
            buffer[0] = merged;
            buffer[1] = merged;
            ScreenCharSetDWC_RIGHT(&buffer[1]);
            // The character lands on the next line, so that is the line this write touches.
            [self applyRTLUpdateForWriteWithRTLFound:rtlFound
                                              toLine:MIN(pred.y + 1, self.currentGrid.size.height - 1)];
            if (self.currentGrid.wrapPendingAtMargin) {
                // At a right margin the grid wraps a character that does not fit without writing
                // anything in the margin's column, so clear the predecessor's narrow form there,
                // as a single write would have left that column empty.
                [self.currentGrid setCharsInRun:VT100GridRunFromCoords(pred, pred, self.currentGrid.size.width)
                                         toChar:0
                             externalAttributes:nil];
            }
            // bufferOffset stays 0 so buffer[0] (the merged character) is what gets
            // written, starting at the predecessor's column.
            self.currentGrid.cursorX = pred.x;
        } else {
            [self applyRTLUpdateForWriteWithRTLFound:rtlFound toLine:pred.y];
            const screen_char_t current = [self.currentGrid characterAt:pred];
            if (current.code != buffer[0].code || current.complexChar != buffer[0].complexChar) {
                // This handles the rare case where we receive a combining mark at the beginning of
                // `string` and have to modify the preciding character.
                [self.currentGrid mutateCharactersInRange:VT100GridCoordRangeMake(pred.x, pred.y, pred.x + 1, pred.y)
                                                  dwcFree:YES
                                                    block:^(screen_char_t *sct,
                                                            iTermExternalAttribute *__autoreleasing *eaOut,
                                                            VT100GridCoord coord,
                                                            BOOL *stop) {
                    sct->code = buffer[0].code;
                    sct->complexChar = buffer[0].complexChar;
                }];
            }
            bufferOffset++;

            // The DWC_RIGHT skipped here is one that already exists on the grid after the
            // predecessor, so the test is about the grid and not about the merged result.
            // `predecessorIsDoubleWidth` is exactly that: it is set when
            // -coordinateBefore:movedBackOverDoubleWidth: had to step back over a DWC_RIGHT
            // to reach `pred`. A narrow predecessor that widens by absorbing the incoming
            // code point has no DWC_RIGHT yet, so its second cell has to be written.
            //
            // The pending-wrap case is handled above. What remains is the predecessor being
            // the last cell of an earlier soft-wrapped line, reached with the cursor at
            // column 0; rewinding there would mean moving the cursor onto a previous line,
            // so the predecessor is left narrow in that corner, as it was before. Writing
            // the spacer instead would orphan it at column 0 with its left half on the line
            // above, which is not a representable grid state.
            const BOOL predecessorAdjoinsCursor = (pred.y == self.currentGrid.cursorY &&
                                                   pred.x + 1 == self.currentGrid.cursorX);
            // The cursor can also sit on the predecessor's own DWC_RIGHT (issue 9852). Stepping
            // back from there does not cross a DWC_RIGHT, so predecessorIsDoubleWidth is NO
            // even though the spacer already exists on the grid at the cursor. Skip the merged
            // buffer's spacer in that case too; writing at the cursor then replaces the spacer
            // and erases the orphaned left half, as an overwrite of a DWC_RIGHT always does.
            const BOOL cursorIsOnPredecessorsDWCRight =
                (predecessorAdjoinsCursor &&
                 ScreenCharIsDWC_RIGHT([self.currentGrid characterAt:self.currentGrid.cursor]));
            if ((predecessorIsDoubleWidth ||
                 cursorIsOnPredecessorsDWCRight ||
                 !predecessorAdjoinsCursor) && mergedIsDoubleWidth) {
                // Skip a DWC_RIGHT that already exists on the grid, or one we cannot place.
                bufferOffset++;
            }
        }
    } else if (!buffer[0].complexChar) {
        // We infer that the first character in |string| was not a combining mark. If it were, it
        // would have combined with the space we added to the start of |augmentedString|. Skip past
        // the space.
        bufferOffset++;
    }

    if (dwc) {
        self.linebuffer.mayHaveDoubleWidthCharacter = dwc;
    }
    [self appendScreenCharArrayAtCursor:buffer + bufferOffset
                                 length:len - bufferOffset
                 externalAttributeIndex:[iTermUniformExternalAttributes withAttribute:self.terminal.externalAttributes]
                               rtlFound:rtlFound
                                dwcFree:!dwc];
    if (buffer == dynamicBuffer) {
        free(buffer);
    }
}

- (void)appendScreenCharArrayAtCursor:(const screen_char_t *)buffer
                               length:(int)len
               externalAttributeIndex:(id<iTermExternalAttributeIndexReading>)externalAttributes
                             rtlFound:(BOOL)rtlFound
                              dwcFree:(BOOL)dwcFree {
    if (len >= 1) {
        self.appendedTextSinceCommandExecuted = YES;
        const int cursorY = self.currentGrid.cursorY;
        // The text goes on the row it starts on. While a wrap is pending that is the next row,
        // or a new empty row when the wrap scrolls.
        BOOL startsOnDoubleWidthLine;
        if (self.currentGrid.wrapPending && self.wraparoundMode) {
            const BOOL wrapScrolls = (cursorY == self.currentGrid.bottomMargin ||
                                      cursorY == self.currentGrid.size.height - 1);
            startsOnDoubleWidthLine = (!wrapScrolls && [self.currentGrid lineIsDoubleWidth:cursorY + 1]);
        } else {
            startsOnDoubleWidthLine = [self.currentGrid lineIsDoubleWidth:cursorY];
        }

        const screen_char_t *actualBuffer = buffer;
        int actualLen = len;
        id<iTermExternalAttributeIndexReading> actualExternalAttributes = externalAttributes;
        NSMutableData *expandedData = nil;
        iTermExternalAttributeIndex *expandedEA = nil;

        if (startsOnDoubleWidthLine) {
            // Pre-expand: interleave DWL_SPACERs after each character.
            expandedData = [NSMutableData dataWithLength:(len * 2) * sizeof(screen_char_t)];
            screen_char_t *expanded = (screen_char_t *)expandedData.mutableBytes;
            actualLen = ScreenCharExpandWithDWLSpacers(expanded, buffer, len);
            // Expand external attributes to match new positions. The spacer gets its character's
            // attribute too, as it gets its SGR bits, so lines drawn across both cells (overline,
            // colored underline) stay continuous.
            expandedEA = [[iTermExternalAttributeIndex alloc] init];
            for (int i = 0; i < len; i++) {
                iTermExternalAttribute *ea = [externalAttributes attributeAtIndex:i];
                if (ea) {
                    [expandedEA setAttributes:ea at:i * 2 count:2];
                }
            }
            actualBuffer = expanded;
            actualExternalAttributes = expandedEA;
            dwcFree = NO;
        }

        screen_char_t lastCharacter = actualBuffer[actualLen - 1];
        if (ScreenCharIsDWC_RIGHT(lastCharacter) && !lastCharacter.complexChar) {
            // Last character is the right half of a double-width character. Use the penultimate character instead.
            if (actualLen >= 2) {
                self.lastCharacter = actualBuffer[actualLen - 2];
                self.lastCharacterIsDoubleWidth = YES;
                self.lastExternalAttribute = actualExternalAttributes[actualLen - 2];
            }
        } else if (ScreenCharIsDWL_SPACER(lastCharacter)) {
            // Last character is a DWL_SPACER. Use the character before it.
            if (actualLen >= 2) {
                self.lastCharacter = actualBuffer[actualLen - 2];
                self.lastCharacterIsDoubleWidth = NO;
                self.lastExternalAttribute = actualExternalAttributes[actualLen - 2];
            }
        } else {
            // Record the last character.
            self.lastCharacter = actualBuffer[actualLen - 1];
            self.lastCharacterIsDoubleWidth = NO;
            self.lastExternalAttribute = actualExternalAttributes[actualLen];
        }
        LineBuffer *lineBuffer = nil;
        if ([self gridKeepsScrollback:self.currentGrid]) {
            // Not in alt screen or it's ok to scroll into line buffer while in alt screen.
            lineBuffer = self.linebuffer;
        }
        [self incrementOverflowBy:[self.currentGrid appendCharsAtCursor:actualBuffer
                                                                 length:actualLen
                                                scrollingIntoLineBuffer:lineBuffer
                                                    unlimitedScrollback:self.unlimitedScrollback
                                                useScrollbackWithRegion:self.appendToScrollbackWithStatusBar
                                                             wraparound:self.wraparoundMode
                                                                   ansi:self.ansi
                                                                 insert:self.insert
                                                 externalAttributeIndex:actualExternalAttributes
                                                              rtlUpdate:[self rtlUpdateForWriteWithRTLFound:rtlFound]
                                                          bidiDirection:self.terminal.bidiDirectionHint
                                                                dwcFree:dwcFree]];

        if (self.config.publishing) {
            iTermImmutableMetadata temp;
            iTermImmutableMetadataInit(&temp, 0, rtlFound, externalAttributes, iTermLineAttributeSingleWidth);

            screen_char_t continuation = buffer[0];
            continuation.code = EOL_SOFT;
            ScreenCharArray *sca = [[ScreenCharArray alloc] initWithCopyOfLine:buffer
                                                                        length:len
                                                                  continuation:continuation];
            DLog(@"VT100Screen did append %@ to line buffer", sca.stringValue);
            const long long lineBufferGeneration = lineBuffer.generation;
            [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
                DLog(@"VT100Screen publishing append of %@", sca.stringValue);
                [delegate screenAppendScreenCharArray:sca
                                             metadata:temp
                                 lineBufferGeneration:lineBufferGeneration];
                iTermImmutableMetadataRelease(temp);
            } name:@"append SCA"];
        }
    }

    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

- (void)appendAsciiDataAtCursor:(AsciiData *)asciiData {
    int len = asciiData->length;
    if (len < 1 || !asciiData) {
        return;
    }
    STOPWATCH_START(appendAsciiDataAtCursor);
    char firstChar = asciiData->buffer[0];

    DLog(@"appendAsciiDataAtCursor: %ld chars starting with %c at x=%d, y=%d, line=%d",
         (unsigned long)len,
         firstChar,
         self.currentGrid.cursorX,
         self.currentGrid.cursorY,
         self.currentGrid.cursorY + [self.linebuffer numLinesWithWidth:self.currentGrid.size.width]);

    screen_char_t *buffer;
    buffer = asciiData->screenChars->buffer;

    VT100Terminal *terminal = self.terminal;
    const screen_char_t defaultChar = terminal.processedDefaultChar;
    iTermExternalAttribute *ea = [terminal externalAttributes];

    // Parser thread baked in colors. Check if they match the current terminal state.
    screen_char_t stampFg = { 0 };
    screen_char_t stampBg = { 0 };
    VT100GraphicRendition stampRendition = asciiData->screenChars->rendition;
    VT100GraphicRenditionUpdateForeground(&stampRendition, YES,
                                          asciiData->screenChars->protectedMode, &stampFg);
    VT100GraphicRenditionUpdateBackground(&stampRendition, YES, &stampBg);

    screen_char_t stampCombined = { 0 };
    CopyForegroundColor(&stampCombined, stampFg);
    CopyBackgroundColor(&stampCombined, stampBg);

    if (!ScreenCharFGBGEqual(stampCombined, defaultChar)) {
        // Medium path: colors differ, apply fixup.
        STOPWATCH_START(setUpScreenCharArray);
        for (int i = 0; i < len; i++) {
            CopyForegroundColor(&buffer[i], defaultChar);
            CopyBackgroundColor(&buffer[i], defaultChar);
        }
        STOPWATCH_LAP(setUpScreenCharArray);
    }
    // else: fast path — colors already correct, skip the loop.

    // If a graphics character set was selected then translate buffer
    // characters into graphics characters.
    if ([self shouldConvertCharactersToGraphicsCharacterSetInTerminal:terminal]) {
        ConvertCharsToGraphicsCharset(buffer, len);
    }

    [self appendScreenCharArrayAtCursor:buffer
                                 length:len
                 externalAttributeIndex:ea ? [iTermUniformExternalAttributes withAttribute:ea] : nil
                               rtlFound:NO
                                dwcFree:YES];
    STOPWATCH_LAP(appendAsciiDataAtCursor);
}

// NO while the terminal is in BDSM explicit mode (CSI 8 l): text written then is
// never flagged as RTL, so neither the grid nor the line buffer reorders it. A
// missing terminal means no app could have asked for explicit mode.
- (BOOL)bidiReorderingAllowedByTerminal {
    VT100Terminal *terminal = self.terminal;
    return terminal == nil || terminal.bidiSupportMode;
}

// What a write does to the RTL state of the lines it touches. `rtlFound` is
// whether the written text contains right-to-left characters. In explicit mode
// every write clears the state, RTL text or not, because the flag is sticky and
// a line that held RTL text in implicit mode would otherwise still be reordered.
- (VT100GridRTLUpdate)rtlUpdateForWriteWithRTLFound:(BOOL)rtlFound {
    if (![self bidiReorderingAllowedByTerminal]) {
        return VT100GridRTLUpdateClear;
    }
    return rtlFound ? VT100GridRTLUpdateFound : VT100GridRTLUpdateNone;
}

// For a write that edits a line without going through the grid's append: a
// combining mark merged into its predecessor.
- (void)applyRTLUpdateForWriteWithRTLFound:(BOOL)rtlFound toLine:(int)line {
    VT100Grid *grid = self.currentGrid;
    switch ([self rtlUpdateForWriteWithRTLFound:rtlFound]) {
        case VT100GridRTLUpdateNone:
            break;
        case VT100GridRTLUpdateFound:
            // Only when something changed: the flag and direction are serialized
            // in per-line metadata, and markLineDidChange: dirties the whole line
            // and bumps the content generation. Guarding avoids doing that per
            // append while RTL text streams over an already-RTL line.
            if ([grid setRTLFoundInLine:line bidiDirection:self.terminal.bidiDirectionHint]) {
                [grid markLineDidChange:line];
            }
            break;
        case VT100GridRTLUpdateClear:
            [grid clearRTLStateInLine:line];
            break;
    }
}

// Drops a grid line's bidi info. The per-cell RTL status is only meaningful
// alongside a reorder table, so it goes too; left behind, the renderer would
// still force a right-to-left writing direction on those cells.
- (void)dropBidiInfoForLine:(int)line inGrid:(VT100Grid *)grid {
    [grid setBidiInfo:nil forLine:line];
    if ([grid resetRTLStatusInLine:line]) {
        [grid markLineDidChange:line];
    }
}

- (BOOL)shouldConvertCharactersToGraphicsCharacterSetInTerminal:(VT100Terminal *)terminal {
    return [self.charsetUsesLineDrawingMode containsObject:@(terminal.charset)];
}

- (void)reverseIndex {
    [self.currentGrid cancelPendingWrap];
    if (self.currentGrid.cursorY == self.currentGrid.topMargin) {
        if (self.cursorOutsideLeftRightMargin) {
            return;
        } else {
            [self.currentGrid scrollDown];
            [self scrollKittyPlacementsDownBy:1];
        }
    } else {
        self.currentGrid.cursorY = MAX(0, self.currentGrid.cursorY - 1);
    }
    [self clearTriggerLine];
}

- (void)forwardIndex {
    // A wrap pending at the right margin, like one at the right edge, scrolls the content and
    // stays pending, as in xterm.
    if ((self.currentGrid.pendingWrapAwareCursorX == self.currentGrid.rightMargin && !self.cursorOutsideLeftRightMargin) ||
        self.currentGrid.cursorX == self.currentGrid.size.width) {
        [self.currentGrid moveContentLeft:1];
    } else {
        self.currentGrid.cursorX += 1;
    }
    [self clearTriggerLine];
}

- (void)backIndex {
    if ((self.currentGrid.cursorX == self.currentGrid.leftMargin && !self.cursorOutsideLeftRightMargin )||
        self.currentGrid.cursorX == 0) {
        [self.currentGrid moveContentRight:1];
    } else if (self.currentGrid.cursorX > 0) {
        self.currentGrid.cursorX -= 1;
    } else {
        return;
    }
    [self clearTriggerLine];
}

- (void)cursorLeft:(int)n {
    [self.currentGrid moveCursorLeft:n];
    [self clearTriggerLine];
    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

- (void)cursorRight:(int)n {
    [self.currentGrid moveCursorRight:n];
    [self clearTriggerLine];
    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

- (void)cursorDown:(int)n andToStartOfLine:(BOOL)toStart {
    [self.currentGrid moveCursorDown:n];
    if (toStart) {
        [self.currentGrid moveCursorToLeftMargin];
    }
    [self clearTriggerLine];
    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

- (void)cursorUp:(int)n andToStartOfLine:(BOOL)toStart {
    [self.currentGrid moveCursorUp:n];
    if (toStart) {
        [self.currentGrid moveCursorToLeftMargin];
    }
    [self clearTriggerLine];
    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandRangeDidChange];
    }
}

- (void)cursorToX:(int)x Y:(int)y {
    DLog(@"cursorToX:Y");
    // Set Y first so cursorToX: can check the target line's attribute.
    [self cursorToY:y];
    [self cursorToX:x];
}

- (void)cursorToX:(int)x {
    DLog(@"cursorToX:%d", x);
    int leftMargin = [self.currentGrid leftMargin];
    int rightMargin = [self.currentGrid rightMargin];
    const BOOL isDWL = [self.currentGrid currentLineIsDoubleWidth];

    // A column past the right edge puts the cursor on the last column, as in xterm. The position
    // one past the last column means that a wrap is pending, and absolute positioning must never
    // leave the cursor there. Clamping here also keeps the origin-mode addition below from
    // overflowing.
    int xPos = MIN(x - 1, self.currentGrid.size.width - 1);

    if (isDWL) {
        // Snap margins to character boundaries on double-width lines.
        leftMargin = (leftMargin + 1) & ~1;   // round up to even
        rightMargin = rightMargin & ~1;        // round down to even
        xPos = MIN(xPos, self.currentGrid.size.width / 2 - 1);
        xPos *= 2;
    }

    if ([self.terminal originMode]) {
        DLog(@"In origin mode. Interpret relative to left margin %d, don't go past right margin %d",
             leftMargin, rightMargin);
        xPos += leftMargin;
        xPos = MAX(leftMargin, MIN(rightMargin, xPos));
    }

    self.currentGrid.cursorX = xPos;
}

- (void)cursorToY:(int)y {
    DLog(@"cursorToY:%d", y);
    // Like the other vertical motions, VPA cancels a pending wrap, as in kitty and xterm.
    [self.currentGrid cancelPendingWrap];
    int yPos;
    int topMargin = self.currentGrid.topMargin;
    int bottomMargin = self.currentGrid.bottomMargin;

    // A row beyond the height ends up at the bottom edge or margin like the height does;
    // clamping it keeps the origin-mode addition below from overflowing.
    yPos = MIN(y - 1, self.currentGrid.size.height);

    if ([self.terminal originMode]) {
        DLog(@"In origin mode. Interpret relative to top margin %d, don't go past bottom margin %d",
             topMargin, bottomMargin);
        yPos += topMargin;
        yPos = MAX(topMargin, MIN(bottomMargin, yPos));
    }
    self.currentGrid.cursorY = yPos;
}

- (void)advanceCursorPastLastColumn {
    [self.currentGrid makeWrapPendingAtCursor];
}

- (BOOL)cancelPendingWrapRespectingMargins:(BOOL)respectingMargins {
    VT100Grid *grid = self.currentGrid;
    if (!grid.wrapPending) {
        return YES;
    }
    if (grid.size.width <= 0) {
        return NO;
    }
    // A wrap pending at the right margin is inside the margins. One pending at the right edge
    // is outside them when the right margin is left of the last column.
    if (respectingMargins &&
        !grid.wrapPendingAtMargin &&
        grid.useScrollRegionCols &&
        grid.size.width - 1 > grid.rightMargin) {
        DLog(@"Wrap pending outside the left and right margins");
        return NO;
    }
    [grid cancelPendingWrap];
    return YES;
}

- (void)moveScreenContentToBottom {
    if (self.terminalSoftAlternateScreenMode || self.currentGrid != self.primaryGrid) {
        return;
    }
    VT100Grid *grid = self.primaryGrid;
    // numberOfLinesUsed counts the cursor's line and every line above the last nonempty one, so
    // moving down by the rest keeps all content on screen.
    const int delta = self.height - grid.numberOfLinesUsed;
    DLog(@"delta=%@", @(delta));
    if (delta <= 0) {
        return;
    }
    [grid scrollRect:VT100GridRectMake(0, 0, self.width, self.height)
              downBy:delta
           softBreak:NO];
    // The kitty placements on the screen move down with its text.
    [_primaryKittyImageController shiftPlacementsEndingAtOrBelow:self.kittyScreenTopAbsLine by:delta];
    const int firstScreenLine = self.numberOfScrollbackLines;
    // An object that starts in scrollback and ends on screen keeps its start.
    [self shiftIntervalTreeObjectsInRange:VT100GridCoordRangeMake(0,
                                                                  firstScreenLine,
                                                                  self.width,
                                                                  firstScreenLine + self.height)
                            startingAfter:firstScreenLine - 1
                              downByLines:delta];
    grid.cursor = VT100GridCoordMake(grid.cursor.x, grid.cursor.y + delta);
}

- (void)ensureContentEndsAt:(int)line {
    if (line < 0 || line >= self.height || self.terminalSoftAlternateScreenMode) {
        return;
    }
    const int delta = self.currentGrid.cursor.y - line;
    if (delta == 0) {
        return;
    }
    DLog(@"delta=%@", @(delta));
    const int cursorX = self.currentGrid.cursor.x;
    if (delta > 0) {
        for (int i = 0; i < delta && self.currentGrid.cursor.y > 0; i++) {
            DLog(@"Scroll up");
            [self incrementOverflowBy:
             [self.currentGrid scrollWholeScreenUpIntoLineBuffer:self.linebuffer unlimitedScrollback:self.unlimitedScrollback]];
            [self.currentGrid setCursor:VT100GridCoordMake(cursorX, self.currentGrid.cursor.y - 1)];
        }
    } else if (self.currentGrid.cursor.y - delta < self.height){
        const int count = [self.currentGrid scrollWholeScreenDownByLines:-delta poppingFromLineBuffer:self.linebuffer];
        DLog(@"Scrolled down by %@", @ (count));
        if (count < -delta) {
            // Line buffer became empty
            const int marginalDelta = -delta - count;
            DLog( @"Scroll down by yet more: %@", @(marginalDelta));
            [self.currentGrid scrollRect:VT100GridRectMake(0, 0, self.width, self.height)
                                  downBy:marginalDelta
                               softBreak:NO];
            // The lines popped from the line buffer kept their absolute lines, but this moves the
            // screen's text down, so its kitty placements move with it.
            [self.kittyImageController shiftPlacementsEndingAtOrBelow:self.kittyScreenTopAbsLine
                                                                   by:marginalDelta];
        }
        [self shiftIntervalTreeObjectsInRange:VT100GridCoordRangeMake(0,
                                                                      0,
                                                                      self.numberOfScrollbackLines + self.height + delta,
                                                                      self.height)
                                startingAfter:-1
                                  downByLines:-delta];
        [self.currentGrid setCursor:VT100GridCoordMake(cursorX, self.currentGrid.cursor.y - delta)];
    }
}

- (void)setScrollRegionTop:(int)top bottom:(int)bottom {
    if (top >= 0 &&
        top < self.currentGrid.size.height &&
        bottom >= 0 &&
        bottom < self.currentGrid.size.height &&
        bottom > top) {
        self.currentGrid.scrollRegionRows = VT100GridRangeMake(top, bottom - top + 1);

        if ([self.terminal originMode]) {
            self.currentGrid.cursor = VT100GridCoordMake(self.currentGrid.leftMargin,
                                                         self.currentGrid.topMargin);
        } else {
            self.currentGrid.cursor = VT100GridCoordMake(0, 0);
        }
    }
}

// The number of rows from the screen's top through the last screen row a kitty placement covers,
// or -1 if no placement covers a screen row.
- (int)lastGridLineWithKittyImage {
    // I use the delegate because this needs to be pixels, not points.
    const NSSize cellSize = [self kittyImageControllerCellSize];
    if (cellSize.height <= 0) {
        return -1;
    }
    const long long screenTop = self.kittyScreenTopAbsLine;
    long long result = -1;
    for (iTermKittyImageDraw *draw in self.kittyImageDraws) {
        // A virtual placement is drawn where its placeholder characters are, which are text, so
        // it has no rows of its own. A placement relative to one is placed by those characters
        // when a frame is drawn, so its frame here is not on the screen's rows either.
        if (draw.virtual || draw.anchorRefId != 0 || draw.destinationFrame.size.height <= 0) {
            continue;
        }
        // The destination frame of a clipped placement covers only its visible rows.
        const long long lastAbsRow = (long long)floor((NSMaxY(draw.destinationFrame) - 1) / cellSize.height);
        result = MAX(result, lastAbsRow - screenTop + 1);
    }
    if (result <= 0) {
        return -1;
    }
    return (int)MIN((long long)self.height, result);
}

// Returns -1 if none.
- (int)lastGridLineWithVisibleMarkOrAnnotation {
    const int firstGridLine = [self numberOfScrollbackLines];
    NSEnumerator *enumerator = [self.intervalTree reverseLimitEnumerator];
    NSArray *objects = [enumerator nextObject];
    while (objects) {
        for (id obj in objects) {
            id<IntervalTreeObject> ito = obj;
            const VT100GridCoordRange coordRange = [self coordRangeForInterval:ito.entry.interval];
            if (coordRange.start.y < firstGridLine) {
                return -1;
            }
            if ([obj isKindOfClass:[VT100ScreenMark class]] ||
                [obj isKindOfClass:[PTYAnnotation class]]) {
                return coordRange.start.y - firstGridLine;
            }
        }
        objects = [enumerator nextObject];
    }
    return -1;
}

- (LineBuffer *)lineBufferForScrollingScreenIntoHistory {
    if (self.terminal.softAlternateScreenMode && !self.saveToScrollbackInAlternateScreen) {
        return nil;
    }
    return self.linebuffer;
}

- (void)scrollScreenIntoHistory {
    // Scroll the top lines of the screen into history, up to and including the last non-
    // empty line.
    [self scrollScreenIntoHistoryWithLineBuffer:[self lineBufferForScrollingScreenIntoHistory]];
}

// Scrolls the screen's text into history while the kitty placements stay where they are on the
// screen, as kitty keeps them for ED 0.
- (void)scrollScreenIntoHistoryKeepingKittyPlacementsOnScreen {
    const long long screenTopBefore = self.kittyScreenTopAbsLine;
    [self scrollScreenIntoHistoryWithLineBuffer:[self lineBufferForScrollingScreenIntoHistory]
                            countingKittyImages:NO];
    [self.kittyImageController shiftPlacementsEndingAtOrBelow:screenTopBefore
                                                            by:self.kittyScreenTopAbsLine - screenTopBefore];
}

- (void)scrollScreenIntoHistoryWithLineBuffer:(LineBuffer *)lineBuffer {
    [self scrollScreenIntoHistoryWithLineBuffer:lineBuffer countingKittyImages:YES];
}

// With countingKittyImages, the lines scrolled include every screen row a kitty placement covers
// (see lastGridLineWithKittyImage), so the placements go into history with the text.
- (void)scrollScreenIntoHistoryWithLineBuffer:(LineBuffer *)lineBuffer
                          countingKittyImages:(BOOL)countingKittyImages {
    const int n = MAX(countingKittyImages ? self.lastGridLineWithKittyImage : -1,
                      MAX(self.lastGridLineWithVisibleMarkOrAnnotation + 1,
                          [self.currentGrid numberOfNonEmptyLinesIncludingWhitespaceAsEmpty:YES]));
    for (int i = 0; i < n; i++) {
        [self incrementOverflowBy:
         [self.currentGrid scrollWholeScreenUpIntoLineBuffer:lineBuffer
                                         unlimitedScrollback:self.unlimitedScrollback]];
    }
}

- (void)eraseInDisplayBeforeCursor:(BOOL)before afterCursor:(BOOL)after decProtect:(BOOL)dec {
    [self eraseInDisplayBeforeCursor:before afterCursor:after decProtect:dec erasingKittyPlacements:YES];
}

// Erases the whole screen as ED 2 does, but frees no kitty image that has an id. Used when
// iTerm2 saves the screen into the scrollback on its own, without the program asking for an
// erase.
- (void)eraseScreenKeepingKittyImages {
    [self eraseInDisplayBeforeCursor:YES afterCursor:YES decProtect:NO erasingKittyPlacements:NO];
}

// With `erasingKittyPlacements` an erase of the whole screen deletes the kitty placements on the
// screen and frees the images left without placements, as kitty's ED 2 does. Without it the
// placements move into the scrollback with the text, since moving the text counts every screen
// row a placement covers (see lastGridLineWithKittyImage), up to a screen's height. A
// non-virtual placement that still reaches the screen after the move, because it extends below
// the screen's last row, is deleted as if it had scrolled out of the scrollback, which frees its
// image only if the image has no id and no other placement. When protected text keeps the screen
// from moving, no placement is deleted.
- (void)eraseInDisplayBeforeCursor:(BOOL)before
                       afterCursor:(BOOL)after
                        decProtect:(BOOL)dec
            erasingKittyPlacements:(BOOL)erasingKittyPlacements {
    int x1, yStart, x2, y2;
    BOOL shouldHonorProtected = NO;
    switch (self.protectedMode) {
        case VT100TerminalProtectedModeNone:
            shouldHonorProtected = NO;
            break;
        case VT100TerminalProtectedModeISO:
            shouldHonorProtected = YES;
            break;
        case VT100TerminalProtectedModeDEC:
            shouldHonorProtected = dec;
            break;
    }
    if (before && after) {
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenRemoveSelection];
        } name:@"erase in display"];
        if (erasingKittyPlacements) {
            [self eraseKittyPlacementsOnScreenAround:^{
                if (!shouldHonorProtected) {
                    [self scrollScreenIntoHistory];
                }
            }];
        } else if (!shouldHonorProtected) {
            [self scrollScreenIntoHistory];
            [self.kittyImageController removePlacementsEndingAtOrBelow:self.kittyScreenTopAbsLine];
        }
        x1 = 0;
        yStart = 0;
        x2 = self.currentGrid.size.width - 1;
        y2 = self.currentGrid.size.height - 1;
    } else if (before) {
        x1 = 0;
        yStart = 0;
        // Through the column holding the last character printed when a wrap is pending.
        x2 = self.currentGrid.pendingWrapAwareCursorX;
        y2 = self.currentGrid.cursor.y;
    } else if (after) {
        // No form of Erase in Display moves the cursor, so a pending wrap stays pending, as in
        // kitty. While a wrap is pending at the right edge of the screen, the cursor column equals
        // the width, which is past the end of the cursor's row. ED 0 then erases nothing on the
        // cursor's row and starts at the first column of the row below, just as EL 0 erases
        // nothing and as kitty's ED 0 does. When the cursor is on the last row, yStart is past
        // the last row and nothing is erased. Because no cell of the cursor's row is erased, a
        // mark saying that the row wraps onto the next one stays even though the next row is
        // now empty; kitty also keeps its row marked as wrapped.
        if (self.currentGrid.cursor.x >= self.currentGrid.size.width) {
            x1 = 0;
            yStart = self.currentGrid.cursor.y + 1;
        } else {
            x1 = self.currentGrid.cursor.x;
            yStart = self.currentGrid.cursor.y;
        }
        x2 = self.currentGrid.size.width - 1;
        y2 = self.currentGrid.size.height - 1;
        if (x1 == 0 && yStart == 0 && [iTermAdvancedSettingsModel saveScrollBufferWhenClearing] && self.terminal.softAlternateScreenMode) {
            // Save the whole screen. This helps the "screen" terminal, where CSI H CSI J is used to
            // clear the screen.
            // Only do it in alternate screen mode to avoid doing this for zsh (issue 8822)
            // And don't do it if in a protection mode since that would defeat the purpose.
            [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
                [delegate screenRemoveSelection];
            } name:@"erase in display"];
            if (!shouldHonorProtected) {
                [self scrollScreenIntoHistoryKeepingKittyPlacementsOnScreen];
            }
        } else if (self.cursorX == 1 && self.cursorY == 1 && self.terminal.lastToken.type == VT100CSI_CUP) {
            // This is important for tmux integration with shell integration enabled. The screen
            // terminal uses ED 0 instead of ED 2 to clear the screen (e.g., when you do ^L at the shell).
            [self removePromptMarksBelowLine:yStart + self.numberOfScrollbackLines];
        }
    } else {
        return;
    }
    if (after) {
        [self removeSoftEOLBeforeCursor];
    }
    if (yStart > y2) {
        // This happens only for ED 0 with a wrap pending on the last row, where nothing is left
        // to erase.
        [self clearTriggerLine];
        return;
    }
    VT100GridRun theRun = VT100GridRunFromCoords(VT100GridCoordMake(x1, yStart),
                                                 VT100GridCoordMake(x2, y2),
                                                 self.currentGrid.size.width);
    if (shouldHonorProtected) {
        // x2 is inclusive but a coord range's end is exclusive.
        const BOOL foundProtected = [self selectiveEraseRange:VT100GridCoordRangeMake(x1, yStart, x2 + 1, y2)
                                              eraseAttributes:YES];
        const BOOL eraseAll = (x1 == 0 && yStart == 0 && x2 == self.currentGrid.size.width - 1 && y2 == self.currentGrid.size.height - 1);
        if (!foundProtected && eraseAll) {  // xterm has this logic, so we do too. My guess is that it's an optimization.
            self.protectedMode = VT100TerminalProtectedModeNone;
        }
    } else {
        // Before the cells go, because setCharsFrom: preserves the DWL_SPACER
        // layout of a line it still believes is double-width.
        [self resetLineAttributesForEraseInDisplayBefore:before after:after];
        [self.currentGrid setCharsInRun:theRun
                                 toChar:0
                     externalAttributes:nil];
    }
    [self clearTriggerLine];
}

// DEC's ED says "when you erase complete lines, they become single-height,
// single-width lines, with all visual character attributes cleared." xterm
// implements that in ClearBufRows ("clearing the whole row resets the doublesize
// characters"), with three wrinkles we match: ED 0 from the home position and
// ED 1 from the last cell are promoted to ED 2, so they reset every line; the
// cursor's own line is otherwise left alone even when the erase happens to blank
// it entirely (xterm's ClearBelow/ClearAbove use ClearRight/ClearLeft there,
// which never reset); and a selective erase resets nothing, because xterm falls
// back to per-line ClearInLine when protected mode is on.
- (void)resetLineAttributesForEraseInDisplayBefore:(BOOL)before after:(BOOL)after {
    const int height = self.currentGrid.size.height;
    const int width = self.currentGrid.size.width;
    const int cursorX = self.currentGrid.cursorX;
    const int cursorY = self.currentGrid.cursorY;
    int firstLine;
    int lastLine;

    if (before && after) {
        firstLine = 0;
        lastLine = height - 1;
    } else if (after) {
        const BOOL atHome = (cursorX == 0 && cursorY == 0);
        firstLine = atHome ? 0 : cursorY + 1;
        lastLine = height - 1;
    } else if (before) {
        const BOOL atLastCell = (cursorX >= width - 1 && cursorY == height - 1);
        firstLine = 0;
        lastLine = atLastCell ? height - 1 : cursorY - 1;
    } else {
        return;
    }

    [self.currentGrid setLineAttribute:iTermLineAttributeSingleWidth
                           onLinesFrom:firstLine
                                    to:lastLine];
}

- (void)eraseLineBeforeCursor:(BOOL)before afterCursor:(BOOL)after decProtect:(BOOL)dec {
    BOOL shouldHonorProtected = NO;
    switch (self.protectedMode) {
        case VT100TerminalProtectedModeNone:
            shouldHonorProtected = NO;
            break;
        case VT100TerminalProtectedModeISO:
            shouldHonorProtected = YES;
            break;
        case VT100TerminalProtectedModeDEC:
            shouldHonorProtected = dec;
            break;
    }
    int x1 = 0;
    int x2 = 0;

    if (before && after) {
        x1 = 0;
        x2 = self.currentGrid.size.width - 1;
    } else if (before) {
        x1 = 0;
        // Through the column holding the last character printed when a wrap is pending.
        x2 = self.currentGrid.pendingWrapAwareCursorX;
    } else if (after) {
        // No form of Erase in Line moves the cursor, so a pending wrap stays pending, as in kitty.
        // While a wrap is pending at the right edge of the screen, the cursor column equals the
        // width, so this range is empty and EL 0 leaves the last column alone. GNU grep, for
        // example, sends EL 0 right after colored text; when that text ends in the last column,
        // erasing the last column would remove its final character.
        x1 = self.currentGrid.cursor.x;
        x2 = self.currentGrid.size.width - 1;
    } else {
        return;
    }
    if (after) {
        [self removeSoftEOLBeforeCursor];
    }

    if (shouldHonorProtected) {
        // x2 is inclusive but a coord range's end is exclusive.
        [self selectiveEraseRange:VT100GridCoordRangeMake(x1,
                                                          self.currentGrid.cursor.y,
                                                          x2 + 1,
                                                          self.currentGrid.cursor.y)
                  eraseAttributes:YES];
    } else {
        VT100GridRun theRun = VT100GridRunFromCoords(VT100GridCoordMake(x1, self.currentGrid.cursor.y),
                                                     VT100GridCoordMake(x2, self.currentGrid.cursor.y),
                                                     self.currentGrid.size.width);
        [self.currentGrid setCharsInRun:theRun
                                 toChar:0
                     externalAttributes:nil];
    }
}

- (void)eraseCharactersAfterCursor:(int)j {
    if (j <= 0) {
        return;
    }
    // Erase Character has no margin check, so with a wrap pending it always erases from the last
    // column.
    if (![self cancelPendingWrapRespectingMargins:NO]) {
        return;
    }
    // Erasing more than the width erases to the end of the line, as the width does. Clamping
    // keeps the doubling and the additions below from overflowing.
    j = MIN(j, self.currentGrid.size.width);
    if ([self.currentGrid currentLineIsDoubleWidth]) {
        j *= 2;
    }

    switch (self.protectedMode) {
        case VT100TerminalProtectedModeNone:
        case VT100TerminalProtectedModeDEC: {
            // Do not honor protected mode.
            int limit = MIN(self.currentGrid.cursorX + j, self.currentGrid.size.width);
            [self.currentGrid setCharsFrom:self.currentGrid.cursor
                                        to:VT100GridCoordMake(limit - 1, self.currentGrid.cursorY)
                                    toChar:[self.currentGrid defaultChar]
                        externalAttributes:nil];
            // TODO: This used to always set the continuation mark to hard, but I think it should only do that if the last char in the line is erased.
            [self clearTriggerLine];
            break;
        }
        case VT100TerminalProtectedModeISO:
            // honor protected mode.
            [self selectiveEraseRange:VT100GridCoordRangeMake(self.currentGrid.cursorX,
                                                              self.currentGrid.cursorY,
                                                              MIN(self.currentGrid.size.width, self.currentGrid.cursorX + j),
                                                              self.currentGrid.cursorY)
                      eraseAttributes:YES];
            break;
    }
}

// Remove soft eol on previous line, provided the cursor is on the first column. This is useful
// because zsh likes to ED 0 after wrapping around before drawing the prompt. See issue 8938.
// For consistency, EL uses it, too.
- (void)removeSoftEOLBeforeCursor {
    if (self.currentGrid.cursor.x != 0) {
        return;
    }
    if (self.currentGrid.haveScrollRegion) {
        return;
    }
    if (self.currentGrid.cursor.y > 0) {
        // If the previous line has content reaching the right edge, the soft
        // wrap is still valid. This handles the common case where shells like
        // zsh erase and redraw wrapped command lines: the erase removes the
        // continuation content temporarily, but the previous line is still full
        // and will wrap again after the redraw.
        const screen_char_t *prevLine = [self.currentGrid immutableScreenCharsAtLineNumber:self.currentGrid.cursor.y - 1];
        if (prevLine[self.currentGrid.size.width - 1].code != 0) {
            return;
        }
        [self.currentGrid setContinuationMarkOnLine:self.currentGrid.cursor.y - 1 to:EOL_HARD];
    } else {
        [self.linebuffer setPartial:NO];
    }
}

- (BOOL)selectiveEraseRange:(VT100GridCoordRange)range eraseAttributes:(BOOL)eraseAttributes {
    __block BOOL foundProtected = NO;
    const screen_char_t dc = self.currentGrid.defaultChar;
    iTermExternalAttribute *fillEA = eraseAttributes ? [self.currentGrid externalAttributeForFillChar:&dc] : nil;
    [self.currentGrid mutateCharactersInRange:range
                                      dwcFree:YES
                                        block:^(screen_char_t *sct,
                                                iTermExternalAttribute **eaOut,
                                                VT100GridCoord coord,
                                                BOOL *stop) {
        if (self.protectedMode != VT100TerminalProtectedModeNone && sct->guarded) {
            foundProtected = YES;
            return;
        }
        VT100ScreenEraseCell(sct, eaOut, eraseAttributes, &dc, fillEA);
    }];
    [self clearTriggerLine];
    return foundProtected;
}

void VT100ScreenEraseCell(screen_char_t *sct,
                          iTermExternalAttribute **eaOut,
                          BOOL eraseAttributes,
                          const screen_char_t *defaultChar,
                          iTermExternalAttribute *fillAttribute) {
    if (eraseAttributes) {
        *sct = *defaultChar;
        sct->code = ' ';
        *eaOut = fillAttribute;
        return;
    }
    sct->code = ' ';
    sct->complexChar = NO;
    sct->image = NO;
    sct->virtualPlaceholder = NO;
    if ((*eaOut).url) {
        *eaOut = [iTermExternalAttribute attributeHavingUnderlineColor:(*eaOut).hasUnderlineColor
                                                        underlineColor:(*eaOut).underlineColor
                                                              overline:(*eaOut).overline
                                                                   url:nil
                                                           blockIDList:nil
                                                           controlCode:nil
                                                    dualModeForeground:(*eaOut).dualModeForeground
                                                    dualModeBackground:(*eaOut).dualModeBackground];
    }
}

- (void)eraseScreenAndRemoveSelection {
    // Unconditionally clear the whole screen, regardless of cursor position.
    // This behavior changed in the Great VT100Grid Refactoring of 2013. Before, clearScreen
    // used to move the cursor's wrapped line to the top of the screen. It's only used from
    // DECSET 1049, and neither xterm nor terminal have this behavior, and I'm not sure why it
    // would be desirable anyway. Like xterm (and unlike Terminal) we leave the cursor put.
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenRemoveSelection];
    } name:@"erase screen and remove selection"];
    // clearAllWithChar: rather than setCharsFrom: because the alt grid outlives a
    // trip through the primary buffer (showAltBuffer only allocates it when it is
    // nil, and showPrimaryBuffer never clears it), so a line left double-width by
    // a previous visit would otherwise still be double-width when an app enters
    // the alternate screen again.
    [self.currentGrid clearAllWithChar:[self.currentGrid defaultChar]];
}

- (int)numberOfLinesToPreserveWhenClearingScreen {
    if (VT100GridAbsCoordEquals(self.currentPromptRange.start, self.currentPromptRange.end)) {
        // Prompt range not defined.
        return 1;
    }
    if (self.commandStartCoord.x < 0) {
        // Prompt apparently hasn't ended.
        return 1;
    }
    id<VT100ScreenMarkReading> lastCommandMark = [self lastPromptMark];
    if (!lastCommandMark) {
        // Never had a mark.
        return 1;
    }

    VT100GridCoordRange lastCommandMarkRange = [self coordRangeForInterval:lastCommandMark.entry.interval];
    int cursorLine = self.cursorY - 1 + self.numberOfScrollbackLines;
    int cursorMarkOffset = cursorLine - lastCommandMarkRange.start.y;
    return 1 + cursorMarkOffset;
}

- (void)resetPreservingPrompt:(BOOL)preservePrompt modifyContent:(BOOL)modifyContent {
    if (modifyContent) {
        const int linesToSave = [self numberOfLinesToPreserveWhenClearingScreen];
        [self clearTriggerLine];
        // As in kitty, a reset deletes the alternate screen's placements on that screen. Those in
        // the shared scrollback stay with their text, as kitty keeps the main screen's images in
        // its scrollback; kitty's alternate screen has no scrollback. When the alternate screen
        // is hidden its placements are first moved to where its rows are now.
        [_alternateKittyImageController catchUpWithScreenTop:self.kittyScreenTopAbsLine];
        [_alternateKittyImageController clearPlacementsOnScreenOnly:YES screenTop:self.kittyScreenTopAbsLine];
        void (^reset)(void) = ^{
            [self eraseKittyPlacementsOnScreenAround:^{
                if (preservePrompt) {
                    [self clearAndResetScreenSavingLines:linesToSave];
                } else {
                    [self incrementOverflowBy:[self.currentGrid resetWithLineBuffer:self.linebuffer
                                                                unlimitedScrollback:self.unlimitedScrollback
                                                                 preserveCursorLine:NO
                                                              additionalLinesToSave:0]];
                }
            }];
        };
        if (_resetIsForControlSequence) {
            // tmux clears the screen for RIS as it does for ED 2.
            [self performTmuxScreenClear:reset];
        } else {
            reset();
        }
    }
    _resetIsForControlSequence = NO;

    // Use a joined side effect to force any pending side effects (including those possibly added by
    // clearTriggerLine above) to execute.
    __weak __typeof(self) weakSelf = self;
    [self addJoinedSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [weakSelf continueResettingWithModifyContent:modifyContent];
    } name:@"reset preserving prompt"];
}

- (void)continueResettingWithModifyContent:(BOOL)modifyContent {
    [self setInitialTabStops];

    for (int i = 0; i < NUM_CHARSETS; i++) {
        [self setCharacterSet:i usesLineDrawingMode:NO];
    }

    [self loadInitialColorTable];
    if (modifyContent) {
        // Unmanaged because there are various things that add joined blocks, such as changing
        // whether cursor line movement is tracked or resetting colors. Paused because this will change
        // colors that could be queried for.
        dispatch_queue_t queue = _queue;
        __weak __typeof(self) weakSelf = self;
        [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
            [delegate screenDidReset];  // This could change the profile
            dispatch_async(queue, ^{
                [weakSelf finishResetting];
                [unpauser unpause];
            });
        } name:@"continue resetting"];
    } else {
        [self finishResetting];
    }
}

- (void)finishResetting {
    [self invalidateCommandStartCoordWithoutSideEffects];
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenSetTabStatus:[VT100TabStatusUpdate clear]];
        [delegate screenDidClearTabStatusForReset];
        [delegate screenSetCursorVisible:YES];
    } name:@"finish resetting"];
    [self.currentGrid markCharDirty:YES at:self.currentGrid.cursor updateTimestamp:NO];
}

- (void)resetScrollbackOverflow {
    DLog(@"begin %@", @(self.scrollbackOverflow));
    self.scrollbackOverflow = 0;
}

// Locations kept as resilient coordinates, such as a prompt mark's prompt range, command range and
// output start, move only when a notification tells them to. Clearing `history` lines of
// scrollback lowers the absolute line number of every screen row by that many, so this moves them
// up by the same amount. A location that was in the cleared scrollback refers to no text any more
// and becomes invalid.
//
// Both threads' pools are told: the mutation thread's now, and the main thread's in a side effect.
// Side effects run in order with the ones that keep the main thread's copies of the marks up to
// date, so the main thread's copies are moved after every earlier change has reached them and
// before any mark added after this clear is bound to that pool.
- (void)moveResilientCoordinatesUpAfterClearingScrollbackLines:(int)history {
    if (history <= 0) {
        return;
    }
    const long long firstScreenAbsLineBefore = self.cumulativeScrollbackOverflow + history;
    VT100GridAbsCoord (^converter)(VT100GridAbsCoord) = ^VT100GridAbsCoord(VT100GridAbsCoord coord) {
        if (coord.y < firstScreenAbsLineBefore) {
            return VT100GridAbsCoordInvalid;
        }
        return VT100GridAbsCoordMake(coord.x, coord.y - history);
    };
    [iTermRCResizeNotification postWithGuid:self.uniqueIdentifier converter:converter];
    // That moved resilient coordinates in the tree's marks, which the tree can't see.
    [self.mutableIntervalTree noteContentsChanged];
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenResizeResilientCoordinates:converter];
    } name:@"move resilient coordinates after clearing scrollback"];
}

- (void)clearScrollbackBuffer {
    const int history = self.numberOfScrollbackLines;
    const long long kittyScreenTopBefore = self.kittyScreenTopAbsLine;
    [self.hiddenKittyImageController catchUpWithScreenTop:kittyScreenTopBefore];

    // Remove all interval tree marks above the grid.
    [self removeIntervalTreeObjectsInRange:VT100GridCoordRangeMake(0,
                                                                   0,
                                                                   self.width, history)];
    [self removeInaccessibleIntervalTreeObjects];

    // Move all remaining (i.e., on-grid) interval tree objects up.
    [self.mutableIntervalTree bulkMoveObjects:[self.intervalTree allObjects] block:^Interval * _Nonnull(id<IntervalTreeObject> object) {
        VT100GridAbsCoordRange range = [self absCoordRangeForInterval:object.entry.interval];
        range.start.y -= history;
        range.end.y -= history;
        // Clamp to valid coordinates to prevent negative interval limits.
        if (range.end.y < 0) {
            range.end.y = 0;
            range.end.x = 0;
        }
        if (range.start.y < 0) {
            range.start.y = 0;
            range.start.x = 0;
        }
        return [self intervalForGridAbsCoordRange:range];
    }];

    [self.linebuffer clear];
    [self moveCommandCoordinatesUpAfterClearingScrollbackLines:history];
    [self moveResilientCoordinatesUpAfterClearingScrollbackLines:history];
    // The screen's lines moved up by the number of lines that were in history. Both screens'
    // kitty placements on them move along, and those in history are removed.
    [_primaryKittyImageController scrollbackWasClearedWithScreenTop:kittyScreenTopBefore lineCount:history];
    [_alternateKittyImageController scrollbackWasClearedWithScreenTop:kittyScreenTopBefore lineCount:history];
    // History is empty, so no image has a cell there. A code left behind would keep an image
    // drawn over on screen from being released.
    [_imageCodesInHistory removeAllIndexes];
    [self resetScrollbackOverflow];
    // The bulkMoveObjects above rewrote every surviving fold's absolute coordinate, so the cached
    // bottommost-fold line is stale.
    _foldCacheDirty = YES;
    [self.currentGrid markAllCharsDirty:YES updateTimestamps:YES];
    [self reloadMarkCache];
    self.lastCommandMark = nil;
    // Aid registry: every removed mark's entry was already dropped via
    // -willRemoveScreenMarksFromIntervalTree: as the removes fired above.
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenResetTailFind];
        [delegate screenClearHighlights];
        [delegate screenRemoveSelection];
        [delegate screenDidClearScrollbackBuffer];
        [delegate screenRefreshFindOnPageView];
        [unpauser unpause];
    } name:@"clear scrollback buffer"];
}

- (void)clearBufferWithoutTriggersSavingPrompt:(BOOL)savePrompt {
    [self performBlockWithoutTriggers:^{
        [self clearBufferSavingPrompt:savePrompt];
    }];
}

- (void)clearBufferSavingPrompt:(BOOL)savePrompt {
    // Cancel out the current command if shell integration is in use and we are
    // at the shell prompt.
    RLog(@"clear buffer saving prompt");
    const int linesToSave = savePrompt ? [self numberOfLinesToPreserveWhenClearingScreen] : 0;
    id<VT100ScreenMarkReading> mark = [self lastPromptMark];
    const BOOL detectedByTrigger = mark.promptDetectedByTrigger;
    // NOTE: This is in screen coords (y=0 is the top)
    VT100GridCoord newCommandStart = VT100GridCoordMake(-1, -1);
    if (self.commandStartCoord.x >= 0) {
        // Compute the new location of the command's beginning, which is right
        // after the end of the prompt in its new location.
        int numberOfPromptLines = 1;
        if (!VT100GridAbsCoordEquals(self.currentPromptRange.start, self.currentPromptRange.end)) {
            numberOfPromptLines = MAX(1, self.currentPromptRange.end.y - self.currentPromptRange.start.y + 1);
        }
        newCommandStart = VT100GridCoordMake(self.commandStartCoord.x, numberOfPromptLines - 1);

        // Abort the current command.
        [self commandWasAborted];
    }
    // There is no last command after clearing the screen, so reset it.
    self.lastCommandOutputRange = VT100GridAbsCoordRangeMake(-1, -1, -1, -1);

    DLog(@"Erase interval tree objects above grid");
    // Erase interval tree objects above grid.
    VT100GridAbsCoordRange absRangeToClear = VT100GridAbsCoordRangeMake(0, 0, self.width, self.numberOfScrollbackLines + self.cumulativeScrollbackOverflow);
    Interval *intervalToClear = [self intervalForGridAbsCoordRange:absRangeToClear];
    DLog(@"BEFORE: %@", self.mutableMarkCache.description);
    [self.mutableMarkCache eraseUpToLocation:intervalToClear.limit - 1];
    DLog(@"AFTER: %@", self.mutableMarkCache.description);
    [self removeIntervalTreeObjectsInAbsRange:absRangeToClear
                          exceptAbsCoordRange:VT100GridAbsCoordRangeMake(-1, -1, -1, -1)];

    // Clear the grid by scrolling it up into history.
    [self clearAndResetScreenSavingLines:linesToSave];
    // Erase history.
    [self clearScrollbackBuffer];
    [_primaryKittyImageController clear];
    [_alternateKittyImageController clear];

    // Redraw soon.
    [self redrawSoon];

    if (savePrompt && newCommandStart.x >= 0) {
        // Create a new mark and inform the delegate that there's new command start coord.
        [self setPromptStartLine:self.numberOfScrollbackLines detectedByTrigger:detectedByTrigger aid:nil];
        [self commandDidStartAtScreenCoord:newCommandStart];
    }
    [self.terminal resetSavedCursorPositions];
}

// Calling -screenUpdateDisplay: while joined erases the dirty bits which breaks syncing grid
// content back to the main thread.
- (void)redrawSoon {
    if (self.performingJoinedBlock) {
        _screenNeedsUpdate = YES;
        return;
    }
    // Can't do this from a side-effect because it might detect a current job change and join.
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        id<VT100ScreenDelegate> delegate = weakSelf.sideEffectPerformer.sideEffectPerformingScreenDelegate;
        [delegate screenUpdateDisplay:NO];
    });
}


// This clears the screen, leaving the cursor's line at the top and preserves the cursor's x
// coordinate. Scroll regions and the saved cursor position are reset.
- (void)clearAndResetScreenSavingLines:(int)linesToSave {
    DLog(@"clear grid. numberOfScrollbackLines=%@, cumulative overflow=%@", @(self.numberOfScrollbackLines), @(self.cumulativeScrollbackOverflow));
    [self clearTriggerLine];
    // This clears the screen.
    int x = self.currentGrid.cursorX;
    [self incrementOverflowBy:[self.currentGrid resetWithLineBuffer:self.linebuffer
                                                unlimitedScrollback:self.unlimitedScrollback
                                                 preserveCursorLine:linesToSave > 0
                                              additionalLinesToSave:MAX(0, linesToSave - 1)]];
    self.currentGrid.cursorX = x;
    self.currentGrid.cursorY = linesToSave - 1;
    DLog(@"will remove interval tree objects in grid. numberOfScrollbackLines=%@, cumulative overflow=%@", @(self.numberOfScrollbackLines), @(self.cumulativeScrollbackOverflow));
    [self removeIntervalTreeObjectsInRange:VT100GridCoordRangeMake(0,
                                                                   self.numberOfScrollbackLines,
                                                                   self.width,
                                                                   self.numberOfScrollbackLines + self.height)];
    DLog(@"done clearing grid");
}

- (void)clearFromAbsoluteLineToEnd:(long long)unsafeAbsLine {
    [self performBlockWithoutTriggers:^{
        [self reallyClearFromAbsoluteLineToEnd:unsafeAbsLine];
    }];
}

- (void)reallyClearFromAbsoluteLineToEnd:(long long)unsafeAbsLine {
    const VT100GridCoord cursorCoord = VT100GridCoordMake(self.currentGrid.cursor.x,
                                                          self.currentGrid.cursor.y + self.numberOfScrollbackLines);
    const long long totalScrollbackOverflow = self.cumulativeScrollbackOverflow;
    const VT100GridAbsCoord absCursorCoord = VT100GridAbsCoordFromCoord(cursorCoord, totalScrollbackOverflow);
    iTermTextExtractor *extractor = [[iTermTextExtractor alloc] initWithDataSource:self];
    const VT100GridWindowedRange cursorLineRange = [extractor rangeForWrappedLineEncompassing:cursorCoord
                                                                         respectContinuations:YES
                                                                                     maxChars:100000];
    // When the cursor is among the removed lines, its whole wrapped line is put back where the
    // removal begins. If that line starts above the first removed line, its first rows would stay
    // and the whole line would be written again below them, showing part of it twice. The line
    // holding the cursor must appear exactly once and in full, so in that case the removal begins
    // at the line's first row and the line is put back where it was.
    const long long requestedAbsLine = MAX(totalScrollbackOverflow, unsafeAbsLine);
    const long long cursorLineStartAbsLine = cursorLineRange.coordRange.start.y + totalScrollbackOverflow;
    const BOOL clearingFromInsideCursorLine = (cursorLineStartAbsLine < requestedAbsLine &&
                                               absCursorCoord.y >= requestedAbsLine);
    const long long absLine = clearingFromInsideCursorLine ? cursorLineStartAbsLine : requestedAbsLine;
    ScreenCharArray *savedLine = [extractor combinedLinesInRange:NSMakeRange(cursorLineRange.coordRange.start.y,
                                                                             cursorLineRange.coordRange.end.y - cursorLineRange.coordRange.start.y + 1)];
    savedLine = [savedLine screenCharArrayByRemovingTrailingNullsAndHardNewline];

    const long long firstScreenAbsLine = self.numberOfScrollbackLines + totalScrollbackOverflow;
    DLog(@"absLine=%@ firstScreenAbsLine=%@ diff=%@", @(absLine), @(firstScreenAbsLine), @(absLine - firstScreenAbsLine));
    // The text from absLine to the end goes, and with it the kitty placements on it. The history
    // after absLine goes too, so the other screen's grid moves up to absLine.
    [self.kittyImageController removePlacementsEndingAtOrBelow:absLine];
    [self.kittyImageController scrollbackLinesWereErasedFromLine:absLine];
    [self.hiddenKittyImageController catchUpWithScreenTop:firstScreenAbsLine];
    [self.hiddenKittyImageController linesWereRemovedFrom:absLine to:firstScreenAbsLine];
    [self clearGridFromLineToEnd:MAX(0, absLine - firstScreenAbsLine)];

    [self clearScrollbackBufferFromLine:absLine - self.cumulativeScrollbackOverflow];
    const VT100GridCoordRange coordRange = VT100GridCoordRangeMake(0,
                                                                   absLine - totalScrollbackOverflow,
                                                                   self.width,
                                                                   self.numberOfScrollbackLines + self.height);

    NSMutableArray<id<IntervalTreeObject>> *marksToMove = [self removeIntervalTreeObjectsInRange:coordRange
                                                                                exceptCoordRange:cursorLineRange.coordRange];
    // When the cursor was among the removed lines, its wrapped line is put back starting at
    // absLine, so the text of that line moves up by the distance from the line's first row to
    // absLine. absLine is never below the first row of the cursor's wrapped line while the cursor
    // is among the removed lines (see above), so this distance is never negative then.
    const BOOL keptCursorLine = absCursorCoord.y >= absLine;
    const long long keptLineShift = cursorLineRange.coordRange.start.y + totalScrollbackOverflow - absLine;
    const long long cursorLineFirstAbsLine = cursorLineRange.coordRange.start.y + totalScrollbackOverflow;
    const long long cursorLineLastAbsLine = cursorLineRange.coordRange.end.y + totalScrollbackOverflow;
    const long long keptFromAbsLine = keptCursorLine ? cursorLineFirstAbsLine : -1;
    const long long keptLinesMovedUpBy = keptCursorLine ? MAX(0, keptLineShift) : 0;

    // Locations from absLine on lost their text, except those on the cursor's wrapped line when it
    // is put back: they move up with its text, by nothing when the line is put back where it was.
    // This is announced before the line is put back, because putting it back records locations in
    // the prompt mark (see the command range update below) that must not be moved again, and
    // before the marks on the line move, so that a fold or porthole on the line is recognized by
    // where it was. The main thread's announcement is a side effect queued here, ahead of the side
    // effects that move its copies of the marks, so it too sees them where they were.
    // Post immediately for mutation-thread ResilientCoordinates.
    {
        const long long overflow = self.cumulativeScrollbackOverflow;
        VT100GridAbsCoordRange (^intervalConverter)(id<IntervalTreeImmutableObject>) =
            ^VT100GridAbsCoordRange(id<IntervalTreeImmutableObject> obj) {
                const VT100GridCoordRange range = [self coordRangeForInterval:obj.entry.interval];
                return VT100GridAbsCoordRangeFromCoordRange(range, overflow);
            };
        [iTermRCClearToEndNotification postWithGuid:self.uniqueIdentifier
                                               absY:absLine
                                       keptFromAbsY:keptFromAbsLine
                                    keptThroughAbsY:cursorLineLastAbsLine
                                 keptLinesMovedUpBy:keptLinesMovedUpBy
                                  intervalConverter:intervalConverter];
        // That moved resilient coordinates in the tree's marks, which the tree can't see.
        [self.mutableIntervalTree noteContentsChanged];
    }
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenDidClearFromAbsoluteLineToEnd:absLine
                                  keepingAbsLinesFrom:keptFromAbsLine
                                              through:cursorLineLastAbsLine
                                            movedUpBy:keptLinesMovedUpBy];
    } name:@"really clear from absline to end 2"];

    if (keptCursorLine) {
        Interval *cursorLineInterval = [self intervalForGridCoordRange:cursorLineRange.coordRange];
        for (id<IntervalTreeObject> obj in [self.intervalTree objectsInInterval:cursorLineInterval]) {
            if ([marksToMove containsObject:obj]) {
                continue;
            }
            [marksToMove addObject:obj];
        }

        // Cursor was among the cleared lines. Restore the line content.
        const int restoredLineStartRow = absLine - totalScrollbackOverflow - self.numberOfScrollbackLines;
        const long long absLinesAboveScreenBeforeAppend = self.numberOfScrollbackLines + self.cumulativeScrollbackOverflow;
        self.currentGrid.cursor = VT100GridCoordMake(0, restoredLineStartRow);
        [self appendScreenChars:savedLine.line
                         length:savedLine.length
         externalAttributeIndex:iTermImmutableMetadataGetExternalAttributesIndex(savedLine.metadata)
                   continuation:savedLine.continuation
                       rtlFound:savedLine.metadata.rtlFound
                     imageFound:savedLine.metadata.imageFound
                  lineAttribute:savedLine.metadata.lineAttribute];
        // Appending leaves the cursor after the restored text, but the shell's line editor still
        // has it where it was within the line, which differs when the user moved it left. Put it
        // back at the same row of the line and the same column. Rows that scrolled off the top
        // while the line was appended move the line's first row up by as many rows.
        const long long rowsScrolledByAppend =
            self.numberOfScrollbackLines + self.cumulativeScrollbackOverflow - absLinesAboveScreenBeforeAppend;
        const long long restoredLineFirstRow = restoredLineStartRow - rowsScrolledByAppend;
        const long long cursorRow = restoredLineFirstRow + (cursorCoord.y - cursorLineRange.coordRange.start.y);
        const long long lineLastRow = restoredLineFirstRow + (cursorLineRange.coordRange.end.y - cursorLineRange.coordRange.start.y);
        const int lastRestoredRow = self.currentGrid.cursor.y;
        // When the text filled its last row exactly, the line may have wrapped onto an empty row
        // after it, so the line had more rows than the restored text fills. The restored text
        // ends in the pending-wrap position without a soft wrap, so mark the rows from its last
        // row up to the line's last row as wrapping, as they were before, whichever of those rows
        // the cursor is on, so that what is typed next continues the same line. A last row that
        // is not full did not wrap.
        const BOOL lineWrappedPastText = (self.currentGrid.cursor.x >= self.width &&
                                          lineLastRow > lastRestoredRow &&
                                          lineLastRow < self.height);
        if (lineWrappedPastText) {
            for (int row = lastRestoredRow; row < lineLastRow; row++) {
                [self.currentGrid setContinuationMarkOnLine:row to:EOL_SOFT];
            }
        }
        if (cursorRow > lastRestoredRow) {
            // The cursor was on a row after the line's last character. It goes back there only
            // when that row is still joined to the text; otherwise it stays after the text.
            if (lineWrappedPastText) {
                self.currentGrid.cursor = VT100GridCoordMake(cursorCoord.x, (int)cursorRow);
            }
        } else if (cursorRow >= 0) {
            self.currentGrid.cursor = VT100GridCoordMake(cursorCoord.x, (int)cursorRow);
        }

        // Restore marks on that line.
        const long long numberOfLinesRemoved = keptLineShift;
        if (numberOfLinesRemoved > 0) {
            [marksToMove enumerateObjectsUsingBlock:^(id<IntervalTreeObject>  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
                // Make an interval shifted up by `numberOfLinesRemoved`
                VT100GridCoordRange range = [self coordRangeForInterval:obj.entry.interval];
                range.start.y -= numberOfLinesRemoved;
                range.end.y -= numberOfLinesRemoved;
                Interval *interval = [self intervalForGridCoordRange:range];

                // Remove and re-add the object with the new interval.
                DLog(@"clearFromAbsoluteLineToEnd:%@", obj);
                const BOOL removed = [self removeObjectFromIntervalTree:obj];
                assert(removed);
                [self.mutableIntervalTree addObject:obj withInterval:interval];

                // Re-adding an annotation requires telling the delegate so it can create a vc
                id<PTYAnnotationReading> annotation = [PTYAnnotation castFrom:obj];
                if (annotation) {
                    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
                        [delegate screenDidAddNote:annotation focus:NO visible:YES];
                    } name:@"really clear from absline to end 1"];
                }
                [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver>  _Nonnull observer) {
                    [observer intervalTreeDidAddObjectOfType:iTermIntervalTreeObjectTypeForObject(obj)
                                                      onLine:range.start.y + totalScrollbackOverflow];
                } name:@"really clear from absline to end"];
            }];
        }
    } else {
        [marksToMove enumerateObjectsUsingBlock:^(id<IntervalTreeObject>  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            [self removeObjectFromIntervalTree:obj];
        }];
    }
    // Move the shell integration locations as the marks were moved.
    [self moveCommandCoordinatesAfterClearingFromAbsLine:absLine
                                     keepingAbsLinesFrom:keptFromAbsLine
                                                 through:cursorLineLastAbsLine
                                                    upBy:keptLinesMovedUpBy];
    [self reloadMarkCache];
    if (keptCursorLine && self.commandStartCoord.x != -1) {
        // Putting the line back updated the command range while the command start and the last
        // prompt line still held their old rows, which leaves the prompt mark with ranges on the
        // wrong rows when the line moved up. Now that they and the marks have moved, update it
        // again.
        [self commandRangeDidChange];
    }

    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenRemoveSelection];
    } name:@"really clear from absline to end 3"];
    [self setNeedsRedraw];
}


- (void)clearGridFromLineToEnd:(int)line {
    if (line >= 0 && line < self.height) {
        const VT100GridCoord savedCursor = self.currentGrid.cursor;
        self.currentGrid.cursor = VT100GridCoordMake(0, line);
        [self removeSoftEOLBeforeCursor];
        const VT100GridRun run = VT100GridRunFromCoords(VT100GridCoordMake(0, line),
                                                        VT100GridCoordMake(self.width, self.height),
                                                        self.width);
        [self.currentGrid setCharsInRun:run toChar:0 externalAttributes:nil];
        [self clearTriggerLine];
        self.currentGrid.cursor = savedCursor;
    }
}

- (void)clearScrollbackBufferFromLine:(int)line {
    const int width = self.width;
    const int scrollbackLines = [self.linebuffer numberOfWrappedLinesWithWidth:width];
    if (scrollbackLines < line) {
        return;
    }
    [self.linebuffer removeLastWrappedLines:scrollbackLines - MAX(0, line)
                                      width:width];
}

- (void)removeLastLine {
    // Every line moved into the line buffer below comes back except the one removed.
    [self performBlockAddingImageCodesOnlyInLastLinesOfHistory:^int{
        [self reallyRemoveLastLine];
        return 0;
    }];
}

- (void)reallyRemoveLastLine {
    DLog(@"BEGIN removeLastLine with cursor at %@", VT100GridCoordDescription(self.currentGrid.cursor));
    const int preHocNumberOfLines = [self.linebuffer numberOfWrappedLinesWithWidth:self.width];
    const int numberOfLinesAppended = [self.currentGrid appendLines:self.currentGrid.numberOfLinesUsed
                                                       toLineBuffer:self.linebuffer];
    if (numberOfLinesAppended <= 0) {
        return;
    }
    // removeLastRawLine below can shift fold coordinates (this is a grid->buffer->grid reshuffle, not a
    // plain line move), so the cached bottommost-fold line must be recomputed.
    _foldCacheDirty = YES;
    // clearAllWithChar: because restoreScreenFromLineBuffer: below sets metadata
    // only on the lines it restores, and numberOfLinesToPop can be smaller than
    // the number appended.
    [self.currentGrid clearAllWithChar:self.currentGrid.defaultChar];
    [self.linebuffer removeLastRawLine];
    const int postHocNumberOfLines = [self.linebuffer numberOfWrappedLinesWithWidth:self.width];
    const int numberOfLinesToPop = MAX(0, postHocNumberOfLines - preHocNumberOfLines);

    [self.currentGrid restoreScreenFromLineBuffer:self.linebuffer
                                  withDefaultChar:[self.currentGrid defaultChar]
                                maxLinesToRestore:numberOfLinesToPop];
    // One of the lines "removed" will be the one the cursor is on. Don't need to move it up for
    // that one.
    const int adjustment = self.currentGrid.cursorX > 0 ? 1 : 0;
    self.currentGrid.cursorX = 0;
    const int numberOfLinesRemoved = MAX(0, numberOfLinesAppended - numberOfLinesToPop);
    const int y = MAX(0, self.currentGrid.cursorY - numberOfLinesRemoved + adjustment);
    DLog(@"numLinesAppended=%@ numLinesToPop=%@ numLinesRemoved=%@ adjustment=%@ y<-%@",
         @(numberOfLinesAppended), @(numberOfLinesToPop), @(numberOfLinesRemoved), @(adjustment), @(y));
    self.currentGrid.cursorY = y;
    DLog(@"Cursor at %@", VT100GridCoordDescription(self.currentGrid.cursor));
}

// Move everything above the prompt mark into history.
- (void)clearForComposer {
    if (!_promptStateMachine.isEnteringCommand) {
        return;
    }
    if (self.terminal.softAlternateScreenMode) {
        return;
    }
    if (self.config.desiredComposerRows.intValue <= 0) {
        return;
    }
    id<VT100ScreenMarkReading> mark = [self lastPromptMark];
    Interval *interval = mark.entry.interval;
    if (!interval) {
        return;
    }
    const VT100GridAbsCoordRange absRange = [self absCoordRangeForInterval:interval];
    if (absRange.end.y <= self.numberOfScrollbackLines + self.totalScrollbackOverflow) {
        // Mark begins above screen.
        return;
    }

    // Move the prompt mark to the top of the grid.
    const int count = absRange.end.y - self.numberOfScrollbackLines - self.totalScrollbackOverflow - 1;
    for (int i = 0; i < count; i++) {
        [self incrementOverflowBy:
         [self.currentGrid scrollWholeScreenUpIntoLineBuffer:self.linebuffer
                                         unlimitedScrollback:self.unlimitedScrollback]];
    }

    // Add a bunch of blank lines to history so that it can then be moved down.
    // Note that this causes the interval tree objects to be misaligned.
    for (int i = 0; i < count; i++) {
        [self.linebuffer appendScreenCharArray:[ScreenCharArray emptyLineOfLength:self.width] width:self.width];
    }

    // Move the interval tree objects to be next to the prompt again.
    [self shiftIntervalTreeObjectsInRange:VT100GridCoordRangeMake(0,
                                                                  self.numberOfScrollbackLines - count,
                                                                  self.width,
                                                                  self.numberOfScrollbackLines)
                            startingAfter:self.numberOfScrollbackLines - count - 1
                              downByLines:count];
    // Move content down so prompt ends at the bottom of the screen. This is based on the cursor's
    // position.
    self.currentGrid.cursorY -= count;
    [self movePromptUnderComposerIfNeeded];
}

- (void)setUseColumnScrollRegion:(BOOL)mode {
    self.currentGrid.useScrollRegionCols = mode;
    self.altGrid.useScrollRegionCols = mode;
    if (!mode) {
        self.currentGrid.scrollRegionCols = VT100GridRangeMake(0, self.currentGrid.size.width);
    }
}

- (void)setLeftMargin:(int)scrollLeft rightMargin:(int)scrollRight {
    if (self.currentGrid.useScrollRegionCols) {
        self.currentGrid.scrollRegionCols = VT100GridRangeMake(scrollLeft,
                                                               scrollRight - scrollLeft + 1);
        // set cursor to the home position
        [self cursorToX:1 Y:1];
    }
}

- (void)setCursorVisible:(BOOL)visible {
    DLog(@"VT100ScreenMutableState.setCursorVisible(%@)", visible ? @"true" : @"false");
    if (visible != self.cursorVisible) {
        [super setCursorVisible:visible];
        if (visible) {
            [self.temporaryDoubleBuffer reset];
        } else if (self.temporaryDoubleBuffer) {
            [self.temporaryDoubleBuffer start];
        } else if ([self cursorHideBeginsPromptRepaint]) {
            DLog(@"Cursor hidden for a prompt repaint. Draw the saved grid until it's shown.");
            [self.unconditionalTemporaryDoubleBuffer startForPromptRepaint];
        }
    }
    if (visible) {
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenSetCursorVisible:YES];
        } name:@"set cursor visible 1"];
    } else {
        // Wait to hide the cursor because it's pretty likely it'll be shown right away, such as
        // when editing in emacs. Doing this prevents flicker. See issue 10206.
        [self addDeferredSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenSetCursorVisible:NO];
        } name:@"set cursor visible 2"];
    }
}

// Line editors like reedline erase and redraw the whole prompt line, command included, on every
// keystroke, hiding the cursor while they do. A sync partway through draws the line with the
// command missing. This is called when the cursor is hidden while Reduce Flicker is off. It allows
// the flicker fixer only while editing a command at a prompt, and only if the tokens already queued
// behind the hide redraw the prompt (OSC 133;A) and then show the cursor, which ends the saved grid.
- (BOOL)cursorHideBeginsPromptRepaint {
    if (![iTermAdvancedSettingsModel holdScreenDuringPromptRepaint]) {
        return NO;
    }
    if (!self.enteringCommand) {
        return NO;
    }
    return self.tokenExecutor.queuedTokensRepaintPromptAndShowCursor;
}

- (void)activateBell {
    const BOOL audibleBell = self.config.audibleBell;
    const BOOL flashBell = self.config.flashBell;
    const BOOL showBellIndicator = self.config.showBellIndicator;
    const BOOL shouldQuellBell = [self shouldQuellBell];
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenActivateBellAudibly:audibleBell
                                    visibly:flashBell
                              showIndicator:showBellIndicator
                                      quell:shouldQuellBell];
    } name:@"activate bell"];
}

- (BOOL)shouldQuellBell {
    const NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    const NSTimeInterval interval = now - self.lastBell;
    const BOOL result = interval < [iTermAdvancedSettingsModel bellRateLimit];
    if (!result) {
        self.lastBell = now;
    }
    return result;
}

#pragma mark - Alternate Screen

- (void)showAltBuffer {
    if (self.currentGrid == self.altGrid) {
        return;
    }
    [self tmuxAlternateScreenWillShow];
    const VT100TerminalKeyReportingFlags oldKeyReportingFlags = self.terminalKeyReportingFlags;
    if (!self.altGrid) {
        self.altGrid = [[VT100Grid alloc] initWithSize:self.primaryGrid.size delegate:self];
        self.altGrid.defaultChar = self.terminal.defaultChar;
    }

    [self.temporaryDoubleBuffer reset];
    self.primaryGrid.savedDefaultChar = [self.primaryGrid defaultChar];
    [self hideOnScreenNotesAndTruncateSpanners];
    [_primaryKittyImageController screenWasHiddenWithScreenTop:self.kittyScreenTopAbsLine];
    [_alternateKittyImageController screenWasShownWithScreenTop:self.kittyScreenTopAbsLine];
    self.currentGrid = self.altGrid;
    self.currentGrid.cursor = self.primaryGrid.cursor;

    [self swapOnscreenIntervalTreeObjects];
    // The swap moved on-screen folds between the primary and saved interval trees.
    _foldCacheDirty = YES;
    [self reloadMarkCache];

    [self.currentGrid markAllCharsDirty:YES updateTimestamps:NO];
    [self invalidateCommandStartCoordWithoutSideEffects];
    // currentGrid selects which key-reporting stack contributes the effective flags.
    if (oldKeyReportingFlags != self.terminalKeyReportingFlags) {
        [self terminalKeyReportingFlagsDidChange:NO];
    }
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenRemoveSelection];
        [delegate screenScheduleRedrawSoon];
        [unpauser unpause];
    } name:@"show alt buffer"];
}

- (void)showPrimaryBuffer {
    if (self.currentGrid != self.altGrid) {
        return;
    }
    const VT100TerminalKeyReportingFlags oldKeyReportingFlags = self.terminalKeyReportingFlags;
    [self.temporaryDoubleBuffer reset];
    [self hideOnScreenNotesAndTruncateSpanners];
    [_alternateKittyImageController screenWasHiddenWithScreenTop:self.kittyScreenTopAbsLine];
    [_primaryKittyImageController screenWasShownWithScreenTop:self.kittyScreenTopAbsLine];
    self.currentGrid = self.primaryGrid;
    [self tmuxPrimaryScreenDidShow];
    [self invalidateCommandStartCoordWithoutSideEffects];
    [self swapOnscreenIntervalTreeObjects];
    // The swap restored the primary buffer's on-screen folds into the live interval tree.
    _foldCacheDirty = YES;
    [self reloadMarkCache];

    [self.currentGrid markAllCharsDirty:YES updateTimestamps:NO];
    if (oldKeyReportingFlags != self.terminalKeyReportingFlags) {
        [self terminalKeyReportingFlagsDidChange:NO];
    }
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenRemoveSelection];
        [delegate screenScheduleRedrawSoon];
        [unpauser unpause];
    } name:@"show primary buffer"];
}

- (void)hideOnScreenNotesAndTruncateSpanners {
    [self hideOnScreenNotesAndTruncateSpannersWithScreenOrigin:self.numberOfScrollbackLines];
}

// screenOrigin is the row, in the coordinates where row 0 is the first line of scrollback, of the
// top of the screen whose annotations are hidden and whose spanners are truncated.
- (void)hideOnScreenNotesAndTruncateSpannersWithScreenOrigin:(int)screenOrigin {
    VT100GridCoordRange screenRange =
    VT100GridCoordRangeMake(0,
                            screenOrigin,
                            self.width,
                            screenOrigin + self.height);
    Interval *screenInterval = [self intervalForGridCoordRange:screenRange];

    NSArray<id<IntervalTreeObject>> *objects = [self.mutableIntervalTree mutableObjectsInInterval:screenInterval];
    NSArray<iTermTuple<Interval *, id<IntervalTreeObject>> *> *updates =
    [objects mapWithBlock:^id _Nullable(id<IntervalTreeObject> note) {
        if (note.entry.interval.location < screenInterval.location) {
            if (screenInterval.location < 1) {
                // The object starts at a negative location and the screen starts at 0, so
                // the truncated interval would end before 0, which Interval can't represent.
                DLog(@"Not truncating %@ because the screen starts at %@", note, @(screenInterval.location));
                return nil;
            }
            // Truncate note so that it ends just before screen.
            // Subtract 1 because end coord is inclusive of y even when x is 0.
            Interval *newInterval = [Interval intervalWithLocation:note.entry.interval.location
                                                          length:screenInterval.location - note.entry.interval.location - 1];
            return [iTermTuple tupleWithObject:newInterval andObject:note];
        }
        return nil;
    }];
    NSArray<id<IntervalTreeObject>> *objectsToRemove = [updates mapWithBlock:^id(iTermTuple *tuple) {
        return tuple.secondObject;
    }];
    [self.mutableIntervalTree bulkRemoveObjects:objectsToRemove];
    for (iTermTuple<Interval *, id<IntervalTreeObject>> *tuple in updates) {
        [self.mutableIntervalTree addObject:tuple.secondObject withInterval:tuple.firstObject];
    }

    [self.mutableIntervalTree bulkMutateObjects:[self.intervalTree objectsInInterval:screenInterval]
                                          block:^(id<IntervalTreeObject> note) {
        PTYAnnotation *annotation = [PTYAnnotation castFrom:note];
        [annotation hide];
    }];
    // Force annotations frames to be updated.
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [unpauser unpause];
    } name:@"hide on-screen notes and truncate spanners"];
    [self setNeedsRedraw];
}

- (void)insertColumns:(int)n {
    if (self.cursorOutsideLeftRightMargin || self.cursorOutsideTopBottomMargin) {
        return;
    }
    if (n <= 0) {
        return;
    }
    for (int y = self.currentGrid.topMargin; y <= self.currentGrid.bottomMargin; y++) {
        [self.currentGrid insertChar:self.currentGrid.defaultChar
                  externalAttributes:nil
                                  at:VT100GridCoordMake(self.currentGrid.cursor.x, y)
                               times:n];
    }
}

- (void)deleteColumns:(int)n {
    if (self.cursorOutsideLeftRightMargin || self.cursorOutsideTopBottomMargin) {
        return;
    }
    if (n <= 0) {
        return;
    }
    for (int y = self.currentGrid.topMargin; y <= self.currentGrid.bottomMargin; y++) {
        [self.currentGrid deleteChars:n
                           startingAt:VT100GridCoordMake(self.currentGrid.cursor.x, y)];
    }
}

// DEC STD 070 calls a cell that holds no character, because it was never written or was erased,
// unoccupied. In stream mode (DECSACE 0 or 1) DECCARA and DECRARA leave such cells alone; in
// rectangle mode they change every cell.
static BOOL VT100ScreenCellIsUnoccupied(const screen_char_t *sct) {
    return sct->code == 0 && !sct->complexChar && !sct->image;
}

- (void)setAttribute:(int)sgrAttribute inRect:(VT100GridRect)rect {
    void (^block)(VT100GridCoord, screen_char_t *, iTermExternalAttribute *, BOOL *) =
    ^(VT100GridCoord coord,
      screen_char_t *sct,
      iTermExternalAttribute *ea,
      BOOL *stop) {
        switch (sgrAttribute) {
            case 0:
                sct->bold = NO;
                sct->blink = NO;
                sct->underline = NO;
                if (sct->inverse) {
                    ScreenCharInvert(sct);
                }
                break;

            case 1:
                sct->bold = YES;
                break;
            case 4:
                sct->underline = YES;
                break;
            case 5:
                sct->blink = YES;
                break;
            case 7:
                if (!sct->inverse) {
                    ScreenCharInvert(sct);
                }
                break;

            case 22:
                sct->bold = NO;
                break;
            case 24:
                sct->underline = NO;
                break;
            case 25:
                sct->blink = NO;
                break;
            case 27:
                if (sct->inverse) {
                    ScreenCharInvert(sct);
                }
                break;
        }
    };
    if (self.terminal.decsaceRectangleMode) {
        [self.currentGrid mutateCellsInRect:rect
                                      block:^(VT100GridCoord coord,
                                              screen_char_t *sct,
                                              iTermExternalAttribute **eaOut,
                                              BOOL *stop) {
            block(coord, sct, *eaOut, stop);
        }];
    } else {
        [self.currentGrid mutateCharactersInRange:VT100GridCoordRangeMake(rect.origin.x,
                                                                          rect.origin.y,
                                                                          rect.origin.x + rect.size.width,
                                                                          rect.origin.y + rect.size.height - 1)
                                          dwcFree:YES
                                            block:^(screen_char_t *sct,
                                                    iTermExternalAttribute **eaOut,
                                                    VT100GridCoord coord,
                                                    BOOL *stop) {
            if (VT100ScreenCellIsUnoccupied(sct)) {
                return;
            }
            block(coord, sct, *eaOut, stop);
        }];
    }
}

- (void)toggleAttribute:(int)sgrAttribute inRect:(VT100GridRect)rect {
    void (^block)(VT100GridCoord, screen_char_t *, iTermExternalAttribute *, BOOL *) =
    ^(VT100GridCoord coord,
      screen_char_t *sct,
      iTermExternalAttribute *ea,
      BOOL *stop) {
        switch (sgrAttribute) {
            case 0:
                // As in the VT420 and xterm, 0 reverses all four attributes.
                sct->bold = !sct->bold;
                sct->underline = !sct->underline;
                sct->blink = !sct->blink;
                ScreenCharInvert(sct);
                break;
            case 1:
                sct->bold = !sct->bold;
                break;
            case 4:
                sct->underline = !sct->underline;
                break;
            case 5:
                sct->blink = !sct->blink;
                break;
            case 7:
                ScreenCharInvert(sct);
                break;
        }
    };
    if (self.terminal.decsaceRectangleMode) {
        [self.currentGrid mutateCellsInRect:rect
                                      block:^(VT100GridCoord coord,
                                              screen_char_t *sct,
                                              iTermExternalAttribute **eaOut,
                                              BOOL *stop) {
            block(coord, sct, *eaOut, stop);
        }];
    } else {
        [self.currentGrid mutateCharactersInRange:VT100GridCoordRangeMake(rect.origin.x,
                                                                          rect.origin.y,
                                                                          rect.origin.x + rect.size.width,
                                                                          rect.origin.y + rect.size.height - 1)
                                          dwcFree:YES
                                            block:^(screen_char_t *sct,
                                                    iTermExternalAttribute **eaOut,
                                                    VT100GridCoord coord,
                                                    BOOL *stop) {
            if (VT100ScreenCellIsUnoccupied(sct)) {
                return;
            }
            block(coord, sct, *eaOut, stop);
        }];
    }
}

- (void)copyFrom:(VT100GridRect)source to:(VT100GridCoord)dest {
    const VT100GridSize size = self.currentGrid.size;
    if (dest.x >= size.width || dest.y >= size.height) {
        // Every destination cell would be off the screen. Returning early also keeps the
        // destination arithmetic below from overflowing for a huge destination.
        return;
    }
    id<VT100GridReading> copy = [self.currentGrid copy];
    [copy enumerateCellsInRect:source
                         block:^(VT100GridCoord sourceCoord,
                                 screen_char_t sct,
                                 iTermExternalAttribute *ea,
                                 BOOL *stop) {
        const VT100GridCoord destCoord = VT100GridCoordMake(sourceCoord.x - source.origin.x + dest.x,
                                                            sourceCoord.y - source.origin.y + dest.y);
        if (destCoord.x < 0 || destCoord.x >= size.width || destCoord.y < 0 || destCoord.y >= size.height) {
            return;
        }
        [self.currentGrid setCharsFrom:destCoord
                                    to:destCoord
                                toChar:sct
                    externalAttributes:ea];
    }];
}

- (void)fillRectangle:(VT100GridRect)rect
                 with:(screen_char_t)c
   externalAttributes:(iTermExternalAttribute *)ea {
    [self.currentGrid setCharsFrom:rect.origin
                                to:VT100GridRectMax(rect)
                            toChar:c
                externalAttributes:ea];
}

// Note: this does not erase attributes! It just sets the character to space.
- (void)selectiveEraseRectangle:(VT100GridRect)rect {
    const screen_char_t dc = self.currentGrid.defaultChar;
    [self.currentGrid mutateCellsInRect:rect
                                  block:^(VT100GridCoord coord,
                                          screen_char_t *sct,
                                          iTermExternalAttribute **eaOut,
                                          BOOL *stop) {
        if (self.protectedMode == VT100TerminalProtectedModeDEC && sct->guarded) {
            return;
        }
        VT100ScreenEraseCell(sct, eaOut, NO, &dc, nil);
    }];
    [self clearTriggerLine];
}


#pragma mark - Character Sets

- (void)setCharacterSet:(int)charset usesLineDrawingMode:(BOOL)lineDrawingMode {
    if (lineDrawingMode) {
        [self.charsetUsesLineDrawingMode addObject:@(charset)];
    } else {
        [self.charsetUsesLineDrawingMode removeObject:@(charset)];
    }
}

#pragma mark - Tabs

- (void)setInitialTabStops {
    [self.tabStops removeAllObjects];
    const int kInitialTabWindow = 1000;
    const int width = MAX(1, [iTermAdvancedSettingsModel defaultTabStopWidth]);
    for (int i = 0; i < kInitialTabWindow; i += width) {
        [self.tabStops addObject:@(i)];
    }
    DLog(@"Initial tabstops set to %@", self.tabStops);
}

// See issue 6592 for why `setBackgroundColors` exists. tl;dr ncurses makes weird assumptions.
- (void)appendTabAtCursor:(BOOL)setBackgroundColors {
    int rightMargin;
    if (self.currentGrid.useScrollRegionCols) {
        rightMargin = self.currentGrid.rightMargin;
        // A cursor with a wrap pending at the right margin is on the margin, not right of it.
        if (self.currentGrid.pendingWrapAwareCursorX > rightMargin) {
            rightMargin = self.width - 1;
        }
    } else {
        rightMargin = self.width - 1;
    }

    if (self.terminal.moreFix && self.cursorX > self.width && self.terminal.wraparoundMode) {
        [self terminalLineFeed];
        [self carriageReturn];
    }

    int nextTabStop = MIN(rightMargin, [self tabStopAfterColumn:self.currentGrid.cursorX]);
    if (nextTabStop <= self.currentGrid.cursorX) {
        // This happens when the cursor can't advance any farther.
        if ([iTermAdvancedSettingsModel tabsWrapAround]) {
            nextTabStop = [self tabStopAfterColumn:self.currentGrid.leftMargin];
            [self softWrapCursorToNextLineScrollingIfNeeded];
        } else {
            return;
        }
    }
    const int y = self.currentGrid.cursorY;
    screen_char_t *aLine = [self.currentGrid dwcFreeScreenCharsAtLineNumber:y];
    BOOL allNulls = YES;
    for (int i = self.currentGrid.cursorX; i < nextTabStop; i++) {
        if (aLine[i].code) {
            allNulls = NO;
            break;
        }
    }
    if (allNulls) {
        screen_char_t filler;
        InitializeScreenChar(&filler, [self.terminal foregroundColorCode], [self.terminal backgroundColorCode]);
        ScreenCharSetTAB_FILLER(&filler);
        const int startX = self.currentGrid.cursorX;
        const int limit = nextTabStop - 1;
        iTermExternalAttribute *ea = [self.terminal externalAttributes];
        [self.currentGrid mutateCharactersInRange:VT100GridCoordRangeMake(startX, y, limit + 1, y)
                                          dwcFree:YES
                                            block:^(screen_char_t *c,
                                                    iTermExternalAttribute **eaOut,
                                                    VT100GridCoord coord,
                                                    BOOL *stop) {
            if (coord.x < limit) {
                if (setBackgroundColors) {
                    *c = filler;
                    *eaOut = ea;
                } else {
                    ScreenCharSetTAB_FILLER(c);
                }
            } else {
                if (setBackgroundColors) {
                    screen_char_t tab = filler;
                    tab.code = '\t';
                    *c = tab;
                    *eaOut = ea;
                } else {
                    c->image = NO;
                    c->virtualPlaceholder = NO;
                    c->complexChar = NO;
                    c->code = '\t';
                }
            }
        }];
        const int cursorX = self.currentGrid.cursorX;
        screen_char_t continuation = aLine[cursorX];
        continuation.code = EOL_SOFT;
        ScreenCharArray *sca = [[ScreenCharArray alloc] initWithCopyOfLine:aLine + cursorX
                                                                    length:nextTabStop - startX continuation:continuation];
        const long long lineBufferGeneration = self.linebuffer.generation;
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenAppendScreenCharArray:sca
                                         metadata:iTermImmutableMetadataDefault()
                             lineBufferGeneration:lineBufferGeneration];
        } name:@"append tab"];
    }
    self.currentGrid.cursorX = nextTabStop;
}

- (int)tabStopAfterColumn:(int)lowerBound {
    for (int i = lowerBound + 1; i < self.width - 1; i++) {
        if ([self.tabStops containsObject:@(i)]) {
            return i;
        }
    }
    return self.width - 1;
}

- (void)convertHardNewlineToSoftOnGridLine:(int)line {
    screen_char_t *aLine = [self.currentGrid screenCharsAtLineNumber:line];
    if (aLine[self.currentGrid.size.width].code == EOL_HARD) {
        // Go through setContinuationMarkOnLine:to: (rather than a raw write) so the
        // line is dirtied and the content generation bumped, keeping the EOL change
        // in saved state without relying on the caller to move the cursor.
        [self.currentGrid setContinuationMarkOnLine:line to:EOL_SOFT];
    }
}

- (void)softWrapCursorToNextLineScrollingIfNeeded {
    if (self.currentGrid.rightMargin + 1 == self.currentGrid.size.width) {
        [self convertHardNewlineToSoftOnGridLine:self.currentGrid.cursorY];
    }
    if (self.currentGrid.cursorY == self.currentGrid.bottomMargin) {
        // In the alternate screen with saving to the scrollback off, the line scrolled off the
        // top is discarded, as it is for a line feed.
        LineBuffer *lineBuffer = [self gridKeepsScrollback:self.currentGrid] ? self.linebuffer : nil;
        [self incrementOverflowBy:[self.currentGrid scrollUpIntoLineBuffer:lineBuffer
                                                       unlimitedScrollback:self.unlimitedScrollback
                                                   useScrollbackWithRegion:self.appendToScrollbackWithStatusBar
                                                                 softBreak:YES
                                                          sentToLineBuffer:nil]];
    }
    self.currentGrid.cursorX = self.currentGrid.leftMargin;
    self.currentGrid.cursorY++;
}

- (void)setTabStopAtCursor {
    if (self.currentGrid.cursorX < self.currentGrid.size.width) {
        [self.tabStops addObject:[NSNumber numberWithInt:self.currentGrid.cursorX]];
        DLog(@"Set tabstop at cursor. Is now %@", self.tabStops);
    }
}

- (void)removeTabStopAtCursor {
    if (self.currentGrid.cursorX < self.currentGrid.size.width) {
        [self.tabStops removeObject:@(self.currentGrid.cursorX)];
        DLog(@"Remove tabstop at %@", @(self.currentGrid.cursorX));
    }
}

- (BOOL)haveTabStopAt:(int)x {
    return [self.tabStops containsObject:@(x)];
}

- (void)backTab:(int)n {
    // Once the cursor reaches the left edge the remaining iterations do nothing, so stop there
    // rather than looping once per count.
    for (int i = 0; i < n && self.currentGrid.cursorX > 0; i++) {
        // TODO: respect left-right margins
        if (self.currentGrid.cursorX > 0) {
            self.currentGrid.cursorX = self.currentGrid.cursorX - 1;
            while (![self haveTabStopAt:self.currentGrid.cursorX] && self.currentGrid.cursorX > 0) {
                self.currentGrid.cursorX = self.currentGrid.cursorX - 1;
            }
            [self clearTriggerLine];
        }
    }
}

#pragma mark - Backspace

// Reverse wrap is allowed when the cursor is on the left margin or left edge, wraparoundMode is
// set, the cursor is not at the top margin/edge, and:
// 1. reverseWraparoundMode is set (xterm's rule), or
// 2. there's no left-right margin and the preceding line has EOL_SOFT (Terminal.app's rule)
- (BOOL)shouldReverseWrap {
    if (!self.terminal.wraparoundMode) {
        return NO;
    }

    // Cursor must be at left margin/edge.
    const int leftMargin = self.currentGrid.leftMargin;
    const int cursorX = self.currentGrid.cursorX;
    if (cursorX != leftMargin && cursorX != 0) {
        return NO;
    }

    // Cursor must not be at top margin/edge.
    const int topMargin = self.currentGrid.topMargin;
    const int cursorY = self.currentGrid.cursorY;
    if (cursorY == topMargin || cursorY == 0) {
        return NO;
    }

    // If reverseWraparoundMode is reset, then allow only if there's a soft newline on previous line
    if (!self.terminal.reverseWraparoundMode) {
        if (self.currentGrid.useScrollRegionCols) {
            return NO;
        }

        const screen_char_t *line = [self.currentGrid screenCharsAtLineNumber:cursorY - 1];
        const unichar c = line[self.width].code;
        return (c == EOL_SOFT || c == EOL_DWC);
    }

    return YES;
}

- (void)backspace {
    const int leftMargin = self.currentGrid.leftMargin;
    const int rightMargin = self.currentGrid.rightMargin;
    const int cursorX = self.currentGrid.cursorX;
    const int cursorY = self.currentGrid.cursorY;

    if (self.currentGrid.wrapPending) {
        // As in kitty, the cursor counts as one column past the last character printed, so one
        // step back cancels the wrap and stays on that character's column.
        [self.currentGrid cancelPendingWrap];
    } else if ([self shouldReverseWrap]) {
        self.currentGrid.cursor = VT100GridCoordMake(rightMargin, cursorY - 1);
    } else if (cursorX > leftMargin ||  // Cursor can move back without hitting the left margin: normal case
               (cursorX < leftMargin && cursorX > 0)) {  // Cursor left of left margin, right of left edge.
        self.currentGrid.cursorX = cursorX - 1;
    }
    // It is OK to land on the right half of a double-width character (issue 3475).
}

#pragma mark - Interval Tree

- (iTermEventuallyConsistentIntervalTree *)mutableIntervalTree {
    return [iTermEventuallyConsistentIntervalTree castFrom:self.intervalTree];
}

- (iTermEventuallyConsistentIntervalTree *)mutableSavedIntervalTree {
    return [iTermEventuallyConsistentIntervalTree castFrom:self.savedIntervalTree];
}

- (iTermColorMap *)mutableColorMap {
    return (iTermColorMap *)[super colorMap];
}

- (id<iTermColorMapReading>)colorMapForLogging {
    if (!self.config.loggingHTML) {
        return nil;
    }
    iTermColorMap *colorMap = self.mutableColorMap;
    if (!_colorMapForLogging || _colorMapForLoggingGeneration != colorMap.generation) {
        _colorMapForLogging = [colorMap copy];
        _colorMapForLogging.delegate = nil;
        _colorMapForLoggingGeneration = colorMap.generation;
    }
    return _colorMapForLogging;
}

- (void)setName:(NSString *)name forMark:(VT100ScreenMark *)mark {
    [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull mutableObj) {
        VT100ScreenMark *mutableMark = [VT100ScreenMark castFrom:mutableObj];
        mutableMark.name = name;
    }];
    [self.namedMarks removeObjectsPassingTest:^BOOL(id _Nullable obj) {
        id<VT100ScreenMarkReading> anObject = obj;
        return [anObject.guid isEqualToString:mark.guid];
    }];
    if (name) {
        [self.namedMarks addObject:mark];
    }
    self.namedMarksDirty = YES;
}

- (id<iTermMark>)addMarkStartingAtAbsoluteLine:(long long)line
                                       oneLine:(BOOL)oneLine
                                       ofClass:(Class)markClass {
    return [self addMarkStartingAtAbsoluteLine:line oneLine:oneLine ofClass:markClass modifier:nil];
}

- (id<iTermMark>)addMarkStartingAtAbsoluteLine:(long long)line
                                        column:(int)column
                                       oneLine:(BOOL)oneLine
                                       ofClass:(Class)markClass {
    return [self addMarkStartingAtAbsoluteLine:line column:column oneLine:oneLine ofClass:markClass modifier:nil];
}

- (id<iTermMark>)addMarkStartingAtAbsoluteLine:(long long)line
                                       oneLine:(BOOL)oneLine
                                       ofClass:(Class)markClass
                                      modifier:(void (^ NS_NOESCAPE)(id<iTermMark>))modifier {
    return [self addMarkStartingAtAbsoluteLine:line column:-1 oneLine:oneLine ofClass:markClass modifier:modifier];
}

- (id<iTermMark>)addMarkStartingAtAbsoluteLine:(long long)line
                                        column:(int)column
                                       oneLine:(BOOL)oneLine
                                       ofClass:(Class)markClass
                                      modifier:(void (^ NS_NOESCAPE)(id<iTermMark>))modifier {
    iTermMark *mark = [[markClass alloc] init];
    if (modifier) {
        modifier(mark);
    }
    return [self addMark:mark onLine:line column:column singleLine:oneLine];
}

- (id<iTermMark>)addMark:(iTermMark *)mark onLine:(long long)line singleLine:(BOOL)oneLine {
    return [self addMark:mark onLine:line column:-1 singleLine:oneLine];
}

- (id<iTermMark>)addMark:(iTermMark *)mark onLine:(long long)line column:(int)column singleLine:(BOOL)oneLine {
    if ([mark isKindOfClass:[VT100ScreenMark class]]) {
        VT100ScreenMark *screenMark = (VT100ScreenMark *)mark;
        screenMark.delegate = self;
        screenMark.sessionGuid = self.config.sessionGuid;
    }
    long long totalOverflow = self.cumulativeScrollbackOverflow;
    if (line < totalOverflow || line > totalOverflow + self.numberOfLines) {
        return nil;
    }
    VT100GridAbsCoordRange absRange;
    if (oneLine) {
        absRange = VT100GridAbsCoordRangeMake(0, line, self.width, line);
    } else {
        long long absLimit = line + self.height - 1;
        const long long maxAbsLimit = self.cumulativeScrollbackOverflow + self.numberOfScrollbackLines + [self.currentGrid numberOfLinesUsed];
        if (absLimit >= maxAbsLimit) {
            absLimit = maxAbsLimit - 1;
        }
        if (column < 0) {
            // Interval is whole screen
            absRange = VT100GridAbsCoordRangeMake(0, line, self.width, absLimit);
        } else {
            // Interval is one cell
            absRange = VT100GridAbsCoordRangeMake(column, line, column + 1, absLimit);
        }
    }
    DLog(@"addMarkStartingAtAbsoluteLine: %@", mark);
    [self.mutableIntervalTree addObject:mark withInterval:[self intervalForGridAbsCoordRange:absRange]];
    if ([mark isKindOfClass:[VT100ScreenMark class]]) {
        self.mutableMarkCache[absRange.end.y] = mark;
    }

    const iTermIntervalTreeObjectType objectType = iTermIntervalTreeObjectTypeForObject(mark);
    const long long absLine = absRange.start.y;
    DLog(@"Add mark %p with abs range %@", mark, VT100GridAbsCoordRangeDescription(absRange));
    [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver>  _Nonnull observer) {
        [observer intervalTreeDidAddObjectOfType:objectType
                                          onLine:absLine];
    } name:@"add mark on line"];
    [self setNeedsRedraw];
    VT100ScreenMark *screenMark = [VT100ScreenMark castFrom:mark];
    if (screenMark.name) {
        [self.namedMarks addObject:screenMark];
        self.namedMarksDirty = YES;
    }
    return mark;
}
// Remove screen mark from mark cache
// If there is a screen mark, reset lastCommandMark
// If mark is named, remove from namedMarks and set namedMarkDirty
// Call willRemove on annotations
// Remove from the interval tree
// For minimap marks, call observer methods

- (BOOL)removeObjectFromIntervalTree:(id<IntervalTreeObject>)obj {
    DLog(@"Remove %@", obj);
    Interval *interval = obj.entry.interval;
    [self willRemoveObjectsFromIntervalTree:@[ obj ]];
    DLog(@"removeObjectFromIntervalTree: %@", obj);
    const BOOL removed = [self.mutableIntervalTree removeObject:obj];
    [self didRemoveObjectFromIntervalTree:obj formerInterval:interval];
    return removed;
}

- (void)willRemoveObjectsFromIntervalTree:(NSArray<id<IntervalTreeObject>> *)objects {
    [self willRemoveScreenMarksFromIntervalTree:[objects mapWithBlock:^id _Nullable(id<IntervalTreeObject>  _Nonnull anObject) {
        return [VT100ScreenMark castFrom:anObject];
    }]];
    [self willRemoveAnnotationsFromIntervalTree:[objects mapWithBlock:^id _Nullable(id<IntervalTreeObject>  _Nonnull anObject) {
        return [PTYAnnotation castFrom:anObject];
    }]];
}

- (void)didRemoveObjectFromIntervalTree:(id<IntervalTreeObject>)obj formerInterval:(Interval *)interval {
    if ([obj isKindOfClass:[VT100ScreenMark class]]) {
        DLog(@"Removed %@ from:\n%@", obj, [NSThread callStackSymbols]);
    }
    if ([obj isKindOfClass:[iTermFoldMark class]]) {
        // Central chokepoint for fold-mark removal. Reached by removeObjectFromIntervalTree:,
        // removeObjectsFromIntervalTree:, and removeIntervalTreeObjectsInRange:/InAbsRange: (e.g.
        // reallyClearFromAbsoluteLineToEnd:, which deletes an in-grid fold in place without touching
        // scrollback). bulkRemoveObjects: (unfold) bypasses this but sets the flag itself. Harmless on
        // the temporary remove+re-add patterns: a redundant recompute, never a wrong value.
        _foldCacheDirty = YES;
    }
    // OSC 133 aid registry maintenance does NOT happen here. Several
    // operations (replaceMark:, changeHeightOfMark:, reallyReplaceRange:)
    // temporarily remove a mark and immediately re-add it; dropping the
    // aid entry on every removal would corrupt the registry for those
    // patterns. Cleanup happens explicitly at the bulk-clear paths
    // (clearScrollbackBuffer, clearBufferSavingPrompt:, finishResetting,
    // removePromptMarksBelowLine:) via -pruneAidRegistry, and at the
    // close-by-aid / abort-by-aid paths via direct registry mutation.
    const VT100GridAbsCoordRange range = [self absCoordRangeForInterval:interval];
    iTermIntervalTreeObjectType type = iTermIntervalTreeObjectTypeForObject(obj);
    if (type != iTermIntervalTreeObjectTypeUnknown) {
        const long long line = range.start.y;
        [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver>  _Nonnull observer) {
            [observer intervalTreeDidRemoveObjectOfType:type
                                                 onLine:line];
        } name:@"did remove object from interval tree"];
    }
}

// When a fold mark is removed FOR GOOD (Clear Buffer, scrollback overflow) -
// as opposed to unfolded - any portholes it stashed in its savedITOs will
// never be unhidden, so their hidden views and (leaked) marks must be
// reclaimed. Call this ONLY from genuinely-permanent removal sites. It must
// NOT be wired into -didRemoveObjectFromIntervalTree:, which is shared with
// temporary remove+re-add patterns (e.g. the marksToMove shift in
// -reallyClearFromAbsoluteLineToEnd:): reclaiming there would destroy the
// portholes of a fold that is about to be re-added, and the later unfold would
// find the registry entry gone and silently lose the content. (Unfold itself
// removes the fold mark via -[mutableIntervalTree bulkRemoveObjects:], which
// reaches neither this method nor -didRemoveObjectFromIntervalTree:.)
- (void)reclaimPortholesCarriedByPermanentlyRemovedFold:(id<IntervalTreeObject>)obj {
    iTermFoldMark *foldMark = [iTermFoldMark castFrom:obj];
    if (!foldMark) {
        return;
    }
    for (iTermSavedIntervalTreeObject *saved in foldMark.savedITOs) {
        id<IntervalTreeObject> carried = saved.object;
        // A fold that was folded into this one goes with it, and so do the
        // portholes it carries.
        [self reclaimPortholesCarriedByPermanentlyRemovedFold:carried];
        if (iTermIntervalTreeObjectTypeForObject(carried) != iTermIntervalTreeObjectTypePorthole) {
            continue;
        }
        id<IntervalTreeImmutableObject> doppelganger = carried.doppelganger;
        [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver> _Nonnull observer) {
            [observer intervalTreeDidPermanentlyRemoveHiddenObject:doppelganger
                                                            ofType:iTermIntervalTreeObjectTypePorthole];
        } name:@"fold destroyed: reclaim carried porthole"];
    }
}

// A fold or porthole mark removed for good will never restore its lines, so the kitty image
// placements it holds are let go, and their images are freed as images without placements are.
// A fold also holds the marks of the lines it replaced, among them other folds and portholes,
// which go with it, so their placements are let go too. Call this only from the same permanent
// removal sites as -reclaimPortholesCarriedByPermanentlyRemovedFold:.
- (void)releaseKittyPlacementsOfPermanentlyRemovedMark:(id<IntervalTreeObject>)obj {
    iTermFoldMark *foldMark = [iTermFoldMark castFrom:obj];
    for (iTermSavedIntervalTreeObject *saved in foldMark.savedITOs) {
        [self releaseKittyPlacementsOfPermanentlyRemovedMark:saved.object];
    }
    if (![obj conformsToProtocol:@protocol(iTermWidthSavingMark)]) {
        return;
    }
    id<iTermWidthSavingMark> mark = (id<iTermWidthSavingMark>)obj;
    for (NSObject *saved in mark.kittySavedPlacements) {
        for (iTermKittyImageController *store in @[ _primaryKittyImageController, _alternateKittyImageController ]) {
            [store releaseSavedPlacements:saved];
        }
    }
    mark.kittySavedPlacements = nil;
}

- (void)willRemoveScreenMarksFromIntervalTree:(NSArray<VT100ScreenMark *> *)objects {
    const long long totalScrollbackOverflow = self.cumulativeScrollbackOverflow;
    NSArray<NSNumber *> *keys = [objects mapWithBlock:^id _Nullable(VT100ScreenMark * _Nonnull obj) {
        long long theKey = (totalScrollbackOverflow +
                            [self coordRangeForInterval:obj.entry.interval].end.y);
        return @(theKey);
    }];
    [self.mutableMarkCache removeMarks:objects onLines:keys];
    [self lastCommandMarkCacheWillRemoveMarks:objects];
    [objects enumerateObjectsUsingBlock:^(VT100ScreenMark * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        VT100ScreenMark *screenMark = [VT100ScreenMark castFrom:obj];
        if (screenMark.name) {
            [self.namedMarks removeObjectsPassingTest:^BOOL(id  _Nullable obj) {
                id<VT100ScreenMarkReading> anObject = obj;
                return anObject == screenMark;
            }];
            self.namedMarksDirty = YES;
        }
        // OSC 133 aid: drop registry entries for any aid'd mark leaving
        // the tree. Centralised here because every PERMANENT removal goes
        // through -removeObjectFromIntervalTree: / -removeObjectsFromIntervalTree:,
        // which fire this hook before calling -[mutableIntervalTree removeObject:].
        // Temporary remove+add patterns (replaceMark:, changeHeightOfMark:,
        // reallyReplaceRange:, intervalTree's internal bulk-move) call
        // -[mutableIntervalTree removeObject:] / bulkRemoveObjects: directly
        // and BYPASS this hook, so the registry stays correct for those
        // (mark survives the operation, entry is re-set by the matching
        // addObject:). commandWasAborted / abortSpecificAidMark: call this hook
        // themselves before their direct removal, and also prune the registry.
        if (screenMark.aid != nil &&
            self.marksByAid[screenMark.aid] == screenMark) {
            DLog(@"willRemoveScreenMarks: dropping aid=%@ for removed mark %@",
                 screenMark.aid, screenMark);
            [self.marksByAid removeObjectForKey:screenMark.aid];
            [self.openAidStack removeObject:screenMark.aid];
        }
    }];
}

- (void)willRemoveAnnotationsFromIntervalTree:(NSArray<PTYAnnotation *> *)objects {
    [objects enumerateObjectsUsingBlock:^(PTYAnnotation * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        [self.mutableIntervalTree mutateObject:obj block:^(id<IntervalTreeObject> _Nonnull mutableObj) {
            PTYAnnotation *mutableAnnotation = (PTYAnnotation *)mutableObj;
            [mutableAnnotation willRemove];
        }];
    }];
}

- (void)removeObjectsFromIntervalTree:(NSArray<id<IntervalTreeObject>> *)objects {
    [self willRemoveObjectsFromIntervalTree:objects];
    [objects enumerateObjectsUsingBlock:^(id<IntervalTreeObject>  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        Interval *interval = obj.entry.interval;
        const BOOL removed = [self.mutableIntervalTree removeObject:obj];
        assert(removed);
        [self didRemoveObjectFromIntervalTree:obj formerInterval:interval];
        // This is a permanent removal (its sole caller drops marksToRemove for
        // good while returning marksToMove to be re-added elsewhere), so a fold
        // removed here is gone: reclaim any portholes it carried.
        [self reclaimPortholesCarriedByPermanentlyRemovedFold:obj];
        [self releaseKittyPlacementsOfPermanentlyRemovedMark:obj];
    }];
}

- (void)removeIntervalTreeObjectsInRange:(VT100GridCoordRange)coordRange {
    [self removeIntervalTreeObjectsInRange:coordRange
                          exceptCoordRange:VT100GridCoordRangeMake(-1, -1, -1, -1)];
}

- (NSMutableArray<id<IntervalTreeObject>> *)removeIntervalTreeObjectsInRange:(VT100GridCoordRange)coordRange
                                                            exceptCoordRange:(VT100GridCoordRange)coordRangeToSave {
    const VT100GridAbsCoordRange absCoordRangeToClear =
    VT100GridAbsCoordRangeFromCoordRange(coordRange,
                                         self.cumulativeScrollbackOverflow);

    VT100GridAbsCoordRange absCoordRangeToSave;
    if (coordRangeToSave.start.x < 0) {
        absCoordRangeToSave = VT100GridAbsCoordRangeMake(-1, -1, -1, -1);
        if (absCoordRangeToClear.start.y == 0 &&
            absCoordRangeToClear.start.x == 0) {
            Interval *interval = [self intervalForGridAbsCoordRange:absCoordRangeToClear];
            [self.mutableMarkCache eraseUpToLocation:interval.location];
        }
    } else {
        absCoordRangeToSave = VT100GridAbsCoordRangeFromCoordRange(coordRangeToSave, self.cumulativeScrollbackOverflow);
    }
    return [self removeIntervalTreeObjectsInAbsRange:absCoordRangeToClear
                                 exceptAbsCoordRange:absCoordRangeToSave];
}

- (NSMutableArray<id<IntervalTreeObject>> *)removeIntervalTreeObjectsInAbsRange:(VT100GridAbsCoordRange)absCoordRange
                                                            exceptAbsCoordRange:(VT100GridAbsCoordRange)absCoordRangeToSave {
    DLog(@"Remove interval tree objects in range %@", VT100GridAbsCoordRangeDescription(absCoordRange));
    Interval *intervalToClear = [self intervalForGridAbsCoordRange:absCoordRange];
    NSMutableArray<id<IntervalTreeObject>> *marksToMove = [NSMutableArray array];
    NSMutableArray<id<IntervalTreeObject>> *marksToRemove = [NSMutableArray array];

    for (id<IntervalTreeObject> obj in [self.intervalTree objectsInInterval:intervalToClear]) {
        const VT100GridAbsCoordRange absMarkRange = [self absCoordRangeForInterval:obj.entry.interval];
        if (VT100GridAbsCoordRangeContainsAbsCoord(absCoordRangeToSave, absMarkRange.start)) {
            [marksToMove addObject:obj];
        } else {
            DLog(@"Remove %p with range %@", obj, VT100GridAbsCoordRangeDescription([self absCoordRangeForInterval:obj.entry.interval]));
            DLog(@"Remove in range: %@", obj);
            [marksToRemove addObject:obj];
        }
    }
    [self removeObjectsFromIntervalTree:marksToRemove];
    return marksToMove;
}

- (NSArray<id<IntervalTreeObject>> *)intervalTreeObjectsContainedEntirelyInAbsRange:(VT100GridAbsCoordRange)absCoordRange {
    NSMutableArray<id<IntervalTreeObject>> *result = [NSMutableArray array];
    Interval *interval = [self intervalForGridAbsCoordRange:absCoordRange];
    for (NSArray<id<IntervalTreeObject>> *objects in [self.intervalTree forwardLocationEnumeratorAt:interval.location]) {
        for (id<IntervalTreeObject> obj in objects) {
            if (obj.entry.interval.limit <= interval.limit) {
                [result addObject:obj];
            }
        }
    }
    return result;
}

// FTCS C
- (void)commandDidEndWithRange:(VT100GridCoordRange)range {
    id<VT100ScreenMarkReading> mark = nil;
    if (range.start.x != -1) {
        mark = [self screenMarkOnLine:self.lastPromptLine - self.cumulativeScrollbackOverflow];
    }
    // A right prompt hidden by a long command or erased by a transient prompt leaves an exclusion
    // over cells that now hold command text or nothing.
    [self dropStaleExcludedSubrangesOfMark:mark];

    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:self];
    NSString *command = [extractor contentInRange:VT100GridWindowedRangeMake(range, 0, 0)
                               excludingSubranges:mark.excludedSubranges];
    if (!command && range.start.x != -1) {
        command = @"";
    }
    RLog(@"FinalTerm: Command <<%@>> ended with range %@",
         RLogRedact(command, @(command.length)), VT100GridCoordRangeDescription(range));

    if (command) {
        NSString *trimmedCommand =
            [command stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (trimmedCommand.length) {
            const VT100GridAbsCoordRange commandRange = VT100GridAbsCoordRangeFromCoordRange(range, self.cumulativeScrollbackOverflow);
            VT100GridAbsCoord outputStart = VT100GridAbsCoordMake(self.currentGrid.cursor.x,
                                                                  self.currentGrid.cursor.y + [self.linebuffer numLinesWithWidth:self.currentGrid.size.width] + self.cumulativeScrollbackOverflow);
            if (outputStart.x > 0) {
                outputStart.x = 0;
                outputStart.y += 1;
            }
            if (mark && !mark.firstLineOfCommand) {
                // This code path should not be taken with auto-composer because mark.firstLineOfCommand
                // gets set prior to sending the command.
                // Single-line preview is the first \n-delimited segment of
                // the already-cleaned command. Deriving from command (rather
                // than a separate -commandInRange: extraction) keeps the two
                // consistent and honors excludedSubranges on the preview too
                // — a right-prompt on the primary row no longer leaks in.
                NSRange firstNewline = [command rangeOfString:@"\n"];
                NSString *firstLine = (firstNewline.location != NSNotFound)
                    ? [command substringToIndex:firstNewline.location]
                    : command;
                RLog(@"FinalTerm:  Make the mark on lastPromptLine %lld (%@) a command mark for command %@",
                     self.lastPromptLine - self.cumulativeScrollbackOverflow,
                     RLogRedact(mark, mark.redactedDescription),
                     RLogRedact(command, @(command.length)));
                // Capture the date outside the block: the block is replayed on the
                // main-thread doppelganger later, and both must agree.
                NSDate *startDate = [NSDate date];
                [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull obj) {
                    VT100ScreenMark *mark = (VT100ScreenMark *)obj;
                    mark.firstLineOfCommand = firstLine;
                    mark.startDate = startDate;
                    mark.fullCommand = command;
                    mark.commandRange = commandRange;
                    mark.outputStart = outputStart;
                    // If you change this also update -setCommand:startingAt:inMark:
                }];
            } else if (mark && [self markIsAwaitingCommandEnd:mark]) {
                // The auto-composer set the command before sending it and guessed where the shell
                // would draw it, assuming one line. Record where it really is. Keep the command
                // text the composer sent.
                DLog(@"Correct composer command range of %@ to %@",
                     mark, VT100GridAbsCoordRangeDescription(commandRange));
                [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull obj) {
                    VT100ScreenMark *mark = (VT100ScreenMark *)obj;
                    mark.commandRange = commandRange;
                    mark.outputStart = outputStart;
                }];
            } else {
                DLog(@"No mark");
            }
        }
    }
    self.composerMarkAwaitingCommandEnd = nil;
    id<VT100RemoteHostReading> remoteHost = command ? [[self remoteHostOnLine:range.end.y] doppelganger] : nil;
    NSString *workingDirectory = command ? [self workingDirectoryOnLine:range.end.y] : nil;
    if (!command) {
        mark = nil;
    }
    mark = [mark doppelganger];
    // Pause because delegate will change variables.
    __weak __typeof(self) weakSelf = self;
    DLog(@"commandDidEndWithRange: add paused side effect");
    // TODO: Per issue 12581 I should consider finding a way to do this unpaused. Perhaps it could be
    // unmanaged, or part of it could be unmanaged.
    const VT100GridAbsCoordRange absRange = VT100GridAbsCoordRangeFromCoordRange(range, self.cumulativeScrollbackOverflow);
    // Snapshot the key reporting flags now, on the mutation thread, as of the FTCS C token.
    // The side effect below may run after later tokens have changed the flags, so reading the
    // live value there would be inconsistent with the snapshot taken at FTCS D. See 13015.
    const VT100TerminalKeyReportingFlags keyReportingFlags = self.terminalKeyReportingFlags;

    if (IsSecureEventInputEnabled() || self.config.autoComposerEnabled) {
        [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
            __strong __typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            DLog(@"commandDidEndWithRange: paused side effect calling screenDidExecuteCommand");
            [delegate screenDidExecuteCommand:command
                                     absRange:absRange
                                       onHost:remoteHost
                                  inDirectory:workingDirectory
                                         mark:mark
                            keyReportingFlags:keyReportingFlags
                                       paused:YES];
            DLog(@"commandDidEndWithRange: unpause");
            [unpauser unpause];
        } name:@"command did end with range"];
    } else {
        [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
            __strong __typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            DLog(@"commandDidEndWithRange: side effect calling screenDidExecuteCommand");
            [delegate screenDidExecuteCommand:command
                                     absRange:absRange
                                       onHost:remoteHost
                                  inDirectory:workingDirectory
                                         mark:mark
                            keyReportingFlags:keyReportingFlags
                                       paused:NO];
        } name:@"command did end with range"];
    }
}

- (void)removeInaccessibleIntervalTreeObjects {
    long long lastDeadLocation = self.cumulativeScrollbackOverflow * (self.width + 1);
    if (lastDeadLocation <= 0) {
        return;
    }
    DLog(@"Begin");
    DLog(@"BEFORE: %@", self.mutableMarkCache);
    [self.mutableMarkCache eraseUpToLocation:lastDeadLocation - 1];
    DLog(@"AFTER: %@", self.mutableMarkCache);
    Interval *deadInterval = [Interval intervalWithLocation:0 length:lastDeadLocation + 1];
    for (id<IntervalTreeObject> obj in [self.intervalTree objectsInInterval:deadInterval]) {
        if ([obj.entry.interval limit] <= lastDeadLocation) {
            DLog(@"remove innaccessible objects: %@", obj);
            const BOOL removed = [self removeObjectFromIntervalTree:obj];
            assert(removed);
            // Scrolled into the dustbin: a fold removed here is gone for good,
            // so reclaim any portholes it carried.
            [self reclaimPortholesCarriedByPermanentlyRemovedFold:obj];
            [self releaseKittyPlacementsOfPermanentlyRemovedMark:obj];
        }
    }
    DLog(@"End");
}

- (iTermBlockMark *)mutableBlockMarkWithID:(NSString *)blockID {
    return (iTermBlockMark *)[super blockMarkWithID:blockID];
}

#pragma mark - Shell Integration

- (NSDictionary *)promptStateDictionary {
    return _promptStateMachine.dictionaryValue;
}

- (void)assignCurrentCommandEndDate {
    id<VT100ScreenMarkReading> screenMark = self.lastCommandMark;
    NSDate *now = [NSDate date];
    if (screenMark.firstLineOfCommand != nil && !screenMark.endDate) {
        [self.mutableIntervalTree mutateObject:screenMark block:^(id<IntervalTreeObject> _Nonnull obj) {
            ((VT100ScreenMark *)obj).endDate = now;
        }];
    }
}

- (__kindof id<iTermMark>)addMarkOnLine:(int)line ofClass:(Class)markClass {
    return [self addMarkOnLine:line column:-1 ofClass:markClass];
}

- (id<iTermMark>)addMarkOnLine:(int)line column:(int)column ofClass:(Class)markClass {
    DLog(@"addMarkOnLine:%@ ofClass:%@", @(line), markClass);
    id<iTermMark> newMark = [self addMarkStartingAtAbsoluteLine:self.cumulativeScrollbackOverflow + line
                                                         column:column
                                                        oneLine:column < 0
                                                        ofClass:markClass];
    if (_alertOnNextMark) {
        _alertOnNextMark = NO;
        [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
            [delegate screenDidAddMark:newMark
                                 alert:YES
                            completion:^{ [unpauser unpause]; }];
        } name:@"add mark on line/column of class 1"];
    } else {
        [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenDidAddMark:newMark alert:NO completion:^{}];
        } name:@"add mark on line/column of class 2"];
    }
    return newMark;
}

- (void)removeNamedMark:(VT100ScreenMark *)mark {
    VT100GridAbsCoordRange range = [self absCoordRangeForInterval:mark.entry.interval];
    [self.mutableIntervalTree removeObject:mark];
    [self.namedMarks removeObjectsPassingTest:^BOOL(id  _Nullable obj) {
        id<VT100ScreenMarkReading> anObject = obj;
        return anObject == mark;
    }];
    self.namedMarksDirty = YES;
    if (self.mutableMarkCache[range.end.y] == mark) {
        [self.mutableMarkCache removeMark:mark onLine:range.end.y];
    }
    [self removeAnnotationsOnLine:range.end.y];
}

- (void)removeAnnotationsOnLine:(long long)line {
    NSArray<id<PTYAnnotationReading>> *annotations = [self annotationsOnAbsLine:line];
    for (id<PTYAnnotationReading> annotation in annotations) {
        [self removeAnnotation:(PTYAnnotation *)annotation];
    }
}

- (void)didUpdatePromptLocation {
    DLog(@"didUpdatePromptLocation %@", self);
    self.shouldExpectPromptMarks = YES;
}

- (void)removeUnusedPromptMarkOnLine:(int)line {
    VT100ScreenMark *mark = [self promptMarkOnLine:line];
    if (!mark || mark.hasCode || mark.firstLineOfCommand != nil || mark.lineStyle != self.config.useLineStyleMarks) {
        return;
    }
    [self removeObjectFromIntervalTree:mark];
    self.mutableMarkCache[line] = nil;
}

- (NSString *)intervalTreeDump {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSArray *objects in [self.intervalTree forwardLocationEnumeratorAt:0]) {
        for (id<IntervalTreeImmutableObject> object in objects) {
            Interval *interval = object.entry.interval;
            if (!interval) {
                continue;
            }
            [lines addObject:[NSString stringWithFormat:@"In range %@: %@",
                              VT100GridAbsCoordRangeDescription([self absCoordRangeForInterval:interval]),
                             object]];
        }
    }
    return [lines componentsJoinedByString:@"\n"];
}

- (VT100ScreenMark *)setPromptStartLine:(int)line
                      detectedByTrigger:(BOOL)detectedByTrigger
                                    aid:(NSString * _Nullable)aid {
    RLog(@"FinalTerm: prompt started on line %d. Add a mark there. Save it as lastPromptLine. aid=%@", line, aid);
    // Reset this in case it's taking the "real" shell integration path.
    self.fakePromptDetectedAbsLine = -1;
    const long long lastPromptLine = (long long)line + self.cumulativeScrollbackOverflow;
    self.lastPromptLine = lastPromptLine;
    [self assignCurrentCommandEndDate];

    const BOOL lineStyle = self.config.useLineStyleMarks;
    if (self.config.useLineStyleMarks) {
        // You can't ordinarily have two adjacent prompt marks in auto composer mode. This can
        // happen if the shell sends OSC 7 and also has shell integration installed.
        [self removeUnusedPromptMarkOnLine:line - 1];
    }
    VT100ScreenMark *mark = nil;
    VT100ScreenMark *existing = [VT100ScreenMark castFrom:[self screenMarkOnLine:line]];
    DLog(@"Set prompt at line %d\n%@", line, [NSThread callStackSymbols]);
    if (existing && existing.firstLineOfCommand == nil) {
        mark = existing;
        DLog(@"Reuse existing %@", existing);
    } else {
        mark = (VT100ScreenMark *)[self addMarkOnLine:line ofClass:[VT100ScreenMark class]];
        DLog(@"Create new %@", mark);
    }
    // Compute aid bookkeeping outside the mutate block so the openAidStack
    // / marksByAid updates happen alongside, in one pass. parentAid is the
    // current deepest-open aid (the topmost stack entry that isn't this
    // mark itself). On collision (same aid already in registry — bad shell
    // hygiene, two unrelated sessions colliding), last-write-wins and the
    // previous owner loses its tracking.
    //
    // Mark reuse: when a prompt redraws (firstLineOfCommand == nil),
    // setPromptStartLine: reuses the existing mark. If that mark already
    // had aid=Y, we'd leak marksByAid[Y] -> markL forever. Drop the OLD
    // aid first so the registry doesn't keep a phantom pointing at a
    // mark whose aid changed under it (to a new value, or to nil).
    NSString *previousAid = mark.aid;
    // aid may be nil. -isEqualToString: is declared nonnull and returns NO for nil.
    if (previousAid != nil && (!aid || ![previousAid isEqualToString:aid])) {
        DLog(@"setPromptStartLine: mark reuse; dropping previous aid=%@ "
             @"(replaced by aid=%@)", previousAid, aid);
        [self.marksByAid removeObjectForKey:previousAid];
        [self.openAidStack removeObject:previousAid];
    }
    NSString *parentAid = nil;
    NSArray<NSString *> *ancestorAids = nil;
    if (aid != nil) {
        if (self.marksByAid[aid] != nil) {
            DLog(@"setPromptStartLine: aid=%@ already in registry; overwriting "
                 @"(collision — shell script bug)", aid);
            [self.openAidStack removeObject:aid];
        }
        parentAid = self.openAidStack.lastObject;
        // Snapshot the open-aid stack before pushing this mark's own aid:
        // that's exactly the ancestor chain. Outermost at index 0; deepest
        // (== parentAid) at .lastObject. Captured here so it survives folds
        // and ancestor pruning without depending on re-walking the tree.
        ancestorAids = self.openAidStack.count > 0 ? [self.openAidStack copy] : nil;
        DLog(@"setPromptStartLine: aid=%@ parentAid=%@ ancestorAids=%@ "
             @"openAidStack(before push)=%@",
             aid, parentAid, ancestorAids, self.openAidStack);
    }
    if (mark) {
        self.hasSeenPromptMark = YES;
        const VT100GridAbsCoordRange promptRange = VT100GridAbsCoordRangeMake(0, lastPromptLine, 0, lastPromptLine);
        NSString *aidForMutate = aid;
        NSString *parentAidForMutate = parentAid;
        NSArray<NSString *> *ancestorAidsForMutate = ancestorAids;
        [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull obj) {
            VT100ScreenMark *mark = (VT100ScreenMark *)obj;
            [mark setIsPrompt:YES];
            mark.promptRange = promptRange;
            mark.promptDetectedByTrigger = detectedByTrigger;
            mark.lineStyle = lineStyle;
            // Primary prompt — kind=.initial on the mark itself. .unknown is
            // the "this field doesn't apply" default for VT100ScreenMarks
            // created for non-prompt user bookmarks.
            mark.kind = VT100PromptKindInitial;
            // OSC 133 aid plumbing for nested shell-integration sessions.
            // nil values reset the field on a reused mark so a previous
            // cycle's aid doesn't leak into a fresh one.
            mark.aid = aidForMutate;
            mark.parentAid = parentAidForMutate;
            mark.ancestorAids = ancestorAidsForMutate;

            // Treat this as a fresh prompt: if we're reusing an existing
            // mark (some shells redraw their prompt on every keystroke),
            // any excluded subranges from the previous logical cycle must
            // not leak into the new one. Reuse already resets kind, promptRange,
            // promptDetectedByTrigger, and lineStyle above; this field joins them.
            mark.excludedSubranges = nil;
        }];
        if (aid != nil) {
            self.marksByAid[aid] = mark;
            [self.openAidStack addObject:aid];
            DLog(@"setPromptStartLine: pushed aid=%@; openAidStack(after)=%@",
                 aid, self.openAidStack);
        }
    }
    [self didUpdatePromptLocation];
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenPromptDidStartAtLine:line];
    } name:@"set prompt start line detected by trigger"];
    DLog(@"After setPromptStartLine:\n%@", [self intervalTreeDump]);
    return mark;
}

// Line-style marks need an extra newline injected.
- (int)insertNewlinesBeforeAddingPromptMarkAfterPrompt:(BOOL)afterPrompt {
    if (!self.config.useLineStyleMarks) {
        return 0;
    }
    int count = 0;
    if (!afterPrompt) {
        // The shell may opt to redraw the prompt & command before running it, meaning you
        // get final term codes: ABABCD. Don't want to add a new linefeed if we don't need
        // to.
        if (![self.currentGrid lineIsEmpty:self.currentGrid.cursor.y]) {
            [self appendCarriageReturnLineFeed];
            count += 1;
        }
    }

    // Make room for the horizontal line above the line with the mark.
    [self appendCarriageReturnLineFeed];
    count += 1;
    return count;
}
- (NSString *)textInExcludedAbsRange:(VT100GridAbsCoordRange)absRange {
    const long long overflow = self.cumulativeScrollbackOverflow;
    const VT100GridCoordRange range = VT100GridCoordRangeMake(absRange.start.x,
                                                              (int)(absRange.start.y - overflow),
                                                              absRange.end.x,
                                                              (int)(absRange.end.y - overflow));
    if (range.start.y < 0 || range.end.y < 0) {
        return @"";
    }
    iTermTextExtractor *extractor = [iTermTextExtractor textExtractorWithDataSource:self];
    return [extractor contentInRange:VT100GridWindowedRangeMake(range, 0, 0)
                  excludingSubranges:nil] ?: @"";
}

- (void)replaceExcludedSubrangesOfMark:(id<VT100ScreenMarkReading>)mark
                             atIndexes:(NSIndexSet *)indexes
                     withMutationRange:(iTermResilientCoordinateRange *)mutationRange
                          unboundRange:(iTermResilientCoordinateRange *)unboundRange {
    [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull obj) {
        VT100ScreenMark *m = (VT100ScreenMark *)obj;
        if (indexes.count > 0) {
            NSMutableArray<iTermResilientCoordinateRange *> *ranges = [m.excludedSubranges mutableCopy];
            NSMutableIndexSet *valid = [indexes mutableCopy];
            [valid removeIndexesInRange:NSMakeRange(ranges.count, NSNotFound - ranges.count)];
            [ranges removeObjectsAtIndexes:valid];
            m.excludedSubranges = ranges.count > 0 ? ranges : nil;
        }
        // Discriminate by the authoritative iTermMark.isDoppelganger property rather than by
        // identity with `mark`, in case mutateObject: ever hands the closure only the
        // doppelganger. The tree's mutate side effect binds the doppelganger's unbound range to
        // the main-thread pool after this closure returns.
        iTermResilientCoordinateRange *range = m.isDoppelganger ? unboundRange : mutationRange;
        if (range) {
            [m appendExcludedSubrange:range];
        }
    }];
}

- (void)dropStaleExcludedSubrangesOfMark:(id<VT100ScreenMarkReading>)mark {
    NSArray<iTermResilientCoordinateRange *> *ranges = mark.excludedSubranges;
    if (ranges.count == 0) {
        return;
    }
    NSMutableIndexSet *stale = [NSMutableIndexSet indexSet];
    [ranges enumerateObjectsUsingBlock:^(iTermResilientCoordinateRange *range, NSUInteger i, BOOL *stop) {
        // A range with no recorded text (e.g., restored from an arrangement) can't be checked, so
        // it's kept. Unresolvable ranges are ignored by every consumer anyway.
        NSString *expected = [self.excludedSubrangeTexts objectForKey:range];
        if (!expected || range.start.status != StatusValid || range.end.status != StatusValid) {
            return;
        }
        NSString *actual = [self textInExcludedAbsRange:range.absRange];
        if (![actual isEqualToString:expected]) {
            DLog(@"Excluded subrange %@ is stale", VT100GridAbsCoordRangeDescription(range.absRange));
            [stale addIndex:i];
        }
    }];
    if (stale.count == 0) {
        return;
    }
    [self replaceExcludedSubrangesOfMark:mark atIndexes:stale withMutationRange:nil unboundRange:nil];
}

- (void)dropStaleExcludedSubrangesOfLastPromptMark {
    [self dropStaleExcludedSubrangesOfMark:self.lastPromptMark];
}

// Removes the excluded subranges of the prompt mark on lastPromptLine if its command hasn't been
// recorded yet. Mutates only when there is something to clear so shells that redraw their prompt
// on every keystroke without non-initial prompts pay nothing.
- (void)clearExcludedSubrangesOfPromptMarkBeingBuilt {
    const long long relativeLine = self.lastPromptLine - self.cumulativeScrollbackOverflow;
    if (self.lastPromptLine < 0 || relativeLine < 0 || relativeLine > INT_MAX) {
        return;
    }
    id<VT100ScreenMarkReading> mark = [self screenMarkOnLine:(int)relativeLine];
    if (!mark || ![self markIsAwaitingCommandEnd:mark] || mark.excludedSubranges.count == 0) {
        return;
    }
    DLog(@"Clearing %@ excluded subranges on redrawn prompt", @(mark.excludedSubranges.count));
    [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull obj) {
        VT100ScreenMark *screenMark = (VT100ScreenMark *)obj;
        screenMark.excludedSubranges = nil;
    }];
}

// FTCS A
- (VT100ScreenMark *)promptDidStartAt:(VT100GridAbsCoord)initialCoord
                         wasInCommand:(BOOL)wasInCommand
                    detectedByTrigger:(BOOL)detectedByTrigger
                            freshLine:(BOOL)freshLine
                                  aid:(NSString * _Nullable)aid {
    DLog(@"FinalTerm: promptDidStartAt freshLine=%@", @(freshLine));
    VT100GridAbsCoord coord = initialCoord;
    BOOL didAnything = NO;
    if (freshLine && initialCoord.x > 0 && self.config.shouldPlacePromptAtFirstColumn) {
        [self appendCarriageReturnLineFeed];
        coord.x = 0;
        coord.y += 1;
        didAnything = YES;
    }
    if (!wasInCommand) {
        didAnything = YES;
        const int newlines = [self insertNewlinesBeforeAddingPromptMarkAfterPrompt:NO];
        if (newlines) {
            coord.x = 0;
            coord.y += newlines;
        }
    }
    if (!didAnything &&
        !detectedByTrigger &&
        VT100GridAbsCoordEquals(self.currentPromptRange.start, coord)) {
        // Some shells will redraw the prompt including shell integration marks on every keystroke.
        // We want to avoid running a side effect in that case because it is very slow.
        // Issue 10963.
        DLog(@"Re-setting prompt mark. Short circuit.");
        // The redraw replaces any right or continuation prompts drawn before, so their
        // excluded subranges no longer describe what's on screen. nushell, for example,
        // draws a "::: " continuation indicator while typing and drops it on submit.
        [self clearExcludedSubrangesOfPromptMarkBeingBuilt];
        return nil;
    }
    self.shellIntegrationInstalled = YES;

    self.lastCommandOutputRange = VT100GridAbsCoordRangeMake(self.startOfRunningCommandOutput.x,
                                                             self.startOfRunningCommandOutput.y,
                                                             coord.x,
                                                             coord.y);
    self.currentPromptRange = VT100GridAbsCoordRangeMake(coord.x,
                                                         coord.y,
                                                         coord.x,
                                                         coord.y);

    // When detected by trigger, use initialCoord as the start of the prompt because we know it's correct.
    // Otherwise, the cursor position may have moved (if a CRLF was added) and we want to use the
    // current cursor position, which is the best predictor of the prompt start. Triggers being what
    // they are, the cursor might be far from the prompt by now.
    const int line = detectedByTrigger ? initialCoord.y : self.numberOfScrollbackLines + self.cursorY - 1;
    VT100ScreenMark *mark = [self setPromptStartLine:line
                                   detectedByTrigger:detectedByTrigger
                                                 aid:aid];
    if ([iTermAdvancedSettingsModel resetSGROnPrompt]) {
        [self.terminal resetGraphicRendition];
    }
    if (_nextPromptBlock) {
        __weak __typeof(self) weakSelf = self;
        [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
            __strong __typeof(self) strongSelf = weakSelf;
            if (strongSelf && strongSelf->_nextPromptBlock) {
                void (^block)(void) = strongSelf->_nextPromptBlock;
                strongSelf->_nextPromptBlock = nil;
                block();
            }
            [unpauser unpause];
        } name:@"prompt did start"];
    }
    return mark;
}

- (void)commandRangeDidChange {
    [self assertOnMutationThread];

    const VT100GridCoordRange current = self.commandRange;
    DLog(@"FinalTerm: command changed %@ -> %@",
         VT100GridCoordRangeDescription(_previousCommandRange),
         VT100GridCoordRangeDescription(current));
    _previousCommandRange = current;
    const BOOL haveCommand = current.start.x >= 0 && [self haveCommandInRange:current];
    const BOOL atPrompt = current.start.x >= 0;

    if (haveCommand) {
        id<VT100ScreenMarkReading> mark = [self screenMarkOnLine:self.lastPromptLine - self.cumulativeScrollbackOverflow];
        const VT100GridAbsCoordRange commandRange = VT100GridAbsCoordRangeFromCoordRange(current, self.cumulativeScrollbackOverflow);
        const BOOL hadCommand = self.hadCommand;
        // The prompt ends where the command starts.
        const VT100GridAbsCoordRange promptRange = VT100GridAbsCoordRangeMake(0,
                                                                              self.lastPromptLine,
                                                                              commandRange.start.x,
                                                                              commandRange.start.y);
        if (mark) {
            [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull obj) {
                VT100ScreenMark *mark = (VT100ScreenMark *)obj;
                mark.commandRange = commandRange;
                if (!hadCommand) {
                    mark.promptRange = promptRange;
                }
            }];
        }
    }
    if (self.config.wantsCommandChangeNotifications) {
        // If semantic history goes nuts and the end-of-command code isn't received (which seems to be a
        // common problem, probably because of buggy old versions of SH scripts) , the command can grow
        // without bound. We'll limit the length of a command to avoid performance problems.
        NSString *command = haveCommand ? [self commandInRange:current maxLines:2] : @"";
        
        __weak __typeof(self) weakSelf = self;
        [_commandRangeChangeJoiner setNeedsUpdateWithBlock:^{
            // This runs as a side-effect
            assert([NSThread isMainThread]);
            DLog(@"[side effects] Command range change joiner will perform side effect]");
            [weakSelf performSideEffect:^(id<VT100ScreenDelegate> delegate) {
                [weakSelf notifyDelegateOfCommandChange:command
                                               atPrompt:atPrompt
                                            haveCommand:haveCommand
                                    sideEffectPerformer:weakSelf.sideEffectPerformer
                                               delegate:delegate];
            } name:@"command range did change"];
        }];
    }
}

- (void)notifyDelegateOfCommandChange:(NSString *)command
                             atPrompt:(BOOL)atPrompt
                          haveCommand:(BOOL)haveCommand
                  sideEffectPerformer:(id<VT100ScreenSideEffectPerforming>)sideEffectPerformer
                             delegate:(id<VT100ScreenDelegate>)delegate {
    [delegate screenCommandDidChangeTo:command
                              atPrompt:atPrompt
                            hadCommand:self.hadCommand
                           haveCommand:haveCommand];
    self.hadCommand = haveCommand;
}

// Main thread, in a side effect. Asks the delegate for the working directory
// once and then records it on the mutation queue, in order, at each fetch's
// line, as if it had been passed to setWorkingDirectory:onAbsLine:pushed:token:.
- (void)fetchWorkingDirectoryWithDelegate:(id<VT100ScreenDelegate>)delegate
                                  fetches:(NSArray<iTermTitleDirectoryFetch *> *)fetches
                                   pushed:(BOOL)pushed {
    if (fetches.count == 0) {
        return;
    }
    __weak __typeof(self) weakSelf = self;
    DLog(@"%p: Performing async working directory fetch for %@", self, fetches);
    dispatch_queue_t queue = _queue;
    [delegate screenGetWorkingDirectoryForReportedChange:NO completion:^(NSString *path) {
        DLog(@"%p: Async update got %@ for %@", weakSelf, path, fetches);
        if (path) {
            dispatch_async(queue, ^{
                for (iTermTitleDirectoryFetch *fetch in fetches) {
                    [weakSelf setWorkingDirectory:path onAbsLine:fetch.absLine pushed:pushed token:fetch.token];
                }
            });
        }
    }];
}

// The screen line for an absolute line where setWorkingDirectory:onAbsLine:pushed:token:
// may record a directory, or -1 if it may not.
- (int)workingDirectoryLineForAbsLine:(long long)absLine {
    const long long bigLine = MAX(0, absLine - self.cumulativeScrollbackOverflow);
    if (bigLine >= INT_MAX) {
        DLog(@"suspiciously large line %@ from absLine %@ cumulative %@", @(bigLine), @(absLine), @(self.cumulativeScrollbackOverflow));
        return -1;
    }
    return (int)bigLine;
}

// Adds a working directory mark at the given line.
//
// nil token means it was "strongly" pushed (e.g., CurrentDir=) and you oughtn't poll.
// You can also get a "weak" push - window title OSC is pushed = YES, token != nil.
//
// non-pushed means we polled for the working directory sua sponte. This is considered poor quality
// because it's quite spammy - every time you press enter, for example - and it shoul dhave
// minimal side effects.
//
// pushed means it's a higher confidence update. The directory must be pushed to be remote, but
// that alone is not sufficient evidence that it is remote. Pushed directories will update the
// recently used directories and will change the current remote host to the remote host on `line`.
- (void)setWorkingDirectory:(NSString *)workingDirectory
                  onAbsLine:(long long)absLine
                     pushed:(BOOL)pushed
                      token:(id<iTermOrderedToken>)token {
    [self setWorkingDirectory:workingDirectory
                    onAbsLine:absLine
                       pushed:pushed
                     locality:VT100ScreenWorkingDirectoryLocalityUnverified
                        token:token];
}

// locality says whether the directory is known to be on this machine. The remote host on `line`
// can't tell you that: a report that names no host inherits the previous one.
- (void)setWorkingDirectory:(NSString *)workingDirectory
                  onAbsLine:(long long)absLine
                     pushed:(BOOL)pushed
                   locality:(VT100ScreenWorkingDirectoryLocality)locality
                      token:(id<iTermOrderedToken>)token {
    DLog(@"%p: setWorkingDirectory:%@ onLine:%lld locality:%@ token:%@",
         self, workingDirectory, absLine, @(locality), token);
    const int line = [self workingDirectoryLineForAbsLine:absLine];
    if (line < 0) {
        return;
    }
    if (token && !workingDirectory) {
        __weak __typeof(self) weakSelf = self;
        [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [weakSelf fetchWorkingDirectoryWithDelegate:delegate
                                                fetches:@[ [[iTermTitleDirectoryFetch alloc] initWithAbsLine:absLine
                                                                                                       token:token] ]
                                                 pushed:pushed];
        } name:@"set pwd 1"];
        return;
    }

    DLog(@"%p: Set finished working directory token to %@", self, token);
    if (workingDirectory.length) {
        DLog(@"Changing working directory to %@", workingDirectory);
        VT100WorkingDirectory *workingDirectoryObj = [[VT100WorkingDirectory alloc] initWithDirectory:workingDirectory];

        id<VT100WorkingDirectoryReading> previousWorkingDirectory =
        (id<VT100WorkingDirectoryReading>)[self objectOnOrBeforeLine:line
                                                             ofClass:[VT100WorkingDirectory class]];
        DLog(@"The previous directory was %@", previousWorkingDirectory);
        if ([previousWorkingDirectory.workingDirectory isEqualTo:workingDirectory]) {
            // Extend the previous working directory. We used to add a new VT100WorkingDirectory
            // every time but if the window title gets changed a lot then they can pile up really
            // quickly and you spend all your time searching through VT001WorkingDirectory marks
            // just to find VT100RemoteHost or VT100ScreenMark objects.
            //
            // It's a little weird that a VT100WorkingDirectory can now represent the same path on
            // two different hosts (e.g., you ssh from /Users/georgen to another host and you're in
            // /Users/georgen over there, but you can share the same VT100WorkingDirectory between
            // the two hosts because the path is the same). I can't see the harm in it besides being
            // odd.
            //
            // Intervals aren't removed while part of them is on screen, so this works fine.
            VT100GridCoordRange range = [self coordRangeForInterval:previousWorkingDirectory.entry.interval];
            DLog(@"setWorkingDirectory - remove %@", previousWorkingDirectory);
            const BOOL removed = [self.mutableIntervalTree removeObject:(VT100WorkingDirectory *)previousWorkingDirectory];
            assert(removed);
            range.end = VT100GridCoordMake(self.width, line);
            DLog(@"Extending the previous directory to %@", VT100GridCoordRangeDescription(range));
            DLog(@"setWorkingDirectory (1): %@", previousWorkingDirectory);
            Interval *interval = [self intervalForGridCoordRange:range];
            [self.mutableIntervalTree addObject:(VT100WorkingDirectory *)previousWorkingDirectory withInterval:interval];
        } else {
            VT100GridCoordRange range;
            range = VT100GridCoordRangeMake(self.currentGrid.cursorX, line, self.width, line);
            DLog(@"Set range of %@ to %@", workingDirectory, VT100GridCoordRangeDescription(range));
            DLog(@"setWorkingDirectory (2): %@", workingDirectoryObj);
            [self.mutableIntervalTree addObject:workingDirectoryObj
                                   withInterval:[self intervalForGridCoordRange:range]];
        }
    }
    id<VT100RemoteHostReading> remoteHost = [[self remoteHostOnLine:line] doppelganger];
    VT100ScreenWorkingDirectoryPushType pushType;
    if (!pushed) {
        pushType = VT100ScreenWorkingDirectoryPushTypePull;
    } else if (token == nil) {
        pushType = VT100ScreenWorkingDirectoryPushTypeStrongPush;
    } else {
        pushType = VT100ScreenWorkingDirectoryPushTypeWeakPush;
    }
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        const BOOL accepted = !token || [token commit];
        [delegate screenLogWorkingDirectoryOnAbsoluteLine:absLine
                                               remoteHost:remoteHost
                                            withDirectory:workingDirectory
                                                 pushType:pushType
                                                 locality:locality
                                                 accepted:accepted];
    } name:@"set pwd 2"];
}

- (void)currentDirectoryReallyDidChangeTo:(NSString *)dir
                                onAbsLine:(long long)cursorAbsLine
                                 locality:(VT100ScreenWorkingDirectoryLocality)locality
                               completion:(void (^)(void))completion {
    DLog(@"currentDirectoryReallyDidChangeTo:%@ onAbsLine:%@ locality:%@",
         dir, @(cursorAbsLine), @(locality));
    self.shouldExpectWorkingDirectoryUpdates = YES;
    // No directory may be known on the line yet. -isEqualToString: is declared nonnull and
    // returns NO for nil.
    NSString *const previousDirectory = [self workingDirectoryOnLine:cursorAbsLine - self.cumulativeScrollbackOverflow];
    BOOL willChange = !previousDirectory || ![dir isEqualToString:previousDirectory];
    [self setWorkingDirectory:dir
                    onAbsLine:cursorAbsLine
                       pushed:YES
                     locality:locality
                        token:nil];
    if (willChange) {
        int line = [self numberOfScrollbackLines] + self.cursorY;
        id<VT100RemoteHostReading> remoteHost = [[self remoteHostOnLine:line] doppelganger];
        dispatch_queue_t queue = _queue;
        // Use an unmanaged side effect because APS might change the profile which would cause it
        // to call sync. Running side-effects happens from sync. Reentrant syncs are too hard to
        // understand. This should make the profile change behave like it was the session's idea
        // from "out of the blue" rather than originated here.
        // If you get here from a trigger, the profile change will happen after remaining triggers
        // run but before side-effects they add.
        [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate> delegate,
                                             iTermTokenExecutorUnpauser *unpauser) {
            [delegate screenCurrentDirectoryDidChangeTo:dir remoteHost:remoteHost];
            dispatch_async(queue, ^{
                completion();
                [unpauser unpause];
            });
        } name:@"pwd really did change"];
    } else {
        completion();
    }
}

- (void)currentDirectoryDidChangeTo:(NSString *)dir
                         completion:(void (^)(void))completion {
    [self currentDirectoryDidChangeTo:dir verifiedLocalhost:NO completion:completion];
}

// verifiedLocalhost describes a non-empty `dir`, which is reported as
// VT100ScreenWorkingDirectoryLocalityVerifiedReport or VT100ScreenWorkingDirectoryLocalityUnverified
// (see setWorkingDirectory:onAbsLine:pushed:locality:token:). An empty `dir` is filled in by a poll
// and reported as VT100ScreenWorkingDirectoryLocalityLocalPoll.
- (void)currentDirectoryDidChangeTo:(NSString *)dir
                  verifiedLocalhost:(BOOL)verifiedLocalhost
                         completion:(void (^)(void))completion {
    DLog(@"%p: currentDirectoryDidChangeTo:%@ verifiedLocalhost:%@", self, dir, @(verifiedLocalhost));
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenSetPreferredProxyIcon:nil]; // Clear current proxy icon if exists.
    } name:@"pwd did change 1"];

    const int cursorLine = self.numberOfLines - self.height + self.currentGrid.cursorY;
    const long long cursorAbsLine = self.cumulativeScrollbackOverflow + cursorLine;
    if (dir.length) {
        [self currentDirectoryReallyDidChangeTo:dir
                                      onAbsLine:cursorAbsLine
                                       locality:verifiedLocalhost ? VT100ScreenWorkingDirectoryLocalityVerifiedReport : VT100ScreenWorkingDirectoryLocalityUnverified
                                     completion:completion];
        return;
    }

    // Go fetch the working directory and then update it.
    __weak __typeof(self) weakSelf = self;
    id<iTermOrderedToken> token = [self.currentDirectoryDidChangeOrderEnforcer newToken];
    DLog(@"Fetching directory asynchronously with token %@", token);
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenGetWorkingDirectoryForReportedChange:YES completion:^(NSString *workingDirectory) {
            DLog(@"For token %@, the working directory is %@", token, workingDirectory);
            if (![token commit]) {
                return;
            }
            [weakSelf performBlockAsynchronously:^(VT100Terminal * _Nonnull terminal,
                                                   VT100ScreenMutableState * _Nonnull mutableState,
                                                   id<VT100ScreenDelegate>  _Nonnull delegate) {
                // The directory came from polling. The tracker treated the report as a push
                // when the poll was requested and recorded the poll when it finished, so it
                // must neither poll again nor treat this as a report it should trust over
                // later polls.
                [mutableState currentDirectoryReallyDidChangeTo:workingDirectory
                                                      onAbsLine:cursorAbsLine
                                                       locality:VT100ScreenWorkingDirectoryLocalityLocalPoll
                                                     completion:completion];
            }];
        }];
    } name:@"pwd did change 2"];
}

- (void)setRemoteHostFromString:(NSString *)unsafeRemoteHost {
    DLog(@"Set remote host to %@ %@", unsafeRemoteHost, self);
    // Search backwards because Windows UPN format includes an @ in the user name. I don't think hostnames would ever have an @ sign.
    NSCharacterSet *controlCharacters = [NSCharacterSet controlCharacterSet];
    NSString *remoteHost = [[unsafeRemoteHost componentsSeparatedByCharactersInSet:controlCharacters] componentsJoinedByString:@""];
    NSRange atRange = [remoteHost rangeOfString:@"@" options:NSBackwardsSearch];
    NSString *user = nil;
    NSString *host = nil;
    if (atRange.length == 1) {
        user = [remoteHost substringToIndex:atRange.location];
        host = [remoteHost substringFromIndex:atRange.location + 1];
        if (host.length == 0) {
            host = nil;
        }
    } else {
        host = remoteHost;
    }

    [self setHost:host user:user viaSSHIntegration:NO completion:^{}];
}

// viaSSHIntegration: see -screenCurrentHostDidChange:pwd:viaSSHIntegration:.
// It is the cause of the change (SSH/conductor layer vs. shell integration),
// not a claim that the host is remote.
- (void)setHost:(NSString *)host
           user:(NSString *)user
 viaSSHIntegration:(BOOL)viaSSHIntegration
     completion:(void (^)(void))completion {
    // No machine-identity assertion: locality is computed from the hostname.
    [self setHost:host
             user:user
viaSSHIntegration:viaSSHIntegration
  machineLocality:VT100RemoteHostLocalityUnknown
   lastRemoteHost:[self lastRemoteHost]
       completion:completion];
}

// machineLocality is an authoritative verdict from an OSC 7 ?machineID token, or
// .Unknown to mean "no assertion; decide locality from the hostname". It cannot
// override an ssh/conductor boundary, which is structurally remote.
- (void)setHost:(NSString *)host
           user:(NSString *)user
 viaSSHIntegration:(BOOL)viaSSHIntegration
 machineLocality:(VT100RemoteHostLocality)machineLocality
 lastRemoteHost:(id<VT100RemoteHostReading>)lastRemoteHost
     completion:(void (^)(void))completion {
    // Whether the caller actually reported a hostname (vs. a trigger that
    // supplied only a username and relies on backfill). This decides whether
    // locality is computed fresh or carried forward. lastRemoteHost is passed in
    // (not re-fetched) so the OSC 7 path resolves it once for both this and
    // -normalizeOSC7Host:.
    const BOOL hostWasProvided = (host != nil);
    if (!host) {
        // A trigger can set the user alone (e.g. "user@"); preserve the
        // previous hostname. The empty string stands in if there's none.
        host = [lastRemoteHost.hostname copy] ?: @"";
    }
    if (!user) {
        user = [lastRemoteHost.username copy] ?: @"";
    }

    // Decide this host's locality now, while the reported name and our own name
    // reflect the same instant, and freeze it. This is the only reliable moment
    // to compare: the machine's names drift over time (mDNS can renumber
    // MacBook-Pro-3.local to -2 tomorrow), so a frozen verdict must not be
    // recomputed from names later. Precedence: an ssh/conductor boundary is
    // structurally remote and outranks any name comparison or machine-identity
    // assertion.
    VT100RemoteHostLocality locality;
    // Whether the verdict was proven, not inferred from the hostname.
    BOOL localityVerified;
    if (viaSSHIntegration) {
        // Reached via ssh integration / conductor: structurally remote, even if
        // the far end reports a name that looks local (e.g. `ssh localhost`, or
        // a container that shares our hostname). We can't prove the filesystem
        // is shared across a real transport, so treat it as remote.
        locality = VT100RemoteHostLocalityRemote;
        localityVerified = YES;
    } else if (machineLocality != VT100RemoteHostLocalityUnknown) {
        // An OSC 7 ?machineID token proved same-machine (or not) by comparing a
        // machine identity both ends compute independently. Trust it over the
        // hostname, which is exactly what breaks for VPN / Tailscale / mDNS names.
        locality = machineLocality;
        localityVerified = YES;
        if (locality == VT100RemoteHostLocalityLocalhost && hostWasProvided && host.length > 0) {
            // Remember the name so hostname-only consumers (click-to-open of
            // file:// URLs, status bar components) recognize it too, even when it
            // matches none of the live local names. Only when the hostname was
            // actually reported: a name backfilled from the previous host is not
            // what the token vouches for, and remembering it would misclassify a
            // genuinely remote host as local for the rest of the app run.
            [NSHost it_rememberVerifiedLocalHostname:host];
        }
    } else if (!hostWasProvided) {
        // Only a username was reported; the hostname was carried over from the
        // previous host, so its locality carries over too rather than being
        // recomputed against a backfilled name.
        locality = lastRemoteHost ? lastRemoteHost.localityState : VT100RemoteHostLocalityUnknown;
        localityVerified = lastRemoteHost.localityVerified;
    } else if ([NSHost it_hostnameIsThisMachine:host]) {
        // One of this machine's names. Matching is robust to the machine
        // answering to several at once (.local vs the DHCP FQDN) and to names it
        // used before but has since drifted away from. Remember this name so it
        // stays recognized after the live names drift too (a no-op unless it
        // matches the live names now).
        locality = VT100RemoteHostLocalityLocalhost;
        localityVerified = NO;
        [NSHost it_rememberLocalHostname:host];
    } else {
        // A different machine, as of this contemporaneous comparison. Freeze it:
        // recomputing later against a drifted local name is unreliable and,
        // worse than a stale remote, could turn a real remote into a false
        // localhost if our own name later collides with it.
        locality = VT100RemoteHostLocalityRemote;
        localityVerified = NO;
    }

    [self setHost:host
             user:user
viaSSHIntegration:viaSSHIntegration
         locality:locality
 localityVerified:localityVerified
       completion:completion];
}

// Core of setHost: host/user are already resolved and locality already
// decided by the caller. restoreFromSavedState: calls this directly with a
// deserialized host's locality so that path's viaSSHIntegration:YES (which
// only suppresses the host-change side effects below) doesn't re-stamp the
// restored host as remote.
- (void)setHost:(NSString *)host
           user:(NSString *)user
 viaSSHIntegration:(BOOL)viaSSHIntegration
       locality:(VT100RemoteHostLocality)locality
localityVerified:(BOOL)localityVerified
     completion:(void (^)(void))completion {
    DLog(@"setHost:%@ user:%@ viaSSHIntegration:%@ locality:%@ verified:%@ %@",
         host, user, @(viaSSHIntegration), @(locality), @(localityVerified), self);
    id<VT100RemoteHostReading> currentHost = [self remoteHostOnLine:self.numberOfLines];
    const int cursorLine = self.numberOfLines - self.height + self.currentGrid.cursorY;
    id<VT100RemoteHostReading> remoteHostObj = [[self setRemoteHost:host
                                                                user:user
                                                            locality:locality
                                                    localityVerified:localityVerified
                                                              onLine:cursorLine] doppelganger];

    const BOOL hostChangedInTree = ![remoteHostObj isEqualToRemoteHost:currentHost];
    // Also fire on first push or when the value differs from what we last pushed,
    // so a stale hostname variable seeded by didFinishInitialization gets corrected
    // even when the new OSC matches the tree's last-line host. Locality counts
    // too: isEqualToRemoteHost: treats a remote and a local user@host with the
    // same name as equal, but the session must learn of the new verdict.
    NSString *newHostname = remoteHostObj.hostname ?: @"";
    const BOOL pushedValueDiffers = (_lastPushedHostname == nil ||
                                     ![_lastPushedHostname isEqualToString:newHostname] ||
                                     _lastPushedLocality != locality ||
                                     _lastPushedLocalityVerified != localityVerified);
    if (hostChangedInTree || pushedValueDiffers) {
        _lastPushedHostname = [newHostname copy];
        _lastPushedLocality = locality;
        _lastPushedLocalityVerified = localityVerified;
        const int line = [self numberOfScrollbackLines] + self.cursorY;
        NSString *pwd = [self workingDirectoryOnLine:line];
        dispatch_queue_t queue = _queue;
        // Unmanaged because this can make APS change profile.
        [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate, iTermTokenExecutorUnpauser * _Nonnull unpauser) {
            [delegate screenCurrentHostDidChange:remoteHostObj pwd:pwd viaSSHIntegration:viaSSHIntegration];
            dispatch_async(queue, ^{
                completion();
                [unpauser unpause];
            });
        } name:@"set host/user/ssh"];
    } else {
        completion();
    }
}

- (id<VT100RemoteHostReading>)setRemoteHost:(NSString *)host
                                       user:(NSString *)user
                                   locality:(VT100RemoteHostLocality)locality
                           localityVerified:(BOOL)localityVerified
                                     onLine:(int)line {
    VT100RemoteHost *remoteHostObj = [[VT100RemoteHost alloc] initWithUsername:user
                                                                     hostname:host
                                                                     locality:locality
                                                             localityVerified:localityVerified];
    VT100GridCoordRange range = VT100GridCoordRangeMake(0, line, self.width, line);
    DLog(@"setRemoteHost:%@", remoteHostObj);
    [self.mutableIntervalTree addObject:remoteHostObj
                           withInterval:[self intervalForGridCoordRange:range]];
    // A remote-host mark changes what -lastRemoteHost returns. Invalidate the
    // cache rather than assume this mark is the latest, so an out-of-order add
    // still recomputes correctly. Host changes are rare, so the one rescan is
    // cheap; the point is that unrelated (prompt) mark churn no longer does.
    // See issue 12992.
    _lastRemoteHostCacheValid = NO;
    return remoteHostObj;
}

- (void)setCoordinateOfCommandStart:(VT100GridAbsCoord)coord {
    self.commandStartCoord = coord;
    [self didUpdatePromptLocation];
    [self commandRangeDidChange];
}

- (void)saveCursorLine {
    const int scrollbackLines = [self.linebuffer numLinesWithWidth:self.currentGrid.size.width];
    [self addMarkOnLine:scrollbackLines + self.currentGrid.cursor.y
                ofClass:[VT100ScreenMark class]];
}

- (void)setReturnCodeOfLastCommand:(int)returnCode {
    DLog(@"FinalTerm: terminalReturnCodeOfLastCommandWas:%d", returnCode);
    id<VT100ScreenMarkReading> mark = self.lastCommandMark;
    id<VT100ScreenMarkReading> doppelganger = mark.doppelganger;
    DLog(@"Set return code for mark %@ to %@", mark, @(returnCode));
    if (mark) {
        DLog(@"FinalTerm: setting code on mark %@", mark);
        const NSInteger line = [self coordRangeForInterval:mark.entry.interval].start.y + self.cumulativeScrollbackOverflow;
        const iTermIntervalTreeObjectType originalType = iTermIntervalTreeObjectTypeForObject(mark);
        [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull obj) {
            ((VT100ScreenMark *)obj).code = returnCode;
        }];
        const iTermIntervalTreeObjectType type = iTermIntervalTreeObjectTypeForObject(mark);
        [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver>  _Nonnull observer) {
            [observer intervalTreeDidRemoveObjectOfType:originalType
                                                 onLine:line];
            [observer intervalTreeDidAddObjectOfType:type
                                              onLine:line];
        } name:@"set rc 0"];
        id<VT100RemoteHostReading> remoteHost = [[self remoteHostOnLine:self.numberOfLines] doppelganger];
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenDidUpdateReturnCodeForMark:doppelganger
                                            remoteHost:remoteHost];
        } name:@"set rc 1"];
    } else {
        DLog(@"No last command mark found.");
    }
    // Snapshot the key reporting flags now, on the mutation thread, as of the FTCS D token.
    // A shell like Fish 4.x re-enables key reporting for its next prompt with tokens that follow
    // FTCS D; reading the live value in the side effect would see that later state and falsely
    // conclude that an app left key reporting stuck on. See 13015.
    const VT100TerminalKeyReportingFlags keyReportingFlags = self.terminalKeyReportingFlags;
    iTermCommandOutput *output = [self commandOutputForMark:mark];
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenCommandDidExitWithCode:returnCode
                             keyReportingFlags:keyReportingFlags
                                          mark:doppelganger
                                        output:output];
    } name:@"set rc 2"];
}

- (VT100ScreenMark *)promptMarkOnLine:(int)line {
    Interval *interval = [self intervalForGridCoordRange:VT100GridCoordRangeMake(0, line, self.width, line)];
    NSArray<VT100ScreenMark *> *candidates = [[self.intervalTree objectsInInterval:interval] filteredArrayUsingBlock:^BOOL(id<IntervalTreeImmutableObject> ito) {
        return [ito isKindOfClass:[VT100ScreenMark class]];
    }];
    return [candidates it_objectPassingTest:^BOOL(VT100ScreenMark *mark, NSUInteger index, BOOL *stop) {
        Interval *i = mark.entry.interval;
        return mark.isPrompt && [self coordRangeForInterval:i].start.y == line;
    }];
}

- (NSArray<VT100ScreenMark *> *)promptMarksBelowLine:(int)line {
    DLog(@"Search for all marks below line %d", line);
    Interval *interval = [self intervalForGridCoordRange:VT100GridCoordRangeMake(0, line, 0, line)];
    NSEnumerator *enumerator = [self.intervalTree forwardLimitEnumeratorAt:interval.location];
    NSMutableArray<VT100ScreenMark *> *marks = [NSMutableArray array];
    NSArray<VT100ScreenMark *> *objects = [enumerator nextObject];
    while (objects) {
        NSArray<VT100ScreenMark *> *screenMarks = [objects objectsOfClasses:@[ [VT100ScreenMark class]]];
        NSArray<VT100ScreenMark *> *promptMarks = [screenMarks filteredArrayUsingBlock:^BOOL(VT100ScreenMark *mark) {
            return mark.isPrompt;
        }];
        [marks addObjectsFromArray:promptMarks];
        objects = [enumerator nextObject];
    }
    DLog(@"Found %@ prompt marks", @(objects.count));
    return marks;
}

- (void)removePromptMarksBelowLine:(int)line {
    DLog(@"removePromptMarksBelowLine:%d", line);
    [[self promptMarksBelowLine:line] enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        DLog(@"remove %@", obj);
        if (obj == self.lastCommandMark) {
            DLog(@"This was the last command mark");
            self.lastCommandMark = nil;
        }
        const BOOL removed = [self removeObjectFromIntervalTree:obj];
        assert(removed);
    }];
}

- (void)setCommandStartCoordWithoutSideEffects:(VT100GridAbsCoord)coord {
    self.commandStartCoord = coord;
}

- (void)invalidateCommandStartCoordWithoutSideEffects {
    // No command is being typed now, so none is waiting for the shell to draw it.
    self.composerMarkAwaitingCommandEnd = nil;
    [self setCommandStartCoordWithoutSideEffects:VT100GridAbsCoordMake(-1, -1)];
}

- (void)invalidateCommandStartCoord {
    self.composerMarkAwaitingCommandEnd = nil;
    [self setCoordinateOfCommandStart:VT100GridAbsCoordMake(-1, -1)];
}

// offset is added to intervals before inserting into interval tree.
- (NSArray<id<IntervalTreeObject>> *)moveNotesOnScreenFrom:(IntervalTree *)source
                                                        to:(IntervalTree *)dest
                                                    offset:(long long)offset
                                              screenOrigin:(int)screenOrigin {
    VT100GridCoordRange screenRange =
    VT100GridCoordRangeMake(0,
                            screenOrigin,
                            self.width,
                            screenOrigin + self.height);
    DLog(@"  moveNotes: looking in range %@", VT100GridCoordRangeDescription(screenRange));
    Interval *sourceInterval = [self intervalForGridCoordRange:screenRange];
    self.lastCommandMark = nil;
    // Moving on-screen marks between the primary and saved trees (alt-screen
    // swap) re-homes a VT100RemoteHost mark's entry into the destination tree, so
    // the -lastRemoteHost read-path staleness check (entry == nil) never fires.
    // Invalidate here alongside the command-mark cache, or the cache can keep
    // reporting a stale host across a showAltBuffer/showPrimaryBuffer. See #12992.
    _lastRemoteHostCacheValid = NO;
    NSMutableArray<id<IntervalTreeObject>> *objectsMoved = [NSMutableArray array];
    for (id<IntervalTreeObject> obj in [source mutableObjectsInInterval:sourceInterval]) {
        Interval *interval = obj.entry.interval;
        DLog(@"  found note with interval %@. Remove %@", interval, obj);
        const BOOL removed = [source removeObject:obj];
        assert(removed);
        Interval *newInterval = [Interval intervalWithLocation:interval.location + offset
                                                        length:interval.length];
        DLog(@"  new interval is %@", newInterval);
        [dest addObject:obj withInterval:newInterval];
        [objectsMoved addObject:obj];
    }
    return objectsMoved;
}

- (NSArray<iTermTuple<id<IntervalTreeObject>, Interval *> *> *)removeNotesOnScreenFrom:(IntervalTree *)source
                                                                                offset:(long long)offset
                                                                          screenOrigin:(int)screenOrigin {
    VT100GridCoordRange screenRange =
    VT100GridCoordRangeMake(0,
                            screenOrigin,
                            self.width,
                            screenOrigin + self.height);
    DLog(@"  removeNotes: looking in range %@", VT100GridCoordRangeDescription(screenRange));
    Interval *sourceInterval = [self intervalForGridCoordRange:screenRange];
    self.lastCommandMark = nil;
    // See moveNotesOnScreenFrom: a swap re-homes a VT100RemoteHost mark's entry
    // into the other tree, defeating the -lastRemoteHost staleness check, so
    // invalidate the cache here too. See #12992.
    _lastRemoteHostCacheValid = NO;
    NSMutableArray<iTermTuple<id<IntervalTreeObject>, Interval *> *> *objects = [NSMutableArray array];
    for (id<IntervalTreeObject> obj in [source objectsInInterval:sourceInterval]) {
        Interval *interval = obj.entry.interval;
        DLog(@"  found note with interval %@. Remove %@", interval, obj);
        const BOOL removed = [source removeObject:obj];
        assert(removed);
        Interval *newInterval = [Interval intervalWithLocation:interval.location + offset
                                                        length:interval.length];
        DLog(@"  new interval is %@", newInterval);
        [objects addObject:[iTermTuple tupleWithObject:obj andObject:newInterval]];
    }
    return objects;
}

- (void)swapOnscreenIntervalTreeObjects {
    [self swapOnscreenIntervalTreeObjectsWithScreenOrigin:self.numberOfScrollbackLines];
}

// screenOrigin is the row, in the coordinates where row 0 is the first line of scrollback, of the
// top of the screen whose objects are exchanged with those of the saved interval tree.
- (void)swapOnscreenIntervalTreeObjectsWithScreenOrigin:(int)screenOrigin {
    Interval *origin = [self intervalForGridCoordRange:VT100GridCoordRangeMake(0,
                                                                               screenOrigin,
                                                                               1,
                                                                               screenOrigin)];

    DLog(@"- begin swap -");
    DLog(@"moving onscreen notes into savedNotes");
    DLog(@"primary:\n%@", self.mutableIntervalTree);
    // primary -> temp
    NSArray<iTermTuple<id<IntervalTreeObject>, Interval *> *> *formerlyInPrimary =
    [self removeNotesOnScreenFrom:self.mutableIntervalTree
                           offset:-origin.location
                     screenOrigin:screenOrigin];
    DLog(@"after moving primary -> temp, primary:\n%@", self.mutableIntervalTree);
    DLog(@"after moving primary -> temp, formerlyInPrimary:\n%@", formerlyInPrimary);

    DLog(@"moving onscreen savedNotes into notes");
    // alt -> primary
    DLog(@"saved: %@", self.mutableSavedIntervalTree);
    // Notes in the saved tree have 0 as the top of the mutable screen area. -movesNotes… adds
    // the current cumulative overflow to the screenOrigin, so give it a negative origin to offset
    // that.
    NSArray<id<IntervalTreeObject>> *revealedObjects =
    [self moveNotesOnScreenFrom:self.mutableSavedIntervalTree
                             to:self.mutableIntervalTree
                         offset:origin.location
                   screenOrigin:-self.cumulativeScrollbackOverflow];
    DLog(@"after moving saved to primary, primary:\n%@", self.mutableIntervalTree);
    DLog(@"after moving saved to primary, saved:\n%@", self.mutableSavedIntervalTree);

    [self.mutableSavedIntervalTree removeAllObjects];

    DLog(@"after removing all from saved, saved:\n%@", self.mutableSavedIntervalTree);
    DLog(@"moving formerlyInPrimary -> saved");
    for (iTermTuple<id<IntervalTreeObject>, Interval *> *tuple in formerlyInPrimary) {
        DLog(@"swapOnscreenIntervalTreeObjects: %@", tuple);
        [self.mutableSavedIntervalTree addObject:tuple.firstObject
                                    withInterval:tuple.secondObject];
    }
    DLog(@"after moving temp to saved, saved:\n%@", self.mutableSavedIntervalTree);

    // Rebind RC fields on each migrated mark's progenitor: marks that
    // were in primary and went to saved must now observe the saved
    // pool guid; marks that were in saved and came to primary must
    // observe the primary pool guid. (The tree's add hook only calls
    // bindUnresolved, which is idempotent and no-ops since the RCs
    // were already bound to the source pool. We need an explicit
    // rebind.)
    id<iTermResilientCoordinateDataSource> primaryMutDS =
        (id<iTermResilientCoordinateDataSource>)self;
    id<iTermResilientCoordinateDataSource> savedMutDS =
        (id<iTermResilientCoordinateDataSource>)self.savedTreeMutationThreadDataSource;
    NSMutableArray<id<IntervalTreeObject>> *primaryToSaved = [NSMutableArray array];
    for (iTermTuple<id<IntervalTreeObject>, Interval *> *tuple in formerlyInPrimary) {
        id<IntervalTreeObject> obj = tuple.firstObject;
        [primaryToSaved addObject:obj];
        if (savedMutDS && [obj conformsToProtocol:@protocol(iTermResilientCoordinateHolder)]) {
            [(id<iTermResilientCoordinateHolder>)obj rebindResilientCoordinatesToDataSource:savedMutDS];
        }
    }
    for (id<IntervalTreeObject> obj in revealedObjects) {
        if (primaryMutDS && [obj conformsToProtocol:@protocol(iTermResilientCoordinateHolder)]) {
            [(id<iTermResilientCoordinateHolder>)obj rebindResilientCoordinatesToDataSource:primaryMutDS];
        }
    }

    // Doppelganger side: rebind synchronously inside the joined block.
    // Deferring this via addSideEffect: meant the doppelganger was still
    // bound to the source pool when subsequent broadcasts in the same
    // reallySetSize: posted on the destination pool, so the
    // doppelganger missed them and ended up out-of-sync with the
    // progenitor (which we just rebound above). We are joined-on-main
    // here, so directly mutating main-thread observer state is safe.
    id<iTermResilientCoordinateDataSource> primaryMainDS =
        (id<iTermResilientCoordinateDataSource>)self.mainThreadCopy;
    id<iTermResilientCoordinateDataSource> savedMainDS =
        (id<iTermResilientCoordinateDataSource>)self.savedTreeMainThreadDataSource;
    for (id<IntervalTreeObject> progenitor in primaryToSaved) {
        id doppelganger = [(id)progenitor doppelganger];
        if (savedMainDS && [doppelganger conformsToProtocol:@protocol(iTermResilientCoordinateHolder)]) {
            [(id<iTermResilientCoordinateHolder>)doppelganger rebindResilientCoordinatesToDataSource:savedMainDS];
        }
    }
    for (id<IntervalTreeObject> progenitor in revealedObjects) {
        id doppelganger = [(id)progenitor doppelganger];
        if (primaryMainDS && [doppelganger conformsToProtocol:@protocol(iTermResilientCoordinateHolder)]) {
            [(id<iTermResilientCoordinateHolder>)doppelganger rebindResilientCoordinatesToDataSource:primaryMainDS];
        }
    }

    // Let delegate know about changes.
    for (id<IntervalTreeObject> ito in revealedObjects) {
        const iTermIntervalTreeObjectType type = iTermIntervalTreeObjectTypeForObject(ito.doppelganger);
        const long long line = [self absCoordRangeForInterval:ito.entry.interval].start.y;
        [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver>  _Nonnull observer) {
            [observer intervalTreeDidUnhideObject:ito.doppelganger
                                           ofType:type
                                           onLine:line];
        } name:@"swap onscreen interval tree objects 1"];

        // An annotation that a restored session kept off screen was not given a view, so the
        // delegate is asked to make one now that it is shown. An annotation that already has a
        // view has that view's controller as its delegate, so it is skipped.
        id<PTYAnnotationReading> annotation = [PTYAnnotation castFrom:ito.doppelganger];
        if (annotation) {
            [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
                if (!annotation.delegate) {
                    [delegate screenDidAddNote:annotation focus:NO visible:YES];
                }
            } name:@"swap onscreen interval tree objects 3"];
        }
    }
    for (iTermTuple<id<IntervalTreeObject>, Interval *> *tuple in formerlyInPrimary) {
        id<IntervalTreeObject> ito = tuple.firstObject;
        const iTermIntervalTreeObjectType type = iTermIntervalTreeObjectTypeForObject(ito.doppelganger);
        const long long line = [self absCoordRangeForInterval:ito.entry.interval].start.y;
        id<IntervalTreeImmutableObject> doppelganger = ito.doppelganger;
        [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver>  _Nonnull observer) {
            [observer intervalTreeDidHideObject:doppelganger
                                         ofType:type
                                         onLine:line];
        } name:@"swap onscreen interval tree objects 2"];
    }
    DLog(@"- done -");
}

- (void)reloadMarkCache {
    DLog(@"Reload mark cache");
    long long totalScrollbackOverflow = self.cumulativeScrollbackOverflow;
    [self.mutableMarkCache removeAll];
    [self.blockStartAbsLine removeAllObjects];
    self.blocksGeneration += 1;
    for (id<IntervalTreeObject> obj in [self.intervalTree allObjects]) {
        if ([obj isKindOfClass:[VT100ScreenMark class]]) {
            VT100GridCoordRange range = [self coordRangeForInterval:obj.entry.interval];
            id<iTermMark> mark = (id<iTermMark>)obj;
            self.mutableMarkCache[totalScrollbackOverflow + range.end.y] = mark;
            continue;
        }
        if ([obj isKindOfClass:[iTermBlockMark class]]) {
            iTermBlockMark *blockMark = (iTermBlockMark *)obj;
            VT100GridAbsCoordRange blockAbsRange = [self absCoordRangeForInterval:obj.entry.interval];
            DLog(@"Record block %@ as starting at line %@", blockMark.blockID, @(blockAbsRange.start.y));
            self.blockStartAbsLine[blockMark.blockID] = @(blockAbsRange.start.y);
            continue;
        }
    }
    [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver>  _Nonnull observer) {
        [observer intervalTreeDidReset];
    } name:@"reload mark cache"];
}

static int iTermHexDigitValue(unsigned char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

// Percent-decode `encoded` to raw bytes and interpret them as ISO Latin-1 (a 1:1
// byte->codepoint map). Fallback for -[NSURLComponents path], which returns @""
// when any %-escape isn't valid UTF-8 - and Linux filenames are arbitrary byte
// strings, so a non-UTF-8 directory must still track rather than be dropped. The
// result is best-effort and will NOT round-trip to the on-disk bytes; treat it as
// a display value.
static NSString *iTermLatin1StringFromPercentEncodedPath(NSString *encoded) {
    NSData *asciiData = [encoded dataUsingEncoding:NSUTF8StringEncoding];
    if (!asciiData) {
        return nil;
    }
    const unsigned char *bytes = asciiData.bytes;
    const NSUInteger length = asciiData.length;
    NSMutableData *decoded = [NSMutableData dataWithCapacity:length];
    for (NSUInteger i = 0; i < length; i++) {
        int hi, lo;
        if (bytes[i] == '%' &&
            i + 2 < length &&
            (hi = iTermHexDigitValue(bytes[i + 1])) >= 0 &&
            (lo = iTermHexDigitValue(bytes[i + 2])) >= 0) {
            const unsigned char value = (unsigned char)((hi << 4) | lo);
            [decoded appendBytes:&value length:1];
            i += 2;
        } else {
            [decoded appendBytes:&bytes[i] length:1];
        }
    }
    return [[NSString alloc] initWithData:decoded encoding:NSISOLatin1StringEncoding];
}

// The reported directory, falling back to an 8-bit decode for a path
// NSURLComponents refuses to decode.
static NSString *iTermOSC7PathFromComponents(NSURLComponents *components) {
    NSString *path = components.path;
    if (path.length > 0 || components.percentEncodedPath.length == 0) {
        return path;
    }
    NSString *latin1Path = iTermLatin1StringFromPercentEncodedPath(components.percentEncodedPath);
    if (latin1Path.length == 0) {
        return path;
    }
    DLog(@"OSC 7 path %@ was not valid UTF-8; decoded as ISO Latin-1: %@",
         components.percentEncodedPath, latin1Path);
    return latin1Path;
}

// The ?machineID=<version>:<value> token, or nil if absent. It lets us decide
// localhost by machine identity rather than by matching hostnames, which break for
// VPN / Tailscale / mDNS names.
static NSString *iTermOSC7MachineIDFromComponents(NSURLComponents *components) {
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"machineID"]) {
            return item.value ?: @"";
        }
    }
    return nil;
}

- (void)setWorkingDirectoryFromURLString:(NSString *)URLString {
    DLog(@"terminalSetWorkingDirectoryURL:%@", URLString);

    NSURL *URL = [NSURL URLWithString:URLString];
    if (!URL || URLString.length == 0) {
        // A hostname illegal in a URL authority (e.g. a space in a user-supplied
        // iterm2_hostname) makes NSURL nil and discards the whole host+cwd report.
        // Log it so it's diagnosable from a field log rather than silently stale.
        DLog(@"OSC 7 URL did not parse; dropping report: %@", URLString);
        return;
    }
    NSURLComponents *components = [[NSURLComponents alloc] initWithURL:URL resolvingAgainstBaseURL:NO];
    NSString *host = components.host;
    NSString *user = components.user;
    NSString *path = iTermOSC7PathFromComponents(components);
    NSString *machineID = iTermOSC7MachineIDFromComponents(components);

    if (![iTermAdvancedSettingsModel acceptOSC7]) {
        [self warnOSC7DisabledIfNeededForMachineID:machineID];
        return;
    }
    _queuedOSC7DisabledWarning = NO;

    // An authoritative same-machine verdict, or Unknown to fall back to the
    // hostname compare inside -setHost:.
    const VT100RemoteHostLocality machineLocality = [iTermMachineIdentity localityForMachineIDToken:machineID];

    // A machineID token is present iff this OSC 7 came from iTerm2 shell
    // integration, which also sends OSC 133;A. 133;A owns the prompt, so ours stays
    // a pure location report; a third-party OSC 7 is the only prompt signal there
    // is, so it still establishes one. (Our scripts always emit at least "1:", so a
    // bare "?machineID=" counts as third-party.)
    const BOOL fromShellIntegration = (machineID.length > 0);

    if (machineLocality != VT100RemoteHostLocalityUnknown) {
        atomic_store(&_verifiedOSC7WindowOpen, true);
    } else if (!fromShellIntegration && atomic_load(&_verifiedOSC7WindowOpen)) {
        // A third-party hook reporting the prompt shell integration just reported
        // with proof. Its host may come from a stale $HOST (zsh fixes it at shell
        // start), so ignore it rather than let it override the verified one.
        // Nothing can have reached another machine since: that would take input
        // or a command start, either of which closes the window. The verified
        // report already carried the directory, and 133;A owns the prompt. See
        // issue 13117.
        DLog(@"Ignoring tokenless OSC 7 %@ in the same prompt as a verified report", URLString);
        return;
    }

    // Resolve once and thread it into both normalize and setHost (lastRemoteHost is
    // cache-backed and can rescan the interval tree).
    id<VT100RemoteHostReading> lastRemoteHost = [self lastRemoteHost];
    [self normalizeOSC7Host:&host user:&user machineLocality:machineLocality lastRemoteHost:lastRemoteHost];

    __weak __typeof(self) weakSelf = self;
    void (^completion)(void) = ^{
        [weakSelf setPathFromURL:path
            fromShellIntegration:fromShellIntegration
               verifiedLocalhost:machineLocality == VT100RemoteHostLocalityLocalhost];
    };
    if (host.length > 0 || user != nil || machineLocality != VT100RemoteHostLocalityUnknown) {
        [self setHost:host
                 user:user
    viaSSHIntegration:NO
      machineLocality:machineLocality
       lastRemoteHost:lastRemoteHost
           completion:completion];
    } else {
        completion();
    }
}

// Applies OSC 7's two carry-forward rules, in the order they depend on: the user
// rule reads the reported host, so it must run before the host rule may replace it
// with nil. On return nil means "carry the previous value forward" and @"" means
// "record no value" - the distinction -setHost: makes with `if (!user)`.
- (void)normalizeOSC7Host:(NSString *__autoreleasing *)hostPtr
                     user:(NSString *__autoreleasing *)userPtr
          machineLocality:(VT100RemoteHostLocality)machineLocality
           lastRemoteHost:(id<VT100RemoteHostReading>)lastRemoteHost {
    NSString *host = *hostPtr;
    NSString *user = *userPtr;

    // Inherit an omitted username only from the SAME host (fish's built-in
    // file://host/path drops the user) or from a hostless, pure-path report. A
    // report for a DIFFERENT host (VTE-style file://remotebox/path after
    // `ssh remotebox`) must not inherit ours, or the remote host mark would be
    // labeled with the local user.
    if (user.length == 0) {
        if (host.length == 0 ||
            [host caseInsensitiveCompare:lastRemoteHost.hostname ?: @""] == NSOrderedSame) {
            user = nil;
        } else {
            user = @"";
        }
    }

    // NSURLComponents.host is @"" (not nil) for both "no authority" (file:///path)
    // and "empty authority" (file://@/path). With a verdict, that @"" would reach
    // -setHost: as a *provided* hostname and overwrite the known one, so carry it
    // forward instead. Without a verdict, leave it as @"" so the hostname compare
    // still forces Remote.
    if (host.length == 0 && machineLocality != VT100RemoteHostLocalityUnknown) {
        host = nil;
    }

    *hostPtr = host;
    *userPtr = user;
}

// OSC 7 arrived while AcceptOSC7 is off. A machineID token marks it as iTerm2's
// own shell integration, which reports location via OSC 7 instead of the
// proprietary RemoteHost/CurrentDir codes, so if we've never seen those codes this
// session the setting is silently breaking shell integration.
- (void)warnOSC7DisabledIfNeededForMachineID:(NSString *)machineID {
    if (machineID.length == 0 || _sawProprietaryLocationCode || _queuedOSC7DisabledWarning) {
        return;
    }
    _queuedOSC7DisabledWarning = YES;
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        // Re-check and spend the process-wide one-shot here, at presentation time:
        // the setting may have been turned back on since this was queued, and the
        // token must not be spent on a warning that then gets dropped. The
        // delegate's only job is to present.
        if ([iTermAdvancedSettingsModel acceptOSC7]) {
            return;
        }
        if (![VT100ScreenMutableState consumeOSC7DisabledWarning]) {
            return;
        }
        [delegate screenDidReceiveOSC7WhileDisabled];
    } name:@"warn OSC 7 disabled"];
}

- (void)setPathFromURL:(NSString *)path
  fromShellIntegration:(BOOL)fromShellIntegration
     verifiedLocalhost:(BOOL)verifiedLocalhost {
    if (path.length == 0) {
        // A pathless OSC 7 (file://user@host, or a peer that dropped the path)
        // carries no directory. Don't fall into currentDirectoryDidChangeTo:'s
        // empty-dir branch, which polls the local child process for its cwd: over
        // a plain ssh remote that records the LOCAL directory against the remote
        // host. Leave the working directory unchanged instead.
        return;
    }
    __weak __typeof(self) weakSelf = self;
    [self currentDirectoryDidChangeTo:path verifiedLocalhost:verifiedLocalhost completion:^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        if (fromShellIntegration) {
            // 133;A owns the prompt mark, the line-style newline injection, and the
            // auto-composer placement, so a first-party OSC 7 must stay a pure
            // location report; establishing the prompt here too would inject a
            // redundant newline and re-reveal the composer for every OSC 7.
            return;
        }
        [strongSelf insertNewlinesBeforeAddingPromptMarkAfterPrompt:YES];
        [strongSelf setPromptStartLine:strongSelf.numberOfScrollbackLines + strongSelf.cursorY - 1
                     detectedByTrigger:NO
                                   aid:nil];
    }];
}

- (void)commandWasAborted {
    id<VT100ScreenMarkReading> screenMark = [self lastPromptMark];
    BOOL hadMark = NO;
    iTermCommandOutput *output = nil;
    NSString *command = nil;
    if (screenMark) {
        hadMark = YES;
        output = [self commandOutputForMark:screenMark];
        command = [[[self contentInRange:screenMark.commandRange] mapWithBlock:^id _Nullable(ScreenCharArray * _Nonnull sca) {
            return sca.stringValue;
        }] componentsJoinedByString:@"\n"];

        DLog(@"Removing last command mark %@", screenMark);
        const int relativeLine = [self coordRangeForInterval:screenMark.entry.interval].start.y;
        const NSInteger line = relativeLine + self.cumulativeScrollbackOverflow;
        [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver>  _Nonnull observer) {
            [observer intervalTreeDidRemoveObjectOfType:iTermIntervalTreeObjectTypeForObject(screenMark)
                                                 onLine:line];
        } name:@"command was aborted 1"];
        DLog(@"Command was aborted. Remove %@", screenMark);
        // The hook drops the mark from the mark cache, the last command mark caches, and the aid
        // registry, as for every other permanent removal.
        [self willRemoveScreenMarksFromIntervalTree:@[ (VT100ScreenMark *)screenMark ]];
        [self.mutableIntervalTree removeObject:(VT100ScreenMark *)screenMark];
        [self.mutableSavedIntervalTree removeObject:(VT100ScreenMark *)screenMark];
    }
    [self invalidateCommandStartCoordWithoutSideEffects];
    [self didUpdatePromptLocation];
    [self commandDidEndWithRange:VT100GridCoordRangeMake(-1, -1, -1, -1)];
    if (hadMark) {
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenCommandDidAbortWithOutput:output
                                              command:command
                                                 mark:screenMark];
        } name:@"command was aborted 2"];
    }
    [self pruneAidRegistry];
}

- (void)commandDidStartAtScreenCoord:(VT100GridCoord)coord {
    [self commandDidStartAt:VT100GridAbsCoordMake(coord.x,
                                                  coord.y + self.numberOfScrollbackLines + self.cumulativeScrollbackOverflow)];
}

- (void)commandDidStartAt:(VT100GridAbsCoord)coord {
    [self setCoordinateOfCommandStart:coord];
}

// End of command prompt, will start accepting command to run as the user types at the prompt.
- (void)commandDidStart {
    VT100GridCoord coord = self.currentGrid.cursor;
    [self promptEndedAndCommandStartedAt:coord shortCircuitDups:YES];
}

- (void)didSendCommand {
    DLog(@"didSendCommand (trigger-detected prompt path)");
    [self commandDidEnd];
}

- (void)inputWasWrittenToTask {
    [self closeVerifiedOSC7Window];
}

- (BOOL)verifiedOSC7WindowIsOpen {
    return atomic_load(&_verifiedOSC7WindowOpen);
}

- (void)closeVerifiedOSC7Window {
    atomic_store(&_verifiedOSC7WindowOpen, false);
}

// FTCS B
- (void)promptEndedAndCommandStartedAt:(VT100GridCoord)commandStartLocation
                      shortCircuitDups:(BOOL)shortCircuitDups {
    DLog(@"FinalTerm: terminalCommandDidStart");

    VT100GridAbsCoordRange promptRange = VT100GridAbsCoordRangeMake(self.currentPromptRange.start.x,
                                                                    self.currentPromptRange.start.y,
                                                                    commandStartLocation.x,
                                                                    commandStartLocation.y + self.numberOfScrollbackLines + self.cumulativeScrollbackOverflow);
    DLog(@"Prompt range is %@", VT100GridAbsCoordRangeDescription(promptRange));
    // The range's end is inclusive, so this many rows end at end.y.
    const int maxPromptLines = 4;
    if (promptRange.end.y - promptRange.start.y + 1 > maxPromptLines) {
        DLog(@"Reduce to last %d lines", maxPromptLines);
        promptRange.start.y = promptRange.end.y - maxPromptLines + 1;
        promptRange.start.x = 0;
    }
    if (shortCircuitDups &&
        VT100GridAbsCoordRangeEquals(self.currentPromptRange, promptRange)) {
        // See note in promptDidStartAt:wasInCommand:detectedByTrigger:.
        DLog(@"Re-setting end-of-prompt. Short circuit.");
        return;
    }
    NSArray<ScreenCharArray *> *promptText = [[self contentInRange:promptRange] filteredArrayUsingBlock:^BOOL(ScreenCharArray *sca) {
        return [[sca.stringValue it_stringByTrimmingTrailingWhitespace] length] > 0;
    }];
    self.currentPromptRange = promptRange;
    [self commandDidStartAtScreenCoord:commandStartLocation];
    const int line = self.numberOfScrollbackLines + commandStartLocation.y;
    id<VT100ScreenMarkReading> mark = [[self updatePromptMarkRangesForPromptEndingOnLine:line
                                                                              promptText:promptText] doppelganger];
    [_promptStateMachine didCapturePrompt:promptText];
    [self addMarksForPathsInRange:promptRange];
    // Capture what the delegate reports about the prompt now: the main thread's copy of the command
    // range, cursor and directory marks may be from before this prompt.
    NSString *command = [self currentCommandText];
    const VT100GridAbsCoord cursor = VT100GridAbsCoordMake(self.currentGrid.cursor.x, [self absLineOfCursor]);
    NSString *workingDirectory = [self workingDirectoryOnLine:promptRange.end.y - self.cumulativeScrollbackOverflow];
    const NSStringEncoding encoding = self.terminal.encoding;
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenPromptDidEndWithMark:mark
                                     command:command
                                      cursor:cursor
                            workingDirectory:workingDirectory
                                    encoding:encoding];
    } name:@"prompt ended and command started"];
}

- (void)addMarksForPathsInRange:(VT100GridAbsCoordRange)absRange {
    iTermTextExtractor *extractor = [[iTermTextExtractor alloc] initWithDataSource:self];
    const long long offset = self.totalScrollbackOverflow;
    const VT100GridCoordRange range = VT100GridCoordRangeFromAbsCoordRange(absRange, offset);
    if (range.end.y - range.start.y > 5) {
        DLog(@"Range is too long: %@ (%@)", VT100GridAbsCoordRangeDescription(absRange), VT100GridCoordRangeDescription(range));
        return;
    }
    iTermPathSniffer *sniffer = [[iTermPathSniffer alloc] initWithExtractor:extractor
                                                                      range:range
                                                                 remoteHost:self.lastRemoteHost
                                                                     offset:offset
                                                                        pwd:self.currentWorkingDirectory
                                                                      width:self.width
                                                                      queue:_queue];
    sniffer.delegate = self;
    [sniffer sniff];
    if (sniffer.hasSideEffects) {
        [sniffer executeSideEffectsWithStatter:self];
    }
}

- (NSArray<ScreenCharArray *> *)contentInRange:(VT100GridAbsCoordRange)range {
    NSMutableArray<ScreenCharArray *> *result = [NSMutableArray array];
    const long long offset = self.cumulativeScrollbackOverflow;
    for (long long y = range.start.y; y <= range.end.y; y++) {
        if (y < offset) {
            continue;
        }
        ScreenCharArray *sca = [self screenCharArrayForLine:y - offset];
        [sca makeSafe];
        if (y == range.end.y) {
            sca = [sca screenCharArrayByRemovingLast:sca.length - range.end.x];
        }
        if (y == range.start.y) {
            sca = [sca screenCharArrayByRemovingFirst:range.start.x];
        }

        [result addObject:sca];
    }
    return result;
}

- (id<VT100ScreenMarkReading>)updatePromptMarkRangesForPromptEndingOnLine:(int)line
                                                               promptText:(NSArray<ScreenCharArray *> *)promptText {
    id<VT100ScreenMarkReading> mark = [self lastPromptMark];
    if (!mark) {
        return nil;
    }
    const int x = self.currentGrid.cursor.x;
    const long long y = (long long)line + self.cumulativeScrollbackOverflow;

    [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull obj) {
        VT100ScreenMark *mark = (VT100ScreenMark *)obj;
        mark.promptRange = VT100GridAbsCoordRangeMake(mark.promptRange.start.x,
                                                      mark.promptRange.end.y,
                                                      x,
                                                      y);
        mark.commandRange = VT100GridAbsCoordRangeMake(x, y, x, y);
        mark.promptText = promptText;
    }];
    return mark;
}

- (void)commandDidEnd {
    DLog(@"FinalTerm: terminalCommandDidEnd");
    self.currentPromptRange = VT100GridAbsCoordRangeMake(0, 0, 0, 0);

    [self commandDidEndAtAbsCoord:VT100GridAbsCoordMake(self.currentGrid.cursor.x,
                                                        self.currentGrid.cursor.y + self.numberOfScrollbackLines + self.cumulativeScrollbackOverflow)];
}

- (BOOL)commandDidEndAtAbsCoord:(VT100GridAbsCoord)coord {
    DLog(@"commandDidEndAtAbsCoord self.commandStartCoord.x=%d", self.commandStartCoord.x);
    if (self.commandStartCoord.x != -1) {
        [self didUpdatePromptLocation];
        [self commandDidEndWithRange:self.commandRange];
        [self invalidateCommandStartCoord];
        self.startOfRunningCommandOutput = coord;
        // The command’s output begins here. Nothing has been appended to it yet.
        self.appendedTextSinceCommandExecuted = NO;
        return YES;
    }
    return NO;
}

- (void)composerWillSendCommand:(NSString *)command
                     startingAt:(VT100GridAbsCoord)startAbsCoord {
    [_promptStateMachine willSendCommand];
    id<VT100ScreenMarkReading> mark = self.lastPromptMark;
    if (!mark) {
        return;
    }
    __weak __typeof(self) weakSelf = self;
    // Captured outside the block so the doppelganger, which replays the block
    // later, gets the same start date as the progenitor.
    NSDate *startDate = [NSDate date];
    // Only a prompt whose command start (B) arrived will get a C to end the command. Without one,
    // nothing would clear this until the next prompt.
    self.composerMarkAwaitingCommandEnd = (self.commandStartCoord.x != -1) ? mark : nil;
    [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull obj) {
        VT100ScreenMark *screenMark = [VT100ScreenMark castFrom:obj];
        if (!screenMark) {
            return;
        }
        [weakSelf setCommand:command startingAt:startAbsCoord inMark:screenMark];
        screenMark.startDate = startDate;
    }];
}

// This code path is taken when using the auto-composer.
- (void)setCommand:(NSString *)command
        startingAt:(VT100GridAbsCoord)startAbsCoord
            inMark:(VT100ScreenMark *)screenMark {
    NSString *trimmed = [command stringByTrimmingTrailingCharactersFromCharacterSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    // Auto-composer hands us the user's typed command directly as a
    // string — there's no cell extraction involved, and the auto-composer
    // doesn't go through the PS2 cycle so excludedSubranges aren't a
    // concern. Both fields receive the same value; firstLineOfCommand
    // gets truncated at the first newline for consumers that need a
    // single-line preview.
    NSRange firstNewline = [trimmed rangeOfString:@"\n"];
    NSString *firstLine = (firstNewline.location != NSNotFound)
        ? [trimmed substringToIndex:firstNewline.location]
        : trimmed;
    screenMark.firstLineOfCommand = firstLine;
    screenMark.fullCommand = trimmed;
    const int width = self.width;

    const int len = [self lengthOfStringInCells:command];
    screenMark.commandRange = VT100GridAbsCoordRangeMake(startAbsCoord.x,
                                                         startAbsCoord.y,
                                                         (startAbsCoord.x + len) % width,
                                                         startAbsCoord.y + (startAbsCoord.x + len) / width);
    screenMark.outputStart = VT100GridAbsCoordMake(0, screenMark.commandRange.end.y + 1);
    // If you modify this also update -commandDidEndWithRange:
}

- (int)lengthOfStringInCells:(NSString *)string {
    screen_char_t *buf = iTermCalloc(string.length * 3, sizeof(screen_char_t));
    int len = string.length;
    BOOL dwc = NO;
    StringToScreenChars(string,
                        buf,
                        (screen_char_t){0},
                        (screen_char_t){0},
                        &len,
                        self.config.treatAmbiguousCharsAsDoubleWidth,
                        NULL,
                        &dwc,
                        self.config.normalization,
                        self.config.unicodeVersion,
                        self.terminal.softAlternateScreenMode,
                        self.config.joinCrossCellSpacingMarks,
                        NULL);
    free(buf);
    return len;
}

- (void)didInferEndOfCommand {
    DLog(@"Inferring end of command");
    VT100GridAbsCoord coord;
    coord.x = 0;
    coord.y = (self.currentGrid.cursor.y +
               [self.linebuffer numLinesWithWidth:self.currentGrid.size.width]
               + self.cumulativeScrollbackOverflow);
    if (self.currentGrid.cursorX > 0) {
        // End of command was detected before the newline came in. This is the normal case.
        coord.y += 1;
    }
    if ([self commandDidEndAtAbsCoord:coord]) {
        self.fakePromptDetectedAbsLine = -2;
    } else {
        // Screen didn't think we were in a command.
        self.fakePromptDetectedAbsLine = -1;
    }
}

- (void)setFakePromptDetectedAbsLine:(long long)fakePromptDetectedAbsLine {
    DLog(@"fakePromptDetectedAbsLine <- %@\n%@", @(fakePromptDetectedAbsLine), [NSThread callStackSymbols]);
    [super setFakePromptDetectedAbsLine:fakePromptDetectedAbsLine];
}

// How many lines of the output of the command at `mark` have scrolled out of the buffer. Once the
// output's start has scrolled off, the mark no longer records it, so count from the line after the
// mark, which is where output begins when its start was not recorded.
- (long long)numberOfOutputLinesLostToScrollbackForCommandMark:(id<VT100ScreenMarkReading>)mark {
    const VT100GridAbsCoord outputStart = mark.outputStart;
    Interval *interval = mark.entry.interval;
    if (outputStart.y < 0 && !interval) {
        return 0;
    }
    const long long absStart = outputStart.y >= 0 ? outputStart.y : interval.limit / (self.width + 1) + 1;
    return MAX(0, self.cumulativeScrollbackOverflow - absStart);
}

// Everything the command-exit notification needs about the output of `mark`, captured now. Its
// observers read the output after the side effect that posts it, by which time the main thread's
// copy of the screen may be missing the last of the output or have scrolled the start of it off.
// Only the last iTermCommandOutput.maxLines lines of the output are copied, since this runs for
// every command that ends. Returns nil unless something consumes the session's output, asked of
// iTermCommandOutput now so a consumer that came or went since the last sync counts.
- (iTermCommandOutput *)commandOutputForMark:(id<VT100ScreenMarkReading>)mark {
    if (!mark || ![iTermCommandOutput hasConsumersForSessionReferences:[self commandOutputConsumerReferences]]) {
        return nil;
    }
    const VT100GridRange lineRange = [self lineRangeOfOutputForCoordRange:[self rangeOfOutputForCommandMark:mark]];
    const int location = lineRange.location;
    int end = MIN(location + lineRange.length, self.numberOfLines);
    // There is no next prompt yet, so the range runs through the line the cursor is on, which is
    // empty when the output ended with a newline. Only lines holding output count toward the cap
    // and the omitted count, or output of exactly the cap's length would lose its first line. The
    // scan stops after the cap's worth of lines so that output ending in a long run of blank lines
    // costs no more than the capture itself; the blank lines left are then kept as output.
    const int lowestEnd = MAX(location, end - iTermCommandOutput.maxLines);
    while (end > lowestEnd && [self screenCharArrayForLine:end - 1].lengthExcludingTrailingWhitespaceAndNulls == 0) {
        end--;
    }
    const int firstLine = MAX(location, end - iTermCommandOutput.maxLines);
    NSMutableArray<ScreenCharArray *> *lines = [NSMutableArray array];
    for (int y = firstLine; y < end; y++) {
        [lines addObject:[[self screenCharArrayForLine:y] copy]];
    }
    const int line = [self lineNumberRangeOfInterval:mark.entry.interval].location;
    // The line range starts at the top of the buffer when the output's start has scrolled out of
    // it, so count the lines lost that way too.
    const long long droppedLineCount = (firstLine - location) + [self numberOfOutputLinesLostToScrollbackForCommandMark:mark];
    return [[iTermCommandOutput alloc] initWithLines:lines
                                           startLine:firstLine
                                    droppedLineCount:(int)MIN(droppedLineCount, INT_MAX)
                                               width:self.width
                                            overflow:self.cumulativeScrollbackOverflow
                                          remoteHost:[[self remoteHostOnLine:line] doppelganger]
                                    workingDirectory:[self workingDirectoryOnLine:line]];
}

// The references a consumer of this session's command output may register under (see
// iTermSessionReferenceKeys): the guid and the stable ID, when the configuration has them.
- (NSArray<NSString *> *)commandOutputConsumerReferences {
    // Before the first sync loads the configuration there is no guid and nothing to match. An empty
    // string would match a consumer registered under an empty guid and capture for every such session.
    NSMutableArray<NSString *> *references = [NSMutableArray array];
    if (self.config.sessionGuid) {
        [references addObject:self.config.sessionGuid];
    }
    if (self.config.stableID) {
        [references addObject:self.config.stableID];
    }
    return references;
}

// The main thread's copy of this cache is otherwise refreshed only by a sync, so side effects drained
// before the next sync would see the previous command's mark (for example, the Captured Output tool
// reloading after a Capture Output trigger or ClearCapturedOutput). Update it in order with the
// interval tree changes that precede it in the side effect queue: a mark's doppelganger is added to
// the main thread's tree by a side effect queued when the mark was added, so by the time this one
// runs the main thread's tree has it and rangeOfOutputForCommandMark: and the like work on it.
//
// A sync before the side effect runs may already have copied a newer value, so the update is
// skipped unless the main thread's generation is older. Clearing queues an update too (a nil
// doppelganger): when a command is aborted its mark is removed and the cache cleared, and without
// the clearing update the one queued when the mark was set would run after the removal and
// install a mark that is no longer in the tree. The lazy search in the getter fills the cache
// without coming through here, so it queues nothing; the next sync copies what it found.
- (void)setLastCommandMark:(id<VT100ScreenMarkReading>)lastCommandMark {
    const BOOL changed = (lastCommandMark != self.cachedLastCommandMark);
    [super setLastCommandMark:lastCommandMark];
    if (!changed) {
        return;
    }
    const NSUInteger generation = self.lastCommandMarkGeneration + 1;
    self.lastCommandMarkGeneration = generation;
    id<VT100ScreenMarkReading> doppelganger = [lastCommandMark doppelganger];
    __weak __typeof(self) weakSelf = self;
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        VT100ScreenState *mainThreadCopy = weakSelf.mainThreadCopy;
        if (mainThreadCopy.lastCommandMarkGeneration >= generation) {
            return;
        }
        mainThreadCopy.lastCommandMarkGeneration = generation;
        mainThreadCopy.lastCommandMark = doppelganger;
    } name:@"update main thread last command mark"];
}

// `marks` are about to leave the interval tree. Only a removal of the cached mark changes which
// command mark is last, so the caches are cleared only then: clearing on every removal would make
// the next -lastCommandMark (called on every OSC 133 prompt) walk the whole tree again, which under
// a redraw firehose that churns marks every frame made every prompt pay for a full walk (issue
// 12992). Compare against the raw caches, not -lastCommandMark, so the test itself doesn't walk.
//
// Each thread's cache is filled lazily and on its own by the getter, so the main thread's may hold
// a mark this thread's never did: for instance after this thread's cache was cleared and before
// anything here read it, while a main-thread feature looked the mark up. So compare on each
// thread: against this thread's cache here, and against the main thread's in a side effect. Either
// way the main thread forgets the mark before the next sync, so side effects drained before then
// don't see a mark that is no longer in the tree. The side effect is queued only for marks the
// getter would cache, those with a command, so removals of other marks cost nothing extra.
- (void)lastCommandMarkCacheWillRemoveMarks:(NSArray<VT100ScreenMark *> *)marks {
    id<VT100ScreenMarkReading> cachedHere = self.cachedLastCommandMark;
    if (cachedHere && [marks containsObject:(VT100ScreenMark *)cachedHere]) {
        // Clears here and, through the generation-guarded update this queues, on the main thread.
        self.lastCommandMark = nil;
        return;
    }
    NSArray<id<VT100ScreenMarkReading>> *doppelgangers = [marks mapWithBlock:^id _Nullable(VT100ScreenMark * _Nonnull mark) {
        return mark.firstLineOfCommand ? mark.doppelganger : nil;
    }];
    if (doppelgangers.count == 0) {
        return;
    }
    __weak __typeof(self) weakSelf = self;
    [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
        VT100ScreenState *mainThreadCopy = weakSelf.mainThreadCopy;
        id<VT100ScreenMarkReading> cached = mainThreadCopy.cachedLastCommandMark;
        if (cached && [doppelgangers containsObject:cached]) {
            mainThreadCopy.lastCommandMark = nil;
        }
    } name:@"forget removed last command mark"];
}

- (void)incrementClearCountForCommandMark:(id<VT100ScreenMarkReading>)mark {
    if (![self.intervalTree containsObject:mark]) {
        return;
    }
    [self.mutableIntervalTree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull obj) {
        VT100ScreenMark *mark = (VT100ScreenMark *)obj;
        [mark incrementClearCount];
    }];
}

- (void)setState:(BOOL)state
ofCapturedOutput:(id<CapturedOutputReading>)capturedOutput
          inMark:(id<VT100ScreenMarkReading>)mark {
    iTermEventuallyConsistentIntervalTree *tree = nil;
    if ([self.mutableIntervalTree containsObject:mark]) {
        tree = self.mutableIntervalTree;
    } else if ([self.mutableSavedIntervalTree containsObject:mark]) {
        tree = self.mutableSavedIntervalTree;
    } else {
        DLog(@"Mark %@ is not in a tree; not setting state of %@", mark, capturedOutput);
        return;
    }
    // The block runs on the progenitor, which holds progenitor captured outputs, and later on the
    // doppelganger, which holds their doppelgangers.
    [tree mutateObject:mark block:^(id<IntervalTreeObject> _Nonnull obj) {
        VT100ScreenMark *mutableMark = (VT100ScreenMark *)obj;
        for (CapturedOutput *candidate in mutableMark.capturedOutput) {
            const BOOL matches = candidate.isDoppelganger ? candidate == capturedOutput : candidate.doppelganger == capturedOutput;
            if (matches) {
                candidate.state = state;
            }
        }
    }];
}

- (void)pauseAtNextPrompt:(void (^)(void))paused {
    _nextPromptBlock = [paused copy];
}

#pragma mark - Annotations

- (id<PTYAnnotationReading>)addNoteWithText:(NSString *)text inAbsoluteRange:(VT100GridAbsCoordRange)absRange {
    VT100GridCoordRange range = VT100GridCoordRangeFromAbsCoordRange(absRange,
                                                                     self.cumulativeScrollbackOverflow);
    if (range.start.x < 0) {
        return nil;
    }
    PTYAnnotation *annotation = [[PTYAnnotation alloc] init];
    annotation.stringValue = text;
    [self addAnnotation:annotation inRange:range focus:NO visible:YES];
    return annotation;
}


- (void)removeAnnotation:(PTYAnnotation *)annotation {
    if ([self.intervalTree containsObject:annotation]) {
        self.lastCommandMark = nil;
        DLog(@"removeannotation %@", annotation);
        const BOOL removed = [self removeObjectFromIntervalTree:annotation];
        assert(removed);
    } else if ([self.savedIntervalTree containsObject:annotation]) {
        self.lastCommandMark = nil;
        const BOOL removed = [self.mutableSavedIntervalTree removeObject:(PTYAnnotation *)annotation];
        assert(removed);
    }
    [self setNeedsRedraw];
}

- (void)addAnnotation:(PTYAnnotation *)annotation
              inRange:(VT100GridCoordRange)range
                focus:(BOOL)focus
              visible:(BOOL)visible {
    annotation.delegate = self;
    DLog(@"addAnnotation:inRange:focus:");
    [self.mutableIntervalTree addObject:annotation withInterval:[self intervalForGridCoordRange:range]];
    [self.currentGrid markAllCharsDirty:YES updateTimestamps:NO];
    id<PTYAnnotationReading> doppelganger = annotation.doppelganger;
    const long long line = range.start.y + self.cumulativeScrollbackOverflow;
    [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver>  _Nonnull observer) {
        [observer intervalTreeDidAddObjectOfType:iTermIntervalTreeObjectTypeAnnotation
                                          onLine:line];
    } name:@"add annotation 1"];
    // Because -refresh gets called.
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate,
                                         iTermTokenExecutorUnpauser * _Nonnull unpauser) {
        [delegate screenDidAddNote:doppelganger focus:focus visible:visible];
        [unpauser unpause];
    } name:@"add annotation 2"];
}

- (void)setStringValueOfAnnotation:(id<PTYAnnotationReading>)annotation to:(NSString *)stringValue {
    DLog(@"Set progenitor %@ to %@", annotation, stringValue);
    if (!annotation) {
        return;
    }
    [self.mutableIntervalTree mutateObject:annotation block:^(id<IntervalTreeObject> _Nonnull obj) {
        PTYAnnotation *mutableAnnotation = (PTYAnnotation *)obj;
        DLog(@"%@.stringValue=%@", mutableAnnotation, stringValue);
        [mutableAnnotation setStringValueWithoutSideEffects:stringValue];
    }];
}

#pragma mark - Portholes

// Unfold
- (void)replaceMark:(iTermMark *)mark
          withLines:(NSArray<ScreenCharArray *> *)lines
          savedITOs:(NSArray<iTermSavedIntervalTreeObject *> *)savedITOs {
    VT100GridAbsCoordRange range = [self absCoordRangeForInterval:mark.entry.interval];
    if (range.end.y < self.totalScrollbackOverflow) {
        // Nothing to do - it has already scrolled off to the great beyond.
        return;
    }
    DLog(@"Unfold");
    DLog(@"Before unfold:");
    DLog(@"%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);
    NSArray<ScreenCharArray *> *trimmed = lines;
    if (range.start.y <= self.totalScrollbackOverflow) {
        range.start.y = self.totalScrollbackOverflow;
    }
    VT100ScreenMark *commandMark = [VT100ScreenMark castFrom:self.mutableMarkCache[range.start.y]];
    Interval *commandMarkInterval = [commandMark.entry.interval copy];
    if (commandMark) {
        [self.mutableIntervalTree removeObject:commandMark];
    }

    LineBuffer *lb = [[LineBuffer alloc] init];
    [trimmed enumerateObjectsUsingBlock:^(ScreenCharArray *sca, NSUInteger idx, BOOL * _Nonnull stop) {
        [lb appendScreenCharArray:sca width:self.width];
    }];
    const int numLines = [lb numLinesWithWidth:self.width];
    NSArray<ScreenCharArray *> *reflowed = [[NSArray sequenceWithRange:NSMakeRange(0, numLines)] mapWithBlock:^id _Nullable(NSNumber *n) {
        const int line = n.intValue;
        return [lb screenCharArrayForLine:line width:self.width paddedTo:self.width eligibleForDWC:NO];
    }];

    const iTermLinesShiftedReason reason = [PortholeMark castFrom:mark] ? iTermLinesShiftedReasonPortholeRemoved : iTermLinesShiftedReasonUnfold;
    [self replaceRange:range
            withLines:reflowed
            removedIntervalTreeObjects:nil
            removedLines:nil
            markProvider:^id<iTermWidthSavingMark> _Nullable{
        // Return the progenitor. The mutation-thread linesShifted post site uses
        // this directly (so mutation-pool RCs land on the progenitor, whose
        // `entry` is safe to read on the mutation thread). The main-thread
        // side-effect path inside replaceRange:withLines:... flips to
        // `.doppelganger` before posting on the main thread.
        return (id<iTermWidthSavingMark>)mark;
    }
            reason:reason];
    if (mark.entry) {
        // Not sure how you could get here since the previous method should have removed it, but
        // better to be safe.
        [self.mutableIntervalTree removeObject:mark];
    }
    [self addSavedIntervalTreeObjects:savedITOs baseLine:range.start.y];
    // Put back the kitty image placements that were on the lines this mark replaced. Replacing
    // the mark's own line with the restored lines also took off the placements put on that line
    // while the lines were replaced; they go back on the same line, now the first restored one.
    NSArray<NSObject *> *takenFromMarkLine = _kittyPlacementsTakenByLastReplacement;
    _kittyPlacementsTakenByLastReplacement = nil;
    id<iTermWidthSavingMark> savingMark = [mark conformsToProtocol:@protocol(iTermWidthSavingMark)] ? (id<iTermWidthSavingMark>)mark : nil;
    NSArray<NSObject *> *savedSets = [savingMark.kittySavedPlacements ?: @[] arrayByAddingObjectsFromArray:takenFromMarkLine ?: @[]];
    for (NSObject *saved in savedSets) {
        for (iTermKittyImageController *store in @[ _primaryKittyImageController, _alternateKittyImageController ]) {
            [store restoreSavedPlacements:saved atLine:range.start.y];
        }
    }
    savingMark.kittySavedPlacements = nil;

    // Re-show any porthole views that were hidden when this region was folded.
    // See the matching -intervalTreeDidHideObject: site in -reallyReplaceRange:.
    for (iTermSavedIntervalTreeObject *saved in savedITOs) {
        id<IntervalTreeObject> obj = saved.object;
        if (iTermIntervalTreeObjectTypeForObject(obj) != iTermIntervalTreeObjectTypePorthole) {
            continue;
        }
        if (!obj.entry.interval) {
            // Wasn't actually re-added (e.g. it had scrolled into the dustbin).
            continue;
        }
        id<IntervalTreeImmutableObject> doppelganger = obj.doppelganger;
        const long long line = [self absCoordRangeForInterval:obj.entry.interval].start.y;
        [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver> _Nonnull observer) {
            [observer intervalTreeDidUnhideObject:doppelganger
                                           ofType:iTermIntervalTreeObjectTypePorthole
                                           onLine:line];
        } name:@"unfold: unhide porthole"];
    }

    if (commandMark && commandMarkInterval) {
        DLog(@"Add command mark %@ back at %@", commandMark, VT100GridAbsCoordRangeDescription([self absCoordRangeForInterval:commandMarkInterval]));
        [self.mutableIntervalTree addObject:commandMark withInterval:commandMarkInterval];
    }

    if (!self.config.unlimitedScrollback) {
        [self incrementOverflowBy:[self.linebuffer dropExcessLinesWithWidth:self.width]];
    }
    if (self.config.useLineStyleMarks) {
        [self movePromptUnderComposerIfNeeded];
    }

    DLog(@"After unfold:");
    DLog(@"%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);
}

// The Fold trigger folds here. It declines while an app owns the alternate screen: its lines are
// not scrollback and the fold would tear up what the app drew. Folds made from the text view (a
// block, a selection, or a command) go through PTYTextView's fold(range:) instead and do not check.
- (void)foldAbsLineRange:(NSRange)range {
    if (self.terminalSoftAlternateScreenMode) {
        DLog(@"Declining to fold in alternate screen mode");
        return;
    }
    const long long overflow = self.cumulativeScrollbackOverflow;
    if (NSMaxRange(range) < overflow) {
        return;
    }
    const int start = range.location > overflow ? range.location - overflow : 0;
    [self replaceRange:VT100GridAbsCoordRangeMake(0, range.location, self.width, NSMaxRange(range))
             withLines:@[ [self screenCharArrayForLine:start] ]
          promptLength:0
            blockMarks:[self blockMarkDictionaryOnLine:start + overflow]];
}

- (BOOL)removeFoldsInRange:(NSRange)foldRange {
    NSArray<iTermFoldMark *> *foldMarks = [self foldMarksInRange:foldRange max:NSUIntegerMax];
    [foldMarks enumerateObjectsUsingBlock:^(iTermFoldMark *mark, NSUInteger idx, BOOL * _Nonnull stop) {
        [self unfoldMark:mark];
    }];
    [self setNeedsRedraw];
    return foldMarks.count > 0;
}

- (void)unfoldMark:(iTermFoldMark *)mark {
    [self replaceMark:mark
            withLines:mark.savedLines ?: @[]
            savedITOs:mark.savedITOs];
    _foldCacheDirty = YES;
    [self reloadMarkCache];
    [self setNeedsRedraw];
}

// See _bottommostFoldAbsLine in VT100ScreenMutableState+Private.h. Cold path, called lazily from the
// cursor-positioning check when _foldCacheDirty is set; the hot check otherwise just reads the value.
// Scans the WHOLE buffer (grid + history), not just the grid, so the cached line survives a fold
// scrolling into history and is still correct if it later scrolls back into the grid.
- (void)recomputeBottommostFoldAbsLine {
    NSArray<iTermFoldMark *> *folds = [self foldMarksInRange:NSMakeRange(self.cumulativeScrollbackOverflow,
                                                                         self.numberOfLines)
                                                         max:NSUIntegerMax];
    long long maxAbs = -1;
    for (iTermFoldMark *fold in folds) {
        maxAbs = MAX(maxAbs, [self absCoordRangeForInterval:fold.entry.interval].start.y);
    }
    _bottommostFoldAbsLine = maxAbs;
}

// Performs a fold operation
- (void)replaceRange:(VT100GridAbsCoordRange)absRange
            withLine:(ScreenCharArray *)line
        promptLength:(NSInteger)promptLength {
    [self replaceRange:absRange
             withLines:@[line]
          promptLength:promptLength
            blockMarks:nil];
}

- (NSSet<NSNumber *> *)imageCodesUsedInAbsRange:(VT100GridAbsCoordRange)absRange {
    const VT100GridCoordRange range = VT100GridCoordRangeFromAbsCoordRange(absRange, self.cumulativeScrollbackOverflow);
    VT100GridRange gridRange = VT100GridRangeMake(range.start.y, range.end.y - range.start.y + 1);

    NSArray<id<iTermFoldMarkReading>> *foldMarks = [self foldMarksInRange:gridRange];

    // Image marks occur below the image so search one extra line.
    gridRange.length += 1;
    NSArray<id<iTermImageMarkReading>> *imageMarks = [self imageMarksInRange:gridRange];

    NSSet<NSNumber *> *imageMarkCodes = [NSSet setWithArray:[imageMarks mapWithBlock:^id(id<iTermImageMarkReading> imageMark) {
        return imageMark.imageCode;
    }]];
    NSSet<NSNumber *> *foldedImageCodes = [NSSet setWithArray:[foldMarks flatMapWithBlock:^id(id<iTermFoldMarkReading> foldMark) {
        return [foldMark imageCodes].allObjects;
    }]];
    return [imageMarkCodes setByAddingObjectsFromSet:foldedImageCodes];
}

- (void)replaceRange:(VT100GridAbsCoordRange)absRange
           withLines:(NSArray<ScreenCharArray *> *)lines
        promptLength:(NSInteger)promptLength
          blockMarks:(NSDictionary<NSString *, iTermRange *> *)blockMarks {
    DLog(@"replaceRange:withLine: (fold)");
    NSArray<iTermSavedIntervalTreeObject *> *savedITOs = nil;
    NSArray<ScreenCharArray *> *savedLines = nil;
    NSSet<NSNumber *> *imageCodes = [self imageCodesUsedInAbsRange:absRange];
    __block iTermFoldMark *createdFoldMark = nil;
    __block void (^deferredPost)(void) = nil;
    const VT100GridAbsCoordRange markRange = [self replaceRange:absRange
                                                      withLines:lines
                                     removedIntervalTreeObjects:&savedITOs
                                                   removedLines:&savedLines
                                                   markProvider:^id<iTermWidthSavingMark> _Nullable{
        // Return the progenitor. See the matching note in unfoldMark:.
        return (id<iTermWidthSavingMark>)createdFoldMark;
    }
                                                         reason:iTermLinesShiftedReasonFold
                                                deferredPostOut:&deferredPost];
    if (!VT100GridAbsCoordRangeIsValid(markRange)) {
        _kittyPlacementsTakenByLastReplacement = nil;
        if (deferredPost) {
            // Fire the notification anyway so any RC observers can react;
            // markProvider will return nil but the shift-up branch is still
            // meaningful for coords below the (zero-delta) range.
            deferredPost();
        }
        return;
    }

    [blockMarks enumerateKeysAndObjectsUsingBlock:^(NSString * _Nonnull key, iTermRange *range, BOOL * _Nonnull stop) {
        iTermBlockMark *blockMark = (iTermBlockMark *)[self blockMarkWithID:key];
        if (blockMark) {
            return;
        } else {
            blockMark = [[iTermBlockMark alloc] init];
            blockMark.blockID = key;
        }
        const VT100GridAbsCoordRange absCoordRange =
        VT100GridAbsCoordRangeMake(0,
                                   range.location + absRange.start.y,
                                   self.width - 1,
                                   range.max - 1 + absRange.start.y);
        Interval *interval = [self intervalForGridAbsCoordRange:absCoordRange];
        [self.mutableIntervalTree addObject:blockMark withInterval:interval];
        self.blockStartAbsLine[key] = @(absCoordRange.start.y);
    }];
    if (promptLength >= 0) {
        Interval *interval = [self intervalForGridAbsCoordRange:markRange];
        iTermFoldMark *mark = [[iTermFoldMark alloc] initWithLines:savedLines
                                                         savedITOs:savedITOs
                                                      promptLength:promptLength
                                                        imageCodes:imageCodes
                                                             width:self.width];
        [self keepKittyPlacementsWithMark:mark];
        [self.mutableIntervalTree addObject:mark withInterval:interval];
        createdFoldMark = mark;
        _foldCacheDirty = YES;
    }
    // Without a fold mark (no prompt length) nothing keeps the placements taken off the lines.
    _kittyPlacementsTakenByLastReplacement = nil;
    // Fire the mutation-thread linesShifted notification now that
    // createdFoldMark is assigned. Without this, RCs whose coord lands
    // inside the folded range never see the FoldMark on the progenitor
    // side (the doppelganger gets a separate main-thread repost from
    // PTYSession that carries the doppelganger mark).
    if (deferredPost) {
        deferredPost();
    }
    if (self.config.useLineStyleMarks) {
        [self movePromptUnderComposerIfNeeded];
    }
    [self setNeedsRedraw];
}

// Gives `mark` the kitty image placements that the replacement just made took off the replaced
// lines, so that -replaceMark:withLines:savedITOs: can put them back when the lines are restored.
// They are kept in memory only and are not saved with the mark.
- (void)keepKittyPlacementsWithMark:(id<iTermWidthSavingMark>)mark {
    mark.kittySavedPlacements = _kittyPlacementsTakenByLastReplacement;
    _kittyPlacementsTakenByLastReplacement = nil;
}

- (void)addSavedIntervalTreeObjects:(NSArray<iTermSavedIntervalTreeObject *> *)savedITOs
                           baseLine:(long long)baseLine {
    // Re-homing stashed objects into the tree can re-add a VT100RemoteHost mark
    // (e.g. -unfoldMark: restoring a fold that contained the current host, or a
    // porthole-removal replace). The -lastRemoteHost read-path staleness check
    // only notices a *removed* cached mark (entry == nil); it cannot notice a
    // newly re-added mark that should become the answer, so invalidate here just
    // like the moveNotes/removeNotes swap paths do. See issue 12992.
    _lastRemoteHostCacheValid = NO;
    iTermTextExtractor *extractor = [[iTermTextExtractor alloc] initWithDataSource:self];
    [savedITOs enumerateObjectsUsingBlock:^(iTermSavedIntervalTreeObject * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        PTYAnnotation *annotation = [PTYAnnotation castFrom:obj.object];
        const VT100GridAbsCoordRange itoRange = [obj absCoordRangeWithBaseLine:baseLine
                                                                     extractor:extractor];
        DLog(@"Restore ito %@ to %@", obj, VT100GridAbsCoordRangeDescription(itoRange));
        if (annotation) {
            [self addAnnotation:annotation
                        inRange:VT100GridCoordRangeFromAbsCoordRange(itoRange, self.totalScrollbackOverflow) focus:NO visible:NO];
        } else {
            [self.mutableIntervalTree addObject:obj.object
                                   withInterval:[self intervalForGridAbsCoordRange:itoRange]];
        }
    }];
}

- (void)replaceRange:(VT100GridAbsCoordRange)absRange
        withPorthole:(id<Porthole>)porthole
            ofHeight:(int)numLines {
    NSMutableArray<ScreenCharArray *> *lines = [NSMutableArray array];
    for (int i = 0; i < numLines; i++) {
        [lines addObject:[[ScreenCharArray alloc] init]];
    }
    NSArray<iTermSavedIntervalTreeObject *> *savedITOs = nil;
    __block PortholeMark *createdMark = nil;
    __block void (^deferredPost)(void) = nil;
    const VT100GridAbsCoordRange markRange = [self replaceRange:absRange
                                                      withLines:lines
                                     removedIntervalTreeObjects:&savedITOs
                                                   removedLines:nil
                                                   markProvider:^id<iTermWidthSavingMark> _Nullable{
        // Return the progenitor. See the matching note in unfoldMark:.
        return (id<iTermWidthSavingMark>)createdMark;
    }
                                                         reason:iTermLinesShiftedReasonPortholeAdded
                                                deferredPostOut:&deferredPost];
    if (!VT100GridAbsCoordRangeIsValid(markRange)) {
        if (deferredPost) {
            deferredPost();
        }
        return;
    }
    porthole.savedITOs = savedITOs;
    Interval *interval = [self intervalForGridAbsCoordRange:markRange];
    PortholeMark *mark = [[PortholeMark alloc] init:porthole.uniqueIdentifier width:self.width];
    [self keepKittyPlacementsWithMark:mark];
    [self.mutableIntervalTree addObject:mark withInterval:interval];
    createdMark = mark;
    // Now that createdMark is assigned, fire the deferred mutation-thread
    // linesShifted notification with the PortholeMark in userInfo.
    if (deferredPost) {
        deferredPost();
    }
    if (self.config.useLineStyleMarks) {
        [self movePromptUnderComposerIfNeeded];
    }
    [self addSideEffect:^(id<VT100ScreenDelegate> _Nonnull delegate) {
        [delegate screenDidAddPorthole:porthole];
    } name:@"replace range with porthole"];
}

- (void)changeHeightOfMark:(iTermMark *)mark to:(int)newHeight {
    VT100GridAbsCoordRange range = [self absCoordRangeForInterval:mark.entry.interval];
    if (range.end.y < self.totalScrollbackOverflow) {
        return;
    }
    VT100GridAbsCoordRange replacementAbsRange = range;
    range.start.y = MAX(self.totalScrollbackOverflow, range.start.y);
    NSMutableArray<ScreenCharArray *> *lines = [NSMutableArray array];

    for (int i = 0; i < newHeight; i++) {
        [lines addObject:[[ScreenCharArray alloc] init]];
    }
    [self replaceRange:range
            withLines:lines
            removedIntervalTreeObjects:nil
            removedLines:nil
            markProvider:^id<iTermWidthSavingMark> _Nullable{
        // Return the progenitor. See the matching note in unfoldMark:.
        return (id<iTermWidthSavingMark>)mark;
    }
            reason:iTermLinesShiftedReasonPortholeResized];

    // The porthole's own lines held no placements to keep.
    _kittyPlacementsTakenByLastReplacement = nil;
    replacementAbsRange.end.y = replacementAbsRange.start.y + newHeight - 1;
    replacementAbsRange.start.y = MAX(self.totalScrollbackOverflow, replacementAbsRange.start.y);
    Interval *interval = [self intervalForGridAbsCoordRange:replacementAbsRange];

    [self.mutableIntervalTree removeObject:mark];
    [self.mutableIntervalTree addObject:mark
                           withInterval:interval];
    if (self.config.useLineStyleMarks) {
        [self movePromptUnderComposerIfNeeded];
    }
}

- (VT100GridAbsCoordRange)replaceRange:(VT100GridAbsCoordRange)absRange
                             withLines:(NSArray<ScreenCharArray *> *)replacementLines
            removedIntervalTreeObjects:(out NSArray<iTermSavedIntervalTreeObject *> **)removedIntervalTreeObjects
                          removedLines:(out NSArray<ScreenCharArray *> **)removedLines {
    return [self replaceRange:absRange
                    withLines:replacementLines
   removedIntervalTreeObjects:removedIntervalTreeObjects
                 removedLines:removedLines
                 markProvider:nil
                       reason:iTermLinesShiftedReasonPortholeResized];
}

- (VT100GridAbsCoordRange)replaceRange:(VT100GridAbsCoordRange)absRange
                             withLines:(NSArray<ScreenCharArray *> *)replacementLines
            removedIntervalTreeObjects:(out NSArray<iTermSavedIntervalTreeObject *> **)removedIntervalTreeObjects
                          removedLines:(out NSArray<ScreenCharArray *> **)removedLines
                          markProvider:(id<iTermWidthSavingMark> _Nullable (^ _Nullable)(void))markProvider
                                reason:(iTermLinesShiftedReason)reason {
    return [self replaceRange:absRange
                    withLines:replacementLines
   removedIntervalTreeObjects:removedIntervalTreeObjects
                 removedLines:removedLines
                 markProvider:markProvider
                       reason:reason
              deferredPostOut:nil];
}

- (VT100GridAbsCoordRange)replaceRange:(VT100GridAbsCoordRange)absRange
                             withLines:(NSArray<ScreenCharArray *> *)replacementLines
            removedIntervalTreeObjects:(out NSArray<iTermSavedIntervalTreeObject *> **)removedIntervalTreeObjects
                          removedLines:(out NSArray<ScreenCharArray *> **)removedLines
                          markProvider:(id<iTermWidthSavingMark> _Nullable (^ _Nullable)(void))markProvider
                                reason:(iTermLinesShiftedReason)reason
                       deferredPostOut:(out void (^ _Nullable __strong * _Nullable)(void))deferredPostOut {
    __block VT100GridAbsCoordRange result;
    __block NSArray<iTermSavedIntervalTreeObject *> *removedMarks = nil;
    __block NSArray<ScreenCharArray *> *removedSCAs = nil;
    __block void (^localPost)(void) = nil;
    const int height = self.height;
    [self performBlockWithoutTriggers:^{
        // The screen goes into the line buffer and back. What can be new to history afterwards is
        // the replacement lines and the screen lines they push up, which end up at its end.
        [self performBlockAddingImageCodesOnlyInLastLinesOfHistory:^int{
            result = [self reallyReplaceRange:absRange
                                    withLines:replacementLines
                   removedIntervalTreeObjects:&removedMarks
                                 removedLines:&removedSCAs
                                 markProvider:markProvider
                                       reason:reason
                              deferredPostOut:&localPost];
            return height;
        }];
        if (result.start.y >= 0) {
            // Replacement lines that land in history, however far up.
            const long long overflow = self.cumulativeScrollbackOverflow;
            [self addImageCodesInHistoryLines:NSMakeRange(MAX(0, result.start.y - overflow),
                                                          MAX(0, result.end.y - result.start.y + 1))];
        }
    }];
    if (removedIntervalTreeObjects) {
        *removedIntervalTreeObjects = removedMarks;
    }
    if (removedLines) {
        *removedLines = removedSCAs;
    }
    if (deferredPostOut) {
        // Hand the deferred post to the caller; they invoke it after
        // assigning createdFoldMark / createdMark.
        *deferredPostOut = localPost;
    } else if (localPost) {
        // No caller-side mark to defer for: fire immediately.
        localPost();
    }
    return result;
}

- (VT100GridAbsCoordRange)reallyReplaceRange:(VT100GridAbsCoordRange)absRange
                                   withLines:(NSArray<ScreenCharArray *> *)replacementLines
                  removedIntervalTreeObjects:(out NSArray<iTermSavedIntervalTreeObject *> **)removedIntervalTreeObjects
                                removedLines:(out NSArray<ScreenCharArray *> **)removedLines
                                markProvider:(id<iTermWidthSavingMark> _Nullable (^ _Nullable)(void))markProvider
                                      reason:(iTermLinesShiftedReason)reason
                             deferredPostOut:(out void (^ _Nullable __strong * _Nullable)(void))deferredPostOut {
    DLog(@"reallyReplaceRange:%@ withLines:%@", VT100GridAbsCoordRangeDescription(absRange), replacementLines);

    const long long overflow = self.cumulativeScrollbackOverflow;
    const long long numLinesBeforeFolding = [self.linebuffer numLinesWithWidth:self.currentGrid.size.width] + self.height + overflow;
    DLog(@"Buffer size is %@", @(numLinesBeforeFolding));
    if (numLinesBeforeFolding <= 0 || numLinesBeforeFolding <= absRange.start.y) {
        DLog(@"Range not in buffer");
        return VT100GridAbsCoordRangeMake(-1, -1, -1, -1);
    }
    if (absRange.end.y >= numLinesBeforeFolding) {
        DLog(@"Retry with adjusted range");
        VT100GridAbsCoordRange fixed = absRange;
        fixed.end.y = numLinesBeforeFolding - 1;
        return [self reallyReplaceRange:fixed
                              withLines:replacementLines
             removedIntervalTreeObjects:removedIntervalTreeObjects
                           removedLines:removedLines
                           markProvider:markProvider
                                 reason:reason
                        deferredPostOut:deferredPostOut];
    }

    DLog(@"Before replacing range:");
    DLog(@"%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);

    VT100GridCoordRange range = VT100GridCoordRangeFromAbsCoordRange(absRange, self.cumulativeScrollbackOverflow);
    if (range.start.y < 0) {
        // Already scrolled into the dustbin.
        return VT100GridAbsCoordRangeMake(-1, -1, -1, -1);
    }

    // Bring the hidden screen's kitty image store up to date while the screen's top is still the
    // one its placements were last moved for, so that it can be moved with the lines below.
    [self.hiddenKittyImageController catchUpWithScreenTop:self.kittyScreenTopAbsLine];
    _kittyPlacementsTakenByLastReplacement = nil;

    // Saved removed lines. We'll need this later to puplate removedIntervalTreeObjects.
    NSMutableArray<ScreenCharArray *> *removedSCAs = [NSMutableArray array];
    for (int i = range.start.y; i <= range.end.y && i < numLinesBeforeFolding; i++) {
        [removedSCAs addObject:[[self screenCharArrayForLine:i] clone]];
    }
    if (removedLines) {
        *removedLines = removedSCAs;
    }

    // Temporarily remove the command mark at the first line, if any, so we can re-add it later.
    VT100ScreenMark *commandMark = [VT100ScreenMark castFrom:self.mutableMarkCache[absRange.start.y]];
    Interval *commandMarkInterval = [commandMark.entry.interval copy];
    if (commandMark) {
        DLog(@"Temporarily remove command mark %@ at %@", commandMark, VT100GridAbsCoordRangeDescription([self absCoordRangeForInterval:commandMarkInterval]));
        DLog(@"Before removing command mark:\n%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);
        [self.mutableIntervalTree removeObject:commandMark];
        DLog(@"After removing command mark:\n%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);
    }

    // Remove interval tree objects that were entirely within the replaced range.
    NSArray<id<IntervalTreeObject>> *objectsToRemove = [self intervalTreeObjectsContainedEntirelyInAbsRange:absRange];
    if (removedIntervalTreeObjects) {
        *removedIntervalTreeObjects = [iTermSavedIntervalTreeObject fromObjects:objectsToRemove
                                                                      startLine:absRange.start.y
                                                               screenCharArrays:removedSCAs
                                                                          width:self.width];
    }
    // A porthole inside a fold keeps its mark alive (it is retained by the
    // fold's savedITOs and restored on unfold), so -prunePortholes can never
    // free its view via the registry. The bulkRemoveObjects: below also skips
    // the per-object removal hook, so nothing would otherwise tell the view to
    // go away. Hide the porthole views here; -replaceMark:withLines:savedITOs:
    // fires the matching unhide on unfold. Scoped to folds so porthole add /
    // resize (which also pass through here) are unaffected.
    if (reason == iTermLinesShiftedReasonFold) {
        for (id<IntervalTreeObject> obj in objectsToRemove) {
            if (iTermIntervalTreeObjectTypeForObject(obj) != iTermIntervalTreeObjectTypePorthole) {
                continue;
            }
            id<IntervalTreeImmutableObject> doppelganger = obj.doppelganger;
            const long long line = [self absCoordRangeForInterval:obj.entry.interval].start.y;
            [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver> _Nonnull observer) {
                [observer intervalTreeDidHideObject:doppelganger
                                             ofType:iTermIntervalTreeObjectTypePorthole
                                             onLine:line];
            } name:@"fold: hide porthole"];
        }
    }
    [self.mutableIntervalTree bulkRemoveObjects:objectsToRemove];

    [self clearTriggerLine];

    const VT100GridSize gridSize = self.currentGrid.size;
    const int originalNumLines = self.numberOfScrollbackLines + gridSize.height;

    // If cursor is inside the range, move it below.
    VT100GridCoord cursorCoord = self.currentGrid.cursor;
    const BOOL cursorOnLastLine = (cursorCoord.y == gridSize.height + 1);
    const int numberOfScrollbackLines = self.numberOfScrollbackLines;
    cursorCoord.y += numberOfScrollbackLines;
    const BOOL rangeIncludesCursor = VT100GridCoordRangeContainsCoord(range, cursorCoord);
    if (rangeIncludesCursor && !cursorOnLastLine) {
        cursorCoord.y = range.end.y + 1;
        self.currentGrid.cursorY = cursorCoord.y - numberOfScrollbackLines;
    }

    const int savedMaxLines = self.linebuffer.maxLines;
    [self.linebuffer setMaxLines:-1];

    // 0 |
    // 1 | linebuffer
    // 2 |               X replacement range
    // 3 )               X
    // 4 ) grid
    // 5 )

    LineBuffer *scratch = [[LineBuffer alloc] init];
    for (ScreenCharArray *sca in replacementLines) {
        [scratch appendScreenCharArray:sca width:gridSize.width];
    }
    const int numLines = [scratch numLinesWithWidth:gridSize.width];

    int deltaLines = numLines - (range.end.y - range.start.y + 1);
    const int numberOfLinesUsed = [self.currentGrid numberOfLinesUsed];
    const int numberOfEmptyLines = gridSize.height - numberOfLinesUsed;
    // Elide empty lines to avoid shifting the grid up into the line buffer unnecessarily.
    [self.currentGrid appendLines:gridSize.height - MIN(numberOfEmptyLines, MAX(0, deltaLines))
                     toLineBuffer:self.linebuffer];
    self.linebuffer.partial = NO;

    // 0 |
    // 1 |
    // 2 |               X replacement range
    // 3 | linebuffer    X
    // 4 |
    // 5 |

    LineBuffer *temp = [self.linebuffer copy];
    const int numLinesAfterReplacementRange = [temp numLinesWithWidth:gridSize.width] - range.end.y - (range.end.x == 0 ? 0 : 1);
    [temp setMaxLines:MAX(0, numLinesAfterReplacementRange)];
    [temp dropExcessLinesWithWidth:gridSize.width];

    // 4 | temp
    // 5 |

    [self clearScrollbackBufferFromLine:range.start.y];

    // 0 |
    // 1 | linebuffer

    // Make sure it ends in a hard newline.
    [self.linebuffer setPartial:NO];

    // Add replacement lines.
    VT100GridCoordRange replacementRange = VT100GridCoordRangeMake(0,
                                                                   range.start.y,
                                                                   gridSize.width - 1,
                                                                   range.start.y + numLines - 1);
    const VT100GridAbsCoordRange resultingRange =
    VT100GridAbsCoordRangeFromCoordRange(replacementRange, self.totalScrollbackOverflow);

    [self.linebuffer appendContentsOfLineBuffer:scratch width:gridSize.width includingCursor:NO];

    // 0 |
    // 1 | linebuffer
    // 2 |             (empty)
    // 3 |             (empty)

    [self.linebuffer appendContentsOfLineBuffer:temp width:gridSize.width includingCursor:YES];

    // 0 |
    // 1 | linebuffer
    // 2 |             (empty)
    // 3 |             (empty)
    // 4 |
    // 5 |

    // clearAllWithChar: because restoreScreenFromLineBuffer: sets metadata only on
    // the lines it restores, which can be fewer than the grid's height.
    [self.currentGrid clearAllWithChar:self.currentGrid.defaultChar];
    [self.currentGrid restoreScreenFromLineBuffer:self.linebuffer
                                  withDefaultChar:self.currentGrid.defaultChar
                                maxLinesToRestore:gridSize.height];
    [self.currentGrid setAllDirty:YES];
    // 0 |
    // 1 | linebuffer
    // 2 |             (empty)
    // 3 )             (empty)
    // 4 ) grid
    // 5 )

    if (rangeIncludesCursor && cursorOnLastLine) {
        self.currentGrid.cursorY = gridSize.height - 1;
        [self appendLineFeed];
    }

    // Shift interval tree objects under range.start.y down this much.
    // The ends of all intervals under the start move up. For those intervals that begin after
    // range.end, also move the start of the interval up.
    const VT100GridCoordRange rangeFromPortholeToEnd =
    VT100GridCoordRangeMake(replacementRange.start.x,
                            replacementRange.start.y,
                            gridSize.width,
                            originalNumLines);

    DLog(@"Before shifting itos:\n%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);
    [self shiftIntervalTreeObjectsInRange:rangeFromPortholeToEnd
                            startingAfter:range.end.y
                              downByLines:deltaLines];
    DLog(@"After shifting itos:\n%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);

    // The kitty image placements move with their text too. Those that start on the replaced
    // lines are taken off. A fold or a porthole keeps them with its mark (see
    // -keepKittyPlacementsWithMark:) and puts them back when the lines are restored; any other
    // replacement, such as replacing the selection, drops them with the text it replaced. The
    // hidden screen's placements on its own screen move with the shown screen's top (that screen
    // keeps its rows), and its store was brought up to date before the lines changed.
    NSMutableArray *takenKittyPlacements = [NSMutableArray array];
    for (iTermKittyImageController *store in @[ self.kittyImageController, self.hiddenKittyImageController ]) {
        NSObject *taken = [store linesWereReplacedFrom:absRange.start.y to:absRange.end.y + 1 lineCount:numLines];
        if (taken) {
            [takenKittyPlacements addObject:taken];
        }
    }
    _kittyPlacementsTakenByLastReplacement = takenKittyPlacements.count ? takenKittyPlacements : nil;

    if (commandMark && commandMarkInterval) {
        DLog(@"Add command mark %@ back at %@", commandMark, VT100GridAbsCoordRangeDescription([self absCoordRangeForInterval:commandMarkInterval]));
        [self.mutableIntervalTree addObject:commandMark withInterval:commandMarkInterval];
    }

    // Adjust internal screen state below the replaced range. Mark fields
    // (commandRange, promptRange, outputStart) now back onto
    // ResilientCoordinate storage and self-update via the linesShifted
    // notification posted further down; no bespoke per-mark shift needed.
    const long long originalLength = absRange.end.y - absRange.start.y + 1;
    const long long newLength = replacementLines.count;
    const long long delta = newLength - originalLength;

    // Also adjust absolute coordinate state that tracks the current command/prompt.
    // These are separate from the command ranges stored in marks.
    if (self.commandStartCoord.x >= 0 && self.commandStartCoord.y > absRange.start.y) {
        VT100GridAbsCoord newCoord = self.commandStartCoord;
        newCoord.y += delta;
        self.commandStartCoord = newCoord;
    }
    if (self.currentPromptRange.start.x >= 0 && self.currentPromptRange.start.y > absRange.start.y) {
        VT100GridAbsCoordRange newRange = self.currentPromptRange;
        newRange.start.y += delta;
        newRange.end.y += delta;
        self.currentPromptRange = newRange;
    }
    if (self.startOfRunningCommandOutput.x >= 0 && self.startOfRunningCommandOutput.y > absRange.start.y) {
        VT100GridAbsCoord newCoord = self.startOfRunningCommandOutput;
        newCoord.y += delta;
        self.startOfRunningCommandOutput = newCoord;
    }
    if (self.lastCommandOutputRange.start.x >= 0 && self.lastCommandOutputRange.start.y > absRange.start.y) {
        VT100GridAbsCoordRange newRange = self.lastCommandOutputRange;
        newRange.start.y += delta;
        newRange.end.y += delta;
        self.lastCommandOutputRange = newRange;
    }
    if (self.lastPromptLine > absRange.start.y) {
        self.lastPromptLine += delta;
    }

    [self reloadMarkCache];

    [self.linebuffer setMaxLines:savedMaxLines];
    if (!self.config.unlimitedScrollback) {
        [self incrementOverflowBy:[self.linebuffer dropExcessLinesWithWidth:gridSize.width]];
    }

    DLog(@"After replacing a range with lines:");
    DLog(@"Removed %@", objectsToRemove);
    DLog(@"%@", [self compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects]);
    [self.linebuffer sanityCheck];

    if (delta != 0) {
        const long long absLine = absRange.start.y;
        const NSRange replacedRange = NSMakeRange((NSUInteger)absRange.start.y,
                                                   (NSUInteger)(absRange.end.y - absRange.start.y + 1));

        // Block that converts a coord relative to the replaced range from old layout to new layout.
        // Capture everything by value to avoid retaining self or the mark.
        const int currentWidth = self.width;
        __block LineBuffer *removedContent = nil;
        __block id<iTermWidthSavingMark> cachedMark = nil;
        __block int cachedOriginalWidth = 0;
        __block BOOL cachedMarkResolved = NO;
        VT100GridCoord (^converter)(VT100GridCoord) = ^VT100GridCoord(VT100GridCoord relativeCoord) {
            // Resolve the mark once and cache for subsequent calls.
            if (!cachedMarkResolved) {
                cachedMarkResolved = YES;
                cachedMark = markProvider();
                if (cachedMark) {
                    cachedOriginalWidth = cachedMark.savedWidth;
                }
            }
            if (!cachedMark) {
                return relativeCoord;
            }
            const int originalWidth = cachedOriginalWidth;
            assert(originalWidth > 0);
            const int newWidth = currentWidth;
            if (newWidth == originalWidth) {
                return relativeCoord;
            }
            // Build the LineBuffer lazily on first use and reuse for subsequent calls.
            if (!removedContent) {
                removedContent = [[LineBuffer alloc] init];
                NSArray<ScreenCharArray *> *savedLines = cachedMark.savedLines ?: @[];
                for (ScreenCharArray *sca in savedLines) {
                    [removedContent appendScreenCharArray:sca width:currentWidth];
                }
            }
            LineBufferPosition *pos = [removedContent positionForCoordinate:relativeCoord
                                                                      width:originalWidth
                                                                     offset:0];
            if (!pos) {
                return VT100GridCoordInvalid;
            }
            BOOL ok = NO;
            VT100GridCoord result = [removedContent coordinateForPosition:pos
                                                                    width:newWidth
                                                             extendsRight:NO
                                                                       ok:&ok];
            if (!ok) {
                return VT100GridCoordInvalid;
            }
            return result;
        };

        // Mutation-thread linesShifted post. markProvider() can return
        // nil at THIS point for fold and porthole-add because the caller
        // assigns createdFoldMark / createdMark AFTER replaceRange
        // returns. Defer the post into a block; the caller invokes it
        // once the mark is in place. (For callers that don't supply a
        // deferredPostOut, post immediately — preserves the existing
        // behavior for porthole-resized and other markProvider:nil
        // paths.)
        __weak __typeof(self) weakSelf = self;
        const long long capturedAbsLine = absLine;
        const int32_t capturedDelta = delta;
        const iTermLinesShiftedReason capturedReason = reason;
        const NSRange capturedReplacedRange = replacedRange;
        VT100GridCoord (^capturedConverter)(VT100GridCoord) = [converter copy];
        void (^postBlock)(void) = ^{
            __typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            id<iTermWidthSavingMark> mark = markProvider ? markProvider() : nil;
            NSMutableDictionary *userInfo = [@{
                iTermLinesShiftedNotification.absLineKey: @(capturedAbsLine),
                iTermLinesShiftedNotification.deltaKey: @(capturedDelta),
                iTermLinesShiftedNotification.reasonKey: @(capturedReason),
                iTermLinesShiftedNotification.replacedRangeKey: [NSValue valueWithRange:capturedReplacedRange],
                iTermLinesShiftedNotification.converterKey: capturedConverter
            } mutableCopy];
            if (mark) {
                userInfo[iTermLinesShiftedNotification.markKey] = mark;
            }
            [[NSNotificationCenter defaultCenter] postNotificationName:iTermRCNotificationNames.linesShifted
                                                                object:strongSelf.uniqueIdentifier
                                                              userInfo:userInfo];
            // That moved resilient coordinates in the tree's marks, which the tree can't see.
            [strongSelf.mutableIntervalTree noteContentsChanged];
        };
        if (deferredPostOut) {
            *deferredPostOut = [postBlock copy];
        } else {
            postBlock();
        }

        [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
            // markProvider() returns the PROGENITOR. Flip to the doppelganger
            // for the main-thread side: PTYSession.m's screenDidShiftLinesAtAbsLine:
            // re-posts the notification on the main thread, and main-pool RCs
            // must store the doppelganger fold/porthole mark (not the
            // progenitor, which lives in the mutation tree).
            id<iTermWidthSavingMark> progenitor = markProvider ? markProvider() : nil;
            id<iTermWidthSavingMark> markForMainPool = (id<iTermWidthSavingMark>)progenitor.doppelganger;
            [delegate screenDidShiftLinesAtAbsLine:absLine
                                                by:delta
                                              mark:markForMainPool
                                            reason:reason
                                     replacedRange:replacedRange
                                         converter:converter];
        } name:@"lines shifted"];
    }

    return resultingRange;
}

// If an object starts on or before the line `startingAfter` then its start stays put but its end
// moves (the end always moves). This is useful when inserting lines into the middle of an interval.
// If you just want to shift everything in inputRange down, use a startingAfter of -1.
- (void)shiftIntervalTreeObjectsInRange:(VT100GridCoordRange)inputRange
                          startingAfter:(int)startingAfter
                            downByLines:(int)deltaLines {
    DLog(@"shiftIntervalTreeObjectsInRange:%@ startingAfter:%@ downByLines:%@",
         VT100GridCoordRangeDescription(inputRange), @(startingAfter), @(deltaLines));
    // This is the common chokepoint for relocating interval-tree objects by a line delta (porthole
    // add/resize via reallyReplaceRange:, the composer reflow in ensureContentEndsAt:/clearForComposer,
    // and fold create/unfold). Any of these can move a fold's absolute coordinate, so invalidate the
    // bottommost-fold cache here. Idempotent with the create/unfold callers that also set it (needed
    // for their zero-delta case, which doesn't reach this method).
    _foldCacheDirty = YES;
    Interval *intervalToMove =
    [self intervalForGridCoordRange:inputRange];

    NSArray<id<IntervalTreeImmutableObject>> *objects =
    [self.intervalTree objectsInInterval:intervalToMove];

    [self.mutableIntervalTree bulkMoveObjects:objects
                                        block:^Interval*(id<IntervalTreeObject> object) {
        VT100GridCoordRange itoRange = [self coordRangeForInterval:object.entry.interval];
        DLog(@"Moving %@. Original range: %@", object, VT100GridCoordRangeDescription(itoRange));
        if (itoRange.start.y > startingAfter) {
            itoRange.start.y += deltaLines;
        }
        itoRange.end.y += deltaLines;
        // Clamp to valid coordinates to prevent negative interval limits.
        if (itoRange.end.y < 0) {
            itoRange.end.y = 0;
            itoRange.end.x = 0;
        }
        if (itoRange.start.y < 0) {
            itoRange.start.y = 0;
            itoRange.start.x = 0;
        }
        DLog(@"        Destination range: %@", VT100GridCoordRangeDescription(itoRange));
        return [self intervalForGridCoordRange:itoRange];
    }];
    NSArray<id<IntervalTreeImmutableObject>> *doppelgangers = [objects mapWithBlock:^id _Nullable(id<IntervalTreeImmutableObject>  _Nonnull anObject) {
        return anObject.doppelganger;
    }];
    [self addIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver>  _Nonnull observer) {
        [observer intervalTreeDidMoveObjects:doppelgangers];
    } name:@"shift itos down"];
    [self reloadMarkCache];
}

#pragma mark - URLs

- (void)linkTextInRange:(NSRange)range
basedAtAbsoluteLineNumber:(long long)absoluteLineNumber
                    URL:(iTermURL *)url {
    long long lineNumber = absoluteLineNumber - self.cumulativeScrollbackOverflow - self.numberOfScrollbackLines;
    if (lineNumber < 0) {
        return;
    }
    VT100GridRun gridRun = [self.currentGrid gridRunFromRange:range relativeToRow:lineNumber];
    if (gridRun.length > 0) {
        [self linkRun:gridRun withURL:url];
    }
}

- (void)linkRun:(VT100GridRun)run
        withURL:(iTermURL *)url {
    for (NSValue *value in [self.currentGrid rectsForRun:run]) {
        VT100GridRect rect = [value gridRectValue];
        [self.currentGrid setURL:url
                      inRectFrom:rect.origin
                              to:VT100GridRectMax(rect)];
    }
}

#pragma mark - Highlighting

- (void)highlightTextInRange:(NSRange)range
   basedAtAbsoluteLineNumber:(long long)absoluteLineNumber
                      colors:(NSDictionary *)colors {
    long long lineNumber = absoluteLineNumber - self.cumulativeScrollbackOverflow - self.numberOfScrollbackLines;

    VT100GridRun gridRun = [self.currentGrid gridRunFromRange:range relativeToRow:lineNumber];
    DLog(@"Highlight range %@ with colors %@ at lineNumber %@ giving grid run %@",
         NSStringFromRange(range),
         colors,
         @(lineNumber),
         VT100GridRunDescription(gridRun));

    if (gridRun.length > 0) {
        NSColor *foreground = colors[kHighlightForegroundColor];
        NSColor *background = colors[kHighlightBackgroundColor];
        [self highlightRun:gridRun withForegroundColor:foreground backgroundColor:background];
    }
}

- (void)setSGR:(CSIParam)csi inRun:(VT100GridRun)run {
    DLog(@"Really set SGR of run %@ to %@", VT100GridRunDescription(run), CSIParamDescription(csi));

    for (NSValue *value in [self.currentGrid rectsForRun:run]) {
        VT100GridRect rect = [value gridRectValue];
        [self.currentGrid setSGR:csi
                      inRectFrom:rect.origin
                              to:VT100GridRectMax(rect)];
    }
}

// Set the color of prototypechar to all chars between startPoint and endPoint on the screen.
- (void)highlightRun:(VT100GridRun)run
 withForegroundColor:(NSColor *)fgColor
     backgroundColor:(NSColor *)bgColor {
    DLog(@"Really highlight run %@ fg=%@ bg=%@", VT100GridRunDescription(run), fgColor, bgColor);

    screen_char_t fg = { 0 };
    screen_char_t bg = { 0 };

    if (fgColor) {
        NSColor *genericFgColor = [fgColor colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
        fg.foregroundColor = genericFgColor.redComponent * 255;
        fg.fgBlue = genericFgColor.blueComponent * 255;
        fg.fgGreen = genericFgColor.greenComponent * 255;
        fg.foregroundColorMode = ColorMode24bit;
    }

    if (bgColor) {
        NSColor *genericBgColor = [bgColor colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
        bg.backgroundColor = genericBgColor.redComponent * 255;
        bg.bgBlue = genericBgColor.blueComponent * 255;
        bg.bgGreen = genericBgColor.greenComponent * 255;
        bg.backgroundColorMode = ColorMode24bit;
    }

    for (NSValue *value in [self.currentGrid rectsForRun:run]) {
        VT100GridRect rect = [value gridRectValue];
        [self.currentGrid setBackgroundColor:bg
                                     applyBg:(bgColor != nil)
                             foregroundColor:fg
                                     applyFg:(fgColor != nil)
                                  inRectFrom:rect.origin
                                          to:VT100GridRectMax(rect)];
    }
}


#pragma mark - Token Execution

// WARNING: This is called on PTYTask's thread.
- (void)threadedReadTask:(char *)buffer length:(int)length {
    [self threadedReadTask:buffer length:length rawLogger:nil];
}

// WARNING: This is called on PTYTask's thread.
- (void)threadedReadTask:(char *)buffer length:(int)length rawLogger:(iTermLoggingHelper *)rawLogger {
    [_parseLock lock];
    // Pass the input stream to the parser.
    [self.terminal.parser putStreamData:buffer length:length];

    // Parse the input stream into an array of tokens.
    CVector vector;
    CVectorCreate(&vector, 100);
    // For flushParser, which runs without a read.
    _rawLogger = rawLogger;
    int nonSignalingLength = [self addParsedTokensToVector:&vector rawLogger:rawLogger];

    if (CVectorCount(&vector) == 0) {
        // The parser holds all of it, such as the start of an escape sequence. The executor
        // will never hear of these bytes, so count them now: a pane's flow control waits for
        // every byte it sent to be consumed. The parser holds only a few bytes at a time.
        [self.consumptionLedger frameDidExecuteWithLength:length];
        CVectorDestroy(&vector);
        [_parseLock unlock];
        return;
    }
    [self handleFramesOnArrivalIn:&vector];

    [self addTokens:vector
        lengthTotal:length
lengthExcludingInBandSignaling:nonSignalingLength
       highPriority:NO];
    [_parseLock unlock];
}

// Queues what the parser has to say without new input. After it enters conductor recovery mode
// that is the boundary token that ends recovery, which otherwise waits for the host to print
// something, which an idle host may not do for a long time. Off the mutation queue because
// queueing can wait for the mutation queue to make room.
- (void)flushParserAsynchronously {
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [weakSelf flushParser];
    });
}

// Call with _parseLock held.
- (int)addParsedTokensToVector:(CVector *)vector rawLogger:(iTermLoggingHelper *)rawLogger {
    NSMutableData *consumed = rawLogger ? [NSMutableData data] : nil;
    const int nonSignalingLength = [self.terminal.parser addParsedTokensToVector:vector
                                                             consumedBytesForLog:consumed];
    if (consumed.length > 0) {
        [rawLogger logData:consumed];
    }
    return nonSignalingLength;
}

- (void)flushParser {
    [_parseLock lock];
    CVector vector;
    CVectorCreate(&vector, 1);
    // Conductor recovery can leave the login shell's output in the parser. The log may have
    // stopped since the last read, or become a plain text log.
    iTermLoggingHelper *rawLogger = _rawLogger;
    [self addParsedTokensToVector:&vector rawLogger:rawLogger.isLoggingRaw ? rawLogger : nil];
    if (CVectorCount(&vector) == 0) {
        CVectorDestroy(&vector);
        [_parseLock unlock];
        return;
    }
    [self handleFramesOnArrivalIn:&vector];
    // No bytes were read, but the executor ignores an empty batch.
    [self addTokens:vector
        lengthTotal:1
lengthExcludingInBandSignaling:0
       highPriority:NO];
    [_parseLock unlock];
}

// WARNING: This is called on PTYTask's thread, before addTokens can block on a full queue.
// Flow control counts a frame as arrived here. A workgroup peer's pane output leaves here too,
// for the pane's own session, rather than waiting its turn behind this session's output; its
// token is then skipped when executed.
- (void)handleFramesOnArrivalIn:(CVector *)vector {
    iTermFramerFlowLedger *ledger = self.flowLedger;
    const int count = CVectorCount(vector);
    NSMutableArray<VT100Token *> *paneTokens = nil;
    NSMutableArray<VT100Token *> *pulseTokens = nil;
    for (int i = 0; i < count; i++) {
        VT100Token *token = CVectorGetObject(vector, i);
        // Each depth's frames are counted for that depth's framer (nested SSH Integration).
        const int depth = token.sshInfo.valid ? token.sshInfo.depth : 0;
        if (token.type == SSH_OUTPUT) {
            const BOOL isPane = token.csi->p[1] == SSH_OUTPUT_PANE_CHANNEL;
            if (token.sshFlowControlled && [ledger isActiveForDepth:depth]) {
                [ledger frameDidArriveWithLength:token.savedData.length
                                sendMilliseconds:token.sshSendMilliseconds
                                           flags:token.sshFlowFlags
                                            flow:isPane ? token.csi->p[0] : 0
                                           depth:depth
                             carrierMilliseconds:token.sshCarrierSendMilliseconds];
            }
            if (isPane && token.savedData) {
                if (!paneTokens) {
                    paneTokens = [NSMutableArray array];
                }
                [paneTokens addObject:token];
            }
        } else if (token.type == SSH_IT2 && [ledger isActiveForDepth:depth]) {
            [self recordArrivalOfFramedSocketData:token.string
                                             flow:iTermFramerFlowLedger.it2Flow
                                           ledger:ledger
                                            depth:depth
                              carrierMilliseconds:token.sshCarrierSendMilliseconds];
        } else if (token.type == SSH_PULSE) {
            if ([ledger isActiveForDepth:depth]) {
                [self recordArrivalOfFramedSocketData:token.string
                                                 flow:iTermFramerFlowLedger.pulseFlow
                                               ledger:ledger
                                                depth:depth
                                  carrierMilliseconds:token.sshCarrierSendMilliseconds];
            }
            if (token.string) {
                if (!pulseTokens) {
                    pulseTokens = [NSMutableArray array];
                }
                [pulseTokens addObject:token];
            }
        }
    }
    if (pulseTokens) {
        NSMutableArray<NSArray *> *frames = [NSMutableArray arrayWithCapacity:pulseTokens.count];
        for (VT100Token *token in pulseTokens) {
            [frames addObject:@[ token.string,
                                 @(token.sshInfo.valid ? token.sshInfo.depth : 0) ]];
            token.type = VT100_SKIP;
        }
        [self addUrgentSideEffect:^(id<VT100ScreenDelegate> delegate) {
            for (NSArray *frame in frames) {
                [delegate screenHandlePulse:frame[0]
                                      depth:[frame[1] intValue]];
            }
        } name:@"handle pulse on arrival"];
    }
    if (!paneTokens) {
        return;
    }
    NSMutableArray<NSArray *> *outputs = [NSMutableArray arrayWithCapacity:paneTokens.count];
    for (VT100Token *token in paneTokens) {
        [outputs addObject:@[ token.savedData,
                              @(token.csi->p[0]),
                              @(token.sshInfo.valid ? token.sshInfo.depth : 0) ]];
        token.type = VT100_SKIP;
    }
    DLog(@"Hand %@ pane frames to their sessions on arrival", @(outputs.count));
    // Urgent: it is another session's output, and that session is on screen exactly when this
    // one (its workgroup's leader) is not.
    [self addUrgentSideEffect:^(id<VT100ScreenDelegate> delegate) {
        for (NSArray *output in outputs) {
            [delegate screenDidReadSSHPaneOutput:output[0]
                                             pid:[output[1] intValue]
                                           depth:[output[2] intValue]];
        }
    } name:@"read pane output"];
}

// "<connid> data <base64> <send-ms> <flags>": it2 or pulse data under flow control (version 2).
// Credit counts the decoded bytes.
- (void)recordArrivalOfFramedSocketData:(NSString *)payload
                                   flow:(int32_t)flow
                                 ledger:(iTermFramerFlowLedger *)ledger
                                  depth:(int)depth
                    carrierMilliseconds:(int64_t)carrierMilliseconds {
    NSArray<NSString *> *parts = [payload componentsSeparatedByString:@" "];
    if (parts.count != 5 || ![parts[1] isEqualToString:@"data"]) {
        return;
    }
    NSString *base64 = parts[2];
    NSUInteger padding = 0;
    if ([base64 hasSuffix:@"=="]) {
        padding = 2;
    } else if ([base64 hasSuffix:@"="]) {
        padding = 1;
    }
    const NSInteger length = (NSInteger)(base64.length / 4 * 3) - (NSInteger)padding;
    if (length < 0) {
        return;
    }
    [ledger frameDidArriveWithLength:length
                    sendMilliseconds:parts[3].longLongValue
                               flags:parts[4].intValue
                                flow:flow
                               depth:depth
                 carrierMilliseconds:carrierMilliseconds];
}

// WARNING: This is called on PTYTask's thread.
// This blocks when the queue of tokens gets too large.
- (void)addTokens:(CVector)vector
      lengthTotal:(int)lengthTotal
lengthExcludingInBandSignaling:(int)lengthExcludingInBandSignaling
     highPriority:(BOOL)highPriority {
    [_echoProbe updateEchoProbeStateWithTokenCVector:&vector];
    [_tokenExecutor addTokens:vector
                  lengthTotal:lengthTotal
lengthExcludingInBandSignaling:lengthExcludingInBandSignaling
                 highPriority:highPriority];
}

- (void)scheduleTokenExecution {
    [_tokenExecutor schedule];
}

- (void)injectData:(NSData *)data {
    VT100Parser *parser = [[VT100Parser alloc] init];
    parser.encoding = self.terminal.encoding;
    [parser putStreamData:data.bytes length:data.length];
    CVector vector;
    CVectorCreate(&vector, 100);
    [parser addParsedTokensToVector:&vector];
    if (CVectorCount(&vector) == 0) {
        CVectorDestroy(&vector);
        return;
    }
    [self addTokens:vector
        lengthTotal:data.length
lengthExcludingInBandSignaling:data.length
       highPriority:YES];
    [self scheduleTokenExecution];
}

#pragma mark - Triggers

- (void)evaluateTriggers:(void (^ NS_NOESCAPE)(PTYTriggerEvaluator *triggerEvaluator))block {
    block(_triggerEvaluator);
    if (_tokenExecutor.isExecutingToken) {
        return;
    }
    [self executePostTriggerActions];
}

- (void)executePostTriggerActions {
    if (_postTriggerActions.count == 0) {
        return;
    }
    NSArray<void (^)(void)> *actions = [_postTriggerActions copy];
    [_postTriggerActions removeAllObjects];
    for (void (^block)(void) in actions) {
        block();
    }
}

- (void)performPeriodicTriggerCheck {
    DLog(@"begin");
    [self evaluateTriggers:^(PTYTriggerEvaluator *triggerEvaluator) {
        DLog(@"Perform periodic trigger check");
        [triggerEvaluator checkPartialLineTriggers];
        [triggerEvaluator checkIdempotentTriggersIfAllowed];
    }];
}

- (void)clearTriggerLine {
    [self evaluateTriggers:^(PTYTriggerEvaluator *triggerEvaluator) {
        [triggerEvaluator clearTriggerLine];
    }];
}

- (void)appendStringToTriggerLine:(NSString *)string {
    [self evaluateTriggers:^(PTYTriggerEvaluator *triggerEvaluator) {
        [triggerEvaluator appendStringToTriggerLine:string];
    }];
}

- (BOOL)shouldEvaluateTriggers {
    return (_triggerEvaluator.haveTriggersOrExpectations ||
            self.config.loggingEnabled ||
            _postTriggerActions.count != 0);
}

- (NSArray<iTermHistogram *> *)triggerStats {
    return [_triggerEvaluator.triggers mapWithBlock:^id _Nullable(Trigger *trigger) {
        return [trigger.performanceHistogram clone];
    }];
}

- (BOOL)appendAsciiDataToTriggerLine:(AsciiData *)asciiData {
    if (![self shouldEvaluateTriggers]) {
        DLog(@"appendAsciiDataToTriggerLine: No expectations or triggers so bail");
        return YES;
    }
    __block BOOL result = NO;
    [self evaluateTriggers:^(PTYTriggerEvaluator *triggerEvaluator) {
        result = [self reallyAppendAsciiDataToTriggerLine:asciiData
                                         triggerEvaluator:(PTYTriggerEvaluator *)triggerEvaluator];
    }];
    return result;
}

- (BOOL)reallyAppendAsciiDataToTriggerLine:(AsciiData *)asciiData
                          triggerEvaluator:(PTYTriggerEvaluator *)triggerEvaluator {
    if (!_triggerEvaluator.haveTriggersOrExpectations && !self.config.loggingEnabled) {
        // Avoid making the string, which could be slow.
        DLog(@"reallyAppendAsciiDataToTriggerLine returning early because there are no expectations");
        return YES;
    }
    NSString *string = [_triggerEvaluator appendAsciiDataToCurrentLine:asciiData];
    if (!string) {
        return NO;
    }
    if (self.config.loggingEnabled) {
        const screen_char_t foregroundColorCode = self.terminal.foregroundColorCode;
        const screen_char_t backgroundColorCode = self.terminal.backgroundColorCode;
        const BOOL atPrompt = _promptStateMachine.isAtPrompt;
        const NSStringEncoding encoding = self.terminal.encoding;
        id<iTermColorMapReading> colorMap = self.colorMapForLogging;
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenDidAppendStringToCurrentLine:string
                                             isPlainText:YES
                                              foreground:foregroundColorCode
                                              background:backgroundColorCode
                                                atPrompt:atPrompt
                                                encoding:encoding
                                                colorMap:colorMap];
        } name:@"really append ascii data to trigger line"];
    }
    return YES;
}

- (void)forceCheckTriggers {
    DLog(@"begin");
    [self evaluateTriggers:^(PTYTriggerEvaluator *triggerEvaluator) {
        [triggerEvaluator forceCheck];
    }];
}

#pragma mark - Color

- (void)loadInitialColorTable {
    [self mutateColorMap:^(iTermColorMap *colorMap) {
        if (colorMap.harmonize) {
            [self setHarmonious256ColorsInColorMap:colorMap];
        } else {
            [self setStandard256ColorsInColorMap:colorMap];
        }
    }];
}

// https://gist.github.com/jake-stewart/0a8ea46159a7da2c808e5be2177e1783
- (void)setHarmonious256ColorsInColorMap:(iTermColorMap *)colorMap {
    iTermLABColor (^lerp_lab)(CGFloat, iTermLABColor, iTermLABColor) = ^iTermLABColor(CGFloat t, iTermLABColor lab1, iTermLABColor lab2) {
        return (iTermLABColor){
            .l = lab1.l + t * (lab2.l - lab1.l),
            .a = lab1.a + t * (lab2.a - lab1.a),
            .b = lab1.b + t * (lab2.b - lab1.b),
        };
    };

    NSColorSpace *srgbColorSpace = [NSColorSpace sRGBColorSpace];
    iTermLABColor (^labForKey)(int) = ^iTermLABColor(int i) {
        const vector_float4 c = [colorMap fastColorForKey:i colorSpace:srgbColorSpace];
        const iTermSRGBColor srgb = {
            .r = c.x,
            .g = c.y,
            .b = c.z,
        };
        return iTermLABFromSRGB(srgb);
    };
    iTermLABColor base8_lab[8];
    for (int i = 0; i < 8; i++) {
        base8_lab[i] = labForKey(kColorMapAnsiBlack + i);
    }

    const iTermLABColor bg_lab = labForKey(kColorMapBackground);
    const iTermLABColor fg_lab = labForKey(kColorMapForeground);

    const BOOL shouldUseP3 = [iTermAdvancedSettingsModel p3];
    NSColor *(^labToRGB)(iTermLABColor) = ^NSColor *(iTermLABColor lab) {
        if (shouldUseP3) {
            iTermP3Color p3Color = iTermP3FromLAB(lab);
            return [NSColor colorWithDisplayP3Red:p3Color.r green:p3Color.g blue:p3Color.b alpha:1];
        } else {
            const iTermSRGBColor srgb = iTermSRGBFromLAB(lab);
            return [NSColor colorWithSRGBRed:srgb.r green:srgb.g blue:srgb.b alpha:1];
        }
    };

    int di = kColorMap8bitBase + 16;
    for (CGFloat r = 0; r < 6; r += 1.0) {
        const iTermLABColor c0 = lerp_lab(r / 5, bg_lab, base8_lab[1]);
        const iTermLABColor c1 = lerp_lab(r / 5, base8_lab[2], base8_lab[3]);
        const iTermLABColor c2 = lerp_lab(r / 5, base8_lab[4], base8_lab[5]);
        const iTermLABColor c3 = lerp_lab(r / 5, base8_lab[6], fg_lab);

        for (CGFloat g = 0; g < 6; g += 1.0) {
            const iTermLABColor c4 = lerp_lab(g / 5, c0, c1);
            const iTermLABColor c5 = lerp_lab(g / 5, c2, c3);

            for (CGFloat b = 0; b < 6.0; b += 1.0) {
                const iTermLABColor c6 = lerp_lab(b / 5, c4, c5);
                NSColor *color = labToRGB(c6);
                [colorMap setColor:color forKey:di];
                di += 1;
            }
        }
    }
    for (CGFloat i = 0; i < 24; i += 1.0) {
        const CGFloat t = (i + 1) / 25.0;
        iTermLABColor lab = lerp_lab(t, bg_lab, fg_lab);
        NSColor *color = labToRGB(lab);
        [colorMap setColor:color forKey:di];
        di += 1;
    }
}

- (void)setStandard256ColorsInColorMap:(iTermColorMap *)colorMap {
    for (int i = 16; i < 256; i++) {
        NSColor *theColor = [NSColor colorForAnsi256ColorIndex:i];
        [colorMap setColor:theColor forKey:kColorMap8bitBase + i];
    }
}

- (void)setColorsFromDictionary:(NSDictionary<NSNumber *, id> *)dict harmonize:(BOOL)harmonize {
    [self mutateColorMap:^(iTermColorMap *colorMap) {
        colorMap.harmonize = harmonize;
        [dict enumerateKeysAndObjectsUsingBlock:^(NSNumber * _Nonnull key, id  _Nonnull obj, BOOL * _Nonnull stop) {
            if ([obj isKindOfClass:[NSNull class]]) {
                [colorMap setColor:nil forKey:key.intValue];
            } else {
                [colorMap setColor:(NSColor *)obj forKey:key.intValue];
            }
        }];
    }];
}

- (void)setColor:(NSColor *)color forKey:(int)key {
    [self mutateColorMap:^(iTermColorMap *colorMap) {
        [colorMap setColor:color forKey:key];
    }];
}

- (void)darknessDidChange {
    if (_terminal.sendUnsolicitedDarkModeDSR) {
        [_terminal sendDarkModeDSR];
    }
}

- (NSData *)unsolicitedDarkModeReport {
    if (!_terminal.sendUnsolicitedDarkModeDSR) {
        return nil;
    }
    return [_terminal darkModeDSR];
}

- (void)restoreColorsFromSlot:(VT100SavedColorsSlot *)slot {
    const int limit = MIN(kColorMapNumberOf8BitColors, slot.indexedColors.count);
    NSMutableDictionary<NSNumber *, id> *dict = [NSMutableDictionary dictionary];
    for (int i = 16; i < limit; i++) {
        dict[@(kColorMap8bitBase + i)] = slot.indexedColors[i] ?: [NSNull null];
    }
    [self setColorsFromDictionary:dict harmonize:self.colorMap.harmonize];
    // Pause so that HTML logging gets an up-to-date colormap before the next token.
    // Unmanaged because it will set the profile and this avoids reentrant syncs/joined side effects.
    [self addPausedEscapeSequenceColorSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenRestoreColorsFromSlot:slot];
    } name:@"restore colors from slot"];
}

#pragma mark - Cross-Thread Sync

- (void)willSynchronize {
    assert(self.performingJoinedBlock);

    if (self.currentGrid.isAnyCharDirty) {
        [_triggerEvaluator invalidateIdempotentTriggers];
    }
}

- (void)populateRTLStateIfNeeded {
    if ([self shouldPopulateRTLState]) {
        [self populateRTLState];
    }
}

- (BOOL)shouldPopulateRTLState {
    if (self.terminal.softAlternateScreenMode && iTermAdvancedSettingsModel.disableBidiInAlternateScreen) {
        // The setting may have been turned on while the alternate grid already
        // had bidi tables. Run the pass once more so populateRTLState drops them;
        // otherwise rows keep drawing reordered while selection treats them as
        // unreordered.
        return self.currentGrid == self.altGrid && [self gridHasBidiInfo:self.currentGrid];
    }
    return self.linebuffer.lastRawLine.metadata.rtlFound || self.currentGrid.mayContainRTL;
}

- (BOOL)gridHasBidiInfo:(VT100Grid *)grid {
    for (int i = 0; i < grid.size.height; i++) {
        if ([grid bidiInfoForLine:i] != nil) {
            return YES;
        }
    }
    return NO;
}

// Set the RTL status for all cells in the primary grid. This may require modifying the last line
// of the line buffer as well since a proper bidi analysis can only be done on full paragraphs, not
// on line segments.
// It's up to the caller to avoid calling this in alternate screen mode if they prefer not to use
// bidi there.
- (void)populateRTLState {
    const int width = self.width;
    __block ScreenCharArray *prefix = nil;
    [self.linebuffer commitLastBlock];
    if ([self.linebuffer numberOfWrappedLinesAtPartialEndforWidth:width] > 0) {
        prefix = [self.linebuffer lastRawLine];
        [prefix makeSafe];
    }
    VT100Grid *grid = self.currentGrid;
    if (grid == self.altGrid && [iTermAdvancedSettingsModel disableBidiInAlternateScreen]) {
        // Full-screen apps (editors, some CLIs) position their own text and may
        // already order it for display. Reordering it again fights their layout,
        // so leave alternate-screen lines unreordered. Clear any stale bidi info.
        for (int i = 0; i < grid.size.height; i++) {
            [self dropBidiInfoForLine:i inGrid:grid];
        }
        return;
    }
    const BOOL updateDirtyLinesOnly = ![grid eraseBidiInfoInDirtyLines];
    [grid enumerateParagraphs:^(int line, NSArray<MutableScreenCharArray *> *scas) {
        if (updateDirtyLinesOnly && ![grid anyLineDirtyInRange:NSMakeRange(line, scas.count)]) {
            return;
        }
        if (![grid mayContainRTLInRange:NSMakeRange(line, scas.count)]) {
            for (int i = 0; i < scas.count; i++) {
                [self dropBidiInfoForLine:line + i inGrid:grid];
            }
            return;
        }
        DLog(@"Updating bidi in line %d, wrapped length %@", line, @(scas.count));
        if (line > 0) {
            prefix = nil;
        }
        if (prefix == nil && scas.count == 1) {
            // Fast path - we can modify the line in place.
            iTermBidiDisplayInfo *bidiInfo = [[iTermBidiDisplayInfo alloc] initWithScreenCharArray:scas[0]
                                                                                          paddedTo:width];
            DLog(@"Simple case for line %d. Set bidi info to %@", line, bidiInfo);
            [grid setBidiInfo:bidiInfo forLine:line];
            [iTermBidiDisplayInfo annotateWithBidiInfo:bidiInfo msca:scas[0]];
            return;
        }
        MutableScreenCharArray *joined = [self mutableScreenCharArrayWithPrefix:prefix lines:scas];
        iTermBidiDisplayInfo *bidiInfo = [[iTermBidiDisplayInfo alloc] initUnpaddedWithScreenCharArray:joined];
        [iTermBidiDisplayInfo annotateWithBidiInfo:bidiInfo msca:joined];
        const int prefixLength = prefix.length;
        int offset = prefixLength;
        for (int lineOffset = 0; lineOffset < scas.count; lineOffset++) {
            // These lines come from the grid and already have DWC_SKIP in the right place.
            const int lineLength = MIN(joined.length - offset, width);

            if (prefix) {
                if (lineOffset == 0) {
                    [self.linebuffer removeLastRawLine];
                    [self.linebuffer appendLine:joined.line
                                         length:prefix.length
                                        partial:YES
                                          width:width
                                       metadata:prefix.metadata
                                   continuation:prefix.continuation];
                    [self.linebuffer setBidiForLastRawLine:[bidiInfo subInfoInRange:NSMakeRange(0, prefix.length)]];
                } else {
                    prefix = nil;
                }
            }

            iTermBidiDisplayInfo *sub = [bidiInfo subInfoInRange:NSMakeRange(offset, lineLength)
                                                   paddedToWidth:width];
            DLog(@"Set bidi for line %d to %@", lineOffset + line, sub);
            [grid setBidiInfo:sub forLine:lineOffset + line];
            [grid setCharactersInLine:lineOffset + line
                                   to:joined.line + offset
                               length:lineLength];

            offset += lineLength;
        }
    }];
}

- (MutableScreenCharArray *)mutableScreenCharArrayWithPrefix:(ScreenCharArray *)prefix lines:(NSArray<ScreenCharArray *> *)scas {
    NSArray<ScreenCharArray *> *combined = prefix ? [@[prefix] arrayByAddingObjectsFromArray:scas] : scas;
    ScreenCharRope *rope = [[ScreenCharRope alloc] initWithScreenCharArrays:combined];
    MutableScreenCharArray *joined = [rope joined];
    return joined;
}

- (void)didSynchronize:(BOOL)resetOverflow {
    DLog(@"Did synchronize. Set drewSavedGrid=YES");
    if (resetOverflow) {
        self.temporaryDoubleBuffer.drewSavedGrid = YES;
        self.currentGrid.haveScrolled = NO;
    }
    self.primaryGrid.hasChanged = NO;
    self.altGrid.hasChanged = NO;
    // We don't want to run side effects while joined because that causes syncing to be skipped if
    // one of the side effects adds a joined block.
    _runSideEffectAfterTopJoinFinishes = YES;
    [self removeInaccessibleIntervalTreeObjects];
}

- (void)updateExpectFrom:(iTermExpect *)source {
    DLog(@"Update expect %@", source);
    _triggerEvaluator.expect = [source copy];
    DLog(@"Mutation thread expectations are now %@", _triggerEvaluator.expect);
}

- (void)performLightweightBlockWithJoinedThreads:(void (^ NS_NOESCAPE)(VT100ScreenMutableState *mutableState))block {
    DLog(@"[side effects] begin performLightweightBlockWithJoinedThreads");
    DLog(@"%@", [NSThread callStackSymbols]);
    [iTermGCD assertMainQueueSafe];

    if (self.performingJoinedBlock) {
        // Reentrant call. Avoid deadlock by running it immediately.
        [self reallyPerformLightweightBlockWithJoinedThreads:block];
        return;
    }

    __weak __typeof(self) weakSelf = self;
    [self performSynchroDanceWithBlock:^{
        [weakSelf reallyPerformLightweightBlockWithJoinedThreads:block];
    }];
    if (_runSideEffectAfterTopJoinFinishes) {
        DLog(@"[side effects] Will execute side effects after performing lightweight block");
        [_tokenExecutor executeSideEffectsImmediatelySyncingFirst:NO];
        _runSideEffectAfterTopJoinFinishes = NO;
    }
}

// This is called on the main thread (externally) or while locked up (internally)
- (void)performBlockWithJoinedThreads:(void (^ NS_NOESCAPE)(VT100Terminal *terminal,
                                                            VT100ScreenMutableState *mutableState,
                                                            id<VT100ScreenDelegate> delegate))block {
    DLog(@"%@", [NSThread callStackSymbols]);
    [iTermGCD assertMainQueueSafe];

    id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;

    if (self.performingJoinedBlock) {
        // Reentrant call. Avoid deadlock by running it immediately.
        [self reallyPerformBlockWithJoinedThreads:block delegate:delegate topmost:NO];
    } else {
        assert([iTermGCD onMainQueue]);

        // Wait for the mutation thread to finish its current tasks+tokens, then run the block.
        __weak __typeof(self) weakSelf = self;
        [self performSynchroDanceWithBlock:^{
            __strong __typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            [weakSelf reallyPerformBlockWithJoinedThreads:block
                                                 delegate:delegate
                                                  topmost:YES];
        }];
    }
}

- (void)performSynchroDanceWithBlock:(void (^)(void))block {
    assert(dispatch_queue_get_label(DISPATCH_CURRENT_QUEUE_LABEL) == dispatch_queue_get_label(dispatch_get_main_queue()));
    DLog(@"begin");
    [iTermGCD setMainQueueSafe:YES onQueue:_queue];

    // Stop the token executor while we run `block`.
    DLog(@"Calling whilePaused:");
    [_tokenExecutor whilePaused:^{
        // The token executor is now stopped. This runs on the main thread.
        DLog(@"done waiting");
        block();
        DLog(@"block finished");
        [iTermGCD setMainQueueSafe:NO onQueue:_queue];
        DLog(@"unblock executor");
    }];
    DLog(@"returning");
}

// This runs on the main queue while the mutation queue waits on `group`.
- (void)reallyPerformBlockWithJoinedThreads:(void (^ NS_NOESCAPE)(VT100Terminal *,
                                                                  VT100ScreenMutableState *,
                                                                  id<VT100ScreenDelegate>))block
                                   delegate:(id<VT100ScreenDelegate>)delegate
                                    topmost:(BOOL)topmost {
    DLog(@"begin");
    // Set `performingJoinedBlock` to YES so that a side-effect that wants to join threads won't
    // deadlock.
    // This get-and-set is not a data race because assignment to performingJoinedBlock only happens
    // on the main queue while joined.
    const BOOL wasPerformingJoinedBlock = [_joinState setPerformingJoinedBlock:YES];

    VT100ScreenState *oldState;
    if (!wasPerformingJoinedBlock) {
        DLog(@"switch to shared state");
        oldState = [delegate screenSwitchToSharedState];
    }
    [self loadConfigIfNeededFromDelegate:delegate];

    const NSTimeInterval now = [[NSDate date] timeIntervalSinceReferenceDate];
    self.primaryGrid.currentDate = now;
    self.altGrid.currentDate = now;

    // Now that the delegate has the most recent state, perform pending side effects which may operate on
    // that state. Don't have the token executor initiate sync because that depends on having a non-
    // empty list of side-effects. Note that if we're already executing a side-effect this
    // will have no effect because re-entrant side effects are almost impossible to reason about.
    // Reentrancy could happen like this:
    // performSideEffect
    //    [NSAlert run]
    //      (runloop)
    //        applicationDidResignActive
    //          encodeRestorableState
    //            performJoinedBlock
    //              executeSideEffectsImmediatelySyncingFirst (here)
    DLog(@"[side effects] %@ Execute side effects without syncing first", self.config.sessionGuid);
    [_tokenExecutor executeSideEffectsImmediatelySyncingFirst:NO];

    if (block) {
        DLog(@"start block");
        block(self.terminal, self, delegate);
        DLog(@"finish block");
    }
    // Run any side-effects enqueued by the block, taking advantage of the fact that state is in sync.
    DLog(@"[side effects] %@ Execute side effects without syncing first (2)", self.config.sessionGuid);
    [_tokenExecutor executeSideEffectsImmediatelySyncingFirst:NO];
    if (!wasPerformingJoinedBlock) {
        DLog(@"restore state");
        [delegate screenRestoreState:oldState];
    }
    [self loadConfigIfNeededFromDelegate:delegate];
    DLog(@"expect");
    [delegate screenSyncExpect:self];

    if (topmost && _screenNeedsUpdate) {
        [delegate screenUpdateDisplay:NO];
        _screenNeedsUpdate = NO;
    }

    [_joinState setPerformingJoinedBlock:wasPerformingJoinedBlock];
    DLog(@"done");
}

- (void)loadConfigIfNeededFromDelegate:(id<VT100ScreenDelegate>)delegate {
    DLog(@"begin");
    assert(self.performingJoinedBlock);
    VT100MutableScreenConfiguration *config = [delegate screenConfiguration];
    if (config.isDirty) {
        DLog(@"config is dirty");
        self.config = config;
    }
}

- (void)reallyPerformLightweightBlockWithJoinedThreads:(void (^ NS_NOESCAPE)(VT100ScreenMutableState *))block {
    // Set `performingJoinedBlock` to YES so that a side-effect that wants to join threads won't
    // deadlock.
    DLog(@"begin");
    const BOOL previousValue = [_joinState setPerformingJoinedBlock:YES];
    if (block) {
        block(self);
    }
    [_joinState setPerformingJoinedBlock:previousValue];
}

- (void)performBlockAsynchronously:(void (^ _Nullable)(VT100Terminal *terminal,
                                                       VT100ScreenMutableState *mutableState,
                                                       id<VT100ScreenDelegate> delegate))block {
    DLog(@"begin %@", [NSThread callStackSymbols]);
    [iTermGCD assertMainQueueSafe];
    id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;
    __weak __typeof(self) weakSelf = self;
    [_tokenExecutor scheduleHighPriorityTask:^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        block(strongSelf.terminal, strongSelf, delegate);
    }];
}

#pragma mark - State Restoration

- (void)encodeKittyGraphicsWithEncoder:(id<iTermEncoderAdapter>)encoder lineOffset:(long long)lineOffset {
    // Without job servers a restored session never reattaches to the program that knows the ids
    // of unplaced images, so nothing could place them again.
    [iTermKittyImageController encodeGraphicsWithEncoder:encoder
                                                 primary:_primaryKittyImageController
                                               alternate:self.altGrid ? _alternateKittyImageController : nil
                                              lineOffset:lineOffset
                              keepsUnplacedImagesWithIds:[iTermAdvancedSettingsModel runJobsInServers]];
}

- (void)restoreFromDictionary:(NSDictionary *)dictionary
     includeRestorationBanner:(BOOL)includeRestorationBanner
                   reattached:(BOOL)reattached
                    isArchive:(BOOL)isArchive
         largeContentProvider:(id<iTermLargeContentProvider>)largeContentProvider {
    // "…V2" is the current grid node key; "PrimaryGrid" is the pre-upgrade key,
    // still read so old saves restore their grid contents.
    const BOOL newFormat = (dictionary[@"PrimaryGridV2"] != nil || dictionary[@"PrimaryGrid"] != nil);
    if (!newFormat) {
        return;
    }
    if (!self.altGrid) {
        self.altGrid = [self.primaryGrid copy];

    }
    NSDictionary *screenState = dictionary[kScreenStateKey];
    if (screenState) {
        if ([screenState[kScreenStateCurrentGridIsPrimaryKey] boolValue]) {
            self.currentGrid = self.primaryGrid;
        } else {
            self.currentGrid = self.altGrid;
        }
    }

    if (screenState) {
        // New format
        [self restoreFromDictionary:dictionary
           includeRestorationBanner:includeRestorationBanner
               largeContentProvider:largeContentProvider];

        LineBuffer *lineBuffer = [[LineBuffer alloc] initWithDictionary:dictionary[@"LineBuffer"]
                                                       maintainBidiInfo:YES];
        lineBuffer.maintainBidiInfo = YES;
        [lineBuffer setMaxLines:self.maxScrollbackLines + self.height];
        // The absolute line number of the first saved line. Saved positions (marks, kitty
        // placements, the selection) are relative to it.
        const long long firstSavedAbsLine = self.cumulativeScrollbackOverflow;
        int linesDroppedByScrollbackLimit = 0;
        if (!self.unlimitedScrollback) {
            linesDroppedByScrollbackLimit = [lineBuffer dropExcessLinesWithWidth:self.width];
        }
        lineBuffer.delegate = self;
        self.linebuffer = lineBuffer;
        // Codes recorded for the history this replaces don't describe the restored one.
        [_imageCodesInHistory removeAllIndexes];
        // Before the banner, whose lines move the placements on the screen as any output would.
        [iTermKittyImageController restoreGraphicsFromContents:dictionary
                                                       primary:_primaryKittyImageController
                                                     alternate:_alternateKittyImageController
                                                    lineOffset:firstSavedAbsLine];
        if (linesDroppedByScrollbackLimit > 0) {
            // The scrollback limit is lower than when the contents were saved. Count the lines
            // dropped from the top as overflow so that saved positions stay on their text and
            // those on dropped lines are pruned. scrollbackOverflow is left alone: it tells the
            // view how far to move what it shows, and nothing has been shown yet.
            DLog(@"Restore dropped %d lines over the scrollback limit", linesDroppedByScrollbackLimit);
            self.cumulativeScrollbackOverflow += linesDroppedByScrollbackLimit;
            [_primaryKittyImageController scrollbackDidDropLinesWithFirstRetainedAbsLine:self.cumulativeScrollbackOverflow];
            [_alternateKittyImageController scrollbackDidDropLinesWithFirstRetainedAbsLine:self.cumulativeScrollbackOverflow];
        }
        if (!reattached) {
            // Only a program that is still running expects its scroll region back.
            [self.primaryGrid discardSavedScrollRegion];
            [self.altGrid discardSavedScrollRegion];
        }
    }
    // includeRestorationBanner is set exactly when the session's program did not survive, and in
    // that case restoreFromDictionary:includeRestorationBanner:largeContentProvider: shows the
    // main screen even if the session was saved on the alternate screen. The interval trees
    // restored below are then still arranged for the alternate screen, so they are rearranged
    // relative to the top of the screen as it was saved, because the banner appended next may
    // scroll the screen.
    const BOOL showMainScreenOfSessionSavedOnAlternateScreen =
        (screenState != nil &&
         ![screenState[kScreenStateCurrentGridIsPrimaryKey] boolValue] &&
         includeRestorationBanner);
    const long long savedScreenTopAbsLine = self.cumulativeScrollbackOverflow + self.numberOfScrollbackLines;
    if (includeRestorationBanner && [iTermAdvancedSettingsModel showSessionRestoredBanner]) {
        if (isArchive) {
            [self appendArchiveRestoredBanner];
        } else {
            [self appendSessionRestoredBanner];
        }
    }
    self.restoredCursorAbsLine = [self absLineOfCursor];
    self.restoredGridHeight = self.currentGrid.size.height;
    self.restoredCursorOffsetFromPreferred = self.currentGrid.cursor.y - self.currentGrid.preferredCursorPosition.y;

    if (screenState) {
        self.progress = [screenState[kScreenStateProgressKey] integerValue];
        // The program that put the bar up may be gone, and even if it is still
        // running it may never report again, so the bar expires like one it
        // just reported.
        self.progressGeneration += 1;
        const NSInteger progressGeneration = self.progressGeneration;
        const VT100ScreenProgress restoredProgress = self.progress;
        [self addDeferredSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenProgressWasRestored:restoredProgress generation:progressGeneration];
        } name:@"progress restored"];
        // OSC 133 aid: restore the open-aid stack. marksByAid rebuilds from
        // this in fixUpDeserializedIntervalTree:'s aid pass.
        [self.openAidStack removeAllObjects];
        NSArray<NSString *> *restoredAidStack = [NSArray castFrom:screenState[kScreenStateOpenAidStackKey]];
        if (restoredAidStack.count > 0) {
            for (id obj in restoredAidStack) {
                if ([obj isKindOfClass:[NSString class]]) {
                    [self.openAidStack addObject:obj];
                }
            }
            RLog(@"restoreFromDictionary: restored openAidStack=%@", self.openAidStack);
        } else {
            DLog(@"restoreFromDictionary: no openAidStack in saved state (pre-feature or empty)");
        }
        [self.blockStartAbsLine it_mergeFrom:[NSDictionary castFrom:screenState[kScreenStateBlockStartAbsLineKey]] ?: @{}];
        self.blocksGeneration = 1;
        self.protectedMode = [screenState[kScreenStateProtectedMode] unsignedIntegerValue];
        [_promptStateMachine loadPromptStateDictionary:screenState[kScreenStatePromptStateKey]];
        [self.tabStops removeAllObjects];
        [self.tabStops addObjectsFromArray:screenState[kScreenStateTabStopsKey]];
        DLog(@"Restored tabstops: %@", self.tabStops);

        [self.terminal setStateFromDictionary:screenState[kScreenStateTerminalKey]];
        NSArray<NSNumber *> *array = screenState[kScreenStateLineDrawingModeKey];
        for (int i = 0; i < NUM_CHARSETS && i < array.count; i++) {
            [self setCharacterSet:i usesLineDrawingMode:array[i].boolValue];
        }

        NSString *guidOfLastCommandMark = screenState[kScreenStateLastCommandMarkKey];
        if (reattached) {
            [self setCommandStartCoordWithoutSideEffects:VT100GridAbsCoordMake([screenState[kScreenStateCommandStartXKey] intValue],
                                                                               [screenState[kScreenStateCommandStartYKey] longLongValue])];
            self.startOfRunningCommandOutput = [screenState[kScreenStateNextCommandOutputStartKey] gridAbsCoord];
            // Conservatively assume a restored command may already have produced output, so we don’t
            // scroll its restored screen into history if it repaints by moving the cursor up.
            self.appendedTextSinceCommandExecuted = YES;
        }
        self.cursorVisible = [screenState[kScreenStateCursorVisibleKey] boolValue];
        self.trackCursorLineMovement = [screenState[kScreenStateTrackCursorLineMovementKey] boolValue];
        self.lastCommandOutputRange = [screenState[kScreenStateLastCommandOutputRangeKey] gridAbsCoordRange];
        self.shellIntegrationInstalled = [screenState[kScreenStateShellIntegrationInstalledKey] boolValue];


        // Try graph decoding first (new format with delta encoding), fall back to dictionary format.
        // Decoded RCs come back unbound — fixUpDeserializedIntervalTree:
        // binds the progenitors' RCs to `self` (mutation pool), and the
        // EventuallyConsistentIntervalTree's add side effect binds the
        // doppelgangers' RCs to the main pool when each mark goes into
        // the derivative tree.
        NSDictionary *intervalTreeDict = screenState[kScreenStateIntervalTreeKey];
        if (![self.mutableIntervalTree restoreFromGraphRecord:intervalTreeDict
                                                       offset:0
                                         largeContentProvider:largeContentProvider]) {
            [self.mutableIntervalTree restoreFromDictionary:intervalTreeDict];
        }
        [self fixUpDeserializedIntervalTree:self.mutableIntervalTree
                                    visible:YES
                      guidOfLastCommandMark:guidOfLastCommandMark
                    progenitorRCDataSource:(id<iTermResilientCoordinateDataSource>)self
                          mainRCDataSource:(id<iTermResilientCoordinateDataSource>)self.mainThreadCopy];
        // Restore populates the tree with VT100RemoteHost marks generically (not
        // via -setRemoteHost:), so drop any cached -lastRemoteHost. Cold path, but
        // cheap insurance if something reads the host on this instance post-restore.
        _lastRemoteHostCacheValid = NO;

        NSDictionary *savedIntervalTreeDict = screenState[kScreenStateSavedIntervalTreeKey];
        if (![self.mutableSavedIntervalTree restoreFromGraphRecord:savedIntervalTreeDict
                                                             offset:0
                                               largeContentProvider:largeContentProvider]) {
            [self.mutableSavedIntervalTree restoreFromDictionary:savedIntervalTreeDict];
        }
        // Saved-tree marks bind to the saved-tree RC pool (its own guid) so
        // their RCs receive the saved-tree resize broadcast — never the
        // primary-tree one.
        [self fixUpDeserializedIntervalTree:self.mutableSavedIntervalTree
                                    visible:NO
                      guidOfLastCommandMark:guidOfLastCommandMark
                    progenitorRCDataSource:(id<iTermResilientCoordinateDataSource>)self.savedTreeMutationThreadDataSource
                          mainRCDataSource:(id<iTermResilientCoordinateDataSource>)self.savedTreeMainThreadDataSource];
        if (showMainScreenOfSessionSavedOnAlternateScreen) {
            [self leaveAlternateScreenOfRestoredSessionWithScreenTopAbsLine:savedScreenTopAbsLine];
        }

        Interval *interval = [self lastPromptMark].entry.interval;
        if (interval) {
            const VT100GridRange gridRange = [self lineNumberRangeOfInterval:interval];
            self.lastPromptLine = gridRange.location + self.cumulativeScrollbackOverflow;
        }

        [self reloadMarkCache];
        [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
            [delegate screenSendModifiersDidChange];
        } name:@"restore from dictionary"];

        if (gDebugLogging) {
            DLog(@"Notes after restoring with width=%@", @(self.width));
            for (id<IntervalTreeObject> object in self.intervalTree.allObjects) {
                if (![object isKindOfClass:[PTYAnnotation class]]) {
                    continue;
                }
                DLog(@"Note has coord range %@", VT100GridCoordRangeDescription([self coordRangeForInterval:object.entry.interval]));
            }
            DLog(@"------------ end -----------");
        }
    }
    if (self.currentGrid == self.altGrid) {
        // The alternate screen is in use without having been switched to, so its store starts
        // recording the scrollback lines it writes from here.
        [_alternateKittyImageController screenWasShownWithScreenTop:self.kittyScreenTopAbsLine];
    }
}

// A session saved while the alternate screen was shown and restored without its program shows
// the main screen. This does to the interval trees what leaving the alternate screen does: the
// objects on the alternate screen, which belong to the program that is gone, are hidden and moved
// into the saved interval tree, and the main screen's objects (annotations, marks, folds,
// portholes), which were kept in the saved interval tree, move into the main one, where
// annotations get their views. screenTopAbsLine is the absolute line that was the top of the
// screen when the session was saved; the restoration banner may have scrolled the screen since.
- (void)leaveAlternateScreenOfRestoredSessionWithScreenTopAbsLine:(long long)screenTopAbsLine {
    const int screenOrigin = (int)(screenTopAbsLine - self.cumulativeScrollbackOverflow);
    DLog(@"Leave the alternate screen of a restored session whose screen top was at %@ (screen origin %@)",
         @(screenTopAbsLine), @(screenOrigin));
    [self hideOnScreenNotesAndTruncateSpannersWithScreenOrigin:screenOrigin];
    [self swapOnscreenIntervalTreeObjectsWithScreenOrigin:screenOrigin];
    // The swap moved on-screen folds between the primary and saved interval trees.
    _foldCacheDirty = YES;
}

- (dispatch_queue_t)queueForTesting {
    return _queue;
}

- (long long)absLineOfCursor {
    return [self absLineOfGridRow:self.currentGrid.cursor.y];
}

- (long long)absLineOfGridRow:(int)row {
    return self.cumulativeScrollbackOverflow + self.numberOfScrollbackLines + row;
}

- (void)appendArchiveRestoredBanner {
    [self appendRestoredBanner:NSLocalizedStringWithDefaultValue(@"ScreenRestore.ArchiveRestoredBanner", nil, [NSBundle mainBundle], @"Archive Restored", @"Banner shown when an archived session is restored")];
}

- (void)appendSessionRestoredBanner {
    NSDateFormatter *dateFormatter = [[NSDateFormatter alloc] init];
    dateFormatter.dateStyle = NSDateFormatterMediumStyle;
    dateFormatter.timeStyle = NSDateFormatterShortStyle;
    NSString *message = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"ScreenRestore.SessionRestoredBanner", nil, [NSBundle mainBundle], @"Session Contents Restored on %@", @"Banner shown when session contents are restored; %@ is the date"), [dateFormatter stringFromDate:[NSDate date]]];
    [self appendRestoredBanner:message];
}

- (void)appendRestoredBanner:(NSString *)message {
    [self appendBannerMessage:message];

    // The banner leaves the preferred cursor position on its own last row and
    // the cursor at the start of the row after it, which is where the restored
    // session's output belongs. Adding the banner's height to the preferred
    // position instead would count the rows above it twice, leaving a blank row
    // when the cursor had been mid-line or the banner wrapped.
    DLog(@"Banner appended. Preferred cursor position %@ -> cursor %@",
         VT100GridCoordDescription(self.currentGrid.preferredCursorPosition),
         VT100GridCoordDescription(self.currentGrid.cursor));
    self.currentGrid.preferredCursorPosition = self.currentGrid.cursor;
}

- (void)appendBannerMessage:(NSString *)message {
    [self performBlockWithoutTriggers:^{
        [self reallyAppendBannerMessage:message];
    }];
}

- (void)reallyAppendBannerMessage:(NSString *)message {
    RLog(@"Append banner %@", RLogRedact(message, [NSString stringWithFormat:@"[%@ characters]", @(message.length)]));
    // Save graphic rendition. Set to system message color.
    const VT100GraphicRendition saved = self.terminal.graphicRendition;

    if (self.currentGrid.cursor.x > 0) {
        [self appendCarriageReturnLineFeed];
    }

    {
        VT100GraphicRendition temp = saved;
        temp.fgColorMode = ColorModeAlternate;
        temp.fgColorCode = ALTSEM_SYSTEM_MESSAGE;
        temp.bgColorMode = ColorModeAlternate;
        temp.bgColorCode = ALTSEM_SYSTEM_MESSAGE;
        self.terminal.graphicRendition = temp;
        [self.terminal updateDefaultChar];
        self.currentGrid.defaultChar = self.terminal.defaultChar;

        [self eraseLineBeforeCursor:YES afterCursor:YES decProtect:NO];
        [self appendStringAtCursor:message];

        self.currentGrid.cursorX = 0;
        self.currentGrid.preferredCursorPosition = self.currentGrid.cursor;

        self.terminal.graphicRendition = saved;
        [self.terminal updateDefaultChar];
        self.currentGrid.defaultChar = self.terminal.defaultChar;
    }

    [self appendCarriageReturnLineFeed];
}

// Link references to marks in CapturedOutput (for the lines where output was captured) to the deserialized mark.
// Link marks for commands to CommandUse objects in command history.
// Notify delegate of annotations so they get added as subviews, and set the delegate of not view controllers to self.
// Materialize portholes.
- (void)fixUpDeserializedIntervalTree:(iTermEventuallyConsistentIntervalTree *)intervalTree
                              visible:(BOOL)visible
                guidOfLastCommandMark:(NSString *)guidOfLastCommandMark
                  progenitorRCDataSource:(id<iTermResilientCoordinateDataSource>)progenitorRCDataSource
                       mainRCDataSource:(id<iTermResilientCoordinateDataSource>)mainRCDataSource {
    assert(self.performingJoinedBlock);
    // Restoration deserializes fold marks straight into the tree at fresh coordinates, bypassing the
    // interactive create path, so the cached bottommost-fold line must be recomputed.
    _foldCacheDirty = YES;
    id<VT100RemoteHostReading> lastRemoteHost = nil;
    NSMutableDictionary<NSString *, id<CapturedOutputReading>> *markGuidToCapturedOutput = [NSMutableDictionary dictionary];
    // Collect maps for ResilientCoordinate fold/porthole resolution. Decoded
    // RCs that referenced a fold or porthole come up in .unresolvedFold /
    // .unresolvedPorthole; we hand them their target marks after the first
    // pass below has seen every object in this tree.
    NSMutableDictionary<NSString *, iTermFoldMark *> *foldMarksByGuid = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, PortholeMark *> *portholeMarksByGuid = [NSMutableDictionary dictionary];
    NSMutableArray<id<iTermResilientCoordinateHolder>> *rcHolders = [NSMutableArray array];
    for (NSArray *objects in [intervalTree forwardLimitEnumerator]) {
        for (id<IntervalTreeImmutableObject> object in objects) {
            // Decoded marks come back with `.unresolvedCoord` /
            // `.unresolvedFold` / `.unresolvedPorthole` RCs. Collect
            // every holder so we can bind the progenitors' RCs to
            // `self` (mutation pool) at the end of this pass. The
            // EventuallyConsistentIntervalTree's add side effect (already
            // queued by restoreFromGraphRecord's tree.addObject) binds the
            // doppelgangers' RCs to the main pool when each side effect
            // fires.
            if ([object conformsToProtocol:@protocol(iTermResilientCoordinateHolder)]) {
                [rcHolders addObject:(id<iTermResilientCoordinateHolder>)object];
            }
            if ([object isKindOfClass:[VT100RemoteHost class]]) {
                lastRemoteHost = (id<VT100RemoteHostReading>)object;
            } else if ([object isKindOfClass:[VT100ScreenMark class]]) {
                id<VT100ScreenMarkReading> screenMark = (id<VT100ScreenMarkReading>)object;
                if (screenMark.isPrompt) {
                    self.hasSeenPromptMark = YES;
                }
                // Breaking the rules here because I don't want the doppelganger to get a delegate.
                ((VT100ScreenMark *)screenMark).delegate = self;
                // If |capturedOutput| is not empty then this mark is a command, some of whose output
                // was captured. The iTermCapturedOutputMarks will come later so save the GUIDs we need
                // in markGuidToCapturedOutput and they'll get backfilled when found.
                for (id<CapturedOutputReading> capturedOutput in screenMark.capturedOutput) {
                    if (capturedOutput.markGuid) {
                        markGuidToCapturedOutput[capturedOutput.markGuid] = capturedOutput;
                    }
                }
                if (screenMark.firstLineOfCommand) {
                    // Find the matching object in command history and link it.
                    id<VT100RemoteHostReading> lastRemoteHostDoppelganger = lastRemoteHost.doppelganger;
                    id<VT100ScreenMarkReading> screenMarkDoppelganger = screenMark.doppelganger;
                    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
                        [delegate screenUpdateCommandUseWithGuid:screenMark.guid
                                                          onHost:lastRemoteHostDoppelganger
                                                   toReferToMark:screenMarkDoppelganger];
                    } name:@"fix up deserialized interval tree 1"];
                }
                // guidOfLastCommandMark is nil when no command mark was saved; the helper gives
                // what -isEqualToString: gave for nil.
                if (iTermObjectIsEqualToString(screenMark.guid, guidOfLastCommandMark)) {
                    self.lastCommandMark = screenMark;
                }
                if (screenMark.name) {
                    [self.namedMarks addObject:screenMark];
                    self.namedMarksDirty = YES;
                }
            } else if ([object isKindOfClass:[iTermCapturedOutputMark class]]) {
                // This mark represents a line whose output was captured. Find the preceding command
                // mark that has a CapturedOutput corresponding to this mark and fill it in.
                id<iTermCapturedOutputMarkReading> capturedOutputMark = (id<iTermCapturedOutputMarkReading>)object;
                id<CapturedOutputReading> capturedOutput = markGuidToCapturedOutput[capturedOutputMark.guid];
                if (capturedOutput) {
                    [intervalTree mutateObject:capturedOutputMark
                                         block:^(id<IntervalTreeObject> obj) {
                        if (obj == (iTermCapturedOutputMark *)capturedOutputMark) {
                            ((CapturedOutput *)capturedOutput).mark = capturedOutputMark;
                        } else {
                            ((CapturedOutput *)capturedOutput.doppelganger).mark = (iTermCapturedOutputMark *)obj;
                        }
                    }];
                } else {
                    DLog(@"No mark");
                }
            } else if ([object isKindOfClass:[PTYAnnotation class]]) {
                id<PTYAnnotationReading> note = (id<PTYAnnotationReading>)[object doppelganger];
                if (visible) {
                    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
                        [delegate screenDidAddNote:note focus:NO visible:YES];
                    } name:@"fix up deserialized interval tree 2"];
                }
            } else if ([object isKindOfClass:[iTermImageMark class]]) {
                id<iTermImageMarkReading> imageMark = (id<iTermImageMarkReading>)object;
                ScreenCharClearProvisionalFlagForImageWithCode(imageMark.imageCode.intValue);
            } else if ([object isKindOfClass:[iTermFoldMark class]]) {
                iTermFoldMark *foldMark = (iTermFoldMark *)object;
                [foldMark recursivelyClearProvisionalFlagForSavedImageMarks];
                if (foldMark.guid) {
                    // Store PROGENITORS in the map. Mutation-pool RCs hold
                    // progenitor fold marks; main-pool RCs hold doppelganger
                    // fold marks. The doppelganger pass below transforms via
                    // `.doppelganger` for the main-pool lookup.
                    foldMarksByGuid[foldMark.guid] = foldMark;
                }
            } else if ([object isKindOfClass:[PortholeMark class]]) {
                PortholeMark *portholeMark = (PortholeMark *)object;
                if (portholeMark.guid) {
                    portholeMarksByGuid[portholeMark.guid] = portholeMark;
                }
            }
        }
    }

    // Pass 2: bind + resolve PROGENITORS' RCs against `self` (mutation pool).
    // The doppelganger pass below mirrors this for the main pool. Must run
    // inside the joined block so no main-thread observer interleaves.
    assert(self.performingJoinedBlock);

    if (rcHolders.count == 0) {
        return;
    }

    for (id<iTermResilientCoordinateHolder> holder in rcHolders) {
        [holder bindUnresolvedResilientCoordinatesToDataSource:progenitorRCDataSource];
    }
    iTermFoldMark * _Nullable (^progenitorFoldLookup)(NSString *) =
        ^iTermFoldMark * _Nullable(NSString *guid) {
            return foldMarksByGuid[guid];  // progenitor
        };
    PortholeMark * _Nullable (^progenitorPortholeLookup)(NSString *) =
        ^PortholeMark * _Nullable(NSString *guid) {
            return portholeMarksByGuid[guid];  // progenitor
        };
    for (id<iTermResilientCoordinateHolder> holder in rcHolders) {
        VT100ScreenMark *mark = [VT100ScreenMark castFrom:holder];
        if (!mark) {
            continue;
        }
        [mark resolveUnresolvedRCsWithFoldMarkLookup:progenitorFoldLookup
                                  portholeMarkLookup:progenitorPortholeLookup];
    }

    // Pass 3: bind + resolve DOPPELGANGERS' RCs against the main pool.
    // EventuallyConsistentIntervalTree's add-side-effect hook already
    // calls bind on the doppelganger when each holder is added to the
    // derivative tree, but bind is idempotent. We do it here too so the
    // doppelganger's fold/porthole resolution can happen synchronously
    // in the joined block — otherwise a main-thread paint between the
    // joined block ending and the add side-effect firing could observe
    // unresolved fold/porthole endpoints on the doppelganger.
    id<iTermResilientCoordinateDataSource> mainDS = mainRCDataSource;
    if (!mainDS) {
        return;
    }
    iTermFoldMark * _Nullable (^doppelgangerFoldLookup)(NSString *) =
        ^iTermFoldMark * _Nullable(NSString *guid) {
            iTermFoldMark *progenitor = foldMarksByGuid[guid];
            return (iTermFoldMark *)progenitor.doppelganger;
        };
    PortholeMark * _Nullable (^doppelgangerPortholeLookup)(NSString *) =
        ^PortholeMark * _Nullable(NSString *guid) {
            PortholeMark *progenitor = portholeMarksByGuid[guid];
            return (PortholeMark *)progenitor.doppelganger;
        };
    for (id<iTermResilientCoordinateHolder> holder in rcHolders) {
        VT100ScreenMark *mark = [VT100ScreenMark castFrom:holder];
        if (!mark) {
            continue;
        }
        VT100ScreenMark *dop = (VT100ScreenMark *)mark.doppelganger;
        [dop bindUnresolvedResilientCoordinatesToDataSource:mainDS];
        [dop resolveUnresolvedRCsWithFoldMarkLookup:doppelgangerFoldLookup
                                 portholeMarkLookup:doppelgangerPortholeLookup];
    }
    // Rebuild OSC 133 aid registry + open-aid stack from the restored marks.
    // marksByAid is intentionally not serialized to avoid drift between the
    // saved dict and the actual interval-tree state; reconstruct it here so
    // any subsequent D;aid=X close-by-aid path finds its target.
    [self rebuildAidStateFromIntervalTree];
}

// Drop registry entries whose mark is no longer in the tree. The bulk
// paths (clearScrollbackBuffer, clearBufferSavingPrompt:, etc.) call
// this after their interval-tree mutations to keep marksByAid +
// openAidStack in sync with reality.
- (void)pruneAidRegistry {
    DLog(@"pruneAidRegistry begin: marksByAid.count=%@ openAidStack=%@",
         @(self.marksByAid.count), self.openAidStack);
    NSMutableArray<NSString *> *survivingStack = [NSMutableArray array];
    for (NSString *aid in self.openAidStack) {
        VT100ScreenMark *m = self.marksByAid[aid];
        if (m == nil || m.entry == nil) {
            DLog(@"pruneAidRegistry: dropping aid=%@ (mark=%@ entry=%@)",
                 aid, m, m.entry);
            [self.marksByAid removeObjectForKey:aid];
            continue;
        }
        [survivingStack addObject:aid];
    }
    [self.openAidStack removeAllObjects];
    [self.openAidStack addObjectsFromArray:survivingStack];
    // Also drop any marksByAid entries not in the (now-pruned) stack —
    // defensive against scenarios where an entry was added without going
    // through setPromptStartLine:.
    NSMutableArray<NSString *> *orphans = [NSMutableArray array];
    NSSet<NSString *> *liveAids = [NSSet setWithArray:self.openAidStack];
    for (NSString *aid in self.marksByAid.allKeys) {
        if (![liveAids containsObject:aid]) {
            [orphans addObject:aid];
        }
    }
    for (NSString *aid in orphans) {
        DLog(@"pruneAidRegistry: dropping orphan marksByAid[%@] (not in stack)", aid);
        [self.marksByAid removeObjectForKey:aid];
    }
    DLog(@"pruneAidRegistry end: marksByAid.count=%@ openAidStack=%@",
         @(self.marksByAid.count), self.openAidStack);
}

// Rebuild marksByAid from the (already-restored) openAidStack. The stack
// is the source of truth for which aids are open; we just need to map
// each aid back to the matching mark in the freshly-restored interval
// tree. Aids in the stack whose mark didn't survive restoration get
// dropped from the stack too — they can't be opened anymore.
//
// Doesn't rely on mark.endDate as an "is open" signal: that field is
// asynchronously stamped by assignCurrentCommandEndDate (which fires on
// the NEXT prompt-start) and isn't a reliable open/closed flag at
// arbitrary save points.
- (void)rebuildAidStateFromIntervalTree {
    RLog(@"rebuildAidStateFromIntervalTree begin: restoredStack=%@", self.openAidStack);
    [self.marksByAid removeAllObjects];
    if (self.openAidStack.count == 0) {
        DLog(@"rebuildAidStateFromIntervalTree: empty stack, nothing to rebuild");
        return;
    }
    // Single tree walk into an aid → mark dictionary.
    NSMutableDictionary<NSString *, VT100ScreenMark *> *byAid =
        [NSMutableDictionary dictionary];
    NSEnumerator *enumerator = [self.intervalTree forwardLimitEnumerator];
    NSArray *objects = [enumerator nextObject];
    while (objects) {
        for (id obj in objects) {
            if (![obj isKindOfClass:[VT100ScreenMark class]]) {
                continue;
            }
            VT100ScreenMark *mark = obj;
            if (mark.aid != nil) {
                byAid[mark.aid] = mark;
            }
        }
        objects = [enumerator nextObject];
    }
    DLog(@"rebuildAidStateFromIntervalTree: found %@ aid'd marks in tree: %@",
         @(byAid.count), byAid.allKeys);
    // Walk the stored stack: for every aid whose mark survived, populate
    // marksByAid. Aids that lost their mark drop out of the stack.
    NSMutableArray<NSString *> *survivingStack = [NSMutableArray array];
    for (NSString *aid in self.openAidStack) {
        VT100ScreenMark *mark = byAid[aid];
        if (mark == nil) {
            DLog(@"rebuildAidStateFromIntervalTree: aid=%@ lost its mark during "
                 @"restoration; dropping from stack", aid);
            continue;
        }
        self.marksByAid[aid] = mark;
        [survivingStack addObject:aid];
    }
    [self.openAidStack removeAllObjects];
    [self.openAidStack addObjectsFromArray:survivingStack];
    DLog(@"rebuildAidStateFromIntervalTree end: marksByAid.count=%@ openAidStack=%@",
         @(self.marksByAid.count), self.openAidStack);
}


- (void)restoreFromDictionary:(NSDictionary *)dictionary
     includeRestorationBanner:(BOOL)includeRestorationBanner
         largeContentProvider:(id<iTermLargeContentProvider>)largeContentProvider {
    const BOOL onPrimary = (self.currentGrid == self.primaryGrid);
    self.primaryGrid.delegate = nil;
    self.altGrid.delegate = nil;
    self.altGrid = nil;

    // Prefer the current "…V2" key; fall back to the pre-upgrade "PrimaryGrid" key.
    // The content generation is restored from the grid's own POD. A pre-upgrade save
    // lacks that key; such a grid starts at generation 0 and is re-saved under the
    // "…V2" key as a fresh node, so no migration fallback is needed.
    NSString *primaryGridKey = dictionary[@"PrimaryGridV2"] ? @"PrimaryGridV2" : @"PrimaryGrid";
    self.primaryGrid = [[VT100Grid alloc] initWithDictionary:dictionary[primaryGridKey]
                                                    delegate:self];
    self.primaryGrid.defaultChar = self.terminal.defaultChar;
    if (!self.primaryGrid) {
        // This is to prevent a crash if the dictionary is bad (i.e., non-backward compatible change in a future version).
        self.primaryGrid = [[VT100Grid alloc] initWithSize:VT100GridSizeMake(2, 2) delegate:self];
    }
    NSString *altGridKey = dictionary[@"AltGridV2"] ? @"AltGridV2" : @"AltGrid";
    NSDictionary *altGrid = dictionary[altGridKey];
    if ([altGrid count]) {
        self.altGrid = [[VT100Grid alloc] initWithDictionary:dictionary[altGridKey]
                                                    delegate:self];
    }
    if (!self.altGrid) {
        self.altGrid = [[VT100Grid alloc] initWithSize:self.primaryGrid.size delegate:self];
    }
    self.altGrid.defaultChar = self.terminal.defaultChar;
    if (onPrimary || includeRestorationBanner) {
        self.currentGrid = self.primaryGrid;
    } else {
        self.currentGrid = self.altGrid;
    }
}

// Restores the terminal state captured in -[VT100ScreenState savedState] when
// SSH integration began. This is the SSH-integration counterpart to -[PTYSession
// maybeResetTerminalStateOnHostChange:]: on a conductor unhook we put the exact
// pre-ssh terminal state back (Mouse Mode, Report Focus, Bracketed Paste, DEC
// 2048, colors, tab stops, charsets, ...) rather than heuristically guessing
// which modes to turn off. Because this exact restore supersedes that heuristic,
// the heuristic is skipped for SSH-integration host changes (the
// viaSSHIntegration gate in -[PTYSession screenCurrentHostDidChange:pwd:viaSSHIntegration:]).
- (void)restoreFromSavedState:(NSDictionary *)terminalState {
    NSDictionary *terminalDict = [NSDictionary castFrom:terminalState[VT100ScreenTerminalStateKeyVT100Terminal]];
    if (terminalDict) {
        // The wholesale terminal-state restore that stands in for the non-ssh
        // path's mode cleanup.
        [_terminal setStateFromDictionary:terminalDict];
    }
    NSData *colorData = [NSData castFrom:terminalState[VT100ScreenTerminalStateKeySavedColors]];
    if (colorData) {
        VT100SavedColorsSlot *slot = [VT100SavedColorsSlot fromData:colorData];
        if (slot) {
            [self setColorsFromDictionary:slot.indexedColorsDictionary harmonize:self.colorMap.harmonize];
        }
    }
    NSArray *tabStopsArray = [NSArray castFrom:terminalState[VT100ScreenTerminalStateKeyTabStops]];
    if (tabStopsArray) {
        [self setTabStops:[NSMutableSet setWithArray:tabStopsArray]];
    }
    NSArray *lineDrawingCharsetsArray = terminalState[VT100ScreenTerminalStateKeyLineDrawingCharacterSets];
    if (lineDrawingCharsetsArray) {
        [self setCharsetUsesLineDrawingMode:[NSMutableSet setWithArray:lineDrawingCharsetsArray]];
    }
    NSDictionary *remoteHostDictionary = [NSDictionary castFrom:terminalState[VT100ScreenTerminalStateKeyRemoteHost]];
    VT100RemoteHost *remoteHost = remoteHostDictionary ? [[VT100RemoteHost alloc] initWithDictionary:remoteHostDictionary] : nil;
    if (remoteHost) {
        // Restore the pre-ssh host with its serialized locality intact.
        // viaSSHIntegration:YES is only for the host-change side-effect
        // semantics (this is a restore driven by the conductor unhook, not
        // entering a new host); it must not re-stamp a restored localhost host
        // as remote, which is why we pass the deserialized locality explicitly.
        [self setHost:remoteHost.hostname
                 user:remoteHost.username
    viaSSHIntegration:YES
             locality:remoteHost.localityState
     localityVerified:remoteHost.localityVerified
           completion:^{}];
    } else {
        // No saved remote host: fall back to the resolving path, which backfills
        // host/user from the current host.
        [self setHost:nil user:nil viaSSHIntegration:YES completion:^{}];
    }
    NSString *path = [NSString castFrom:terminalState[VT100ScreenTerminalStateKeyPath]];
    if (path) {
        // A restore (conductor unhook), not a live shell-integration OSC 7: no
        // 133;A follows, so establish the prompt as before.
        [self setPathFromURL:path fromShellIntegration:NO verifiedLocalhost:NO];
    }
}

#pragma mark - iTermMarkDelegate

- (void)markDidBecomeCommandMark:(id<VT100ScreenMarkReading>)mark {
    [self assertOnMutationThread];
    RLog(@"mark %@ became command mark", RLogRedact(mark, mark.redactedDescription));
    if (mark.entry.interval.location > self.lastCommandMark.entry.interval.location) {
        DLog(@"Set last command mark to %@", mark);
        self.lastCommandMark = mark;
    }
}

#pragma mark - Inline Images

static BOOL VT100ScreenCrossesBigFileDownloadThreshold(NSInteger sizeBefore, NSInteger afterSize) {
    return sizeBefore < VT100ScreenBigFileDownloadThreshold && afterSize >= VT100ScreenBigFileDownloadThreshold;
}

- (BOOL)confirmBigDownloadWithBeforeSize:(NSInteger)sizeBefore
                               afterSize:(NSInteger)afterSize
                                    name:(NSString *)name
                                delegate:(id<VT100ScreenDelegate>)delegate
                                   queue:(dispatch_queue_t)queue
                                unpauser:(iTermTokenExecutorUnpauser *)unpauser {
    if (VT100ScreenCrossesBigFileDownloadThreshold(sizeBefore, afterSize)) {
        if (![delegate screenConfirmDownloadNamed:name
                                    canExceedSize:VT100ScreenBigFileDownloadThreshold]) {
            RLog(@"Aborting big download");
            __weak __typeof(self) weakSelf = self;
            dispatch_async(queue, ^{
                [weakSelf stopTerminalReceivingFile];
                [unpauser unpause];
            });
            return NO;
        }
    }
    [unpauser unpause];
    return YES;
}

- (void)stopTerminalReceivingFile {
    [self.terminal stopReceivingFile];
    [self fileReceiptEndedUnexpectedly];
}

- (void)fileReceiptEndedUnexpectedly {
    self.inlineImageHelper = nil;
    // Delegate may join to call [terminal stopReceivingFile], so use unamanged to avoid reentrancy.
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate,
                                         iTermTokenExecutorUnpauser * _Nonnull unpauser) {
        [delegate screenFileReceiptEndedUnexpectedly];
        [unpauser unpause];
    } name:@"file receipt ended unexpectedly"];
}

- (void)appendNativeImageAtCursorWithName:(NSString *)name width:(int)width {
    VT100InlineImageHelper *helper = [[VT100InlineImageHelper alloc] initWithNativeImageNamed:name
                                                                                spanningWidth:width
                                                                                  scaleFactor:self.config.backingScaleFactor];
    helper.delegate = self;
    [helper writeToGrid:self.currentGrid];
}
// TODO: Check what happens with tmux and double width chars
- (void)setHistory:(TmuxHistory *)history {
    // This is way more complicated than it should be to work around something dumb in tmux.
    // It pads lines in its history with trailing spaces, which we'd like to trim. More importantly,
    // we need to trim empty lines at the end of the history because that breaks how we move the
    // screen contents around on resize. So we take the history from tmux, append it to a temporary
    // line buffer, grab each wrapped line and trim spaces from it, and then append those modified
    // line (excluding empty ones at the end) to the real line buffer.
    [self clearBufferWithoutTriggersSavingPrompt:YES];
    // The count of lines scrolled since the screen was last cleared is unknown until -setTmuxState:.
    [self.tmuxScrolledLines forget];
    LineBuffer *temp = [[LineBuffer alloc] init];
    temp.mayHaveDoubleWidthCharacter = YES;
    self.linebuffer.mayHaveDoubleWidthCharacter = YES;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    // TODO(externalAttributes): Add support for external attributes here. This is only used by tmux at the moment.
    iTermMetadata metadata;
    iTermMetadataInit(&metadata, now, NO, nil, iTermLineAttributeSingleWidth);
    for (NSData *chars in history.data) {
        screen_char_t *line = (screen_char_t *) [chars bytes];
        const int len = [chars length] / sizeof(screen_char_t);
        screen_char_t continuation;
        if (len) {
            continuation = line[len - 1];
            continuation.code = EOL_HARD;
        } else {
            memset(&continuation, 0, sizeof(continuation));
        }
        if (history.rtlFound && [iTermPreferences bidiEnabled]) {
            metadata.rtlFound = AnnotateRightToLeftInScreenChars(line, len);
        }
        [temp appendLine:line
                  length:len
                 partial:NO
                   width:self.currentGrid.size.width
                metadata:iTermMetadataMakeImmutable(metadata)
            continuation:continuation];
    }
    NSMutableArray<ScreenCharArray *> *wrappedLines = [NSMutableArray array];
    int n = [temp numLinesWithWidth:self.currentGrid.size.width];
    int numberOfConsecutiveEmptyLines = 0;
    for (int i = 0; i < n; i++) {
        ScreenCharArray *line = [temp wrappedLineAtIndex:i
                                                   width:self.currentGrid.size.width
                                            continuation:NULL];
        if (line.eol == EOL_HARD) {
            [self stripTrailingSpaceFromLine:line];
            if (line.length == 0) {
                ++numberOfConsecutiveEmptyLines;
            } else {
                numberOfConsecutiveEmptyLines = 0;
            }
        } else {
            numberOfConsecutiveEmptyLines = 0;
        }
        [wrappedLines addObject:line];
    }
    for (int i = 0; i < n - numberOfConsecutiveEmptyLines; i++) {
        ScreenCharArray *line = [wrappedLines objectAtIndex:i];
        screen_char_t continuation = { 0 };
        if (line.length) {
            continuation = line.line[line.length - 1];
        }
        [self.linebuffer appendLine:line.line
                             length:line.length
                            partial:(line.eol != EOL_HARD)
                              width:self.currentGrid.size.width
                           metadata:line.metadata
                       continuation:continuation];
    }
    [self.linebuffer commitLastBlock];
    if (!self.unlimitedScrollback) {
        [self.linebuffer dropExcessLinesWithWidth:self.currentGrid.size.width];
    }

    // We don't know the cursor position yet but give the linebuffer something
    // so it doesn't get confused in restoreScreenFromScrollback.
    [self.linebuffer setCursor:0];
    [self.currentGrid restoreScreenFromLineBuffer:self.linebuffer
                                  withDefaultChar:[self.currentGrid defaultChar]
                                maxLinesToRestore:MIN([self.linebuffer numLinesWithWidth:self.currentGrid.size.width],
                                                      self.currentGrid.size.height - numberOfConsecutiveEmptyLines)];
}

- (void)stripTrailingSpaceFromLine:(ScreenCharArray *)line {
    const screen_char_t *p = line.line;
    int len = line.length;
    for (int i = len - 1; i >= 0; i--) {
        // TODO: When I add support for URLs to tmux, don't pass 0 here - pass the URL code instead.
        if (p[i].code == ' ' && ScreenCharHasDefaultAttributesAndColors(p[i], 0)) {
            len--;
        } else {
            break;
        }
    }
    line.length = len;
}

- (void)setAltScreen:(NSArray<NSData *> *)lines {
    self.linebuffer.mayHaveDoubleWidthCharacter = YES;
    if (!self.altGrid) {
        self.altGrid = [self.primaryGrid copy];
    }

    // Initialize alternate screen to be empty
    // altGrid is either a fresh copy of primaryGrid (copying a line copies its
    // metadata, lineAttribute included) or the grid left over from a previous
    // alternate-screen session. Either way it can carry line attributes that the
    // raw cells restored below know nothing about, so clear them.
    [self.altGrid clearAllWithChar:[self.altGrid defaultChar]];
    // Copy the lines back over it
    int o = 0;
    for (int i = 0; o < self.altGrid.size.height && i < MIN(lines.count, self.altGrid.size.height); i++) {
        NSData *chars = [lines objectAtIndex:i];
        screen_char_t *line = (screen_char_t *) [chars bytes];
        int length = [chars length] / sizeof(screen_char_t);

        do {
            // Add up to self.altGrid.size.width characters at a time until they're all used.
            screen_char_t *dest = [self.altGrid screenCharsAtLineNumber:o];
            memcpy(dest, line, MIN(self.altGrid.size.width, length) * sizeof(screen_char_t));
            const BOOL isPartial = (length > self.altGrid.size.width);
            dest[self.altGrid.size.width] = dest[self.altGrid.size.width - 1];  // TODO: This is probably wrong?
            dest[self.altGrid.size.width].code = (isPartial ? EOL_SOFT : EOL_HARD);
            length -= self.altGrid.size.width;
            line += self.altGrid.size.width;
            o++;
        } while (o < self.altGrid.size.height && length > 0);
    }
    [self.altGrid markAllCharsDirty:YES updateTimestamps:NO];
}


#pragma mark - Tmux

- (id)objectInDictionary:(NSDictionary *)dict withFirstKeyFrom:(NSArray *)keys {
    for (NSString *key in keys) {
        NSObject *object = [dict objectForKey:key];
        if (object) {
            return object;
        }
    }
    return nil;
}

- (void)setTmuxState:(NSDictionary *)state {
    BOOL inAltScreen = [[self objectInDictionary:state
                                withFirstKeyFrom:@[ kStateDictSavedGrid, kStateDictSavedGrid]] intValue];
    if (inAltScreen) {
        // Alt and primary have been populated with each other's content.
        id<VT100GridReading> temp = self.altGrid;
        self.altGrid = self.primaryGrid;
        self.primaryGrid = temp;
        // After swapping grid pointers, the read-only state's grids still reference old copies.
        // Mark all cells dirty to force a full resync during mergeFrom:.
        [self.primaryGrid markAllCharsDirty:YES updateTimestamps:NO];
        [self.altGrid markAllCharsDirty:YES updateTimestamps:NO];
        // The grid swap changes which buffer the on-screen folds belong to.
        _foldCacheDirty = YES;
    }

    NSNumber *altSavedX = state[kStateDictAltSavedCX];
    NSNumber *altSavedY = state[kStateDictAltSavedCY];
    if (altSavedX && altSavedY && inAltScreen) {
        self.primaryGrid.cursor = VT100GridCoordMake(altSavedX.intValue,
                                                     altSavedY.intValue);
        [self.terminal setTmuxSavedCursorPosition:self.primaryGrid.cursor];
    }

    self.currentGrid.cursorX = [state[kStateDictCursorX] intValue];
    self.currentGrid.cursorY = [state[kStateDictCursorY] intValue];
    int top = [state[kStateDictScrollRegionUpper] intValue];
    int bottom = [state[kStateDictScrollRegionLower] intValue];
    self.currentGrid.scrollRegionRows = VT100GridRangeMake(top, bottom - top + 1);
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenSetCursorVisible:[state[kStateDictCursorMode] boolValue]];
    } name:@"set tmux state"];

    [self.tabStops removeAllObjects];
    int maxTab = 0;
    for (NSNumber *n in state[kStateDictTabstops]) {
        [self.tabStops addObject:n];
        maxTab = MAX(maxTab, [n intValue]);
    }
    for (int i = 0; i < 1000; i += 8) {
        if (i > maxTab) {
            [self.tabStops addObject:@(i)];
        }
    }
    DLog(@"tmux tabstops set to %@", self.tabStops);

    NSNumber *cursorMode = state[kStateDictCursorMode];
    if (cursorMode) {
        [self terminalSetCursorVisible:!!cursorMode.intValue];
    }

    // Everything below this line needs testing
    NSNumber *insertMode = state[kStateDictInsertMode];
    if (insertMode) {
        [self.terminal setInsertMode:!!insertMode.intValue];
    }

    NSNumber *applicationCursorKeys = state[kStateDictKCursorMode];
    if (applicationCursorKeys) {
        [self.terminal setCursorMode:!!applicationCursorKeys.intValue];
    }

    NSNumber *keypad = state[kStateDictKKeypadMode];
    if (keypad) {
        [self.terminal setKeypadMode:!!keypad.boolValue];
    }

    NSNumber *mouse = state[kStateDictMouseStandardMode];
    if (mouse && mouse.intValue) {
        [self.terminal setMouseMode:MOUSE_REPORTING_NORMAL];
    }
    mouse = state[kStateDictMouseButtonMode];
    if (mouse && mouse.intValue) {
        [self.terminal setMouseMode:MOUSE_REPORTING_BUTTON_MOTION];
    }
    mouse = state[kStateDictMouseAnyMode];
    if (mouse && mouse.intValue) {
        [self.terminal setMouseMode:MOUSE_REPORTING_ALL_MOTION];
    }

    // NOTE: You can get both SGR and UTF8 set. In that case SGR takes priority. See comment in
    // tmux's input_key_get_mouse()
    mouse = state[kStateDictMouseSGRMode];
    if (mouse && mouse.intValue) {
        [self.terminal setMouseFormat:MOUSE_FORMAT_SGR];
    } else {
        mouse = state[kStateDictMouseUTF8Mode];
        if (mouse && mouse.intValue) {
            [self.terminal setMouseFormat:MOUSE_FORMAT_XTERM_EXT];
        }
    }

    NSNumber *wrap = state[kStateDictWrapMode];
    if (wrap) {
        [self.terminal setWraparoundMode:!!wrap.intValue];
    }

    // Before the pending output, which may clear the screen. scroll-on-clear is a tmux 3.3+
    // option. Older versions return an empty string and behave as though it were on.
    [self.tmuxScrolledLines setScrollOnClearFromFormatValue:[NSString castFrom:state[kStateDictScrollOnClear]]];

    // Before the pending output, so lines it scrolls are added to the count tmux reported. The
    // count is for tmux's main screen. While the alternate screen shows, that keeps the size it
    // had when the alternate screen was entered and is resized to the pane's size, pulling lines
    // from history, when the alternate screen is left. Older tmux doesn't report that size.
    const VT100GridSize tmuxSize = inAltScreen ? VT100GridSizeMake([state[kStateDictAltSavedWidth] intValue],
                                                                   [state[kStateDictAltSavedHeight] intValue])
                                               : VT100GridSizeMake([state[kStateDictPaneWidth] intValue],
                                                                   [state[kStateDictPaneHeight] intValue]);
    [self.tmuxScrolledLines setCountFromFormatValue:[NSString castFrom:state[kStateDictHistoryScrolled]]
                                          screenTop:self.screenTopAbsLine
                                         loadedSize:self.primaryGrid.size
                                           tmuxSize:tmuxSize
                                             zoomed:!inAltScreen && [state[kTmuxWindowOpenerStateZoomed] boolValue]];

    NSData *pendingOutput = state[kTmuxWindowOpenerStatePendingOutput];
    if (pendingOutput && pendingOutput.length) {
        [self.terminal.parser putStreamData:pendingOutput.bytes
                                     length:pendingOutput.length];
    }
    self.terminal.insertMode = [state[kStateDictInsertMode] boolValue];
    self.terminal.cursorMode = [state[kStateDictKCursorMode] boolValue];
    self.terminal.keypadMode = [state[kStateDictKKeypadMode] boolValue];
    if ([state[kStateDictMouseStandardMode] boolValue]) {
        [self.terminal setMouseMode:MOUSE_REPORTING_NORMAL];
    } else if ([state[kStateDictMouseButtonMode] boolValue]) {
        [self.terminal setMouseMode:MOUSE_REPORTING_BUTTON_MOTION];
    } else if ([state[kStateDictMouseAnyMode] boolValue]) {
        [self.terminal setMouseMode:MOUSE_REPORTING_ALL_MOTION];
    } else {
        [self.terminal setMouseMode:MOUSE_REPORTING_NONE];
    }
    // NOTE: You can get both SGR and UTF8 set. In that case SGR takes priority. See comment in
    // tmux's input_key_get_mouse()
    if ([state[kStateDictMouseSGRMode] boolValue]) {
        [self.terminal setMouseFormat:MOUSE_FORMAT_SGR];
    } else if ([state[kStateDictMouseUTF8Mode] boolValue]) {
        [self.terminal setMouseFormat:MOUSE_FORMAT_XTERM_EXT];
    } else {
        [self.terminal setMouseFormat:MOUSE_FORMAT_XTERM];
    }

    // Gracefully degrades to NO on tmux versions that lack bracket_paste_flag.
    [self.terminal setBracketedPasteMode:[state[kStateDictBracketedPasteMode] boolValue]];

    // pane_key_mode is exposed by tmux 3.5+ and reports how the application running
    // in the pane has asked for keys to be encoded. Older tmux versions return an
    // empty string, which we leave alone.
    [self applyTmuxPaneKeyMode:[NSString castFrom:state[kStateDictPaneKeyMode]]];

    // These arrived before the pane had a session and change state the snapshot above can't
    // restore, like user variables. Execute them after the cursor is restored so anything they
    // record lands on the cursor's line.
    NSArray<VT100Token *> *deferredTokens = [NSArray castFrom:state[kTmuxWindowOpenerStateDeferredTokens]];
    for (VT100Token *token in deferredTokens) {
        DLog(@"Execute deferred tmux token %@", token);
        [self.terminal executeToken:token];
    }
}

- (void)applyTmuxPaneKeyMode:(NSString *)paneKeyMode {
    // Only the modifyOtherKeys level is applied. We never encode keys with the
    // Kitty keyboard protocol in a tmux pane (see -[VT100Terminal keyReportingFlags]),
    // so a Kitty value, which carries no modifyOtherKeys level, changes nothing.
    iTermTmuxPaneKeyMode *mode = [iTermTmuxPaneKeyMode modeForString:paneKeyMode];
    if (mode && mode.modifyOtherKeys >= 0 && self.terminal.sendModifiers.count > 4) {
        self.terminal.sendModifiers[4] = @(mode.modifyOtherKeys);
        [self terminalDidChangeSendModifiers];
    }
}

#pragma mark - SSH

- (NSString *)sshEndBannerTerminatingCount:(NSInteger)count newLocation:(NSString *)sshLocation {
    NSString *preamble;
    if (count == 1) {
        preamble = @"ssh exited";
    } else if (count > 1) {
        preamble = [NSString stringWithFormat:@"%@ ssh sessions ended", @(count)];
    }
    if (sshLocation) {
        return [NSString stringWithFormat:@"%@ — now at %@.", preamble, sshLocation];
    }
    return [NSString stringWithFormat:@"%@.", preamble];
}

#pragma mark - DVR

- (void)setFromFrame:(const screen_char_t *)s
                 len:(int)len
            metadata:(NSArray<NSArray *> *)metadataArrays
                info:(DVRFrameInfo)info {
    assert(len == (info.width + 1) * info.height * sizeof(screen_char_t));
    NSMutableData *storage = [NSMutableData dataWithLength:sizeof(iTermMetadata) * info.height];
    iTermMetadata *md = (iTermMetadata *)storage.mutableBytes;
    [metadataArrays enumerateObjectsUsingBlock:^(NSArray * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        if (idx >= info.height) {
            *stop = YES;
            return;
        }
        iTermMetadataInitFromArray(&md[idx], obj);
    }];
    [self.currentGrid setContentsFromDVRFrame:s metadataArray:md info:info];
    for (int i = 0; i < info.height; i++) {
        iTermMetadataRelease(md[i]);
    }
    [self resetScrollbackOverflow];
    // Unpause so tail find can continue after resetting it.
    [self setNeedsRedraw];
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenResetTailFind];
        [delegate screenRemoveSelection];
        [unpauser unpause];
    } name:@"set from frame"];
    [self.currentGrid markAllCharsDirty:YES updateTimestamps:NO];
}

#pragma mark - PTYTriggerEvaluatorDelegate

- (BOOL)triggerEvaluatorShouldUseTriggers:(PTYTriggerEvaluator *)evaluator {
    if (![self.terminal softAlternateScreenMode]) {
        return YES;
    }
    return self.config.enableTriggersInInteractiveApps;
}

- (void)triggerEvaluatorScheduleSideEffect:(PTYTriggerEvaluator *)evaluator
                                     block:(void (^)(void))block {
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        block();
        [unpauser unpause];
    } name:@"trigger side effect"];
}

- (void)triggerEvaluatorOfferToDisableTriggersInInteractiveApps:(PTYTriggerEvaluator *)evaluator {
    // Use unmanaged concurrency because this will be rare and it can't run as a regular side-
    // effect since it modifies the profile.
    NSString *stats = [evaluator stats];
    [self addUnmanagedSideEffect:^(id<VT100ScreenDelegate> delegate) {
        [delegate screenOfferToDisableTriggersInInteractiveApps:stats];
    }
                            name:@"offer to disable triggers"];
}

- (void)addUnmanagedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))block
                          name:(NSString *)name {
    DLog(@"[side effects] Add unmanaged side effect %@", name);
    // Like addUnmanagedPausedSideEffect:, this dispatches straight to the main
    // queue and bypasses the executor's addSideEffect chokepoint, so invalidate
    // the report skip-sync flag explicitly.
    [_tokenExecutor noteStateSideEffectScheduled];
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        DLog(@"[side effects] Execute unmanaged side effect %@", name);
        [weakSelf performSideEffect:^(id<VT100ScreenDelegate> delegate) {
            block(delegate);
        } name:name];
    });
}

// Use this when the delegate can cause a sync. It completely prevents reentrant syncs, which are
// very hard to reason about and are almost certainly incorrect.
- (void)addUnmanagedPausedSideEffect:(void (^)(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser))block name:(NSString *)name {
    DLog(@"[side effects] add %@", name);
    // This scheduling path bypasses the executor's addSideEffect chokepoint, so
    // invalidate the report skip-sync flag explicitly. (Color-table sets go
    // through here and are reportable state.)
    [_tokenExecutor noteStateSideEffectScheduled];
    __weak __typeof(self) weakSelf = self;
    iTermTokenExecutorUnpauser *unpauser = [_tokenExecutor pauseWithReason:name];
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            [unpauser unpause];
            return;
        }
        DLog(@"[side effects] execute unmanaged paused side effect %@", name);
        [strongSelf.tokenExecutor executeSideEffectsImmediatelySyncingFirst:YES];
        DLog(@"[side effects] will execute unmanaged paused side effect %@", name);
        [strongSelf performPausedSideEffect:unpauser
                                      block:^(id<VT100ScreenDelegate> delegate,
                                              iTermTokenExecutorUnpauser *unpauser) {
            block(delegate, unpauser);
        }
                                       name:name];
    });
}

#pragma mark - iTermTriggerScopeProvider

- (void)performBlockWithScope:(void (^)(iTermVariableScope * _Nullable scope, id<iTermObject> _Nullable object))block {
    // Urgent because token execution is paused until this runs. At a non-visible session's
    // side-effect period that could take a second, and while paused the session stops reading
    // input, which for a tmux pane stalls every session. Issue 13160.
    // A no-delegate side effect, because the block must run even if the session has gone away:
    // it settles a promise, which asserts if it is freed unsettled.
    __weak __typeof(self) weakSelf = self;
    [self addUrgentPausedNoDelegateSideEffect:^(iTermTokenExecutorUnpauser *unpauser) {
        [iTermGCD assertMainQueueSafe];
        id<VT100ScreenDelegate> delegate = weakSelf.sideEffectPerformer.sideEffectPerformingScreenDelegate;
        if (!delegate) {
            DLog(@"No delegate to provide a variable scope for a trigger");
        }
        block([delegate triggerSideEffectVariableScope], delegate);
        [unpauser unpause];
    } name:@"trigger requested scope"];
}

// Main queue or mutation queue.
- (id<iTermTriggerCallbackScheduler>)triggerCallbackScheduler {
    return self;
}

#pragma mark - iTermTriggerCallbackScheduler

// Main queue or mutation queue.
- (void)scheduleTriggerCallback:(void (^)(void))block {
    // Inline only on this state's own queue, not another session's.
    if ([iTermGCD onMutationQueueWithJoinState:_joinState] && _triggerEvaluator.evaluating) {
        block();
        return;
    }
    [_tokenExecutor scheduleHighPriorityTask:block];
}

#pragma mark - iTermTriggerSession

- (void)triggerSetBufferInput:(Trigger *)trigger
                 shouldBuffer:(BOOL)shouldBuffer {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerSessionSetBufferInput:shouldBuffer];
    }
                   name:@"Buffer Input"];
}

- (void)triggerSession:(Trigger *)trigger
  showAlertWithMessage:(NSString *)message
             rateLimit:(iTermRateLimitedUpdate *)rateLimit
               disable:(void (^)(void))disable {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerSideEffectShowAlertWithMessage:message
                                              rateLimit:rateLimit
                                                disable:disable];
    } name:@"trigger alert"];
}

- (void)triggerSessionRingBell:(Trigger *)trigger {
    [self activateBell];
}

- (void)triggerSessionShowCapturedOutputTool:(Trigger *)trigger {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerSideEffectShowCapturedOutputTool];
    } name:@"show captured output"];
}

- (BOOL)triggerSessionIsShellIntegrationInstalled:(Trigger *)trigger {
    return self.shellIntegrationInstalled;
}

- (void)triggerSessionShowShellIntegrationRequiredAnnouncement:(Trigger *)trigger {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerSideEffectShowShellIntegrationRequiredAnnouncement];
    } name:@"show shell integration required announcement"];
}

- (void)triggerSessionShowCapturedOutputToolNotVisibleAnnouncementIfNeeded:(Trigger *)trigger {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerSideEffectShowCapturedOutputToolNotVisibleAnnouncementIfNeeded];
    } name:@"show captured output tool not visible announcement"];
}

- (void)triggerSession:(Trigger *)trigger didCaptureOutput:(CapturedOutput *)capturedOutput {
    id<iTermCapturedOutputMarkReading> mark = (id<iTermCapturedOutputMarkReading>)[self addMarkOnLine:self.numberOfScrollbackLines + self.cursorY - 1
                                                                                              ofClass:[iTermCapturedOutputMark class]];
    capturedOutput.mark = mark;
    ((CapturedOutput *)capturedOutput.doppelganger).mark = (id<iTermCapturedOutputMarkReading>)mark.doppelganger;

    id<VT100ScreenMarkReading> lastCommandMark = self.lastCommandMark;
    if (!lastCommandMark) {
        // TODO: Show an announcement
        return;
    }
    [self.mutableIntervalTree mutateObject:lastCommandMark block:^(id<IntervalTreeObject> _Nonnull obj) {
        VT100ScreenMark *mutableMark = (VT100ScreenMark *)obj;
        if (mutableMark == lastCommandMark) {
            [mutableMark addCapturedOutput:capturedOutput];
        } else {
            [mutableMark addCapturedOutput:(CapturedOutput *)capturedOutput.doppelganger];
        }
    }];
    if (!capturedOutput.promisedCommand.maybeValue) {
        // The mark encodes the command, which may arrive later without going through the tree.
        // Note the change as it arrives, on whatever thread that is, so no save sees the command
        // under the tree's old generation. The mark may have moved to the other tree by then.
        __weak iTermEventuallyConsistentIntervalTree *weakIntervalTree = self.mutableIntervalTree;
        __weak iTermEventuallyConsistentIntervalTree *weakSavedIntervalTree = self.mutableSavedIntervalTree;
        [capturedOutput.promisedCommand then:^(NSString *command) {
            [weakIntervalTree noteContentsChanged];
            [weakSavedIntervalTree noteContentsChanged];
        }];
    }
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerSideEffectDidCaptureOutput];
    } name:@"trigger did capture output"];
}

- (void)triggerSession:(Trigger *)trigger
launchCoprocessWithCommand:(NSString *)command
            identifier:(NSString * _Nullable)identifier
                silent:(BOOL)silent {
    NSString *triggerName = [NSString stringWithFormat:@"%@ trigger", [[trigger.class title] stringByRemovingSuffix:@"…"]];
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerSideEffectLaunchCoprocessWithCommand:command
                                                   identifier:identifier
                                                       silent:silent
                                                 triggerTitle:triggerName];
    } name:@"trigger launch coprocess"];
}

- (id<iTermTriggerScopeProvider>)triggerSessionVariableScopeProvider:(Trigger *)trigger {
    return self;
}

- (BOOL)triggerSessionShouldUseInterpolatedStrings:(Trigger *)trigger {
    return _triggerEvaluator.triggerParametersUseInterpolatedStrings;
}

- (void)triggerSession:(Trigger *)trigger postUserNotificationWithMessage:(NSString *)message rateLimit:(nonnull iTermRateLimitedUpdate *)rateLimit {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [rateLimit performRateLimitedBlock:^{
            [delegate triggerSideEffectPostUserNotificationWithMessage:message];
        }];
    } name:@"trigger post notification"];
}

- (void)triggerSession:(Trigger *)trigger
  highlightTextInRange:(NSRange)rangeInScreenChars
          absoluteLine:(long long)lineNumber
                colors:(NSDictionary<NSString *, NSColor *> *)colors {
    [self highlightTextInRange:rangeInScreenChars
     basedAtAbsoluteLineNumber:lineNumber
                        colors:colors];
}

- (void)triggerSession:(Trigger *)trigger
              setRange:(NSRange)range
          absoluteLine:(long long)absoluteLineNumber
                   sgr:(CSIParam)csi {
    long long lineNumber = absoluteLineNumber - self.cumulativeScrollbackOverflow - self.numberOfScrollbackLines;

    VT100GridRun gridRun = [self.currentGrid gridRunFromRange:range relativeToRow:lineNumber];
    DLog(@"Set SGR in range %@ with codes %@ at lineNumber %@ giving grid run %@",
         NSStringFromRange(range),
         CSIParamDescription(csi),
         @(lineNumber),
         VT100GridRunDescription(gridRun));

    if (gridRun.length > 0) {
        [self setSGR:csi inRun:gridRun];
    }
}

- (void)triggerSession:(Trigger *)trigger saveCursorLineAndStopScrolling:(BOOL)stopScrolling {
    [self saveCursorLine];
    if (!stopScrolling) {
        return;
    }
    const long long line = [self absLineOfCursor];
    // The delegate scrolls to the line once its copy of the screen has it, so there's no need to
    // join. Pause to avoid a visual stutter if more tokens cause scrolling.
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate triggerSideEffectStopScrollingAtLine:line];
        [unpauser unpause];
    } name:@"trigger save cursor line and stop scrolling"];
}

- (void)triggerSession:(Trigger *)trigger openPasswordManagerToAccountName:(NSString *)accountName {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerSideEffectOpenPasswordManagerToAccountName:accountName];
    } name:@"trigger open pw mgr"];
}

- (void)triggerSession:(Trigger *)trigger
            runCommand:(nonnull NSString *)command
        withRunnerPool:(nonnull iTermBackgroundCommandRunnerPool *)pool {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerSideEffectRunBackgroundCommand:command pool:pool];
    } name:@"trigger run command"];
}

- (void)triggerSession:(Trigger *)trigger writeText:(NSString *)text {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerWriteTextWithoutBroadcasting:text];
    } name:@"trigger write text"];
}

- (void)triggerSession:(Trigger *)trigger setRemoteHostName:(NSString *)remoteHost {
    [self setRemoteHostFromString:remoteHost];
}

- (void)triggerSession:(Trigger *)trigger setCurrentDirectory:(NSString *)currentDirectory {
    // Stop the world (this affects a variable)
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerSideEffectCurrentDirectoryDidChange:currentDirectory];
    } name:@"trigger set pwd"];
    // This can be sync
    [self currentDirectoryDidChangeTo:currentDirectory completion:^{}];
}

- (void)triggerSession:(Trigger *)trigger didChangeNameTo:(NSString *)newName {
    // This updates the profile so it must be paused.
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate triggerSideEffectSetTitle:newName];
        [unpauser unpause];
    } name:@"trigger name change"];
}

- (void)handleTriggerDetectedPromptAt:(VT100GridAbsCoordRange)range {
    RLog(@"handleTriggerDetectedPromptAt: %@", VT100GridAbsCoordRangeDescription(range));
    _triggerDidDetectPrompt = NO;
    if (self.fakePromptDetectedAbsLine == -2) {
        // Infer the end of the preceding command. Set a return status of 0 since we don't know what it was.
        [self setReturnCodeOfLastCommand:0];
    }

    if (self.config.useLineStyleMarks) {
        // Insert an empty line above the prompt.
        if (range.start.y == self.numberOfLines + self.cumulativeScrollbackOverflow - 1) {
            // Make room at the bottom of the grid.
            [self incrementOverflowBy:
             [self.currentGrid scrollWholeScreenUpIntoLineBuffer:self.linebuffer
                                             unlimitedScrollback:self.unlimitedScrollback]];
        } else {
            // The prompt will be one line lower so move the cursor to stay with it.
            [self.currentGrid moveCursorDown:1];
        }
        // Move the prompt and anything below it down by 1
        const int scrollbackLines = self.numberOfScrollbackLines;
        const int gridRow = range.start.y - scrollbackLines - self.cumulativeScrollbackOverflow;
        [self.currentGrid scrollRect:VT100GridRectMake(0,
                                                       gridRow,
                                                       self.width,
                                                       self.height - gridRow)
                              downBy:1
                           softBreak:NO];
        range.start.y += 1;
        range.end.y += 1;
    }

    // Use 0 here to avoid the screen inserting a newline.
    range.start.x = 0;

    // Simulate FinalTerm A:
    // We pass YES for wasInCommand to avoid getting an extra newline added at the cursor.
    // freshLine:YES matches the FTCS_PROMPT_START ('A') variant.
    VT100ScreenMark *mark = [self promptDidStartAt:range.start
                                      wasInCommand:YES
                                 detectedByTrigger:YES
                                         freshLine:YES
                                               aid:nil];
    mark.promptDetectedByTrigger = YES;
    self.fakePromptDetectedAbsLine = range.start.y;

    BOOL ok = NO;
    VT100GridCoord coord = VT100GridCoordFromAbsCoord(range.end, self.cumulativeScrollbackOverflow, &ok);
    coord.y -= self.numberOfScrollbackLines;
    if (ok) {
        // Simulate FinalTerm B:
        [self promptEndedAndCommandStartedAt:coord shortCircuitDups:NO];
    } else {
        DLog(@"Range end is invalid %@, overflow=%@", VT100GridAbsCoordRangeDescription(range),
             @(self.cumulativeScrollbackOverflow));
    }
}

- (void)triggerSession:(Trigger *)trigger didDetectPromptAtAbsLine:(long long)lineNumber range:(NSRange)wrappedRange {
    const long long overflow = self.totalScrollbackOverflow;
    if (lineNumber < overflow) {
        DLog(@"lineNumber=%@ tso=%@", @(lineNumber), @(overflow));
        return;
    }
    iTermTextExtractor *extractor = [[iTermTextExtractor alloc] initWithDataSource:self];
    VT100GridCoord startCoord = VT100GridCoordMake(0, lineNumber - overflow);
    DLog(@"Begin advancing by %@", @(wrappedRange.location));
    startCoord = [extractor coord:startCoord plus:wrappedRange.location];
    DLog(@"Done advancing");
    const VT100GridCoord endCoord = [extractor coord:startCoord plus:wrappedRange.length];
    const VT100GridCoordRange relative = { .start = startCoord, .end = endCoord };
    const VT100GridAbsCoordRange range = VT100GridAbsCoordRangeFromCoordRange(relative, overflow);

    RLog(@"Trigger detected prompt at %@ of %@ (%@)",
         NSStringFromRange(wrappedRange), @(lineNumber),  VT100GridAbsCoordRangeDescription(range));

    id<VT100ScreenMarkReading> lastPromptMark = [self lastPromptMark];
    if (lastPromptMark) {
        const VT100GridAbsCoordRange existingRange = [self absCoordRangeForInterval:lastPromptMark.entry.interval];
        if (existingRange.start.y == range.start.y) {
            DLog(@"There's already a prompt at this line. Ignore. existing=%@ proposed=%@",
                 VT100GridAbsCoordRangeDescription(existingRange),
                 VT100GridAbsCoordRangeDescription(range));
            return;
        }
    }
    // We can't mutate the session at this point. Wait until trigger processing is done and the
    // current token (if any) is executed and then do the prompt handling.
    _triggerDidDetectPrompt = YES;
    __weak __typeof(self) weakSelf = self;
    [_postTriggerActions addObject:[^{
        [weakSelf handleTriggerDetectedPromptAt:range];
    } copy]];
    if (_tokenExecutor.isExecutingToken) {
        self.terminal.wantsDidExecuteCallback = YES;
    }
}

- (void)triggerSession:(Trigger *)trigger
    makeHyperlinkToURL:(NSURL *)url
               inRange:(NSRange)rangeInString
                  line:(long long)lineNumber {
    // Modify grid to add URL attribute to affected cells.
    [self linkTextInRange:rangeInString basedAtAbsoluteLineNumber:lineNumber
                      URL:[iTermURL urlWithURL:url identifier:nil target:nil]];
}

- (void)triggerSession:(Trigger *)trigger
                invoke:(NSString *)invocation
         withVariables:(NSDictionary *)temporaryVariables
              captures:(NSArray<NSString *> *)captureStringArray {
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate triggerSideEffectInvokeFunctionCall:invocation
                                        withVariables:temporaryVariables
                                             captures:captureStringArray
                                              trigger:trigger];
        [unpauser unpause];
    } name:@"trigger invoke"];
}

- (id<PTYAnnotationReading>)triggerSession:(Trigger *)trigger
                     makeAnnotationInRange:(NSRange)rangeInScreenChars
                                      line:(long long)lineNumber {
    assert(rangeInScreenChars.length > 0);
    const long long width = self.width;
    const VT100GridAbsCoordRange absRange =
    VT100GridAbsCoordRangeMake(rangeInScreenChars.location,
                               lineNumber,
                               NSMaxRange(rangeInScreenChars) % width,
                               lineNumber + (NSMaxRange(rangeInScreenChars) - 1) / width);
    return [self addNoteWithText:@"" inAbsoluteRange:absRange];
}

- (void)triggerSession:(Trigger *)trigger
         setAnnotation:(id<PTYAnnotationReading>)annotation
              stringTo:(NSString *)stringValue {
    if (!annotation) {
        return;
    }
    [self.mutableIntervalTree mutateObject:annotation block:^(id<IntervalTreeObject> _Nonnull obj) {
        PTYAnnotation *mutableAnnotation = (PTYAnnotation *)obj;
        mutableAnnotation.stringValue = stringValue;
    }];
}

- (void)triggerSession:(Trigger *)trigger
       highlightLineAt:(VT100GridAbsCoord)absCoord
                colors:(NSDictionary *)colors {
    iTermTextExtractor *extractor = [[iTermTextExtractor alloc] initWithDataSource:self];
    BOOL ok = NO;
    const VT100GridCoord coord = VT100GridCoordFromAbsCoord(absCoord, self.cumulativeScrollbackOverflow, &ok);
    if (!ok) {
        return;
    }
    const VT100GridWindowedRange wrappedRange =
    [extractor rangeForWrappedLineEncompassing:coord
                          respectContinuations:NO
                                      maxChars:self.width * 10];

    const long long lineLength = VT100GridCoordRangeLength(wrappedRange.coordRange,
                                                           self.width);
    const int width = self.width;
    const long long lengthToHighlight = ceil((double)lineLength / (double)width);
    const NSRange range = NSMakeRange(0, lengthToHighlight * width);
    [self highlightTextInRange:range
     basedAtAbsoluteLineNumber:absCoord.y
                        colors:colors];
}

- (void)triggerSession:(Trigger *)trigger injectData:(NSData *)data {
    [self injectData:data];
}

- (void)triggerSession:(Trigger *)trigger setVariableNamed:(NSString *)name toValue:(id)value {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerSideEffectSetValue:value forVariableNamed:name];
    } name:@"trigger set variable"];
}

- (void)triggerSession:(Trigger *)trigger
    setSessionSpecificProfileBool:(BOOL)value
                           forKey:(NSString *)profileKey {
    // This updates the profile, which joins threads, so it must be paused.
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate triggerSideEffectSetSessionSpecificProfileBool:value forKey:profileKey];
        [unpauser unpause];
    } name:@"trigger set profile bool"];
}

- (void)triggerSession:(Trigger *)trigger setTabStatus:(VT100TabStatusUpdate *)status {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenSetTabStatus:status];
    } name:@"trigger set tab status"];
}

- (void)triggerSession:(Trigger *)trigger
    enterWorkgroupWithIdentifier:(NSString *)workgroupUniqueIdentifier {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerSideEffectEnterWorkgroupWithIdentifier:workgroupUniqueIdentifier];
    } name:@"trigger enter workgroup"];
}

- (void)triggerSessionExitWorkgroup:(Trigger *)trigger leaderOnly:(BOOL)leaderOnly {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate triggerSideEffectExitWorkgroupLeaderOnly:leaderOnly];
    } name:@"trigger exit workgroup"];
}

- (BOOL)triggerSessionIsInAlternateScreen {
    return self.terminal.softAlternateScreenMode;
}

- (void)triggerSession:(Trigger *)trigger
  addNamedMarkWithName:(NSString *)name
        atAbsoluteLine:(long long)absLine {
    [self addMarkStartingAtAbsoluteLine:absLine
                                oneLine:NO
                                ofClass:[VT100ScreenMark class]
                               modifier:^(id<iTermMark> mark) {
        VT100ScreenMark *screenMark = [VT100ScreenMark castFrom:mark];
        screenMark.name = name;
    }];
}

- (void)triggerSession:(Trigger *)trigger
     foldFromNamedMark:(NSString *)markName
        toAbsoluteLine:(long long)absLine {
    VT100ScreenMark *mark = (VT100ScreenMark *)[[self namedMarks] lastObjectPassingTest:^BOOL(NSObject *obj) {
        VT100ScreenMark *mark = (VT100ScreenMark *)obj;
        return [mark.name isEqualToString:markName];
    }];
    if (!mark) {
        DLog(@"Named mark %@ not found", markName);
        return;
    }
    if (!mark.entry) {
        DLog(@"Named mark %@ has no entry", markName);
        return;
    }
    const long long startAbsLine = [self absCoordRangeForInterval:mark.entry.interval].start.y;
    // The range is fixed here, in absolute lines, where the lines are current (they may have arrived
    // since the last sync). The fold itself waits, for two reasons. This may be running inline during
    // trigger evaluation for the line, and later triggers on the same line act on absolute line
    // numbers that a fold would shift. And folding from the main thread leaves copy mode first (see
    // -[VT100Screen mutateAsynchronously:]): copy mode's cursor and the selection are placed against
    // line numbers the fold changes. So the side effect that leaves copy mode sends the fold back to
    // this thread, the same order as from the main thread.
    //
    // Token execution pauses until then so that no later token can touch the lines before they
    // fold. Text in the same token as the match has already been appended, but a token of text and
    // newlines only adds lines after the matched one; anything that could reach the lines above
    // the cursor, such as a cursor movement or an erase, is its own token and waits. The fold runs
    // as a high-priority task, which the executor runs even while paused and before any token, so
    // the unpause can follow it in the same side effect.
    const NSRange range = NSMakeRange(startAbsLine, MAX(1, absLine - startAbsLine));
    __weak __typeof(self) weakSelf = self;
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenEnsureDefaultMode];
        [weakSelf performBlockAsynchronously:^(VT100Terminal *terminal,
                                               VT100ScreenMutableState *mutableState,
                                               id<VT100ScreenDelegate> delegate) {
            [mutableState foldAbsLineRange:range];
        }];
        [unpauser unpause];
    } name:@"trigger fold"];
}

#pragma mark - Inline images in history

- (NSIndexSet *)imageCodesInHistory {
    return _imageCodesInHistory ?: [NSIndexSet indexSet];
}

- (void)addImageCodesToHistory:(NSIndexSet *)codes {
    if (codes.count == 0) {
        return;
    }
    DLog(@"Image codes entered history: %@", codes);
    if (!_imageCodesInHistory) {
        _imageCodesInHistory = [NSMutableIndexSet indexSet];
    }
    [_imageCodesInHistory addIndexes:codes];
}

- (void)performBlockAddingImageCodesOnlyInLastLinesOfHistory:(int (^NS_NOESCAPE)(void))block {
    _imageCodeReportSuppressionCount += 1;
    const int linesToScan = block();
    _imageCodeReportSuppressionCount -= 1;
    if (linesToScan <= 0) {
        return;
    }
    const int historyLines = self.numberOfScrollbackLines;
    const int count = MIN(linesToScan, historyLines);
    [self addImageCodesInHistoryLines:NSMakeRange(historyLines - count, count)];
}

- (void)addImageCodesInHistoryLines:(NSRange)range {
    const NSRange history = NSMakeRange(0, self.numberOfScrollbackLines);
    const NSRange clamped = NSIntersectionRange(range, history);
    if (clamped.length == 0) {
        return;
    }
    DLog(@"Scan history lines %@ for image codes", NSStringFromRange(clamped));
    NSMutableIndexSet *codes = [NSMutableIndexSet indexSet];
    [self enumerateLinesInRange:clamped
                          block:^(int line,
                                  ScreenCharArray *sca,
                                  iTermImmutableMetadata metadata,
                                  BOOL *stop) {
        const int width = sca.length;
        const screen_char_t *chars = sca.line;
        for (int i = 0; i < width; i++) {
            if (chars[i].image && !chars[i].virtualPlaceholder) {
                [codes addIndex:chars[i].code];
            }
        }
    }];
    [self addImageCodesToHistory:codes];
}

#pragma mark - VT100GridDelegate

- (void)gridWillScrollUpRowsFrom:(int)top
                         through:(int)bottom
                            grid:(VT100Grid *)grid
                  intoLineBuffer:(BOOL)intoLineBuffer {
    iTermKittyImageController *store = [self kittyImageControllerForGrid:grid];
    if (!store.hasNonVirtualPlacements || grid.haveColumnScrollRegion) {
        // With left and right margins only the text between them moves, and kitty has no such
        // margins, so placements stay.
        return;
    }
    // While one grid operation (such as appending text that wraps several times) scrolls lines
    // into the scrollback, the lines the scrollback drops are added to the overflow only when the
    // operation returns, so this value can be smaller than the true screen top by the number of
    // lines dropped so far in the operation. Without a scroll into the scrollback nothing is
    // dropped and it is exact. With one, it still sorts every placement correctly: each scroll
    // drops at most one line and moves the true screen top down one line, so after i scrolls the
    // value is low by at most i and is never below its value when the operation started. A
    // placement inside the region keeps its absolute lines, which end at or above the region's
    // bottom at the start, so it stays above the threshold below; a placement below the region
    // moves down one line with each scroll, as the true threshold does, so it stays at or below
    // the threshold, which is never past the true one.
    const long long screenTop = self.kittyScreenTopAbsLine;
    if (intoLineBuffer) {
        // The region starts at the screen's first row. Its first row enters history, so the
        // screen's top moves down one line and the region's rows keep their absolute lines. The
        // rows below the region stay where they are on the screen, so the placements there, and
        // those crossing the region's bottom, which kitty leaves in place too, move down a line.
        //
        // kitty instead clips a placement at the region's top when this scroll moves part of it
        // above, and leaves placements in history where they are on its screen, so they part from
        // their text. iTerm2 keeps a placement whole in history with its text.
        [store shiftPlacementsEndingAtOrBelow:screenTop + bottom + 1 by:1];
    } else {
        // Without scroll margins this is the whole screen scrolling with nothing saved (only in
        // the alternate screen when its lines are not saved), which kitty handles as described
        // at -[iTermKittyImageController scrollRegionTop:bottom:by:clips:].
        [store scrollRegionTop:screenTop + top
                        bottom:screenTop + bottom
                            by:-1
                         clips:grid.haveRowScrollRegion];
    }
}

- (void)gridDidAppendImageCodes:(NSIndexSet *)codes toLineBuffer:(LineBuffer *)lineBuffer {
    // Callers append the live grid to copies of the line buffer to read it, such as for a
    // snapshot or while encoding restorable state with threads joined. Those aren't history.
    if (lineBuffer != self.linebuffer) {
        return;
    }
    if (_imageCodeReportSuppressionCount > 0) {
        return;
    }
    [self addImageCodesToHistory:codes];
}

- (void)gridCursorDidChangeLineFrom:(int)previous {
    if (!self.trackCursorLineMovement) {
        return;
    }
    const int line = self.currentGrid.cursorY + self.numberOfScrollbackLines;
    // This can happen pretty frequently so I think it's worth deferring.
    [self addDeferredSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenCursorDidMoveToLine:line];
    } name:@"grid line change"];
}

- (iTermUnicodeNormalization)gridUnicodeNormalizationForm {
    return self.normalization;
}

- (void)gridDidResize {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenDidResize];
    } name:@"grid did resize"];
}

- (iTermExternalAttribute *)gridDefaultExternalAttribute {
    return self.terminal.defaultExternalAttribute;
}

#pragma mark - VT100InlineImageHelperDelegate

- (void)inlineImageConfirmBigDownloadWithBeforeSize:(NSInteger)lengthBefore
                                          afterSize:(NSInteger)lengthAfter
                                               name:(NSString *)name {
    // Called for every chunk; pausing the executor for each one makes large images arrive slowly.
    if (!VT100ScreenCrossesBigFileDownloadThreshold(lengthBefore, lengthAfter)) {
        return;
    }
    dispatch_queue_t queue = _queue;
    __weak __typeof(self) weakSelf = self;
    // Unamanged because this will have a runloop.
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate,
                                         iTermTokenExecutorUnpauser * _Nonnull unpauser) {
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            [unpauser unpause];
            return;
        }
        [strongSelf confirmBigDownloadWithBeforeSize:lengthBefore
                                           afterSize:lengthAfter
                                                name:name
                                            delegate:delegate
                                               queue:queue
                                            unpauser:unpauser];
        [unpauser unpause];
    } name:@"inline image confirm"];
}

- (NSSize)inlineImageCellSize {
    return self.config.cellSize;
}

- (void)inlineImageAppendLinefeed {
    [self appendLineFeed];
}

- (void)inlineImagePerformBlockWithoutScrollRegions:(void (^NS_NOESCAPE)(void))block {
    [self.currentGrid performBlockWithoutScrollRegions:block];
}

- (BOOL)inlineImageLinefeedWouldScroll {
    return self.currentGrid.cursor.y == VT100GridRangeMax(self.currentGrid.scrollRegionRows);
}

- (void)inlineImageWillWriteImageWithCode:(unichar)code {
    // Codes are reused once an image is released. A new image has no cells in history yet, and an
    // old entry for its code must not keep it alive.
    [_imageCodesInHistory removeIndex:code];
    // Showing an image counts as output from the running command, as printing text does, so a
    // later cursor move above the command's output does not save the screen into the scrollback.
    self.appendedTextSinceCommandExecuted = YES;
}

- (void)inlineImageSetMarkOnScreenLine:(NSInteger)line
                                  code:(unichar)code {
    long long absLine = (self.cumulativeScrollbackOverflow +
                         self.numberOfScrollbackLines +
                         line);
    iTermImageMark *mark = [[iTermImageMark alloc] initWithImageCode:@(code)];
    [self addMark:mark onLine:absLine singleLine:YES];
    [self setNeedsRedraw];
}

- (void)inlineImageDidFinishWithImageData:(NSData *)imageData {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenDidAppendImageData:imageData];
    } name:@"inline image did finish"];
}

- (void)inlineImageDidCreateTextDocumentInRange:(VT100GridAbsCoordRange)range
                                           type:(NSString *)type
                                       filename:(NSString *)filename
                                      forceWide:(BOOL)forceWide {
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenConvertAbsoluteRange:range
                        toTextDocumentOfType:type
                                    filename:filename
                                   forceWide:forceWide];
        [unpauser unpause];
    } name:@"inline image did create text document"];
}

- (void)inlineImageAppendStringAtCursor:(nonnull NSString *)string {
    [self appendStringAtCursor:string];
}


- (VT100GridAbsCoord)inlineImageCursorAbsoluteCoord {
    return VT100GridAbsCoordMake(self.currentGrid.cursor.x, self.cumulativeScrollbackOverflow + self.numberOfScrollbackLines + self.currentGrid.cursor.y);
}

#pragma mark - iTermEchoProbeDelegate

- (void)echoProbe:(iTermEchoProbe *)echoProbe writeData:(NSData *)data {
    __weak __typeof(self) weakSelf = self;
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [weakSelf.echoProbeDelegate echoProbe:echoProbe writeData:data];
    } name:@"echo probe write data"];
}

- (void)echoProbe:(iTermEchoProbe *)echoProbe writeString:(NSString *)string {
    __weak __typeof(self) weakSelf = self;
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [weakSelf.echoProbeDelegate echoProbe:echoProbe writeString:string];
    } name:@"echo probe write string"];
}

- (void)echoProbeDidFail:(iTermEchoProbe *)echoProbe {
    __weak __typeof(self) weakSelf = self;
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        id<iTermEchoProbeDelegate> echoProbeDelegate = weakSelf.echoProbeDelegate;
        if (!echoProbeDelegate) {
            [echoProbe reset];
        }
        [echoProbeDelegate echoProbeDidFail:echoProbe];
    } name:@"echo probe failed"];
}

- (void)echoProbeDidSucceed:(iTermEchoProbe *)echoProbe {
    __weak __typeof(self) weakSelf = self;
    // I have to use an unmanaed paused side-effect here because it may want to change the echoProbeDelegate,
    // which requires a trip through performBlockWithJoinedThreads:.
    [self addUnmanagedPausedSideEffect:^(id<VT100ScreenDelegate> delegate,
                                         iTermTokenExecutorUnpauser *unpauser) {
        [weakSelf.echoProbeDelegate echoProbeDidSucceed:echoProbe];
        [unpauser unpause];
    } name:@"echo probe succeeded"];
}

- (BOOL)echoProbeShouldSendPassword:(iTermEchoProbe *)echoProbe {
    return _echoProbeShouldSendPassword;
}

- (void)echoProbeDelegateWillChange:(iTermEchoProbe *)echoProbe {
}

- (void)setEchoProbeDelegate:(id<iTermEchoProbeDelegate>)echoProbeDelegate {
    if (echoProbeDelegate == _echoProbeDelegate) {
        return;
    }
    [self.echoProbeDelegate echoProbeDelegateWillChange:self.echoProbe];
    _echoProbeDelegate = echoProbeDelegate;
    _echoProbeShouldSendPassword = [echoProbeDelegate echoProbeShouldSendPassword:self.echoProbe];
}

#pragma mark - iTermColorMapDelegate

- (void)colorMap:(iTermColorMap *)colorMap didChangeColorForKey:(iTermColorMapKey)theKey from:(NSColor *)before to:(NSColor *)after {
    [iTermGCD assertMainQueueSafe];
    id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;
    [delegate immutableColorMap:self.mainThreadCopy.colorMap didChangeColorForKey:theKey from:before to:after];
}

- (void)colorMap:(iTermColorMap *)colorMap dimmingAmountDidChangeTo:(double)dimmingAmount {
    [iTermGCD assertMainQueueSafe];
    id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;
    [delegate immutableColorMap:self.mainThreadCopy.colorMap dimmingAmountDidChangeTo:dimmingAmount];

}
- (void)colorMap:(iTermColorMap *)colorMap mutingAmountDidChangeTo:(double)mutingAmount {
    [iTermGCD assertMainQueueSafe];
    id<VT100ScreenDelegate> delegate = self.sideEffectPerformer.sideEffectPerformingScreenDelegate;
    [delegate immutableColorMap:self.mainThreadCopy.colorMap mutingAmountDidChangeTo:mutingAmount];
}

#pragma mark - iTermTemporaryDoubleBufferedGridControllerDelegate

- (PTYTextViewSynchronousUpdateState *)temporaryDoubleBufferedGridSavedState {
    PTYTextViewSynchronousUpdateState *state = [[PTYTextViewSynchronousUpdateState alloc] init];

    // Text written since the last sync has not had its bidi recomputed yet, so the grid's tables
    // for those lines describe their old contents. The copy keeps whatever tables the grid has
    // and is drawn until the update ends, so bring them up to date first. The next sync recomputes
    // the same lines again, since they are still dirty.
    if ([iTermPreferences bidiEnabled]) {
        [self populateRTLStateIfNeeded];
    }
    state.grid = self.currentGrid.copy;
    // The grid can't be copied later unless it has a delegate. Use _state since it is an immutable snapshot of this point in time.
    state.grid.delegate = self;

    state.colorMap = self.colorMap.copy;
    state.cursorVisible = self.temporaryDoubleBuffer.explicit ? self.cursorVisible : YES;

    return state;
}

- (void)temporaryDoubleBufferedGridDidExpire {
    [self.currentGrid setAllDirty:YES];
    // Force the screen to redraw right away. Some users reported lag and this seems to fix it.
    // I think the update timer was hitting a worst case scenario which made the lag visible.
    // See issue 3537.
    [self redrawSoon];
}

#pragma mark - PTYAnnotationDelegate

- (void)annotationDidRequestHide:(id<PTYAnnotationReading>)annotation {
}

- (void)annotationStringDidChange:(id<PTYAnnotationReading>)annotation {
}

- (void)annotationWillBeRemoved:(id<PTYAnnotationReading>)annotation {
}

- (void)highlight {
}

- (BOOL)setNoteHidden:(BOOL)hidden {
    return NO;
}

#pragma mark - iTermEventuallyConsistentIntervalTreeSideEffectPerformer

- (void)addEventuallyConsistentIntervalTreeSideEffect:(void (^)(void))block name:(NSString *)name {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        block();
    } name:name];
}

#pragma mark - iTermTokenExecutorDelegate

- (BOOL)tokenExecutorShouldQueueTokens {
    const NSTimeInterval now = [[NSDate date] timeIntervalSinceReferenceDate];
    self.primaryGrid.currentDate = now;
    self.altGrid.currentDate = now;

    if (!self.terminalEnabled) {
        return YES;
    }
    if (self.taskPaused) {
        return YES;
    }
    if (self.copyMode) {
        return YES;
    }
    if (self.shortcutNavigationMode) {
        return YES;
    }
    return NO;
}

- (BOOL)tokenExecutorShouldDiscardToken:(VT100Token *)token
                       withHighPriority:(BOOL)highPriority {
    if (_exited) {
        return YES;
    }
    if (!_terminalEnabled) {
        return YES;
    }
    if (!highPriority && !_isTmuxGateway && _hasMuteCoprocess) {
        DLog(@"%@ (is ssh output=%@, csi.p[0]=%@, csi.p[1]=%@)", token, @(token.type == SSH_OUTPUT), @(token.csi->p[0]), @(token.csi->p[1]));
        // SSH conductor meta tokens must be processed even while muting a coprocess (they
        // drive the ssh protocol, not terminal output). Single source of truth for the set
        // in VT100Token.h so a new meta token (like SSH_IT2 was) is never dropped here.
        // Deliberate behavior note: the canonical set adds SSH_SIDE_CHANNEL, which the prior
        // hand-written switch here discarded. Preserving it is intended -- a mute coprocess
        // must not break the conductor's side channel -- not an accidental byproduct of the
        // consolidation.
        if (VT100TokenTypeIsSSHMeta(token.type)) {
            DLog(@"not discarding token!");
            return NO;
        }
        return YES;
    }
    if (_suppressAllOutput) {
        return YES;
    }
    return NO;
}

- (void)tokenExecutorDidExecuteWithLengthTotal:(NSInteger)lengthTotal
                lengthExcludingInBandSignaling:(NSInteger)lengthExcludingInBandSignaling
                                    throughput:(NSInteger)throughput {
    [self.consumptionLedger frameDidExecuteWithLength:lengthTotal];
    [_executorUpdate addBytesExecutedTotal:lengthTotal
                  excludingInBandSignaling:lengthExcludingInBandSignaling];
    _executorUpdate.estimatedThroughput = throughput;
    iTermExecutorUpdateTickerClient *client = self.executorUpdateClient;
    if (client) {
        [client markNeedsUpdate];
    } else {
        [_executorUpdateScheduler markNeedsUpdate];
    }
}

- (NSString *)tokenExecutorCursorCoordString {
    return VT100GridCoordDescription(self.currentGrid.cursor);
}

// Main queue or mutation queue while joined.
- (void)tokenExecutorSync {
    DLog(@"[side effects] begin");
    [self performLightweightBlockWithJoinedThreads:^(VT100ScreenMutableState * _Nonnull mutableState) {
        [self performSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenSync:mutableState];
        } name:@"tokenExecutorSync calling screenSync"];
    }];
    DLog(@"[side effects] end");
}

// Runs on mutation queue
- (void)tokenExecutorWillExecuteTokens {
    DLog(@"begin");
    [self.linebuffer ensureLastBlockUncopied];
}

// Runs on the main thread or while joined.
- (void)tokenExecutorHandleSideEffectFlags:(int64_t)flags {
    DLog(@"[side effects] tokenExecutorHandleSideEffectFlags:%llx", (long long)flags);
    if (flags & VT100ScreenMutableStateSideEffectFlagNeedsRedraw) {
        [self performSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenNeedsRedraw];
        } name:@"redraw flag"];
    }
    if (flags & VT100ScreenMutableStateSideEffectFlagIntervalTreeVisibleRangeDidChange) {
        [self performIntervalTreeSideEffect:^(id<iTermIntervalTreeObserver> observer) {
            [observer intervalTreeVisibleRangeDidChange];
        } name:@"interval tree visible range did change flag"];
    }
    if (flags & VT100ScreenMutableStateSideEffectFlagDidReceiveLineFeed) {
        const long long lineBufferGeneration = self.linebuffer.generation;
        [self performSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenDidReceiveLineFeedAtLineBufferGeneration:lineBufferGeneration];
        } name:@"received line feed flag"];
    }
    if (flags & VT100ScreenMutableStateSideEffectFlagLineBufferDidDropLines) {
        [self performSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenRefreshFindOnPageView];
        } name:@"drop lines flag"];
    }
}

- (void)willSendReport {
    const int newCount = ++_pendingReportCount;
    DLog(@"_pendingReportCount += 1 -> %@", @(newCount));
}

- (void)didSendReport:(id<VT100ScreenDelegate>)delegate {
    const int newCount = --_pendingReportCount;
    DLog(@"_pendingReportCount -= 1 -> %@", @(newCount));
    if (newCount == 0) {
        [delegate screenDidSendAllPendingReports];
    }
}

// Main queue
- (BOOL)sendingIsBlocked {
    const BOOL result = _pendingReportCount > 0;
    DLog(@"Block sending");
    return result;
}

#pragma mark - iTermLineBufferDelegate

- (void)lineBufferDidDropLines:(LineBuffer *)lineBuffer {
    if (lineBuffer == self.linebuffer) {
        [_tokenExecutor setSideEffectFlagWithValue:VT100ScreenMutableStateSideEffectFlagLineBufferDidDropLines];
    }
}

#pragma mark - iTermPromptStateMachineDelegate

- (VT100GridAbsCoord)promptStateMachineCursorAbsCoord {
    return VT100GridAbsCoordMake(self.currentGrid.cursor.x,
                                 self.currentGrid.cursor.y + self.cumulativeScrollbackOverflow);
}

- (void)promptStateMachineRevealComposerWithPrompt:(NSArray<ScreenCharArray *> *)prompt {
    [self revealComposerWithPrompt:prompt forRedrawnPrompt:NO];
}

- (void)promptStateMachineRevealComposerForRedrawnPrompt:(NSArray<ScreenCharArray *> *)prompt {
    [self revealComposerWithPrompt:prompt forRedrawnPrompt:YES];
}

// A redrawn prompt is one the shell drew again while the user was entering a command at it; the
// delegate keeps the composer's text for it.
- (void)revealComposerWithPrompt:(NSArray<ScreenCharArray *> *)prompt
                forRedrawnPrompt:(BOOL)redrawn {
    if (self.config.autoComposerEnabled) {
        // Joined because the delegate places the composer using the last prompt mark and the
        // scrollback size, which must include the prompt that was just detected.
        [self addJoinedSideEffect:^(id<VT100ScreenDelegate> delegate) {
            if (redrawn) {
                [delegate screenRevealComposerForRedrawnPrompt:prompt];
            } else {
                [delegate screenRevealComposerWithPrompt:prompt];
            }
        } name:@"prompt state machine reveal composer 1"];
    } else {
        [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenDidBecomeAutoComposerEligible];
        } name:@"prompt state machine reveal composer 2"];
    }
}

- (void)promptStateMachineDismissComposer {
    if (!self.config.autoComposerEnabled) {
        return;
    }
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenDismissComposer];
        [unpauser unpause];
    } name:@"prompt state machine dismiss composer"];
}

- (NSArray<ScreenCharArray *> *)promptStateMachineLastPrompt {
    id<VT100ScreenMarkReading> mark = [self lastPromptMark];
    return mark.promptText;
}

- (void)promptStateMachineAppendCommandToComposer:(NSString *)command {
    if (!self.config.autoComposerEnabled) {
        return;
    }
    [self addPausedSideEffect:^(id<VT100ScreenDelegate> delegate, iTermTokenExecutorUnpauser *unpauser) {
        [delegate screenAppendStringToComposer:command];
        [unpauser unpause];
    } name:@"prompt state machine append command to composer"];
}

- (void)promptStateMachineCheckForPrompt {
    DLog(@"Prompt check requested");
    if (_triggerEvaluator.havePromptDetectingTrigger) {
        DLog(@"Have a prompt-detecting trigger");
        [_triggerEvaluator resetRateLimit];
        [self performPeriodicTriggerCheck];
    }
}

#pragma mark - iTermKittyImageControllerDelegate

// The store of the screen in use. It is derived from currentGrid rather than kept in step with
// it, so every path that changes currentGrid (switching screens, restoring a saved state,
// resizing) leaves it right.
- (iTermKittyImageController *)kittyImageController {
    return [self kittyImageControllerForGrid:self.currentGrid];
}

// The store of the screen not in use.
- (iTermKittyImageController *)hiddenKittyImageController {
    return (self.altGrid != nil && self.currentGrid == self.altGrid) ? _primaryKittyImageController : _alternateKittyImageController;
}

- (iTermKittyImageController *)kittyImageControllerForGrid:(VT100Grid *)grid {
    if (grid != nil && grid == self.altGrid) {
        return _alternateKittyImageController;
    }
    return _primaryKittyImageController;
}

- (long long)kittyScreenTopAbsLine {
    return self.screenTopAbsLine;
}

- (void)eraseKittyPlacementsOnScreenAround:(void (^NS_NOESCAPE)(void))eraseScreen {
    iTermKittyImageController *store = self.kittyImageController;
    // In the alternate screen the placements are always deleted first, as in kitty.
    const BOOL afterMovingText = (self.currentGrid == self.primaryGrid &&
                                  iTermKittyImageController.placementsFollowErasedTextIntoHistory);
    if (!afterMovingText) {
        [store clearPlacementsOnScreenOnly:YES screenTop:self.kittyScreenTopAbsLine];
    }
    eraseScreen();
    if (afterMovingText) {
        [store clearPlacementsOnScreenOnly:YES screenTop:self.kittyScreenTopAbsLine];
    }
}

- (void)scrollKittyPlacementsDownBy:(int)amount {
    iTermKittyImageController *store = self.kittyImageController;
    VT100Grid *grid = self.currentGrid;
    if (amount <= 0 || !store.hasNonVirtualPlacements || grid.haveColumnScrollRegion) {
        // With left and right margins only the text between them moves, and kitty has no such
        // margins, so placements stay.
        return;
    }
    const long long screenTop = self.kittyScreenTopAbsLine;
    // kitty clips placements at the region's edges only when scroll margins are set.
    [store scrollRegionTop:screenTop + grid.topMargin
                    bottom:screenTop + grid.bottomMargin
                        by:amount
                     clips:grid.haveRowScrollRegion];
}

- (void)kittyImageControllerReportWithMessage:(NSString *)string {
    [self willSendReport];
    __weak __typeof(self) weakSelf = self;
    const NSStringEncoding encoding = self.terminal.encoding;
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        DLog(@"begin side-effect");
        [delegate screenSendReportData:[string dataUsingEncoding:encoding]];
        [weakSelf didSendReport:delegate];
    } name:@"kitty image report"];
}

- (void)kittyImageControllerPlacementsDidChange {
    // The controller rebuilds its draws when they are next read, which happens when the main
    // thread's copy of the state is synchronized, so a burst of commands costs one rebuild.
    DLog(@"kittyImageControllerPlacementsDidChange called");
    [self setNeedsRedraw];
}

// The controller caches the draws and rebuilds them only after a change. This is read on the
// mutation queue, or on the main queue while the threads are joined (when the main thread's copy
// is synchronized, and through the sanitizing adapter), so it never runs while the mutation queue
// is changing the controller.
- (NSArray<iTermKittyImageDraw *> *)kittyImageDraws {
    NSArray<iTermKittyImageDraw *> *draws = [self.kittyImageController draws];
    iTermKittyImageController *hiddenStore = self.hiddenKittyImageController;
    if (self.altGrid == nil || !hiddenStore.hasPlacements) {
        return draws;
    }
    // The scrollback is shared by both screens: it holds the main screen's history and, when the
    // alternate screen saves its lines, the alternate screen's too. So the other screen's
    // non-virtual placements in the scrollback (cut at the screen's top when they cross it) are
    // drawn too, while those on that screen itself are not. Only these draws are shared:
    // commands and ids stay with each screen's own store. The other screen's virtual placements
    // are given too, marked as such, so that Unicode placeholder cells on the scrollback lines
    // that screen wrote (see -kittyPlaceholderLinesOfHiddenScreen) show its images. Placements
    // relative to its virtual placements are not drawn.
    const long long screenTop = self.kittyScreenTopAbsLine;
    [hiddenStore catchUpWithScreenTop:screenTop];
    NSArray<iTermKittyImageDraw *> *history = [hiddenStore drawsAbove:screenTop];
    NSArray<iTermKittyImageDraw *> *hiddenVirtual = hiddenStore.hasVirtualPlacements ? [hiddenStore virtualDrawsOfTheScreenNotShown] : @[];
    if (history.count == 0 && hiddenVirtual.count == 0) {
        return draws;
    }
    return [[history arrayByAddingObjectsFromArray:hiddenVirtual] arrayByAddingObjectsFromArray:draws];
}

// The scrollback lines that the screen not shown wrote, whose kitty Unicode placeholder cells
// name that screen's images. The alternate screen's store records the lines it wrote; every
// other scrollback line was written by the main screen. Nil when the screen not shown has no
// virtual placement, since then no placeholder can show one of its images. This runs on every
// synchronization of the state, so it allocates nothing while nothing changed.
- (iTermKittyLineSet *)kittyPlaceholderLinesOfHiddenScreen {
    if (self.altGrid == nil || !self.hiddenKittyImageController.hasVirtualPlacements) {
        return nil;
    }
    return [_alternateKittyImageController scrollbackLinesOfTheScreenNotShownWithThisScreenShown:self.currentGrid == self.altGrid
                                                                                       screenTop:self.kittyScreenTopAbsLine
                                                                                       firstLine:self.cumulativeScrollbackOverflow];
}

- (VT100GridAbsCoord)kittyImageControllerCursorCoord {
    return VT100GridAbsCoordFromCoord(self.currentGrid.cursor, self.numberOfScrollbackLines + self.totalScrollbackOverflow);
}

// Moves the cursor after a put as kitty does: see iTermKittyCursorMove.
- (void)kittyImageControllerMoveCursorWithDx:(NSInteger)dx dy:(NSInteger)dy {
    VT100Grid *grid = self.currentGrid;
    // This is kitty's rule for adding lines to the scrollback when it scrolls past an image: no
    // top margin is set, and the screen keeps a scrollback (an alternate screen keeps one only
    // when the user asked for it). It is not the condition appendLineFeed uses.
    const BOOL linesGoToScrollback = (grid.topMargin == 0 && [self gridKeepsScrollback:grid]);
    iTermKittyCursorMove *move =
        [iTermKittyCursorMove moveFromCursor:grid.cursor
                                          dx:dx
                                          dy:dy
                                       width:grid.size.width
                                      height:grid.size.height
                                   scrollTop:grid.topMargin
                                scrollBottom:grid.bottomMargin
                                  originMode:self.terminal.originMode
                         linesGoToScrollback:linesGoToScrollback
                          scrollbackCapacity:self.unlimitedScrollback ? NSIntegerMax : self.config.maxScrollbackLines
                          hasRowScrollRegion:grid.haveRowScrollRegion];
    if (move.lineFeeds > 0) {
        // Each line is a line feed at the bottom of the scroll region, so the text, the
        // scrollback and the placements (including the one just put) move as they do for any
        // other line feed there.
        grid.cursor = VT100GridCoordMake(move.x, grid.bottomMargin);
        for (NSInteger i = 0; i < move.lineFeeds; i++) {
            [self appendLineFeed];
        }
    }
    if (move.imageOnlyLines > 0 && !grid.haveColumnScrollRegion) {
        // The rest of the rows move only the placements. With left and right margins only the
        // text between them scrolls, and kitty has no such margins, so placements stay, as they
        // do for a line feed.
        [self.kittyImageController moveImagesOnlyWithLinesGoToScrollback:linesGoToScrollback
                                                               screenTop:self.kittyScreenTopAbsLine
                                                                  height:grid.size.height
                                                                  amount:move.imageOnlyLines];
    }
    grid.cursor = VT100GridCoordMake(move.x, move.y);
}

- (NSSize)kittyImageControllerCellSize {
    const CGFloat scale = MAX(1.0, self.config.backingScaleFactor);
    NSSize size = self.config.cellSize;
    size.width *= scale;
    size.height *= scale;
    return size;
}

- (long long)kittyImageControllerScreenAbsLine {
    return self.numberOfScrollbackLines + self.totalScrollbackOverflow;
}

// The session's colors as they are now, including entries changed by OSC 4, and the settings
// that take the cursor and selected text colors from the cell.
- (iTermKittyIndexedColorPalette *)kittyImageControllerIndexedColorPalette {
    return [[iTermKittyIndexedColorPalette alloc] initWithColorMap:self.mutableColorMap
                                                  smartCursorColor:self.config.smartCursorColor
                                         selectedTextKeepsItsColor:self.config.selectedTextKeepsItsColor];
}

// kitty graphics images in the indexed color formats take their colors from the color map, on
// both screens and in the scrollback, so both stores are told when a color may have changed.
// This runs wherever the mutable color map is changed: on the mutation queue, or on the main
// thread while the threads are joined. It only records the change; the images take on the new
// colors in -applyPendingKittyIndexedColorChanges, before the next frame is drawn. When either
// store shows an indexed image, a frame is asked for once, through the session's display
// cadence rather than an immediate redraw, so that a burst of changes, each applied in a side
// effect of its own, is drawn and recolored once.
- (void)kittyIndexedColorsMayHaveChanged {
    const BOOL primary = [_primaryKittyImageController indexedColorsMayHaveChanged];
    const BOOL alternate = [_alternateKittyImageController indexedColorsMayHaveChanged];
    if ((primary || alternate) && !_kittyIndexedColorFrameRequested) {
        _kittyIndexedColorFrameRequested = YES;
        [self addSideEffect:^(id<VT100ScreenDelegate> delegate) {
            [delegate screenScheduleRedrawSoon];
        } name:@"kitty indexed colors changed"];
    }
}

- (BOOL)applyPendingKittyIndexedColorChanges {
    _kittyIndexedColorFrameRequested = NO;
    const BOOL primary = [_primaryKittyImageController applyPendingIndexedColorChange];
    const BOOL alternate = [_alternateKittyImageController applyPendingIndexedColorChange];
    return primary || alternate;
}

// The store of the screen shown draws its placements anywhere in the view. The other store's are
// drawn only in the shared scrollback above the screen (see -kittyImageDraws), and its virtual
// placements only in scrollback lines that screen wrote, so its images count as visible only for
// lines above the screen's top.
- (BOOL)advanceKittyAnimationsWithFirstVisibleLine:(long long)firstLine
                                         lineCount:(long long)lineCount
                             secondsUntilNextFrame:(NSTimeInterval *)secondsUntilNextFrame {
    const long long end = firstLine + MAX(0, lineCount);
    NSTimeInterval shownDelay = INFINITY;
    const BOOL shownChanged = [self.kittyImageController advanceAnimationsFromLine:firstLine
                                                                            toLine:end
                                                            drawsVirtualPlacements:YES
                                                             secondsUntilNextFrame:&shownDelay];
    NSTimeInterval hiddenDelay = INFINITY;
    BOOL hiddenChanged = NO;
    iTermKittyImageController *hiddenStore = self.altGrid != nil ? self.hiddenKittyImageController : nil;
    if (hiddenStore.hasRunningAnimations) {
        const long long screenTop = self.kittyScreenTopAbsLine;
        [hiddenStore catchUpWithScreenTop:screenTop];
        hiddenChanged = [hiddenStore advanceAnimationsFromLine:firstLine
                                                        toLine:MIN(end, screenTop)
                                        drawsVirtualPlacements:NO
                                         secondsUntilNextFrame:&hiddenDelay];
    }
    if (secondsUntilNextFrame) {
        *secondsUntilNextFrame = MIN(shownDelay, hiddenDelay);
    }
    return shownChanged || hiddenChanged;
}

#pragma mark - iTermPathSnifferDelegate

- (void)pathSniffer:(iTermPathSniffer *)pathSniffer
      didDetectPath:(NSString *)path
            inRange:(VT100GridAbsCoordRange)range {
    DLog(@"Detected %@ at %@", path, VT100GridAbsCoordRangeDescription(range));

    iTermPathMark *pathMark = [[iTermPathMark alloc] initWithRemoteHost:self.lastRemoteHost
                                                                   path:path];
    [self.mutableIntervalTree addObject:pathMark
                           withInterval:[self intervalForGridAbsCoordRange:range]];
}

- (void)stat:(NSString *)path
       queue:(dispatch_queue_t)queue
  completion:(void (^)(int32_t, const struct stat *))completion {
    [self addSideEffect:^(id<VT100ScreenDelegate>  _Nonnull delegate) {
        [delegate screenStatPath:path queue:queue completion:completion];
    } name:@"stat path"];
}

@end


@implementation VT100ScreenTokenExecutorUpdate {
    NSInteger _estimatedThroughput;
    NSInteger _numberOfBytesExecutedTotal;
    NSInteger _numberOfBytesExecutedExcludingInBandSignaling;
    BOOL _inputHandled;
}

- (void)addBytesExecutedTotal:(NSInteger)total excludingInBandSignaling:(NSInteger)excludingInBandSignaling {
    @synchronized (self) {
        _dirty = YES;
        _numberOfBytesExecutedTotal += total;
        _numberOfBytesExecutedExcludingInBandSignaling += excludingInBandSignaling;
    }
}

- (NSInteger)estimatedThroughput {
    @synchronized (self) {
        return _estimatedThroughput;
    }
}

- (void)setEstimatedThroughput:(NSInteger)estimatedThroughput {
    @synchronized (self) {
        _estimatedThroughput = estimatedThroughput;
    }
}

- (NSInteger)numberOfBytesExecutedTotal {
    @synchronized (self) {
        return _numberOfBytesExecutedTotal;
    }
}

- (NSInteger)numberOfBytesExecutedExcludingInBandSignaling {
    @synchronized (self) {
        return _numberOfBytesExecutedExcludingInBandSignaling;
    }
}

- (void)didHandleInput {
    @synchronized (self) {
        _dirty = YES;
        _inputHandled = YES;
    }
}

- (BOOL)inputHandled {
    @synchronized (self) {
        return _inputHandled;
    }
}

- (VT100ScreenTokenExecutorUpdate *)fork {
    @synchronized (self) {
        VT100ScreenTokenExecutorUpdate *copy = [self copyWithZone:nil];
        _numberOfBytesExecutedTotal = 0;
        _numberOfBytesExecutedExcludingInBandSignaling = 0;
        _inputHandled = NO;
        return copy;
    }
}

- (id)copyWithZone:(NSZone *)zone {
    @synchronized (self) {
        VT100ScreenTokenExecutorUpdate *copy = [[VT100ScreenTokenExecutorUpdate alloc] init];
        [copy addBytesExecutedTotal:_numberOfBytesExecutedTotal
                       excludingInBandSignaling:_numberOfBytesExecutedExcludingInBandSignaling];
        if (_inputHandled) {
            [copy didHandleInput];
        }
        copy.estimatedThroughput = self.estimatedThroughput;
        return copy;
    }
}

@end
