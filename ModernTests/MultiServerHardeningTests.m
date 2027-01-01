//
//  MultiServerHardeningTests.m
//  ModernTests
//
//  If iTermServer exits, every session it runs ends. These check that it doesn't run out of file descriptors
//  and that a client can't make it exit.
//

#import <XCTest/XCTest.h>
#import <errno.h>
#import <fcntl.h>
#import <limits.h>
#import <poll.h>
#import <signal.h>
#import <sys/resource.h>
#import <sys/socket.h>
#import <sys/sysctl.h>
#import <sys/wait.h>
#import <time.h>
#import <unistd.h>

#import "MultiServerTestHarness.h"
#import "iTermFileDescriptorMultiClient+MRR.h"
#import "iTermFileDescriptorServerShared.h"
#import "iTermMultiServerConnection.h"

@interface iTermMultiServerConnection (PathTests)
+ (NSString *)pathForNumber:(int)number
applicationSupportDirectory:(nullable NSString *)appSupportPath
              homeDirectory:(NSString *)homedir
                  suiteName:(nullable NSString *)suiteName
         suiteDirectoryName:(nullable NSString *)suiteDirectoryName;
@end

// Whether it has terminated and is waiting for its parent to wait on it.
static BOOL IsZombie(pid_t pid) {
    int mib[] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, pid };
    struct kinfo_proc info;
    memset(&info, 0, sizeof(info));
    size_t size = sizeof(info);
    return (sysctl(mib, 4, &info, &size, NULL, 0) == 0 &&
            size == sizeof(info) &&
            info.kp_proc.p_stat == SZOMB);
}

enum {
    // What SelectInChild() returns when it has no count to return.
    kSelectDidNotReturn = -1,
    kSelectChildFailed = -2,
    // The most file descriptors it takes.
    kSelectMaxCount = 40,
    kSelectTimeoutMilliseconds = 10000
};

// Calls iTermSelect(), or iTermSelectForWriting() if `forWriting` is set, in a child process, because a call
// that never returns can't be stopped any other way: a thread would stay blocked in the test host. The child
// has a copy of every file descriptor, so the call sees what it would see here. Returns what the call returned
// and copies what it left in `results`. If the child takes too long this kills it and returns
// kSelectDidNotReturn. The child has been waited on by the time this returns.
static int SelectInChild(const int *fds, int count, int *results, int wantErrors, BOOL forWriting) {
    int pipeFDs[2];
    if (count < 1 || count > kSelectMaxCount || pipe(pipeFDs) != 0) {
        return kSelectChildFailed;
    }
    // The count, then the results.
    int message[1 + kSelectMaxCount];
    const size_t resultsSize = sizeof(int) * (size_t)count;
    const ssize_t messageSize = (ssize_t)(sizeof(int) + resultsSize);
    const pid_t pid = fork();
    if (pid == 0) {
        // The child has only this thread, so it must stay away from Objective-C and anything else that might
        // wait for a lock another thread held. These two functions don't allocate memory, and FDLog() is
        // fine: in a Development build (DEBUG=1) CDLogImpl() returns early for LOG_DEBUG, the only level
        // they log at unless poll() fails.
        int copiedFDs[kSelectMaxCount];
        memcpy(copiedFDs, fds, resultsSize);
        memcpy(message + 1, results, resultsSize);
        message[0] = (forWriting ?
                      iTermSelectForWriting(copiedFDs, count, message + 1, wantErrors) :
                      iTermSelect(copiedFDs, count, message + 1, wantErrors));
        _exit(write(pipeFDs[1], message, (size_t)messageSize) == messageSize ? 0 : 1);
    }
    close(pipeFDs[1]);
    if (pid < 0) {
        close(pipeFDs[0]);
        return kSelectChildFailed;
    }

    int n = kSelectChildFailed;
    struct pollfd pollFD = { .fd = pipeFDs[0], .events = POLLIN };
    // One deadline for the whole wait, so that being interrupted doesn't start the timeout over.
    const uint64_t deadline = (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) +
                               (uint64_t)kSelectTimeoutMilliseconds * NSEC_PER_MSEC);
    int rc;
    do {
        const uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
        if (now >= deadline) {
            rc = 0;
            break;
        }
        // Rounded up, so it waits for as long as any time is left.
        const uint64_t remainingMilliseconds = (deadline - now + NSEC_PER_MSEC - 1) / NSEC_PER_MSEC;
        rc = poll(&pollFD, 1, (int)remainingMilliseconds);
    } while (rc == -1 && errno == EINTR);
    // The child writes the message all at once, so there's nothing to read only if it died first.
    if (rc == 1 && read(pipeFDs[0], message, (size_t)messageSize) == messageSize) {
        n = message[0];
        memcpy(results, message + 1, resultsSize);
    } else {
        if (rc == 0) {
            n = kSelectDidNotReturn;
        }
        kill(pid, SIGKILL);
    }
    close(pipeFDs[0]);
    pid_t waited;
    do {
        waited = waitpid(pid, NULL, 0);
    } while (waited == -1 && errno == EINTR);
    return waited == pid ? n : kSelectChildFailed;
}

// The number the next new descriptor would get, or -1 on failure. It doesn't allocate memory, so a child of
// a multithreaded process can call it.
static int LowestFreeFileDescriptor(void) {
    const int fd = open("/dev/null", O_RDONLY | O_CLOEXEC);
    if (fd >= 0) {
        close(fd);
    }
    return fd;
}

@interface MultiServerHardeningTests : XCTestCase
@end

@implementation MultiServerHardeningTests {
    NSString *_directory;
    MultiServerTestServer *_server;
    BOOL _serverStopped;
    // Closed by -tearDown.
    NSMutableIndexSet *_fileDescriptors;
    // Restored by -tearDown.
    BOOL _changedNofileLimit;
    struct rlimit _originalNofileLimit;
}

- (void)setUp {
    [super setUp];
    self.continueAfterFailure = NO;
    _fileDescriptors = [NSMutableIndexSet indexSet];
    _directory = [MultiServerTestServer makeTemporaryDirectory];
    XCTAssertNotNil(_directory);
}

