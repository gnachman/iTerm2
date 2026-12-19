//
//  MultiServerTestHarness.m
//  ModernTests
//

#import "MultiServerTestHarness.h"

#import "iTermFileDescriptorMultiClient.h"
#import "iTermFileDescriptorServerShared.h"

#import <errno.h>
#import <fcntl.h>
#import <libproc.h>
#import <poll.h>
#import <signal.h>
#import <spawn.h>
#import <sys/event.h>
#import <sys/socket.h>
#import <sys/un.h>
#import <sys/wait.h>
#import <unistd.h>

// Generous so a slow machine fails nothing. Passing tests never wait this long.
static const int kTimeoutSeconds = 60;

static void CloseFD(int *fd) {
    if (*fd >= 0) {
        close(*fd);
        *fd = -1;
    }
}

#pragma mark - Child

@implementation MultiServerTestChild

- (instancetype)initWithPID:(pid_t)pid masterFD:(int)masterFD terminated:(BOOL)terminated {
    self = [super init];
    if (self) {
        _pid = pid;
        _masterFD = masterFD;
        _terminated = terminated;
    }
    return self;
}

- (void)dealloc {
    CloseFD(&_masterFD);
}

- (BOOL)write:(NSString *)string {
    NSData *data = [string dataUsingEncoding:NSUTF8StringEncoding];
    return write(_masterFD, data.bytes, data.length) == (ssize_t)data.length;
}

- (NSString *)readUntil:(NSString *)string {
    NSMutableString *output = [NSMutableString string];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:kTimeoutSeconds];
    while (deadline.timeIntervalSinceNow > 0) {
        struct pollfd pollFD = { .fd = _masterFD, .events = POLLIN };
        if (poll(&pollFD, 1, 100) <= 0) {
            continue;
        }
        char buffer[1024];
        const ssize_t count = read(_masterFD, buffer, sizeof(buffer));
        if (count <= 0) {
            return nil;
        }
        // Latin-1 can decode anything, including part of a character.
        [output appendString:[[NSString alloc] initWithBytes:buffer
                                                      length:(NSUInteger)count
                                                    encoding:NSISOLatin1StringEncoding]];
        if ([output containsString:string]) {
            return output;
        }
    }
    return nil;
}

- (BOOL)echoes {
    NSString *string = [[NSUUID UUID] UUIDString];
    // The tty echoes it and then the program does.
    NSString *expected = [NSString stringWithFormat:@"%@\r\n%@\r\n", string, string];
    return [self write:[string stringByAppendingString:@"\n"]] && [self readUntil:expected] != nil;
}

- (BOOL)exists {
    return kill(_pid, 0) == 0;
}

@end

#pragma mark - Connection

@implementation MultiServerTestConnection {
    int _readFD;
    NSMutableArray<MultiServerTestChild *> *_children;
}

+ (int)connectToSocketAtPath:(NSString *)path {
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    if (strlcpy(address.sun_path, path.fileSystemRepresentation, sizeof(address.sun_path)) >= sizeof(address.sun_path)) {
        return -1;
    }
    const int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        return -1;
    }
    if (connect(fd, (struct sockaddr *)&address, sizeof(address)) == -1) {
        close(fd);
        return -1;
    }
    return fd;
}

+ (instancetype)connectionToSocketAtPath:(NSString *)path {
    const int fd = [self connectToSocketAtPath:path];
    if (fd < 0) {
        return nil;
    }
    MultiServerTestConnection *connection = [[self alloc] initWithReadFD:fd writeFD:-1];
    __block BOOL isHello = NO;
    int writeFD = -1;
    const BOOL ok = [connection receive:^(iTermMultiServerServerOriginatedMessage *message) {
        isHello = (message->type == iTermMultiServerRPCTypeHello);
    } fileDescriptor:&writeFD];
    connection->_writeFD = writeFD;
    return (ok && isHello && writeFD >= 0) ? connection : nil;
}

