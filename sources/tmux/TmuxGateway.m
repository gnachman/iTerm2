//
//  TmuxGateway.m
//  iTerm
//
//  Created by George Nachman on 11/27/11.
//

#import "TmuxGateway.h"

#import "iTerm2SharedARC-Swift.h"
#import "iTermApplicationDelegate.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermWarning.h"
#import "TmuxController.h"
#import "NSArray+iTerm.h"
#import "NSStringITerm.h"
#import "RegexKitLite.h"
#import "VT100Token.h"

NSString * const kTmuxGatewayErrorDomain = @"kTmuxGatewayErrorDomain";;

//#define TMUX_VERBOSE_LOGGING
#ifdef TMUX_VERBOSE_LOGGING
#define TmuxLog NSLog
#else
#define TmuxLog DLog
#endif

static NSString *kCommandTarget = @"target";
static NSString *kCommandSelector = @"sel";
static NSString *kCommandString = @"string";
static NSString *kCommandObject = @"object";
static NSString *kCommandIsInitial = @"isInitial";
static NSString *kCommandFlags = @"flags";
static NSString *kCommandId = @"id";
static NSString *kCommandIsInList = @"inList";
static NSString *kCommandIsLastInList = @"lastInList";
static NSString *kCommandTimestamp = @"timestamp";

@interface iTermTmuxSubscriptionHandle()
@property (nonatomic, readonly) NSString *identifier;
@property (nonatomic, readonly) void (^block)(NSString *, NSArray<NSString *> *);
@property (nonatomic) BOOL initialized;

- (instancetype)initWithBlock:(void (^)(NSString *, NSArray<NSString *> *))block NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (void)setValue:(NSString *)value arguments:(NSArray<NSString *> *)args;
@end

@implementation iTermTmuxSubscriptionHandle

- (instancetype)initWithBlock:(void (^)(NSString *, NSArray<NSString *> *))block {
    self = [super init];
    if (self) {
        static NSInteger next = 1;
        _identifier = [NSString stringWithFormat:@"it2_%@", @(next++)];
        _block = [block copy];
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p id=%@>", NSStringFromClass(self.class), self, _identifier];
}

- (void)setValue:(NSString *)value arguments:(NSArray<NSString *> *)args {
    self.block(value, args);
}

- (void)setValid {
    _isValid = YES;
}

@end

@implementation TmuxGateway {
    // Set to YES when the remote host closed the connection. We won't send commands when this is
    // set.
    BOOL disconnected_;

    // Every window's layout, which also changes without a %layout-change (focus raising a floating
    // pane, another client moving one), and the last value seen per window.
    iTermTmuxSubscriptionHandle *_layoutSubscription;
    NSMutableDictionary<NSNumber *, NSString *> *_subscribedLayouts;

    // Data from parsing an incoming command
    ControlCommand command_;

    NSMutableArray *commandQueue_;  // NSMutableDictionary objects
    NSMutableString *currentCommandResponse_;
    NSMutableDictionary *currentCommand_;  // Set between %begin and %end
    NSMutableData *currentCommandData_;

    BOOL acceptNotifications_;  // Initially NO. When YES, respond to notifications.
    NSMutableString *strayMessages_;

    // When we get the first %begin-%{end,error} we notify the delegate. Until that happens, this is
    // set to NO.
    BOOL _initialized;
    NSMutableDictionary<NSString *, iTermTmuxSubscriptionHandle *> *_subscriptions;
    int _sessionID;  // -1 if uninitialized
    BOOL _canWrite;
    NSMutableString *_writeQueue;
    NSInteger _unresponsivenessGeneration;
    NSInteger _unresponsivenessBoundary;
    NSInteger _tokenExecutionPauseCount;
    NSMutableArray<VT100Token *> *_pausedTokens;
}

@synthesize delegate = delegate_;
@synthesize acceptNotifications = acceptNotifications_;
@synthesize detachSent = detachSent_;

- (instancetype)initWithDelegate:(id<TmuxGatewayDelegate>)delegate dcsID:(NSString *)dcsID {
    self = [super init];
    if (self) {
        delegate_ = delegate;
        commandQueue_ = [[NSMutableArray alloc] init];
        strayMessages_ = [[NSMutableString alloc] init];
        _subscriptions = [[NSMutableDictionary alloc] init];
        _writeQueue = [NSMutableString string];
        _dcsID = [dcsID copy];
        _sessionID = -1;
        _newline = @"\r";
    }
    return self;
}

- (void)abortWithErrorMessage:(NSString *)message {
    [self abortWithErrorMessage:[NSString stringWithFormat:@"%@", message]
                          title:NSLocalizedStringWithDefaultValue(@"TmuxGateway.ProblemTitle", nil, [NSBundle mainBundle], @"tmux Reported a Problem", @"Title of an alert shown when tmux reports a problem")];
}

// TODO: be more forgiving of errors.
- (void)abortWithErrorMessage:(NSString *)message title:(NSString *)title {
    // This can run in a side-effect and it's not safe to start a runloop in a side effect.
    dispatch_async(dispatch_get_main_queue(), ^{
        [iTermWarning showWarningWithTitle:message
                                   actions:@[ iTermLocalizedOK() ]
                                 accessory:nil
                                identifier:nil
                               silenceable:kiTermWarningTypePersistent
                                   heading:title
                                    window:nil];
    });
    [self detach];
    [delegate_ tmuxHostDisconnected:[_dcsID copy]];  // Force the client to quit
    [self failCommandsThatWillNeverBeAnswered];
}

- (void)doubleAttachDetectedForSessionGUID:(NSString *)sessionGuid {
    [self.delegate tmuxDoubleAttachForSessionGUID:sessionGuid];
}

- (NSData *)decodeEscapedOutput:(const char *)bytes
{
    NSMutableData *data = [NSMutableData data];
    unsigned char c;
    for (int i = 0; bytes[i]; i++) {
        c = bytes[i];
        if (c < ' ') {
            continue;
        }
        if (c == '\\') {
            // Read exactly three bytes of octal values, or else set c to '?'.
            c = 0;
            for (int j = 0; j < 3; j++) {
                i++;
                // Ignore \r's that the line driver sprinkles in at its pleasure.
                while (bytes[i] == '\r') {
                    i++;
                }
                if (bytes[i] < '0' || bytes[i] > '7') {
                    c = '?';
                    i--;  // Back up in case bytes[i] is a null; we don't want to go off the end.
                    break;
                }
                c *= 8;
                c += bytes[i] - '0';
            }
        }
        [data appendBytes:&c length:1];
    }
    return data;
}

// %extended-output %<pane id> <latency> [more args?] : <data...><newline>
- (void)parseExtendedOutputCommandData:(NSData *)input {
    // Null terminate so we can do some string parsing without too much pain.
    NSMutableData *data = [NSMutableData dataWithData:input];
    [data appendBytes:"" length:1];

    // This one is tricky to parse because the string version of the command could have bogus UTF-8.
    // 3.1 and earlier:
    //   %output %<pane id> <data...><newline>
    // 3.2 and later, when pause mode is enabled:
    //   %output %<pane id> <latency> <data...><newline>
    const char *command = [data bytes];
    char *space = strchr(command, ' ');
    if (!space) {
        [self parsingFailedForCommand:command];
        return;
    }
    const char *outputCommand = "%extended-output";
    if (strncmp(outputCommand, command, strlen(outputCommand))) {
        [self parsingFailedForCommand:command];
        return;
    }

    // Pane ID
    const char *paneId = space + 1;
    if (*paneId != '%') {
        [self parsingFailedForCommand:command];
        return;
    }
    paneId++;
    space = strchr(paneId, ' ');
    if (!space) {
        [self parsingFailedForCommand:command];
        return;
    }
    char *endptr = NULL;
    int windowPane = strtol(paneId, &endptr, 10);
    if (windowPane < 0 || endptr != space) {
        [self parsingFailedForCommand:command];
        return;
    }

    // Latency
    const char *latency = space + 1;
    space = strchr(latency, ' ');
    if (!space) {
        [self parsingFailedForCommand:command];
        return;
    }
    endptr = NULL;
    NSNumber *ms = @(strtoll(latency, &endptr, 10));
    ms = @(ms.doubleValue / 1000.0);
    if (endptr != space) {
        [self parsingFailedForCommand:command];
        return;
    }

    // Skip unknown params
    const char *colon = strchr(space + 1, ':');
    if (!colon) {
        [self parsingFailedForCommand:command];
        return;
    }
    if (colon[1] != ' ') {
        [self parsingFailedForCommand:command];
        return;
    }

    const char *encodedData = colon + 2;

    // Payload
    NSData *decodedData = [self decodeEscapedOutput:encodedData];

    TmuxLog(@"Run tmux command: \"%%extended-output \"%%%d\" %@ %.*s",
            windowPane, ms, (int)[decodedData length], (const char *)[decodedData bytes]);

    [delegate_ tmuxReadTask:decodedData windowPane:windowPane latency:ms];
}

- (void)parsingFailedForCommand:(const char *)command {
    [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.MalformedOutputCommand", nil, [NSBundle mainBundle], @"Malformed command (expected %%num data): \"%s\"", @"Error shown when tmux sends a malformed output command"), command]];
}