- (void)tearDown {
    if (_serverStopped && [_server isRunning]) {
        kill(_server.pid, SIGCONT);
    }
    [_server kill];
    _server = nil;
    [_fileDescriptors enumerateIndexesUsingBlock:^(NSUInteger fd, BOOL *stop) {
        close((int)fd);
    }];
    const int restoreRC = _changedNofileLimit ? setrlimit(RLIMIT_NOFILE, &_originalNofileLimit) : 0;
    if (_directory) {
        [[NSFileManager defaultManager] removeItemAtPath:_directory error:nil];
    }
    XCTAssertEqual(restoreRC, 0);
    [super tearDown];
}

// Returns `fd`, which -tearDown closes unless the test closes it first with -closeNow:.
- (int)closeAtTearDown:(int)fd {
    if (fd >= 0) {
        [_fileDescriptors addIndex:(NSUInteger)fd];
    }
    return fd;
}

- (void)closeNow:(int)fd {
    [_fileDescriptors removeIndex:(NSUInteger)fd];
    close(fd);
}

- (BOOL)makePipe:(int *)fds {
    if (pipe(fds) != 0) {
        return NO;
    }
    [self closeAtTearDown:fds[0]];
    [self closeAtTearDown:fds[1]];
    return YES;
}

// Until -continueServer, the server can't do anything, so a test can set up what it would otherwise have to
// race against. -tearDown continues it if the test doesn't get that far.
- (void)stopServer {
    _serverStopped = YES;
    XCTAssertEqual(kill(_server.pid, SIGSTOP), 0);
}

- (void)continueServer {
    XCTAssertEqual(kill(_server.pid, SIGCONT), 0);
    _serverStopped = NO;
}

- (void)launchServerWithSoftLimit:(int)softLimit usesSpawn:(BOOL)usesSpawn {
    NSString *executable = [MultiServerTestServer builtExecutable];
    XCTAssertNotNil(executable);
    _server = [MultiServerTestServer launchExecutable:executable
                                          inDirectory:_directory
                                            softLimit:softLimit
                                            usesSpawn:usesSpawn];
    XCTAssertNotNil(_server);
    XCTAssertTrue([_server.initialConnection handshakeWithMaximumProtocolVersion:iTermMultiServerProtocolVersion2]);
    XCTAssertEqual(_server.initialConnection.serverPID, _server.pid);
}

- (MultiServerTestConnection *)reconnect {
    MultiServerTestConnection *connection = [MultiServerTestConnection connectionToSocketAtPath:_server.socketPath];
    XCTAssertNotNil(connection);
    XCTAssertTrue([connection handshakeWithMaximumProtocolVersion:iTermMultiServerProtocolVersion2]);
    return connection;
}

- (NSSet<NSNumber *> *)pidsOfChildren:(NSArray<MultiServerTestChild *> *)children {
    NSMutableSet<NSNumber *> *pids = [NSMutableSet set];
    for (MultiServerTestChild *child in children) {
        [pids addObject:@(child.pid)];
    }
    return pids;
}

#pragma mark - File descriptors

- (void)testNoReadFDLeakAcrossReconnectsAndNofileLimits {
    [self checkFileDescriptorsWithSpawn:NO];
}

- (void)testNoReadFDLeakAcrossReconnectsAndNofileLimitsWithSpawn {
    [self checkFileDescriptorsWithSpawn:YES];
}

- (void)checkFileDescriptorsWithSpawn:(BOOL)usesSpawn {
    // With such a low limit, the server needs a higher one after only a few children.
    const int softLimit = 16;
    [self launchServerWithSoftLimit:softLimit usesSpawn:usesSpawn];
    NSMutableArray<MultiServerTestChild *> *children = [NSMutableArray array];
    for (int i = 0; i < 12; i++) {
        MultiServerTestChild *child = [_server.initialConnection launch:@[ @"/bin/sh", @"-c", @"echo limit=$(ulimit -n).; exec /bin/cat" ]];
        XCTAssertNotNil(child, @"Child %d", i);
        // It has the limit that the server was started with.
        NSString *expected = [NSString stringWithFormat:@"limit=%d.", softLimit];
        XCTAssertNotNil([child readUntil:expected], @"Child %d", i);
        [children addObject:child];
    }
    const int count = [MultiServerTestServer numberOfFileDescriptorsInProcess:_server.pid];
    XCTAssertGreaterThan(count, softLimit);

    // The server had some over the children's limit by the time it launched the last ones. It must not have
    // passed them on, because a tty stays open until everyone who has it closes it.
    for (MultiServerTestChild *child in children) {
        XCTAssertTrue([child echoes]);
        XCTAssertEqual([MultiServerTestServer numberOfFileDescriptorsInProcess:child.pid], 3);
    }

    [_server.initialConnection disconnect];
    for (int i = 0; i < 35; i++) {
        MultiServerTestConnection *connection = [self reconnect];
        XCTAssertEqualObjects([self pidsOfChildren:connection.children], [self pidsOfChildren:children]);
        XCTAssertEqual([MultiServerTestServer numberOfFileDescriptorsInProcess:_server.pid], count, @"After reconnecting %d times", i + 1);
        [connection disconnect];
    }

    MultiServerTestConnection *connection = [self reconnect];
    XCTAssertTrue([_server isRunning]);
    XCTAssertEqual(connection.children.count, children.count);
    for (MultiServerTestChild *child in connection.children) {
        XCTAssertFalse(child.terminated);
        XCTAssertTrue([child echoes]);
    }
}

// A server whose limit is high enough already doesn't change it, and its children get the same one.
- (void)testChildrenGetALimitTheServerDidNotRaise {
    [self launchServerWithSoftLimit:OPEN_MAX usesSpawn:NO];
    MultiServerTestChild *child = [_server.initialConnection launch:@[ @"/bin/sh", @"-c", @"echo limit=$(ulimit -n).; exec /bin/cat" ]];
    XCTAssertNotNil(child);
    NSString *expected = [NSString stringWithFormat:@"limit=%d.", OPEN_MAX];
    XCTAssertNotNil([child readUntil:expected]);
    XCTAssertTrue([child echoes]);
}

#pragma mark - Clients that go away

