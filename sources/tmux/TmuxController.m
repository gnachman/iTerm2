//
//  TmuxController.m
//  iTerm
//
//  Created by George Nachman on 11/27/11.
//

#import "TmuxController.h"
#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermApplicationDelegate.h"
#import "iTermController.h"
#import "iTermInitialDirectory.h"
#import "iTermInitialDirectory+Tmux.h"
#import "iTermKeyMappings.h"
#import "iTermKeystroke.h"
#import "iTermLSOF.h"
#import "iTermNotificationController.h"
#import "iTermPreferences.h"
#import "iTermProfilePreferences.h"
#import "iTermShortcut.h"
#import "iTermTmuxBufferSizeMonitor.h"
#import "iTermTmuxOptionMonitor.h"
#import "iTermTuple.h"
#import "NSArray+iTerm.h"
#import "NSData+iTerm.h"
#import "NSDate+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSFont+iTerm.h"
#import "NSStringITerm.h"
#import "PreferencePanel.h"
#import "PseudoTerminal.h"
#import "PTYSession.h"
#import "PTYTab.h"
#import "PTYTextView.h"
#import "RegexKitLite.h"
#import "TmuxControllerRegistry.h"
#import "TmuxDashboardController.h"
#import "TmuxGateway.h"
#import "TmuxWindowOpener.h"
#import "TSVParser.h"

NSNotificationName const kTmuxControllerServerLocalityDidBecomeKnown = @"kTmuxControllerServerLocalityDidBecomeKnown";
NSString *const kTmuxControllerSessionsWillChange = @"kTmuxControllerSessionsWillChange";
NSString *const kTmuxControllerSessionsDidChange = @"kTmuxControllerSessionsDidChange";
NSString *const kTmuxControllerDetachedNotification = @"kTmuxControllerDetachedNotification";
NSString *const kTmuxControllerDetachedSessionGuidKey = @"sessionGuid";
NSString *const kTmuxControllerWindowsChangeNotification = @"kTmuxControllerWindowsChangeNotification";
NSString *const kTmuxControllerWindowWasRenamed = @"kTmuxControllerWindowWasRenamed";
NSString *const kTmuxControllerWindowDidOpen = @"kTmuxControllerWindowDidOpen";
NSString *const kTmuxControllerAttachedSessionDidChange = @"kTmuxControllerAttachedSessionDidChange";
NSString *const kTmuxControllerWindowDidClose = @"kTmuxControllerWindowDidClose";
NSString *const kTmuxControllerSessionWasRenamed = @"kTmuxControllerSessionWasRenamed";
NSString *const kTmuxControllerDidFetchSetTitlesStringOption = @"kTmuxControllerDidFetchSetTitlesStringOption";
NSString *const iTermTmuxControllerWillKillWindow = @"iTermTmuxControllerWillKillWindow";
NSString *const kTmuxControllerDidChangeHiddenWindows = @"kTmuxControllerDidChangeHiddenWindows";

static NSString *const iTermTmuxControllerEncodingPrefixHotkeys = @"h_";
static NSString *const iTermTmuxControllerEncodingPrefixTabColors = @"t_";
static NSString *const iTermTmuxControllerEncodingPrefixAffinities = @"a_";
static NSString *const iTermTmuxControllerEncodingPrefixBuriedIndexes = @"b_";
static NSString *const iTermTmuxControllerEncodingPrefixOrigins = @"o_";
static NSString *const iTermTmuxControllerEncodingPrefixHidden = @"i_";
static NSString *const iTermTmuxControllerEncodingPrefixUserVars = @"u_";
// Value of an @it2_client_* option: c_ followed by hex of a JSON record. See advertiseIT2Client.
static NSString *const iTermTmuxControllerEncodingPrefixIT2Client = @"c_";
// One per attached iTerm2, suffixed with the hex-encoded tmux client name. Read by it2 in a pane;
// keep in step with it2.py and it2cli's TmuxOwnership.swift.
static NSString *const iTermTmuxControllerIT2ClientOptionPrefix = @"@it2_client_";

// terminalGuid:settings;terminalGuid:settings;…
// Where `settings` is key=value&key=value&…
static NSString *const iTermTmuxControllerEncodingPrefixPerWindowSettings = @"w_";
static NSString *const iTermTmuxControllerEncodingPrefixPerTabSettings = @"T_";
// JSON; see iTermTmuxTabGroups.swift.
static NSString *const iTermTmuxControllerEncodingPrefixTabGroups = @"g_";
static NSString *const iTermTmuxControllerEncodingPrefixTabGroupParents = @"p_";

static NSString *const iTermTmuxControllerSplitStateCompletion = @"completion";
static NSString *const iTermTmuxControllerSplitStateInitialPanes = @"initial panes";
static NSString *const iTermTmuxControllerPhonyAffinity = @"phony";

// Unsupported global options:
static NSString *const kAggressiveResize = @"aggressive-resize";

@interface TmuxController ()<iTermTmuxBufferSizeMonitorDelegate>

@property(nonatomic, copy) NSString *clientName;
@property(nonatomic, copy, readwrite) NSString *sessionGuid;

@end

@interface iTermTmuxWindowState : NSObject
@property (nonatomic, strong) PTYTab *tab;
@property (nonatomic) NSInteger refcount;
@property (nonatomic, strong) Profile *profile;
@property (nonatomic, strong) NSDictionary *fontOverrides;
@end

@interface iTermTmuxPendingWindow: NSObject
@property (nonatomic, copy) void (^completion)(int);
@property (nonatomic, strong) NSNumber *index;  // Tab index. Nullable.

+ (instancetype)trivialInstance;
+ (instancetype)withIndex:(NSNumber *)index completion:(void (^)(int))completion;
@end

@implementation iTermTmuxPendingWindow

+ (instancetype)trivialInstance {
    return [[self alloc] initWithIndex:nil completion:^(int i) { }];
}

+ (instancetype)withIndex:(NSNumber *)index completion:(void (^)(int))completion {
    return [[self alloc] initWithIndex:index completion:completion];
}

- (instancetype)initWithIndex:(NSNumber *)index completion:(void (^)(int))completion {
    if (!completion) {
        return [self initWithIndex:index completion:^(int i) { }];
    }
    self = [super init];
    if (self) {
        assert(index == nil || [NSNumber castFrom:index] != nil);
        _index = index;
        _completion = [completion copy];
    }
    return self;
}

@end

@implementation iTermTmuxWindowState
@end

static const NSTimeInterval kTmuxServerLocalityRetryWindow = 10;

@implementation TmuxController {
    // The client size to set once the initial list-windows has told us the windows' sizes, or nil.
    // See -openWindowsOfSize:.
    NSValue *_deferredInitialClientSize;
    // Whether pinning grows windows with split panes that are smaller than
    // _deferredInitialClientSize to it. Windows with one pane always grow.
    BOOL _deferredInitialClientSizeGrowsSplitWindows;
    // Backs the serverIsLocal property, which has a hand-written getter below.
    BOOL _serverIsLocal;
    // Whether the serverIsLocal lookup has ever produced an answer, as opposed to failing. See
    // -determineServerLocality.
    BOOL _serverLocalityKnown;
    // When the last locality attempt ran, so repeated reads of a genuinely remote server do not
    // turn into one sysctl per read.
    NSTimeInterval _lastServerLocalityAttempt;
    // How many times the lookup has been tried since the pid arrived. Settling on "remote"
    // requires at least one retry to have actually happened.
    NSInteger _serverLocalityAttempts;
    // When the server pid first became known, so retries can be bounded. See
    // -refreshServerLocalityIfUnknown.
    NSTimeInterval _serverPidLearnedAt;
    TmuxGateway *gateway_;
    NSMutableDictionary *windowPanes_;  // paneId -> PTYSession *
    NSMutableDictionary<NSNumber *, iTermTmuxWindowState *> *_windowStates;      // Key is window number
    NSArray<iTermTmuxSessionObject *> *sessionObjects_;
    int numOutstandingWindowResizes_;
    NSMutableDictionary *windowPositions_;
    NSSize lastSize_;  // last size for windowDidChange:
    NSString *lastOrigins_;
    NSString *sessionName_;
    int sessionId_;
    NSMutableSet *pendingWindowOpens_;
    NSString *lastSaveAffinityCommand_;
    // tmux windows that want to open as tabs in the same physical window
    // belong to the same equivalence class.
    EquivalenceClassSet *affinities_;
    BOOL windowOriginsDirty_;
    BOOL haveOutstandingSaveWindowOrigins_;
    NSMutableDictionary *origins_;  // window id -> NSValue(Point) window origin
    NSMutableSet<NSNumber *> *hiddenWindows_;
    NSTimer *listSessionsTimer_;  // Used to do a cancelable delayed perform of listSessions.
    BOOL ambiguousIsDoubleWidth_;
    NSMutableDictionary<NSNumber *, NSDictionary *> *_hotkeys;
    NSMutableSet<NSNumber *> *_paneIDs;  // existing pane IDs
    // Remembers control sequences in output for panes about to get a session. See issue 13006.
    iTermTmuxDroppedOutputTracker *_droppedOutputTracker;
    // pane -> (user variable -> value, or NSNull if unset) for variables a buried session's shell
    // set while its pane's state was being fetched. See -buriedPanesDidOpen:.
    NSMutableDictionary<NSNumber *, NSMutableDictionary<NSString *, id> *> *_userVarsSetInOpeningBuriedPanes;
    NSMutableDictionary<NSNumber *, NSString *> *_tabColors;

    // Have we guessed the server version? Don't try to open windows until this is true, because
    // window opening is version-dependent (to avoid triggering bugs in tmux 1.8).
    BOOL _versionKnown;
    BOOL _wantsOpenWindowsInitial;
    // Window opens requested before the version was known, from the tmux dashboard, the API
    // (iTermAPIHelper) or a buried session being restored. Replayed by didGuessVersion, dropped by
    // detach.
    NSMutableArray<void (^)(void)> *_windowOpensAwaitingVersion;

    // Maps a window id string to a dictionary of window flags defined by TmuxWindowOpener (see the
    // top of its header file)
    NSMutableDictionary *_windowOpenerOptions;
    BOOL _manualOpenRequested;
    BOOL _allInitialWindowsAdded;
    BOOL _haveOpenedInitialWindows;
    // From the initial list-windows of an attach (or a change of session) until its windows have
    // all opened.
    BOOL _openingInitialWindows;
    // Adopts the workgroups already on the server once the initial windows are open.
    iTermTmuxWorkgroupAttacher *_workgroupAttacher;
    // Windows holding parked workgroup peers. tmux never reuses a window ID, so entries for closed
    // windows are harmless.
    NSMutableSet<NSNumber *> *_parkedWindows;
    // Sessions for panes in parked windows, by pane. See -registerBuriedSession:withPane:.
    NSMutableDictionary<NSNumber *, PTYSession<iTermTmuxControllerSession> *> *_buriedSessions;
    ProfileModel *_profileModel;
    // Maps the window ID of an about to be opened window to a completion block to invoke when it opens.
    NSMutableDictionary<NSNumber *, iTermTmuxPendingWindow *> *_pendingWindows;
    BOOL _hasStatusBar;
    int _currentWindowID;  // -1 if undefined
    // The attached session's current window as tmux last reported it, or -1 if unknown. Unlike
    // _currentWindowID, which is the window iTerm2 asked tmux to select, this follows tmux's
    // ordered stream of %session-window-changed notifications and window_active fields, so it
    // reflects changes made by other clients and can name a window that hasn't been opened yet.
    int _tmuxCurrentWindowID;
    // Pane -> (Key -> Value)
    NSMutableDictionary<NSNumber *, NSMutableDictionary<NSString *, NSString *> *> *_userVars;
    // Blocks waiting for a pane's session, several per pane (each caller adds its own).
    NSMutableDictionary<NSNumber *, NSMutableArray<void (^)(PTYSession<iTermTmuxControllerSession> *)> *> *_when;
    // Blocks waiting for whichever pane's session is registered next.
    NSMutableArray<void (^)(PTYSession<iTermTmuxControllerSession> *)> *_whenAny;
    NSMutableArray *_listWindowsQueue;
    // If nonnegative, make this pane active after it comes in to being. If negative, invalid.
    int _paneToActivateWhenCreated;
    iTermTmuxBufferSizeMonitor *_tmuxBufferMonitor;
    NSMutableDictionary<NSNumber *, NSValue *> *_windowSizes;  // window -> NSValue cell size
    // Refuses size requests made in response to layout changes when they ping-pong.
    iTermTmuxResizeOscillationGuard *_resizeOscillationGuard;
    // Tabs passed to -adjustWindowSizeIfNeededSoonForTab: whose adjustment hasn't run yet.
    NSMutableOrderedSet<PTYTab *> *_tabsAwaitingWindowSizeAdjustment;
    iTermIdempotentOperationJoiner *_windowSizeAdjustmentJoiner;
    // window id -> iTermTmuxPaneBorderStatus boxed as NSNumber. Absent means off. See issue 12925.
    // Refreshed from list-windows (attach, reconnect, and runtime relists). tmux sends no
    // notification when pane-border-status is toggled mid-session, so a change is not reflected
    // until the next relist; until then the geometry correction can be a row off in either
    // direction. A per-window option subscription would close that gap.
    NSMutableDictionary<NSNumber *, NSNumber *> *_paneBorderStatusByWindow;
    // Panes with pane-border-lines none, kept current by a subscription once the server shows it
    // has floating panes.
    NSMutableSet<NSNumber *> *_borderlessPanes;
    // Every pane in a window layout learned so far. See -paneIsInKnownLayout:.
    NSMutableSet<NSNumber *> *_panesInLayouts;
    iTermTmuxSubscriptionHandle *_paneBorderLinesSubscription;
    BOOL _versionDetected;
    // A kill-window went out for the attached session. See -exitExpected.
    BOOL _killedWindow;
    // terminal guid -> [(tmux window id, tab index), ...]
    NSMutableDictionary<NSString *, NSMutableArray<iTermTuple<NSNumber *, NSNumber *> *> *> *_buriedWindows;
    NSString *_lastSaveBuriedIndexesCommand;

    NSString *_lastSavePerWindowSettingsCommand;
    NSDictionary<NSString *, NSString *> *_perWindowSettings;

    NSString *_lastSavePerTabSettingsCommand;
    // tmux window ID (as a string) -> its per-tab setting, as last loaded or saved.
    NSDictionary<NSString *, NSString *> *_perTabSettings;
    // Whether the attached session's @per_tab_settings and @tab_groups have been read. Saving
    // before then would overwrite them.
    BOOL _perTabSettingsLoaded;
    BOOL _tabGroupsLoaded;

    NSString *_lastSaveTabGroupsCommand;
    // tmux window ID -> its tab group membership, as last loaded or saved.
    NSDictionary<NSNumber *, iTermTmuxTabGroupMembership *> *_tabGroups;
    // tmux windows that closed while attached. Their tabs may linger briefly and must not be
    // saved back into _perTabSettings or _tabGroups. tmux does not reuse window IDs, but a window
    // can leave the session and come back with the same ID (move-window, link-window).
    NSMutableSet<NSNumber *> *_closedWindowIDs;
    NSString *_lastSaveTabGroupParentsCommand;
    // sub-group ID -> its parent's definition, as last loaded or saved. See
    // iTermTmuxTabGroups.swift for why this is separate from _tabGroups.
    NSDictionary<NSString *, iTermTmuxTabGroupMembership *> *_tabGroupParents;

    // When positive do not send select-pane or select-window commands when the selected pane
    // or window changes. This is to prevent getting into a loop like this:
    // 1. > select-window -t @2            // iTerm2-initiated
    // 2. > select-window -t @3            // iTerm2-initiated
    // 3. < %session-window-changed $1 @2  // Notification for (1)
    // 4. > select-window -t @2            // In response to (3)
    // 5. < %session-window-changed $1 @3  // Notification for (2)
    // 6. > select-window -t @3            // In response to (5)
    // 7. < %session-window-changed $1 @2  // Notification for (4)
    // 8. > select-window -t @2            // In response to (7)
    // 9. < %session-window-changed $1 @3  // Notification for (6)
    // GOTO 6
    // If we don't tell tmux to change the active window or pane in response to its notification
    // we'll eventually catch up to its current state and remain stable.
    NSInteger _suppressActivityChanges;
    // Number of window-change notifications to ignore. Incremented when a select-window we sent
    // will change tmux's current window (see -setCurrentWindow:), decremented when we receive a
    // session-window-changed notification. This prevents the UI
    // from flickering when quickly switching tabs (e.g., cmd-2 then cmd-3) by ignoring the
    // stale notifications that arrive after the UI has already moved on.
    NSInteger _ignoreWindowChangeNotificationCount;
    BOOL _shouldWorkAroundTabBug;

    // Window frames before font size changes. Used to preserve window size in
    // the face of font sizes by just setting it back to the right size after
    // font size changes are finished happening.
    NSMutableDictionary<NSString *, NSValue *> *_savedFrames;
    BOOL _phonyCommandOutstanding;

    // What tmux calls this control-mode client (#{client_name}, the tty path). Nil until the
    // reply to loadTmuxClientName arrives. Keys this controller's it2 client record and the OSC
    // query tracker.
    NSString *_tmuxClientName;
    // initializeClientTracker ran before the client name was known; create the tracker when it is.
    BOOL _wantsClientTracker;

    // OSC query support for tmux 3.6+
    iTermTmuxClientTracker *_clientTracker;
    iTermTmuxOptionMonitor *_getClipboardMonitor;
    iTermTmuxOptionMonitor *_setClipboardMonitor;
    NSInteger _getClipboardValue;  // >= 2 means we should respond to OSC 52 queries (tmux > 3.6)
    NSInteger _setClipboardValue;  // < 2 means we should respond to OSC 52 queries (tmux 3.6)
}

@synthesize gateway = gateway_;
@synthesize windowPositions = windowPositions_;
@synthesize sessionName = sessionName_;
@synthesize sessionObjects = sessionObjects_;
@synthesize ambiguousIsDoubleWidth = ambiguousIsDoubleWidth_;
@synthesize sessionId = sessionId_;
@synthesize detached = detached_;

static NSDictionary *iTermTmuxControllerMakeFontOverrides(iTermFontTable *fontTable,
                                                          CGFloat hs,
                                                          CGFloat vs) {
    return @{ KEY_NORMAL_FONT: fontTable.asciiFont.font.stringValue,
              KEY_NON_ASCII_FONT: fontTable.defaultNonASCIIFont.font.stringValue,
              KEY_FONT_CONFIG: fontTable.configString ?: [NSNull null],
              KEY_HORIZONTAL_SPACING: @(hs),
              KEY_VERTICAL_SPACING: @(vs) };
}
static NSDictionary *iTermTmuxControllerDefaultFontOverridesFromProfile(Profile *profile) {
    return iTermTmuxControllerMakeFontOverrides([iTermFontTable fontTableForProfile:profile],
                                                [iTermProfilePreferences floatForKey:KEY_HORIZONTAL_SPACING inProfile:profile],
                                                [iTermProfilePreferences floatForKey:KEY_VERTICAL_SPACING inProfile:profile]);
}

- (instancetype)initWithGateway:(TmuxGateway *)gateway
                     clientName:(NSString *)clientName
                        profile:(NSDictionary *)profile
                   profileModel:(ProfileModel *)profileModel {
    self = [super init];
    if (self) {
        _sharedProfile = [profile copy];
        _profileModel = profileModel;
        _sharedFontOverrides = iTermTmuxControllerDefaultFontOverridesFromProfile(profile);
        _sharedKeyMappingOverrides = [iTermKeyMappings keyMappingsForProfile:profile] ?: @{};

        gateway_ = gateway;
        _paneIDs = [[NSMutableSet alloc] init];
        _droppedOutputTracker = [[iTermTmuxDroppedOutputTracker alloc] init];
        _userVarsSetInOpeningBuriedPanes = [[NSMutableDictionary alloc] init];
        windowPanes_ = [[NSMutableDictionary alloc] init];
        _windowStates = [[NSMutableDictionary alloc] init];
        windowPositions_ = [[NSMutableDictionary alloc] init];
        origins_ = [[NSMutableDictionary alloc] init];
        pendingWindowOpens_ = [[NSMutableSet alloc] init];
        hiddenWindows_ = [[NSMutableSet alloc] init];
        _parkedWindows = [[NSMutableSet alloc] init];
        _buriedSessions = [[NSMutableDictionary alloc] init];
        _hotkeys = [[NSMutableDictionary alloc] init];
        _tabColors = [[NSMutableDictionary alloc] init];
        self.clientName = [[TmuxControllerRegistry sharedInstance] uniqueClientNameBasedOn:clientName];
        _windowOpenerOptions = [[NSMutableDictionary alloc] init];
        _pendingWindows = [[NSMutableDictionary alloc] init];
        _windowOpensAwaitingVersion = [[NSMutableArray alloc] init];
        _currentWindowID = -1;
        _tmuxCurrentWindowID = -1;
        _userVars = [[NSMutableDictionary alloc] init];
        _when = [[NSMutableDictionary alloc] init];
        _whenAny = [[NSMutableArray alloc] init];
        [[TmuxControllerRegistry sharedInstance] setController:self forClient:_clientName];
        _listWindowsQueue = [[NSMutableArray alloc] init];
        _paneToActivateWhenCreated = -1;
        _buriedWindows = [[NSMutableDictionary alloc] init];
        _savedFrames = [[NSMutableDictionary alloc] init];
        __weak __typeof(self) weakSelf = self;
        [iTermPreferenceDidChangeNotification subscribe:self
                                                  block:^(iTermPreferenceDidChangeNotification * _Nonnull notification) {
            if ([notification.key isEqualToString:kPreferenceKeyTmuxPauseModeAgeLimit]) {
                [weakSelf enablePauseModeIfPossible];
            }
        }];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(textViewWillChangeFont:)
                                                     name:PTYTextViewWillChangeFontNotification
                                                   object:nil];

        _windowSizes = [[NSMutableDictionary alloc] init];
        _resizeOscillationGuard = [[iTermTmuxResizeOscillationGuard alloc] init];
        _tabsAwaitingWindowSizeAdjustment = [[NSMutableOrderedSet alloc] init];
        _windowSizeAdjustmentJoiner = [iTermIdempotentOperationJoiner asyncJoiner:dispatch_get_main_queue()];
        _paneBorderStatusByWindow = [[NSMutableDictionary alloc] init];
        _borderlessPanes = [[NSMutableSet alloc] init];
        _panesInLayouts = [[NSMutableSet alloc] init];
        RLog(@"Create %@ with gateway=%@", self, gateway_);
    }
    return self;
}

- (iTermTmuxPaneBorderStatus)paneBorderStatusForWindow:(int)window {
    return (iTermTmuxPaneBorderStatus)[_paneBorderStatusByWindow[@(window)] integerValue];
}

- (void)setPaneBorderStatus:(iTermTmuxPaneBorderStatus)status forWindow:(int)window {
    if (status == iTermTmuxPaneBorderStatusOff) {
        [_paneBorderStatusByWindow removeObjectForKey:@(window)];
        return;
    }
    _paneBorderStatusByWindow[@(window)] = @(status);
}

- (Profile *)profileForWindow:(int)window {
    if (!_variableWindowSize) {
        return [self sharedProfile];
    }
    Profile *original = _windowStates[@(window)].profile;
    if (!original) {
        return [self sharedProfile];
    }
    NSMutableDictionary *temp = [original mutableCopy];
    [temp it_mergeFrom:_windowStates[@(window)].fontOverrides];
    return temp;
}

- (NSDictionary *)fontOverridesForWindow:(int)window {
    if (!_variableWindowSize) {
        return [self sharedFontOverrides];
    }
    return _windowStates[@(window)].fontOverrides ?: self.sharedFontOverrides;
}

- (NSDictionary *)sharedProfile {
    Profile *profile = [_profileModel bookmarkWithGuid:_sharedProfile[KEY_GUID]] ?: _sharedProfile;
    NSMutableDictionary *temp = [profile mutableCopy];
    [_sharedFontOverrides enumerateKeysAndObjectsUsingBlock:^(id  _Nonnull key, id  _Nonnull obj, BOOL * _Nonnull stop) {
        temp[key] = obj;
    }];
    NSMutableDictionary *updatedKeyMappings = [temp[KEY_KEYBOARD_MAP] mutableCopy];
    [_sharedKeyMappingOverrides enumerateKeysAndObjectsUsingBlock:^(id  _Nonnull key, id  _Nonnull obj, BOOL * _Nonnull stop) {
        updatedKeyMappings[key] = obj;
    }];
    temp[KEY_KEYBOARD_MAP] = updatedKeyMappings;
    return temp;
}

// Called when listing window finishes. Happens for all new windows/tabs, whether initiated by iTerm2 or not.
- (void)openWindowWithIndex:(int)windowIndex
                       name:(NSString *)name
                       size:(NSSize)size
                     layout:(NSString *)layout
              visibleLayout:(NSString *)visibleLayout
                 affinities:(NSSet *)affinities
                windowFlags:(NSString *)windowFlags
                    profile:(Profile *)profile
                    initial:(BOOL)initial
                   tabIndex:(NSNumber *)tabIndex {
    DLog(@"openWindowWithIndex:%d name:%@ affinities:%@ flags:%@ initial:%@",
         windowIndex, name, affinities, windowFlags, @(initial));
    if (!gateway_) {
        RLog(@"Deciding NOT to open window because gateway is nil");
        return;
    }
    NSNumber *n = [NSNumber numberWithInt:windowIndex];
    if ([pendingWindowOpens_ containsObject:n]) {
        return;
    }
    NSString *originalTerminalGUID = nil;
    DLog(@"Opening window with affinities: %@", [affinities.allObjects componentsJoinedByString:@" "]);
    DLog(@"Existing affinities:");
    [affinities_ log];
    for (NSString *a in affinities) {
        if ([a hasPrefix:@"pty-"]) {
            originalTerminalGUID = a;
        }
        [affinities_ setValue:a
                 equalToValue:[NSString stringWithInt:windowIndex]];
    }
    [pendingWindowOpens_ addObject:n];
    TmuxWindowOpener *windowOpener = [TmuxWindowOpener windowOpener];
    windowOpener.ambiguousIsDoubleWidth = ambiguousIsDoubleWidth_;
    windowOpener.unicodeVersion = self.unicodeVersion;
    windowOpener.windowIndex = windowIndex;
    windowOpener.name = name;
    windowOpener.size = size;
    windowOpener.layout = layout;
    windowOpener.visibleLayout = visibleLayout;
    windowOpener.maxHistory =
        MAX([[gateway_ delegate] tmuxClientSize].height,
            [[gateway_ delegate] tmuxNumberOfLinesOfScrollbackHistory]);
    windowOpener.controller = self;
    windowOpener.gateway = gateway_;
    windowOpener.target = self;
    windowOpener.selector = @selector(windowDidOpen:);
    windowOpener.windowOptions = _windowOpenerOptions;
    windowOpener.zoomed = windowFlags ? @([windowFlags containsString:@"Z"]) : nil;
    windowOpener.manuallyOpened = _manualOpenRequested;
    windowOpener.allInitialWindowsAdded = _allInitialWindowsAdded;
    windowOpener.tabColors = _tabColors;
    windowOpener.profile = profile;
    windowOpener.initial = initial;
    windowOpener.anonymous = (_pendingWindows[@(windowIndex)] == nil);
    windowOpener.completion = _pendingWindows[@(windowIndex)].completion;
    windowOpener.minimumServerVersion = self.gateway.minimumServerVersion;
    windowOpener.tabIndex = tabIndex ?: _pendingWindows[@(windowIndex)].index;
    windowOpener.windowGUID = [self windowGUIDInAffinities:affinities];
    windowOpener.perWindowSettings = _perWindowSettings;
    windowOpener.perTabSettings = _perTabSettings;
    windowOpener.tabGroups = _tabGroups;
    windowOpener.tabGroupParents = [iTermTmuxTabGroups parentsByPruning:_tabGroupParents
                                                  toGroupsOfMemberships:_tabGroups];
    windowOpener.shouldWorkAroundTabBug = _shouldWorkAroundTabBug;
    DLog(@"windowGUID=%@ perWindowSettings=%@ perTabSettings=%@",
         windowOpener.windowGUID, windowOpener.perWindowSettings, windowOpener.perTabSettings);
    if (originalTerminalGUID) {
        __weak __typeof(self) weakSelf = self;
        windowOpener.newWindowBlock = ^(NSString *terminalGUID) {
            [weakSelf replaceOldTerminalGUID:originalTerminalGUID with:terminalGUID];
        };
    }
    [_pendingWindows removeObjectForKey:@(windowIndex)];
    _manualOpenRequested = NO;
    if (![windowOpener openWindows:YES]) {
        [pendingWindowOpens_ removeObject:n];
    }
}

- (NSString *)windowGUIDInAffinities:(NSSet<NSString *> *)affinities {
    return [affinities.allObjects it_objectPassingTest:^BOOL(NSString *string, NSUInteger index, BOOL *stop) {
        return [string hasPrefix:@"pty-"];
    }];
}

// When we attach we get affinities with terminal GUIDs that may no longer exist. The GUIDs get
// rewritten after creating the window for the first tab. For restored sessions it just works
// because 2nd through Nth tabs can find their comrades through their affinity with its window ID.
// For buried sessions, we must rewrite the terminal GUID since it has no affinity with other tabs
// by window ID.
- (void)replaceOldTerminalGUID:(NSString *)oldGUID with:(NSString *)newGUID {
    RLog(@"rename %@ to %@", oldGUID, newGUID);
    if (_buriedWindows[oldGUID] == nil) {
        DLog(@"no buried windows for that old guid");
        return;
    }
    if (_buriedWindows[newGUID] != nil) {
        RLog(@"already have buried windows for the new guid (wtf?)");
        return;
    }
    _buriedWindows[newGUID] = _buriedWindows[oldGUID];
    [_buriedWindows removeObjectForKey:oldGUID];
}

