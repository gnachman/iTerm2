//
//  TmuxWindowOpener.m
//  iTerm
//
//  Created by George Nachman on 11/29/11.
//

#import "TmuxWindowOpener.h"
#import "DebugLogging.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermController.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermPreferences.h"
#import "iTermWarning.h"
#import "PseudoTerminal.h"
#import "PTYTab.h"
#import "ScreenChar.h"
#import "TmuxLayoutParser.h"
#import "TmuxStateParser.h"

NSString * const kTmuxWindowOpenerStatePendingOutput = @"pending_output";
NSString * const kTmuxWindowOpenerStateDeferredTokens = @"deferred_tokens";
NSString * const kTmuxWindowOpenerStateZoomed = @"zoomed";

NSString *const kTmuxWindowOpenerWindowOptionStyle = @"WindowStyle";
NSString *const kTmuxWindowOpenerWindowOptionStyleValueFullScreen = @"FullScreen";

@implementation TmuxHistory
- (instancetype)initWithData:(NSArray<NSData *> *)data rtlFound:(BOOL)rtlFound {
    self = [super init];
    if (self) {
        _rtlFound = rtlFound;
        _data = data;
    }
    return self;
}
@end

@implementation TmuxWindowOpener {
    int windowIndex_;
    NSString *name_;
    NSSize size_;
    NSString *layout_;
    int maxHistory_;
    TmuxGateway *gateway_;
    NSMutableDictionary *parseTree_;
    int pendingRequests_;
    __weak TmuxController *controller_;
    NSMutableDictionary<NSNumber *, TmuxHistory *> *histories_;
    NSMutableDictionary<NSNumber *, TmuxHistory *> *altHistories_;
    NSMutableDictionary *states_;
    PTYTab *tabToUpdate_;
    // Panes whose state is being fetched to create their sessions. See -[TmuxController willOpenPane:].
    NSMutableArray<NSNumber *> *_panesBeingOpened;
    id target_;
    SEL selector_;
    BOOL ambiguousIsDoubleWidth_;
}

@synthesize windowIndex = windowIndex_;
@synthesize name = name_;
@synthesize size = size_;
@synthesize layout = layout_;
@synthesize maxHistory = maxHistory_;
@synthesize gateway = gateway_;
@synthesize parseTree = parseTree_;
@synthesize controller = controller_;
@synthesize target = target_;
@synthesize selector = selector_;
@synthesize ambiguousIsDoubleWidth = ambiguousIsDoubleWidth_;

+ (BOOL)shouldApplySavedOriginUsingOriginalWindow:(BOOL)useOriginalWindow
                                      initialTabs:(NSInteger)initialTabs
                                          initial:(BOOL)initial
                                   isHotKeyWindow:(BOOL)isHotKeyWindow {
    if (isHotKeyWindow) {
        // A hotkey window's position comes from its profile (for example, top of screen), not
        // from where tmux last had a window.
        return NO;
    }
    return !useOriginalWindow || initialTabs < 2 || !initial;
}

+ (TmuxWindowOpener *)windowOpener {
    return [[TmuxWindowOpener alloc] init];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        histories_ = [[NSMutableDictionary alloc] init];
        altHistories_ = [[NSMutableDictionary alloc] init];
        states_ = [[NSMutableDictionary alloc] init];
        _panesBeingOpened = [[NSMutableArray alloc] init];
    }
    return self;
}

// Parses a layout string and corrects the pane geometry for this window's
// pane-border-status option, which tmux omits from the layout it sends control
// clients (issue 12925).
- (NSMutableDictionary *)parsedAdjustedLayoutFromString:(NSString *)layout {
    TmuxLayoutParser *parser = [TmuxLayoutParser sharedInstance];
    NSMutableDictionary *parseTree = [parser parsedLayoutFromString:layout];
    if (!parseTree) {
        return nil;
    }
    if (!parseTree[kLayoutDictWidthKey] && self.size.width > 0 && self.size.height > 0) {
        // With one float left, tmux makes it the layout's root, so the layout doesn't give the
        // window's size. list-windows did.
        parseTree[kLayoutDictWidthKey] = @(self.size.width);
        parseTree[kLayoutDictHeightKey] = @(self.size.height);
    }
    const iTermTmuxPaneBorderStatus status =
        [self.controller paneBorderStatusForWindow:self.windowIndex];
    return [parser parseTree:parseTree adjustedForPaneBorderStatus:status];
}

