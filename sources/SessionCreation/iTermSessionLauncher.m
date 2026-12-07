//
//  iTermSessionLauncher.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/11/19.
//

#import "iTermSessionLauncher.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermApplication.h"
#import "iTermController.h"
#import "iTermPreferences.h"
#import "iTermProfilePreferences.h"
#import "iTermSessionFactory.h"
#import "iTermWarning.h"
#import "NSArray+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSURL+iTerm.h"
#import "ProfileModel.h"
#import "PTYSession.h"
#import "PseudoTerminal.h"

@implementation iTermSessionLauncher {
    BOOL _finished;
    BOOL _haveSetSession;
    BOOL _launched;
    id _keepAlive;  // reference to self so I don't get released before completion.
    // The style used to place the session, once decided. Placing it can change the window's
    // current tab, so it isn't recomputed afterwards.
    BOOL _haveResolvedStyle;
    iTermOpenStyle _resolvedStyle;
}

+ (BOOL)profileIsWellFormed:(Profile *)profile {
    NSFont *font = [ITAddressBookMgr fontWithDesc:[profile objectForKey:KEY_NORMAL_FONT]
                                 ligaturesEnabled:[iTermProfilePreferences boolForKey:KEY_ASCII_LIGATURES
                                                                            inProfile:profile]];
    if (!font) {
        [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"SessionLauncher.FontNotFoundMessage", nil, [NSBundle mainBundle], @"Couldn’t find the specified font “%@” or the fallback standard fixed-pitch font, Menlo. Please ensure at least one of these is installed.", @"Warning shown when the profile’s font and the fallback font cannot be loaded. %@ is the font name."), profile[KEY_NORMAL_FONT]]
                                   actions:@[ iTermLocalizedOK() ]
                                 accessory:nil
                                identifier:nil
                               silenceable:kiTermWarningTypePersistent
                                   heading:NSLocalizedStringWithDefaultValue(@"SessionLauncher.InvalidProfileHeading", nil, [NSBundle mainBundle], @"Invalid Profile", @"Heading of a warning that the profile is invalid.")
                                    window:nil];
        return NO;
    }
    return YES;
}

+ (void)launchBookmark:(NSDictionary *)bookmarkData
            inTerminal:(PseudoTerminal *)theTerm
    respectTabbingMode:(BOOL)respectTabbingMode
            completion:(void (^)(PTYSession *session))completion {
    return [self launchBookmark:bookmarkData
                     inTerminal:theTerm
                          style:iTermOpenStyleTab
                        withURL:nil
                       hotkeyWindowType:iTermHotkeyWindowTypeNone
                        makeKey:YES
                    canActivate:YES
             respectTabbingMode:respectTabbingMode
                          index:nil
                        command:nil
                    makeSession:nil
                 didMakeSession:completion
                     completion:nil];
}

+ (void)launchBookmark:(NSDictionary *)bookmarkData
            inTerminal:(PseudoTerminal *)theTerm
                 style:(iTermOpenStyle)style
               withURL:(NSString *)url
      hotkeyWindowType:(iTermHotkeyWindowType)hotkeyWindowType
               makeKey:(BOOL)makeKey
           canActivate:(BOOL)canActivate
    respectTabbingMode:(BOOL)respectTabbingMode
                 index:(NSNumber *)index
               command:(NSString *)command
           makeSession:(void (^)(Profile *profile, PseudoTerminal *windowController, void (^completion)(PTYSession *)))makeSession
        didMakeSession:(void (^)(PTYSession *))didMakeSession
            completion:(void (^ _Nullable)(PTYSession *, BOOL))completion {
    iTermSessionLauncher *launcher = [[iTermSessionLauncher alloc] initWithProfile:bookmarkData windowController:theTerm];
    launcher.style = style;
    launcher.url = url;
    launcher.hotkeyWindowType = hotkeyWindowType;
    launcher.makeKey = makeKey;
    launcher.canActivate = canActivate;
    launcher.respectTabbingMode = respectTabbingMode;
    launcher.command = command;
    if (makeSession) {
        launcher.makeSession = makeSession;
    }
    launcher.didCreateSession = didMakeSession;
    launcher.index = index;
    [launcher launchWithCompletion:completion];
}

+ (PTYSession *)synchronouslyLaunchProfile:(nullable NSDictionary *)bookmarkData
                                inTerminal:(nullable PseudoTerminal *)theTerm
                                   withURL:(nullable NSString *)url
                          hotkeyWindowType:(iTermHotkeyWindowType)hotkeyWindowType
                                   makeKey:(BOOL)makeKey
                               canActivate:(BOOL)canActivate
                        respectTabbingMode:(BOOL)respectTabbingMode
                                     index:(NSNumber * _Nullable)index
                                   command:(nullable NSString *)command
                               makeSession:(PTYSession *(^)(Profile *profile, PseudoTerminal *windowController))makeSession {
    iTermSessionLauncher *launcher = [[iTermSessionLauncher alloc] initWithProfile:bookmarkData windowController:theTerm];
    launcher.url = url;
    launcher.hotkeyWindowType = hotkeyWindowType;
    launcher.makeKey = makeKey;
    launcher.canActivate = canActivate;
    launcher.respectTabbingMode = respectTabbingMode;
    launcher.command = command;
    launcher.index = index;
    return [launcher launchSynchronously:makeSession];
}