- (BOOL)setLayoutInTab:(PTYTab *)tab
              toLayout:(NSString *)layout
         visibleLayout:(NSString *)visibleLayout
                zoomed:(NSNumber *)zoomed {
    DLog(@"setLayoutInTab:%@ toLayout:%@ zoomed:%@", tab, layout, zoomed);
    TmuxWindowOpener *windowOpener = [TmuxWindowOpener windowOpener];
    windowOpener.ambiguousIsDoubleWidth = ambiguousIsDoubleWidth_;
    windowOpener.unicodeVersion = self.unicodeVersion;
    windowOpener.layout = layout;
    windowOpener.visibleLayout = visibleLayout;
    windowOpener.maxHistory =
        MAX([[gateway_ delegate] tmuxClientSize].height,
            [[gateway_ delegate] tmuxNumberOfLinesOfScrollbackHistory]);
    windowOpener.controller = self;
    windowOpener.gateway = gateway_;
    windowOpener.windowIndex = [tab tmuxWindow];
    windowOpener.target = self;
    windowOpener.selector = @selector(windowDidOpen:);
    windowOpener.windowOptions = _windowOpenerOptions;
    windowOpener.zoomed = zoomed;
    windowOpener.tabColors = _tabColors;
    windowOpener.profile = [self profileForWindow:tab.tmuxWindow];
    windowOpener.minimumServerVersion = self.gateway.minimumServerVersion;
    windowOpener.shouldWorkAroundTabBug = _shouldWorkAroundTabBug;
    return [windowOpener updateLayoutInTab:tab];
}

- (void)adjustWindowSizeIfNeededForTabs:(NSArray<PTYTab *> *)tabs {
    DLog(@"adjustWindowSizeIfNeededForTabs starting");
    if (![tabs anyWithBlock:^BOOL(PTYTab *tab) { return [tab updatedTmuxLayoutRequiresAdjustment]; }]) {
        DLog(@"adjustWindowSizeIfNeededForTabs: Layouts fit");
        return;
    }
    DLog(@"layout is too large among at least one of: %@", tabs);
    // The tab's root splitter is larger than the window's tabview.
    const BOOL outstandingResize =
    [tabs anyWithBlock:^BOOL(PTYTab *tab) {
        return [[[tab realParentWindow] uniqueTmuxControllers] anyWithBlock:^BOOL(TmuxController *controller) {
            return [controller hasOutstandingWindowResize];
        }];
    }];
    if (outstandingResize) {
        DLog(@"adjustWindowSizeIfNeededForTabs: One of the tabs has a tmux controller with an outstanding window resize. Don't update layouts.");
        return;
    }
    // If there are no outstanding window resizes then setTmuxLayout:tmuxController:
    // has called fitWindowToTabs:, and it's still too big, so shrink
    // the layout.

    DLog(@"adjustWindowSizeIfNeededForTabs: Tab's root splitter is oversize. Fit layout to windows");
    [self fitLayoutToWindowsInResponseToLayoutChange:YES];
}

- (void)adjustWindowSizeIfNeededSoonForTab:(PTYTab *)tab {
    [_tabsAwaitingWindowSizeAdjustment addObject:tab];
    __weak __typeof(self) weakSelf = self;
    [_windowSizeAdjustmentJoiner setNeedsUpdateWithBlock:^{
        [weakSelf adjustWindowSizeIfNeededForTabsAwaitingAdjustment];
    }];
}

- (void)cancelWindowSizeAdjustmentForTab:(PTYTab *)tab {
    [_tabsAwaitingWindowSizeAdjustment removeObject:tab];
}

- (void)adjustWindowSizeIfNeededForTabsAwaitingAdjustment {
    NSArray<PTYTab *> *tabs = [_tabsAwaitingWindowSizeAdjustment.array copy];
    [_tabsAwaitingWindowSizeAdjustment removeAllObjects];
    if (detached_ || !gateway_) {
        DLog(@"Not adjusting window sizes for batched layout changes: detached");
        return;
    }
    // A tab may have closed, or its window may have gone, since its layout changed.
    NSArray<PTYTab *> *liveTabs = [tabs filteredArrayUsingBlock:^BOOL(PTYTab *tab) {
        return [self window:tab.tmuxWindow] == tab;
    }];
    DLog(@"Adjust window sizes for %@ of %@ batched tabs", @(liveTabs.count), @(tabs.count));
    if (liveTabs.count == 0) {
        return;
    }
    [self adjustWindowSizeIfNeededForTabs:liveTabs];
}

- (void)sessionChangedTo:(NSString *)newSessionName sessionId:(int)sessionid {
    self.sessionGuid = nil;
    self.sessionName = newSessionName;
    sessionId_ = sessionid;
    _killedWindow = NO;
    _paneToActivateWhenCreated = -1;
    _tmuxCurrentWindowID = -1;
    // The old session's saved tab state must not be written into the new session's options.
    _perTabSettings = nil;
    _perTabSettingsLoaded = NO;
    _tabGroups = nil;
    _tabGroupParents = nil;
    _tabGroupsLoaded = NO;
    _closedWindowIDs = nil;
    _detaching = YES;
    [self closeAllPanes];
    _detaching = NO;
    [self openWindowsInitial];
    [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerAttachedSessionDidChange
                                                        object:nil];
}

- (void)sessionsChanged {
    if (detached_) {
        // Shouldn't happen, but better safe than sorry.
        return;
    }
    // Wait a few seconds. We always get a sessions-changed notification when the last window in
    // a session closes. To avoid spamming the command line with list-sessions, we wait a bit to see
    // if there is an exit notification coming down the pipe.
    const CGFloat kListSessionsDelay = 1.5;
    [listSessionsTimer_ invalidate];
    listSessionsTimer_ = [NSTimer scheduledTimerWithTimeInterval:kListSessionsDelay
                                                          target:self
                                                        selector:@selector(listSessions)
                                                        userInfo:nil
                                                         repeats:NO];
}

- (void)session:(int)sessionId renamedTo:(NSString *)newName {
    if (sessionId == sessionId_) {
        self.sessionName = newName;
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerSessionWasRenamed
                                                        object:@[ @(sessionId), newName ?: @"", self ]];
}

- (void)windowWasRenamedWithId:(int)wid to:(NSString *)newName {
    [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerWindowWasRenamed
                                                        object:@[ @(wid), newName ?: @"", self ]];
}

- (void)windowsChanged
{
    [[NSNotificationCenter defaultCenter]  postNotificationName:kTmuxControllerWindowsChangeNotification
                                                         object:self];
}

- (NSArray *)listWindowFields {
    NSArray<NSString *> *basic = @[@"session_name", @"window_id",
                                   @"window_name", @"window_width", @"window_height",
                                   @"window_layout", @"window_flags", @"window_active"];
    if (![self versionAtLeastDecimalNumberWithString:@"2.2"]) {
        return basic;
    }
    NSArray<NSString *> *result = [basic arrayByAddingObject:@"window_visible_layout"];
    // The pane-border-status option exists since tmux 2.3, but #{pane-border-status}
    // only expands to the keyword (top/bottom/off) from 2.4, when formats gained
    // option-name lookup. Gate on 2.4 so we never send a token older tmux ignores.
    // See issue 12925.
    if ([self versionAtLeastDecimalNumberWithString:@"2.4"]) {
        result = [result arrayByAddingObject:@"pane_border_status"];
    }
    if ([self versionAtLeastDecimalNumberWithString:@"3.2"]) {
        result = [result arrayByAddingObject:@"iterm2_wg_parked"];
    }
    return result;
}

// Records whether a list-windows record is a window holding a parked workgroup peer.
- (BOOL)recordParkedWindowFromDoc:(TSVDocument *)doc
                           record:(NSArray *)record
                         windowId:(int)wid {
    if (![iTermTmuxWorkgroupAttacher isParkedWindowTag:[doc valueInRecord:record forField:@"iterm2_wg_parked"]]) {
        return NO;
    }
    DLog(@"Window %d holds a parked workgroup peer", wid);
    [_parkedWindows addObject:@(wid)];
    [self openBuriedSessionsForParkedWindow:wid layout:[doc valueInRecord:record forField:@"window_layout"]];
    return YES;
}

- (BOOL)isParkedWindow:(int)windowId {
    return [_parkedWindows containsObject:@(windowId)];
}

// Records the pane-border-status option for a window from a list-windows record,
// if the field is present (tmux >= 2.3). See issue 12925.
- (void)cachePaneBorderStatusFromDoc:(TSVDocument *)doc
                              record:(NSArray *)record
                            windowId:(int)wid {
    NSString *value = [doc valueInRecord:record forField:@"pane_border_status"];
    if (!value) {
        return;
    }
    [self setPaneBorderStatus:iTermTmuxPaneBorderStatusFromString(value) forWindow:wid];
}

- (NSSet<NSObject<NSCopying> *> *)savedAffinitiesForWindow:(NSString *)value {
    return [affinities_ valuesEqualTo:value];
}

// Whether to give each window its own size before setting the client size on attach, so that
// attaching doesn't shrink and then regrow it (see -openWindowsOfSize:growingSplitWindowsToClientSize:
// and issue 13300). Needs refresh-client -C @window:size (3.4).
- (BOOL)canPinWindowSizes {
    return _variableWindowSize && [self refreshClientSupportsWindowArgument];
}

// Sends the client size deferred by -openWindowsOfSize:, after giving every listed window (hidden
// ones too) a size of its own for this client, so the client size only sizes windows made later.
// tmux recalculates window sizes after each refresh-client. Once this client has sized any window,
// the windows it has not sized yet take its client size, which until now is tmux's default. So the
// client size is first set to the largest pinned size, which never shrinks a window below its
// own size and so never clamps a floating pane (a smaller window grows briefly until it is
// pinned, before its panes are loaded), then each window is pinned. A window is pinned at the
// larger of its own size and the client size in each dimension: shrinking it would clamp its floats, but a window
// smaller than the profile (such as the 80x24 one tmux -CC new makes) grows to the profile's size,
// as it did when the client size was sent before listing. Windows iTerm2 does not open (hidden
// ones, for example) stay pinned, so they keep their size instead of following this client's.
// Windows with split panes don't grow when the client size comes from the window that will hold
// them as tabs. That size is measured from the window's frame, and a tab with split panes needs a
// larger frame than a single pane of the same size, so growing to it would widen the window on
// every attach.
// Returns YES if any window grows, in which case the listing is stale.
- (BOOL)pinWindowSizesThenSetDeferredClientSizeForInitialListing:(TSVDocument *)doc {
    if (!_deferredInitialClientSize) {
        return NO;
    }
    const NSSize clientSize = _deferredInitialClientSize.sizeValue;
    _deferredInitialClientSize = nil;
    NSMutableArray<iTermTuple<NSString *, NSValue *> *> *windowSizes = [NSMutableArray array];
    NSSize largest = NSZeroSize;
    BOOL anyWindowGrows = NO;
    for (NSArray *record in doc.records) {
        const int wid = [self windowIdFromString:[doc valueInRecord:record forField:@"window_id"]];
        const NSSize size = NSMakeSize([[doc valueInRecord:record forField:@"window_width"] intValue],
                                       [[doc valueInRecord:record forField:@"window_height"] intValue]);
        if (wid < 0 || size.width < 1 || size.height < 1) {
            continue;
        }
        NSString *const layout = [doc valueInRecord:record forField:@"window_layout"];
        // Floating panes don't change the frame a tab needs, so only tiled panes count.
        NSDictionary *const parseTree = [[TmuxLayoutParser sharedInstance] parsedLayoutFromString:layout];
        const NSInteger tiledPanes = ((NSInteger)[[TmuxLayoutParser sharedInstance] windowPanesInParseTree:parseTree].count -
                                      (NSInteger)[(NSArray *)parseTree[kLayoutDictFloatingPanesKey] count]);
        const BOOL hasSplits = tiledPanes > 1;
        const BOOL grow = _deferredInitialClientSizeGrowsSplitWindows || !hasSplits;
        const NSSize pinnedSize = grow ? NSMakeSize(MAX(size.width, clientSize.width),
                                                    MAX(size.height, clientSize.height)) : size;
        if (!NSEqualSizes(pinnedSize, size)) {
            anyWindowGrows = YES;
        }
        largest.width = MAX(largest.width, pinnedSize.width);
        largest.height = MAX(largest.height, pinnedSize.height);
        [windowSizes addObject:[iTermTuple tupleWithObject:[NSString stringWithInt:wid]
                                                 andObject:[NSValue valueWithSize:pinnedSize]]];
    }
    DLog(@"Pin window sizes %@ then set client size to %@", windowSizes, NSStringFromSize(clientSize));
    NSMutableArray<NSDictionary *> *commands = [NSMutableArray array];
    NSDictionary *(^setClientSize)(NSSize) = ^NSDictionary *(NSSize size) {
        return [self->gateway_ dictionaryForCommand:[NSString stringWithFormat:@"refresh-client -C %d,%d",
                                                     (int)size.width, (int)size.height]
                                     responseTarget:nil
                                   responseSelector:nil
                                     responseObject:nil
                                              flags:kTmuxGatewayCommandShouldTolerateErrors];
    };
    if (windowSizes.count > 0) {
        [commands addObject:setClientSize(largest)];
        [commands addObjectsFromArray:[self commandListToSetWindowSizes:windowSizes]];
    }
    [commands addObject:setClientSize(clientSize)];
    [gateway_ sendCommandList:commands];
    return anyWindowGrows;
}

// Windows that closed while this iTerm2 was not attached left entries behind. The next save
// writes the pruned sets.
- (void)forgetSavedTabStateOfWindowsNotInInitialListing:(TSVDocument *)doc {
    NSMutableSet<NSNumber *> *windowIDs = [NSMutableSet set];
    for (NSArray *record in doc.records) {
        [windowIDs addObject:@([self windowIdFromString:[doc valueInRecord:record forField:@"window_id"]])];
    }
    NSMutableDictionary<NSString *, NSString *> *perTabSettings = [NSMutableDictionary dictionary];
    [_perTabSettings enumerateKeysAndObjectsUsingBlock:^(NSString *windowID, NSString *setting, BOOL *stop) {
        if ([windowIDs containsObject:@(windowID.intValue)]) {
            perTabSettings[windowID] = setting;
        } else {
            DLog(@"Forget per-tab setting of window %@, which no longer exists", windowID);
        }
    }];
    _perTabSettings = [perTabSettings copy];
    NSMutableDictionary<NSNumber *, iTermTmuxTabGroupMembership *> *tabGroups = [NSMutableDictionary dictionary];
    [_tabGroups enumerateKeysAndObjectsUsingBlock:^(NSNumber *windowID, iTermTmuxTabGroupMembership *membership, BOOL *stop) {
        if ([windowIDs containsObject:windowID]) {
            tabGroups[windowID] = membership;
        } else {
            DLog(@"Forget tab group of window %@, which no longer exists", windowID);
        }
    }];
    _tabGroups = [tabGroups copy];
}

