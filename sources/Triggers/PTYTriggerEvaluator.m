//
//  PTYTriggerEvaluator.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/27/21.
//

#import "PTYTriggerEvaluator.h"

#import "DebugLogging.h"
#import "NSArray+iTerm.h"
#import "RegexKitLite.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermRateLimitedUpdate.h"
#import "iTermTextExtractor.h"

// Rate limit for checking instant (partial-line) triggers, in seconds.
static NSTimeInterval kMinimumPartialLineTriggerCheckInterval = 0.5;

// Trigger slowness detector event names.
NSString *const PTYSessionSlownessEventExecutel;
static NSString *const PTYSessionSlownessEventTriggers = @"triggers";
NSString *const PTYSessionSlownessEventExecute = @"execute";

@interface PTYTriggerEvaluator()
@property (atomic, readwrite) BOOL evaluating;
@end

@implementation PTYTriggerEvaluator {
    iTermRateLimitedUpdate *_idempotentTriggerRateLimit;
}

- (instancetype)initWithQueue:(dispatch_queue_t)queue {
    self = [super init];
    if (self) {
        _queue = queue;
        _triggerLineNumber = -1;
        _expect = [[iTermExpect alloc] initDry:NO];
        _triggersSlownessDetector = [[iTermSlownessDetector alloc] init];
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@: %p sessionID=%@ triggers=%@ expectations=%@>",
            NSStringFromClass([self class]), self,
            self.sessionID, @(_triggers.count), @(_expect.expectations.count)];
}

- (void)setExpect:(iTermExpect *)expect {
    _expect = expect;
    if (_expect.maybeHasExpectations) {
        // The line number isn't kept up to date while there are no triggers or expectations, so
        // it could be left over from an earlier expectation.
        DLog(@"setExpect: Reset triggerLineNumber");
        _triggerLineNumber = -1;
        [self resetRateLimit];
    }
}

- (void)clearTriggerLine {
    if (self.disableExecution) {
        return;
    }
    if ([_triggers count] || _expect.maybeHasExpectations) {
        [self checkTriggers];
        DLog(@"clearTriggerLine: reset triggerLineNumber");
        _triggerLineNumber = -1;
    }
}


- (void)checkTriggers {
    if (_triggerLineNumber == -1) {
        return;
    }

    long long startAbsLineNumber = 0;
    iTermStringLine *stringLine = [self.dataSource stringLineAsStringAtAbsoluteLineNumber:_triggerLineNumber
                                                                                 startPtr:&startAbsLineNumber];
    [self checkTriggersOnPartialLine:NO
                          stringLine:stringLine
                          lineNumber:startAbsLineNumber];
}

- (NSString *)stats {
    iTermTabularFormatter *formatter = [iTermHistogram tabularFormatterTime];
    for (Trigger *trigger in _triggers) {
        NSString *label = [NSString stringWithFormat:@"Trigger “%@” with regex “%@”",
                           trigger.name, trigger.regex];
        [trigger.performanceHistogram addTo:formatter precision:2 units:@"µs" label:label];
    }
    return [formatter formattedAsText];
}

- (void)resetRateLimit {
    DLog(@"reset rate limit");
    _lastPartialLineTriggerCheck = 0;
}

- (NSTimeInterval)squelchInterval {
    if (_expect.expectations.count) {
        iTermExpectation *soonest = [[_expect.expectations filteredArrayUsingBlock:^BOOL(iTermExpectation *expectation) {
            return expectation.deadline != nil;
        }] minWithBlock:^NSComparisonResult(iTermExpectation *lhs, iTermExpectation *rhs) {
            return [lhs.deadline compare:rhs.deadline];
        }];
        NSDate *deadline = soonest.deadline;
        if (deadline) {
            const NSTimeInterval duration = deadline.timeIntervalSinceNow;
            return MIN(kMinimumPartialLineTriggerCheckInterval, duration / 2);
        }
    }
    return kMinimumPartialLineTriggerCheckInterval;
}

