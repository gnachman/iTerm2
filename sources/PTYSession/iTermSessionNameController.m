//
//  iTermSessionNameController.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/16/18.
//

#import "iTermSessionNameController.h"

#import "iTerm2SharedARC-Swift.h"

#import "DebugLogging.h"
#import "ITAddressBookMgr.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermAPIHelper.h"
#import "iTermBuiltInFunctions.h"
#import "iTermExpressionParser.h"
#import "iTermProfilePreferences.h"
#import "iTermScriptFunctionCall.h"
#import "iTermScriptHistory.h"
#import "iTermVariableReference.h"
#import "iTermVariableScope.h"
#import "NSArray+iTerm.h"
#import "NSObject+iTerm.h"

static NSString *const iTermSessionNameControllerStateKeyWindowTitleStack = @"window title stack";
static NSString *const iTermSessionNameControllerStateKeyIconTitleStack = @"icon title stack";
NSString *const iTermSessionNameControllerSystemTitleUniqueIdentifier = @"com.iterm2.system-title";

@interface iTermSessionNameController()
@end

@implementation iTermSessionFormattingDescriptor
@end

@implementation iTermSessionNameController {
    // The window title stack. Contains NSString and NSNull.
    NSMutableArray *_windowTitleStack;

    // The icon title stack. Contains NSString and NSNull.
    NSMutableArray *_iconTitleStack;

    NSString *_cachedEvaluation;
    NSString *_cachedBuiltInWindowTitleEvaluation;
    NSString *_lastPublishedPresentationName;
    // Set by -setNeedsUpdate so that the next evaluation publishes even if nothing
    // changed. Cleared by any publish.
    BOOL _needsRepublish;
    BOOL _needsUpdate;
    // YES while the delegate is being told about a new name. Observers of the
    // session's name variable can read a title accessor synchronously from inside
    // that callback; -updateIfNeeded must not start another evaluation then.
    BOOL _publishing;
    NSInteger _count;
    NSInteger _appliedCount;
    NSArray<iTermVariableReference *> *_refs;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(didRegisterSessionTitleFunc:)
                                                     name:iTermAPIDidRegisterSessionTitleFunctionNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setDelegate:(id<iTermSessionNameControllerDelegate>)delegate {
    _delegate = delegate;
    if (delegate) {
        [self setNeedsUpdate];
        [self updateIfNeeded];
    }
}

- (NSDictionary *)stateDictionary {
    return @{ iTermSessionNameControllerStateKeyWindowTitleStack: [_windowTitleStack it_arrayByReplacingOccurrencesOf:[NSNull null] with:@0] ?: @[],
              iTermSessionNameControllerStateKeyIconTitleStack: [_iconTitleStack it_arrayByReplacingOccurrencesOf:[NSNull null] with:@0] ?: @[] };
}

- (void)restoreNameFromStateDictionary:(NSDictionary *)state {
    _windowTitleStack = [[state[iTermSessionNameControllerStateKeyWindowTitleStack] it_arrayByReplacingOccurrencesOf:@0 with:[NSNull null]] mutableCopy];
    _iconTitleStack = [[state[iTermSessionNameControllerStateKeyIconTitleStack] it_arrayByReplacingOccurrencesOf:@0 with:[NSNull null]] mutableCopy];
    [self.delegate sessionNameControllerDidChangeWindowTitle];
}

- (NSString *)invocationForTitleProviderID:(NSString *)uniqueIdentifier {
    if ([uniqueIdentifier isEqualToString:iTermSessionNameControllerSystemTitleUniqueIdentifier]) {
        return @"iterm2.private.session_title(session: session.id)";
    }
    return [[iTermAPIHelper sessionTitleFunctions] it_objectPassingTest:^BOOL(iTermSessionTitleProvider *provider, NSUInteger index, BOOL *stop) {
        return [provider.uniqueIdentifier isEqualToString:uniqueIdentifier];
    }].invocation;
}

- (BOOL)usingBuiltInTitleProvider {
    NSString *uniqueIdentifier = self.delegate.sessionNameControllerUniqueIdentifier;
    return [uniqueIdentifier isEqualToString:iTermSessionNameControllerSystemTitleUniqueIdentifier];
}

// Synchronous evaluation updates _dependencies with all paths occurring in the title format.
- (void)evaluateInvocationSynchronously:(BOOL)sync
                     sideEffectsAllowed:(BOOL)sideEffectsAllowed
                             completion:(void (^)(NSString *presentationName))completion {
    __weak __typeof(self) weakSelf = self;
    iTermVariableScope *scope;
    iTermVariableRecordingScope *recordingScope;  // either nil or equal to scope
    if (sync) {
        recordingScope = [self.delegate.sessionNameControllerScope recordingCopy];
        // Deliberately no neverReturnNil on the recording scope: an earlier attempt
        // was a no-op, and enabling it would pass unresolved variables to the
        // title function as empty strings instead of omitting them.
        scope = recordingScope;
    } else {
        scope = self.delegate.sessionNameControllerScope;
    }
    NSString *uniqueIdentifier = self.delegate.sessionNameControllerUniqueIdentifier;
    if (!uniqueIdentifier) {
        [self didEvaluateInvocationWithResult:@""];
        completion(@"");
        return;
    }
    NSString *invocation = [self invocationForTitleProviderID:uniqueIdentifier];
    if (!invocation) {
        [self didEvaluateInvocationWithResult:@"…"];
        completion(@"…");
        return;
    }
    DLog(@"Evaluate “%@” for %@. Synchronously=%@", invocation, self.delegate, @(sync));
    [iTermScriptFunctionCall callFunction:invocation
                                  timeout:sync ? 0 : 30
                       sideEffectsAllowed:sideEffectsAllowed
                                    scope:scope
                               retainSelf:YES
                               completion:
     ^(NSString *possiblyEmptyResult, NSError *error, NSSet<NSString *> *missing) {
        DLog(@"Result of evaluating “%@” for %@ is possiblyEmptyResult=“%@”, error=“%@”, missing=“%@”.",
             invocation, self.delegate, possiblyEmptyResult, error, missing);
         NSString *result = [weakSelf valueForInvocation:invocation
                                              withResult:possiblyEmptyResult
                                                   error:error];
         if (error) {
             [weakSelf logError:error forInvocation:invocation];
         }
         if (!sync) {
             // Set presentation name to formatted title
             [weakSelf didEvaluateInvocationWithResult:result];
         }
         completion(result);
     }];
    if ([uniqueIdentifier isEqualToString:iTermSessionNameControllerSystemTitleUniqueIdentifier]) {
        // Do it again to get the window title. We know this completes synchronously.
        __block NSString *windowTitle = nil;
        [iTermScriptFunctionCall callFunction:@"iterm2.private.window_title(session: session.id)"
                                      timeout:0
                           sideEffectsAllowed:YES
                                        scope:scope
                                   retainSelf:YES
                                   completion:
         ^(NSString *possiblyEmptyResult, NSError *error, NSSet<NSString *> *missing) {
             windowTitle = [weakSelf valueForInvocation:invocation
                                             withResult:possiblyEmptyResult
                                                  error:error];
         }];
        // Same transient-blank protection as the session title: during a restoration
        // blip window_title can come back blank; keep the previously cached window
        // title instead of blanking the title bar. (This branch only runs for the
        // built-in provider, so no custom-provider empty value is suppressed here.)
        if (![self shouldSuppressBlankResult:windowTitle comparedToCached:_cachedBuiltInWindowTitleEvaluation]) {
            _cachedBuiltInWindowTitleEvaluation = windowTitle;
        }
    } else {
        _cachedBuiltInWindowTitleEvaluation = nil;
    }
    if (recordingScope) {
        // Add tmux variables we use for adding formatting.
        for (NSString *tmuxVariableName in @[ iTermVariableKeySessionTmuxClientName,
                                              iTermVariableKeySessionTmuxRole,
                                              iTermVariableKeySessionTmuxPaneTitle ]) {
            [scope valueForVariableName:tmuxVariableName];
        }
        for (iTermVariableReference *ref in _refs) {
            [ref removeAllLinks];
        }
        _refs = recordingScope.recordedReferences;
        for (iTermVariableReference *ref in _refs) {
            ref.onChangeBlock = ^{
                [weakSelf setNeedsReevaluation];
            };
        }
    }
}

- (BOOL)errorIsUnregisteredFunctionCall:(NSError *)error {
    return (error.code == iTermAPIHelperErrorCodeUnregisteredFunction &&
            [error.domain isEqual:iTermAPIHelperErrorDomain]);
}

- (void)logError:(NSError *)error forInvocation:(NSString *)invocation {
    NSString *message = [NSString stringWithFormat:@"Invoked “%@” to compute name for session. Failed with error:\n%@\n",
                         invocation,
                         [error localizedDescription]];
    NSString *detail = error.localizedFailureReason;
    if (detail) {
        message = [message stringByAppendingFormat:@"%@\n", detail];
    }
    NSString *connectionKey = error.userInfo[iTermAPIHelperFunctionCallErrorUserInfoKeyConnection];
    iTermScriptHistoryEntry *entry = [[iTermScriptHistory sharedInstance] entryWithIdentifier:connectionKey];
    if (!entry) {
        entry = [iTermScriptHistoryEntry globalEntry];
    }
    [entry addOutput:message completion:^{}];
    if ([self errorIsUnregisteredFunctionCall:error]) {
        [self logMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"SessionNameController.UnregisteredFunctionCall", nil, [NSBundle mainBundle], @"Could not make a function call into a script. Either its unique identifier changed (in which case you should update your settings in “%1$@”) or the script is not running. The failed invocation was:\n%2$@", @"Shown in the Script Console when a session title calls a script function that isn’t registered. The second placeholder is the failed function call. The first placeholder is the path to a setting in Settings, such as “Settings › Profiles › General › Title”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."), [iTermSettingsPath pathWithoutLoadingSettingsToReference:iTermSettingsPathReferenceTitleComponents], invocation]
              invocation:invocation];
    } else {
        [self logMessage:error.localizedDescription
              invocation:invocation];
    }
}

