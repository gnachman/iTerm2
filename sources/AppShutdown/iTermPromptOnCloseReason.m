//
//  iTermPromptOnCloseReason.m
//  iTerm2
//
//  Created by George Nachman on 11/29/16.
//
//

#import "iTermPromptOnCloseReason.h"
#import "iTerm2SharedARC-Swift.h"
#import "ITAddressBookMgr.h"
#import "NSArray+iTerm.h"

@interface iTermPromptOnCloseReason()
@property (nonatomic, readonly) NSNumber *priority;
+ (NSString *)groupFooter;
@end

@interface iTermPromptOnCloseCompoundReason : iTermPromptOnCloseReason
@end

@implementation iTermPromptOnCloseCompoundReason {
    NSMutableArray<iTermPromptOnCloseReason *> *_children;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _children = [[NSMutableArray alloc] init];
    }
    return self;
}

- (void)dealloc {
    [_children release];
    [super dealloc];
}

- (BOOL)hasReason {
    return _children.count > 0;
}

- (NSString *)message {
    NSArray<iTermPromptOnCloseReason *> *sortedReasons = [_children sortedArrayUsingComparator:^NSComparisonResult(iTermPromptOnCloseReason *_Nonnull obj1,
                                                                                                                   iTermPromptOnCloseReason *_Nonnull obj2) {
        return [obj1.priority compare:obj2.priority];
    }];

    __block NSString *previousMessage = nil;
    NSArray *uniqueReasons = [sortedReasons filteredArrayUsingBlock:^BOOL(iTermPromptOnCloseReason *reason) {
        // previousMessage is nil for the first reason. -isEqualToString: is declared
        // nonnull and returns NO for nil, so the first reason is always kept.
        BOOL ok = !previousMessage || ![reason.message isEqualToString:previousMessage];
        previousMessage = reason.message;
        return ok;
    }];

    __block Class previousClass = [uniqueReasons.firstObject class];
    NSArray *prettyReasons = [uniqueReasons flatMapWithBlock:^id(iTermPromptOnCloseReason *reason) {
        NSString *formattedMessage = [@"• " stringByAppendingString:reason.message];
        NSString *groupFooter = [previousClass groupFooter];
        NSArray *result;
        if (reason.class != previousClass && groupFooter) {
            result = @[ groupFooter, @"", formattedMessage ];
        } else {
            result = @[ formattedMessage ];
        }
        previousClass = [reason class];
        return result;
    }];
    if ([previousClass groupFooter]) {
        prettyReasons = [prettyReasons arrayByAddingObject:[previousClass groupFooter]];
    }

    return [prettyReasons componentsJoinedByString:@"\n"];
}

- (void)addReason:(iTermPromptOnCloseReason *)reason {
    if ([reason isKindOfClass:[iTermPromptOnCloseCompoundReason class]]) {
        iTermPromptOnCloseCompoundReason *compound = (iTermPromptOnCloseCompoundReason *)reason;
        for (iTermPromptOnCloseReason *child in compound->_children) {
            [self addReason:child];
        }
    } else {
        [_children addObject:reason];
    }
}

- (NSNumber *)priority {
    [self doesNotRecognizeSelector:_cmd];
    return nil;
}

@end

// Base class for reasons that come from the profile’s prompt-on-close setting.
@interface iTermPromptOnCloseProfileReason : iTermPromptOnCloseReason
@end

@implementation iTermPromptOnCloseProfileReason

+ (NSString *)groupFooter {
    return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PromptOnCloseReason.ChangeSettingIn", nil, [NSBundle mainBundle], @"You can change this setting in “%@”.", @"Footer under the reasons iTerm2 asks for confirmation before closing sessions because of a profile setting. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."), [iTermSettingsPath pathToReference:iTermSettingsPathReferencePromptBeforeClosing]];
}

@end

@interface iTermPromptOnCloseAlwaysReason : iTermPromptOnCloseProfileReason
@end