// %output %<pane id> <data...><newline>
- (void)parseOutputCommandData:(NSData *)input {
    // Null terminate so we can do some string parsing without too much pain.
    NSMutableData *data = [NSMutableData dataWithData:input];
    [data appendBytes:"" length:1];

    // This one is tricky to parse because the string version of the command could have bogus UTF-8.
    const char *command = [data bytes];
    char *space = strchr(command, ' ');
    if (!space) {
        [self parsingFailedForCommand:command];
        return;
    }
    const char *outputCommand = "%output";
    if (strncmp(outputCommand, command, strlen(outputCommand))) {
        [self parsingFailedForCommand:command];
        return;
    }

    // Pane ID
    const char *paneId = space + 1;
    if (*paneId != '%') {
        [self parsingFailedForCommand:command];
        return;
    }
    paneId++;
    space = strchr(paneId, ' ');
    if (!space) {
        [self parsingFailedForCommand:command];
        return;
    }
    char *endptr = NULL;
    int windowPane = strtol(paneId, &endptr, 10);
    if (windowPane < 0 || endptr != space) {
        [self parsingFailedForCommand:command];
        return;
    }

    // Payload
    NSData *decodedData = [self decodeEscapedOutput:space + 1];

    TmuxLog(@"Run tmux command: \"%%output \"%%%d\" %.*s",
            windowPane, (int)[decodedData length], (const char *)[decodedData bytes]);

    [delegate_ tmuxReadTask:decodedData windowPane:windowPane latency:nil];
}

- (NSNumber *)layoutIsZoomedInLayoutChange:(NSString *)args {
    // window-layout window-visible-layout window-flags
    NSArray<NSString *> *components = [args componentsSeparatedByString:@" "];
    if (components.count < 3) {
        return nil;
    }
    NSString *windowFlags = components[2];
    return @([windowFlags containsString:@"Z"]);
}

- (void)subscribeToWindowLayouts {
    if (_layoutSubscription || ![self supportsSubscriptions]) {
        return;
    }
    _subscribedLayouts = [NSMutableDictionary dictionary];
    __weak __typeof(self) weakSelf = self;
    // The same fields as %layout-change, so the value parses the same way.
    _layoutSubscription = [self subscribeToFormat:@"#{window_layout} #{window_visible_layout} #{window_flags}"
                                           target:@"@*"
                                            block:^(NSString *value, NSArray<NSString *> *args) {
        [weakSelf windowLayoutSubscriptionDidChange:value arguments:args];
    }];
}

// args are: name $session @window index %pane
- (void)windowLayoutSubscriptionDidChange:(NSString *)value arguments:(NSArray<NSString *> *)args {
    if (args.count < 3 || ![args[2] hasPrefix:@"@"]) {
        return;
    }
    const int window = [[args[2] substringFromIndex:1] intValue];
    if ([_subscribedLayouts[@(window)] isEqualToString:value]) {
        return;
    }
    _subscribedLayouts[@(window)] = value;
    DLog(@"Subscribed layout of @%d changed to %@", window, value);
    [delegate_ tmuxUpdateLayoutForWindow:window
                                  layout:[self regularLayoutFromLayoutChange:value]
                           visibleLayout:[self visibleLayoutFromLayoutChange:value]
                                  zoomed:[self layoutIsZoomedInLayoutChange:value]
                                    only:NO];  // Sizes come with a real %layout-change.
}

- (NSString *)regularLayoutFromLayoutChange:(NSString *)args {
    NSArray<NSString *> *components = [args componentsSeparatedByString:@" "];
    if (components.count < 1) {
        return nil;
    }
    return components[0];
}

- (NSString *)visibleLayoutFromLayoutChange:(NSString *)args {
    NSArray<NSString *> *components = [args componentsSeparatedByString:@" "];
    if (components.count < 2) {
        return nil;
    }
    return components[1];
}

- (void)parseLayoutChangeCommand:(NSString *)command
{
    // %layout-change <window> <layout> [window_visible_layout window_flags]
    DLog(@"TmuxGateway: received layout change %@", command);
    NSArray *components = [command captureComponentsMatchedByRegex:@"^%layout-change @([0-9]+) (.*)"];
    if (components.count != 3) {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.MalformedLayoutChange", nil, [NSBundle mainBundle], @"Malformed command (expected %%layout-change <window> <layout> [<window_visible_layout> <window_flags>]): \"%@\"", @"Error shown when tmux sends a malformed %layout-change command"),
                                     command]];
        return;
    }
    int window = [[components objectAtIndex:1] intValue];
    NSString *rest = [components objectAtIndex:2];

    [delegate_ tmuxUpdateLayoutForWindow:window
                                  layout:[self regularLayoutFromLayoutChange:rest]
                           visibleLayout:[self visibleLayoutFromLayoutChange:rest]
                                  zoomed:[self layoutIsZoomedInLayoutChange:rest]
                                    only:YES];
}

- (void)broadcastWindowChange
{
    [delegate_ tmuxWindowsDidChange];
}

- (void)parseWindowAddCommand:(NSString *)command
{
    NSArray *components = [command captureComponentsMatchedByRegex:@"^%window-add @([0-9]+)$"];
    if (components.count != 2) {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.MalformedWindowAdd", nil, [NSBundle mainBundle], @"Malformed command (expected %%window-add id): \"%@\"", @"Error shown when tmux sends a malformed %window-add command"), command]];
        return;
    }
    [delegate_ tmuxWindowAddedWithId:[[components objectAtIndex:1] intValue]];
}

- (void)parseWindowCloseCommand:(NSString *)command
{
    NSArray *components = [command captureComponentsMatchedByRegex:@"^%(?:unlinked-)?window-close @([0-9]+)$"];
    if (components.count != 2) {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.MalformedWindowClose", nil, [NSBundle mainBundle], @"Malformed command (expected %%window-close id): \"%@\"", @"Error shown when tmux sends a malformed %window-close command"), command]];
        return;
    }
    [delegate_ tmuxWindowClosedWithId:[[components objectAtIndex:1] intValue]];
}

- (void)parseWindowRenamedCommand:(NSString *)command
{
    NSArray *components = [command captureComponentsMatchedByRegex:@"^%(?:unlinked-)?window-renamed @([0-9]+) (.*)$"];
    if (components.count != 3) {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.MalformedWindowRenamed", nil, [NSBundle mainBundle], @"Malformed command (expected %%window-renamed id new_name): \"%@\"", @"Error shown when tmux sends a malformed %window-renamed command"), command]];
        return;
    }
    NSString *escaped = components[2];
    NSString *name = [escaped it_unescapedTmuxWindowName];
    [delegate_ tmuxWindowRenamedWithId:[[components objectAtIndex:1] intValue]
                                    to:name];
}

- (void)parseSessionRenamedCommand:(NSString *)command
{
    NSArray *components = [command captureComponentsMatchedByRegex:@"^%session-renamed \\$([0-9]+) (.+)$"];
    if (components.count != 3) {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.MalformedSessionRenamed", nil, [NSBundle mainBundle], @"Malformed command (expected %%session-renamed id name): \"%@\"", @"Error shown when tmux sends a malformed %session-renamed command"), command]];
        return;
    }
    [delegate_ tmuxSession:[[components objectAtIndex:1] intValue] renamed:[components objectAtIndex:2]];
}

- (void)parseSessionChangeCommand:(NSString *)command
{
    NSArray *components = [command captureComponentsMatchedByRegex:@"^%session-changed \\$([0-9]+) (.+)$"];
    if (components.count != 3) {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.MalformedSessionChanged", nil, [NSBundle mainBundle], @"Malformed command (expected %%session-changed id name): \"%@\"", @"Error shown when tmux sends a malformed %session-changed command"), command]];
        return;
    }
    _sessionID = [[components objectAtIndex:1] intValue];
    [delegate_ tmuxSessionChanged:[components objectAtIndex:2] sessionId:[[components objectAtIndex:1] intValue]];
    if (!_canWrite) {
        // Don't write until we get session-changed. This way we know it's not a one-and-done command (e.g., tmux -CC list-windows).
        [self enableWrites];
    }
}