- (instancetype)initWithProfile:(nullable Profile *)profile
               windowController:(nullable PseudoTerminal *)windowController {
    self = [super init];
    if (self) {
        _style = iTermOpenStyleTab;
        _profile = [profile copy];
        _windowController = windowController;
        _makeKey = YES;
        _canActivate = YES;
        _respectTabbingMode = NO;
        _hotkeyWindowType = iTermHotkeyWindowTypeNone;
    }
    return self;
}

- (void)launchWithCompletion:(void (^ _Nullable)(PTYSession *session, BOOL ok))completion {
    _completion = [completion copy];
    [self prepareToLaunch];

    Profile *profile = [self modifiedProfile];
    if (!profile) {
        RLog(@"No profile");
        [self setFinishedWithSuccess:NO];
        self.session = nil;
        return;
    }

    BOOL toggle = NO;
    PseudoTerminal *windowController = [self possiblyNewWindowControllerForProfile:profile
                                                         toggleFullScreen:&toggle];
    if (toggle) {
        windowController.fullScreenPromise = [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
            windowController.fullScreenEnteredSeal = seal;
        }];
    }
    __weak __typeof(self) weakSelf = self;
    [self makeSessionWithProfile:profile
                windowController:windowController
                      completion:
     ^(PTYSession *session, BOOL willCallCompletionBlock) {
         RLog(@"session=%@ willCallCompletionBlock=%@", session, @(willCallCompletionBlock));
         if (!session && windowController.numberOfTabs == 0) {
             DLog(@"abort");
             [[windowController window] close];
             if (!willCallCompletionBlock) {
                 [weakSelf setFinishedWithSuccess:NO];
             }
             weakSelf.session = nil;
             return;
         }
         [self setSession:session withSideEffects:NO];
         if (toggle) {
             DLog(@"toggle");
             [windowController delayedEnterFullscreen];
         }
         [weakSelf makeKeyAndActivateIfNeeded:windowController];

         if (!willCallCompletionBlock) {
             [weakSelf setFinishedWithSuccess:YES];
         }
         [self setSession:session withSideEffects:YES];
     }];
}

- (PTYSession *)launchSynchronously:(PTYSession *(^)(Profile *profile, PseudoTerminal *windowController))makeSession  {
    [self prepareToLaunch];

    Profile *profile = [self modifiedProfile];
    if (!profile) {
        RLog(@"No profile");
        [self setFinishedWithSuccess:NO];
        self.session = nil;
        return nil;
    }

    BOOL toggle = NO;
    PseudoTerminal *windowController = [self possiblyNewWindowControllerForProfile:profile
                                                         toggleFullScreen:&toggle];
    if (toggle) {
        windowController.fullScreenPromise = [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
            windowController.fullScreenEnteredSeal = seal;
        }];
    }
    PTYSession *session = makeSession(profile, windowController);
    if (!session && windowController.numberOfTabs == 0) {
        DLog(@"abort");
        [[windowController window] close];
        [self setFinishedWithSuccess:NO];
        self.session = nil;
        return nil;
    }
    [self setSession:session withSideEffects:NO];
    if (toggle) {
        DLog(@"toggle");
        [windowController delayedEnterFullscreen];
    }
    [self makeKeyAndActivateIfNeeded:windowController];

    [self setFinishedWithSuccess:YES];
    [self setSession:session withSideEffects:YES];

    return session;
}

- (void)prepareToLaunch {
    DLog(@"Preparing to launch a session.");
    DLog(@"Profile:\n%@", _profile);
    DLog(@"URL: %@", _url);
    DLog(@"hotkey window type: %@", @(_hotkeyWindowType));
    DLog(@"makeKey: %@", @(_makeKey));
    DLog(@"canActivate: %@", @(_canActivate));
    DLog(@"command: %@", _command);
    assert(!_launched);
    _launched = YES;
    _keepAlive = self;
}

- (void)makeKeyAndActivateIfNeeded:(PseudoTerminal *)term {
    DLog(@"called");
    if (!_makeKey) {
        DLog(@"make key off");
        return;
    }
    if ([[term window] isKeyWindow]) {
        DLog(@"already key");
        return;
    }
    // When this function is activated from the dock icon's context menu make sure
    // that the new window is on top of all other apps' windows. For some reason,
    // makeKeyAndOrderFront does nothing.
    if ([term.window isKindOfClass:[iTermPanel class]]) {
        DLog(@"is panel; set canActivate to NO");
        _canActivate = NO;
    }
    if (_canActivate) {
        DLog(@"Activating app");
        // activateIgnoringApp: happens asynchronously which means doing makeKeyAndOrderFront:
        // immediately after it won't do what you want. Issue 6397
        NSWindow *termWindow = [term window];
        [[iTermApplication sharedApplication] activateAppWithCompletion:^{
            DLog(@"App activated. Order window front.");
            [termWindow makeKeyAndOrderFront:nil];
        }];
    } else {
        DLog(@"Order window front");
        [[term window] makeKeyAndOrderFront:nil];
    }
    if (_canActivate) {
        DLog(@"Arrange in front");
        [NSApp arrangeInFront:self];
    }
}