- (void)testServerSurvivesAbruptClientDisconnectBeforeHandshake {
    [self launchServerWithSoftLimit:256 usesSpawn:NO];
    MultiServerTestChild *child = [_server.initialConnection launch:@[ @"/bin/cat" ]];
    XCTAssertNotNil(child);
    const int count = [MultiServerTestServer numberOfFileDescriptorsInProcess:_server.pid];

    // Every client is gone before the server can accept its connection and send it a pipe.
    [self stopServer];
    [_server.initialConnection disconnect];
    for (int i = 0; i < 5; i++) {
        const int fd = [MultiServerTestConnection connectToSocketAtPath:_server.socketPath];
        XCTAssertGreaterThanOrEqual(fd, 0, @"Connection %d", i);
        close(fd);
    }
    [self continueServer];

    // It accepts connections in order, so it's done with the others when it gets to this one.
    MultiServerTestConnection *connection = [self reconnect];
    XCTAssertTrue([_server isRunning]);
    XCTAssertEqual(connection.serverPID, _server.pid);
    XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:_server.socketPath]);
    XCTAssertEqualObjects([self pidsOfChildren:connection.children], [NSSet setWithObject:@(child.pid)]);
    XCTAssertFalse(connection.children.firstObject.terminated);
    XCTAssertTrue([connection.children.firstObject echoes]);
    XCTAssertEqual([MultiServerTestServer numberOfFileDescriptorsInProcess:_server.pid], count);
}

// Checked in the test process, because a new server hasn't been started yet and checking its descriptors
// would miss these leaks. The calls run in a child so that no other thread can open or close a descriptor
// meanwhile. A descriptor gets the lowest free number, so a leaked socket would change it.
- (void)testFailedBindReleasesTheSocket {
    NSString *path = [_directory stringByAppendingPathComponent:@"d/s"];
    const char *fileSystemPath = path.fileSystemRepresentation;
    const pid_t pid = fork();
    if (pid == 0) {
        // The child has only this thread, so it must stay away from Objective-C and anything else that might
        // wait for a lock another thread held. On failure the bind function only closes, logs with FDLog(),
        // which returns early unless debug logging is on, and restores the umask.
        const int before = LowestFreeFileDescriptor();
        int failures = 0;
        for (int i = 0; i < 16; i++) {
            if (iTermFileDescriptorServerSocketBindListen(fileSystemPath) == -1) {
                failures++;
            }
        }
        const int after = LowestFreeFileDescriptor();
        _exit(before >= 0 && after == before && failures == 16 ? 0 : 1);
    }
    XCTAssertGreaterThan(pid, 0);
    int status = 0;
    pid_t waited;
    do {
        waited = waitpid(pid, &status, 0);
    } while (waited == -1 && errno == EINTR);
    XCTAssertEqual(waited, pid);
    XCTAssertTrue(WIFEXITED(status));
    XCTAssertEqual(WEXITSTATUS(status), 0);
}

- (void)testFailedBindReleasesTheLock {
    // The parent directory exists, so the lock succeeds. A directory in the socket's place
    // then prevents the bind.
    NSString *path = [_directory stringByAppendingPathComponent:@"s"];
    XCTAssertTrue([[NSFileManager defaultManager] createDirectoryAtPath:path
                                           withIntermediateDirectories:NO
                                                            attributes:nil
                                                                 error:nil]);
    const iTermUnixDomainSocketConnectResult result = iTermCreateConnectedUnixDomainSocket(path, NO);
    XCTAssertFalse(result.ok);
    XCTAssertEqual(result.listenFD, -1);
    XCTAssertEqual(result.connectedFD, -1);
    XCTAssertEqual(result.acceptedFD, -1);
    XCTAssertEqual(result.readFD, -1);
    XCTAssertEqual(result.lockFD, -1);

    NSString *lockPath = [path stringByAppendingString:@".lock"];
    const int lock = [self closeAtTearDown:iTermAcquireAdvisoryLock(lockPath.fileSystemRepresentation)];
    XCTAssertGreaterThanOrEqual(lock, 0);
}

- (void)testRetryAfterAnotherOwnerReleasesTheSocketLock {
    NSString *path = [_directory stringByAppendingPathComponent:@"s"];
    NSString *lockPath = [path stringByAppendingString:@".lock"];
    const int lock = [self closeAtTearDown:iTermAcquireAdvisoryLock(lockPath.fileSystemRepresentation)];
    XCTAssertGreaterThanOrEqual(lock, 0);
    XCTAssertFalse(iTermCreateConnectedUnixDomainSocket(path, NO).ok);
    [self closeNow:lock];

    const iTermUnixDomainSocketConnectResult result = iTermCreateConnectedUnixDomainSocket(path, YES);
    XCTAssertTrue(result.ok);
    [self closeAtTearDown:result.lockFD];
    [self closeAtTearDown:result.connectedFD];
    [self closeAtTearDown:result.acceptedFD];
    XCTAssertEqual(result.listenFD, -1);
    XCTAssertEqual(result.readFD, result.connectedFD);
    XCTAssertEqual(write(result.acceptedFD, "x", 1), 1);
    char byte = 0;
    XCTAssertEqual(recv(result.readFD, &byte, 1, MSG_DONTWAIT), 1);
    XCTAssertEqual(byte, 'x');
}

// A connection waits to be accepted even after its client hangs up. While the queue is full, connect() fails,
// so iTerm2 couldn't attach.
- (void)testListenQueueHoldsSeveralConnections {
    NSString *path = [_directory stringByAppendingPathComponent:@"q"];
    // Nothing accepts these connections.
    const int listenFD = [self closeAtTearDown:iTermFileDescriptorServerSocketBindListen(path.fileSystemRepresentation)];
    XCTAssertGreaterThanOrEqual(listenFD, 0);
    for (int i = 0; i < 5; i++) {
        const int fd = [MultiServerTestConnection connectToSocketAtPath:path];
        XCTAssertGreaterThanOrEqual(fd, 0, @"Connection %d", i);
        close(fd);
    }
}

// A client can also go away in the middle of a request, or before reading the response.
- (void)testServerSurvivesClientDisconnectDuringRequestOrResponse {
    [self launchServerWithSoftLimit:256 usesSpawn:NO];
    MultiServerTestChild *child = [_server.initialConnection launch:@[ @"/bin/cat" ]];
    XCTAssertNotNil(child);
    const int count = [MultiServerTestServer numberOfFileDescriptorsInProcess:_server.pid];
    [_server.initialConnection disconnect];

    iTermMultiServerClientOriginatedMessage handshake = {
        .type = iTermMultiServerRPCTypeHandshake,
        .payload = { .handshake = { .maximumProtocolVersion = iTermMultiServerProtocolVersion2 } }
    };
    for (int i = 0; i < 5; i++) {
        MultiServerTestConnection *connection = [MultiServerTestConnection connectionToSocketAtPath:_server.socketPath];
        XCTAssertNotNil(connection);
        XCTAssertTrue([connection send:&handshake]);
        [connection disconnect];

        connection = [MultiServerTestConnection connectionToSocketAtPath:_server.socketPath];
        XCTAssertNotNil(connection);
        // A request begins with its length, which takes 8 bytes.
        XCTAssertEqual(write(connection.writeFD, "\1\0\0\0", 4), 4);
        [connection disconnect];
    }

    MultiServerTestConnection *connection = [self reconnect];
    XCTAssertTrue([_server isRunning]);
    XCTAssertEqualObjects([self pidsOfChildren:connection.children], [NSSet setWithObject:@(child.pid)]);
    XCTAssertTrue([connection.children.firstObject echoes]);
    XCTAssertEqual([MultiServerTestServer numberOfFileDescriptorsInProcess:_server.pid], count);
}