- (NSString *)valueForInvocation:(NSString *)invocation
                      withResult:(NSString *)possiblyEmptyResult
                           error:(NSError *)error {
    if (!error) {
        NSString *result = [possiblyEmptyResult stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (result.length == 0) {
            result = @" ";
        }
        return result;
    }

    const BOOL isUnregistered = [self errorIsUnregisteredFunctionCall:error];
    return isUnregistered ? @"…" : @"🐞";
}

- (void)logMessage:(NSString *)message invocation:(NSString *)invocation {
    NSError *invocationError = nil;
    NSString *signature = [iTermExpressionParser signatureForFunctionCallInvocation:invocation error:&invocationError];
    if (signature) {
        [[iTermAPIHelper sharedInstance] logToConnectionHostingFunctionWithSignature:signature
                                                                              string:message];
    } else {
        [[iTermAPIHelper sharedInstance] logToConnectionHostingFunctionWithSignature:nil
                                                                              format:@"Malformed invocation in session name controller. The invocation is:\n%@\nIt doesn't look like a function call! The parser said:\n%@",
         invocation,
         invocationError.localizedDescription];
    }
}

// The built-in title provider can transiently produce a blank result -- for example
// during window restoration, when the session momentarily can't be resolved from its
// id, so session_title returns nil/blank. Don't let that clobber a good cached title.
// This only applies to the built-in provider: a custom script/API title provider may
// return an empty string deliberately, which must be honored (not suppressed).
- (BOOL)shouldSuppressBlankResult:(NSString *)result comparedToCached:(NSString *)cached {
    if (![self usingBuiltInTitleProvider]) {
        return NO;
    }
    if (![self.delegate sessionNameControllerShouldSuppressEmptyTitle]) {
        // Only sessions that never legitimately have a blank title (browsers) suppress
        // it. Terminal sessions must honor an explicit clear (e.g. OSC 2).
        return NO;
    }
    NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    const BOOL newIsBlank = [[(result ?: @"") stringByTrimmingCharactersInSet:whitespace] length] == 0;
    const BOOL haveCached = [[(cached ?: @"") stringByTrimmingCharactersInSet:whitespace] length] > 0;
    return newIsBlank && haveCached;
}

- (void)didEvaluateInvocationWithResult:(NSString *)result {
    if ([self shouldSuppressBlankResult:result comparedToCached:_cachedEvaluation]) {
        DLog(@"Ignore blank evaluation result; keep %@", _cachedEvaluation);
        return;
    }
    if ([NSObject object:result isEqualToObject:_cachedEvaluation] &&
        [self publishedNameIsCurrentForEvaluation:result]) {
        // Nothing the delegate shows has changed, so skip its publish path, which
        // redraws the tab and posts notifications. Periodic reevaluation lands here
        // often: a job or path variable that the title observes changes without
        // changing the title.
        //
        // The window title isn't compared. The publish path doesn't set it:
        // -[PseudoTerminal setWindowTitle] reads -presentationWindowTitle when
        // -[PTYSession updateTitles] asks, and posts
        // PseudoTerminal.windowTitleDidChangeNotification once it is set.
        //
        // Skipping is safe because nothing relies on a repeated publish to catch up,
        // and -setNeedsUpdate (a new provider, delegate or profile) still forces one:
        // - session.name and session.presentationName already hold these values.
        // - The badge has its own observer on its inputs (-[PTYSession setBadgeFormat:]).
        // - iTermNameOfSessionDidChange rebuilds Window > Select Tab, which is also
        //   rebuilt whenever a window becomes key.
        // - Observers of PTYSessionPresentationNameDidChangeNotification (the Cockpit,
        //   the companion's session tree) read the session's current name. What else
        //   they show has its own notification: the window's title, a tab's title
        //   and a session's subtitle each change without the session's name.
        // - PTYTab recomputes its title from session.presentationName when its active
        //   session or its title override changes (-updateTabTitle).
        DLog(@"evaluation unchanged; not republishing %@", self.delegate);
        return;
    }
    _cachedEvaluation = [result copy];
    const BOOL wasPublishing = _publishing;
    _publishing = YES;
    [_delegate sessionNameControllerNameWillChangeTo:_cachedEvaluation];
    [self publishPresentationName];
    _publishing = wasPublishing;
}

// Publishes the formatted cached evaluation. This reads -formattedName: directly
// rather than -presentationSessionTitle: that accessor calls -updateIfNeeded first,
// and this runs from inside an evaluation's completion, where a pending
// -setNeedsReevaluation flag would start a nested evaluation and publish twice.
// The pending flag belongs to the main-queue hop that scheduled it.
- (void)publishPresentationName {
    NSString *presentationName = [self formattedName:_cachedEvaluation];
    _lastPublishedPresentationName = [presentationName copy];
    _needsRepublish = NO;
    const BOOL wasPublishing = _publishing;
    _publishing = YES;
    [_delegate sessionNameControllerPresentationNameDidChangeTo:presentationName];
    _publishing = wasPublishing;
}

// YES if the delegate already shows the name that publishing this evaluation would
// give it, and nothing has asked for a publish regardless.
- (BOOL)publishedNameIsCurrentForEvaluation:(NSString *)evaluation {
    if (_needsRepublish || !_lastPublishedPresentationName) {
        return NO;
    }
    return [[self formattedName:evaluation] isEqualToString:_lastPublishedPresentationName];
}

- (NSString *)presentationWindowTitle {
    [self updateIfNeeded];

    if ([self usingBuiltInTitleProvider] && _cachedBuiltInWindowTitleEvaluation) {
        // We're using a standard window title (not provided by a script). Use the window version of
        // the session title. This combines the OSC 0/2 window title (if any) with other title components.
        return [self formattedName:_cachedBuiltInWindowTitleEvaluation];
    } else if (self.windowNameFromVariable) {
        // Using a custom title provider and there's an OSC 0/OSC 2 window title set. That overrides
        // the title provider's value. Some day I should add support for window title providers, but
        // for now they are just *session* title providers.
        return [self formattedName:self.windowNameFromVariable];
    } else {
        // Either we're using a builtin title provider but haven't cached it for some reason (this
        // should not happen), or there's a custom title provider not overridden by OSC 0/OSC 2.
        // Finally, if lots of impossible things happen return Unnamed so we
        // can correlate bug reports with this comment. Hi, future me.
        return [self formattedName:_cachedEvaluation ?: @"Unnamed"];
    }
}

- (NSString *)presentationSessionTitle {
    [self updateIfNeeded];
    return [self formattedName:_cachedEvaluation];
}

#pragma mark - Stacks

- (void)pushWindowTitle {
    if (!_windowTitleStack) {
        // initialize lazily
        _windowTitleStack = [[NSMutableArray alloc] init];
    }
    id title = self.windowNameFromVariable;
    if (!title) {
        // if current title is nil, treat it as an empty string.
        title = [NSNull null];
    }
    // push it
    [_windowTitleStack addObject:title];
    DLog(@"Pushed window title. Stack is now %@", _windowTitleStack);
}

- (NSString *)popWindowTitle {
    // Ignore if title stack is nil or stack count == 0
    NSUInteger count = [_windowTitleStack count];
    if (count > 0) {
        // pop window title
        id result = [_windowTitleStack objectAtIndex:count - 1];
        [_windowTitleStack removeObjectAtIndex:count - 1];
        DLog(@"Popped window title %@. Stack is now %@", result, _windowTitleStack);
        return [result nilIfNull];
    } else {
        return nil;
    }
}

- (void)pushIconTitle {
    if (!_iconTitleStack) {
        // initialize lazily
        _iconTitleStack = [[NSMutableArray alloc] init];
    }
    iTermVariableScope *scope = [self.delegate sessionNameControllerScope];
    id title = [scope valueForVariableName:iTermVariableKeySessionIconName];
    if (!title) {
        // if current icon title is nil, treat it as an empty string.
        title = [NSNull null];
    }
    // push it
    [_iconTitleStack addObject:title];
    DLog(@"Pushed icon title. Stack is now %@", _iconTitleStack);
}

- (NSString *)popIconTitle {
    // Ignore if icon title stack is nil or stack count == 0.
    NSUInteger count = [_iconTitleStack count];
    if (count > 0) {
        // pop icon title
        NSString *result = [_iconTitleStack objectAtIndex:count - 1];
        [_iconTitleStack removeObjectAtIndex:count - 1];
        DLog(@"Popped icon title %@. Stack is now %@", result, _iconTitleStack);
        return [result nilIfNull];
    } else {
        return nil;
    }
}

#pragma mark - Private

- (NSString *)windowNameFromVariable {
    iTermVariableScope *scope = [self.delegate sessionNameControllerScope];
    return [scope valueForVariableName:iTermVariableKeySessionWindowName];
}

- (NSString *)formattedName:(NSString *)base {
    iTermSessionFormattingDescriptor *descriptor = [self.delegate sessionNameControllerFormattingDescriptor];
    if (descriptor.isTmuxGateway) {
        return [NSString stringWithFormat:@"[%@%@ %@]", [iTermAdvancedSettingsModel tmuxTitlePrefix], base, descriptor.tmuxClientName];
    }
    if (descriptor.haveTmuxController) {
        // There won't be a valid job name, and the profile name is always tmux, so just show the
        // window name. This is confusing: this refers to the name of a tmux window, which is
        // equivalent to an iTerm2 tab. It is reported to us by tmux. We ignore the base name
        // because the real name comes from the server and that's all we care about.
        if (self.delegate.sessionNameControllerUniqueIdentifier) {
            // Using a custom title provider.
            return [NSString stringWithFormat:@"%@%@", [iTermAdvancedSettingsModel tmuxTitlePrefix], base];
        } else {
            return [NSString stringWithFormat:@"%@%@", [iTermAdvancedSettingsModel tmuxTitlePrefix], descriptor.tmuxWindowName];
        }
    }
    return base;
}

// -formattedName: applies the tmux decoration on top of the cached base name, so
// the descriptor can change -- a session acquires or loses a tmux controller --
// while the base name stays the same. Re-format the cached name and publish it if
// it differs from what was published last. Issue 13072.
//
// -evaluateInvocationSynchronously: calls this from its "base name unchanged"
// arm, so any descriptor change that also touches an observed variable (the tmux
// client name, role, or pane title) is picked up by the reevaluation the
// recording scope schedules. PTYSession also calls it directly where the visible
// title should change in the same turn rather than a main-queue hop later.
- (void)formattingDescriptorDidChange {
    if (!_cachedEvaluation) {
        // Nothing to re-format. The first evaluation will use the new descriptor.
        return;
    }
    if ([self publishedNameIsCurrentForEvaluation:_cachedEvaluation]) {
        // Installing a tmux controller on every pane of a freshly loaded layout
        // comes through here once per pane; don't run the delegate's publish
        // path when nothing visible changed.
        DLog(@"formatted name unchanged %@", self.delegate);
        return;
    }
    [self publishPresentationName];
}

// Forces sync followed by async eval. Use this when the invocation changes.
- (void)setNeedsUpdate {
    // Whatever changed may be something the delegate reads while publishing (a new
    // delegate, profile or provider), so publish once even if the title is the same.
    _needsRepublish = YES;
    [self evaluateInvocationSynchronously:YES];
    [self setNeedsReevaluation];
}

// Forces only an async eval. Use this when inputs to the invocation change.
- (void)setNeedsReevaluation {
    _needsUpdate = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_needsUpdate) {
            [self updateIfNeeded];
        }
    });
}

