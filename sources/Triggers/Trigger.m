//
//  Trigger.m
//  iTerm
//
//  Created by George Nachman on 9/23/11.
//

#import "Trigger.h"
#import "DebugLogging.h"
#import "iTermExpressionParser.h"
#import "iTermSwiftyString.h"
#import "iTermVariableScope.h"
#import "iTermWarning.h"
#import "NSArray+iTerm.h"
#import "NSNumber+iTerm.h"
#import "NSStringITerm.h"
#import "RegexKitLite.h"
#import "ScreenChar.h"
#import <CommonCrypto/CommonDigest.h>
#import "iTerm2SharedARC-Swift.h"

NSString * const kTriggerMatchTypeKey = @"matchType";
NSString * const kTriggerRegexKey = @"regex";
NSString * const kTriggerContentRegexKey = @"contentregex";
NSString * const kTriggerActionKey = @"action";
NSString * const kTriggerParameterKey = @"parameter";
NSString * const kTriggerPartialLineKey = @"partial";
NSString * const kTriggerDisabledKey = @"disabled";
NSString * const kTriggerNameKey = @"name";
NSString * const kTriggerPerformanceKey = @"performance";
NSString * const kTriggerEventParamsKey = @"eventParams";
NSString * const kTriggerJobKey = @"job";
NSString * const kTriggerProvenanceKey = @"provenance";
NSString * const kTriggerVariableNameKey = @"variableName";
NSString * const kTriggerVariableValueRegexKey = @"variableValueRegex";

@interface Trigger()
@end

@implementation Trigger {
    // The last absolute line number on which this trigger fired for a partial
    // line. -1 means it has not fired on the current line.
    long long _lastLineNumber;
    NSString *regex_;
    NSString *contentRegex_;
    id param_;
    NSDictionary<NSString *, id> *_eventParams;
    iTermSwiftyStringWithBackreferencesEvaluator *_evaluator;
    NSRegularExpression *_compiledRegex;
    iTermMovingHistogram *_stats;
    // The classification of the parameter string last evaluated. See -interpolatedParameterForString:.
    NSString *_interpolatedParameterString;
    iTermTriggerInterpolatedParameter *_interpolatedParameter;
}

@synthesize regex = regex_;
@synthesize param = param_;
@synthesize contentRegex = contentRegex_;
@synthesize eventParams = _eventParams;

+ (NSSet<NSString *> *)synonyms {
    return [NSSet set];
}

// The purpose of this is to re-encode colors that were previously key-value encoded into hex so that the Python APi can consume them.
+ (NSDictionary *)sanitizedTriggerDictionary:(NSDictionary *)dict {
    Trigger *trigger = [self triggerFromUntrustedDict:dict];
    [trigger sanitize];
    return trigger.dictionaryValue;
}

+ (nullable Trigger *)triggerFromUntrustedDict:(NSDictionary *)dict {
    NSString *className = [NSString castFrom:[dict objectForKey:kTriggerActionKey]];
    if (!className) {
        RLog(@"Bad class name in %@", RLogRedact(dict, [NSString stringWithFormat:@"%@ keys", @(dict.count)]));
        return nil;
    }
    Class class = NSClassFromString(className);
    if (![class isSubclassOfClass:[Trigger class]] || class == [Trigger class]) {
        RLog(@"Bad class for valid name in %@", RLogRedact(dict, [NSString stringWithFormat:@"%@ keys", @(dict.count)]));
        return nil;
    }
    Trigger *trigger = [[class alloc] init];
    // Event triggers don't use a regex, so hand-written ones (e.g., in Dynamic Profiles) often
    // omit it. A nil pattern would make NSRegularExpression throw. Settings stores an empty
    // regex as "", so treat a missing or non-string value the same way.
    trigger.regex = [NSString castFrom:dict[kTriggerRegexKey]] ?: @"";
    trigger.contentRegex = [NSString castFrom:dict[kTriggerContentRegexKey]];
    // Every trigger's parameter is a string or a number (a popup's tag). Anything else is
    // malformed input that would crash code calling -intValue or string methods on it.
    id param = dict[kTriggerParameterKey];
    if ([param isKindOfClass:[NSString class]] || [param isKindOfClass:[NSNumber class]]) {
        trigger.param = param;
    } else if (param) {
        RLog(@"Ignoring trigger parameter of unexpected class %@", NSStringFromClass([param class]));
    }
    trigger.partialLine = [[NSNumber coerceFrom:dict[kTriggerPartialLineKey]] boolValue];
    trigger.disabled = [[NSNumber coerceFrom:dict[kTriggerDisabledKey]] boolValue];
    trigger->_matchType = [[NSNumber coerceFrom:dict[kTriggerMatchTypeKey]] unsignedIntegerValue];
    trigger->_name = [NSString castFrom:dict[kTriggerNameKey]];
    trigger->_job = [NSString castFrom:dict[kTriggerJobKey]];
    trigger->_provenance = [NSString castFrom:dict[kTriggerProvenanceKey]];
    DLog(@"triggerFromUntrustedDict: job key raw value=%@ (%@), castFrom result=%@, trigger->_job=%@",
         dict[kTriggerJobKey], NSStringFromClass([dict[kTriggerJobKey] class]), [NSString castFrom:dict[kTriggerJobKey]], trigger->_job);
    trigger->_eventParams = [NSDictionary castFrom:dict[kTriggerEventParamsKey]];
    if ([NSDictionary castFrom:dict[kTriggerPerformanceKey]]) {
        iTermHistogram *histogram = [[iTermHistogram alloc] initWithDictionary:[NSDictionary castFrom:dict[kTriggerPerformanceKey]]];
        trigger.performanceHistogram = histogram;
    }
    return trigger;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _lastLineNumber = -1;
        _stats = [[iTermMovingHistogram alloc] initWithBucketSize:100 numberOfBuckets:10];
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p name=%@ regex=%@ contentRegex=%@ param=%@>",
            NSStringFromClass(self.class), self, self.name, self.regex, self.contentRegex, self.param];
}