// There's no reason for it to go on without a client or children.
- (void)testServerExitsWithoutClientOrChildren {
    [self launchServerWithSoftLimit:256 usesSpawn:NO];
    [_server.initialConnection disconnect];
    XCTAssertTrue([MultiServerTestServer waitForProcessesToExit:@[ @(_server.pid) ]]);
    XCTAssertFalse([_server isRunning]);
    XCTAssertFalse([[NSFileManager defaultManager] fileExistsAtPath:_server.socketPath]);
}

#pragma mark - Termination

// One SIGCHLD can stand for any number of children.
- (void)testEveryTerminationIsReportedWithItsStatus {
    [self launchServerWithSoftLimit:256 usesSpawn:NO];
    MultiServerTestConnection *connection = _server.initialConnection;
    NSMutableArray<MultiServerTestChild *> *children = [NSMutableArray array];
    for (int i = 0; i < 40; i++) {
        MultiServerTestChild *child = [connection launch:@[ @"/bin/cat" ]];
        XCTAssertNotNil(child, @"Child %d", i);
        // Wait for it to be exec'ed, so that it doesn't have a signal handler.
        XCTAssertTrue([child echoes]);
        [children addObject:child];
    }
    NSArray<MultiServerTestChild *> *victims = [children subarrayWithRange:NSMakeRange(0, 30)];
    NSArray<MultiServerTestChild *> *survivors = [children subarrayWithRange:NSMakeRange(30, 10)];
    // The server can't wait on any of them until they have all terminated. Then it gets one SIGCHLD.
    [self stopServer];
    for (NSUInteger i = 0; i < victims.count; i++) {
        XCTAssertEqual(kill(victims[i].pid, i % 2 ? SIGKILL : SIGTERM), 0);
    }
    XCTAssertTrue([MultiServerTestServer waitForProcessesToExit:[self pidsOfChildren:victims].allObjects]);
    for (MultiServerTestChild *victim in victims) {
        // The server is stopped, so it can't have waited on it.
        XCTAssertTrue(IsZombie(victim.pid));
    }
    [self continueServer];
    XCTAssertEqualObjects([connection readTerminations:victims.count], [self pidsOfChildren:victims]);
    for (NSUInteger i = 0; i < victims.count; i++) {
        NSNumber *number = [connection waitForPID:victims[i].pid];
        XCTAssertNotNil(number);
        const int status = number.intValue;
        XCTAssertTrue(WIFSIGNALED(status));
        XCTAssertEqual(WTERMSIG(status), i % 2 ? SIGKILL : SIGTERM);
        // The server has forgotten about it now.
        XCTAssertNil([connection waitForPID:victims[i].pid]);
    }
    [connection disconnect];

    connection = [self reconnect];
    XCTAssertEqualObjects([self pidsOfChildren:connection.children], [self pidsOfChildren:survivors]);
    for (MultiServerTestChild *child in connection.children) {
        XCTAssertTrue([child echoes]);
    }
    XCTAssertTrue([[connection launch:@[ @"/bin/cat" ]] echoes]);
}

- (void)testTerminationWithoutAClientIsReportedLater {
    [self launchServerWithSoftLimit:256 usesSpawn:NO];
    MultiServerTestChild *child = [_server.initialConnection launch:@[ @"/bin/sh", @"-c", @"read line; exit 7" ]];
    MultiServerTestChild *other = [_server.initialConnection launch:@[ @"/bin/cat" ]];
    XCTAssertNotNil(child);
    XCTAssertNotNil(other);
    [_server.initialConnection disconnect];
    XCTAssertTrue([child write:@"\n"]);
    // It can't finish exiting until its output has been read.
    XCTAssertNotNil([child readUntil:@"\n"]);
    // Nothing reports when the server has waited on it, so this has to poll.
    XCTAssertTrue([MultiServerTestServer waitUntil:^BOOL{
        return ![child exists];
    }]);

    MultiServerTestConnection *connection = [self reconnect];
    XCTAssertEqual(connection.children.count, (NSUInteger)2);
    for (MultiServerTestChild *reported in connection.children) {
        XCTAssertEqual(reported.terminated, reported.pid == child.pid);
    }
    NSNumber *number = [connection waitForPID:child.pid];
    XCTAssertNotNil(number);
    const int status = number.intValue;
    XCTAssertTrue(WIFEXITED(status));
    XCTAssertEqual(WEXITSTATUS(status), 7);
}

#pragma mark - Functions shared with the client

// Calls iTermSelect(), or iTermSelectForWriting() if `forWriting` is set, and fails the test if it doesn't
// return.
- (int)selectFileDescriptors:(const int *)fds
                       count:(int)count
                     results:(int *)results
                  wantErrors:(int)wantErrors
                  forWriting:(BOOL)forWriting {
    const int n = SelectInChild(fds, count, results, wantErrors, forWriting);
    const char *name = forWriting ? "iTermSelectForWriting" : "iTermSelect";
    XCTAssertNotEqual(n, kSelectDidNotReturn, @"%s didn't return", name);
    XCTAssertNotEqual(n, kSelectChildFailed, @"Couldn't call %s in a child process", name);
    return n;
}

- (void)assertIsReadable:(int)fd {
    for (int wantErrors = 0; wantErrors < 2; wantErrors++) {
        int result = -1;
        XCTAssertEqual([self selectFileDescriptors:&fd count:1 results:&result wantErrors:wantErrors forWriting:NO], 1);
        XCTAssertEqual(result, 1);
    }
}

