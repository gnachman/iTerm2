//
//  iTermSessionFactory.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/3/18.
//

#import "iTermSessionFactory.h"
#import "iTermModalSheetRunner.h"

#import "DebugLogging.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermController.h"
#import "iTermInitialDirectory.h"
#import "iTermProfilePreferences.h"
#import "iTermScriptFunctionCall.h"
#import "iTermVariableScope.h"
#import "iTermVariables.h"
#import "NSDictionary+iTerm.h"
#import "NSObject+iTerm.h"
#import "PTYSession.h"
#import "PTYSession+ARC.h"
#import "PseudoTerminal.h"

NS_ASSUME_NONNULL_BEGIN

@protocol iTermSessionAttachOrLaunchRequestDelegate<NSObject>
- (nullable NSString *)attachOrLaunchRequest:(iTermSessionAttachOrLaunchRequest *)request
                          promptForParameter:(NSString *)name
                           promptingDisabled:(BOOL)promptingDisabled
                                    inWindow:(nonnull NSWindow *)window;
@end

@interface iTermSessionAttachOrLaunchRequest()
@property (nonatomic, weak) id<iTermSessionAttachOrLaunchRequestDelegate> delegate;
@property (nonatomic, readonly) Profile *profileForComputingCommand;
@property (nonatomic, readonly) Profile *profile;
@property (nonatomic, readonly, copy) NSString *computedCommand;
@property (nonatomic, readonly) BOOL ssh;
@property (nullable, nonatomic, readonly) NSString *name;
@property (nullable, nonatomic, readonly) NSString *workingDirectory;
@property (nullable, nonatomic, readonly) NSString *customWorkingDirectory;
// Like -description but with secrets/private data omitted, for the always-on ring.
- (NSString *)redactedDescription;
@end

@implementation iTermSessionAttachOrLaunchRequest

+ (instancetype)launchRequestWithSession:(PTYSession *)aSession
                               canPrompt:(BOOL)canPrompt
                              objectType:(iTermObjectType)objectType
                        hasServerConnection:(BOOL)hasServerConnection
                        serverConnection:(iTermGeneralServerConnection)serverConnection
                               urlString:(nullable NSString *)urlString
                            allowURLSubs:(BOOL)allowURLSubs
                             environment:(nullable NSDictionary *)environment
                             customShell:(nullable NSString *)customShell
                                  oldCWD:(nullable NSString *)oldCWD
                          forceUseOldCWD:(BOOL)forceUseOldCWD
                                 command:(nullable NSString *)command
                                  isUTF8:(nullable NSNumber *)isUTF8Number
                           substitutions:(nullable NSDictionary *)substitutions
                        windowController:(nullable PseudoTerminal *)windowController
                                   ready:(void (^ _Nullable)(BOOL ok))ready
                              completion:(void (^ _Nullable)(PTYSession * _Nullable, BOOL))completion {
    iTermSessionAttachOrLaunchRequest *request = [[self alloc] init];
    request.session = aSession;
    request.canPrompt = canPrompt;
    request.objectType = objectType;
    request.hasServerConnection = hasServerConnection;
    request.xx_serverConnection = serverConnection;
    request.urlString = urlString;
    request.allowURLSubs = allowURLSubs;
    request.environment = environment;
    request.oldCWD = oldCWD;
    request.forceUseOldCWD = forceUseOldCWD;
    request.command = command;
    request.completion = completion;
    if (isUTF8Number) {
        request.isUTF8 = isUTF8Number.boolValue;
    } else {
        const NSUInteger profileEncoding =
            [iTermProfilePreferences unsignedIntegerForKey:KEY_CHARACTER_ENCODING
                                                 inProfile:aSession.profile];
        request.isUTF8 = (profileEncoding == NSUTF8StringEncoding);
    }
    request.substitutions = substitutions;
    request.windowController = windowController;
    request.ready = ready;
    request.browser = [[iTermProfilePreferences stringForKey:KEY_CUSTOM_COMMAND
                                                   inProfile:aSession.profile] isEqual:kProfilePreferenceCommandTypeBrowserValue];;
    request->_profile = [aSession.profile copy];
    if (forceUseOldCWD) {
        request->_profileForComputingCommand = [request->_profile dictionaryBySettingObject:kProfilePreferenceInitialDirectoryCustomValue forKey:KEY_CUSTOM_DIRECTORY];
    } else {
        request->_profileForComputingCommand = request->_profile;
    }
    request.customShell = customShell ?: [ITAddressBookMgr customShellForProfile:request.profileForComputingCommand];
    request->_name = [request.profile[KEY_NAME] copy];
    if ([request.profile[KEY_CUSTOM_DIRECTORY] isEqualToString:@"Yes"]) {
        request->_customWorkingDirectory = [request.profile[KEY_WORKING_DIRECTORY] copy];
    }
    return request;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p session=%@ canPrompt=%@ objectType=%@ serverConnection=%@ urlString=%@ allowURLSubs=%@ environment=%@ customShell=%@ oldCWD=%@ forceUseOldCWD=%@ command=%@ isUTF8=%@ substitutions=%@ windowController=%@>",
            NSStringFromClass(self.class),
            self,
            self.session,
            @(self.canPrompt),
            @(self.objectType),
            self.hasServerConnection ? @(self.xx_serverConnection.type) : @"none",
            self.urlString,
            @(self.allowURLSubs),
            self.environment,
            self.customShell,
            self.oldCWD,
            @(self.forceUseOldCWD),
            self.command,
            @(self.isUTF8),
            self.substitutions,
            self.windowController];
}

