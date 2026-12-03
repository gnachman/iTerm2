//
//  AlertTriggerDisableRaceTests.m
//  ModernTests
//
//  A Show Alert trigger matches text on the session's mutation queue, and the
//  alert's Disable This Alert button sets the trigger's disabled flag on the
//  main thread. This test makes the two happen on two threads with nothing
//  ordering them for the thread sanitizer: the main thread waits for the
//  match by spinning on a relaxed atomic, which the thread sanitizer does not
//  count as synchronization. Under the thread sanitizer it reports a data race
//  if the flag is a plain variable. Without the sanitizer it checks only that
//  disabling still stops later alerts.
//

#import <XCTest/XCTest.h>
#import <stdatomic.h>

#import "AlertTrigger.h"
#import "ScreenChar.h"

@interface AlertTrigger (AlertTriggerDisableRaceTests)
- (void)showAlertWithMessage:(NSString *)message inSession:(id<iTermTriggerSession>)aSession;
@end

// Answers the few messages a Show Alert trigger sends while it matches and
// shows an alert. It keeps the alert's disable block and counts the callbacks
// the trigger schedules, but never runs them.
@interface AlertTriggerRaceTestSession : NSObject<iTermTriggerScopeProvider, iTermTriggerCallbackScheduler>
@property (nonatomic, copy) void (^disable)(void);
@property (nonatomic) NSInteger scheduledCallbacks;
@end

@implementation AlertTriggerRaceTestSession

- (id<iTermTriggerScopeProvider>)triggerSessionVariableScopeProvider:(Trigger *)trigger {
    return self;
}

- (void)triggerSession:(Trigger *)trigger
  showAlertWithMessage:(NSString *)message
             rateLimit:(iTermRateLimitedUpdate *)rateLimit
               disable:(void (^)(void))disable {
    self.disable = disable;
}

- (void)performBlockWithScope:(void (^)(iTermVariableScope * _Nullable, id<iTermObject> _Nullable))block {
    block(nil, nil);
}

- (id<iTermTriggerCallbackScheduler>)triggerCallbackScheduler {
    return self;
}

- (void)scheduleTriggerCallback:(void (^)(void))block {
    self.scheduledCallbacks += 1;
}

@end

@interface AlertTriggerDisableRaceTests : XCTestCase
@end

@implementation AlertTriggerDisableRaceTests

- (BOOL)performTrigger:(AlertTrigger *)trigger session:(AlertTriggerRaceTestSession *)session {
    NSRange range = NSMakeRange(0, 5);
    BOOL stop = NO;
    return [trigger performActionWithCapturedStrings:@[ @"match" ]
                                      capturedRanges:&range
                                           inSession:(id<iTermTriggerSession>)session
                                            onString:[iTermStringLine stringLineWithString:@"match"]
                                atAbsoluteLineNumber:0
                                    useInterpolation:NO
                                                stop:&stop];
}

- (void)testDisablingOnTheMainThreadWhileMatchingOnAnotherThread {
    AlertTrigger *trigger = [[AlertTrigger alloc] init];
    trigger.param = @"Found it";
    AlertTriggerRaceTestSession *session = [[AlertTriggerRaceTestSession alloc] init];
    [trigger showAlertWithMessage:@"Found it" inSession:(id<iTermTriggerSession>)session];
    void (^disable)(void) = session.disable;
    XCTAssertNotNil(disable);

    // Set by the background block after it has matched. Read and written
    // only with relaxed ordering, so that it does not order the match before
    // the disable for the thread sanitizer.
    atomic_bool *matched = calloc(1, sizeof(atomic_bool));
    atomic_init(matched, false);
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    __block BOOL result = NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        result = [self performTrigger:trigger session:session];
        atomic_store_explicit(matched, true, memory_order_relaxed);
        dispatch_semaphore_signal(finished);
    });

    // Wait for the match, bounded generously so that a stuck queue fails the
    // test instead of hanging it.
    const uint64_t deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 60 * NSEC_PER_SEC;
    while (!atomic_load_explicit(matched, memory_order_relaxed)) {
        if (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) > deadline) {
            break;
        }
    }
    XCTAssertTrue(atomic_load_explicit(matched, memory_order_relaxed), @"The background match did not finish");
    disable();

    // The semaphore orders everything the background block did before the
    // reads below.
    const long waitResult = dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC));
    XCTAssertEqual(waitResult, 0);
    if (waitResult != 0) {
        // The background block may still use the flag, so it is not freed.
        return;
    }
    free(matched);
    XCTAssertTrue(result);
    XCTAssertEqual(session.scheduledCallbacks, 1, @"The match before disabling schedules the alert");

    XCTAssertTrue([self performTrigger:trigger session:session]);
    XCTAssertEqual(session.scheduledCallbacks, 1, @"A match after disabling schedules nothing");
}

@end