- (void)assertIsWritable:(int)fd {
    for (int wantErrors = 0; wantErrors < 2; wantErrors++) {
        int result = -1;
        XCTAssertEqual([self selectFileDescriptors:&fd count:1 results:&result wantErrors:wantErrors forWriting:YES], 1);
        XCTAssertEqual(result, 1);
    }
}

- (void)testPollSelectHelperAndWriteErrorOut {
    int ready[2];
    int idle[2];
    XCTAssertTrue([self makePipe:ready]);
    XCTAssertTrue([self makePipe:idle]);
    [self assertIsWritable:ready[1]];
    XCTAssertEqual(write(ready[1], "x", 1), 1);
    [self assertIsReadable:ready[0]];

    // Only those that are ready count, and negative ones never are.
    int several[] = { idle[0], -1, ready[0] };
    int results[] = { -1, -1, -1 };
    XCTAssertEqual([self selectFileDescriptors:several count:3 results:results wantErrors:1 forWriting:NO], 1);
    XCTAssertEqual(results[0], 0);
    XCTAssertEqual(results[1], 0);
    XCTAssertEqual(results[2], 1);
    int negative = -1;
    int result = -1;
    XCTAssertEqual([self selectFileDescriptors:&negative count:1 results:&result wantErrors:1 forWriting:NO], 0);
    XCTAssertEqual(result, 0);
    result = -1;
    XCTAssertEqual([self selectFileDescriptors:&negative count:1 results:&result wantErrors:1 forWriting:YES], 0);
    XCTAssertEqual(result, 0);

    // Many at once.
    int many[40];
    int manyResults[40];
    for (int i = 0; i < 40; i++) {
        many[i] = [self closeAtTearDown:dup((i % 3 == 0) ? ready[0] : idle[0])];
        XCTAssertGreaterThanOrEqual(many[i], 0);
        manyResults[i] = -1;
    }
    XCTAssertEqual([self selectFileDescriptors:many count:40 results:manyResults wantErrors:1 forWriting:NO], 14);
    for (int i = 0; i < 40; i++) {
        XCTAssertEqual(manyResults[i], i % 3 == 0);
        [self closeNow:many[i]];
    }

    // Neither reading nor writing blocks once the other end is closed.
    [self closeNow:ready[1]];
    [self assertIsReadable:ready[0]];
    [self closeNow:ready[0]];
    [self closeNow:idle[0]];
    [self assertIsWritable:idle[1]];
    [self closeNow:idle[1]];
    int sockets[2];
    XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, sockets), 0);
    [self closeAtTearDown:sockets[0]];
    close(sockets[1]);
    [self assertIsReadable:sockets[0]];
    [self assertIsWritable:sockets[0]];

    // This one isn't open, which is an error. Nothing can open it, since it's at the limit.
    const int closed = getdtablesize();
    errno = 0;
    const int flags = fcntl(closed, F_GETFD);
    const int fcntlError = errno;
    XCTAssertEqual(flags, -1);
    XCTAssertEqual(fcntlError, EBADF);
    result = -1;
    XCTAssertEqual([self selectFileDescriptors:&closed count:1 results:&result wantErrors:1 forWriting:NO], 1);
    XCTAssertEqual(result, 1);
    // Without wantErrors it doesn't count, and the call still returns.
    result = -1;
    XCTAssertEqual([self selectFileDescriptors:&closed count:1 results:&result wantErrors:0 forWriting:NO], 0);
    XCTAssertEqual(result, 0);

    char byte = 'x';
    int error = 0;
    XCTAssertEqual(iTermFileDescriptorServerWriteLengthAndBuffer(closed, &byte, 1, &error), -1);
    XCTAssertEqual(error, EBADF);
    error = 0;
    XCTAssertEqual(iTermFileDescriptorServerWriteLengthAndBufferAndFileDescriptor(closed, &byte, 1, sockets[0], &error), -1);
    XCTAssertEqual(error, EBADF);
    XCTAssertEqual(iTermFileDescriptorServerWriteLengthAndBuffer(closed, &byte, 1, NULL), -1);
}

// This is more than select() can do.
- (void)testSelectHelperHandlesHighFileDescriptors {
    struct rlimit original;
    XCTAssertEqual(getrlimit(RLIMIT_NOFILE, &original), 0);
    struct rlimit raised = original;
    raised.rlim_cur = MAX(original.rlim_cur, (rlim_t)FD_SETSIZE + 200);
    _originalNofileLimit = original;
    _changedNofileLimit = YES;
    XCTAssertEqual(setrlimit(RLIMIT_NOFILE, &raised), 0);

    int fds[2];
    XCTAssertTrue([self makePipe:fds]);
    const int high = [self closeAtTearDown:fcntl(fds[0], F_DUPFD_CLOEXEC, FD_SETSIZE + 100)];
    XCTAssertGreaterThanOrEqual(high, FD_SETSIZE);
    const int highWrite = [self closeAtTearDown:fcntl(fds[1], F_DUPFD_CLOEXEC, FD_SETSIZE + 100)];
    XCTAssertGreaterThanOrEqual(highWrite, FD_SETSIZE);
    XCTAssertEqual(write(fds[1], "x", 1), 1);
    [self assertIsReadable:high];
    [self assertIsWritable:highWrite];
}

// Returns the status from parsing a handshake response that reports `numChildren` children.
- (int)parseHandshakeResponseWithNumberOfChildren:(int)numChildren {
    iTermMultiServerServerOriginatedMessage response = {
        .type = iTermMultiServerRPCTypeHandshake,
        .payload = {
            .handshake = {
                .protocolVersion = iTermMultiServerProtocolVersion2,
                .numChildren = numChildren,
                .pid = 1
            }
        }
    };
    iTermClientServerProtocolMessage encoded;
    iTermClientServerProtocolMessageInitialize(&encoded);
    XCTAssertEqual(iTermMultiServerProtocolEncodeMessageFromServer(&response, &encoded), 0);
    iTermMultiServerServerOriginatedMessage decoded;
    const int status = iTermMultiServerProtocolParseMessageFromServer(&encoded, &decoded);
    if (status == 0) {
        XCTAssertEqual(decoded.payload.handshake.numChildren, numChildren);
        iTermMultiServerServerOriginatedMessageFree(&decoded);
    }
    iTermClientServerProtocolMessageFree(&encoded);
    return status;
}