// -description includes the command line, environment, substitutions, URL, and
// working directory, all of which can carry secrets or private data. Use this
// for the always-on retrospective ring (RLog); keep -description for opt-in DLog.
- (NSString *)redactedDescription {
    return [NSString stringWithFormat:@"<%@: %p session=%@ canPrompt=%@ objectType=%@ serverConnection=%@ isUTF8=%@ command/env/url/cwd/substitutions=[redacted]>",
            NSStringFromClass(self.class),
            self,
            self.session,
            @(self.canPrompt),
            @(self.objectType),
            self.hasServerConnection ? @(self.xx_serverConnection.type) : @"none",
            @(self.isUTF8)];
}

- (void)realizeWithCompletion:(void (^)(BOOL realized))completion {
    DLog(@"realizeWithCompletion %@", self);
    [self computeCommandWithCompletion:^{
        const BOOL ok = [self didComputeCommandWithCompletion:completion];
        if (self.ready) {
            DLog(@"Invoking ready callback");
            self.ready(ok);
        }
    }];
}

#pragma mark - Private

- (void)computeCommandWithCompletion:(void (^)(void))completion {
    DLog(@"computeCommandWithCompletion %@ command=%@", self, self.command);
    if (self.command) {
        self->_computedCommand = self.command;
        DLog(@"Computed command is %@", self->_computedCommand);
        completion();
        return;
    }
    [ITAddressBookMgr computeCommandForProfile:self.profileForComputingCommand
                                    objectType:self.objectType
                                         scope:self.session.variablesScope
                                    completion:^(NSString *command, BOOL ssh) {
        self->_computedCommand = command;
        self->_ssh = ssh;
        completion();
    }];
}

- (void)computeWorkingDirectoryWithCompletion:(void (^)(void))completion {
    DLog(@"computeWorkingDirectoryWithCompletion %@", self);
    if (self.forceUseOldCWD) {
        DLog(@"  setWorkingDirectory:%@", self.oldCWD);
        [self setWorkingDirectory:self.oldCWD];
        DLog(@"  done");
        completion();
        return;
    }

    if (!self.canPrompt) {
        DLog(@"  can't prompt, set pwd to empty string");
        [self setWorkingDirectory:@""];
        DLog(@"  done");
        completion();
        return;
    }

    DLog(@"  create initial directory object");
    iTermInitialDirectory *initialDirectory = [iTermInitialDirectory initialDirectoryFromProfile:self.profile
                                                                                      objectType:self.objectType];
    if (initialDirectory.mode == iTermInitialDirectoryModeHome && self.ssh) {
        DLog(@"Not setting env[PWD] because we want home directory over ssh.");
        completion();
        return;
    }
    // Keep the initial directory alive
    void *key = (void *)"iTermSessionFactory.initialDirectory";
    [self.session it_setAssociatedObject:initialDirectory forKey:key];
    DLog(@"  evaluating with old pwd %@", self.oldCWD);
    [initialDirectory evaluateWithOldPWD:self.oldCWD
                                   scope:self.session.variablesScope
                           substitutions:self.substitutions
                              completion:^(NSString *pwd) {
        DLog(@"  evaluation finished with result %@", pwd);
        [self.session it_setAssociatedObject:nil forKey:key];
        DLog(@"  set pwd to %@", pwd);
        [self setWorkingDirectory:pwd];
        DLog(@"  done");
        completion();
    }];
}

