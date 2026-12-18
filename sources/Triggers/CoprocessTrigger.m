//
//  InteractiveScriptTrigger.m
//  iTerm
//
//  Created by George Nachman on 9/24/11.
//  Copyright 2011 Georgetech. All rights reserved.
//

#import "CoprocessTrigger.h"
#import "iTermAnnouncementViewController.h"
#import "PTYSession.h"
#import "iTerm2SharedARC-Swift.h"

static NSString *const kSuppressCoprocessTriggerWarning = @"NoSyncSuppressCoprocessTriggerWarning";

@implementation CoprocessTrigger

+ (NSString *)title {
    return NSLocalizedStringWithDefaultValue(@"Trigger.Coprocess.Title", nil, [NSBundle mainBundle], @"Run Coprocess…", @"Trigger action name: run a coprocess");
}

- (NSString *)description {
    return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.Coprocess.Description", nil, [NSBundle mainBundle], @"Run Coprocess “%@”", @"Description of a Run Coprocess trigger. The placeholder is the command."), self.param];
}

- (BOOL)takesParameter {
    return YES;
}

- (NSString *)triggerOptionalParameterPlaceholderWithInterpolation:(BOOL)interpolation {
    return NSLocalizedStringWithDefaultValue(@"Trigger.Coprocess.Placeholder", nil, [NSBundle mainBundle], @"Enter coprocess command to run", @"Placeholder for the parameter field of a Run Coprocess or Run Silent Coprocess trigger");
}

// Requires a live session to launch a coprocess
- (NSSet<NSNumber *> *)allowedMatchTypes {
    NSMutableSet *set = [NSMutableSet setWithObject:@(iTermTriggerMatchTypeRegex)];
    [set unionSet:[iTermEventTriggerMatchTypeHelper allEventTypesExceptSessionEndedSet]];
    return set;
}

- (BOOL)performActionWithCapturedStrings:(NSArray<NSString *> *)stringArray
                          capturedRanges:(const NSRange *)capturedRanges
                               inSession:(id<iTermTriggerSession>)aSession
                                onString:(iTermStringLine *)stringLine
                    atAbsoluteLineNumber:(long long)lineNumber
                        useInterpolation:(BOOL)useInterpolation
                                    stop:(BOOL *)stop {
    // Need to stop the world to get scope, provided it is needed. Coprocesses are so slow & rare that this is ok.
    id<iTermTriggerScopeProvider> scopeProvider = [aSession triggerSessionVariableScopeProvider:self];
    id<iTermTriggerCallbackScheduler> scheduler = [scopeProvider triggerCallbackScheduler];
    [[self paramWithBackreferencesReplacedWithValues:stringArray
                                             absLine:lineNumber
                                               scope:scopeProvider
                                    useInterpolation:useInterpolation] then:^(NSString * _Nonnull command) {
        [scheduler scheduleTriggerCallback:^{
            [aSession triggerSession:self
          launchCoprocessWithCommand:command
                          identifier:kSuppressCoprocessTriggerWarning
                              silent:self.isSilent];
        }];
    }];
    return YES;
}

- (BOOL)isSilent {
    return NO;
}

@end

@implementation MuteCoprocessTrigger

+ (NSString *)title {
    return NSLocalizedStringWithDefaultValue(@"Trigger.MuteCoprocess.Title", nil, [NSBundle mainBundle], @"Run Silent Coprocess…", @"Trigger action name: run a coprocess whose output is not shown");
}

- (BOOL)takesParameter {
    return YES;
}

- (NSString *)triggerOptionalParameterPlaceholderWithInterpolation:(BOOL)interpolation {
    return NSLocalizedStringWithDefaultValue(@"Trigger.Coprocess.Placeholder", nil, [NSBundle mainBundle], @"Enter coprocess command to run", @"Placeholder for the parameter field of a Run Coprocess or Run Silent Coprocess trigger");
}

- (BOOL)isSilent {
    return YES;
}

@end