- (void)makeSessionWithProfile:(Profile *)profile
              windowController:(PseudoTerminal *)windowController
                    completion:(void (^)(PTYSession *, BOOL willCallCompletionBlock))completion {
    if (_makeSession) {
        [self makeSessionByBlockWithProfile:profile
                           windowController:windowController
                                 completion:completion];
    } else if (_url) {
        [self makeSessionByURLWithProfile:profile
                         windowController:windowController
                               completion:completion];
    } else {
        [self makeSessionByDefaultWithProfile:profile
                             windowController:windowController
                                   completion:completion];
    }
}

// A floating or split pane that can't go into the current tab opens in a new tab instead. That
// includes a tmux tab: this session isn't a tmux pane, so it must not go into one.
- (iTermOpenStyle)styleForWindowController:(PseudoTerminal *)windowController {
    switch (_style) {
        case iTermOpenStyleFloatingPane:
            if (![windowController canInstallNativeFloatingPane]) {
                DLog(@"Can't add a floating pane to the current tab; open a tab instead");
                return iTermOpenStyleTab;
            }
            break;
        case iTermOpenStyleVerticalSplit:
        case iTermOpenStyleHorizontalSplit:
            if (windowController && ![windowController canInstallNativeSplitPane]) {
                DLog(@"Can't add a split pane to the current tab; open a tab instead");
                return iTermOpenStyleTab;
            }
            break;
        case iTermOpenStyleTab:
        case iTermOpenStyleWindow:
            break;
    }
    return _style;
}

// Decides where the session goes and remembers it for -objectType.
- (iTermOpenStyle)resolveStyleForWindowController:(PseudoTerminal *)windowController {
    _resolvedStyle = [self styleForWindowController:windowController];
    _haveResolvedStyle = YES;
    return _resolvedStyle;
}

- (void)makeSessionByBlockWithProfile:(Profile *)profile
                     windowController:(PseudoTerminal *)windowController
                           completion:(void (^)(PTYSession *, BOOL willCallCompletionBlock))completion {
    DLog(@"Create a session via callback");
    _makeSession(profile, windowController, ^(PTYSession *session) {
        DLog(@"Created a session: %@", session);
        completion(session, NO);
    });
}

- (void)makeSessionByURLWithProfile:(Profile *)profile
                   windowController:(PseudoTerminal *)windowController
                         completion:(void (^)(PTYSession *, BOOL willCallCompletionBlock))completion {
    // _url can be an ssh:// URL embedding user:password@host; redact it for the ring.
    RLog(@"Creating a new session by URL: %@", RLogRedact(_url, [[NSURL URLWithString:_url] it_redactedDescription] ?: @"(redacted)"));
    PTYSession *session = [windowController.sessionFactory newSessionWithProfile:profile
                                                                          parent:nil];
    session.browserTarget = self.browserTarget;
    const BOOL saved = windowController.automaticallySelectNewTabs;
    const iTermOpenStyle style = [self resolveStyleForWindowController:windowController];
    switch (style) {
        case iTermOpenStyleFloatingPane:
            [windowController installNewFloatingSession:session
                                                  inTab:windowController.currentTab
                                          parentSession:nil];
            break;

        case iTermOpenStyleVerticalSplit:
        case iTermOpenStyleHorizontalSplit:
            if (windowController.numberOfTabs > 0) {
                [windowController splitVertically:style == iTermOpenStyleVerticalSplit
                                           before:NO
                                    addingSession:session
                                    targetSession:windowController.currentSession
                                     performSetup:YES];
                break;
            } else {
                // FALL THROUGH - create a new tab
            }

        case iTermOpenStyleWindow:
        case iTermOpenStyleTab:
            windowController.automaticallySelectNewTabs = !self.disableAutomaticTabSelection;
            [windowController addSessionInNewTab:session];
            windowController.automaticallySelectNewTabs = saved;
            break;
    }
    __weak __typeof(self) weakSelf = self;

    if ([[NSNumber castFrom:profile[KEY_LOCK_SCROLL_ON_LAUNCH]] boolValue]) {
        // This is the earliest we can do this because the session needs to have a view for it to work.
        [session lockScroll];
    }

    iTermSessionAttachOrLaunchRequest *launchRequest =
    [iTermSessionAttachOrLaunchRequest launchRequestWithSession:session
                                                      canPrompt:YES
                                                     objectType:self.objectType
                                            hasServerConnection:NO
                                               serverConnection:(iTermGeneralServerConnection){}
                                                      urlString:_url
                                                   allowURLSubs:YES
                                                    environment:@{}
                                                    customShell:[ITAddressBookMgr customShellForProfile:profile]
                                                         oldCWD:nil
                                                 forceUseOldCWD:NO
                                                        command:nil
                                                         isUTF8:nil
                                                  substitutions:nil
                                               windowController:windowController
                                                          ready:^(BOOL ok) {
        if (ok) {
            DLog(@"success");
            completion(session, YES);
        } else {
            DLog(@"failure");
            [self setFinishedWithSuccess:NO];
            completion(nil, YES);
        }
    }
                                                     completion:
     ^(PTYSession *newSession, BOOL ok) {
        RLog(@"launch by url finished with ok=%@", @(ok));
        [newSession loadDeferredURLIfNeeded];
        [weakSelf setFinishedWithSuccess:ok];
    }];
    [windowController.sessionFactory attachOrLaunchWithRequest:launchRequest];
}