- (BOOL)computeSubstitutions {
    DLog(@"computeSubstitutions");
    if (self.substitutions) {
        DLog(@"  already have subs");
        return YES;
    }

    // If the command or name have any $$VARS$$ not accounted for above, prompt the user for
    // substitutions.
    self.substitutions = [self substitutionsAfterPrompting];

    if (self.substitutions) {
        DLog(@"  have subs after prompting.");
        return YES;
    }

    if (self.completion) {
        DLog(@"  calling didFinishInitialization");
        [self.session didFinishInitialization];
        // Ensure the controller has it before removing it, since this might get called by the controller.
        // TODO: Remove cyclic dependency
        dispatch_async(dispatch_get_main_queue(), ^{
            [[[iTermController sharedInstance] terminalWithSession:self.session] closeSessionWithoutConfirmation:self.session];
        });
        DLog(@"  Completing");
        self.completion(nil, NO);
    }
    return NO;
}

- (BOOL)didComputeCommandWithCompletion:(void (^)(BOOL))completion {
    DLog(@"didComputeCommandWithCompletion %@", self);
    if (![self computeSubstitutions]) {
        completion(NO);
        return NO;
    }
    [self didComputeSubstitutions];
    [self computeWorkingDirectoryWithCompletion:^{
        DLog(@"Working directory computation finished.");
        completion(YES);
    }];
    return YES;
}

- (void)didComputeSubstitutions {
    DLog(@"didComputeSubstitutions %@", self);
    NSDictionary<NSString *, id> *nameValues =
        [iTermSubstitutedProfileName profileValuesForName:self.name ?: @""
                                                  profile:self.session.profile
                                            substitutions:self.substitutions];
    _name = nameValues[KEY_NAME];
    DLog(@"  update variables");
    [self updateVariables];
    DLog(@"  set name to %@", self.name);
    
    NSString *format = [iTermSubstitutedProfileName formatForName:self.name profile:nameValues];
    [self.session didInitializeSessionWithName:format ?: @""];
    [self.session setSessionSpecificProfileValues:nameValues];

    DLog(@"  done setting name");
}

// Returns nil if the user pressed cancel, otherwise returns a dictionary that's a supeset of |substitutions|.
- (nullable NSDictionary *)substitutionsAfterPrompting {
    NSDictionary *baseSubstitutions = self.allowURLSubs ? [self substitutionsForURL:self.urlString] : @{};
    baseSubstitutions = [baseSubstitutions dictionaryByMergingDictionary:@{ @"$$$$": @"$$" }];
    NSSet *cmdVars = [self.computedCommand doubleDollarVariables];
    NSSet *nameVars = [self.name doubleDollarVariables];
    NSSet *pwdVars = [self.customWorkingDirectory doubleDollarVariables];

    // A request without a name or a custom working directory has nil for that
    // set. -unionSet: requires a set, so a nil set is skipped, which adds
    // nothing, as a union with an empty set would.
    NSMutableSet *allVars = [cmdVars mutableCopy];
    if (nameVars) {
        [allVars unionSet:nameVars];
    }
    if (pwdVars) {
        [allVars unionSet:pwdVars];
    }
    NSMutableDictionary *allSubstitutions = [baseSubstitutions mutableCopy];
    for (NSString *var in allVars) {
        if (!baseSubstitutions[var]) {
            NSString *value = [self.delegate attachOrLaunchRequest:self
                                                promptForParameter:var
                                                 promptingDisabled:!self.canPrompt
                                                          inWindow:self.windowController.window];
            if (!value) {
                return nil;
            }
            allSubstitutions[var] = value;
        }
    }
    return allSubstitutions;
}

- (NSDictionary *)substitutionsForURL:(NSString *)urlString {
    NSURL *url = [NSURL URLWithString:urlString];
    return @{ @"$$URL$$": urlString ?: @"",
              @"$$HOST$$": [url host] ?: @"",
              @"$$USER$$": [url user] ?: @"",
              @"$$PASSWORD$$": [url password] ?: @"",
              @"$$PORT$$": [url port] ? [[url port] stringValue] : @"",
              @"$$PATH$$": [url path] ?: @"",
              @"$$RES$$": [url resourceSpecifier] ?: @"" };
}