- (void)checkPartialLineTriggers {
    DLog(@"checkPartialLineTriggers %@: begin", self);
    if (self.disableExecution) {
        DLog(@"Execution disabled");
        return;
    }
    if (_triggerLineNumber == -1) {
        DLog(@"Already cleared");
        return;
    }
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    const NSTimeInterval squelchInterval = [self squelchInterval];
    const NSTimeInterval elapsed = now - _lastPartialLineTriggerCheck;
    DLog(@"Elapsed time is %f, squelch interval is %f", elapsed, squelchInterval);
    if (elapsed < squelchInterval) {
        DLog(@"Rate limit squelch");
        return;
    }
    _lastPartialLineTriggerCheck = now;
    long long startAbsLineNumber;
    iTermStringLine *stringLine = [self.dataSource stringLineAsStringAtAbsoluteLineNumber:_triggerLineNumber
                                                                                 startPtr:&startAbsLineNumber];
    [self checkTriggersOnPartialLine:YES
                          stringLine:stringLine
                          lineNumber:startAbsLineNumber];
}

- (void)checkTriggersOnPartialLine:(BOOL)partial
                        stringLine:(iTermStringLine *)stringLine
                        lineNumber:(long long)startAbsLineNumber {
    DLog(@"partial=%@ startAbsLineNumber=%@", @(partial), @(startAbsLineNumber));

    if (![self.delegate triggerEvaluatorShouldUseTriggers:self]) {
        DLog(@"Triggers disabled in interactive apps. Return early.");
        return;
    }

    [self reallyCheckTriggersOnPartialLine:partial
                                stringLine:stringLine
                                lineNumber:startAbsLineNumber
                        requireIdempotency:NO];
}


- (void)reallyCheckTriggersOnPartialLine:(BOOL)partial
                              stringLine:(iTermStringLine *)stringLine
                              lineNumber:(long long)startAbsLineNumber
                      requireIdempotency:(BOOL)requireIdempotency {
    DLog(@"%@: reallyCheckTriggersOnPartialLine: begin with expectations %@, string %@",
         self, _expect.expectations, stringLine.stringValue);
    if (self.evaluating) {
        DLog(@"Already evaluating");
        return;
    }
    self.evaluating = YES;
    @try {
        for (iTermExpectation *expectation in [_expect.expectations copy]) {
            NSArray<NSString *> *capture = [stringLine.stringValue captureComponentsMatchedByRegex:expectation.regex];
            if (capture.count) {
                DLog(@"Expectation %@ matched %@", expectation, stringLine.stringValue);
                [expectation didMatchWithCaptureGroups:capture
                                            dispatcher:^(void (^closure)(void)) {
                    DLog(@"Run expectation closure");
                    [self.delegate triggerEvaluatorScheduleSideEffect:self block:closure];
                }];
            }
        }

        NSArray<Trigger *> *triggers = _triggers;
        NSArray<NSString *> *currentJobAncestors = self.foregroundJobAncestors;

        DLog(@"Start checking triggers");
        [_triggersSlownessDetector measureEvent:PTYSessionSlownessEventTriggers block:^{
            for (Trigger *trigger in triggers) {
                DLog(@"Consider %@", trigger);
                if (requireIdempotency && !trigger.isIdempotent) {
                    continue;
                }
                DLog(@"Trigger %@ has job=%@ (length=%@), currentJobAncestors=%@", trigger, trigger.job, @(trigger.job.length), currentJobAncestors);
                if (trigger.job.length > 0 && ![currentJobAncestors containsObject:trigger.job.lowercaseString]) {
                    DLog(@"Skip trigger %@ because job %@ doesn't match foreground job ancestors %@", trigger, trigger.job, currentJobAncestors);
                    continue;
                }
                BOOL stop = [trigger tryString:stringLine
                                     inSession:self.delegate
                                   partialLine:partial
                                    lineNumber:startAbsLineNumber
                              useInterpolation:_triggerParametersUseInterpolatedStrings];
                if (stop || self.sessionExited || (_triggers != triggers)) {
                    DLog(@"Stopping");
                    break;
                }
            }
        }];
        [self maybeWarnAboutSlowTriggers];
        DLog(@"Finished checking triggers");
    }
    @finally {
        // I don't expect an exception but I do want to make sure an early return added in the
        // future doesn't prevent me from resetting this.
        self.evaluating = NO;
    }
}