- (BOOL)openWindows:(BOOL)initial {
    RLog(@"openWindows initial=%d", (int)initial);
    if (!self.layout) {
        [gateway_ abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"WindowOpener.MissingLayout", nil, [NSBundle mainBundle], @"Can't open window: missing layout", @"Error shown when a tmux window cannot be opened because its layout is missing")]];
        return NO;
    }
    if ([[TmuxLayoutParser sharedInstance] layoutHasNoTiledPanes:self.layout]) {
        RLog(@"Not opening window %d because it has no tiled panes", self.windowIndex);
        return NO;
    }
    self.parseTree = [self parsedAdjustedLayoutFromString:self.layout];
    if (!self.parseTree) {
        [gateway_ abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"WindowOpener.ErrorParsingLayout", nil, [NSBundle mainBundle], @"Error parsing layout %@", @"Error shown when a tmux window layout string cannot be parsed; %@ is the raw layout"), self.layout]];
        return NO;
    }
    NSMutableArray *cmdList = [NSMutableArray array];
    DLog(@"Parse this tree: %@", self.parseTree);
    [[TmuxLayoutParser sharedInstance] depthFirstSearchParseTree:self.parseTree
                                                 callingSelector:@selector(appendRequestsForNode:toArray:)
                                                        onTarget:self
                                                      withObject:cmdList];
    if (self.zoomed.boolValue && ![self canKeepZoom]) {
        // Unzoom the window because there's no way to tell which window pane is zoomed in tmux 2.1.
        // tmux 2.2 and later send the visible layout, which names the zoomed pane, so with tmux
        // 3.3 and later the window stays zoomed (see -keepZoomOfNewWindowIfPossible). This is a
        // race condition because another client could change the window's zoom status at the same
        // time, causing a mess.
        [cmdList addObject:[self dictToToggleZoomForWindow]];
    }
    DLog(@"Depth-first search of parse tree gives command list %@", cmdList);
    [gateway_ sendCommandList:cmdList initial:initial];
    return YES;
}

- (void)unpauseWindowPanes:(NSArray<NSNumber *> *)windowPanes {
    if (!windowPanes.count) {
        return;
    }
    _unpausingWindowPanes = [windowPanes copy];
    NSMutableArray<NSDictionary *> *commands = [NSMutableArray array];
    for (NSNumber *wp in windowPanes) {
        [self appendRequestsForWindowPane:wp toArray:commands];
    }
    [gateway_ sendCommandList:commands];
}

- (BOOL)updateLayoutInTab:(PTYTab *)tab {
    DLog(@"updateLayoutInTab:%@ layout=%@", tab, self.layout);
    if (!self.layout) {
        RLog(@"Bad layout");
        return NO;
    }
    if (!self.controller) {
        RLog(@"No controller");
        return NO;
    }
    if (!self.gateway) {
        RLog(@"No gateway");
        return NO;
    }

    if ([[TmuxLayoutParser sharedInstance] layoutHasNoTiledPanes:self.layout]) {
        // The window's tiled panes are gone and only floating ones remain. Leave the tab as it is
        // until a layout with tiled panes arrives.
        RLog(@"Ignoring a layout with no tiled panes for window %d", self.windowIndex);
        return NO;
    }
    self.parseTree = [self parsedAdjustedLayoutFromString:self.layout];
    if (!self.parseTree) {
        RLog(@"Failed to create parse tree for %@", self.layout);
        [gateway_ abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"WindowOpener.ErrorParsingLayout", nil, [NSBundle mainBundle], @"Error parsing layout %@", @"Error shown when a tmux window layout string cannot be parsed; %@ is the raw layout"), self.layout]];
        return NO;
    }
    if (self.visibleLayout.length > 0) {
        self.visibleParseTree = [self parsedAdjustedLayoutFromString:self.visibleLayout];
        if (!self.visibleParseTree) {
            RLog(@"Failed to parse visible layout %@, soldiering on anyway", self.visibleLayout);
        }
    }
    NSSet *oldPanes = [NSSet setWithArray:[tab windowPanes]];
    NSMutableArray *cmdList = [NSMutableArray array];
    for (NSNumber *addedPane in [[TmuxLayoutParser sharedInstance] windowPanesInParseTree:self.parseTree]) {
        if (![oldPanes containsObject:addedPane]) {
            [self appendRequestsForWindowPane:addedPane
                                      toArray:cmdList];
        }
    }
    if (cmdList.count) {
        tabToUpdate_ = tab;
        [gateway_ sendCommandList:cmdList];
        DLog(@"Sending command list before setting layout: %@", cmdList);
        return NO;
    }
    [tab setTmuxLayout:self.parseTree
         visibleLayout:self.visibleParseTree
        tmuxController:controller_
                zoomed:_zoomed];
    return YES;
}