- (void)updateVariables {
    NSString *hostSub = self.substitutions[@"$$HOST$$"];
    if (hostSub) {
        [self.session.variablesScope setValue:hostSub forVariableNamed:iTermVariableKeySessionHostname];
    }

    NSString *userSub = self.substitutions[@"$$USER$$"];
    if (userSub) {
        [self.session.variablesScope setValue:userSub forVariableNamed:iTermVariableKeySessionUsername];
    }
}

- (void)setWorkingDirectory:(NSString *)suggestion {
    NSString *pwd = suggestion;
    DLog(@"using pwd of %@", pwd);
    if ([pwd length] == 0) {
        if (self.oldCWD) {
            pwd = self.oldCWD;
            DLog(@"pwd was empty. Use oldCWD of %@", pwd);
        } else {
            if (!suggestion.length && self.ssh) {
                DLog(@"Not setting env[PWD] to home directory in ssh mode");
                _workingDirectory = nil;
                return;
            }
            pwd = NSHomeDirectory();
            DLog(@"pwd was empty. Use home directory of %@", pwd);
        }
    }
    // If the working directory no longer exists (for example, a restored session whose saved
    // directory was on a drive that is no longer mounted), fall back to the home directory so the
    // shell can still launch, and stash the original path so the session can show a notice once it
    // starts (issue 12955). Skip this in ssh mode, where the path refers to the remote host and
    // can't be checked against the local filesystem.
    const BOOL willLaunch = !self.hasServerConnection && self.partialAttachment == nil;
    if (willLaunch && !self.ssh && pwd.length > 0) {
        // Check the same path the shell will actually chdir to. PTYTask standardizes PWD (which
        // expands a leading tilde) before launch, so a custom directory like “~/www” exists on disk
        // even though the raw string does not. Standardize here too so we don't misreport a valid
        // tilde/relative directory as unavailable (issue 12997).
        NSString *resolved = [pwd stringByStandardizingPath];
        BOOL isDirectory = NO;
        const BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:resolved isDirectory:&isDirectory];
        if (!exists || !isDirectory) {
            DLog(@"Working directory %@ (resolved %@) is unavailable; falling back to home directory", pwd, resolved);
            self.session.unavailableWorkingDirectory = pwd;
            pwd = NSHomeDirectory();
        }
    }
    _workingDirectory = [pwd copy];
    _environment = [self.environment ?: @{} dictionaryBySettingObject:_workingDirectory
                                                               forKey:@"PWD"];
}

@end

@interface iTermSessionFactory()<iTermSessionAttachOrLaunchRequestDelegate>
@end

@implementation iTermSessionFactory {
    iTermParameterPanelWindowController *_parameterPanelWindowController;
}

#pragma mark - API

// Allocate a new session and assign it a bookmark.
- (PTYSession *)newSessionWithProfile:(Profile *)profile
                               parent:(nullable PTYSession *)parent {
    assert(profile);
    PTYSession *aSession;

    // Initialize a new session
    aSession = [[PTYSession alloc] initSynthetic:NO];
    aSession.needsNewTerminalKeyboardForced = YES;

    if ([[NSNumber castFrom:profile[KEY_SHORT_LIVED_SINGLE_USE]] boolValue]) {
        aSession.shortLivedSingleUse = YES;
    }
    // set our preferences
    [aSession setProfile:profile];
    if (parent) {
        [aSession setParentSession:parent];
    }
    NSString *guid = profile[KEY_GUID];
    NSString *name = profile[KEY_NAME];
    if (guid && name) {
        [ProfileDocument addToRecentsWithGuid:guid name:name];
    }
    return aSession;
}

- (void)attachOrLaunchWithRequest:(iTermSessionAttachOrLaunchRequest *)request {
    request.delegate = self;
    RLog(@"attachOrLaunchWithRequest:%@", RLogRedact(request, request.redactedDescription));
    [request realizeWithCompletion:^(BOOL realized) {
        if (!realized) {
            RLog(@"Realization failed");
            return;
        }
        DLog(@"Realized ok");
        [self handleRealizedRequest:request
                         completion:^(BOOL ok) {
            [self requestDidComplete:request ok:ok];
        }];
    }];
}

#pragma mark - Private