- (instancetype)initWithReadFD:(int)readFD writeFD:(int)writeFD {
    self = [super init];
    if (self) {
        _readFD = readFD;
        _writeFD = writeFD;
        _children = [NSMutableArray array];
        const struct timeval timeout = { .tv_sec = kTimeoutSeconds };
        setsockopt(readFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    }
    return self;
}

- (void)dealloc {
    [self disconnect];
}

- (void)disconnect {
    CloseFD(&_writeFD);
    CloseFD(&_readFD);
}

- (NSArray<MultiServerTestChild *> *)children {
    return [_children copy];
}

#pragma mark Messages

- (BOOL)send:(iTermMultiServerClientOriginatedMessage *)message {
    iTermClientServerProtocolMessage encoded;
    iTermClientServerProtocolMessageInitialize(&encoded);
    BOOL ok = NO;
    if (iTermMultiServerProtocolEncodeMessageFromClient(message, &encoded) == 0) {
        const size_t length = encoded.ioVectors[0].iov_len;
        NSMutableData *data = [NSMutableData dataWithBytes:&length length:sizeof(length)];
        [data appendBytes:encoded.ioVectors[0].iov_base length:length];
        ok = (iTermFileDescriptorClientWrite(_writeFD, data.bytes, data.length) == (ssize_t)data.length);
    }
    iTermClientServerProtocolMessageFree(&encoded);
    return ok;
}

// Reads exactly `length` bytes. If a file descriptor comes with them, sets *fileDescriptor.
- (NSData *)readBytes:(size_t)length fileDescriptor:(int *)fileDescriptor {
    NSMutableData *data = [NSMutableData dataWithLength:length];
    size_t offset = 0;
    while (offset < length) {
        iTermFileDescriptorControlMessage control;
        memset(&control, 0, sizeof(control));
        struct iovec vector = {
            .iov_base = (char *)data.mutableBytes + offset,
            .iov_len = length - offset
        };
        struct msghdr header = {
            .msg_iov = &vector,
            .msg_iovlen = 1,
            .msg_control = &control,
            .msg_controllen = sizeof(control)
        };
        ssize_t count;
        do {
            count = recvmsg(_readFD, &header, 0);
        } while (count == -1 && errno == EINTR);
        if (count <= 0) {
            return nil;
        }
        if (header.msg_controllen >= CMSG_LEN(sizeof(int)) && control.cm.cmsg_type == SCM_RIGHTS) {
            memcpy(fileDescriptor, CMSG_DATA(&control.cm), sizeof(int));
        }
        offset += (size_t)count;
    }
    return data;
}

- (BOOL)receive:(void (NS_NOESCAPE ^)(iTermMultiServerServerOriginatedMessage *message))block {
    int fileDescriptor = -1;
    const BOOL ok = [self receive:block fileDescriptor:&fileDescriptor];
    CloseFD(&fileDescriptor);
    return ok;
}

// If a file descriptor comes with it, sets *fileDescriptor. The caller has to close it.
- (BOOL)receive:(void (NS_NOESCAPE ^)(iTermMultiServerServerOriginatedMessage *message))block
 fileDescriptor:(int *)fileDescriptor {
    size_t length = 0;
    NSData *header = [self readBytes:sizeof(length) fileDescriptor:fileDescriptor];
    if (!header) {
        return NO;
    }
    [header getBytes:&length length:sizeof(length)];
    NSData *payload = [self readBytes:length fileDescriptor:fileDescriptor];
    if (!payload) {
        return NO;
    }

    iTermClientServerProtocolMessage encoded;
    iTermClientServerProtocolMessageInitialize(&encoded);
    iTermClientServerProtocolMessageEnsureSpace(&encoded, (ssize_t)payload.length);
    memcpy(encoded.ioVectors[0].iov_base, payload.bytes, payload.length);
    if (*fileDescriptor >= 0) {
        encoded.controlBuffer.cm.cmsg_len = CMSG_LEN(sizeof(int));
        encoded.controlBuffer.cm.cmsg_level = SOL_SOCKET;
        encoded.controlBuffer.cm.cmsg_type = SCM_RIGHTS;
        memcpy(CMSG_DATA(&encoded.controlBuffer.cm), fileDescriptor, sizeof(int));
    }
    iTermMultiServerServerOriginatedMessage message;
    const BOOL ok = (iTermMultiServerProtocolParseMessageFromServer(&encoded, &message) == 0);
    if (ok) {
        block(&message);
        iTermMultiServerServerOriginatedMessageFree(&message);
    }
    iTermClientServerProtocolMessageFree(&encoded);
    return ok;
}

#pragma mark Requests

- (BOOL)handshakeWithMaximumProtocolVersion:(int)maximumProtocolVersion {
    iTermMultiServerClientOriginatedMessage request = {
        .type = iTermMultiServerRPCTypeHandshake,
        .payload = { .handshake = { .maximumProtocolVersion = maximumProtocolVersion } }
    };
    if (![self send:&request]) {
        return NO;
    }
    __block int numberOfChildren = -1;
    const BOOL ok = [self receive:^(iTermMultiServerServerOriginatedMessage *message) {
        if (message->type == iTermMultiServerRPCTypeHandshake) {
            self->_protocolVersion = message->payload.handshake.protocolVersion;
            self->_serverPID = message->payload.handshake.pid;
            numberOfChildren = message->payload.handshake.numChildren;
        }
    }];
    if (!ok || numberOfChildren < 0) {
        return NO;
    }
    [_children removeAllObjects];
    for (int i = 0; i < numberOfChildren; i++) {
        MultiServerTestChild *child = [self receiveChildReport];
        if (!child) {
            return NO;
        }
        [_children addObject:child];
    }
    return YES;
}

- (BOOL)setCloneState:(NSString *)cloneState forPID:(pid_t)pid {
    iTermMultiServerClientOriginatedMessage request = {
        .type = iTermMultiServerRPCTypeSetCloneState,
        .payload = { .setCloneState = { .pid = pid, .cloneState = cloneState.UTF8String } }
    };
    return [self send:&request];
}

- (MultiServerTestChild *)receiveChildReport {
    int masterFD = -1;
    __block pid_t pid = -1;
    __block BOOL terminated = NO;
    __block NSString *cloneState = nil;
    const BOOL ok = [self receive:^(iTermMultiServerServerOriginatedMessage *message) {
        if (message->type == iTermMultiServerRPCTypeReportChild) {
            pid = message->payload.reportChild.pid;
            terminated = (message->payload.reportChild.terminated != 0);
            if (message->payload.reportChild.cloneState) {
                cloneState = @(message->payload.reportChild.cloneState);
            }
        }
    } fileDescriptor:&masterFD];
    if (!ok || pid < 0) {
        CloseFD(&masterFD);
        return nil;
    }
    MultiServerTestChild *child = [[MultiServerTestChild alloc] initWithPID:pid masterFD:masterFD terminated:terminated];
    child.cloneState = cloneState;
    return child;
}

- (MultiServerTestChild *)launch:(NSArray<NSString *> *)argv {
    static const unsigned long long uniqueID = 1234;
    char **cargv = calloc(argv.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < argv.count; i++) {
        cargv[i] = strdup(argv[i].UTF8String);
    }
    char *environment[] = { "PATH=/usr/bin:/bin", NULL };
    iTermMultiServerClientOriginatedMessage request = {
        .type = iTermMultiServerRPCTypeLaunch,
        .payload = {
            .launch = {
                .path = cargv[0],
                .argv = cargv,
                .argc = (int)argv.count,
                .envp = environment,
                .envc = 1,
                .columns = 80,
                .rows = 25,
                .pixel_width = 800,
                .pixel_height = 500,
                .isUTF8 = 1,
                .pwd = "/",
                .uniqueId = uniqueID
            }
        }
    };
    const BOOL sent = [self send:&request];
    for (NSUInteger i = 0; i < argv.count; i++) {
        free(cargv[i]);
    }
    free(cargv);
    if (!sent) {
        return nil;
    }

    int masterFD = -1;
    __block pid_t pid = -1;
    const BOOL ok = [self receive:^(iTermMultiServerServerOriginatedMessage *message) {
        if (message->type == iTermMultiServerRPCTypeLaunch &&
            message->payload.launch.status == 0 &&
            message->payload.launch.uniqueId == uniqueID) {
            pid = message->payload.launch.pid;
        }
    } fileDescriptor:&masterFD];
    if (!ok || pid < 0) {
        CloseFD(&masterFD);
        return nil;
    }
    return [[MultiServerTestChild alloc] initWithPID:pid masterFD:masterFD terminated:NO];
}

- (NSSet<NSNumber *> *)readTerminations:(NSUInteger)count {
    NSMutableSet<NSNumber *> *result = [NSMutableSet set];
    for (NSUInteger i = 0; i < count; i++) {
        const BOOL ok = [self receive:^(iTermMultiServerServerOriginatedMessage *message) {
            if (message->type == iTermMultiServerRPCTypeTermination) {
                [result addObject:@(message->payload.termination.pid)];
            }
        }];
        if (!ok) {
            return nil;
        }
    }
    return result;
}

- (NSNumber *)waitForPID:(pid_t)pid {
    iTermMultiServerClientOriginatedMessage request = {
        .type = iTermMultiServerRPCTypeWait,
        .payload = { .wait = { .pid = pid, .removePreemptively = 0 } }
    };
    if (![self send:&request]) {
        return nil;
    }
    __block NSNumber *result = nil;
    const BOOL ok = [self receive:^(iTermMultiServerServerOriginatedMessage *message) {
        if (message->type == iTermMultiServerRPCTypeWait &&
            message->payload.wait.pid == pid &&
            message->payload.wait.resultType == iTermMultiServerResponseWaitResultTypeStatusIsValid) {
            result = @(message->payload.wait.status);
        }
    }];
    return ok ? result : nil;
}

@end

#pragma mark - Server

@implementation MultiServerTestServer {
    // Set once it has been waited on.
    BOOL _dead;
    // The other end is the server's file descriptor 2, so anything it writes there goes here.
    int _deadMansFD;
}

+ (NSString *)builtExecutable {
    NSString *path = [[NSBundle bundleForClass:[iTermFileDescriptorMultiClient class]] pathForAuxiliaryExecutable:@"iTermServer"];
    return path ?: [[NSBundle mainBundle] pathForAuxiliaryExecutable:@"iTermServer"];
}

+ (NSString *)makeTemporaryDirectory {
    // The path of a socket can't be longer than about 100 characters, so keep this short.
    char *path = strdup([NSTemporaryDirectory() stringByAppendingPathComponent:@"itms.XXXXXX"].fileSystemRepresentation);
    // mkdtemp gives it permissions of 0700.
    NSString *result = mkdtemp(path) ? [NSString stringWithUTF8String:path] : nil;
    free(path);
    return result;
}

+ (instancetype)launchExecutable:(NSString *)executable
                     inDirectory:(NSString *)directory
                       softLimit:(int)softLimit
                       usesSpawn:(BOOL)usesSpawn {
    MultiServerTestServer *server = [[self alloc] initWithDirectory:directory];
    return [server launchExecutable:executable softLimit:softLimit usesSpawn:usesSpawn] ? server : nil;
}

- (instancetype)initWithDirectory:(NSString *)directory {
    self = [super init];
    if (self) {
        _pid = -1;
        _deadMansFD = -1;
        _socketPath = [directory stringByAppendingPathComponent:@"s"];
    }
    return self;
}

// This sets up the same file descriptors as
// -[iTermFileDescriptorMultiClient launchWithSocketPath:executable:readFD:writeFD:].
- (BOOL)launchExecutable:(NSString *)executable
               softLimit:(int)softLimit
               usesSpawn:(BOOL)usesSpawn {
    const int lockFD = iTermAcquireAdvisoryLock([_socketPath stringByAppendingString:@".lock"].fileSystemRepresentation);
    const int listenFD = iTermFileDescriptorServerSocketBindListen(_socketPath.fileSystemRepresentation);
    const int connectedFD = [MultiServerTestConnection connectToSocketAtPath:_socketPath];
    const int acceptedFD = iTermFileDescriptorServerAccept(listenFD);
    int requestPipe[2] = { -1, -1 };
    int deadMansPipe[2] = { -1, -1 };
    pipe(requestPipe);
    pipe(deadMansPipe);
    _deadMansFD = deadMansPipe[0];
    _initialConnection = [[MultiServerTestConnection alloc] initWithReadFD:connectedFD writeFD:requestPipe[1]];

    int serverFDs[] = { listenFD, acceptedFD, deadMansPipe[1], requestPipe[0], lockFD };
    const int count = (int)(sizeof(serverFDs) / sizeof(*serverFDs));
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    for (int i = 0; i < count; i++) {
        // Move it out of the way of where they all have to go.
        const int temp = fcntl(serverFDs[i], F_DUPFD_CLOEXEC, count);
        close(serverFDs[i]);
        serverFDs[i] = temp;
        posix_spawn_file_actions_adddup2(&actions, temp, i);
    }

    posix_spawnattr_t attributes;
    posix_spawnattr_init(&attributes);
    sigset_t signals;
    sigfillset(&signals);
    posix_spawnattr_setsigdefault(&attributes, &signals);
    sigemptyset(&signals);
    posix_spawnattr_setsigmask(&attributes, &signals);
    posix_spawnattr_setflags(&attributes,
                             POSIX_SPAWN_CLOEXEC_DEFAULT |
                             POSIX_SPAWN_SETSIGDEF |
                             POSIX_SPAWN_SETSIGMASK |
                             POSIX_SPAWN_SETSID);

    // The shell is only for setting the limit.
    NSString *script = [NSString stringWithFormat:@"ulimit -Sn %d && exec \"$0\" \"$1\"", softLimit];
    char *const argv[] = {
        "/bin/sh",
        "-c",
        (char *)script.UTF8String,
        (char *)executable.fileSystemRepresentation,
        (char *)_socketPath.fileSystemRepresentation,
        NULL
    };
    char *const environment[] = { usesSpawn ? "ITERM_FDMS_USE_SPAWN=1" : NULL, NULL };
    const int rc = posix_spawn(&_pid, argv[0], &actions, &attributes, argv, environment);
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attributes);
    for (int i = 0; i < count; i++) {
        close(serverFDs[i]);
    }
    if (rc != 0) {
        _pid = -1;
        return NO;
    }
    return YES;
}