- (void)parseSessionsChangedCommand:(NSString *)command
{
    NSArray *components = [command captureComponentsMatchedByRegex:@"^%sessions-changed$"];
    if (components.count != 1) {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.MalformedSessionsChanged", nil, [NSBundle mainBundle], @"Malformed command (expected %%sessions-changed): \"%@\"", @"Error shown when tmux sends a malformed %sessions-changed command"), command]];
        return;
    }
    [delegate_ tmuxSessionsChanged];
}

- (void)parseWindowPaneChangedCommand:(NSString *)command {
    NSArray<NSString *> *components = [command captureComponentsMatchedByRegex:@"^%window-pane-changed @([0-9]+) %([0-9]+)$"];
    if (components.count != 3) {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.MalformedWindowPaneChanged", nil, [NSBundle mainBundle], @"Malformed command (expected %%window-pane-changed @window-id %%pane-id): \"%@\"", @"Error shown when tmux sends a malformed %window-pane-changed command"), command]];
        return;
    }
    [delegate_ tmuxActiveWindowPaneDidChangeInWindow:[components[1] intValue] toWindowPane:[components[2] intValue]];
}

// %session-window-changed $0 @0
- (void)parseSessionWindowChangedCommand:(NSString *)command {
    NSArray<NSString *> *components = [command captureComponentsMatchedByRegex:@"^%session-window-changed \\$([0-9]+) @([0-9]+)$"];
    if (components.count != 3) {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.MalformedSessionWindowChanged", nil, [NSBundle mainBundle], @"Malformed command (expected %%session-window-changed $session-id @window-id): \"%@\"", @"Error shown when tmux sends a malformed %session-window-changed command"), command]];
        return;
    }
    const int sid = [components[1] intValue];
    if (sid != _sessionID) {
        return;
    }
    [delegate_ tmuxSessionWindowDidChangeTo:[components[2] intValue]];
}

// %paste-buffer-changed buffer1
- (void)parsePasedChangedCommand:(NSString *)command {
    // For security purposes we restrict the accepted buffer names since we will output this buffer name to fetch its contents.
    // It's an instance of attacker-controlled values that we then output which could be used as user input.
    NSArray<NSString *> *components = [command captureComponentsMatchedByRegex:@"^%paste-buffer-changed (buffer[0-9]+)"];
    if (components.count != 2) {
        RLog(@"Unexpected syntax: %@", RLogRedact(command, [NSString stringWithFormat:@"[%@ characters]", @(command.length)]));
        return;
    }
    [delegate_ tmuxSessionPasteDidChange:components[1]];
}

- (void)parsePauseCommand:(NSString *)command {
    NSArray<NSString *> *components = [command captureComponentsMatchedByRegex:@"^%pause %([0-9]+)$"];
    if (components.count != 2) {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.MalformedPause", nil, [NSBundle mainBundle], @"Malformed command (expected %%pause %%wp): \"%@\"", @"Error shown when tmux sends a malformed %pause command"), command]];
        return;
    }
    [delegate_ tmuxWindowPaneDidPause:components[1].intValue
                         notification:YES];
}

// %subscription-changed name $a @b x %c : value
// Where a = session, b = window, x = index, c = pane and any can be - if they are not appropriate
// to that subscription (so a session subscription will not include b,x,c and a window not
// include c.
- (void)parseSubscriptionChangedCommand:(NSString *)command {
    NSArray<NSString *> *components = [command captureComponentsMatchedByRegex:@"^%subscription-changed ([^:]+) : (.*)$"];
    if (components.count != 3) {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.MalformedSubscriptionChanged", nil, [NSBundle mainBundle], @"Malformed command (expected %%subscription-changed sid [...] : value): \"%@\"", @"Error shown when tmux sends a malformed %subscription-changed command"), command]];
        return;
    }
    NSString *args = components[1];
    NSString *value = components[2];
    NSArray<NSString *> *parts = [args componentsSeparatedByString:@" "];
    NSString *sid = parts.firstObject ?: @"";
    [_subscriptions[sid] setValue:value arguments:parts];
}

// %client-session-changed <client_name> $<session_id> <session_name>
- (void)parseClientSessionChangedCommand:(NSString *)command {
    NSArray<NSString *> *components = [command captureComponentsMatchedByRegex:@"^%client-session-changed ([^ ]+) \\$([0-9]+) .*$"];
    if (components.count >= 2) {
        NSString *clientName = components[1];
        [delegate_ tmuxClientSessionChanged:clientName];
    } else {
        RLog(@"Unexpected client-session-changed syntax: %@", RLogRedact(command, [NSString stringWithFormat:@"[%@ characters]", @(command.length)]));
    }
}

// %client-detached <client_name>
- (void)parseClientDetachedCommand:(NSString *)command {
    NSArray<NSString *> *components = [command captureComponentsMatchedByRegex:@"^%client-detached ([^ ]+)$"];
    if (components.count >= 2) {
        NSString *clientName = components[1];
        [delegate_ tmuxClientDetached:clientName];
    } else {
        RLog(@"Unexpected client-detached syntax: %@", RLogRedact(command, [NSString stringWithFormat:@"[%@ characters]", @(command.length)]));
    }
}

- (void)forceDetach {
    [self hostDisconnected];
}

- (void)hostDisconnected {
    disconnected_ = YES;
    [delegate_ tmuxHostDisconnected:[_dcsID copy]];
    [self failCommandsThatWillNeverBeAnswered];
    [commandQueue_ removeAllObjects];
}

- (void)failCommandsThatWillNeverBeAnswered {
    NSMutableArray<NSMutableDictionary *> *pending = [NSMutableArray array];
    if (currentCommand_) {
        [pending addObject:currentCommand_];
    }
    [pending addObjectsFromArray:commandQueue_];
    NSMutableArray<NSDictionary *> *unanswered = [NSMutableArray array];
    for (NSMutableDictionary *dict in pending) {
        if (!([[self objectConvertingNullInDictionary:dict forKey:kCommandFlags] intValue] & kTmuxGatewayCommandFailIfNeverAnswered) ||
            ![self objectConvertingNullInDictionary:dict forKey:kCommandTarget]) {
            continue;
        }
        [unanswered addObject:[dict copy]];
        // The command keeps its place, so that a reply still read afterwards (for example from
        // tokens paused before the disconnect) is matched to it and not to the next command.
        // Without a target, that reply runs no selector, and a later call here skips it.
        dict[kCommandTarget] = [NSNull null];
    }
    // Every target is cleared before any selector runs, so a selector that leads back here
    // answers nothing twice.
    for (NSDictionary *dict in unanswered) {
        [self failCommandThatWillNeverBeAnswered:dict];
    }
}

// Runs the callback of a command sent with kTmuxGatewayCommandFailIfNeverAnswered with nil output.
// Other commands are left alone.
- (void)failCommandThatWillNeverBeAnswered:(NSDictionary *)dict {
    if (!([[self objectConvertingNullInDictionary:dict forKey:kCommandFlags] intValue] & kTmuxGatewayCommandFailIfNeverAnswered)) {
        return;
    }
    id target = [self objectConvertingNullInDictionary:dict forKey:kCommandTarget];
    NSString *selectorName = [self objectConvertingNullInDictionary:dict forKey:kCommandSelector];
    if (!target || !selectorName) {
        return;
    }
    DLog(@"Failing “%@”, which tmux will never answer", dict[kCommandString]);
    [target it_performNonObjectReturningSelector:NSSelectorFromString(selectorName)
                                      withObject:nil
                                      withObject:[self objectConvertingNullInDictionary:dict forKey:kCommandObject]];
}

// Accessors for objects in the current-command dictionary.
- (id)objectConvertingNullInDictionary:(NSDictionary *)dict forKey:(id)key {
    id object = [dict objectForKey:key];
    if ([object isKindOfClass:[NSNull class]]) {
        return nil;
    } else {
        return object;
    }
}

- (id)currentCommandTarget {
    return [self objectConvertingNullInDictionary:currentCommand_
                                           forKey:kCommandTarget];
}

- (SEL)currentCommandSelector {
    NSString *theString = [self objectConvertingNullInDictionary:currentCommand_
                                                          forKey:kCommandSelector];
    if (theString) {
        return NSSelectorFromString(theString);
    } else {
        return nil;
    }
}

- (id)currentCommandObject {
    return [self objectConvertingNullInDictionary:currentCommand_
                                           forKey:kCommandObject];
}

- (int)currentCommandFlags {
    return [[self objectConvertingNullInDictionary:currentCommand_
                                            forKey:kCommandFlags] intValue];
}

- (BOOL)commandIsTmux21Quirk {
    return ([currentCommandResponse_ hasPrefix:@"bad working directory:"] &&
            [currentCommand_[kCommandString] hasPrefix:@"new-window"] &&
            [currentCommand_[kCommandString] containsString:@"-c"] &&
            [self.maximumServerVersion compare:@2.1] != NSOrderedAscending);
}

