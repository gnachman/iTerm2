#import "PTYTab.h"
#import "ITAddressBookMgr.h"
#import "iTermExpressionParser.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAPIHelper.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermArrangementKeys.h"
#import "iTermApplicationDelegate.h"
#import "iTermController.h"
#import "iTermExpressionEvaluator.h"
#import "iTermNotificationController.h"
#import "iTermObject.h"
#import "iTermOrderedDictionary.h"
#import "iTermPowerManager.h"
#import "iTermPreferences.h"
#import "iTermPresentationController.h"
#import "iTermPromptOnCloseReason.h"
#import "iTermProfilePreferences.h"
#import "iTermUserDefaults.h"
#import "iTermVariableReference.h"
#import "iTermVariableScope.h"
#import "iTermVariableScope+Session.h"
#import "iTermVariableScope+Tab.h"
#import "MovePaneController.h"
#import "NSAppearance+iTerm.h"
#import "NSArray+iTerm.h"
#import "NSColor+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSFont+iTerm.h"
#import "NSView+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSView+RecursiveDescription.h"
#import "NSWindow+PSM.h"
#import "PreferencePanel.h"
#import "ProfileModel.h"
#import "ProfilesWindowPreferencesViewController.h"
#import "PSMTabBarControl.h"
#import "PSMTabDragAssistant.h"
#import "PSMTabStyle.h"
#import "PTYNoteViewController.h"
#import "PTYScrollView.h"
#import "PTYSession.h"
#import "PTYSession+ARC.h"
#import "PTYTab+Scripting.h"
#import "SessionView.h"
#import "SolidColorView.h"
#import "TmuxController.h"
#import "TmuxDashboardController.h"
#import "TmuxGateway.h"
#import "TmuxLayoutParser.h"
#import "iTermTmuxOptionMonitor.h"
#import "VT100GridTypes.h"
#import "VT100ScreenMutableState.h"
#import "WindowControllerInterface.h"

#define PtyLog DLog

NSString *const iTermTabDidChangeWindowNotification = @"iTermTabDidChangeWindowNotification";
NSString *const iTermTabFloatingPanesDidChangeNotification = @"iTermTabFloatingPanesDidChangeNotification";
NSString *const iTermSessionBecameKey = @"iTermSessionBecameKey";
NSString *const iTermCurrentSessionDidChange = @"iTermCurrentSessionDidChange";

// No user output/idle alerts for a few seconds after a window is resized because there will be bogus bg activity
const int POST_WINDOW_RESIZE_SILENCE_SEC = 5;

static CGFloat WithGrainDim(BOOL isVertical, NSSize size);
static CGFloat AgainstGrainDim(BOOL isVertical, NSSize size);
static void SetWithGrainDim(BOOL isVertical, NSSize* dest, CGFloat value);
static void SetAgainstGrainDim(BOOL isVertical, NSSize* dest, CGFloat value);

// Constants for saved window arrangement keys.
NSString *const TAB_ARRANGEMENT_ROOT = @"Root";
NSString *const TAB_ARRANGEMENT_VIEW_TYPE = @"View Type";
NSString *const VIEW_TYPE_SPLITTER = @"Splitter";
NSString *const VIEW_TYPE_SESSIONVIEW = @"SessionView";
NSString *const SPLITTER_IS_VERTICAL = @"isVertical";
NSString *const TAB_ARRANGEMENT_SPLITTER_FRAME = @"frame";
NSString *const TAB_ARRANGEMENT_SPLITTER_ID = @"Splitter ID";
NSString *const TAB_ARRANGEMENT_SESSIONVIEW_FRAME = @"frame";
NSString *const TAB_X = @"x";
NSString *const TAB_Y = @"y";
NSString *const TAB_WIDTH = @"width";
NSString *const TAB_HEIGHT = @"height";
NSString *const SUBVIEWS = @"Subviews";
NSString *const TAB_ARRANGEMENT_SESSION = @"Session";
static NSString* TAB_ARRANGEMENT_IS_ACTIVE = @"Is Active";
NSString *const TAB_ARRANGEMENT_ID = @"ID";  // only for maximize/unmaximize
static NSString* TAB_ARRANGEMENT_IS_MAXIMIZED = @"Maximized";
NSString *const TAB_ARRANGEMENT_TMUX_WINDOW_PANE = @"tmux window pane";
static NSString* TAB_ARRANGEMENT_COLOR = @"Tab color";  // DEPRECATED - Each PTYSession has its own tab color now
static NSString* TAB_ARRANGEMENT_TITLE_OVERRIDE = @"Title Override";
static NSString* TAB_GUID = @"Tab GUID";
static NSString* TAB_ARRANGEMENT_PINNED = @"Pinned";
static NSString* TAB_ARRANGEMENT_GROUP_ID = @"Tab Group ID";
static NSString* TAB_ARRANGEMENT_GROUP_NAME = @"Tab Group Name";
static NSString* TAB_ARRANGEMENT_GROUP_COLOR = @"Tab Group Color";
static NSString* TAB_ARRANGEMENT_GROUP_COLLAPSED = @"Tab Group Collapsed";
static NSString* TAB_ARRANGEMENT_GROUP_PARENT_ID = @"Tab Group Parent ID";
static NSString* TAB_ARRANGEMENT_GROUP_PARENT_NAME = @"Tab Group Parent Name";
static NSString* TAB_ARRANGEMENT_GROUP_PARENT_COLOR = @"Tab Group Parent Color";
static NSString* TAB_ARRANGEMENT_GROUP_PARENT_COLLAPSED = @"Tab Group Parent Collapsed";

// Floating panes are an additive sibling of the tiled tree. Older builds ignore them.
NSString *const TAB_ARRANGEMENT_FLOATING_PANES = @"Floating Panes";  // array, back to front
static NSString *const TAB_ARRANGEMENT_FLOATING_PANES_HIDDEN = @"Floating Panes Hidden";
// Keys of each floating pane record. Frames are in the container's visual coordinates (top left
// origin, y down), so they do not depend on the container's flippedness.
static NSString *const FLOATING_PANE_FRAME = @"Frame";
static NSString *const FLOATING_PANE_CONTAINER_SIZE = @"Container Size";
static NSString *const FLOATING_PANE_DESIRED_GRID_SIZE = @"Desired Grid Size";  // only if shrunk to fit
static NSString *const FLOATING_PANE_SAVED_FRAME = @"Saved Frame";  // only while maximized
NSString *const FLOATING_PANE_NODE = @"Node";  // same shape as a node in the tiled tree

static const BOOL USE_THIN_SPLITTERS = YES;

static void SwapSize(NSSize* size) {
    NSSize temp = *size;
    size->height = temp.width;
    size->width = temp.height;
}

static void SwapPoint(NSPoint* point) {
    NSPoint temp = *point;
    point->x = temp.y;
    point->y = temp.x;
}

// The "grain" runs perpendicular to the splitters. An example with isVertical==YES:
// +----------------+
// |     |     |    |
// |     |     |    |
// |     |     |    |
// +----------------+
//
// <------grain----->

// Tab status priority is determined by StatusPrioritySettings.shared.
// Lower values = higher priority. NSIntegerMax means no status.

static CGFloat WithGrainDim(BOOL isVertical, NSSize size) {
    return isVertical ? size.width : size.height;
}

static CGFloat AgainstGrainDim(BOOL isVertical, NSSize size) {
    return WithGrainDim(!isVertical, size);
}

static void SetWithGrainDim(BOOL isVertical, NSSize *dest, CGFloat value) {
    if (isVertical) {
        dest->width = value;
    } else {
        dest->height = value;
    }
}

static void SetAgainstGrainDim(BOOL isVertical, NSSize *dest, CGFloat value) {
    SetWithGrainDim(!isVertical, dest, value);
}

@interface PTYTab()<iTermObject, iTermFloatingPaneViewDelegate>
@property(nonatomic, strong) NSMapTable<SessionView *, PTYSession *> *viewToSessionMap;
@end

@implementation PTYTab {
    int _activityCounter;

    // Not really unique because it starts at 0 when the app is relaunched
    int _uniqueId;

    // Actually globally unique but rarely used.
    NSString *_guid;

    // See kPTYTab*State constants above.
    int _tabNumberForItermSessionId;

    // Owning tab view item
    __weak NSTabViewItem* tabViewItem_;

    __weak NSWindowController<iTermWindowController> *realParentWindow_;  // non-nil only if parent is PseudoTerminal*. Implements optional methods of protocol.
    FakeWindow* fakeParentWindow_;  // non-nil only if parent is FakeWindow*

    // The tab number that is observed by PSMTabBarControl.
    int objectCount_;

    // The icon to display in the tab. Observed by PSMTabBarControl.
    NSImage* icon_;

    // Whether the session is "busy". Observed by PSMTabBarControl.
    BOOL isProcessing_;

    // Does any session have new output?
    BOOL newOutput_;

    // Aggregated tab status from highest-priority session.
    iTermSessionTabStatus *_aggregatedTabStatus;
    // Set while a swap makes the incoming session active. The swap recomputes
    // the tab's status itself once the tab is consistent.
    BOOL _activatingSwappedInSession;
    BOOL _tabStatusWaitingProminent;
    // The kind of the icon -updateIcon last set. See -attentionCandidate.
    iTermTabIconKind _displayedIconKind;

    // Every tab's view. It is the tab view item's view and holds root_. In a native tab root_
    // fills it. In a tmux tab root_ can be smaller than it (see _tmuxContainer).
    iTermFlexibleView *_containerView;

    // YES when root_ is sized independently of _containerView, which then fills the space around
    // it. Only tmux tabs do this.
    BOOL _tmuxContainer;

    // The root of a tree of split views whose leaves are SessionViews.
    //
    // NSTabView -> NSTabViewItem -> container -> NSSplitView (root) -> ... -> SessionView -> etc.
    NSSplitView* root_;

    // Floating panes, back to front. Each is a sibling of root_ in the container, above it, and
    // holds a split view with one session view:
    //
    // container -> iTermFloatingPaneView -> PTYSplitView -> SessionView
    NSMutableArray<iTermFloatingPaneView *> *_floatingPanes;

    // tmux: the layout the floats were last placed from, with tmux's cells, and the tiled sessions
    // a layout change made floating, waiting to be adopted as floats.
    NSDictionary *_tmuxFloatParseTree;
    // While zoomed: the visible layout, which places the floats that show over zoom. nil otherwise.
    NSDictionary *_tmuxVisibleFloatParseTree;
    // While zoomed: the tiled pane tmux zoomed, which is not the active session when a float is.
    PTYSession *_tmuxZoomedSession;
    // While tmux has zoomed a float: its pane. It covers the tiled panes, so no tiled pane is
    // maximized and _tmuxZoomedSession is nil. nil otherwise.
    NSNumber *_tmuxZoomedFloatPane;
    NSMutableArray<PTYSession *> *_tmuxSessionsBecomingFloats;
    // What has happened in the hidden floats, shown on the hidden-floats indicator.
    iTermHiddenFloatingPanesActivity _hiddenFloatingPanesActivity;
    // Where a tmux float was when a move or resize began.
    NSRect _tmuxFloatDragStartFrame;
    VT100GridSize _tmuxFloatDragStartGrid;

    // Hides every float in the tab. Their sessions keep running.
    BOOL _floatingPanesHidden;

    // Hides floats for a moment (for example while picking a pane to move a session into) without
    // the effects of the hide toggle: focus, the indicator and saved state are unchanged.
    BOOL _floatingPanesTemporarilyHidden;

    // The active pane is maximized, meaning there are other panes that are hidden.
    BOOL isMaximized_;

    // Holds references to invisible session views. The key is a number that corresponds to the
    // TAB_ARRANGEMENT_ID in a saved arrangement. It is used when a split pane is maximized to
    // hold on to the SessionView's that are not currently visible. It used to be necessary to
    // prevent SessionView's from getting released, but now that PTYSession has a strong reference
    // to SessionView I'm not sure if we still need this.
    NSMutableDictionary<NSNumber *, SessionView *> *idMap_;

    NSDictionary* savedArrangement_;  // layout of splitters pre-maximize
    NSSize savedSize_;  // pre-maximize active session size.

    // If positive, then a tmux-originated resize is in progress and splitter
    // delegates won't interfere.
    int tmuxOriginatedResizeInProgress_;

    // The tmux controller used by all sessions in this tab.
    TmuxController *tmuxController_;

    // The last tmux parse tree
    NSMutableDictionary *parseTree_;
    NSMutableDictionary *visibleParseTree_;

    // Temporarily hidden live views (this is needed to hold a reference count).
    NSMutableArray *hiddenLiveViews_;  // SessionView objects

    // This tab broadcasts to all its sessions?
    BOOL broadcasting_;

    // Currently dragging a split pane in a tab that's also a tmux tab?
    BOOL _isDraggingSplitInTmuxTab;

    BOOL _resizingSplit;
    iTermSwiftyString *_tabTitleOverrideSwiftyString;

    NSInteger _numberOfSplitViewDragsInProgress;

    // Sessions whose program ended during a drag and that would have closed, if not for the drag.
    // They close when it ends.
    NSMutableArray<PTYSession *> *_sessionsWaitingForDragToClose;

    // If YES then force metal off. Does a hard reset when changing screens.
    BOOL _bounceMetal;
    // The outcome of the last updateUseMetal, so it can log only when its decision changes.
    BOOL _lastUseMetalDecision;
    iTermMetalUnavailableReason _lastLoggedMetalUnavailableReason;
    NSString *_temporarilyUnmaximizedSessionGUID;

    NSMutableArray<PTYSession *> *_sessionsWithDeferredFontChanges;
    iTermVariableScope<iTermTabScope> *_variablesScope;

    // Reading order of the panes, captured when a session is maximized, so
    // next/previous-pane keeps working while maximized (the live split geometry
    // is gone then). Stored as idMap_ keys rather than session GUIDs or raw
    // SessionViews: idMap_ is the structure every while-maximized mutation
    // already keeps current (peer swaps; synthetic-session teardown in
    // -showLiveSession:inPlaceOf:), so resolving the order through it survives a
    // pane getting a new GUID (Session > Restart Session, see -[PTYSession
    // replaceTerminatedShellWithNewInstance]) or a new SessionView (synthetic
    // sessions) without this snapshot drifting out of date. A raw-GUID or
    // raw-SessionView snapshot would silently stop resolving the changed pane
    // and break -sessionInDirection: (cmd-[ / cmd-]).
    NSArray<NSNumber *> *_orderedSessionIDs;
    iTermBuiltInFunctions *_methods;
    iTermTmuxOptionMonitor *_tmuxTitleMonitor;
    BOOL _pinned;
}

@synthesize parentWindow = parentWindow_;
@synthesize activeSession = activeSession_;
@synthesize broadcasting = broadcasting_;
@synthesize isMaximized = isMaximized_;
@synthesize tabViewItem = tabViewItem_;
@synthesize lockedSession = lockedSession_;

+ (NSImage *)bellImage {
    return [NSImage it_imageNamed:@"important" forClass:self.class];
}

+ (NSImage *)imageForNewOutputWithAppearance:(NSAppearance *)appearance {
    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    switch ((iTermPreferencesTabStyle)[appearance it_tabStyle:preferredStyle]) {
        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_COMPACT:
        case TAB_STYLE_MINIMAL:
            assert(NO);
            
        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
            return [NSImage it_imageNamed:@"NewOutput" forClass:self.class];
        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
            return [NSImage it_imageNamed:@"NewOutputForDarkTheme" forClass:self.class];
    }

    return [NSImage it_imageNamed:@"NewOutput" forClass:self.class];
}

+ (NSImage *)idleImageWithAppearance:(NSAppearance *)appearance {
    // There was a separate idle graphic, but I prefer NewOutput. The distinction is already drawn
    // because a spinner is present only while new output is being received. It's still in the git
    // repo, named "Idle.png".
    return [self imageForNewOutputWithAppearance:appearance];
}

+ (NSImage *)deadImageWithAppearance:(NSAppearance *)appearance {
    iTermPreferencesTabStyle preferredStyle = [iTermPreferences intForKey:kPreferenceKeyTabStyle];
    switch ((iTermPreferencesTabStyle)[appearance it_tabStyle:preferredStyle]) {
        case TAB_STYLE_AUTOMATIC:
        case TAB_STYLE_COMPACT:
        case TAB_STYLE_MINIMAL:
            assert(NO);
        case TAB_STYLE_LIGHT:
        case TAB_STYLE_LIGHT_HIGH_CONTRAST:
            return [NSImage it_imageNamed:@"dead" forClass:self.class];
        case TAB_STYLE_DARK:
        case TAB_STYLE_DARK_HIGH_CONTRAST:
            return [NSImage it_imageNamed:@"DeadForDarkTheme" forClass:self.class];
    }
    return [NSImage it_imageNamed:@"dead" forClass:self.class];
}

+ (void)_recursiveRegisterSessionsInArrangement:(NSDictionary *)arrangement {
    if ([arrangement[TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER]) {
        for (NSDictionary *subviewDict in arrangement[SUBVIEWS]) {
            [self _recursiveRegisterSessionsInArrangement:subviewDict];
        }
    } else {
        // Is a session view
        [PTYSession registerSessionInArrangement:arrangement[TAB_ARRANGEMENT_SESSION]];
    }
}

// The nodes of the floating panes in a tab arrangement. Each has the shape of a tiled tree node.
+ (NSArray<NSDictionary *> *)floatingNodesInArrangement:(NSDictionary *)arrangement {
    NSMutableArray<NSDictionary *> *nodes = [NSMutableArray array];
    for (NSDictionary *record in [NSArray castFrom:arrangement[TAB_ARRANGEMENT_FLOATING_PANES]]) {
        NSDictionary *node = [NSDictionary castFrom:[NSDictionary castFrom:record][FLOATING_PANE_NODE]];
        if (node) {
            [nodes addObject:node];
        }
    }
    return nodes;
}

// A copy of the arrangement with `transform` applied to the tiled root and to each float's node.
+ (NSDictionary *)arrangement:(NSDictionary *)arrangement
            transformingNodes:(NSDictionary *(^NS_NOESCAPE)(NSDictionary *node))transform {
    NSMutableDictionary *result = [arrangement mutableCopy];
    result[TAB_ARRANGEMENT_ROOT] = transform(arrangement[TAB_ARRANGEMENT_ROOT]);
    NSArray *records = [NSArray castFrom:arrangement[TAB_ARRANGEMENT_FLOATING_PANES]];
    if (records) {
        result[TAB_ARRANGEMENT_FLOATING_PANES] = [records mapWithBlock:^id(id record) {
            NSDictionary *dict = [NSDictionary castFrom:record];
            NSDictionary *node = [NSDictionary castFrom:dict[FLOATING_PANE_NODE]];
            if (!node) {
                return record;
            }
            NSMutableDictionary *copy = [dict mutableCopy];
            copy[FLOATING_PANE_NODE] = transform(node) ?: node;
            return copy;
        }];
    }
    return result;
}

+ (NSDictionary *)arrangementWithoutFloatingPanes:(NSDictionary *)arrangement {
    NSMutableDictionary *result = [arrangement mutableCopy];
    [result removeObjectForKey:TAB_ARRANGEMENT_FLOATING_PANES];
    [result removeObjectForKey:TAB_ARRANGEMENT_FLOATING_PANES_HIDDEN];
    return result;
}

// The record of the float holding the session with `guid`, or nil.
+ (NSDictionary *)floatingPaneRecordForSessionWithGUID:(NSString *)guid inArrangement:(NSDictionary *)arrangement {
    for (NSDictionary *record in [NSArray castFrom:arrangement[TAB_ARRANGEMENT_FLOATING_PANES]]) {
        NSDictionary *node = [NSDictionary castFrom:[NSDictionary castFrom:record][FLOATING_PANE_NODE]];
        if ([[PTYSession guidInArrangement:node[TAB_ARRANGEMENT_SESSION]] isEqualToString:guid]) {
            return record;
        }
    }
    return nil;
}

+ (void)registerSessionsInArrangement:(NSDictionary *)arrangement {
    [self _recursiveRegisterSessionsInArrangement:arrangement[TAB_ARRANGEMENT_ROOT]];
    for (NSDictionary *node in [self floatingNodesInArrangement:arrangement]) {
        [self _recursiveRegisterSessionsInArrangement:node];
    }
}

+ (void)registerBuiltInFunctions {
    [iTermMoveTabToWindowBuiltInFunction registerBuiltInFunction];
    [MoveSessionBuiltInFunction registerBuiltInFunction];
    [MoveSessionToNewTabBuiltInFunction registerBuiltInFunction];
    [iTermCloneSessionBuiltInFunction registerBuiltInFunction];
    [MoveSessionToNewWindowBuiltInFunction registerBuiltInFunction];
    [ApplyLayoutBuiltInFunction registerBuiltInFunction];
    [iTermFloatingPaneBuiltInFunctions registerBuiltInFunctions];
}

+ (NSSize)cellSizeForBookmark:(Profile *)bookmark {
    NSFont *font;

    font = [ITAddressBookMgr fontWithDesc:[bookmark objectForKey:KEY_NORMAL_FONT]
                         ligaturesEnabled:[iTermProfilePreferences boolForKey:KEY_ASCII_LIGATURES
                                                                    inProfile:bookmark]];
    const CGFloat hspace = [iTermProfilePreferences doubleForKey:KEY_HORIZONTAL_SPACING inProfile:bookmark];
    const CGFloat vspace = [iTermProfilePreferences doubleForKey:KEY_VERTICAL_SPACING inProfile:bookmark];
    return [PTYTextView charSizeForFont:font
                      horizontalSpacing:hspace
                        verticalSpacing:vspace];
}

+ (NSDictionary *)frameToDict:(NSRect)frame {
    return @{ TAB_X: @(frame.origin.x),
              TAB_Y: @(frame.origin.y),
              TAB_WIDTH: @(frame.size.width),
              TAB_HEIGHT: @(frame.size.height) };
}

+ (NSRect)dictToFrame:(NSDictionary*)dict {
    return NSMakeRect([[dict objectForKey:TAB_X] doubleValue],
                      [[dict objectForKey:TAB_Y] doubleValue],
                      [[dict objectForKey:TAB_WIDTH] doubleValue],
                      [[dict objectForKey:TAB_HEIGHT] doubleValue]);
}

+ (NSString *)htmlNameForColor:(NSColor *)color {
    return [NSString stringWithFormat:@"%02x%02x%02x",
            (int) (color.redComponent * 255.0),
            (int) (color.greenComponent * 255.0),
            (int) (color.blueComponent * 255.0)];
}

+ (NSColor *)colorForHtmlName:(NSString *)name {
    if (!name || [name length] != 6) {
        return nil;
    }
    unsigned int i;
    [[NSScanner scannerWithString:name] scanHexInt:&i];
    CGFloat r = (i >> 16) & 0xff;
    CGFloat g = (i >> 8) & 0xff;
    CGFloat b = (i >> 0) & 0xff;
    return [NSColor colorWithCalibratedRed:r / 255.0
                                     green:g / 255.0
                                      blue:b / 255.0
                                     alpha:1.0];
}

+ (NSSize)sizeForTmuxWindowWithAffinity:(NSString *)affinity
                             controller:(TmuxController *)controller {
    if (affinity != nil) {
        NSSet *siblings = [controller savedAffinitiesForWindow:affinity];
        NSSize size = [controller sizeOfSmallestWindowAmong:siblings];
        if (size.width != INFINITY && size.height != INFINITY) {
            return size;
        }
    }
    // Creating a new window, not a new tab.
    Profile *profile = controller.sharedProfile;
    if (!profile) {
        return NSMakeSize(80, 25);
    }
    const int columns = MIN(iTermMaxInitialSessionSize,
                            [iTermProfilePreferences intForKey:KEY_COLUMNS inProfile:profile]);
    const int rows = MIN(iTermMaxInitialSessionSize,
                         [iTermProfilePreferences intForKey:KEY_ROWS inProfile:profile]);
    return NSMakeSize(columns ?: 80, rows ?: 25);
}

#pragma mark - NSObject

- (instancetype)initWithSession:(PTYSession *)session
                   parentWindow:(NSWindowController<iTermWindowController> *)parentWindow {
    self = [super init];
    if (self) {
        PtyLog(@"PTYTab initWithSession - begin %p", self);
        [self commonInit];
        activeSession_ = session;
        [session setActivityCounter:@(_activityCounter++)];
        [[session view] setDimmed:NO];
        [self setRoot:[[PTYSplitView alloc] init]];
        PTYTab *oldTab = (PTYTab *)[session delegate];
        if (oldTab && [oldTab tmuxWindow] >= 0) {
            self.tmuxWindow = [oldTab tmuxWindow];
            tmuxController_ = [oldTab tmuxController];
            parseTree_ = oldTab->parseTree_;
            visibleParseTree_ = oldTab->visibleParseTree_;
            [tmuxController_ changeWindow:self.tmuxWindow tabTo:self];
            [self updateTmuxTitleMonitor];
        }
        if (parentWindow) {
            [self setParentWindow:parentWindow];
        }
        session.delegate = self;
        [root_ addSubview:[session view]];
        [self.viewToSessionMap setObject:session forKey:session.view];
        PtyLog(@"PTYTab initWithSession - end %p", self);
    }
    return self;
}

// This is used when restoring a window arrangement. A tree of splits and
// sessionviews is passed in but the sessionviews don't have sessions yet.
- (instancetype)initWithRoot:(NSSplitView *)root
                    sessions:(NSMapTable<SessionView *, PTYSession *> *)sessions {
    self = [super init];
    if (self) {
        PtyLog(@"PTYTab initWithRoot - begin %p", self);
        [self commonInit];
        [self setRoot:root];
        [PTYTab _recursiveSetDelegateIn:root_ to:self];
        for (SessionView *sessionView in [self tiledSessionViews]) {
            [self.viewToSessionMap setObject:[sessions objectForKey:sessionView] forKey:sessionView];
        }
        PtyLog(@"PTYTab initWithRoot - end %p", self);
    }
    return self;
}

- (void)commonInit {
    _guid = [[NSUUID UUID] UUIDString];
    self.viewToSessionMap = [[NSMapTable alloc] initWithKeyOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPersonality
                                                      valueOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPersonality
                                                          capacity:1];
    _tabNumberForItermSessionId = -1;
    hiddenLiveViews_ = [[NSMutableArray alloc] init];
    _containerView = [[iTermFlexibleView alloc] initWithFrame:NSZeroRect color:nil];
    _containerView.autoresizesSubviews = YES;
    _containerView.rootFillsBounds = YES;
    _floatingPanes = [[NSMutableArray alloc] init];
    __weak __typeof(self) weakTab = self;
    _containerView.sizeDidChange = ^(NSSize oldSize) {
        [weakTab containerDidChangeSizeFrom:oldSize];
    };
    _variables = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextTab
                                                   owner:self];
    _variables.primaryKey = @"id";
    _userVariables = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextTab
                                                       owner:self];
    _userVariables.isUserWritable = YES;
    [self.variablesScope setValue:_userVariables forVariableNamed:@"user"];
    [self.variablesScope setValue:[iTermVariables globalInstance] forVariableNamed:iTermVariableKeyGlobalScopeName];
    [self.variablesScope setValue:[@(self.uniqueId) stringValue] forVariableNamed:iTermVariableKeyTabID];

    self.tmuxWindow = -1;
    _sessionsWithDeferredFontChanges = [[NSMutableArray alloc] init];
    _fontChangeLayoutMemory = [[iTermFontChangeLayoutMemory alloc] init];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_refreshLabels:)
                                                 name:kUpdateLabelsNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateUseMetal)
                                                 name:iTermPowerManagerStateDidChange
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(metalSettingsDidChange:)
                                                 name:iTermMetalSettingsDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tmuxDidFetchSetTitlesStringOption:)
                                                 name:kTmuxControllerDidFetchSetTitlesStringOption
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(annotationVisibilityDidChange:)
                                                 name:iTermAnnotationVisibilityDidChange
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(showSessionStatusInTabSubtitleDidChange:)
                                                 name:iTermShowSessionStatusInTabSubtitleDidChange
                                               object:nil];
    for (NSNotificationName name in iTermStatusPrioritySettings.displayColorsNotificationNames) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(statusColorsDidChange:)
                                                     name:name
                                                   object:nil];
    }
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(snoozeDidChange:)
                                                 name:iTermSessionStatusController.snoozeDidChangeNotification
                                               object:nil];
    [iTermPreferenceDidChangeNotification subscribe:self selector:@selector(preferenceDidChange:)];
    _tabTitleOverrideSwiftyString = [[iTermSwiftyString alloc] initWithScope:self.variablesScope
                                                                  sourcePath:iTermVariableKeyTabTitleOverrideFormat
                                                             destinationPath:iTermVariableKeyTabTitleOverride
                                                          sideEffectsAllowed:NO];
    __weak __typeof(self) weakSelf = self;
    _tabTitleOverrideSwiftyString.observer = ^(NSString * _Nonnull newValue, NSError *error) {
        if (error) {
            RLog(@"%@: tab title override failed to evaluate: %@", weakSelf, error.localizedDescription);
            // Localization unneeded
            return [NSString stringWithFormat:@"🐞 %@", error.localizedDescription];
        }
        RLog(@"%@: tab title override evaluated to %@", weakSelf, RLogRedact(newValue, @"[title]"));
        [weakSelf updateTitleOverrideFromFormatVariable];
        return newValue;
    };
}

- (void)encodeWithCoder:(NSCoder *)coder {
    // NSTabViewItem called this in one crash. We don't have a decoder, but at least we can
    // avoid dying by implementing a do-nothing method. It doesn't seem to be common.
}

- (void)dealloc {
    // Post a notification
    [[NSNotificationCenter defaultCenter] postNotificationName:@"iTermTabClosing"
                                                        object:self
                                                      userInfo:nil];
    PtyLog(@"PTYTab dealloc");
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    for (id key in idMap_) {
        SessionView* aView = [idMap_ objectForKey:key];

        PTYSession* aSession = [self sessionForSessionView:aView];
        aSession.active = NO;
    }

    root_ = nil;
    _containerView = nil;
}

- (NSString *)description {
    if (self.tmuxTab) {
        return [NSString stringWithFormat:@"<%@: %p label=%@ objectCount=%@ tmuxWindow=%@ tmuxController=%@>",
                NSStringFromClass([self class]),
                self,
                tabViewItem_.label,
                @(objectCount_),
                @(self.tmuxWindow),
                self.tmuxController];
    }
    return [NSString stringWithFormat:@"<%@: %p label=%@ objectCount=%@>",
            NSStringFromClass([self class]),
            self,
            tabViewItem_.label,
            @(objectCount_)];
}

#pragma mark - NSCopying

- (id)copyWithZone:(NSZone *)zone {
    RLog(@"Making a copy of tab %@", self);
    NSDictionary *arrangement = [self arrangementForDuplication];
    PTYTab *theCopy = [PTYTab tabWithArrangement:arrangement
                                           named:nil
                                      inTerminal:[self realParentWindow]
                                 hasFlexibleView:_tmuxContainer
                                         viewMap:nil
                                      sessionMap:nil
                                  tmuxController:tmuxController_
                              partialAttachments:nil
                                reservedTabGUIDs:[NSSet set]
                                         options:nil];
    return theCopy;
}

#pragma mark - Everything else

- (void)setDelegate:(id<PTYTabDelegate>)delegate {
    _delegate = delegate;
    [self.variablesScope setValue:[delegate tabWindowVariables:self]
                 forVariableNamed:iTermVariableKeyTabWindow
                             weak:YES];
}

- (NSView *)rootView {
    return root_;
}

- (NSView *)realRootView {
    return _containerView;
}

- (BOOL)useSeparateStatusbarsPerPane {
    if (![iTermPreferences boolForKey:kPreferenceKeySeparateStatusBarsPerPane]) {
        return NO;
    }
    if (self.tmuxTab) {
        return NO;
    }
    return YES;
}

- (BOOL)updatePaneTitles {
    BOOL anyChange = NO;
    const BOOL showTitles = [iTermPreferences boolForKey:kPreferenceKeyShowPaneTitles];
    const BOOL forceTitles = showTitles && [iTermPreferences boolForKey:kPreferenceKeyShowPaneTitlesEvenIfOnlyOnePane];
    NSArray *sessions = [self sessions];
    const BOOL perPaneStatusBars = [self useSeparateStatusbarsPerPane];
    const BOOL statusBarsOnTop = (([iTermPreferences unsignedIntegerForKey:kPreferenceKeyStatusBarPosition] == iTermStatusBarPositionTop) &&
                                  perPaneStatusBars);
    const BOOL anySessionHasTopStatusBar = statusBarsOnTop && [sessions anyWithBlock:^BOOL(PTYSession *session) {
        return [iTermProfilePreferences boolForKey:KEY_SHOW_STATUS_BAR inProfile:session.profile];
    }];
    // A floating pane has a title bar, the grab handle, unless it is a borderless tmux float. Whether
    // tiled panes have one depends on the number of tiled panes, so a float appearing does not
    // change the layout.
    const BOOL shouldShowTiledTitles = forceTitles || (showTitles && [[self tiledSessions] count] > 1) || anySessionHasTopStatusBar;
    NSArray<PTYSession *> *floatingSessions = [self floatingSessions];
    for (PTYSession *aSession in sessions) {
        const BOOL isFloating = [floatingSessions containsObject:aSession];
        // Every change between tiled and floating ends here. Unchanged values are not re-sent.
        [aSession.variablesScope setValue:@(isFloating) forVariableNamed:iTermVariableKeySessionIsFloating];
        iTermFloatingPaneView *floatingPane = isFloating ? [self floatingPaneForSession:aSession] : nil;
        const BOOL shouldShowTitles = isFloating ? (floatingPane ? floatingPane.showsTitleBar : YES) : shouldShowTiledTitles;
        const BOOL shouldShowBottomStatusBar = (perPaneStatusBars &&
                                                !statusBarsOnTop &&
                                                [iTermProfilePreferences boolForKey:KEY_SHOW_STATUS_BAR
                                                                          inProfile:aSession.profile]);
        const BOOL changedTitle = [[aSession view] setShowTitle:shouldShowTitles
                                     adjustScrollView:![self isTmuxTab]];
        const BOOL changedBottomStatusBar = [aSession.view setShowBottomStatusBar:shouldShowBottomStatusBar
                                                                 adjustScrollView:!self.isTmuxTab];
        const BOOL changedToolbar = [aSession.view setToolbarItems:aSession.desiredToolbarItems];
        if (changedTitle || changedBottomStatusBar || changedToolbar) {
            if (![self isTmuxTab]) {
                if ([self fitSessionToCurrentViewSize:aSession]) {
                    anyChange = YES;
                }
            } else if (!isFloating) {
                // Get the proper size and return yes if it should change. tmux owns a float's
                // size and -placeTmuxFloatingPanes fits its frame around it.
                NSSize size = [self sessionSizeForViewSize:aSession];
                if (size.width != [aSession columns] ||
                    size.height != [aSession rows]) {
                    anyChange = YES;
                }
            }
        }
    }
    return anyChange;
}

// Applies -updatePaneTitles and, if it changed a session's dimensions on a tmux tab, renegotiates
// the window size with the server. Per-session decoration changes (title bar, workgroups toolbar)
// alter how many rows fit and tmux owns pane sizes, so it must be told. `reason` is for logging.
- (void)updatePaneTitlesRenegotiatingTmuxSizeIfNeeded:(NSString *)reason {
    if ([self updatePaneTitles] && [self isTmuxTab]) {
        DLog(@"PTYTab %@ triggering windowDidResize", reason);
        [tmuxController_ windowDidResize:realParentWindow_];
        // Title bars and toolbars change views' content areas; tmux refits only its clients.
        [self fitStandInsToTheirViews];
    }
}

- (void)numberOfSessionsDidChange {
    [self updatePaneTitlesRenegotiatingTmuxSizeIfNeeded:@"numberOfSessionsDidChange"];
    [self updateSessionOrdinals];
    [realParentWindow_ invalidateRestorableState];
    if (self.isBroadcasting) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermBroadcastDomainsDidChangeNotification object:nil];
    }
    // The aggregated tab status is a cached copy of the winning session's
    // status, otherwise refreshed only when a resident session changes its own
    // status (sessionTabStatusDidChange:). A session can join or leave the tab
    // while already carrying a status (closed, moved between tabs, reparented
    // by a workgroup, restored from an arrangement, …) without any such change,
    // which would leave the tab showing a stale or missing status. All of those
    // paths funnel through here, so recompute from the current sessions.
    [self updateAggregatedTabStatus];
    [_delegate numberOfSessionsDidChangeInTab:self];
}

- (void)updateSessionOrdinals {
    int i = 1;
    NSArray *orderedSessions = [self orderedSessions];
    for (PTYSession *aSession in orderedSessions) {
        if (i < 9) {
            aSession.view.ordinal = i++;
        } else {
            aSession.view.ordinal = 0;
        }
    }
    if (i == 9) {
        [(SessionView *)[[orderedSessions lastObject] view] setOrdinal:9];
    }
}

+ (void)_recursiveSetDelegateIn:(NSSplitView *)node to:(id)delegate {
    [node setDelegate:delegate];
    for (NSView *subView in [node subviews]) {
        if ([subView isKindOfClass:[NSSplitView class]]) {
            [PTYTab _recursiveSetDelegateIn:(NSSplitView *)subView to:delegate];
        }
    }
}

- (int)uniqueId {
    static int gNextId;
    if (!_uniqueId) {
        _uniqueId = ++gNextId;
    }
    return _uniqueId;
}

- (PTYSession *)sessionForSessionView:(SessionView *)sessionView {
    return [self.viewToSessionMap objectForKey:sessionView];
}

// The idMap_ key whose stashed SessionView is `view`, or nil. Used to record the
// maximized reading order (_orderedSessionIDs) by stable key rather than by a
// SessionView/GUID that a later swap could invalidate. Only meaningful while
// idMap_ is populated (i.e. maximized).
- (NSNumber *)idMapKeyForView:(SessionView *)view {
    for (NSNumber *key in idMap_) {
        if (idMap_[key] == view) {
            return key;
        }
    }
    return nil;
}

- (NSRect)absoluteFrame {
    NSRect result;
    result.origin = [root_ convertPoint:NSMakePoint(0, 0) toView:nil];
    result.origin = [[root_ window] pointToScreenCoords:result.origin];
    result.size = [root_ frame].size;
    return result;
}

// The label to put on the tab bar: the tab's resolved title plus the subtitle line.
- (NSString *)tabBarLabel {
    // Not activeSession.name. A tab title the user set by hand (Edit Tab Title) or
    // one from a profile's custom tab title belongs to the tab, not to any session,
    // and -updateTabTitleForCurrentSessionName: already resolves it into
    // iTermVariableKeyTabTitle. Reading the session name here is what let every
    // caller of -_refreshLabels: (a tab-status change, a subtitle change,
    // kUpdateLabelsNotification) replace the user's title with the profile name.
    // Issue 13072.
    //
    // The fallback covers the window before any title has been computed: every new
    // tab is drawn once from -setTabViewItem: before its name controller first
    // fires. It is nil-only on purpose -- an empty or whitespace-only title is a
    // value -updateTabTitleForCurrentSessionName: resolved and meant, so
    // second-guessing it here would recreate the disagreement this fix removes.
    NSString *title = self.title ?: [[self activeSession] name];
    return [self stringByAppendingSubtitleForActiveSession:title];
}

- (NSString *)stringByAppendingSubtitleForActiveSession:(NSString *)title {
    // Coalesce rather than guard: subtitle is nil when there is no active session
    // and %@ would draw the literal text “(null)”. The newline must stay
    // unconditional -- PSM splits the label on it, so "title\n" is how a stale
    // subtitle gets erased (issue 10143).
    NSString *subtitle = self.activeSession.subtitle ?: @"";
    NSString *statusText = [iTermSetTabStatusTrigger localizedStatusForDisplay:_aggregatedTabStatus.statusText];
    if (statusText.length > 0 && iTermUserDefaults.showSessionStatusInTabSubtitle) {
        if (subtitle.length > 0) {
            subtitle = [NSString stringWithFormat:@"%@ \u2013 %@", statusText, subtitle];
        } else {
            subtitle = statusText;
        }
    }
    return [NSString stringWithFormat:@"%@\n%@", title, subtitle];
}

- (void)_refreshLabels:(id)sender {
    if ([self activeSession]) {
        NSString *label = [self tabBarLabel];
        NSString *oldLabel = tabViewItem_.label;
        // -isEqualToString: is NO for a nil argument, so a missing old label counts as a change.
        const BOOL changed = !(oldLabel && [label isEqualToString:oldLabel]);
        [tabViewItem_ setLabel:label];
        [parentWindow_ setWindowTitle];
        if (changed) {
            // A tab bar search may need to show or hide this tab.
            [self.realParentWindow tabLabelDidChange:self];
        }
    }
}

- (void)setBell:(BOOL)flag {
    PtyLog(@"setBell:%d", (int)flag);
    [self updateHiddenFloatingPanesActivity];
    if (flag) {
        [self setState:kPTYTabBellState reset:0];
    } else {
        [self setState:0 reset:kPTYTabBellState];
    }
}

- (void)setState:(NSUInteger)flagsToSet reset:(NSUInteger)flagsToReset {
    NSUInteger before = _state;
    _state |= flagsToSet;
    _state &= ~flagsToReset;
    if (_state != before) {
        DLog(@"Set state of %@ from %@ to %@", self, @(before), @(_state));
        [self updateIcon];
        [_delegate tab:self didChangeToState:_state];
    }
}

// Which icon this tab shows. A collapsed tab group ranks its members by this
// (see iTermTabGroupAttention), so it must stay the single source of the
// precedence -updateIcon uses.
- (iTermTabIconKind)iconKind {
    if (_aggregatedTabStatus.hasActiveStatus &&
        _aggregatedTabStatus.hasIndicator &&
        iTermUserDefaults.showSessionStatusInTabSubtitle) {
        return iTermTabIconKindStatus;
    }
    if (_state & kPTYTabDeadState) {
        return iTermTabIconKindDead;
    }
    if (_state & kPTYTabBellState) {
        return iTermTabIconKindBell;
    }
    const BOOL showNewOutput = [iTermPreferences boolForKey:kPreferenceKeyShowNewOutputIndicator];
    if (showNewOutput && (_state & kPTYTabNewOutputState)) {
        return iTermTabIconKindNewOutput;
    }
    if (showNewOutput && (_state & kPTYTabIdleState)) {
        return iTermTabIconKindIdle;
    }
    return iTermTabIconKindNone;
}

// Describes the icon the tab is showing now, which is the one -updateIcon last
// set. That can differ from -iconKind: changing the new-output preference
// doesn't redraw existing tabs. A collapsed group ranks members by this and
// then draws the winner's -icon, so the two must agree.
- (iTermTabAttentionCandidate *)attentionCandidate {
    // A snoozed tab's status doesn't ask for attention.
    const iTermTabIconKind kind = (_displayedIconKind == iTermTabIconKindStatus && self.isSnoozed) ? iTermTabIconKindNone : _displayedIconKind;
    const NSInteger priority = (kind == iTermTabIconKindStatus) ? _aggregatedTabStatus.priority : 0;
    return [[iTermTabAttentionCandidate alloc] initWithKind:kind
                                            statusPriority:priority
                                                    isDead:(_state & kPTYTabDeadState) != 0
                                               ringingBell:(_state & kPTYTabBellState) != 0];
}

- (void)updateIcon {
    NSAppearance *appearance = self.realParentWindow.window.effectiveAppearance;
    _displayedIconKind = [self iconKind];
    switch (_displayedIconKind) {
        case iTermTabIconKindStatus:
            [self setIcon:self.isSnoozed ? [self snoozedTabStatusImage] : [self tabStatusDotImage]];
            break;
        case iTermTabIconKindDead:
            [self setIcon:[PTYTab deadImageWithAppearance:appearance]];
            break;
        case iTermTabIconKindBell:
            [self setIcon:[PTYTab bellImage]];
            break;
        case iTermTabIconKindNewOutput:
            [self setIcon:[PTYTab imageForNewOutputWithAppearance:appearance]];
            break;
        case iTermTabIconKindIdle:
            [self setIcon:[PTYTab idleImageWithAppearance:appearance]];
            break;
        case iTermTabIconKindNone:
            [self setIcon:nil];
            break;
    }
}

- (void)showSessionStatusInTabSubtitleDidChange:(NSNotification *)notification {
    [self _refreshLabels:nil];
    [self updateIcon];
}

// The colors a status is drawn in may have changed: an override was edited
// (live, while a color picker is open), or the list changed in a way that
// changes which entry a status matches. Only redraws: the label and window
// title do not depend on colors.
- (void)statusColorsDidChange:(NSNotification *)notification {
    if (!_aggregatedTabStatus.hasActiveStatus) {
        return;
    }
    [self updateIcon];
    [_delegate tabDidChangeTabStatus:self];
}

- (NSArray<NSString *> *)snoozableSessionIDs {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (PTYSession *session in self.sessions) {
        if (session.tabStatus.hasActiveStatus) {
            [ids addObject:session.guid];
        }
    }
    return ids;
}

- (BOOL)isSnoozed {
    NSArray<NSString *> *ids = self.snoozableSessionIDs;
    if (ids.count == 0) {
        return NO;
    }
    iTermSessionStatusController *controller = [iTermSessionStatusController instance];
    for (NSString *guid in ids) {
        if (![controller isSnoozedSessionID:guid]) {
            return NO;
        }
    }
    return YES;
}

- (void)snoozeDidChange:(NSNotification *)notification {
    NSSet<NSString *> *ids = notification.userInfo[iTermSessionStatusController.sessionIDsKey];
    BOOL mine = NO;
    for (PTYSession *session in self.sessions) {
        if ([ids containsObject:session.guid]) {
            mine = YES;
            break;
        }
    }
    if (!mine) {
        return;
    }
    if ([notification.userInfo[iTermSessionStatusController.wokenByStatusChangeKey] boolValue]) {
        // The status change that woke the session reaches
        // sessionTabStatusDidChange: next, which recomputes and may ring.
        // Recomputing here without ringing would record the new status as
        // already shown, so that change would never ring.
        DLog(@"Snooze of %@ ended by a status change; it will update then", self);
        return;
    }
    DLog(@"Snooze changed for %@", self);
    // Which pane's status the tab shows depends on snooze. This also updates
    // the icon and redraws a collapsed group that shows this tab's attention.
    // Snoozing can bring forward a status that has been waiting a while,
    // which isn't news, so no ring.
    [self updateAggregatedTabStatusMayRing:NO];
}

- (NSImage *)snoozedTabStatusImage {
    // In the color the user chose for the status, as the dot is.
    iTermSRGBColor srgb = _aggregatedTabStatus.displayIndicatorColor;
    NSColor *color = [NSColor colorWithSRGBRed:srgb.r green:srgb.g blue:srgb.b alpha:1];
    return [iTermSessionTabStatus snoozedImageWithColor:color size:16];
}

- (NSImage *)tabStatusDotImage {
    iTermSRGBColor srgb = _aggregatedTabStatus.displayIndicatorColor;
    NSColor *dotColor = [NSColor colorWithSRGBRed:srgb.r green:srgb.g blue:srgb.b alpha:1];
    BOOL isDark = [self.realParentWindow.window.effectiveAppearance
                   bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua]] != nil;
    return [iTermSessionTabStatus dotImageWithColor:dotColor
                                               size:16
                                        dotDiameter:8
                                          prominent:_tabStatusWaitingProminent
                                             isDark:isDark];
}

- (void)nameOfSession:(PTYSession *)session didChangeTo:(NSString*)newName {
    if ([self activeSession] == session) {
        [self updateTabTitleForCurrentSessionName:newName];
    }
}

- (void)updateTabTitleForCurrentSessionName:(NSString *)newName {
    NSString *const tmuxPrefix = [iTermAdvancedSettingsModel tmuxTitlePrefix];
    NSString *value = self.variablesScope.tabTitleOverride;
    // Localization unneeded: these only go to the log.
    NSString *source = @"override";
    if (value.length == 0) {
        if (self.tmuxTab) {
            NSString *tmuxWindowName = [self.variablesScope valueForVariableName:iTermVariableKeyTabTmuxWindowName];
            if (newName.length) {
                value = newName;
                source = @"session name (tmux)";
            } else if (tmuxWindowName.length) {
                value = [tmuxPrefix stringByAppendingString:tmuxWindowName];
                source = @"tmux window name";
            } else {
                // activeSession can be nil (see the non-tmux branch below).
                value = [tmuxPrefix stringByAppendingString:self.activeSession.name ?: @""];
                source = @"active session name (tmux)";
            }
        } else {
            // Fall back to the session's name rather than storing an empty tab
            // title, as the tmux branch above already does. newName is nil until
            // the session's name controller first evaluates -- a freshly split
            // pane, a tab still being built -- and an empty title would both draw
            // a blank tab and disagree with -tabBarLabel, whose only source used
            // to be -[PTYSession name]. Issue 13072.
            //
            // A session that deliberately blanks its title does not come through
            // here: -[iTermSessionNameController valueForInvocation:withResult:error:]
            // maps a blank result to @" ", a resolved value that is drawn as-is.
            //
            // -[PTYSession name] is never nil, but self.activeSession can be
            // (-setActiveSession:nil returns early and leaves tabViewItem_ alive),
            // and a nil value would remove tab.title from the scope and draw the
            // literal text “(null)” in the tab bar.
            value = newName.length ? newName : (self.activeSession.name ?: @"");
            source = newName.length ? @"session name" : @"active session name";
        }
    } else if (self.tmuxTab && ![value hasPrefix:tmuxPrefix]) {
        value = [tmuxPrefix stringByAppendingString:value];
    }
    NSString *const oldTitle = [self.variablesScope valueForVariableName:iTermVariableKeyTabTitle];
    const BOOL titleChanged = ![NSObject object:oldTitle isEqualToObject:value];
    if (titleChanged) {
        RLog(@"%@: tab title changes from %@ to %@ (from %@; override format is %@)",
             self, RLogRedact(oldTitle, @"[title]"), RLogRedact(value, @"[title]"), source, RLogRedact(self.variablesScope.tabTitleOverrideFormat, @"[title]"));
    }
    [self.variablesScope setValue:value forVariableNamed:iTermVariableKeyTabTitle];
    // Derive the label through -tabBarLabel rather than assembling it from `value`:
    // two derivations that can drift apart is how issue 13072 happened.
    [tabViewItem_ setLabel:[self tabBarLabel]];  // PSM uses bindings to bind the label to its title
    [self.realParentWindow tabTitleDidChange:self];
    if (titleChanged) {
        [[NSNotificationCenter defaultCenter] postNotificationName:PTYTab.titleDidChangeNotification
                                                            object:self];
    }
}

- (BOOL)isForegroundTab {
    return [[tabViewItem_ tabView] selectedTabViewItem] == tabViewItem_;
}

- (void)sessionDidChangeTmuxWindowNameTo:(NSString *)newName {
    [self setTmuxWindowName:newName];
}

- (void)makeActive {
    PTYSession *activeSession = [self activeSession];
    NSTabView *tabView = [self.realParentWindow tabView];
    if (tabView && [tabView indexOfTabViewItemWithIdentifier:self] == NSNotFound) {
        // E.g., tmux said its window became current just after the tab was closed here.
        // Selecting it would raise.
        RLog(@"Not making %@ active: its window's tab view no longer has it", self);
        return;
    }
    [tabView selectTabViewItemWithIdentifier:self];
    if ([self activeSession] != activeSession && [self.sessions containsObject:activeSession]) {
        [self setActiveSession:activeSession];
    }
}
- (void)willDeselectTab {
    RLog(@"willDeselectTab %@", self);
    for (PTYSession *session in self.sessions) {
        [session enclosingTabWillBeDeselected];
    }
}

- (void)didSelectTab {
    RLog(@"didSelectTab %@", self);
    // Use Transparency may have changed while this tab was in the background.
    [self updateFloatingPaneUnderlays];
    if (_tabStatusWaitingProminent) {
        _tabStatusWaitingProminent = NO;
        [self updateIcon];
    }
    [[iTermDockBadgeController sharedInstance] tabWasSelected:self];
    for (PTYSession *session in self.sessions) {
        [session enclosingTabDidBecomeSelected];
    }
    // A tab switch changes the focused session without changing any tab's
    // active pane, so setActiveSession: wouldn't otherwise register it. Stamp
    // the now-focused session (coalesced) for cross-window Open Quickly MRU.
    [[iTermFocusOrder sharedInstance] setNeedsUpdate];
}

- (void)sessionSelectContainingTab {
    [self makeActive];
}

- (BOOL)sessionInitiatedResize:(PTYSession *)session width:(int)width height:(int)height {
    return [parentWindow_ sessionInitiatedResize:session width:width height:height];
}

- (void)addSession:(PTYSession *)session toRestorableSession:(iTermRestorableSession *)restorableSession {
    RLog(@"Add %@ to restorable session", session);
    NSArray *sessions = restorableSession.sessions ?: @[];
    restorableSession.sessions = [sessions arrayByAddingObject:session];
    restorableSession.terminalGuid = self.realParentWindow.terminalGuid;
    restorableSession.tabUniqueId = self.uniqueId;
    restorableSession.arrangement = self.arrangement;
    restorableSession.group = kiTermRestorableSessionGroupSession;
    [realParentWindow_ storeWindowStateInRestorableSession:restorableSession];
}

- (void)setActiveSession:(PTYSession *)session {
    [self setActiveSession:session updateActivityCounter:YES];
}

- (void)setActiveSessionRestoringFocus:(PTYSession *)session {
    const BOOL reinstalled = (session == activeSession_);
    [self setActiveSession:session];
    if (reinstalled && [realParentWindow_ currentTab] == self) {
        [[realParentWindow_ window] makeFirstResponder:[session mainResponder]];
    }
}

- (void)setActiveSession:(PTYSession *)session updateActivityCounter:(BOOL)updateActivityCounter {
    PtyLog(@"PTYTab setActiveSession:%p", session);
    if (activeSession_ &&  activeSession_ != session && [activeSession_ dvr]) {
        [realParentWindow_ closeInstantReplay:self orTerminateSession:NO];
    }
    BOOL changed = session != activeSession_;
    PTYSession *previous = activeSession_;
    if (changed && updateActivityCounter) {
        [activeSession_ setActivityCounter:@(_activityCounter++)];
        [session setActivityCounter:@(_activityCounter++)];
    }
    activeSession_ = session;
    if (_floatingPanesHidden && [self sessionIsFloating:session]) {
        // Focus entering a float shows the floats.
        [self setFloatingPanesHidden:NO];
    }
    [self updateFloatingPaneOutlines];
    if (activeSession_ == nil) {
        [self recheckBlur];
        [self.variablesScope setValue:nil forVariableNamed:iTermVariableKeyTabCurrentSession];
        return;
    }
    // Recompute the title (and the label) before anything below observes the
    // change: -setWindowTitle reads it, and so do the iTermSessionBecameKey
    // observers and -[PseudoTerminal tabActiveSessionDidChange], which re-renders
    // the touch bar's tab labels. Issue 13072.
    [self updateTabTitle];
    if (changed) {
        [parentWindow_ setWindowTitle];
        if ([realParentWindow_ currentTab] == self) {
            // If you set a textview in a non-current tab to the first responder and
            // then close that tab, it crashes with NSTextInput calling
            // -[PTYTextView respondsToSelector:] on a deallocated instance of the
            // first responder. This kind of hacky workaround keeps us from making
            // a invisible textview the first responder.
            [[realParentWindow_ window] makeFirstResponder:[session mainResponder]];
        }
        [realParentWindow_ setDimmingForSessions];
        // The active pane in this tab changed, so the focused session may have
        // changed. Stamp it (coalesced) for cross-window Open Quickly MRU. Not
        // gated on updateActivityCounter: even cmd-[/] navigation moves focus,
        // and focus order is what Open Quickly ranks by. The per-tab
        // _activityCounter above stays gated to preserve cmd-[/] toggling.
        [[iTermFocusOrder sharedInstance] setNeedsUpdate];
    }
    // TODO: It's dangerous to call refresh here because it causes side effects to run.
    // I need to audit every call to refresh and remove them all if possible.
    // I don't know why this one is here. It has been here since the beginning of time.
    /*
    for (PTYSession *aSession in [self sessions]) {
        [[aSession textview] refresh];
        [[aSession textview] requestDelegateRedraw];
    }
     */
    [self updateLabelAttributes];
    [self.variablesScope setValue:activeSession_.variables forVariableNamed:iTermVariableKeyTabCurrentSession];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermSessionBecameKey
                                                        object:activeSession_
                                                      userInfo:@{ @"changed": @(changed) }];
    // If the active session changed in the active tab in the key window then update the
    // focused state of all sessions in that window.
    if ([[self realParentWindow] currentTab] == self &&
        [[[self realParentWindow] window] isKeyWindow]) {
      for (PTYSession *aSession in [[self realParentWindow] allSessions]) {
        [aSession setFocused:(aSession == session)];
      }
    }

    // Update active pane borders for all sessions in this tab
    if (changed) {
        for (PTYSession *aSession in [self sessions]) {
            [aSession.view updateActivePaneBorder];
        }
    }

    [realParentWindow_ invalidateRestorableState];

    // Focus moving between this tab's panes: the focused pane's status
    // usually wins, so recompute, without a ring since it isn't news. A swap
    // recomputes on its own once the tab is consistent, and its incoming
    // status may ring. When the previous session has left the tab (a pane
    // closed), the tab recomputes as its membership changes.
    if (changed && !_activatingSwappedInSession && previous && [self.sessions containsObject:previous]) {
        [self updateAggregatedTabStatusMayRing:NO];
    }
    if (changed) {
        [[self realParentWindow] tabActiveSessionDidChange];
        // Rich content follows the active session.
        [_delegate tabDidChangeRichContent:self];
        [self.delegate tab:self
        setBackgroundImage:self.activeSession.backgroundImage
                      mode:self.activeSession.backgroundImageMode
           backgroundColor:self.activeSession.effectiveProcessedBackgroundColor];
    }

    [[self realParentWindow] updateTabColors];
    [self recheckBlur];

    if (!session.exited) {
        DLog(@"Clear dead state");
        [self setState:0 reset:kPTYTabDeadState];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermCurrentSessionDidChange
                                                        object:activeSession_
                                                      userInfo:nil];
}

// See _activatingSwappedInSession.
- (void)activateSwappedInSession:(PTYSession *)session {
    const BOOL saved = _activatingSwappedInSession;
    _activatingSwappedInSession = YES;
    [self setActiveSession:session];
    _activatingSwappedInSession = saved;
}

- (void)restoreActiveSessionFirstResponder {
    if (!activeSession_) {
        return;
    }
    if ([realParentWindow_ currentTab] != self) {
        // Don't make a non-current tab's textview the first responder.
        // See setActiveSession:updateActivityCounter: for the crash this
        // avoids.
        return;
    }
    [[realParentWindow_ window] makeFirstResponder:[activeSession_ mainResponder]];
}

- (void)sessionActivate:(PTYSession *)session {
    if (self.activeSession == session) {
        return;
    }
    const BOOL wasMaximized = isMaximized_;
    if (wasMaximized) {
        [self unmaximize];
    }
    [self setActiveSession:session];
    if (wasMaximized) {
        [self maximize];
    }
}

// Do a depth-first search for a leaf with viewId==requestedId. Returns nil if not found under 'node'.
- (SessionView *)_recursiveSessionViewWithId:(int)requestedId atNode:(NSSplitView *)node {
    for (NSView *v in [node subviews]) {
        if ([v isKindOfClass:[NSSplitView class]]) {
            SessionView *sv = [self _recursiveSessionViewWithId:requestedId atNode:(NSSplitView *)v];
            if (sv) {
                return sv;
            }
        } else {
            SessionView *sv = (SessionView *)v;
            if ([sv viewId] == requestedId) {
                return sv;
            }
        }
    }
    return nil;
}

- (PTYSession *)sessionWithViewId:(int)viewId {
    SessionView *sv = [self _recursiveSessionViewWithId:viewId atNode:root_];
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        if (sv) {
            break;
        }
        sv = [self _recursiveSessionViewWithId:viewId atNode:pane.splitView];
    }
    return [self sessionForSessionView:sv];
}

- (NSPoint)rootRelativeOriginOfSession:(PTYSession *)session {
    if (!isMaximized_) {
        return [root_ convertPoint:session.view.frame.origin
                          fromView:session.view.superview];
    } else {
        return session.savedRootRelativeOrigin;
    }
}

- (NSArray *)orderedSessions {
    if ([iTermAdvancedSettingsModel navigatePanesInReadingOrder]) {
        // Reading order means nothing for panes that overlap, so floats come after the tiled panes,
        // back to front.
        NSArray<PTYSession *> *floating = [self floatingSessions];
        if (self.isMaximized) {
            NSArray<PTYSession *> *tiled = [_orderedSessionIDs mapWithBlock:^id(NSNumber *idMapKey) {
                SessionView *sessionView = idMap_[idMapKey];
                return sessionView ? [self sessionForSessionView:sessionView] : nil;
            }];
            return [tiled arrayByAddingObjectsFromArray:floating];
        }
        BOOL useTrueReadingOrder = !root_.isVertical;
        NSArray<PTYSession *> *tiled = [[self tiledSessions] sortedArrayUsingComparator:^NSComparisonResult(id obj1, id obj2) {
            NSPoint origin1 = [self rootRelativeOriginOfSession:obj1];
            NSPoint origin2 = [self rootRelativeOriginOfSession:obj2];
            if (useTrueReadingOrder) {
                // True reading order--top to bottom, then left to right.
                if (fabs(origin1.y - origin2.y) < 1) {
                    return [@(origin1.x) compare:@(origin2.x)];
                } else {
                    return [@(origin1.y) compare:@(origin2.y)];
                }
            } else {
                // Inverted reading order. Left to right, then top to bottom.
                // Generally makes more sense when the root split is vertical.
                if (fabs(origin1.x - origin2.x) < 1) {
                    return [@(origin1.y) compare:@(origin2.y)];
                } else {
                    return [@(origin1.x) compare:@(origin2.x)];
                }
            }
        }];
        return [tiled arrayByAddingObjectsFromArray:floating];
    } else {
        return [[self sessions] sortedArrayUsingComparator:^NSComparisonResult(id obj1, id obj2) {
            PTYSession *session1 = obj1;
            PTYSession *session2 = obj2;
            return [session1.activityCounter compare:session2.activityCounter];
        }];
    }
}

- (void)setActiveSessionPreservingMaximization:(PTYSession *)session {
    DLog(@"%@", session);
    // Not the active session, which can be a float over the zoomed pane.
    PTYSession *const zoomedSession = [self sessionToMaximize];
    const BOOL maximize = [self shouldMoveTmuxZoomFromSession:zoomedSession toSession:session];
    if (maximize) {
        DLog(@"Set maximize to YES");
        [zoomedSession toggleTmuxZoom];
    }
    // A float stays visible over the maximized pane, so it is activated where it is. Swapping its
    // view into root_ would pull it into the tiled layout.
    iTermFloatingPaneView *floatingPane = [self floatingPaneForSession:session];
    if (isMaximized_ && !floatingPane) {
        [root_ replaceSubview:[[root_ subviews] objectAtIndex:0]
                         with:[session view]];
    }
    if (floatingPane) {
        // Revealing a float raises it; becoming active shows the floats if they were hidden.
        [self bringFloatingPaneToFront:floatingPane];
    }
    // -reveal is the only caller path and every -reveal site is an explicit
    // user-initiated jump, so bump the per-tab activity counter (for cmd-[/]).
    // The cross-window Open Quickly MRU ordinal is handled separately by the
    // coalesced focused-session stamp setActiveSession: schedules.
    [self setActiveSession:session updateActivityCounter:YES];
    if (maximize) {
        [self.activeSession toggleTmuxZoom];
    }
}

- (BOOL)sessionBelongsToHotkeyWindow:(PTYSession *)session {
    return [self.delegate tabBelongsToHotkeyWindow:self];
}

- (void)sessionSwapWithSessionInDirection:(int)direction {
    PTYSession *session = [self sessionInDirection:direction];
    if (session == self.activeSession || !session) {
        return;
    }
    [self swapSession:self.activeSession withSession:session];
}

- (PTYSession *)sessionInDirection:(int)offset {
    DLog(@"offset=%@", @(offset));
    NSArray *orderedSessions = [self orderedSessions];
    NSUInteger index = [orderedSessions indexOfObject:[self activeSession]];
    if (index == NSNotFound) {
        // Should not happen: the active session is always a registered pane, and
        // -orderedSessions re-derives sessions from the live SessionViews. Log
        // loudly if the maximized snapshot ever drifts out of sync again.
        RLog(@"sessionInDirection: activeSession %@ (guid=%@) not found in orderedSessions. "
             @"isMaximized=%@ activeIsTrackedPane=%@ activeKeyInSnapshot=%@ "
             @"orderedSessions=%@ sessions=%@ orderedSessionIDs=%@",
             self.activeSession, self.activeSession.guid, @(isMaximized_),
             @([[self sessions] containsObject:self.activeSession]),
             @([_orderedSessionIDs containsObject:[self idMapKeyForView:self.activeSession.view]]),
             orderedSessions, [self sessions], _orderedSessionIDs);
        return nil;
    }
    index = (index + orderedSessions.count + offset) % orderedSessions.count;
    return orderedSessions[index];
}

- (void)activateSessionInDirection:(int)offset {
    DLog(@"offset=%@", @(offset));
    [self unmaximizeTemporarilyAndActivate:^PTYSession *{
        return [self sessionInDirection:offset];
    }];
}

- (void)unmaximizeTemporarilyAndActivate:(PTYSession *(^)(void))sessionPicker {
    // Toggling zoom only sends tmux a command, so picking first sees the same state.
    PTYSession *session = sessionPicker();
    DLog(@"%@", session);
    // Not the active session, which can be a float over the zoomed pane.
    PTYSession *const zoomedSession = [self sessionToMaximize];
    const BOOL maximize = [self shouldMoveTmuxZoomFromSession:zoomedSession toSession:session];
    if (maximize) {
        DLog(@"Set maximize to YES");
        [zoomedSession toggleTmuxZoom];
    }
    if (session) {
        if (isMaximized_ && ![self sessionIsFloating:session]) {
            [root_ replaceSubview:[[root_ subviews] objectAtIndex:0]
                             with:session.view];
        }
        [self setActiveSession:session updateActivityCounter:NO];
    }
    if (maximize) {
        [self.activeSession toggleTmuxZoom];
    }
}

- (void)previousSession {
    [self activateSessionInDirection:-1];
}

- (void)nextSession {
    [self activateSessionInDirection:1];
}

- (int)indexOfSessionView:(SessionView*)sessionView {
    return [[self sessionViews] indexOfObject:sessionView];
}

- (NSWindowController<iTermWindowController> *)realParentWindow {
    return realParentWindow_;
}

- (NSColor *)flexibleViewColor {
    if ([realParentWindow_ anyFullScreen] && [iTermAdvancedSettingsModel useBlackFillerColorForTmuxInFullScreen]) {
        return [NSColor blackColor];
    }

    NSColor *backgroundColor = [self.activeSession.screen.colorMap colorForKey:kColorMapBackground];
    CGFloat components[4];
    [backgroundColor getComponents:components];
    CGFloat mix;
    if (backgroundColor.brightnessComponent < 0.5) {
        mix = 1;
    } else {
        mix = 0;
    }
    const CGFloat a = 0.1;
    for (int i = 0; i < 3; i++) {
        components[i] = a * mix + (1 - a) * components[i];
    }
    const CGFloat alpha = self.realParentWindow.useTransparency ? (1.0 - self.activeSession.transparency) : 1.0;
    return [NSColor colorWithCalibratedRed:components[0] green:components[1] blue:components[2] alpha:alpha];
}

- (void)updateFlexibleViewColors {
    if (!_tmuxContainer) {
        return;
    }
    Profile *profile = [self.tmuxController profileForWindow:self.tmuxWindow];
    NSSize cellSize = [PTYTab cellSizeForBookmark:profile];
    const NSSize delta = NSMakeSize(_containerView.frame.size.width - root_.frame.size.width,
                                    _containerView.frame.size.height - root_.frame.size.height);
    if (![realParentWindow_ anyFullScreen] &&
        delta.width >= 0 && delta.width < cellSize.width &&
        delta.height >= 0 && delta.height < cellSize.height) {
        DLog(@"Root is slightly smaller than flexible view so use terminal background color for flexible view's background");
        // Root is just slightly smaller than flexibleView, by less than the size of a character.
        // Set flexible view's color to the default background color for tmux tabs.
        NSColor *bgColor = [iTermProfilePreferences colorForKey:KEY_BACKGROUND_COLOR
                                                           dark:root_.effectiveAppearance.it_isDark
                                                        profile:profile];
        if ([self.delegate tabShouldUseTransparency:self]) {
            CGFloat alpha = 1.0 - [iTermProfilePreferences floatForKey:KEY_TRANSPARENCY inProfile:profile];
            if (alpha < 1) {
                bgColor = [bgColor colorWithAlphaComponent:alpha];
            }
        }


        [_containerView setColor:bgColor];
    } else {
        // Fullscreen, overly large flexible view, or exact size flex view.
        [_containerView setColor:[self flexibleViewColor]];
    }
}

- (void)setParentWindow:(NSWindowController<iTermWindowController> *)theParent {
    // Parent holds a reference to us (indirectly) so we mustn't reference it.
    if (parentWindow_ && theParent && parentWindow_ != theParent) {
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermTabDidChangeWindowNotification object:self];
    }
    parentWindow_ = realParentWindow_ = theParent;
    [self updateFlexibleViewColors];
    for (PTYSession *session in self.sessions) {
        [session useTransparencyDidChange];
        [session didMoveSession];
        // The new window may have different rich tab content settings.
        [session updateTabContent];
    }
}

- (void)setFakeParentWindow:(FakeWindow *)theParent {
    parentWindow_ = fakeParentWindow_ = theParent;
}

- (void)setLockedSession:(PTYSession*)lockedSession {
    PtyLog(@"PTYTab setLockedSession:%p", lockedSession);
    lockedSession_ = lockedSession;
}

- (void)setTabViewItem:(NSTabViewItem *)theTabViewItem {
    PtyLog(@"PTYTab setTabViewItem:%p", theTabViewItem);
    // The tab view item holds a reference to us. So we don't hold a reference to it.
    tabViewItem_ = theTabViewItem;
    if (theTabViewItem != nil) {
        // While Lion-restoring windows, there may be no active session.
        if ([self activeSession]) {
            [tabViewItem_ setLabel:[self tabBarLabel]];
        } else {
            [tabViewItem_ setLabel:@""];
        }
        [tabViewItem_ setView:_containerView];
    }
}

- (int)number {
    return [[tabViewItem_ tabView] indexOfTabViewItem:tabViewItem_];
}

- (int)tabNumber {
    return objectCount_;
}

- (NSImage *)psmTabGraphic {
    return self.activeSession.tabGraphic;
}

- (NSColor *)psmTabStatusSubtitleColor {
    if (!_aggregatedTabStatus.hasActiveStatus ||
        !_aggregatedTabStatus.hasDisplayStatusTextColor ||
        _aggregatedTabStatus.statusText.length == 0 ||
        !iTermUserDefaults.showSessionStatusInTabSubtitle) {
        return nil;
    }
    iTermSRGBColor c = _aggregatedTabStatus.displayStatusTextColor;
    return [NSColor colorWithSRGBRed:c.r green:c.g blue:c.b alpha:1];
}

- (int)objectCount {
    return [iTermPreferences boolForKey:kPreferenceKeyHideTabNumber] ? 0 : objectCount_;
}

- (void)setObjectCount:(int)value {
    if (objectCount_ == value) {
        return;
    }
    objectCount_ = value;
    [_delegate tab:self didChangeObjectCount:self.objectCount];
}

- (NSImage *)icon {
    return icon_;
}

- (void)setIcon:(NSImage *)anIcon {
    icon_ = anIcon;
    [_delegate tab:self didChangeIcon:anIcon];
}

- (BOOL)realIsProcessing {
    return isProcessing_;
}

- (BOOL)isProcessing {
    return (![iTermPreferences hideTabActivityIndicator] &&
            isProcessing_ &&
            ![self isForegroundTab]);
}

- (void)setIsProcessing:(BOOL)aFlag {
    if (aFlag != isProcessing_) {
        DLog(@"Set processing flag of %@ from %@ to %@", self, @(isProcessing_), @(aFlag));
        isProcessing_ = aFlag;
        [_delegate tab:self didChangeProcessingStatus:self.isProcessing];
    }
}

- (BOOL)anySessionIsProcessing {
    for (PTYSession *session in self.sessions) {
        if (session.isProcessing) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)anySessionHasNewOutput:(BOOL *)okToNotify {
    *okToNotify = NO;
    BOOL result = NO;
    for (PTYSession* session in [self sessions]) {
        if ([session newOutput]) {
            if ([session shouldPostUserNotification]) {
                *okToNotify = YES;
            }
            result = YES;
        }
    }
    return result;
}

- (NSArray<PTYSession *> *)sessionsAtTop {
    if (isMaximized_) {
        return @[self.activeSession];
    }
    return [self.tiledSessions minimumsWithComparator:^NSComparisonResult(PTYSession *_Nonnull session1, PTYSession *_Nonnull session2) {
        const CGFloat y1 = round(NSMinY([root_ convertRect:session1.view.bounds fromView:session1.view]));
        const CGFloat y2 = round(NSMinY([root_ convertRect:session2.view.bounds fromView:session2.view]));
        return [@(y1) compare:@(y2)];
    }];
}

- (NSArray<PTYSession *> *)sessionsAtLeft {
    if (isMaximized_) {
        return @[self.activeSession];
    }
    return [self.tiledSessions minimumsWithComparator:^NSComparisonResult(PTYSession *_Nonnull session1, PTYSession *_Nonnull session2) {
        const CGFloat y1 = round(NSMinX([root_ convertRect:session1.view.bounds fromView:session1.view]));
        const CGFloat y2 = round(NSMinX([root_ convertRect:session2.view.bounds fromView:session2.view]));
        return [@(y1) compare:@(y2)];
    }];
}

- (NSArray<PTYSession *> *)sessionsAtRight {
    if (isMaximized_) {
        return @[self.activeSession];
    }
    return [self.tiledSessions maximumsWithComparator:^NSComparisonResult(PTYSession *_Nonnull session1, PTYSession *_Nonnull session2) {
        const CGFloat x1 = round(NSMaxX([root_ convertRect:session1.view.bounds fromView:session1.view]));
        const CGFloat x2 = round(NSMaxX([root_ convertRect:session2.view.bounds fromView:session2.view]));
        return [@(x1) compare:@(x2)];
    }];
}

- (NSArray<PTYSession *> *)sessionsAtBottom {
    if (isMaximized_) {
        return @[self.activeSession];
    }
    return [self.tiledSessions maximumsWithComparator:^NSComparisonResult(PTYSession *_Nonnull session1, PTYSession *_Nonnull session2) {
        const CGFloat y1 = round(NSMaxY([root_ convertRect:session1.view.bounds fromView:session1.view]));
        const CGFloat y2 = round(NSMaxY([root_ convertRect:session2.view.bounds fromView:session2.view]));
        return [@(y1) compare:@(y2)];
    }];
}

// The following adjacency code works on this thesis:
//
// B is adjacent-right-of A if:
//   B != A, AND
//   B.bottom >= A.top, AND
//   B.top < A.bottom, AND
//   B.left >= A.right, AND
//   No C exists where:
//     C != A, AND
//     C != B, AND
//     C.bottom >= A.top, AND
//     C.top < A.bottom, AND
//     C.bottom >= B.top, AND
//     C.top < B.bottom, AND
//     C.left >= A.right, AND
//     C.right < B.left, AND
//
// To select adjacent-right-of instead of adjacent-left-of, multiply use -1*right where it says left and -1*left where it says right.
// To select adjacent-below instead of adjacent-right-of, swap all axes.
// To select adjacent-above instead of adjacent-right-of, first swap all axes and then use -right and -left in place of left and right.
//
// As an example:
//
// +-------+------+----+
// |       |   X1 |    |
// |   A   +------+ x3 |
// |       |   X2 |    |
// +-------+------+----+
// |           D       |
// +-------------------+
//
// X1, X2, and X3 all sit "in the projection" of A, looking right.
// D does not and can be ignored.
//
// For each B in {X1, X2, X3} we check if any C sits between A and B.
// X1 sits between A and X3, so X3 is not adjacent-right-of A.
// X1 and X2 have no such C, so they are adjacent-right-of A.
// We did not consider D since it isn't in the projection.

- (NSArray<PTYSession *> *)sessionsSatisfying:(BOOL (^)(PTYSession *otherSession))condition {
    return [self.tiledSessions filteredArrayUsingBlock:^BOOL(PTYSession *anObject) {
        return condition(anObject);
    }];
}

- (NSArray<PTYSession *> *)sessionsInProjectionOfSession:(PTYSession *)aSession
                                       verticalDirection:(BOOL)verticalDirection
                                                   after:(BOOL)after {
    NSRect aRect = [root_ convertRect:aSession.view.frame fromView:aSession.view.superview];
    if (verticalDirection) {
        SwapSize(&aRect.size);
        SwapPoint(&aRect.origin);
    }

    const CGFloat aTop = NSMinY(aRect);
    const CGFloat aBottom = NSMaxY(aRect);
    const CGFloat safetyMargin = 1;

    return [self sessionsSatisfying:^BOOL(PTYSession *b) {
        if (b == aSession) {
            return NO;
        }
        NSRect bRect = [self->root_ convertRect:b.view.frame fromView:b.view.superview];
        if (verticalDirection) {
            SwapSize(&bRect.size);
            SwapPoint(&bRect.origin);
        }

        const CGFloat bTop = NSMinY(bRect);
        const CGFloat bBottom = NSMaxY(bRect);

        const CGFloat bLeft = after ? NSMinX(bRect) : -NSMaxX(bRect);
        const CGFloat aRight = after ? NSMaxX(aRect) : -NSMinX(aRect);

        return (bBottom >= aTop + safetyMargin &&
                bTop + safetyMargin < aBottom &&
                bLeft >= aRight);
    }];
}

- (NSArray<PTYSession *> *)sessionsAdjacentToSession:(PTYSession *)aSession
                                         verticalDir:(BOOL)verticalDir
                                               after:(BOOL)after {
    NSArray<PTYSession *> *bCandidates = [self sessionsInProjectionOfSession:aSession verticalDirection:verticalDir after:after];
    return [bCandidates filteredArrayUsingBlock:^BOOL(PTYSession *b) {
        BOOL cExists = [bCandidates anyWithBlock:^BOOL(PTYSession *cCandidate) {
            return [self session:cCandidate sitsBetween:aSession andSession:b verticalDir:verticalDir after:after];
        }];
        return !cExists;
    }];
}

- (BOOL)session:(PTYSession *)c sitsBetween:(PTYSession *)a andSession:(PTYSession *)b verticalDir:(BOOL)verticalDir after:(BOOL)after {
    if (c == a || c == b) {
        return NO;
    }
    NSRect aRect = [root_ convertRect:a.view.frame fromView:a.view.superview];
    NSRect bRect = [root_ convertRect:b.view.frame fromView:b.view.superview];
    NSRect cRect = [root_ convertRect:c.view.frame fromView:c.view.superview];

    if (verticalDir) {
        SwapSize(&aRect.size);
        SwapPoint(&aRect.origin);

        SwapSize(&bRect.size);
        SwapPoint(&bRect.origin);

        SwapSize(&cRect.size);
        SwapPoint(&cRect.origin);
    }

    const CGFloat aTop = NSMinY(aRect);
    const CGFloat aBottom = NSMaxY(aRect);
    const CGFloat aRight = after ? NSMaxX(aRect) : -NSMinX(aRect);

    const CGFloat bTop = NSMinY(bRect);
    const CGFloat bBottom = NSMaxY(bRect);
    const CGFloat bLeft = after ? NSMinX(bRect) : -NSMaxX(bRect);

    const CGFloat cTop = NSMinY(cRect);
    const CGFloat cBottom = NSMaxY(cRect);
    const CGFloat cLeft = after ? NSMinX(cRect) : -NSMaxX(cRect);
    const CGFloat cRight = after ? NSMaxX(cRect) : -NSMinX(cRect);

    return (cBottom >= aTop &&
            cTop < aBottom &&
            cBottom >= bTop &&
            cTop < bBottom &&
            cLeft >= aRight &&
            cRight < bLeft);
}

- (PTYSession *)sessionAdjacentTo:(PTYSession *)session
                      verticalDir:(BOOL)verticalDir
                            after:(BOOL)after {
    if ([self sessionIsFloating:session]) {
        // Floats overlap, so they have no neighbors. Directional navigation from one does nothing.
        return nil;
    }
    NSArray<PTYSession *> *sessions = [self sessionsAdjacentToSession:session verticalDir:verticalDir after:after];
    if (sessions.count || ![iTermAdvancedSettingsModel wrapFocus]) {
        return [sessions maxWithComparator:^NSComparisonResult(PTYSession *a, PTYSession *b) {
            return [a.activityCounter compare:b.activityCounter];
        }];
    } else {
        sessions = [self sessionsInProjectionOfSession:session verticalDirection:verticalDir after:!after];
        NSArray<PTYSession *> *wraparounds = [sessions minimumsWithComparator:^NSComparisonResult(PTYSession *a, PTYSession *b) {
            NSRect aRect = [self->root_ convertRect:a.view.frame fromView:a.view.superview];
            NSRect bRect = [self->root_ convertRect:b.view.frame fromView:b.view.superview];
            if (verticalDir) {
                SwapSize(&aRect.size);
                SwapPoint(&aRect.origin);
                SwapSize(&bRect.size);
                SwapPoint(&bRect.origin);
            }

            const CGFloat bLeft = after ? NSMinX(bRect) : -NSMaxX(bRect);
            const CGFloat aLeft = after ? NSMinX(aRect) : -NSMaxX(aRect);
            return [@(aLeft) compare:@(bLeft)];
        }];
        return [wraparounds maxWithComparator:^NSComparisonResult(PTYSession *a, PTYSession *b) {
            return [a.activityCounter compare:b.activityCounter];
        }];
    }
}

- (PTYSession*)sessionLeftOf:(PTYSession*)session {
    return [self sessionAdjacentTo:session verticalDir:NO after:NO];
}

- (PTYSession*)sessionRightOf:(PTYSession*)session {
    return [self sessionAdjacentTo:session verticalDir:NO after:YES];
}

- (PTYSession*)sessionAbove:(PTYSession*)session {
    return [self sessionAdjacentTo:session verticalDir:YES after:NO];
}

- (PTYSession*)sessionBelow:(PTYSession*)session {
    return [self sessionAdjacentTo:session verticalDir:YES after:YES];
}

- (void)updateLabelAttributes {
    DLog(@"PTYTab updateLabelAttributes for tab %d", objectCount_);

    if ([[self activeSession] exited]) {
        // Session has terminated.
        [self setLabelAttributesForDeadSession];
    } else {
        if (![self anySessionIsProcessing]) {
            DLog(@"No session is processing");
            // Too much time has passed since activity occurred and we're idle.
            [self setLabelAttributesForIdleTab];
        } else {
            DLog(@"Some session is processing");
            // Less than 2 seconds has passed since the last output in the session.
            BOOL okToNotify;
            if ([self anySessionHasNewOutput:&okToNotify]) {
                DLog(@"Some session has new output");
                [self setLabelAttributesForActiveTab:okToNotify];
            }
        }
        // If possible, reset label attributes on this tab.
        [self resetLabelAttributesIfAppropriate];
    }
    [self updateHiddenFloatingPanesActivity];
}

- (void)closeSession:(PTYSession *)session {
    [[self parentWindow] closeSession:session];
}

- (void)softCloseSession:(PTYSession *)session {
    [[self realParentWindow] softCloseSession:session];
}

- (void)terminateAllSessions {
    [self.sessions makeObjectsPerformSelector:@selector(terminate)];
}

- (NSArray<NSNumber *> *)windowPanes {
    NSArray *sessions = [self sessions];
    NSMutableArray *panes = [NSMutableArray array];
    for (PTYSession *session in sessions) {
        [panes addObject:@([session tmuxPane])];
    }
    return panes;
}

- (NSArray<PTYSession *> *)sessions {
    NSArray<PTYSession *> *floating = [self floatingSessions];
    NSArray<PTYSession *> *tiled = [self tiledSessions];
    if (floating.count == 0) {
        return tiled;
    }
    return [tiled arrayByAddingObjectsFromArray:floating];
}

- (NSArray<PTYSession *> *)floatingSessions {
    NSMutableArray<PTYSession *> *result = [NSMutableArray array];
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        [self _recursiveSessions:result atNode:pane.splitView];
    }
    return result;
}

- (NSArray<SessionView *> *)floatingSessionViews {
    NSMutableArray<SessionView *> *result = [NSMutableArray array];
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        [self _recursiveSessionViews:result atNode:pane.splitView];
    }
    return result;
}

- (NSArray<iTermFloatingPaneView *> *)floatingPanes {
    return [_floatingPanes copy];
}

- (BOOL)sessionIsFloating:(PTYSession *)session {
    return session != nil && [[self floatingSessions] containsObject:session];
}

- (iTermFloatingPaneView *)floatingPaneWithRoot:(NSView *)view {
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        if (pane.splitView == view) {
            return pane;
        }
    }
    return nil;
}

- (iTermFloatingPaneView *)floatingPaneForSession:(PTYSession *)session {
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        if ([[self _recursiveSessions:[NSMutableArray array] atNode:pane.splitView] containsObject:session]) {
            return pane;
        }
    }
    return nil;
}

// root_ or the split view inside a floating pane. Walks up the view hierarchy must stop at one of
// these.
- (BOOL)isRootSplitView:(NSView *)view {
    return view != nil && (view == root_ || [self floatingPaneWithRoot:view] != nil);
}

- (void)didInstallFloatingPane:(iTermFloatingPaneView *)pane
                       session:(PTYSession *)session
                      activate:(BOOL)activate {
    [iTermFloatingPaneLayout updateUnderlayOfFloatingPane:pane session:session];
    PTYSession *previous = activeSession_;
    if (activate) {
        // Rechecks blur, and dims the others if the active session changed.
        [self setActiveSessionRestoringFocus:session];
    } else {
        [self recheckBlur];
    }
    if (previous == activeSession_) {
        [realParentWindow_ setDimmingForSessions];
    }
    [session.view updateDim];
}

- (iTermFloatingPaneView *)installNewlyPlacedFloatingSession:(PTYSession *)session {
    iTermFloatingPaneView *pane = [self installFloatingSessionAwaitingPlacement:session];
    [iTermFloatingPaneLayout placeNewFloatingPane:pane session:session];
    return pane;
}

- (iTermFloatingPaneView *)installFloatingSessionAwaitingPlacement:(PTYSession *)session {
    // Any size: the placement sets the frame from the float's grid once the session's view is in
    // the tab and has its title bar.
    static const CGFloat provisionalSize = 200;
    return [self installFloatingSession:session outlineFrame:NSMakeRect(0, 0, provisionalSize, provisionalSize)];
}

- (iTermFloatingPaneView *)installFloatingSession:(PTYSession *)session outlineFrame:(NSRect)frame {
    const NSSize splitViewSize = [iTermFloatingPaneView splitViewSizeForOutlineSize:frame.size];
    PTYSplitView *splitView = [[PTYSplitView alloc] initWithFrame:NSMakeRect(0, 0, splitViewSize.width, splitViewSize.height)];
    if (USE_THIN_SPLITTERS) {
        [splitView setDividerStyle:NSSplitViewDividerStyleThin];
    }
    [splitView setVertical:YES];
    [splitView setAutoresizesSubviews:YES];
    // No delegate: with one child, NSSplitView's own layout gives it the whole split view, and the
    // tiled layout's resizing rules do not apply to a float.
    iTermFloatingPaneView *pane = [[iTermFloatingPaneView alloc] initWithOutlineFrame:frame splitView:splitView];
    pane.delegate = self;

    session.delegate = self;
    [session setActivityCounter:@(_activityCounter++)];
    [splitView addSubview:session.view];
    session.view.frame = splitView.bounds;
    [self.viewToSessionMap setObject:session forKey:session.view];

    pane.hidden = [self floatingPaneShouldBeHidden:pane];
    [_floatingPanes addObject:pane];
    [_containerView addSubview:pane positioned:NSWindowAbove relativeTo:nil];
    [self numberOfSessionsDidChange];
    [self updatePaneTitles];
    [self floatingPanesDidChange];
    return pane;
}

- (BOOL)floatingPanesHidden {
    return _floatingPanesHidden;
}

- (BOOL)floatingPaneShouldBeHidden:(iTermFloatingPaneView *)pane {
    if (_floatingPanesHidden || pane.isHiddenByTmux) {
        return YES;
    }
    if (!_floatingPanesTemporarilyHidden) {
        return NO;
    }
    PTYSession *exempt = self.floatingSessionShownWhileTemporarilyHidden;
    return !(exempt && [self floatingPaneForSession:exempt] == pane);
}

- (void)updateFloatingPaneVisibility {
    const NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        pane.hidden = [self floatingPaneShouldBeHidden:pane];
        // Activity in a hidden float counts from when it was hidden.
        if (![self floatingPaneIsPersistentlyHidden:pane]) {
            pane.hiddenSince = 0;
        } else if (pane.hiddenSince == 0) {
            pane.hiddenSince = now;
        }
    }
    [self updateHiddenFloatingPanesActivity];
    // A hidden float counts as offscreen for Alert on Marks, which the session's config carries.
    for (PTYSession *session in [self floatingSessions]) {
        [session sync];
    }
    // Hidden floats don't take part in choosing Metal.
    [self updateUseMetal];
    [self updateTrackingAreasForFloatingPanes];
}

- (void)setFloatingPanesTemporarilyHidden:(BOOL)hidden {
    _floatingPanesTemporarilyHidden = hidden;
    [self updateFloatingPaneVisibility];
}

- (BOOL)floatingPanesTemporarilyHidden {
    return _floatingPanesTemporarilyHidden;
}

- (NSSize)sessionMaximumFloatingGridSize:(PTYSession *)session {
    iTermFloatingPaneView *pane = [self floatingPaneForSession:session];
    if (!pane) {
        return NSZeroSize;
    }
    return [iTermFloatingPaneLayout maximumGridOfFloatingPane:pane session:session];
}

- (void)sessionSetFloatingPanesTemporarilyHidden:(BOOL)hidden {
    self.floatingPanesTemporarilyHidden = hidden;
}

- (iTermFloatingPaneView *)sessionFloatingPane:(PTYSession *)session {
    return [self floatingPaneForSession:session];
}

- (void)sessionRaiseFloatingPane:(PTYSession *)session toFront:(BOOL)toFront {
    iTermFloatingPaneView *pane = [self floatingPaneForSession:session];
    if (!pane) {
        return;
    }
    if (toFront) {
        [self bringFloatingPaneToFront:pane];
    } else {
        [self sendFloatingPaneToBack:pane];
    }
}

- (BOOL)sessionResizeFloatingPane:(PTYSession *)session columns:(int)columns rows:(int)rows {
    iTermFloatingPaneView *pane = [self floatingPaneForSession:session];
    if (!pane) {
        return NO;
    }
    if (self.isTmuxTab) {
        // tmux owns the float: ask it for the new size. The layout change it sends back resizes
        // the float. Resizing the session here would leave it out of sync with tmux.
        const int dw = MAX(1, columns) - session.columns;
        const int dh = MAX(1, rows) - session.rows;
        DLog(@"Ask tmux to resize float %%%d by %d,%d", session.tmuxPane, dw, dh);
        if (dw || dh) {
            [self.tmuxController resizeFloatingPane:session.tmuxPane
                                      moveByColumns:0
                                               rows:0
                                   growingByColumns:dw
                                               rows:dh];
        }
        return YES;
    }
    [iTermFloatingPaneLayout setGridOfFloatingPane:pane session:session columns:columns rows:rows];
    return YES;
}

// Hidden by the toggle or by tmux's zoom. Temporary hides (Find Cursor, a drag) don't count.
- (BOOL)floatingPaneIsPersistentlyHidden:(iTermFloatingPaneView *)pane {
    return _floatingPanesHidden || pane.isHiddenByTmux;
}

- (NSInteger)sessionNumberOfHiddenFloatingPanes {
    return (NSInteger)[_floatingPanes filteredArrayUsingBlock:^BOOL(iTermFloatingPaneView *pane) {
        return [self floatingPaneIsPersistentlyHidden:pane];
    }].count;
}

// What has happened in the hidden floats since they were hidden, by the tab icon's priorities.
- (iTermHiddenFloatingPanesActivity)hiddenFloatingPanesActivity {
    iTermHiddenFloatingPanesActivity result = iTermHiddenFloatingPanesActivityNone;
    const BOOL showNewOutput = [iTermPreferences boolForKey:kPreferenceKeyShowNewOutputIndicator];
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        if (![self floatingPaneIsPersistentlyHidden:pane]) {
            continue;
        }
        PTYSession *session = [self sessionForSessionView:pane.sessionView];
        iTermHiddenFloatingPanesActivity activity = iTermHiddenFloatingPanesActivityNone;
        if (session.exited) {
            activity = iTermHiddenFloatingPanesActivityEnded;
        } else if (session.bell) {
            activity = iTermHiddenFloatingPanesActivityBell;
        } else if (showNewOutput && session.lastOutputTime > pane.hiddenSince) {
            activity = session.isIdle ? iTermHiddenFloatingPanesActivityIdle : iTermHiddenFloatingPanesActivityNewOutput;
        }
        result = MAX(result, activity);
    }
    return result;
}

- (NSImage *)sessionHiddenFloatingPanesBadge {
    NSAppearance *appearance = self.realParentWindow.window.effectiveAppearance;
    switch (_hiddenFloatingPanesActivity) {
        case iTermHiddenFloatingPanesActivityNone:
            return nil;
        case iTermHiddenFloatingPanesActivityIdle:
            return [PTYTab idleImageWithAppearance:appearance];
        case iTermHiddenFloatingPanesActivityNewOutput:
            return [PTYTab imageForNewOutputWithAppearance:appearance];
        case iTermHiddenFloatingPanesActivityBell:
            return [PTYTab bellImage];
        case iTermHiddenFloatingPanesActivityEnded:
            return [PTYTab deadImageWithAppearance:appearance];
    }
    return nil;
}

// The indicator is drawn by the tiled panes, so they redraw when the hidden floats' activity changes.
- (void)updateHiddenFloatingPanesActivity {
    const iTermHiddenFloatingPanesActivity activity = [self hiddenFloatingPanesActivity];
    if (activity == _hiddenFloatingPanesActivity) {
        return;
    }
    DLog(@"Hidden floats' activity is now %@", @(activity));
    _hiddenFloatingPanesActivity = activity;
    for (PTYSession *session in [self tiledSessions]) {
        [session.textview requestDelegateRedraw];
    }
}

- (void)floatingPanesDidChange {
    [self updateTrackingAreasForFloatingPanes];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermTabFloatingPanesDidChangeNotification
                                                        object:self];
}

// Session views track mouse movement while the tab shows floats, to notice the pointer crossing a
// float's edge.
- (void)updateTrackingAreasForFloatingPanes {
    for (PTYSession *session in [self sessions]) {
        [session.view updateTrackingAreas];
    }
}

- (void)setFloatingPanesHidden:(BOOL)hidden {
    if (_floatingPanesHidden == hidden) {
        return;
    }
    DLog(@"setFloatingPanesHidden:%@", @(hidden));
    _floatingPanesHidden = hidden;
    [self updateFloatingPaneVisibility];
    [self floatingPanesDidChange];
    // Tiled panes show an indicator while floats are hidden.
    for (PTYSession *session in [self tiledSessions]) {
        [session.textview requestDelegateRedraw];
    }
    if (hidden && [self sessionIsFloating:activeSession_]) {
        // Focus goes to the most recently used session that is still visible.
        PTYSession *successor = [self mostRecentlyActiveTiledSession];
        if (successor) {
            [self setActiveSession:successor];
        }
    }
    [self updateUseMetal];
}

- (PTYSession *)mostRecentlyActiveTiledSession {
    PTYSession *best = nil;
    for (PTYSession *session in [self tiledSessions]) {
        if (!best || [session.activityCounter compare:best.activityCounter] == NSOrderedDescending) {
            best = session;
        }
    }
    return best;
}

- (PTYSession *)splitTargetForSession:(PTYSession *)session {
    if (self.isTmuxTab || ![self sessionIsFloating:session]) {
        return session;
    }
    // A float holds one session, so a split aimed at a native float goes to the tiled layout.
    PTYSession *tiled = [self mostRecentlyActiveTiledSession];
    DLog(@"Redirect split of floating session %@ to %@", session, tiled);
    return tiled ?: session;
}

- (void)containerDidChangeSizeFrom:(NSSize)oldSize {
    if (self.isTmuxTab) {
        // tmux owns its floats' cells. Keep them over the same cells of the tiled panes.
        [self placeTmuxFloatingPanes];
        return;
    }
    for (iTermFloatingPaneView *pane in [_floatingPanes copy]) {
        PTYSession *session = [self sessionForSessionView:pane.sessionView];
        if (session) {
            [iTermFloatingPaneLayout relayoutFloatingPane:pane session:session oldContainerSize:oldSize];
        }
    }
}

- (void)removeFloatingPane:(iTermFloatingPaneView *)pane {
    [pane removeFromSuperview];
    [_floatingPanes removeObject:pane];
}

// A native tab always has a tiled session. When the last one leaves while floats remain, the front
// float becomes the tiled pane and fills the tab. Other floats stay floating. tmux tabs follow the
// server instead and may have only floats. Returns the promoted session, if any.
- (PTYSession *)promoteFrontFloatingPaneIfNeeded {
    if (self.isTmuxTab || root_.subviews.count > 0 || _floatingPanes.count == 0) {
        return nil;
    }
    iTermFloatingPaneView *pane = _floatingPanes.lastObject;
    SessionView *view = pane.sessionView;
    PTYSession *session = [self sessionForSessionView:view];
    DLog(@"Promote floating session %@ to be the tiled pane", session);
    [view removeFromSuperview];
    [self removeFloatingPane:pane];
    [root_ addSubview:view];
    view.frame = root_.bounds;
    [root_ adjustSubviews];
    [self updatePaneTitles];
    if (session) {
        [self fitSessionToCurrentViewSize:session];
    }
    [self numberOfSessionsDidChange];
    [self floatingPanesDidChange];
    return session;
}

- (void)bringFloatingPaneToFront:(iTermFloatingPaneView *)pane {
    if (![_floatingPanes containsObject:pane] || _floatingPanes.lastObject == pane) {
        return;
    }
    DLog(@"Bring %@ to front", pane);
    if (![self tmuxAllowsChangingFloatingPanes]) {
        // tmux would put it back on the next layout change.
        return;
    }
    if (self.isTmuxTab) {
        [self.tmuxController raiseFloatingPane:[self sessionForSessionView:pane.sessionView].tmuxPane toFront:YES];
    }
    [_floatingPanes removeObject:pane];
    [_floatingPanes addObject:pane];
    [_containerView addSubview:pane positioned:NSWindowAbove relativeTo:nil];
    [self floatingPanesDidChange];
}

- (void)sendFloatingPaneToBack:(iTermFloatingPaneView *)pane {
    if (![_floatingPanes containsObject:pane] || _floatingPanes.firstObject == pane) {
        return;
    }
    DLog(@"Send %@ to back", pane);
    if (![self tmuxAllowsChangingFloatingPanes]) {
        // tmux would put it back on the next layout change.
        return;
    }
    if (self.isTmuxTab) {
        [self.tmuxController raiseFloatingPane:[self sessionForSessionView:pane.sessionView].tmuxPane toFront:NO];
    }
    [_floatingPanes removeObject:pane];
    [_floatingPanes insertObject:pane atIndex:0];
    // Floats stay above the root.
    [_containerView addSubview:pane positioned:NSWindowAbove relativeTo:root_];
    [self floatingPanesDidChange];
}

- (void)updateFloatingPaneOutlines {
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        PTYSession *session = [self sessionForSessionView:pane.sessionView];
        [session updateFloatingPaneOutlineColor];
        pane.isActive = (session == activeSession_);
    }
}

#pragma mark - iTermFloatingPaneViewDelegate

- (PTYSession *)floatingPaneSession:(iTermFloatingPaneView *)pane {
    return [self sessionForSessionView:pane.sessionView];
}

- (BOOL)floatingPaneCanMoveOrResize:(iTermFloatingPaneView *)pane {
    // Lock Pane keeps a float where it is, as it keeps a tiled pane from being moved.
    return (!self.realParentWindow.layoutLocked &&
            ![self sessionForSessionView:pane.sessionView].locked &&
            [self tmuxAllowsChangingFloatingPanes]);
}

- (BOOL)tmuxAllowsChangingFloatingPanes {
    return !self.isTmuxTab || self.tmuxController.supportsFloatingPanes;
}

- (BOOL)tmuxAllowsChangingWhichPanesFloat {
    return !self.isTmuxTab || ![self hasMaximizedPane];
}

- (BOOL)floatingPaneCanResize:(iTermFloatingPaneView *)pane {
    PTYSession *session = [self sessionForSessionView:pane.sessionView];
    return [self floatingPaneCanMoveOrResize:pane] && session.liveSession == nil;
}

- (void)floatingPane:(iTermFloatingPaneView *)pane dragDidChangeToActive:(BOOL)active {
    DLog(@"Float %@ drag active=%@", pane, @(active));
    if (self.isTmuxTab) {
        PTYSession *session = [self sessionForSessionView:pane.sessionView];
        if (active) {
            _tmuxFloatDragStartFrame = [iTermFloatingPaneLayout visualOutlineFrameOfFloatingPane:pane];
            _tmuxFloatDragStartGrid = VT100GridSizeMake(session.columns, session.rows);
        } else if (session) {
            [self sendTmuxFloatingPaneDragOfSession:session pane:pane];
        }
    }
    if (!active) {
        // Resize notifications were held during the drag (see
        // -sessionBelongsToTabWhoseSplitsAreBeingDragged), as for a divider drag. Send one now.
        PTYSession *session = [self sessionForSessionView:pane.sessionView];
        if (session) {
            [[NSNotificationCenter defaultCenter] postNotificationName:PTYSessionDidResizeNotification object:session];
        }
        [self floatingPanesDidChange];
        [self closeSessionsWaitingForDragToEnd];
    }
}

// A move or resize of a tmux float goes to the server in whole cells. The layout change it sends
// back puts the float exactly over its new cells.
- (void)sendTmuxFloatingPaneDragOfSession:(PTYSession *)session pane:(iTermFloatingPaneView *)pane {
    const NSSize cellSize = NSMakeSize(MAX(1, session.textview.charWidth), MAX(1, session.textview.lineHeight));
    const NSRect frame = [iTermFloatingPaneLayout visualOutlineFrameOfFloatingPane:pane];
    const int dx = (int)round((NSMinX(frame) - NSMinX(_tmuxFloatDragStartFrame)) / cellSize.width);
    const int dy = (int)round((NSMinY(frame) - NSMinY(_tmuxFloatDragStartFrame)) / cellSize.height);
    const int dw = session.columns - _tmuxFloatDragStartGrid.width;
    const int dh = session.rows - _tmuxFloatDragStartGrid.height;
    DLog(@"tmux float %%%d dragged by %d,%d and resized by %d,%d", session.tmuxPane, dx, dy, dw, dh);
    if (dw || dh) {
        [self.tmuxController resizeFloatingPane:session.tmuxPane
                                  moveByColumns:dx
                                           rows:dy
                               growingByColumns:dw
                                           rows:dh];
    } else {
        [self.tmuxController moveFloatingPane:session.tmuxPane byColumns:dx rows:dy];
    }
    if (!dx && !dy && !dw && !dh) {
        // Nothing to send, so no layout change will come back. Snap back to tmux's cells.
        [self placeTmuxFloatingPanes];
    }
}

- (void)floatingPaneTitleBarVisibilityDidChange:(iTermFloatingPaneView *)pane {
    [self updatePaneTitles];
    PTYSession *session = [self sessionForSessionView:pane.sessionView];
    if (self.isTmuxTab) {
        // The content stays on tmux's cells and the title bar goes above it.
        [self placeTmuxFloatingPanes];
    } else if (session) {
        [iTermFloatingPaneLayout refitFloatingPane:pane session:session];
    }
}

- (void)floatingPaneWantsPaneDrag:(iTermFloatingPaneView *)pane grabPointInWindow:(NSPoint)grabPoint {
    PTYSession *session = [self sessionForSessionView:pane.sessionView];
    if (!session) {
        return;
    }
    // The existing pane drag: drop it on a pane to dock it, on a tab bar for a new tab, on another
    // tab's content to float it there, or on nothing for a new window.
    [[MovePaneController sharedInstance] beginDrag:session grabPointInWindow:grabPoint];
}

// When the active session is removed from a float, which session takes over: the frontmost
// remaining float, else the tiled session used most recently.
- (PTYSession *)successorOfRemovedFloatingSession:(PTYSession *)removed {
    for (PTYSession *session in [[self floatingSessions] reverseObjectEnumerator]) {
        if (session != removed) {
            return session;
        }
    }
    PTYSession *best = nil;
    for (PTYSession *session in [self tiledSessions]) {
        if (session != removed &&
            (!best || [session.activityCounter compare:best.activityCounter] == NSOrderedDescending)) {
            best = session;
        }
    }
    return best;
}

- (NSArray<PTYSession *> *)tiledSessions {
    if (idMap_) {
        NSArray<SessionView *> *sessionViews = [idMap_ allValues];
        NSMutableArray* result = [NSMutableArray arrayWithCapacity:[sessionViews count]];
        for (SessionView* sessionView in sessionViews) {
            PTYSession *session = [self sessionForSessionView:sessionView];
            if (session) {
                [result addObject:session];
            }
        }
        return result;
    } else {
        return [self _recursiveSessions:[NSMutableArray arrayWithCapacity:1] atNode:root_];
    }
}

- (NSArray<PTYSession *> *)_recursiveSessions:(NSMutableArray<PTYSession *> *)sessions
                                       atNode:(NSSplitView *)node {
    for (id subview in [node subviews]) {
        if ([subview isKindOfClass:[NSSplitView class]]) {
            [self _recursiveSessions:sessions atNode:(NSSplitView*)subview];
        } else {
            SessionView* sessionView = (SessionView*)subview;
            PTYSession* session = [self sessionForSessionView:sessionView];
            if (session) {
                [sessions addObject:session];
            }
        }
    }
    return sessions;
}

- (NSArray<SessionView *> *)sessionViews {
    NSArray<SessionView *> *floating = [self floatingSessionViews];
    NSArray<SessionView *> *tiled = [self tiledSessionViews];
    if (floating.count == 0) {
        return tiled;
    }
    return [tiled arrayByAddingObjectsFromArray:floating];
}

- (NSArray<SessionView *> *)tiledSessionViews {
    if (idMap_) {
        return [idMap_ allValues];
    } else {
        return [self _recursiveSessionViews:[NSMutableArray arrayWithCapacity:1] atNode:root_];
    }
}

- (NSArray<SessionView *> *)_recursiveSessionViews:(NSMutableArray<SessionView *> *)sessionViews
                                            atNode:(NSSplitView*)node {
    for (id subview in [node subviews]) {
        if ([subview isKindOfClass:[NSSplitView class]]) {
            [self _recursiveSessionViews:sessionViews atNode:(NSSplitView*)subview];
        } else {
            SessionView* sessionView = (SessionView*)subview;
            if (sessionView) {
                [sessionViews addObject:sessionView];
            }
        }
    }
    return sessionViews;
}

- (void)addHiddenLiveView:(SessionView *)hiddenLiveView {
    [hiddenLiveViews_ addObject:hiddenLiveView];
}

- (void)session:(PTYSession *)synthetic setLiveSession:(PTYSession *)live {
    [hiddenLiveViews_ addObject:live.view];
    synthetic.liveSession = live;
    [self setFakeParentWindow:[[FakeWindow alloc] initFromRealWindow:realParentWindow_
                                                             session:live]];
    [realParentWindow_.window makeFirstResponder:synthetic.mainResponder];
    [self.viewToSessionMap setObject:live forKey:live.view];
}

- (void)setFilter:(NSString *)query inSession:(PTYSession *)oldSession {
    // Join out of caution. I don't want oldSession changing unexpectedly during this method. setFilter:
    // also joins out of necessity which could cause a state update.
    [oldSession resetMode];
    [oldSession.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        if (oldSession.filter != nil) {
            if (query.length == 0) {
                PTYSession *live = oldSession.liveSession;
                oldSession.filter = nil;
                [self.delegate tabEndSyntheticSession:oldSession];
                [live.view.findDriver setFilterWithoutSideEffects:@""];
            } else {
                oldSession.filter = query;
            }
            return;
        }
        if (!query.length) {
            return;
        }
        PTYSession *syntheticSession = [self.realParentWindow syntheticSessionForSession:oldSession];
        if (!syntheticSession) {
            RLog(@"syntheticSessionForSession:%@ returned nl", oldSession);
            return;
        }
        [syntheticSession divorceAddressBookEntryFromPreferences];
        [syntheticSession setSessionSpecificProfileValues:@{ KEY_UNLIMITED_SCROLLBACK: @YES }];
        [syntheticSession.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
            mutableState.cursorVisible = NO;
        }];
        [self replaceActiveSessionWithSyntheticSession:syntheticSession];
        syntheticSession.filter = query;
        [syntheticSession showFilter];
        [syntheticSession.view.findDriver setFilterWithoutSideEffects:query];
    }];
}

- (void)replaceActiveSessionWithSyntheticSession:(PTYSession *)newSession {
    PtyLog(@"PTYTab setDvrInSession:%p", newSession);
    PTYSession* oldSession = [self activeSession];
    assert(oldSession != newSession);

    // Swap views between newSession and oldSession.
    SessionView* newView = [newSession view];
    SessionView* oldView = [oldSession view];
    newView.frame = oldView.frame;
    NSSplitView* parentSplit = (NSSplitView*)[oldView superview];
    [hiddenLiveViews_ addObject:oldView];
    [parentSplit replaceSubview:oldView with:newView];

    // If the tab is maximized, root_'s single slot now holds the synthetic
    // newView, but idMap_ still references the live oldView. Mirror
    // -showLiveSession:inPlaceOf: and remap idMap_ so the maximized slot's view
    // is the one idMap_ knows about. Otherwise -removeSession: for the synthetic
    // would skip its unmaximize guard (view not in idMap_) yet still pull the
    // view out of root_, emptying it while isMaximized_ stays YES and crashing a
    // later -unmaximize. The loop is a no-op when not maximized (idMap_ is nil).
    // See issue 12992.
    for (NSNumber *key in idMap_) {
        if (idMap_[key] == oldView) {
            idMap_[key] = newView;
            // Copy the saved size so unmaximize restores to the correct pre-maximize size.
            [newView setSavedSize:oldView.savedSize];
            break;
        }
    }

    // NOTE: We set newView.frame to oldView.frame above. If they are equal in
    // size then -resizeSubviewsWithOldSize: does not fire, so the synthetic
    // session's scrollview frame is NOT re-fit to the new view here. That leaves a
    // mismatch between the grid (rows) and the scrollview height: click hit-testing
    // (coordForPoint:) and the userScroll=NO/YES drawing paths would be off by
    // (rows - scrollviewHeight/lineHeight) lines, and the uncovered strip renders
    // black. This is corrected at the end of the method by fitting the session to
    // its view (session conforms to view; the window is left unchanged).
    RLog(@"IR enter swap: synthetic=%p grid=%dx%d view.frame=%@ scrollview.frame=%@ | live=%p grid=%dx%d",
         newSession, newSession.columns, newSession.rows,
         NSStringFromRect(newView.frame), NSStringFromRect(newView.scrollview.frame),
         oldSession, oldSession.columns, oldSession.rows);

    [newSession.nameController setNeedsUpdate];

    newSession.liveSession = oldSession;
    activeSession_ = newSession;
    // Bypasses -setActiveSession:, which is what normally redraws rich content.
    [_delegate tabDidChangeRichContent:self];

    // TODO(georgen): the hidden window can resize itself and the FakeWindow
    // needs to pass that on to the screen. Otherwise the DVR playback into the
    // time after cmd-d was pressed (but before the present) has the wrong
    // window size.
    [self setFakeParentWindow:[[FakeWindow alloc] initFromRealWindow:realParentWindow_
                                                             session:oldSession]];

    // This starts the new session's update timer
    [newSession updateDisplayBecause:@"replacing active session with synthetic"];
    [realParentWindow_.window makeFirstResponder:newSession.mainResponder];

    // Keep the live session in self.viewToSessionMap so it doesn't get released.
    [self.viewToSessionMap setObject:newSession forKey:newSession.view];

    // The swap above set newView.frame = oldView.frame, so -resizeSubviewsWithOldSize:
    // did not fire and newSession's grid (copied from the live session, sized for
    // oldView's content area) was never re-fit to newView. When newView has different
    // chrome than oldView -- e.g. the live session shows a workgroup peer-mode toolbar
    // that the synthetic session lacks -- newView's scrollview is taller than the grid,
    // so the uncovered strip renders black and click hit-testing is off by the row
    // difference. Fit the session to newView (session conforms to view) so they agree.
    // This does not resize the window; callers that want the window to conform to the
    // session instead (e.g. instant replay) do that separately. Every synthetic-swap
    // caller needs this, so it lives here. In a tmux tab too: the synthetic session isn't a tmux
    // client, so tmux doesn't size it (-fitSessionToCurrentViewSize: leaves only tmux clients
    // alone), and a tmux workgroup member's toolbar otherwise leaves the black strip (QA finding
    // F-833).
    [self fitSessionToCurrentViewSize:newSession];
    [newView layoutContentsForNewlyActiveSession];

    // The -setNeedsUpdate above makes the synthetic session compute its own name,
    // but its synchronous publish cannot reach the tab title: it lands in
    // -nameOfSession:didChangeTo:, which drops anything that isn't from the active
    // session, and activeSession_ was still the live session at that point. Only
    // the dispatch_async that -setNeedsReevaluation schedules would eventually
    // repair it, a main-queue turn later, so the tab bar could draw one frame
    // holding the live session's title. Recompute here, now that the synthetic
    // session is active, so entering a swap is as synchronous as leaving one.
    // Issue 13072.
    [self updateTabTitle];
}

- (int)tabNumberForItermSessionId {
    if (_tabNumberForItermSessionId != -1) {
        return _tabNumberForItermSessionId;
    }

    NSMutableSet *tabNumbersInUse = [NSMutableSet set];
    for (PTYTab *tab in realParentWindow_.tabs) {
        [tabNumbersInUse addObject:@(tab->_tabNumberForItermSessionId)];
    }
    int i = objectCount_ - 1;
    int next = 0;
    while ([tabNumbersInUse containsObject:@(i)]) {
        i = next;
        next++;
    }
    _tabNumberForItermSessionId = i;
    return i;
}


- (void)setDvrInSession:(PTYSession*)newSession {
    PTYSession *oldSession = activeSession_;
    [self replaceActiveSessionWithSyntheticSession:newSession];

    // -replaceActiveSessionWithSyntheticSession: has already fit newSession's grid to
    // its view. -setDvr: below then resizes to the recorded frame size (which adjusts
    // the window so the replayed content fills the view).
    [newSession setDvr:[[oldSession screen] dvr] liveSession:oldSession];
}

- (void)showLiveSession:(PTYSession*)liveSession inPlaceOf:(PTYSession*)replaySession {
    PtyLog(@"PTYTab showLiveSession:%p", liveSession);
    // Removing a screenshot stand-in's view from the window closes its Make Screenshot panel, which
    // calls -exitScreenshotModeForSession: and so would reenter this method halfway through the
    // swap. Leave screenshot mode first, and close the panel when the swap is done.
    const BOOL wasInScreenshotMode = replaySession.inScreenshotMode;
    replaySession.inScreenshotMode = NO;
    replaySession.active = NO;
    [liveSession willRetireSyntheticSession:replaySession];
    SessionView* oldView = [replaySession view];
    SessionView* newView = [liveSession view];
    NSSplitView* parentSplit = (NSSplitView*)[oldView superview];
    RLog(@"IR exit swap (before): live=%p grid=%dx%d view.frame=%@ scrollview.frame=%@ | synthetic=%p view.frame=%@",
         liveSession, liveSession.columns, liveSession.rows,
         NSStringFromRect(newView.frame), NSStringFromRect(newView.scrollview.frame),
         replaySession, NSStringFromRect(oldView.frame));
    newView.frame = oldView.frame;
    [parentSplit replaceSubview:oldView with:newView];
    [hiddenLiveViews_ removeObject:newView];
    activeSession_ = liveSession;
    // Bypasses -setActiveSession:, which is what normally redraws rich content.
    [_delegate tabDidChangeRichContent:self];

    // As in -replaceActiveSessionWithSyntheticSession:, setting newView.frame to
    // an equal-sized oldView.frame skips -resizeSubviewsWithOldSize:, so the live
    // session's scrollview frame is NOT re-fit to the restored view. Unlike the
    // peer-swap path (-sessionActivateSession:), this path does not call
    // -fitSessionToCurrentViewSize: or -layoutContentsForNewlyActiveSession, so a
    // stale scrollview height (off by a few lines from rows*lineHeight) survives
    // the exit from instant replay. Log it so the mismatch is visible.
    RLog(@"IR exit swap (after): live=%p grid=%dx%d view.frame=%@ scrollview.frame=%@",
         liveSession, liveSession.columns, liveSession.rows,
         NSStringFromRect(newView.frame), NSStringFromRect(newView.scrollview.frame));

    [fakeParentWindow_ rejoin:realParentWindow_];
    replaySession.liveSession = nil;
    fakeParentWindow_ = nil;

    [self.viewToSessionMap removeObjectForKey:replaySession.view];

    // Update idMap_ to replace the synthetic session's view with the live session's view.
    // This is needed when the tab was maximized while a synthetic session was active.
    for (NSNumber *key in idMap_) {
        if (idMap_[key] == oldView) {
            idMap_[key] = newView;
            // Copy the saved size so unmaximize restores to the correct pre-maximize size.
            [newView setSavedSize:oldView.savedSize];
            break;
        }
    }

    // The view swap above set newView.frame = oldView.frame, which usually does
    // not change size and so does not fire -resizeSubviewsWithOldSize:. Because
    // the synthetic and live SessionViews can have different chrome (e.g. a
    // per-pane status bar), the live session's grid and scrollview can be left
    // inconsistent: the scrollview height no longer matches rows*lineHeight. That
    // makes the userScroll=NO bottommost-rect drawing disagree with the
    // userScroll=YES scroll-position drawing, so the first click after leaving
    // instant replay jumps the content by a few lines. Re-fit exactly as the
    // peer-swap path (-sessionActivateSession:) does.
    if (!self.isTmuxTab) {
        [self fitSessionToCurrentViewSize:liveSession];
    }
    [liveSession.view layoutContentsForNewlyActiveSession];
    RLog(@"IR exit swap (refit): live=%p grid=%dx%d view.frame=%@ scrollview.frame=%@",
         liveSession, liveSession.columns, liveSession.rows,
         NSStringFromRect(newView.frame), NSStringFromRect(newView.scrollview.frame));

    // This method assigns activeSession_ directly rather than going through
    // -setActiveSession:, so it misses that method's -updateTabTitle and the tab
    // title would keep holding the synthetic session's. Its counterpart
    // -replaceActiveSessionWithSyntheticSession: ends with the same call, for the
    // same reason; entering and leaving a swap are symmetric. Issue 13072.
    [self updateTabTitle];

    if (wasInScreenshotMode) {
        // The stand-in has no live session now, so -exitScreenshotModeForSession: does nothing.
        [iTermScreenshotPanel closePanelForSession:replaySession];
    }
}

#pragma mark - Content Snapshot

- (void)requestContentSnapshot:(void (^)(NSImage *))completion {
    NSView *canvasView = root_;
    const NSSize size = canvasView.bounds.size;
    if (size.width <= 0 || size.height <= 0) {
        completion(nil);
        return;
    }
    const BOOL flipped = canvasView.isFlipped;
    NSMutableArray<iTermTabContentSnapshotPiece *> *pieces = [NSMutableArray array];
    NSMutableArray<PTYSession *> *piecesSessions = [NSMutableArray array];
    for (PTYSession *session in [self tiledSessions]) {
        SessionView *sessionView = session.view;
        if (![sessionView isDescendantOf:canvasView] || sessionView.isHidden) {
            continue;
        }
        NSView *contentView = sessionView.scrollview ?: sessionView;
        NSColor *background = [session.processedBackgroundColor colorWithAlphaComponent:1] ?: [NSColor blackColor];
        iTermTabContentSnapshotPiece *piece =
            [[iTermTabContentSnapshotPiece alloc] initWithSessionRect:[canvasView convertRect:sessionView.bounds fromView:sessionView]
                                                          contentRect:[canvasView convertRect:contentView.bounds fromView:contentView]
                                                           background:background];
        [pieces addObject:piece];
        [piecesSessions addObject:session];
    }
    DLog(@"Content snapshot of %@ has %@ panes", self, @(pieces.count));
    if (pieces.count == 0) {
        completion(nil);
        return;
    }
    // Every pane's picture is made before the image is built. The image's drawing handler runs
    // each time the image is drawn, so it must only composite pictures that already exist. A
    // browser pane's picture arrives later than a terminal pane's, so the image is built when
    // the last picture arrives. Every callback runs on the main thread.
    __block NSUInteger remaining = pieces.count;
    for (NSUInteger i = 0; i < pieces.count; i++) {
        iTermTabContentSnapshotPiece *piece = pieces[i];
        [piecesSessions[i] requestPreviewSnapshot:^(NSImage *image) {
            piece.image = image;
            remaining -= 1;
            if (remaining == 0) {
                completion([PTYTab imageWithContentSnapshotPieces:pieces size:size flipped:flipped]);
            }
        }];
    }
}

#pragma mark - Screenshot Mode

- (PTYSession *)enterScreenshotModeForSession:(PTYSession *)liveSession {
    if (!liveSession) {
        return nil;
    }

    // Create synthetic session
    PTYSession *syntheticSession = [self.realParentWindow syntheticSessionForSession:liveSession];
    if (!syntheticSession) {
        RLog(@"syntheticSessionForSession:%@ returned nil", liveSession);
        return nil;
    }

    const int scrollbackLines = [iTermProfilePreferences intForKey:KEY_SCROLLBACK_LINES inProfile:liveSession.profile];
    const BOOL unlimitedScrollback = [iTermProfilePreferences boolForKey:KEY_UNLIMITED_SCROLLBACK inProfile:liveSession.profile];
    [syntheticSession setSessionSpecificProfileValues:@{ KEY_SCROLLBACK_LINES: @(scrollbackLines),
                                                         KEY_UNLIMITED_SCROLLBACK: @(unlimitedScrollback) }];

    // Hide cursor in synthetic session
    [syntheticSession.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal,
                                                              VT100ScreenMutableState *mutableState,
                                                              id<VT100ScreenDelegate> delegate) {
        mutableState.cursorVisible = NO;
    }];

    // Copy all lines from the live session (including scrollback) to the synthetic session
    int totalLines = liveSession.screen.numberOfLines;
    NSRange allLines = NSMakeRange(0, totalLines);
    [syntheticSession appendLinesInRange:allLines fromSession:liveSession];

    [syntheticSession sync];

    // Swap views and set up the live session reference
    [self replaceActiveSessionWithSyntheticSession:syntheticSession];

    // Mark as screenshot mode so escape doesn't exit the synthetic session
    syntheticSession.inScreenshotMode = YES;

    return syntheticSession;
}

- (void)exitScreenshotModeForSession:(PTYSession *)syntheticSession {
    if (!syntheticSession) {
        return;
    }

    PTYSession *liveSession = syntheticSession.liveSession;
    if (!liveSession) {
        RLog(@"exitScreenshotModeForSession: no live session found for %@", syntheticSession);
        return;
    }

    [self showLiveSession:liveSession inPlaceOf:syntheticSession];
}

- (void)_dumpView:(__kindof NSView *)view withPrefix:(NSString *)prefix {
    if ([view isKindOfClass:[SessionView class]]) {
        PtyLog(@"%@%@", prefix, NSStringFromSize(view.frame.size));
    } else {
        NSSplitView* sv = view;
        for (NSView *v in [sv subviews]) {
            [self _dumpView:v withPrefix:[NSString stringWithFormat:@"  %@", prefix]];
        }
    }
}

- (void)dump {
    for (NSView *v in [root_ subviews]) {
        [self _dumpView:v withPrefix:@""];
    }
}

// When removing a view some invariants must be maintained:
// 1. A non-root splitview must have at least two children.
// 2. The root splitview may have exactly one child iff that child is a SessionView
// 3. A non-root splitview's orientation must be the opposite of its parent's.
//
// The algorithm is:
// Remove the view from its parent.
// Clean up the parent.
//
// Where "clean up splitView" consists of:
// If splitView (orientation -1^n) has one child
//   If that child (orientation -1^(n+1) is a splitview
//     If splitView is root:
//       Remove only child
//       swap splitView's orientation (to -1^(n+1), matching child's)
//       move grandchildren into splitView
//     else if splitView is not root:
//       Move grandchildren into splitView's parent (orientation -1^(n-1), same as child)
//   else if only child is a session:
//     If splitView is root:
//       Do nothing. This is allowed.
//     else if splitView is not root:
//       Replace splitView with child in its parent.
// else if splitView has no children:
//   Remove splitView from its parent

- (void)checkInvariants:(NSSplitView *)node when:(NSString *)when {
    DLog(@"checkInvariants for %@", when);
    if (node != root_) {
        if ([node isKindOfClass:[NSSplitView class]]) {
            // 1. A non-root splitview must have at least two children.
            ITCriticalError([[node subviews] count] > 1, @"A non-root splitview must have at least two children. %@", when);
            NSSplitView* parentSplit = (NSSplitView*)[node superview];
            // 3. A non-root splitview's orientation must be the opposite of its parent's.
            ITCriticalError([node isVertical] != [parentSplit isVertical], @"A non-root splitview's orientation must be the opposite of its parent's. %@", when);
        } else {
            if ([[node subviews] count] == 1) {
                NSView* onlyChild = [[node subviews] objectAtIndex:0];
                // The root splitview may have exactly one child iff that child is a SessionView.
                ITCriticalError([onlyChild isKindOfClass:[SessionView class]], @"The root splitview may have exactly one child iff that child is a SessionView. %@", when);
            }
        }
    }

    if ([node isKindOfClass:[NSSplitView class]]) {
        for (NSView* subView in [node subviews]) {
            if ([subView isKindOfClass:[NSSplitView class]]) {
                [self checkInvariants:(NSSplitView*)subView when:when];
            }
        }
    }
}

- (void)cleanupAfterRemove:(NSSplitView *)splitView {
    iTermFloatingPaneView *floatingPane = [self floatingPaneWithRoot:splitView];
    if (floatingPane) {
        // A float holds one session. Once it is gone, so is the float.
        if (splitView.subviews.count == 0) {
            PtyLog(@"Remove floating pane");
            [self removeFloatingPane:floatingPane];
        }
        return;
    }
    const int initialNumberOfSubviews = [[splitView subviews] count];
    if (initialNumberOfSubviews == 1) {
        NSView *onlyChild = [[splitView subviews] objectAtIndex:0];
        if ([onlyChild isKindOfClass:[NSSplitView class]]) {
            if (splitView == root_) {
                PtyLog(@"Case 1");
                // Remove only child.
                [onlyChild removeFromSuperview];

                // Swap splitView's orientation to match child's
                [splitView setVertical:![splitView isVertical]];

                // Move grandchildren into splitView
                for (NSView *grandchild in [[onlyChild subviews] copy]) {
                    [grandchild removeFromSuperview];
                    [splitView addSubview:grandchild];
                }
            } else {
                PtyLog(@"Case 2");
                // splitView is not root
                NSSplitView *splitViewParent = (NSSplitView *)[splitView superview];
                // Replace splitView (which has only one subview, a split view) with its grandchildren.
                //
                //        BEFORE                               AFTER
                // --------------------------------------------------------------
                //    splitViewParent            |         splitViewParent
                //    /     |        \           |        /       |       \
                //  ...  splitView    ...        |      ...       |        ...
                //          |                    |         [grandchildren]
                //   needless splitview          |
                //        /  |  \                |
                //     [grandchildren]           |
                {
                    NSMutableArray<NSView *> *newSubviews = [splitViewParent.subviews mutableCopy];
                    const NSUInteger i = [newSubviews indexOfObject:splitView];
                    [newSubviews replaceObjectsInRange:NSMakeRange(i, 1)
                                  withObjectsFromArray:onlyChild.subviews];
                    splitViewParent.subviews = newSubviews;
                }
            }
        } else {
            // onlyChild is a session
            if (splitView != root_) {
                PtyLog(@"Case 3");
                // Replace splitView with child in its parent.
                NSSplitView *splitViewParent = (NSSplitView*)[splitView superview];
                [splitViewParent replaceSubview:splitView with:onlyChild];
            }
        }
    } else if (initialNumberOfSubviews == 0) {
        if (splitView != root_) {
            PtyLog(@"Case 4");
            [self _recursiveRemoveView:splitView];
        }
    }
}

- (void)checkInvariants:(NSString *)when {
    [self checkInvariants:root_ when:when];
}

- (void)_recursiveRemoveView:(NSView *)theView {
    NSSplitView *parentSplit = (NSSplitView *)[theView superview];
    if (parentSplit) {
        // When a session is in instant replay, both the live session (which has no superview)
        // and the fakey DVR session are called here. If parentSplit is null the it's the live
        // session and there's nothing to do here. Otherwise, it's the one that is visible and
        // we take this path.
        [self checkInvariants:root_ when:@"Before removal"];
        [theView removeFromSuperview];
        [self cleanupAfterRemove:parentSplit];
        [self checkInvariants:root_ when:@"After removal"];
    }
}

- (NSRect)_recursiveViewFrame:(NSView*)aView {
    NSRect localFrame = [aView frame];
    if (aView && ![self isRootSplitView:aView]) {
        NSRect parentFrame = [self _recursiveViewFrame:[aView superview]];
        localFrame.origin.x += parentFrame.origin.x;
        localFrame.origin.y += parentFrame.origin.y;
    } else {
        localFrame.origin.x = 0;
        localFrame.origin.y = 0;
    }
    return localFrame;
}

- (PTYSession*)_recursiveSessionAtPoint:(NSPoint)point relativeTo:(__kindof NSView *)node {
    NSRect nodeFrame = [node frame];
    if (!NSPointInRect(point, nodeFrame)) {
        return nil;
    }
    if ([node isKindOfClass:[SessionView class]]) {
        SessionView *sessionView = node;
        return [self sessionForSessionView:sessionView];
    } else {
        NSSplitView *splitView = (NSSplitView*)node;
        if (node != root_) {
            point.x -= nodeFrame.origin.x;
            point.y -= nodeFrame.origin.y;
        }
        for (NSView *child in [splitView subviews]) {
            PTYSession *theSession = [self _recursiveSessionAtPoint:point relativeTo:child];
            if (theSession) {
                return theSession;
            }
        }
    }
    return nil;
}

- (void)fitSubviewsToRoot {
    // Make SessionViews full-size.
    [root_ adjustSubviews];

    // Make scrollbars the right size and put them at the tops of their session views. tmux tabs
    // change title bars without adjusting scroll views, so floats need this too.
    for (PTYSession *theSession in [self sessions]) {
        [self fitScrollViewOfSession:theSession];
    }
}

- (void)fitScrollViewOfSession:(PTYSession *)theSession {
    NSSize theSize = [theSession idealScrollViewSizeWithStyle:[parentWindow_ scrollerStyle]];
    [[theSession.view scrollview] setFrame:NSMakeRect(0,
                                                      0,
                                                      theSize.width,
                                                      theSize.height)];
    [[theSession view] updateTitleFrame];
}

- (BOOL)sessionBelongsToVisibleTab {
    return [self isForegroundTab];
}

- (void)setDeferFontChanges:(BOOL)deferFontChanges {
    if (deferFontChanges == _deferFontChanges) {
        return;
    }
    _deferFontChanges = deferFontChanges;
    if (!deferFontChanges) {
        for (PTYSession *session in _sessionsWithDeferredFontChanges) {
            [self reallyChangeSessionFontSize:session adjustWindow:YES];
        }
        [_sessionsWithDeferredFontChanges removeAllObjects];
    }
}

- (void)sessionWillChangeFontSize:(PTYSession *)session {
    [self rememberLayoutBeforeFontChangeOfSession:session];
}

- (void)sessionDidChangeFontSize:(PTYSession *)session
                    adjustWindow:(BOOL)adjustWindow {
    if (self.deferFontChanges) {
        if (![_sessionsWithDeferredFontChanges containsObject:session]) {
            [_sessionsWithDeferredFontChanges addObject:session];
        }
        return;
    }
    [self reallyChangeSessionFontSize:session adjustWindow:adjustWindow];
}

- (void)reallyChangeSessionFontSize:(PTYSession *)session
                       adjustWindow:(BOOL)adjustWindow {
    [self adjustWindowForFontChangeOfSession:session adjustWindow:adjustWindow];

    // If the window isn't able to adjust, or adjust enough, make the session
    // work with whatever size we ended up having.
    if ([session isTmuxClient]) {
        RLog(@"font size change triggering windowDidResize:");
        [session.tmuxController windowDidResize:[self realParentWindow]];
    } else {
        [self fitSessionToCurrentViewSize:session];
    }
    [self updateUseMetal];
}

- (SessionView *)nearestNeighborOfSession:(PTYSession *)aSession {
    NSSplitView *parentSplit = (NSSplitView*)[[aSession view] superview];
    NSView *nearestNeighbor;
    if ([[parentSplit subviews] count] > 1) {
        // Do a depth-first search to find the first descendent of the neighbor that is a
        // SessionView and make it active.
        int theIndex = [[parentSplit subviews] indexOfObjectIdenticalTo:[aSession view]];
        int neighborIndex = theIndex > 0 ? theIndex - 1 : theIndex + 1;
        nearestNeighbor = [[parentSplit subviews] objectAtIndex:neighborIndex];
        while ([nearestNeighbor isKindOfClass:[NSSplitView class]]) {
            if ([[nearestNeighbor subviews] count] == 0) {
                // This happens during replaceViewHierarchyWithParseTree
                nearestNeighbor = nil;
                break;
            }
            nearestNeighbor = [[nearestNeighbor subviews] objectAtIndex:0];
        }
    } else {
        // The window is about to close.
        nearestNeighbor = nil;
    }
    return (SessionView *)nearestNeighbor;
}

- (void)adoptSession:(PTYSession *)session {
    if (!session) {
        return;
    }
    [self.viewToSessionMap setObject:session forKey:session.view];
    session.delegate = self;
}

- (void)restoreFirstResponderAfterViewHierarchyRebuild {
    if (!activeSession_) {
        return;
    }
    if ([realParentWindow_ currentTab] != self) {
        return;
    }
    [[realParentWindow_ window] makeFirstResponder:[activeSession_ mainResponder]];
}

- (void)removeSession:(PTYSession*)aSession {
    [self removeSession:aSession activatingSuccessor:YES];
}

- (void)removeSessionForReinstallation:(PTYSession *)aSession {
    [self removeSession:aSession activatingSuccessor:NO];
}

- (void)removeSession:(PTYSession *)aSession activatingSuccessor:(BOOL)activatingSuccessor {
    SessionView *theView = aSession.view;

    // Unmaximize if the session's view is in idMap_ (the normal maximized case,
    // where every pane's view is in idMap_). Also unmaximize if the view being
    // removed currently occupies the maximized root_ slot even when it is not in
    // idMap_ (e.g. a synthetic filter/instant-replay view swapped into root_
    // after maximize): otherwise the removal below would empty root_ while
    // isMaximized_ stays YES, corrupting the maximize invariant and crashing a
    // later -unmaximize. When a synthetic session has already been swapped back
    // to the live view in idMap_ (see -showLiveSession:inPlaceOf:), neither
    // condition holds and we correctly skip unmaximize. See issue 12992.
    if (idMap_ && ([[idMap_ allValues] containsObject:theView] ||
                   [[root_ subviews] firstObject] == theView)) {
        [self unmaximize];
    }
    PtyLog(@"PTYTab removeSession:%p", aSession);
    const BOOL wasActive = (aSession == activeSession_);
    // The successor is chosen before the removal, which changes the layout it is read from: the
    // nearest neighbor (arbitrarily, the subview before if there is one or after if not), whose
    // earliest descendant that is a session becomes active.
    SessionView *nearestNeighbor = nil;
    PTYSession *floatingSuccessor = nil;
    if (wasActive && activatingSuccessor) {
        nearestNeighbor = [self nearestNeighborOfSession:aSession];
        if ([self sessionIsFloating:aSession]) {
            floatingSuccessor = [self successorOfRemovedFloatingSession:aSession];
        }
    }

    // Remove the session.
    [self _recursiveRemoveView:[aSession view]];
    PTYSession *promoted = [self promoteFrontFloatingPaneIfNeeded];

    [self.viewToSessionMap removeObjectForKey:theView];
    if (!activatingSuccessor) {
        // The session is about to be put back, so the active session stays as it is, this one
        // included, and nothing is told about a tab that is between two states: the install that
        // follows renumbers the panes, updates their titles and blur, and tells the window. Only
        // the window's cursor rects are reset now, as below, since a divider may just have gone.
        [[realParentWindow_ window] resetCursorRects];
        return;
    }
    if (wasActive) {
        [self setActiveSession:(floatingSuccessor ?:
                                [self sessionForSessionView:nearestNeighbor] ?:
                                promoted ?:
                                [self successorOfRemovedFloatingSession:aSession])];
    }

    [self recheckBlur];
    [realParentWindow_ sessionWasRemoved];
    if ([self isTmuxTab]) {
        [self fitSubviewsToRoot];
    }
    [self numberOfSessionsDidChange];
}

- (BOOL)canSplitVertically:(BOOL)isVertical withSize:(NSSize)newSessionSize {
    PTYSession *target = [self splitTargetForSession:activeSession_];
    NSSplitView *parentSplit = (NSSplitView *)[[target view] superview];
    if (isVertical == [parentSplit isVertical]) {
        // Add a child to parentSplit.
        // This is a slightly bogus heuristic: if any sibling of the active session has a violated min
        // size constraint then splits are no longer possible.
        for (NSView *aView in [parentSplit subviews]) {
            NSSize actualSize = [aView frame].size;
            NSSize minSize;
            if ([aView isKindOfClass:[NSSplitView class]]) {
                NSSplitView *splitView = (NSSplitView *)aView;
                minSize = [self _recursiveMinSize:splitView respectPinning:YES];
            } else {
                SessionView *sessionView = (SessionView *)aView;
                minSize = [self _minSessionSize:sessionView respectPinning:YES];
            }
            if (isVertical && actualSize.width < minSize.width) {
                DLog(@"Not enough width for vertical split");
                return NO;
            }
            if (!isVertical && actualSize.height < minSize.height) {
                DLog(@"Not enough height for horizontal split");
                return NO;
            }
        }
        return YES;
    } else {
        // Active session will be replaced with a splitter.
        // Another bogus heuristic: if the active session's constraints have been violated then you
        // can't split.
        NSSize actualSize = [[target view] frame].size;
        NSSize minSize = [self _minSessionSize:[target view]
                                respectPinning:isVertical];
        if (isVertical && actualSize.width < minSize.width) {
            DLog(@"Not enough width for vertical split");
            return NO;
        }
        if (!isVertical && actualSize.height < minSize.height) {
            DLog(@"Not enough height for horizontal split");
            return NO;
        }
        return YES;
    }
}

- (void)dumpSubviewsOf:(NSSplitView *)split {
    for (NSView *v in [split subviews]) {
        PtyLog(@"View %p has height %f", v, [v frame].size.height);
    }
}

- (void)adjustSubviewsOf:(NSSplitView *)split {
    PtyLog(@"--- adjust ---");
    if (split.subviews.count == 0) {
        DLog(@"Split has no subviews");
        return;
    }
    [split adjustSubviews];
    [self splitView:split resizeSubviewsWithOldSize:split.frame.size];
    PtyLog(@">>AFTER:");
    [self dumpSubviewsOf:split];
    PtyLog(@"<<<<<<<< end dump");
}

- (void)arrangeSplitPanesEvenly {
    [self arrangeSplitPanesEvenlyInSplitView:root_];
}

- (void)arrangeSplitPanesEvenlyInSplitView:(NSSplitView *)splitView {
    if (self.isTmuxTab) {
        [self arrangeTmuxSplitPanesEvenly];
        return;
    }
    CGFloat size;
    if (splitView.vertical) {
        size = splitView.frame.size.width - splitView.subviews.count * splitView.dividerThickness;
    } else {
        size = splitView.frame.size.height - splitView.subviews.count * splitView.dividerThickness;
    }
    size /= splitView.subviews.count;
    CGFloat offset = 0;
    for (NSView *view in splitView.subviews) {
        NSRect frame = view.frame;
        if (splitView.vertical) {
            frame.origin.x = offset;
            frame.size.width = size;
        } else {
            frame.origin.y = offset;
            frame.size.height = size;
        }
        view.frame = frame;
        NSSplitView *child = [NSSplitView castFrom:view];
        if (child) {
            [self arrangeSplitPanesEvenlyInSplitView:child];
        }
        offset += size;
        offset += splitView.dividerThickness;
    }
    [self adjustSubviewsOf:splitView];
    [self _splitViewDidResizeSubviews:splitView];
}

- (BOOL)allSplitsAreVertical:(NSSplitView *)node {
    if (!node.isVertical) {
        return NO;
    }
    for (NSView *subview in node.subviews) {
        NSSplitView *split = [NSSplitView castFrom:subview];
        if (split) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)allSplitsAreHorizontal:(NSSplitView *)node {
    if (node.isVertical) {
        return NO;
    }
    for (NSView *subview in node.subviews) {
        NSSplitView *split = [NSSplitView castFrom:subview];
        if (split) {
            return NO;
        }
    }
    return YES;
}

- (void)arrangeTmuxSplitPanesEvenly {
    if ([self allSplitsAreVertical:root_]) {
        [tmuxController_ setLayoutInWindow:self.tmuxWindow toLayout:@"even-horizontal"];
    } else if ([self allSplitsAreHorizontal:root_]) {
        [tmuxController_ setLayoutInWindow:self.tmuxWindow toLayout:@"even-vertical"];
    } else {
        [tmuxController_ setLayoutInWindow:self.tmuxWindow toLayout:@"tiled"];
    }
}

- (void)splitVertically:(BOOL)isVertical
             newSession:(PTYSession *)newSession
                 before:(BOOL)before
          targetSession:(PTYSession *)targetSession  {
    if (isMaximized_) {
        [self unmaximize];
    }
    PtyLog(@"PTYTab splitVertically");
    SessionView *targetSessionView = [targetSession view];
    NSSplitView *parentSplit = (NSSplitView*) [targetSessionView superview];
    SessionView *newView = [[SessionView alloc] initWithFrame:[targetSessionView frame]];

    // There has to be an active session, so the parent must have one child.
    assert([[parentSplit subviews] count] != 0);
    PtyLog(@"Before:");
    [self dump];
    [self checkInvariants:@"Before splitting"];
    if ([[parentSplit subviews] count] == 1) {
        PtyLog(@"PTYTab splitVertically: one child");
        // If the parent split has only one child then it must also be the root.
        assert(parentSplit == root_);

        // Set its orientation to vertical and add the new view.
        [parentSplit setVertical:isVertical];
        [parentSplit addSubview:newView
                     positioned:before ? NSWindowBelow : NSWindowAbove
                     relativeTo:targetSessionView];

        // Resize all subviews the same size to accommodate the new view.
        [self adjustSubviewsOf:parentSplit];
        [self _splitViewDidResizeSubviews:parentSplit];
    } else if ([parentSplit isVertical] != isVertical) {
        PtyLog(@"PTYTab splitVertically parent has opposite orientation");
        // The parent has the opposite orientation splits and has many children. We need to do this:
        // 1. Remove the active SessionView from its parent
        // 2. Replace it with an 'isVertical'-orientation NSSplitView
        // 3. Add two children to the 'isVertical'-orientation NSSplitView: the active session and the new view.
        NSSplitView* newSplit = [[PTYSplitView alloc] initWithFrame:[targetSessionView frame]];
        if (USE_THIN_SPLITTERS) {
            [newSplit setDividerStyle:NSSplitViewDividerStyleThin];
        }
        [newSplit setAutoresizesSubviews:YES];
        [newSplit setDelegate:self];
        [newSplit setVertical:isVertical];
        [[targetSessionView superview] replaceSubview:targetSessionView with:newSplit];
        [newSplit addSubview:before ? newView : targetSessionView];
        [newSplit addSubview:before ? targetSessionView : newView];
        [self adjustSplitSubviewSizesForPinnedSizes:newSplit];

        // Resize all subviews the same size to accommodate the new view.
        [self adjustSubviewsOf:parentSplit];
        [newSplit adjustSubviews];
        [self _splitViewDidResizeSubviews:newSplit];
    } else {
        PtyLog(@"PTYTab splitVertically multiple children");
        // The parent has same-orientation splits and there is more than one child.
        [parentSplit addSubview:newView
                     positioned:before ? NSWindowBelow : NSWindowAbove
                     relativeTo:targetSessionView];

        // Resize all subviews the same size to accommodate the new view.
        [self adjustSubviewsOf:parentSplit];
        [self _splitViewDidResizeSubviews:parentSplit];
    }
    PtyLog(@"After:");
    [self dump];
    newSession.delegate = self;
    newSession.view = newView;
    [self.viewToSessionMap setObject:newSession forKey:newView];
    [self checkInvariants:@"After splitting"];
    newSession.useMetal = NO;
    [self updateUseMetal];
}

+ (NSSize)_sessionSizeWithCellSize:(NSSize)cellSize
                        dimensions:(NSSize)dimensions
                        showTitles:(BOOL)showTitles
               showBottomStatusBar:(BOOL)showBottomStatusBar
                       showToolbar:(BOOL)showToolbar
                        rightExtra:(CGFloat)rightExtra
                        inTerminal:(id<WindowControllerInterface>)term {
    int rows = dimensions.height;
    int columns = dimensions.width;
    double charWidth = cellSize.width;
    double lineHeight = cellSize.height;
    NSSize size;
    DLog(@"    calculating session size based on %dx%d cells", columns, rows);
    DLog(@"    cell size is %@", NSStringFromSize(NSMakeSize(charWidth, lineHeight)));
    size.width = columns * charWidth + [iTermPreferences sideMargins] * 2;
    size.height = rows * lineHeight + [iTermPreferences topBottomMargins] * 2;
    DLog(@"    size for content is %@", NSStringFromSize(size));
    BOOL hasScrollbar = [term scrollbarShouldBeVisible];
    DLog(@"    term=%@, hasScrollbar=%@, scrollerStyle=%@, NSScroller.preferredScrollerStyle=%@", term, @(hasScrollbar), @([term scrollerStyle]), @([NSScroller preferredScrollerStyle]));
    NSSize outerSize =
        [PTYScrollView frameSizeForContentSize:size
                       horizontalScrollerClass:nil
                         verticalScrollerClass:hasScrollbar ? [PTYScroller class] : nil
                                    borderType:NSNoBorder
                                   controlSize:NSControlSizeRegular
                                 scrollerStyle:[term scrollerStyle]
                                    rightExtra:rightExtra];
    if (showTitles) {
        outerSize.height += [SessionView titleHeight];
    }
    if (showBottomStatusBar) {
        outerSize.height += iTermGetStatusBarHeight();
    }
    // The per-session toolbar (e.g. the workgroups toolbar) is always at the top and
    // steals vertical space from cells, just like the title bar and bottom status bar.
    if (showToolbar) {
        outerSize.height += [SessionView toolbarHeight];
    }
    DLog(@"session size, including space for the scrollview's decoration, is %@", NSStringFromSize(outerSize));
    return outerSize;
}

- (NSSize)_sessionSize:(SessionView *)sessionView {
    PTYSession *session = [self sessionForSessionView:sessionView];
    DLog(@"Compute size of session %@", session);
    return [PTYTab _sessionSizeWithCellSize:NSMakeSize([[session textview] charWidth], [[session textview] lineHeight])
                                 dimensions:NSMakeSize([session columns], [session rows])
                                 showTitles:[sessionView showTitle]
                        showBottomStatusBar:sessionView.showBottomStatusBar
                              showToolbar:(sessionView.toolbarReservedHeight > 0)
                                 rightExtra:session.desiredRightExtra
                                 inTerminal:parentWindow_];
}

- (NSSize)_minSessionSize:(SessionView*)sessionView respectPinning:(BOOL)respectPinning {
    NSSize size;
    PTYSession *session = [self sessionForSessionView:sessionView];
    if (session.isBrowserSession) {
        return NSMakeSize(395, 150);
    }
    size.width = kVT100ScreenMinColumns * [[session textview] charWidth] + [iTermPreferences sideMargins] * 2;
    size.height = kVT100ScreenMinRows * [[session textview] lineHeight] + [iTermPreferences topBottomMargins] * 2;

    BOOL hasScrollbar = [parentWindow_ scrollbarShouldBeVisible];
    NSSize scrollViewSize =
        [PTYScrollView frameSizeForContentSize:size
                       horizontalScrollerClass:nil
                         verticalScrollerClass:hasScrollbar ? [PTYScroller class] : nil
                                    borderType:NSNoBorder
                                   controlSize:NSControlSizeRegular
                                 scrollerStyle:[parentWindow_ scrollerStyle]
                                    rightExtra:session.desiredRightExtra];
    if (respectPinning && sessionView.preferredWidth != nil) {
        scrollViewSize.width = sessionView.preferredWidth.doubleValue;
    }
    return scrollViewSize;
}

// Return the size of a tree of splits based on the rows/cols in each session.
// If any session locked, sets *containsLockOut to YES. A locked session is one
// whose size is "canonical" when its size differs from that of its siblings.
- (NSSize)_recursiveSize:(NSSplitView *)node containsLock:(BOOL *)containsLockOut {
    PtyLog(@"Computing recursive size for node %p", node);
    NSSize size;
    size.width = 0;
    size.height = 0;

    NSSize dividerSize = NSZeroSize;
    if ([node isVertical]) {
        dividerSize.width = [node dividerThickness];
    } else {
        dividerSize.height = [node dividerThickness];
    }
    *containsLockOut = NO;

    BOOL first = YES;
    BOOL haveFoundLock = NO;
    // Iterate over each subview and add up the width/height of each plus dividers.
    // If there is a discrepancy in height/width, prefer the subview that contains
    // a locked session; else, take the max.
    for (id subview in [node subviews]) {
        NSSize subviewSize;
        if (first) {
            first = NO;
        } else {
            // Add the size of the splitter between this pane and the previous one.
            size.width += dividerSize.width;
            size.height += dividerSize.height;
            PtyLog(@"  add %lf for divider", dividerSize.height);
        }

        BOOL subviewContainsLock = NO;
        if ([subview isKindOfClass:[NSSplitView class]]) {
            // Get size of child tree at this subview.
            subviewSize = [self _recursiveSize:(NSSplitView*)subview containsLock:&subviewContainsLock];
            PtyLog(@"  add %lf for child split", subviewSize.height);
        } else {
            // Get size of session at this subview.
            SessionView* sessionView = (SessionView*)subview;
            subviewSize = [self _sessionSize:sessionView];
            PtyLog(@"  add %lf for session", subviewSize.height);
            if ([self sessionForSessionView:sessionView] == lockedSession_) {
                subviewContainsLock = YES;
            }
        }
        if (subviewContainsLock) {
            *containsLockOut = YES;
        }
        if ([node isVertical]) {
            // Vertical splitters have their subviews arranged horizontally so widths add and
            // height goes to the tallest.
            if (size.height == 0) {
                // Take the cross-grain size of the first subview.
                size.height = subviewSize.height;
            } else if ((int)size.height != (int)subviewSize.height) {
                // There's a discrepancy in cross-grain sizes among subviews.
                if (subviewContainsLock) {
                    // Prefer the locked subview.
                    size.height = subviewSize.height;
                } else if (!haveFoundLock) {
                    // This could happen if a session's font changes size.
                    size.height = MAX(size.height, subviewSize.height);
                }
            }
            size.width += subviewSize.width;
        } else {
            // Nonvertical splitters have subviews arranged vertically so heights add and width
            // goes to the widest.
            size.height += subviewSize.height;
            if (size.width == 0) {
                // Take the cross-grain size of the first subview.
                size.width = subviewSize.width;
            } else if ((int)size.width != (int)subviewSize.width) {
                // There's a discrepancy in cross-grain sizes among subviews.
                if (subviewContainsLock) {
                    // Prefer the locked subview.
                    size.width = subviewSize.width;
                } else if (!haveFoundLock) {
                    // This could happen if a session's font changes size.
                    size.width = MAX(size.width, subviewSize.width);
                }
            }
        }
        if (subviewContainsLock) {
            haveFoundLock = YES;
        }
    }

    DLog(@"Size is %@", NSStringFromSize(size));
    return size;
}

// Return the minimum size of a tree of splits so that no session is smaller than
// MIN_SESSION_COLUMNS columns by MIN_SESSION_ROWS rows.
- (NSSize)_recursiveMinSize:(NSSplitView *)node
             respectPinning:(BOOL)respectPinning {
    NSSize size;
    size.width = 0;
    size.height = 0;

    NSSize dividerSize = NSZeroSize;
    if ([node isVertical]) {
        dividerSize.width = [node dividerThickness];
    } else {
        dividerSize.height = [node dividerThickness];
    }

    BOOL first = YES;
    for (id subview in [node subviews]) {
        NSSize subviewSize;
        if (first) {
            first = NO;
        } else {
            // Add the size of the splitter between this pane and the previous one.
            size.width += dividerSize.width;
            size.height += dividerSize.height;
        }

        if ([subview isKindOfClass:[NSSplitView class]]) {
            // Get size of child tree at this subview.
            subviewSize = [self _recursiveMinSize:(NSSplitView*)subview
                                   respectPinning:respectPinning];
        } else {
            // Get size of session at this subview.
            SessionView* sessionView = (SessionView*)subview;
            subviewSize = [self _minSessionSize:sessionView
                                 respectPinning:respectPinning];
            if (node.vertical && respectPinning && sessionView.preferredWidth != nil) {
                subviewSize.width = sessionView.preferredWidth.doubleValue;
            }
        }
        if ([node isVertical]) {
            // Vertical splitters have their subviews arranged horizontally so widths add and
            // height goes to the tallest.
            if (size.height == 0) {
                // Take the cross-grain size of the first subview.
                size.height = subviewSize.height;
            } else if ((int)size.height != (int)subviewSize.height) {
                size.height = MAX(size.height, subviewSize.height);
            }
            size.width += subviewSize.width;
        } else {
            // Nonvertical splitters have subviews arranged vertically so heights add and width
            // goes to the widest.
            size.height += subviewSize.height;
            if (size.width == 0) {
                // Take the cross-grain size of the first subview.
                size.width = subviewSize.width;
            } else if ((int)size.width != (int)subviewSize.width) {
                // There's a discrepancy in cross-grain sizes among subviews.
                size.width = MAX(size.width, subviewSize.width);
            }
        }
    }
    return size;
}

// This returns the content size that would best fit the existing panes. It is the minimum size that
// fits them without having to resize downwards.
- (NSSize)size {
    const NSSize floatsOnly = [self tmuxFloatsOnlySize];
    if (floatsOnly.width > 0 && floatsOnly.height > 0) {
        return floatsOnly;
    }
    BOOL ignore;
    return [self _recursiveSize:root_ containsLock:&ignore];
}

// A tmux window with only floating panes has an empty tiled tree, whose size says nothing. Its size
// is the tmux window's, which the decorated layout gives in points. Zero for any other tab.
- (NSSize)tmuxFloatsOnlySize {
    if (!self.isTmuxTab || self.tiledSessions.count > 0) {
        return NSZeroSize;
    }
    return NSMakeSize([_tmuxFloatParseTree[kLayoutDictPixelWidthKey] doubleValue],
                      [_tmuxFloatParseTree[kLayoutDictPixelHeightKey] doubleValue]);
}

- (void)setReportIdealSizeAsCurrent:(BOOL)v {
    DLog(@"set reportIdealSizeAsCurrent=%@ for tab %@", @(v), self);
    _reportIdeal = v;
}

// This returns the current size
- (NSSize)currentSize {
    const NSSize floatsOnly = [self tmuxFloatsOnlySize];
    if (floatsOnly.width > 0 && floatsOnly.height > 0) {
        DLog(@"Reporting the floats-only tmux window's size %@ for tab %@", NSStringFromSize(floatsOnly), self);
        return floatsOnly;
    }
    if (_reportIdeal) {
        DLog(@"Reporting ideal size %@ for tab %@", NSStringFromSize(self.size), self);
        return [self size];
    } else {
        DLog(@"Reporting size %@ of root frame for tab %@", NSStringFromSize(root_.frame.size), self);
        return [root_ frame].size;
    }
}

- (NSSize)minSize {
    NSSize size = [self _recursiveMinSize:root_ respectPinning:YES];
    // A float contributes its minimum grid at its own font, not its current grid, so a large float
    // does not keep the window from shrinking; it shrinks with it.
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        PTYSession *session = [self sessionForSessionView:pane.sessionView];
        if (!session) {
            continue;
        }
        const NSSize floatMin = [iTermFloatingPaneLayout minimumSizeOfFloatingPaneWithSession:session];
        size.width = MAX(size.width, floatMin.width);
        size.height = MAX(size.height, floatMin.height);
    }
    return size;
}

- (void)setSize:(NSSize)newSize {
    if ([self isTmuxTab]) {
        [_containerView setFrameSize:newSize];
    } else {
        PtyLog(@"PTYTab setSize:%fx%f", (float)newSize.width, (float)newSize.height);
        [self dumpSubviewsOf:root_];
        [self setNativeRootFrameSize:newSize];
        [self adjustSubviewsOf:root_];
        [self _splitViewDidResizeSubviews:root_];
    }
}

- (void)_drawSession:(PTYSession *)session inImage:(NSImage *)viewImage atOrigin:(NSPoint)origin {
    NSImage *textviewImage = [session snapshot];

    origin.y = [viewImage size].height - [textviewImage size].height - origin.y;
    [viewImage lockFocus];
    [textviewImage drawAtPoint:origin
                      fromRect:NSZeroRect
                     operation:NSCompositingOperationSourceOver
                      fraction:1];
    [viewImage unlockFocus];
}

- (void)_recursiveDrawSplit:(NSSplitView *)splitView
                    inImage:(NSImage *)viewImage
                   atOrigin:(NSPoint)splitOrigin {
    NSPoint origin = splitOrigin;
    CGFloat myHeight = [viewImage size].height;
    BOOL first = YES;
    for (NSView *subview in [splitView subviews]) {
        if (first) {
            // No divider left/above first pane.
            first = NO;
        } else {
            // Draw the divider
            [viewImage lockFocus];
            [[splitView dividerColor] set];
            CGFloat dx = 0;
            CGFloat dy = 0;
            CGFloat hx = 0;
            CGFloat hy = 0;
            CGFloat thickness = [splitView dividerThickness];
            if ([splitView isVertical]) {
                dx = thickness;
                hy = [subview frame].size.height;
            } else {
                dy = thickness;
                hx = [subview frame].size.width;
            }
            // flip the y coordinate for drawing
            NSRectFill(NSMakeRect(origin.x, myHeight - origin.y - (dy + hy),
                                  dx + hx, dy + hy));
            [viewImage unlockFocus];

            // Advance the origin past the divider.
            origin.x += dx;
            origin.y += dy;
        }

        if ([subview isKindOfClass:[NSSplitView class]]) {
            [self _recursiveDrawSplit:(NSSplitView*)subview inImage:viewImage atOrigin:origin];
        } else {
            SessionView *sessionView = (SessionView *)subview;
            // flip the y coordinate for drawing
            CGFloat y = myHeight - origin.y - [subview frame].size.height;
            [self _drawSession:[self sessionForSessionView:sessionView]
                       inImage:viewImage
                      atOrigin:NSMakePoint(origin.x, y)];
        }
        if ([splitView isVertical]) {
            origin.x += [subview frame].size.width;
        } else {
            origin.y += [subview frame].size.height;
        }
    }
}

- (NSImage*)image:(BOOL)withSpaceForFrame {
    PtyLog(@"PTYTab image");
    NSRect tabFrame = [[realParentWindow_ tabBarControl] frame];
    NSSize viewSize = [root_ frame].size;
    CGFloat yOrigin = 0;
    CGFloat xOrigin = 0;
    if (withSpaceForFrame) {
        switch ([iTermPreferences intForKey:kPreferenceKeyTabPosition]) {
            case PSMTab_BottomTab:
                viewSize.height += tabFrame.size.height;
                yOrigin += tabFrame.size.height;
                break;

            case PSMTab_TopTab:
                viewSize.height += tabFrame.size.height;
                break;

            case PSMTab_LeftTab:
                xOrigin = tabFrame.size.width;
                viewSize.width += tabFrame.size.width;
                break;

            case PSMTab_RightTab:
                viewSize.width += tabFrame.size.width;
                break;
        }
    }

    if (viewSize.width == 0 || viewSize.height == 0) {
        return nil;
    }
    NSImage* viewImage = [[NSImage alloc] initWithSize:viewSize];
    [viewImage lockFocus];
    [[NSColor clearColor] set];
    NSRectFill(NSMakeRect(0, 0, viewSize.width, viewSize.height));
    [viewImage unlockFocus];

    [self _recursiveDrawSplit:root_ inImage:viewImage atOrigin:NSMakePoint(xOrigin, yOrigin)];
    if (!_floatingPanesHidden && !_floatingPanesTemporarilyHidden) {
        // Floats go on top, back to front. root_ is flipped, as the origins here are.
        for (iTermFloatingPaneView *pane in _floatingPanes) {
            const NSRect rect = [root_ convertRect:pane.splitView.bounds fromView:pane.splitView];
            [self _recursiveDrawSplit:pane.splitView
                              inImage:viewImage
                             atOrigin:NSMakePoint(xOrigin + rect.origin.x, yOrigin + rect.origin.y)];
        }
    }

    return viewImage;
}

- (NSSize)_recursiveRecompact:(NSSplitView *)splitView {
    double offset = 0;
    double maxAgainstGrain = 0;
    double dividerThickness = [splitView dividerThickness];
    BOOL isVertical = [splitView isVertical];
    for (NSView *node in [splitView subviews]) {
        if ([node isKindOfClass:[NSSplitView class]]) {
            NSSize size = [self _recursiveRecompact:(NSSplitView *)node];
            if (isVertical) {
                offset += node.frame.size.width + dividerThickness;
                [node setFrame:NSMakeRect(0, offset, size.width, size.height)];
                maxAgainstGrain = MAX(maxAgainstGrain, size.height);
            } else {
                offset += node.frame.size.height + dividerThickness;
                [node setFrame:NSMakeRect(offset, 0, size.width, size.height)];
                maxAgainstGrain = MAX(maxAgainstGrain, size.width);
            }
        } else {
            SessionView *sv = (SessionView *)node;
            NSRect frame;
            frame.size = [sv compactFrame];
            if (isVertical) {
                frame.origin.x = offset;
                frame.origin.y = 0;
                offset += frame.size.width + dividerThickness;
                maxAgainstGrain = MAX(maxAgainstGrain, frame.size.height);
            } else {
                frame.origin.x = 0;
                frame.origin.y = offset;
                offset += frame.size.height + dividerThickness;
                maxAgainstGrain = MAX(maxAgainstGrain, frame.size.width);
            }
            [sv setFrame:frame];
        }
    }
    return (isVertical ?
            NSMakeSize(offset - dividerThickness, maxAgainstGrain) :
            NSMakeSize(maxAgainstGrain, offset - dividerThickness));
}

- (void)recompact {
    NSSize size = [self _recursiveRecompact:root_];
    DLog(@"Change size of root frame from %@ to %@", NSStringFromSize(root_.frame.size), NSStringFromSize(size));
    if (_tmuxContainer) {
        [root_ setFrame:NSMakeRect(0, 0, size.width, size.height)];
    } else {
        [self setNativeRootFrameSize:size];
    }
    [self fitSubviewsToRoot];
}

- (NSSize)sessionSizeForViewSize:(PTYSession *)aSession {
    PtyLog(@"PTYTab fitSessionToCurrentViewSzie");
    PtyLog(@"fitSessionToCurrentViewSize begins");
    [aSession setScrollBarVisible:[parentWindow_ scrollbarShouldBeVisible]
                            style:[parentWindow_ scrollerStyle]];
    NSSize size = [[aSession view] maximumPossibleScrollViewContentSize];
    DLog(@"Max size is %@", [NSValue valueWithSize:size]);
    const NSSize cellSize = NSMakeSize(MAX(1.0, [[aSession textview] charWidth]),
                                       MAX(1.0, [[aSession textview] lineHeight]));
    int width = (size.width - [iTermPreferences sideMargins] * 2) / cellSize.width;
    int height = (size.height - [iTermPreferences topBottomMargins] * 2) / cellSize.height;
    PtyLog(@"fitSessionToCurrentViewSize %@ gives %d rows", [NSValue valueWithSize:size], height);
    if (width <= 0) {
        RLog(@"WARNING: Session has %d width", width);
        width = 1;
    }
    if (height <= 0) {
        RLog(@"WARNING: Session has %d height", height);
        height = 1;
    }

    PtyLog(@"PTYTab sessionSizeForViewSize: view is %fx%f, set screen to %dx%d", size.width, size.height, width, height);
    return NSMakeSize(width, height);
}

// Resize a session's rows and columns for the existing pixel size of its
// containing view.
- (BOOL)fitSessionToCurrentViewSize:(PTYSession *)aSession {
    iTermFloatingPaneView *floatingPane = [self floatingPaneForSession:aSession];
    if (floatingPane) {
        // A float's grid is canonical. Keep it and change the frame, or every font, margin, scroller
        // or title bar change would quietly cost it rows.
        const VT100GridSize before = VT100GridSizeMake(aSession.columns, aSession.rows);
        if (self.isTmuxTab) {
            [self placeTmuxFloatingPanes];
        } else {
            [iTermFloatingPaneLayout refitFloatingPane:floatingPane session:aSession];
        }
        return !VT100GridSizeEquals(before, VT100GridSizeMake(aSession.columns, aSession.rows));
    }
    __block BOOL result = NO;
    [aSession resetMode];
    [aSession.screen performBlockWithJoinedThreads:^(VT100Terminal *terminal, VT100ScreenMutableState *mutableState, id<VT100ScreenDelegate> delegate) {
        DLog(@"fitSessionToCurrentViewSize:%@", aSession);
        if ([aSession isTmuxClient]) {
            result = NO;
            return;
        }
        NSSize temp = [self sessionSizeForViewSize:aSession];
        result = [self resizeSession:aSession toSize:VT100GridSizeMake(temp.width, temp.height)];
    }];
    return result;
}

- (BOOL)resizeSession:(PTYSession *)aSession toSize:(VT100GridSize)newSize {
    if ([aSession rows] == newSize.height &&
        [aSession columns] == newSize.width) {
        PtyLog(@"PTYTab fitSessionToCurrentViewSize: noop");
        return NO;
    }
    if (newSize.width == [aSession columns] && newSize.height == [aSession rows]) {
        PtyLog(@"fitSessionToWindow - terminating early because session size doesn't change");
        return NO;
    }

    PtyLog(@"fitSessionToCurrentViewSize -  calling setSize:%@", VT100GridSizeDescription(newSize));
    [aSession setSize:newSize];
    [[aSession.view scrollview] setLineScroll:[[aSession textview] lineHeight]];
    [[aSession.view scrollview] setPageScroll:2 * [[aSession textview] lineHeight]];
    if ([aSession backgroundImagePath]) {
        [aSession setBackgroundImagePath:[aSession backgroundImagePath]];
    }
    PtyLog(@"PTYTab fitSessionToCurrentViewSize returns");
    return YES;
}

- (BOOL)hasMultipleSessions {
    return [[root_ subviews] count] > 1;
}

// Return the left/top offset of some divider from its container's origin.
- (CGFloat)_positionOfDivider:(int)theIndex inSplitView:(NSSplitView *)splitView {
    CGFloat p = 0;
    NSArray<NSView *> *subviews = [splitView subviews];
    for (int i = 0; i <= theIndex; ++i) {
        if ([splitView isVertical]) {
            p += [[subviews objectAtIndex:i] frame].size.width;
        } else {
            p += [[subviews objectAtIndex:i] frame].size.height;
        }
        if (i > 0) {
            p += [splitView dividerThickness];
        }
    }
    return p;
}

- (NSSize)_minSizeOfView:(NSView*)view respectPinning:(BOOL)respectPinning {
    if ([view isKindOfClass:[SessionView class]]) {
        SessionView *sessionView = (SessionView*)view;
        return [self _minSessionSize:sessionView
                      respectPinning:respectPinning];
    } else {
        return [self _recursiveMinSize:(NSSplitView*)view
                        respectPinning:respectPinning];
    }
}

// Blur the window if any session is blurred.
- (BOOL)blur {
    int y = 0;
    NSArray<PTYSession *> *sessions = [self tiledSessions];
    for (PTYSession *session in sessions) {
        if ([session transparency] > 0 &&
            [[session textview] useTransparency] &&
            [[[session profile] objectForKey:KEY_BLUR] boolValue]) {
            ++y;
        }
    }
    return y > 0;
}

- (double)blurRadius {
    double sum = 0;
    double count = 0;
    NSArray<PTYSession *> *sessions = [self tiledSessions];
    for (PTYSession *session in sessions) {
        if ([[[session profile] objectForKey:KEY_BLUR] boolValue]) {
            sum += [[session profile] objectForKey:KEY_BLUR_RADIUS] ? [[[session profile] objectForKey:KEY_BLUR_RADIUS] floatValue] : 2.0;
            ++count;
        }
    }
    if (count > 0) {
        return MIN(iTermMaxBlurRadius(), sum / count);
    } else {
        // This shouldn't actually happen, but better safe than divide by zero.
        return 2.0;
    }
}

- (void)updateFloatingPaneUnderlays {
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        PTYSession *session = [self sessionForSessionView:pane.sessionView];
        if (session) {
            [iTermFloatingPaneLayout updateUnderlayOfFloatingPane:pane session:session];
        }
    }
}

- (void)recheckBlur {
    PtyLog(@"PTYTab recheckBlur");
    // Transparency or the window's Use Transparency setting may have changed.
    [self updateFloatingPaneUnderlays];
    if ([realParentWindow_ currentTab] == self &&
        ![[realParentWindow_ window] isMiniaturized]) {
        if ([self blur]) {
            [parentWindow_ enableBlur:[self blurRadius]];
        } else {
            [parentWindow_ disableBlur];
        }
    }

    // Handles a change to the parent window's useTransparency setting.
    [self updateFlexibleViewColors];
}

- (SessionView *)sessionViewWithGUID:(NSString *)guid {
    for (SessionView *view in [self sessionViews]) {
        PTYSession *session = [self sessionForSessionView:view];
        if ([session.guid isEqualToString:guid]) {
            return view;
        }
    }
    return nil;
}

// NOTE: This has a side effect of updating idMap. It maps a number (the "arrangement ID") to a
// sessionView. It also calls -[SessionView saveFrameSize].
- (BOOL)_recursiveEncodeArrangementForView:(NSView *)view
                                     idMap:(NSMutableDictionary<NSNumber *, SessionView *> *)idMap
                               isMaximized:(BOOL)isMaximized
                                  contents:(BOOL)contents
                                   encoder:(id<iTermEncoderAdapter>)encoder
                                   options:(NSDictionary *)options {
    return [PTYTab _recursiveEncodeArrangementForView:view
                                                idMap:idMap
                                          isMaximized:isMaximized
                                             contents:contents
                                              encoder:encoder
                                              options:options
                                        activeSession:self.activeSession
                                    sessionViewFinder:^SessionView *(NSString *guid) {
        return [self sessionViewWithGUID:guid];
    }
                                        sessionFinder:^PTYSession *(SessionView *sessionView) {
        return [self sessionForSessionView:sessionView];
    }];
}

+ (NSSplitView *)placeholderSplitViewForSession:(PTYSession *)session {
    PTYSplitView *splitView = [[PTYSplitView alloc] initWithFrame:session.view.bounds
                                                 uniqueIdentifier:[[NSUUID UUID] UUIDString]];
    splitView.vertical = YES;
    [splitView addSubview:session.view];
    return splitView;
}

+ (BOOL)_recursiveEncodeArrangementForView:(NSView *)view
                                     idMap:(NSMutableDictionary<NSNumber *, SessionView *> *)idMap
                               isMaximized:(BOOL)isMaximized
                                  contents:(BOOL)contents
                                   encoder:(id<iTermEncoderAdapter>)encoder
                                   options:(NSDictionary *)options
                             activeSession:(PTYSession *)activeSession
                         sessionViewFinder:(SessionView *(^NS_NOESCAPE)(NSString *guid))sessionViewFinder
                             sessionFinder:(PTYSession *(^NS_NOESCAPE)(SessionView *sessionView))sessionFinder{
    DLog(@"Encode view %@", view);
    if (isMaximized && options[PTYTabArrangementOptionsOnlySessionID] == nil) {
        encoder[TAB_ARRANGEMENT_IS_MAXIMIZED] = @YES;
    }
    isMaximized = NO;
    if ([view isKindOfClass:[NSSplitView class]]) {
        PTYSplitView *splitView = (PTYSplitView *)view;
        encoder[TAB_ARRANGEMENT_VIEW_TYPE] = VIEW_TYPE_SPLITTER;
        encoder[TAB_ARRANGEMENT_SPLITTER_FRAME] = [PTYTab frameToDict:[view frame]];
        encoder[TAB_ARRANGEMENT_SPLITTER_ID] = splitView.stringUniqueIdentifier;
        encoder[SPLITTER_IS_VERTICAL] = @(splitView.isVertical);

        NSArray<NSView *> *subviews = splitView.subviews;
        if (options[PTYTabArrangementOptionsOnlySessionID] != nil) {
            subviews = @[ sessionViewFinder(options[PTYTabArrangementOptionsOnlySessionID]) ];
        }
        iTermOrderedDictionary<NSString *, __kindof NSView *> *index =
        [iTermOrderedDictionary byMapping:subviews
                                    block:^id _Nonnull(NSUInteger i, __kindof NSView *_Nonnull view) {
            if ([view isKindOfClass:[PTYSplitView class]]) {
                PTYSplitView *splitView = view;
                return splitView.stringUniqueIdentifier;
            }
            PTYSession *session = sessionFinder(view);
            return session.stringUniqueIdentifier;
        }];
        [encoder encodeArrayWithKey:SUBVIEWS
                        identifiers:index.keys
                         generation:iTermGenerationAlwaysEncode
                              block:^BOOL(id<iTermEncoderAdapter>  _Nonnull encoder,
                                          NSInteger i,
                                          NSString * _Nonnull identifier,
                                          BOOL *stop) {
            return [self _recursiveEncodeArrangementForView:index[identifier]
                                                      idMap:idMap
                                                isMaximized:isMaximized
                                                   contents:contents
                                                    encoder:encoder
                                                    options:options
                                              activeSession:activeSession
                                          sessionViewFinder:sessionViewFinder
                                              sessionFinder:sessionFinder];
        }];
        DLog(@"Done encoding splitter view %@", view);
        return YES;
    }
    SessionView *sessionView = (SessionView *)view;
    PTYSession *session = sessionFinder(sessionView);
    if (!session) {
        DLog(@"Failed to find session for view %@", view);
        return NO;
    }
    DLog(@"Will encode session %@", session);
    encoder[TAB_ARRANGEMENT_VIEW_TYPE] = VIEW_TYPE_SESSIONVIEW;
    encoder[TAB_ARRANGEMENT_SESSIONVIEW_FRAME] = [PTYTab frameToDict:[view frame]];
    [encoder encodeDictionaryWithKey:TAB_ARRANGEMENT_SESSION
                          generation:iTermGenerationAlwaysEncode
                               block:^BOOL(id<iTermEncoderAdapter>  _Nonnull encoder) {
        return [session encodeArrangementWithContents:contents
                                              encoder:encoder
                                   replacementProfile:options[PTYTabArrangementOptionsReplacementProfile]
                                          saveProgram:[options[PTYTabArrangementOptionsReplacementSaveProgram] ?: @YES boolValue]
                                         pendingJumps:options[PTYTabArrangementOptionsPendingJumps]
                                              options:options];
    }];
    encoder[TAB_ARRANGEMENT_IS_ACTIVE] = @(session == activeSession || options[PTYTabArrangementOptionsOnlySessionID] != nil);

    if (idMap) {
        const NSUInteger arrangementID = idMap.count;
        encoder[TAB_ARRANGEMENT_ID] = @(arrangementID);
        [sessionView saveFrameSize];
        idMap[@(arrangementID)] = sessionView;
    }

    return YES;
}

+ (void)_recursiveDrawArrangementPreview:(NSDictionary*)arrangement frame:(NSRect)frame dark:(BOOL)dark {
    if ([[arrangement objectForKey:TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER]) {
        BOOL isVerticalSplitter = [[arrangement objectForKey:SPLITTER_IS_VERTICAL] boolValue];
        float xExtent = 0;
        float yExtent = 0;
        float dx = 0;
        float dy = 0;
        float pw, ph;
        NSArray *subviews = [arrangement objectForKey:SUBVIEWS];
        if (isVerticalSplitter) {
            yExtent = frame.size.height;
            dx = frame.size.width / [subviews count];
            pw = dx;
            ph = yExtent;
        } else {
            xExtent = frame.size.width;
            dy = frame.size.height / [subviews count];
            pw = xExtent;
            ph = dy;
        }
        double x = frame.origin.x;
        double y = frame.origin.y;
        for (int i = 0; i < [subviews count]; i++) {
            NSDictionary* subArrangement = [subviews objectAtIndex:i];
            NSRect subFrame = NSMakeRect(x, y, pw, ph);
            [PTYTab _recursiveDrawArrangementPreview:subArrangement frame:subFrame dark:dark];
            x += dx;
            y += dy;
        }
        [[NSColor grayColor] set];
        x = frame.origin.x;
        y = frame.origin.y;
        for (int i = 0; i < [subviews count]; i++) {
            NSBezierPath *line = [[NSBezierPath alloc] init];
            [line moveToPoint:NSMakePoint(x, y)];
            [line lineToPoint:NSMakePoint(x + xExtent, y + yExtent)];
            [line stroke];
            x += dx;
            y += dy;
        }
    } else {
        [PTYSession drawArrangementPreview:[arrangement objectForKey:TAB_ARRANGEMENT_SESSION] frame:frame dark:dark];
    }
}

+ (__kindof NSView *)_recursiveRestoreSplitters:(NSDictionary<NSString *, id> *)arrangement
                                      fromIdMap:(NSDictionary<NSNumber *, SessionView *> *)idMap
                                     sessionMap:(NSDictionary<NSString *, PTYSession *> *)sessionMap
                                revivedSessions:(NSMutableArray<PTYSession *> *)revivedSessions {
    return [iTermSplitTreeRebuilder buildSplitterTreeForArrangement:arrangement
                                                              idMap:idMap
                                                         sessionMap:sessionMap
                                                    revivedSessions:revivedSessions];
}

+ (BOOL)recursiveArrangementNode:(NSDictionary *)arrangement
                      passesTest:(BOOL (^NS_NOESCAPE)(NSDictionary *candidate))closure {
    if ([[arrangement objectForKey:TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER]) {
        for (NSDictionary<NSString *, id> *subArrangement in arrangement[SUBVIEWS]) {
            if ([PTYTab recursiveArrangementNode:subArrangement passesTest:closure]) {
                return YES;
            }
        }
        return NO;
    } else {
        return [PTYSession arrangement:arrangement[TAB_ARRANGEMENT_SESSION] passesTest:closure];
    }
}

+ (NSDictionary *)recursiveModifiedArrangementNode:(NSDictionary *)arrangement
                                           mutator:(NSDictionary *(^)(NSDictionary *))mutator {
    if ([[arrangement objectForKey:TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER]) {
        NSMutableArray *repairedSubviews = [NSMutableArray array];
        for (NSDictionary<NSString *, id> *subArrangement in arrangement[SUBVIEWS]) {
            [repairedSubviews addObject:[PTYTab recursiveModifiedArrangementNode:subArrangement
                                                                         mutator:mutator]];
        }
        NSMutableDictionary *result = [arrangement mutableCopy];
        result[SUBVIEWS] = repairedSubviews;
        return result;
    } else {
        NSDictionary *repairedSession = [PTYSession modifiedArrangement:arrangement[TAB_ARRANGEMENT_SESSION] mutator:mutator];
        NSMutableDictionary *result = [arrangement mutableCopy];
        result[TAB_ARRANGEMENT_SESSION] = repairedSession;
        return result;
    }
}

+ (NSDictionary *)recursiveRepairedArrangementNode:(NSDictionary *)arrangement
                          replacingProfileWithGUID:(NSString *)badGuid
                                       withProfile:(Profile *)goodProfile {
    if ([[arrangement objectForKey:TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER]) {
        NSMutableArray *repairedSubviews = [NSMutableArray array];
        for (NSDictionary<NSString *, id> *subArrangement in arrangement[SUBVIEWS]) {
            [repairedSubviews addObject:[PTYTab recursiveRepairedArrangementNode:subArrangement
                                                        replacingProfileWithGUID:badGuid
                                                                     withProfile:goodProfile]];
        }
        NSMutableDictionary *result = [arrangement mutableCopy];
        result[SUBVIEWS] = repairedSubviews;
        return result;
    } else {
        NSDictionary *repairedSession = [PTYSession repairedArrangement:arrangement[TAB_ARRANGEMENT_SESSION] replacingProfileWithGUID:badGuid withProfile:goodProfile];
        NSMutableDictionary *result = [arrangement mutableCopy];
        result[TAB_ARRANGEMENT_SESSION] = repairedSession;
        return result;
    }
}

+ (NSDictionary *)recursiveRepairedArrangementNode:(NSDictionary *)arrangement
                  replacingOldCWDOfSessionWithGUID:(NSString *)guid
                                        withOldCWD:(NSString *)replacementOldCWD {
    if ([arrangement[TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER]) {
        NSArray *subviews = arrangement[SUBVIEWS];
        NSArray *repairedSubviews = [subviews mapWithBlock:^id(NSDictionary<NSString *, id> *subArrangement) {
            return [PTYTab recursiveRepairedArrangementNode:subArrangement
                           replacingOldCWDOfSessionWithGUID:guid
                                                 withOldCWD:replacementOldCWD];
        }];
        return [arrangement dictionaryBySettingObject:repairedSubviews forKey:SUBVIEWS];
    }

    return [arrangement dictionaryBySettingObject:[PTYSession repairedArrangement:arrangement[TAB_ARRANGEMENT_SESSION]
                                                 replacingOldCWDOfSessionWithGUID:guid
                                                                       withOldCWD:replacementOldCWD]
                                           forKey:TAB_ARRANGEMENT_SESSION];
}

+ (NSDictionary *)recursiveFindSessionArrangementWithGUID:(NSString *)sessionGUID
                                                     node:(NSDictionary *)arrangement {
    if ([[arrangement objectForKey:TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER]) {
        for (NSDictionary<NSString *, id> *subArrangement in arrangement[SUBVIEWS]) {
            NSDictionary *result = [PTYTab recursiveFindSessionArrangementWithGUID:sessionGUID node:subArrangement];
            if (result) {
                return result;
            }
        }
        return nil;
    }
    NSString *guid = [PTYSession guidInArrangement:arrangement[TAB_ARRANGEMENT_SESSION]];
    if (!guid) {
        return nil;
    }
    return [sessionGUID isEqualToString:guid] ? arrangement[TAB_ARRANGEMENT_SESSION] : nil;
}

+ (NSDictionary *)recursiveRepairedArrangementNode:(NSDictionary *)arrangement
                                    profileMutator:(Profile *(^)(Profile *))profileMutator {
    if ([arrangement[TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER]) {
        NSArray *subviews = arrangement[SUBVIEWS];
        NSArray *repairedSubviews = [subviews mapWithBlock:^id(NSDictionary<NSString *, id> *subArrangement) {
            return [PTYTab recursiveRepairedArrangementNode:subArrangement
                                             profileMutator:profileMutator];
        }];
        return [arrangement dictionaryBySettingObject:repairedSubviews forKey:SUBVIEWS];
    }

    return [arrangement dictionaryBySettingObject:[PTYSession repairedArrangement:arrangement[TAB_ARRANGEMENT_SESSION]
                                                                   profileMutator:profileMutator]
                                           forKey:TAB_ARRANGEMENT_SESSION];
}

+ (NSDictionary *)recursiveRepairedArrangementNode:(NSDictionary *)arrangement
                               settingCustomLocale:(NSString *)lang {
    if ([arrangement[TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER]) {
        NSArray *subviews = arrangement[SUBVIEWS];
        NSArray *repairedSubviews = [subviews mapWithBlock:^id(NSDictionary<NSString *, id> *subArrangement) {
            return [PTYTab recursiveRepairedArrangementNode:subArrangement
                                        settingCustomLocale:lang];
        }];
        return [arrangement dictionaryBySettingObject:repairedSubviews forKey:SUBVIEWS];
    }

    return [arrangement dictionaryBySettingObject:[PTYSession repairedArrangement:arrangement[TAB_ARRANGEMENT_SESSION]
                                                              settingCustomLocale:lang]
                                           forKey:TAB_ARRANGEMENT_SESSION];
}

- (PTYSession *)_recursiveRestoreSessions:(NSDictionary<NSString *, id> *)arrangement
                                    named:(NSString *)arrangementName
                                   atNode:(__kindof NSView *)view
                                    inTab:(PTYTab *)theTab
                            forObjectType:(iTermObjectType)objectType
                       partialAttachments:(NSDictionary *)partialAttachments
                                  options:(NSDictionary *)options {
    if ([[arrangement objectForKey:TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER]) {
        assert([view isKindOfClass:[NSSplitView class]]);
        NSSplitView* splitter = (NSSplitView*)view;
        NSArray<NSDictionary<NSString *, id> *> *subArrangements = [arrangement objectForKey:SUBVIEWS];
        PTYSession* active = nil;
        iTermObjectType subObjectType = objectType;
        for (NSInteger i = 0; i < [subArrangements count] && i < splitter.subviews.count; ++i) {
            NSDictionary<NSString *, id> *subArrangement = subArrangements[i];
            PTYSession *session = [self _recursiveRestoreSessions:subArrangement
                                                            named:arrangementName
                                                           atNode:[[splitter subviews] objectAtIndex:i]
                                                            inTab:theTab
                                                    forObjectType:subObjectType
                                               partialAttachments:partialAttachments
                                                          options:options];
            if (session) {
                active = session;
            }
            subObjectType = iTermPaneObject;
        }
        return active;
    } else {
        assert([view isKindOfClass:[SessionView class]]);
        SessionView *sessionView = view;

        NSNumber *windowPaneNumber = [arrangement objectForKey:TAB_ARRANGEMENT_TMUX_WINDOW_PANE];
        NSString *uniqueId = [PTYSession guidInArrangement:arrangement[TAB_ARRANGEMENT_SESSION]];
        PTYSession *session;
        if (uniqueId && [self sessionForSessionView:sessionView]) {  // TODO: Is it right to check if session exists here?
            session = [self sessionForSessionView:sessionView];
            session.delegate = self;
        } else if (windowPaneNumber && [self sessionForSessionView:sessionView]) {
            // Re-use existing session because the session view was recycled
            // from the existing view hierarchy when the tmux layout changed but
            // this session was not added or removed.
            session = [self sessionForSessionView:sessionView];
            [session setSizeFromArrangement:[arrangement objectForKey:TAB_ARRANGEMENT_SESSION]];
        } else {
            session = [PTYSession sessionFromArrangement:[arrangement objectForKey:TAB_ARRANGEMENT_SESSION]
                                                   named:arrangementName
                                                  inView:view
                                            withDelegate:theTab
                                           forObjectType:objectType
                                      partialAttachments:partialAttachments
                                                 options:options];
            [self.viewToSessionMap setObject:session forKey:view];
        }
        if ([[arrangement objectForKey:TAB_ARRANGEMENT_IS_ACTIVE] boolValue]) {
            return session;
        } else {
            return nil;
        }
    }
}

+ (void)drawArrangementPreview:(NSDictionary*)arrangement frame:(NSRect)frame dark:(BOOL)dark {
    [PTYTab _recursiveDrawArrangementPreview:[arrangement objectForKey:TAB_ARRANGEMENT_ROOT]
                                       frame:frame
                                        dark:dark];
}

- (NSArray *)_recursiveSplittersFromNode:(NSSplitView *)node
                               splitters:(NSArray<NSSplitView *> *)splitters {
    NSArray<NSSplitView *> *result = [splitters arrayByAddingObject:node];
    for (id subview in node.subviews) {
        if ([subview isKindOfClass:[NSSplitView class]]) {
            result = [self _recursiveSplittersFromNode:subview splitters:result];
        }
    }
    return result;
}

- (NSArray<NSSplitView *> *)splitters {
    return [self _recursiveSplittersFromNode:root_ splitters:@[ ]];
}

- (void)replaceWithContentsOfTab:(PTYTab *)tabToGut {
    // This rewrites root_'s subviews wholesale (below). If either tab is
    // maximized, its root_ holds only the zoomed view with the rest parked in
    // idMap_, and isMaximized_/idMap_/savedArrangement_ describe a layout this
    // rewrite would invalidate, leaving root_'s subview count != 1 and crashing
    // a later -unmaximize (including during teardown). Restore both tabs to
    // their full trees first, matching the pattern in -swapSession:*. See issue
    // 12992.
    if (isMaximized_) {
        [self unmaximize];
    }
    if (tabToGut->isMaximized_) {
        [tabToGut unmaximize];
    }
    for (PTYSession *aSession in [tabToGut tiledSessions]) {
        aSession.delegate = self;
    }
    for (PTYSplitView *splitview in [self splitters]) {
        if (splitview != root_) {
            splitview.delegate = nil;
        }
    }
    for (PTYSplitView *splitview in [tabToGut splitters]) {
        if (splitview != tabToGut->root_) {
            splitview.delegate = self;
        }
    }

    while (root_.subviews.count) {
        [root_.subviews[0] removeFromSuperview];
    }
    [root_ setVertical:tabToGut->root_.isVertical];
    while (tabToGut->root_.subviews.count) {
        [root_ addSubview:tabToGut->root_.subviews[0]];
    }
    for (SessionView *sessionView in tabToGut.viewToSessionMap) {
        [self.viewToSessionMap setObject:[tabToGut.viewToSessionMap objectForKey:sessionView]
                                  forKey:sessionView];
    }
    [tabToGut.viewToSessionMap removeAllObjects];

    // We just absorbed another tab's sessions (and any status they carry)
    // without going through numberOfSessionsDidChange, so recompute. tabToGut
    // is now empty and about to be discarded, so it needs no update.
    [self updateAggregatedTabStatus];
}

// Lets the root be smaller than the tab, with the container filling the space around it.
- (void)enableFlexibleView {
    assert(!_tmuxContainer);
    _tmuxContainer = YES;
    _containerView.rootFillsBounds = NO;
    _containerView.color = [self flexibleViewColor];
    [_containerView setFlipped:YES];
    [root_ setAutoresizingMask:NSViewMaxXMargin | NSViewMaxYMargin];
    [root_ setFrameOrigin:NSZeroPoint];
}

- (void)notifyWindowChanged {
    if ([self isTmuxTab]) {
        if (!_tmuxContainer) {
            [self enableFlexibleView];
        }
        [self updateFlexibleViewColors];
        [_containerView setFrameSize:[[realParentWindow_ tabView] frame].size];
        for (PTYSession *aSession in [self sessions]) {
            // Because it's a tmux view it won't automatically resize.
            [[aSession view] updateTitleFrame];
        }
    }
}

+ (void)_recursiveOpenPartialAttachments:(NSDictionary *)arrangement
                              completion:(void (^)(NSDictionary *))completion {
    static id lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lock = [[NSObject alloc] init];
    });
    if ([arrangement[TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER]) {
        DLog(@"_recursiveOpenPartialAttachments: found splitter");
        NSArray<NSDictionary<NSString *, id> *> *subArrangements = [arrangement objectForKey:SUBVIEWS];
        __block NSDictionary *result = [[NSDictionary alloc] init];
        dispatch_group_t group = dispatch_group_create();
        for (NSDictionary *subArrangement in subArrangements) {
            dispatch_group_enter(group);
            DLog(@"_recursiveOpenPartialAttachments: recurse");
            [self _recursiveOpenPartialAttachments:subArrangement completion:^(NSDictionary *dict) {
                DLog(@"_recursiveOpenPartialAttachments: got a result from a subview");
                @synchronized(lock) {
                    result = [result dictionaryByMergingDictionary:[dict copy]];
                }
                dispatch_group_leave(group);
            }];
        }
        dispatch_group_notify(group, dispatch_get_main_queue(), ^{
            DLog(@"_recursiveOpenPartialAttachments: got results from all subviews");
            completion(result);
        });
    } else {
        DLog(@"_recursiveOpenPartialAttachments: found session");
        [PTYSession openPartialAttachmentsForArrangement:arrangement[TAB_ARRANGEMENT_SESSION]
                                              completion:completion];
    }
}

+ (void)openPartialAttachmentsForArrangement:(NSDictionary *)arrangement
                                  completion:(void (^)(NSDictionary *))completion {
    NSArray<NSDictionary *> *floatingNodes = [self floatingNodesInArrangement:arrangement];
    if (floatingNodes.count == 0) {
        [self _recursiveOpenPartialAttachments:arrangement[TAB_ARRANGEMENT_ROOT]
                                    completion:completion];
        return;
    }
    // Without the floats, their processes would not be reattached: each float would start fresh
    // and its old process would be adopted as an orphan.
    NSArray<NSDictionary *> *nodes = [@[ arrangement[TAB_ARRANGEMENT_ROOT] ?: @{} ] arrayByAddingObjectsFromArray:floatingNodes];
    __block NSDictionary *result = @{};
    NSObject *lock = [[NSObject alloc] init];
    dispatch_group_t group = dispatch_group_create();
    for (NSDictionary *node in nodes) {
        dispatch_group_enter(group);
        [self _recursiveOpenPartialAttachments:node completion:^(NSDictionary *dict) {
            @synchronized(lock) {
                result = [result dictionaryByMergingDictionary:[dict copy]];
            }
            dispatch_group_leave(group);
        }];
    }
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        completion(result);
    });
}

// reservedTabGUIDs gives GUIDs of other tabs which are not reachable through
// iTermController.terminals because they are siblings of a window that is still being created.
// It's passed in to ensure that tab GUIDs are truly globally unique.
+ (PTYTab *)tabWithArrangement:(NSDictionary*)arrangement
                         named:(NSString *)arrangementName
                    inTerminal:(NSWindowController<iTermWindowController> *)term
               hasFlexibleView:(BOOL)hasFlexible
                       viewMap:(NSDictionary<NSNumber *, SessionView *> *)viewMap
                    sessionMap:(NSDictionary<NSString *, PTYSession *> *)sessionMap
                tmuxController:(TmuxController *)tmuxController
            partialAttachments:(NSDictionary *)partialAttachments
              reservedTabGUIDs:(NSSet<NSString *> *)reservedTabGUIDs
                       options:(NSDictionary *)options {
    PTYTab *theTab;
    NSMutableArray<PTYSession *> *revivedSessions = [NSMutableArray array];
    // Build a tree with splitters and SessionViews but no PTYSessions.
    NSSplitView *newRoot = (NSSplitView *)[PTYTab _recursiveRestoreSplitters:[arrangement objectForKey:TAB_ARRANGEMENT_ROOT]
                                                                   fromIdMap:viewMap
                                                                  sessionMap:sessionMap
                                                             revivedSessions:revivedSessions];

    // Create a tab.
    theTab = [[PTYTab alloc] initWithRoot:newRoot sessions:nil];
    theTab->tmuxController_ = tmuxController;
    if (hasFlexible) {
        [theTab enableFlexibleView];
    }
    [theTab setParentWindow:term];
    theTab.delegate = term;

    [theTab setObjectCount:[term numberOfTabs] + 1];

    // Instantiate sessions in the skeleton view tree.
    iTermObjectType objectType;
    if ([term numberOfTabs] == 0) {
        objectType = iTermWindowObject;
    } else {
        objectType = iTermTabObject;
    }
    // Give the tab a mapping from view to session for sessions that were revived. These come from
    // _recursiveRestoreSplitters:fromIdMap:sessionMap:revivedSession: matching up sessions in
    // revivedSessions with their uinque IDs in the arrangement.
    for (PTYSession *session in revivedSessions) {
        [theTab.viewToSessionMap setObject:session forKey:session.view];
    }
    [theTab setActiveSession:[theTab _recursiveRestoreSessions:[arrangement objectForKey:TAB_ARRANGEMENT_ROOT]
                                                         named:arrangementName
                                                        atNode:theTab->root_
                                                         inTab:theTab
                                                 forObjectType:objectType
                                            partialAttachments:partialAttachments
                                                       options:options]];
    PTYSession *activeFloat = [theTab restoreFloatingPanesFromArrangement:arrangement
                                                                    named:arrangementName
                                                               sessionMap:sessionMap
                                                       partialAttachments:partialAttachments
                                                                  options:options];
    if (activeFloat) {
        [theTab setActiveSession:activeFloat];
    }
    RLog(@"%@: restoring tab title override from arrangement", theTab);
    theTab.titleOverride = [arrangement[TAB_ARRANGEMENT_TITLE_OVERRIDE] nilIfNull];
    theTab->_pinned = [arrangement[TAB_ARRANGEMENT_PINNED] boolValue];
    theTab.tabGroupID = [arrangement[TAB_ARRANGEMENT_GROUP_ID] nilIfNull];
    theTab.tabGroupName = [arrangement[TAB_ARRANGEMENT_GROUP_NAME] nilIfNull];
    NSDictionary *groupColorDict = [arrangement[TAB_ARRANGEMENT_GROUP_COLOR] nilIfNull];
    if (groupColorDict) {
        theTab.tabGroupColor = [groupColorDict colorValue];
    }
    theTab.tabGroupCollapsed = [arrangement[TAB_ARRANGEMENT_GROUP_COLLAPSED] boolValue];
    // A parent is meaningful only for a grouped tab.
    if (theTab.tabGroupID) {
        theTab.tabGroupParentID = [arrangement[TAB_ARRANGEMENT_GROUP_PARENT_ID] nilIfNull];
    }
    if (theTab.tabGroupParentID) {
        theTab.tabGroupParentName = [arrangement[TAB_ARRANGEMENT_GROUP_PARENT_NAME] nilIfNull];
        NSDictionary *parentColorDict = [arrangement[TAB_ARRANGEMENT_GROUP_PARENT_COLOR] nilIfNull];
        if (parentColorDict) {
            theTab.tabGroupParentColor = [parentColorDict colorValue];
        }
        theTab.tabGroupParentCollapsed = [arrangement[TAB_ARRANGEMENT_GROUP_PARENT_COLLAPSED] boolValue];
    }
    NSString *guid = arrangement[TAB_GUID];
    if (guid) {
        if ([[iTermController sharedInstance] tabWithGUID:guid] ||
            [reservedTabGUIDs containsObject:guid]) {
            theTab->_guid = [[NSUUID UUID] UUIDString];
        } else {
            theTab->_guid = arrangement[TAB_GUID];
        }
    }
    [theTab updateTmuxTitleMonitor];
    return theTab;
}

+ (BOOL)arrangement:(NSDictionary *)arrangement
         passesTest:(BOOL (^NS_NOESCAPE)(NSDictionary *candidate))closure {
    if ([PTYTab recursiveArrangementNode:arrangement[TAB_ARRANGEMENT_ROOT] passesTest:closure]) {
        return YES;
    }
    for (NSDictionary *node in [self floatingNodesInArrangement:arrangement]) {
        if ([PTYTab recursiveArrangementNode:node passesTest:closure]) {
            return YES;
        }
    }
    return NO;
}

+ (NSDictionary *)modifiedArrangement:(NSDictionary *)arrangement
                              mutator:(NSDictionary *(^)(NSDictionary *))mutator {
    return [self arrangement:arrangement transformingNodes:^NSDictionary *(NSDictionary *node) {
        return [PTYTab recursiveModifiedArrangementNode:node mutator:mutator];
    }];
}

+ (NSDictionary *)arrangementRemovingTabGroupParent:(NSDictionary *)arrangement {
    NSMutableDictionary *result = [arrangement mutableCopy];
    [result removeObjectsForKeys:@[ TAB_ARRANGEMENT_GROUP_PARENT_ID,
                                    TAB_ARRANGEMENT_GROUP_PARENT_NAME,
                                    TAB_ARRANGEMENT_GROUP_PARENT_COLOR,
                                    TAB_ARRANGEMENT_GROUP_PARENT_COLLAPSED ]];
    return result;
}

+ (NSDictionary *)arrangementRemovingTabGroup:(NSDictionary *)arrangement {
    NSMutableDictionary *result = [[self arrangementRemovingTabGroupParent:arrangement] mutableCopy];
    [result removeObjectsForKeys:@[ TAB_ARRANGEMENT_GROUP_ID,
                                    TAB_ARRANGEMENT_GROUP_NAME,
                                    TAB_ARRANGEMENT_GROUP_COLOR,
                                    TAB_ARRANGEMENT_GROUP_COLLAPSED ]];
    return result;
}

+ (NSDictionary *)arrangement:(NSDictionary *)arrangement settingPinned:(BOOL)pinned {
    NSMutableDictionary *result = [arrangement mutableCopy];
    result[TAB_ARRANGEMENT_PINNED] = @(pinned);
    return result;
}

+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
             replacingProfileWithGUID:(NSString *)badGuid
                          withProfile:(Profile *)goodProfile {
    return [self arrangement:arrangement transformingNodes:^NSDictionary *(NSDictionary *node) {
        return [PTYTab recursiveRepairedArrangementNode:node
                               replacingProfileWithGUID:badGuid
                                            withProfile:goodProfile];
    }];
}

+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
     replacingOldCWDOfSessionWithGUID:(NSString *)guid
                           withOldCWD:(NSString *)replacementOldCWD {
    return [self arrangement:arrangement transformingNodes:^NSDictionary *(NSDictionary *node) {
        return [PTYTab recursiveRepairedArrangementNode:node
                       replacingOldCWDOfSessionWithGUID:guid
                                             withOldCWD:replacementOldCWD];
    }];
}

+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
                       profileMutator:(Profile *(^)(Profile *))profileMutator {
    return [self arrangement:arrangement transformingNodes:^NSDictionary *(NSDictionary *node) {
        return [PTYTab recursiveRepairedArrangementNode:node profileMutator:profileMutator];
    }];
}

+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
                  settingCustomLocale:(NSString *)lang {
    return [self arrangement:arrangement transformingNodes:^NSDictionary *(NSDictionary *node) {
        return [PTYTab recursiveRepairedArrangementNode:node settingCustomLocale:lang];
    }];
}

+ (NSDictionary *)arrangementForSessionWithGUID:(NSString *)sessionGUID
                                  inArrangement:(NSDictionary *)arrangement {
    NSDictionary *found = [PTYTab recursiveFindSessionArrangementWithGUID:sessionGUID
                                                                    node:arrangement[TAB_ARRANGEMENT_ROOT]];
    for (NSDictionary *node in [self floatingNodesInArrangement:arrangement]) {
        if (found) {
            break;
        }
        found = [PTYTab recursiveFindSessionArrangementWithGUID:sessionGUID node:node];
    }
    return found;
}

// This can only be used in conjunction with
// +[tabWithArrangement:inTerminal:hasFlexibleView:viewMap:].
- (void)didAddToTerminal:(NSWindowController<iTermWindowController> *)term
         withArrangement:(NSDictionary *)arrangement {
    NSDictionary* root = [arrangement objectForKey:TAB_ARRANGEMENT_ROOT];
    if ([root[TAB_ARRANGEMENT_IS_MAXIMIZED] boolValue]) {
        [self maximize];
    }

    [self numberOfSessionsDidChange];
    [term setDimmingForSessions];

    // Handle old-style (now deprecated) tab color field.
    NSString *colorName = [arrangement objectForKey:TAB_ARRANGEMENT_COLOR];
    NSColor *tabColor = [[self class] colorForHtmlName:colorName];
    if (tabColor) {
        PTYSession *session = [self activeSession];
        [session setSessionSpecificProfileValues:@{ [session amendedColorKey:KEY_TAB_COLOR]: [tabColor dictionaryValue],
                                                     [session amendedColorKey:KEY_USE_TAB_COLOR]: @YES }];
    } else {
        [term updateTabColors];
    }
    for (PTYSession *session in self.sessions) {
        [session didFinishRestoration];
    }
}

// Uses idMap_ to reconstitute the TAB_ARRANGEMENT_SESSION elements of an arrangement including their
// contents.
- (BOOL)encodeArrangementNodeWithContents:(BOOL)includeContents
                      fromArrangementNode:(NSDictionary *)node
                                  encoder:(id<iTermEncoderAdapter>)encoder
                                  options:(NSDictionary *)options {
    DLog(@"Encode arragnement for %@ from node %@", self, node);
    return [PTYTab encodeArrangementNodeWithContents:includeContents
                                 fromArrangementNode:node
                                             encoder:encoder
                                             options:options
                                               idMap:idMap_
                                       sessionFinder:^PTYSession *(SessionView *sessionView) {
        return [self sessionForSessionView:sessionView];
    }];
}

+ (BOOL)encodeArrangementNodeWithContents:(BOOL)includeContents
                      fromArrangementNode:(NSDictionary *)node
                                  encoder:(id<iTermEncoderAdapter>)encoder
                                  options:(NSDictionary *)options
                                    idMap:(NSMutableDictionary<NSNumber *, SessionView *> *)idMap
                            sessionFinder:(PTYSession *(^NS_NOESCAPE)(SessionView *sessionView))sessionFinder {
    if ([node[TAB_ARRANGEMENT_VIEW_TYPE] isEqual:VIEW_TYPE_SPLITTER]) {
        // Add everything in node except SUBVIEWS
        [node enumerateKeysAndObjectsUsingBlock:^(id  _Nonnull key, id  _Nonnull obj, BOOL * _Nonnull stop) {
            if ([key isEqual:SUBVIEWS]) {
                return;
            }
            encoder[key] = obj;
        }];

        iTermOrderedDictionary<NSString *, NSDictionary *> *index =
        [iTermOrderedDictionary byMapping:node[SUBVIEWS]
                                    block:^id _Nonnull(NSUInteger i,
                                                       NSDictionary * _Nonnull subnode) {
            if ([subnode[TAB_ARRANGEMENT_VIEW_TYPE] isEqual:VIEW_TYPE_SPLITTER]) {
                return subnode[TAB_ARRANGEMENT_SPLITTER_ID] ?: [@(i) stringValue];
            } else {
                return [PTYSession guidInArrangement:subnode[TAB_ARRANGEMENT_SESSION]] ?: [@(i) stringValue];
            }
        }];
        __block BOOL ok = YES;
        [encoder encodeArrayWithKey:SUBVIEWS
                        identifiers:index.keys
                         generation:iTermGenerationAlwaysEncode
                              block:^BOOL(id<iTermEncoderAdapter>  _Nonnull encoder,
                                          NSInteger i,
                                          NSString * _Nonnull identifier,
                                          BOOL *stop) {
            NSDictionary *subnode = index[identifier];
            if (![self encodeArrangementNodeWithContents:includeContents
                                     fromArrangementNode:subnode
                                                 encoder:encoder
                                                 options:options
                                                   idMap:idMap
                                           sessionFinder:sessionFinder]) {
                // If one leaf fails to encode, toss the whole tab out because it'll be a disaster
                // trying to restore it.
                ok = NO;
                return NO;
            }
            return YES;
        }];
        return ok;
    }

    // Leaf node case.
    // Add everything in node except TAB_ARRANGEMENT_SESSION.
    [node enumerateKeysAndObjectsUsingBlock:^(id  _Nonnull key, id  _Nonnull obj, BOOL * _Nonnull stop) {
        if ([key isEqual:TAB_ARRANGEMENT_SESSION]) {
            return;
        }
        encoder[key] = obj;
    }];

    // If something should go wrong, it's better to do nothing than to
    // assert. Bad inputs are always possible.
    NSNumber *sessionId = node[TAB_ARRANGEMENT_ID];
    if (!sessionId) {
        RLog(@"No session ID in arrangement node %@", node);
        return NO;
    }

    SessionView *sessionView = idMap[sessionId];
    if (![sessionView isKindOfClass:[SessionView class]]) {
        RLog(@"Bogus value in idmap for key %@: %@", sessionId, sessionView);
        return NO;
    }
    PTYSession *session = sessionFinder(sessionView);
    if (!session) {
        RLog(@"No session for view");
        return NO;
    }
    return [encoder encodeDictionaryWithKey:TAB_ARRANGEMENT_SESSION
                                 generation:iTermGenerationAlwaysEncode
                                      block:^BOOL(id<iTermEncoderAdapter>  _Nonnull encoder) {
        return [session encodeArrangementWithContents:includeContents
                                              encoder:encoder
                                   replacementProfile:nil
                                          saveProgram:YES
                                         pendingJumps:nil
                                              options:options];
    }];
}

NSString *const PTYTabArrangementOptionsOnlySessionID = @"PTYTabArrangementOptionsOnlySessionID";
NSString *const PTYTabArrangementOptionsReplacementProfile = @"PTYTabArrangementOptionsReplacementProfile";
NSString *const PTYTabArrangementOptionsReplacementSaveProgram = @"PTYTabArrangementOptionsReplacementSaveProgram";
NSString *const PTYTabArrangementOptionsPendingJumps = @"PTYTabArrangementOptionsPendingJumps";

// This method used to take a gross shortcut and call -unmaximize and
// -maximize. Because we support 10.7 window restoration, it gets called
// periodically. Issue 3389 calls out a "flash" that happens because of this.
// In the future make sure this method doesn't do anything that could affect
// the view's appearance, such as temporary resizing.
- (NSDictionary *)arrangementConstructingIdMap:(BOOL)constructIdMap
                                      contents:(BOOL)contents {
    return [self arrangementConstructingIdMap:constructIdMap contents:contents options:@{}];
}

- (NSDictionary *)arrangementConstructingIdMap:(BOOL)constructIdMap
                                      contents:(BOOL)contents
                                       options:(NSDictionary *)options {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    iTermMutableDictionaryEncoderAdapter *adapter = [[iTermMutableDictionaryEncoderAdapter alloc] initWithMutableDictionary:dict];
    const BOOL commit = [self encodeWithContents:contents
                                  constructIdMap:constructIdMap
                                         encoder:adapter
                                         options:options];
    if (!commit) {
        return nil;
    }
    return dict;
}

- (NSDictionary *)arrangementWithOnlySession:(PTYSession *)session
                                     profile:(Profile *)profile
                                 saveProgram:(BOOL)saveProgram
                                pendingJumps:(NSArray<iTermSSHReconnectionInfo *> *)pendingJumps {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    iTermMutableDictionaryEncoderAdapter *adapter = [[iTermMutableDictionaryEncoderAdapter alloc] initWithMutableDictionary:dict];

    NSDictionary *options = [@{ PTYTabArrangementOptionsOnlySessionID: session.guid,
                                PTYTabArrangementOptionsReplacementProfile: profile,
                                PTYTabArrangementOptionsPendingJumps: pendingJumps ?: [NSNull null],
                                PTYTabArrangementOptionsReplacementSaveProgram: @(saveProgram),
                             } dictionaryByRemovingNullValues];
    const BOOL commit = [self encodeWithContents:NO
                                  constructIdMap:NO
                                         encoder:adapter
                                         options:options];
    if (!commit) {
        return nil;
    }
    return dict;
}

- (BOOL)encodeWithContents:(BOOL)contents
                   encoder:(id<iTermEncoderAdapter>)encoder {
    return [self encodeWithContents:contents constructIdMap:NO encoder:encoder options:@{}];
}

+ (BOOL)encodeWithContents:(BOOL)contents
            constructIdMap:(BOOL)constructIdMap
                   encoder:(id<iTermEncoderAdapter>)encoder
                   options:(NSDictionary *)options
             activeSession:(PTYSession *)activeSession
                   tabGuid:(NSString *)guid
             titleOverride:(NSString *)titleOverride
               isMaximized:(BOOL)isMaximized
          savedArrangement:(NSDictionary *)savedArrangement
                     idMap:(NSMutableDictionary<NSNumber *, SessionView *> *)idMap
                      root:(NSView *)root
         sessionViewFinder:(SessionView *(^NS_NOESCAPE)(NSString *guid))sessionViewFinder
             sessionFinder:(PTYSession *(^NS_NOESCAPE)(SessionView *sessionView))sessionFinder {
    encoder[TAB_GUID] = guid;
    encoder[TAB_ARRANGEMENT_TITLE_OVERRIDE] = titleOverride;
    if (isMaximized && options[PTYTabArrangementOptionsOnlySessionID] == nil) {
        DLog(@"Tab is maximized");
        // We never construct id map in this case because it must already exist.
        assert(!constructIdMap);
        assert(savedArrangement);

        // Add contents to savedArrangement and return that.
        // When maximized, savedArrangement  contains the unmaximized
        // arrangement, including the maximized session. However, it is old
        // (created when the session was maximized), and doesn't have contents.
        // We need to return an updated version of it with the current
        // contents.

        // Set the maximized flag in the root.
        NSMutableDictionary *mutableRootNode =
            [savedArrangement[TAB_ARRANGEMENT_ROOT] mutableCopy];
        mutableRootNode[TAB_ARRANGEMENT_IS_MAXIMIZED] = @YES;

        // Fill in the contents.
        return [encoder encodeDictionaryWithKey:TAB_ARRANGEMENT_ROOT
                                     generation:iTermGenerationAlwaysEncode
                                          block:^BOOL(id<iTermEncoderAdapter>  _Nonnull encoder) {
            return [self encodeArrangementNodeWithContents:contents
                                       fromArrangementNode:mutableRootNode
                                                   encoder:encoder
                                                   options:options
                                                     idMap:idMap
                                             sessionFinder:sessionFinder];
        }];
    }
    // Build a new arrangement. If |constructIdMap| is set then pass in
    // idMap_, and it will get filled in with number->SessionView entries.
    if (constructIdMap) {
        assert(idMap);
    }
    DLog(@"Will encode each view in tab");
    return [encoder encodeDictionaryWithKey:TAB_ARRANGEMENT_ROOT
                                 generation:iTermGenerationAlwaysEncode
                                      block:^BOOL(id<iTermEncoderAdapter>  _Nonnull encoder) {
        return [self _recursiveEncodeArrangementForView:root
                                                  idMap:constructIdMap ? idMap : nil
                                            isMaximized:NO
                                               contents:contents
                                                encoder:encoder
                                                options:options
                                          activeSession:activeSession
                                      sessionViewFinder:sessionViewFinder
                                          sessionFinder:sessionFinder];
    }];
}

- (BOOL)encodeWithContents:(BOOL)contents
            constructIdMap:(BOOL)constructIdMap
                   encoder:(id<iTermEncoderAdapter>)encoder
                   options:(NSDictionary *)options {
    DLog(@"Encode tab %@", self);
    encoder[TAB_ARRANGEMENT_PINNED] = @(self.isPinned);
    if (self.tabGroupID) {
        encoder[TAB_ARRANGEMENT_GROUP_ID] = self.tabGroupID;
        if (self.tabGroupName) {
            encoder[TAB_ARRANGEMENT_GROUP_NAME] = self.tabGroupName;
        }
        if (self.tabGroupColor) {
            encoder[TAB_ARRANGEMENT_GROUP_COLOR] = self.tabGroupColor.dictionaryValue;
        }
        encoder[TAB_ARRANGEMENT_GROUP_COLLAPSED] = @(self.tabGroupCollapsed);
        if (self.tabGroupParentID) {
            encoder[TAB_ARRANGEMENT_GROUP_PARENT_ID] = self.tabGroupParentID;
            if (self.tabGroupParentName) {
                encoder[TAB_ARRANGEMENT_GROUP_PARENT_NAME] = self.tabGroupParentName;
            }
            if (self.tabGroupParentColor) {
                encoder[TAB_ARRANGEMENT_GROUP_PARENT_COLOR] = self.tabGroupParentColor.dictionaryValue;
            }
            encoder[TAB_ARRANGEMENT_GROUP_PARENT_COLLAPSED] = @(self.tabGroupParentCollapsed);
        }
    }
    // If in screenshot mode, encode the live session instead of the synthetic one
    PTYSession *sessionToEncode = self.activeSession;
    BOOL inScreenshotMode = (sessionToEncode.liveSession != nil);
    if (inScreenshotMode) {
        DLog(@"In screenshot mode - encoding live session instead of synthetic");
        sessionToEncode = sessionToEncode.liveSession;
    }
    const BOOL ok = [PTYTab encodeWithContents:contents
                       constructIdMap:constructIdMap
                              encoder:encoder
                              options:options
                        activeSession:sessionToEncode
                              tabGuid:_guid
                        titleOverride:self.titleOverride.length ? self.titleOverride : nil
                          isMaximized:isMaximized_
                     savedArrangement:savedArrangement_
                                idMap:idMap_
                                 root:root_
                    sessionViewFinder:^SessionView *(NSString *guid) {
                        // In screenshot mode, find the live session's view by guid
                        if (inScreenshotMode) {
                            PTYSession *liveSession = sessionToEncode;
                            if ([liveSession.guid isEqualToString:guid]) {
                                return liveSession.view;
                            }
                        }
                        return [self sessionViewWithGUID:guid];
                    }
                        sessionFinder:^PTYSession *(SessionView *sessionView) {
                            PTYSession *session = [self sessionForSessionView:sessionView];
                            // In screenshot mode, return the live session instead of the synthetic one
                            if (session.liveSession != nil) {
                                return session.liveSession;
                            }
                            return session;
                        }];
    if (!ok) {
        return NO;
    }
    return [self encodeFloatingPanesWithContents:contents
                                         encoder:encoder
                                         options:options
                                   activeSession:sessionToEncode];
}

// Floats are encoded live, also while the tab is maximized, since they are never part of the
// maximize snapshot. Omitted when encoding a single session.
- (BOOL)encodeFloatingPanesWithContents:(BOOL)contents
                                encoder:(id<iTermEncoderAdapter>)encoder
                                options:(NSDictionary *)options
                          activeSession:(PTYSession *)activeSession {
    if (options[PTYTabArrangementOptionsOnlySessionID] != nil || _floatingPanes.count == 0) {
        return YES;
    }
    encoder[TAB_ARRANGEMENT_FLOATING_PANES_HIDDEN] = @(_floatingPanesHidden);
    PTYSession *(^sessionFinder)(SessionView *) = ^PTYSession *(SessionView *sessionView) {
        PTYSession *session = [self sessionForSessionView:sessionView];
        return session.liveSession ?: session;
    };
    // Keyed by session so the graph encoder can diff the array.
    NSMutableArray<NSString *> *identifiers = [NSMutableArray array];
    NSMutableDictionary<NSString *, iTermFloatingPaneView *> *panes = [NSMutableDictionary dictionary];
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        NSString *identifier = sessionFinder(pane.sessionView).stringUniqueIdentifier;
        if (identifier.length == 0 || panes[identifier]) {
            continue;
        }
        [identifiers addObject:identifier];
        panes[identifier] = pane;
    }
    const NSSize containerSize = _containerView.bounds.size;
    [encoder encodeArrayWithKey:TAB_ARRANGEMENT_FLOATING_PANES
                           identifiers:identifiers
                            generation:iTermGenerationAlwaysEncode
                                 block:^BOOL(id<iTermEncoderAdapter> _Nonnull encoder,
                                             NSInteger i,
                                             NSString * _Nonnull identifier,
                                             BOOL *stop) {
        iTermFloatingPaneView *pane = panes[identifier];
        encoder[FLOATING_PANE_FRAME] = [PTYTab frameToDict:[iTermFloatingPaneLayout visualOutlineFrameOfFloatingPane:pane]];
        encoder[FLOATING_PANE_CONTAINER_SIZE] = [PTYTab frameToDict:NSMakeRect(0, 0, containerSize.width, containerSize.height)];
        NSDictionary *desiredGrid = [iTermFloatingPaneLayout desiredGridDictionaryOfFloatingPane:pane];
        if (desiredGrid) {
            encoder[FLOATING_PANE_DESIRED_GRID_SIZE] = desiredGrid;
        }
        if (pane.isMaximized) {
            encoder[FLOATING_PANE_SAVED_FRAME] = [PTYTab frameToDict:[iTermFloatingPaneLayout visualFrameBeforeMaximizingOfFloatingPane:pane]];
        }
        return [encoder encodeDictionaryWithKey:FLOATING_PANE_NODE
                                     generation:iTermGenerationAlwaysEncode
                                          block:^BOOL(id<iTermEncoderAdapter> _Nonnull encoder) {
            return [PTYTab _recursiveEncodeArrangementForView:pane.sessionView
                                                        idMap:nil
                                                  isMaximized:NO
                                                     contents:contents
                                                      encoder:encoder
                                                      options:options
                                                activeSession:activeSession
                                            sessionViewFinder:^SessionView *(NSString *guid) {
                return [self sessionViewWithGUID:guid];
            }
                                                sessionFinder:sessionFinder];
        }];
    }];
    return YES;
}

// A maximized float's record holds its frame from before it was maximized. NSZeroRect if it was
// not maximized.
+ (NSRect)floatingPaneFrameBeforeMaximizingInRecord:(NSDictionary *)record {
    return record[FLOATING_PANE_SAVED_FRAME] ? [PTYTab dictToFrame:record[FLOATING_PANE_SAVED_FRAME]] : NSZeroRect;
}

// Puts a float that comes back from `arrangement` at its place in the floats' z-order: just behind
// the nearest float in front of it in the arrangement that is still in the tab, or in front if
// there is none. A maximized float, for example, goes back behind the other floats.
- (void)restoreZOrderOfFloatingPane:(iTermFloatingPaneView *)pane
                  fromRecordForGUID:(NSString *)guid
                      inArrangement:(NSDictionary *)arrangement {
    if (self.isTmuxTab || ![_floatingPanes containsObject:pane]) {
        return;
    }
    NSArray *records = [NSArray castFrom:arrangement[TAB_ARRANGEMENT_FLOATING_PANES]];
    NSDictionary *record = [PTYTab floatingPaneRecordForSessionWithGUID:guid inArrangement:arrangement];
    const NSUInteger index = record ? [records indexOfObjectIdenticalTo:record] : NSNotFound;
    if (index == NSNotFound) {
        return;
    }
    for (NSUInteger i = index + 1; i < records.count; i++) {
        NSDictionary *node = [NSDictionary castFrom:[NSDictionary castFrom:records[i]][FLOATING_PANE_NODE]];
        NSString *frontGUID = [PTYSession guidInArrangement:node[TAB_ARRANGEMENT_SESSION]];
        if (frontGUID.length == 0) {
            continue;
        }
        for (iTermFloatingPaneView *front in _floatingPanes) {
            if (front == pane || ![[self sessionForSessionView:front.sessionView].guid isEqualToString:frontGUID]) {
                continue;
            }
            DLog(@"Put revived float %@ behind %@", pane, front);
            [_floatingPanes removeObject:pane];
            [_floatingPanes insertObject:pane atIndex:[_floatingPanes indexOfObject:front]];
            [_containerView addSubview:pane positioned:NSWindowBelow relativeTo:front];
            [self floatingPanesDidChange];
            return;
        }
    }
}

// Undo close or disinter of a float: put it back where the arrangement says it was, at its old
// place in the floats' z-order, with no rebuild of the tiled layout.
- (void)addRevivedFloatingSession:(PTYSession *)session fromArrangement:(NSDictionary *)arrangement {
    NSDictionary *record = [PTYTab floatingPaneRecordForSessionWithGUID:session.guid inArrangement:arrangement];
    const NSRect frame = [PTYTab dictToFrame:record[FLOATING_PANE_FRAME]];
    const NSSize containerSize = [PTYTab dictToFrame:record[FLOATING_PANE_CONTAINER_SIZE]].size;
    iTermFloatingPaneView *pane = [self installFloatingSession:session outlineFrame:frame];
    [self restoreZOrderOfFloatingPane:pane fromRecordForGUID:session.guid inArrangement:arrangement];
    NSDictionary *node = [NSDictionary castFrom:record[FLOATING_PANE_NODE]];
    [iTermFloatingPaneLayout setRestoredPlacementOfFloatingPane:pane
                                                    visualFrame:frame
                                                  containerSize:containerSize
                                                           grid:[PTYSession gridSizeInArrangement:node[TAB_ARRANGEMENT_SESSION]]
                                                    desiredGrid:[NSDictionary castFrom:record[FLOATING_PANE_DESIRED_GRID_SIZE]]
                                    visualFrameBeforeMaximizing:[PTYTab floatingPaneFrameBeforeMaximizingInRecord:record]];
    [iTermFloatingPaneLayout refitFloatingPane:pane session:session];
    [self didInstallFloatingPane:pane session:session activate:YES];
}

// Restores the floats recorded in a tab arrangement. Returns the active session if it is one of
// them. arrangementName is the saved arrangement's name, or nil if it doesn't come from one.
- (PTYSession *)restoreFloatingPanesFromArrangement:(NSDictionary *)arrangement
                                              named:(NSString *)arrangementName
                                         sessionMap:(NSDictionary<NSString *, PTYSession *> *)sessionMap
                                 partialAttachments:(NSDictionary *)partialAttachments
                                            options:(NSDictionary *)options {
    if (self.isTmuxTab) {
        return nil;
    }
    PTYSession *active = nil;
    for (NSDictionary *record in [NSArray castFrom:arrangement[TAB_ARRANGEMENT_FLOATING_PANES]]) {
        PTYSession *maybeActive = nil;
        [self restoreFloatingPaneFromRecord:record
                                      named:arrangementName
                                 sessionMap:sessionMap
                         partialAttachments:partialAttachments
                                    options:options
                                     active:&maybeActive];
        if (maybeActive) {
            active = maybeActive;
        }
    }
    self.floatingPanesHidden = [arrangement[TAB_ARRANGEMENT_FLOATING_PANES_HIDDEN] boolValue];
    return active;
}

// Restores one float from its record. Sessions in `sessionMap` are reused; any other session is
// created from its arrangement. Returns the float's session, or nil if it could not be restored.
// Sets *activeOut to the session the arrangement marks active, if any.
- (PTYSession *)restoreFloatingPaneFromRecord:(NSDictionary *)record
                                        named:(NSString *)arrangementName
                                   sessionMap:(NSDictionary<NSString *, PTYSession *> *)sessionMap
                           partialAttachments:(NSDictionary *)partialAttachments
                                      options:(NSDictionary *)options
                                       active:(PTYSession **)activeOut {
    NSDictionary *node = [NSDictionary castFrom:record[FLOATING_PANE_NODE]];
    if (![node[TAB_ARRANGEMENT_VIEW_TYPE] isEqual:VIEW_TYPE_SESSIONVIEW]) {
        // Splits inside a float are not supported yet.
        DLog(@"Skip floating pane record without a session node: %@", record);
        return nil;
    }
    NSMutableArray<PTYSession *> *revived = [NSMutableArray array];
    NSView *view = [PTYTab _recursiveRestoreSplitters:node
                                            fromIdMap:nil
                                           sessionMap:sessionMap
                                      revivedSessions:revived];
    if (![view isKindOfClass:[SessionView class]]) {
        return nil;
    }
    for (PTYSession *session in revived) {
        [self.viewToSessionMap setObject:session forKey:session.view];
    }
    PTYSession *maybeActive = [self _recursiveRestoreSessions:node
                                                        named:arrangementName
                                                       atNode:view
                                                        inTab:self
                                                forObjectType:iTermPaneObject
                                           partialAttachments:partialAttachments
                                                      options:options];
    PTYSession *session = [self sessionForSessionView:(SessionView *)view];
    if (!session) {
        return nil;
    }
    const NSRect frame = [PTYTab dictToFrame:record[FLOATING_PANE_FRAME]];
    const NSSize containerSize = [PTYTab dictToFrame:record[FLOATING_PANE_CONTAINER_SIZE]].size;
    iTermFloatingPaneView *pane = [self installFloatingSession:session outlineFrame:frame];
    [iTermFloatingPaneLayout setRestoredPlacementOfFloatingPane:pane
                                                    visualFrame:frame
                                                  containerSize:containerSize
                                                           grid:[PTYSession gridSizeInArrangement:node[TAB_ARRANGEMENT_SESSION]]
                                                    desiredGrid:[NSDictionary castFrom:record[FLOATING_PANE_DESIRED_GRID_SIZE]]
                                    visualFrameBeforeMaximizing:[PTYTab floatingPaneFrameBeforeMaximizingInRecord:record]];
    // Applies the restored placement now if the tab has a size, else when it gets one.
    [iTermFloatingPaneLayout refitFloatingPane:pane session:session];
    // Only the underlay: the tab is still being built, and blur and dimming are settled once the
    // caller activates the restored active session.
    [iTermFloatingPaneLayout updateUnderlayOfFloatingPane:pane session:session];
    if (activeOut) {
        *activeOut = maybeActive;
    }
    return session;
}

- (PTYSession *)addArchivedFloatingSessionWithGUID:(NSString *)guid fromArrangement:(NSDictionary *)arrangement {
    NSDictionary *record = [PTYTab floatingPaneRecordForSessionWithGUID:guid inArrangement:arrangement];
    if (!record || self.isTmuxTab) {
        return nil;
    }
    PTYSession *session = [self restoreFloatingPaneFromRecord:record
                                                        named:nil
                                                   sessionMap:nil
                                           partialAttachments:nil
                                                      options:nil
                                                       active:NULL];
    if (!session) {
        RLog(@"Could not restore the archived float %@", guid);
        return nil;
    }
    iTermFloatingPaneView *pane = [self floatingPaneForSession:session];
    if (pane) {
        [self restoreZOrderOfFloatingPane:pane fromRecordForGUID:guid inArrangement:arrangement];
    }
    [session didFinishRestoration];
    [self setActiveSession:session];
    return session;
}


- (NSDictionary *)arrangementForDuplication {
    [self settleUnconfirmedSSHHopsAskingUser];
    NSMutableDictionary *arrangement = [[self arrangementConstructingIdMap:NO contents:NO options:@{ PTYSessionArrangementOptionsForDuplication: @YES }] mutableCopy];
    arrangement[TAB_GUID] = [[NSUUID UUID] UUIDString];
    return arrangement;
}

- (NSDictionary*)arrangement {
    return [self arrangementConstructingIdMap:NO contents:NO];
}

- (NSDictionary*)arrangementWithContents:(BOOL)contents {
    return [self arrangementConstructingIdMap:NO contents:contents];
}

+ (BOOL)_recursiveBuildSessionMap:(NSMutableDictionary<NSString *, PTYSession *> *)sessionMap
                  withArrangement:(NSDictionary *)arrangement
                         sessions:(NSArray *)sessions {
    if ([arrangement[TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER]) {
        for (NSDictionary *subviewDict in arrangement[SUBVIEWS]) {
            if (![self _recursiveBuildSessionMap:sessionMap
                                 withArrangement:subviewDict
                                        sessions:sessions]) {
                return NO;
            }
        }
        return YES;
    } else {
        // Is a session view
        NSString *sessionGuid = [PTYSession guidInArrangement:arrangement[TAB_ARRANGEMENT_SESSION]];
        if (!sessionGuid) {
            return NO;
        }
        PTYSession *session = nil;
        for (PTYSession *aSession in sessions) {
            if ([aSession.guid isEqualToString:sessionGuid]) {
                session = aSession;
                break;
            }
        }
        if (!session) {
            // An archived session is created from its arrangement.
            return [PTYSession arrangementIsMarkedAsArchive:arrangement[TAB_ARRANGEMENT_SESSION]];
        }
        sessionMap[sessionGuid] = session;
        return YES;
    }
}

+ (NSDictionary<NSString *, PTYSession *> *)sessionMapWithArrangement:(NSDictionary *)arrangement
                                                             sessions:(NSArray *)sessions {
    NSMutableDictionary<NSString *, PTYSession *> *sessionMap = [NSMutableDictionary dictionary];
    if (![self _recursiveBuildSessionMap:sessionMap
                         withArrangement:arrangement[TAB_ARRANGEMENT_ROOT]
                                sessions:sessions]) {
        return nil;
    }
    // Floats too, or undoing a close would give them new sessions and leave the old ones running.
    for (NSDictionary *record in [NSArray castFrom:arrangement[TAB_ARRANGEMENT_FLOATING_PANES]]) {
        NSDictionary *node = [NSDictionary castFrom:record[FLOATING_PANE_NODE]];
        if (node && ![self _recursiveBuildSessionMap:sessionMap withArrangement:node sessions:sessions]) {
            return nil;
        }
    }
    return sessionMap;
}

typedef struct {
    NSSize minimumSize;
    NSSize maximumSize;
} iTermSizeRange;

// Private, derived parse-tree key: whether a leaf's session currently shows the per-session
// toolbar (e.g. the workgroups toolbar). Populated by -annotateSessionDecorationsInTmuxParseTree:
// and consumed by the geometry pass so that pass doesn't need the tmux controller.
static NSString *const PTYTabParseTreeShowToolbarKey = @"iTerm2ShowToolbar";

// Private, derived parse-tree key: the width a leaf's session reserves to the right of its grid
// (adjacent timestamps and right-gutter panels like clippings). Populated alongside
// PTYTabParseTreeShowToolbarKey.
static NSString *const PTYTabParseTreeRightExtraKey = @"iTerm2RightExtra";

// Annotate each leaf with per-session decorations. Unlike titles (a tab-wide pref) and bottom
// status bars (never present in tmux), the toolbar (workgroup membership) and right extra
// (clippings, inline chat, adjacent timestamps) are per-session, so they can't be tab-wide
// values. On initial creation the session doesn't exist yet (sessionForWindowPane: returns nil, so
// toolbarReservedHeight is 0 and right extra comes from the profile alone), which is correct.
+ (void)annotateSessionDecorationsInTmuxParseTree:(NSMutableDictionary *)parseTree
                                          profile:(Profile *)profile
                                   tmuxController:(TmuxController *)tmuxController {
    switch ([[parseTree objectForKey:kLayoutDictNodeType] intValue]) {
        case kLeafLayoutNode: {
            const int windowPane = [parseTree[kLayoutDictWindowPaneKey] intValue];
            PTYSession *session = [tmuxController sessionForWindowPane:windowPane];
            parseTree[PTYTabParseTreeShowToolbarKey] = @(session.view.toolbarReservedHeight > 0);
            parseTree[PTYTabParseTreeRightExtraKey] =
                @(session ? session.desiredRightExtra : [PTYSession desiredRightExtraForProfile:profile session:nil]);
            break;
        }
        case kVSplitLayoutNode:
        case kHSplitLayoutNode:
            for (NSMutableDictionary *child in parseTree[kLayoutDictChildrenKey]) {
                [self annotateSessionDecorationsInTmuxParseTree:child
                                                        profile:profile
                                                 tmuxController:tmuxController];
            }
            break;
    }
}

+ (iTermSizeRange)_recursiveSetSizesInTmuxParseTree:(NSMutableDictionary *)parseTree
                                         showTitles:(BOOL)showTitles
                                showBottomStatusBar:(BOOL)showBottomStatusBar
                                           bookmark:(Profile *)profile
                                         inTerminal:(NSWindowController<iTermWindowController> *)term {
    CGFloat splitterSize = 1;  // hack: should use -[NSSplitView dividerThickness], but don't have an instance yet.
    iTermSizeRange totalSize = { NSZeroSize, NSZeroSize };

    DLog(@"recursiveSetSizesInTmuxParseTree for node:\n%@", parseTree);

    BOOL isVertical = NO;
    const BOOL floatsOnlyRoot = ([[parseTree objectForKey:kLayoutDictNodeType] intValue] != kLeafLayoutNode &&
                                 [(NSArray *)parseTree[kLayoutDictChildrenKey] count] == 0 &&
                                 parseTree[kLayoutDictWidthKey] != nil);
    switch (floatsOnlyRoot ? kLeafLayoutNode : [[parseTree objectForKey:kLayoutDictNodeType] intValue]) {
        case kLeafLayoutNode: {
            // A window with only floating panes has a root with no tiled children. Size it as one
            // pane filling the window so the tab and the client keep the window's size.
            DLog(@"Leaf node or floats-only root. Compute size of session");
            const NSSize cellSize = [self cellSizeForBookmark:profile];
            // showToolbar reserves space for the per-session toolbar (e.g. the workgroups toolbar),
            // which is always at the top and steals cell space. It's read from the parse tree, which
            // -annotateSessionDecorationsInTmuxParseTree: filled in per leaf, so this geometry pass
            // doesn't need the tmux controller. Without the reservation the SessionView would be
            // sized to hold only the grid tmux sent, and the toolbar would overlay the top rows.
            // Right extra comes from the same annotation. It's per-session because a right-gutter
            // panel (e.g. clippings) or adjacent timestamps may be on in only one pane; using a
            // tab-wide value makes that pane too narrow for its grid and leaves an empty strip at
            // the right edge of the window.
            NSNumber *annotatedRightExtra = [NSNumber castFrom:parseTree[PTYTabParseTreeRightExtraKey]];
            const CGFloat rightExtra = annotatedRightExtra ? annotatedRightExtra.doubleValue : [PTYSession desiredRightExtraForProfile:profile session:nil];
            const NSSize size = [PTYTab _sessionSizeWithCellSize:cellSize
                                                      dimensions:NSMakeSize([parseTree[kLayoutDictWidthKey] intValue],
                                                                            [parseTree[kLayoutDictHeightKey] intValue])
                                                      showTitles:showTitles
                                             showBottomStatusBar:showBottomStatusBar
                                                     showToolbar:[parseTree[PTYTabParseTreeShowToolbarKey] boolValue]
                                                      rightExtra:rightExtra
                                                      inTerminal:term];
            parseTree[kLayoutDictPixelWidthKey] = @(size.width);
            parseTree[kLayoutDictPixelHeightKey] = @(size.height);

            const NSSize maximumSize = NSMakeSize(size.width + cellSize.width,
                                                  size.height + cellSize.height);
            parseTree[kLayoutDictMaximumPixelWidthKey] = @(maximumSize.width);
            parseTree[kLayoutDictMaximumPixelHeightKey] = @(maximumSize.height);
            return (iTermSizeRange){ size, maximumSize };
        }
        case kVSplitLayoutNode:
            isVertical = YES;
        case kHSplitLayoutNode: {
            BOOL isFirst = YES;
            for (NSMutableDictionary *node in parseTree[kLayoutDictChildrenKey]) {
                const iTermSizeRange sizeRange =
                    [self _recursiveSetSizesInTmuxParseTree:node
                                                 showTitles:showTitles
                                        showBottomStatusBar:showBottomStatusBar
                                                   bookmark:profile
                                                 inTerminal:term];

                const CGFloat splitter = isFirst ? 0 : splitterSize;
                SetWithGrainDim(isVertical,
                                &totalSize.minimumSize,
                                (WithGrainDim(isVertical, totalSize.minimumSize) +
                                 WithGrainDim(isVertical, sizeRange.minimumSize) +
                                 splitter));
                SetAgainstGrainDim(isVertical,
                                   &totalSize.minimumSize,
                                   MAX(AgainstGrainDim(isVertical, totalSize.minimumSize),
                                       AgainstGrainDim(isVertical, sizeRange.minimumSize)));
                SetWithGrainDim(isVertical,
                                &totalSize.maximumSize,
                                (WithGrainDim(isVertical, totalSize.maximumSize) +
                                 WithGrainDim(isVertical, sizeRange.maximumSize) +
                                 splitter));
                SetAgainstGrainDim(isVertical,
                                   &totalSize.maximumSize,
                                   MAX(AgainstGrainDim(isVertical, totalSize.maximumSize),
                                       AgainstGrainDim(isVertical, sizeRange.maximumSize)));
                isFirst = NO;
            }
            parseTree[kLayoutDictPixelWidthKey] = @(totalSize.minimumSize.width);
            parseTree[kLayoutDictPixelHeightKey] = @(totalSize.minimumSize.height);

            parseTree[kLayoutDictMaximumPixelWidthKey] = @(totalSize.maximumSize.width);
            parseTree[kLayoutDictMaximumPixelHeightKey] = @(totalSize.maximumSize.height);
            break;
        }
    }
    return totalSize;
}

+ (NSDictionary *)_recursiveArrangementForDecoratedTmuxParseTree:(NSDictionary *)parseTree
                                                        bookmark:(Profile *)bookmark
                                                          origin:(NSPoint)origin
                                                activeWindowPane:(int)activeWp
                                                  tmuxController:(TmuxController *)tmuxController
                                                          window:(int)window {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    BOOL isVertical = YES;
    switch ([[parseTree objectForKey:kLayoutDictNodeType] intValue]) {
        case kLeafLayoutNode: {
            [dict setObject:VIEW_TYPE_SESSIONVIEW forKey:TAB_ARRANGEMENT_VIEW_TYPE];
            NSRect frame;
            frame.origin = origin;
            frame.size.width = [[parseTree objectForKey:kLayoutDictPixelWidthKey] intValue];
            frame.size.height = [[parseTree objectForKey:kLayoutDictPixelHeightKey] intValue];
            [dict setObject:[PTYTab frameToDict:frame] forKey:TAB_ARRANGEMENT_SESSIONVIEW_FRAME];
            [dict setObject:[PTYSession arrangementFromTmuxParsedLayout:parseTree
                                                               bookmark:bookmark
                                                         tmuxController:tmuxController
                                                                 window:window]
                     forKey:TAB_ARRANGEMENT_SESSION];
            int wp = [[parseTree objectForKey:kLayoutDictWindowPaneKey] intValue];
            [dict setObject:[NSNumber numberWithInt:wp]
                     forKey:TAB_ARRANGEMENT_TMUX_WINDOW_PANE];
            if (wp == activeWp) {
                [dict setObject:[NSNumber numberWithBool:YES] forKey:TAB_ARRANGEMENT_IS_ACTIVE];
            }
            break;
        }

        case kHSplitLayoutNode:
            isVertical = NO;
            // fall through
        case kVSplitLayoutNode: {
            [dict setObject:VIEW_TYPE_SPLITTER forKey:TAB_ARRANGEMENT_VIEW_TYPE];
            [dict setObject:[NSNumber numberWithBool:isVertical] forKey:SPLITTER_IS_VERTICAL];
            NSRect frame;
            frame.origin = origin;
            frame.size.width = [[parseTree objectForKey:kLayoutDictPixelWidthKey] intValue];
            frame.size.height = [[parseTree objectForKey:kLayoutDictPixelHeightKey] intValue];
            [dict setObject:[PTYTab frameToDict:frame] forKey:TAB_ARRANGEMENT_SPLITTER_FRAME];

            NSMutableArray *subviews = [NSMutableArray array];
            NSArray *children = [parseTree objectForKey:kLayoutDictChildrenKey];
            NSPoint childOrigin = NSZeroPoint;
            double dividerThickness = 1;  // HACK! Don't have a splitter yet :(
            for (NSDictionary *child in children) {
                NSDictionary *childDict = [PTYTab _recursiveArrangementForDecoratedTmuxParseTree:child
                                                                                        bookmark:bookmark
                                                                                          origin:childOrigin
                                                                                activeWindowPane:activeWp
                                                                                  tmuxController:tmuxController
                                                                                          window:window];
                [subviews addObject:childDict];
                NSRect childFrame = [PTYTab dictToFrame:[childDict objectForKey:TAB_ARRANGEMENT_SESSIONVIEW_FRAME]];
                if (isVertical) {
                    childOrigin.x += dividerThickness + childFrame.size.width;
                } else {
                    childOrigin.y += dividerThickness + childFrame.size.height;
                }
            }
            [dict setObject:subviews forKey:SUBVIEWS];
            break;
        }
    }
    return dict;
}

+ (NSDictionary *)arrangementForDecoratedTmuxParseTree:(NSDictionary *)parseTree
                                              bookmark:(Profile *)bookmark
                                      activeWindowPane:(int)activeWp
                                        tmuxController:(TmuxController *)tmuxController
                                                window:(int)window {
    NSMutableDictionary *arrangement = [NSMutableDictionary dictionary];
    [arrangement setObject:[PTYTab _recursiveArrangementForDecoratedTmuxParseTree:parseTree
                                                                         bookmark:bookmark
                                                                           origin:NSZeroPoint
                                                                 activeWindowPane:activeWp
                                                                   tmuxController:tmuxController
                                                                           window:window]
                    forKey:TAB_ARRANGEMENT_ROOT];
    // -- BEGIN HACK --
    // HACK! Set the first session we find as the active one. A window with only floating panes has
    // none; a float becomes active when the floats are added.
    NSMutableDictionary *temp = [arrangement objectForKey:TAB_ARRANGEMENT_ROOT];
    while ([[temp objectForKey:TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER] &&
           [(NSArray *)[temp objectForKey:SUBVIEWS] count] > 0) {
        temp = [[temp objectForKey:SUBVIEWS] objectAtIndex:0];
    }
    if (![[temp objectForKey:TAB_ARRANGEMENT_VIEW_TYPE] isEqualToString:VIEW_TYPE_SPLITTER]) {
        [temp setObject:[NSNumber numberWithBool:YES] forKey:TAB_ARRANGEMENT_IS_ACTIVE];
    }
    // -- END HACK --

    return arrangement;
}

- (BOOL)isTmuxTab
{
    return tmuxController_ != nil;
}

- (int)tmuxWindow {
    ITBetaAssert(self.variablesScope.tmuxWindow != nil, @"No tmux window");
    return self.variablesScope.tmuxWindow.intValue;
}

- (void)setTmuxWindow:(int)window {
    assert(self.variables);
    assert([self variablesScope]);
    [[self variablesScope] setValue:@(window) forVariableNamed:iTermVariableKeyTabTmuxWindow];
}

- (NSString *)tmuxWindowName {
    return [self.variablesScope valueForVariableName:iTermVariableKeyTabTmuxWindowName];
}

// Note this is to inform of us of the window name, not to initiate a change of it.
- (void)setTmuxWindowName:(NSString *)tmuxWindowName {
    [[self realParentWindow] setWindowTitle];
    [self.variablesScope setValue:tmuxWindowName forVariableNamed:iTermVariableKeyTabTmuxWindowName];
    // The new Edit Session window shows it as the tab's title while open.
    for (PTYSession *session in self.sessions) {
        [iTermSettingsRouter editSessionValuesDidChangeForProfileGuid:session.profile[KEY_GUID]];
    }
    // In case the name change causes the title to change
    [_tmuxTitleMonitor updateOnce];
    [self updateTabTitle];
}

- (void)setTmuxFontTable:(iTermFontTable *)fontTable
                hSpacing:(double)hs
                vSpacing:(double)vs {
    [self.tmuxController setTmuxFontTable:fontTable
                                 hSpacing:hs
                                 vSpacing:vs
                                   window:self.tmuxWindow];
}

+ (void)setSizesInTmuxParseTree:(NSMutableDictionary *)parseTree
                     inTerminal:(NSWindowController<iTermWindowController> *)term
                         zoomed:(BOOL)zoomed
                        profile:(Profile *)profile
                 tmuxController:(TmuxController *)tmuxController {
    NSArray *theChildren = [parseTree objectForKey:kLayoutDictChildrenKey];
    BOOL haveMultipleSessions = ([theChildren count] > 1);
    const BOOL perPaneTitleBarEnabled = [iTermPreferences boolForKey:kPreferenceKeyShowPaneTitles];
    const BOOL forceTitleBar = perPaneTitleBarEnabled && [iTermPreferences boolForKey:kPreferenceKeyShowPaneTitlesEvenIfOnlyOnePane];
    // TODO: I'm not sure why zoomed is taken into account here but not in
    // other places like this that decide if titles should be shown.
    const BOOL showTitles = forceTitleBar || (perPaneTitleBarEnabled && (zoomed || haveMultipleSessions));

    // Record per-leaf toolbar and right-extra state up front so the geometry pass below is a pure
    // function of the parse tree (it reads PTYTabParseTreeShowToolbarKey and
    // PTYTabParseTreeRightExtraKey rather than consulting the controller).
    [PTYTab annotateSessionDecorationsInTmuxParseTree:parseTree
                                              profile:profile
                                       tmuxController:tmuxController];

    // Begin by decorating the tree with pixel sizes.
    [PTYTab _recursiveSetSizesInTmuxParseTree:parseTree
                                   showTitles:showTitles
                          showBottomStatusBar:NO
                                     bookmark:profile
                                   inTerminal:term];
}

+ (NSMutableDictionary *)parseTreeWithInjectedRootSplit:(NSMutableDictionary *)parseTree
{
    if ([[parseTree objectForKey:kLayoutDictNodeType] intValue] == kLeafLayoutNode) {
        // Inject a splitter at the root to follow our convention even if there is only one session.
        NSMutableDictionary *newRoot = [NSMutableDictionary dictionary];
        [newRoot setObject:[NSNumber numberWithInt:kVSplitLayoutNode] forKey:kLayoutDictNodeType];
        [newRoot setObject:[NSNumber numberWithInt:0] forKey:kLayoutDictXOffsetKey];
        [newRoot setObject:[NSNumber numberWithInt:0] forKey:kLayoutDictYOffsetKey];
        [newRoot setObject:[parseTree objectForKey:kLayoutDictWidthKey] forKey:kLayoutDictWidthKey];
        [newRoot setObject:[parseTree objectForKey:kLayoutDictHeightKey] forKey:kLayoutDictHeightKey];
        [newRoot setObject:[parseTree objectForKey:kLayoutDictPixelWidthKey] forKey:kLayoutDictPixelWidthKey];
        [newRoot setObject:[parseTree objectForKey:kLayoutDictPixelHeightKey] forKey:kLayoutDictPixelHeightKey];
        [newRoot setObject:[NSMutableArray arrayWithObject:parseTree] forKey:kLayoutDictChildrenKey];
        return newRoot;
    } else {
        return parseTree;
    }
}

- (void)reloadTmuxLayout {
    BOOL shouldZoom = isMaximized_;
    PTYSession *const sessionKeepingGrid = shouldZoom ? [self sessionToMaximize] : nil;
    if (isMaximized_) {
        DLog(@"Unmaximizing");
        [self unmaximize];
    }
    [PTYTab setSizesInTmuxParseTree:parseTree_
                         inTerminal:realParentWindow_
                             zoomed:isMaximized_
                            profile:[self.tmuxController profileForWindow:self.tmuxWindow]
                     tmuxController:self.tmuxController];
    [self resizeViewsInViewHierarchy:root_ forNewLayout:parseTree_ sessionKeepingGrid:sessionKeepingGrid];
    if (shouldZoom) {
        [self maximizeAfterApplyingTmuxParseTree:visibleParseTree_ ?: parseTree_
                                  tmuxController:self.tmuxController];
    }
    [[root_ window] makeFirstResponder:[[self activeSession] mainResponder]];
}

+ (PTYTab *)openTabWithTmuxLayout:(NSMutableDictionary *)parseTree
                    visibleLayout:(NSMutableDictionary *)visibleParseTree
                       inTerminal:(NSWindowController<iTermWindowController> *)term
                       tmuxWindow:(int)tmuxWindow
                   tmuxController:(TmuxController *)tmuxController
                 openInBackground:(BOOL)openInBackground {
    Profile *profile = [tmuxController profileForWindow:tmuxWindow];
    [PTYTab setSizesInTmuxParseTree:parseTree
                         inTerminal:term
                             zoomed:NO
                            profile:profile
                     tmuxController:tmuxController];
    parseTree = [PTYTab parseTreeWithInjectedRootSplit:parseTree];

    // Grow the window to fit the tab before adding it
    NSSize rootSize = NSMakeSize([[parseTree objectForKey:kLayoutDictPixelWidthKey] intValue],
                                 [[parseTree objectForKey:kLayoutDictPixelHeightKey] intValue]);

    RLog(@"openTabWithTmuxLayout: rootSize=%@ window frame before=%@",
         NSStringFromSize(rootSize), NSStringFromRect([[term window] frame]));
    if ([tmuxController tabsShouldSizeWindow:term]) {
        [term lazyFitWindowToTabSize:rootSize cellSize:[self cellSizeForBookmark:profile]];
    } else {
        // During a drag the new window takes the window's size; tmux learns it when the drag ends
        // or the tab is selected.
        DLog(@"openTabWithTmuxLayout: not fitting the window to the new tab during a live resize");
    }
    DLog(@"openTabWithTmuxLayout: window frame after=%@", NSStringFromRect([[term window] frame]));
    // Now we can make an arrangement and restore it.
    NSDictionary *arrangement = [PTYTab arrangementForDecoratedTmuxParseTree:parseTree
                                                                    bookmark:profile
                                                            activeWindowPane:0
                                                              tmuxController:tmuxController
                                                                      window:tmuxWindow];
    PTYTab *theTab = [self tabWithArrangement:arrangement
                                        named:nil
                                   inTerminal:term
                              hasFlexibleView:YES
                                      viewMap:nil
                                   sessionMap:nil
                               tmuxController:tmuxController
                           partialAttachments:nil
                             reservedTabGUIDs:[NSSet set]
                                      options:nil];

    NSArray *theChildren = [parseTree objectForKey:kLayoutDictChildrenKey];
    BOOL haveMultipleSessions = ([theChildren count] > 1);
    const BOOL titlesEnabled = [iTermPreferences boolForKey:kPreferenceKeyShowPaneTitles];
    const BOOL forceTitles = titlesEnabled && [iTermPreferences boolForKey:kPreferenceKeyShowPaneTitlesEvenIfOnlyOnePane];
    const BOOL shouldShowTitles = forceTitles || (titlesEnabled && haveMultipleSessions);
    if (shouldShowTitles) {
        // Set the showTitle flag so recompact does not make the views too small.
        for (PTYSession *aSession in [theTab sessions]) {
            [aSession.view setShowTitle:YES adjustScrollView:NO];
        }
    }
    // You have to update the scrollbar style before calling -appendTab: or else the calculated size
    // of the tmux client will be wrong in fullscreen when the system is configured for legacy scrollers.
    const BOOL hasScrollbar = [term scrollbarShouldBeVisible];
    const NSScrollerStyle style = [term scrollerStyle];
    for (PTYSession *session in [theTab sessions]) {
        [session setScrollBarVisible:hasScrollbar style:style];
    }
    theTab.tmuxWindow = tmuxWindow;
    theTab->parseTree_ = parseTree;
    theTab->visibleParseTree_ = visibleParseTree;
    // Before the tab is added: a window with only floats takes its size from here.
    theTab->_tmuxFloatParseTree = parseTree;
    // A float zoomed in a window that stays zoomed was restored at its zoomed size. Place it at
    // that size from the start, as the zoom will, rather than shrink it and grow it again.
    NSDictionary *const zoomedFloatPlacementTree =
        [iTermTmuxZoomedFloat placementTreeForOpeningWithVisibleParseTree:visibleParseTree parseTree:parseTree];
    if (zoomedFloatPlacementTree) {
        DLog(@"Open tmux window %d with its float zoomed", tmuxWindow);
        theTab->_tmuxVisibleFloatParseTree = zoomedFloatPlacementTree;
        theTab->_tmuxZoomedFloatPane = @([iTermTmuxZoomedFloat zoomedPaneInPlacementTree:zoomedFloatPlacementTree]);
    }

    if (parseTree[kLayoutDictTabIndex]) {
        // Add tab at a specified index.
        [term insertTab:theTab
                atIndex:[parseTree[kLayoutDictTabIndex] intValue]
       openInBackground:openInBackground];
    } else if ([parseTree[kLayoutDictTabOpenedManually] boolValue] ||
               [parseTree[kLayoutDictAllInitialWindowsAdded] boolValue]) {
        [term addTabAtAutomaticallyDeterminedLocation:theTab
                                     openInBackground:openInBackground];
    } else {
        [term appendTab:theTab openInBackground:openInBackground];
    }
    [theTab didAddToTerminal:term withArrangement:arrangement];
    [theTab updateTmuxTitleMonitor];
    [theTab reconcileTmuxFloatingPanesAdopting:nil tmuxController:tmuxController];
    return theTab;
}

- (void)addSplitter:(NSSplitView *)splitter
        toIntervalMap:(IntervalMap *)intervalMap
          forHeight:(BOOL)forHeight
             origin:(NSPoint)origin {
    BOOL first = YES;
    int minPos, size;
    NSSize cellSize = [PTYTab cellSizeForBookmark:[self.tmuxController profileForWindow:self.tmuxWindow]];
    for (NSView *view in [splitter subviews]) {
        if (forHeight == [splitter isVertical]) {
            if ([splitter isVertical]) {
                // want to know height
                minPos = origin.x;
                size = view.frame.size.width;
            } else {
                // want to know width
                minPos = origin.y;
                size = view.frame.size.height;
            }
        } else {
            if ([splitter isVertical]) {
                // want to know width
                minPos = origin.y;
                size = view.frame.size.height;
            } else {
                // want to know height
                minPos = origin.x;
                size = view.frame.size.width;
            }
        }
        if ([view isKindOfClass:[NSSplitView class]]) {
            NSSplitView *sub = (NSSplitView *)view;
            [self addSplitter:sub
                  toIntervalMap:intervalMap
                    forHeight:forHeight
                       origin:origin];
        } else {
            SessionView *sv = (SessionView *)view;
            PTYSession *session = [self sessionForSessionView:sv];
            // Look at the amount of space this SessionView could possibly
            // contain. The PTYScrollView might be smaller than it so it's not
            // relevant.
            NSRect sessionViewFrame = [session.view.scrollview frame];
            NSSize contentSize = [PTYScrollView contentSizeForFrameSize:sessionViewFrame.size
                                                horizontalScrollerClass:nil
                                                  verticalScrollerClass:[realParentWindow_ scrollbarShouldBeVisible] ? [[session.view.scrollview verticalScroller] class] : nil
                                                             borderType:session.view.scrollview.borderType
                                                            controlSize:NSControlSizeRegular
                                                          scrollerStyle:session.view.scrollview.scrollerStyle
                                                             rightExtra:session.desiredRightExtra];

            int chars = forHeight ? (contentSize.height - [iTermPreferences topBottomMargins] * 2) / cellSize.height :
                                    (contentSize.width - [iTermPreferences sideMargins] * 2) / cellSize.width;
            [intervalMap incrementNumbersBy:chars
                                    inRange:[IntRange rangeWithMin:minPos size:size]];
        }
        if (!first && [splitter isVertical] != forHeight) {
            // Splitters have to be counted and there is a splitter before this view
            [intervalMap incrementNumbersBy:1
                                    inRange:[IntRange rangeWithMin:minPos size:size]];
        }
        first = NO;
        if ([splitter isVertical]) {
            origin.x += view.frame.size.width + [splitter dividerThickness];
        } else {
            origin.y += view.frame.size.height + [splitter dividerThickness];
        }
    }
}

- (int)tmuxSizeForHeight:(BOOL)forHeight
{
    // The minimum size of a splitter is determined thus:
    // Keep an interval map M: [min, max) -> count
    // Where intervals are in the space perpendicular to the size we're measuring.
    // Increment [min, max) by the number of splitters.
    // If a subview is a splitter, recurse
    // If a subview is a sessionview, add its number of rows/cols based on pixels
    // Pick the largest interval

    // So:
    // When forHeight is true, we want the tallest column.
    // intervalMap maps (min x pixel, max x pixel) -> number of cells (plus 1 for each splitter)
    // Then the largest value is the last row/column.
    IntervalMap *intervalMap = [[IntervalMap alloc] init];
    [self addSplitter:root_
          toIntervalMap:intervalMap
            forHeight:forHeight
               origin:NSZeroPoint];
    NSArray *values = [intervalMap allValues];
    NSArray *sortedValues = [values sortedArrayUsingSelector:@selector(compare:)];
    return [[sortedValues lastObject] intValue];
}

// This is for tmux tabs. The decoration size is the total amount of space used
// within a split view or session view.
typedef struct {
    // Number of points consumed by title bar, status bar, scrollbars, and
    // margins. Anything that isn't cells.
    NSSize points;

    // Number of cells used as dividers between split panes.
    VT100GridSize cells;
} PTYTabDecorationSize;



- (NSSize)tmuxSize {
    NSSize size;
    if (self.tiledSessions.count == 0) {
        // Only floats: the tiled tree is empty and would report zero, and the smallest size of all
        // tabs goes to the server, so one such tab would shrink every window.
        size = [self floatsOnlyTmuxSize];
    } else if (self.tmuxController.variableWindowSize) {
        size = [self variableTmuxSize];
    } else {
        size = [self fixedTmuxSize];
    }
    // pane-border-status makes tmux carve one row out of the window for the
    // border, which it does not reflect in the layout it sends control clients.
    // Report the window one row taller than the content fits so that after tmux
    // takes its row the pane still matches our sessions. Without this the window
    // would lose a row on every resize (issue 12925).
    //
    // Limitation: pane-border-status is per window, but in non-variable-window
    // sessions -[PseudoTerminal tmuxCompatibleSize] takes the MIN of every tab's
    // tmuxSize and sends one shared client size. A bordered window sharing a
    // session with a shorter unbordered one can still be shrunk below its needed
    // height. That is inherent to one client size across windows; variable window
    // size (the default for modern tmux) does not have the problem.
    if (size.height > 0 &&
        [self.tmuxController paneBorderStatusForWindow:self.tmuxWindow] != iTermTmuxPaneBorderStatusOff) {
        size.height += 1;
    }
    return size;
}

// Returns the size in characters of the window size that fits this tab's contents.
// Because our dividers+margins+titlebars may be either smaller or larger than tmux's dividers,
// we need to pick the largest value that fits our window. When you have a tab like this:
//
//  ┌───┬───┐
//  │   │ B │
//  │ A ├───┤
//  │   │ C │
//  └───┴───┘
//
// In the following discussion, h = cell height.
// If the divider between B and C is really thick, then you should report floor((B*h+C*h+1)/h) rows.
//   In this case, A will have some unused space at the bottom.
// If the divider between B and C is really thin, then you should report A rows.
//   In this case, C will have some unused space at the bottom.
//
// Let's draw it again with dividers.
// Suppose a cell is 16 points tall and sessions have 2 point margins.
// Notation for iTerm2 will be points(cells). Differences are noted with *.
//
//  Thin dividers                        Thick dividers
//  iTerm2             tmux              iTerm2             tmux
//  ┌──────┬────────┐  ┌──────┬─────┐    ┌──────┬────────┐  ┌──────┬─────┐
//  │      │672(42) │  │      │ 42  │    │      │652(40) │  │      │ 40  │
//  │ 1367 ├────1───┤  │  85  ├──1──┤    │ 1367 ├───41───┤  │  82* ├──1──┤
//  │ (85) │690(43) │  │      │ 42* │    │ (85) │670(41) │  │      │ 41  │
//  └──────┴────────┘  └──────┴─────┘    └──────┴────────┘  └──────┴─────┘
//
// The algorithm employed here is:
// * Slice the view up into columns. Slices are made at the extents of horizontal dividers and the x
//   coordinate of vertical dividers. All the sessions in a slice are stacked on top of each other.
//   There are never two horizontally adjacent in a column.
// * Vmax = number of horizontal dividers in column with the most horizontal dividers
// * Cmax = number of rows that would fit in that column
// * Vmin = number of horizontal dividers in column with the fewest horizontal dividers
// * Cmin = number of rows that would fit in that column
// * The height to give tmux is the smalles MIN(Vmin + Cmin, Vmax + Cmax among across all columns
//   slices.
//
// The same applies for width and horizontal splits.

// For a window with only floating panes. With a variable window size the window decides, so it is
// what fits the tab; otherwise it is the size tmux last gave the window.
- (NSSize)floatsOnlyTmuxSize {
    const NSSize cellSize = [PTYTab cellSizeForBookmark:[self.tmuxController profileForWindow:self.tmuxWindow]];
    if (self.tmuxController.variableWindowSize && cellSize.width > 0 && cellSize.height > 0) {
        PTYTab *currentTab = [realParentWindow_ currentTab] ?: self;
        const NSSize points = [currentTab.delegate tabExpectedSize];
        const CGFloat width = points.width - [iTermPreferences sideMargins] * 2;
        const CGFloat height = points.height - [iTermPreferences topBottomMargins] * 2;
        return NSMakeSize(MAX(1, floor(width / cellSize.width)), MAX(1, floor(height / cellSize.height)));
    }
    return NSMakeSize([_tmuxFloatParseTree[kLayoutDictWidthKey] intValue],
                      [_tmuxFloatParseTree[kLayoutDictHeightKey] intValue]);
}

- (NSSize)variableTmuxSize {
    // The size in points we need to get it to (at most). Only the current tab will have the proper
    // frame, but during window creation there might not be a current tab.
    PTYTab *currentTab = [realParentWindow_ currentTab];
    if (!currentTab) {
        currentTab = self;
    }
    DLog(@"Calculate variable tmux size for:\n%@", [root_ iterm_recursiveDescription]);

    // baseTmuxSize is how large the tmux window ought to be for the PTYSplitView.
    __block NSSize baseTmuxSize = NSZeroSize;

    // Size we will grow to. Note that we don't use the tabView's frame. That is because when the
    // tabbar is a titlebar accessory and it's about to be removed, we need to include its size in
    // the target size. The tabView hasn't been resized yet because AppKit.
    const NSSize targetSizePoints = [currentTab.delegate tabExpectedSize];

    // Current size
    const NSSize currentSize = root_.frame.size;

    DLog(@"Target size in points is %@. Current size is %@", NSStringFromSize(targetSizePoints),
         NSStringFromSize(currentSize));

    // The size of a cell.
    NSSize cellSize = [PTYTab cellSizeForBookmark:[self.tmuxController profileForWindow:self.tmuxWindow]];
    // TODO: A tmux window can have only floating panes, which leaves this empty and the size zero.
    // Derive a size from the container in that case.
    NSArray<SessionView *> *allSessionViews = self.isMaximized ? @[ self.activeSession.view ] : [self tiledSessionViews];

    const CGSize margins = NSMakeSize([iTermPreferences sideMargins] * 2,
                                      [iTermPreferences topBottomMargins] * 2);
    const CGFloat dividerThickness = root_.dividerThickness;
    DLog(@"Margins are %@, divider thickness is %@, cell size is %@", NSStringFromSize(margins), @(dividerThickness), NSStringFromSize(cellSize));

    PTYSplitView *root = [PTYSplitView castFrom:root_];
    assert(root);

    // Get frames of horizontal dividers
    NSArray<PTYSplitViewDividerInfo *> *horizontalInfos = [root transitiveDividerLocationsVertical:NO];
    DLog(@"Horizontal divider info: %@", horizontalInfos);

    // Get frames of vertical dividers
    NSArray<PTYSplitViewDividerInfo *> *verticalInfos = [root transitiveDividerLocationsVertical:YES];
    DLog(@"Vertical infos: %@", verticalInfos);

    // Construct slice points for columns
    NSMutableIndexSet *columnSlicePoints = [NSMutableIndexSet indexSet];
    [horizontalInfos enumerateObjectsUsingBlock:^(PTYSplitViewDividerInfo * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        [columnSlicePoints addIndex:MAX(0, NSMinX(obj.frame))];
        [columnSlicePoints addIndex:MAX(0, NSMaxX(obj.frame))];
    }];
    [verticalInfos enumerateObjectsUsingBlock:^(PTYSplitViewDividerInfo * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        [columnSlicePoints addIndex:MAX(0, NSMinX(obj.frame))];
    }];
    [columnSlicePoints addIndex:0];
    [columnSlicePoints addIndex:MAX(0, currentSize.width)];
    DLog(@"Column slice points: %@", columnSlicePoints);

    baseTmuxSize.height = -1;
    __block NSInteger last = -1;
    [columnSlicePoints enumerateIndexesUsingBlock:^(NSUInteger point, BOOL * _Nonnull stop) {
        if (last == -1) {
            last = point;
            return;
        }
        // Column slice is [last, point).
        const NSRect columnFrame = NSMakeRect(last, 0, point - last, currentSize.height);
        DLog(@"Consider column frame %@", NSStringFromRect(columnFrame));

        // Find sessions in this column.
        NSArray<SessionView *> *sessionViewsInSlice =
        [allSessionViews filteredArrayUsingBlock:^BOOL(SessionView *view) {
            const NSRect sessionViewFrame = [root convertRect:view.bounds fromView:view];
            return NSIntersectsRect(sessionViewFrame, columnFrame);
        }];
        DLog(@"Contains these session views: %@", sessionViewsInSlice);

        if (sessionViewsInSlice.count == 0) {
            return;
        }
        const NSInteger numberOfDividers = sessionViewsInSlice.count - 1;
        DLog(@"Has %@ dividers", @(numberOfDividers));

        NSArray<NSNumber *> *decorationSizes =
        [sessionViewsInSlice mapWithBlock:^id(SessionView *sessionView) {
            const CGFloat titleBarHeight = sessionView.showTitle ? SessionView.titleHeight : 0;
            // NOTE: At the time of writing tmux tabs can’t have per-pane status bars. Should that ever
            // change, this line of code might prevent a bug.
            const CGFloat statusBarHeight = sessionView.showBottomStatusBar ? iTermGetStatusBarHeight() : 0;
            // Reserve space for the per-session toolbar (e.g. the workgroups toolbar). Without this
            // the tmux window is reported one or more rows too tall, so the pane the server sends back
            // doesn't fit the toolbar-inset content area and the grid renders misaligned (the content
            // jumps whenever the renderer toggles between legacy and GPU).
            const CGFloat toolbarHeight = sessionView.toolbarReservedHeight;
            DLog(@"%@ showTitle=%@ (%@) showBottomStatusBar=%@ (%@) toolbarHeight=%@",
                 sessionView, @(sessionView.showTitle), @(titleBarHeight),
                 @(sessionView.showBottomStatusBar), @(statusBarHeight), @(toolbarHeight));
            return @(titleBarHeight + statusBarHeight + toolbarHeight + margins.height);
        }];
        DLog(@"Decoration sizes are %@", decorationSizes);
        const CGFloat totalDecorationSize = [decorationSizes sumOfNumbers] + numberOfDividers * dividerThickness;
        DLog(@"Total decoration size is %@", @(totalDecorationSize));
        const CGFloat C = floor((currentSize.height - totalDecorationSize) / cellSize.height);
        const CGFloat rows = numberOfDividers + C;
        DLog(@"C=%@, rows=%@", @(C), @(rows));
        if (baseTmuxSize.height < 0 || rows < baseTmuxSize.height) {
            DLog(@"Reduce height to %@", @(rows));
            baseTmuxSize.height = rows;
        }

        last = point;
    }];
    if (baseTmuxSize.height < 0) {
        DLog(@"Bump height to 0");
        baseTmuxSize.height = 0;
    }
    DLog(@"Resulting height is %@", @(baseTmuxSize.height));


    // Construct slice points for rows
    NSMutableIndexSet *rowSlicePoints = [NSMutableIndexSet indexSet];
    [verticalInfos enumerateObjectsUsingBlock:^(PTYSplitViewDividerInfo * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        [rowSlicePoints addIndex:MAX(0, NSMinY(obj.frame))];
        [rowSlicePoints addIndex:MAX(0, NSMaxY(obj.frame))];
    }];
    [horizontalInfos enumerateObjectsUsingBlock:^(PTYSplitViewDividerInfo * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        [rowSlicePoints addIndex:MAX(0, NSMinY(obj.frame))];
    }];
    [rowSlicePoints addIndex:0];
    [rowSlicePoints addIndex:MAX(0, currentSize.height)];

    [rowSlicePoints addIndex:0];
    [rowSlicePoints addIndex:currentSize.height];
    DLog(@"Row slice points: %@", rowSlicePoints);

    baseTmuxSize.width = -1;
    last = -1;
    [rowSlicePoints enumerateIndexesUsingBlock:^(NSUInteger point, BOOL * _Nonnull stop) {
        if (last == -1) {
            last = point;
            return;
        }
        // Row slice is [last, point).
        const NSRect rowFrame = NSMakeRect(0, last, currentSize.width, point - last);
        DLog(@"Row slice frame is %@", NSStringFromRect(rowFrame));

        // Find sessions in this row.
        NSArray<SessionView *> *sessionViewsInSlice =
        [allSessionViews filteredArrayUsingBlock:^BOOL(SessionView *view) {
            const NSRect sessionViewFrame = [root convertRect:view.bounds fromView:view];
            return NSIntersectsRect(sessionViewFrame, rowFrame);
        }];
        DLog(@"Contains sessions: %@", sessionViewsInSlice);

        if (sessionViewsInSlice.count == 0) {
            return;
        }
        const NSInteger numberOfDividers = sessionViewsInSlice.count - 1;
        DLog(@"Number of dividers is %@", @(numberOfDividers));

        NSArray<NSNumber *> *decorationSizes =
        [sessionViewsInSlice mapWithBlock:^id(SessionView *sessionView) {
            const NSSize scrollViewDecorationSize = [PTYScrollView frameSizeForContentSize:NSMakeSize(0, 0)
                                                                   horizontalScrollerClass:nil
                                                                     verticalScrollerClass:sessionView.scrollview.hasVerticalScroller ? sessionView.scrollview.verticalScroller.class : nil
                                                                                borderType:sessionView.scrollview.borderType
                                                                               controlSize:NSControlSizeRegular
                                                                             scrollerStyle:sessionView.scrollview.scrollerStyle
                                                                                rightExtra:sessionView.desiredRightExtra];
            return @(margins.width + scrollViewDecorationSize.width);
        }];
        const CGFloat totalDecorationSize = [decorationSizes sumOfNumbers] + numberOfDividers * dividerThickness;
        DLog(@"total decoration size is %@", @(totalDecorationSize));

        const CGFloat C = floor((currentSize.width - totalDecorationSize) / cellSize.width);
        const CGFloat columns = numberOfDividers + C;
        DLog(@"C=%@, columns=%@", @(C), @(columns));
        if (baseTmuxSize.width < 0 || columns < baseTmuxSize.width) {
            DLog(@"Reduce width to %@", @(columns));
            baseTmuxSize.width = columns;
        }

        last = point;
    }];
    if (baseTmuxSize.width < 0) {
        DLog(@"Bump width");
        baseTmuxSize.width = 0;
    }

    // Now adjust the result for the growth that is about to happen.

    // The pixel growth (+ for growth, - for shrinkage) needed to attain the target
    const NSSize sizeDiff = NSMakeSize(targetSizePoints.width - currentSize.width,
                                       targetSizePoints.height - currentSize.height);
    DLog(@"sizeDiff=%@", NSStringFromSize(sizeDiff));

    // The characters growth (+ growth, - shrinkage) needed to attain the target
    // The rationale for using floor() is this:
    //  If it needs to grow, we certainly don't want it to be too big. We expect there to be a bit of
    //  extra margin sometimes.
    //  If it needs to shrink, we'd rather it shrink too much than to little, for the same reason.
    NSSize charsDiff = NSMakeSize(floor(sizeDiff.width / cellSize.width),
                                  floor(sizeDiff.height / cellSize.height));
    DLog(@"charsDiff=%@", NSStringFromSize(charsDiff));

    // The character size closest to the target.
    const NSSize tmuxSize = NSMakeSize(floor(baseTmuxSize.width + charsDiff.width),
                                       floor(baseTmuxSize.height + charsDiff.height));
    DLog(@"RETURN: tmuxSize = %@ currentSize=%@ targetSize=%@", NSStringFromSize(tmuxSize),
          NSStringFromSize(currentSize), NSStringFromSize(targetSizePoints));
    return tmuxSize;
}

// Returns the size (in characters) of the window size that fits this tab's
// contents, while going over as little as possible.  It picks the smallest
// height that can contain every column and every row (counting characters and
// dividers as 1).
- (NSSize)fixedTmuxSize {
    DLog(@"Compute size in characters of the window that fits this tab's contents");

    // The current size of the sessions in this tab in characters
    // ** BUG **
    // This rounds off fractional parts. We really need to know the maximum capacity, and fractional parts can add up to more than one whole char.
    // Here's a real world example. When scrollbars come into being, every pane interior shrinks by 15px width.
    // In this case, there are two panes side-by-side [|], 345 and 338px. The sizeDiff is 30px. It should add up to 99 chars:
    // (gdb) p (345.0 - 10.0)/7.0 + (338.0 - 10.0)/7.0 + 30.0/7.0
    // $28 = 99
    // But rounding errors shrink it to 97 chars:
    // (gdb) p (345 - 10)/7 + (338 - 10)/7 + 30/7
    // $29 = 97
    // For now, we work around this problem with respect to scrollbars by handling them specially.
    NSSize rootSizeChars = NSMakeSize([self tmuxSizeForHeight:NO], [self tmuxSizeForHeight:YES]);

    // The size in pixels we need to get it to (at most). Only the current tab will have the proper
    // frame, but during window creation there might not be a current tab.
    PTYTab *currentTab = [realParentWindow_ currentTab];
    if (!currentTab) {
        currentTab = self;
    }
    NSSize targetSizePixels = [currentTab.delegate tabExpectedSize];

    // The current size in pixels
    NSSize rootSizePixels = [root_ frame].size;

    // The pixel growth (+ for growth, - for shrinkage) needed to attain the target
    NSSize sizeDiff = NSMakeSize(targetSizePixels.width - rootSizePixels.width,
                                 targetSizePixels.height - rootSizePixels.height);

    // The size of a character
    NSSize charSize = [PTYTab cellSizeForBookmark:[self.tmuxController profileForWindow:self.tmuxWindow]];

    // The characters growth (+ growth, - shrinkage) needed to attain the target
    NSSize charsDiff = NSMakeSize(floor(sizeDiff.width / charSize.width),
                                  floor(sizeDiff.height / charSize.height));

    // The character size closest to the target.
    NSSize tmuxSize = NSMakeSize(rootSizeChars.width + charsDiff.width,
                                 rootSizeChars.height + charsDiff.height);

    DLog(@"tmuxSize: rootSizeChars=%@, targetSizePixels=%@, rootSizePixels=%@, sizeDiff=%@, charSize=%@, charsDiff=%@, tmuxSize=%@",
         NSStringFromSize(rootSizeChars),
         NSStringFromSize(targetSizePixels),
         NSStringFromSize(rootSizePixels),
         NSStringFromSize(sizeDiff),
         NSStringFromSize(charSize),
         NSStringFromSize(charsDiff),
         NSStringFromSize(tmuxSize));

    return tmuxSize;
}

- (BOOL)_recursiveParseTree:(NSMutableDictionary *)parseTree matchesViewHierarchy:(NSView *)view {
    LayoutNodeType layoutNodeType = [[parseTree objectForKey:kLayoutDictNodeType] intValue];
    LayoutNodeType typeOfView;
    if ([view isKindOfClass:[NSSplitView class]]) {
        NSSplitView *split = (NSSplitView *) view;
        if ([split isVertical]) {
            typeOfView = kVSplitLayoutNode;
        } else {
            typeOfView = kHSplitLayoutNode;
        }
    } else {
        typeOfView = kLeafLayoutNode;
    }

    if (layoutNodeType != typeOfView) {
        return NO;
    }
    if (typeOfView == kLeafLayoutNode) {
        SessionView *sessionView = (SessionView *)view;
        PTYSession *session = [self sessionForSessionView:sessionView];
        // A filter's stand-in is not a tmux client and its tmuxPane reads 0. Compare the pane it
        // shows, or a layout that brings %0 into its place would look unchanged (QA finding F-910).
        return [PTYTab tmuxLayoutPaneForSession:session] == [parseTree[kLayoutDictWindowPaneKey] intValue];
    }

    NSArray *treeChildren = [parseTree objectForKey:kLayoutDictChildrenKey];
    NSArray *subviews = [view subviews];
    if ([treeChildren count] != [subviews count]) {
        return NO;
    }
    for (int i = 0; i < treeChildren.count; i++) {
        if (![self _recursiveParseTree:[treeChildren objectAtIndex:i]
                  matchesViewHierarchy:[subviews objectAtIndex:i]]) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)parseTree:(NSMutableDictionary *)parseTree matchesViewHierarchy:(NSView *)view {
    DLog(@"Checking if a parse tree matches a view hierarchy.\nParse tree:\n%@\nView hierarchy:\n%@",
         parseTree,
         [view iterm_recursiveDescription]);
    return [self _recursiveParseTree:parseTree matchesViewHierarchy:view];
}

// NOTE: This is only called on tmux tabs.
// It updates the SessionView and nested PTYSplitView frames for a new layout.
- (void)_recursiveResizeViewsInViewHierarchy:(NSView *)view
                              forArrangement:(NSDictionary *)arrangement
                          sessionKeepingGrid:(PTYSession *)sessionKeepingGrid
{
    assert(arrangement);
    [view setNeedsDisplay:YES];
    if ([view isKindOfClass:[NSSplitView class]]) {
        NSDictionary *frameDict = [arrangement objectForKey:TAB_ARRANGEMENT_SPLITTER_FRAME];
        NSRect frame = [PTYTab dictToFrame:frameDict];
        [view setFrame:frame];

        int i = 0;
        NSArray *subarrangements = [arrangement objectForKey:SUBVIEWS];
        for (NSView *child in [view subviews]) {
            [self _recursiveResizeViewsInViewHierarchy:child
                                        forArrangement:[subarrangements objectAtIndex:i]
                                    sessionKeepingGrid:sessionKeepingGrid];
            i++;
        }
    } else {
        SessionView *sessionView = (SessionView *)view;
        PTYSession *theSession = [self sessionForSessionView:sessionView];
        if (theSession != sessionKeepingGrid) {
            [theSession resizeFromArrangement:[arrangement objectForKey:TAB_ARRANGEMENT_SESSION]];
        }
        assert([arrangement objectForKey:TAB_ARRANGEMENT_SESSIONVIEW_FRAME]);
        NSRect aFrame = [PTYTab dictToFrame:[arrangement objectForKey:TAB_ARRANGEMENT_SESSIONVIEW_FRAME]];
        [sessionView setFrame:aFrame];
        [[theSession view] updateTitleFrame];
    }
}

- (int)nodeSize:(ITMSplitTreeNode *)node width:(BOOL)sumWidths {
    int sum = 0;
    // Perpindicular is true if we're summing widths with a horizontal divider
    // or summing heights with a vertical divider. The size of the first child
    // is the result in this case.
    const BOOL perpindicular = ((sumWidths && !node.vertical) ||
                                (!sumWidths && node.vertical));
    for (ITMSplitTreeNode_SplitTreeLink *link in node.linksArray) {
        switch (link.childOneOfCase) {
            case ITMSplitTreeNode_SplitTreeLink_Child_OneOfCase_Node:
                sum += [self nodeSize:link.node width:sumWidths];
                break;
            case ITMSplitTreeNode_SplitTreeLink_Child_OneOfCase_Session:
                sum += link.session.gridSize.width;
                break;
            case ITMSplitTreeNode_SplitTreeLink_Child_OneOfCase_GPBUnsetOneOfCase:
                assert(NO);
        }
        if (perpindicular) {
            return sum;
        }
    }
    return sum;
}

- (iTermTmuxLayoutBuilderLeafNode *)layoutBuilderLeafNodeForLink:(ITMSplitTreeNode_SplitTreeLink *)link {
    PTYSession *session = [self sessionWithGUID:link.session.uniqueIdentifier];
    if (!session) {
        return nil;
    }
    return [[iTermTmuxLayoutBuilderLeafNode alloc] initWithSessionOfSize:VT100GridSizeMake(link.session.gridSize.width,
                                                                                           link.session.gridSize.height)
                                                              windowPane:session.tmuxPane];
}

// A node with a single link is not a split: a single session link is that
// pane alone, and a single node link is the nested node's layout. tmux is
// never sent a split with one child.
- (iTermTmuxLayoutBuilderNode *)layoutBuilderNodeForSplitTreeNode:(ITMSplitTreeNode *)node {
    if (node.linksArray.count == 1) {
        ITMSplitTreeNode_SplitTreeLink *link = node.linksArray[0];
        switch (link.childOneOfCase) {
            case ITMSplitTreeNode_SplitTreeLink_Child_OneOfCase_Session:
                return [self layoutBuilderLeafNodeForLink:link];
            case ITMSplitTreeNode_SplitTreeLink_Child_OneOfCase_Node:
                return [self layoutBuilderNodeForSplitTreeNode:link.node];
            case ITMSplitTreeNode_SplitTreeLink_Child_OneOfCase_GPBUnsetOneOfCase:
                return nil;
        }
    }

    iTermTmuxLayoutBuilderInteriorNode *result = [[iTermTmuxLayoutBuilderInteriorNode alloc] initWithVerticalDividers:node.vertical];
    for (ITMSplitTreeNode_SplitTreeLink *link in node.linksArray) {
        switch (link.childOneOfCase) {
            case ITMSplitTreeNode_SplitTreeLink_Child_OneOfCase_Node: {
                iTermTmuxLayoutBuilderNode *childNode = [self layoutBuilderNodeForSplitTreeNode:link.node];
                if (!childNode) {
                    return nil;
                }
                [result addNode:childNode];
                break;
            }
            case ITMSplitTreeNode_SplitTreeLink_Child_OneOfCase_Session: {
                iTermTmuxLayoutBuilderLeafNode *leafNode = [self layoutBuilderLeafNodeForLink:link];
                if (!leafNode) {
                    return nil;
                }
                [result addNode:leafNode];
                break;
            }
            case ITMSplitTreeNode_SplitTreeLink_Child_OneOfCase_GPBUnsetOneOfCase:
                return nil;
        }
    }
    return result;
}

// Returns NO, and tells tmux nothing, when the tree cannot be turned into a
// layout, as when it names a session that is not in this tab.
- (BOOL)setTmuxSizesFromSplitTreeNode:(ITMSplitTreeNode *)node {
    iTermTmuxLayoutBuilderNode *root = [self layoutBuilderNodeForSplitTreeNode:node];
    if (!root) {
        DLog(@"Cannot make a tmux layout from split tree %@", node);
        return NO;
    }
    iTermTmuxLayoutBuilder *builder = [[iTermTmuxLayoutBuilder alloc] initWithRootNode:root];
    // Add back the row(s) tmux reserves for pane-border-status so the size and
    // layout we report keep the window at its true height (issue 12925).
    [builder adjustForPaneBorderStatus:[self.tmuxController paneBorderStatusForWindow:self.tmuxWindow]];
    if (!self.realParentWindow.anyFullScreen) {
        VT100GridSize clientSize = builder.clientSize;
        [self.tmuxController setSize:NSMakeSize(clientSize.width, clientSize.height)
                              window:self.tmuxWindow];
    }
    [self.tmuxController setLayoutInWindow:self.tmuxWindow toLayout:builder.layoutString];
    return YES;
}

- (BOOL)setSizesFromSplitTreeNode:(ITMSplitTreeNode *)node {
    if (self.tmuxTab) {
        return [self setTmuxSizesFromSplitTreeNode:node];
    }
    CGSize newRootSize = [self setSizesFromSplitTreeNode:node splitView:root_];
    if (!self.realParentWindow.anyFullScreen) {
        [self setNativeRootFrameSize:newRootSize];
        [self recursiveAdjustSubviews:root_];
        // Moving space between panes leaves the root's size alone, and then nothing fits the
        // sessions to their new frames. Fit them here so the window is sized from the new grids.
        [self _splitViewDidResizeSubviews:root_];
        [self.parentWindow fitWindowToTab:self];
    } else {
        [self recursiveAdjustSubviews:root_];
        for (PTYSession *session in self.tiledSessions) {
            [self fitSessionToCurrentViewSize:session];
        }
    }
    return YES;
}

- (CGSize)setSizesFromSplitTreeNode:(ITMSplitTreeNode *)node splitView:(NSSplitView *)splitView {
    CGFloat x = 0;
    CGFloat y = 0;
    CGSize size = CGSizeMake(0, 0);
    for (NSInteger i = 0; i < splitView.subviews.count; i++) {
        NSView *subview = splitView.subviews[i];
        ITMSplitTreeNode_SplitTreeLink *link = node.linksArray[i];
        CGSize newSubviewSize;
        NSSplitView *childSplitView = [NSSplitView castFrom:subview];
        SessionView *sessionView = [SessionView castFrom:subview];
        if (childSplitView) {
            newSubviewSize = [self setSizesFromSplitTreeNode:link.node splitView:childSplitView];
        } else if (sessionView) {
            PTYSession *session = (PTYSession *)sessionView.delegate;
            // A browser session's grid is measured in points (its cells are 1x1), not in
            // the profile font's cells. Scaling it by the font would make the pane many
            // times too big.
            const NSSize cellSize = (session.isBrowserSession ?
                                     NSMakeSize(session.textview.charWidth, session.textview.lineHeight) :
                                     [PTYTab cellSizeForBookmark:session.profile]);
            newSubviewSize = [PTYTab _sessionSizeWithCellSize:cellSize
                                                   dimensions:NSMakeSize(link.session.gridSize.width,
                                                                         link.session.gridSize.height)
                                                   showTitles:sessionView.showTitle
                                          showBottomStatusBar:sessionView.showBottomStatusBar
                                                showToolbar:(sessionView.toolbarReservedHeight > 0)
                                                   rightExtra:session.desiredRightExtra
                                                   inTerminal:realParentWindow_];
        } else {
            assert(false);
        }
        subview.frame = NSMakeRect(x, y, newSubviewSize.width, newSubviewSize.height);
        if (node.vertical) {
            size.width += newSubviewSize.width;
            if (i > 0) {
                size.width += splitView.dividerThickness;
            }
            x = size.width;
            size.height = MAX(size.height, newSubviewSize.height);
        } else {
            size.height += newSubviewSize.height;
            if (i > 0) {
                size.height += splitView.dividerThickness;
            }
            y = size.height;
            size.width = MAX(size.width, newSubviewSize.width);
        }
    }
    return size;
}

- (void)recursiveAdjustSubviews:(NSSplitView *)splitView {
    [splitView adjustSubviews];
    for (id subview in splitView.subviews) {
        [[NSSplitView castFrom:subview] adjustSubviews];
    }
}

- (void)resizeViewsInViewHierarchy:(NSView *)view
                      forNewLayout:(NSMutableDictionary *)parseTree
                sessionKeepingGrid:(PTYSession *)sessionKeepingGrid {
    Profile *bookmark = [[ProfileModel sharedInstance] defaultBookmark];
    NSDictionary *arrangement = [PTYTab _recursiveArrangementForDecoratedTmuxParseTree:parseTree
                                                                              bookmark:bookmark
                                                                                origin:NSZeroPoint
                                                                      activeWindowPane:[PTYTab tmuxLayoutPaneForSession:activeSession_]
                                                                        tmuxController:nil
                                                                                window:self.tmuxWindow];
    ++tmuxOriginatedResizeInProgress_;
    [realParentWindow_ beginTmuxOriginatedResize];
    [self _recursiveResizeViewsInViewHierarchy:view
                                forArrangement:arrangement
                            sessionKeepingGrid:sessionKeepingGrid];
    [realParentWindow_ tmuxTabLayoutDidChange:NO tab:nil variableWindowSize:tmuxController_.variableWindowSize];
    [realParentWindow_ endTmuxOriginatedResize];
    --tmuxOriginatedResizeInProgress_;
    [self fitStandInsToTheirViews];
    [root_ setNeedsDisplay:YES];
    [_containerView setNeedsDisplay:YES];
}

- (void)setRoot:(NSSplitView *)newRoot
{
    NSSplitView *oldRoot = root_;
    root_ = newRoot;
    if (USE_THIN_SPLITTERS) {
        [root_ setDividerStyle:NSSplitViewDividerStyleThin];
    }
    [root_ setAutoresizesSubviews:YES];
    [root_ setDelegate:self];
    [PTYTab _recursiveSetDelegateIn:root_ to:self];

    // Replace only the root. Anything else in the container stays.
    if (oldRoot.superview == _containerView) {
        [oldRoot removeFromSuperview];
    }
    [root_ setAutoresizingMask:NSViewMaxXMargin | NSViewMaxYMargin];
    if (_tmuxContainer) {
        [root_ setFrameOrigin:NSZeroPoint];
    } else {
        // The root fills the container. Adopt the root's size, which may come from a saved
        // arrangement, rather than the other way around; the tab view sizes the container later.
        [_containerView setFrame:NSMakeRect(0, 0, root_.frame.size.width, root_.frame.size.height)];
        [root_ setFrameOrigin:NSZeroPoint];
    }
    [_containerView addSubview:root_ positioned:NSWindowBelow relativeTo:nil];
    _containerView.rootView = root_;
    [tabViewItem_ setView:_containerView];
}

// Native tabs only. The root fills the container, so changing the root's size means changing the
// container's.
- (void)setNativeRootFrameSize:(NSSize)size {
    assert(!_tmuxContainer);
    [_containerView setFrameSize:size];
    [_containerView layoutRootIfNeeded];
}

- (TmuxController *)tmuxController {
    return tmuxController_;
}

- (void)installTmuxTitleMonitor {
    assert(!_tmuxTitleMonitor);
    if (self.tmuxWindow < 0) {
        return;
    }
    __weak __typeof(self) weakSelf = self;
    _tmuxTitleMonitor = [[iTermTmuxOptionMonitor alloc] initWithGateway:tmuxController_.gateway
                                                                  scope:self.variablesScope
                                                   fallbackVariableName:iTermVariableKeySessionWindowName
                                                                 format:@"#{T:set-titles-string}"
                                                                 target:[NSString stringWithFormat:@"@%@", @(self.tmuxWindow)]
                                                           variableName:iTermVariableKeyTabTmuxWindowTitle
                                                                  block:^(NSString * _Nonnull newTitle) {
        [weakSelf tmuxTitleDidChange];
    }];
    [_tmuxTitleMonitor updateOnce];
    if (self.titleOverride.length == 0) {
        // Show the tmux window title if both the tmux option set-titles is on and the user hasn't
        // already set a title override.
        RLog(@"%@: tmux set-titles monitor replaces empty tab title override format %@", self,
             RLogRedact(self.variablesScope.tabTitleOverrideFormat, @"[title]"));
        self.variablesScope.tabTitleOverrideFormat = [NSString stringWithFormat:@"%@\\(%@?)",
                                                      [iTermAdvancedSettingsModel tmuxTitlePrefix],
                                                      iTermVariableKeyTabTmuxWindowTitle];
    }
}

- (void)tmuxTitleDidChange {
    [self.activeSession tmuxWindowTitleDidChange];
}

- (void)uninstallTmuxTitleMonitor {
    assert(_tmuxTitleMonitor);
    [_tmuxTitleMonitor invalidate];
    _tmuxTitleMonitor = nil;
}

- (NSSize)rootViewSize {
    if (_tmuxContainer) {
        return _containerView.frame.size;
    }
    return root_.frame.size;
}

// Adjust the parse tree to minimize "holes" by allowing sessions to grow by just under one cell in size.
+ (NSMutableDictionary *)tweakedParseTree:(NSDictionary *)parseTree
                        fillingRootOfSize:(NSSize)desiredSize {
    NSMutableDictionary *dict = [parseTree mutableCopy];

    const NSSize actualSize = NSMakeSize([parseTree[kLayoutDictPixelWidthKey] intValue],
                                         [parseTree[kLayoutDictPixelHeightKey] intValue]);

    BOOL isVertical = NO;
    switch ((LayoutNodeType)[parseTree[kLayoutDictNodeType] intValue]) {
        case kLeafLayoutNode: {
            const NSSize maximumSize = NSMakeSize([parseTree[kLayoutDictMaximumPixelWidthKey] intValue],
                                                  [parseTree[kLayoutDictMaximumPixelHeightKey] intValue]);
            NSSize tweakedSize = actualSize;

            if (actualSize.width < desiredSize.width) {
                tweakedSize.width = MIN(desiredSize.width, maximumSize.width);
            }
            if (actualSize.height < desiredSize.height) {
                tweakedSize.height = MIN(desiredSize.height, maximumSize.height);
            }
            dict[kLayoutDictPixelWidthKey] = @(tweakedSize.width);
            dict[kLayoutDictPixelHeightKey] = @(tweakedSize.height);
            break;
        }

        case kVSplitLayoutNode:
            isVertical = YES;
        case kHSplitLayoutNode: {
            NSMutableArray *replacementChildren = [NSMutableArray array];
            NSSize desiredGrowth = NSMakeSize(desiredSize.width - actualSize.width,
                                              desiredSize.height - actualSize.height);
            NSSize tweakedSize = actualSize;
            for (NSMutableDictionary *node in parseTree[kLayoutDictChildrenKey]) {
                // Figure out how much this node would need to grow by and set `exaggeratedSize` to that size.
                const NSSize originalSize = NSMakeSize([node[kLayoutDictPixelWidthKey] intValue],
                                                       [node[kLayoutDictPixelHeightKey] intValue]);
                NSSize exaggeratedSize = originalSize;
                if (desiredGrowth.width > 0) {
                    exaggeratedSize.width += desiredGrowth.width;
                }
                if (desiredGrowth.height > 0) {
                    exaggeratedSize.height += desiredGrowth.height;
                }

                // Create an updated node that is hopefully larger.
                NSMutableDictionary *replacement = [self tweakedParseTree:node
                                                        fillingRootOfSize:exaggeratedSize];

                // Deduct its actual growth from the desired growth. It may take many siblings’
                // growth to satisfy all of the desired growth.
                const NSSize updatedSize = NSMakeSize([replacement[kLayoutDictPixelWidthKey] intValue],
                                                      [replacement[kLayoutDictPixelHeightKey] intValue]);
                const NSSize growth = NSMakeSize(updatedSize.width - originalSize.width,
                                                 updatedSize.height - originalSize.height);
                if (isVertical) {
                    desiredGrowth.width -= growth.width;
                    tweakedSize.width += growth.width;
                    tweakedSize.height = MAX(tweakedSize.height, updatedSize.height);
                } else {
                    desiredGrowth.height -= growth.height;
                    tweakedSize.height += growth.height;
                    tweakedSize.width = MAX(tweakedSize.width, updatedSize.width);
                }

                [replacementChildren addObject:replacement];
            }
            dict[kLayoutDictChildrenKey] = replacementChildren;
            dict[kLayoutDictPixelWidthKey] = @(tweakedSize.width);
            dict[kLayoutDictPixelHeightKey] = @(tweakedSize.height);
            break;
        }
    }
    return dict;
}

// A synthetic stand-in, such as a filter's, shows a tmux pane that left this tab, as a workgroup
// peer switch parks a member's pane. End the stand-in as leaving the filter does (-setFilter:
// inSession: with no query, then -showLiveSession:inPlaceOf:), without putting the pane's session
// back in the tab, and bury that session as for a member in view, so it keeps its state. A filter
// is put back when the pane returns (see -restoreFiltersOfAdoptedSessions:).
- (void)buryTmuxSessionShownByStandIn:(PTYSession *)standIn {
    PTYSession *live = standIn.liveSession;
    RLog(@"Bury tmux session %@ shown by stand-in %@ (filter %@)", live, standIn, standIn.filter ? @"yes" : @"no");
    NSString *filter = [standIn.filter copy];
    [standIn stopFilteringLiveSessionQuietly];
    [live.view.findDriver setFilterWithoutSideEffects:@""];
    standIn.active = NO;
    [live willRetireSyntheticSession:standIn];
    [hiddenLiveViews_ removeObject:live.view];
    if (fakeParentWindow_) {
        [fakeParentWindow_ rejoin:realParentWindow_];
        fakeParentWindow_ = nil;
        parentWindow_ = realParentWindow_;
    }
    standIn.liveSession = nil;
    [self.viewToSessionMap removeObjectForKey:standIn.view];
    [standIn terminate];
    [self.viewToSessionMap removeObjectForKey:live.view];
    [live buryTmuxClientSession];
    [live tmuxSessionWasBuried];
    live.tmuxFilterToRestore = filter;
}

// Buried sessions that showed a filter when their panes left get it back, if one is now the
// active session of the window's current tab: a filter replaces the active session with its
// stand-in, which the window makes for its current tab and gives focus. Otherwise it is dropped.
- (void)restoreFiltersOfAdoptedSessions:(NSArray<PTYSession *> *)adoptedSessions {
    for (PTYSession *session in adoptedSessions) {
        NSString *filter = [session takeTmuxFilterToRestore];
        if (!filter) {
            continue;
        }
        if (session != activeSession_ || [realParentWindow_ currentTab] != self) {
            RLog(@"Not restoring the filter of %@: it is not the active session of the current tab", session);
            continue;
        }
        RLog(@"Restoring the filter of %@", session);
        [self setFilter:filter inSession:session];
    }
}

// The session to make active when the layout is rebuilt. A peer switch swaps the peer's pane into
// the place of the member in view. If that member was active, focus stays in its place, on the
// peer, as it does for a local workgroup. Otherwise the active pane would be gone from the layout
// and focus would go to its nearest neighbor.
- (PTYSession *)sessionToActivateAfterAdoptingBuriedSessions:(NSArray<PTYSession *> *)adoptedSessions
                                                  layoutPanes:(NSArray<NSNumber *> *)layoutPanes {
    PTYSession *active = activeSession_.liveSession ?: activeSession_;
    if (!active.isTmuxClient || [layoutPanes containsObject:@(active.tmuxPane)]) {
        return activeSession_;
    }
    for (PTYSession *adopted in adoptedSessions) {
        if (adopted.peerPort && [active sessionBelongsToPeers:adopted.peerPort]) {
            RLog(@"Peer %@ takes the place of the active member %@", adopted, active);
            return adopted;
        }
    }
    return activeSession_;
}

- (void)replaceViewHierarchyWithParseTree:(NSMutableDictionary *)parseTree
                           tmuxController:(TmuxController *)tmuxController {
    // This reads [self sessions] (idMap_-backed while maximized) and rebuilds
    // root_ via -setRoot:, terminating the leftover sessions. It is only correct
    // when not maximized; its sole caller (-setTmuxLayout:...) unmaximizes first.
    // Assert to catch any future or re-entrant caller that reaches here while
    // maximized, which would terminate every parked pane and corrupt root_. See
    // issue 12992.
    ITAssertWithMessage(!isMaximized_,
                        @"replaceViewHierarchyWithParseTree while maximized (idMap_ has %@ entries)",
                        @(idMap_.count));
    SessionView *nearestNeighbor = [self nearestNeighborOfSession:self.activeSession];

    parseTree = [PTYTab parseTreeWithInjectedRootSplit:parseTree];
    if (tmuxController.variableWindowSize) {
        parseTree = [PTYTab tweakedParseTree:parseTree fillingRootOfSize:self.rootViewSize];
        DLog(@"Tweaked parse tree:\n%@", parseTree);
    }

    // Create a map of window pane -> SessionView *. A float that tmux made tiled is reused like any
    // tiled pane; a tiled pane that tmux made floating is left out and adopted as a float below.
    NSSet<NSNumber *> *floatingPanes = [NSSet setWithArray:[self tmuxFloatingPanesInParseTree:parseTree]];
    NSMutableDictionary<NSNumber *, SessionView *> *idMap = [NSMutableDictionary dictionary];
    [[PTYTab tiledSessionsByTmuxPaneFromSessions:[self sessions]
                                    floatingPanes:floatingPanes] enumerateKeysAndObjectsUsingBlock:^(NSNumber *pane, PTYSession *aSession, BOOL *stop) {
        idMap[pane] = aSession.view;
    }];
    // A workgroup peer parked in a hidden window has a buried session. When its pane moves into
    // this tab (swap-pane), adopt that session, which registers it with this tab's window, rather
    // than making a new one for the pane.
    NSMutableArray<PTYSession *> *adoptedBuriedSessions = [NSMutableArray array];
    NSArray<NSNumber *> *layoutPanes = [[TmuxLayoutParser sharedInstance] windowPanesInParseTree:parseTree];
    for (NSNumber *pane in layoutPanes) {
        if (idMap[pane]) {
            continue;
        }
        PTYSession *buried = [tmuxController takeBuriedSessionForPane:pane.intValue];
        if (buried) {
            RLog(@"Adopting buried session %@ for pane %@", buried, pane);
            // As a local peer switch does (-sessionActivateSession:amongPeers:moveToolbar:): move
            // the toolbar from the member leaving this slot before the layout below sizes the
            // incoming view, so it is laid out with its toolbar from the start.
            for (PTYSession *visiblePeer in [self sessions]) {
                if (buried.peerPort && [visiblePeer sessionBelongsToPeers:buried.peerPort]) {
                    [visiblePeer moveToolbarTo:buried];
                    break;
                }
            }
            [self adoptSession:buried];
            // It counts as a preexisting pane below, so it would miss the scroll bar a new pane
            // gets. Buried, it had none; without one here it would be sized wider than the slot
            // when scroll bars are always shown.
            [buried setScrollBarVisible:[realParentWindow_ scrollbarShouldBeVisible]
                                  style:[realParentWindow_ scrollerStyle]];
            idMap[pane] = buried.view;
            [adoptedBuriedSessions addObject:buried];
        }
    }
    NSMutableDictionary *arrangement = [NSMutableDictionary dictionary];
    [arrangement setObject:[PTYTab _recursiveArrangementForDecoratedTmuxParseTree:parseTree
                                                                         bookmark:[self.tmuxController profileForWindow:self.tmuxWindow]
                                                                           origin:NSZeroPoint
                                                                 activeWindowPane:[PTYTab tmuxLayoutPaneForSession:[self sessionToActivateAfterAdoptingBuriedSessions:adoptedBuriedSessions
                                                                                                                                                         layoutPanes:layoutPanes]]
                                                                   tmuxController:tmuxController
                                                                           window:self.tmuxWindow]
                    forKey:TAB_ARRANGEMENT_ROOT];

    NSArray *preexistingPanes = [[idMap allKeys] copy];
    NSSplitView *newRoot = (NSSplitView *)[PTYTab _recursiveRestoreSplitters:[arrangement objectForKey:TAB_ARRANGEMENT_ROOT]
                                                                   fromIdMap:idMap
                                                                  sessionMap:nil
                                                             revivedSessions:nil];
    // Instantiate sessions in the skeleton view tree.
    iTermObjectType objectType;
    if ([realParentWindow_ numberOfTabs] == 0) {
        objectType = iTermWindowObject;
    } else {
        objectType = iTermTabObject;
    }
    // TODO does this preserve the active session correctly? i don't think so
    PTYSession *activeSession = [self _recursiveRestoreSessions:[arrangement objectForKey:TAB_ARRANGEMENT_ROOT]
                                                          named:nil
                                                         atNode:newRoot
                                                          inTab:self
                                                  forObjectType:objectType
                                             partialAttachments:nil
                                                        options:nil];
    if (activeSession) {
        [self setActiveSession:activeSession];
    }

    // All sessions that remain in this tab have had their parentage changed so
    // -[sessions] returns only the ones that are to be terminated, except tiled panes that became
    // floats, which are kept for -reconcileTmuxFloatingPanes.
    NSArray<PTYSession *> *leftoverSessions = [self tiledSessions];
    NSArray<PTYSession *> *becomingFloats = [PTYTab sessionsBecomingTmuxFloatsAmong:leftoverSessions
                                                                      floatingPanes:floatingPanes];
    if (becomingFloats.count) {
        DLog(@"tmux made %@ floats", becomingFloats);
    }
    [_tmuxSessionsBecomingFloats addObjectsFromArray:becomingFloats];
    NSMutableArray<PTYSession *> *sessionsToTerminate = [leftoverSessions mutableCopy];
    [sessionsToTerminate removeObjectsInArray:becomingFloats];
    // Floats whose session tmux made tiled were emptied by the restore.
    for (iTermFloatingPaneView *pane in [_floatingPanes copy]) {
        if (!pane.sessionView) {
            DLog(@"A float became tiled; remove its wrapper %@", pane);
            [self removeFloatingPane:pane];
        }
    }

    // Swap in the new root split view.
    [self setRoot:newRoot];

    // Terminate sessions that were removed from this tab, except that a workgroup member's pane
    // usually left only to be parked in a hidden window: keep its session, buried, so its output
    // keeps arriving and switching back to it is instant. Whether the pane really still exists is
    // then checked with tmux.
    for (PTYSession *aSession in sessionsToTerminate) {
        PTYSession *live = aSession.liveSession;
        if (live.isTmuxClient && live.keepsTmuxSessionWhenItLeavesItsTab) {
            [self buryTmuxSessionShownByStandIn:aSession];
            continue;
        }
        if (aSession.isTmuxClient && aSession.keepsTmuxSessionWhenItLeavesItsTab) {
            [self.viewToSessionMap removeObjectForKey:aSession.view];
            [aSession buryTmuxClientSession];
            [aSession tmuxSessionWasBuried];
            continue;
        }
        [aSession terminate];
    }

    if (!activeSession) {
        NSArray *sessions = [self tiledSessions];
        if ([sessions count]) {
            PTYSession *session = nil;
            if (nearestNeighbor) {
                session = [self sessionForSessionView:nearestNeighbor];
            }
            if (!session) {
                session = sessions.firstObject;
            }
            [self setActiveSession:session];
        }
    }

    const BOOL perPaneTitleBarEnabled = [iTermPreferences boolForKey:kPreferenceKeyShowPaneTitles];
    const BOOL forceTitleBar = perPaneTitleBarEnabled && [iTermPreferences boolForKey:kPreferenceKeyShowPaneTitlesEvenIfOnlyOnePane];
    const BOOL haveMultipleSessions = self.tiledSessions.count > 1;
    const BOOL showTitles = forceTitleBar || (perPaneTitleBarEnabled && haveMultipleSessions);

    const BOOL hasScrollbar = [realParentWindow_ scrollbarShouldBeVisible];
    const NSScrollerStyle scrollerStyle = [realParentWindow_ scrollerStyle];
    for (PTYSession *aSession in [self tiledSessions]) {
        NSNumber *n = [NSNumber numberWithInt:[aSession.liveSession ?: aSession tmuxPane]];
        if (![preexistingPanes containsObject:n]) {
            // This is a new pane so register it.
            [tmuxController_ registerSession:aSession
                                    withPane:[aSession tmuxPane]
                                    inWindow:self.tmuxWindow];
            [aSession setTmuxController:tmuxController_];
            // Sync scrollbar/right-extra state so timestamps and gutter
            // panels get their reserved space. +openTabWithTmuxLayout: does
            // this for new tabs; it was missed here for in-place layout
            // updates (i.e. tmux-driven splits in an existing tab).
            [aSession setScrollBarVisible:hasScrollbar style:scrollerStyle];
        }
        [aSession.view setShowTitle:showTitles adjustScrollView:NO];
        [aSession.view setShowBottomStatusBar:NO adjustScrollView:NO];
    }
    [self fitSubviewsToRoot];
    [self numberOfSessionsDidChange];
    for (PTYSession *session in adoptedBuriedSessions) {
        [session tmuxSessionWasAdoptedIntoTab];
        [session.view layoutContentsForNewlyActiveSession];
    }
    ++tmuxOriginatedResizeInProgress_;

    if (tmuxController.variableWindowSize) {
        [realParentWindow_ tmuxTabLayoutDidChange:YES tab:self variableWindowSize:tmuxController_.variableWindowSize];
    } else {
        [realParentWindow_ beginTmuxOriginatedResize];
        [realParentWindow_ tmuxTabLayoutDidChange:YES tab:self variableWindowSize:tmuxController_.variableWindowSize];
        [realParentWindow_ endTmuxOriginatedResize];
    }
    --tmuxOriginatedResizeInProgress_;
    [realParentWindow_ setDimmingForSessions];
    [self fitStandInsToTheirViews];
    // Last, once the layout is complete: a filter swaps a stand-in in for its session's view.
    [self restoreFiltersOfAdoptedSessions:adoptedBuriedSessions];
}

// tmux sizes its clients' grids, but not a filter's or Instant Replay's stand-in, which is not a
// tmux client. Fit stand-ins after a layout from tmux changes their views, or the rows a grid no
// longer covers draw as a black band (QA finding F-833).
- (void)fitStandInsToTheirViews {
    for (PTYSession *session in [self sessions]) {
        if (session.liveSession && !session.isTmuxClient) {
            [self fitSessionToCurrentViewSize:session];
        }
    }
}

- (void)maximizeAfterApplyingTmuxParseTree:(NSMutableDictionary *)parseTree tmuxController:(TmuxController *)tmuxController {
    DLog(@"Maximizing");
    [self maximize];

    NSMutableDictionary *maximizedParseTree = [self maximizedLayoutForParseTree:parseTree];
    [PTYTab setSizesInTmuxParseTree:maximizedParseTree
                         inTerminal:realParentWindow_
                             zoomed:YES
                            profile:[tmuxController profileForWindow:self.tmuxWindow]
                     tmuxController:tmuxController];
    DLog(@"PTYTab maximizeAfterApplyingTmuxParseTree using width of %@", parseTree[kLayoutDictMaximumPixelWidthKey]);
    [self resizeViewsInViewHierarchy:root_
                        forNewLayout:maximizedParseTree
                  sessionKeepingGrid:[self sessionToMaximize]];
    DLog(@"After resizing views in maximize, root_.width=%f, _containerView.width=%f",
          root_.frame.size.width, _containerView.frame.size.width);
    [self fitSubviewsToRoot];
}

// For tmux pre-2.2, the passed-in layout will include the full tree with all sessions when zoomed.
// The approach below is to construct a fake parse tree with a single session whose size
// equals that of the window. See issue 5233.
//
// For tmux 2.2 and later, the passed-in layout will include only the zoomed session. See issue 10249.
- (NSMutableDictionary *)maximizedLayoutForParseTree:(NSDictionary *)parseTree {
    NSMutableDictionary *child = [@{
        kLayoutDictWidthKey: parseTree[kLayoutDictWidthKey],
        kLayoutDictHeightKey: parseTree[kLayoutDictHeightKey],
        kLayoutDictNodeType: @(kLeafLayoutNode),
        kLayoutDictWindowPaneKey: @([self sessionToMaximize].tmuxPane),
        kLayoutDictXOffsetKey: @0,
        kLayoutDictYOffsetKey: @0,
    } mutableCopy];
    NSMutableDictionary *tree = [@{ kLayoutDictChildrenKey: @[ child ],
               kLayoutDictWidthKey: parseTree[kLayoutDictWidthKey],
               kLayoutDictHeightKey: parseTree[kLayoutDictHeightKey],
               kLayoutDictNodeType: @(kVSplitLayoutNode),
               kLayoutDictXOffsetKey: @0,
               kLayoutDictYOffsetKey: @0,
            } mutableCopy];
    // This synthetic tree is built from the uncorrected root (window) height, so
    // apply the same pane-border-status correction the normal leaf path gets;
    // otherwise a zoomed pane is a row too tall (issue 12925).
    return [[TmuxLayoutParser sharedInstance]
        parseTree:tree
        adjustedForPaneBorderStatus:[self.tmuxController paneBorderStatusForWindow:self.tmuxWindow]];
}

- (void)setTmuxLayout:(NSMutableDictionary *)parseTree
        visibleLayout:(NSMutableDictionary *)visibleParseTree
       tmuxController:(TmuxController *)tmuxController
               zoomed:(NSNumber *)zoomed {
    DLog(@"setTmuxLayout:tmuxController:%@zoomed:%@", tmuxController, zoomed);
    // The tree as parsed, with its floats and tmux's cell offsets. Variable window size tweaks a
    // copy below.
    NSMutableDictionary *untweakedParseTree = parseTree;
    if (!parseTree[kLayoutDictWidthKey] && _tmuxFloatParseTree[kLayoutDictWidthKey]) {
        // With one float left, tmux makes it the layout's root, and the layout no longer says how
        // big the window is. It hasn't changed.
        parseTree[kLayoutDictWidthKey] = _tmuxFloatParseTree[kLayoutDictWidthKey];
        parseTree[kLayoutDictHeightKey] = _tmuxFloatParseTree[kLayoutDictHeightKey];
    }
    _tmuxSessionsBecomingFloats = [NSMutableArray array];
    BOOL shouldZoom = isMaximized_;
    if (isMaximized_) {
        DLog(@"Unmaximizing");
        [self unmaximize];
    }
    if (zoomed) {
        shouldZoom = zoomed.boolValue;
    }
    // When tmux zooms a float, it covers the window in front of the tiled panes, which stay as
    // they are behind it. No tiled pane is maximized.
    NSDictionary *const zoomedFloatPlacementTree =
        shouldZoom ? [iTermTmuxZoomedFloat placementTreeForVisibleParseTree:visibleParseTree parseTree:parseTree] : nil;
    if (zoomedFloatPlacementTree) {
        DLog(@"tmux zoomed a float");
        shouldZoom = NO;
    }
    PTYSession *const zoomedSession = shouldZoom ? [self tmuxZoomedSessionInVisibleParseTree:visibleParseTree] : nil;
    if (zoomedSession && zoomedSession != activeSession_ && ![self sessionIsFloating:activeSession_]) {
        // tmux zooms its active pane, but this tab may not know which pane that is yet, as right
        // after attaching to a window that is already zoomed. Follow tmux so the zoomed pane is
        // the one shown. A float can be active over the zoom, so leave that alone. tmux already
        // has this pane selected, so don't tell it.
        DLog(@"Make zoomed session %@ active in place of %@", zoomedSession, activeSession_);
        [tmuxController suppressActivityChanges:^{
            [self setActiveSession:zoomedSession];
        }];
    }
    // Predict what -maximize will pick once the junior session is active and _tmuxZoomedSession is
    // updated below.
    PTYSession *const sessionKeepingGrid =
        shouldZoom ? [self sessionToMaximizeWithActiveSession:[self juniorSession] ?: activeSession_
                                                zoomedSession:zoomedSession]
                   : nil;
    [PTYTab setSizesInTmuxParseTree:parseTree
                         inTerminal:realParentWindow_
                             zoomed:shouldZoom
                            profile:[tmuxController profileForWindow:self.tmuxWindow]
                     tmuxController:tmuxController];
    DLog(@"Parse tree including sizes:\n%@", parseTree);
    if ([self parseTree:parseTree matchesViewHierarchy:root_]) {
        DLog(@"Parse tree matches the root's view hierarchy.");
        if (tmuxController.variableWindowSize) {
            parseTree = [PTYTab tweakedParseTree:parseTree fillingRootOfSize:[self rootViewSize]];
            DLog(@"Tweaked parse tree:\n%@", parseTree);
        }
        DLog(@"PTYTab setTmuxLayout %@ visible parse tree yielding width of %@px. Will resize views. root_ width before=%f, container width before=%f",
             visibleParseTree ? @"with" : @"without",
             parseTree[kLayoutDictMaximumPixelWidthKey],
             root_.frame.size.width,
             _containerView.frame.size.width);
        [self resizeViewsInViewHierarchy:root_ forNewLayout:parseTree sessionKeepingGrid:sessionKeepingGrid];
        [self fitSubviewsToRoot];
    } else {
        DLog(@"Parse tree does not match the root's view hierarchy.");
        if ([[self realParentWindow] inInstantReplay]) {
            [[self realParentWindow] showHideInstantReplay];
        }
        [self replaceViewHierarchyWithParseTree:parseTree
                                 tmuxController:tmuxController];
        shouldZoom = NO;
    }
    [self updateFlexibleViewColors];
    [[root_ window] makeFirstResponder:[[self activeSession] mainResponder]];
    parseTree_ = parseTree;
    visibleParseTree_ = visibleParseTree;

    [self activateJuniorSession];

    if (shouldZoom) {
        _tmuxZoomedSession = zoomedSession;
        [self maximizeAfterApplyingTmuxParseTree:visibleParseTree ?: parseTree
                                  tmuxController:tmuxController];
    } else {
        _tmuxZoomedSession = nil;
    }
    _tmuxFloatParseTree = untweakedParseTree;
    // While zoomed, the visible layout has the zoomed pane and the floats that show over zoom.
    _tmuxVisibleFloatParseTree = isMaximized_ ? visibleParseTree : zoomedFloatPlacementTree;
    _tmuxZoomedFloatPane = zoomedFloatPlacementTree ?
        @([iTermTmuxZoomedFloat zoomedPaneInPlacementTree:zoomedFloatPlacementTree]) : nil;
    [self reconcileTmuxFloatingPanesAdopting:_tmuxSessionsBecomingFloats tmuxController:tmuxController];
    _tmuxSessionsBecomingFloats = nil;
    PTYSession *const zoomedFloat = [self tmuxZoomedFloat];
    if (zoomedFloat && ![self sessionIsFloating:activeSession_]) {
        // The zoomed float covers the active tiled pane, as right after attaching to a window
        // whose float is zoomed. Follow tmux to its active float: the zoomed one, or one it shows
        // in front. tmux already has it selected, so don't tell it.
        NSNumber *const activePane = [iTermTmuxZoomedFloat activeFloatPaneInParseTree:zoomedFloatPlacementTree];
        PTYSession *const session = (activePane ? [PTYTab sessionShowingTmuxPane:activePane.intValue
                                                                   amongSessions:self.floatingSessions] : nil) ?: zoomedFloat;
        DLog(@"Make float %@ active in place of %@", session, activeSession_);
        [tmuxController suppressActivityChanges:^{
            [self setActiveSession:session];
        }];
    }
    [realParentWindow_ tabDidChangeTmuxLayout:self];
}

#pragma mark - tmux floating panes

+ (int)tmuxLayoutPaneForSession:(PTYSession *)session {
    // A filtered pane shows a synthetic session in place of its tmux session.
    PTYSession *real = session.liveSession ?: session;
    if (!real.isTmuxClient) {
        // Its tmux pane id reads as 0, which would take the place of tmux's pane %0.
        return -1;
    }
    return real.tmuxPane;
}

+ (PTYSession *)sessionShowingTmuxPane:(int)wp amongSessions:(NSArray<PTYSession *> *)sessions {
    if (wp < 0) {
        return nil;
    }
    return [sessions it_objectPassingTest:^BOOL(PTYSession *candidate, NSUInteger index, BOOL *stop) {
        return [PTYTab tmuxLayoutPaneForSession:candidate] == wp;
    }];
}

// The sessions a tmux layout change may reuse for its tiled panes, by tmux pane id. A filtered
// pane's synthetic session is keyed by its live session's pane.
+ (NSDictionary<NSNumber *, PTYSession *> *)tiledSessionsByTmuxPaneFromSessions:(NSArray<PTYSession *> *)sessions
                                                                   floatingPanes:(NSSet<NSNumber *> *)floatingPanes {
    NSMutableDictionary<NSNumber *, PTYSession *> *result = [NSMutableDictionary dictionary];
    for (PTYSession *aSession in sessions) {
        const int pane = [PTYTab tmuxLayoutPaneForSession:aSession];
        if (pane < 0) {
            DLog(@"Not a tmux session, so not reusable by the layout: %@", aSession);
            continue;
        }
        if (![floatingPanes containsObject:@(pane)]) {
            result[@(pane)] = aSession;
        }
    }
    return result;
}

+ (NSArray<PTYSession *> *)sessionsBecomingTmuxFloatsAmong:(NSArray<PTYSession *> *)sessions
                                             floatingPanes:(NSSet<NSNumber *> *)floatingPanes {
    return [sessions filteredArrayUsingBlock:^BOOL(PTYSession *aSession) {
        const int pane = [PTYTab tmuxLayoutPaneForSession:aSession];
        return pane >= 0 && [floatingPanes containsObject:@(pane)];
    }];
}

- (NSArray<NSNumber *> *)tmuxFloatingPanesInParseTree:(NSDictionary *)parseTree {
    NSMutableArray<NSNumber *> *result = [NSMutableArray array];
    for (NSDictionary *leaf in parseTree[kLayoutDictFloatingPanesKey]) {
        [result addObject:@([leaf[kLayoutDictWindowPaneKey] intValue])];
    }
    return result;
}

- (void)collectTiledLeavesInTmuxParseTree:(NSDictionary *)node into:(NSMutableArray<NSDictionary *> *)leaves {
    if (!node) {
        // No visible layout: tmux before 2.2 doesn't send one, and tmux sometimes leaves it
        // empty. A nil node's type reads as 0, which is kLeafLayoutNode.
        return;
    }
    if ([node[kLayoutDictNodeType] intValue] == kLeafLayoutNode) {
        [leaves addObject:node];
        return;
    }
    for (NSDictionary *child in node[kLayoutDictChildrenKey]) {
        [self collectTiledLeavesInTmuxParseTree:child into:leaves];
    }
}

// Where each tiled pane's first cell is, for placing floats over tmux's cells.
- (NSArray<iTermTmuxFloatAnchor *> *)tmuxFloatAnchorsForParseTree:(NSDictionary *)parseTree {
    NSMutableArray<NSDictionary *> *leaves = [NSMutableArray array];
    [self collectTiledLeavesInTmuxParseTree:parseTree into:leaves];
    NSMutableArray<iTermTmuxFloatAnchor *> *anchors = [NSMutableArray array];
    for (NSDictionary *leaf in leaves) {
        const int wp = [leaf[kLayoutDictWindowPaneKey] intValue];
        // A filtered pane's stand-in reads as pane 0, so match by the pane it shows.
        PTYSession *session = [PTYTab sessionShowingTmuxPane:wp amongSessions:[self tiledSessions]];
        if (!session || session.view.window == nil || session.view.isHiddenOrHasHiddenAncestor) {
            continue;
        }
        iTermTmuxFloatAnchor *anchor = [iTermTmuxFloatingPanePlacer anchorForSession:session
                                                                               column:[leaf[kLayoutDictXOffsetKey] intValue]
                                                                                  row:[leaf[kLayoutDictYOffsetKey] intValue]
                                                                              columns:[leaf[kLayoutDictWidthKey] intValue]
                                                                                 rows:[leaf[kLayoutDictHeightKey] intValue]
                                                                            container:_containerView];
        if (anchor) {
            [anchors addObject:anchor];
        }
    }
    return anchors;
}

- (void)placeTmuxFloatingPanes {
    if (!_tmuxFloatParseTree || _floatingPanes.count == 0) {
        return;
    }
    // While zoomed, only the floats in the visible layout show, placed by it.
    NSDictionary *placementTree = _tmuxVisibleFloatParseTree ?: _tmuxFloatParseTree;
    NSSet<NSNumber *> *shown = [NSSet setWithArray:[self tmuxFloatingPanesInParseTree:placementTree]];
    BOOL visibilityChanged = NO;
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        const BOOL hidden = ![shown containsObject:@([PTYTab tmuxLayoutPaneForSession:[self sessionForSessionView:pane.sessionView]])];
        if (pane.isHiddenByTmux != hidden) {
            pane.isHiddenByTmux = hidden;
            visibilityChanged = YES;
        }
    }
    if (visibilityChanged) {
        [self updateFloatingPaneVisibility];
    }
    BOOL bordersChanged = NO;
    // A zoomed float covers the tiled panes' title bars with its own, if they have them.
    const BOOL tiledPanesShowTitles = [[self tiledSessions].firstObject.view showTitle];
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        const int wp = [PTYTab tmuxLayoutPaneForSession:[self sessionForSessionView:pane.sessionView]];
        pane.isZoomedByTmux = (_tmuxZoomedFloatPane && _tmuxZoomedFloatPane.intValue == wp);
        // tmux draws no border around a zoomed float: it fills the window.
        const BOOL borderless = ([tmuxController_ paneIsBorderless:wp] ||
                                 (pane.isZoomedByTmux && !tiledPanesShowTitles));
        if (pane.isBorderless != borderless) {
            pane.isBorderless = borderless;
            bordersChanged = YES;
        }
    }
    if (bordersChanged) {
        [self updatePaneTitles];
    }
    NSArray<iTermTmuxFloatAnchor *> *anchors = [self tmuxFloatAnchorsForParseTree:placementTree];
    for (NSDictionary *leaf in placementTree[kLayoutDictFloatingPanesKey]) {
        const int wp = [leaf[kLayoutDictWindowPaneKey] intValue];
        PTYSession *session = [[self floatingSessions] it_objectPassingTest:^BOOL(PTYSession *candidate, NSUInteger index, BOOL *stop) {
            return [PTYTab tmuxLayoutPaneForSession:candidate] == wp;
        }];
        iTermFloatingPaneView *pane = [self floatingPaneForSession:session];
        if (!pane) {
            continue;
        }
        [iTermTmuxFloatingPanePlacer placeFloatingPane:pane
                                               session:session
                                                column:[leaf[kLayoutDictXOffsetKey] intValue]
                                                   row:[leaf[kLayoutDictYOffsetKey] intValue]
                                               columns:[leaf[kLayoutDictWidthKey] intValue]
                                                  rows:[leaf[kLayoutDictHeightKey] intValue]
                                               anchors:anchors];
        // tmux tabs change title bars without adjusting scroll views (see -updatePaneTitles), and
        // nothing else sizes a float's scroll view.
        [self fitScrollViewOfSession:session];
        [session.textview requestDelegateRedraw];
        [pane updateTitleBarToggle];
    }
}

// The float tmux zoomed, or nil.
- (PTYSession *)tmuxZoomedFloat {
    return _tmuxZoomedFloatPane ? [PTYTab sessionShowingTmuxPane:_tmuxZoomedFloatPane.intValue
                                                    amongSessions:self.floatingSessions] : nil;
}

- (void)tmuxPaneBordersDidChange {
    [self placeTmuxFloatingPanes];
}

// The tiled pane in a zoomed window's visible layout.
- (PTYSession *)tmuxZoomedSessionInVisibleParseTree:(NSDictionary *)visibleParseTree {
    NSMutableArray<NSDictionary *> *leaves = [NSMutableArray array];
    [self collectTiledLeavesInTmuxParseTree:visibleParseTree into:leaves];
    if (leaves.count != 1) {
        return nil;
    }
    const int wp = [leaves.firstObject[kLayoutDictWindowPaneKey] intValue];
    return [[self tiledSessions] it_objectPassingTest:^BOOL(PTYSession *candidate, NSUInteger index, BOOL *stop) {
        return candidate.tmuxPane == wp;
    }];
}

// The tiled session maximizing shows. A float can be active, over the zoomed pane in tmux or after
// activating one in a maximized tab; it is never what gets maximized.
- (PTYSession *)sessionToMaximize {
    return [self sessionToMaximizeWithActiveSession:activeSession_ zoomedSession:_tmuxZoomedSession];
}

- (PTYSession *)sessionToMaximizeWithActiveSession:(PTYSession *)activeSession
                                     zoomedSession:(PTYSession *)zoomedSession {
    if (![self sessionIsFloating:activeSession]) {
        return activeSession;
    }
    return zoomedSession ?: [self mostRecentlyActiveTiledSession];
}

// A session for a float tmux added, from its decorated leaf (with history and state).
- (PTYSession *)newTmuxFloatingSessionForLeaf:(NSDictionary *)leaf tmuxController:(TmuxController *)tmuxController {
    const int wp = [leaf[kLayoutDictWindowPaneKey] intValue];
    Profile *profile = [tmuxController profileForWindow:self.tmuxWindow];
    NSDictionary *arrangement = [PTYSession arrangementFromTmuxParsedLayout:leaf
                                                                   bookmark:profile
                                                             tmuxController:tmuxController
                                                                     window:self.tmuxWindow];
    // Make the view the size of tmux's grid, title bar included. A session made in a view of some
    // other size starts with another grid, and tmux's screen contents loaded into it reflow or
    // scroll into history when it is resized to the right one.
    const NSSize viewSize = [PTYTab _sessionSizeWithCellSize:[PTYTab cellSizeForBookmark:profile]
                                                  dimensions:NSMakeSize([leaf[kLayoutDictWidthKey] intValue],
                                                                        [leaf[kLayoutDictHeightKey] intValue])
                                                  showTitles:YES
                                         showBottomStatusBar:NO
                                                 showToolbar:NO
                                                  rightExtra:[PTYSession desiredRightExtraForProfile:profile session:nil]
                                                  inTerminal:realParentWindow_];
    SessionView *view = [[SessionView alloc] initWithFrame:NSMakeRect(0, 0, viewSize.width, viewSize.height)];
    PTYSession *session = [PTYSession sessionFromArrangement:arrangement
                                                       named:nil
                                                      inView:view
                                                withDelegate:self
                                               forObjectType:iTermPaneObject
                                          partialAttachments:nil
                                                     options:nil];
    if (!session) {
        RLog(@"Could not make a session for tmux float %%%d", wp);
        return nil;
    }
    [self.viewToSessionMap setObject:session forKey:view];
    const NSRect outlineFrame = NSMakeRect(0,
                                           0,
                                           viewSize.width + 2 * [iTermFloatingPaneView outlineWidth],
                                           viewSize.height + 2 * [iTermFloatingPaneView outlineWidth]);
    [self installFloatingSession:session outlineFrame:outlineFrame];
    [tmuxController registerSession:session withPane:wp inWindow:self.tmuxWindow];
    [session setTmuxController:tmuxController];
    [session setScrollBarVisible:[realParentWindow_ scrollbarShouldBeVisible]
                           style:[realParentWindow_ scrollerStyle]];
    return session;
}

// Makes the tab's floats match tmux's: adds floats for new float panes (adopting tiled sessions
// tmux made floating), removes floats tmux closed or tiled, stacks them in tmux's order and puts
// them over tmux's cells.
- (void)reconcileTmuxFloatingPanesAdopting:(NSArray<PTYSession *> *)adopted
                            tmuxController:(TmuxController *)tmuxController {
    NSArray<NSDictionary *> *leaves = _tmuxFloatParseTree[kLayoutDictFloatingPanesKey] ?: @[];
    if (leaves.count == 0 && _floatingPanes.count == 0) {
        return;
    }
    DLog(@"Reconcile tmux floats %@ in %@", [self tmuxFloatingPanesInParseTree:_tmuxFloatParseTree], self);
    NSArray<iTermFloatingPaneView *> *before = [_floatingPanes copy];
    NSMutableArray<iTermFloatingPaneView *> *ordered = [NSMutableArray array];
    for (NSDictionary *leaf in leaves) {
        const int wp = [leaf[kLayoutDictWindowPaneKey] intValue];
        BOOL (^isPane)(PTYSession *, NSUInteger, BOOL *) = ^BOOL(PTYSession *candidate, NSUInteger index, BOOL *stop) {
            return [PTYTab tmuxLayoutPaneForSession:candidate] == wp;
        };
        PTYSession *session = [[self floatingSessions] it_objectPassingTest:isPane];
        if (!session) {
            session = [adopted it_objectPassingTest:isPane];
            if (session) {
                // placeTmuxFloatingPanes below sets its frame.
                [self installFloatingSessionAwaitingPlacement:session];
            }
        }
        if (!session) {
            session = [self newTmuxFloatingSessionForLeaf:leaf tmuxController:tmuxController];
        }
        iTermFloatingPaneView *pane = [self floatingPaneForSession:session];
        if (pane) {
            [ordered addObject:pane];
        }
    }
    for (iTermFloatingPaneView *pane in [_floatingPanes copy]) {
        if ([ordered containsObject:pane]) {
            continue;
        }
        PTYSession *session = [self sessionForSessionView:pane.sessionView];
        DLog(@"tmux closed float %@", session);
        [self removeFloatingPane:pane];
        [session terminate];
    }
    [_floatingPanes setArray:ordered];
    for (iTermFloatingPaneView *pane in ordered) {
        [_containerView addSubview:pane positioned:NSWindowAbove relativeTo:nil];
    }
    [self placeTmuxFloatingPanes];
    if (![self.sessions containsObject:activeSession_] && ordered.lastObject) {
        // A window with only floats, or the active pane was tiled and went away.
        [self setActiveSession:[self sessionForSessionView:ordered.lastObject.sessionView]];
    }
    [self updateFloatingPaneOutlines];
    if (![before isEqualToArray:ordered]) {
        [self updatePaneTitles];
        [self numberOfSessionsDidChange];
        [self floatingPanesDidChange];
    }
}

// The session -activateJuniorSession will make active, or nil if this isn't a user-driven split.
- (PTYSession *)juniorSession {
    if (![self.sessions anyWithBlock:^BOOL(PTYSession *aSession) {
        return aSession.sessionIsSeniorToTmuxSplitPane;
    }]) {
        return nil;
    }
    return [self.sessions it_objectPassingTest:^BOOL(PTYSession *aSession, NSUInteger index, BOOL *stop) {
        return !aSession.sessionIsSeniorToTmuxSplitPane;
    }];
}

// Find a session that is not "senior" to a tmux pane getting split by the user and make it
// active.
- (void)activateJuniorSession {
    DLog(@"activateJuniorSession");
    BOOL haveSenior = NO;
    for (PTYSession *aSession in self.sessions) {
        if (aSession.sessionIsSeniorToTmuxSplitPane) {
            haveSenior = YES;
            DLog(@"Found a senior session");
            break;
        }
    }
    if (!haveSenior) {
        // Just a layout change, not a user-driven split.
        DLog(@"No senior session found");
        return;
    }

    PTYSession *newSession = [self juniorSession];
    if (newSession) {
        DLog(@"Activate junior session");
        [self setActiveSession:newSession];
    }

    // Reset the flag so layout changes in the future because of resizing, dragging a split pane
    // divider, etc. won't change active session.
    for (PTYSession *aSession in self.sessions) {
        aSession.sessionIsSeniorToTmuxSplitPane = NO;
    }
}

- (BOOL)updatedTmuxLayoutRequiresAdjustment {
    if (!_tmuxContainer) {
        DLog(@"Not too large because there is no flexible view");
        return NO;
    }
    if ([iTermAdvancedSettingsModel disableTmuxWindowResizing]) {
        const CGFloat dx = root_.frame.size.width - _containerView.frame.size.width;
        const CGFloat dy = root_.frame.size.height - _containerView.frame.size.height;
        const NSSize cellSize = [PTYTab cellSizeForBookmark:[self.tmuxController profileForWindow:self.tmuxWindow]];
        DLog(@"updatedTmuxLayoutRequiresAdjustment: dx=%@ dy=%@ cellSize=%@ root.frame=%@ flexibleView.frame=%@",
             @(dx), @(dy), NSStringFromSize(cellSize), NSStringFromRect(root_.frame),
             NSStringFromRect(_containerView.frame));
        if (dx > 0 || fabs(dx) >= cellSize.width) {
            DLog(@"updatedTmuxLayoutRequiresAdjustment: YES");
            return YES;
        }
        if (dy > 0 || fabs(dy) >= cellSize.height) {
            DLog(@"updatedTmuxLayoutRequiresAdjustment: YES");
            return YES;
        }

        DLog(@"updatedTmuxLayoutRequiresAdjustment: NO");
        return NO;
    }
    DLog(@"updatedTmuxLayoutRequiresAdjustment: Using too-large check only. root %@ has size %@ vs flexible view %@ with size %@",
         root_, NSStringFromSize(root_.frame.size),
         _containerView, NSStringFromSize(_containerView.frame.size));
    return (root_.frame.size.width > _containerView.frame.size.width ||
            root_.frame.size.height > _containerView.frame.size.height);
}

- (BOOL)hasMaximizedPane {
    return isMaximized_;
}

- (BOOL)areAllSessionsInTabLocked {
    for (PTYSession *session in [self sessions]) {
        if (!session.locked) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)isAnySessionInTabLocked {
    for (PTYSession *session in [self sessions]) {
        if (session.locked) {
            return YES;
        }
    }
    return NO;
}

- (void)lockAllSessionsInTab {
    for (PTYSession *session in [self sessions]) {
        session.locked = YES;
    }
}

- (void)unlockAllSessionsInTab {
    for (PTYSession *session in [self sessions]) {
        session.locked = NO;
    }
}

- (void)maximize {
    RLog(@"maximize %@", self);
    for (PTYSession *session in [self tiledSessions]) {
        session.savedRootRelativeOrigin = [self rootRelativeOriginOfSession:session];
    }

    assert(!savedArrangement_);
    assert(!idMap_);
    assert(!isMaximized_);

    SessionView* temp = [[self sessionToMaximize] view];
    savedSize_ = [temp frame].size;

    idMap_ = [[NSMutableDictionary alloc] init];
    savedArrangement_ = [self arrangementConstructingIdMap:YES contents:NO];

    // Capture the reading order as idMap_ keys now that idMap_ is populated, while
    // still unmaximized so -orderedSessions returns true reading order. See the
    // _orderedSessionIDs declaration for why we anchor on idMap_ keys.
    _orderedSessionIDs = [[self orderedSessions] mapWithBlock:^id(PTYSession *session) {
        return [self idMapKeyForView:session.view];
    }];

    isMaximized_ = YES;

    NSRect oldRootFrame = [root_ frame];
    [root_ removeFromSuperview];

    NSSplitView *newRoot = [[PTYSplitView alloc] init];
    [newRoot setFrame:oldRootFrame];
    [self setRoot:newRoot];

    [temp removeFromSuperview];
    [root_ addSubview:temp];

    NSView *responder = [activeSession_ mainResponder];
    if (responder.window == [root_ window]) {
        [[root_ window] makeFirstResponder:responder];
    }
    [realParentWindow_ invalidateRestorableState];

    if ([self isTmuxTab]) {
        DLog(@"Is a tmux tab");
        // Resize the session (VT100Screen, etc.) to the size of the tmux window.
        VT100GridSize gridSize;
        if (visibleParseTree_) {
            gridSize = VT100GridSizeMake([visibleParseTree_[kLayoutDictWidthKey] intValue],
                                         [visibleParseTree_[kLayoutDictHeightKey] intValue]);
        } else {
            gridSize = VT100GridSizeMake([parseTree_[kLayoutDictWidthKey] intValue],
                                         [parseTree_[kLayoutDictHeightKey] intValue]);
        }
        // These are the root (window) height, but a zoomed pane fills the window
        // and so loses the pane-border-status row like any edge pane (issue 12925).
        if (gridSize.height > 1 &&
            [self.tmuxController paneBorderStatusForWindow:self.tmuxWindow] != iTermTmuxPaneBorderStatusOff) {
            gridSize.height -= 1;
        }
        // The zoomed pane, which isn't the active session when a float over the zoom is active.
        PTYSession *maximized = [self sessionToMaximize];
        [self resizeSession:maximized toSize:gridSize];

        // Resize the scroll view
        [self fitSubviewsToRoot];

        // Resize the SessionView
        [self resizeMaximizedTmuxSessionView:maximized.view toGridSize:gridSize];
    }
}

- (void)resizeMaximizedTmuxSessionView:(SessionView *)sessionView toGridSize:(VT100GridSize)gridSize {
    DLog(@"resize view %@ to grid size %@", sessionView, VT100GridSizeDescription(gridSize));
    const BOOL perPanelTitleBarsEnabled = [iTermPreferences boolForKey:kPreferenceKeyShowPaneTitles];
    // Don't need to check kPreferenceKeyShowPaneTitlesEvenIfOnlyOnePane because this is not
    // contingent on the number of panes. Maximized panes always get a titlebar.
    const BOOL showTitles = perPanelTitleBarsEnabled;
    NSSize size = [PTYTab _sessionSizeWithCellSize:[PTYTab cellSizeForBookmark:[self.tmuxController profileForWindow:self.tmuxWindow]]
                                        dimensions:NSMakeSize(gridSize.width, gridSize.height)
                                        showTitles:showTitles
                               showBottomStatusBar:NO
                                     showToolbar:(sessionView.toolbarReservedHeight > 0)
                                        rightExtra:sessionView.desiredRightExtra
                                        inTerminal:self.realParentWindow];
    NSRect frame = {
        .origin = sessionView.frame.origin,
        .size = size
    };
    sessionView.frame = frame;
}

- (void)unmaximize {
    ITAssertWithMessage(savedArrangement_, @"unmaximize with nil savedArrangement_");
    ITAssertWithMessage(idMap_, @"unmaximize with nil idMap_");
    ITAssertWithMessage(isMaximized_, @"unmaximize while not maximized");

    // A properly maximized tab always has exactly one subview in root_. A
    // different count means some view-hierarchy mutation corrupted the maximize
    // invariant without going through the unmaximize/maximize dance. We do not
    // expect this to happen (see issue 12992 fixes), but if it does, recover by
    // rebuilding from idMap_/savedArrangement_ below rather than crashing.
    // ITCriticalError captures a debug log and prompts the user to send it so the
    // corrupter can be found, while letting the app keep running.
    const NSUInteger rootSubviewCount = [[root_ subviews] count];
    ITCriticalError(rootSubviewCount == 1,
                    @"unmaximize: root_ has %@ subviews, expected 1. idMap_ has %@ entries. %@",
                    @(rootSubviewCount), @(idMap_.count), self);
    if (rootSubviewCount == 1) {
        // Pull the formerly maximized sessionview out of the old root.
        SessionView* formerlyMaximizedSessionView = [[root_ subviews] objectAtIndex:0];

        // I'm not convinced this is necessary but I'm afraid to remove it. idMap_ should hold refs to all SessionViews that matter.
        [formerlyMaximizedSessionView removeFromSuperview];
        [formerlyMaximizedSessionView setFrameSize:savedSize_];
    } else {
        // Detach whatever root_ currently holds so nothing is double-parented
        // when the rebuilt tree re-adds views from idMap_.
        for (NSView *subview in [[root_ subviews] copy]) {
            [subview removeFromSuperview];
        }
    }

    // Build a tree with splitters and SessionViews/PTYSessions from idMap.
    NSSplitView *newRoot = [PTYTab _recursiveRestoreSplitters:[savedArrangement_ objectForKey:TAB_ARRANGEMENT_ROOT]
                                                    fromIdMap:idMap_
                                                   sessionMap:nil
                                              revivedSessions:nil];
    [PTYTab _recursiveSetDelegateIn:newRoot to:self];

    // The container tracked window resizes while maximized, but the restored tree has its
    // pre-maximize size and -setRoot: shrinks or grows the container to match. Put the
    // container back to its current size so the panes fill the tab. Issue 13161.
    const NSSize containerSize = _containerView.frame.size;
    const BOOL shouldRestoreContainerSize = (!_tmuxContainer &&
                                             _containerView.superview != nil &&
                                             containerSize.width > 0 &&
                                             containerSize.height > 0);

    // Create a tab.
    [self setRoot:newRoot];
    if (shouldRestoreContainerSize) {
        DLog(@"unmaximize: restore container size %@ (restored root was %@)",
             NSStringFromSize(containerSize), NSStringFromSize(newRoot.frame.size));
        [self setNativeRootFrameSize:containerSize];
    }

    idMap_ = nil;
    savedArrangement_ = nil;
    _orderedSessionIDs = nil;
    isMaximized_ = NO;

    [[root_ window] makeFirstResponder:[activeSession_ mainResponder]];
    [realParentWindow_ invalidateRestorableState];

    for (SessionView *sessionView in self.tiledSessionViews) {
        // I don't know why, but this doesn't get called automatically and so focus follows mouse
        // breaks. Issue 4810.
        [sessionView updateTrackingAreas];
    }
}

- (iTermPromptOnCloseReason *)promptOnCloseReason {
    iTermPromptOnCloseReason *reason = [iTermPromptOnCloseReason noReason];
    for (PTYSession *aSession in [self sessions]) {
        [reason addReason:[aSession promptOnCloseReason]];
    }
    return reason;
}

- (BOOL)canMoveCurrentSessionDividerBy:(int)direction horizontally:(BOOL)horizontally {
    iTermFloatingPaneView *floatingPane = [self floatingPaneForSession:self.activeSession];
    if (floatingPane) {
        // The Move Divider commands resize a float by one cell, when it can be resized.
        return [self floatingPaneCanResize:floatingPane];
    }
    SessionView *view = [[self activeSession] view];
    PTYSplitView *split = (PTYSplitView *)[view superview];
    if (horizontally) {
        if ([split isVertical]) {
            return [self canMoveView:view inSplit:split horizontally:YES by:direction];
        } else {
            return [self canMoveView:split inSplit:[split superview] horizontally:YES by:direction];
        }
    } else {
        if ([split isVertical]) {
            return [self canMoveView:split inSplit:[split superview] horizontally:NO by:direction];
        } else {
            return [self canMoveView:view inSplit:split horizontally:NO by:direction];
        }
    }
}

- (void)moveCurrentSessionDividerBy:(int)direction horizontally:(BOOL)horizontally {
    iTermFloatingPaneView *floatingPane = [self floatingPaneForSession:self.activeSession];
    if (floatingPane) {
        if (![self floatingPaneCanResize:floatingPane]) {
            return;
        }
        if (self.isTmuxTab) {
            [self.tmuxController resizeFloatingPane:self.activeSession.tmuxPane
                                      moveByColumns:0
                                               rows:0
                                   growingByColumns:horizontally ? direction : 0
                                               rows:horizontally ? 0 : direction];
            return;
        }
        // A float has no divider. Right and left change its width, down and up its height.
        [iTermFloatingPaneLayout resizeFloatingPane:floatingPane
                                            session:self.activeSession
                                            columns:horizontally ? direction : 0
                                               rows:horizontally ? 0 : direction];
        return;
    }
    SessionView *view = [[self activeSession] view];
    PTYSplitView *split = (PTYSplitView *)[view superview];
    // Either adjust the superview of the active session's view or the
    // superview of the superview of the current session's view. If you're
    // trying to resize horizontally and the active view is inside a split view
    // with horizontal dividers, for example, the split view that needs to
    // change is actually the view's grandparent.
    if (horizontally) {
        if ([split isVertical]) {
            [self moveView:view inSplit:split horizontally:YES by:direction];
        } else {
            [self moveView:split inSplit:[split superview] horizontally:YES by:direction];
        }
    } else {
        if ([split isVertical]) {
            [self moveView:split inSplit:[split superview] horizontally:NO by:direction];
        } else {
            [self moveView:view inSplit:split horizontally:NO by:direction];
        }
    }
}

// This computes what to do and returns a block that actually does it. But if
// it's not allowed, then it returns null. This combines the "can move" with
// the "move" into a single function.
- (void (^)(void))blockToMoveView:(NSView *)view
                          inSplit:(NSView *)possibleSplit
                     horizontally:(BOOL)horizontally
                               by:(int)direction {
    if (![possibleSplit isKindOfClass:[PTYSplitView class]] ||
        possibleSplit.subviews.count == 1) {
        return NULL;
    }

    // Compute the index of the passed-in view and divider that are affected.
    PTYSplitView *split = (PTYSplitView *)possibleSplit;
    assert(([split isVertical] && horizontally) ||
           (![split isVertical] && !horizontally));
    NSUInteger subviewIndex = [[split subviews] indexOfObject:view];
    if (subviewIndex == NSNotFound) {
        return NULL;
    }
    NSArray *subviews = [split subviews];
    const NSInteger numSubviews = [subviews count];
    NSInteger splitterIndex;
    if (subviewIndex + 1 == numSubviews) {
        splitterIndex = numSubviews - 2;
    } else {
        splitterIndex = subviewIndex;
    }

    const CGFloat step = [self stepForMovementOfDividerIndex:splitterIndex ofSplitView:split];

    // Compute the new frames for the subview before and after the divider.
    // No other subviews are affected.
    NSSize movement = NSMakeSize(horizontally ? direction * step : 0,
                                 horizontally ? 0 : direction * step);

    NSView *before = subviews[splitterIndex];
    NSRect beforeFrame = before.frame;
    beforeFrame.size.width += movement.width;
    beforeFrame.size.height += movement.height;

    // See if any constraint would be violated.
    const CGFloat proposed = horizontally ? NSMaxX(beforeFrame) : NSMaxY(beforeFrame);

    if (direction > 0) {
        const CGFloat proposedMinusDivider = proposed - split.dividerThickness;
        const CGFloat constraint = [self splitView:split
                            constrainMaxCoordinate:proposedMinusDivider
                                       ofSubviewAt:splitterIndex];
        if (constraint < proposed) {
            return NULL;
        }

    } else {
        const CGFloat constraint = [self splitView:split
                            constrainMinCoordinate:proposed
                                       ofSubviewAt:splitterIndex];
        if (constraint > proposed) {
            return NULL;
        }
    }

    // It would be ok to move the divider. Return a block that updates views' frames.
    void (^block)(void) = ^void() {
        [self splitView:split draggingWillBeginOfSplit:splitterIndex];
        [split setPosition:proposed ofDividerAtIndex:splitterIndex];
        [self splitView:split draggingDidEndOfSplit:splitterIndex pixels:movement];
        [split adjustSubviews];
        [split setNeedsDisplay:YES];
    };
    return [block copy];
}

- (void)moveView:(NSView *)view
         inSplit:(NSView *)possibleSplit
    horizontally:(BOOL)horizontally
              by:(int)direction {
    void (^block)(void) = [self blockToMoveView:view
                                        inSplit:possibleSplit
                                   horizontally:horizontally
                                             by:direction];
    if (block) {
        block();
    }
}

- (BOOL)canMoveView:(NSView *)view
            inSplit:(NSView *)possibleSplit
       horizontally:(BOOL)horizontally
                 by:(int)direction {
    void (^block)(void) = [self blockToMoveView:view
                                        inSplit:possibleSplit
                                   horizontally:horizontally
                                             by:direction];
    return block != nil;
}

- (void)swapSession:(PTYSession *)existing withBuriedSession:(PTYSession *)buried {
    RLog(@"swapSession:%@ withBuriedSession:%@", existing, buried);
    if (((PTYTab *)existing.delegate)->lockedSession_) {
        DLog(@"Existing or both is locked");
        return;
    }
    if (existing.isTmuxClient || buried.isTmuxClient) {
        DLog(@"tmux");
        return;
    }
    const BOOL wasMaximized = isMaximized_;
    if (isMaximized_) {
        // While maximized, root_ contains only the maximized session
        // and idMap_ holds the original layout's SessionViews
        // disconnected from any view hierarchy. -[self sessions]
        // returns idMap_'s sessions, so a peer swap could pick an
        // `existing` whose view's superview is a stash splitter (or
        // nil), not root_. Mutating that splitter corrupts the
        // saved layout and leaves root_ in a state that fails
        // -unmaximize's "1 subview" invariant later, including
        // during quit teardown. Restore the split layout first; the
        // swap then operates on the live tree.
        DLog(@"Unmaximize before peer swap");
        [self unmaximize];
    }
    [buried disinter];
    PTYSplitView *splitView = (PTYSplitView *)existing.view.superview;
    const NSUInteger index = [splitView.subviews indexOfObject:existing.view];
    buried.view.frame = existing.view.frame;
    [existing.view removeFromSuperview];
    [splitView it_insertSubview:buried.view atIndex:index];
    buried.delegate = self;
    // When maximized, idMap_ and viewToSessionMap still resolve the swapped-out
    // peer's view to the (now buried) existing session. -[self sessions]
    // iterates idMap_ in maximized mode, so without remapping, updatePaneTitles
    // never reaches buried to refresh its toolbar items, and unmaximize would
    // restore existing.view in the active slot instead of buried.view.
    if (isMaximized_) {
        for (NSNumber *key in idMap_) {
            if (idMap_[key] == existing.view) {
                idMap_[key] = buried.view;
                [buried.view setSavedSize:existing.view.savedSize];
                break;
            }
        }
        [self.viewToSessionMap removeObjectForKey:existing.view];
    }
    [self activateSwappedInSession:buried];
    [splitView adjustSubviews];
    [self updatePaneTitles];
    for (PTYSession *session in self.sessions) {
        [self fitSessionToCurrentViewSize:session];
    }
    [self.viewToSessionMap setObject:buried forKey:buried.view];
    [buried didMoveSession];
    [self updateSessionOrdinals];

    // Count-preserving membership change (see swapSession:withSession:): recompute
    // so the buried session's status replaces the one that just left the tab.
    [self updateAggregatedTabStatus];

    [[iTermBuriedSessions sharedInstance] swapSession:existing withBuriedSession:buried];

    if (wasMaximized) {
        // Re-maximize so the peer swap is transparent: -maximize uses
        // activeSession_ as its target, which is now the just-swapped-in
        // peer, so the user keeps their maximized layout with the new
        // peer in the maximized slot.
        DLog(@"Re-maximize after peer swap");
        [self maximize];
    }
}

- (void)swapSession:(PTYSession *)session1 withSession:(PTYSession *)session2 {
    RLog(@"swapSession:%@ withSession:%@", session1, session2);
    assert(session1.delegate == self);
    if (isMaximized_) {
        [self unmaximize];
    }
    if (session2.delegate.hasMaximizedPane) {
        [session2.delegate unmaximize];
    }

    if (((PTYTab *)session1.delegate)->lockedSession_ || ((PTYTab *)session2.delegate)->lockedSession_) {
        DLog(@"One or both is locked");
        return;
    }
    // Each takes the other's place, so a float and a tiled pane exchange roles. A workgroup member
    // must not become a float.
    if (([session1.delegate sessionIsFloating:session1] && session2.workgroupInstance) ||
        ([session2.delegate sessionIsFloating:session2] && session1.workgroupInstance)) {
        DLog(@"Refusing a swap that would make a workgroup member float");
        return;
    }
    if (session1.isTmuxClient &&
        session2.isTmuxClient &&
        session1.tmuxController == session2.tmuxController) {
        DLog(@"Use tmux to swap");
        [session1.tmuxController swapPane:session1.tmuxPane withPane:session2.tmuxPane];
        return;
    }
    if ([session1 isTmuxClient] ||
        [session2 isTmuxClient] ||
        [session1 isTmuxGateway] ||
        [session2 isTmuxGateway]) {
        return;
    }

    RLog(@"Before swap, %@ has superview %@ and %@ has superview %@",
         session1.view, session1.view.superview,
         session2.view, session2.view.superview);

    PTYTab *session1Tab = (PTYTab *)session1.delegate;
    PTYTab *session2Tab = (PTYTab *)session2.delegate;

    PTYSplitView *session1Superview = (PTYSplitView *)session1.view.superview;
    NSUInteger session1Index = [[session1Superview subviews] indexOfObject:session1.view];
    PTYSplitView *session2Superview = (PTYSplitView *)session2.view.superview;
    NSUInteger session2Index = [[session2Superview subviews] indexOfObject:session2.view];

    // A float keeps its frame for whichever session it ends up holding.
    iTermFloatingPaneView *float1 = [session1Tab floatingPaneForSession:session1];
    iTermFloatingPaneView *float2 = [session2Tab floatingPaneForSession:session2];
    const NSRect float1Frame = float1.outlineFrame;
    const NSRect float2Frame = float2.outlineFrame;

    // Each split view gets its own delegate back afterward. A float's has none; giving it the tab
    // would make the tab refit the float to a stale grid on every resize.
    id<PTYSplitViewDelegate> session1SuperviewDelegate = session1Superview.delegate;
    id<PTYSplitViewDelegate> session2SuperviewDelegate = session2Superview.delegate;
    session1Superview.delegate = nil;
    session2Superview.delegate = nil;
    if (session1Superview == session2Superview) {
        [session1Superview swapSubview:session1.view withSubview:session2.view];
    } else {
        [session1.view removeFromSuperview];
        [session2.view removeFromSuperview];
        NSRect temp = session1.view.frame;
        session1.view.frame = session2.view.frame;
        session2.view.frame = temp;
        [session1Superview it_insertSubview:session2.view atIndex:session1Index];
        [session2Superview it_insertSubview:session1.view atIndex:session2Index];
    }
    session1Superview.delegate = session1SuperviewDelegate;
    session2Superview.delegate = session2SuperviewDelegate;

    session1.delegate = session2Tab;
    session2.delegate = session1Tab;

    // Update the sessions maps before anything below asks a tab for its sessions. -sessions
    // finds them through this map, so until it is updated each tab skips the session it just
    // received and, for example, leaves its pane title bar as it was in the other tab.
    [session1Tab.viewToSessionMap removeObjectForKey:session1.view];
    [session2Tab.viewToSessionMap removeObjectForKey:session2.view];

    [session1Tab.viewToSessionMap setObject:session2 forKey:session2.view];
    [session2Tab.viewToSessionMap setObject:session1 forKey:session1.view];

    [session1Tab activateSwappedInSession:session2];
    [session2Tab activateSwappedInSession:session1];

    [session1Superview adjustSubviews];
    [session2Superview adjustSubviews];

    [session1Tab updatePaneTitles];
    [session2Tab updatePaneTitles];

    for (PTYTab *aTab in @[ session1Tab, session2Tab ]) {
          for (PTYSession *aSession in aTab.sessions) {
              [aTab fitSessionToCurrentViewSize:aSession];
          }
    }

    [session1Tab fitSessionToCurrentViewSize:session1];
    [session2Tab fitSessionToCurrentViewSize:session2];

    DLog(@"After swap, %@ has superview %@ and %@ has superview %@",
         session1.view, session1.view.superview,
         session2.view, session2.view.superview);

    if (float1) {
        [iTermFloatingPaneLayout fitFloatingPane:float1 session:session2 toOutlineFrame:float1Frame];
    }
    if (float2) {
        [iTermFloatingPaneLayout fitFloatingPane:float2 session:session1 toOutlineFrame:float2Frame];
    }

    [session1 didMoveSession];
    [session2 didMoveSession];

    [session1Tab updateSessionOrdinals];
    [session2Tab updateSessionOrdinals];

    // A swap changes which sessions belong to each tab without changing either
    // tab's session count, so numberOfSessionsDidChange (where the aggregated
    // status is normally recomputed) isn't called. Recompute on both tabs so a
    // swapped session's status (e.g. "waiting") follows it to its new tab
    // instead of being stranded on the old one.
    [session1Tab updateAggregatedTabStatus];
    [session2Tab updateAggregatedTabStatus];
}

- (void)_recursivePopulateSplitTreeNode:(ITMSplitTreeNode *)node
                                   from:(NSSplitView *)splitview {
    node.vertical = splitview.isVertical;

    for (__kindof NSView *view in splitview.subviews) {
        if ([view isKindOfClass:[NSSplitView class]]) {
            ITMSplitTreeNode *child = [[ITMSplitTreeNode alloc] init];
            ITMSplitTreeNode_SplitTreeLink *link = [[ITMSplitTreeNode_SplitTreeLink alloc] init];
            link.node = child;
            [node.linksArray addObject:link];
            [self _recursivePopulateSplitTreeNode:child from:view];
        } else if ([view isKindOfClass:[SessionView class]]) {
            ITMSplitTreeNode_SplitTreeLink *link = [[ITMSplitTreeNode_SplitTreeLink alloc] init];
            PTYSession *session = [self sessionForSessionView:view];
            link.session.uniqueIdentifier = session.guid;
            link.session.frame.origin.x = view.frame.origin.x;
            link.session.frame.origin.y = view.frame.origin.y;
            link.session.frame.size.width = view.frame.size.width;
            link.session.frame.size.height = view.frame.size.height;

            link.session.gridSize.width = session.screen.width;
            link.session.gridSize.height = session.screen.height;

            link.session.title = session.name;
            
            [node.linksArray addObject:link];
        }
    }
}

- (ITMSplitTreeNode *)rootSplitTreeNode {
    ITMSplitTreeNode *root = [[ITMSplitTreeNode alloc] init];
    [self _recursivePopulateSplitTreeNode:root from:root_];
    return root;
}

- (NSArray<ITMFloatingPane *> *)floatingPaneMessages {
    NSMutableArray<ITMFloatingPane *> *result = [NSMutableArray array];
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        PTYSession *session = [self sessionForSessionView:pane.sessionView];
        if (!session) {
            continue;
        }
        ITMFloatingPane *message = [[ITMFloatingPane alloc] init];
        message.session.uniqueIdentifier = session.guid;
        const NSRect frame = [iTermFloatingPaneLayout visualOutlineFrameOfFloatingPane:pane];
        message.session.frame.origin.x = frame.origin.x;
        message.session.frame.origin.y = frame.origin.y;
        message.session.frame.size.width = frame.size.width;
        message.session.frame.size.height = frame.size.height;
        message.session.gridSize.width = session.screen.width;
        message.session.gridSize.height = session.screen.height;
        message.session.title = session.name;
        [result addObject:message];
    }
    return result;
}

- (void)updateTabTitle {
    NSString *sessionName = [self.activeSession.variablesScope valueForVariableName:iTermVariableKeySessionPresentationName];
    [self updateTabTitleForCurrentSessionName:sessionName];
}

- (iTermVariableScope<iTermTabScope> *)variablesScope {
    if (!_variablesScope) {
        _variablesScope = [iTermVariableScope newTabScopeWithVariables:_variables];
    }
    return _variablesScope;
}

- (id)valueForVariable:(NSString *)name {
    return [self.variablesScope valueForVariableName:name];
}

- (NSString *)tmuxPerTabSetting {
    NSString *format = self.variablesScope.tabTitleOverrideFormat;
    if (format == nil) {
        return nil;
    }
    // key=value&key=value&...
    // Semicolon is reserved. Don't use it.
    // Leave out the marker because older versions would show it. -setPerTabSettings: puts it back.
    NSString *unmarkedFormat = [iTermExpressionParser interpolatedStringByRemovingNoFunctionCallsMarker:format];
    return [NSString stringWithFormat:@"%@=%@", @"t", [unmarkedFormat base64EncodedWithEncoding:NSUTF8StringEncoding]];
}

- (void)setPerTabSettings:(NSString *)setting {
    DLog(@"SET per-tab settings %@ for %@", setting, self);
    NSArray<NSString *> *parts = [setting componentsSeparatedByString:@"&"];
    for (NSString *part in parts) {
        iTermTuple<NSString *, NSString *> *kvp = [part it_stringBySplittingOnFirstSubstring:@"="];
        if (!kvp) {
            continue;
        }
        if ([kvp.firstObject isEqualToString:@"t"]) {
            // t=[base64-encoded title override format]
            //
            // The host running tmux controls this, so it must not be able to call functions. If it
            // is the same as the current format, keep the current one. Then a title that the user
            // gave this tab can still call functions after it makes a round trip through tmux.
            NSString *untrustedTitle = [kvp.secondObject stringByBase64DecodingStringWithEncoding:NSUTF8StringEncoding];
            NSString *titleOverride = [iTermExpressionParser interpolatedStringByDisablingFunctionCalls:untrustedTitle];
            if (titleOverride.length > 0) {
                NSString *currentTitle = [iTermExpressionParser interpolatedStringByDisablingFunctionCalls:self.variablesScope.tabTitleOverrideFormat];
                if (![NSObject object:titleOverride isEqualToObject:currentTitle]) {
                    RLog(@"%@: tmux per-tab settings change tab title override format from %@ to %@",
                         self, RLogRedact(self.variablesScope.tabTitleOverrideFormat, @"[title]"), RLogRedact(titleOverride, @"[title]"));
                    self.variablesScope.tabTitleOverrideFormat = titleOverride;
                }
            }
        }
    }
}

- (void)setPinned:(BOOL)pinned {
    if (_pinned == pinned) {
        return;
    }
    _pinned = pinned;
    [_delegate tab:self didChangePinnedState:pinned];
    [realParentWindow_ invalidateRestorableState];
}

- (BOOL)isPinned {
    return _pinned;
}

#pragma mark - Tab group nesting

- (NSString *)nestedTabGroupParentID {
    if (self.tabGroupID.length == 0 || self.tabGroupParentID.length == 0) {
        return nil;
    }
    return self.tabGroupParentID;
}

- (NSString *)tabGroupTopLevelID {
    return self.nestedTabGroupParentID ?: self.tabGroupID;
}

- (BOOL)isInTabGroup:(NSString *)groupID {
    if (groupID.length == 0) {
        return NO;
    }
    return [self.tabGroupID isEqualToString:groupID] || [self.tabGroupParentID isEqualToString:groupID];
}

- (BOOL)tabGroupHidden {
    if (self.tabGroupID.length == 0) {
        return NO;
    }
    return self.tabGroupCollapsed || (self.tabGroupParentID.length > 0 && self.tabGroupParentCollapsed);
}

- (BOOL)isParentTabGroup:(NSString *)groupID {
    return groupID.length > 0 && [self.tabGroupParentID isEqualToString:groupID];
}

- (NSString *)nameOfTabGroup:(NSString *)groupID {
    if ([self isParentTabGroup:groupID]) {
        return self.tabGroupParentName;
    }
    return [self.tabGroupID isEqualToString:groupID] ? self.tabGroupName : nil;
}

- (NSColor *)colorOfTabGroup:(NSString *)groupID {
    if ([self isParentTabGroup:groupID]) {
        return self.tabGroupParentColor;
    }
    return [self.tabGroupID isEqualToString:groupID] ? self.tabGroupColor : nil;
}

- (BOOL)isTabGroupCollapsed:(NSString *)groupID {
    if ([self isParentTabGroup:groupID]) {
        return self.tabGroupParentCollapsed;
    }
    return [self.tabGroupID isEqualToString:groupID] && self.tabGroupCollapsed;
}

- (void)setName:(NSString *)name ofTabGroup:(NSString *)groupID {
    if ([self isParentTabGroup:groupID]) {
        self.tabGroupParentName = name;
    } else if ([self.tabGroupID isEqualToString:groupID]) {
        self.tabGroupName = name;
    }
}

- (void)setColor:(NSColor *)color ofTabGroup:(NSString *)groupID {
    if ([self isParentTabGroup:groupID]) {
        self.tabGroupParentColor = color;
    } else if ([self.tabGroupID isEqualToString:groupID]) {
        self.tabGroupColor = color;
    }
}

- (void)setCollapsed:(BOOL)collapsed ofTabGroup:(NSString *)groupID {
    if ([self isParentTabGroup:groupID]) {
        self.tabGroupParentCollapsed = collapsed;
    } else if ([self.tabGroupID isEqualToString:groupID]) {
        self.tabGroupCollapsed = collapsed;
    }
}

- (void)clearTabGroupParent {
    self.tabGroupParentID = nil;
    self.tabGroupParentName = nil;
    self.tabGroupParentColor = nil;
    self.tabGroupParentCollapsed = NO;
}

- (void)setTitleOverride:(NSString *)titleOverride {
    NSString *const sanitized = titleOverride.length ? titleOverride : nil;
    RLog(@"%@: setTitleOverride changes tab title override format from %@ to %@",
         self, RLogRedact(self.variablesScope.tabTitleOverrideFormat, @"[title]"), RLogRedact(sanitized, @"[title]"));
    self.variablesScope.tabTitleOverrideFormat = sanitized;
    if (self.tmuxTab) {
        if (titleOverride) {
            // The window's name is literal, so leave out the marker. The format is saved separately.
            NSString *windowName = [iTermExpressionParser interpolatedStringByRemovingNoFunctionCallsMarker:titleOverride];
            [self.tmuxController setWindowTitleOverride:windowName
                                                 window:self.tmuxWindow];
        }
    }
}

- (void)applyProfileCustomTabTitleForNewTmuxWindow:(NSString *)template {
    if (template.length == 0) {
        return;
    }
    // The profile’s custom tab title is an interpolated-string template. Evaluate
    // it up front against this tab’s scope so that -setTitleOverride:, which for a
    // tmux tab renames the tmux window (a change shared with every attached
    // client), gets a concrete value like the session name rather than the literal
    // template text (e.g. “\(session.name)”). A zero timeout completes
    // synchronously and makes no RPCs. Ignore an empty result so we never rename
    // the tmux window to a blank name.
    iTermExpressionEvaluator *evaluator =
        [[iTermExpressionEvaluator alloc] initWithInterpolatedString:template
                                                              scope:self.variablesScope];
    [evaluator evaluateWithTimeout:0
                sideEffectsAllowed:NO
                        completion:^(iTermExpressionEvaluator *evaluator) {
        NSString *evaluated = [NSString castFrom:evaluator.value];
        if (evaluated.length > 0) {
            RLog(@"%@: applying profile custom tab title to new tmux window", self);
            // This is the final value, so do not evaluate it again. It could contain text that came
            // from the terminal.
            self.variablesScope.tabTitleOverrideFormat = [evaluated stringByEscapingForInterpolatedString];
            if (self.tmuxTab) {
                [self.tmuxController setWindowTitleOverride:evaluated
                                                     window:self.tmuxWindow];
            }
        }
    }];
}

- (void)updateTitleOverrideFromFormatVariable {
    [self updateTabTitle];
    for (PTYSession *session in self.sessions) {
        if ([session checkForCyclesInSwiftyStrings]) {
            _tabTitleOverrideSwiftyString.swiftyString = NSLocalizedStringWithDefaultValue(@"PTYTab.CycleDetected", nil, [NSBundle mainBundle], @"[Cycle detected]", @"Placeholder tab title shown when a cycle is detected in the title format");
        }
    }
}

- (NSString *)titleOverride {
    return _tabTitleOverrideSwiftyString.swiftyString;
}

- (NSString *)title {
    return self.variablesScope.title;
}

#pragma mark NSSplitView delegate methods

- (void)splitViewDidChangeSubviews:(PTYSplitView *)splitView {
    for (PTYSession *session in self.sessions) {
        // Pane number may have changed for all sessions by adding or removing a split pane anywhere.
        [session didMoveSession];
    }
}

- (void)splitView:(PTYSplitView *)splitView draggingWillBeginOfSplit:(int)splitterIndex {
    RLog(@"%@: draggingWillBeginOfSplit:%@", self, @(splitterIndex));
    _numberOfSplitViewDragsInProgress++;
    DLog(@"%@ split drags in progress", @(_numberOfSplitViewDragsInProgress));
    if (![self isTmuxTab]) {
        // Don't care for non-tmux tabs.
        return;
    }
    // Dragging looks a lot better if we turn on resizing subviews temporarily.
    _isDraggingSplitInTmuxTab = YES;
    [tmuxController_.gateway pauseTokenExecution];
    [self updateUseMetal];
}

- (NSArray<PTYSession *> *)sessionsUnderView:(NSView *)parent {
    if ([parent isKindOfClass:[SessionView class]]) {
        SessionView *sessionView = (SessionView *)parent;
        return @[ [self sessionForSessionView:sessionView] ];
    }
    if ([parent isKindOfClass:[PTYSplitView class]]) {
        PTYSplitView *splitView = (PTYSplitView *)parent;
        return [splitView.subviews flatMapWithBlock:^NSArray *(__kindof NSView *child) {
            return [self sessionsUnderView:child];
        }];
    }
    // You shouldn't get here.
    return @[];
}

- (NSArray<PTYSession *> *)sessionsAdjacentToSplitter:(int)splitterIndex
                                                   of:(PTYSplitView *)splitView {
    if (splitterIndex < 0 || splitterIndex >= splitView.subviews.count) {
        return @[];
    }
    NSArray<PTYSession *> *before = [self sessionsUnderView:splitView.subviews[splitterIndex]];
    if (splitterIndex + 1 >= splitView.subviews.count) {
        return before;
    }
    NSArray<PTYSession *> *after = [self sessionsUnderView:splitView.subviews[splitterIndex + 1]];
    return [before arrayByAddingObjectsFromArray:after];
}

// Returns a leaf session view under |view| for which the nearest enclosing split that has the
// given orientation is the one that contains |view|, or nil if every leaf is under another split
// of that orientation. Used to choose the pane that tmux's resize-pane should be sent to so that
// it moves the divider the user dragged and not an inner one.
+ (SessionView *)tmuxResizeTargetInView:(NSView *)view sameOrientationAs:(BOOL)isVertical {
    if ([view isKindOfClass:[SessionView class]]) {
        return (SessionView *)view;
    }
    if (![view isKindOfClass:[NSSplitView class]]) {
        return nil;
    }
    NSSplitView *split = (NSSplitView *)view;
    if (split.isVertical == isVertical) {
        return nil;
    }
    for (NSView *child in split.subviews) {
        SessionView *candidate = [self tmuxResizeTargetInView:child sameOrientationAs:isVertical];
        if (candidate) {
            return candidate;
        }
    }
    return nil;
}

// How many cells each pane under |view| shows across the dividers of a split with the given
// orientation, with the fraction kept. This inverts +_sessionSizeWithCellSize:... the way
// -sessionSizeForViewSize: does, but without rounding down.
- (NSDictionary<NSNumber *, NSNumber *> *)tmuxExtentsOfPanesUnderView:(NSView *)view
                                                            vertical:(BOOL)isVertical
                                                            cellSize:(NSSize)cellSize {
    NSMutableDictionary<NSNumber *, NSNumber *> *result = [NSMutableDictionary dictionary];
    for (PTYSession *session in [self sessionsUnderView:view]) {
        const NSSize contentSize = [session.view maximumPossibleScrollViewContentSize];
        const double extent = (isVertical ?
                               (contentSize.width - [iTermPreferences sideMargins] * 2) / cellSize.width :
                               (contentSize.height - [iTermPreferences topBottomMargins] * 2) / cellSize.height);
        result[@(session.tmuxPane)] = @(extent);
    }
    return result;
}

// Returns a layout for select-layout that matches what the window shows after a divider drag, or
// nil if there isn't one.
- (NSString *)tmuxLayoutAfterDraggingSplitter:(int)splitterIndex
                                  ofSplitView:(PTYSplitView *)splitView
                                     cellSize:(NSSize)cellSize {
    // The layout is absolute and made from the last one tmux reported. While a resize or another
    // moved divider is waiting on tmux, that layout is out of date and sending it would undo them.
    if (!_tmuxFloatParseTree || isMaximized_ || tmuxController_.hasOutstandingWindowResize) {
        return nil;
    }
    NSArray<NSNumber *> *panes = [[self sessionsUnderView:splitView] mapWithBlock:^id(PTYSession *session) {
        return @(session.tmuxPane);
    }];
    return [iTermTmuxDividerMover layoutStringForParseTree:_tmuxFloatParseTree
                                             movingDivider:splitterIndex
                                          ofSplitWithPanes:panes
                                          verticalDividers:splitView.isVertical
                                           measuredExtents:[self tmuxExtentsOfPanesUnderView:splitView
                                                                                    vertical:splitView.isVertical
                                                                                    cellSize:cellSize]
                                          paneBorderStatus:[self.tmuxController paneBorderStatusForWindow:self.tmuxWindow]];
}

- (void)splitView:(PTYSplitView *)splitView
  draggingDidEndOfSplit:(int)splitterIndex
           pixels:(NSSize)pxMoved {
    RLog(@"%@: draggingDidEndOfSplit:%@", self, @(splitterIndex));
    _numberOfSplitViewDragsInProgress--;
    DLog(@"%@ split drags in progress", @(_numberOfSplitViewDragsInProgress));
    [self closeSessionsWaitingForDragToEnd];
    for (PTYSession *session in [self sessionsAdjacentToSplitter:splitterIndex of:splitView]) {
        DLog(@"session did resize: %@", session);
        [[NSNotificationCenter defaultCenter] postNotificationName:PTYSessionDidResizeNotification object:session];
    }
    if (![self isTmuxTab]) {
        // Don't care for non-tmux tabs.
        return;
    }
    _isDraggingSplitInTmuxTab = NO;
    [tmuxController_.gateway unpauseTokenExecution];
    [self updateUseMetal];
    // Find a session view adjacent to the moved splitter.
    NSArray *subviews = [splitView subviews];
    NSView *theView = [subviews uncheckedObjectAtIndex:splitterIndex];  // the view left of or above the dragged splitter.
    if (theView) {
        const NSSize cellSize = [PTYTab cellSizeForBookmark:[self.tmuxController profileForWindow:self.tmuxWindow]];
        // Sending the whole layout makes tmux show exactly what the drag previewed, including how
        // nested splits beside the divider shared the change.
        NSString *layout = [self tmuxLayoutAfterDraggingSplitter:splitterIndex
                                                     ofSplitView:splitView
                                                        cellSize:cellSize];
        if (layout) {
            DLog(@"Selecting layout %@ after dragging splitter %d", layout, splitterIndex);
            [tmuxController_ setLayoutInWindow:self.tmuxWindow toLayoutWithMovedDivider:layout];
            [self updateUseMetal];
            return;
        }

        // Otherwise fall back to resize-pane. It moves the divider that belongs to the nearest
        // enclosing split *in the same direction* as seen from the pane it is sent to. Picking the
        // first leaf of the subview is wrong when that leaf sits inside a nested split of the same
        // direction (for example three columns where the first column is itself divided into
        // left/right panes): tmux then moves the inner divider and the dragged one snaps back.
        // Only a pane that is not under another split of the dragged splitter's direction is
        // addressed by the divider the user dragged.
        SessionView *sessionView = [PTYTab tmuxResizeTargetInView:theView
                                                sameOrientationAs:[splitView isVertical]];
        if (!sessionView && splitterIndex + 1 == (int)subviews.count - 1) {
            // When the target pane's cell is the last in its split, tmux resizes the previous
            // sibling instead, so a pane right of or below the last divider also moves it.
            sessionView = [PTYTab tmuxResizeTargetInView:subviews[splitterIndex + 1]
                                       sameOrientationAs:[splitView isVertical]];
        }
        // Determine the number of characters moved
        int amount;
        if (pxMoved.width) {
            amount = pxMoved.width / cellSize.width;
        } else {
            amount = pxMoved.height / cellSize.height;
        }

        if (!sessionView || amount == 0) {
            // Nothing tmux can do matches the preview, so put the UI back to tmux's layout.
            DLog(@"Can't move splitter %d by %d; re-syncing layout from tmux", splitterIndex, amount);
            [tmuxController_ refreshLayoutsFromTmux];
            [self updateUseMetal];
            return;
        }
        PTYSession *session = [self sessionForSessionView:sessionView];

        // Ask the tmux server to perform the move and we'll update our layout when
        // it finishes.
        [tmuxController_ windowPane:[session tmuxPane]
                          resizedBy:amount
                       horizontally:[splitView isVertical]];
    }
    [self updateUseMetal];
}

// Prevent any session from becoming smaller than its minimum size because of
// a divider's movement.
- (CGFloat)splitView:(NSSplitView *)splitView constrainMinCoordinate:(CGFloat)proposedMin ofSubviewAt:(NSInteger)dividerIndex {
    if (tmuxOriginatedResizeInProgress_) {
        // Whoever's doing the resizing is responsible for making everything
        // perfect.
        return proposedMin;
    }
    PtyLog(@"PTYTab constrainMin:%f divider:%d", (float)proposedMin, (int)dividerIndex);
    CGFloat dim;
    NSSize minSize = [self _minSizeOfView:[[splitView subviews] objectAtIndex:dividerIndex]
                           respectPinning:YES];
    if ([splitView isVertical]) {
        dim = minSize.width;
    } else {
        dim = minSize.height;
    }
    return [self _positionOfDivider:dividerIndex-1 inSplitView:splitView] + dim;
}

// Prevent any session from becoming smaller than its minimum size because of
// a divider's movement.
- (CGFloat)splitView:(NSSplitView *)splitView
    constrainMaxCoordinate:(CGFloat)proposedMax
               ofSubviewAt:(NSInteger)dividerIndex {
    if (tmuxOriginatedResizeInProgress_) {
        // Whoever's doing the resizing is responsible for making everything
        // perfect.
        return proposedMax;
    }
    PtyLog(@"PTYTab constrainMax:%f divider:%d", (float)proposedMax, (int)dividerIndex);
    CGFloat dim;
    NSSize minSize = [self _minSizeOfView:[[splitView subviews] objectAtIndex:dividerIndex+1]
                           respectPinning:YES];
    if ([splitView isVertical]) {
        dim = minSize.width;
    } else {
        dim = minSize.height;
    }
    return [self _positionOfDivider:dividerIndex+1 inSplitView:splitView] - dim - [splitView dividerThickness];
}

- (NSSet*)_ancestorsOfLockedSession {
    NSMutableSet* result = [NSMutableSet setWithCapacity:1];
    id current = [[lockedSession_ view  ]superview];
    while (current != nil) {
        [result addObject:current];
        if (current == root_) {
            break;
        }
        current = [current superview];
    }
    return result;
}

// min of unlocked session x = minSize(x)
// max of unlocked session x = inf
//
// min of locked session x = sessionSize of x
// max of locked session x = sessionSize of x
//
// min of splitter with locked session s[x] = wtg: sum(minSize(i) for i != x) + sessionSize(x)
//                                            atg: sessionSize(x)
// max of splitter with locked session s[x] = wtg: sum(maxSize(i))
//                                            atg: sessionSize(x)
//
// +--------+
// |   |    |
// |   +----+
// |   |xxxx|
// +---+----+
//
// ** this is a generalizable version of all the above: **
// min of splitter with locked grandchild s[x1][x2] = wtg: sum(minSize(i) for all i)
//                                                    atg: max(minSize(i) for all i)
// max of splitter with locked grandchild s[x1][x2] = wtg: sum(maxSize(i))
//                                                    atg: min(maxSize(i) for all i)


- (void)_recursiveLockedSize:(NSView *)theSubview
                   ancestors:(NSSet<NSView *> *)ancestors
                     minSize:(NSSize *)minSize
                     maxSize:(NSSize *)maxSizeOut
              respectPinning:(BOOL)respectPinning {
    if ([theSubview isKindOfClass:[SessionView class]]) {
        // This must be the locked session. Its min and max size are exactly its ideal size.
        assert(theSubview == [lockedSession_ view]);
        NSSize size = [self _sessionSize:(SessionView*)theSubview];
        *minSize = *maxSizeOut = size;
    } else {
        // This is some ancestor of the locked session.
        NSSplitView* splitView = (NSSplitView*)theSubview;
        *minSize = NSZeroSize;
        BOOL isVertical = [splitView isVertical];
        SetAgainstGrainDim(isVertical, maxSizeOut, INFINITY);
        SetWithGrainDim(isVertical, maxSizeOut, 0);
        BOOL first = YES;
        for (NSView* aView in [splitView subviews]) {
            NSSize viewMin;
            NSSize viewMax;
            if (aView == [lockedSession_ view] || [ancestors containsObject:aView]) {
                [self _recursiveLockedSize:aView
                                 ancestors:ancestors
                                   minSize:&viewMin
                                   maxSize:&viewMax
                            respectPinning:respectPinning];
            } else {
                viewMin = [self _minSizeOfView:aView respectPinning:respectPinning];
                viewMax.width = INFINITY;
                viewMax.height = INFINITY;
            }
            double thickness;
            if (first) {
                first = NO;
                thickness = 0;
            } else {
                thickness = [splitView dividerThickness];
            }
            // minSize.wtg := sum(viewMin)
            SetWithGrainDim(isVertical,
                            minSize,
                            WithGrainDim(isVertical, *minSize) + WithGrainDim(isVertical, viewMin) + thickness);
            // minSize.atg := MAX(viewMin)
            SetAgainstGrainDim(isVertical,
                               minSize,
                               MAX(AgainstGrainDim(isVertical, *minSize), AgainstGrainDim(isVertical, viewMin)));
            // maxSizeOut.wtg := sum(viewMax)
            SetWithGrainDim(isVertical,
                            maxSizeOut,
                            WithGrainDim(isVertical, *maxSizeOut) + WithGrainDim(isVertical, viewMax) + thickness);
            // maxSizeOut.atg := MIN(viewMax)
            SetAgainstGrainDim(isVertical,
                               maxSizeOut,
                               MIN(AgainstGrainDim(isVertical, *maxSizeOut), AgainstGrainDim(isVertical, viewMax)));
        }
    }
}

- (void)_redistributeQuantizationError:(const double)targetSize
                     currentSumOfSizes:(double)currentSumOfSizes
                                 sizes:(NSMutableArray *)sizes
                              minSizes:(NSArray *)minSizes
                              maxSizes:(NSArray *)maxSizes {
    ITCriticalError(sizes.count == minSizes.count && sizes.count == maxSizes.count,
                    @"Mismatch in sizes array. sizes=%@ minSizes=%@ maxSizes=%@ self=%@ root=%@",
                    sizes, minSizes, maxSizes, self, [root_ iterm_recursiveDescription]);
    ITCriticalError(sizes.count > 0,
                    @"Empty sizes array passed to redistributeQuantizationError");
    assert(sizes.count > 0);
    assert(minSizes.count > 0);
    assert(maxSizes.count > 0);

    // In case quantization caused some rounding error, randomly adjust subviews by plus or minus
    // one pixel.
    int error = currentSumOfSizes - targetSize;
    int change;
    if (error > 0) {
        change = -1;
    } else {
        change = 1;
    }
    // First redistribute error while respecting min and max constraints until that is no longer
    // possible.
    while (error != 0) {
        BOOL anyChange = NO;
        for (int i = 0; i < [sizes count] && error != 0; ++i) {
            ITCriticalError(sizes.count > 0, @"Size of sizes array changed, is now %@", @(sizes.count));
            ITCriticalError(sizes.count == minSizes.count && sizes.count == maxSizes.count,
                            @"Mismatch in sizes array materialized from thin air. i=%@ sizes=%@ minSizes=%@ maxSizes=%@ self=%@",
                            @(i), sizes, minSizes, maxSizes, self);
            const double size = [[sizes objectAtIndex:i] doubleValue];
            const double theMin = [[minSizes objectAtIndex:i] doubleValue];
            const double theMax = [[maxSizes objectAtIndex:i] doubleValue];
            const double proposedSize = size + change;
            if (proposedSize >= theMin && proposedSize <= theMax) {
                [sizes replaceObjectAtIndex:i withObject:[NSNumber numberWithDouble:proposedSize]];
                error += change;
                anyChange = YES;
            }
        }
        if (!anyChange) {
            break;
        }
    }

    // As long as there is still some error left, use 1 for min and disregard max.
    while (error != 0) {
        BOOL anyChange = NO;
        for (int i = 0; i < [sizes count] && error != 0; ++i) {
            const double size = [[sizes objectAtIndex:i] doubleValue];
            if (size + change > 0) {
                [sizes replaceObjectAtIndex:i withObject:[NSNumber numberWithDouble:size + change]];
                error += change;
                anyChange = YES;
            }
        }
        if (!anyChange) {
            RLog(@"Failed to redistribute quantization error. Change=%d, sizes=%@.", change, sizes);
            return;
        }
    }
}

// Called after a splitter has been resized. This adjusts session sizes appropriately,
// with special attention paid to the "locked" session, which never resizes.
- (void)splitView:(NSSplitView *)splitView resizeSubviewsWithOldSize:(NSSize)oldSize {
    if (![self resizeSubviewsOfSplitView:splitView oldSize:oldSize respectPinning:YES]) {
        [self resizeSubviewsOfSplitView:splitView oldSize:oldSize respectPinning:NO];
    }
}

- (BOOL)resizeSubviewsOfSplitView:(NSSplitView *)splitView
                          oldSize:(NSSize)oldSize
                   respectPinning:(BOOL)respectPinning {
    // While we'd prefer not to do this if tmuxOriginatedResizeInProgress_>0,
    // it's necessary to avoid a warning. It should be harmless because after
    // setting a splitter's size we go back and set each child's size in
    // -[_recursiveSetSizesInTmuxParseTree:showTitles:bookmark:inTerminal:].
    if ([[splitView subviews] count] == 0) {
        // nothing to do!
        return YES;
    }
    if ([splitView frame].size.width == 0) {
        RLog(@"Warning: splitView:resizeSubviewsWithOldSize: resized to 0 width");
        return YES;
    }
    PtyLog(@"splitView:resizeSubviewsWithOldSize for %p", splitView);
    BOOL isVertical = [splitView isVertical];
    NSSet* ancestors = [self _ancestorsOfLockedSession];
    NSSize minLockedSize = NSZeroSize;
    NSSize maxLockedSize = NSZeroSize;
    const double n = [[splitView subviews] count];

    // Find the min, max, and ideal proportionate size for each subview.
    NSMutableArray* sizes = [NSMutableArray arrayWithCapacity:[[splitView subviews] count]];
    NSMutableArray* minSizes = [NSMutableArray arrayWithCapacity:[[splitView subviews] count]];
    NSMutableArray* maxSizes = [NSMutableArray arrayWithCapacity:[[splitView subviews] count]];

    // This is the sum of the with-the-grain sizes excluding dividers that we need to attain.
    const double targetSize = WithGrainDim(isVertical, [splitView frame].size) - ([splitView dividerThickness] * (n - 1));
    PtyLog(@"splitView:resizeSubviewsWithOldSize - target size is %lf", targetSize);

    // Add up the existing subview sizes to come up with the previous total size excluding dividers.
    double oldTotalSize = 0;
    for (NSView* aSubview in [splitView subviews]) {
        oldTotalSize += WithGrainDim(isVertical, [aSubview frame].size);
    }
    double sizeChangeCoeff = 0;
    BOOL ignoreConstraints = NO;
    if (oldTotalSize == 0) {
        // Nothing to go by. Just set all subviews to the same size.
        PtyLog(@"splitView:resizeSubviewsWithOldSize: old size was 0");
        ignoreConstraints = YES;
    } else {
        sizeChangeCoeff = targetSize / oldTotalSize;
        PtyLog(@"splitView:resizeSubviewsWithOldSize. initial coeff=%lf", sizeChangeCoeff);
    }
    if (!ignoreConstraints) {
        // Set the min and max size for each subview. Assign an initial guess to sizes.
        double currentSumOfSizes = 0;
        double currentSumOfMinClamped = 0;
        double currentSumOfMaxClamped = 0;
        for (NSView* aSubview in [splitView subviews]) {
            double theMinSize;
            double theMaxSize;
            if (aSubview == [lockedSession_ view] || [ancestors containsObject:aSubview]) {
                [self _recursiveLockedSize:aSubview
                                 ancestors:ancestors
                                   minSize:&minLockedSize
                                   maxSize:&maxLockedSize
                            respectPinning:respectPinning];
                theMinSize = WithGrainDim(isVertical, minLockedSize);
                theMaxSize = WithGrainDim(isVertical, maxLockedSize);
                PtyLog(@"splitView:resizeSubviewsWithOldSize - this subview is LOCKED");
            } else {
                theMaxSize = targetSize;
                if ([aSubview isKindOfClass:[NSSplitView class]]) {
                    theMinSize = WithGrainDim(isVertical, [self _recursiveMinSize:(NSSplitView*)aSubview
                                                                   respectPinning:respectPinning]);
                } else {
                    SessionView *sessionView = (SessionView *)aSubview;
                    theMinSize = WithGrainDim(isVertical, [self _minSessionSize:sessionView
                                                                 respectPinning:respectPinning]);
                    if (respectPinning && splitView.vertical && sessionView.preferredWidth != nil) {
                        theMaxSize = sessionView.preferredWidth.doubleValue;
                    }
                }
                PtyLog(@"splitView:resizeSubviewsWithOldSize - this subview is unlocked");
            }
            PtyLog(@"splitView:resizeSubviewsWithOldSize - range of %p is [%lf,%lf]", aSubview, theMinSize, theMaxSize);
            [minSizes addObject:[NSNumber numberWithDouble:theMinSize]];
            [maxSizes addObject:[NSNumber numberWithDouble:theMaxSize]];
            const double initialGuess = sizeChangeCoeff * WithGrainDim(isVertical, [aSubview frame].size);
            const double size = lround(MIN(MAX(initialGuess, theMinSize), theMaxSize));
            PtyLog(@"splitView:resizeSubviewsWithOldSize - initial guess of %p is %lf (based on size of %lf), clamped is %lf", aSubview, initialGuess, (double)WithGrainDim(isVertical, [aSubview frame].size), size);
            [sizes addObject:[NSNumber numberWithDouble:size]];
            currentSumOfSizes += size;
            if (size == theMinSize) {
                currentSumOfMinClamped += size;
            }
            if (size == theMaxSize) {
                currentSumOfMaxClamped += size;
            }
        }

        // Refine sizes while we're more than half a pixel away from the target size.
        const double kEpsilon = 0.5;
        while (fabs(currentSumOfSizes - targetSize) > kEpsilon) {
            PtyLog(@"splitView:resizeSubviewsWithOldSize - refining. currentSumOfSizes=%lf vs target %lf", currentSumOfSizes, targetSize);
            double currentSumOfUnclamped;
            double desiredNewSizeForUnclamped;
            if (currentSumOfSizes < targetSize) {
                currentSumOfUnclamped = currentSumOfSizes - currentSumOfMaxClamped;
                desiredNewSizeForUnclamped = targetSize - currentSumOfMaxClamped;
            } else {
                currentSumOfUnclamped = currentSumOfSizes - currentSumOfMinClamped;
                desiredNewSizeForUnclamped = targetSize - currentSumOfMinClamped;
            }
            if (currentSumOfUnclamped < kEpsilon) {
                // Not enough unclamped space to make any change.
                if (respectPinning) {
                    return NO;
                }
                ignoreConstraints = YES;
                break;
            }
            // Set a coefficient that will be applied only to subviews that aren't clamped. If we're
            // able to resize all currently unclamped subviews by this coefficient then we should
            // hit exactly the target size.
            const double coeff = desiredNewSizeForUnclamped / currentSumOfUnclamped;
            PtyLog(@"splitView:resizeSubviewsWithOldSize - coeff %lf to bring current %lf unclamped size to %lf", coeff, currentSumOfUnclamped, desiredNewSizeForUnclamped);

            // Try to resize every subview by the coefficient. Clamped subviews won't be able to
            // change.
            currentSumOfSizes = 0;
            currentSumOfMinClamped = 0;
            currentSumOfMaxClamped = 0;
            BOOL anyChanges = NO;
            for (int i = 0; i < [sizes count]; ++i) {
                const double preferredSize = [[sizes objectAtIndex:i] doubleValue] * coeff;
                const double theMinSize = [[minSizes objectAtIndex:i] doubleValue];
                const double theMaxSize = [[maxSizes objectAtIndex:i] doubleValue];
                const double size = lround(MIN(MAX(preferredSize, theMinSize), theMaxSize));
                if (!anyChanges && size != [[sizes objectAtIndex:i] doubleValue]) {
                    anyChanges = YES;
                }
                PtyLog(@"splitView:resizeSubviewsWithOldSize - change %lf to %lf (would be %lf unclamped)", [[sizes objectAtIndex:i] doubleValue], size, preferredSize);
                [sizes replaceObjectAtIndex:i withObject:[NSNumber numberWithDouble:size]];

                currentSumOfSizes += size;
                if (size == theMinSize) {
                    currentSumOfMinClamped += size;
                }
                if (size == theMaxSize) {
                    currentSumOfMaxClamped += size;
                }
            }
            if (!anyChanges) {
                PtyLog(@"splitView:resizeSubviewsWithOldSize - nothing changed in this round");
                if (fabs(currentSumOfSizes - targetSize) > [[splitView subviews] count]) {
                    RLog(@"No changes! Ignoring constraints!");
                    if (respectPinning) {
                        return NO;
                    }
                    // I'm not sure this will ever happen, but just in case quantization prevents us
                    // from converging give up and ignore constraints.
                    ignoreConstraints = YES;
                } else {
                    PtyLog(@"splitView:resizeSubviewsWithOldSize - redistribute quantization error");
                    SetPinnedDebugLogMessage(@"Current split view for redistribution", @"oldTotalSize=%@ ignoreConstraints=%@ splitView.recursiveDescription=%@", @(oldTotalSize), @(ignoreConstraints), [splitView iterm_recursiveDescription]);
                    [self _redistributeQuantizationError:targetSize
                                       currentSumOfSizes:currentSumOfSizes
                                                   sizes:sizes
                                                minSizes:minSizes
                                                maxSizes:maxSizes];
                    SetPinnedDebugLogMessage(@"Current split view for redistribution", nil);
                }
                break;
            }
        }
    }

    if (ignoreConstraints) {
        PtyLog(@"splitView:resizeSubviewsWithOldSize - ignoring constraints");
        // Not all the constraints could be satisfied. Set every subview to its ideal size and hope
        // for the best.
        double currentSumOfSizes = 0;
        if (sizeChangeCoeff == 0) {
            // Original size was 0 so make all subviews equal.
            const int numSubviews = [[splitView subviews] count];
            for (int subviewNumber = 0; subviewNumber < numSubviews; subviewNumber++) {
                const double size = lround(targetSize / n);
                currentSumOfSizes += size;
                [sizes addObject:[NSNumber numberWithDouble:size]];
                [minSizes addObject:@(MAX(0, size - 1))];
                [maxSizes addObject:@(MIN(targetSize, size + 1))];
            }
        } else {
            // Resize everything proportionately.
            for (int i = 0; i < [sizes count]; ++i) {
                NSView* aSubview = [[splitView subviews] objectAtIndex:i];
                const double size = lround(sizeChangeCoeff * WithGrainDim(isVertical, [aSubview frame].size));
                currentSumOfSizes += size;
                [sizes replaceObjectAtIndex:i withObject:[NSNumber numberWithDouble:size]];
            }
        }

        SetPinnedDebugLogMessage(@"Current split view for redistribution", @"oldTotalSize=%@ ignoreConstraints=%@ splitView.recursiveDescription=%@", @(oldTotalSize), @(ignoreConstraints), [splitView iterm_recursiveDescription]);
        [self _redistributeQuantizationError:targetSize
                           currentSumOfSizes:currentSumOfSizes
                                       sizes:sizes
                                    minSizes:minSizes
                                    maxSizes:maxSizes];
        SetPinnedDebugLogMessage(@"Current split view for redistribution", nil);
    }

    // If all subviews are leaf nodes, redistribute extra pixels among the subviews
    // so that as few as possible of them has extra space "with the grain".
    BOOL allSubviewsAreLeafNodes = YES;
    for (id aSubview in [splitView subviews]) {
        if (![aSubview isKindOfClass:[SessionView class]]) {
            allSubviewsAreLeafNodes = NO;
            break;
        }
    }
    if (allSubviewsAreLeafNodes) {
        // index -> overage
        NSMutableDictionary *over = [NSMutableDictionary dictionary];
        // index -> underage
        NSMutableDictionary *under = [NSMutableDictionary dictionary];
        for (int i = 0; i < sizes.count; i++) {
            NSSize size;
            SetWithGrainDim(isVertical, &size, [[sizes objectAtIndex:i] doubleValue]);
            SessionView *sessionView = (SessionView *) [[splitView subviews] objectAtIndex:i];
            PTYSession *aSession = [self sessionForSessionView:sessionView];
            int ou = [aSession overUnder:WithGrainDim(isVertical, size) inVerticalDimension:!isVertical];
            if (ou > 0) {
                [over setObject:[NSNumber numberWithInt:ou] forKey:[NSNumber numberWithInt:i]];
            } else if (ou < 0) {
                [under setObject:[NSNumber numberWithInt:-ou] forKey:[NSNumber numberWithInt:i]];
            }
        }

        // Get indices of subviews with extra/lacking pixels
        NSMutableArray *overKeys = [NSMutableArray arrayWithArray:[[over allKeys] sortedArrayUsingSelector:@selector(compare:)]];
        NSMutableArray *underKeys = [NSMutableArray arrayWithArray:[[under allKeys] sortedArrayUsingSelector:@selector(compare:)]];
        while (overKeys.count && underKeys.count) {
            // Pick the last over and under values and cancel the out as much as possible.
            int mostOverIndex = [[overKeys lastObject] intValue];
            int mostOverValue = [[over objectForKey:[overKeys lastObject]] intValue];
            int mostUnderIndex = [[underKeys lastObject] intValue];
            int mostUnderValue = [[under objectForKey:[underKeys lastObject]] intValue];

            int currentValue = MIN(mostOverValue, mostUnderValue);
            mostOverValue -= currentValue;
            mostUnderValue -= currentValue;
            double overSize = [[sizes objectAtIndex:mostOverIndex] doubleValue];
            double underSize = [[sizes objectAtIndex:mostUnderIndex] doubleValue];
            [sizes replaceObjectAtIndex:mostOverIndex withObject:[NSNumber numberWithDouble:overSize - currentValue]];
            [sizes replaceObjectAtIndex:mostUnderIndex withObject:[NSNumber numberWithDouble:underSize + currentValue]];
            if (!mostOverValue) {
                [overKeys removeObject:[NSNumber numberWithInt:mostOverIndex]];
            }
            if (!mostUnderValue) {
                [underKeys removeObject:[NSNumber numberWithInt:mostUnderIndex]];
            }
            [over setObject:[NSNumber numberWithInt:mostOverValue] forKey:[NSNumber numberWithInt:mostOverIndex]];
            [under setObject:[NSNumber numberWithInt:mostUnderValue] forKey:[NSNumber numberWithInt:mostUnderIndex]];
        }
    }

    NSRect frame = NSZeroRect;
    SetAgainstGrainDim(isVertical, &frame.size, AgainstGrainDim(isVertical, [splitView frame].size));
    DLog(@"Target: %@\nBefore:\n%@\nSizes:\n%@", NSStringFromSize(splitView.frame.size), splitView.subviews, sizes);
    for (int i = 0; i < [sizes count]; ++i) {
        SetWithGrainDim(isVertical, &frame.size, [[sizes objectAtIndex:i] doubleValue]);
        [[[splitView subviews] objectAtIndex:i] setFrame:frame];
        if (isVertical) {
            frame.origin.x += frame.size.width + [splitView dividerThickness];
        } else {
            frame.origin.y += frame.size.height + [splitView dividerThickness];
        }
    }
    DLog(@"After:\n%@", splitView.subviews);
    return YES;
}

- (void)splitViewWillResizeSubviews:(NSNotification *)notification {
    _resizingSplit = YES;
    [self updateUseMetal];
}

// Inform sessions about their new sizes. This is called after views have finished
// being resized.
- (void)splitViewDidResizeSubviews:(NSNotification *)aNotification {
    if (tmuxOriginatedResizeInProgress_) {
        // Whoever's doing the resizing is responsible for making everything
        // perfect.
        return;
    }
    if ([root_ frame].size.width == 0) {
        RLog(@"Warning: splitViewDidResizeSubviews: resized to 0 width");
        return;
    }
    PtyLog(@"splitViewDidResizeSubviews notification received. new height is %lf", [root_ frame].size.height);
    NSSplitView* splitView = [aNotification object];
    [self _splitViewDidResizeSubviews:splitView];
    _resizingSplit = NO;
    [self updateUseMetal];
}

// This is the implementation of splitViewDidResizeSubviews. The delegate method isn't called when
// views are added or adjusted, so we often have to call this ourselves.
- (void)_splitViewDidResizeSubviews:(NSSplitView*)splitView {
    PtyLog(@"_splitViewDidResizeSubviews running");
    for (NSView* subview in [splitView subviews]) {
        if ([subview isKindOfClass:[SessionView class]]) {
            PTYSession* session = [self sessionForSessionView:(SessionView*)subview];
            if (session) {
                PtyLog(@"splitViewDidResizeSubviews - view is %fx%f, ignore=%d", [subview frame].size.width, [subview frame].size.height, (int)[session ignoreResizeNotifications]);
                if (![session ignoreResizeNotifications]) {
                    PtyLog(@"splitViewDidResizeSubviews - adjust session %p", session);
                    [self fitSessionToCurrentViewSize:session];
                }
            }
        } else {
            [self _splitViewDidResizeSubviews:(NSSplitView*)subview];
        }
    }
}

- (void)adjustSplitSubviewSizesForPinnedSizes:(NSSplitView *)splitView {
    if (!splitView.vertical) {
        return;
    }
    NSArray<SessionView *> *sessionViews = [splitView.subviews mapWithBlock:^id _Nullable(__kindof NSView * _Nonnull anObject) {
        return [SessionView castFrom:anObject];
    }];
    if ([sessionViews allWithBlock:^BOOL(SessionView *sessionView) {
        return sessionView.preferredWidth != nil;
    }]) {
        return;
    }
    [self resizeSubviewsOfSplitView:splitView oldSize:splitView.frame.size respectPinning:YES];
}

- (CGFloat)_recursiveStepSize:(__kindof NSView *)theView wantWidth:(BOOL)wantWidth {
    if ([theView isKindOfClass:[SessionView class]]) {
        SessionView *sessionView = theView;
        if (wantWidth) {
            return [[[self sessionForSessionView:sessionView] textview] charWidth];
        } else {
            return [[[self sessionForSessionView:sessionView] textview] lineHeight];
        }
    } else {
        CGFloat maxStep = 0;
        for (NSView *subview in [theView subviews]) {
            CGFloat step = [self _recursiveStepSize:subview wantWidth:wantWidth];
            maxStep = MAX(maxStep, step);
        }
        return maxStep;
    }
}

- (CGFloat)stepForMovementOfDividerIndex:(NSInteger)dividerIndex
                             ofSplitView:(NSSplitView *)splitView {
    NSArray<NSView *> *subviews = [splitView subviews];
    NSView *childBefore = subviews[dividerIndex];
    NSView *childAfter = subviews[dividerIndex + 1];
    CGFloat beforeStep = [self _recursiveStepSize:childBefore wantWidth:[splitView isVertical]];
    CGFloat afterStep = [self _recursiveStepSize:childAfter wantWidth:[splitView isVertical]];
    CGFloat step = MAX(beforeStep, afterStep);
    return step;
}

// Make splitters jump by char widths/line heights. If there is a difference,
// pick the largest on either side of the divider.
- (CGFloat)splitView:(NSSplitView *)splitView
        constrainSplitPosition:(CGFloat)proposedPosition
                   ofSubviewAt:(NSInteger)dividerIndex {
    if (tmuxOriginatedResizeInProgress_) {
        return proposedPosition;
    }
    PtyLog(@"PTYTab splitView:constraintSplitPosition%f divider:%d case ", (float)proposedPosition, (int)dividerIndex);
    NSArray<NSView *> *subviews = [splitView subviews];
    if (dividerIndex < 0 ||
        subviews.count < dividerIndex + 2) {
        DLog(@"Have %@ subviews. Aborting.", @(subviews.count));
        return proposedPosition;
    }

    const CGFloat step = [self stepForMovementOfDividerIndex:dividerIndex ofSplitView:splitView];
    NSView *const childBefore = splitView.subviews[dividerIndex];
    NSRect beforeRect = [childBefore frame];
    CGFloat originalPosition;
    if ([splitView isVertical]) {
        originalPosition = beforeRect.origin.x + beforeRect.size.width;
    } else {
        originalPosition = beforeRect.origin.y + beforeRect.size.height;
    }
    CGFloat diff = fabs(proposedPosition - originalPosition);
    int chars = diff / step;
    CGFloat allowedDiff = chars * step;
    if (proposedPosition < originalPosition) {
        allowedDiff *= -1;
    }
    const CGFloat quantizedPosition = originalPosition + allowedDiff;

    // Whole-cell quantization moves the divider in integer character-cell steps
    // relative to its current position. When two independent split views (e.g. the
    // top and bottom rows of a 2x2 grid) have dividers that are misaligned by less
    // than one cell, that sub-cell offset can never be reached by dragging, so the
    // rows cannot be lined up. Allow the divider to snap to an aligned divider
    // elsewhere in the tab so the user can correct the misalignment by hand. See
    // issue 12932.
    return [self positionForDivider:dividerIndex
                        inSplitView:splitView
                  quantizedPosition:quantizedPosition
                   proposedPosition:proposedPosition
                               step:step];
}

// Window-base coordinate of a with-grain axis position measured within a view's
// own coordinate system. Using window coordinates makes positions comparable
// across split views regardless of each view's flippedness.
- (CGFloat)windowAxisPositionForLocalPosition:(CGFloat)local
                                   isVertical:(BOOL)isVertical
                                       inView:(NSView *)view {
    const NSPoint p = isVertical ? NSMakePoint(local, 0) : NSMakePoint(0, local);
    const NSPoint w = [view convertPoint:p toView:nil];
    return isVertical ? w.x : w.y;
}

// Collect every split view in this tab whose orientation matches isVertical,
// walking only the split tree (stopping at SessionViews).
- (void)collectParallelSplitViewsUnder:(NSSplitView *)splitView
                            isVertical:(BOOL)isVertical
                                  into:(NSMutableArray<NSSplitView *> *)result {
    if (splitView.isVertical == isVertical) {
        [result addObject:splitView];
    }
    for (NSView *subview in splitView.subviews) {
        if ([subview isKindOfClass:[NSSplitView class]]) {
            [self collectParallelSplitViewsUnder:(NSSplitView *)subview
                                      isVertical:isVertical
                                            into:result];
        }
    }
}

// Given the cell-quantized position for a divider being dragged, return a snapped
// position if the raw (continuous) drag brings it within half a cell of a divider
// in some other split view of the tab. Otherwise return the quantized position.
- (CGFloat)positionForDivider:(NSInteger)dividerIndex
                  inSplitView:(NSSplitView *)splitView
            quantizedPosition:(CGFloat)quantizedPosition
             proposedPosition:(CGFloat)proposedPosition
                         step:(CGFloat)step {
    const BOOL isVertical = splitView.isVertical;
    const CGFloat rawWindow = [self windowAxisPositionForLocalPosition:proposedPosition
                                                            isVertical:isVertical
                                                                inView:splitView];
    CGFloat bestDelta = step / 2.0;
    CGFloat bestWindow = 0;
    BOOL found = NO;

    NSMutableArray<NSSplitView *> *splitViews = [NSMutableArray array];
    [self collectParallelSplitViewsUnder:root_ isVertical:isVertical into:splitViews];
    for (NSSplitView *other in splitViews) {
        if (other == splitView) {
            // Snapping a divider to another divider in its own split view is
            // meaningless; only line up with dividers in other split views.
            continue;
        }
        const NSInteger count = other.subviews.count;
        for (NSInteger i = 0; i + 1 < count; i++) {
            const CGFloat otherLocal = [self _positionOfDivider:(int)i inSplitView:other];
            const CGFloat otherWindow = [self windowAxisPositionForLocalPosition:otherLocal
                                                                     isVertical:isVertical
                                                                         inView:other];
            const CGFloat delta = fabs(otherWindow - rawWindow);
            if (delta < bestDelta) {
                bestDelta = delta;
                bestWindow = otherWindow;
                found = YES;
            }
        }
    }
    if (!found) {
        return quantizedPosition;
    }

    // Convert the sibling's window position back into this split view's coordinates.
    const NSPoint w = isVertical ? NSMakePoint(bestWindow, 0) : NSMakePoint(0, bestWindow);
    const NSPoint local = [splitView convertPoint:w fromView:nil];
    const CGFloat snappedPosition = isVertical ? local.x : local.y;

    // Don't let the snap push a session below its minimum size.
    const CGFloat minCoord = [self splitView:splitView constrainMinCoordinate:0 ofSubviewAt:dividerIndex];
    const CGFloat maxCoord = [self splitView:splitView constrainMaxCoordinate:CGFLOAT_MAX ofSubviewAt:dividerIndex];
    if (snappedPosition < minCoord || snappedPosition > maxCoord) {
        return quantizedPosition;
    }
    return snappedPosition;
}

- (BOOL)sessionIsActiveInTab:(PTYSession *)session {
    return [self activeSession] == session;
}

- (BOOL)tabIsSelected {
    return [[tabViewItem_ tabView] selectedTabViewItem] == [self tabViewItem];
}

- (BOOL)sessionIsActiveInSelectedTab:(PTYSession *)session {
    if (![self tabIsSelected]) {
        return NO;
    }
    return [self activeSession] == session;
}

- (BOOL)sessionIsInSelectedTab:(PTYSession *)session {
    return [[tabViewItem_ tabView] selectedTabViewItem] == [self tabViewItem];
}

#pragma mark - Private

- (void)setLabelAttributesForDeadSession {
    DLog(@"Session is dead");
    [self setState:kPTYTabDeadState reset:0];

    if (isProcessing_) {
        [self setIsProcessing:NO];
    }
}

- (BOOL)_windowResizedRecently {
    NSDate *lastResize = [realParentWindow_ lastResizeTime];
    double elapsed = [[NSDate date] timeIntervalSinceDate:lastResize];
    return elapsed < 2;
}

- (void)setLabelAttributesForIdleTab {
    BOOL isBackgroundTab = [[tabViewItem_ tabView] selectedTabViewItem] != [self tabViewItem];
    if ([self isProcessing]) {
        [self setIsProcessing:NO];  // This triggers KVO in PSMTabBarCell
    }

    BOOL allSessionsWithNewOutputAreIdle = YES;
    BOOL anySessionHasNewOutput = NO;
    for (PTYSession *session in [self sessions]) {
        if ([session newOutput]) {
            DLog(@"%@ has new output", self);
            // Got new output
            anySessionHasNewOutput = YES;

            if (session.isIdle &&
                [[NSDate date] timeIntervalSinceDate:[SessionView lastResizeDate]] > POST_WINDOW_RESIZE_SILENCE_SEC) {
                // Idle after new output

                // See if a notification should be posted.
                if (!session.havePostedIdleNotification && [session shouldPostUserNotification]) {
                    NSString *theDescription =
                        [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PTYTab.SessionBecameIdle", nil, [NSBundle mainBundle], @"Session %1$@ in tab #%2$d became idle.", @"Notification body; %@ is the session name and %d is the tab number"),
                            [[session name] removingHTMLFromTabTitleIfNeeded],
                            [self tabNumber]];
                    if ([iTermProfilePreferences boolForKey:KEY_SEND_IDLE_ALERT inProfile:session.profile]) {
                        [[iTermNotificationController sharedInstance] notify:NSLocalizedStringWithDefaultValue(@"PTYTab.Idle", nil, [NSBundle mainBundle], @"Idle", @"Notification title shown when a session becomes idle")
                                                         withDescription:theDescription
                                                             windowIndex:[session screenWindowIndex]
                                                                tabIndex:[session screenTabIndex]
                                                               viewIndex:[session screenViewIndex]];
                    }
                    session.havePostedIdleNotification = YES;
                    session.havePostedNewOutputNotification = NO;
                }
            } else {
                allSessionsWithNewOutputAreIdle = NO;
            }
        }
    }

    // Update state
    if (isBackgroundTab) {
        if (anySessionHasNewOutput) {
            if (allSessionsWithNewOutputAreIdle) {
                DLog(@"Tab is idle");
                [self setState:kPTYTabIdleState reset:kPTYTabNewOutputState];
            }
        } else {
            // No new output (either we got foregrounded or nothing has happened to a background tab)
            DLog(@"Clear idle & new output state");
            [self setState:0 reset:(kPTYTabIdleState | kPTYTabNewOutputState)];
        }
    }
}

- (void)setLabelAttributesForActiveTab:(BOOL)notify {
    BOOL isBackgroundTab = [[tabViewItem_ tabView] selectedTabViewItem] != [self tabViewItem];
    [self setIsProcessing:[self anySessionIsProcessing] && ![self isForegroundTab]];

    if (![[self activeSession] havePostedNewOutputNotification] &&
        [[self realParentWindow] broadcastMode] == BROADCAST_OFF &&
        notify &&
        [[NSDate date] timeIntervalSinceDate:[SessionView lastResizeDate]] > POST_WINDOW_RESIZE_SILENCE_SEC) {
        if ([iTermProfilePreferences boolForKey:KEY_SEND_NEW_OUTPUT_ALERT inProfile:self.activeSession.profile]) {
            [[iTermNotificationController sharedInstance] notify:NSLocalizedStringWithDefaultValue(@"PTYTab.NewOutputTitle", nil, [NSBundle mainBundle], @"New Output", @"Notification title shown when new output arrives in a background session")
                                             withDescription:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PTYTab.NewOutputReceived", nil, [NSBundle mainBundle], @"New output was received in %1$@, tab #%2$d.", @"Notification body; %@ is the session name and %d is the tab number"),
                                                              [[[self activeSession] name] removingHTMLFromTabTitleIfNeeded],
                                                              [self tabNumber]]
                                                 windowIndex:[[self activeSession] screenWindowIndex]
                                                    tabIndex:[[self activeSession] screenTabIndex]
                                                   viewIndex:[[self activeSession] screenViewIndex]];
        }
        [[self activeSession] setHavePostedNewOutputNotification:YES];
        [[self activeSession] setHavePostedIdleNotification:NO];
    }

    if ([self _windowResizedRecently]) {
        // Reset new output flag for all sessions because it may have been caused by an app
        // redrawing itself in response to the window resizing.
        for (PTYSession* session in [self sessions]) {
            [session setNewOutput:NO];
        }
    } else if (isBackgroundTab) {
        DLog(@"Background tab has new output");
        [self setState:kPTYTabNewOutputState reset:kPTYTabIdleState];
    }
}

- (void)resetLabelAttributesIfAppropriate {
    DLog(@"resetLabelAttributesIfAppropriate");
    BOOL amProcessing = [self isProcessing];
    BOOL shouldResetLabel = NO;
    for (PTYSession *aSession in [self sessions]) {
        if (!amProcessing &&
            !aSession.havePostedNewOutputNotification &&
            !aSession.newOutput) {
            // Avoid calling the potentially expensive -shouldPostUserNotification if there's
            // nothing to do here, which is normal.
            continue;
        }
        if (![aSession shouldPostUserNotification]) {
            [aSession setHavePostedNewOutputNotification:NO];
            shouldResetLabel = YES;
        }
    }
    if (shouldResetLabel && [self isForegroundTab]) {
        DLog(@"Reset label");
        [self setIsProcessing:NO];
        [self setState:0 reset:(kPTYTabIdleState |
                                kPTYTabNewOutputState |
                                kPTYTabDeadState)];
    }
}

// Hidden floats don't draw, so they don't count toward the limit on panes that use Metal. Only
// persistent hides count, so a temporary hide (Find Cursor, a drag) doesn't flip the renderer.
- (NSUInteger)numberOfPanesCountingTowardMetalLimit {
    NSUInteger hiddenFloats = 0;
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        if ([self floatingPaneIsPersistentlyHidden:pane]) {
            hiddenFloats += 1;
        }
    }
    return self.sessions.count - hiddenFloats;
}

// Note this is a notification handler
- (void)updateUseMetal {
    DLog(@"begin");
    const BOOL resizing = self.realParentWindow.windowIsResizing;
    const BOOL powerOK = [[iTermPowerManager sharedInstance] metalAllowed];
    __block iTermMetalUnavailableReason sessionReason = iTermMetalUnavailableReasonNone;
    // Floats that show: not hidden by the toggle, temporarily, or by tmux's zoom.
    NSArray<PTYSession *> *visibleFloatingSessions = [[self floatingSessions] filteredArrayUsingBlock:^BOOL(PTYSession *session) {
        return !session.view.isHiddenOrHasHiddenAncestor;
    }];
    NSArray<PTYSession *> *floatingSessions = [self floatingSessions];
    PTYSession *maximizedSession = isMaximized_ ? [self sessionToMaximize] : nil;
    NSArray<PTYSession *> *nonHiddenSessions = [self.sessions filteredArrayUsingBlock:^BOOL(PTYSession *session) {
        if ([floatingSessions containsObject:session]) {
            // Floating panes stay visible over a maximized pane. Hidden ones are not in use.
            return [visibleFloatingSessions containsObject:session];
        }
        if (!self->isMaximized_) {
            return YES;
        }
        // Invisible sessions in a maximized tab aren't in the view hierarchy and so will always
        // say Metal is disallowed.
        return session == maximizedSession;
    }];
    const BOOL allSessionsAllowMetal = [nonHiddenSessions allWithBlock:^BOOL(PTYSession *anObject) {
        return [anObject metalAllowed:&sessionReason];
    }];
    const BOOL allSessionsIdle = (allSessionsAllowMetal &&
                                  [iTermAdvancedSettingsModel disableMetalWhenIdle] &&
                                  [self.sessions allWithBlock:^BOOL(PTYSession *anObject) {
        return anObject.idleForMetal;
    }]);

    // Limit the number of split panes using metal because each gets its own thread and I've seen
    // some crazy stuff where people have over 50 split panes.
    const NSInteger maxNumberOfSplitPanesForMetal = 6;
    const BOOL numberOfSplitPanesIsReasonable = self.numberOfPanesCountingTowardMetalLimit < maxNumberOfSplitPanesForMetal;

    iTermMetalUnavailableReason reason = iTermMetalUnavailableReasonNone;
    BOOL allowed = NO;
    // Split drags in tmux still need legacy drawing because keeping the Metal view sized correctly
    // is hard there. Plain tab drags can stay on Metal.
    if (_isDraggingSplitInTmuxTab) {
        _metalUnavailableReason = iTermMetalUnavailableReasonSplitPaneBeingDragged;
    } else if (resizing) {
        _metalUnavailableReason = iTermMetalUnavailableReasonWindowResizing;
    } else if (!powerOK) {
        _metalUnavailableReason = iTermMetalUnavailableReasonDisconnectedFromPower;
    } else if (!allSessionsAllowMetal) {
        _metalUnavailableReason = sessionReason;
    } else if (allSessionsIdle) {
        _metalUnavailableReason = iTermMetalUnavailableReasonIdle;
    } else if (!numberOfSplitPanesIsReasonable) {
        _metalUnavailableReason = iTermMetalUnavailableReasonTooManyPanesReason;
    } else if (![_delegate tabCanUseMetal:self reason:&reason]) {
        _metalUnavailableReason = reason;
    } else if (_bounceMetal) {
        _metalUnavailableReason = iTermMetalUnavailableReasonScreensChanging;
    } else if ([self.delegate tabIsSwiping]) {
        _metalUnavailableReason = iTermMetalUnavailableReasonSwipingBetweenTabs;
    } else {
        _metalUnavailableReason = iTermMetalUnavailableReasonNone;
        allowed = YES;
    }
    const BOOL ONLY_KEY_WINDOWS_USE_METAL = NO;
    const BOOL isKey = [[[self realParentWindow] window] isKeyWindow];
    const BOOL satisfiesKeyRequirement = (isKey || !ONLY_KEY_WINDOWS_USE_METAL);
    if (!satisfiesKeyRequirement) {
        _metalUnavailableReason = iTermMetalUnavailableReasonNoFocus;
    }
    const BOOL foregroundTab = [self isForegroundTab];
    if (!foregroundTab) {
        _metalUnavailableReason = iTermMetalUnavailableReasonTabInactive;
    }
    BOOL useMetal = NO;
    if (allowed && satisfiesKeyRequirement && foregroundTab) {
        useMetal = [nonHiddenSessions allWithBlock:^BOOL(PTYSession *session) {
            return [session willEnableMetal];
        }];
        if (!useMetal) {
            DLog(@"Not enabling metal. A session failed in willEnableMetal.");
            _metalUnavailableReason = iTermMetalUnavailableReasonContextAllocationFailure;
        }
    }
    // The value, not its description, which can load the Settings window to name a setting.
    DLog(@"_metalUnavailableReason = %@", @(_metalUnavailableReason));
    if (useMetal != _lastUseMetalDecision || _metalUnavailableReason != _lastLoggedMetalUnavailableReason) {
        // Each change from off to on rebuilds every session's metal driver, so frequent changes
        // here are expensive. Log them so the retrospective debug log shows what is flapping (issue 13284).
        RLog(@"Tab %@ useMetal %@->%@ reason %@->%@",
             @(self.uniqueId),
             @(_lastUseMetalDecision),
             @(useMetal),
             @(_lastLoggedMetalUnavailableReason),
             @(_metalUnavailableReason));
        _lastUseMetalDecision = useMetal;
        _lastLoggedMetalUnavailableReason = _metalUnavailableReason;
    }
    [self.sessions enumerateObjectsUsingBlock:^(PTYSession * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        obj.useMetal = useMetal && [nonHiddenSessions containsObject:obj];
    }];
    [_delegate tab:self didSetMetalEnabled:useMetal];
}

- (void)metalSettingsDidChange:(NSNotification *)notification {
    [self bounceMetal];
}

- (void)tmuxDidFetchSetTitlesStringOption:(NSNotification *)notification {
    if (notification.object != tmuxController_) {
        return;
    }

    [self updateTmuxTitleMonitor];
}

// Metal is disabled when any note anywhere is visible because compositing NSViews over Metal
// is a horror and besides these are subviews of PTYTextView and I really don't
// want to invest any more in this little-used feature.
- (void)annotationVisibilityDidChange:(NSNotification *)notification {
    if ([iTermPreferences boolForKey:kPreferenceKeyUseMetal]) {
        [self updateUseMetal];
    }
}

- (void)preferenceDidChange:(iTermPreferenceDidChangeNotification *)notification {
    static NSSet<NSString *> *keysAffectingMetal;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keysAffectingMetal = [[NSSet alloc] initWithArray:@[ kPreferenceKeyUseMetal ]];
    });
    if ([keysAffectingMetal containsObject:notification.key]) {
        [self updateUseMetal];
    }
}

- (void)updateTmuxTitleMonitor {
    if (!self.isTmuxTab) {
        return;
    }
    if (tmuxController_.shouldSetTitles) {
        if (_tmuxTitleMonitor) {
            return;
        }
        [self installTmuxTitleMonitor];
    } else {
        if (!_tmuxTitleMonitor) {
            return;
        }
        [self uninstallTmuxTitleMonitor];
    }
}

- (void)bounceMetal {
    _bounceMetal = YES;
    [self updateUseMetal];
    _bounceMetal = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateUseMetal];
    });
}

#pragma mark - PTYSessionDelegate
// TODO: Move the rest of the delegate methods here.

- (BOOL)sessionTabHasMultipleDistinctTabColors {
    NSString *firstColor = nil;
    for (PTYSession *session in [self sessions]) {
        NSColor *tabColor = session.tabColor;
        if (!tabColor) {
            continue;
        }
        NSString *hex = tabColor.srgbHexString;
        if (!firstColor) {
            firstColor = hex;
        } else if (![firstColor isEqualToString:hex]) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)session:(PTYSession *)session shouldAllowDrag:(id<NSDraggingInfo>)sender {
    if ([[[sender draggingPasteboard] types] indexOfObject:@"com.iterm2.psm.controlitem"] != NSNotFound) {
        // Dragging a tab handle. Source is a PSMTabBarControl.
        PTYTab *theTab = (PTYTab *)[(NSTabViewItem *)[[[PSMTabDragAssistant sharedDragAssistant] draggedCell] representedObject] identifier];
        if ([[theTab sessions] containsObject:session] || [[theTab sessions] count] > 1) {
            DLog(@"shouldAllowDrag: source tab has multiple sessions - NO");
            return NO;
        }
        if (![[theTab activeSession] isCompatibleWith:session]) {
            // Can't have heterogeneous tmux controllers in one tab.
            DLog(@"shouldAllowDrag: active session incompatible %@", theTab.activeSession);
            return NO;
        }
    }
    return YES;
}

- (BOOL)session:(PTYSession *)session performDragOperation:(id<NSDraggingInfo>)sender {
    RLog(@"session:%@ performDragOperation:%@", session, sender);

    if (self.realParentWindow.layoutLocked) {
        DLog(@"Layout is locked, refusing drag operation");
        return NO;
    }

    // self is the destination tab. session is the session that's moving.
    if ([[[sender draggingPasteboard] types] indexOfObject:iTermMovePaneDragType] != NSNotFound) {
        if ([[MovePaneController sharedInstance] isMovingSession:session]) {
            if (self.tiledSessions.count == 1 && !self.realParentWindow.anyFullScreen && self.realParentWindow.movesWhenDraggedOntoSelf) {
                // If you dragged a session from a tab with split panes onto itself then do nothing.
                // But if you drag a session onto itself in a tab WITHOUT split panes, then move the
                // whole window.
                [[MovePaneController sharedInstance] moveWindowBy:[sender draggedImageLocation]];
            }
            // Regardless, we must say the drag failed because otherwise
            // draggedImage:endedAt:operation: will try to move the session to its own window.
            [[MovePaneController sharedInstance] setDragFailed:YES];
            return NO;
        }
        return [[MovePaneController sharedInstance] dropInSession:session
                                                             half:[session.view removeSplitSelectionView]
                                                          atPoint:[sender draggingLocation]];
    } else {
        // Drag a tab into a split
        PTYTab *theTab = (PTYTab *)[(NSTabViewItem *)[[[PSMTabDragAssistant sharedDragAssistant] draggedCell] representedObject] identifier];
        const BOOL moved = [[MovePaneController sharedInstance] dropTab:theTab
                                                              inSession:session
                                                                   half:[session.view removeSplitSelectionView]
                                                                atPoint:[sender draggingLocation]];
        if (moved) {
            [[MovePaneController sharedInstance] clearSession];
        }
        return moved;
    }
}

- (BOOL)sessionBelongsToTmuxTabWhoseSplitsAreBeingDragged {
    return _isDraggingSplitInTmuxTab;
}

- (BOOL)sessionBelongsToTabWhoseSplitsAreBeingDragged {
    return _numberOfSplitViewDragsInProgress > 0 || [self anyFloatingPaneIsBeingDragged];
}

- (void)sessionDoubleClickOnTitleBar:(PTYSession *)session {
    [self toggleMaximizeSession:session];
}

- (void)toggleMaximizeSession:(PTYSession *)session {
    iTermFloatingPaneView *floatingPane = self.isTmuxTab ? nil : [self floatingPaneForSession:session];
    if (floatingPane) {
        // A float maximizes within the floats: it fills the tab and moves behind the other floats,
        // which stay visible. The tiled layout is not involved.
        if (floatingPane.isMaximized) {
            [iTermFloatingPaneLayout unmaximizeFloatingPane:floatingPane session:session];
            [self bringFloatingPaneToFront:floatingPane];
        } else {
            [iTermFloatingPaneLayout maximizeFloatingPane:floatingPane session:session];
            [self sendFloatingPaneToBack:floatingPane];
        }
        // It shows the maximized indicator while maximized, as a tiled pane does.
        [session.textview requestDelegateRedraw];
        if (self.activeSession != session) {
            [self setActiveSession:session];
        }
        return;
    }
    if (session.isTmuxClient) {
        // A float can be active in front of the zoomed pane, tiled or floating. Toggling then
        // unzooms that pane: zooming the float would cover the window with it.
        PTYSession *target = session;
        if ([self sessionIsFloating:session]) {
            target = isMaximized_ ? [self sessionToMaximize] : ([self tmuxZoomedFloat] ?: session);
        }
        [target toggleTmuxZoom];
    } else if ([self hasMaximizedPane]) {
        [self unmaximize];
    } else {
        if (self.activeSession != session) {
            [self setActiveSession:session];
        }
        [self maximize];
    }
}

- (NSArray<PTYSession *> *)minimizedSessions {
    // The tiled sessions that maximizing took out of root_. With a float active, the maximized
    // pane is not the active session, so it cannot be inferred from that.
    NSArray<PTYSession *> *shown = [self _recursiveSessions:[NSMutableArray array] atNode:root_];
    return [[self tiledSessions] filteredArrayUsingBlock:^BOOL(PTYSession *session) {
        return ![shown containsObject:session];
    }];
}

- (NSUInteger)sessionPaneNumber:(PTYSession *)session {
    NSUInteger index = [self.sessions indexOfObject:session];
    if (index == NSNotFound) {
        return self.sessions.count;
    } else {
        // It must have just been added.
        return self.sessions.count - 1;
    }
}

- (void)sessionBackgroundColorDidChange:(PTYSession *)session {
    if (session.isTmuxClient) {
        [self updateFlexibleViewColors];
    }
    [self.delegate tabSessionDidChangeBackgroundColor:self];
    for (PTYSession *session in self.sessions) {
        [session.view updateColors];
    }
    [root_ setNeedsDisplay:YES];
}

- (void)sessionKeyLabelsDidChange:(PTYSession *)session {
    [_delegate tabKeyLabelsDidChangeForSession:session];
}

- (void)sessionCurrentDirectoryDidChange:(PTYSession *)session {
    if (session == self.activeSession) {
        [_delegate tabInvalidateProxyIcon:self];
    }
}

- (void)sessionCurrentHostDidChange:(PTYSession *)session {
    if (session == self.activeSession) {
        [_delegate tabInvalidateProxyIcon:self];
    }
}

- (void)sessionDidRestart:(PTYSession *)session {
    [self.delegate tab:self sessionDidRestart:session];
}

- (void)sessionProxyIconDidChange:(PTYSession *)session {
    if (session == self.activeSession) {
        [_delegate tabInvalidateProxyIcon:self];
    }
}

- (void)sessionRemoveSession:(PTYSession *)session {
    BOOL removeTab = (self.sessions.count == 1);
    [self removeSession:session];
    if (removeTab) {
        [_delegate tabRemoveTab:self];
    }
}

- (VT100GridSize)sessionTmuxSizeWithProfile:(Profile *)profile {
    // See discussion in issue 11810.
    const iTermOpenTmuxWindowsMode openWindowsMode = [iTermPreferences intForKey:kPreferenceKeyOpenTmuxWindowsIn];
    const BOOL useExistingWindowSize = (openWindowsMode == kOpenTmuxWindowsAsNativeTabsInExistingWindow);
    DLog(@"useExistingWindowSize=%@ useTmuxProfile=%@", @(useExistingWindowSize), @([iTermPreferences useTmuxProfile]));
    if ([iTermPreferences useTmuxProfile] && !useExistingWindowSize) {
        DLog(@"Return size from profile %@", profile);
        return VT100GridSizeMake([iTermProfilePreferences intForKey:KEY_COLUMNS inProfile:profile],
                                 [iTermProfilePreferences intForKey:KEY_ROWS inProfile:profile]);
    } else {
        NSSize frameSize = _containerView.frame.size;
        DLog(@"Compute size from frame %@", NSStringFromSize(frameSize));
        PTYSession *anySession = self.sessions.firstObject;

        NSSize contentSize = [PTYScrollView contentSizeForFrameSize:frameSize
                                            horizontalScrollerClass:nil
                                              verticalScrollerClass:[realParentWindow_ scrollbarShouldBeVisible] ? [[anySession.view.scrollview verticalScroller] class] : nil
                                                         borderType:anySession.view.scrollview.borderType
                                                        controlSize:NSControlSizeRegular
                                                      scrollerStyle:anySession.view.scrollview.scrollerStyle
                                                         rightExtra:[PTYSession desiredRightExtraForProfile:profile session:anySession]];
        NSSize cellSize = [PTYTab cellSizeForBookmark:profile];
        return VT100GridSizeMake((contentSize.width - [iTermPreferences sideMargins] * 2) / cellSize.width,
                                 (contentSize.height - [iTermPreferences topBottomMargins] * 2) / cellSize.height);
    }
}

- (void)sessionUpdateMetalAllowed {
    [self updateUseMetal];
}

- (void)sessionRebuildMetal {
    // The metal framebuffer pixel format is baked into the driver at creation, so
    // a session's HDR-cursor toggle requires a full teardown/rebuild. Reuse the
    // same off/on cycle used when a metal-affecting setting changes.
    [self bounceMetal];
}

- (void)sessionDidChangeMetalViewAlphaValue:(PTYSession *)session to:(CGFloat)newValue {
    [self.delegate tabDidChangeMetalViewVisibility:self];
}

- (void)sessionTransparencyDidChange {
    [self sessionUpdateMetalAllowed];
    [realParentWindow_ tabSessionDidChangeTransparency:self];
}

- (void)sessionDidClearScrollbackBuffer:(PTYSession *)session {
    [realParentWindow_ tabDidClearScrollbackBufferInSession:session];
}

- (iTermVariables *)sessionTabVariables {
    return _variables;
}

- (void)sessionDuplicateTab {
    if ([self isTmuxTab]) {
        RLog(@"Declining to dup tmux tab");
        return;
    }
    [parentWindow_ createDuplicateOfTab:self];
}

- (BOOL)anyFloatingPaneIsBeingDragged {
    for (iTermFloatingPaneView *pane in _floatingPanes) {
        if (pane.isDragging) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)sessionShouldAutoClose:(PTYSession *)session {
    // Closing a pane in the middle of a divider drag, or of a float's move or resize, pulls the
    // view out from under the drag. Close it when the drag ends instead.
    if (_numberOfSplitViewDragsInProgress == 0 && ![self anyFloatingPaneIsBeingDragged]) {
        return YES;
    }
    DLog(@"Close %@ when the drag ends", session);
    if (!_sessionsWaitingForDragToClose) {
        _sessionsWaitingForDragToClose = [NSMutableArray array];
    }
    if (![_sessionsWaitingForDragToClose containsObject:session]) {
        [_sessionsWaitingForDragToClose addObject:session];
    }
    return NO;
}

// After a drag: close the sessions that ended during it and would have closed then.
- (void)closeSessionsWaitingForDragToEnd {
    if (_numberOfSplitViewDragsInProgress > 0 || [self anyFloatingPaneIsBeingDragged] ||
        _sessionsWaitingForDragToClose.count == 0) {
        return;
    }
    NSArray<PTYSession *> *sessions = [_sessionsWaitingForDragToClose copy];
    [_sessionsWaitingForDragToClose removeAllObjects];
    // Let the drag finish unwinding before its view goes away.
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        for (PTYSession *session in sessions) {
            if (weakSelf && [weakSelf.sessions containsObject:session] && session.exited &&
                session.endAction == iTermSessionEndActionClose) {
                DLog(@"The drag is over, so close %@", session);
                [weakSelf closeSession:session];
            }
        }
    });
}

- (void)sessionDidChangeGraphic:(PTYSession *)session shouldShow:(BOOL)shouldShow image:(NSImage *)image {
    if (session == self.activeSession) {
        [self.delegate tabDidChangeGraphic:self
                                shouldShow:shouldShow
                                     image:image];
    }
}

- (PTYSession *)sessionWithGUID:(NSString *)guid {
    return [self.sessions it_objectPassingTest:^BOOL(PTYSession *session, NSUInteger index, BOOL *stop) {
        return [session.guid isEqualToString:guid];
    }];
}

- (NSView *)sessionContainerView:(PTYSession *)session {
    // The shared background image spans the whole tab. In a tmux tab the root can be smaller than
    // the tab, and a float can lie outside it.
    return _containerView;
}

- (void)sessionDraggingExited:(PTYSession *)session {
    if (_temporarilyUnmaximizedSessionGUID) {
        PTYSession *session = [self sessionWithGUID:_temporarilyUnmaximizedSessionGUID];
        if (session && !self.hasMaximizedPane) {
            [self setActiveSession:session];
            [self maximize];
        }
    }
    _temporarilyUnmaximizedSessionGUID = nil;
}

- (void)sessionDraggingEntered:(PTYSession *)session {
    if (self.hasMaximizedPane) {
        _temporarilyUnmaximizedSessionGUID = [[session guid] copy];
        [self unmaximize];
    }
}

- (BOOL)sessionShouldSendWindowSizeIOCTL:(PTYSession *)session {
    if ([[MovePaneController sharedInstance] dropping]) {
        return YES;
    }
    if ([[PSMTabDragAssistant sharedDragAssistant] dropping]) {
        return YES;
    }
    if ([[MovePaneController sharedInstance] isDragInProgress]) {
        return NO;
    }
    if ([[PSMTabDragAssistant sharedDragAssistant] isDragging]) {
        return NO;
    }
    return _temporarilyUnmaximizedSessionGUID == nil;
}

- (void)sessionDidInvalidateStatusBar:(PTYSession *)session {
    if (session == self.activeSession) {
        [_delegate tabDidInvalidateStatusBar:self];
    }
}

- (void)sessionAddSwiftyStringsToGraph:(iTermSwiftyStringGraph *)graph {
    [graph addSwiftyString:_tabTitleOverrideSwiftyString
            withFormatPath:iTermVariableKeyTabTitleOverrideFormat
            evaluationPath:iTermVariableKeyTabTitleOverride
                     scope:self.variablesScope];

    [self.realParentWindow tabAddSwiftyStringsToGraph:graph];
}

- (iTermVariableScope *)sessionTabScope {
    return self.variablesScope;
}

- (void)sessionDidReportSelectedTmuxPane:(PTYSession *)session {
    [_tmuxTitleMonitor updateOnce];
}

- (void)sessionDidUpdatePaneTitle:(PTYSession *)session {
    [_tmuxTitleMonitor updateOnce];
}

- (void)sessionDidChangeDesiredToolbarItems:(PTYSession *)session {
    // Showing/hiding the toolbar changes how much vertical space is available for cells, so a tmux
    // tab must renegotiate its window size; otherwise the grid keeps its old (toolbar-less) height
    // and renders rows behind the toolbar.
    [self updatePaneTitlesRenegotiatingTmuxSizeIfNeeded:@"sessionDidChangeDesiredToolbarItems"];
}

- (void)sessionDidSetWindowTitle:(NSString *)title {
    [self.delegate tabDidSetWindowTitle:self to:title];
}

- (void)sessionJobDidChange:(PTYSession *)session {
    [self.delegate tabHasNontrivialJobDidChange:self];
}

- (void)sessionEditActions {
    [self.delegate tabEditActions:self];
}

- (void)sessionEditSnippets {
    [self.delegate tabEditSnippets:self];
}

- (iTermImageWrapper *)sessionBackgroundImage {
    return [self.delegate tabBackgroundImage];
}

- (iTermBackgroundImageMode)sessionBackgroundImageMode {
    return [self.delegate tabBackgroundImageMode];
}

- (CGFloat)sessionBlend {
    return [self.delegate tabBlend];
}

- (void)sessionDidUpdatePreferencesFromProfile:(PTYSession *)session {
    if (session == self.activeSession) {
        // Background-image handling only concerns the active session.
        [self.delegate tabActiveSessionDidUpdatePreferencesFromProfile:self];
    }
    // Applying a reloaded profile can change a session's decoration (e.g. the title bar) as a side
    // effect of -updatePaneTitles, which changes how many rows fit. This delegate fires per session,
    // so don't gate on the active session: a background pane's reload must renegotiate too. The
    // helper resizes tmux only if -updatePaneTitles actually changed a pane's dimensions.
    [self updatePaneTitlesRenegotiatingTmuxSizeIfNeeded:@"sessionDidUpdatePreferencesFromProfile"];
}

- (void)session:(PTYSession *)session
setBackgroundImage:(iTermImageWrapper *)image
           mode:(iTermBackgroundImageMode)imageMode
backgroundColor:(NSColor *)backgroundColor {
    if (session != self.activeSession) {
        DLog(@"Inactive session tried to set the background image. Ignore it.");
        return;
    }
    [self.delegate tab:self setBackgroundImage:image mode:imageMode backgroundColor:backgroundColor];
}

- (id<iTermSwipeHandler>)sessionSwipeHandler {
    return self.delegate;
}

- (void)sessionDidResize:(PTYSession *)session {
    if (session != self.activeSession) {
        return;
    }
    [self.delegate tabActiveSessionDidResize:self];
}

- (BOOL)sessionPasswordManagerWindowIsOpen {
    return [self.delegate tabPasswordManagerWindowIsOpen];
}

- (BOOL)sessionShouldDragWindowByPaneTitleBar:(PTYSession *)session {
    if ([[self windowPanes] count] != 1) {
        return NO;
    }
    return [realParentWindow_ tabCanDragByPaneTitleBar];
}

- (void)sessionSubtitleDidChange:(PTYSession *)session {
    if (session != self.activeSession) {
        return;
    }
    [self _refreshLabels:nil];
}

- (iTermTabContentConfiguration *)sessionTabContentConfiguration {
    return [self.realParentWindow tabContentConfiguration];
}

- (void)sessionTabContentDidChange:(PTYSession *)session {
    if (session != self.activeSession) {
        return;
    }
    [_delegate tabDidChangeRichContent:self];
}

// PSMTabBarControlRepresentedObjectIdentifierProtocol. Rich content follows the
// active session, including in split panes. nil draws the classic title and
// subtitle.
- (NSArray<PSMTabRichLine *> *)psmTabRichLines {
    return self.activeSession.tabContentLines;
}

- (void)sessionTabStatusDidChange:(PTYSession *)session {
    DLog(@"sessionTabStatusDidChange: %@", session);
    if ([[iTermStatusPrioritySettings shared] isHighestPriorityFor:session.tabStatus.statusText]) {
        // A restored status isn't news, so it doesn't count toward the Dock badge.
        if (!session.tabStatusIsBeingRestored) {
            [[iTermDockBadgeController sharedInstance] sessionDidEnterWaiting:session.guid];
        }
    } else {
        [[iTermDockBadgeController sharedInstance] sessionDidLeaveWaiting:session.guid];
    }
    [self updateAggregatedTabStatus];
}

- (iTermSessionTabStatus *)aggregatedTabStatus {
    return _aggregatedTabStatus;
}

- (BOOL)tabStatusWaitingProminent {
    return _tabStatusWaitingProminent;
}

- (void)updateAggregatedTabStatus {
    [self updateAggregatedTabStatusMayRing:YES];
}

// mayRing is NO when the change isn't news, as when the user focuses another
// pane: the ring can go away but not appear.
- (void)updateAggregatedTabStatusMayRing:(BOOL)mayRing {
    iTermStatusPrioritySettings *settings = [iTermStatusPrioritySettings shared];
    PTYSession *winner = nil;
    // Lower priority value = higher priority. NSIntegerMax = no status.
    NSInteger winnerPriority = NSIntegerMax;

    // The focused (visible) pane takes precedence: whenever it has a status it
    // drives the tab subtitle, even if a sibling split pane holds a
    // higher-priority status. This keeps the subtitle in sync with the pane the
    // user is looking at instead of letting a background idle/waiting pane
    // override it on rank. Only when the focused pane has no status do we fall
    // back to the highest-priority status among the other panes so the subtitle
    // isn't empty. Peers that time-share a pane are not in -sessions (only the
    // swapped-in peer is), so a buried peer never competes here regardless.
    //
    // A snoozed status loses to an awake one, even the focused pane's:
    // otherwise the tab would show the status the user snoozed and hide the
    // one that's awake. With every status snoozed, the usual rule applies.
    iTermSessionStatusController *snoozeController = [iTermSessionStatusController instance];
    BOOL (^snoozed)(PTYSession *) = ^BOOL(PTYSession *session) {
        return [snoozeController isSnoozedSessionID:session.guid];
    };
    BOOL anyAwake = NO;
    for (PTYSession *session in [self sessions]) {
        if (session.tabStatus.hasActiveStatus && !snoozed(session)) {
            anyAwake = YES;
            break;
        }
    }
    PTYSession *active = self.activeSession;
    if (active.tabStatus.hasActiveStatus && (!anyAwake || !snoozed(active))) {
        winner = active;
        winnerPriority = [settings priorityFor:active.tabStatus.statusText];
    } else {
        for (PTYSession *session in [self sessions]) {
            if (!session.tabStatus.hasActiveStatus) {
                continue;
            }
            if (anyAwake && snoozed(session)) {
                continue;
            }
            NSInteger priority = [settings priorityFor:session.tabStatus.statusText];
            if (priority < winnerPriority) {
                winner = session;
                winnerPriority = priority;
            }
        }
    }

    NSInteger oldPriority = NSIntegerMax;
    if (_aggregatedTabStatus.hasActiveStatus) {
        oldPriority = [settings priorityFor:_aggregatedTabStatus.statusText];
    }

    if (winner) {
        _aggregatedTabStatus = [winner.tabStatus copyStatus];
    } else {
        [_aggregatedTabStatus clear];
    }

    // Update prominent flag — prominent when entering highest priority.
    if (winnerPriority == 0) {
        if (oldPriority != 0 && mayRing) {
            _tabStatusWaitingProminent = YES;
        }
    } else {
        _tabStatusWaitingProminent = NO;
    }

    [self updateIcon];
    [self _refreshLabels:nil];
    [_delegate tabDidChangeTabStatus:self];
}

- (void)session:(PTYSession *)session setFilter:(NSString *)filter {
    [self setFilter:filter inSession:session];
}

- (PTYSession *)sessionSyntheticSessionFor:(PTYSession *)live {
    for (PTYSession *session in self.sessions) {
        if (session.liveSession == live) {
            return session;
        }
    }
    return nil;
}

- (void)sessionClose:(PTYSession *)session {
    [self.delegate tab:self closeSession:session];
}

- (void)sessionProcessInfoProviderDidChange:(PTYSession *)session {
    if (session != self.activeSession) {
        return;
    }
    [self.delegate tabProcessInfoProviderDidChange:self];
}

- (VT100ScreenProgress)progress {
    const VT100ScreenProgress activeProgress = self.activeSession.screen.progress;
    if (VT100ScreenProgressIsVisible(activeProgress)) {
        return activeProgress;
    }
    for (PTYSession *session in self.sessions) {
        if (session == self.activeSession) {
            continue;
        }
        const VT100ScreenProgress progress = session.screen.progress;
        if (VT100ScreenProgressIsVisible(progress)) {
            return progress;
        }
    }
    return VT100ScreenProgressStopped;
}

- (void)session:(PTYSession *)session progressDidChange:(VT100ScreenProgress)progress {
    [self.delegate tab:self progressDidChange:self.progress];
}

- (void)sessionActivateSession:(PTYSession *)sessionToActivate
                    amongPeers:(PTYSessionPeerPort *)peerPort
                   moveToolbar:(BOOL)moveToolbar {
    RLog(@"sessionActivateSession: activate=%p moveToolbar=%d", sessionToActivate, moveToolbar);
    [self endStandInForPeerInPort:peerPort beforeActivatingSession:sessionToActivate];
    for (PTYSession *visiblePeer in [self sessions]) {
        if (visiblePeer != sessionToActivate && [visiblePeer sessionBelongsToPeers:peerPort]) {
            DLog(@"found visiblePeer=%p to swap", visiblePeer);
            if (moveToolbar) {
                [visiblePeer moveToolbarTo:sessionToActivate];
            }
            DLog(@"before swapSession: activate.view.frame=%@ scrollview.frame=%@",
                 NSStringFromRect(sessionToActivate.view.frame),
                 NSStringFromRect(sessionToActivate.view.scrollview.frame));
            [self swapSession:visiblePeer withBuriedSession:sessionToActivate];
            DLog(@"after swapSession: activate.view.frame=%@ scrollview.frame=%@",
                 NSStringFromRect(sessionToActivate.view.frame),
                 NSStringFromRect(sessionToActivate.view.scrollview.frame));
            break;
        }
    }
    if ([self.sessions containsObject:sessionToActivate]) {
        [self setActiveSession:sessionToActivate];
    }
    // Update layout for toolbar
    DLog(@"before updatePaneTitles");
    [self updatePaneTitles];
    DLog(@"after updatePaneTitles: activate.view.frame=%@ scrollview.frame=%@ grid=%dx%d",
         NSStringFromRect(sessionToActivate.view.frame),
         NSStringFromRect(sessionToActivate.view.scrollview.frame),
         sessionToActivate.columns, sessionToActivate.rows);
    if (!self.isTmuxTab) {
        const BOOL fit = [self fitSessionToCurrentViewSize:sessionToActivate];
        DLog(@"fitSessionToCurrentViewSize returned %d (grid is now %dx%d)",
             fit, sessionToActivate.columns, sessionToActivate.rows);
    }
    [sessionToActivate.view layoutContentsForNewlyActiveSession];
    DLog(@"end sessionActivateSession: scrollview.frame=%@",
         NSStringFromRect(sessionToActivate.view.scrollview.frame));
}

- (NSScriptObjectSpecifier *)objectSpecifier {
    return [self scriptingObjectSpecifier];
}

#pragma mark - iTermObject

- (iTermBuiltInFunctions *)objectMethodRegistry {
    if (!_methods) {
        _methods = [[iTermBuiltInFunctions alloc] init];
        iTermBuiltInMethod *method;
        method = [[iTermBuiltInMethod alloc] initWithName:@"set_title"
                                            defaultValues:@{}
                                                    types:@{ @"title": [NSString class] }
                                        optionalArguments:[NSSet set]
                                                  context:iTermVariablesSuggestionContextSession
                                   sideEffectsPlaceholder:@"[set_title]"
                                                   target:self
                                                   action:@selector(setTitleWithCompletion:title:)];
        [_methods registerFunction:method namespace:@"iterm2"];

        method = [[iTermBuiltInMethod alloc] initWithName:@"select_pane_in_direction"
                                            defaultValues:@{}
                                                    types:@{ @"direction": [NSString class] }
                                        optionalArguments:[NSSet set]
                                                  context:iTermVariablesSuggestionContextSession
                                   sideEffectsPlaceholder:@"[select_pane_in_direction]"
                                                   target:self
                                                   action:@selector(selectPaneInDirectionWithCompletion:direction:)];
        [_methods registerFunction:method namespace:@"iterm2"];
    }
    return _methods;
}

- (void)setTitleWithCompletion:(void (^)(id, NSError *))completion
                         title:(NSString *)title {
    RLog(@"%@: iterm2.set_title sets tab title override", self);
    [self setTitleOverride:title];
    completion(nil, nil);
}

- (void)selectPaneInDirectionWithCompletion:(void (^)(id, NSError *))completion
                                  direction:(NSString *)direction {
    PTYSession *activeSession = [self activeSession];
    PTYSession *session;
    if ([direction isEqualToString:@"left"]) {
        session = [self sessionLeftOf:activeSession];
    } else if ([direction isEqualToString:@"right"]) {
        session = [self sessionRightOf:activeSession];
    } else if ([direction isEqualToString:@"above"]) {
        session = [self sessionAbove:activeSession];
    } else if ([direction isEqualToString:@"below"]) {
        session = [self sessionBelow:activeSession];
    } else {
        NSError *error = [NSError errorWithDomain:@"com.iterm2.select-pane-in-direction"
                                             code:0
                                         userInfo:@{ NSLocalizedDescriptionKey: @"Invalid direction. Should be left, right, above or below." }];
        completion(nil, error);
        return;
    }
    if (!session) {
        completion(nil, nil);
        return;
    }
    [self setActiveSession:session];
    completion(session.guid, nil);
}

- (iTermVariableScope *)objectScope {
    return self.variablesScope;
}

#pragma mark - iTermUniquelyIdentifiable

- (NSString *)stringUniqueIdentifier {
    return _guid;
}

@end
