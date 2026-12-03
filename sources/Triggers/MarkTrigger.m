//
//  MarkTrigger.m
//  iTerm
//
//  Created by George Nachman on 4/22/14.
//
//

#import "MarkTrigger.h"
#import "PTYScrollView.h"
#import "iTerm2SharedARC-Swift.h"
#import "SessionView.h"

// Whether to stop scrolling.
typedef enum {
    kMarkTriggerParamTagKeepScrolling,
    kMarkTriggerParamTagStopScrolling,
} MarkTriggerParam;

@implementation MarkTrigger

+ (NSString *)title {
    return NSLocalizedStringWithDefaultValue(@"Trigger.Mark.Title", nil, [NSBundle mainBundle], @"Set Mark", @"Trigger action name: set a mark at the matching line");
}

- (NSString *)description {
    if ([self shouldStopScrolling]) {
        return NSLocalizedStringWithDefaultValue(@"Trigger.Mark.DescriptionStopScrolling", nil, [NSBundle mainBundle], @"Set Mark and stop scrolling", @"Description of a Set Mark trigger that also stops scrolling");
    }
    return NSLocalizedStringWithDefaultValue(@"Trigger.Mark.DescriptionContinueScrolling", nil, [NSBundle mainBundle], @"Set Mark and continue scrolling", @"Description of a Set Mark trigger that keeps scrolling");
}

- (NSString *)triggerOptionalParameterPlaceholderWithInterpolation:(BOOL)interpolation {
    return @"";
}

- (BOOL)takesParameter {
    return YES;
}

- (BOOL)paramIsPopupButton {
    return YES;
}

- (BOOL)isIdempotent {
    return YES;
}

- (NSSet<NSNumber *> *)allowedMatchTypes {
    NSMutableSet *set = [NSMutableSet setWithObject:@(iTermTriggerMatchTypeRegex)];
    [set unionSet:[iTermEventTriggerMatchTypeHelper allEventTypesSet]];
    return set;
}

- (NSInteger)indexForObject:(id)object {
    int i = 0;
    for (NSNumber *n in [self objectsSortedByValueInDict:[self menuItemsForPoupupButton]]) {
        if ([n isEqual:object]) {
            return i;
        }
        i++;
    }
    return -1;
}

- (id)objectAtIndex:(NSInteger)index {
    int i = 0;

    for (NSNumber *n in [self objectsSortedByValueInDict:[self menuItemsForPoupupButton]]) {
        if (i == index) {
            return n;
        }
        i++;
    }
    return nil;
}

- (NSDictionary *)menuItemsForPoupupButton
{
    return @{ @(kMarkTriggerParamTagKeepScrolling): NSLocalizedStringWithDefaultValue(@"Trigger.Mark.Param.KeepScrolling", nil, [NSBundle mainBundle], @"Keep Scrolling", @"Set Mark trigger option: keep the terminal scrolling when the mark is set"),
              @(kMarkTriggerParamTagStopScrolling): NSLocalizedStringWithDefaultValue(@"Trigger.Mark.Param.StopScrolling", nil, [NSBundle mainBundle], @"Stop Scrolling", @"Set Mark trigger option: stop scrolling and hold the view at the mark") };
}

- (BOOL)shouldStopScrolling {
    return [self.param intValue] == kMarkTriggerParamTagStopScrolling;
}

- (BOOL)performActionWithCapturedStrings:(NSArray<NSString *> *)stringArray
                          capturedRanges:(const NSRange *)capturedRanges
                               inSession:(id<iTermTriggerSession>)aSession
                                onString:(iTermStringLine *)stringLine
                    atAbsoluteLineNumber:(long long)lineNumber
                        useInterpolation:(BOOL)useInterpolation
                                    stop:(BOOL *)stop {
    [aSession triggerSession:self saveCursorLineAndStopScrolling:[self shouldStopScrolling]];
    return YES;
}

- (int)defaultIndex {
    return [self indexForObject:@(kMarkTriggerParamTagKeepScrolling)];
}

- (NSAttributedString *)paramAttributedString {
    NSString *message = self.shouldStopScrolling ? NSLocalizedStringWithDefaultValue(@"Trigger.Mark.ParamStopScrolling", nil, [NSBundle mainBundle], @"and stop scrolling", @"Shown in the trigger list right after the action name “Set Mark”, so together they read “Set Mark and stop scrolling”. Translate so it reads naturally after the translated action name.") : @"";
    return [[NSAttributedString alloc] initWithString:message attributes:self.regularAttributes];
}

@end