- (void)abortWithErrorForCurrentCommand {
    if ([self commandIsTmux21Quirk]) {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.Tmux21QuirkError", nil, [NSBundle mainBundle], @"Error: %1$@.\n\nTmux 2.1 and earlier will refuse to create a new window pane with a nonexistent initial working directory.\n\nInfo:\n%2$@", @"Error shown when tmux 2.1 or earlier refuses to create a window pane with a missing working directory"),
                                     currentCommandResponse_, currentCommand_]];
    } else {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.CommandError", nil, [NSBundle mainBundle], @"Error: %1$@.\n\nInfo:\n%2$@", @"Error shown when a tmux command fails, followed by details"), currentCommandResponse_, currentCommand_]];
    }
}

- (void)invokeCurrentCallbackWithError:(BOOL)withError {
    id target = [self currentCommandTarget];
    if (!target) {
        return;
    }
    SEL selector = [self currentCommandSelector];
    id obj = [self currentCommandObject];
    if (withError) {
        [target it_performNonObjectReturningSelector:selector
                                          withObject:nil
                                          withObject:obj];
        return;
    }
    if (_tmuxLogging) {
        // Localization unneeded
        [delegate_ tmuxPrintLine:[NSString stringWithFormat:@"[Normal response to “%@”]", currentCommand_[kCommandString]]];
    }
    if ([self currentCommandFlags] & kTmuxGatewayCommandWantsData) {
        [target it_performNonObjectReturningSelector:selector
                                          withObject:currentCommandData_
                                          withObject:obj];
    } else {
        [target it_performNonObjectReturningSelector:selector
                                          withObject:currentCommandResponse_
                                          withObject:obj];
    }
}

- (BOOL)shouldAutofailSubsequentCommands {
    if (![currentCommand_[kCommandIsInList] boolValue]) {
        return NO;
    }
    if ([currentCommand_[kCommandIsLastInList] boolValue]) {
        return NO;
    }
    // Remove subsequent commands belonging to the same list so we can go back to life
    // as usual.
    RLog(@"Automatically fail the next command.");
    return YES;
}

- (void)performInitializationOnCommandResponseWithError:(BOOL)withError {
    if ([currentCommand_[kCommandIsInitial] boolValue]) {
        RLog(@"Begin accepting notifications");
        acceptNotifications_ = YES;
    }
    if (_initialized) {
        return;
    }
    _initialized = YES;
    const BOOL shouldTolerateError = !!([self currentCommandFlags] & kTmuxGatewayCommandShouldTolerateErrors);
    if (withError && !shouldTolerateError) {
        [delegate_ tmuxInitialCommandDidFailWithError:currentCommandResponse_];
    } else {
        [delegate_ tmuxInitialCommandDidCompleteSuccessfully];
    }
}

// tmux's error text for a command it could not even run. For a command sent with
// kTmuxGatewayCommandReportMalformedCommandErrors, that means iTerm2 sent a bad command. Other
// errors are refusals that depend on the server's state (such as "pane is modal"). A message that
// is missed here is only logged more quietly, so a wording is listed only if tmux never uses it for
// a refusal.
//
// tmux has reworded these over the years. Before 2021 every argument error was "usage: ...", which
// is still listed because tmux only said it while parsing, before looking at any state. Before 3.3,
// select-layout said "can't set layout: ..." for every failure, including a window that has more
// panes than the layout, so it is not listed. Since 3.3, "invalid layout" means the string didn't
// parse and "size mismatch after applying layout" means its sizes don't add up.
+ (BOOL)errorIndicatesMalformedCommand:(NSString *)error {
    static NSArray<NSString *> *prefixes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        prefixes = @[ @"parse error",
                      @"unknown command",
                      @"ambiguous command",
                      @"usage:",
                      @"command ",
                      @"unknown flag",
                      @"invalid flag",
                      @"too many arguments",
                      @"too few arguments",
                      @"argument ",
                      @"invalid layout",
                      @"size mismatch after applying layout" ];
    });
    for (NSString *prefix in prefixes) {
        if ([error hasPrefix:prefix]) {
            return YES;
        }
    }
    return NO;
}

- (void)logToleratedErrorForCurrentCommand {
    NSString *command = currentCommand_[kCommandString];
    if ([currentCommand_[kCommandId] isEqual:@"n/a"]) {
        DLog(@"Skipped “%@” because an earlier command in its list failed", command);
        return;
    }
    NSString *error = [currentCommandResponse_ copy];
    const BOOL shouldReport = !!([self currentCommandFlags] & kTmuxGatewayCommandReportMalformedCommandErrors);
    if (!shouldReport || ![TmuxGateway errorIndicatesMalformedCommand:error]) {
        DLog(@"Tolerating error from “%@”: %@", command, error);
        return;
    }
#if ITERM_DEBUG
    ITCriticalError(NO, @"tmux could not run “%@”: %@", command, error);
#else
    // The command can hold user text, so only its name goes to the always-on log.
    NSString *name = [command componentsSeparatedByString:@" "].firstObject ?: @"";
    RLog(@"tmux could not run “%@”: %@", RLogRedact(command, name), error);
#endif
}

- (void)currentCommandResponseFinishedWithError:(BOOL)withError {
    while (YES) {
        if (withError) {
            if (_tmuxLogging) {
                // Localization unneeded
                [delegate_ tmuxPrintLine:[NSString stringWithFormat:@"[Error “%@” in response to “%@”]",
                                          currentCommandResponse_, currentCommand_[kCommandString]]];
            }
            const BOOL shouldTolerateError = ([self currentCommandFlags] & kTmuxGatewayCommandShouldTolerateErrors);
            if (!shouldTolerateError && (_initialized || currentCommand_[kCommandString])) {
                [self abortWithErrorForCurrentCommand];
                return;
            }
            [self logToleratedErrorForCurrentCommand];
        }
        [self invokeCurrentCallbackWithError:withError];
        const BOOL failNext = withError && [self shouldAutofailSubsequentCommands];
        [self performInitializationOnCommandResponseWithError:withError];
        [self resetCurrentCommand];

        if (!failNext) {
            return;
        }
        [self beginHandlingNextResponseWithID:@"n/a"];
    };
}

- (void)parseBegin:(NSString *)command {
    if (currentCommand_) {
        // The two arguments are literal tmux protocol token names ("%begin"/"%end"). They are passed
        // as format arguments rather than written into the localized literal because their leading '%'
        // would otherwise be misread as a format specifier by extractLocStrings (turning the catalog
        // value into "%1$begin without %2$end").
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.BeginWithoutEnd", nil, [NSBundle mainBundle], @"%@ without %@", @"Error shown when tmux sends a %begin token without a matching %end; the two arguments are the literal tmux protocol token names %begin and %end"), @"%begin", @"%end"]];
        return;
    }
    int flags = -1;
    // begin commandId commandNumber[ flags]
    // flags = 0: Server-originated command
    // flags & 1: Client-originated command (default)
    NSArray *components = [command captureComponentsMatchedByRegex:@"^%begin ([0-9]+) [0-9]+( [0-9]+)?$"];
    if (components.count < 3) {
        [self abortWithErrorMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"TmuxGateway.MalformedBegin", nil, [NSBundle mainBundle], @"Malformed command (expected %%begin command_id [flags]): \"%@\"", @"Error shown when tmux sends a malformed %begin command"), command]];
        return;
    }

    NSString *flagStr = [[components objectAtIndex:2] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([flagStr length] > 0) {
        flags = [flagStr intValue];
    }
    if (!(flags & 1)) {
        // Not a client-originated command.
        TmuxLog(@"Begin auto response");
        currentCommand_ = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                           [components objectAtIndex:1], kCommandId,
                           nil];
        currentCommandResponse_ = [[NSMutableString alloc] init];
        currentCommandData_ = [[NSMutableData alloc] init];
    } else {
        if (!commandQueue_.count) {
            [self abortWithErrorMessage:NSLocalizedStringWithDefaultValue(@"TmuxGateway.BeginEmptyQueue", nil, [NSBundle mainBundle], @"%begin with empty command queue", @"Error shown when tmux sends a %begin with no pending command")];
            return;
        }
        [self beginHandlingNextResponseWithID:components[1]];
        if (_tmuxLogging) {
            TmuxLog(@"Begin response to %@", [currentCommand_ objectForKey:kCommandString]);
            // Localization unneeded
            [delegate_ tmuxPrintLine:[NSString stringWithFormat:@"[Begin response for %@]", currentCommand_[kCommandString]]];
        }
    }
}