// Parses a launch response with `status`. If `fileDescriptor` is nonnegative, it goes along as if it had been
// passed with the message. Sets *fdOut to the parsed file descriptor and returns the parser's status.
- (int)parseLaunchResponseWithStatus:(int)status fileDescriptor:(int)fileDescriptor fdOut:(int *)fdOut {
    iTermMultiServerServerOriginatedMessage response = {
        .type = iTermMultiServerRPCTypeLaunch,
        .payload = {
            .launch = {
                .status = status,
                .pid = status ? 0 : 1,
                .uniqueId = 1234,
                .tty = status ? "" : "/dev/ttys999"
            }
        }
    };
    iTermClientServerProtocolMessage encoded;
    iTermClientServerProtocolMessageInitialize(&encoded);
    XCTAssertEqual(iTermMultiServerProtocolEncodeMessageFromServer(&response, &encoded), 0);
    if (fileDescriptor >= 0) {
        encoded.controlBuffer.cm.cmsg_len = CMSG_LEN(sizeof(int));
        encoded.controlBuffer.cm.cmsg_level = SOL_SOCKET;
        encoded.controlBuffer.cm.cmsg_type = SCM_RIGHTS;
        memcpy(CMSG_DATA(&encoded.controlBuffer.cm), &fileDescriptor, sizeof(int));
    }
    iTermMultiServerServerOriginatedMessage decoded;
    const int result = iTermMultiServerProtocolParseMessageFromServer(&encoded, &decoded);
    if (result == 0) {
        XCTAssertEqual(decoded.type, iTermMultiServerRPCTypeLaunch);
        XCTAssertEqual(decoded.payload.launch.status, status);
        XCTAssertEqual(decoded.payload.launch.uniqueId, 1234ULL);
        *fdOut = decoded.payload.launch.fd;
        iTermMultiServerServerOriginatedMessageFree(&decoded);
    }
    iTermClientServerProtocolMessageFree(&encoded);
    return result;
}

// When a server can't launch a child (it's out of ptys, or has as many children as it may) it sends a failure
// with no file descriptor. If the client couldn't decode that, it would drop the connection and reconnect over
// and over instead of reporting that the launch failed.
- (void)testFailedLaunchResponseNeedsNoFileDescriptor {
    int fd = 0;
    XCTAssertEqual([self parseLaunchResponseWithStatus:-1 fileDescriptor:-1 fdOut:&fd], 0);
    XCTAssertEqual(fd, -1);

    // One sent anyway comes through, so the client can close it.
    int pipeFDs[2];
    XCTAssertTrue([self makePipe:pipeFDs]);
    fd = -1;
    XCTAssertEqual([self parseLaunchResponseWithStatus:-1 fileDescriptor:pipeFDs[0] fdOut:&fd], 0);
    XCTAssertEqual(fd, pipeFDs[0]);

    // A successful launch still has to have one.
    XCTAssertNotEqual([self parseLaunchResponseWithStatus:0 fileDescriptor:-1 fdOut:&fd], 0);
    fd = -1;
    XCTAssertEqual([self parseLaunchResponseWithStatus:0 fileDescriptor:pipeFDs[0] fdOut:&fd], 0);
    XCTAssertEqual(fd, pipeFDs[0]);
}

// A server that can have thousands of files open can have more than 1024 children. If the client rejected its
// handshake, it couldn't get those sessions back.
- (void)testHandshakeResponseCanReportThousandsOfChildren {
    XCTAssertEqual([self parseHandshakeResponseWithNumberOfChildren:4096], 0);
    XCTAssertEqual([self parseHandshakeResponseWithNumberOfChildren:iTermMultiServerMaxChildren], 0);
    XCTAssertNotEqual([self parseHandshakeResponseWithNumberOfChildren:iTermMultiServerMaxChildren + 1], 0);
    XCTAssertNotEqual([self parseHandshakeResponseWithNumberOfChildren:-1], 0);
}

#pragma mark - Clone state

- (MultiServerTestConnection *)reconnectWithVersion:(int)version {
    MultiServerTestConnection *connection = [MultiServerTestConnection connectionToSocketAtPath:_server.socketPath];
    XCTAssertNotNil(connection);
    XCTAssertTrue([connection handshakeWithMaximumProtocolVersion:version]);
    return connection;
}

// The server keeps a child's clone state for the next client, which is how it outlives iTerm2.
- (void)testCloneStateSurvivesReconnecting {
    [self launchServerWithSoftLimit:256 usesSpawn:NO];
    MultiServerTestChild *child = [_server.initialConnection launch:@[ @"/bin/cat" ]];
    XCTAssertNotNil(child);
    [_server.initialConnection disconnect];

    MultiServerTestConnection *connection = [self reconnectWithVersion:iTermMultiServerProtocolVersion3];
    XCTAssertEqual(connection.protocolVersion, iTermMultiServerProtocolVersion3);
    XCTAssertNil(connection.children.firstObject.cloneState);
    XCTAssertTrue([connection setCloneState:@"first" forPID:child.pid]);
    XCTAssertTrue([connection setCloneState:@"second" forPID:child.pid]);
    // No response to setting it, but requests are handled in order.
    XCTAssertNil([connection waitForPID:child.pid]);
    [connection disconnect];

    connection = [self reconnectWithVersion:iTermMultiServerProtocolVersion3];
    XCTAssertEqualObjects(connection.children.firstObject.cloneState, @"second");
    XCTAssertTrue([connection.children.firstObject echoes]);

    // Empty forgets it.
    XCTAssertTrue([connection setCloneState:@"" forPID:child.pid]);
    XCTAssertNil([connection waitForPID:child.pid]);
    [connection disconnect];
    connection = [self reconnectWithVersion:iTermMultiServerProtocolVersion3];
    XCTAssertNil(connection.children.firstObject.cloneState);
}

