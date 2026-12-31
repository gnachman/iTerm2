//
//  MultiClientReadBufferTests.m
//  ModernTests
//
//  iTermFileDescriptorMultiClient reads each message from the session server in one or more parts. Every part is
//  received into a buffer that iTermMultiServerReadMessage allocates. These tests check that the client frees
//  that buffer after each part, whether the part completes the message, leaves it unfinished, or finds that the
//  server hung up. They count live messages with iTermClientServerProtocolLiveMessageCountOnCurrentThread(),
//  which works because each test drives the whole read synchronously on one thread.
//

#import <XCTest/XCTest.h>
#import <fcntl.h>
#import <sys/socket.h>
#import <sys/stat.h>
#import <unistd.h>

#import "iTermClientServerProtocol.h"
#import "iTermFileDescriptorMultiClient.h"
#import "iTermFileDescriptorMultiClientState.h"
#import "iTermThreadSafety.h"

// Swift classes (sources/Infrastructure/iTermResult.swift and sources/Tasks/iTermMultiServerMessage.swift).
// ModernTests cannot import iTerm2SharedARC-Swift.h, so declare what these tests call.
@interface iTermResult : NSObject
- (void)handleObject:(void (^ _Nullable)(id _Nonnull object))objectHandler
               error:(void (^ _Nullable)(NSError * _Nonnull error))errorHandler;
@end

@interface iTermMultiServerMessage : NSObject
@property (nonatomic, readonly, nonnull) NSData *data;
@property (nonatomic, readonly, nullable) NSNumber *fileDescriptor;
@end

// Private methods that the tests call so that a read runs on the calling thread instead of waiting for a
// dispatch source to fire.
@interface iTermFileDescriptorMultiClient (ReadBufferTesting)
- (void)readWithState:(iTermFileDescriptorMultiClientState *)state
               length:(NSInteger)length
             callback:(iTermCallback *)callback;
@end

@interface iTermFileDescriptorMultiClientState (ReadBufferTesting)
- (void)didBecomeReadable;
@end

// Sends `length` bytes over `socket`, with `descriptor` attached as an SCM_RIGHTS control message, the way the
// session server sends a new child's tty. Returns whether every byte was sent.
static BOOL SendBytesWithDescriptor(int socket, const void *bytes, size_t length, int descriptor) {
    struct iovec vector = { .iov_base = (void *)bytes, .iov_len = length };
    union {
        struct cmsghdr header;
        char buffer[CMSG_SPACE(sizeof(int))];
    } control;
    memset(&control, 0, sizeof(control));

    struct msghdr message;
    memset(&message, 0, sizeof(message));
    message.msg_iov = &vector;
    message.msg_iovlen = 1;
    message.msg_control = control.buffer;
    message.msg_controllen = sizeof(control.buffer);

    struct cmsghdr *header = CMSG_FIRSTHDR(&message);
    header->cmsg_len = CMSG_LEN(sizeof(int));
    header->cmsg_level = SOL_SOCKET;
    header->cmsg_type = SCM_RIGHTS;
    memcpy(CMSG_DATA(header), &descriptor, sizeof(descriptor));

    return sendmsg(socket, &message, 0) == (ssize_t)length;
}

static BOOL SendBytes(int socket, const char *string) {
    const size_t length = strlen(string);
    return write(socket, string, length) == (ssize_t)length;
}

@interface MultiClientReadBufferTests : XCTestCase
@end

@implementation MultiClientReadBufferTests {
    // _sockets[0] is the client's end and _sockets[1] stands in for the server's end. Either is -1 once closed.
    int _sockets[2];
    iTermFileDescriptorMultiClient *_client;
    iTermThread<iTermFileDescriptorMultiClientState *> *_thread;
}

- (void)setUp {
    [super setUp];
    _sockets[0] = -1;
    _sockets[1] = -1;
    XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, _sockets), 0);
    // The client is never connected to a server. Only its read methods are used, on a state made here.
    _client = [[iTermFileDescriptorMultiClient alloc] initWithPath:@"/nonexistent/MultiClientReadBufferTests"];
    _thread = [iTermThread withLabel:@"com.iterm2.multi-client-read-buffer-tests"
                        stateFactory:^iTermSynchronizedState *(dispatch_queue_t queue) {
        return [[iTermFileDescriptorMultiClientState alloc] initWithQueue:queue];
    }];
}

- (void)tearDown {
    // Clearing the read descriptor cancels the state's dispatch source and fails any read still waiting.
    [_thread dispatchSync:^(iTermFileDescriptorMultiClientState *state) {
        state.readFD = -1;
    }];
    for (int i = 0; i < 2; i++) {
        if (_sockets[i] >= 0) {
            close(_sockets[i]);
            _sockets[i] = -1;
        }
    }
    _client = nil;
    _thread = nil;
    [super tearDown];
}