- (void)makeSessionByDefaultWithProfile:(Profile *)profile
                       windowController:(PseudoTerminal *)windowController
                             completion:(void (^)(PTYSession *, BOOL willCallCompletionBlock))completion {
    const iTermOpenStyle style = [self resolveStyleForWindowController:windowController];
    switch (style) {
        case iTermOpenStyleFloatingPane:
            [self makeSessionByCreatingPaneWithProfile:profile
                                                 style:style
                                      windowController:windowController
                                            completion:completion];
            break;

        case iTermOpenStyleVerticalSplit:
        case iTermOpenStyleHorizontalSplit:
            if (windowController.numberOfTabs > 0) {
                [self makeSessionByCreatingPaneWithProfile:profile
                                                     style:style
                                          windowController:windowController
                                                completion:completion];
                break;
            } else {
                // FALL THROUGH - create a new tab
            }

        case iTermOpenStyleTab:
        case iTermOpenStyleWindow:
            [self makeSessionByCreatingTabWithProfile:profile
                                     windowController:windowController
                                           completion:completion];
            break;
    }
}

- (void)makeSessionByCreatingTabWithProfile:(Profile *)profile
                           windowController:(PseudoTerminal *)windowController
                                 completion:(void (^)(PTYSession *, BOOL willCallCompletionBlock))completion {
    DLog(@"Make session by creating tab");
    __weak __typeof(self) weakSelf = self;
    const BOOL saved = windowController.automaticallySelectNewTabs;
    windowController.automaticallySelectNewTabs = !self.disableAutomaticTabSelection;
    __weak __typeof(windowController) weakWindowController = windowController;
    [windowController asyncCreateTabWithProfile:profile
                                    withCommand:_command
                                    environment:nil
                                       tabIndex:self.index
                                 didMakeSession:^(PTYSession *session) { completion(session, YES); }
                                completion:^(PTYSession *newSession, BOOL ok) {
        weakWindowController.automaticallySelectNewTabs = saved;
        [weakSelf setFinishedWithSuccess:ok]; }]
    ;
}

// A split pane or a floating pane, by style.
- (void)makeSessionByCreatingPaneWithProfile:(Profile *)profile
                                       style:(iTermOpenStyle)style
                            windowController:(PseudoTerminal *)windowController
                                  completion:(void (^)(PTYSession *, BOOL willCallCompletionBlock))completion {
    if (_command.length > 0) {
        profile = [[profile
                    dictionaryBySettingObject:kProfilePreferenceCommandTypeCustomValue
                                       forKey:KEY_CUSTOM_COMMAND]
                   dictionaryBySettingObject:_command
                                      forKey:KEY_COMMAND_LINE];
    }
    PTYSession *session = [windowController.sessionFactory newSessionWithProfile:profile
                                                                          parent:nil];
    if (style == iTermOpenStyleFloatingPane) {
        [windowController installNewFloatingSession:session
                                              inTab:windowController.currentTab
                                      parentSession:nil];
    } else {
        [windowController splitVertically:style == iTermOpenStyleVerticalSplit
                                   before:NO
                            addingSession:session
                            targetSession:windowController.currentSession
                             performSetup:YES];
    }
    __weak __typeof(self) weakSelf = self;
    iTermSessionAttachOrLaunchRequest *launchRequest =
    [iTermSessionAttachOrLaunchRequest launchRequestWithSession:session
                                                      canPrompt:YES
                                                     objectType:self.objectType
                                            hasServerConnection:NO
                                               serverConnection:(iTermGeneralServerConnection){}
                                                      urlString:_url
                                                   allowURLSubs:YES
                                                    environment:@{}
                                                    customShell:[ITAddressBookMgr customShellForProfile:profile]
                                                         oldCWD:nil
                                                 forceUseOldCWD:NO
                                                        command:nil
                                                         isUTF8:nil
                                                  substitutions:nil
                                               windowController:windowController
                                                          ready:^(BOOL ok) {
        if (ok) {
            DLog(@"success");
            completion(session, YES);
        } else {
            DLog(@"failure");
            [self setFinishedWithSuccess:NO];
            completion(nil, YES);
        }
    }
                                                     completion:
     ^(PTYSession *newSession, BOOL ok) {
        RLog(@"launch by url finished with ok=%@", @(ok));
        [newSession loadDeferredURLIfNeeded];
        [weakSelf setFinishedWithSuccess:ok];
    }];
    [windowController.sessionFactory attachOrLaunchWithRequest:launchRequest];
}

