//
//  SlowOperationGatewayReadyRaceTests.m
//  ModernTests
//
//  The gateway's `ready` flag is written on one thread and read on another: the XPC handshake's
//  reply sets it on a queue of the connection, and request methods read it on whatever thread
//  calls them. This test makes the same cross-thread write and read, so that a thread-sanitized
//  run reports a data race if the property's accessors are plain loads and stores. In a run
//  without the thread sanitizer the test only checks that the value written is the value read.
//
//  The test is written in Objective-C because it needs relaxed atomic operations, and Swift has
//  none at the macOS 13 deployment target (the Synchronization module's Atomic needs macOS 15).
//

#import <XCTest/XCTest.h>
#include <stdatomic.h>

#import "iTermSlowOperationGateway.h"

@interface SlowOperationGatewayReadyRaceTests : XCTestCase
@end

@implementation SlowOperationGatewayReadyRaceTests

// The thread sanitizer reports a race between two accesses only when nothing it can see orders
// one before the other. Any lock that the writer releases and the reader later acquires is such
// an ordering, so the reader must take no lock between the write and its read. Three things
// ensure that:
//
// - The two threads signal each other only with relaxed atomic loads and stores, which order
//   nothing for the sanitizer. The release and acquire fences give the real ordering on the
//   hardware, so the value read is always the value written, but the sanitizer does not model
//   fences.
// - The writer waits until the reader is running before it writes. Otherwise the reader's thread
//   could start after the write, and starting a thread takes locks the writer's thread has used.
// - Both threads call the accessors through implementations looked up on the main thread before
//   either thread starts. A message send that misses the method cache takes the Objective-C
//   runtime's lock, and the writer's thread may have released that same lock after the write.
- (void)testReadyWrittenOnOneThreadAndReadOnAnother {
    iTermSlowOperationGateway *gateway =
        [[iTermSlowOperationGateway alloc] initForTestingWithRecentBranchFetchCallbacks:[NSMutableArray array]];

    // `setReady:` is private to the class, so the test looks up the setter by name.
    SEL getterSelector = @selector(ready);
    SEL setterSelector = NSSelectorFromString(@"setReady:");
    if (![gateway respondsToSelector:setterSelector]) {
        XCTFail(@"iTermSlowOperationGateway has no setReady: method");
        return;
    }
    BOOL (*getter)(id, SEL) =
        (BOOL (*)(id, SEL))[iTermSlowOperationGateway instanceMethodForSelector:getterSelector];
    void (*setter)(id, SEL, BOOL) =
        (void (*)(id, SEL, BOOL))[iTermSlowOperationGateway instanceMethodForSelector:setterSelector];

    __block atomic_bool readerRunning = false;
    __block atomic_bool written = false;
    __block BOOL valueRead = NO;
    XCTestExpectation *readDone = [self expectationWithDescription:@"ready was read"];

    NSThread *reader = [[NSThread alloc] initWithBlock:^{
        atomic_store_explicit(&readerRunning, true, memory_order_relaxed);
        while (!atomic_load_explicit(&written, memory_order_relaxed)) {
        }
        atomic_thread_fence(memory_order_acquire);
        valueRead = getter(gateway, getterSelector);
        [readDone fulfill];
    }];
    NSThread *writer = [[NSThread alloc] initWithBlock:^{
        while (!atomic_load_explicit(&readerRunning, memory_order_relaxed)) {
        }
        setter(gateway, setterSelector, YES);
        atomic_thread_fence(memory_order_release);
        atomic_store_explicit(&written, true, memory_order_relaxed);
    }];
    [reader start];
    [writer start];

    [self waitForExpectations:@[ readDone ] timeout:60];
    XCTAssertTrue(valueRead);
}

@end