- (NSString *)action {
    return NSStringFromClass([self class]);
}

- (void)setAction:(NSString *)action {
    assert(false);
}

- (void)sanitize {
    // Do nothing by default because most triggers don't neet sanitization.
}

+ (NSString *)title {
    // Subclasses must override this
    assert(false);
}

- (NSString *)title
{
    assert(false);
}

- (NSString *)triggerOptionalParameterPlaceholderWithInterpolation:(BOOL)interpolation {
    assert(false);
}

- (NSString *)triggerOptionalDefaultParameterValueWithInterpolation:(BOOL)interpolation {
    return nil;
}

- (BOOL)takesParameter
{
    assert(false);
}

- (BOOL)paramIsPopupButton {
    return NO;
}

- (BOOL)paramIsSettingPicker {
    return NO;
}

- (BOOL)paramIsTwoColorWells {
    return NO;
}

- (BOOL)paramIsTwoStrings {
    return NO;
}

- (BOOL)paramIsComboBoxAndTwoColorWells {
    return NO;
}

- (NSArray<NSString *> *)comboBoxItems {
    return nil;
}

- (NSString *)comboBoxValueInParam:(id)param {
    return nil;
}

- (nullable NSColor *)textColorInParam:(nullable id)param {
    return nil;
}

- (nullable NSColor *)backgroundColorInParam:(nullable id)param {
    return nil;
}

- (id)paramByReplacingComboBoxValue:(NSString *)value inParam:(id)param {
    return param;
}

- (NSDictionary *)menuItemsForPoupupButton
{
    return nil;
}

- (BOOL)isIdempotent {
    return NO;
}

- (BOOL)hasLeaderOnlyOption {
    return NO;
}

- (BOOL)detectsPrompt {
    return NO;
}

- (NSString *)helpText {
    return nil;
}

- (NSSet<NSNumber *> *)allowedMatchTypes {
    return [NSSet setWithArray:@[ @(iTermTriggerMatchTypeRegex) ]];
}

- (NSArray *)groupedMenuItemsForPopupButton
{
    NSDictionary *menuItems = [self menuItemsForPoupupButton];
    if (menuItems) {
        return @[ menuItems ];
    } else {
        return nil;
    }
}

- (id<iTermFocusReportingTextFieldDelegate>)newParameterDelegateWithPassthrough:(id<NSTextFieldDelegate>)passthrough {
    return nil;
}

- (BOOL)performActionWithCapturedStrings:(NSArray<NSString *> *)stringArray
                          capturedRanges:(const NSRange *)capturedRanges
                               inSession:(id<iTermTriggerSession>)aSession
                                onString:(iTermStringLine *)stringLine
                    atAbsoluteLineNumber:(long long)lineNumber
                        useInterpolation:(BOOL)useInterpolation
                                    stop:(BOOL *)stop {
    assert(false);
    return NO;
}

- (BOOL)instantTriggerCanFireMultipleTimesPerLine {
    return NO;
}

- (void)setRegex:(NSString *)regex {
    regex_ = [regex copy];
    _compiledRegex = [NSRegularExpression regularExpressionWithPattern:regex_ options:0 error:nil];
}

- (void)setContentRegex:(NSString * _Nullable)contentRegex {
    contentRegex_ = [contentRegex copy];
}