#pragma mark - Private

// This is called for each window pane via a DFS. It sends all commands needed
// to open a window.
- (id)appendRequestsForNode:(NSMutableDictionary *)node
                    toArray:(NSMutableArray *)cmdList {
    NSNumber *wp = [node objectForKey:kLayoutDictWindowPaneKey];
    DLog(@"Append requests for node: %@", node);
    [self appendRequestsForWindowPane:wp toArray:cmdList];
    return nil;  // returning nil means keep going with the DFS
}

- (void)appendRequestsForWindowPane:(NSNumber *)wp
                            toArray:(NSMutableArray *)cmdList {
    if (!_unpausingWindowPanes) {
        [self.controller willOpenPane:wp.intValue];
        [_panesBeingOpened addObject:wp];
    }
    [cmdList addObject:[self dictForRequestHistoryForWindowPane:wp alt:NO]];
    [cmdList addObject:[self dictForRequestHistoryForWindowPane:wp alt:YES]];
    [cmdList addObject:[self dictForDumpStateForWindowPane:wp]];
    [cmdList addObject:[self dictForGetPendingOutputForWindowPane:wp]];
    if (gateway_.pauseModeEnabled) {
        [cmdList addObject:[self dictToUnpauseWindowPane:wp]];
    }
    if (self.minimumServerVersion != nil &&
        [self.minimumServerVersion compare:[NSDecimalNumber decimalNumberWithString:@"3.1"]] != NSOrderedAscending) {
        [cmdList addObject:[self dictForGetUserVars:wp]];
    }
}