- (NSDictionary *)profile:(NSDictionary *)aDict
        modifiedToOpenURL:(NSString *)url
            forObjectType:(iTermObjectType)objectType {
    const BOOL browser = [aDict[KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeBrowserValue];
    if (browser) {
        MutableProfile *temp = [aDict mutableCopy];
        temp[KEY_INITIAL_URL] = url;
        return temp;
    }
    const BOOL custom = [aDict[KEY_CUSTOM_COMMAND] isEqualToString:kProfilePreferenceCommandTypeCustomValue];
    if (aDict == nil ||
        [[ITAddressBookMgr bookmarkCommandSwiftyString:aDict
                                         forObjectType:objectType] isEqualToString:@"$$"] ||
        !custom) {
        Profile *prototype = aDict;
        if (!prototype) {
            prototype = [[iTermController sharedInstance] defaultBookmark];
        }

        NSURL *urlRep = [NSURL URLWithString:url];
        NSString *urlType = [urlRep scheme];
        DLog(@"urlType=%@", urlType);
        if ([urlType compare:@"ssh" options:NSCaseInsensitiveSearch] == NSOrderedSame) {
            return [self profileByModifyingProfile:prototype toSshTo:urlRep];
        } else if ([urlType compare:@"ftp" options:NSCaseInsensitiveSearch] == NSOrderedSame) {
            return [self profileByModifyingProfile:prototype toFtpTo:url];
        } else if ([urlType compare:@"telnet" options:NSCaseInsensitiveSearch] == NSOrderedSame) {
            return [self profileByModifyingProfile:prototype toTelnetTo:urlRep];
        } else if ([urlType compare:@"x-man-page" options:NSCaseInsensitiveSearch] == NSOrderedSame) {
            return [self profileByModifyingProfile:prototype toShowManPage:urlRep];
        } else if (!aDict) {
            return [prototype copy];
        } else {
            return prototype;
        }
    } else {
        DLog(@"no subs");
        return aDict;
    }
}

- (NSString *)validatedAndShellEscapedUsername:(NSString *)username {
    return [username sanitizedUsername];
}

- (NSString *)validatedAndShellEscapedHostname:(NSString *)hostname {
    return [hostname sanitizedHostname];
}

// Returns YES if every character of string is in allowed and the first
// character is in allowedFirst. Validation is by allowlist, not blacklist, so
// backslashes, control characters, and anything else we did not think of are
// rejected rather than passed through.
+ (BOOL)string:(NSString *)string
    hasFirstCharacterIn:(NSCharacterSet *)allowedFirst
       remainingCharactersIn:(NSCharacterSet *)allowed {
    if (string.length == 0) {
        return NO;
    }
    if (![allowedFirst characterIsMember:[string characterAtIndex:0]]) {
        return NO;
    }
    NSString *rest = [string substringFromIndex:1];
    return [rest rangeOfCharacterFromSet:[allowed invertedSet]].location == NSNotFound;
}

// Returns arg if it is a safe man operand (page name or apropos pattern), else
// nil. The first character must be ASCII alphanumeric or underscore and the
// rest must be ASCII alphanumeric or one of . _ + : @ -. In particular this
// rejects:
//   - a leading "-", so the operand can never be parsed as a man option. This
//     matters for the apropos branch, where man.sh re-runs getopts on the
//     operands after "--" has already been consumed.
//   - "/", which makes /usr/bin/man treat the operand as a path to a roff file
//     and render it (e.g. /tmp/evil.1 or Downloads/evil.1). Real man page
//     names never contain a slash.
//   - "\", which componentsInShellCommand would interpret as an escape, and all
//     control characters and other punctuation.
// Unlike sanitizedCommand this fails closed: anything outside the allowlist
// rejects the whole URL rather than silently running a modified command.
+ (nullable NSString *)validatedManArgument:(NSString *)arg {
    static NSCharacterSet *first;
    static NSCharacterSet *rest;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        first = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_"];
        rest = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._+:@-"];
    });
    if (![self string:arg hasFirstCharacterIn:first remainingCharactersIn:rest]) {
        return nil;
    }
    return arg;
}

// Returns section if it is a valid man section (ASCII alphanumeric only, e.g.
// 1, 3, 3tcl, n), else nil. A man section never contains a leading dash, a
// slash, or shell metacharacters, so this both validates and prevents option
// injection.
+ (nullable NSString *)validatedManSection:(NSString *)section {
    static NSCharacterSet *alphanumeric;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        alphanumeric = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"];
    });
    if (![self string:section hasFirstCharacterIn:alphanumeric remainingCharactersIn:alphanumeric]) {
        return nil;
    }
    return section;
}

- (void)showManPageURLWarningWithMessage:(NSString *)message {
    [iTermWarning showWarningWithTitle:message
                               actions:@[ iTermLocalizedOK() ]
                             accessory:nil
                            identifier:nil
                           silenceable:kiTermWarningTypePersistent
                               heading:NSLocalizedStringWithDefaultValue(@"SessionLauncher.IllegalManPageHeading", nil, [NSBundle mainBundle], @"Illegal Man Page URL", @"Heading of a warning that an x-man-page URL is not allowed.")
                                window:nil];
}

- (void)showInvalidManPageURLWarning {
    RLog(@"rejected man page url: disallowed character");
    [self showManPageURLWarningWithMessage:NSLocalizedStringWithDefaultValue(@"SessionLauncher.IllegalManPageMessage", nil, [NSBundle mainBundle], @"The man page URL contained a disallowed character. The set of allowed characters is limited for security reasons.", @"Warning message shown when an x-man-page URL contains disallowed characters.")];
}