- (void)enumerateMatchesInString:(NSString *)string
                           block:(void (^)(NSArray<NSString *> *capturedStrings,
                                           const NSRange *capturedRanges,
                                           BOOL *stop))block {
    const size_t maxStaticRangeCount = 16;
    __block size_t rangeCapacity = maxStaticRangeCount;
    NSRange rangeStorage[maxStaticRangeCount];
    __block NSRange *ranges = rangeStorage;
    __block NSRange *dynamicRangeStorage = NULL;
    [_compiledRegex enumerateMatchesInString:string options:0 range:NSMakeRange(0, string.length) usingBlock:^(NSTextCheckingResult * _Nullable result, NSMatchingFlags flags, BOOL * _Nonnull stop) {
        NSMutableArray<NSString *> *captures = [NSMutableArray arrayWithCapacity:result.numberOfRanges];
        if (result.numberOfRanges > rangeCapacity) {
            dynamicRangeStorage = iTermRealloc(dynamicRangeStorage, result.numberOfRanges, sizeof(NSRange));
            ranges = dynamicRangeStorage;
            rangeCapacity = result.numberOfRanges;
        }

        for (NSInteger i = 0; i < result.numberOfRanges; i++) {
            const NSRange range = [result rangeAtIndex:i];
            NSString *substring;
            if (range.length == 0) {
                substring = @"";
            } else {
                substring = [string substringWithRange:range];
            }
            [captures addObject:substring];
            ranges[i] = [result rangeAtIndex:i];
        }
        block(captures, ranges, stop);

    }];
    if (ranges != rangeStorage) {
        free(ranges);
    }
}

- (iTermHistogram *)performanceHistogram {
    return _stats.histogram;
}

- (void)setPerformanceHistogram:(iTermHistogram *)performanceHistogram {
    [_stats setFromHistogram:performanceHistogram];
}

- (BOOL)tryString:(iTermStringLine *)stringLine
        inSession:(id<iTermTriggerSession>)aSession
      partialLine:(BOOL)partialLine
       lineNumber:(long long)lineNumber
 useInterpolation:(BOOL)useInterpolation {
    if (self.disabled) {
        return NO;
    }
    if (_partialLine &&
        !self.instantTriggerCanFireMultipleTimesPerLine &&
        _lastLineNumber == lineNumber) {
        // Already fired a on a partial line on this line.
        if (!partialLine) {
            _lastLineNumber = -1;
        }
        return NO;
    }
    if (partialLine && !_partialLine) {
        // This trigger doesn't support partial lines.
        return NO;
    }

    __block BOOL result = NO;
    const NSTimeInterval duration = [NSDate durationOfBlock:^{
        result = [self reallyTryString:stringLine
                             inSession:aSession
                           partialLine:partialLine
                            lineNumber:lineNumber
                      useInterpolation:useInterpolation];
    }];
    [_stats addValue:duration * 1000000];
    return result;
}

- (BOOL)reallyTryString:(iTermStringLine *)stringLine
              inSession:(id<iTermTriggerSession>)aSession
            partialLine:(BOOL)partialLine
             lineNumber:(long long)lineNumber
       useInterpolation:(BOOL)useInterpolation {
    __block BOOL stopFutureTriggersFromRunningOnThisLine = NO;
    // Grid cells skipped by cursor movement (e.g., CUF) have code=0, which
    // becomes U+0000 in the string. Treat as spaces for trigger matching.
    NSString *s = [stringLine.stringValue stringByReplacingOccurrencesOfString:@"\0" withString:@" "];
    DLog(@"Search for regex %@ in string %@", regex_, s);
    if (![iTermAdvancedSettingsModel fastTriggerRegexes]) {
        DLog(@"Use RegexKitLite");
        [s enumerateStringsMatchedByRegex:regex_
                               usingBlock:^(NSInteger captureCount,
                                            NSString *const __unsafe_unretained *capturedStrings,
                                            const NSRange *capturedRanges,
                                            volatile BOOL *const stopEnumerating) {
            self->_lastLineNumber = lineNumber;
            DLog(@"Trigger %@ matched string %@", self, s);
            NSArray<NSString *> *stringArray = [[NSArray alloc] initWithObjects:capturedStrings
                                                                          count:captureCount];
            if (![self performActionWithCapturedStrings:stringArray
                                         capturedRanges:capturedRanges
                                              inSession:aSession
                                               onString:stringLine
                                   atAbsoluteLineNumber:lineNumber
                                       useInterpolation:useInterpolation
                                                   stop:&stopFutureTriggersFromRunningOnThisLine]) {
                *stopEnumerating = YES;
            }
        }];
    } else if (s != nil) {
        DLog(@"Use NSRegularExpression");
        [self enumerateMatchesInString:s block:^(NSArray<NSString *> *stringArray,
                                                 const NSRange *capturedRanges,
                                                 BOOL *stopEnumerating) {
            self->_lastLineNumber = lineNumber;
            DLog(@"Trigger %@ matched string %@", self, s);
            if (![self performActionWithCapturedStrings:stringArray
                                         capturedRanges:capturedRanges
                                              inSession:aSession
                                               onString:stringLine
                                   atAbsoluteLineNumber:lineNumber
                                       useInterpolation:useInterpolation
                                                   stop:&stopFutureTriggersFromRunningOnThisLine]) {
                *stopEnumerating = YES;
            }
        }];
    }
    if (!partialLine) {
        _lastLineNumber = -1;
    }
    return stopFutureTriggersFromRunningOnThisLine;
}