- (void)resetCurrentCommand {
    currentCommand_ = nil;
    currentCommandResponse_ = nil;
    currentCommandData_ = nil;
}

- (void)beginHandlingNextResponseWithID:(NSString *)commandId {
    assert(!currentCommand_);
    currentCommand_ = commandQueue_[0];
    currentCommand_[kCommandId] = commandId;

    currentCommandResponse_ = [[NSMutableString alloc] init];
    currentCommandData_ = [[NSMutableData alloc] init];
    [commandQueue_ removeObjectAtIndex:0];
}

- (void)stripLastNewline {
    if ([currentCommandResponse_ hasSuffix:@"\n"]) {
        // Strip the last newline.
        NSRange theRange = NSMakeRange(currentCommandResponse_.length - 1, 1);
        [currentCommandResponse_ replaceCharactersInRange:theRange
                                               withString:@""];
        [currentCommandData_ setLength:currentCommandData_.length - 1];
    }
}

- (BOOL)versionAtLeastDecimalNumberWithString:(NSString *)string {
    NSDecimalNumber *version = [NSDecimalNumber decimalNumberWithString:string];
    if (self.minimumServerVersion == nil) {
        return NO;
    }
    return ([self.minimumServerVersion compare:version] != NSOrderedAscending);
}

- (BOOL)serverMayOmitEndGuardBeforeExit {
    return ![self versionAtLeastDecimalNumberWithString:@"1.9"];
}

- (void)pauseTokenExecution {
    _tokenExecutionPauseCount++;
    DLog(@"Pause token execution (count=%@)", @(_tokenExecutionPauseCount));
    if (!_pausedTokens) {
        _pausedTokens = [[NSMutableArray alloc] init];
    }
}

- (void)unpauseTokenExecution {
    _tokenExecutionPauseCount--;
    DLog(@"Unpause token execution (count=%@, %@ queued tokens)",
         @(_tokenExecutionPauseCount), @(_pausedTokens.count));
    if (_tokenExecutionPauseCount <= 0) {
        _tokenExecutionPauseCount = 0;
        NSArray<VT100Token *> *tokens = [_pausedTokens copy];
        [_pausedTokens removeAllObjects];
        for (VT100Token *token in tokens) {
            [self executeToken:token];
        }
    }
}

- (void)executeToken:(VT100Token *)token {
    if (_tokenExecutionPauseCount > 0) {
        DLog(@"Token execution paused, queueing: %@", token.string);
        [_pausedTokens addObject:token];
        return;
    }
    NSString *command = token.string;
    NSData *data = token.savedData;
    if (_tmuxLogging) {
        // Localization unneeded
        [delegate_ tmuxPrintLine:[@"< " stringByAppendingString:command]];
    }
    if (![command hasPrefix:@"%output "] &&
        !currentCommand_) {
        TmuxLog(@"Read tmux command: \"%@\"", command);
    } else if (currentCommand_) {
        TmuxLog(@"Read command response: \"%@\"", command);
    }
    if (!acceptNotifications_) {
        TmuxLog(@"  Not accepting notifications");
    }
    // Work around a bug in tmux 1.8: if unlink-window causes the current
    // session to be destroyed, no end guard is printed but %exit may be
    // received. Servers from 1.9 on always close the block first, so for them a
    // %exit line inside a response is data (for example capture-pane output from
    // a pane whose scrollback holds control-mode text) and must not end the
    // command. An unknown version is treated as possibly 1.8.
    if (currentCommand_ &&
        [self serverMayOmitEndGuardBeforeExit] &&
        ([command hasPrefix:@"%exit "] ||
         [command isEqualToString:@"%exit"])) {
      // Work around the bug by ending the command so the %exit can be
      // handled normally.
      [self stripLastNewline];
      [self currentCommandResponseFinishedWithError:NO];
    }

    NSString *endCommand = [NSString stringWithFormat:@"%%end %@", [currentCommand_ objectForKey:kCommandId]];
    NSString *errorCommand = [NSString stringWithFormat:@"%%error %@", [currentCommand_ objectForKey:kCommandId]];
    // TODO(georgen): It would be nice to include the command number and flags in
    // endCommand and errorCommand. Tmux 1.8 does not send flags.
    if (currentCommand_ && [command hasPrefix:endCommand]) {
        TmuxLog(@"End for command %@:\n%@", currentCommand_[kCommandString], currentCommand_);
        [self stripLastNewline];
        [self currentCommandResponseFinishedWithError:NO];
    } else if (currentCommand_ && [command hasPrefix:errorCommand]) {
        [self stripLastNewline];
        [self currentCommandResponseFinishedWithError:YES];
    } else if (currentCommand_) {
        [currentCommandResponse_ appendString:command];
        // Always append a newline; then at the end, remove the last one.
        [currentCommandResponse_ appendString:@"\n"];
        [currentCommandData_ appendData:data];
        [currentCommandData_ appendBytes:"\n" length:1];
    } else if ([command hasPrefix:@"%output "]) {
        if (acceptNotifications_) [self parseOutputCommandData:data];
    } else if ([command hasPrefix:@"%extended-output "]) {
        if (acceptNotifications_) [self parseExtendedOutputCommandData:data];
    } else if ([command hasPrefix:@"%layout-change "]) {
        if (acceptNotifications_) [self parseLayoutChangeCommand:command];
    } else if ([command hasPrefix:@"%window-add"]) {
        if (acceptNotifications_) [self parseWindowAddCommand:command];
    } else if ([command hasPrefix:@"%window-close"] ||
               [command hasPrefix:@"%unlinked-window-close"]) {
        if (acceptNotifications_) [self parseWindowCloseCommand:command];
    } else if ([command hasPrefix:@"%window-renamed"] ||
               [command hasPrefix:@"%unlinked-window-renamed"]) {
        if (acceptNotifications_) [self parseWindowRenamedCommand:command];
    } else if ([command hasPrefix:@"%unlinked-window-add"]) {
        if (acceptNotifications_) [self broadcastWindowChange];
    } else if ([command hasPrefix:@"%session-changed"]) {
        [self parseSessionChangeCommand:command];
    } else if ([command hasPrefix:@"%session-renamed"]) {
        if (acceptNotifications_) [self parseSessionRenamedCommand:command];
    } else if ([command hasPrefix:@"%sessions-changed"]) {
        if (acceptNotifications_) [self parseSessionsChangedCommand:command];
    } else if ([command hasPrefix:@"%noop"]) {
        TmuxLog(@"tmux noop: %@", command);
    } else if ([command hasPrefix:@"%window-pane-changed"]) {
        // New in tmux 2.5
        if (acceptNotifications_) [self parseWindowPaneChangedCommand:command];
    } else if ([command hasPrefix:@"%pause"]) {
        // New in tmux 3.2
        [self parsePauseCommand:command];
    } else if ([command hasPrefix:@"%subscription-changed "]) {
        // New in tmux 3.2
        if (acceptNotifications_) [self parseSubscriptionChangedCommand:command];
    } else if ([command hasPrefix:@"%continue"]) {
        // New in tmux 3.2. Don't care.
    } else if ([command hasPrefix:@"%session-window-changed"]) {
        if (acceptNotifications_) [self parseSessionWindowChangedCommand:command];
    } else if ([command hasPrefix:@"%client-session-changed "]) {
        if (acceptNotifications_) [self parseClientSessionChangedCommand:command];
    } else if ([command hasPrefix:@"%client-detached "]) {
        if (acceptNotifications_) [self parseClientDetachedCommand:command];
    } else if ([command hasPrefix:@"%pane-mode-changed"]) {  // copy mode, etc
        // New in tmux 2.5. Don't care.
        TmuxLog(@"Ignore %@", command);
    } else if ([command hasPrefix:@"%paste-buffer-changed "]) {
        if (acceptNotifications_) [self parsePasedChangedCommand:command];
    } else if ([command hasPrefix:@"%exit "] ||
               [command isEqualToString:@"%exit"]) {
        TmuxLog(@"tmux exit message: %@", command);
        if ([strayMessages_ length] > 0) {
            [delegate_ tmuxPrintLine:@""];
            [delegate_ tmuxPrintLine:NSLocalizedStringWithDefaultValue(@"TmuxGateway.ErrorHeader", nil, [NSBundle mainBundle], @"** ERROR **", @"Error banner printed to the tmux gateway")];
            [delegate_ tmuxPrintLine:NSLocalizedStringWithDefaultValue(@"TmuxGateway.ExitedWithMessage", nil, [NSBundle mainBundle], @"tmux exited with message:", @"Printed to the tmux gateway as a header before showing tmux's exit message")];
            for (NSString *line in [strayMessages_ componentsSeparatedByString:@"\n"]) {
                if ([line length] > 0) {
                    [delegate_ tmuxPrintLine:line];
                }
            }
            // Localization unneeded
            [delegate_ tmuxPrintLine:@"********************************************************************************"];
        } else if ([command hasPrefix:@"%exit "]) {
            [delegate_ tmuxPrintLine:NSLocalizedStringWithDefaultValue(@"TmuxGateway.ExitedUnexpectedly", nil, [NSBundle mainBundle], @"tmux exited unexpectedly.", @"Printed to the tmux gateway when tmux exits without a message")];
            [delegate_ tmuxPrintLine:command];
        }
        if ([self versionAtLeastDecimalNumberWithString:@"3.2"]) {
            [self write:self.newline];
        }
        [self hostDisconnected];
    } else if ([command hasPrefix:@"%begin"]) {
        [self parseBegin:command];
    } else {
        if ([command hasPrefix:@"%"]) {
            RLog(@"Unrecognized notification: %@", RLogRedact(command, [NSString stringWithFormat:@"[%@ characters]", @(command.length)]));
            return;
        }
        if (![iTermAdvancedSettingsModel tolerateUnrecognizedTmuxCommands]) {
            [delegate_ tmuxPrintLine:NSLocalizedStringWithDefaultValue(@"TmuxGateway.UnrecognizedCommand", nil, [NSBundle mainBundle], @"Unrecognized command from tmux. Did your ssh session die? The command was:", @"Printed to the tmux gateway when an unrecognized command is received")];
            [delegate_ tmuxPrintLine:command];
            [self hostDisconnected];
            return;
        }
        // We'll be tolerant of unrecognized commands.
        RLog(@"Unrecognized command \"%@\"", RLogRedact(command, [NSString stringWithFormat:@"[%@ characters]", @(command.length)]));
        [strayMessages_ appendFormat:@"%@\n", command];
    }
}