@implementation iTermPromptOnCloseAlwaysReason {
    NSString *_name;
}

- (instancetype)initWithProfileName:(NSString *)name {
    self = [super init];
    if (self) {
        _name = [name copy];
    }
    return self;
}

- (void)dealloc {
    [_name release];
    [super dealloc];
}

- (NSString *)message {
    return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PromptOnCloseReason.ProfileAlwaysPrompts", nil, [NSBundle mainBundle], @"The profile “%@” always requires confirmation.", @"Reason shown for a close or quit confirmation; %@ is a profile name"), _name];
}

- (NSNumber *)priority {
    return @50;
}

@end

@interface iTermPromptOnCloseBlockedReason : iTermPromptOnCloseProfileReason
@end

@implementation iTermPromptOnCloseBlockedReason {
    NSString *_name;
    NSArray<NSString *> *_jobs;
}

- (instancetype)initWithName:(NSString *)name jobs:(NSArray<NSString *> *)jobs {
    self = [super init];
    if (self) {
        _name = [name copy];
        _jobs = [jobs copy];
    }
    return self;
}

- (void)dealloc {
    [_name release];
    [_jobs release];
    [super dealloc];
}

- (NSString *)message {
    const NSInteger maxJobsToList = 3;
    if (_jobs.count <= maxJobsToList) {
        return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PromptOnCloseReason.RunningJobs", nil, [NSBundle mainBundle], @"A session with profile “%1$@” is running %2$@.", @"Reason shown for a close or quit confirmation; %1$@ is a profile name and %2$@ is a list of one to three job names like “vim, make, and ssh”"),
                _name,
                [NSListFormatter localizedStringByJoiningStrings:_jobs]];
    } else {
        return [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"PromptOnCloseReason.RunningManyJobs", nil, [NSBundle mainBundle], @"A session with profile “%1$@” is running %2$@, and %3$lld other jobs.", @"Reason shown for a close or quit confirmation; %1$@ is a profile name, %2$@ is a comma-separated list of three job names, and %3$lld is the number of additional jobs"),
                _name,
                [[_jobs subarrayWithRange:NSMakeRange(0, maxJobsToList)] componentsJoinedByString:@", "],
                (long long)(_jobs.count - maxJobsToList)];
    }
}

- (NSNumber *)priority {
    return @25;
}

@end

@interface iTermPromptOnCloseMessageReason : iTermPromptOnCloseReason
@end

@implementation iTermPromptOnCloseMessageReason {
    NSString *_message;
    // Makes the message when it's shown, for one that names a place in Settings: finding its path
    // can load the Settings window, which isn't worth doing for a reason that's never shown.
    NSString *(^_messageProvider)(void);
    double _priority;
}

- (instancetype)initWithMessage:(NSString *)message priority:(double)priority {
    self = [super init];
    if (self) {
        _message = [message copy];
        _priority = priority;
    }
    return self;
}

- (instancetype)initWithMessageProvider:(NSString *(^)(void))messageProvider priority:(double)priority {
    self = [super init];
    if (self) {
        _messageProvider = [messageProvider copy];
        _priority = priority;
    }
    return self;
}

- (void)dealloc {
    [_message release];
    [_messageProvider release];
    [super dealloc];
}

- (NSString *)message {
    if (_messageProvider) {
        return _messageProvider();
    }
    return _message;
}

- (NSNumber *)priority {
    return @(_priority);
}

@end

@implementation iTermPromptOnCloseReason

+ (instancetype)noReason {
    return [[[iTermPromptOnCloseCompoundReason alloc] init] autorelease];
}

+ (instancetype)profileAlwaysPrompts:(Profile *)profile {
    return [[[iTermPromptOnCloseAlwaysReason alloc] initWithProfileName:profile[KEY_NAME]] autorelease];
}