- (iTermPromise<NSString *> *)paramWithBackreferencesReplacedWithValues:(NSArray *)stringArray
                                                                absLine:(long long)absLine
                                                                  scope:(id<iTermTriggerScopeProvider>)scopeProvider
                                                       useInterpolation:(BOOL)useInterpolation {
    // A hand-written trigger may give a number where a string is expected.
    NSString *p = [NSString castFrom:self.param] ?: [[NSNumber castFrom:self.param] stringValue] ?: @"";
    return [self promisedValueOfInterpolatedString:p
              withBackreferencesReplacedWithValues:stringArray
                                           absLine:absLine
                                             scope:scopeProvider
                                  useInterpolation:useInterpolation];
}

// A trigger is checked against every line of output, so the hit here, a string comparison, is what
// a line costs. The cache in iTermTriggerInterpolatedParameter is shared by every session's mutation
// thread under a lock; this trigger belongs to one session and asks it only when the string changes.
- (iTermTriggerInterpolatedParameter *)interpolatedParameterForString:(NSString *)string {
    if (!_interpolatedParameter || ![_interpolatedParameterString isEqualToString:string]) {
        _interpolatedParameter = [iTermTriggerInterpolatedParameter parameterWithString:string];
        _interpolatedParameterString = [string copy];
    }
    return _interpolatedParameter;
}

- (iTermPromise<NSString *> *)promisedValueOfInterpolatedString:(NSString *)p
                           withBackreferencesReplacedWithValues:(NSArray *)stringArray
                                                        absLine:(long long)absLine
                                                          scope:(id<iTermTriggerScopeProvider>)scopeProvider
                                               useInterpolation:(BOOL)useInterpolation {
    iTermTriggerInterpolatedParameter *parameter = useInterpolation ? [self interpolatedParameterForString:p] : nil;
    if (parameter.kind == iTermTriggerInterpolatedParameterKindTriggerLocal) {
        // Evaluate without the session's scope so that token execution need not pause.
        NSString *value = [parameter valueWithMatches:stringArray absLine:absLine];
        if (value) {
            return [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
                [seal fulfill:value];
            }];
        }
        DLog(@"Trigger-local evaluation of %@ failed. Falling back to evaluating with scope.", p);
    }
    if (parameter && parameter.kind != iTermTriggerInterpolatedParameterKindLiteral) {
        return [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
            [scopeProvider performBlockWithScope:^(iTermVariableScope * _Nullable scope, id<iTermObject> _Nullable object) {
                assert([NSThread isMainThread]);
                if (!scope || !object) {
                    DLog(@"No scope to evaluate %@ in", p);
                    [seal reject:[NSError errorWithDomain:@"com.iterm2.trigger" code:0 userInfo:nil]];
                    return;
                }
                [self evaluateSwiftyStringParameter:p
                                     backreferences:stringArray
                                            absLine:absLine
                                              scope:scope
                                              owner:object
                                         completion:^(NSString *value) {
                    if (value) {
                        [seal fulfill:value];
                    } else {
                        [seal reject:[NSError errorWithDomain:@"com.iterm2.trigger" code:0 userInfo:nil]];
                    }
                }];
            }];
        }];
    }

    if (useInterpolation) {
        // As in an interpolated string with expressions, the marker that disables function calls is
        // not part of the value.
        p = [iTermExpressionParser interpolatedStringByRemovingNoFunctionCallsMarker:p];
    }
    const NSUInteger count = stringArray.count;
    for (int i = 0; i < 9; i++) {
        NSString *rep = @"";
        if (count > i) {
            rep = stringArray[i];
        }
        p = [p stringByReplacingBackreference:i withString:rep];
    }
    p = [p stringByReplacingEscapedChar:'a' withString:@"\x07"];
    p = [p stringByReplacingEscapedChar:'b' withString:@"\x08"];
    p = [p stringByReplacingEscapedChar:'e' withString:@"\x1b"];
    p = [p stringByReplacingEscapedChar:'n' withString:@"\n"];
    p = [p stringByReplacingEscapedChar:'r' withString:@"\r"];
    p = [p stringByReplacingEscapedChar:'t' withString:@"\t"];
    p = [p stringByReplacingEscapedChar:'\\' withString:@"\\"];
    p = [p stringByReplacingEscapedHexValuesWithChars];

    return [iTermPromise promise:^(id<iTermPromiseSeal>  _Nonnull seal) {
        [seal fulfill:p];
    }];
}