// An older iTerm2 gets version 2 and child reports it can parse, and can't set a state.
- (void)testVersion2ClientGetsNoCloneState {
    [self launchServerWithSoftLimit:256 usesSpawn:NO];
    MultiServerTestChild *child = [_server.initialConnection launch:@[ @"/bin/cat" ]];
    XCTAssertNotNil(child);
    [_server.initialConnection disconnect];

    MultiServerTestConnection *connection = [self reconnectWithVersion:iTermMultiServerProtocolVersion3];
    XCTAssertTrue([connection setCloneState:@"kept" forPID:child.pid]);
    XCTAssertNil([connection waitForPID:child.pid]);
    [connection disconnect];

    connection = [self reconnectWithVersion:iTermMultiServerProtocolVersion2];
    XCTAssertEqual(connection.protocolVersion, iTermMultiServerProtocolVersion2);
    XCTAssertNil(connection.children.firstObject.cloneState);
    XCTAssertTrue([connection setCloneState:@"ignored" forPID:child.pid]);
    XCTAssertNil([connection waitForPID:child.pid]);
    XCTAssertTrue([connection.children.firstObject echoes]);
    [connection disconnect];

    connection = [self reconnectWithVersion:iTermMultiServerProtocolVersion3];
    XCTAssertEqualObjects(connection.children.firstObject.cloneState, @"kept");
}

// A state over the limit leaves none, rather than a report too big to send.
- (void)testTooLongCloneStateIsNotKept {
    [self launchServerWithSoftLimit:256 usesSpawn:NO];
    MultiServerTestChild *child = [_server.initialConnection launch:@[ @"/bin/cat" ]];
    XCTAssertNotNil(child);
    [_server.initialConnection disconnect];

    MultiServerTestConnection *connection = [self reconnectWithVersion:iTermMultiServerProtocolVersion3];
    XCTAssertTrue([connection setCloneState:@"small" forPID:child.pid]);
    NSString *tooLong = [@"" stringByPaddingToLength:iTermMultiServerMaxCloneStateLength + 1
                                          withString:@"A"
                                     startingAtIndex:0];
    XCTAssertTrue([connection setCloneState:tooLong forPID:child.pid]);
    XCTAssertNil([connection waitForPID:child.pid]);
    [connection disconnect];

    connection = [self reconnectWithVersion:iTermMultiServerProtocolVersion3];
    XCTAssertEqual(connection.children.count, 1);
    XCTAssertNil(connection.children.firstObject.cloneState);
}

// A state that would make the child's whole report too long to read is not kept, so reattaching
// still works.
- (void)testCloneStateThatWouldOverflowTheReportIsNotKept {
    [self launchServerWithSoftLimit:256 usesSpawn:NO];
    NSString *bigArgument = [@"" stringByPaddingToLength:700 * 1024 withString:@"x" startingAtIndex:0];
    MultiServerTestChild *child = [_server.initialConnection launch:@[ @"/bin/sh", @"-c", @"exec /bin/cat", bigArgument ]];
    XCTAssertNotNil(child);
    [_server.initialConnection disconnect];

    MultiServerTestConnection *connection = [self reconnectWithVersion:iTermMultiServerProtocolVersion3];
    NSString *state = [@"" stringByPaddingToLength:400 * 1024 withString:@"A" startingAtIndex:0];
    XCTAssertTrue([connection setCloneState:state forPID:child.pid]);
    XCTAssertNil([connection waitForPID:child.pid]);
    [connection disconnect];

    connection = [self reconnectWithVersion:iTermMultiServerProtocolVersion3];
    XCTAssertEqual(connection.children.count, 1);
    XCTAssertNil(connection.children.firstObject.cloneState);
    XCTAssertTrue([connection.children.firstObject echoes]);
}

// The size check isn't too strict: a state that fits beside a large argument is kept, and the
// near-limit report reads back.
- (void)testCloneStateThatFitsBesideALargeArgumentIsKept {
    [self launchServerWithSoftLimit:256 usesSpawn:NO];
    NSString *bigArgument = [@"" stringByPaddingToLength:600 * 1024 withString:@"x" startingAtIndex:0];
    MultiServerTestChild *child = [_server.initialConnection launch:@[ @"/bin/sh", @"-c", @"exec /bin/cat", bigArgument ]];
    XCTAssertNotNil(child);
    [_server.initialConnection disconnect];

    MultiServerTestConnection *connection = [self reconnectWithVersion:iTermMultiServerProtocolVersion3];
    NSString *state = [@"" stringByPaddingToLength:380 * 1024 withString:@"A" startingAtIndex:0];
    XCTAssertTrue([connection setCloneState:state forPID:child.pid]);
    XCTAssertNil([connection waitForPID:child.pid]);
    [connection disconnect];

    connection = [self reconnectWithVersion:iTermMultiServerProtocolVersion3];
    XCTAssertEqualObjects(connection.children.firstObject.cloneState, state);
    XCTAssertTrue([connection.children.firstObject echoes]);
}

static NSMutableString *gCapturedLog;

static void CaptureLog(const char *file, int line, const char *func, const char *format, ...) {
    va_list args;
    va_start(args, format);
    [gCapturedLog appendString:[[NSString alloc] initWithFormat:@(format) arguments:args]];
    [gCapturedLog appendString:@"\n"];
    va_end(args);
}

// The server's log goes to syslog, so the secret environment variables' values are left out.
- (void)testSecretEnvironmentVariablesAreNotLogged {
    char *argv[] = { "/bin/sh", NULL };
    char *envp[] = { "ITERM2_CLONE_STATE=state-secret", "ITERM2_CLONE_TOKEN=token-secret", "HOME=/kept", NULL };
    iTermMultiServerClientOriginatedMessage launch = {
        .type = iTermMultiServerRPCTypeLaunch,
        .payload = { .launch = { .path = "/bin/sh", .argv = argv, .argc = 1, .envp = envp, .envc = 3, .pwd = "/" } }
    };
    gCapturedLog = [NSMutableString string];
    iTermMultiServerProtocolLogMessageFromClient2(&launch, CaptureLog);
    XCTAssertTrue([gCapturedLog containsString:@"HOME=/kept"]);
    XCTAssertFalse([gCapturedLog containsString:@"-secret"], @"%@", gCapturedLog);

    iTermMultiServerServerOriginatedMessage report = {
        .type = iTermMultiServerRPCTypeReportChild,
        .payload = { .reportChild = { .path = "/bin/sh", .argv = argv, .argc = 1, .envp = envp, .envc = 3,
                                      .pwd = "/", .tty = "/dev/ttys000", .cloneState = "state-secret-too" } }
    };
    gCapturedLog = [NSMutableString string];
    iTermMultiServerProtocolLogMessageFromServer2(&report, CaptureLog);
    XCTAssertTrue([gCapturedLog containsString:@"HOME=/kept"]);
    XCTAssertFalse([gCapturedLog containsString:@"-secret"], @"%@", gCapturedLog);
}

#pragma mark - Fallback socket directory