- (NSString *)keyEncodedByte:(char)byte
{
    return [NSString stringWithFormat:@"0x%02x", (((int)byte) & 0xff)];
}

- (NSString *)stringForKeyEncodedData:(NSData *)data
{
    NSMutableString *encoded = [NSMutableString string];
    const char *bytes = [data bytes];
    for (int i = 0; i < data.length; i++) {
        if (i > 0) {
            [encoded appendString:@" "];
        }
        [encoded appendString:[self keyEncodedByte:bytes[i]]];
    }
    return encoded;
}

- (BOOL)serverSupportsExtendedKeys {
    // extended-keys arrived in tmux 3.2. On older servers send-keys with a name
    // collapses modified keys via legacy input_key (e.g. C-j -> 0x0a), so the
    // caller should keep the byte path instead of delegating.
    return [self versionAtLeastDecimalNumberWithString:@"3.2"];
}

- (BOOL)serverEncodesAllKeys {
    // This assumes tmux 3.9 includes https://github.com/tmux/tmux/pull/5615 with
    // the fixes requested there (3.8 does not have it). With them, tmux tracks the
    // Kitty keyboard protocol per pane and encodes every key it is sent by name
    // for the pane's current mode (legacy, modifyOtherKeys, or Kitty), and its
    // send-keys drops a key the pane's mode cannot encode instead of typing its
    // name as text, which is what makes naming every key safe. Re-verify against
    // the actual release.
    return [self versionAtLeastDecimalNumberWithString:@"3.9"];
}

- (void)sendKeyName:(NSString *)name toWindowPane:(int)windowPane {
    // Quote the name for tmux's command parser. Single quotes are fully literal
    // in tmux: no ';' separator, and no '$' (env) or '#' (format) expansion, both
    // of which DO fire inside double quotes. Backslash is also literal inside
    // single quotes on tmux >= 3.2 (broken on 3.0/3.0a, fixed in 3.1), and we
    // only ever delegate on >= 3.2 (see -serverSupportsExtendedKeys), so any base
    // key is safe single-quoted. The one name that cannot be single-quoted is the
    // ctrl-apostrophe key; it contains only modifier prefixes plus "'", none of
    // which expand, so it is safe to double-quote.
    NSString *quoted;
    if ([name containsString:@"'"]) {
        quoted = [NSString stringWithFormat:@"\"%@\"", name];
    } else {
        quoted = [NSString stringWithFormat:@"'%@'", name];
    }
    NSString *command = [NSString stringWithFormat:@"send -t %%%d %@", windowPane, quoted];
    NSDictionary *dict = [self dictionaryForCommand:command
                                     responseTarget:nil
                                   responseSelector:nil
                                     responseObject:nil
                                              flags:kTmuxGatewayCommandShouldTolerateErrors];
    [delegate_ tmuxSetSecureLogging:YES];
    [self sendCommandList:@[ dict ]];
    [delegate_ tmuxSetSecureLogging:NO];
}

- (void)sendKeys:(NSString *)string toWindowPane:(int)windowPane {
    if ([self serverSupportsUTF8]) {
        // Send the actual code point of each character.
        [self sendCodePoints:[string codePoints] toWindowPane:windowPane];
    } else {
        // Send each byte of UTF-8 as a separate "keystroke". For tmux 2.1 and earlier.
        NSData *data = [string dataUsingEncoding:NSUTF8StringEncoding];
        NSString *temp = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        [self sendCodePoints:[temp codePoints] toWindowPane:windowPane];
    }
}

- (NSString *)firstSupplementaryPlaneCharacterInArray:(NSArray<NSNumber *> *)codePoints {
    NSUInteger index = [codePoints indexOfObjectPassingTest:^BOOL(NSNumber * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        return obj.integerValue > 0xffff;
    }];
    if (index == NSNotFound) {
        return nil;
    } else {
        UTF32Char c = [codePoints[index] integerValue];
        return [NSString stringWithLongCharacter:c];
    }
}

// Classification of how a code point should be sent to a tmux pane via send-keys.
// The values are the kind tags fed to iTermRunLengthEncoder, so consecutive code
// points with the same kind are grouped into one send-keys command.
typedef NS_ENUM(NSInteger, iTermTmuxSendKeysEncoding) {
    // ASCII printable, sent concatenated via "send -lt %pane STRING".
    iTermTmuxSendKeysEncodingLiteralChar = 0,
    // Sent as space-separated key tokens via "send -t %pane 0xNN ...".
    // For code points >= 0x80 this routes through tmux's UTF-8 encoder so that
    // typed Unicode characters reach the pane as their UTF-8 byte sequence.
    iTermTmuxSendKeysEncodingHex = 1,
    // Sent as raw bytes via "send -H -t %pane NN ...". Bypasses tmux's
    // input_key key-name dispatch (which silently rewrites unmodified C0
    // control bytes to literal text under modifyOtherKeys mode in tmux 3.5+;
    // see issue 12845). Available since tmux 3.0a.
    iTermTmuxSendKeysEncodingLiteralByte = 2
};

- (void)sendCodePoints:(NSArray<NSNumber *> *)codePoints toWindowPane:(int)windowPane {
    if (!codePoints.count) {
        return;
    }

    if (![self serverAcceptsSurrogatePairs]) {
        NSString *string = [self firstSupplementaryPlaneCharacterInArray:codePoints];
        if (string) {
            [delegate_ tmuxCannotSendCharactersInSupplementaryPlanes:string windowPane:windowPane];
            return;
        }
    }

    const BOOL useLiteralByteForControl = [self serverSupportsLiteralByteInjection];

    // Configure max lengths. Commands larger than 1024 bytes crash tmux 1.8.
    const NSUInteger maxLiteralCharacters = 1000;
    const NSUInteger maxHexCharacters = maxLiteralCharacters / 8;  // len(' C-Space') = 8
    const NSUInteger maxLiteralByteCharacters = maxLiteralCharacters / 3;  // len(' NN') = 3
    NSDictionary<NSNumber *, NSNumber *> *maxLengths = @{
        @(iTermTmuxSendKeysEncodingLiteralChar): @(maxLiteralCharacters),
        @(iTermTmuxSendKeysEncodingHex): @(maxHexCharacters),
        @(iTermTmuxSendKeysEncodingLiteralByte): @(maxLiteralByteCharacters),
    };

    NSMutableArray *commands = [NSMutableArray array];
    void (^emitter)(NSArray<NSNumber *> * _Nonnull,
              NSNumber * _Nonnull) =
    ^(NSArray<NSNumber *> * _Nonnull codePoints,
      NSNumber * _Nonnull encoding) {
        [commands addObject:[self dictionaryForSendKeysCommandWithCodePoints:codePoints
                                                                  windowPane:windowPane
                                                                    encoding:(iTermTmuxSendKeysEncoding)encoding.integerValue]];
    };
    NSNumber * _Nonnull(^classifier)(NSNumber * _Nonnull number) =
    ^NSNumber * _Nonnull(NSNumber * _Nonnull number) {
        return @([self encodingForCodePoint:number useLiteralByteForControl:useLiteralByteForControl]);
    };

    [iTermRunLengthEncoder encodeArray:codePoints
                            maxLengths:maxLengths
                               emitter:emitter
                            classifier:classifier];

    [delegate_ tmuxSetSecureLogging:YES];
    [self sendCommandList:commands];
    [delegate_ tmuxSetSecureLogging:NO];
}