- (iTermVariableScope *)variableScope:(iTermVariableScope *)scope byAddingBackreferences:(NSArray<NSString *> *)backreferences {
    return [scope variableScopeByAddingBackreferences:backreferences owner:self];
}

- (void)evaluateSwiftyStringParameter:(NSString *)expression
                       backreferences:(NSArray<NSString *> *)backreferences
                              absLine:(long long)absLine
                                scope:(iTermVariableScope *)scope
                                owner:(id<iTermObject>)owner
                           completion:(void (^)(NSString *))completion {
    if (!_evaluator) {
        _evaluator = [[iTermSwiftyStringWithBackreferencesEvaluator alloc] initWithExpression:expression];
    } else {
        _evaluator.expression = expression;
    }
    __weak __typeof(self) weakSelf = self;
    NSDictionary *additionalContext = @{ @"matches": backreferences, @"line": @(absLine) };
    if (absLine < 0) {
        additionalContext = [additionalContext dictionaryByRemovingObjectForKey:@"line"];
    }
    [_evaluator evaluateWithAdditionalContext:additionalContext
                                        scope:scope
                                        owner:owner
                                   completion:^(NSString * _Nullable value, NSError * _Nullable error) {
        if (error) {
            [weakSelf evaluationDidFailWithError:error];
            completion(nil);
        } else {
            completion(value);
        }
    }];
}

- (void)evaluationDidFailWithError:(NSError *)error {
    NSString *title =
    [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.ParameterEvaluationFailed", nil, [NSBundle mainBundle], @"The following parameter for a “%1$@” trigger could not be evaluated:\n\n%2$@\n\nThe error was:\n\n%3$@", @"Error message shown when a trigger parameter expression fails to evaluate; first %@ is the trigger name, second is the expression, third is the error"),
     [[self class] title],
     _evaluator.expression,
     error.localizedDescription];
    [iTermWarning showWarningWithTitle:title
                               actions:@[ iTermLocalizedOK() ]
                             accessory:nil
                            identifier:@"NoSyncErrorInTriggerParameter"
                           silenceable:kiTermWarningTypeTemporarilySilenceable
                               heading:NSLocalizedStringWithDefaultValue(@"Trigger.ParameterErrorHeading", nil, [NSBundle mainBundle], @"Error in Trigger Parameter", @"Heading of the warning shown when a trigger parameter fails to evaluate")
                                window:nil];
}

- (NSComparisonResult)compareTitle:(Trigger *)other
{
    return [[self title] compare:[other title]];
}

- (NSInteger)indexForObject:(id)object {
    return [object intValue];
}

- (id)objectAtIndex:(NSInteger)index {
    return @(index);
}