// Starts a read of `length` bytes on the client's end of the socket and calls `between` once after each part has
// been read, until it returns NO. All of it happens on one thread, inside one block on the state's queue.
// Returns how many more messages are live on that thread afterward than before, which is the number of receive
// buffers the client did not free. The read's result goes to `completion`.
- (long)leakedMessagesWhileReadingLength:(NSInteger)length
                                 between:(BOOL (^)(void))between
                              completion:(void (^)(iTermResult *result))completion {
    __block long leaked = 0;
    iTermCallback *callback = [_thread newCallbackWithBlock:^(id state, id value) {
        completion(value);
    }];
    const int readFD = _sockets[0];
    [_thread dispatchSync:^(iTermFileDescriptorMultiClientState *state) {
        state.readFD = readFD;
        const long before = iTermClientServerProtocolLiveMessageCountOnCurrentThread();
        [self->_client readWithState:state length:length callback:callback];
        do {
            [state didBecomeReadable];
        } while (between());
        leaked = iTermClientServerProtocolLiveMessageCountOnCurrentThread() - before;
    }];
    return leaked;
}

// A message that arrives all at once is read in one part. The descriptor that came with it must still be open
// after the receive buffer is freed, because the message now owns it.
- (void)testReadingAWholeMessageFreesItsBuffer {
    int pipeFDs[2];
    XCTAssertEqual(pipe(pipeFDs), 0);
    struct stat sentStat;
    XCTAssertEqual(fstat(pipeFDs[0], &sentStat), 0);
    XCTAssertTrue(SendBytesWithDescriptor(_sockets[1], "hello", 5, pipeFDs[0]));
    // The client received its own copy of the descriptor, so the test's copies are no longer needed.
    close(pipeFDs[0]);
    close(pipeFDs[1]);

    XCTestExpectation *expectation = [self expectationWithDescription:@"read completes"];
    __block NSData *data = nil;
    __block NSNumber *descriptor = nil;
    const long leaked = [self leakedMessagesWhileReadingLength:5
                                                       between:^BOOL{ return NO; }
                                                    completion:^(iTermResult *result) {
        [result handleObject:^(id object) {
            iTermMultiServerMessage *message = object;
            data = message.data;
            descriptor = message.fileDescriptor;
        } error:^(NSError *error) {
            XCTFail(@"Read failed: %@", error);
        }];
        [expectation fulfill];
    }];

    XCTAssertEqual(leaked, 0, @"The receive buffer of a complete read was not freed");
    [self waitForExpectations:@[ expectation ] timeout:10];
    XCTAssertEqualObjects(data, [NSData dataWithBytes:"hello" length:5]);
    XCTAssertNotNil(descriptor);
    if (descriptor) {
        struct stat receivedStat;
        XCTAssertEqual(fstat(descriptor.intValue, &receivedStat), 0, @"The received descriptor was closed");
        XCTAssertEqual(receivedStat.st_ino, sentStat.st_ino);
        XCTAssertEqual(receivedStat.st_dev, sentStat.st_dev);
        // Reading the message's descriptor made the test its owner.
        close(descriptor.intValue);
    }
}

// A message whose bytes arrive in two parts is read in two parts, and each part's buffer must be freed.
- (void)testReadingAMessageInPartsFreesEachBuffer {
    XCTAssertTrue(SendBytes(_sockets[1], "abc"));

    XCTestExpectation *expectation = [self expectationWithDescription:@"read completes"];
    __block NSData *data = nil;
    __block int parts = 0;
    const int serverFD = _sockets[1];
    const long leaked = [self leakedMessagesWhileReadingLength:6
                                                       between:^BOOL{
        parts += 1;
        if (parts == 1) {
            // The first part has been read and the client is waiting for the rest, so send it.
            XCTAssertTrue(SendBytes(serverFD, "def"));
            return YES;
        }
        return NO;
    }
                                                    completion:^(iTermResult *result) {
        [result handleObject:^(id object) {
            data = ((iTermMultiServerMessage *)object).data;
        } error:^(NSError *error) {
            XCTFail(@"Read failed: %@", error);
        }];
        [expectation fulfill];
    }];

    XCTAssertEqual(parts, 2);
    XCTAssertEqual(leaked, 0, @"The receive buffers of a read in two parts were not freed");
    [self waitForExpectations:@[ expectation ] timeout:10];
    XCTAssertEqualObjects(data, [NSData dataWithBytes:"abcdef" length:6]);
}

// When the server has hung up, the read finds the end of the file, and that read's buffer must be freed too.
- (void)testReadingAtEndOfFileFreesItsBuffer {
    close(_sockets[1]);
    _sockets[1] = -1;

    XCTestExpectation *expectation = [self expectationWithDescription:@"read fails"];
    __block NSError *readError = nil;
    const long leaked = [self leakedMessagesWhileReadingLength:4
                                                       between:^BOOL{ return NO; }
                                                    completion:^(iTermResult *result) {
        [result handleObject:^(id object) {
            XCTFail(@"Read unexpectedly produced %@", object);
        } error:^(NSError *error) {
            readError = error;
        }];
        [expectation fulfill];
    }];
    // At the end of the file the client closes its end of the socket.
    _sockets[0] = -1;

    XCTAssertEqual(leaked, 0, @"The receive buffer of a read at end of file was not freed");
    [self waitForExpectations:@[ expectation ] timeout:10];
    XCTAssertEqualObjects(readError.domain, iTermFileDescriptorMultiClientErrorDomain);
    XCTAssertEqual(readError.code, (NSInteger)iTermFileDescriptorMultiClientErrorCodeConnectionLost);
}

@end