- (NSDictionary *)dictToUnpauseWindowPane:(NSNumber *)wp {
    // If tmux is too old to support pause mode, this does nothing.
    // If the pane isn't paused, this does nothing.
    // If we are unpausing the pane at the user's behest, this is obviously important.
    // The tricky case: if we got unpaused before accepting notifications, this unpauses the pane.
    // Its response calls -requestDidComplete, so count it. Otherwise the window opens before the
    // last panes' replies arrive and those panes get no state (issue 13300).
    ++pendingRequests_;
    DLog(@"Increment pending requests to %d", pendingRequests_);
    NSString *command = [NSString stringWithFormat:@"refresh-client -A '%%%@:continue'", wp];
    return [gateway_ dictionaryForCommand:command
                           responseTarget:self
                         responseSelector:@selector(requestDidComplete)
                           responseObject:nil
                                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

// A window that is zoomed in tmux opens unzoomed. When tmux says which pane is zoomed, ask for the
// layout again so the zoom is applied as it is when another client zooms the window. Older tmux
// doesn't say, so -openWindows: unzooms the window in tmux instead.
// tmux 2.2 and later name the zoomed pane in the visible layout, but with tmux 2.8 a pane zoomed
// this way kept stale content from before the zoom until its program redrew. tmux 3.3 is the
// oldest version where keeping the zoom was tested to work.
- (BOOL)canKeepZoom {
    return self.visibleLayout.length > 0 && [gateway_ versionAtLeastDecimalNumberWithString:@"3.3"];
}

- (void)keepZoomOfNewWindowIfPossibleWithVisibleParseTree:(NSDictionary *)visibleParseTree {
    if (!self.zoomed.boolValue || !visibleParseTree || ![self canKeepZoom]) {
        return;
    }
    DLog(@"Window %d is zoomed in tmux. Refresh its layout to zoom it here.", windowIndex_);
    [controller_ refreshLayoutOfWindow:windowIndex_];
}

- (NSDictionary *)dictToToggleZoomForWindow {
    ++pendingRequests_;
    DLog(@"Increment pending requests to %d", pendingRequests_);
    NSString *command = [NSString stringWithFormat:@"resize-pane -Z -t @%d", self.windowIndex];
    return [gateway_ dictionaryForCommand:command
                           responseTarget:self
                         responseSelector:@selector(requestDidComplete)
                           responseObject:nil
                                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (NSDictionary *)dictForGetPendingOutputForWindowPane:(NSNumber *)wp {
    ++pendingRequests_;
    DLog(@"Increment pending requests to %d", pendingRequests_);

    NSString *command = [NSString stringWithFormat:@"capture-pane -p -P -C -t \"%%%d\"", [wp intValue]];
    return [gateway_ dictionaryForCommand:command
                           responseTarget:self
                         responseSelector:@selector(getPendingOutputResponse:pane:)
                           responseObject:wp
                                    flags:kTmuxGatewayCommandWantsData | kTmuxGatewayCommandShouldTolerateErrors];
}

- (NSDictionary *)dictForGetUserVars:(NSNumber *)wp {
    ++pendingRequests_;
    DLog(@"Increment pending requests to %d", pendingRequests_);
    NSString *command = [NSString stringWithFormat:@"show-options -v -q -p -t %%%d @uservars",
                         [wp intValue]];
    return [gateway_ dictionaryForCommand:command
                           responseTarget:self
                         responseSelector:@selector(getUserVarsResponse:pane:)
                           responseObject:wp
                                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (NSDictionary *)dictForDumpStateForWindowPane:(NSNumber *)wp {
    ++pendingRequests_;
    DLog(@"Increment pending requests to %d", pendingRequests_);
    NSString *command = [NSString stringWithFormat:@"list-panes -t \"%%%d\" -F \"%@\"", [wp intValue],
                         [TmuxStateParser format]];
    return [gateway_ dictionaryForCommand:command
                           responseTarget:self
                         responseSelector:@selector(dumpStateResponse:pane:)
                           responseObject:wp
                                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (NSDictionary *)dictForRequestHistoryForWindowPane:(NSNumber *)wp
                                                 alt:(BOOL)alternate {
    ++pendingRequests_;
    DLog(@"Increment pending requests to %d", pendingRequests_);
    NSString *maybeN = @"";
    if (self.minimumServerVersion && [self.minimumServerVersion compare:[NSDecimalNumber decimalNumberWithString:@"3.1"]] != NSOrderedAscending) {
        maybeN = @"N";
    }
    NSString *command = [NSString stringWithFormat:@"capture-pane -peqJ%@ %@-t \"%%%d\" -S -%d",
                         maybeN,
                         (alternate ? @"-a " : @""), [wp intValue], self.maxHistory];
    return [gateway_ dictionaryForCommand:command
                           responseTarget:self
                         responseSelector:@selector(dumpHistoryResponse:paneAndAlternate:)
                           responseObject:[NSArray arrayWithObjects:
                                           wp,
                                           [NSNumber numberWithBool:alternate],
                                           nil]
                                    flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (void)didReceiveError {
    _errorCount += 1;
    if (pendingRequests_ - _errorCount == 0) {
        [self finishErroneously];
    }
}

- (void)didFinishOpeningPanes {
    if (_panesBeingOpened.count == 0) {
        return;
    }
    [self.controller didFinishOpeningPanes:_panesBeingOpened];
    [_panesBeingOpened removeAllObjects];
}

- (void)finishErroneously {
    [self didFinishOpeningPanes];
    if (self.target) {
        [self.target it_performNonObjectReturningSelector:self.selector
                                               withObject:self];
    }
    if (self.completion) {
        self.completion(windowIndex_);
    }
}

// Command response handler for dump-history
// info is an array: [window pane number, isAlternate flag]
- (void)dumpHistoryResponse:(NSString *)response
           paneAndAlternate:(NSArray *)info {
    if (!response) {
        [self didReceiveError];
        return;
    }

    NSNumber *wp = [info objectAtIndex:0];
    NSNumber *alt = [info objectAtIndex:1];
    // Lie and say it's the alternate screen because tmux doesn't support variation selector 16 yet.
    BOOL rtlFound = NO;
    NSArray<NSData *> *history = [[TmuxHistoryParser sharedInstance] parseDumpHistoryResponse:response
                                                                       ambiguousIsDoubleWidth:ambiguousIsDoubleWidth_
                                                                               unicodeVersion:self.unicodeVersion
                                                                              alternateScreen:YES
                                                                                     rtlFound:&rtlFound];
    if (history) {
        if ([alt boolValue]) {
            altHistories_[wp] = [[TmuxHistory alloc] initWithData:history rtlFound:rtlFound];
        } else {
            histories_[wp] = [[TmuxHistory alloc] initWithData:history rtlFound:rtlFound];
        }
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"WindowOpener.SeeConsoleForDetails", nil, [NSBundle mainBundle], @"See Console.app for details", @"Alert body directing the user to the macOS Console app for more information")
                                       actions:@[ iTermLocalizedOK() ]
                                     accessory:nil
                                    identifier:nil
                                   silenceable:kiTermWarningTypePersistent
                                       heading:NSLocalizedStringWithDefaultValue(@"WindowOpener.MalformedHistoryTitle", nil, [NSBundle mainBundle], @"Error: malformed history line from tmux.", @"Alert title shown when tmux sends a malformed scrollback history line")
                                        window:nil];
        });
    }
    [self requestDidComplete];
}

- (TmuxHistory *)historyLinesForWindowPane:(int)wp alternateScreen:(BOOL)altScreen {
    NSDictionary *dict = altScreen ? altHistories_ : histories_;
    return dict[@(wp)];
}

static BOOL IsOctalDigit(char c) {
    return c >= '0' && c <= '7';
}

static int OctalValue(const char *bytes) {
    int value = 0;
    for (int i = 0; i < 3; i++) {
        if (!IsOctalDigit(bytes[i])) {
            return -1;
        }
        value *= 8;
        value += bytes[i] - '0';
    }
    return value;
}

- (void)getPendingOutputResponse:(NSData *)response pane:(NSNumber *)wp {
    if (!response) {
        [self didReceiveError];
        return;
    }

    const char *bytes = response.bytes;
    NSMutableData *pending = [NSMutableData data];
    for (int i = 0; i < response.length; i++) {
        char c = bytes[i];

        // TODO: Fix tmux and update this code.
        if (c == '\\' &&
            response.length >= i + 4) {
            // tmux has a bug where control characters get escaped but backslashes do not.
            // Only accept octal values that are control codes to minimize the chance of problems.
            int octalValue = OctalValue(bytes + i + 1);
            if (octalValue >= 0 && octalValue < ' ') {
                i += 3;
                c = octalValue;
            }
        }
        [pending appendBytes:&c length:1];
    }

    NSMutableDictionary *state = [[states_ objectForKey:wp] mutableCopy];
    [state setObject:pending forKey:kTmuxWindowOpenerStatePendingOutput];
    [states_ setObject:state forKey:wp];
    [self requestDidComplete];
}

- (NSDictionary *)stateForWindowPane:(int)wp {
    return states_[@(wp)];
}

- (void)getUserVarsResponse:(NSString *)response pane:(NSNumber *)wp {
    if (!response) {
        [self didReceiveError];
        return;
    }

    if (wp) {
        [self.controller setEncodedUserVars:response forPane:wp.intValue];
    }
    [self requestDidComplete];
}

- (void)dumpStateResponse:(NSString *)response pane:(NSNumber *)wp {
    if (!response) {
        [self didReceiveError];
        return;
    }

    NSDictionary *state = [[TmuxStateParser sharedInstance] parsedStateFromString:response
                                                                        forPaneId:[wp intValue]
                                                                 workAroundTabBug:self.shouldWorkAroundTabBug];
    if (self.zoomed.boolValue && [self canKeepZoom]) {
        // Otherwise the window is unzoomed (see -openWindows:) or isn't being opened here.
        NSMutableDictionary *amended = [state mutableCopy];
        amended[kTmuxWindowOpenerStateZoomed] = @YES;
        state = amended;
    }
    [states_ setObject:state forKey:wp];
    [self requestDidComplete];
}

- (void)didResizePane:(NSString *)response {
    if (!response) {
        [self didReceiveError];
        return;
    }
    [self requestDidComplete];
}

// Returns the frontmost iTerm2 window that already shows a tab belonging to the
// given tmux controller, or nil if none does. Window order is front-to-back, so
// the first match is the topmost.
- (PseudoTerminal *)topmostTerminalHostingController:(TmuxController *)controller {
    for (NSWindow *window in [NSApp orderedWindows]) {
        if (!window.isVisible) {
            continue;
        }
        PseudoTerminal *term = [[iTermController sharedInstance] terminalForWindow:window];
        if (term && [[term uniqueTmuxControllers] containsObject:controller]) {
            return term;
        }
    }
    return nil;
}

// Output that arrived before the panes had sessions was dropped. Its effect on the screen is in
// the captured history, but some control sequences change state that only iTerm2 keeps. Hand
// those to the sessions about to be created from these states.
- (void)addDeferredTokensToStates {
    for (NSNumber *wp in [states_ allKeys]) {
        NSArray<VT100Token *> *tokens = [self.controller takeDeferredTokensForPane:wp.intValue];
        if (tokens.count == 0) {
            continue;
        }
        DLog(@"Pane %@ has %@ deferred tokens", wp, @(tokens.count));
        NSMutableDictionary *state = [states_[wp] mutableCopy];
        state[kTmuxWindowOpenerStateDeferredTokens] = tokens;
        states_[wp] = state;
    }
}

- (void)requestDidComplete {
    --pendingRequests_;
    if (_errorCount) {
        if (pendingRequests_ - _errorCount == 0) {
            [self finishErroneously];
            return;
        }
    }
    DLog(@"requestDidComplete. Pending requests is now %d", pendingRequests_);
    if (pendingRequests_ != 0) {
        return;
    }
    if (_unpausingWindowPanes) {
        [self.target it_performNonObjectReturningSelector:self.selector
                                               withObject:self];
        return;
    }
    [self addDeferredTokensToStates];
    [self didFinishOpeningPanes];
    NSWindowController<iTermWindowController> *term = nil;
    BOOL isNewWindow = NO;
    if (!tabToUpdate_) {
        RLog(@"Have no tab to update.");
        if (![self.profile[KEY_PREVENT_TAB] boolValue]) {
            term = [self.controller windowWithAffinityForWindowId:self.windowIndex];
            RLog(@"Term with affinity is %@", term);
        }
    } else {
        term = [tabToUpdate_ realParentWindow];
        RLog(@"Using window of tabToUpdate: %@", term);
    }
    const BOOL useOriginalWindow = [iTermPreferences intForKey:kPreferenceKeyOpenTmuxWindowsIn] == kOpenTmuxWindowsAsNativeTabsInExistingWindow;
    NSInteger initialTabs = term.tabs.count;
    if (!term) {
        if (self.initial && useOriginalWindow) {
            term = [gateway_ window];
            initialTabs = term.tabs.count;
            RLog(@"Use original window %@", term);
        }
        if (!term &&
            !self.initial &&
            self.anonymous) {
            const iTermOpenAnonymousTmuxWindowLocation location =
                [iTermAdvancedSettingsModel anonymousTmuxWindowsOpenInCurrentWindow];
            switch (location) {
                case iTermOpenAnonymousTmuxWindowLocationNewWindow:
                    // Leave term nil so a new window is created below.
                    break;

                case iTermOpenAnonymousTmuxWindowLocationFocusedWindow: {
                    PseudoTerminal *candidate = [[iTermController sharedInstance] currentTerminal];
                    if ([[candidate uniqueTmuxControllers] count] == 0 ||
                        [[candidate uniqueTmuxControllers] containsObject:controller_]) {
                        term = candidate;
                        initialTabs = term.tabs.count;
                        RLog(@"Use current window %@", term);
                    }
                    break;
                }

                case iTermOpenAnonymousTmuxWindowLocationTopmostSessionWindow: {
                    PseudoTerminal *candidate = [self topmostTerminalHostingController:controller_];
                    if (candidate) {
                        term = candidate;
                        initialTabs = term.tabs.count;
                        RLog(@"Use topmost window hosting this tmux session %@", term);
                    }
                    break;
                }
            }
        }
        if (!term) {
            RLog(@"Creating a new term with guid %@", self.windowGUID);
            term = [[iTermController sharedInstance] openTmuxIntegrationWindowUsingProfile:self.profile
                                                                          perWindowSetting:self.windowGUID ? self.perWindowSettings[self.windowGUID] : nil
                                                                            tmuxController:self.controller];
            if (self.newWindowBlock) {
                self.newWindowBlock(term.terminalGuid);
            }
            isNewWindow = YES;
            RLog(@"Opened a new window %@", term);
        }
    }
    NSMutableDictionary *parseTree = [self parsedAdjustedLayoutFromString:self.layout];
    if (!parseTree) {
        [gateway_ abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"WindowOpener.ErrorParsingLayout", nil, [NSBundle mainBundle], @"Error parsing layout %@", @"Error shown when a tmux window layout string cannot be parsed; %@ is the raw layout"), self.layout]];
        return;
    }
    NSMutableDictionary *visibleParseTree = nil;
    if (self.visibleLayout.length > 0) {
        visibleParseTree = [self parsedAdjustedLayoutFromString:self.visibleLayout];
        if (visibleParseTree) {
            [self decorateParseTree:visibleParseTree];
        } else {
            RLog(@"Failed to parse visible layout %@. Soldiering on anyway.", self.visibleLayout);
        }
    }
    DLog(@"Parse tree: %@", parseTree);
    [self decorateParseTree:parseTree];
    DLog(@"Decorated parse tree: %@", parseTree);
    NSValue *windowPos = nil;
    NSString *widStr = [@(windowIndex_) stringValue];
    if (tabToUpdate_) {
        DLog(@"Updating existing tab");
        [tabToUpdate_ setTmuxLayout:parseTree
                      visibleLayout:visibleParseTree
                     tmuxController:controller_
                             zoomed:_zoomed];
        [tabToUpdate_ setPerTabSettings:_perTabSettings[widStr]];
        if ([tabToUpdate_ updatedTmuxLayoutRequiresAdjustment]) {
            RLog(@"layout requires adjustment! fit the layout to windows");
            [controller_ fitLayoutToWindows];
        }
    } else {
        if (![self.controller window:windowIndex_]) {
            DLog(@"Calling loadTmuxLayout");
            // Safety valve: don't open an existing tmux window.
            [term loadTmuxLayout:parseTree
                   visibleLayout:visibleParseTree
                          window:windowIndex_
                  tmuxController:controller_
                            name:name_
                openInBackground:[self shouldOpenInBackground]];

            // Check if we know the position for the window
            NSArray *panes = [[TmuxLayoutParser sharedInstance] windowPanesInParseTree:parseTree];
            windowPos = [self.controller positionForWindowWithPanes:panes windowID:windowIndex_];

            // This is to handle the case where we couldn't create a window as
            // large as we were asked to (for instance, if the gateway is full-
            // screen).
            DLog(@"Calling windowDidResize: in case the window was smaller than we'd hoped");
            [controller_ windowDidResize:term];
            [self keepZoomOfNewWindowIfPossibleWithVisibleParseTree:visibleParseTree];

            // Check the window flags
            NSString *windowId = [NSString stringWithFormat:@"%d", windowIndex_];
            NSDictionary *flags = _windowOptions[windowId];
            NSString *style = flags[kTmuxWindowOpenerWindowOptionStyle];
            BOOL wantFullScreen = [style isEqual:kTmuxWindowOpenerWindowOptionStyleValueFullScreen];
            BOOL isFullScreen = [term anyFullScreen];
            if (wantFullScreen && !isFullScreen) {
                if (windowPos && !term.isHotKeyWindow) {
                    RLog(@"Set initial frame of tmux window %@ to %@", term, windowPos);
                    [[term window] setFrameOrigin:[windowPos pointValue]];
                    windowPos = nil;
                }
                if ([iTermAdvancedSettingsModel serializeOpeningMultipleFullScreenWindows]) {
                    [[iTermController sharedInstance] makeTerminalWindowFullScreen:term];
                } else {
                    [term toggleFullScreenMode:nil];
                }
            }
        } else {
            RLog(@"Not calling loadTmuxLayout");
        }
        PTYTab *tab = [self.controller window:windowIndex_];
        [tab setPerTabSettings:_perTabSettings[widStr]];
        iTermTmuxTabGroupMembership *membership = self.tabGroups[@(windowIndex_)];
        if (membership && tab.tabGroupID == nil) {
            iTermTmuxTabGroupMembership *parent = self.tabGroupParents[membership.groupID];
            DLog(@"Restore tab group %@ (parent %@) for window %d", membership.groupID, parent.groupID, windowIndex_);
            [[PseudoTerminal castFrom:tab.realParentWindow] addTab:tab
                                                  toTabGroupWithID:membership.groupID
                                                              name:membership.name
                                                             color:membership.color
                                                         collapsed:membership.collapsed
                                                   parentGroupID:parent.groupID
                                                      parentName:parent.name
                                                     parentColor:parent.color
                                                 parentCollapsed:parent.collapsed
                                                deferringExpansion:self.initial];
        }
    }
    if (self.target) {
        [self.target it_performNonObjectReturningSelector:self.selector
                                               withObject:self];
    }
    RLog(@"useOriginalWindow=%@ initialTabs=%@ initial=%@ windowPos=%@",
         @(useOriginalWindow), @(initialTabs), @(self.initial), windowPos);
    if (windowPos) {
        if ([TmuxWindowOpener shouldApplySavedOriginUsingOriginalWindow:useOriginalWindow
                                                            initialTabs:initialTabs
                                                                initial:self.initial
                                                         isHotKeyWindow:term.isHotKeyWindow]) {
            // Do this after calling the completion selector because it may affect the window's
            // frame (e.g., when burying a session and that causes the number of tabs to change).
            RLog(@"Set initial frame of tmux window %@ to %@", term, windowPos);
            [[term window] setFrameOrigin:[windowPos pointValue]];
        }
    }
    if (isNewWindow) {
        [[iTermController sharedInstance] didFinishCreatingTmuxWindow:(PseudoTerminal *)term];
    }
    if (self.completion) {
        self.completion(windowIndex_);
    }
}

// A window that tmux created on its own (for example, `tmux new-window` run in a pane) takes focus
// only if tmux made it the session's current window, so `new-window -d` opens it in the
// background. This is decided as late as possible because the current window may have changed
// while the window's contents were being fetched.
- (BOOL)shouldOpenInBackground {
    if ([iTermAdvancedSettingsModel tmuxWindowsOpenInBackground]) {
        return YES;
    }
    if (self.initial || !self.anonymous) {
        return NO;
    }
    const BOOL current = [self.controller windowIsCurrentInTmux:windowIndex_];
    RLog(@"Anonymous window @%d is current in tmux: %@", windowIndex_, @(current));
    return !current;
}

// Add info from command responses to leaf nodes of parse tree.
- (void)decorateParseTree:(NSMutableDictionary *)parseTree {
    [[TmuxLayoutParser sharedInstance] depthFirstSearchParseTree:parseTree
                                                 callingSelector:@selector(decorateWindowPane:)
                                                        onTarget:self
                                                      withObject:nil];
    if (self.manuallyOpened) {
        parseTree[kLayoutDictTabOpenedManually] = @YES;
    }
    if (self.tabIndex) {
        parseTree[kLayoutDictTabIndex] = self.tabIndex;
    }
    if (self.allInitialWindowsAdded) {
        parseTree[kLayoutDictAllInitialWindowsAdded] = @YES;
    }
}

// Callback for DFS of parse tree from decorateParseTree:
- (id)decorateWindowPane:(NSMutableDictionary *)parseTree {
    NSNumber *n = [parseTree objectForKey:kLayoutDictWindowPaneKey];
    if (!n) {
        return nil;
    }
    TmuxHistory *history = histories_[n];
    if (history) {
        [parseTree setObject:history forKey:kLayoutDictHistoryKey];
    }

    history = altHistories_[n];
    if (history) {
        [parseTree setObject:history forKey:kLayoutDictAltHistoryKey];
    }

    NSDictionary *state = [states_ objectForKey:n];
    if (state) {
        [parseTree setObject:state forKey:kLayoutDictStateKey];
    }

    NSDictionary *hotkey = [controller_ hotkeyForWindowPane:n.intValue];
    if (hotkey) {
        parseTree[kLayoutDictHotkeyKey] = hotkey;
    }

    if (self.tabColors[n]) {
        parseTree[kLayoutDictTabColorKey] = self.tabColors[n];
    }
    return nil;
}

@end