- (void)showEmptyManPageURLWarning {
    RLog(@"rejected man page url: empty operand");
    [self showManPageURLWarningWithMessage:NSLocalizedStringWithDefaultValue(@"SessionLauncher.EmptyManPageMessage", nil, [NSBundle mainBundle], @"The man page URL did not name a man page or search term.", @"Warning message shown when an x-man-page URL has no page name or apropos search term.")];
}

// Validates a man operand (page name or apropos pattern) and shows the
// appropriate warning when it is rejected. Returns nil on rejection.
- (NSString *)validatedManArgumentShowingWarning:(NSString *)arg {
    if (arg.length == 0) {
        [self showEmptyManPageURLWarning];
        return nil;
    }
    NSString *validated = [iTermSessionLauncher validatedManArgument:arg];
    if (!validated) {
        [self showInvalidManPageURLWarning];
        return nil;
    }
    return validated;
}

- (Profile *)profileByModifyingProfile:(NSDictionary *)prototype toShowManPage:(NSURL *)url {
    DLog(@"Modify profile to show man page for url %@", url);
    // https://github.com/ouspg/urlhandlers/blob/master/cases/x-man-page.md
    // host = section, path = page         -> login -pfq fenris /usr/bin/man -P ul -S mysection -- mypage
    // host = section, path = page; type=a -> login -pfq fenris /usr/bin/man -P cat -k -- pattern
    //
    // x-man-page: URLs are reachable from untrusted sources (web pages, chat,
    // documents), so every operand is validated against an allowlist and fails
    // closed. validatedManArgument rejects a leading "-" so an operand can never
    // be read as a man option (e.g. -P/-C, which /usr/bin/man eval's), and
    // rejects "/" so it can never name a file for man to render. The "--" is
    // defense in depth only: it stops option parsing for the page branches, but
    // not for -k, where man.sh re-runs getopts on the operands in
    // whatis_parse_args. See issue 5298.
    NSArray<NSString *> *parts = [url.path componentsSeparatedByString:@";"];
    NSString *command = nil;
    if ([parts.lastObject isEqualToString:@"type=a"]) {
        // x-man-page:///<query>;type=a
        // Apropos
        NSString *query = [self validatedManArgumentShowingWarning:[parts[0] stringByRemovingPrefix:@"/"]];
        if (!query) {
            return nil;
        }
        command = [NSString stringWithFormat:@"login -pfq %@ /usr/bin/man -P cat -k -- %@",
                   NSUserName(),
                   query];
    } else {
        NSString *page = [self validatedManArgumentShowingWarning:[url.path stringByRemovingPrefix:@"/"]];
        if (!page) {
            return nil;
        }
        if (url.host.length) {
            // x-man-page://<section>/<command>
            NSString *section = [iTermSessionLauncher validatedManSection:url.host];
            if (!section) {
                [self showInvalidManPageURLWarning];
                return nil;
            }
            command = [NSString stringWithFormat:@"login -pfq %@ /usr/bin/man -P ul -S %@ -- %@",
                       NSUserName(),
                       section,
                       page];
        } else {
            // x-man-page:///<command>
            command = [NSString stringWithFormat:@"login -pfq %@ /usr/bin/man -P ul -- %@",
                       NSUserName(),
                       page];
        }
    }
    return [prototype dictionaryByMergingDictionary:@{ KEY_COMMAND_LINE: command,
                                                       KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeCustomValue,
                                                       KEY_SESSION_END_ACTION: @(iTermSessionEndActionDefault),
                                                       KEY_INITIAL_TEXT: @"",
                                                       KEY_SHORT_LIVED_SINGLE_USE: @YES,
                                                       KEY_LOCK_SCROLL_ON_LAUNCH: @YES,
                                                       KEY_UNLIMITED_SCROLLBACK: @YES,
                                                       KEY_MOVEMENT_KEYS_SCROLL_OUTSIDE_INTERACTIVE_APPS: @YES
                                                    }];
}

