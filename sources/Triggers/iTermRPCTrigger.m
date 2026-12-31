//
//  iTermRPCTrigger.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/22/18.
//

#import "iTermRPCTrigger.h"
#import "DebugLogging.h"
#import "iTermFunctionCallTextFieldDelegate.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermScriptFunctionCall.h"
#import "iTermVariableScope.h"
#import "NSArray+iTerm.h"
#import "ScreenChar.h"

static NSString *const iTermRPCTriggerPathCapturedStrings = @"trigger.captured_strings";
static NSString *const iTermRPCTriggerPathCapturedRanges = @"trigger.captured_ranges";
static NSString *const iTermRPCTriggerPathInput = @"trigger.input";
static NSString *const iTermRPCTriggerPathLineNumber = @"trigger.line_number";
// NOTE: When adding new paths, update -allPaths

@implementation iTermRPCTrigger

+ (NSString *)title {
    return NSLocalizedStringWithDefaultValue(@"Trigger.RPC.Title", nil, [NSBundle mainBundle], @"Invoke Script Function", @"Trigger action name: invoke a registered Python API script function");
}

- (NSString *)description {
    return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.RPC.Description", nil, [NSBundle mainBundle], @"Invoke Script Function “%@”", @"Description of an Invoke Script Function trigger. The placeholder is the function call."), self.param];
}

- (NSString *)triggerOptionalParameterPlaceholderWithInterpolation:(BOOL)interpolation {
    return NSLocalizedStringWithDefaultValue(@"Trigger.RPC.Placeholder", nil, [NSBundle mainBundle], @"Function call", @"Placeholder for the parameter field of an Invoke Script Function trigger: a script function call expression");
}

- (BOOL)takesParameter {
    return YES;
}

- (NSSet<NSNumber *> *)allowedMatchTypes {
    NSMutableSet *set = [NSMutableSet setWithObject:@(iTermTriggerMatchTypeRegex)];
    [set unionSet:[iTermEventTriggerMatchTypeHelper allEventTypesSet]];
    return set;
}

- (NSArray<NSString *> *)allPaths {
    return @[ iTermRPCTriggerPathCapturedStrings,
              iTermRPCTriggerPathCapturedRanges,
              iTermRPCTriggerPathInput,
              iTermRPCTriggerPathLineNumber ];
}

- (BOOL)performActionWithCapturedStrings:(NSArray<NSString *> *)stringArray
                          capturedRanges:(const NSRange *)capturedRanges
                               inSession:(id<iTermTriggerSession>)aSession
                                onString:(iTermStringLine *)stringLine
                    atAbsoluteLineNumber:(long long)lineNumber
                        useInterpolation:(BOOL)useInterpolation
                                    stop:(BOOL *)stop {
    NSString *invocation = [NSString castFrom:self.param];
    if (!invocation) {
        DLog(@"Not invoking: parameter is not a string: %@", self.param);
        return YES;
    }

    NSMutableArray<NSArray<NSNumber *> *> *captureRangeArray = [NSMutableArray array];
    for (NSInteger i = 0; i < stringArray.count; i++) {
        [captureRangeArray addObject:@[ @(capturedRanges[i].location), @(capturedRanges[i].length) ]];
    }

    // The session runs the function call later, after the line may have been deallocated. A
    // line's stringValue reads its characters from a buffer the line frees when it goes away,
    // so the variables get a copy that owns its characters.
    NSString *input = [stringLine.stringValue copy] ?: @"";
    NSDictionary *temporaryVariables = @{ iTermRPCTriggerPathCapturedStrings: stringArray,
                                          iTermRPCTriggerPathCapturedRanges: captureRangeArray,
                                          iTermRPCTriggerPathInput: input,
                                          iTermRPCTriggerPathLineNumber: @(lineNumber) };
    [aSession triggerSession:self invoke:invocation withVariables:temporaryVariables captures:stringArray];


    return YES;
}

- (id<NSTextFieldDelegate>)newParameterDelegateWithPassthrough:(id<NSTextFieldDelegate>)passthrough {
    return [[iTermFunctionCallTextFieldDelegate alloc] initWithPathSource:[iTermVariableHistory pathSourceForContext:iTermVariablesSuggestionContextSession
                                                                                                       augmentedWith:[NSSet setWithArray:self.allPaths]]
                                                              passthrough:passthrough
                                                            functionsOnly:YES];
}

@end