- (void)dealloc {
    [self kill];
    CloseFD(&_deadMansFD);
}

- (BOOL)isRunning {
    if (_pid > 0 && !_dead && waitpid(_pid, NULL, WNOHANG) != 0) {
        _dead = YES;
    }
    return _pid > 0 && !_dead;
}

- (NSString *)executablePath {
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(_pid, path, sizeof(path)) <= 0) {
        return nil;
    }
    return [NSString stringWithUTF8String:path];
}

- (void)kill {
    if (![self isRunning]) {
        return;
    }
    kill(_pid, SIGKILL);
    waitpid(_pid, NULL, 0);
    _dead = YES;
}

+ (int)numberOfFileDescriptorsInProcess:(pid_t)pid {
    const int size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (size <= 0) {
        return -1;
    }
    NSMutableData *buffer = [NSMutableData dataWithLength:(NSUInteger)size];
    const int used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, buffer.mutableBytes, size);
    return used <= 0 ? -1 : used / (int)PROC_PIDLISTFD_SIZE;
}

+ (BOOL)waitForProcessesToExit:(NSArray<NSNumber *> *)pids {
    const int kq = kqueue();
    if (kq < 0) {
        return NO;
    }
    NSUInteger remaining = 0;
    for (NSNumber *number in pids) {
        struct kevent change;
        EV_SET(&change, (uintptr_t)number.intValue, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
        if (kevent(kq, &change, 1, NULL, 0, NULL) == 0) {
            remaining++;
        } else if (errno != ESRCH) {
            // ESRCH means it has already exited.
            close(kq);
            return NO;
        }
    }
    const uint64_t deadline = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) + (uint64_t)kTimeoutSeconds * NSEC_PER_SEC;
    while (remaining > 0) {
        const uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
        if (now >= deadline) {
            break;
        }
        const struct timespec timeout = {
            .tv_sec = (time_t)((deadline - now) / NSEC_PER_SEC),
            .tv_nsec = (long)((deadline - now) % NSEC_PER_SEC)
        };
        struct kevent event;
        const int n = kevent(kq, NULL, 0, &event, 1, &timeout);
        if (n == -1 && errno != EINTR) {
            break;
        }
        if (n == 1 && event.filter == EVFILT_PROC && (event.fflags & NOTE_EXIT)) {
            remaining--;
        }
    }
    close(kq);
    return remaining == 0;
}

+ (BOOL)waitUntil:(BOOL (NS_NOESCAPE ^)(void))condition {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:kTimeoutSeconds];
    while (!condition()) {
        if (deadline.timeIntervalSinceNow < 0) {
            return NO;
        }
        usleep(5000);
    }
    return YES;
}

@end