- (void)updateIfNeeded {
    if (_publishing) {
        // Re-entered from a delegate callback: an observer of the session's name
        // variable read a title accessor. The cache is already current, and if an
        // observer flagged a reevaluation, the main-queue hop that
        // -setNeedsReevaluation scheduled will run it. Starting one here would
        // nest an evaluation inside a publish and publish twice for one change.
        DLog(@"updateIfNeeded re-entered during publish; deferring %@", self.delegate);
        return;
    }
    if (!_cachedEvaluation) {
        _needsUpdate = YES;
    }
    if (!_needsUpdate) {
        return;
    }
    _needsUpdate = NO;
    if (!_cachedEvaluation) {
        [self evaluateInvocationSynchronously:YES];
    }
    [self evaluateInvocationSynchronously:NO];
}

- (void)evaluateInvocationSynchronously:(BOOL)synchronous {
    __weak __typeof(self) weakSelf = self;
    NSInteger count = ++_count;
    [self evaluateInvocationSynchronously:synchronous sideEffectsAllowed:NO completion:^(NSString *presentationName) {
        DLog(@"evaluation (sync=%@) finished with value %@. %@", @(synchronous), presentationName, weakSelf.delegate);
        __strong __typeof(self) strongSelf = weakSelf;
        if (strongSelf) {
            if (strongSelf->_appliedCount > count) {
                // A later async evaluation has already completed. Don't overwrite it.
                DLog(@"ignore result %@", strongSelf.delegate);
                return;
            }
            strongSelf->_appliedCount = count;
            if ([strongSelf shouldSuppressBlankResult:presentationName comparedToCached:strongSelf->_cachedEvaluation]) {
                DLog(@"Ignore blank evaluation; keep %@", strongSelf->_cachedEvaluation);
                return;
            }
            // Every completion path hands back a non-nil string: the early
            // returns above pass literals and -valueForInvocation:withResult:error:
            // never returns nil.
            ITAssertWithMessage(presentationName != nil, @"nil presentation name from %@", strongSelf.delegate);
            if ([NSObject object:strongSelf->_cachedEvaluation isEqualToObject:presentationName]) {
                // The base name is unchanged, but this reevaluation may have been
                // scheduled because an observed tmux variable changed, and the
                // formatting descriptor with it. Publish if the decorated name
                // differs from the last one published; otherwise nothing changed.
                DLog(@"result is unchanged %@", strongSelf.delegate);
                [strongSelf formattingDescriptorDidChange];
                return;
            }
            // Publish through the shared path rather than notifying the delegate
            // here. The asynchronous arm of -evaluateInvocationSynchronously:
            // sideEffectsAllowed:completion: already calls this, so the two arms
            // used to disagree: this one published the raw cached evaluation as
            // the presentation name, skipping -formattedName: (so a tmux session's
            // decoration was missing) and never calling
            // -sessionNameControllerNameWillChangeTo:, so the session's name
            // variable went stale until an async evaluation landed. Both matter:
            // PTYTab falls back to -[PTYSession name] when it has no tab title of
            // its own. Issue 13072.
            DLog(@"Notify delegate %@", strongSelf.delegate);
            [strongSelf didEvaluateInvocationWithResult:presentationName];
        }
    }];
}

#pragma mark - Notifications

- (void)didRegisterSessionTitleFunc:(NSNotification *)notification {
    _cachedEvaluation = nil;  // Force references to be recomputed
    [self setNeedsReevaluation];
}

@end