- (Profile *)profileByModifyingProfile:(NSDictionary *)prototype toSshTo:(NSURL *)url {
    RLog(@"modify profile to ssh to %@", RLogRedact(url, url.it_redactedDescription));
    NSMutableString *tempString = [NSMutableString string];
    const BOOL useSSHIntegration = [iTermPreferences boolForKey:kPreferenceKeySshIntegrationForURLs];
    BOOL forceLoginShell = NO;
    if (!useSSHIntegration) {
        NSString *sshPath = [iTermAdvancedSettingsModel sshSchemePath];
        NSCharacterSet *alphanumericSet = [NSCharacterSet alphanumericCharacterSet];
        const BOOL pathIsUsable = [sshPath rangeOfCharacterFromSet:alphanumericSet].location != NSNotFound;
        if (!pathIsUsable || [sshPath isEqualToString:@"ssh"]) {
            // sshSchemePath is at its default (or empty). Use bare "ssh" and
            // wrap in the user's login shell so $PATH from rc files applies
            // (e.g. /opt/homebrew/bin/ssh on Homebrew systems).
            [tempString appendString:@"ssh"];
            forceLoginShell = YES;
        } else {
            [tempString appendString:sshPath];
        }
        [tempString appendString:@" "];
    }
    NSString *username = url.user;
    BOOL cd = ([iTermAdvancedSettingsModel sshURLsSupportPath] && url.path.length > 1);
    if (username) {
        NSString *part = [self validatedAndShellEscapedUsername:username];
        if (!part) {
            NSString *message = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"SessionLauncher.IllegalUsernameMessageIn", nil, [NSBundle mainBundle], @"The SSH user name “%1$@” contained a disallowed character. The set of allowed characters is limited for security reasons. You can change it with “Valid characters in SSH user names” in “%2$@”.", @"Warning message when an SSH username contains a disallowed character. The first placeholder is the username. “Valid characters in SSH user names” is the name of an advanced setting. The second placeholder is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."),
                                 username,
                                 [iTermSettingsPath pathToReference:iTermSettingsPathReferenceAdvanced]];
            [iTermWarning showWarningWithTitle:message
                                       actions:@[ iTermLocalizedOK() ]
                                     accessory:nil
                                    identifier:nil
                                   silenceable:kiTermWarningTypePersistent
                                       heading:NSLocalizedStringWithDefaultValue(@"SessionLauncher.IllegalUsernameHeading", nil, [NSBundle mainBundle], @"Illegal Username", @"Heading of a warning that an SSH username is not allowed.")
                                        window:nil];
            RLog(@"bad username");
            return nil;
        }
        [tempString appendFormat:@"-l %@ ", part];
    }
    if (url.port) {
        [tempString appendFormat:@"-p %@ ", url.port];
    }
    if (cd) {
        // Force a TTY since we're providing a command
        [tempString appendString:@"-t "];
    }
    NSString *hostname = url.host;
    if (hostname) {
        NSString *part = [self validatedAndShellEscapedHostname:hostname];
        if (!part) {
            RLog(@"Bad hostname");
            return nil;
        }
        [tempString appendString:part];
    }
    if (cd) {
        NSString *path = url.path;
        if ([path hasPrefix:@"/~"]) {
            path = [path substringFromIndex:1];
        }
        NSCharacterSet *unsafeCharacters = [NSCharacterSet characterSetWithCharactersInString:@"\"'\\\r\n\0"];
        if ([path rangeOfCharacterFromSet:unsafeCharacters].location == NSNotFound) {
            [tempString appendFormat:@" \"cd %@; exec \\$SHELL -l\"", [path stringWithEscapedShellCharactersIncludingNewlines:YES]];
        }
    }
    // tempString is a constructed ssh command line (host, user, port, remote cd path); redact it.
    RLog(@"Use command line: %@", RLogRedact(tempString, @(tempString.length)));
    if (useSSHIntegration) {
        return [prototype dictionaryByMergingDictionary:@{ KEY_COMMAND_LINE: tempString,
                                                           KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeSSHValue }];
    } else {
        NSMutableDictionary *merge = [@{ KEY_COMMAND_LINE: tempString,
                                         KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeCustomValue } mutableCopy];
        if (forceLoginShell) {
            merge[KEY_RUN_COMMAND_IN_LOGIN_SHELL] = @YES;
        }
        return [prototype dictionaryByMergingDictionary:merge];
    }
}

- (Profile *)profileByModifyingProfile:(Profile *)prototype toFtpTo:(NSString *)url {
    NSMutableString *tempString = [NSMutableString stringWithFormat:@"%@ %@", [iTermAdvancedSettingsModel pathToFTP], url];
    DLog(@"Command line is %@", tempString);
    return [prototype dictionaryByMergingDictionary:@{ KEY_COMMAND_LINE: tempString,
                                                       KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeCustomValue }];
}

- (Profile *)profileByModifyingProfile:(NSDictionary *)prototype toTelnetTo:(NSURL *)url {
    NSMutableString *tempString = [NSMutableString stringWithFormat:@"%@ ", [iTermAdvancedSettingsModel pathToTelnet]];
    if (url.user) {
        NSString *part = [self validatedAndShellEscapedUsername:url.user];
        if (!part) {
            return nil;
        }
        [tempString appendFormat:@"-l %@ ", part];
    }
    if (url.host) {
        NSString *part = [self validatedAndShellEscapedHostname:url.host];
        if (!part) {
            return nil;
        }
        [tempString appendString:part];
    }
    if (url.port) {
        [tempString appendFormat:@" %@", url.port];
    }
    DLog(@"Command line is %@", tempString);
    return [prototype dictionaryByMergingDictionary:@{ KEY_COMMAND_LINE: tempString,
                                                       KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeCustomValue }];
}


- (Profile *)modifiedProfile {
    NSDictionary *profile = _profile;
    if (profile == nil) {
        DLog(@"Using default profile");
        profile = [[iTermController sharedInstance] defaultBookmark];
    }

    if (_url) {
        DLog(@"Add URL to profile");
        // Automatically fill in ssh command if command is exactly equal to $$ or it's a login shell.
        profile = [self profile:profile modifiedToOpenURL:_url forObjectType:self.objectType];
        if (profile == nil) {
            // Bogus hostname detected
            return nil;
        }
    }
    if (!_profile) {
        DLog(@"Using profile:\n%@", profile);
    }
    return profile;
}