- (void)initialListWindowsResponse:(NSString *)response {
    RLog(@"initialListWindowsResponse called");
    TSVDocument *doc = [response tsvDocumentWithFields:[self listWindowFields] workAroundTabBug:_shouldWorkAroundTabBug];
    if (!doc) {
        RLog(@"Failed to parse %@", RLogRedact(response, [NSString stringWithFormat:@"[%@ characters]", @(response.length)]));
        [gateway_ abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxController.BadInitialListWindowsResponse", nil, [NSBundle mainBundle], @"Bad response for initial list windows request: %@", @"Error shown when tmux returns an unparseable response to the initial list-windows request; %@ is the raw response"), response]];
        return;
    }
    if ([self pinWindowSizesThenSetDeferredClientSizeForInitialListing:doc]) {
        // Notifications are off until the initial windows open, so the %layout-change for a window
        // that grew is not seen. List again to open windows at their new sizes. The client size is
        // no longer deferred, so the second listing is used as-is.
        DLog(@"A window grew to the client size. List windows again.");
        [self sendInitialListWindowsCommand];
        return;
    }
    [self forgetSavedTabStateOfWindowsNotInInitialListing:doc];
    NSMutableArray<NSArray *> *windowsToOpen = [NSMutableArray array];
    BOOL haveHidden = NO;
    NSNumber *newWindowAffinity = nil;
    const iTermOpenTmuxWindowsMode openWindowsMode = [iTermPreferences intForKey:kPreferenceKeyOpenTmuxWindowsIn];
    const BOOL newWindowsInTabs = openWindowsMode == kOpenTmuxWindowsAsNativeTabsInNewWindow;
    DLog(@"Iterating records...");
    for (NSArray *record in doc.records) {
        DLog(@"Consider record %@", record);
        const int wid = [self windowIdFromString:[doc valueInRecord:record forField:@"window_id"]];
        [self didLearnLayout:[doc valueInRecord:record forField:@"window_layout"] forWindow:wid];
        [self updateTmuxCurrentWindowFromDoc:doc record:record windowId:wid];
        if ([self recordParkedWindowFromDoc:doc record:record windowId:wid]) {
            DLog(@"Don't open window %d because it holds a parked workgroup peer.", wid);
            continue;
        }
        if (hiddenWindows_ && [hiddenWindows_ containsObject:[NSNumber numberWithInt:wid]]) {
            DLog(@"Don't open window %d because it was saved hidden.", wid);
            haveHidden = YES;
            // Let the user know something is up.
            continue;
        }
        DLog(@"Will open %d as it was not saved hidden", wid);
        NSNumber *n = [NSNumber numberWithInt:wid];
        if (![affinities_ valuesEqualTo:[n stringValue]] && newWindowsInTabs) {
            // Create an equivalence class of all unrecognied windows to each other.
            if (!newWindowAffinity) {
                DLog(@"Create new affinity class for %@", n);
                newWindowAffinity = n;
            } else {
                DLog(@"Add window id %@ to existing affinity class %@", n, [newWindowAffinity stringValue]);
                [affinities_ setValue:[n stringValue]
                         equalToValue:[newWindowAffinity stringValue]];
            }
        }
        [windowsToOpen addObject:record];
    }
    BOOL tooMany = NO;
    if (windowsToOpen.count > [iTermPreferences intForKey:kPreferenceKeyTmuxDashboardLimit]) {
        DLog(@"There are too many windows to open so just show the dashboard");
        tooMany = YES;
        // Save that these windows are hidden so the UI will be consistent next time you attach.
        NSArray<NSNumber *> *wids = [windowsToOpen mapWithBlock:^NSNumber *(NSArray *record) {
            const int wid = [self windowIdFromString:[doc valueInRecord:record forField:@"window_id"]];
            return @(wid);
        }];
        [self hideWindows:wids andCloseTabs:NO];
        [windowsToOpen removeAllObjects];
    }
    [[TmuxDashboardController sharedInstance] didAttachWithHiddenWindows:haveHidden tooManyWindows:tooMany];
    if (tooMany) {
        [[iTermNotificationController sharedInstance] notify:NSLocalizedStringWithDefaultValue(@"TmuxController.TooManyWindowsTitle", nil, [NSBundle mainBundle], @"Too many tmux windows!", @"Notification title shown when there are too many tmux windows to open automatically") withDescription:NSLocalizedStringWithDefaultValue(@"TmuxController.UseDashboardDescription", nil, [NSBundle mainBundle], @"Use the tmux dashboard to select which to open.", @"Notification body directing the user to the tmux dashboard to choose which windows to open")];
    } else if (haveHidden) {
        [[iTermNotificationController sharedInstance] notify:NSLocalizedStringWithDefaultValue(@"TmuxController.SomeWindowsHiddenTitle", nil, [NSBundle mainBundle], @"Some tmux windows were hidden.", @"Notification title shown when some tmux windows were hidden") withDescription:NSLocalizedStringWithDefaultValue(@"TmuxController.UseDashboardDescription", nil, [NSBundle mainBundle], @"Use the tmux dashboard to select which to open.", @"Notification body directing the user to the tmux dashboard to choose which windows to open")];
    }
    _openingInitialWindows = YES;
    for (NSArray *record in windowsToOpen) {
        DLog(@"Open window %@", record);
        int wid = [self windowIdFromString:[doc valueInRecord:record forField:@"window_id"]];
        [self cachePaneBorderStatusFromDoc:doc record:record windowId:wid];
        [self openWindowWithIndex:wid
                             name:[[doc valueInRecord:record forField:@"window_name"] it_unescapedTmuxWindowName]
                             size:NSMakeSize([[doc valueInRecord:record forField:@"window_width"] intValue],
                                             [[doc valueInRecord:record forField:@"window_height"] intValue])
                           layout:[doc valueInRecord:record forField:@"window_layout"]
                    visibleLayout:[doc valueInRecord:record forField:@"window_visible_layout"]
                       affinities:[self savedAffinitiesForWindow:[NSString stringWithInt:wid]]
                      windowFlags:[doc valueInRecord:record forField:@"window_flags"]
                          profile:[self sharedProfile]
                          initial:YES
                         tabIndex:nil];
    }
    // A window can be skipped instead of opened (for example, one with only floating panes). If
    // every window was skipped, no initial command list ever completes to turn notifications on.
    if (windowsToOpen.count == 0 || pendingWindowOpens_.count == 0) {
        DLog(@"Did not open any windows so turn on accept notifications in tmux gateway");
        gateway_.acceptNotifications = YES;
        [self sendInitialWindowsOpenedNotificationIfNeeded];
    }
    _allInitialWindowsAdded = YES;
}

- (void)openWindowsInitial {
    _allInitialWindowsAdded = NO;
    DLog(@"openWindowsInitial\n%@", [NSThread callStackSymbols]);
    if (!_versionKnown) {
        DLog(@"Don't know version yet");
        _wantsOpenWindowsInitial = YES;
        return;
    }
    // Initialize client tracker for OSC query support (tmux 3.6+)
    [self initializeClientTracker];
    [self initializeGetClipboardMonitor];
    [self initializeSetClipboardMonitor];

    NSString *command = [NSString stringWithFormat:@"show -v -q -t $%d @iterm2_size", sessionId_];
    [gateway_ sendCommand:command
           responseTarget:self
         responseSelector:@selector(handleShowSize:)];
}

- (void)handleShowSize:(NSString *)response {
    DLog(@"handleShowSize: %@", response);
    NSScanner *scanner = [NSScanner scannerWithString:response ?: @""];
    int width = 0;
    int height = 0;
    BOOL ok = ([scanner scanInt:&width] &&
               [scanner scanString:@"," intoString:nil] &&
               [scanner scanInt:&height]);
    if (ok) {
        [self openWindowsOfSize:VT100GridSizeMake(width, height)];
    } else {
        [self openWindowsOfSize:[[gateway_ delegate] tmuxClientSize]];
    }
}

- (void)openWindowsOfSize:(VT100GridSize)size {
    const iTermOpenTmuxWindowsMode openWindowsMode = [iTermPreferences intForKey:kPreferenceKeyOpenTmuxWindowsIn];
    [self openWindowsOfSize:size
growingSplitWindowsToClientSize:openWindowsMode != kOpenTmuxWindowsAsNativeTabsInExistingWindow];
}

- (void)openWindowsOfSize:(VT100GridSize)size growingSplitWindowsToClientSize:(BOOL)growSplitWindows {
    DLog(@"openWindowsOfSize: %@ growSplitWindows=%@", VT100GridSizeDescription(size), @(growSplitWindows));

    // There's a (hopefully) minor race condition here. When we initially connect to
    // a session we get its @iterm2_id. If one doesn't exist, it is assigned. This
    // lets us know if a single instance of iTerm2 is trying to attach to the same
    // session twice. A really evil user could attach twice to the same session
    // simultaneously, and we'd get the value twice, see it's empty twice, and set
    // it twice, causing chaos. Or two separate instances of iTerm2 attaching
    // simultaneously could also hit this race. The consequence of this race
    // condition is easily recovered from by reattaching.
    [_windowSizes removeAllObjects];
    NSString *getSessionGuidCommand = [NSString stringWithFormat:@"show -v -q -t $%d @iterm2_id",
                                       sessionId_];
    size.height = [self adjustHeightForStatusBar:size.height];
    if (size.width < 2) {
        size.width = 2;
    }
    if (size.height < 2) {
        size.height = 2;
    }
    // Set the size so that newly created windows will take the size of the profile.
    NSString *setSizeCommand = [NSString stringWithFormat:@"refresh-client -C %d,%d",
                                size.width, size.height];
    // With per-window sizes, the client size also sizes every existing window this client has not
    // given a size of its own. Setting it now would shrink the windows being attached to before
    // their panes are loaded, and growing them back changes them: tmux clamps floating panes into
    // the shrunken window, where they stay, and pulls back only lines that scrolled into history
    // since the last clear, which iTerm2 can't know. Instead, wait for the initial list-windows
    // and pin each window at its current size first.
    const BOOL deferSetSize = [self canPinWindowSizes];
    _deferredInitialClientSize = deferSetSize ? [NSValue valueWithSize:NSMakeSize(size.width, size.height)] : nil;
    _deferredInitialClientSizeGrowsSplitWindows = growSplitWindows;
    NSString *listSessionsCommand = @"list-sessions -F \"#{session_id} #{session_name}\"";
    NSString *getAffinitiesCommand = [NSString stringWithFormat:@"show -v -q -t $%d @affinities", sessionId_];
    NSString *getPerWindowSettingsCommand = [NSString stringWithFormat:@"show -v -q -t $%d @per_window_settings", sessionId_];
    NSString *getPerTabSettingsCommand = [NSString stringWithFormat:@"show -v -q -t $%d @per_tab_settings", sessionId_];
    NSString *getTabGroupsCommand = [NSString stringWithFormat:@"show -v -q -t $%d @tab_groups", sessionId_];
    NSString *getTabGroupParentsCommand = [NSString stringWithFormat:@"show -v -q -t $%d @tab_group_parents", sessionId_];
    NSString *getBuriedIndexesCommand = [NSString stringWithFormat:@"show -v -q -t $%d @buried_indexes", sessionId_];
    NSString *getOriginsCommand = [NSString stringWithFormat:@"show -v -q -t $%d @origins", sessionId_];
    NSString *getHotkeysCommand = [NSString stringWithFormat:@"show -v -q -t $%d @hotkeys", sessionId_];
    NSString *getTabColorsCommand = [NSString stringWithFormat:@"show -v -q -t $%d @tab_colors", sessionId_];
    NSString *getHiddenWindowsCommand = [NSString stringWithFormat:@"show -v -q -t $%d @hidden", sessionId_];

    NSArray *commands = @[ [gateway_ dictionaryForCommand:getSessionGuidCommand
                                           responseTarget:self
                                         responseSelector:@selector(getSessionGuidResponse:)
                                           responseObject:nil
                                                    flags:0],
                           deferSetSize ? [NSNull null] : [gateway_ dictionaryForCommand:setSizeCommand
                                                                          responseTarget:nil
                                                                        responseSelector:nil
                                                                          responseObject:nil
                                                                                   flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:getHiddenWindowsCommand
                                           responseTarget:self
                                         responseSelector:@selector(getHiddenWindowsResponse:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:getBuriedIndexesCommand
                                           responseTarget:self
                                         responseSelector:@selector(getBuriedIndexesResponse:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:getAffinitiesCommand
                                           responseTarget:self
                                         responseSelector:@selector(getAffinitiesResponse:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:getPerWindowSettingsCommand
                                           responseTarget:self
                                         responseSelector:@selector(getPerWindowSettingsResponse:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:getPerTabSettingsCommand
                                           responseTarget:self
                                         responseSelector:@selector(getPerTabSettingsResponse:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:getTabGroupsCommand
                                           responseTarget:self
                                         responseSelector:@selector(getTabGroupsResponse:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:getTabGroupParentsCommand
                                           responseTarget:self
                                         responseSelector:@selector(getTabGroupParentsResponse:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:getOriginsCommand
                                           responseTarget:self
                                         responseSelector:@selector(getOriginsResponse:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:getHotkeysCommand
                                           responseTarget:self
                                         responseSelector:@selector(getHotkeysResponse:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:getTabColorsCommand
                                           responseTarget:self
                                         responseSelector:@selector(getTabColorsResponse:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:listSessionsCommand
                                           responseTarget:self
                                         responseSelector:@selector(listSessionsResponse:)
                                           responseObject:nil
                                                    flags:0],
                           [self initialListWindowsCommand] ];
    [gateway_ sendCommandList:[commands filteredArrayUsingBlock:^BOOL(id anObject) {
        return ![anObject isKindOfClass:[NSNull class]];
    }]];
}

- (NSDictionary *)initialListWindowsCommand {
    NSString *command = [NSString stringWithFormat:@"list-windows -F %@", [self listWindowsDetailedFormat]];
    return [gateway_ dictionaryForCommand:command
                           responseTarget:self
                         responseSelector:@selector(initialListWindowsResponse:)
                           responseObject:nil
                                    flags:0];
}

- (void)sendInitialListWindowsCommand {
    [gateway_ sendCommandList:@[ [self initialListWindowsCommand] ]];
}

// Returns the mutable set of session GUIDs we're attached to.
- (NSMutableSet *)attachedSessionGuids {
    static NSMutableSet *gAttachedSessionGuids;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gAttachedSessionGuids = [[NSMutableSet alloc] init];
    });
    return gAttachedSessionGuids;
}

// Sets the current controller's session guid and updates the global set of attached session GUIDs.
// If guid is nil then it is removed from the global set.
- (void)setSessionGuid:(NSString *)guid {
    if (guid) {
        [self.attachedSessionGuids addObject:guid];
    } else if (_sessionGuid) {
        [self.attachedSessionGuids removeObject:_sessionGuid];
    }
    _sessionGuid = [guid copy];
}

// This is where the race condition described in openWindowsInitial occurs.
- (void)getSessionGuidResponse:(NSString *)sessionGuid {
    if (!sessionGuid.length) {
        NSString *guid = [NSString uuid];
        NSString *command = [NSString stringWithFormat:@"set -t $%d @iterm2_id \"%@\"",
                             sessionId_, guid];
        [gateway_ sendCommand:command responseTarget:nil responseSelector:nil];
        self.sessionGuid = guid;
        return;
    }
    if ([self.attachedSessionGuids containsObject:sessionGuid]) {
        [self.gateway doubleAttachDetectedForSessionGUID:sessionGuid];
        if ([self.attachedSessionGuids containsObject:sessionGuid]) {
            // Delegate did not choose to force disconnect other, so we say goodbye.
            TmuxGateway *gateway = gateway_;
            [self detach];
            [gateway forceDetach];
            return;
        }
    }
    // This is the only one.
    self.sessionGuid = sessionGuid;
}

- (NSNumber *)_keyForWindowPane:(int)windowPane
{
    return [NSNumber numberWithInt:windowPane];
}

- (PTYSession<iTermTmuxControllerSession> *)sessionForWindowPane:(int)windowPane
{
    return [windowPanes_ objectForKey:[self _keyForWindowPane:windowPane]] ?: _buriedSessions[@(windowPane)];
}

- (void)registerSession:(PTYSession<iTermTmuxControllerSession> *)aSession
               withPane:(int)windowPane
               inWindow:(int)window {
    PTYTab *tab = [aSession.delegate.realParentWindow tabForSession:aSession];
    ITCriticalError(tab != nil, @"nil tab for session %@ with delegate %@ with realparentwindow %@",
                    aSession, aSession.delegate, aSession.delegate.realParentWindow);
    if (tab) {
        [self retainWindow:window withTab:tab];
        PTYSession<iTermTmuxControllerSession> *buried = _buriedSessions[@(windowPane)];
        if (buried && buried != aSession) {
            // The pane got a session in a tab some other way than adopting its buried one.
            RLog(@"Pane %d has a new session in a tab; terminating its buried session %@", windowPane, buried);
            [_buriedSessions removeObjectForKey:@(windowPane)];
            [buried terminate];
        }
        [windowPanes_ setObject:aSession forKey:[self _keyForWindowPane:windowPane]];
        [_droppedOutputTracker forgetPane:windowPane];
        [aSession updateInferredTmuxHost];
        NSArray<void (^)(PTYSession<iTermTmuxControllerSession> *)> *calls =
            [_when[@(windowPane)] arrayByAddingObjectsFromArray:_whenAny] ?: [_whenAny copy];
        [_when removeObjectForKey:@(windowPane)];
        [_whenAny removeAllObjects];
        for (void (^call)(PTYSession<iTermTmuxControllerSession> *) in calls) {
            dispatch_async(dispatch_get_main_queue(), ^{
                call(aSession);
            });
        }
        if (_paneToActivateWhenCreated == windowPane) {
            [aSession revealIfTabSelected];
            _paneToActivateWhenCreated = -1;
        }
    }
}

- (void)deregisterWindow:(int)window windowPane:(int)windowPane session:(id)session
{
    id key = [self _keyForWindowPane:windowPane];
    if (windowPanes_[key] == session) {
        [self releaseWindow:window];
        [windowPanes_ removeObjectForKey:key];
        [_when removeObjectForKey:@(windowPane)];
    }
}

- (void)didDropOutput:(NSData *)data forPane:(int)wp {
    [_droppedOutputTracker didDropOutput:data pane:wp];
}

- (NSArray<VT100Token *> *)takeDeferredTokensForPane:(int)wp {
    NSArray<VT100Token *> *tokens = [_droppedOutputTracker takeTokensForPane:wp];
    // The session these are for doesn't have a tmux controller when it executes them, and it
    // copies its user variables from here once it gets one. Apply them now so they win over the
    // @uservars fetched while opening, and so they're saved in tmux.
    [self applyUserVariablesInDeferredTokens:tokens pane:wp];
    return tokens;
}

+ (iTermUserVariableAssignment *)userVariableAssignmentInToken:(VT100Token *)token {
    if (token.type != XTERMCC_SET_KVP || ![token.kvpKey isEqualToString:@"SetUserVar"]) {
        return nil;
    }
    return [[iTermUserVariableAssignment alloc] initWithPayload:token.kvpValue ?: @""];
}

+ (NSString *)userVariableNameSetByToken:(VT100Token *)token {
    return [self userVariableAssignmentInToken:token].name;
}

- (void)applyUserVariablesInDeferredTokens:(NSArray<VT100Token *> *)tokens pane:(int)wp {
    for (VT100Token *token in tokens) {
        iTermUserVariableAssignment *assignment = [TmuxController userVariableAssignmentInToken:token];
        if (assignment) {
            [self setUserVariableWithKey:assignment.name value:assignment.value pane:wp];
        }
    }
}

- (void)willOpenPane:(int)wp {
    [_droppedOutputTracker willOpenPane:wp];
}

- (void)didFinishOpeningPanes:(NSArray<NSNumber *> *)panes {
    [_droppedOutputTracker didFinishOpeningPanes:panes];
}

- (void)didLearnLayout:(NSString *)layout forWindow:(int)windowId {
    if (!_supportsFloatingPanes && [iTermTmuxJSONLayoutParser isJSONLayout:layout]) {
        // Only a server that took the new-layouts flag sends JSON, and it has floating panes.
        RLog(@"tmux sends JSON layouts, so it supports floating panes");
        _supportsFloatingPanes = YES;
        // These follow every window or every pane, which only a server with floating panes needs.
        // They must never be made on an older server: before 3.7, tmux checks an every-window or
        // every-pane subscription with no session when a detaching client is between leaving its
        // session and closing its connection, and the server crashes. Any server that sends JSON
        // layouts checks for that.
        [gateway_ subscribeToWindowLayouts];
        [self subscribeToPaneBorderLines];
    }
    NSMutableDictionary *parseTree = [[TmuxLayoutParser sharedInstance] parsedLayoutFromString:layout];
    if (!parseTree) {
        return;
    }
    NSArray<NSNumber *> *panes = [[TmuxLayoutParser sharedInstance] windowPanesInParseTree:parseTree];
    [_panesInLayouts addObjectsFromArray:panes];
    [_droppedOutputTracker didLearnPanes:panes window:windowId];
}

- (BOOL)paneIsInKnownLayout:(int)wp {
    return [_panesInLayouts containsObject:@(wp)];
}

- (BOOL)paneIsBorderless:(int)wp {
    return [_borderlessPanes containsObject:@(wp)];
}

// A float with no border has no room for a title bar, so iTerm2 needs to know which panes have
// none. The layout doesn't say.
- (void)subscribeToPaneBorderLines {
    if (_paneBorderLinesSubscription || ![gateway_ supportsSubscriptions]) {
        return;
    }
    __weak __typeof(self) weakSelf = self;
    _paneBorderLinesSubscription = [gateway_ subscribeToFormat:@"#{pane-border-lines}"
                                                        target:@"%*"
                                                         block:^(NSString *value, NSArray<NSString *> *args) {
        [weakSelf paneBorderLinesDidChange:value arguments:args];
    }];
}

// args are: name $session @window index %pane
- (void)paneBorderLinesDidChange:(NSString *)value arguments:(NSArray<NSString *> *)args {
    if (args.count < 5 || ![args[2] hasPrefix:@"@"] || ![args[4] hasPrefix:@"%"]) {
        return;
    }
    const int window = [[args[2] substringFromIndex:1] intValue];
    NSNumber *wp = @([[args[4] substringFromIndex:1] intValue]);
    const BOOL borderless = [value isEqualToString:@"none"];
    if (borderless == [_borderlessPanes containsObject:wp]) {
        return;
    }
    DLog(@"Pane %%%@ in @%d borderless=%@", wp, window, @(borderless));
    if (borderless) {
        [_borderlessPanes addObject:wp];
    } else {
        [_borderlessPanes removeObject:wp];
    }
    [[self window:window] tmuxPaneBordersDidChange];
}

- (void)registerBuriedSession:(PTYSession<iTermTmuxControllerSession> *)session withPane:(int)windowPane {
    RLog(@"Register buried session %@ for pane %d", session, windowPane);
    _buriedSessions[@(windowPane)] = session;
    NSArray<void (^)(PTYSession<iTermTmuxControllerSession> *)> *calls = [_when[@(windowPane)] copy];
    [_when removeObjectForKey:@(windowPane)];
    for (void (^call)(PTYSession<iTermTmuxControllerSession> *) in calls) {
        dispatch_async(dispatch_get_main_queue(), ^{
            call(session);
        });
    }
}

- (void)deregisterBuriedSession:(PTYSession<iTermTmuxControllerSession> *)session withPane:(int)windowPane {
    if (_buriedSessions[@(windowPane)] == session) {
        RLog(@"Deregister buried session %@ for pane %d", session, windowPane);
        [_buriedSessions removeObjectForKey:@(windowPane)];
    }
}

- (PTYSession<iTermTmuxControllerSession> *)takeBuriedSessionForPane:(int)windowPane {
    PTYSession<iTermTmuxControllerSession> *session = _buriedSessions[@(windowPane)];
    [_buriedSessions removeObjectForKey:@(windowPane)];
    return session;
}

- (NSArray<PTYSession<iTermTmuxControllerSession> *> *)buriedSessions {
    return _buriedSessions.allValues;
}

// Gives each pane of a parked window that has no session a buried one: created from the window's
// layout with the window's profile, then filled with the pane's history and state as an unpaused
// pane is.
- (void)openBuriedSessionsForParkedWindow:(int)windowId layout:(NSString *)layout {
    if (detached_ || _detaching || !gateway_) {
        // A layout change can arrive while detaching, when there is no gateway to fetch history with.
        DLog(@"Not opening buried sessions for parked window %d: detached=%@ detaching=%@ gateway=%@",
             windowId, @(detached_), @(_detaching), gateway_);
        return;
    }
    NSMutableDictionary *parseTree = [[TmuxLayoutParser sharedInstance] parsedLayoutFromString:layout];
    if (!parseTree) {
        RLog(@"Could not parse the layout of parked window %d: %@", windowId, layout);
        return;
    }
    Profile *profile = [self profileForWindow:windowId];
    const NSSize cellSize = [PTYTab cellSizeForBookmark:profile];
    NSMutableArray<NSNumber *> *created = [NSMutableArray array];
    [self enumerateLeavesOfParseTree:parseTree block:^(NSDictionary *leaf) {
        const int pane = [leaf[kLayoutDictWindowPaneKey] intValue];
        if ([self sessionForWindowPane:pane]) {
            return;
        }
        const int width = [leaf[kLayoutDictWidthKey] intValue];
        const int height = [leaf[kLayoutDictHeightKey] intValue];
        NSDictionary *arrangement = [PTYSession arrangementFromTmuxParsedLayout:leaf
                                                                       bookmark:profile
                                                                 tmuxController:self
                                                                         window:windowId];
        SessionView *view = [[SessionView alloc] initWithFrame:NSMakeRect(0, 0,
                                                                          width * cellSize.width,
                                                                          height * cellSize.height)];
        PTYSession *session = [PTYSession sessionFromArrangement:arrangement
                                                           named:nil
                                                          inView:view
                                                    withDelegate:nil
                                                   forObjectType:iTermPaneObject
                                              partialAttachments:nil
                                                         options:nil];
        if (!session) {
            RLog(@"Could not create a buried session for pane %d", pane);
            return;
        }
        [session setTmuxController:self];
        [session setSize:VT100GridSizeMake(width, height)];
        [session markTmuxBuried];
        [self registerBuriedSession:(PTYSession<iTermTmuxControllerSession> *)session withPane:pane];
        [created addObject:@(pane)];
    }];
    if (!created.count) {
        return;
    }
    // Output that arrived before the pane had this session, such as a new peer's first prompt,
    // was dropped. Keep what was captured from it until the pane's state is fetched (see
    // -buriedPanesDidOpen:).
    for (NSNumber *pane in created) {
        [self willOpenPane:pane.intValue];
        _userVarsSetInOpeningBuriedPanes[pane] = [NSMutableDictionary dictionary];
    }
    TmuxWindowOpener *windowOpener = [TmuxWindowOpener windowOpener];
    windowOpener.ambiguousIsDoubleWidth = ambiguousIsDoubleWidth_;
    windowOpener.unicodeVersion = self.unicodeVersion;
    windowOpener.maxHistory = MAX([[gateway_ delegate] tmuxClientSize].height,
                                  [[gateway_ delegate] tmuxNumberOfLinesOfScrollbackHistory]);
    windowOpener.controller = self;
    windowOpener.gateway = gateway_;
    windowOpener.target = self;
    windowOpener.selector = @selector(buriedPanesDidOpen:);
    windowOpener.shouldWorkAroundTabBug = _shouldWorkAroundTabBug;
    windowOpener.minimumServerVersion = self.gateway.minimumServerVersion;
    [windowOpener unpauseWindowPanes:created];
}

// Like -panesDidUnpause:, but the panes' sessions are new, so the control sequences captured from
// output dropped before they existed are executed too, as for a window being opened (see
// -[TmuxWindowOpener addDeferredTokensToStates]). Unlike there, the session got the pane's output
// while the state was fetched, so a user variable its shell set then is newer than what was
// captured before and than the @uservars the opener fetched. It is kept.
- (void)buriedPanesDidOpen:(TmuxWindowOpener *)opener {
    NSArray<NSNumber *> *panes = opener.unpausingWindowPanes;
    for (NSNumber *wp in panes) {
        PTYSession<iTermTmuxControllerSession> *session = [self sessionForWindowPane:wp.intValue];
        NSDictionary *state = [opener stateForWindowPane:wp.intValue];
        NSDictionary<NSString *, id> *liveUserVars = [_userVarsSetInOpeningBuriedPanes[wp] copy] ?: @{};
        [_userVarsSetInOpeningBuriedPanes removeObjectForKey:wp];
        NSArray<VT100Token *> *tokens = [[_droppedOutputTracker takeTokensForPane:wp.intValue] filteredArrayUsingBlock:^BOOL(VT100Token *token) {
            NSString *name = [TmuxController userVariableNameSetByToken:token];
            return !name || !liveUserVars[name];
        }];
        [self applyUserVariablesInDeferredTokens:tokens pane:wp.intValue];
        [liveUserVars enumerateKeysAndObjectsUsingBlock:^(NSString *name, id value, BOOL *stop) {
            [self setUserVariableWithKey:name value:[NSString castFrom:value] pane:wp.intValue];
        }];
        if (tokens.count) {
            DLog(@"Buried pane %@ has %@ deferred tokens", wp, @(tokens.count));
            NSMutableDictionary *amended = [state mutableCopy] ?: [NSMutableDictionary dictionary];
            amended[kTmuxWindowOpenerStateDeferredTokens] = tokens;
            state = amended;
        }
        [session setTmuxHistory:[opener historyLinesForWindowPane:wp.intValue alternateScreen:NO]
                     altHistory:[opener historyLinesForWindowPane:wp.intValue alternateScreen:YES]
                          state:state];
    }
    [self didFinishOpeningPanes:panes];
}

// A parked window's layout changed, e.g. it was pinned to a new slot size: keep its buried
// sessions the same size as their panes. A pane that arrived (a workgroup member replaced in place)
// gets a buried session of its own. Returns NO if the window is not parked.
- (BOOL)parkedWindow:(int)windowId layoutDidChange:(NSString *)layout {
    if (![self isParkedWindow:windowId]) {
        return NO;
    }
    NSMutableDictionary *parseTree = [[TmuxLayoutParser sharedInstance] parsedLayoutFromString:layout];
    [self enumerateLeavesOfParseTree:parseTree block:^(NSDictionary *leaf) {
        PTYSession *session = self->_buriedSessions[leaf[kLayoutDictWindowPaneKey]];
        if (session) {
            [session setSize:VT100GridSizeMake([leaf[kLayoutDictWidthKey] intValue],
                                               [leaf[kLayoutDictHeightKey] intValue])];
        }
    }];
    [self openBuriedSessionsForParkedWindow:windowId layout:layout];
    // A pane may have left it by ending.
    [self endBuriedSessionsWhosePanesAreGone];
    return YES;
}

- (void)parkedWindowDidClose:(int)windowId {
    DLog(@"Parked window %d closed", windowId);
    [self endBuriedSessionsWhosePanesAreGone];
}

// tmux says nothing about panes in parked windows, which have no tab, ending: those the user
// stopped, killed, or that exited. Ends the buried sessions of those that are gone from the server.
// A workgroup member's session ending ends its workgroup, as closing a member does locally; a
// member whose program merely exited keeps its pane (remain-on-exit) and is not gone.
- (void)endBuriedSessionsWhosePanesAreGone {
    if (detached_ || _detaching || !gateway_) {
        return;
    }
    NSArray<NSNumber *> *candidates = _buriedSessions.allKeys;
    if (!candidates.count) {
        return;
    }
    // A pane buried before this is sent existed then, so if tmux doesn't list it, it has ended.
    [gateway_ sendCommand:@"list-panes -a -F '#{pane_id}'"
           responseTarget:self
         responseSelector:@selector(didListPanes:forBuriedPanes:)
           responseObject:candidates
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)didListPanes:(NSString *)response forBuriedPanes:(NSArray<NSNumber *> *)candidates {
    if (!response) {
        return;
    }
    NSMutableSet<NSNumber *> *existing = [NSMutableSet set];
    for (NSString *line in [response componentsSeparatedByString:@"\n"]) {
        if ([line hasPrefix:@"%"]) {
            [existing addObject:@([[line substringFromIndex:1] intValue])];
        }
    }
    for (NSNumber *pane in candidates) {
        PTYSession<iTermTmuxControllerSession> *session = _buriedSessions[pane];
        if (!session || [existing containsObject:pane]) {
            continue;
        }
        RLog(@"Pane %@ of buried session %@ is gone; ending the session", pane, session);
        [_buriedSessions removeObjectForKey:pane];
        [session terminate];
    }
}

- (void)enumerateLeavesOfParseTree:(NSDictionary *)node block:(void (^)(NSDictionary *leaf))block {
    NSArray *children = node[kLayoutDictChildrenKey];
    if (!children) {
        if (node[kLayoutDictWindowPaneKey]) {
            block(node);
        }
        return;
    }
    for (NSDictionary *child in children) {
        [self enumerateLeavesOfParseTree:child block:block];
    }
}

- (void)whenPaneRegistered:(int)wp call:(void (^)(PTYSession<iTermTmuxControllerSession> *))block {
    PTYSession<iTermTmuxControllerSession> *already = [self sessionForWindowPane:wp];
    if (already) {
        dispatch_async(dispatch_get_main_queue(), ^{
            block(already);
        });
        return;
    }

    NSMutableArray *blocks = _when[@(wp)];
    if (!blocks) {
        blocks = [NSMutableArray array];
        _when[@(wp)] = blocks;
    }
    [blocks addObject:[block copy]];
}

- (void)whenAnyPaneRegisteredCall:(void (^)(PTYSession<iTermTmuxControllerSession> *))block {
    [_whenAny addObject:[block copy]];
}

- (PTYTab *)window:(int)window {
    return _windowStates[@(window)].tab;
}

- (NSArray<PTYSession<iTermTmuxControllerSession> *> *)sessionsInWindow:(int)window {
    return [[self window:window] sessions];
}

- (BOOL)isAttached
{
    return !detached_;
}

- (void)requestDetach {
    if (self.gateway.detachSent) {
        if ([self.gateway.delegate tmuxGatewayShouldForceDetach]) {
            [self.gateway forceDetach];
        }
    } else {
        // Before the detach goes out, as -[PTYSession tmuxDetach] does, so the record leaves with us.
        [self withdrawIT2ClientRecord];
        [self.gateway detach];
    }
}

- (BOOL)exitExpected {
    if (gateway_.detachSent) {
        return YES;
    }
    // Every window that isn't hidden or parked is in an iTerm2 window, so when the caller sees no
    // windows the kills took the rest and the session is going away with them.
    return _killedWindow && hiddenWindows_.count == 0 && _parkedWindows.count == 0;
}

- (void)detach {
    RLog(@"%@: detach", self);
    _phonyCommandOutstanding = NO;
    NSString *detachedSessionGuid = [_sessionGuid copy];
    self.sessionGuid = nil;
    [listSessionsTimer_ invalidate];
    listSessionsTimer_ = nil;
    [_getClipboardMonitor invalidate];
    _getClipboardMonitor = nil;
    [_setClipboardMonitor invalidate];
    _setClipboardMonitor = nil;
    detached_ = YES;
    [_windowOpensAwaitingVersion removeAllObjects];
    [self closeAllPanes];
    gateway_ = nil;
    [_when enumerateKeysAndObjectsUsingBlock:^(NSNumber * _Nonnull key,
                                               NSMutableArray<void (^)(PTYSession<iTermTmuxControllerSession> *)> * _Nonnull blocks,
                                               BOOL * _Nonnull stop) {
        for (void (^block)(PTYSession<iTermTmuxControllerSession> *) in blocks) {
            block(nil);
        }
    }];
    [_when removeAllObjects];
    [_droppedOutputTracker reset];
    [_userVarsSetInOpeningBuriedPanes removeAllObjects];
    for (void (^block)(PTYSession<iTermTmuxControllerSession> *) in _whenAny) {
        block(nil);
    }
    [_whenAny removeAllObjects];
    [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerDetachedNotification
                                                        object:self
                                                      userInfo:detachedSessionGuid ? @{ kTmuxControllerDetachedSessionGuidKey: detachedSessionGuid } : nil];
    [[TmuxControllerRegistry sharedInstance] setController:nil
                                                 forClient:self.clientName];
}

- (void)windowDidResize:(NSWindowController<iTermWindowController> *)term {
    if (term.closing) {
        return;
    }
    [_resizeOscillationGuard reset];
    if (_variableWindowSize) {
        [self variableSizeWindowDidResize:term];
        return;
    }
    NSSize size = [term tmuxCompatibleSize];
    DLog(@"The tmux-compatible size of the window is %@", NSStringFromSize(size));
    if (size.width <= 0 || size.height <= 0) {
        // After the last session closes a size of 0 is reported.
        return;
    }
    DLog(@"The last known size of tmux windows is %@", NSStringFromSize(lastSize_));
    if (NSEqualSizes(size, lastSize_)) {
        return;
    }

    DLog(@"Looks like the window resize is legit. Change client size to %@", NSStringFromSize(size));
    [self setClientSize:size];
}

// Dragging a window's edge resizes it many times. Telling tmux each new size for every tmux window
// in it makes tmux resize all of them and send a layout for each, which iTerm2 then applies, so
// with many tabs a drag froze the app (issue 13321). Only the selected tab is on screen during the
// drag, so the others keep their size in tmux until it ends. That keeps their contents consistent
// with their size for anything that reads them in the meantime. PseudoTerminal tells tmux the
// window's size again when the drag ends and when the selection changes during it.
- (BOOL)sizeOfTabWaitsForLiveResize:(PTYTab *)tab {
    NSWindowController<iTermWindowController> *term = tab.realParentWindow;
    return term.liveResizing && term.currentTab != tab;
}

- (void)variableSizeWindowDidResize:(NSWindowController<iTermWindowController> *)term {
    DLog(@"Window %@ did resize. Updating tmux tabs", term);
    [self setWindowSizes:[term.tabs mapWithBlock:^iTermTuple<NSString *, NSValue *> *(PTYTab *tab) {
        if (!tab.tmuxTab || tab.tmuxController != self) {
            return nil;
        }
        if ([self sizeOfTabWaitsForLiveResize:tab]) {
            DLog(@"Not sizing hidden tab %@ until the live resize ends", tab);
            return nil;
        }
        return [iTermTuple tupleWithObject:[NSString stringWithInt:tab.tmuxWindow]
                                 andObject:[NSValue valueWithSize:tab.tmuxSize]];
    }]];
}

- (NSSize)sizeOfSmallestWindowAmong:(NSSet<NSString *> *)siblings {
    NSSize minSize = NSMakeSize(INFINITY, INFINITY);
    for (NSString *windowKey in siblings) {
        if ([windowKey hasPrefix:@"pty"]) {
            continue;
        }
        PTYTab *tab = [self window:windowKey.intValue];
        NSSize size = [tab tmuxSize];
        if (size.width > 0 && size.height > 0) {
            minSize.width = MIN(minSize.width, size.width);
            DLog(@"Ignore tab %@ with size of 0", tab);
            minSize.height = MIN(minSize.height, size.height);
        }
    }
    return minSize;
}

- (void)fitLayoutToWindows {
    [self fitLayoutToWindowsInResponseToLayoutChange:NO];
}

// A size requested in response to a layout change can provoke another layout change. Those go
// through the oscillation guard so that iTerm2 and tmux can't resize each other forever.
- (void)fitLayoutToWindowsInResponseToLayoutChange:(BOOL)inResponseToLayoutChange {
    if (!_windowStates.count) {
        return;
    }
    if (!inResponseToLayoutChange) {
        [_resizeOscillationGuard reset];
    }
    if (_variableWindowSize) {
        [self fitLayoutToVariableSizeWindowsInResponseToLayoutChange:inResponseToLayoutChange];
        return;
    }
    NSSize minSize = NSMakeSize(INFINITY, INFINITY);
    for (NSNumber *windowKey in _windowStates) {
        PTYTab *tab = _windowStates[windowKey].tab;
        NSSize size = [tab tmuxSize];
        minSize.width = MIN(minSize.width, size.width);
        minSize.height = MIN(minSize.height, size.height);
    }
    if (minSize.width <= 0 || minSize.height <= 0) {
        // After the last session closes a size of 0 is reported. Apparently unplugging a monitor
        // leads to a negative value here. That's inferred from crash report 1468853197.309853926.txt
        // (at the time of that crash, this tested only for zero values so it passed through and
        // asserted anyway).
        return;
    }
    if (NSEqualSizes(minSize, lastSize_)) {
        return;
    }
    // The client size isn't per window. -1 is not a valid window ID.
    if (inResponseToLayoutChange &&
        ![_resizeOscillationGuard shouldRequestSize:minSize
                                          forWindow:-1
                                                now:[NSDate it_timeSinceBoot]]) {
        [self retryFitAfterOscillationRefusal];
        return;
    }
    DLog(@"fitLayoutToWindows setting client size to %@", NSStringFromSize(minSize));
    [self setClientSize:minSize];
}

// Once the guard's window has passed, ask again for the sizes the windows want.
- (void)retryFitAfterOscillationRefusal {
    if (![_resizeOscillationGuard shouldRetryAfterRefusal]) {
        DLog(@"Not scheduling another fit after a resize refusal: already retried");
        return;
    }
    DLog(@"Will fit tmux windows again after a resize refusal");
    __weak __typeof(self) weakSelf = self;
    // A little past the interval so the guard's history has expired.
    const NSTimeInterval delay = _resizeOscillationGuard.interval + 0.25;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf fitLayoutToWindowsAfterOscillationRefusal];
    });
}

- (void)fitLayoutToWindowsAfterOscillationRefusal {
    if (detached_ || !gateway_) {
        DLog(@"Not fitting tmux windows after a resize refusal: detached");
        return;
    }
    DLog(@"Fitting tmux windows after a resize refusal");
    [self fitLayoutToWindowsInResponseToLayoutChange:YES];
}

- (void)fitLayoutToVariableSizeWindowsInResponseToLayoutChange:(BOOL)inResponseToLayoutChange {
    const NSTimeInterval now = [NSDate it_timeSinceBoot];
    __block BOOL refused = NO;
    [self setWindowSizes:[_windowStates.allKeys mapWithBlock:^iTermTuple<NSString *, NSValue *> *(NSNumber *windowNumber) {
        iTermTmuxWindowState *state = _windowStates[windowNumber];
        PTYTab *tab = state.tab;
        if (tab && [self sizeOfTabWaitsForLiveResize:tab]) {
            DLog(@"Not fitting hidden tab %@ until the live resize ends", tab);
            return nil;
        }
        NSValue *sizeValue = [NSValue valueWithSize:tab.tmuxSize];
        if (inResponseToLayoutChange &&
            ![_windowSizes[windowNumber] isEqual:sizeValue] &&
            ![_resizeOscillationGuard shouldRequestSize:sizeValue.sizeValue
                                              forWindow:windowNumber.intValue
                                                    now:now]) {
            refused = YES;
            return nil;
        }
        return [iTermTuple tupleWithObject:[NSString stringWithInt:windowNumber.intValue]
                                 andObject:sizeValue];
    }]];
    if (refused) {
        [self retryFitAfterOscillationRefusal];
    }
}

- (void)setSize:(NSSize)size window:(int)window {
    if (!_variableWindowSize) {
        [self setClientSize:size];
        return;
    }
    [gateway_ sendCommandList:[self commandListToSetSize:size ofWindow:window]];
}

- (NSArray<NSDictionary *> *)commandListToSetSize:(NSSize)size ofWindow:(int)window {
    NSSet *siblings = [affinities_ valuesEqualTo:[@(window) stringValue]];
    if (!siblings.count) {
        return [self commandListToSetSize:size ofWindows:@[ [NSString stringWithInt:window] ]];
    } else {
        return [self commandListToSetSize:size ofWindows:siblings.allObjects];
    }
}

- (void)setWindowSizes:(NSArray<iTermTuple<NSString *, NSValue *> *> *)windowSizes {
    [gateway_ sendCommandList:[self commandListToSetWindowSizes:windowSizes]];
}

- (NSArray<NSDictionary *> *)commandListToSetWindowSizes:(NSArray<iTermTuple<NSString *, NSValue *> *> *)windowSizes {
    return [windowSizes mapWithBlock:^NSDictionary *(iTermTuple<NSString *,NSValue *> *tuple) {
        NSString *window = tuple.firstObject;
        NSSize size = tuple.secondObject.sizeValue;
        if ([window hasPrefix:@"pty"] || [window hasSuffix:@"_ph"]) {
            return nil;
        }
        // 10000 comes from WINDOW_MAXIMUM in tmux.h
        if (size.width < 1 || size.height < 1 || size.width >= 10000 || size.height >= 10000) {
            return nil;
        }
        DLog(@"Set client size to %@", NSStringFromSize(size));
        NSValue *sizeValue = [NSValue valueWithSize:size];
        if ([_windowSizes[@(window.intValue)] isEqual:sizeValue]) {
            DLog(@"It's already that size. Do nothing.");
            return nil;
        }
        _windowSizes[@(window.intValue)] = sizeValue;
        NSString *command;
        if ([self refreshClientSupportsWindowArgument]) {
            command = [NSString stringWithFormat:@"refresh-client -C @%d:%dx%d", window.intValue, (int)size.width, (int)size.height];
        } else {
            command = [NSString stringWithFormat:@"resize-window -x %@ -y %@ -t @%d", @((int)size.width), @((int)size.height), window.intValue];
        }
        NSDictionary *dict = [gateway_ dictionaryForCommand:command
                                             responseTarget:self
                                           responseSelector:@selector(handleResizeWindowResponse:)
                                             responseObject:nil
                                                      flags:kTmuxGatewayCommandShouldTolerateErrors];
        return dict;
    }];
}

- (BOOL)refreshClientSupportsWindowArgument {
    // https://github.com/tmux/tmux/issues/2594
    return [self versionAtLeastDecimalNumberWithString:@"3.4"];
}

- (NSArray<NSDictionary *> *)commandListToSetSize:(NSSize)size ofWindows:(NSArray<NSString *> *)windows {
    return [self commandListToSetWindowSizes:[windows mapWithBlock:^iTermTuple<NSString *, NSValue *> *(NSString *window) {
        return [iTermTuple tupleWithObject:window andObject:[NSValue valueWithSize:size]];
    }]];
}

- (void)handleResizeWindowResponse:(NSString *)response {
}

- (int)adjustHeightForStatusBar:(int)height {
    // See here for the bug fix: https://github.com/tmux/tmux/pull/1731
    NSArray *buggyVersions = @[ [NSDecimalNumber decimalNumberWithString:@"2.9"],
                                [NSDecimalNumber decimalNumberWithString:@"2.91"] ];
    if (_hasStatusBar && [buggyVersions containsObject:gateway_.minimumServerVersion]) {
        return height + 1;
    }
    return height;
}

- (void)setClientSize:(NSSize)size {
    DLog(@"TmuxController setClientSize: Set client size to %@ from\n%@", NSStringFromSize(size), [NSThread callStackSymbols]);
    DLog(@"%@", [NSThread callStackSymbols]);
    assert(size.width > 0 && size.height > 0);
    lastSize_ = size;
    NSString *listStr = [self commandToListWindows];
    NSString *setSizeCommand = [NSString stringWithFormat:@"set -t $%d @iterm2_size %d,%d",
                                sessionId_, (int)size.width, (int)size.height];
    const int height = [self adjustHeightForStatusBar:(int)size.height];
    ITBetaAssert(height > 0, @"Invalid size");
    [_windowSizes removeAllObjects];
    NSArray *commands = [NSArray arrayWithObjects:
                         [gateway_ dictionaryForCommand:setSizeCommand
                                         responseTarget:nil
                                       responseSelector:nil
                                         responseObject:nil
                                                  flags:0],
                         [gateway_ dictionaryForCommand:[NSString stringWithFormat:@"refresh-client -C %d,%d",
                                                         (int)size.width, height]
                                         responseTarget:nil
                                       responseSelector:nil
                                         responseObject:nil
                                                  flags:kTmuxGatewayCommandShouldTolerateErrors],
                         [gateway_ dictionaryForCommand:listStr
                                         responseTarget:self
                                       responseSelector:@selector(listWindowsResponse:)
                                         responseObject:nil
                                                  flags:0],
                         nil];
    ++numOutstandingWindowResizes_;
    [gateway_ sendCommandList:commands];
}

- (void)sendReport:(NSData *)report pane:(int)pane {
    if (![self versionAtLeastDecimalNumberWithString:@"3.4"]) {
        return;
    }
    NSString *escapedReport =
    [[report stringWithEncoding:NSUTF8StringEncoding] stringByEscapingForTmux];

    [gateway_ sendCommand:[NSString stringWithFormat:@"refresh-client -r \"%%%d:%@\"", pane, escapedReport]
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)sendPhonyCommand {
    _phonyCommandOutstanding = YES;
    [gateway_ sendCommand:@"phony-command"
           responseTarget:self
         responseSelector:@selector(phonyCommandDidComplete:)
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
    __weak __typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf phonyCommandTimeout];
    });
}

- (void)phonyCommandDidComplete:(id)result {
    _phonyCommandOutstanding = NO;
}

- (void)phonyCommandTimeout {
    if (!_phonyCommandOutstanding) {
        return;
    }
    [self.gateway.delegate tmuxGatewayDidTimeOutDuringInitialization:YES];
}

- (void)ping {
    // This command requires tmux 3.2, but if it fails that's OK too.
    [gateway_ sendCommand:@"refresh-client -fpause-after=0,wait-exit"
           responseTarget:self
         responseSelector:@selector(handlePingResponse:)
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)handlePingResponse:(NSString *)ignore {
}

- (void)enablePauseModeIfPossible {
    RLog(@"enablePauseModeIfPossible min=%@ max=%@", gateway_.minimumServerVersion, gateway_.maximumServerVersion);
    if (gateway_.minimumServerVersion &&
        [gateway_.minimumServerVersion compare:[NSDecimalNumber decimalNumberWithString:@"3.2"]] == NSOrderedAscending) {
        DLog(@"min < 3.2");
        return;
    }
    if (!gateway_.minimumServerVersion) {
        DLog(@"have no min version");
        return;
    }
    NSUInteger catchUpTime = [iTermPreferences unsignedIntegerForKey:kPreferenceKeyTmuxPauseModeAgeLimit];
    gateway_.pauseModeEnabled = YES;
    const NSInteger age = MAX(1, round(catchUpTime));
    DLog(@"Enable pause-after=%@", @(age));
    [gateway_ sendCommand:[NSString stringWithFormat:@"refresh-client -fpause-after=%@", @(age)]
           responseTarget:nil
         responseSelector:nil];
    _tmuxBufferMonitor = [[iTermTmuxBufferSizeMonitor alloc] initWithController:self
                                                                       pauseAge:age];
    _tmuxBufferMonitor.delegate = self;
}

// Asks for JSON layouts, which include floating panes (tmux 3.8 and later). Before this, tmux leaves
// floats out of the layouts it sends. tmux 3.2 and later ignore a flag they don't know, and older
// versions fail the command, so it is sent tolerantly and layouts beginning with { are what show
// it took effect (see didLearnLayout:forWindow:). It must precede the first list-windows.
- (void)enableNewLayouts {
    [gateway_ sendCommand:@"refresh-client -f new-layouts"
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)didPausePane:(int)wp {
    [_tmuxBufferMonitor resetPane:wp];
}

- (void)unpausePanes:(NSArray<NSNumber *> *)wps {
    if (!gateway_.pauseModeEnabled) {
        return;
    }
    TmuxWindowOpener *windowOpener = [TmuxWindowOpener windowOpener];
    windowOpener.ambiguousIsDoubleWidth = ambiguousIsDoubleWidth_;
    windowOpener.unicodeVersion = self.unicodeVersion;
    windowOpener.maxHistory =
        MAX([[gateway_ delegate] tmuxClientSize].height,
            [[gateway_ delegate] tmuxNumberOfLinesOfScrollbackHistory]);
    windowOpener.controller = self;
    windowOpener.gateway = gateway_;
    windowOpener.target = self;
    windowOpener.selector = @selector(panesDidUnpause:);
    windowOpener.shouldWorkAroundTabBug = _shouldWorkAroundTabBug;

    windowOpener.minimumServerVersion = self.gateway.minimumServerVersion;
    [windowOpener unpauseWindowPanes:wps];
}

- (void)panesDidUnpause:(TmuxWindowOpener *)opener {
    for (NSNumber *wp in opener.unpausingWindowPanes) {
        PTYSession<iTermTmuxControllerSession> *session = [self sessionForWindowPane:wp.intValue];
        [session setTmuxHistory:[opener historyLinesForWindowPane:wp.intValue alternateScreen:NO]
                     altHistory:[opener historyLinesForWindowPane:wp.intValue alternateScreen:YES]
                          state:[opener stateForWindowPane:wp.intValue]];
    }
}

- (void)pausePanes:(NSArray<NSNumber *> *)wps {
    if (!gateway_.pauseModeEnabled) {
        return;
    }
    NSString *adjustments = [[wps mapWithBlock:^id(NSNumber *anObject) {
        return [NSString stringWithFormat:@"%%%@:pause", anObject];
    }] componentsJoinedByString:@" "];
    NSString *command = [NSString stringWithFormat:@"refresh-client -A '%@'", adjustments];
    [self.gateway sendCommand:command responseTarget:self responseSelector:@selector(didPause:panes:) responseObject:wps flags:0];
}

- (void)didPause:(NSString *)result panes:(NSArray<NSNumber *> *)wps {
    for (NSNumber *wp in wps) {
        [self.gateway.delegate tmuxWindowPaneDidPause:wp.intValue
                                         notification:NO];
    }
}

// Make sure that current tmux options are compatible with iTerm.
- (void)validateOptions
{
    for (NSString *option in [self unsupportedGlobalOptions]) {
        [gateway_ sendCommand:[NSString stringWithFormat:@"show-window-options -g %@", option]
               responseTarget:self
             responseSelector:@selector(showWindowOptionsResponse:)];
    }
    [gateway_ sendCommand:@"show-option -g -v status"
           responseTarget:self
         responseSelector:@selector(handleStatusResponse:)];
}

- (void)handleStatusResponse:(NSString *)string {
    _hasStatusBar = [string isEqualToString:@"on"];
}

- (void)checkForUTF8 {
    // Issue 5359
    [gateway_ sendCommand:@"list-sessions -F \"\t\""
           responseTarget:self
         responseSelector:@selector(checkForUTF8Response:)
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)clearHistoryForWindowPane:(int)windowPane {
    [gateway_ sendCommand:[NSString stringWithFormat:@"clear-history -t \"%%%d\"", windowPane]
           responseTarget:nil
         responseSelector:nil];
}

// Decide whether the server's pid names a process on THIS machine.
//
// A nil name is not evidence of remoteness -- sysctl reports nothing for a pid it cannot resolve
// at that instant, the same as for a pid that lives on another host -- so leave locality unknown
// and let it be asked again. Caching a failed lookup as "remote" made one unlucky sysctl disable
// tmux pane addressing for the whole connection.
//
// Matched on a "tmux" PREFIX rather than equality: p_comm is the executable basename, so a server
// installed as tmux-3.5a or through a wrapper is still local.
- (void)determineServerLocality {
    if (_serverPid <= 0) {
        return;
    }
    _serverLocalityAttempts += 1;
    _lastServerLocalityAttempt = [NSDate timeIntervalSinceReferenceDate];
    NSString *name = [iTermLSOF nameOfProcessWithPid:_serverPid isForeground:NULL];
    if (name == nil) {
        _serverLocalityKnown = NO;
        return;
    }
    _serverLocalityKnown = YES;
    _serverIsLocal = [name hasPrefix:@"tmux"];
    if (_serverLocalityAttempts > 1) {
        // The connect-time log line recorded the locality as unknown; record the answer so a debug
        // log does not leave a local server looking remote.
        RLog(@"Tmux server pid %@ resolved on attempt %@: isLocal=%@",
             @(_serverPid), @(_serverLocalityAttempts), @(_serverIsLocal));
    }
    // Pane sessions that became clients before this settled skipped their pane pid fetch and
    // never ask again on their own (see -[PTYSession loadTmuxProcessID]).
    [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerServerLocalityDidBecomeKnown
                                                        object:self];
}

- (void)refreshServerLocalityIfUnknown {
    if (_serverLocalityKnown) {
        return;
    }
    const NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];

    // Retrying is bounded, not indefinite. The lookup cannot tell "sysctl missed this instant"
    // from "this pid lives on another host", and pids are recycled: keep asking for the life of a
    // remote connection and eventually some local process is assigned that pid. If it happens to
    // be named tmux, the controller would latch onto local -- permanently, since the answer is
    // then known -- and start matching local pane addresses against a remote server, which is the
    // cross-machine misdelivery TmuxPaneLocator exists to prevent.
    //
    // A transient failure clears within a second or two. Anything still unresolved after the
    // window is a pid that is not on this machine, so settle on remote and stop looking.
    // Expire only once a retry has actually been spent. Retries happen on read, and nothing
    // guarantees a reader arrives inside the window -- a control-mode session whose windows are
    // all created before the first title tick may not be read for far longer. Without this, the
    // first read after the window would settle on "remote" having never re-run the lookup, which
    // is the permanent misclassification the window exists to avoid. The timer armed below
    // guarantees the retry even when no reader ever comes.
    if (_serverPidLearnedAt > 0 &&
        _serverLocalityAttempts > 1 &&
        now - _serverPidLearnedAt > kTmuxServerLocalityRetryWindow) {
        _serverLocalityKnown = YES;
        RLog(@"Tmux server pid %@ never resolved to a local process within %@s; treating the server as remote.",
             @(_serverPid), @(kTmuxServerLocalityRetryWindow));
        return;
    }

    // Throttle within the window so repeated reads do not each pay a syscall.
    if (now - _lastServerLocalityAttempt < 1) {
        return;
    }
    // determineServerLocality records the attempt time.
    [self determineServerLocality];
}

// Retry on a timer as well as on read, so healing does not depend on someone happening to ask
// inside the window.
- (void)armServerLocalityRetry {
    __weak __typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_serverLocalityKnown) {
            return;
        }
        // Through -refreshServerLocalityIfUnknown, never straight to -determineServerLocality:
        // the retry window lives there, and calling the lookup directly would poll a genuinely
        // remote server every 2s for the life of the connection -- and, worse, could still latch
        // onto a recycled local pid long after the window was supposed to have closed. Its 1s
        // throttle is shorter than this period, so it never suppresses the attempt.
        [strongSelf refreshServerLocalityIfUnknown];
        if (!strongSelf->_serverLocalityKnown) {
            [strongSelf armServerLocalityRetry];
        }
    });
}

// Self-healing on read, so every reader benefits rather than only the one that remembers to ask.
// Besides the tmux pane lookup, -loadTmuxProcessID, -didFetchTmuxPid: and
// -sessionProcessInfoProvider all branch on this, and a locality test that failed once at connect
// time would otherwise leave job names degraded and process-info routed to the gateway for the
// life of the connection.
- (BOOL)serverIsLocal {
    [self refreshServerLocalityIfUnknown];
    return _serverIsLocal;
}

- (BOOL)serverLocalityKnown {
    [self refreshServerLocalityIfUnknown];
    return _serverLocalityKnown;
}

- (NSString *)serverOriginIdentifier {
    // Asked of the delegate every time rather than cached at connect: an SSH recovery replaces the
    // conductor, and a stale identifier would silently stop matching (or, worse, match the wrong
    // connection) for the rest of the session.
    id<TmuxGatewayDelegate> delegate = gateway_.delegate;
    if (![delegate respondsToSelector:@selector(tmuxGatewayOriginIdentifier)]) {
        return nil;
    }
    return [delegate tmuxGatewayOriginIdentifier];
}

- (void)loadServerPID {
    if (gateway_.minimumServerVersion.doubleValue < 2.1) {
        // No #{pid} on this server, so serverPid stays 0 for the life of the connection and pane
        // lookups against it never match. Nothing else is owed: an unidentified controller simply
        // is not a candidate.
        return;
    }
    // #{socket_path} arrived in tmux 2.2. It plus #{pid}, plus the session id that
    // %session-changed gives us, are the three fields of $TMUX -- the string tmux puts in every
    // pane's environment to name the server and session it belongs to. Storing them lets us map a
    // pane back to its PTYSession (see TmuxPaneLocator). tmux builds $TMUX from the same
    // socket_path global that #{socket_path} reads, so the strings match byte for byte.
    NSString *command;
    if ([self versionAtLeastDecimalNumberWithString:@"2.2"]) {
        command = @"display-message -p \"#{socket_path},#{pid}\"";
    } else {
        command = @"display-message -p \"#{pid}\"";
    }
    [gateway_ sendCommand:command
           responseTarget:self
         responseSelector:@selector(didLoadServerIdentity:)];
}

#pragma mark - it2 client advertisement

// Tell this server's panes how to reach the iTerm2 that is showing them.
//
// `it2` run inside a pane cannot use its own environment for that. A pane's IT2_SOCK and
// IT2_NONCE (or IT2_SUITE, locally) are frozen into the tmux server's environment when the server
// starts and inherited by every pane after that, so they name whichever connection happened to
// start the server. After a detach and a reattach from another ssh connection, or an iTerm2
// relaunch, that connection is gone or is not the one driving the server, and the pane's update
// would go nowhere or fail the locator's origin check.
//
// So each attached controller publishes its own record as a global user option keyed by its tmux
// client name: @it2_client_<hex of client name> = c_<hex of JSON>. One option per attacher, so two
// controllers attaching at once never overwrite each other and there is no read-modify-write. it2
// lists the server's attached control-mode clients, keeps only the records whose client is still
// attached, and tries the most recently attached first; a record whose client has gone is ignored
// even if it was never removed. The controller does remove records: its own on a clean detach, and
// any other client's when tmux reports that client detached (%client-detached), which covers a
// crashed iTerm2 or a dead ssh connection. That is what keeps a live connection reachable after a
// later attacher leaves: the survivor's record is still there and its client is still listed.
//
// Global rather than per-session: a pane id is unique across the server and this controller
// drives all of it. A user option rather than an environment variable so the record does not
// propagate into every new pane's process environment, and so the hex encoding, shared with
// @tab_colors and friends, sidesteps tmux quoting entirely.
//
// The nonce was already readable by anyone who can open the tmux socket, which by default is only
// this user and root, so this exposes nothing new to them. A server whose socket has deliberately
// been shared with another user (chmod, or server-access in tmux 3.3+) does expose it to that
// user, who could already drive this user's panes anyway.
- (void)advertiseIT2Client {
    if (_tmuxClientName.length == 0) {
        DLog(@"No tmux client name yet; cannot advertise");
        return;
    }
    id<TmuxGatewayDelegate> delegate = gateway_.delegate;
    if (![delegate respondsToSelector:@selector(tmuxGatewayIT2ClientRecord)]) {
        return;
    }
    NSDictionary<NSString *, NSString *> *record = [delegate tmuxGatewayIT2ClientRecord];
    if (record.count == 0) {
        DLog(@"No it2 client record to advertise");
        return;
    }
    NSString *command = [TmuxController commandAdvertisingIT2ClientRecord:record
                                                            tmuxClientName:_tmuxClientName];
    if (!command) {
        RLog(@"Could not encode it2 client record");
        return;
    }
    [gateway_ sendCommand:command
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
    // Keys only: the values are a socket path under $HOME and a secret.
    RLog(@"Advertised it2 client record for tmux client %@ with keys %@",
         _tmuxClientName, [record.allKeys sortedArrayUsingSelector:@selector(compare:)]);
}

// Remove this controller's own record. Called before a clean detach, while the connection is
// still up; see -[PTYSession tmuxDetach]. Best effort: if it never runs (crash, dropped ssh), the
// other attached controllers prune the record when tmux announces the detach, and it2 ignores a
// record whose client is not attached regardless.
- (void)withdrawIT2ClientRecord {
    if (_tmuxClientName.length == 0 || !gateway_) {
        return;
    }
    [self withdrawIT2ClientRecordForTmuxClientName:_tmuxClientName];
}

- (void)withdrawIT2ClientRecordForTmuxClientName:(NSString *)clientName {
    [gateway_ sendCommand:[TmuxController commandWithdrawingIT2ClientRecordForTmuxClientName:clientName]
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
    RLog(@"Withdrew it2 client record for tmux client %@", clientName);
}

// The option name is the client name hex-encoded, so no character of a tty path has to survive as
// part of an option name and the mapping is lossless in both directions: it2 recovers the client
// name from the option name to match it against list-clients, and the %client-detached handler
// rebuilds the name to prune.
+ (NSString *)it2ClientOptionNameForTmuxClientName:(NSString *)clientName {
    return [iTermTmuxControllerIT2ClientOptionPrefix stringByAppendingString:
            [[clientName dataUsingEncoding:NSUTF8StringEncoding] it_hexEncoded]];
}

// set -g <option> "c_<hex of JSON record>". Keys sorted so the wire form is stable for tests and
// logs. Returns nil if the record cannot be serialized, which cannot happen for string values.
+ (NSString *)commandAdvertisingIT2ClientRecord:(NSDictionary<NSString *, NSString *> *)record
                                 tmuxClientName:(NSString *)clientName {
    NSError *error = nil;
    // Slashes unescaped so a socket path reads back as itself in a debug log; both readers accept
    // either form.
    NSData *json = [NSJSONSerialization dataWithJSONObject:record
                                                   options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes
                                                     error:&error];
    if (!json) {
        DLog(@"Failed to serialize it2 client record: %@", error);
        return nil;
    }
    NSString *value = [iTermTmuxControllerEncodingPrefixIT2Client stringByAppendingString:[json it_hexEncoded]];
    return [NSString stringWithFormat:@"set -g %@ \"%@\"",
            [self it2ClientOptionNameForTmuxClientName:clientName], value];
}

+ (NSString *)commandWithdrawingIT2ClientRecordForTmuxClientName:(NSString *)clientName {
    return [NSString stringWithFormat:@"set -gu %@",
            [self it2ClientOptionNameForTmuxClientName:clientName]];
}

// Ask tmux what it calls this client. Needed both for the it2 client record and for the OSC query
// tracker; the tracker is created from the response if it was requested before the name arrived.
- (void)loadTmuxClientName {
    [gateway_ sendCommand:@"display-message -p '#{client_name}'"
           responseTarget:self
         responseSelector:@selector(didLoadTmuxClientName:)
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)didLoadTmuxClientName:(NSString *)response {
    NSString *tmuxClientName = [response stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    RLog(@"didLoadTmuxClientName: %@", tmuxClientName);
    if (tmuxClientName.length == 0) {
        return;
    }
    _tmuxClientName = [tmuxClientName copy];
    [self advertiseIT2Client];
    if (_wantsClientTracker) {
        [self createClientTracker];
    }
}

// Response is "<socket path>,<pid>" on tmux 2.2+, or bare "<pid>" below that. A socket path is an
// arbitrary filename and may itself contain commas, so split on the LAST one.
- (void)didLoadServerIdentity:(NSString *)response {
    // Only one identity request is ever sent, but guard against a second reply anyway: re-running
    // this would restart the locality retry window and arm a second, independent 2s retry chain,
    // so the bounded-retry reasoning in refreshServerLocalityIfUnknown would no longer hold.
    if (_serverPid != 0) {
        return;
    }
    NSString *trimmed = [response stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *pidString = trimmed;
    if (trimmed.length > 0) {
        const NSRange lastComma = [trimmed rangeOfString:@"," options:NSBackwardsSearch];
        if (lastComma.location != NSNotFound) {
            // An empty socket path means the format expanded to nothing, which is the same "we
            // learned nothing" state as a server too old to have #{socket_path}. Store nil for it:
            // callers tolerate an unknown socket path, but @"" would compare unequal to every real
            // one and reject every pane on this server.
            NSString *path = [trimmed substringToIndex:lastComma.location];
            _serverSocketPath = path.length > 0 ? [path copy] : nil;
            pidString = [trimmed substringFromIndex:NSMaxRange(lastComma)];
        }
    }
    const pid_t pid = [pidString integerValue];
    if (pid > 0) {
        _serverPid = pid;
        _serverPidLearnedAt = [NSDate timeIntervalSinceReferenceDate];
        [self determineServerLocality];
        if (!_serverLocalityKnown) {
            [self armServerLocalityRetry];
        }
    } else {
        RLog(@"Tmux server identity reply was unusable (%@); pane lookups for this server will not match.",
             RLogRedact(response, [NSString stringWithFormat:@"[%@ characters]", @(response.length)]));
    }
    // Socket path to DLog only: it reflects whatever `tmux -S` was given, often under $HOME and
    // sometimes carrying a user or project name, and the retrospective ring ships in
    // user-submitted debug logs. Whether we learned one is the part that matters there.
    // Locality is a tri-state here: the first lookup can miss for a local server, in which case a
    // retry settles it later and logs the answer from determineServerLocality.
    RLog(@"Tmux server identity: pid=%@ locality=%@ haveSocketPath=%@",
         @(_serverPid),
         _serverLocalityKnown ? (_serverIsLocal ? @"local" : @"remote") : @"unknown",
         @(_serverSocketPath != nil));
    DLog(@"Tmux server socketPath=%@", _serverSocketPath);
}

- (void)loadDefaultTerminal {
    NSString *command = @"show-options -v -s default-terminal";
    [self.gateway sendCommand:command
               responseTarget:self
             responseSelector:@selector(didFetchDefaultTerminal:)
               responseObject:nil
                        flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)didFetchDefaultTerminal:(NSString *)defaultTerminal {
    if (defaultTerminal.length > 0)  {
        _defaultTerminal = [defaultTerminal copy];
    }
}

- (void)loadTitleFormat {
    NSDecimalNumber *v2_9 = [NSDecimalNumber decimalNumberWithString:@"2.9"];
    if ([gateway_.minimumServerVersion compare:v2_9] == NSOrderedAscending) {
        DLog(@"tmux not new enough to use set-titles");
        return;
    }

    [gateway_ sendCommandList:@[ [gateway_ dictionaryForCommand:@"show-options -v -g set-titles"
                                                 responseTarget:self
                                               responseSelector:@selector(handleShowSetTitles:)
                                                 responseObject:nil
                                                          flags:0] ]];
}

- (void)loadKeyBindings {
    [gateway_ sendCommand:@"list-keys" responseTarget:self responseSelector:@selector(handleListKeys:)];
}

// If there's an error in tmux.conf then tmux will put you in copy mode initially and that breaks
// handling keyboard input. This is harmless in the normal case.
// https://github.com/tmux/tmux/issues/3193
- (void)exitCopyMode {
    [gateway_ sendCommand:@"copy-mode -q"
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

// This is a little brittle because it depends on parsing bind-keys commands
// which could change in the future. It'd be nice for list-keys to have
// structured output.
- (void)handleListKeys:(NSString *)response {
    NSArray<NSString *> *lines = [response componentsSeparatedByString:@"\n"];
    NSArray<NSDictionary *> *dicts = [lines mapWithBlock:^id (NSString * _Nonnull line) {
        NSArray<NSString *> *args = [line componentsSeparatedByRegex:@"  *"];
        NSInteger skip = 0;
        NSString *key = nil;
        NSString *command = nil;
        NSString *flag = nil;
        NSMutableDictionary<NSString *, id> *flags = [NSMutableDictionary dictionary];
        for (NSInteger i = 1; i < args.count; i++) {
            if (skip > 0) {
                NSArray<NSString *> *flagArgs = flags[flag];
                flags[flag] = [flagArgs arrayByAddingObject:args[i]];
                skip -= 1;
                continue;
            }
            flag = nil;
            if ([args[i] hasPrefix:@"-"] && args[i].length > 1) {
                flag = [args[i] substringFromIndex:1];
                if ([args[i] isEqualToString:@"-N"]) {
                    skip = 1;
                } else if ([args[i] isEqualToString:@"-T"]) {
                    skip = 1;
                } else {
                    skip = 0;
                }
                if (skip == 0) {
                    flags[flag] = [NSNull null];
                } else {
                    flags[flag] = @[];
                }
                // Skip flag and any arguments.
                continue;
            }
            if (key == nil) {
                key = args[i];
                continue;
            }
            command = [[args subarrayFromIndex:i] componentsJoinedByString:@" "];
            break;
        }
        if (!key || !command || !flags) {
            DLog(@"Bad line: %@", line);
            return nil;
        }
        return @{ @"key": key,
                  @"command": command,
                  @"flags": flags };
    }];
    NSArray<NSString *> *forbiddenCommands = @[
        @"bind-key",
        @"choose-buffer",
        @"choose-client",
        @"choose-tree",
        @"clear-history",
        @"clock-mode",
        @"command-prompt",
        @"confirm-before",
        @"copy-mode",
        @"customize-mode",
        @"display-menu",
        @"display-message",
        @"display-panes",
        @"display-popup",
        @"find-window",
        @"list-buffers",
        @"list-clients",
        @"list-commands",
        @"list-keys",
        @"list-panes",
        @"list-sessions",
        @"list-windows",
        @"show-buffer",
        @"show-messages",
        @"unbind-key",
    ];
    dicts = [dicts filteredArrayUsingBlock:^BOOL(NSDictionary *dict) {
        NSString *command = [[dict[@"command"] componentsSeparatedByString:@" "] firstObject];
        return [dict[@"flags"][@"T"] isEqual:@[@"prefix"]] && ![forbiddenCommands containsObject:command];
    }];
    NSMutableDictionary *fakeProfile = [@{ KEY_KEYBOARD_MAP: _sharedKeyMappingOverrides ?: @{} } mutableCopy];

    for (NSDictionary *dict in dicts) {
        iTermKeystroke *keystroke = [iTermKeystroke withTmuxKey:dict[@"key"]];
        if (!keystroke) {
            DLog(@"Couldn't make keystroke for %@", dict);
            continue;
        }

        iTermKeyBindingAction *action = [iTermKeyBindingAction withAction:KEY_ACTION_SEND_TMUX_COMMAND
                                                                parameter:dict[@"command"]
                                                                 escaping:iTermSendTextEscapingNone
                                                                applyMode:iTermActionApplyModeCurrentSession];
        NSString *dictKey = [keystroke keyInBindingDictionary:fakeProfile[KEY_KEYBOARD_MAP]];
        NSInteger index = NSNotFound;
        if (dictKey) {
            index = [[iTermKeyMappings sortedKeystrokesForProfile:fakeProfile] indexOfObject:keystroke];
        }
        [iTermKeyMappings setMappingAtIndex:index
                               forKeystroke:keystroke
                                     action:action
                                  createNew:index == NSNotFound
                                  inProfile:fakeProfile];
    }

    _sharedKeyMappingOverrides = fakeProfile[KEY_KEYBOARD_MAP];
}

- (void)handleShowSetTitles:(NSString *)result {
    _shouldSetTitles = [result isEqualToString:@"on"];
    [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerDidFetchSetTitlesStringOption
                                                        object:self];
}

- (void)guessVersion {
    // Run commands that will fail in successively older versions.
    // show-window-options pane-border-format will succeed in 2.3 and later (presumably. 2.3 isn't out yet)
    // the socket_path format was added in 2.2.
    // the session_activity format was added in 2.1
    NSArray *commands = @[ [gateway_ dictionaryForCommand:@"display-message -p \"#{version}\""
                                           responseTarget:self
                                         responseSelector:@selector(handleDisplayMessageVersion:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],

                           [gateway_ dictionaryForCommand:@"show-window-options pane-border-format"
                                           responseTarget:self
                                         responseSelector:@selector(guessVersion23Response:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:@"list-windows -F \"#{socket_path}\""
                                           responseTarget:self
                                         responseSelector:@selector(guessVersion22Response:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:@"list-windows -F \"#{pid}\""
                                           responseTarget:self
                                         responseSelector:@selector(guessVersion21Response:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:@"show-options -g message-style"  // message-style added in 1.9
                                           responseTarget:self
                                         responseSelector:@selector(guessVersion18Response:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors]
                           ];
    for (NSDictionary *command in commands) {
        [gateway_ sendCommandList:@[ command ]];
    }
}

- (void)decreaseMaximumServerVersionTo:(NSString *)string {
    NSDecimalNumber *number = [NSDecimalNumber decimalNumberWithString:string];
    if (!gateway_.maximumServerVersion ||
        [gateway_.maximumServerVersion compare:number] == NSOrderedDescending) {
        gateway_.maximumServerVersion = number;
        RLog(@"Decreasing maximum server version to %@", number);
    }
}

- (void)increaseMinimumServerVersionTo:(NSString *)string {
    NSDecimalNumber *number = [NSDecimalNumber decimalNumberWithString:string];
    if (!gateway_.minimumServerVersion ||
        [gateway_.minimumServerVersion compare:number] == NSOrderedAscending) {
        gateway_.minimumServerVersion = number;
        RLog(@"Increasing minimum server version to %@", number);
    }
}

- (void)checkForUTF8Response:(NSString *)response {
    if ([response containsString:@"_"]) {
        [gateway_ abortWithErrorMessage:NSLocalizedStringWithDefaultValue(@"TmuxController.NotUTF8Message", nil, [NSBundle mainBundle], @"tmux is not in UTF-8 mode. Please pass the -u command line argument to tmux or change your LANG environment variable to end with “.UTF-8”.", @"Error explaining that tmux must be run in UTF-8 mode")
                                  title:NSLocalizedStringWithDefaultValue(@"TmuxController.NotUTF8Title", nil, [NSBundle mainBundle], @"UTF-8 Mode Not Detected", @"Title of the error shown when tmux is not running in UTF-8 mode")];
    }
}

- (void)handleDisplayMessageVersion:(NSString *)response {
    RLog(@"handleDisplayMessageVersion: %@", response);
    if ([response isEqualToString:@"openbsd-7.1"]) {
        [self handleDisplayMessageVersion:@"3.4"];
        return;
    }
    if ([response isEqualToString:@"openbsd-6.8"]) {
        [self handleDisplayMessageVersion:@"3.2"];
        return;
    }
    if ([response isEqualToString:@"openbsd-6.7"]) {
        [self handleDisplayMessageVersion:@"3.0"];
        return;
    }
    NSString *openbsdPrefix = @"openbsd-";
    if ([response hasPrefix:openbsdPrefix]) {
        NSString *suffix = [response substringFromIndex:openbsdPrefix.length];
        NSDecimalNumber *number = [NSDecimalNumber decimalNumberWithString:suffix];
        if (number) {
            if ([number compare:[NSDecimalNumber decimalNumberWithString:@"7.1"]] != NSOrderedAscending) {
                // version >= 7.1
                [self handleDisplayMessageVersion:@"3.4"];
            }
            // version < 7.1
            [self handleDisplayMessageVersion:@"3.2"];
        } else {
            // This should never happen (decimalNumberWithString returns a nonnil value)
            [self handleDisplayMessageVersion:@"3.2"];
        }
        return;
    }
    // openbsd-6.6 and earlier are never reported; you just get an empty string.
    if (response.length == 0) {
        // The "version" format was first added in 2.4
        [self decreaseMaximumServerVersionTo:@"2.3"];
        return;
    }

    if ([response isEqualToString:@"next-3.4"]) {
        // Work around a bug where tmux sends \t instead of tab in list-windows response.
        _shouldWorkAroundTabBug = YES;
    }

    NSString *nextPrefix = @"next-";
    if ([response hasPrefix:nextPrefix]) {
        [self handleDisplayMessageVersion:[response substringFromIndex:nextPrefix.length]];
        return;
    }
    if ([response hasSuffix:@"-rc"]) {
        response = [response stringByDroppingLastCharacters:3];
    }
    // In case we get back something that's not a number, or a totally unreasonable number, just ignore this.
    DLog(@"response=%@", response);
    NSDecimalNumber *number = [NSDecimalNumber decimalNumberWithString:response];
    DLog(@"number=%@", number);
    if (number.doubleValue != number.doubleValue ||
        number.doubleValue < 2.4 || number.doubleValue > 10) {
        DLog(@"nan or out of bounds, do nothing.");
        return;
    }
    
    // Sadly tmux version numbers look like 2.9 or 2.9a instead of a proper decimal number.
    NSRange range = [response rangeOfCharacterFromSet:[NSCharacterSet lowercaseLetterCharacterSet]];
    DLog(@"Use range %@", NSStringFromRange(range));
    if (range.location == NSNotFound) {
        DLog(@"Normal case: increase min version to %@", response);
        [self increaseMinimumServerVersionTo:response];
    } else {
        // Convert 2.9a to 2.91
        // According to this issue it should be safe to do this:
        // https://github.com/tmux/tmux/issues/1712
        unichar c = [response characterAtIndex:range.location];
        NSInteger bug = c - 'a' + 1;
        NSString *prefix = [response substringToIndex:range.location];
        NSString *version = [NSString stringWithFormat:@"%@%@", prefix, @(bug)];
        DLog(@"dot-release. Increase min version to %@", version);
        [self increaseMinimumServerVersionTo:version];
    }

    if (gateway_.minimumServerVersion.doubleValue >= 2.9 && [iTermAdvancedSettingsModel tmuxVariableWindowSizesSupported]) {
        _variableWindowSize = YES;
    }

    _versionDetected = YES;
    [self didGuessVersion];
}

- (void)guessVersion23Response:(NSString *)response {
    if (_versionDetected) {
        DLog(@"Version already detected.");
        return;
    }
    DLog(@"guessVersion23Response");
    if (response == nil) {
        [self decreaseMaximumServerVersionTo:@"2.2"];
    } else {
        [self increaseMinimumServerVersionTo:@"2.3"];
    }
}

- (void)guessVersion22Response:(NSString *)response {
    if (_versionDetected) {
        DLog(@"Version already detected.");
        return;
    }
    DLog(@"guessVersion22Response");
    const NSInteger index = [response rangeOfCharacterFromSet:[[NSCharacterSet whitespaceAndNewlineCharacterSet] invertedSet]].location;
    if (index == NSNotFound) {
        [self decreaseMaximumServerVersionTo:@"2.1"];
    } else {
        [self increaseMinimumServerVersionTo:@"2.2"];
    }
}

- (void)guessVersion21Response:(NSString *)response {
    if (_versionDetected) {
        DLog(@"Version already detected.");
        return;
    }
    DLog(@"guessVersion21Response");
    if (response.length == 0) {
        [self decreaseMaximumServerVersionTo:@"2.0"];
    } else {
        [self increaseMinimumServerVersionTo:@"2.1"];
    }
}

- (void)guessVersion18Response:(NSString *)response {
    if (_versionDetected) {
        DLog(@"Version already detected.");
        return;
    }
    DLog(@"guessVersion18Response");
    if (response != nil) {
        [self increaseMinimumServerVersionTo:@"1.9"];
    } else {
        [self decreaseMaximumServerVersionTo:@"1.8"];
    }

    // This is the oldest version supported. By the time you get here you know the version.
    [self didGuessVersion];
}

// Actions to perform after the version number is known.
- (void)didGuessVersion {
    RLog(@"didGuessVersion");
    [self enablePauseModeIfPossible];
    [self enableNewLayouts];
    [self loadServerPID];
    // The reply advertises this client's it2 record; see advertiseIT2Client.
    [self loadTmuxClientName];
    [self loadTitleFormat];
    _versionKnown = YES;
    // Before any pane is captured, since a capture can contain lines that look like %exit. Window
    // opens wait for _versionKnown (below and in openWindowsInitial), so no capture precedes this.
    [gateway_.delegate tmuxServerMayOmitEndGuardBeforeExit:[gateway_ serverMayOmitEndGuardBeforeExit]];
    if (_wantsOpenWindowsInitial) {
        _wantsOpenWindowsInitial = NO;
        [self openWindowsInitial];
    }
    NSArray<void (^)(void)> *deferredOpens = [_windowOpensAwaitingVersion copy];
    [_windowOpensAwaitingVersion removeAllObjects];
    for (void (^open)(void) in deferredOpens) {
        open();
    }
}

- (BOOL)versionAtLeastDecimalNumberWithString:(NSString *)string {
    return [gateway_ versionAtLeastDecimalNumberWithString:string];
}

#pragma mark - OSC Query Support (tmux 3.6+)

- (BOOL)shouldHandleOSC4Queries {
    // tmux 3.6+ requires iTerm2 to respond to OSC 4 color queries
    return [self versionAtLeastDecimalNumberWithString:@"3.6"];
}

- (BOOL)shouldHandleOSC52Queries {
    if (![self isResponsibleForOSCQueries]) {
        DLog(@"Not responsible");
        return NO;
    }
    if ([self versionAtLeastDecimalNumberWithString:@"3.7"]) {
        // tmux > 3.6: respond if get-clipboard >= 2 ("request" or "both")
        // OR if set-clipboard < 2 (tmux passes through raw OSC 52)
        DLog(@"Is 3.7 _getClipboardValue=%@ _setClipboardValue=%@", @(_getClipboardValue), @(_setClipboardValue));
        return _getClipboardValue >= 2 || _setClipboardValue < 2;
    }
    if ([self versionAtLeastDecimalNumberWithString:@"3.6"]) {
        // tmux 3.6: respond if set-clipboard < 2
        DLog(@"Is 3.6 _setClipboardValue=%@", @(_setClipboardValue));
        return _setClipboardValue < 2;
    }
    DLog(@"Version too old");
    return NO;
}

- (BOOL)isResponsibleForOSCQueries {
    return _clientTracker.isResponsibleForQueries;
}

- (iTermTmuxClientTracker *)clientTracker {
    return _clientTracker;
}

- (void)updateAttachedClientsWithCompletion:(void (^)(void))completion {
    if (_clientTracker) {
        [_clientTracker updateClientsWithCompletion:completion ?: ^{}];
    } else if (completion) {
        completion();
    }
}

- (void)clientSessionChanged:(NSString *)clientName {
    [_clientTracker handleClientSessionChanged:clientName];
}

- (void)clientDetached:(NSString *)clientName {
    [_clientTracker handleClientDetached:clientName];
    [_workgroupAttacher clientDetached];
    // Prune the departed client's it2 record, whether it was another iTerm2 that crashed or lost
    // its ssh connection, or a plain client that never had one (unsetting a missing user option
    // is tolerated). Our own name never arrives here: by the time tmux announces our detach we
    // are gone. A name can be recycled by a later client, so in principle a late notification
    // could remove a record a new attacher just wrote; the window is milliseconds against
    // seconds, and the cost is only that the new attacher's panes are unreachable until it
    // reattaches, since it2 also ignores records whose client is not attached.
    if (![clientName isEqualToString:_tmuxClientName]) {
        [self withdrawIT2ClientRecordForTmuxClientName:clientName];
    }
}

- (void)initializeClientTracker {
    if (_clientTracker || ![self shouldHandleOSC4Queries]) {
        return;
    }
    RLog(@"Initialize client tracker");
    if (_tmuxClientName) {
        [self createClientTracker];
    } else {
        // loadTmuxClientName has been sent from didGuessVersion; its reply creates the tracker.
        _wantsClientTracker = YES;
    }
}

- (void)createClientTracker {
    _wantsClientTracker = NO;
    if (_clientTracker) {
        return;
    }
    _clientTracker = [[iTermTmuxClientTracker alloc] initWithGateway:gateway_
                                                           sessionID:sessionId_
                                                      tmuxClientName:_tmuxClientName];
    [_clientTracker updateClientsWithCompletion:^{}];
}

- (void)initializeGetClipboardMonitor {
    // Only needed for tmux > 3.6
    if (![self versionAtLeastDecimalNumberWithString:@"3.7"]) {
        DLog(@"Too old");
        return;
    }
    DLog(@"Make get-clipboard monitor");
    __weak __typeof(self) weakSelf = self;
    _getClipboardMonitor = [[iTermTmuxOptionMonitor alloc]
        initWithGateway:gateway_
                 format:@"#{T:get-clipboard}"
                 target:@""
                  block:^(NSString *value) {
        [weakSelf didGetClipboardValue:value];
    }];

    [_getClipboardMonitor updateOnce];
}

- (void)didGetClipboardValue:(NSString *)value {
    DLog(@"Clipboard value is %@", value);
    // The value will be "off", "buffer", "request", or "both"
    // "off" = 0, "buffer" = 1, "request" = 2, "both" = 3
    if ([value hasPrefix:@"both"]) {
        _getClipboardValue = 3;
    } else if ([value hasPrefix:@"request"]) {
        _getClipboardValue = 2;
    } else if ([value hasPrefix:@"buffer"]) {
        _getClipboardValue = 1;
    } else {
        _getClipboardValue = 0;
    }
}

- (void)initializeSetClipboardMonitor {
    // Needed for tmux >= 3.6
    if (![self versionAtLeastDecimalNumberWithString:@"3.6"]) {
        DLog(@"Too old");
        return;
    }

    DLog(@"Monitor set-clipboard");
    __weak __typeof(self) weakSelf = self;
    _setClipboardMonitor = [[iTermTmuxOptionMonitor alloc]
        initWithGateway:gateway_
                  scope:nil
   fallbackVariableName:nil
                 format:@"#{T:set-clipboard}"
                 target:@""
           variableName:nil
                  block:^(NSString *value) {
        [weakSelf didSetClipboardValue:value];
    }];

    [_setClipboardMonitor updateOnce];
    [_setClipboardMonitor startTimerIfSubscriptionsUnsupported];
}

- (void)didSetClipboardValue:(NSString *)value {
    DLog(@"set-clipboard is %@", value);
    // The value will be "off", "external", or "on"
    // "off" = 0, "external" = 1, "on" = 2
    if ([value hasPrefix:@"on"]) {
        _setClipboardValue = 2;
    } else if ([value hasPrefix:@"external"]) {
        _setClipboardValue = 1;
    } else {
        _setClipboardValue = 0;
    }
}

- (BOOL)recyclingSupported {
    return [self versionAtLeastDecimalNumberWithString:@"1.9"];
}

// Show an error and terminate the connection because tmux has an unsupported option turned on.
- (void)optionValidationFailedForOption:(NSString *)option
{
    NSString *message = [NSString stringWithFormat:
                            NSLocalizedStringWithDefaultValue(@"TmuxController.UnsupportedOptionMessage", nil, [NSBundle mainBundle], @"The “%@” option is turned on in tmux. It is not compatible with the iTerm2-tmux integration. Please disable it and try again.", @"Error explaining that a tmux option is incompatible with iTerm2; %@ is the option name"),
                             option];
    [gateway_ abortWithErrorMessage:message
                              title:NSLocalizedStringWithDefaultValue(@"TmuxController.UnsupportedOptionTitle", nil, [NSBundle mainBundle], @"Unsupported tmux option", @"Title of the error shown when tmux has an unsupported option enabled")];
}

- (NSArray *)unsupportedGlobalOptions
{
    // The aggressive-resize option is not supported because it relies on the
    // concept of a current window in tmux, which doesn't exist in the
    // integration mode.
    return [NSArray arrayWithObjects:kAggressiveResize, nil];
}

// Parse the output of show-window-options sent in -validateOptions, possibly
// showing an error and terminating the connection.
- (void)showWindowOptionsResponse:(NSString *)response {
    NSArray *unsupportedGlobalOptions = [self unsupportedGlobalOptions];
    NSArray *lines = [response componentsSeparatedByString:@"\n"];
    for (NSString *line in lines) {
        NSArray *fields = [line componentsSeparatedByString:@" "];
        if ([fields count] == 2) {
            NSString *option = [fields objectAtIndex:0];
            NSString *value = [fields objectAtIndex:1];

            for (NSString *unsupportedOption in unsupportedGlobalOptions) {
                if ([option isEqualToString:unsupportedOption]) {
                    if ([value isEqualToString:@"on"]) {
                        [self optionValidationFailedForOption:unsupportedOption];
                        return;
                    }
                }
            }
        }
    }
}

- (BOOL)hasOutstandingWindowResize
{
    return numOutstandingWindowResizes_ > 0;
}

- (void)windowPane:(int)wp
         resizedBy:(int)amount
      horizontally:(BOOL)wasHorizontal
{
    NSString *dir;
    if (wasHorizontal) {
        if (amount > 0) {
            dir = @"R";
        } else {
            dir = @"L";
        }
    } else {
        if (amount > 0) {
            dir = @"D";
        } else {
            dir = @"U";
        }
    }
    NSString *resizeStr = [NSString stringWithFormat:@"resize-pane -%@ -t \"%%%d\" %d",
                           dir, wp, abs(amount)];
    NSString *listStr = [self commandToListWindows];
    // The resize can fail, for example on a modal pane. A failed command in a list fails the rest
    // of the list, so both tolerate errors. listWindowsResponse: handles a nil response.
    NSArray *commands = [NSArray arrayWithObjects:
                         [gateway_ dictionaryForCommand:resizeStr
                                         responseTarget:nil
                                       responseSelector:nil
                                         responseObject:nil
                                                  flags:kTmuxGatewayCommandShouldTolerateErrors],
                         [gateway_ dictionaryForCommand:listStr
                                         responseTarget:self
                                       responseSelector:@selector(listWindowsResponse:)
                                         responseObject:nil
                                                  flags:kTmuxGatewayCommandShouldTolerateErrors],
                         nil];
    ++numOutstandingWindowResizes_;
    [gateway_ sendCommandList:commands];
}

// Ask tmux for the current layouts and apply them. Used when a resize could not be expressed as a
// resize-pane command and the UI must be put back to what tmux actually has.
- (void)refreshLayoutsFromTmux {
    if (detached_ || !gateway_) {
        // Windows can outlive a detach. There is no tmux to ask.
        DLog(@"Not refreshing layouts because detached");
        return;
    }
    NSArray *commands = @[ [gateway_ dictionaryForCommand:[self commandToListWindows]
                                           responseTarget:self
                                         responseSelector:@selector(listWindowsResponse:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors] ];
    ++numOutstandingWindowResizes_;
    [gateway_ sendCommandList:commands];
}

- (void)setLayoutInWindow:(int)window toLayoutWithMovedDivider:(NSString *)layout {
    if (detached_ || !gateway_) {
        // Windows can outlive a detach. There is no tmux to tell.
        DLog(@"Not setting layout of window @%d to %@ because detached", window, layout);
        return;
    }
    // select-layout can fail, for example if the panes changed since the layout was made. A failed
    // command in a list fails the rest of the list, so both tolerate errors.
    NSArray *commands = @[ [gateway_ dictionaryForCommand:[self commandToSelectLayout:layout inWindow:window]
                                           responseTarget:self
                                         responseSelector:@selector(didSetLayoutWithMovedDivider:)
                                           responseObject:nil
                                                    flags:(kTmuxGatewayCommandShouldTolerateErrors |
                                                           kTmuxGatewayCommandReportMalformedCommandErrors)],
                           [gateway_ dictionaryForCommand:[self commandToListWindows]
                                           responseTarget:self
                                         responseSelector:@selector(listWindowsResponse:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors] ];
    ++numOutstandingWindowResizes_;
    [gateway_ sendCommandList:commands];
}

- (void)didSetLayoutWithMovedDivider:(NSString *)response {
    if (response) {
        return;
    }
    // The UI still shows the divider where it was dropped. The list-windows after the layout
    // failed with it, so ask again to put the UI back to what tmux has.
    DLog(@"select-layout for a moved divider failed; re-syncing layout from tmux");
    [self refreshLayoutsFromTmux];
}

// The splitVertically parameter uses the iTerm2 conventions.
- (void)splitWindowPane:(int)wp
             vertically:(BOOL)splitVertically
                  scope:(iTermVariableScope *)scope
       initialDirectory:(iTermInitialDirectory *)initialDirectory
             completion:(void (^)(int wp))completion {
    // No need for a callback. We should get a layout-changed message and act on it.
    __weak __typeof(self) weakSelf = self;
    [initialDirectory tmuxSplitWindowCommand:wp
                                  vertically:splitVertically
                          recyclingSupported:self.recyclingSupported
                                       scope:scope
                                  completion:
     ^(NSString *command) {
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        if (strongSelf->detached_ || !strongSelf->gateway_) {
            // Windows can outlive a detach. There is no tmux to tell.
            DLog(@"Not splitting pane %%%d because detached", wp);
            if (completion) {
                completion(-1);
            }
            return;
        }
        TmuxGateway *gateway = strongSelf->gateway_;
        if (!completion) {
            [gateway sendCommand:command responseTarget:nil responseSelector:nil];
            return;
        }

        // Get the list of panes, then split, then get the list of panes again.
        // This seems to be the only way to get the pane ID of the new pane.
        NSString *listPanesCommand = [NSString stringWithFormat:@"list-panes -t %%%d -F '#{pane_id}'", wp];
        NSMutableDictionary *state = [NSMutableDictionary dictionary];
        state[iTermTmuxControllerSplitStateCompletion] = [completion copy];
        NSDictionary *initialListPanes = [gateway dictionaryForCommand:listPanesCommand
                                                        responseTarget:self
                                                      responseSelector:@selector(recordPanes:state:)
                                                        responseObject:state
                                                                 flags:kTmuxGatewayCommandShouldTolerateErrors];
        NSDictionary *split = [gateway dictionaryForCommand:command
                                             responseTarget:nil
                                           responseSelector:nil
                                             responseObject:nil
                                                      flags:kTmuxGatewayCommandShouldTolerateErrors];
        NSDictionary *followupListPanes = [gateway dictionaryForCommand:listPanesCommand
                                                         responseTarget:self
                                                       responseSelector:@selector(didSplit:state:)
                                                         responseObject:state
                                                                  flags:kTmuxGatewayCommandShouldTolerateErrors];
        [gateway sendCommandList:@[ initialListPanes, split, followupListPanes ]];
     }];
}

// Save pane list before splitting.
- (void)recordPanes:(NSString *)list state:(NSMutableDictionary *)state {
    state[iTermTmuxControllerSplitStateInitialPanes] = [NSSet setWithArray:[list componentsSeparatedByString:@"\n"]];
}

// Compute new window pane after splitting and run callback if any.
- (void)didSplit:(NSString *)list state:(NSMutableDictionary *)state {
    NSSet<NSString *> *after = [NSSet setWithArray:[list componentsSeparatedByString:@"\n"]];
    NSSet<NSString *> *before = state[iTermTmuxControllerSplitStateInitialPanes] ?: [NSSet set];
    NSMutableSet<NSString *> *additions = [after mutableCopy];
    [additions minusSet:before];
    void (^completion)(int) = state[iTermTmuxControllerSplitStateCompletion];
    if (additions.count == 0) {
        completion(-1);
        return;
    }
    if (additions.count > 1) {
        RLog(@"Multiple additions found! Picking one at random.");
    }
    NSString *string = [additions anyObject];
    if (![string hasPrefix:@"%"]) {
        completion(-1);
        return;
    }
    string = [string substringFromIndex:1];
    completion([string intValue]);
}

- (void)selectPane:(int)windowPane {
    if (_suppressActivityChanges) {
        DLog(@"Not sending select-pane -t %%%d because activity changes are suppressed", windowPane);
        return;
    }
    NSDecimalNumber *version2_9 = [NSDecimalNumber decimalNumberWithString:@"2.9"];

    if ([gateway_.minimumServerVersion isEqual:version2_9]) {
        // I presume this will be fixed in whatever verson follows 2.9, so use an isEqual:. I need to remember to revisit this after the bug is fixed!
        return;
    }

    NSString *command = [NSString stringWithFormat:@"select-pane -t \"%%%d\"", windowPane];
    [gateway_ sendCommand:command
           responseTarget:nil
         responseSelector:nil];
}

- (void)newWindowInSessionNumber:(NSNumber *)sessionNumber
                           scope:(iTermVariableScope *)scope
                initialDirectory:(iTermInitialDirectory *)initialDirectory {
    __weak __typeof(self) weakSelf = self;
    [initialDirectory tmuxNewWindowCommandInSessionNumber:sessionNumber
                                       recyclingSupported:self.recyclingSupported
                                                    scope:scope
                                               completion:
     ^(NSString *command) {
        [weakSelf didCreateWindowWithCommand:command];
    }];
}

- (void)didCreateWindowWithCommand:(NSString *)command {
    if (detached_ || !gateway_) {
        // Windows can outlive a detach. There is no tmux to tell.
        DLog(@"Not creating a window with %@ because detached", command);
        return;
    }
    NSMutableArray *commands = [NSMutableArray array];
    if (_variableWindowSize) {
        Profile *profile = self.sharedProfile;
        NSSize size = NSMakeSize(MIN(iTermMaxInitialSessionSize,
                                     [profile[KEY_COLUMNS] intValue] ?: 80),
                                 MIN(iTermMaxInitialSessionSize,
                                     [profile[KEY_ROWS] intValue] ?: 25));
        ITBetaAssert((int)size.width > 0, @"Invalid size");
        const int height = [self adjustHeightForStatusBar:size.height];
        ITBetaAssert(height > 0, @"Invalid size");
        [_windowSizes removeAllObjects];
        NSString *setSizeCommand = [NSString stringWithFormat:@"refresh-client -C %d,%d",
                                    (int)size.width, height];
        [commands addObject:[gateway_ dictionaryForCommand:setSizeCommand
                                            responseTarget:nil
                                          responseSelector:nil
                                            responseObject:nil
                                                     flags:kTmuxGatewayCommandShouldTolerateErrors]];
    }
    [commands addObject:[gateway_ dictionaryForCommand:command
                                        responseTarget:nil
                                      responseSelector:nil
                                        responseObject:nil
                                                 flags:0]];
    [gateway_ sendCommandList:commands];
}

- (void)newWindowWithAffinity:(NSString *)windowIdString
                         size:(NSSize)size
             initialDirectory:(iTermInitialDirectory *)initialDirectory
                        index:(NSNumber *)index
                        scope:(iTermVariableScope *)scope
                   completion:(void (^)(int))completion {
    _manualOpenRequested = (windowIdString != nil);
    BOOL variableWindowSize = _variableWindowSize;
    __weak __typeof(self) weakSelf = self;
    [initialDirectory tmuxNewWindowCommandRecyclingSupported:self.recyclingSupported
                                                       scope:scope
                                                  completion:
     ^(NSString *command) {
        [weakSelf didCreateWindowWithAffinity:windowIdString
                                      command:command
                           variableWindowSize:variableWindowSize
                                         size:size
                                        index:index
                                   completion:completion];
    }];
}

- (void)didCreateWindowWithAffinity:(NSString *)windowIdString
                            command:(NSString *)command
                 variableWindowSize:(BOOL)variableWindowSize
                               size:(NSSize)size
                              index:(NSNumber *)index
                         completion:(void (^)(int))completion {
    if (detached_) {
        return;
    }
    NSMutableArray *commands = [NSMutableArray array];
    if (variableWindowSize) {
        ITBetaAssert((int)size.width > 0, @"Invalid size");
        const int height = [self adjustHeightForStatusBar:size.height];
        ITBetaAssert(height > 0, @"Invalid size");
        [_windowSizes removeAllObjects];
        NSString *setSizeCommand = [NSString stringWithFormat:@"refresh-client -C %d,%d",
                                    (int)size.width, height];
        [commands addObject:[gateway_ dictionaryForCommand:setSizeCommand
                                            responseTarget:nil
                                          responseSelector:nil
                                            responseObject:nil
                                                     flags:kTmuxGatewayCommandShouldTolerateErrors]];
    }
    [commands addObject:[gateway_ dictionaryForCommand:command
                                        responseTarget:self
                                      responseSelector:@selector(newWindowWithAffinityCreated:affinityWindowAndCompletion:)
                                        responseObject:[iTermTriple tripleWithObject:windowIdString
                                                                           andObject:[completion copy]
                                                                              object:index]
                                                 flags:kTmuxGatewayCommandShouldTolerateErrors]];
    [gateway_ sendCommandList:commands];
}

- (void)movePane:(int)srcPane
        intoPane:(int)destPane
      isVertical:(BOOL)splitVertical
          before:(BOOL)addBefore
{
    [gateway_ sendCommand:[NSString stringWithFormat:@"move-pane -s \"%%%d\" -t \"%%%d\" %@%@",
                           srcPane, destPane, splitVertical ? @"-h" : @"-v",
                           addBefore ? @" -b" : @""]
           responseTarget:nil
         responseSelector:nil];
}

- (void)killWindowPane:(int)windowPane
{
    [gateway_ sendCommand:[NSString stringWithFormat:@"kill-pane -t \"%%%d\"", windowPane]
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandOfferToDetachIfLaggyDuplicate | kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)unlinkWindowWithId:(int)windowId {
    [gateway_ sendCommand:[NSString stringWithFormat:@"unlink-window -k -t @%d", windowId]
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

// Returns a quoted argument for a command that sets a name or title to exactly `name`.
- (NSString *)quotedNameArgument:(NSString *)name {
    // tmux 2.7 began expanding formats in names. If the version is not known assume it does, since
    // a doubled # is harmless but running a command is not. Versions before 2.4 do not report their
    // version, and neither do some later ones, so a minimum below 2.4 is only a lower bound.
    const BOOL versionIsKnown = [self versionAtLeastDecimalNumberWithString:@"2.4"];
    const BOOL expandsFormats = (!versionIsKnown ||
                                 [self versionAtLeastDecimalNumberWithString:@"2.7"]);
    NSString *literal = expandsFormats ? [name stringByEscapingTmuxFormats] : name;
    return [NSString stringWithFormat:@"'%@'", [literal stringByEscapingForTmuxSingleQuotes] ?: @""];
}

- (void)setWindowTitleOverride:(NSString *)title
                        window:(int)windowId {
    [self renameWindowWithId:windowId inSessionNumber:nil toName:title];
    [self savePerTabSettings];
}

- (void)renameWindowWithId:(int)windowId
           inSessionNumber:(NSNumber *)sessionNumber
                    toName:(NSString *)newName {
    NSString *theCommand;
    if (sessionNumber) {
        theCommand = [NSString stringWithFormat:@"rename-window -t \"$%d:@%d\" %@",
                      sessionNumber.intValue,
                      windowId,
                      [self quotedNameArgument:newName]];
    } else {
        theCommand = [NSString stringWithFormat:@"rename-window -t @%d %@", windowId, [self quotedNameArgument:newName]];
    }
    [gateway_ sendCommand:theCommand
           responseTarget:nil
         responseSelector:nil];
}

- (BOOL)canRenamePane {
    NSDecimalNumber *version2_6 = [NSDecimalNumber decimalNumberWithString:@"2.6"];
    if ([gateway_.minimumServerVersion compare:version2_6] == NSOrderedAscending) {
        return NO;
    }
    return YES;
}

- (void)renamePane:(int)windowPane toTitle:(NSString *)newTitle {
    if (![self canRenamePane]) {
        return;
    }
    NSString *theCommand = [NSString stringWithFormat:@"select-pane -t %%%d -T %@",
                            windowPane, [self quotedNameArgument:newTitle]];
    [gateway_ sendCommand:theCommand
           responseTarget:nil
         responseSelector:nil];
}

- (void)setHotkeyForWindowPane:(int)windowPane to:(NSDictionary *)dict {
    _hotkeys[@(windowPane)] = dict;

    // First get a list of existing panes so we can avoid setting hotkeys for any nonexistent panes. Keeps the string from getting too long.
    NSString *getPaneIDsCommand = [NSString stringWithFormat:@"list-panes -s -t $%d -F \"#{pane_id}\"", sessionId_];
    [gateway_ sendCommand:getPaneIDsCommand
           responseTarget:self
         responseSelector:@selector(getPaneIDsResponseAndSetHotkeys:)
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)setTabColorString:(NSString *)colorString forWindowPane:(int)windowPane {
    if ([_tabColors[@(windowPane)] isEqualToString:colorString]) {
        return;
    }
    _tabColors[@(windowPane)] = colorString;

    // First get a list of existing panes so we can avoid setting tab colors for any nonexistent panes. Keeps the string from getting too long.
    NSString *getPaneIDsCommand = [NSString stringWithFormat:@"list-panes -s -t $%d -F \"#{pane_id}\"", sessionId_];
    [gateway_ sendCommand:getPaneIDsCommand
           responseTarget:self
         responseSelector:@selector(getPaneIDsResponseAndSetTabColors:)
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}


- (void)getPaneIDsResponseAndSetHotkeys:(NSString *)response {
    [_paneIDs removeAllObjects];
    for (NSString *pane in [response componentsSeparatedByString:@"\n"]) {
        if (pane.length) {
            [_paneIDs addObject:@([[pane substringFromIndex:1] intValue])];
        }
    }
    [self sendCommandToSetHotkeys];
}

- (void)getPaneIDsResponseAndSetTabColors:(NSString *)response {
    [_paneIDs removeAllObjects];
    for (NSString *pane in [response componentsSeparatedByString:@"\n"]) {
        if (pane.length) {
            [_paneIDs addObject:@([[pane substringFromIndex:1] intValue])];
        }
    }
    [self sendCommandToSetTabColors];
}

- (NSString *)encodedString:(NSString *)string prefix:(NSString *)prefix {
    return [prefix stringByAppendingString:[[string dataUsingEncoding:NSUTF8StringEncoding] it_hexEncoded]];
}

- (NSString *)decodedString:(NSString *)string optionalPrefix:(NSString *)prefix {
    if (![string hasPrefix:prefix]) {
        return string;
    }
    return [[NSString alloc] initWithData:[[string substringFromIndex:prefix.length] dataFromHexValues]
                                 encoding:NSUTF8StringEncoding];
}

- (void)sendCommandToSetHotkeys {
    NSString *hexEncoded = [self encodedString:[self.hotkeysString stringByEscapingQuotes]
                                        prefix:iTermTmuxControllerEncodingPrefixHotkeys];
    NSString *command = [NSString stringWithFormat:@"set -t $%d @hotkeys \"%@\"",
                         sessionId_, hexEncoded];
    [gateway_ sendCommand:command
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)sendCommandToSetTabColors {

    NSString *command = [NSString stringWithFormat:@"set -t $%d @tab_colors \"%@\"",
                         sessionId_, [self encodedString:[self.tabColorsString stringByEscapingQuotes]
                                                  prefix:iTermTmuxControllerEncodingPrefixTabColors]];
    [gateway_ sendCommand:command
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (NSDictionary *)hotkeyForWindowPane:(int)windowPane {
    return _hotkeys[@(windowPane)];
}

- (NSString *)tabColorStringForWindowPane:(int)windowPane {
    return _tabColors[@(windowPane)];
}

- (void)killWindow:(int)window {
    _killedWindow = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermTmuxControllerWillKillWindow object:@(window)];
    [gateway_ sendCommand:[NSString stringWithFormat:@"kill-window -t @%d", window]
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandOfferToDetachIfLaggyDuplicate | kTmuxGatewayCommandShouldTolerateErrors];
}

- (NSString *)breakPaneWindowPaneFlag {
    NSDecimalNumber *version2_1 = [NSDecimalNumber decimalNumberWithString:@"2.1"];

    if ([gateway_.maximumServerVersion compare:version2_1] == NSOrderedAscending) {
        // 2.0 and earlier versions take -t for the window pane
        return @"-t";
    }
    if ([gateway_.minimumServerVersion compare:version2_1] != NSOrderedAscending) {
        // 2.1+ takes -s for the window pane
        return @"-s";
    }

    // You shouldn't get here.
    return @"-s";
}

- (void)breakOutWindowPane:(int)windowPane toPoint:(NSPoint)screenPoint
{
    [windowPositions_ setObject:[NSValue valueWithPoint:screenPoint]
                         forKey:[NSNumber numberWithInt:windowPane]];
    [self breakOutWindowPane:windowPane toTabAside:iTermTmuxControllerPhonyAffinity];
}

- (void)breakOutWindowPane:(int)windowPane toTabAside:(NSString *)sibling
{
    [gateway_ sendCommand:[NSString stringWithFormat:@"break-pane -P -F \"#{window_id}\" %@ \"%%%d\"",
                           [self breakPaneWindowPaneFlag], windowPane]
           responseTarget:self
         responseSelector:@selector(windowPaneBrokeOutWithWindowId:setAffinityTo:)
           responseObject:sibling
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)windowPaneBrokeOutWithWindowId:(NSString *)windowId
                         setAffinityTo:(NSString *)windowGuid
{
    if ([windowId hasPrefix:@"@"]) {
        windowId = [windowId substringFromIndex:1];
        if ([windowGuid isEqualToString:iTermTmuxControllerPhonyAffinity]) {
            _pendingWindows[@(windowId.intValue)] = [iTermTmuxPendingWindow trivialInstance];
        } else {
            [affinities_ setValue:windowGuid equalToValue:windowId];
        }
    }
}

- (BOOL)windowIsHidden:(int)windowId {
    return [hiddenWindows_ containsObject:@(windowId)];
}

- (void)hideWindow:(int)windowId {
    [self hideWindows:@[ @(windowId) ] andCloseTabs:YES];
}

- (NSString *)terminalGUIDForWindowID:(int)wid {
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        for (PTYTab *tab in term.tabs) {
            if (tab.isTmuxTab && tab.tmuxController == self && tab.tmuxWindow == wid) {
                return term.terminalGuid;
            }
        }
    }
    return nil;
}

- (void)setWindowID:(int)wid buriedFromTerminalGUID:(NSString *)terminalGUID tabIndex:(int)tabIndex {
    DLog(@"set %@ = %@", @(wid), terminalGUID);
    NSMutableArray<iTermTuple<NSNumber *, NSNumber *> *> *wids = _buriedWindows[terminalGUID];
    if (!wids) {
        wids = [NSMutableArray array];
        _buriedWindows[terminalGUID] = wids;
    }
    if (![wids it_objectPassingTest:^BOOL(iTermTuple<NSNumber *,NSNumber *> *element, NSUInteger index, BOOL *stop) {
        return [element.firstObject isEqual:@(wid)];
    }]) {
        [wids addObject:[iTermTuple tupleWithObject:@(wid) andObject:@(tabIndex)]];
    }
}

- (int)tabIndexOfWindowID:(int)wid {
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        int i = 0;
        for (PTYTab *tab in term.tabs) {
            if (tab.isTmuxTab && tab.tmuxController == self && tab.tmuxWindow == wid) {
                return i;
            }
            i += 1;
        }
    }
    return -1;
}

- (void)hideWindows:(NSArray<NSNumber *> *)windowIDs andCloseTabs:(BOOL)closeTabs {
    DLog(@"hideWindow: Add these window IDs to hidden: %@", windowIDs);
    if (closeTabs) {
        DLog(@"burying window IDs %@", [[windowIDs mapWithBlock:^id(NSNumber *anObject) {
            return [anObject description];
        }] componentsJoinedByString:@", "]);
        // Update _buriedWindows
        [windowIDs enumerateObjectsUsingBlock:^(NSNumber * _Nonnull wid, NSUInteger idx, BOOL * _Nonnull stop) {
            NSString *terminalGUID = [self terminalGUIDForWindowID:wid.intValue];
            if (!terminalGUID) {
                return;
            }
            [self setWindowID:wid.intValue buriedFromTerminalGUID:terminalGUID tabIndex:[self tabIndexOfWindowID:wid.intValue]];
        }];
    }
    [hiddenWindows_ addObjectsFromArray:windowIDs];
    [self saveHiddenWindows];
    if (closeTabs) {
        for (NSNumber *widNumber in windowIDs) {
            const int windowId = widNumber.intValue;
            PTYTab *theTab = [self window:windowId];
            if (theTab) {
                [[theTab realParentWindow] closeTab:theTab soft:YES];
            }
        }
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerDidChangeHiddenWindows object:self];
}

- (void)openWindowWithId:(int)windowId
              affinities:(NSArray *)affinities
             intentional:(BOOL)intentional
                 profile:(Profile *)profile {
    if (!_versionKnown) {
        // Opening a window captures its panes, and the parser only handles a capture safely once
        // didGuessVersion has told it what the server is (see VT100TmuxParser). A %window-add
        // cannot arrive this early because notifications are not accepted until the initial
        // windows open, but the tmux dashboard, the API and buried-session restoration can all
        // ask for a window before then.
        DLog(@"Defer opening window %d until the version is known", windowId);
        __weak __typeof(self) weakSelf = self;
        [_windowOpensAwaitingVersion addObject:^{
            [weakSelf openWindowWithId:windowId
                            affinities:affinities
                           intentional:intentional
                               profile:profile];
        }];
        return;
    }
    if (intentional) {
        DLog(@"open intentional: Remove this window ID from hidden: %d", windowId);
        if (!_pendingWindows[@(windowId)]) {
            // This indicates that the window's opening is originated by the app (it is not
            // "anonymous"), as opposed to running `tmux new-window` at the command line.
            DLog(@"Force intentional");
            _pendingWindows[@(windowId)] = [iTermTmuxPendingWindow trivialInstance];
        }
        [hiddenWindows_ removeObject:[NSNumber numberWithInt:windowId]];
        [self saveHiddenWindows];
        [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerDidChangeHiddenWindows object:self];
    }
    __block NSNumber *tabIndex = _pendingWindows[@(windowId)].index;
    [_buriedWindows enumerateKeysAndObjectsUsingBlock:^(NSString * _Nonnull terminalGUID, NSMutableArray<iTermTuple<NSNumber *, NSNumber *> *> * _Nonnull tuples, BOOL * _Nonnull stop) {
        const NSInteger i = [tuples indexOfObjectPassingTest:^BOOL(iTermTuple<NSNumber *,NSNumber *> * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            return [obj.firstObject isEqual:@(windowId)];
        }];
        if (i != NSNotFound) {
            tabIndex = tuples[i].secondObject;
            [tuples removeObjectAtIndex:i];
            DLog(@"Add affinities for terminal %@: %@", terminalGUID, [[tuples mapWithBlock:^id(iTermTuple *anObject) {
                return anObject.description;
            }] componentsJoinedByString:@", "]);
            [affinities_ setValue:[@(windowId) stringValue] equalToValue:terminalGUID];
        }
    }];
    // Get the window's basic info to prep the creation of a TmuxWindowOpener.
    [_droppedOutputTracker windowWillAwaitLayout:windowId];
    [gateway_ sendCommand:[NSString stringWithFormat:@"display -p -F %@ -t @%d",
                           [self listWindowsDetailedFormat], windowId]
           responseTarget:self
         responseSelector:@selector(listedWindowsToOpenOne:forWindowIdAndAffinities:)
           responseObject:@[ @(windowId), affinities, profile, tabIndex ?: @-1 ]
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)openWindowWithId:(int)windowId
             intentional:(BOOL)intentional
                 profile:(Profile *)profile {
    [self openWindowWithId:windowId
                affinities:@[]
               intentional:intentional
                   profile:profile];
}

- (void)linkWindowId:(int)windowId
     inSessionNumber:(int)sessionNumber
     toSessionNumber:(int)targetSessionNumber {
    [gateway_ sendCommand:[NSString stringWithFormat:@"link-window -s \"$%d:@%d\" -t \"$%d:+\"",
                           sessionNumber, windowId, targetSessionNumber]
           responseTarget:nil
         responseSelector:nil];
}

- (void)moveWindowId:(int)windowId
     inSessionNumber:(int)sessionNumber
     toSessionNumber:(int)targetSessionNumber {
    [gateway_ sendCommand:[NSString stringWithFormat:@"move-window -s \"$%d:@%d\" -t \"$%d:+\"",
                           sessionNumber, windowId, targetSessionNumber]
           responseTarget:nil
         responseSelector:nil];
}

// Find a position for any key in panes and remove all entries with keys in panes.
// windowPositions_ is used for setting the origin of a pane after moving it into a window, which
// is rarely done. This falls back to the recorded window origin if one is present.
- (NSValue *)positionForWindowWithPanes:(NSArray *)panes
                               windowID:(int)windowID {
    NSValue *pos = nil;
    for (NSNumber *n in panes) {
        pos = [windowPositions_ objectForKey:n];
        if (pos) {
            break;
        }
    }
    [windowPositions_ removeObjectsForKeys:panes];
    if ([iTermAdvancedSettingsModel disableTmuxWindowPositionRestoration]) {
        return nil;
    }
    return pos ?: origins_[@(windowID)];
}

- (void)renameSessionNumber:(int)sessionNumber
                         to:(NSString *)newName {
    NSString *renameCommand = [NSString stringWithFormat:@"rename-session -t \"$%d\" %@",
                               sessionNumber,
                               [self quotedNameArgument:newName]];
    [gateway_ sendCommand:renameCommand responseTarget:nil responseSelector:nil];
}

- (void)killSessionNumber:(int)sessionNumber {
    NSString *killCommand = [NSString stringWithFormat:@"kill-session -t \"$%d\"", sessionNumber];
    [gateway_ sendCommand:killCommand
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandOfferToDetachIfLaggyDuplicate | kTmuxGatewayCommandShouldTolerateErrors];
    [self listSessions];
}

- (void)addSessionWithName:(NSString *)sessionName
{
    NSString *attachCommand = [NSString stringWithFormat:@"new-session -s %@",
                               [self quotedNameArgument:sessionName]];
    [gateway_ sendCommand:attachCommand
           responseTarget:nil
         responseSelector:nil];
    [self listSessions];
}

- (void)attachToSessionWithNumber:(int)sessionNumber {
    NSString *attachCommand = [NSString stringWithFormat:@"attach-session -t \"$%d\"", sessionNumber];
    [gateway_ sendCommand:attachCommand
           responseTarget:nil
         responseSelector:nil];
}

- (void)listWindowsInSessionNumber:(int)sessionNumber
                            target:(id)target
                          selector:(SEL)selector
                            object:(id)object {
    if (detached_ || !object) {
        // This can happen if you're not attached to a session.
        return;
    }
    NSString *listWindowsCommand = [NSString stringWithFormat:@"list-windows -F %@ -t \"$%d\"",
                                    [self listWindowsDetailedFormat], sessionNumber];
    NSArray *userInfo = @[listWindowsCommand,
                          object,
                          target,
                          NSStringFromSelector(selector) ];
    if ([_listWindowsQueue containsObject:userInfo]) {
        // Already have this queued up.
        return;
    }
    // Wait a few seconds. We always get a windows-close notification when the last window in
    // a window closes. To avoid spamming the command line with list-windows, we wait a bit to see
    // if there is an exit notification coming down the pipe.
    const CGFloat kListWindowsDelay = 1.5;
    [NSTimer scheduledTimerWithTimeInterval:kListWindowsDelay
                                     target:self
                                   selector:@selector(listWindowsTimerFired:)
                                   userInfo:userInfo
                                    repeats:NO];
}

- (void)listWindowsTimerFired:(NSTimer *)timer {
    if (detached_) {
        return;
    }
    NSArray *array = [timer userInfo];
    NSString *command = array[0];
    id object = array[1];
    id target = array[2];
    NSString *selector = array[3];

    [_listWindowsQueue removeObject:timer.userInfo];

    [gateway_ sendCommand:command
           responseTarget:self
         responseSelector:@selector(didListWindows:userData:)
           responseObject:@[object, selector, target]
                    flags:kTmuxGatewayCommandShouldTolerateErrors];  // Tolerates errors because the session may have been detached by the time we get the notification or the timer fires.
}

- (void)saveHiddenWindows
{
    NSString *hidden = [[hiddenWindows_ allObjects] componentsJoinedByString:@","];
    DLog(@"Save hidden windows: %@", hidden);
    NSString *command = [NSString stringWithFormat:
                         @"set -t $%d @hidden \"%@\"",
                         sessionId_,
                         [self encodedString:hidden
                                      prefix:iTermTmuxControllerEncodingPrefixHidden]];
    [gateway_ sendCommand:command
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)saveWindowOrigins
{
    if (haveOutstandingSaveWindowOrigins_) {
        windowOriginsDirty_ = YES;
        return;
    }
    windowOriginsDirty_ = NO;
    if (pendingWindowOpens_.count) {
        return;
    }
    [self saveAffinities];  // Make sure the equivalence classes are up to date.
    NSMutableArray *maps = [NSMutableArray array];
    for (NSSet *c in [affinities_ classes]) {
        // temp will hold an array of tmux window IDs as strings, excluding
        // placeholders and pty guids.
        NSMutableArray *temp = [NSMutableArray array];
        PTYTab *tab = nil;
        for (NSString *wid in c) {
            if (![wid hasPrefix:@"pty-"] && ![wid hasSuffix:@"_ph"]) {
                if (!tab) {
                    tab = [self window:[wid intValue]];
                }
                [temp addObject:wid];
            }
        }
        NSString *windowIds = [temp componentsJoinedByString:@","];
        if (tab) {
            NSWindowController<iTermWindowController> * term = [tab realParentWindow];
            NSPoint origin = [[term window] frame].origin;
            [maps addObject:[NSString stringWithFormat:@"%@:%d,%d", windowIds,
                (int)origin.x, (int)origin.y]];
        }
    }
    NSString *enc = [maps componentsJoinedByString:@" "];
    DLog(@"Save window origins to %@ called from %@", enc, [NSThread callStackSymbols]);
    NSString *command = [NSString stringWithFormat:@"set -t $%d @origins \"%@\"",
                         sessionId_,
                         [self encodedString:[enc stringByEscapingQuotes]
                                      prefix:iTermTmuxControllerEncodingPrefixOrigins]];
    if (!lastOrigins_ || ![command isEqualToString:lastOrigins_]) {
        lastOrigins_ = [command copy];
        haveOutstandingSaveWindowOrigins_ = YES;
        [gateway_ sendCommand:command
               responseTarget:self
             responseSelector:@selector(saveWindowOriginsResponse:)];
    }
    [self getOriginsResponse:[self encodedString:[enc stringByEscapingQuotes]
                                          prefix:iTermTmuxControllerEncodingPrefixOrigins]];
}

- (void)saveWindowOriginsResponse:(NSString *)response
{
    haveOutstandingSaveWindowOrigins_ = NO;
    if (windowOriginsDirty_) {
        [self saveWindowOrigins];
    }
}

- (NSString *)windowOptionsForTerminal:(PseudoTerminal *)term {
    if (term.anyFullScreen) {
        return [NSString stringWithFormat:@"%@=%@",
                kTmuxWindowOpenerWindowOptionStyle, kTmuxWindowOpenerWindowOptionStyleValueFullScreen];
    } else {
        return @"";
    }
}

- (void)saveAffinities {
    if (pendingWindowOpens_.count) {
        return;
    }
    [self savePerWindowSettings];
    [self savePerTabSettings];
    [self saveTabGroups];
    iTermController *cont = [iTermController sharedInstance];
    NSArray *terminals = [cont terminals];
    NSMutableArray *affinities = [NSMutableArray array];
    for (PseudoTerminal *term in terminals) {
        NSMutableArray *siblings = [NSMutableArray array];
        for (PTYTab *aTab in [term tabs]) {
            if ([aTab isTmuxTab] && [aTab tmuxController] == self) {
                NSString *n = [NSString stringWithFormat:@"%d", (int) [aTab tmuxWindow]];
                [siblings addObject:n];
            }
        }
        for (iTermTuple<NSNumber *, NSNumber *> *tuple in _buriedWindows[term.terminalGuid]) {
            DLog(@"add %@ as affinity sibling of %@", tuple, term.terminalGuid);
            [siblings addObject:[tuple.firstObject stringValue]];
        }
        if ([term terminalGuid]) {
            [siblings addObject:[term terminalGuid]];
        }
        if (siblings.count > 0) {
            NSString *value = [NSString stringWithFormat:@"%@;%@",
                               [siblings componentsJoinedByString:@","],
                               [self windowOptionsForTerminal:term]];
            [affinities addObject:value];
        }
    }
    // Update affinities if any have changed.
    NSString *arg = [affinities componentsJoinedByString:@" "];
    DLog(@"Save affinities: %@", arg);
    NSString *command = [NSString stringWithFormat:@"set -t $%d @affinities \"%@\"",
                         sessionId_, [self encodedString:[arg stringByEscapingQuotes]
                                                  prefix:iTermTmuxControllerEncodingPrefixAffinities]];
    // lastSaveAffinityCommand_ is nil before the first save. -isEqualToString: is declared nonnull and
    // returns NO for nil.
    if (lastSaveAffinityCommand_ && [command isEqualToString:lastSaveAffinityCommand_]) {
        return;
    }
    [self setAffinitiesFromString:arg];
    lastSaveAffinityCommand_ = command;
    [gateway_ sendCommand:command responseTarget:nil responseSelector:nil];

    [self saveBuriedIndexes];
}

- (void)saveBuriedIndexes {
    NSString *arg = [[_buriedWindows.allKeys mapWithBlock:^id(NSString *terminalGUID) {
        NSString *rhs = [[_buriedWindows[terminalGUID] mapWithBlock:^id(iTermTuple<NSNumber *,NSNumber *> *tuple) {
            return [NSString stringWithFormat:@"%@=%@", tuple.firstObject, tuple.secondObject];
        }] componentsJoinedByString:@","];
        return [NSString stringWithFormat:@"%@:%@", terminalGUID, rhs];
    }] componentsJoinedByString:@" "];
    DLog(@"save buried indexes: %@", arg);

    NSString *command = [NSString stringWithFormat:@"set -t $%d @buried_indexes \"%@\"",
                         sessionId_, [self encodedString:[arg stringByEscapingQuotes]
                                                  prefix:iTermTmuxControllerEncodingPrefixBuriedIndexes]];
    // _lastSaveBuriedIndexesCommand is nil before the first save. -isEqualToString: is declared nonnull and
    // returns NO for nil.
    if (_lastSaveBuriedIndexesCommand && [command isEqualToString:_lastSaveBuriedIndexesCommand]) {
        return;
    }
    _lastSaveBuriedIndexesCommand = command;
    [gateway_ sendCommand:command responseTarget:nil responseSelector:nil];
}

// Windows without a tab (hidden, buried, or parked) keep their saved settings. An open tab's
// setting replaces its window's.
- (NSDictionary<NSString *, NSString *> *)mergedPerTabSettingsForTabs:(NSArray<PTYTab *> *)tabs {
    NSMutableDictionary<NSString *, NSString *> *settings =
        [_perTabSettings mutableCopy] ?: [NSMutableDictionary dictionary];
    for (PTYTab *tab in tabs) {
        // Another session's tabs can share a window with this one's, and their window ids
        // collide with this session's.
        if (!tab.isTmuxTab ||
            tab.tmuxController != self ||
            [_closedWindowIDs containsObject:@(tab.tmuxWindow)]) {
            continue;
        }
        settings[[@(tab.tmuxWindow) stringValue]] = [tab tmuxPerTabSetting];
    }
    return settings;
}

- (NSString *)encodedPerTabSettings:(NSDictionary<NSString *, NSString *> *)settings {
    NSArray<NSString *> *windowIDs = [settings.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *lhs, NSString *rhs) {
        return [@(lhs.intValue) compare:@(rhs.intValue)];
    }];
    return [[windowIDs mapWithBlock:^id(NSString *windowID) {
        return [NSString stringWithFormat:@"%@:%@", windowID, settings[windowID]];
    }] componentsJoinedByString:@";"];
}

- (NSString *)perTabSettingsForTabs:(NSArray<PTYTab *> *)tabs {
    return [self encodedPerTabSettings:[self mergedPerTabSettingsForTabs:tabs]];
}

// Every tab in every window. Callers pick out this controller's.
- (NSArray<PTYTab *> *)allTabs {
    NSMutableArray<PTYTab *> *tabs = [NSMutableArray array];
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        [tabs addObjectsFromArray:term.tabs];
    }
    return tabs;
}

- (void)savePerTabSettings {
    // Until the session's settings have been read, saving would erase those of windows without
    // a tab. Likewise while tabs close on detach or session change.
    if (detached_ || _detaching || !_perTabSettingsLoaded) {
        return;
    }
    _perTabSettings = [[self mergedPerTabSettingsForTabs:[self allTabs]] copy];
    NSString *arg = [self encodedPerTabSettings:_perTabSettings];
    DLog(@"Save per-tab settings: %@", arg);
    NSString *command = [NSString stringWithFormat:@"set -t $%d @per_tab_settings \"%@\"",
                         sessionId_,
                         [self encodedString:arg prefix:iTermTmuxControllerEncodingPrefixPerTabSettings]];
    // _lastSavePerTabSettingsCommand is nil before the first save. -isEqualToString: is declared nonnull and
    // returns NO for nil.
    if (_lastSavePerTabSettingsCommand && [command isEqualToString:_lastSavePerTabSettingsCommand]) {
        return;
    }
    _lastSavePerTabSettingsCommand = command;
    [gateway_ sendCommand:command responseTarget:nil responseSelector:nil];
}

- (void)getPerTabSettingsResponse:(NSString *)result {
    [self setPerTabSettingsFromString:[self decodedString:result optionalPrefix:iTermTmuxControllerEncodingPrefixPerTabSettings]];
    _perTabSettingsLoaded = YES;
}

- (void)saveTabGroups {
    // Until the initial windows have opened and had their groups restored, saving would erase
    // the groups of windows that don't have tabs yet. Likewise while tabs close on detach or
    // session change, and before a newly attached session's groups have been read.
    if (detached_ || _detaching || !_tabGroupsLoaded || !_haveOpenedInitialWindows || pendingWindowOpens_.count) {
        return;
    }
    // Windows without a tab (hidden, buried, parked, or on their way to opening) keep their
    // entries. An entry goes away only when its tab leaves the group or its window closes.
    NSMutableDictionary<NSNumber *, iTermTmuxTabGroupMembership *> *tabGroups =
        [_tabGroups mutableCopy] ?: [NSMutableDictionary dictionary];
    // group ID -> a live member's membership, which carries the group's current definition.
    NSMutableDictionary<NSString *, iTermTmuxTabGroupMembership *> *liveDefinitions = [NSMutableDictionary dictionary];
    // Same idea for nesting: sub-group ID -> parent definition, and parent ID -> a live
    // definition of the parent from any tab that carries it.
    NSMutableDictionary<NSString *, iTermTmuxTabGroupMembership *> *parents =
        [_tabGroupParents mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, iTermTmuxTabGroupMembership *> *liveParentDefinitions = [NSMutableDictionary dictionary];
    for (PTYTab *tab in [self allTabs]) {
        if (!tab.isTmuxTab ||
            tab.tmuxController != self ||
            [_closedWindowIDs containsObject:@(tab.tmuxWindow)]) {
            continue;
        }
        if (tab.tabGroupID.length == 0) {
            [tabGroups removeObjectForKey:@(tab.tmuxWindow)];
            continue;
        }
        iTermTmuxTabGroupMembership *membership =
            [[iTermTmuxTabGroupMembership alloc] initWithGroupID:tab.tabGroupID
                                                            name:tab.tabGroupName
                                                           color:tab.tabGroupColor
                                                       collapsed:tab.tabGroupCollapsed];
        tabGroups[@(tab.tmuxWindow)] = membership;
        liveDefinitions[tab.tabGroupID] = membership;
        NSString *parentID = tab.nestedTabGroupParentID;
        if (parentID) {
            iTermTmuxTabGroupMembership *parent =
                [[iTermTmuxTabGroupMembership alloc] initWithGroupID:parentID
                                                                name:tab.tabGroupParentName
                                                               color:tab.tabGroupParentColor
                                                           collapsed:tab.tabGroupParentCollapsed];
            parents[tab.tabGroupID] = parent;
            liveParentDefinitions[parentID] = parent;
        } else {
            [parents removeObjectForKey:tab.tabGroupID];
        }
    }
    for (NSString *subgroupID in parents.allKeys) {
        NSString *parentID = parents[subgroupID].groupID;
        iTermTmuxTabGroupMembership *live = liveDefinitions[parentID] ?: liveParentDefinitions[parentID];
        if (live) {
            parents[subgroupID] = live;
        }
    }
    // A tab-less window's entry holds its group's definition as of when it lost its tab. Bring it
    // up to date so a rename, recolor, or collapse made since then isn't lost.
    for (NSNumber *windowID in tabGroups.allKeys) {
        iTermTmuxTabGroupMembership *live = liveDefinitions[tabGroups[windowID].groupID];
        if (live) {
            tabGroups[windowID] = live;
        }
    }
    _tabGroups = [tabGroups copy];
    [self saveTabGroupParents:parents];

    NSString *arg = [iTermTmuxTabGroups encodedStringForMemberships:_tabGroups];
    DLog(@"Save tab groups: %@", arg);
    NSString *command = [NSString stringWithFormat:@"set -t $%d @tab_groups \"%@\"",
                         sessionId_,
                         [self encodedString:arg prefix:iTermTmuxControllerEncodingPrefixTabGroups]];
    // _lastSaveTabGroupsCommand is nil before the first save. -isEqualToString: is declared nonnull and
    // returns NO for nil.
    if (_lastSaveTabGroupsCommand && [command isEqualToString:_lastSaveTabGroupsCommand]) {
        return;
    }
    _lastSaveTabGroupsCommand = command;
    [gateway_ sendCommand:command responseTarget:nil responseSelector:nil];
}

- (void)saveTabGroupParents:(NSDictionary<NSString *, iTermTmuxTabGroupMembership *> *)parents {
    _tabGroupParents = [iTermTmuxTabGroups parentsByPruning:parents toGroupsOfMemberships:_tabGroups];
    NSString *arg = [iTermTmuxTabGroups encodedStringForParents:_tabGroupParents];
    DLog(@"Save tab group parents: %@", arg);
    NSString *command = [NSString stringWithFormat:@"set -t $%d @tab_group_parents \"%@\"",
                         sessionId_,
                         [self encodedString:arg prefix:iTermTmuxControllerEncodingPrefixTabGroupParents]];
    // _lastSaveTabGroupParentsCommand is nil before the first save. -isEqualToString: is declared nonnull and
    // returns NO for nil.
    if (_lastSaveTabGroupParentsCommand && [command isEqualToString:_lastSaveTabGroupParentsCommand]) {
        return;
    }
    _lastSaveTabGroupParentsCommand = command;
    [gateway_ sendCommand:command responseTarget:nil responseSelector:nil];
}

- (void)getTabGroupParentsResponse:(NSString *)result {
    NSString *decoded = [self decodedString:result optionalPrefix:iTermTmuxControllerEncodingPrefixTabGroupParents];
    DLog(@"Load tab group parents: %@", decoded);
    NSDictionary<NSString *, iTermTmuxTabGroupMembership *> *saved =
        [iTermTmuxTabGroups parentsByPruning:[iTermTmuxTabGroups parentsFromEncodedString:decoded ?: @""]
                       toGroupsOfMemberships:_tabGroups];
    // @tab_groups was fetched just before this in the same command list.
    NSDictionary<NSString *, iTermTmuxTabGroupMembership *> *confined =
        [iTermTmuxTabGroups parentsByConfiningEachParentToOneWindow:saved
                                                        memberships:_tabGroups
                                                          windowKey:^NSString *(NSNumber *windowID) {
            return [self tabGroupWindowKeyForWindowID:windowID];
        }];
    _tabGroupParents = [iTermTmuxTabGroups parentsByAdoptingDefinitions:confined fromMemberships:_tabGroups];
}

- (void)tmuxWindowDidAdd:(int)windowID {
    [_closedWindowIDs removeObject:@(windowID)];
}

- (void)tmuxWindowDidClose:(int)windowID {
    if (!_closedWindowIDs) {
        _closedWindowIDs = [NSMutableSet set];
    }
    [_closedWindowIDs addObject:@(windowID)];
    NSString *windowIDString = [@(windowID) stringValue];
    if (_perTabSettings[windowIDString]) {
        DLog(@"Forget per-tab setting of closed window %d", windowID);
        NSMutableDictionary<NSString *, NSString *> *perTabSettings = [_perTabSettings mutableCopy];
        [perTabSettings removeObjectForKey:windowIDString];
        _perTabSettings = [perTabSettings copy];
        [self savePerTabSettings];
    }
    if (_tabGroups[@(windowID)]) {
        DLog(@"Forget tab group of closed window %d", windowID);
        NSMutableDictionary<NSNumber *, iTermTmuxTabGroupMembership *> *tabGroups = [_tabGroups mutableCopy];
        [tabGroups removeObjectForKey:@(windowID)];
        _tabGroups = [tabGroups copy];
        [self saveTabGroups];
    }
}

- (void)getTabGroupsResponse:(NSString *)result {
    NSString *decoded = [self decodedString:result optionalPrefix:iTermTmuxControllerEncodingPrefixTabGroups];
    DLog(@"Load tab groups: %@", decoded);
    NSDictionary<NSNumber *, iTermTmuxTabGroupMembership *> *saved =
        [iTermTmuxTabGroups membershipsFromEncodedString:decoded ?: @""];
    // Affinities were fetched earlier in the same command list. Tmux windows with the same
    // affinity class open in the same iTerm2 window.
    _tabGroups = [iTermTmuxTabGroups membershipsConfiningEachGroupToOneWindow:saved
                                                                    windowKey:^NSString *(NSNumber *windowID) {
        return [self tabGroupWindowKeyForWindowID:windowID];
    }];
    _tabGroupsLoaded = YES;
}

// Names the iTerm2 window a tmux window will open in, or nil if unknown. Affinities were fetched
// earlier in the same command list as the tab groups; tmux windows with the same affinity class
// open in the same iTerm2 window.
- (NSString *)tabGroupWindowKeyForWindowID:(NSNumber *)windowID {
    NSSet *siblings = [affinities_ valuesEqualTo:windowID.stringValue];
    if (siblings.count == 0) {
        return nil;
    }
    return [[siblings.allObjects sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","];
}

- (void)savePerWindowSettings {
    NSMutableArray<NSString *> *settings = [NSMutableArray array];
    iTermController *cont = [iTermController sharedInstance];
    NSArray *terminals = [cont terminals];
    for (PseudoTerminal *term in terminals) {
        NSString *setting = [term tmuxPerWindowSetting];
        if (setting) {
            [settings addObject:[NSString stringWithFormat:@"%@:%@", term.terminalGuid, setting]];
        }
    }

    NSString *arg = [settings componentsJoinedByString:@";"];
    DLog(@"Save per-window settings: %@", arg);
    NSString *command = [NSString stringWithFormat:@"set -t $%d @per_window_settings \"%@\"",
                         sessionId_,
                         [self encodedString:arg prefix:iTermTmuxControllerEncodingPrefixPerWindowSettings]];
    // _lastSavePerWindowSettingsCommand is nil before the first save. -isEqualToString: is declared nonnull and
    // returns NO for nil.
    if (_lastSavePerWindowSettingsCommand && [command isEqualToString:_lastSavePerWindowSettingsCommand]) {
        return;
    }
    _lastSavePerWindowSettingsCommand = command;
    [gateway_ sendCommand:command responseTarget:nil responseSelector:nil];
}

- (void)getPerWindowSettingsResponse:(NSString *)result {
    [self setPerWindowSettingsFromString:[self decodedString:result optionalPrefix:iTermTmuxControllerEncodingPrefixPerWindowSettings]];
}

- (PseudoTerminal *)terminalWithGuid:(NSString *)guid
{
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        if ([[term terminalGuid] isEqualToString:guid]) {
            return term;
        }
    }
    return nil;
}

- (PseudoTerminal *)windowWithAffinityForWindowId:(int)wid {
    for (NSString *n in [self savedAffinitiesForWindow:[NSString stringWithInt:wid]]) {
        if ([n hasPrefix:@"pty-"]) {
            PseudoTerminal *term = [self terminalWithGuid:n];
            if (term) {
                return term;
            }
        } else if ([n hasPrefix:@"-"]) {
            // Attach to window without a tmux tab; the window number is
            // -(n+1). It may not exist, which means to open a new window.
            int value = -[n intValue];
            value -= 1;  // Correct for -1 based index.
            return [[iTermController sharedInstance] terminalWithNumber:value];
        } else if (![n hasSuffix:@"_ph"]) {
            PTYTab *tab = [self window:[n intValue]];
            if (tab) {
                return [[iTermController sharedInstance] terminalWithTab:tab];
            }
        }
    }
    return nil;
}

- (void)changeWindow:(int)window tabTo:(PTYTab *)tab {
    _windowStates[@(window)].tab = tab;
}

- (void)listSessions
{
    [listSessionsTimer_ invalidate];
    listSessionsTimer_ = nil;
    NSString *listSessionsCommand = @"list-sessions -F \"#{session_id} #{session_name}\"";
    [gateway_ sendCommand:listSessionsCommand
           responseTarget:self
         responseSelector:@selector(listSessionsResponse:)];
}

- (NSString *)listWindowsDetailedFormat {
    NSArray<NSString *> *parts = @[
        @"#{session_name}",
        @"#{window_id}",
        @"#{window_name}",
        @"#{window_width}",
        @"#{window_height}",
        @"#{window_layout}",
        @"#{window_flags}",
        @"#{?window_active,1,0}"
    ];
    if ([self versionAtLeastDecimalNumberWithString:@"2.2"]) {
        parts = [parts arrayByAddingObject:@"#{window_visible_layout}"];
    }
    if ([self versionAtLeastDecimalNumberWithString:@"2.4"]) {
        // Keep in sync with -listWindowFields. #{pane-border-status} expands to the
        // option keyword only from 2.4 (formats gained option-name lookup then);
        // #{E:...} came later still. See issue 12925.
        parts = [parts arrayByAddingObject:@"#{pane-border-status}"];
    }
    if ([self versionAtLeastDecimalNumberWithString:@"3.2"]) {
        // Keep in sync with -listWindowFields. Workgroups in tmux need 3.2.
        parts = [parts arrayByAddingObject:[NSString stringWithFormat:@"#{%@}", [iTermTmuxWorkgroupAttacher parkedOptionName]]];
    }
    return [NSString stringWithFormat:@"\"%@\"", [parts componentsJoinedByString:@"\t"]];
}

- (NSString *)commandToListWindows {
    // pane-border-status is appended as a trailing positional field parsed by
    // -parseListWindowsResponseAndUpdateLayouts:. Its own value has no spaces, but
    // note the parse still depends on that method's regex tolerating an empty
    // window_flags field (background windows), or the trailing fields are dropped.
    // The authoritative cache is seeded from the tab-separated detailed format on
    // attach/reconnect; this path is a secondary refresh. See issue 12925.
    return [@"list-windows -F " stringByAppendingString:[self listWindowsLayoutFormat]];
}

// The -F argument for -commandToListWindows, quoted.
- (NSString *)listWindowsLayoutFormat {
    if ([self versionAtLeastDecimalNumberWithString:@"2.4"]) {
        return @"\"#{window_id} #{window_layout} #{window_flags} #{window_visible_layout} #{pane-border-status}\"";
    } else if ([self versionAtLeastDecimalNumberWithString:@"2.2"]) {
        return @"\"#{window_id} #{window_layout} #{window_flags} #{window_visible_layout}\"";
    } else {
        return @"\"#{window_id} #{window_layout} #{window_flags}\"";
    }
}

- (void)refreshLayoutOfWindow:(int)windowId {
    DLog(@"Refresh the layout of window %d", windowId);
    [gateway_ sendCommand:[NSString stringWithFormat:@"display -p -t @%d -F %@", windowId, [self listWindowsLayoutFormat]]
           responseTarget:self
         responseSelector:@selector(parseListWindowsResponseAndUpdateLayouts:)
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (NSString *)commandToListWindowsForSession:(int)session {
    return [[self commandToListWindows] stringByAppendingFormat:@" -t \"$%d\"", sessionId_];
}

- (void)swapPane:(int)pane1 withPane:(int)pane2 {
    if (detached_ || !gateway_) {
        // Windows can outlive a detach. There is no tmux to tell.
        DLog(@"Not swapping panes %%%d and %%%d because detached", pane1, pane2);
        return;
    }
    NSString *swapPaneCommand = [NSString stringWithFormat:@"swap-pane -s \"%%%d\" -t \"%%%d\"",
                                 pane1, pane2];

    // tmux refuses to swap a modal pane. A failed command in a list fails the rest of the list.
    NSArray *commands = @[ [gateway_ dictionaryForCommand:swapPaneCommand
                                           responseTarget:nil
                                         responseSelector:NULL
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors],
                           [gateway_ dictionaryForCommand:[self commandToListWindows]
                                           responseTarget:self
                                         responseSelector:@selector(parseListWindowsResponseAndUpdateLayouts:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors] ];
    [gateway_ sendCommandList:commands];
}

#pragma mark - Floating panes

// A relative move flag: -R/-L for columns, -D/-U for rows. tmux takes the count after the flag.
static NSString *iTermTmuxRelativeFlags(int columns, int rows, NSString *right, NSString *left, NSString *down, NSString *up) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (columns) {
        [parts addObject:[NSString stringWithFormat:@"-%@ %d", columns > 0 ? right : left, abs(columns)]];
    }
    if (rows) {
        [parts addObject:[NSString stringWithFormat:@"-%@ %d", rows > 0 ? down : up, abs(rows)]];
    }
    return [parts componentsJoinedByString:@" "];
}

- (void)moveFloatingPane:(int)wp byColumns:(int)columns rows:(int)rows {
    if (!columns && !rows) {
        return;
    }
    // Relative moves avoid converting between tmux's inner (layout) and outer (with border)
    // coordinates.
    NSString *command = [NSString stringWithFormat:@"move-pane -t \"%%%d\" %@",
                         wp, iTermTmuxRelativeFlags(columns, rows, @"R", @"L", @"D", @"U")];
    [gateway_ sendCommand:command
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)resizeFloatingPane:(int)wp
              moveByColumns:(int)dx
                       rows:(int)dy
            growingByColumns:(int)dw
                       rows:(int)dh {
    if (detached_ || !gateway_) {
        // Windows can outlive a detach. There is no tmux to tell.
        DLog(@"Not resizing floating pane %%%d because detached", wp);
        return;
    }
    NSMutableArray<NSDictionary *> *commands = [NSMutableArray array];
    if (dx || dy) {
        [commands addObject:[gateway_ dictionaryForCommand:[NSString stringWithFormat:@"move-pane -t \"%%%d\" %@",
                                                            wp, iTermTmuxRelativeFlags(dx, dy, @"R", @"L", @"D", @"U")]
                                            responseTarget:nil
                                          responseSelector:nil
                                            responseObject:nil
                                                     flags:kTmuxGatewayCommandShouldTolerateErrors]];
    }
    // For a float, -R and -D grow the right and bottom edges by the count, which may be negative.
    NSMutableArray<NSString *> *grow = [NSMutableArray array];
    if (dw) {
        [grow addObject:[NSString stringWithFormat:@"-R %d", dw]];
    }
    if (dh) {
        [grow addObject:[NSString stringWithFormat:@"-D %d", dh]];
    }
    if (grow.count) {
        [commands addObject:[gateway_ dictionaryForCommand:[NSString stringWithFormat:@"resize-pane -t \"%%%d\" %@",
                                                            wp, [grow componentsJoinedByString:@" "]]
                                            responseTarget:nil
                                          responseSelector:nil
                                            responseObject:nil
                                                     flags:kTmuxGatewayCommandShouldTolerateErrors]];
    }
    if (commands.count) {
        [gateway_ sendCommandList:commands];
    }
}

- (void)newFloatingPaneNearPane:(int)wp {
    [self newFloatingPaneNearPane:wp completion:nil];
}

- (void)newFloatingPaneNearPane:(int)wp completion:(void (^)(PTYSession *))completion {
    // tmux places and sizes the float. A layout change follows, which makes its session.
    [gateway_ sendCommand:[NSString stringWithFormat:@"new-pane -P -F '#{pane_id}' -t \"%%%d\"", wp]
           responseTarget:self
         responseSelector:@selector(didMakeFloatingPane:completion:)
           responseObject:[completion copy]
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)didMakeFloatingPane:(NSString *)response completion:(void (^)(PTYSession *))completion {
    if (!completion) {
        return;
    }
    NSString *paneID = [response stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![paneID hasPrefix:@"%"]) {
        RLog(@"new-pane failed: %@", RLogRedact(response, [NSString stringWithFormat:@"[%@ characters]", @(response.length)]));
        completion(nil);
        return;
    }
    [self whenPaneRegistered:[[paneID substringFromIndex:1] intValue] call:^(PTYSession<iTermTmuxControllerSession> *session) {
        completion(session);
    }];
}

- (void)tileFloatingPane:(int)wp {
    // join-pane with the float as its own destination tiles it. The menu item is disabled while the
    // window is zoomed, so what can still go wrong is a refusal, such as a modal pane.
    [gateway_ sendCommand:[NSString stringWithFormat:@"join-pane -s \"%%%d\" -t \"%%%d\"", wp, wp]
           responseTarget:self
         responseSelector:@selector(didChangeWhetherPaneFloats:request:)
           responseObject:[NSString stringWithFormat:@"tile float %%%d", wp]
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

// The response to tiling a float or floating a tiled pane. Either is sent on its own, so the gateway
// never fails it because an earlier command in its list failed, and a dropped connection drops the
// queue without calling back. A nil response is tmux's error, so the user hears a beep, since
// nothing else would change, and the always-on log says what was asked.
- (void)didChangeWhetherPaneFloats:(NSString *)response request:(NSString *)request {
    if (!response) {
        RLog(@"tmux refused to %@", request);
        NSBeep();
    }
}

- (void)floatTiledPane:(int)wp {
    // tmux places and sizes the float. A layout change follows. The menu item is only enabled for a
    // server with floating panes and disabled while the window is zoomed, so what can still go wrong
    // is a refusal: the pane is modal, or there is no room.
    [gateway_ sendCommand:[NSString stringWithFormat:@"break-pane -W -s \"%%%d\"", wp]
           responseTarget:self
         responseSelector:@selector(didChangeWhetherPaneFloats:request:)
           responseObject:[NSString stringWithFormat:@"float pane %%%d", wp]
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)raiseFloatingPane:(int)wp toFront:(BOOL)toFront {
    // -z 0 is the front. A large index sends it to the back.
    [gateway_ sendCommand:[NSString stringWithFormat:@"move-pane -t \"%%%d\" -z %d", wp, toFront ? 0 : 9999]
           responseTarget:nil
         responseSelector:nil
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)toggleZoomForPane:(int)pane {
    if (detached_ || !gateway_) {
        // Windows can outlive a detach. There is no tmux to tell.
        DLog(@"Not toggling zoom for pane %%%d because detached", pane);
        return;
    }
    // Zooming changes which size fits, so the sizes requested next aren't a ping-pong.
    [_resizeOscillationGuard reset];
    NSArray *commands = @[ [gateway_ dictionaryForCommand:[NSString stringWithFormat:@"resize-pane -Z -t \"%%%d\"", pane]
                                           responseTarget:nil
                                         responseSelector:NULL
                                           responseObject:nil
                                                    flags:0],
                           [gateway_ dictionaryForCommand:[self commandToListWindows]
                                           responseTarget:self
                                         responseSelector:@selector(parseListWindowsResponseAndUpdateLayouts:)
                                           responseObject:nil
                                                    flags:0] ];
    [gateway_ sendCommandList:commands];
}

- (void)setTmuxFontTable:(iTermFontTable *)fontTable
                hSpacing:(CGFloat)hs
                vSpacing:(CGFloat)vs
                  window:(int)window {
    NSDictionary *dict = iTermTmuxControllerMakeFontOverrides(fontTable, hs, vs);
    if (_variableWindowSize) {
        _windowStates[@(window)].fontOverrides = dict;
        return;
    }
    _sharedFontOverrides = dict;
}

// A layout has braces, which tmux's command parser takes for a command block unless quoted.
- (NSString *)commandToSelectLayout:(NSString *)layout inWindow:(int)window {
    return [NSString stringWithFormat:@"select-layout -t @%@ \"%@\"",
            @(window), [layout stringByEscapingForTmux]];
}

- (void)setLayoutInWindow:(int)window toLayout:(NSString *)layout {
    if (detached_ || !gateway_) {
        // Windows can outlive a detach. There is no tmux to tell.
        DLog(@"Not setting layout of window @%d to %@ because detached", window, layout);
        return;
    }
    NSArray *commands = @[ [gateway_ dictionaryForCommand:[self commandToSelectLayout:layout inWindow:window]
                                           responseTarget:self
                                         responseSelector:@selector(didSetLayout:)
                                           responseObject:nil
                                                    flags:(kTmuxGatewayCommandShouldTolerateErrors |
                                                           kTmuxGatewayCommandReportMalformedCommandErrors)],
                           [gateway_ dictionaryForCommand:[self commandToListWindowsForSession:sessionId_]
                                           responseTarget:self
                                         responseSelector:@selector(didListWindowsSubsequentToSettingLayout:)
                                           responseObject:nil
                                                    flags:kTmuxGatewayCommandShouldTolerateErrors] ];
    [gateway_ sendCommandList:commands];
}

- (void)didSetLayout:(NSString *)response {
}

- (void)didListWindowsSubsequentToSettingLayout:(NSString *)response {
    [self parseListWindowsResponseAndUpdateLayouts:response];
}

- (NSArray<PTYSession<iTermTmuxControllerSession> *> *)clientSessions {
    return windowPanes_.allValues;
}

- (NSArray<NSNumber *> *)windowPaneIDs {
    return windowPanes_.allKeys;
}

- (void)activeWindowPaneDidChangeInWindow:(int)windowID toWindowPane:(int)paneID {
    PTYSession *session = [self sessionForWindowPane:paneID];
    if (session) {
        [self suppressActivityChanges:^{
            [session makeActive];
        }];
        return;
    }
    // This must be a newly created session.
    _paneToActivateWhenCreated = paneID;
}

- (BOOL)shouldMakeWindowKeyOnActiveWindowChange {
    PseudoTerminal *term = [[iTermController sharedInstance] currentTerminal];
    if (!term) {
        return NO;
    }
    if (!term.window.isVisible) {
        return NO;
    }
    if ([iTermPreferences boolForKey:kPreferenceKeyFocusFollowsMouse]) {
        // Issue 11739
        return NO;
    }
    return term.currentSession.isTmuxClient && term.currentSession.tmuxController == self;
}

- (void)activeWindowDidChangeTo:(int)windowID {
    // Record this before deciding whether to ignore the notification. Even a notification we
    // ignore reports tmux's real state. When tmux creates a window without -d, this notification
    // precedes %window-add, so windowID may not have a tab yet.
    _tmuxCurrentWindowID = windowID;
    if (_ignoreWindowChangeNotificationCount > 0) {
        _ignoreWindowChangeNotificationCount--;
        return;
    }
    [self selectTabOfTmuxWindow:windowID];
}

// Selects the tab of a window that is current in tmux. tmux already has it current, so this
// doesn't tell tmux.
- (void)selectTabOfTmuxWindow:(int)windowID {
    [self suppressActivityChanges:^{
        const BOOL shouldMakeKeyAndOrderFront = [self shouldMakeWindowKeyOnActiveWindowChange];
        PTYTab *tab = [self window:windowID];
        if (![self activeWindowChangeShouldSelectTab:tab
                                          currentTab:tab.realParentWindow.currentTab]) {
            DLog(@"Not selecting %@ for %@: its window's current tab is %@", tab, self, tab.realParentWindow.currentTab);
            return;
        }
        [tab makeActive];
        if (shouldMakeKeyAndOrderFront) {
            [tab.realParentWindow.window makeKeyAndOrderFront:nil];
        }
    }];
}

- (BOOL)activeWindowChangeShouldSelectTab:(PTYTab *)tab currentTab:(PTYTab *)currentTab {
    if (currentTab == nil || currentTab == tab || !currentTab.isTmuxTab) {
        return YES;
    }
    // The user is working in another tmux session's tab in this window. Selecting this tab would
    // send their keystrokes to a different session, possibly on another host.
    return currentTab.tmuxController == self;
}

- (void)suppressActivityChanges:(void (^ NS_NOESCAPE)(void))block {
    _suppressActivityChanges++;
    block();
    _suppressActivityChanges--;
}

#pragma mark - Private

- (void)getOriginsResponse:(NSString *)encodedResult {
    NSString *result = [self decodedString:encodedResult
                            optionalPrefix:iTermTmuxControllerEncodingPrefixOrigins];
    [origins_ removeAllObjects];
    if ([result length] > 0) {
        NSArray *windows = [result componentsSeparatedByString:@" "];
        for (NSString *wstr in windows) {
            NSArray *tuple = [wstr componentsSeparatedByString:@":"];
            if (tuple.count != 2) {
                continue;
            }
            NSString *windowsStr = [tuple objectAtIndex:0];
            NSString *coords = [tuple objectAtIndex:1];
            NSArray *windowIds = [windowsStr componentsSeparatedByString:@","];
            NSArray *xy = [coords componentsSeparatedByString:@","];
            if (xy.count != 2) {
                continue;
            }
            NSPoint origin = NSMakePoint([[xy objectAtIndex:0] intValue],
                                         [[xy objectAtIndex:1] intValue]);
            for (NSString *wid in windowIds) {
                [origins_ setObject:[NSValue valueWithPoint:origin]
                             forKey:[NSNumber numberWithInt:[wid intValue]]];
            }
        }
    }
}

- (NSString *)shortStringForHotkeyDictionary:(NSDictionary *)dict paneID:(int)wp {
    return [NSString stringWithFormat:@"%d=%@", wp, [iTermShortcut shortStringForDictionary:dict]];
}

- (NSString *)hotkeysString {
    NSMutableArray *parts = [NSMutableArray array];
    [_hotkeys enumerateKeysAndObjectsUsingBlock:^(NSNumber *  _Nonnull key, NSDictionary *_Nonnull obj, BOOL * _Nonnull stop) {
        if ([_paneIDs containsObject:key]) {
            [parts addObject:[self shortStringForHotkeyDictionary:obj paneID:key.intValue]];
        }
    }];

    return [parts componentsJoinedByString:@" "];
}

- (NSString *)tabColorsString {
    NSMutableArray *parts = [NSMutableArray array];
    [_tabColors enumerateKeysAndObjectsUsingBlock:^(NSNumber * _Nonnull key, NSString * _Nonnull obj, BOOL * _Nonnull stop) {
        if ([_paneIDs containsObject:key]) {
            [parts addObject:[NSString stringWithFormat:@"%@=%@", key, obj]];
        }
    }];

    return [parts componentsJoinedByString:@" "];
}

- (void)getHotkeysResponse:(NSString *)encodedResult {
    NSString *result = [self decodedString:encodedResult optionalPrefix:iTermTmuxControllerEncodingPrefixHotkeys];
    [_hotkeys removeAllObjects];
    if (result.length > 0) {
        [_hotkeys removeAllObjects];
        NSArray *parts = [result componentsSeparatedByString:@" "];
        for (NSString *part in parts) {
            NSInteger equals = [part rangeOfString:@"="].location;
            if (equals != NSNotFound && equals + 1 < part.length) {
                NSString *wp = [part substringToIndex:equals];
                NSString *shortString = [part substringFromIndex:equals + 1];
                NSDictionary *dict = [iTermShortcut dictionaryForShortString:shortString];
                if (dict) {
                    _hotkeys[@(wp.intValue)] = dict;
                }
            }
        }
    }
}

- (void)getTabColorsResponse:(NSString *)encodedResult {
    NSString *redString = @"p3#ffff00000000";
    NSString *result = [self decodedString:encodedResult
                            optionalPrefix:iTermTmuxControllerEncodingPrefixTabColors];
    BOOL haveRed = NO;
    [_tabColors removeAllObjects];
    if (result.length > 0) {
        [_tabColors removeAllObjects];
        NSArray *parts = [result componentsSeparatedByString:@" "];
        for (NSString *part in parts) {
            NSInteger equals = [part rangeOfString:@"="].location;
            if (equals != NSNotFound && equals + 1 < part.length) {
                NSString *wp = [part substringToIndex:equals];
                NSString *colorString = [part substringFromIndex:equals + 1];
                if (colorString && wp.length) {
                    if ([colorString isEqualToString:redString]) {
                        haveRed = YES;
                    }
                    _tabColors[@(wp.intValue)] = colorString;
                }
            }
        }
    }
    if (haveRed) {
        const iTermWarningSelection selection =
        [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"TmuxController.ResetRedTabsTitle", nil, [NSBundle mainBundle], @"While attaching to tmux, some tabs were found whose color is pure red. This may be due to a bug in early versions of iTerm2 3.6.x. Would you like to reset those tabs’ colors?", @"Warning message asking whether to reset tmux tab colors that are pure red due to an old iTerm2 bug")
                                   actions:@[ NSLocalizedStringWithDefaultValue(@"TmuxController.ResetRedTabsReset", nil, [NSBundle mainBundle], @"Reset", @"Button to reset the corrupted tmux tab colors"), NSLocalizedStringWithDefaultValue(@"TmuxController.ResetRedTabsKeepRed", nil, [NSBundle mainBundle], @"Keep Red", @"Button to keep the pure-red tmux tab colors unchanged") ]
                                 accessory:nil
                                identifier:@"NoSyncResetRedTmuxTabs"
                               silenceable:kiTermWarningTypePermanentlySilenceable
                                   heading:NSLocalizedStringWithDefaultValue(@"TmuxController.ResetRedTabsHeading", nil, [NSBundle mainBundle], @"Fix corrupted tab colors?", @"Heading of the warning asking whether to reset corrupted tmux tab colors")
                                    window:[NSApp keyWindow]];
        if (selection == kiTermWarningSelection0) {
            [_tabColors removeObjectsPassingTest:^BOOL(NSNumber *key, NSString *obj) {
                return [obj isEqualToString:redString];
            }];
        }
    }
}

- (int)windowIdFromString:(NSString *)s
{
    if (s.length < 2 || [s characterAtIndex:0] != '@') {
        return -1;
    }
    return [[s substringFromIndex:1] intValue];
}

- (void)didListWindows:(NSString *)response userData:(NSArray *)userData
{
    if (!response) {
        // In case of error.
        response = @"";
    }
    TSVDocument *doc = [response tsvDocumentWithFields:[self listWindowFields]
                                      workAroundTabBug:_shouldWorkAroundTabBug];
    id object = userData[0];
    SEL selector = NSSelectorFromString(userData[1]);
    id target = userData[2];
    [target it_performNonObjectReturningSelector:selector withObject:doc withObject:object];
}

- (void)getHiddenWindowsResponse:(NSString *)encodedResponse {
    NSString *response = [self decodedString:encodedResponse
                              optionalPrefix:iTermTmuxControllerEncodingPrefixHidden];
    [hiddenWindows_ removeAllObjects];
    if ([response length] > 0) {
        NSArray *windowIds = [response componentsSeparatedByString:@","];
        DLog(@"getHiddenWindowsResponse: Add these window IDs to hidden: %@", windowIds);
        for (NSString *wid in windowIds) {
            [hiddenWindows_ addObject:[NSNumber numberWithInt:[wid intValue]]];
        }
    }
    DLog(@"Got hidden windows from server. they are: %@", hiddenWindows_);
    [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerDidChangeHiddenWindows object:self];
}

- (void)getAffinitiesResponse:(NSString *)result {
    [self setAffinitiesFromString:[self decodedString:result optionalPrefix:iTermTmuxControllerEncodingPrefixAffinities]];
}

- (void)getBuriedIndexesResponse:(NSString *)result {
    if (!result) {
        return;
    }
    NSString *decoded = [self decodedString:result optionalPrefix:iTermTmuxControllerEncodingPrefixBuriedIndexes];
    if (!decoded.length) {
        return;
    }
    NSArray<NSString *> *parts = [decoded componentsSeparatedByString:@" "];
    [_buriedWindows removeAllObjects];
    // guid:wid=index,wid=index,wid=index guid:wid=index,...
    [parts enumerateObjectsUsingBlock:^(NSString * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        NSArray<NSString *> *subparts = [obj componentsSeparatedByString:@":"];
        if (subparts.count < 2) {
            return;
        }
        NSString *terminalGUID = subparts[0];
        NSString *encodedPairs = subparts[1];
        NSArray<NSString *> *pairStrings = [encodedPairs componentsSeparatedByString:@","];
        NSArray<iTermTuple<NSNumber *, NSNumber *> *> *tuples = [pairStrings mapWithBlock:^id(NSString *string) {
            iTermTuple<NSString *, NSString *> *sstuple = [string keyValuePair];
            if (!sstuple) {
                return nil;
            }
            if (!sstuple.firstObject.it_isNumeric || !sstuple.secondObject.it_isNumeric) {
                return nil;
            }
            return [iTermTuple tupleWithObject:@([sstuple.firstObject intValue])
                                     andObject:@([sstuple.secondObject intValue])];
        }];
        _buriedWindows[terminalGUID] = [tuples mutableCopy];
    }];
}

- (NSArray *)componentsOfAffinities:(NSString *)affinities {
    NSRange semicolonRange = [affinities rangeOfString:@";"];
    if (semicolonRange.location != NSNotFound) {
        NSString *siblings = [affinities substringToIndex:semicolonRange.location];
        NSString *windowOptions = [affinities substringFromIndex:NSMaxRange(semicolonRange)];
        return @[ siblings, windowOptions ];
    } else {
        return @[ affinities, @"" ];
    }
}

// Takes key1=value1,key2=value2 and returns @{ key1: value1, key2: value2 }
- (NSDictionary *)windowOptionsFromString:(NSString *)kvpString {
    NSMutableDictionary *flags = [NSMutableDictionary dictionary];
    NSArray *kvps = [kvpString componentsSeparatedByString:@","];
    for (NSString *flagString in kvps) {
        NSRange equalsRange = [flagString rangeOfString:@"="];
        if (equalsRange.location != NSNotFound) {
            NSString *key = [flagString substringToIndex:equalsRange.location];
            NSString *value = [flagString substringFromIndex:NSMaxRange(equalsRange)];
            flags[key] = value;
        }
    }
    return flags;
}

- (void)setPerTabSettingsFromString:(NSString *)result {
    DLog(@"Set per-tab settings from string: %@", result);

    _perTabSettings = nil;
    NSMutableDictionary<NSString *, NSString *> *settings = [NSMutableDictionary dictionary];
    NSArray<NSString *> *parts = [result componentsSeparatedByString:@";"];
    for (NSString *part in parts) {
        iTermTuple<NSString *, NSString *> *kvp = [part it_stringBySplittingOnFirstSubstring:@":"];
        if (!kvp) {
            DLog(@"Bad part %@", part);
            continue;
        }
        settings[kvp.firstObject] = kvp.secondObject;
    }
    _perTabSettings = [settings copy];
}

- (NSString *)perTabSettingsForTabWithWindowID:(int)wid {
    NSString *widStr = [@(wid) stringValue];
    return _perTabSettings[widStr];
}

- (void)setPerWindowSettingsFromString:(NSString *)result {
    DLog(@"Set per-window settings from string: %@", result);

    _perWindowSettings = nil;
    NSMutableDictionary<NSString *, NSString *> *settings = [NSMutableDictionary dictionary];
    NSArray<NSString *> *parts = [result componentsSeparatedByString:@";"];
    for (NSString *part in parts) {
        iTermTuple<NSString *, NSString *> *kvp = [part it_stringBySplittingOnFirstSubstring:@":"];
        if (!kvp) {
            DLog(@"Bad part %@", part);
            continue;
        }
        settings[kvp.firstObject] = kvp.secondObject;
    }
    _perWindowSettings = [settings copy];
}

- (NSString *)perWindowSettingsForWindowWithGUID:(NSString *)terminalGUID {
    return _perWindowSettings[terminalGUID];
}

- (void)setAffinitiesFromString:(NSString *)result {
    // Replace the existing equivalence classes with those defined by the
    // affinity response.
    // For example "1,2,3 4,5,6" has two equivalence classes.
    // 1=2=3 and 4=5=6.
    DLog(@"Set affinities from string: %@", result);
    NSArray *affinities = [result componentsSeparatedByString:@" "];
    affinities_ = [[EquivalenceClassSet alloc] init];

    if (![result length]) {
        return;
    }

    for (NSString *theString in affinities) {
        NSArray *components = [self componentsOfAffinities:theString];
        NSString *affset = components[0];
        NSString *windowOptionsString = components[1];

        NSArray<NSString *> *siblings = [affset componentsSeparatedByString:@","];
        DLog(@"Siblings are: %@", [siblings componentsJoinedByString:@" "]);
        NSString *exemplar = [siblings lastObject];
        if (siblings.count == 1) {
            // This is a wee hack. If a tmux Window is in a native window with one tab
            // then create an equivalence class containing only (wid, wid+"_ph"). ph=placeholder
            // The equivalence class's existence signals not to apply the default mode for
            // unrecognized windows.
            exemplar = [exemplar stringByAppendingString:@"_ph"];
            DLog(@"Use placeholder exemplar");
        } else {
            DLog(@"Use arbitrary sibling as exemplar");
        }
        NSDictionary *flags = [self windowOptionsFromString:windowOptionsString];
        for (NSString *widString in siblings) {
            if (![widString isEqualToString:exemplar]) {
                DLog(@"Set wid %@ equal to examplar %@", widString, exemplar);
                [affinities_ setValue:widString
                         equalToValue:exemplar];
                _windowOpenerOptions[widString] = flags;
            }
            if (widString.it_isNumeric && [hiddenWindows_ containsObject:@(widString.intValue)]) {
                NSString *terminalGUID = [[siblings filteredArrayUsingBlock:^BOOL(NSString *candidate) {
                    return !candidate.it_isNumeric && ![candidate hasSuffix:@"_ph"];
                }] firstObject];
                if (terminalGUID) {
                    [self setWindowID:widString.intValue buriedFromTerminalGUID:terminalGUID tabIndex:-1];
                }
            }
        }
    }
}

- (void)listSessionsResponse:(NSString *)result
{
    DLog(@"%@ got list-session response:\n%@", self, result);
    [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerSessionsWillChange
                                                        object:nil];
    self.sessionObjects = [[result componentsSeparatedByRegex:@"\n"] mapWithBlock:^iTermTmuxSessionObject *(NSString *line) {
        const NSInteger space = [line rangeOfString:@" "].location;
        if (space == NSNotFound) {
            return nil;
        }
        NSString *sessionID = [line substringToIndex:space];
        NSString *sessionName = [line substringFromIndex:space + 1];
        if (![sessionID hasPrefix:@"$"]) {
            return nil;
        }
        NSScanner *scanner = [NSScanner scannerWithString:[sessionID substringFromIndex:1]];
        int sessionNumber = -1;
        if (![scanner scanInt:&sessionNumber] || sessionNumber < 0) {
            return nil;
        }
        iTermTmuxSessionObject *obj = [[iTermTmuxSessionObject alloc] init];
        obj.name = sessionName;
        obj.number = sessionNumber;
        return obj;
    }];
    [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerSessionsDidChange
                                                        object:self];
}

- (void)listedWindowsToOpenOne:(NSString *)response
      forWindowIdAndAffinities:(NSArray *)values {
    NSNumber *windowId = values[0];
    if (response == nil) {
        RLog(@"Listing windows failed. Maybe the window died before we could get to it?");
        [_droppedOutputTracker windowDidStopAwaitingLayout:windowId.intValue];
        return;
    }
    NSSet *affinities = values[1];
    Profile *profile = values[2];
    NSNumber *tabIndex = values[3];
    if (tabIndex.intValue < 0) {
        tabIndex = nil;
    }
    TSVDocument *doc = [response tsvDocumentWithFields:[self listWindowFields]
                                      workAroundTabBug:_shouldWorkAroundTabBug];
    if (!doc) {
        [gateway_ abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxController.BadListWindowsResponse", nil, [NSBundle mainBundle], @"Bad response for list windows request: %@", @"Error shown when tmux returns an unparseable response to a list-windows request; %@ is the raw response"),
                                         response]];
        return;
    }
    for (NSArray *record in doc.records) {
        NSString *recordWindowId = [doc valueInRecord:record forField:@"window_id"];
        if ([self windowIdFromString:recordWindowId] == [windowId intValue]) {
            if ([self recordParkedWindowFromDoc:doc record:record windowId:[windowId intValue]]) {
                RLog(@"Not opening window %@: it holds a parked workgroup peer", windowId);
                // Its buried sessions' panes are still scanned (see
                // -openBuriedSessionsForParkedWindow:layout:), so the window no longer awaits its
                // layout.
                [_droppedOutputTracker windowDidStopAwaitingLayout:windowId.intValue];
                [self didLearnLayout:[doc valueInRecord:record forField:@"window_layout"] forWindow:windowId.intValue];
                [_workgroupAttacher parkedWindowAppeared];
                return;
            }
            [self cachePaneBorderStatusFromDoc:doc record:record windowId:[windowId intValue]];
            [self updateTmuxCurrentWindowFromDoc:doc record:record windowId:[windowId intValue]];
            [self openWindowWithIndex:[self windowIdFromString:[doc valueInRecord:record forField:@"window_id"]]
                                 name:[[doc valueInRecord:record forField:@"window_name"] it_unescapedTmuxWindowName]
                                 size:NSMakeSize([[doc valueInRecord:record forField:@"window_width"] intValue],
                                                 [[doc valueInRecord:record forField:@"window_height"] intValue])
                               layout:[doc valueInRecord:record forField:@"window_layout"]
                        visibleLayout:[doc valueInRecord:record forField:@"window_visible_layout"]
                           affinities:affinities
                          windowFlags:[doc valueInRecord:record forField:@"window_flags"]
                              profile:profile
                              initial:NO
                             tabIndex:tabIndex];
        }
    }
    // The opener, if any, has registered the panes it will open, so they keep being scanned.
    [_droppedOutputTracker windowDidStopAwaitingLayout:windowId.intValue];
    for (NSArray *record in doc.records) {
        const int wid = [self windowIdFromString:[doc valueInRecord:record forField:@"window_id"]];
        [self didLearnLayout:[doc valueInRecord:record forField:@"window_layout"] forWindow:wid];
    }
}

// window_active describes the session that tmux picked when resolving the target. A window can be
// linked into more than one session, so only trust it when that session is ours.
- (void)updateTmuxCurrentWindowFromDoc:(TSVDocument *)doc
                                record:(NSArray *)record
                              windowId:(int)windowId {
    NSString *sessionName = [doc valueInRecord:record forField:@"session_name"];
    NSString *const ourSessionName = self.sessionName;
    if (!ourSessionName || ![sessionName isEqualToString:ourSessionName]) {
        DLog(@"window_active for @%d describes session %@, not %@. Ignore it.",
             windowId, sessionName, ourSessionName);
        return;
    }
    const BOOL active = [[doc valueInRecord:record forField:@"window_active"] isEqualToString:@"1"];
    DLog(@"window_active for @%d is %@. tmux current window was %d",
         windowId, @(active), _tmuxCurrentWindowID);
    if (active) {
        _tmuxCurrentWindowID = windowId;
    } else if (_tmuxCurrentWindowID == windowId) {
        // tmux has since moved on to a window we haven't heard about yet.
        _tmuxCurrentWindowID = -1;
    }
}

- (BOOL)windowIsCurrentInTmux:(int)windowId {
    return _tmuxCurrentWindowID == windowId;
}

// When an iTerm2 window is resized, a control -s client-size w,h
// command is sent. It responds with new layouts for all the windows in the
// client's session. Update the layouts for the affected tabs.
- (void)listWindowsResponse:(NSString *)response
{
    --numOutstandingWindowResizes_;
    if (numOutstandingWindowResizes_ > 0) {
        return;
    }

    [self parseListWindowsResponseAndUpdateLayouts:response];
}

- (void)parseListWindowsResponseAndUpdateLayouts:(NSString *)response {
    NSArray *layoutStrings = [response componentsSeparatedByString:@"\n"];
    BOOL windowMightNeedAdjustment = NO;
    NSMutableArray<PTYTab *> *tabs = [NSMutableArray array];
    DLog(@"Begin handling list-windows response\n%@", response);
    for (NSString *layoutString in layoutStrings) {
        // Capture groups are:
        // <entire match> <window number> [<layout> [<flags> [<visible layout> [<pane-border-status>]]]]
        // The flags group is ([^ ]*), not ([^ ]+), because tmux reports empty
        // window_flags for any window that is neither current (*) nor last (-),
        // yielding a double space; ([^ ]+) would fail to match there and drop the
        // visible layout and pane-border-status for every background window.
        NSArray *components = [layoutString captureComponentsMatchedByRegex:@"^@([0-9]+) ([^ ]+)(?: ([^ ]*)(?: ([^ ]+)(?: ([^ ]+))?)?)?"];
        if ([components count] < 3) {
            DLog(@"Bogus layout string: \"%@\"", layoutString);
        } else {
            int window = [[components objectAtIndex:1] intValue];
            NSString *layout = [components objectAtIndex:2];
            NSString *visibleLayout = components.count > 4 ? components[4] : nil;
            if (components.count > 5 && [components[5] length] > 0) {
                // Refresh the cache so a runtime pane-border-status change is
                // picked up on the next relist. See issue 12925.
                [self setPaneBorderStatus:iTermTmuxPaneBorderStatusFromString(components[5])
                                forWindow:window];
            }
            PTYTab *tab = [self window:window];
            if (!tab && [self parkedWindow:window layoutDidChange:layout]) {
                // A parked window has no tab, only buried sessions.
                continue;
            }
            if (tab) {
                [tabs addObject:tab];
                NSNumber *zoomed = components.count > 3 ? @([components[3] containsString:@"Z"]) : nil;
                const BOOL adjust =
                [[gateway_ delegate] tmuxUpdateLayoutForWindow:window
                                                        layout:layout
                                                 visibleLayout:visibleLayout
                                                        zoomed:zoomed
                                                          only:NO];
                if (adjust) {
                    windowMightNeedAdjustment = YES;
                }
            }
        }
    }
    DLog(@"End handling list-windows response");
    if (windowMightNeedAdjustment) {
        [self adjustWindowSizeIfNeededForTabs:tabs];
    }
}

- (void)retainWindow:(int)window withTab:(PTYTab *)tab {
    assert(tab);
    NSNumber *k = [NSNumber numberWithInt:window];
    iTermTmuxWindowState *state = _windowStates[k];
    BOOL notify = NO;
    if (state) {
        state.refcount = state.refcount + 1;
    } else {
        state = [[iTermTmuxWindowState alloc] init];
        state.tab = tab;
        state.refcount = 1;
        state.profile = tab.sessions.firstObject.profile;
        _windowStates[k] = state;
        notify = YES;
    }
    if (notify) {
        [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerWindowDidOpen
                                                            object:@[ k, self ]];
    }
}

- (void)releaseWindow:(int)window {
    NSNumber *k = [NSNumber numberWithInt:window];
    iTermTmuxWindowState *state = _windowStates[k];
    state.refcount = state.refcount - 1;
    if (!state.refcount) {
        [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerWindowDidClose
                                                            object:@[ k, self ]];
        [_windowStates removeObjectForKey:k];
    }
}

// Called only for iTerm2-initiated new windows/tabs.
- (void)newWindowWithAffinityCreated:(NSString *)responseStr
         affinityWindowAndCompletion:(iTermTriple *)tuple {  // Value passed in to -newWindowWithAffinity:, may be nil
    if ([responseStr hasPrefix:@"@"]) {
        int intWindowId = [[responseStr substringFromIndex:1] intValue];
        NSString  *windowId = [NSString stringWithInt:intWindowId];
        void (^completion)(int) = tuple.secondObject;
        _pendingWindows[@(intWindowId)] = [iTermTmuxPendingWindow withIndex:tuple.thirdObject
                                                                 completion:completion];
        NSString *affinityWindow = tuple.firstObject;
        if (affinityWindow) {
            [affinities_ setValue:windowId
                     equalToValue:affinityWindow];
        } else {
            [affinities_ removeValue:windowId];
        }
    } else {
        // A nil response means new-window failed.
        RLog(@"Response to new-window doesn't look like a window id: \"%@\"", RLogRedact(responseStr, [NSString stringWithFormat:@"[%@ characters]", @(responseStr.length)]));
        void (^completion)(int) = tuple.secondObject;
        if (completion) {
            completion(-1);
        }
    }
}

- (void)closeAllPanes {
    // Close all sessions. Iterate over a copy of windowPanes_ because the loop
    // body modifies it by closing sessions.
    for (NSString *key in [windowPanes_ copy]) {
        PTYSession<iTermTmuxControllerSession> *session = [windowPanes_ objectForKey:key];
        [session tmuxDidDisconnect];
    }
    // Buried sessions have no tab to close, so they end with the connection.
    for (PTYSession<iTermTmuxControllerSession> *session in [_buriedSessions.allValues copy]) {
        [session terminate];
    }

    // Clean up all state to avoid trying to reuse it.
    [windowPanes_ removeAllObjects];
    [_buriedSessions removeAllObjects];
}

- (void)windowDidOpen:(TmuxWindowOpener *)windowOpener {
    NSNumber *windowIndex = @(windowOpener.windowIndex);
    RLog(@"TmuxController windowDidOpen for index %@ with error count %@", windowIndex, @(windowOpener.errorCount));
    [pendingWindowOpens_ removeObject:windowIndex];
    if (windowOpener.errorCount != 0) {
        [affinities_ removeValue:[@(windowOpener.windowIndex) stringValue]];
        [[iTermNotificationController sharedInstance] notify:NSLocalizedStringWithDefaultValue(@"TmuxController.ErrorOpeningTabTitle", nil, [NSBundle mainBundle], @"Error opening tmux tab", @"Notification title shown when a tmux tab fails to open")
                                             withDescription:NSLocalizedStringWithDefaultValue(@"TmuxController.ErrorOpeningTabDescription", nil, [NSBundle mainBundle], @"A tmux pane terminated immediately after creation", @"Notification body explaining that a tmux pane terminated immediately after creation")];
        // A failed open still ends the initial attach if it was the last one outstanding.
        if (pendingWindowOpens_.count == 0) {
            [self sendInitialWindowsOpenedNotificationIfNeeded];
        }
        return;
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:kTmuxControllerWindowDidOpen
                                                        object:nil];
    PTYTab *tab = [self window:[windowIndex intValue]];
    NSWindowController<iTermWindowController> * term = [tab realParentWindow];
    NSValue *p = [origins_ objectForKey:windowIndex];
    if (term && ![term anyFullScreen] && term.tabs.count == 1) {
        if (p) {
            [[term window] setFrameOrigin:[p pointValue]];
        } else if (!NSEqualRects(NSZeroRect, _initialWindowHint)) {
            [[term window] setFrameOrigin:_initialWindowHint.origin];
        }
    }
    _initialWindowHint = NSZeroRect;
    [self saveAffinities];
    if (pendingWindowOpens_.count == 0) {
        [self sendInitialWindowsOpenedNotificationIfNeeded];
    }
}

- (void)sendInitialWindowsOpenedNotificationIfNeeded {
    if (_openingInitialWindows) {
        _openingInitialWindows = NO;
        // Each window's tab was selected as it opened, leaving the last one selected. Select the
        // one tmux has current instead.
        if (_tmuxCurrentWindowID >= 0) {
            DLog(@"Initial windows are open. Select @%d, tmux's current window.", _tmuxCurrentWindowID);
            [self selectTabOfTmuxWindow:_tmuxCurrentWindowID];
        }
    }
    if (!_haveOpenedInitialWindows) {
        [gateway_.delegate tmuxDidOpenInitialWindows];
        _haveOpenedInitialWindows = YES;
        // Restored tab groups were left collapsed even when they held the active tab.
        for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
            if ([term.uniqueTmuxControllers containsObject:self]) {
                [term settleTabGroupsAfterDeferredExpansion];
            }
        }
        _workgroupAttacher = [[iTermTmuxWorkgroupAttacher alloc] initWithController:self];
        [_workgroupAttacher start];
    }
}

- (void)setPartialWindowIdOrder:(NSArray *)partialOrder {
    [gateway_ sendCommand:@"list-windows -F \"#{window_id}\""
           responseTarget:self
         responseSelector:@selector(responseForListWindows:toSetPartialOrder:)
           responseObject:partialOrder
                    flags:0];
}

- (void)responseForListWindows:(NSString *)response toSetPartialOrder:(NSArray *)partialOrder {
    NSArray *ids = [response componentsSeparatedByString:@"\n"];
    NSMutableArray *currentOrder = [NSMutableArray array];
    for (NSString *windowId in ids) {
        if ([windowId hasPrefix:@"@"]) {
            int i = [[windowId substringFromIndex:1] intValue];
            NSNumber *n = @(i);
            if ([partialOrder containsObject:n]) {
                [currentOrder addObject:n];
            }
        }
    }

    NSMutableArray *desiredOrder = [NSMutableArray array];
    for (NSNumber *n in partialOrder) {
        if ([currentOrder containsObject:n]) {
            [desiredOrder addObject:n];
        }
    }

    // We have two lists, desiredOrder and currentOrder, that contain the same objects but
    // in (possibly) a different order. For each out-of-place value, swap it with a later value,
    // placing the later value in its correct location.
    NSMutableArray *commands = [NSMutableArray array];
    for (int i = 0; i < currentOrder.count; i++) {
        if ([currentOrder[i] intValue] != [desiredOrder[i] intValue]) {
            NSInteger swapIndex = [currentOrder indexOfObject:desiredOrder[i]];
            assert(swapIndex != NSNotFound);

            NSString *command = [NSString stringWithFormat:@"swap-window -s @%@ -t @%@",
                                    currentOrder[i], currentOrder[swapIndex]];
            NSDictionary *dict = [gateway_ dictionaryForCommand:command
                                                 responseTarget:self
                                               responseSelector:@selector(didSwapWindows:)
                                                 responseObject:nil
                                                          flags:0];
            [commands addObject:dict];
            NSNumber *temp = currentOrder[i];
            currentOrder[i] = currentOrder[swapIndex];
            currentOrder[swapIndex] = temp;
        }
    }

    [gateway_ sendCommandList:commands];
    if (_currentWindowID >= 0) {
        [self setCurrentWindow:_currentWindowID];
    }
}

- (void)didSwapWindows:(NSString *)response {
}

- (void)setCurrentWindow:(int)windowId {
    _currentWindowID = windowId;
    if (!gateway_) {
        // Detached: there is no tmux to tell, and the command list below can't hold nil.
        DLog(@"Not sending select-window -t @%d because there is no gateway", windowId);
        return;
    }
    if (_suppressActivityChanges) {
        DLog(@"Not sending select-window -t %%%d because activity changes are suppressed", windowId);
        return;
    }
    if (detached_ || !gateway_) {
        // Windows can outlive a detach and still become key. There is no tmux to tell.
        DLog(@"Not sending select-window -t %%%d because detached", windowId);
        return;
    }
    if (_openingInitialWindows) {
        // Tabs are selected as the windows of an attach open, which says nothing about which
        // window the user wants. tmux's current window is selected once they are all open.
        DLog(@"Not sending select-window -t @%d because the initial windows are still opening", windowId);
        return;
    }
    // tmux sends no %session-window-changed when the window is already current, so only expect
    // an echo if it wasn't. Another client can change the current window at any time, so read it
    // in the same command list as the select-window: tmux runs a client's command list without
    // running other clients' commands in between. The echo always arrives after both responses
    // because tmux holds back notifications until the command list's output is written.
    //
    // The window may be gone already: a native tab outlives its tmux window until %window-close
    // arrives and can become current in between, as when a workgroup's teardown kills a member's
    // window and then closes the tab before it. Errors are tolerated so that doesn't end the
    // connection. Both replies share `selection` so a failed select-window can take back the echo
    // it no longer causes.
    NSMutableDictionary *selection = [@{ @"window": @(windowId) } mutableCopy];
    NSArray *commands = @[
        [gateway_ dictionaryForCommand:@"display -p \"#{window_id}\""
                        responseTarget:self
                      responseSelector:@selector(didGetCurrentWindow:beforeSelecting:)
                        responseObject:selection
                                 flags:kTmuxGatewayCommandShouldTolerateErrors],
        [gateway_ dictionaryForCommand:[NSString stringWithFormat:@"select-window -t @%d", windowId]
                        responseTarget:self
                      responseSelector:@selector(didSelectWindow:selection:)
                        responseObject:selection
                                 flags:kTmuxGatewayCommandShouldTolerateErrors]
    ];
    [gateway_ sendCommandList:commands];
}

// If this fails, the select-window after it in the list is skipped.
- (void)didGetCurrentWindow:(NSString *)response beforeSelecting:(NSMutableDictionary *)selection {
    NSString *target = [NSString stringWithFormat:@"@%d", [selection[@"window"] intValue]];
    if (!response) {
        DLog(@"Could not read the current window before selecting %@", target);
        return;
    }
    NSString *current = [response stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([current isEqualToString:target]) {
        DLog(@"%@ is already current. Expect no session-window-changed.", target);
        return;
    }
    DLog(@"Current window is %@. Expect session-window-changed for %@.", current, target);
    _ignoreWindowChangeNotificationCount++;
    selection[@"expectsEcho"] = @YES;
}

// tmux sends no %session-window-changed for a select-window that failed.
- (void)didSelectWindow:(NSString *)response selection:(NSMutableDictionary *)selection {
    if (response) {
        return;
    }
    DLog(@"Could not select window @%@. It is probably gone.", selection[@"window"]);
    if (_currentWindowID == [selection[@"window"] intValue]) {
        // Reordering tabs selects the current window again (-setPartialWindowIdOrder:).
        _currentWindowID = -1;
    }
    if ([selection[@"expectsEcho"] boolValue] && _ignoreWindowChangeNotificationCount > 0) {
        _ignoreWindowChangeNotificationCount--;
    }
}

- (NSString *)userVarsString:(int)paneID {
    NSDictionary<NSString *, NSString *> *dict = _userVars[@(paneID)];
    return [[dict.allKeys mapWithBlock:^id(NSString *key) {
        NSString *value = dict[key];
        NSInteger index = [value rangeOfString:@"\0"].location;
        if (index != NSNotFound) {
            value = [value substringToIndex:index];
        }
        return [NSString stringWithFormat:@"%@=%@", key, value];
    }] componentsJoinedByString:@"\0"];
}

- (void)setEncodedUserVars:(NSString *)encodedUserVars forPane:(int)paneID {
    NSString *decoded = [self decodedString:encodedUserVars
                             optionalPrefix:iTermTmuxControllerEncodingPrefixUserVars] ?: @"";
    NSArray<NSString *> *kvps = [decoded componentsSeparatedByString:@"\0"];
    NSMutableDictionary<NSString *, NSString *> *dict = [self mutableUserVarsForPane:paneID];
    [dict removeAllObjects];
    for (NSString *kvp in kvps) {
        NSInteger index = [kvp rangeOfString:@"="].location;
        if (index == NSNotFound) {
            continue;
        }
        NSString *key = [kvp substringToIndex:index];
        NSString *value = [kvp substringFromIndex:index + 1];
        dict[key] = value;
    }
}

- (NSDictionary<NSString *, NSString *> *)userVarsForPane:(int)paneID {
    return _userVars[@(paneID)] ?: @{};
}

- (NSMutableDictionary<NSString *, NSString *> *)mutableUserVarsForPane:(int)paneID {
    NSMutableDictionary<NSString *, NSString *> *dict = _userVars[@(paneID)];
    if (dict) {
        return dict;
    }
    dict = [NSMutableDictionary dictionary];
    _userVars[@(paneID)] = dict;
    return dict;
}

- (void)setUserVariableWithKey:(NSString *)key
                         value:(NSString *)value
                          pane:(int)paneID {
    // Kept for -buriedPanesDidOpen:, which runs after the opener's @uservars overwrite these.
    _userVarsSetInOpeningBuriedPanes[@(paneID)][key] = value ?: [NSNull null];
    if (![self versionAtLeastDecimalNumberWithString:@"3.1"]) {
        return;
    }
    NSMutableDictionary<NSString *, NSString *> *dict = [self mutableUserVarsForPane:paneID];
    if (!value) {
        if (!dict[key]) {
            return;
        }
        [dict removeObjectForKey:key];
    } else {
        if ([dict[key] isEqualToString:value]) {
            return;
        }
        dict[key] = value;
    }
    NSString *command = [NSString stringWithFormat:@"set -p -t %%%d @uservars \"%@\"",
                         paneID,
                         [self encodedString:[self userVarsString:paneID]
                                      prefix:iTermTmuxControllerEncodingPrefixUserVars]];
    [gateway_ sendCommand:command responseTarget:nil responseSelector:nil];
}

- (void)setCurrentLatency:(NSTimeInterval)latency forPane:(int)wp {
    [_tmuxBufferMonitor setCurrentLatency:latency forPane:wp];
}

- (void)copyBufferToLocalPasteboard:(NSString *)bufferName {
    // Tolerates errors because the buffer may have been deleted by the time tmux gets this, as with
    // “tmux set-buffer text \; paste-buffer -d”.
    [gateway_ sendCommand:[NSString stringWithFormat:@"show-buffer -b %@", bufferName]
           responseTarget:self
         responseSelector:@selector(handleShowBuffer:)
           responseObject:nil
                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

// content is nil if the buffer no longer exists. The clipboard is left alone then.
- (void)handleShowBuffer:(NSString *)content {
    if ([content length]) {
        NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
        [pasteboard clearContents];
        [pasteboard declareTypes:@[ NSPasteboardTypeString ] owner:nil];
        [pasteboard setString:content forType:NSPasteboardTypeString];
    }
}
#pragma mark - iTermTmuxBufferSizeMonitorDelegate

- (void)tmuxBufferSizeMonitor:(iTermTmuxBufferSizeMonitor *)sender
                   updatePane:(int)wp
                          ttl:(NSTimeInterval)ttl
                      redzone:(BOOL)redzone {
    PTYSession<iTermTmuxControllerSession> *session = [self sessionForWindowPane:wp];
    if (!session) {
        return;
    }
    [session tmuxControllerSessionSetTTL:ttl redzone:redzone];
}

#pragma mark - Notifications

- (void)textViewWillChangeFont:(NSNotification *)notification {
    if ([iTermPreferences boolForKey:kPreferenceKeyAdjustWindowForFontSizeChange]) {
        return;
    }
    if (_savedFrames.count) {
        return;
    }
    NSArray *terminals = [[iTermController sharedInstance] terminals];
    for (PseudoTerminal *term in terminals) {
        if ([self windowControllerHasTmuxTabOfMine:term]) {
            _savedFrames[term.terminalGuid] = [NSValue valueWithRect:term.window.frame];
        }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [self->_savedFrames removeAllObjects];
    });
}

- (BOOL)windowControllerHasTmuxTabOfMine:(PseudoTerminal *)term {
    return [term.tabs anyWithBlock:^BOOL(PTYTab *tab) {
        return tab.isTmuxTab && tab.tmuxController == self;
    }];
}

- (void)restoreWindowFrame:(PseudoTerminal *)term {
    if ([iTermPreferences boolForKey:kPreferenceKeyAdjustWindowForFontSizeChange]) {
        return;
    }
    NSRect savedFrame;
    if ([self getSavedFrameForWindowController:term frame:&savedFrame]) {
        [term.window setFrame:savedFrame display:YES];
    }
}

- (BOOL)getSavedFrameForWindowController:(PseudoTerminal *)term frame:(NSRect *)framePtr {
    NSValue *value = _savedFrames[term.terminalGuid];
    if (!value) {
        return NO;
    }
    *framePtr = value.rectValue;
    return YES;
}

@end