- (BOOL)doubleValue:(double)value1 isGreaterOrEqualTo:(double)value2 epsilon:(double)epsilon {
    return value1 - value2 >= -epsilon;
}

- (BOOL)serverSupportsUTF8 {
    return (self.minimumServerVersion != nil &&
            [self.minimumServerVersion compare:[NSDecimalNumber decimalNumberWithString:@"2.2"]] != NSOrderedAscending);
}

- (BOOL)serverAcceptsSurrogatePairs {
    NSDecimalNumber *version2_2 = [NSDecimalNumber decimalNumberWithString:@"2.2"];
    return !([self.minimumServerVersion isEqual:version2_2] && [self.maximumServerVersion isEqual:version2_2]);
}

// tmux's send-keys -H flag injects each argument as a single literal byte (key
// flagged with KEYC_LITERAL), bypassing input_key's mode-dependent dispatch.
// Added in commit fc2016db (Jul 2019), which first shipped in tmux 3.0a (Dec
// 2019). tmux 3.0 (Jun 2019) is just before that commit and does NOT have the
// flag, so we have to gate strictly on >= 3.0a, not >= 3.0.
//
// iTerm2 encodes lettered tmux releases by mapping the suffix into the
// hundredths place: 3.0 -> 3.0, 3.0a -> 3.01, 3.0b -> 3.02 (see
// TmuxController.m -handleDisplayMessageVersion:). So the threshold to express
// "3.0a or newer" is the NSDecimalNumber 3.01.
- (BOOL)serverSupportsLiteralByteInjection {
    return (self.minimumServerVersion != nil &&
            [self.minimumServerVersion compare:[NSDecimalNumber decimalNumberWithString:@"3.01"]] != NSOrderedAscending);
}

- (BOOL)canSendAsLiteralCharacter:(NSNumber *)codePoint {
    const unichar c = codePoint.unsignedShortValue;
    if (c == '+' || c == '/' || c == ')' || c == ':' || c == ',' || c == '_') {
        return YES;
    }
    return isascii(c) && isalnum(c);
}

- (iTermTmuxSendKeysEncoding)encodingForCodePoint:(NSNumber *)codePoint
                          useLiteralByteForControl:(BOOL)useLiteralByteForControl {
    const NSInteger c = codePoint.integerValue;
    if ([self canSendAsLiteralCharacter:codePoint]) {
        return iTermTmuxSendKeysEncodingLiteralChar;
    }
    // Route ASCII C0 control bytes (and NUL) through -H when tmux supports it.
    // Without -H, tmux 3.5+ silently turns "send-keys 0xNN" for these bytes
    // into literal text "0xNN" once a pane has modifyOtherKeys enabled. With
    // -H, every byte 0x00-0xFF round-trips as a single raw byte regardless of
    // pane mode. We deliberately do not route 0x80+ through -H because for
    // those code points the existing 0xNN path runs through tmux's UTF-8
    // encoder, which is the desired behavior for typed Unicode characters.
    if (useLiteralByteForControl && c >= 0x00 && c <= 0x1F) {
        return iTermTmuxSendKeysEncodingLiteralByte;
    }
    return iTermTmuxSendKeysEncodingHex;
}

- (NSString *)numbersAsLiteralCharacters:(NSArray<NSNumber *> *)codePoints {
    NSMutableString *result = [NSMutableString stringWithCapacity:codePoints.count];
    for (NSNumber *number in codePoints) {
        [result appendFormat:@"%c", number.intValue];
    }
    return result;
}

- (NSString *)numbersAsLiteralByteHexArguments:(NSArray<NSNumber *> *)codePoints {
    NSMutableString *result = [NSMutableString stringWithCapacity:codePoints.count * 3];
    NSString *separator = @"";
    for (NSNumber *number in codePoints) {
        [result appendFormat:@"%@%02x", separator, number.intValue & 0xff];
        separator = @" ";
    }
    return result;
}

- (NSDictionary *)dictionaryForSendKeysCommandWithCodePoints:(NSArray<NSNumber *> *)codePoints
                                                  windowPane:(int)windowPane
                                                    encoding:(iTermTmuxSendKeysEncoding)encoding {
    NSString *command;
    switch (encoding) {
        case iTermTmuxSendKeysEncodingLiteralChar:
            command = [NSString stringWithFormat:@"send -lt %%%d %@",
                       windowPane, [self numbersAsLiteralCharacters:codePoints]];
            break;
        case iTermTmuxSendKeysEncodingHex:
            command = [NSString stringWithFormat:@"send -t %%%d %@",
                       windowPane, [codePoints numbersAsHexStrings]];
            break;
        case iTermTmuxSendKeysEncodingLiteralByte:
            command = [NSString stringWithFormat:@"send -H -t %%%d %@",
                       windowPane, [self numbersAsLiteralByteHexArguments:codePoints]];
            break;
    }
    NSDictionary *dict = [self dictionaryForCommand:command
                                     responseTarget:nil
                                   responseSelector:nil
                                     responseObject:nil
                                              flags:kTmuxGatewayCommandShouldTolerateErrors];
    return dict;
}

- (void)detach {
    // Keep self alive across the modal dialog that
    // tmuxGatewayDidTimeOutDuringInitialization: may run, since the
    // MRC caller doesn't retain us.
    NS_VALID_UNTIL_END_OF_SCOPE TmuxGateway *selfRef = self;

    NSString *command = @"detach";
    if (detachSent_ && [self isTmuxUnresponsive]) {
        [delegate_ tmuxGatewayDidTimeOutDuringInitialization:NO];
        if (disconnected_) {
            return;
        }
    }
    [self sendCommand:command
       responseTarget:nil
     responseSelector:nil
       responseObject:nil
                flags:kTmuxGatewayCommandOfferToDetachIfLaggyDuplicate];
    detachSent_ = YES;
}

- (NSDictionary *)dictionaryForCommand:(NSString *)command
                        responseTarget:(id)target
                      responseSelector:(SEL)selector
                        responseObject:(id)obj
                                 flags:(int)flags
{
    return [NSDictionary dictionaryWithObjectsAndKeys:
            command, kCommandString,
            target ? target : [NSNull null], kCommandTarget,
            selector ? (id) NSStringFromSelector(selector) : (id) [NSNull null], kCommandSelector,
            obj ? obj : [NSNull null], kCommandObject,
            [NSNumber numberWithInt:flags], kCommandFlags,
            nil];
}

static const NSTimeInterval TmuxUnresponsiveTimeout = 5;

- (void)enqueueCommandDict:(NSDictionary *)dict {
    if ([dict[kCommandFlags] intValue] & kTmuxGatewayCommandOfferToDetachIfLaggyDuplicate) {
        const BOOL havePending = [self havePendingCommandEqualTo:dict[kCommandString]];
        const BOOL unresponsive = [self isTmuxUnresponsive];
        if (havePending && unresponsive) {
            [delegate_ tmuxGatewayDidTimeOutDuringInitialization:NO];
            if (disconnected_) {
                return;
            }
        } else if (!havePending && !unresponsive) {
            // If tmux is unresponsive to this command, post a warning.
            __weak __typeof(self) weakSelf = self;
            const NSInteger generation = _unresponsivenessGeneration;
            _unresponsivenessGeneration += 1;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(TmuxUnresponsiveTimeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf checkForCommandTimeout:dict generation:generation];
            });
        }
    }
    NSMutableDictionary *object = [dict mutableCopy];
    object[kCommandTimestamp] = @(CACurrentMediaTime());
    [commandQueue_ addObject:object];
}

- (void)checkForCommandTimeout:(NSDictionary *)dict generation:(NSInteger)generation {
    if (disconnected_) {
        return;
    }
    if (generation < _unresponsivenessBoundary) {
        // We already posted a warning for another command while this was waiting in the queue.
        return;
    }
    const BOOL havePending = [self havePendingCommandEqualTo:dict[kCommandString]];
    const BOOL unresponsive = [self isTmuxUnresponsive];
    if (havePending && unresponsive) {
        // Don't allow already-queued commands to warn.
        _unresponsivenessBoundary = _unresponsivenessGeneration;
        [delegate_ tmuxGatewayDidTimeOutDuringInitialization:NO];
    }
}