- (iTermObjectType)objectType {
    if (_windowController) {
        const iTermOpenStyle style = _haveResolvedStyle ? _resolvedStyle : [self styleForWindowController:_windowController];
        if (style == iTermOpenStyleVerticalSplit ||
            style == iTermOpenStyleHorizontalSplit ||
            style == iTermOpenStyleFloatingPane) {
            return iTermPaneObject;
        }
        return iTermTabObject;
    }
    return iTermWindowObject;
}

- (PseudoTerminal *)possiblyNewWindowControllerForProfile:(Profile *)profile
                                         toggleFullScreen:(BOOL *)togglePtr {
    PseudoTerminal *windowController = [[iTermController sharedInstance] windowControllerForNewTabWithProfile:profile
                                                                                                    candidate:_windowController
                                                                                           respectTabbingMode:_respectTabbingMode];
    *togglePtr = NO;
    if (windowController != nil && [windowController windowInitialized]) {
        if (windowController.layoutLocked && windowController.numberOfTabs > 0 && _makeSession == nil) {
            // The target window’s layout is locked. Rather than refuse the open
            // (e.g. a semantic-history file open, a registered-scheme URL, or a
            // file opened from Finder into a split/tab), redirect it into a
            // brand-new window: the locked layout is left untouched and the
            // user’s action still succeeds. Scripted launches (_makeSession) are
            // excluded here so they continue to respect the lock strictly via
            // the guards in -createTabWithProfile: / -asyncSplitVertically:.
            RLog(@"Target window is layout-locked; opening in a new window instead");
            windowController = nil;
        } else {
            DLog(@"Use an existing window");
            return windowController;
        }
    }

    [iTermController switchToSpaceInBookmark:profile];
    iTermPercentage percentage = { .width = -1, .height = -1 };
    int windowType = [[iTermController sharedInstance] windowTypeForBookmark:profile percentage:&percentage];
    if (self.isHotkey && windowType == WINDOW_TYPE_LION_FULL_SCREEN) {
        DLog(@"Convert lion to traditional fullscreen because hotkey window");
        windowType = WINDOW_TYPE_TRADITIONAL_FULL_SCREEN;
    }
    if (windowController) {
        RLog(@"Theoretically unreachable code path reached!");
        // TODO: This code path might be unreachable. It was originally added in
        // fb845ffbc908ffbb3b7b57c35b881eab0f87a01e to deal with the crazy way applescript creates
        // windows separately from tabs, but that is no longer possible.
        DLog(@"Finish initialization of an existing window controller");
        [windowController finishInitializationWithSmartLayout:YES
                                                   windowType:windowType
                                              savedWindowType:iTermWindowDefaultType()
                                                   percentage:percentage
                                                       screen:profile[KEY_SCREEN] ? [profile[KEY_SCREEN] intValue] : -1
                                             hotkeyWindowType:_hotkeyWindowType
                                                      profile:profile];
    } else {
        DLog(@"Create a new window controller");
        windowController = [[PseudoTerminal alloc] initWithSmartLayout:YES
                                                            windowType:windowType
                                                       savedWindowType:windowType
                                                            percentage:percentage
                                                                screen:profile[KEY_SCREEN] ? [profile[KEY_SCREEN] intValue] : -1
                                                      hotkeyWindowType:_hotkeyWindowType
                                                               profile:profile];
    }
    if ([profile[KEY_HIDE_AFTER_OPENING] boolValue]) {
        DLog(@"hide after opening");
        [windowController hideAfterOpening];
    }
    [[iTermController sharedInstance] addTerminalWindow:windowController];
    if (self.isHotkey) {
        // Hotkey windows can't use Lion fullscreen.
        *togglePtr = NO;
    } else {
        *togglePtr = ([windowController windowType] == WINDOW_TYPE_LION_FULL_SCREEN);
    }

    return windowController;
}

- (BOOL)isHotkey {
    return _hotkeyWindowType != iTermHotkeyWindowTypeNone;
}

- (void)setSession:(PTYSession *)session {
    [self setSession:session withSideEffects:YES];
}

- (void)setSession:(PTYSession *)session withSideEffects:(BOOL)sideEffects {
    DLog(@"setSession:%@ withSideEffects:%@", session, @(sideEffects));
    _session = session;
    if (!sideEffects) {
        return;
    }
    assert(!_haveSetSession);

    _haveSetSession = YES;
    if (_didCreateSession) {
        _didCreateSession(session);
    }
    [self maybeBreakRetainCycle];
}

- (void)setFinishedWithSuccess:(BOOL)ok {
    RLog(@"setFinishedWithSuccess:%@", @(ok));
    if (_finished) {
        return;
    }
    _finished = YES;
    if (_completion) {
        // Ensure the completion block runs after the caller returns for better consistency.
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.completion) {
                self.completion(self.session, ok);
            }
        });
    }
    [self maybeBreakRetainCycle];
}

- (void)maybeBreakRetainCycle {
    if (_haveSetSession && _finished) {
        DLog(@"Break retain cycle");
        _keepAlive = nil;
    }
}

@end