- (void)testShortFallbackSocketPathIsReturnedOnFirstLookup {
    NSFileManager *manager = [NSFileManager defaultManager];
    NSString *longAppSupport = [_directory stringByAppendingPathComponent:
                                [@"" stringByPaddingToLength:110 withString:@"a" startingAtIndex:0]];
    NSString *expectedNormal = [longAppSupport stringByAppendingPathComponent:@"iterm2-daemon-1000.socket"];
    XCTAssertFalse([iTermMultiServerConnection pathIsSafe:expectedNormal]);

    // First lookup when ~/.iterm2 does not exist yet must create it and return the short path immediately.
    NSString *freshHome = [_directory stringByAppendingPathComponent:@"h1"];
    XCTAssertTrue([manager createDirectoryAtPath:freshHome withIntermediateDirectories:NO attributes:nil error:nil]);
    NSString *expectedDotDir = [freshHome stringByAppendingPathComponent:@".iterm2"];
    NSString *expectedShort = [expectedDotDir stringByAppendingPathComponent:@"1000.socket"];
    XCTAssertTrue([iTermMultiServerConnection pathIsSafe:expectedShort]);
    XCTAssertFalse([manager fileExistsAtPath:expectedDotDir]);

    NSString *first = [iTermMultiServerConnection pathForNumber:1000
                                    applicationSupportDirectory:longAppSupport
                                                  homeDirectory:freshHome
                                                      suiteName:nil
                                             suiteDirectoryName:nil];
    XCTAssertEqualObjects(first, expectedShort);
    BOOL isDirectory = NO;
    XCTAssertTrue([manager fileExistsAtPath:expectedDotDir isDirectory:&isDirectory]);
    XCTAssertTrue(isDirectory);

    // Subsequent lookup reuses the directory and returns the same short path.
    NSString *second = [iTermMultiServerConnection pathForNumber:1000
                                     applicationSupportDirectory:longAppSupport
                                                   homeDirectory:freshHome
                                                       suiteName:nil
                                              suiteDirectoryName:nil];
    XCTAssertEqualObjects(second, expectedShort);

    // Custom suite fallback creates ~/.<suite> and returns it on the first lookup.
    NSString *suiteDotDir = [freshHome stringByAppendingPathComponent:@".customsuite"];
    NSString *expectedSuiteShort = [suiteDotDir stringByAppendingPathComponent:@"1000.socket"];
    NSString *suitePath = [iTermMultiServerConnection pathForNumber:1000
                                        applicationSupportDirectory:longAppSupport
                                                      homeDirectory:freshHome
                                                          suiteName:@"customsuite"
                                                 suiteDirectoryName:@"customsuite"];
    XCTAssertEqualObjects(suitePath, expectedSuiteShort);
    XCTAssertTrue([manager fileExistsAtPath:suiteDotDir isDirectory:&isDirectory] && isDirectory);

    // If the fallback path is occupied by a regular file, fall back to normalURL.path and keep the file.
    NSString *fileHome = [_directory stringByAppendingPathComponent:@"h2"];
    XCTAssertTrue([manager createDirectoryAtPath:fileHome withIntermediateDirectories:NO attributes:nil error:nil]);
    NSString *blockingFile = [fileHome stringByAppendingPathComponent:@".iterm2"];
    XCTAssertTrue([manager createFileAtPath:blockingFile contents:[NSData data] attributes:nil]);
    NSString *blocked = [iTermMultiServerConnection pathForNumber:1000
                                      applicationSupportDirectory:longAppSupport
                                                    homeDirectory:fileHome
                                                        suiteName:nil
                                               suiteDirectoryName:nil];
    XCTAssertEqualObjects(blocked, expectedNormal);
    XCTAssertTrue([manager fileExistsAtPath:blockingFile isDirectory:&isDirectory]);
    XCTAssertFalse(isDirectory);

    // A broken symlink at the fallback directory path must also fall back to normalURL.path.
    NSString *symlinkHome = [_directory stringByAppendingPathComponent:@"h3"];
    XCTAssertTrue([manager createDirectoryAtPath:symlinkHome withIntermediateDirectories:NO attributes:nil error:nil]);
    NSString *brokenLink = [symlinkHome stringByAppendingPathComponent:@".iterm2"];
    XCTAssertTrue([manager createSymbolicLinkAtPath:brokenLink
                                withDestinationPath:[symlinkHome stringByAppendingPathComponent:@"missing"]
                                              error:nil]);
    NSString *brokenResult = [iTermMultiServerConnection pathForNumber:1000
                                           applicationSupportDirectory:longAppSupport
                                                         homeDirectory:symlinkHome
                                                             suiteName:nil
                                                    suiteDirectoryName:nil];
    XCTAssertEqualObjects(brokenResult, expectedNormal);

    // If the home path itself is not a directory so mkdir fails, fall back to normalURL.path.
    NSString *notDirHome = [_directory stringByAppendingPathComponent:@"not-a-dir"];
    XCTAssertTrue([manager createFileAtPath:notDirHome contents:[NSData data] attributes:nil]);
    NSString *uncreatable = [iTermMultiServerConnection pathForNumber:1000
                                          applicationSupportDirectory:longAppSupport
                                                        homeDirectory:notDirHome
                                                            suiteName:nil
                                                   suiteDirectoryName:nil];
    XCTAssertEqualObjects(uncreatable, expectedNormal);

    // When Application Support is short and writable, keep using it without creating ~/.iterm2.
    NSString *shortAppSupport = [_directory stringByAppendingPathComponent:@"as"];
    XCTAssertTrue([manager createDirectoryAtPath:shortAppSupport withIntermediateDirectories:NO attributes:nil error:nil]);
    NSString *unusedHome = [_directory stringByAppendingPathComponent:@"h4"];
    XCTAssertTrue([manager createDirectoryAtPath:unusedHome withIntermediateDirectories:NO attributes:nil error:nil]);
    NSString *normalResult = [iTermMultiServerConnection pathForNumber:1000
                                           applicationSupportDirectory:shortAppSupport
                                                         homeDirectory:unusedHome
                                                             suiteName:nil
                                                    suiteDirectoryName:nil];
    XCTAssertEqualObjects(normalResult, [shortAppSupport stringByAppendingPathComponent:@"iterm2-daemon-1000.socket"]);
    XCTAssertFalse([manager fileExistsAtPath:[unusedHome stringByAppendingPathComponent:@".iterm2"]]);
}

@end
