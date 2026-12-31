//
//  MultiServerJobManagerKillTests.m
//  ModernTests
//
//  When iTerm2 quits it kills the server of each session whose closing could still be undone. The server's pid
//  belongs to the connection, which forgets it on its own queue as soon as the server hangs up, for example
//  because of the kill for the session before. These tests give a job manager a connection whose pid changes
//  between one read and the next. The processes that get killed belong to the test.
//

#import <XCTest/XCTest.h>

#import <signal.h>
#import <spawn.h>
#import <sys/wait.h>

#import "iTermMultiServerJobManager.h"
#import "iTermThreadSafety.h"

NS_ASSUME_NONNULL_BEGIN

// Stands in for an iTermMultiServerConnection. Each read of `pid` returns the next of `pids`, and then 0 like a
// connection that was lost.
@interface MultiServerJobManagerKillTestsConnection : NSObject
@property (nonatomic, readonly) pid_t pid;
@property (atomic, readonly) NSUInteger numberOfReads;
- (instancetype)initWithPIDs:(NSArray<NSNumber *> *)pids NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface MultiServerJobManagerKillTestsConnection ()
@property (atomic, readwrite) NSUInteger numberOfReads;
@end

@implementation MultiServerJobManagerKillTestsConnection {
    NSArray<NSNumber *> *_pids;
}

- (instancetype)initWithPIDs:(NSArray<NSNumber *> *)pids {
    self = [super init];
    if (self) {
        _pids = [pids copy];
    }
    return self;
}

- (pid_t)pid {
    const NSUInteger i = self.numberOfReads;
    self.numberOfReads = i + 1;
    return i < _pids.count ? _pids[i].intValue : 0;
}

@end

@interface MultiServerJobManagerKillTests : XCTestCase
@end

@implementation MultiServerJobManagerKillTests {
    // Killed and waited on by -tearDown.
    NSMutableArray<NSNumber *> *_pids;
}

- (void)setUp {
    [super setUp];
    self.continueAfterFailure = NO;
    _pids = [NSMutableArray array];
}

- (void)tearDown {
    for (NSNumber *pid in _pids) {
        kill(pid.intValue, SIGKILL);
        waitpid(pid.intValue, NULL, 0);
    }
    [super tearDown];
}

- (pid_t)spawnProcess {
    char *const argv[] = { "/bin/sleep", "3600", NULL };
    char *const environment[] = { NULL };
    pid_t pid = -1;
    XCTAssertEqual(posix_spawn(&pid, argv[0], NULL, NULL, argv, environment), 0);
    XCTAssertGreaterThan(pid, 0);
    [_pids addObject:@(pid)];
    return pid;
}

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

// The pid that was checked has to be the one that gets the signal. If the connection is lost in between, a second
// read gives 0, and kill(0, SIGKILL) kills every process in iTerm2's own process group. Here the second read gives
// another process of the test instead, so that a failure doesn't kill the test.
- (void)testServerPIDIsReadOnce {
    const pid_t server = [self spawnProcess];
    const pid_t bystander = [self spawnProcess];
    MultiServerJobManagerKillTestsConnection *connection =
    [[MultiServerJobManagerKillTestsConnection alloc] initWithPIDs:@[ @(server), @(bystander) ]];

    [[self jobManagerWithConnection:connection] killWithMode:iTermJobManagerKillingModeForceUnrestorable];

    XCTAssertEqual(connection.numberOfReads, 1);
    int status = 0;
    XCTAssertEqual(waitpid(server, &status, 0), server);
    [_pids removeObject:@(server)];
    XCTAssertTrue(WIFSIGNALED(status));
    XCTAssertEqual(WTERMSIG(status), SIGKILL);
    XCTAssertEqual(waitpid(bystander, NULL, WNOHANG), 0);
}

// A connection that was already lost has no server to kill.
- (void)testLostConnectionKillsNothing {
    MultiServerJobManagerKillTestsConnection *connection =
    [[MultiServerJobManagerKillTestsConnection alloc] initWithPIDs:@[]];

    [[self jobManagerWithConnection:connection] killWithMode:iTermJobManagerKillingModeForceUnrestorable];

    XCTAssertEqual(connection.numberOfReads, 1);
}

@end

NS_ASSUME_NONNULL_END