- (void)handleRealizedRequest:(iTermSessionAttachOrLaunchRequest *)request
                   completion:(void (^)(BOOL))completion {
    DLog(@"handleRealizedRequest:%@", request);

    if (request.hasServerConnection) {
        // Attach to running server, if possible.
        assert([iTermAdvancedSettingsModel runJobsInServers]);
        [request.session attachToServer:request.xx_serverConnection completion:^{
            if (completion) {
                completion(YES);
            }
        }];
        return;
    }

    if (request.partialAttachment) {
        const iTermJobManagerAttachResults results = [request.session tryToFinishAttachingToMultiserverWithPartialAttachment:request.partialAttachment];
        const BOOL ok = (results & iTermJobManagerAttachResultsAttached) == iTermJobManagerAttachResultsAttached;
        if (ok) {
            [request.session cloneStateDidAttach];
            [request.session programResumeDidAttach];
        }
        completion(ok);
        return;
    }
    // Fork & exec
    [self startProgramForRequest:request completion:completion];
}

- (void)requestDidComplete:(iTermSessionAttachOrLaunchRequest *)request
                        ok:(BOOL)ok {
    DLog(@"factory completion wrapper starting");
    [request.session didFinishInitialization];
    DLog(@"factory did finish initialization");
    if (request.completion) {
        request.completion(request.session, ok);
    }
}

// Execute the given program and set the window title if it is uninitialized.
- (void)startProgramForRequest:(iTermSessionAttachOrLaunchRequest *)request
                    completion:(void (^)(BOOL))completion {
    [request.session startProgram:request.computedCommand
                              ssh:request.ssh
                          browser:request.browser
                      environment:request.environment
                      customShell:request.customShell
                           isUTF8:request.isUTF8
                    substitutions:request.substitutions
                      arrangement:request.arrangementName
                  fromArrangement:request.fromArrangement
             webViewConfiguration:request.webViewConfiguration
                       completion:^(BOOL ok) {
        [request.windowController setWindowTitle];
        if (completion) {
            completion(ok);
        }
    }];
    // Set the window title early if this window hasn't had one computed yet (a brand-new
    // window still shows AppKit's default title, avoiding a flash of it). Test iTerm2's own
    // window-title variable rather than the display title, which is localized.
    if ([[request.windowController.scope valueForVariableName:iTermVariableKeyWindowTitle] length] == 0) {
        [request.windowController setWindowTitle];
    }
}

#pragma mark - iTermSessionAttachOrLaunchRequestDelegate

- (nullable NSString *)attachOrLaunchRequest:(iTermSessionAttachOrLaunchRequest *)request
                          promptForParameter:(NSString *)name
                           promptingDisabled:(BOOL)promptingDisabled
                                    inWindow:(nonnull NSWindow *)window {
    if (promptingDisabled) {
        return @"";
    }
    // Make the name pretty.
    name = [name stringByReplacingOccurrencesOfString:@"$$" withString:@""];
    name = [name stringByReplacingOccurrencesOfString:@"_" withString:@" "];
    name = [name lowercaseString];
    if (name.length) {
        NSString *firstLetter = [name substringWithRange:NSMakeRange(0, 1)];
        NSString *lastLetters = [name substringFromIndex:1];
        name = [[firstLetter uppercaseString] stringByAppendingString:lastLetters];
    }
    _parameterPanelWindowController = [[iTermParameterPanelWindowController alloc] initWithWindowNibName:@"iTermParameterPanelWindowController"];
    [_parameterPanelWindowController window];
    // Localization unneeded
    [_parameterPanelWindowController.parameterName setStringValue:[NSString stringWithFormat:@"“%@”:", name]];
    [_parameterPanelWindowController.parameterValue setStringValue:@""];

    [window beginSheet:_parameterPanelWindowController.window completionHandler:nil];

    const NSModalResponse response = iTermRunModalForWindowAbortingIfParentCloses(_parameterPanelWindowController.window, window);

    [window endSheet:_parameterPanelWindowController.window];

    [_parameterPanelWindowController.window orderOut:self];

    // -canceled is only set when the user clicks a button (-parameterPanelEnd: calls
    // -stopModal, which returns NSModalResponseStop). If the parent window closed while
    // the sheet was up, the guard aborted the modal (NSModalResponseAbort) without that
    // running, and parameterValue is still the empty default -- treat that as a cancel
    // rather than launching with an empty substitution.
    if (_parameterPanelWindowController.canceled || response == NSModalResponseAbort) {
        return nil;
    } else {
        return [_parameterPanelWindowController.parameterValue.stringValue copy];
    }
}

@end

NS_ASSUME_NONNULL_END