- (void)maybeWarnAboutSlowTriggers {
    if (!_triggersSlownessDetector.enabled) {
        return;
    }
    if (self.triggers.count == 0) {
        return;
    }
    NSDictionary<NSString *, NSNumber *> *dist = [_triggersSlownessDetector timeDistribution];
    const NSTimeInterval totalTime = _triggersSlownessDetector.timeSinceReset;
    if (totalTime > 1) {
        const NSTimeInterval timeInTriggers = [dist[PTYSessionSlownessEventTriggers] doubleValue] / totalTime;
        const NSTimeInterval timeExecuting = [dist[PTYSessionSlownessEventExecute] doubleValue] / totalTime;
        DLog(@"For session %@ time executing=%@ time in triggers=%@", self, @(timeExecuting), @(timeInTriggers));
        if (timeInTriggers > timeExecuting * 0.5 && (timeExecuting + timeInTriggers) > 0.1) {
            // We were CPU bound for at least 10% of the sample time and
            // triggers were at least half as expensive as token execution.
            [self.delegate triggerEvaluatorOfferToDisableTriggersInInteractiveApps:self];
        }
        [_triggersSlownessDetector reset];
    }
}

- (void)appendStringToTriggerLine:(NSString *)s {
    DLog(@"appendStringToTriggerLine:%@", s);
    if (self.disableExecution) {
        DLog(@"   but trigger execution is disabled so don't update triggerLineNumber");
        return;
    }
    if (_triggerLineNumber == -1) {
        _triggerLineNumber = _dataSource.numberOfScrollbackLines + _dataSource.cursorY - 1 + _dataSource.totalScrollbackOverflow;
        DLog(@"appendStringToTriggerLine: Set triggerLineNumber to %@", @(_triggerLineNumber));
    }  else {
        DLog(@"%@: triggerLineNumber is already %@", self, @(_triggerLineNumber));
    }

    // We used to build up the string so you could write triggers that included bells. That doesn't
    // really make sense, especially in the new model, but it's so useful to be able to customize
    // the bell that I'll add this special case.
    if ([s isEqualToString:@"\a"]) {
        iTermStringLine *stringLine = [iTermStringLine bell];
        [self checkTriggersOnPartialLine:YES stringLine:stringLine lineNumber:_triggerLineNumber];
    }
}

+ (BOOL)evaluatesTrigger:(Trigger *)trigger {
    // Event triggers are fired by iTermEventTriggerEvaluator. Kept here, they would still be tried
    // against every line of output, and their presence alone makes clearTriggerLine build the
    // line's string.
    return !trigger.isBrowserTrigger && !iTermTriggerMatchTypeIsEvent(trigger.matchType);
}

- (void)loadFromProfileArray:(NSArray *)array {
    DLog(@"%@", [NSThread callStackSymbols]);
    const BOOL mayNeedReset = !_triggers.count && !_expect.maybeHasExpectations;
    NSMutableDictionary<NSDictionary *, NSArray<Trigger *> *> *table = [[_triggers classifyWithBlock:^id(Trigger *trigger) {
        return [trigger dictionaryValue];
    }] mutableCopy];
    _triggers = [[array mapWithBlock:^Trigger *(NSDictionary *profileDict) {
        DLog(@"loadFromProfileArray: profileDict=%@, job key=%@", profileDict, profileDict[kTriggerJobKey]);
        // Match on the dictionary the trigger itself would produce, as the
        // cached ones are keyed. A hand-written trigger (in a Dynamic
        // Profile, say) can omit keys dictionaryValue always writes, and
        // its raw dictionary would never match, rebuilding it and losing
        // its state on every profile reload.
        NSDictionary *clean = [profileDict dictionaryByRemovingObjectForKey:kTriggerPerformanceKey];
        Trigger *candidate = [Trigger triggerFromUntrustedDict:clean];
        NSDictionary *dict = [candidate dictionaryValue];
        NSArray<Trigger *> *triggers = dict ? table[dict] : nil;
        if (!triggers.count) {
            DLog(@"This is a new trigger");
            return candidate;
        }
        DLog(@"Use second trigger from %@", triggers);
        table[dict] = [triggers arrayByRemovingFirstObject];
        return triggers[0];
    }] filteredArrayUsingBlock:^BOOL(Trigger *trigger) {
        return [PTYTriggerEvaluator evaluatesTrigger:trigger];
    }];
    if (mayNeedReset && _triggers.count > 0) {
        DLog(@"loadFromProfileArray: Reset triggerLineNumber");
        _triggerLineNumber = -1;
        [self resetRateLimit];
    }
}

