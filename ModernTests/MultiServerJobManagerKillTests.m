//
//  MultiServerJobManagerKillTests.m
//  ModernTests
//
//  When iTerm2 quits it kills the job of each session whose closing could still be undone. Such a job shares its
//  server with other sessions' jobs, which have to go on if iTerm2 is set to leave jobs running, or is quitting to
//  install an update. These tests use a real server with real jobs, in a temporary folder.
//

#import <XCTest/XCTest.h>

#import <signal.h>

#import "MultiServerTestHarness.h"
#import "iTermMultiServerJobManager.h"
#import "iTermThreadSafety.h"

NS_ASSUME_NONNULL_BEGIN

// Stands in for an iTermFileDescriptorMultiClientChild.
@interface MultiServerJobManagerKillTestsChild : NSObject
@property (nonatomic) pid_t pid;
@end

@implementation MultiServerJobManagerKillTestsChild
@end

// Stands in for an iTermMultiServerConnection, which would use iTerm2's own servers. Passes on the signals it is
// asked to send to its server, and records them.
@interface MultiServerJobManagerKillTestsConnection : NSObject
@property (nonatomic, readonly) NSArray<NSNumber *> *signalsSentToServer;
- (instancetype)initWithServer:(MultiServerTestServer *)server NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (void)sendSignalToServer:(int)signo;
@end

@implementation MultiServerJobManagerKillTestsConnection {
    MultiServerTestServer *_server;
    NSMutableArray<NSNumber *> *_signalsSentToServer;
}

- (instancetype)initWithServer:(MultiServerTestServer *)server {
    self = [super init];
    if (self) {
        _server = server;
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
    kill(_server.pid, signo);
}

- (void)waitForChild:(MultiServerJobManagerKillTestsChild *)child
  removePreemptively:(BOOL)removePreemptively
            callback:(id)callback {
    iTermMultiServerClientOriginatedMessage request = {
        .type = iTermMultiServerRPCTypeWait,
        .payload = { .wait = { .pid = child.pid, .removePreemptively = removePreemptively } }
    };
    if (![_server.initialConnection send:&request]) {
        return;
    }
    // The server may report that the child terminated first.
    __block BOOL done = NO;
    while (!done && [_server.initialConnection receive:^(iTermMultiServerServerOriginatedMessage *message) {
        done = (message->type == iTermMultiServerRPCTypeWait);
    }]) {}
}

@end

@interface MultiServerJobManagerKillTests : XCTestCase
@end

@implementation MultiServerJobManagerKillTests {
    NSString *_directory;
    MultiServerTestServer *_server;
}

- (void)setUp {
    [super setUp];
    self.continueAfterFailure = NO;
    _directory = [MultiServerTestServer makeTemporaryDirectory];
    XCTAssertNotNil(_directory);
    NSString *executable = [MultiServerTestServer builtExecutable];
    XCTAssertNotNil(executable);
    _server = [MultiServerTestServer launchExecutable:executable
                                          inDirectory:_directory
                                            softLimit:256
                                            usesSpawn:NO];
    XCTAssertNotNil(_server);
    XCTAssertTrue([_server.initialConnection handshakeWithMaximumProtocolVersion:iTermMultiServerProtocolVersion2]);
}

- (void)tearDown {
    [_server kill];
    _server = nil;
    if (_directory) {
        [[NSFileManager defaultManager] removeItemAtPath:_directory error:nil];
    }
    [super tearDown];
}

- (iTermMultiServerJobManager *)jobManagerWithConnection:(MultiServerJobManagerKillTestsConnection *)connection
                                                   child:(nullable MultiServerJobManagerKillTestsChild *)child {
    dispatch_queue_t queue = dispatch_queue_create("com.iterm2.multi-server-job-manager-kill-tests",
                                                   DISPATCH_QUEUE_SERIAL);
    iTermMultiServerJobManager *jobManager = [[iTermMultiServerJobManager alloc] initWithQueue:queue];
    XCTAssertNotNil(jobManager);
    // The connection and the child are private.
    iTermThread *thread = [jobManager valueForKey:@"thread"];
    [thread dispatchSync:^(id _Nullable state) {
        [state setValue:connection forKey:@"conn"];
        [state setValue:child forKey:@"child"];
    }];
    return jobManager;
}

// Does what -[iTermController killRestorableSessions] does to a session.
- (void)killUnrestorably:(pid_t)pid {
    MultiServerJobManagerKillTestsChild *child = [[MultiServerJobManagerKillTestsChild alloc] init];
    child.pid = pid;
    MultiServerJobManagerKillTestsConnection *connection =
    [[MultiServerJobManagerKillTestsConnection alloc] initWithServer:_server];
    [[self jobManagerWithConnection:connection child:child]
     killWithMode:iTermJobManagerKillingModeForceUnrestorable];
}

// Every kill ends only the session's own job and leaves the server alone.
- (void)testKillsLeaveTheServerAlone {
    MultiServerJobManagerKillTestsConnection *connection =
    [[MultiServerJobManagerKillTestsConnection alloc] initWithServer:_server];
    iTermMultiServerJobManager *jobManager = [self jobManagerWithConnection:connection child:nil];

    [jobManager killWithMode:iTermJobManagerKillingModeRegular];
    [jobManager killWithMode:iTermJobManagerKillingModeForce];
    [jobManager killWithMode:iTermJobManagerKillingModeForceUnrestorable];

    XCTAssertEqualObjects(connection.signalsSentToServer, @[]);
}

- (void)testKillingAClosedSessionsJobLeavesTheOthersRunning {
    pid_t closedPID = 0;
    pid_t otherPID = 0;
    // This closes the ttys, as iTerm2 does by exiting.
    @autoreleasepool {
        MultiServerTestChild *closed = [_server.initialConnection launch:@[ @"/bin/cat" ]];
        MultiServerTestChild *other = [_server.initialConnection launch:@[ @"/bin/cat" ]];
        XCTAssertTrue([closed echoes]);
        XCTAssertTrue([other echoes]);
        closedPID = closed.pid;
        otherPID = other.pid;

        [self killUnrestorably:closedPID];
        XCTAssertTrue([MultiServerTestServer waitForProcessesToExit:@[ @(closedPID) ]]);
        [_server.initialConnection disconnect];
    }

    // The next launch. It must not hear of the closed session's job, or it would open a window for it.
    MultiServerTestConnection *connection = [MultiServerTestConnection connectionToSocketAtPath:_server.socketPath];
    XCTAssertNotNil(connection);
    XCTAssertTrue([connection handshakeWithMaximumProtocolVersion:iTermMultiServerProtocolVersion2]);
    XCTAssertEqual(connection.children.count, 1);
    XCTAssertEqual(connection.children.firstObject.pid, otherPID);
    XCTAssertTrue([connection.children.firstObject echoes]);
}

// With no other jobs, nothing keeps the server running once iTerm2 has exited.
- (void)testServerExitsAfterItsOnlyJobIsKilled {
    @autoreleasepool {
        MultiServerTestChild *closed = [_server.initialConnection launch:@[ @"/bin/cat" ]];
        XCTAssertTrue([closed echoes]);
        [self killUnrestorably:closed.pid];
        [_server.initialConnection disconnect];
    }
    XCTAssertTrue([MultiServerTestServer waitForProcessesToExit:@[ @(_server.pid) ]]);
}

@end

NS_ASSUME_NONNULL_END
