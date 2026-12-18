//
//  AlertTrigger.m
//  iTerm
//
//  Created by George Nachman on 9/23/11.
//

#import "AlertTrigger.h"
#import "PTYSession.h"
#import "iTerm2SharedARC-Swift.h"
#import "PTYTab.h"
#import "PseudoTerminal.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermRateLimitedUpdate.h"

#import <stdatomic.h>

@implementation AlertTrigger {
    // Set on the main thread when the user chooses Disable This Alert, and read
    // on the mutation queue when the trigger matches text, so access is atomic.
    atomic_bool disabled_;
    iTermRateLimitedUpdate *_rateLimit;
}

+ (NSString *)title
{
    return NSLocalizedStringWithDefaultValue(@"Trigger.Alert.Title", nil, [NSBundle mainBundle], @"Show Alert…", @"Trigger action name: show a modal alert dialog");
}

- (NSString *)triggerOptionalParameterPlaceholderWithInterpolation:(BOOL)interpolation {
    return NSLocalizedStringWithDefaultValue(@"Trigger.Alert.Placeholder", nil, [NSBundle mainBundle], @"Enter text to show in alert", @"Placeholder for the parameter field of a Show Alert trigger");
}

- (NSString *)description {
    return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.Alert.Description", nil, [NSBundle mainBundle], @"Show alert “%@”", @"Description of a Show Alert trigger. The placeholder is the alert text."), self.param];
}

- (BOOL)takesParameter
{
    return YES;
}

- (NSSet<NSNumber *> *)allowedMatchTypes {
    NSMutableSet *set = [NSMutableSet setWithObject:@(iTermTriggerMatchTypeRegex)];
    [set unionSet:[iTermEventTriggerMatchTypeHelper allEventTypesSet]];
    return set;
}

- (BOOL)performActionWithCapturedStrings:(NSArray<NSString *> *)stringArray
                          capturedRanges:(const NSRange *)capturedRanges
                               inSession:(id<iTermTriggerSession>)aSession
                                onString:(iTermStringLine *)stringLine
                    atAbsoluteLineNumber:(long long)lineNumber
                        useInterpolation:(BOOL)useInterpolation
                                    stop:(BOOL *)stop {
    if (atomic_load(&disabled_)) {
        return YES;
    }
    // Need to stop the world to get scope, provided it is needed. Alerts are so slow & rare that this is ok.
    id<iTermTriggerScopeProvider> scopeProvider = [aSession triggerSessionVariableScopeProvider:self];
    id<iTermTriggerCallbackScheduler> scheduler = [scopeProvider triggerCallbackScheduler];
    [[self paramWithBackreferencesReplacedWithValues:stringArray
                                             absLine:lineNumber
                                               scope:scopeProvider
                                    useInterpolation:useInterpolation] then:^(NSString * _Nonnull message) {
        [scheduler scheduleTriggerCallback:^{
            [self showAlertWithMessage:message inSession:aSession];
        }];
    }];
    return YES;
}

- (iTermRateLimitedUpdate *)rateLimit {
    if (!_rateLimit) {
        _rateLimit = [[iTermRateLimitedUpdate alloc] initWithName:@"AlertTrigger"
                                                  minimumInterval:[iTermAdvancedSettingsModel alertTriggerRateLimit]];
        _rateLimit.suppressionMode = YES;
    }
    return _rateLimit;
}

- (void)showAlertWithMessage:(NSString *)message inSession:(id<iTermTriggerSession>)aSession {
    [aSession triggerSession:self showAlertWithMessage:message rateLimit:[self rateLimit] disable:^{
        atomic_store(&self->disabled_, true);
    }];
}

@end