+ (instancetype)profile:(Profile *)profile blockedByJobs:(NSArray<NSString *> *)jobs {
    return [[[iTermPromptOnCloseBlockedReason alloc] initWithName:profile[KEY_NAME] jobs:jobs] autorelease];
}

+ (instancetype)alwaysConfirmQuitPreferenceEnabled {
    return [[[iTermPromptOnCloseMessageReason alloc] initWithMessageProvider:^NSString *{
        return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PromptOnCloseReason.ConfirmQuitEnabled", nil, [NSBundle mainBundle], @"“%@” is enabled and there is at least one terminal window.", @"A reason iTerm2 asks for confirmation before quitting. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."), [iTermSettingsPath pathToReference:iTermSettingsPathReferenceConfirmQuit]];
    } priority:100] autorelease];
}

+ (instancetype)alwaysConfirmQuitPreferenceEvenIfThereAreNoWindowsEnabled {
    return [[[iTermPromptOnCloseMessageReason alloc] initWithMessageProvider:^NSString *{
        return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PromptOnCloseReason.ConfirmQuitEvenWithNoWindowsEnabled", nil, [NSBundle mainBundle], @"“%1$@” and “%2$@” are enabled.", @"A reason iTerm2 asks for confirmation before quitting. Each placeholder is the path to a setting in Settings, such as “Settings › General › Closing › Confirm “Quit iTerm2 (⌘Q)””, shown verbatim. Use words that take the grammatical case themselves so the paths needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."), [iTermSettingsPath pathToReference:iTermSettingsPathReferenceConfirmQuit], [iTermSettingsPath pathToReference:iTermSettingsPathReferenceConfirmQuitEvenIfThereAreNoWindows]];
    } priority:100] autorelease];
}

+ (instancetype)closingMultipleSessionsPreferenceEnabled {
    return [[[iTermPromptOnCloseMessageReason alloc] initWithMessageProvider:^NSString *{
        return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PromptOnCloseReason.ConfirmClosingMultipleSessionsEnabled", nil, [NSBundle mainBundle], @"“%@” is enabled.", @"A reason iTerm2 asks for confirmation before closing more than one session. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."), [iTermSettingsPath pathToReference:iTermSettingsPathReferenceConfirmClosingMultipleSessions]];
    } priority:90] autorelease];
}

+ (instancetype)tmuxClientsAlwaysPromptBecauseJobsAreNotExposed {
    return [[[iTermPromptOnCloseMessageReason alloc] initWithMessage:NSLocalizedStringWithDefaultValue(@"PromptOnCloseReason.TmuxJobsNotExposed", nil, [NSBundle mainBundle], @"A tmux session is configured to prompt if jobs are running, but tmux doesn’t expose the process tree.", @"Reason shown for a close or quit confirmation when iTerm2 can’t tell which jobs are running in tmux") priority:80] autorelease];
}

+ (instancetype)sessionIsLocked {
    return [[[iTermPromptOnCloseMessageReason alloc] initWithMessage:NSLocalizedStringWithDefaultValue(@"PromptOnCloseReason.PaneLocked", nil, [NSBundle mainBundle], @"This pane is locked.", @"Reason shown for a close or quit confirmation when a split pane is locked") priority:75] autorelease];
}

+ (instancetype)tabIsPinnedWithNumber:(int)tabNumber {
    NSString *const message = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PromptOnCloseReason.TabPinned", nil, [NSBundle mainBundle], @"Tab #%d is pinned.", @"Reason shown for a close or quit confirmation; %d is the tab’s number"), tabNumber];
    return [[[iTermPromptOnCloseMessageReason alloc] initWithMessage:message priority:70] autorelease];
}

- (BOOL)hasReason {
    return YES;
}

+ (NSString *)groupFooter {
    return nil;
}


- (NSString *)message {
    [self doesNotRecognizeSelector:_cmd];
    return @"";
}

- (void)addReason:(iTermPromptOnCloseReason *)reason {
    [self doesNotRecognizeSelector:_cmd];
}

@end