- (BOOL)isTmuxUnresponsive {
    const CFTimeInterval now = CACurrentMediaTime();
    for (NSDictionary *dict in commandQueue_) {
        NSNumber *sentDate = dict[kCommandTimestamp];
        if (!sentDate) {
            continue;
        }
        if (now - sentDate.doubleValue > TmuxUnresponsiveTimeout) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)havePendingCommandEqualTo:(NSString *)command {
    for (NSDictionary *dict in commandQueue_) {
        if ([dict[kCommandString] isEqual:command]) {
            return YES;
        }
    }
    return NO;
}

- (void)sendCommand:(NSString *)command responseTarget:(id)target responseSelector:(SEL)selector {
    // We tolerate errors when no target is specifed for bugward compatibility because such errors
    // used to be ignored purely by accident.
    [self sendCommand:command
       responseTarget:target
     responseSelector:selector
       responseObject:nil
                flags:(target == nil) ? kTmuxGatewayCommandShouldTolerateErrors : 0];
}

- (void)sendCommand:(NSString *)command
     responseTarget:(id)target
   responseSelector:(SEL)selector
     responseObject:(id)obj
              flags:(int)flags
{
    // Keep self alive across the modal dialog that enqueueCommandDict:
    // may run via tmuxGatewayDidTimeOutDuringInitialization:, since the
    // MRC caller doesn't retain us.
    NS_VALID_UNTIL_END_OF_SCOPE TmuxGateway *selfRef = self;

    if (detachSent_ || disconnected_) {
        if (flags & kTmuxGatewayCommandFailIfNeverAnswered) {
            [self failCommandThatWillNeverBeAnswered:[self dictionaryForCommand:command
                                                                 responseTarget:target
                                                               responseSelector:selector
                                                                 responseObject:obj
                                                                          flags:flags]];
        }
        return;
    }
    NSString *commandWithNewline = [command stringByAppendingString:self.newline];
    NSDictionary *dict = [self dictionaryForCommand:commandWithNewline
                                     responseTarget:target
                                   responseSelector:selector
                                     responseObject:obj
                                              flags:flags];
    [self enqueueCommandDict:dict];
    if (disconnected_) {
        return;
    }
    TmuxLog(@"Send command: %@", commandWithNewline);
    [self write:commandWithNewline];
    TmuxLog(@"Sent command with dictionary: %@", [dict objectForKey:kCommandString]);
}

// Enqueued as a two-command list so the existing list handling keeps the queue in step: if the
// `if` fails, tmux sends no block for the branch, and the error autofails the second entry.
- (void)sendGuardedCommand:(NSString *)command
            responseTarget:(id)target
          responseSelector:(SEL)selector
            responseObject:(id)obj {
    NS_VALID_UNTIL_END_OF_SCOPE TmuxGateway *selfRef = self;

    if (detachSent_ || disconnected_) {
        return;
    }
    NSString *commandWithNewline = [command stringByAppendingString:self.newline];
    NSMutableDictionary *guardDict = [[self dictionaryForCommand:commandWithNewline
                                                  responseTarget:nil
                                                responseSelector:nil
                                                  responseObject:nil
                                                           flags:kTmuxGatewayCommandShouldTolerateErrors] mutableCopy];
    guardDict[kCommandIsInList] = @YES;
    NSMutableDictionary *branchDict = [[self dictionaryForCommand:[@"(branch of) " stringByAppendingString:commandWithNewline]
                                                   responseTarget:target
                                                 responseSelector:selector
                                                   responseObject:obj
                                                            flags:kTmuxGatewayCommandShouldTolerateErrors] mutableCopy];
    branchDict[kCommandIsInList] = @YES;
    branchDict[kCommandIsLastInList] = @YES;
    [self enqueueCommandDict:guardDict];
    if (disconnected_) {
        return;
    }
    [self enqueueCommandDict:branchDict];
    if (disconnected_) {
        return;
    }
    TmuxLog(@"Send guarded command: %@", commandWithNewline);
    [self write:commandWithNewline];
}

- (void)sendCommandList:(NSArray *)commandDicts {
    [self sendCommandList:commandDicts initial:NO];
}

- (void)sendCommandList:(NSArray *)commandDicts initial:(BOOL)initial
{
    if (detachSent_ || disconnected_ || commandDicts.count == 0) {
        return;
    }
    NSMutableString *cmd = [NSMutableString string];
    NSString *sep = @"";
    TmuxLog(@"-- Begin command list --");
    for (NSDictionary *dict in commandDicts) {
        [cmd appendString:sep];
        [cmd appendString:[dict objectForKey:kCommandString]];
        NSMutableDictionary *amended = [NSMutableDictionary dictionaryWithDictionary:dict];
        if (dict == [commandDicts lastObject]) {
            [amended setObject:@YES forKey:kCommandIsLastInList];
        }
        [amended setObject:@YES forKey:kCommandIsInList];
        if (initial && dict == [commandDicts lastObject]) {
            [amended setObject:@YES forKey:kCommandIsInitial];
        }
        [self enqueueCommandDict:amended];
        if (disconnected_) {
            RLog(@"Aborting! Disconnected");
            return;
        }
        sep = @"; ";
        TmuxLog(@"Add command to list: %@", [dict objectForKey:kCommandString]);
    }
    TmuxLog(@"-- End command list --");
    [cmd appendString:self.newline];
    TmuxLog(@"Send command (list): %@", cmd);
    [self write:cmd];
}

- (void)enableWritesAfterDelay {
    // Wait a second in case we read nonsense that causes us to disconnect.
    // This can happen if the tmux server died and we are writing to a shell prompt.
    // The initial ^C is sent unconditionally.
    [self performSelector:@selector(enableWrites) withObject:nil afterDelay:1.0];
}

- (void)cancelDelayedWritesAndDiscardQueue {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(enableWrites) object:nil];
    RLog(@"Discarding unwritten commands: %@", RLogRedact(_writeQueue, [NSString stringWithFormat:@"[%@ characters]", @(_writeQueue.length)]));
    [_writeQueue setString:@""];
}

- (void)enableWrites {
    _canWrite = YES;
    [self flushWriteQueue];
}

- (void)write:(NSString *)string {
    if (_canWrite) {
        [delegate_ tmuxWriteString:string];
        return;
    }
    RLog(@"Defer writing %@", RLogRedact(string, [NSString stringWithFormat:@"[%@ characters]", @(string.length)]));
    [_writeQueue appendString:string];
}

- (void)flushWriteQueue {
    RLog(@"flushWriteQueue: %@", RLogRedact(_writeQueue, [NSString stringWithFormat:@"[%@ characters]", @(_writeQueue.length)]));
    if (!_writeQueue.length) {
        return;
    }
    assert(_canWrite);
    [delegate_ tmuxWriteString:_writeQueue];
    _writeQueue = nil;
}

- (NSWindowController<iTermWindowController> *)window {
    return [delegate_ tmuxGatewayWindow];
}

- (iTermTmuxSubscriptionHandle *)subscribeToFormat:(NSString *)format
                                            target:(NSString *)target
                                             block:(void (^)(NSString *,
                                                             NSArray<NSString *> *))block {
    iTermTmuxSubscriptionHandle *handle = [[iTermTmuxSubscriptionHandle alloc] initWithBlock:block];
    NSString *subscribe = [NSString stringWithFormat:@"refresh-client -B '%@:%@:%@'",
                           handle.identifier,
                           target ?: @"",
                           format];
    _subscriptions[handle.identifier] = handle;
    [self sendCommand:subscribe
       responseTarget:self
     responseSelector:@selector(didSubscribe:handleID:)
       responseObject:handle.identifier
                flags:kTmuxGatewayCommandShouldTolerateErrors];
    return handle;
}

- (void)didSubscribe:(NSString *)result handleID:(NSString *)handleID {
    [_subscriptions[handleID] setInitialized:YES];
    if (result) {
        [_subscriptions[handleID] setValid];
    }
}

- (void)unsubscribe:(iTermTmuxSubscriptionHandle *)handle {
    if (!handle) {
        return;
    }
    if (!handle.isValid && handle.initialized) {
        // This tmux doesn't support subscriptions.
        return;
    }
    // Regardless of whether it was initialized, unsubscribe. That allows us to
    // unsubscribe before we get the response to subscribing in case it will
    // succeed.
    NSString *subscribe = [NSString stringWithFormat:@"refresh-client -B '%@'",
                           handle.identifier];
    [_subscriptions removeObjectForKey:handle.identifier];
    [self sendCommand:subscribe
       responseTarget:nil
     responseSelector:nil
       responseObject:nil
                flags:kTmuxGatewayCommandShouldTolerateErrors];
}

- (BOOL)supportsSubscriptions {
    return [self versionAtLeastDecimalNumberWithString:@"3.2"];
}

@end
