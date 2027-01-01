//
//  MultiServerJobManagerKillTests.m
//  ModernTests
//
//  When iTerm2 quits it kills the server of each session whose closing could still be undone. The server's pid
//  can be freed by its exit at any moment, so the job manager must not read it and signal it itself: it asks the
//  connection, which checks and signals on the queue that reaps the server. MultiClientServerPIDTests covers
//  that side.
//

#import <XCTest/XCTest.h>

#import <signal.h>

#import "iTermMultiServerJobManager.h"
#import "iTermThreadSafety.h"

NS_ASSUME_NONNULL_BEGIN

// Stands in for an iTermMultiServerConnection and records the signals it is asked to send to its server.
@interface MultiServerJobManagerKillTestsConnection : NSObject
@property (nonatomic, readonly) NSArray<NSNumber *> *signalsSentToServer;
- (void)sendSignalToServer:(int)signo;
@end

@implementation MultiServerJobManagerKillTestsConnection {
    NSMutableArray<NSNumber *> *_signalsSentToServer;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _signalsSentToServer = [NSMutableArray array];
    }
    return self;
}

- (NSArray<NSNumber *> *)signalsSentToServer {
    @synchronized (self) {
        return [_signalsSentToServer copy];
    }
}

- (void)sendSignalToServer:(int)signo {
    @synchronized (self) {
        [_signalsSentToServer addObject:@(signo)];
    }
}

@end

@interface MultiServerJobManagerKillTests : XCTestCase
@end

@implementation MultiServerJobManagerKillTests

- (iTermMultiServerJobManager *)jobManagerWithConnection:(MultiServerJobManagerKillTestsConnection *)connection {
    dispatch_queue_t queue = dispatch_queue_create("com.iterm2.multi-server-job-manager-kill-tests",
                                                   DISPATCH_QUEUE_SERIAL);
    iTermMultiServerJobManager *jobManager = [[iTermMultiServerJobManager alloc] initWithQueue:queue];
    XCTAssertNotNil(jobManager);
    // The connection is private.
    iTermThread *thread = [jobManager valueForKey:@"thread"];
    [thread dispatchSync:^(id _Nullable state) {
        [state setValue:connection forKey:@"conn"];
    }];
    return jobManager;
}

// Quitting kills the server of a session that can't be restored. The connection decides whether there is still a
// server to signal.
- (void)testUnrestorableKillAsksTheConnectionToKillTheServer {
    MultiServerJobManagerKillTestsConnection *connection = [[MultiServerJobManagerKillTestsConnection alloc] init];

    [[self jobManagerWithConnection:connection] killWithMode:iTermJobManagerKillingModeForceUnrestorable];

    XCTAssertEqualObjects(connection.signalsSentToServer, @[ @(SIGKILL) ]);
}

// Other kills end only the session's own job and leave the server alone.
- (void)testOtherKillsLeaveTheServerAlone {
    MultiServerJobManagerKillTestsConnection *connection = [[MultiServerJobManagerKillTestsConnection alloc] init];
    iTermMultiServerJobManager *jobManager = [self jobManagerWithConnection:connection];

    [jobManager killWithMode:iTermJobManagerKillingModeRegular];
    [jobManager killWithMode:iTermJobManagerKillingModeForce];

    XCTAssertEqualObjects(connection.signalsSentToServer, @[]);
}

@end

NS_ASSUME_NONNULL_END