- (void)checkIdempotentTriggersIfAllowed {
    if (self.disableExecution) {
        return;
    }
    if (![self.delegate triggerEvaluatorShouldUseTriggers:self] && [iTermAdvancedSettingsModel allowIdempotentTriggers]) {
        const NSTimeInterval interval = [iTermAdvancedSettingsModel idempotentTriggerModeRateLimit];
        if (!_idempotentTriggerRateLimit) {
            _idempotentTriggerRateLimit = [[iTermRateLimitedUpdate alloc] initWithName:@"idempotent triggers"
                                                                       minimumInterval:interval];
            _idempotentTriggerRateLimit.queue = _queue;
        } else {
            _idempotentTriggerRateLimit.minimumInterval = interval;
        }
        __weak __typeof(self) weakSelf = self;
        [_idempotentTriggerRateLimit performRateLimitedBlock:^{
            [weakSelf checkIdempotentTriggers];
        }];
    }
}

- (void)checkIdempotentTriggers {
    DLog(@"%@", self);
    if (!_shouldUpdateIdempotentTriggers) {
        DLog(@"Don't need to update idempotent triggers");
        return;
    }
    _shouldUpdateIdempotentTriggers = NO;
    iTermTextExtractor *extractor = [[iTermTextExtractor alloc] initWithDataSource:self.dataSource];
    DLog(@"Check idempotent triggers from line number %@", @(self.dataSource.numberOfScrollbackLines));
    [extractor enumerateWrappedLinesIntersectingRange:VT100GridRangeMake(self.dataSource.numberOfScrollbackLines, self.dataSource.height) block:
     ^(iTermStringLine *stringLine, VT100GridWindowedRange range, BOOL *stop) {
        [self reallyCheckTriggersOnPartialLine:NO
                                    stringLine:stringLine
                                    lineNumber:range.coordRange.start.y + self.dataSource.totalScrollbackOverflow
                            requireIdempotency:YES];
    }];
}

- (void)invalidateIdempotentTriggers {
    _shouldUpdateIdempotentTriggers = YES;
}

- (BOOL)haveTriggersOrExpectations {
    if (_triggers.count) {
        return YES;
    }
    if (!_expect.expectationsIsEmpty) {
        return YES;
    }
    return NO;
}

- (NSString *)appendAsciiDataToCurrentLine:(AsciiData *)asciiData {
    if (self.disableExecution) {
        DLog(@"appendAsciiDataToCurrentLine: disabled");
        return nil;
    }
    if (![_triggers count] && !_expect.expectations.count) {
        DLog(@"appendAsciiDataToCurrentLine: no triggers or expectations");
        return nil;
    }
    NSString *string = [[NSString alloc] initWithBytes:asciiData->buffer
                                                length:asciiData->length
                                              encoding:NSASCIIStringEncoding];
    [self appendStringToTriggerLine:string];
    return string;
}

- (void)forceCheck {
    if (self.disableExecution) {
        return;
    }
    _lastPartialLineTriggerCheck = 0;
    [self clearTriggerLine];
}

- (NSIndexSet *)enabledTriggerIndexes {
    return [_triggers it_indexSetWithObjectsPassingTest:^BOOL(Trigger *trigger) {
        return !trigger.disabled;
    }];
}

- (BOOL)havePromptDetectingTrigger {
    return [_triggers anyWithBlock:^BOOL(Trigger *trigger) {
        return trigger.detectsPrompt;
    }];
}

@end