- (NSArray *)objectsSortedByValueInDict:(NSDictionary *)dict
{
    return [dict keysSortedByValueUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

- (int)defaultIndex {
    return 0;
}

- (id)defaultPopupParameterObject {
    return @0;
}

// Called before a trigger window opens.
- (void)reloadData {
}

- (NSDictionary *)dictionaryValue {
    return [@{ kTriggerActionKey: NSStringFromClass(self.class),
               kTriggerRegexKey: self.regex ?: @"",
               kTriggerContentRegexKey: self.contentRegex ?: @"",
               kTriggerMatchTypeKey: @(self.matchType),
               kTriggerParameterKey: self.param ?: @"",
               kTriggerPartialLineKey: @(self.partialLine),
               kTriggerDisabledKey: @(self.disabled),
               kTriggerNameKey: self.name ?: [NSNull null],
               kTriggerJobKey: self.job ?: [NSNull null],
               kTriggerProvenanceKey: self.provenance ?: [NSNull null],
               kTriggerEventParamsKey: self.eventParams ?: [NSNull null] } dictionaryByRemovingNullValues];
}

- (NSData *)digest {
    NSDictionary *triggerDictionary = [self dictionaryValue];
    
    // Glom all the data together as key=value\nkey=value\n...
    NSMutableString *temp = [NSMutableString string];
    for (NSString *key in [[triggerDictionary allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        [temp appendFormat:@"%@=%@\n", key, triggerDictionary[key]];
    }
    
    NSData *data = [temp dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char hash[CC_SHA1_DIGEST_LENGTH];
    if (CC_SHA1([data bytes], [data length], hash) ) {
        NSData *sha1 = [NSData dataWithBytes:hash length:CC_SHA1_DIGEST_LENGTH];
        return sha1;
    } else {
        return data;
    }
}

+ (NSDictionary *)triggerNormalizedDictionary:(NSDictionary *)dict {
    NSMutableDictionary *temp = [dict mutableCopy];
    if (!temp[kTriggerPartialLineKey]) {
        temp[kTriggerPartialLineKey] = @NO;
    }
    if (!temp[kTriggerDisabledKey]) {
        temp[kTriggerDisabledKey] = @NO;
    }
    if (!temp[kTriggerParameterKey]) {
        temp[kTriggerParameterKey] = @"";
    }
    [temp removeObjectForKey:kTriggerPerformanceKey];
    return temp;
}

- (NSAttributedString *)titleAttributedString {
    NSMutableParagraphStyle *paragraphStyle = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
    NSDictionary *boldAttributes = @{
        NSParagraphStyleAttributeName: paragraphStyle,
        NSFontAttributeName: [NSFont systemFontOfSize:[NSFont systemFontSize] weight:NSFontWeightSemibold]
    };
    return [[NSAttributedString alloc] initWithString:[self.class.title stringByRemovingSuffix:@"…"] attributes:boldAttributes];
}

- (NSAttributedString *)attributedString {
    NSAttributedString *newline = [[NSAttributedString alloc] initWithString:@"\n" attributes:self.regularAttributes];
    // For event triggers, always show the event info; for regex triggers, show regex if non-empty
    id matchInfoAttributedString;
    if (iTermTriggerMatchTypeIsEvent(self.matchType)) {
        matchInfoAttributedString = [self regexAttributedString];  // This returns event info for event triggers
    } else {
        matchInfoAttributedString = self.regex.length > 0 ? [self regexAttributedString] : [NSNull null];
    }
    NSArray *lines = nil;
    // Localization unneeded
    NSString *instantEmoji = self.partialLine ? @"⚡︎ " : nil;
    id jobAttributedString = [NSNull null];
    if ([self.job stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0) {
        jobAttributedString = [[NSAttributedString alloc] initWithString:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.JobLabel", nil, [NSBundle mainBundle], @"Job: %@", @"Label showing the job-name filter in a trigger description; %@ is the job name"), self.job]
                                                              attributes:self.regularAttributes];
    }
    if ([self.name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0) {
        NSString *name = self.name;
        if (instantEmoji) {
            name = [instantEmoji stringByAppendingString:name];
        }
        NSAttributedString *nameAttributedString = [[NSAttributedString alloc] initWithString:name
                                                                                   attributes:self.nameAttributes];
        NSAttributedString *functionAttributedString = [self functionAttributedString];
        lines = @[nameAttributedString, jobAttributedString, matchInfoAttributedString, functionAttributedString];
    } else {
        NSAttributedString *line2;
        if (instantEmoji) {
            NSAttributedString *instant = [[NSAttributedString alloc] initWithString:instantEmoji attributes:self.regularAttributes];
            line2 = [instant attributedStringByAppendingAttributedString:self.functionAttributedString];
        } else {
            line2 = self.functionAttributedString;
        }
        lines = @[jobAttributedString, matchInfoAttributedString, line2];
    }
    lines = [lines filteredArrayUsingBlock:^BOOL(id anObject) {
        return [anObject isKindOfClass:[NSAttributedString class]];
    }];
    return [lines it_componentsJoinedBySeparator:newline];
}

- (NSAttributedString *)regexAttributedString {
    NSMutableParagraphStyle *paragraphStyle = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
    NSDictionary *monospacedAttributes = @{
        NSParagraphStyleAttributeName: paragraphStyle,
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:[NSFont systemFontSize] weight:NSFontWeightRegular]
    };
    NSDictionary *plainAttributes = @{
        NSParagraphStyleAttributeName: paragraphStyle,
        NSFontAttributeName: [NSFont systemFontOfSize:[NSFont systemFontSize] weight:NSFontWeightRegular]
    };

    // Handle event-based triggers
    if (iTermTriggerMatchTypeIsEvent(self.matchType)) {
        NSString *eventName = [iTermEventTriggerMatchTypeHelper displayNameFor:self.matchType];
        NSString *paramInfo = [self eventParamsDescription];
        NSString *displayString;
        if (paramInfo.length > 0) {
            displayString = [NSString stringWithFormat:@"%@ (%@)", eventName, paramInfo];
        } else {
            displayString = eventName;
        }
        return [[NSAttributedString alloc] initWithString:displayString attributes:plainAttributes];
    }

    switch (self.matchType) {
        case iTermTriggerMatchTypeRegex:
        case iTermTriggerMatchTypeURLRegex:
            return [[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"/%@/", self.regex ?: @""]
                                                   attributes:monospacedAttributes];
        case iTermTriggerMatchTypePageContentRegex:
            return [@[ [[NSAttributedString alloc] initWithString:NSLocalizedStringWithDefaultValue(@"Trigger.ContentLabel", nil, [NSBundle mainBundle], @"Content: ", @"Label preceding the page-content regex in a trigger description") attributes: plainAttributes],
                      [[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"/%@/", self.contentRegex ?: @""] attributes:monospacedAttributes],
                      [[NSAttributedString alloc] initWithString:NSLocalizedStringWithDefaultValue(@"Trigger.URLLabel", nil, [NSBundle mainBundle], @" URL: ", @"Label preceding the URL regex in a trigger description") attributes: plainAttributes],
                      [[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"/%@/", self.regex ?: @""] attributes:monospacedAttributes]
                    ] attributedComponentsJoinedByAttributedString:nil];
        default:
            return [[NSAttributedString alloc] initWithString:@"" attributes:plainAttributes];
    }
}

+ (NSString *)eventTimingDescriptionForSeconds:(NSNumber *)seconds {
    const double value = seconds.doubleValue;
    if (isfinite(value) && value == floor(value)) {
        // Whole number of seconds: use the plural form so 1 renders "after 1 second".
        return [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.AfterSeconds", nil, [NSBundle mainBundle], @"after %ld seconds", @"Trigger timing description; %ld is a number of seconds"), (long)value];
    }
    // Fractional seconds (e.g. 0.5): the integer plural form would truncate to 0, so
    // format the value locale-aware. English wording matches the plural “other” form.
    NSString *formatted = [NSNumberFormatter localizedStringFromNumber:seconds numberStyle:NSNumberFormatterDecimalStyle];
    return [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.AfterFractionalSeconds", nil, [NSBundle mainBundle], @"after %@ seconds", @"Trigger timing description with a fractional number of seconds; %@ is the number, such as 0.5"), formatted];
}

- (NSString *)eventParamsDescription {
    if (!self.eventParams || self.eventParams.count == 0) {
        return nil;
    }

    NSMutableArray *parts = [NSMutableArray array];

    // Exit code filter
    NSString *exitCodeFilter = self.eventParams[@"exitCodeFilter"];
    if (exitCodeFilter) {
        if ([exitCodeFilter isEqualToString:@"*"]) {
            // Don't add anything for "any" - it's the default
        } else if ([exitCodeFilter isEqualToString:@"0"]) {
            [parts addObject:NSLocalizedStringWithDefaultValue(@"Trigger.ExitCodeZero", nil, [NSBundle mainBundle], @"exit code 0", @"Describes a trigger filter that matches exit code 0")];
        } else if ([exitCodeFilter isEqualToString:@"!0"]) {
            [parts addObject:NSLocalizedStringWithDefaultValue(@"Trigger.NonZeroExitCode", nil, [NSBundle mainBundle], @"non-zero exit code", @"Describes a trigger filter that matches any non-zero exit code")];
        } else {
            [parts addObject:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.ExitCodeSpecific", nil, [NSBundle mainBundle], @"exit code %@", @"Describes a trigger filter matching a specific exit code; %@ is the code"), exitCodeFilter]];
        }
    }

    // Timeout (for idle triggers)
    NSNumber *timeout = self.eventParams[@"timeout"];
    if (timeout) {
        [parts addObject:[Trigger eventTimingDescriptionForSeconds:timeout]];
    }

    // Threshold (for long-running command triggers)
    NSNumber *threshold = self.eventParams[@"threshold"];
    if (threshold) {
        [parts addObject:[Trigger eventTimingDescriptionForSeconds:threshold]];
    }

    // Sequence ID (for custom escape sequence triggers)
    NSString *sequenceId = self.eventParams[@"sequenceId"];
    if (sequenceId && sequenceId.length > 0) {
        [parts addObject:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.SequenceId", nil, [NSBundle mainBundle], @"id: %@", @"Describes a custom-escape-sequence trigger filter; %@ is the sequence identifier"), sequenceId]];
    }

    // Directory regex (for directory changed triggers)
    NSString *directoryRegex = self.eventParams[@"directoryRegex"];
    if (directoryRegex && directoryRegex.length > 0) {
        [parts addObject:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.MatchingRegex", nil, [NSBundle mainBundle], @"matching /%@/", @"Describes a trigger filter that matches a regular expression; %@ is the regex"), directoryRegex]];
    }

    // Host regex (for host changed triggers)
    NSString *hostRegex = self.eventParams[@"hostRegex"];
    if (hostRegex && hostRegex.length > 0) {
        [parts addObject:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.MatchingRegex", nil, [NSBundle mainBundle], @"matching /%@/", @"Describes a trigger filter that matches a regular expression; %@ is the regex"), hostRegex]];
    }

    // User regex (for user changed triggers)
    NSString *userRegex = self.eventParams[@"userRegex"];
    if (userRegex && userRegex.length > 0) {
        [parts addObject:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.MatchingRegex", nil, [NSBundle mainBundle], @"matching /%@/", @"Describes a trigger filter that matches a regular expression; %@ is the regex"), userRegex]];
    }

    // Command regex (for long-running command triggers)
    NSString *commandRegex = self.eventParams[@"commandRegex"];
    if (commandRegex && commandRegex.length > 0) {
        [parts addObject:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.CommandRegex", nil, [NSBundle mainBundle], @"command /%@/", @"Describes a trigger filter that matches a command against a regex; %@ is the regex"), commandRegex]];
    }

    // Variable name and value regex (for variable changed triggers)
    NSString *variableName = self.eventParams[kTriggerVariableNameKey];
    if (variableName && variableName.length > 0) {
        [parts addObject:[NSString stringWithFormat:@"%@", variableName]];
    }
    NSString *variableValueRegex = self.eventParams[kTriggerVariableValueRegexKey];
    if (variableValueRegex && variableValueRegex.length > 0) {
        [parts addObject:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Trigger.MatchingRegex", nil, [NSBundle mainBundle], @"matching /%@/", @"Describes a trigger filter that matches a regular expression; %@ is the regex"), variableValueRegex]];
    }

    // Progress bar filter
    NSString *progressBarFilter = self.eventParams[@"progressBarFilter"];
    if (progressBarFilter) {
        if ([progressBarFilter isEqualToString:@"appeared"]) {
            [parts addObject:NSLocalizedStringWithDefaultValue(@"Trigger.ProgressBarAppeared", nil, [NSBundle mainBundle], @"appeared", @"Describes a progress-bar trigger that fires when the bar appears")];
        } else if ([progressBarFilter isEqualToString:@"disappeared"]) {
            [parts addObject:NSLocalizedStringWithDefaultValue(@"Trigger.ProgressBarDisappeared", nil, [NSBundle mainBundle], @"disappeared", @"Describes a progress-bar trigger that fires when the bar disappears")];
        }
        // Don't add anything for "*" - it's the default (either)
    }

    return [parts componentsJoinedByString:@", "];
}

- (NSAttributedString *)functionAttributedString {
    NSAttributedString *paramAttributedString = [self paramAttributedString];
    if (!paramAttributedString) {
        return [self titleAttributedString];
    }

    NSAttributedString *space = [[NSAttributedString alloc] initWithString:@" " attributes:self.regularAttributes];

    return [[self.titleAttributedString attributedStringByAppendingAttributedString:space] attributedStringByAppendingAttributedString:paramAttributedString];
}

- (NSDictionary *)regularAttributes {
    NSMutableParagraphStyle *paragraphStyle = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
    paragraphStyle.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attributes = @{
        NSParagraphStyleAttributeName: paragraphStyle,
        NSFontAttributeName: [NSFont systemFontOfSize:[NSFont systemFontSize]]
    };
    return attributes;
}

- (NSDictionary *)nameAttributes {
    NSMutableParagraphStyle *paragraphStyle = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
    paragraphStyle.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attributes = @{
        NSParagraphStyleAttributeName: paragraphStyle,
        NSFontAttributeName: [NSFont boldSystemFontOfSize:[NSFont systemFontSize] + 2]
    };
    return attributes;
}

- (NSAttributedString *)paramAttributedString {
    NSString *string = [NSString castFrom:self.param];
    if (!string) {
        return nil;
    }
    return [[NSAttributedString alloc] initWithString:string
                                           attributes:self.regularAttributes];
}

- (BOOL)isBrowserTrigger {
    return NO;
}

#pragma mark - iTermObject

- (iTermBuiltInFunctions *)objectMethodRegistry {
    return nil;
}

- (iTermVariableScope *)objectScope {
    return nil;
}

@end
