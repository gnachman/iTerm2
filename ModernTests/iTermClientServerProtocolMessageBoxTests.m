//
//  iTermClientServerProtocolMessageBoxTests.m
//  ModernTests
//
//  iTermClientServerProtocolMessageBox holds one message that iTerm2 read from an iTermServer daemon socket:
//  the iTermMultiServerMessage that was read, and a copy of its bytes and file descriptor in the C form that the
//  multi-server protocol's parser reads. Its -decoded property parses that copy the first time a parse succeeds
//  and keeps the result at one address. When the box is deallocated it frees its copy of the message, and the
//  parsed result if there is one.
//
//  Every test builds the bytes a server would send with the protocol's own encoder,
//  iTermMultiServerProtocolEncodeMessageFromServer, so no server process is involved.
//
//  A file descriptor given to a message is the read end of a pipe. The read end is closed exactly when a one-byte
//  write to the write end fails with EPIPE (the write end has F_SETNOSIGPIPE, so no signal is raised). That stays
//  true even if another thread opens a file that reuses the read end's number, which a check with fcntl(F_GETFD)
//  would not.
//

#import <XCTest/XCTest.h>
#import <errno.h>
#import <fcntl.h>
#import <string.h>
#import <unistd.h>

#import "iTermMultiServerProtocol.h"

NS_ASSUME_NONNULL_BEGIN

// The classes are found by name at run time and called through these protocols, so the tests do not depend on
// the language the classes are written in or on their headers.
@protocol iTermMessageBoxTestMessage <NSObject>
@property (nonatomic, readonly) NSData *data;
@property (nonatomic, readonly, nullable) NSNumber *fileDescriptor;
- (instancetype)initWithData:(NSData *)data fileDescriptor:(nullable NSNumber *)fileDescriptor;
@end

@protocol iTermMessageBoxTestBox <NSObject>
@property (nonatomic) id<iTermMessageBoxTestMessage> message;
@property (nullable, nonatomic, readonly) iTermMultiServerServerOriginatedMessage *decoded;
+ (id)withMessage:(id<iTermMessageBoxTestMessage>)message;
@end

typedef id<iTermMessageBoxTestMessage> iTermMessageBoxTestMessageObject;
typedef id<iTermMessageBoxTestBox> iTermMessageBoxTestBoxObject;

@interface iTermClientServerProtocolMessageBoxTests : XCTestCase
@end

@implementation iTermClientServerProtocolMessageBoxTests {
    int _readFD;
    int _writeFD;
}

- (void)setUp {
    [super setUp];
    int fds[2] = { -1, -1 };
    XCTAssertEqual(pipe(fds), 0, @"pipe failed with errno %d", errno);
    _readFD = fds[0];
    _writeFD = fds[1];
    XCTAssertEqual(fcntl(_writeFD, F_SETNOSIGPIPE, 1), 0, @"F_SETNOSIGPIPE failed with errno %d", errno);
}

- (void)tearDown {
    // No test closes the read end, and no box or message closes a descriptor whose ownership it was given, so
    // the read end is closed here only if it is still open; a number another thread has reused since is never
    // closed.
    if ([self readEndIsOpen]) {
        close(_readFD);
    }
    close(_writeFD);
    [super tearDown];
}

#pragma mark - Helpers

// Whether the pipe's read end is still open somewhere. Writing one byte to the write end succeeds while a read
// end is open and fails with EPIPE once every read end is closed.
- (BOOL)readEndIsOpen {
    const char byte = 'x';
    const ssize_t written = write(_writeFD, &byte, 1);
    if (written == 1) {
        return YES;
    }
    XCTAssertEqual(errno, EPIPE, @"write failed for a reason other than a closed read end");
    return NO;
}

// The bytes the protocol's encoder writes for `message`, as a server would send them.
- (NSData *)encodedServerMessage:(iTermMultiServerServerOriginatedMessage *)message {
    iTermClientServerProtocolMessage encoded;
    iTermClientServerProtocolMessageInitialize(&encoded);
    XCTAssertEqual(iTermMultiServerProtocolEncodeMessageFromServer(message, &encoded), 0);
    NSData *data = [NSData dataWithBytes:encoded.ioVectors[0].iov_base length:encoded.ioVectors[0].iov_len];
    iTermClientServerProtocolMessageFree(&encoded);
    return data;
}

- (NSData *)handshakeWithVersion:(int)version numberOfChildren:(int)numberOfChildren pid:(int)pid {
    iTermMultiServerServerOriginatedMessage message;
    memset(&message, 0, sizeof(message));
    message.type = iTermMultiServerRPCTypeHandshake;
    message.payload.handshake.protocolVersion = version;
    message.payload.handshake.numChildren = numberOfChildren;
    message.payload.handshake.pid = pid;
    return [self encodedServerMessage:&message];
}

// A successful launch response, which the parser accepts only with a file descriptor.
- (NSData *)launchResponseWithPID:(pid_t)pid {
    iTermMultiServerServerOriginatedMessage message;
    memset(&message, 0, sizeof(message));
    message.type = iTermMultiServerRPCTypeLaunch;
    message.payload.launch.status = 0;
    message.payload.launch.pid = pid;
    message.payload.launch.uniqueId = 1234;
    message.payload.launch.tty = "/dev/ttys999";
    return [self encodedServerMessage:&message];
}

// Four bytes that hold a tag other than the one every message starts with, so the parser fails at once.
- (NSData *)wrongTag {
    const int tag = 99;
    return [NSData dataWithBytes:&tag length:sizeof(tag)];
}

- (iTermMessageBoxTestMessageObject)newMessageWithData:(NSData *)data fileDescriptor:(nullable NSNumber *)fileDescriptor {
    Class theClass = NSClassFromString(@"iTermMultiServerMessage");
    XCTAssertNotNil(theClass);
    return [(iTermMessageBoxTestMessageObject)[theClass alloc] initWithData:data fileDescriptor:fileDescriptor];
}

- (iTermMessageBoxTestBoxObject)boxWithMessage:(iTermMessageBoxTestMessageObject)message {
    Class theClass = NSClassFromString(@"iTermClientServerProtocolMessageBox");
    XCTAssertNotNil(theClass);
    return (iTermMessageBoxTestBoxObject)[(Class<iTermMessageBoxTestBox>)theClass withMessage:message];
}

- (iTermMessageBoxTestBoxObject)boxWithData:(NSData *)data fileDescriptor:(nullable NSNumber *)fileDescriptor {
    return [self boxWithMessage:[self newMessageWithData:data fileDescriptor:fileDescriptor]];
}

#pragma mark - The message

- (void)testWithMessageKeepsTheMessageItWasGiven {
    iTermMessageBoxTestMessageObject message = [self newMessageWithData:[self handshakeWithVersion:3 numberOfChildren:0 pid:1]
                                                         fileDescriptor:nil];
    iTermMessageBoxTestBoxObject box = [self boxWithMessage:message];
    XCTAssertTrue(box.message == message);
}

// The box copies the message's bytes when it is made, so a message set later is kept but is not what -decoded
// parses.
- (void)testSettingTheMessageReplacesItWithoutChangingWhatIsDecoded {
    iTermMessageBoxTestBoxObject box = [self boxWithData:[self handshakeWithVersion:3 numberOfChildren:0 pid:11]
                                          fileDescriptor:nil];
    iTermMessageBoxTestMessageObject other = [self newMessageWithData:[self handshakeWithVersion:3 numberOfChildren:0 pid:22]
                                                       fileDescriptor:nil];
    box.message = other;
    XCTAssertTrue(box.message == other);
    XCTAssertTrue(box.decoded != NULL);
    if (box.decoded) {
        XCTAssertEqual(box.decoded->payload.handshake.pid, 11);
    }
}

#pragma mark - Decoding

- (void)testDecodesAHandshakeResponse {
    iTermMessageBoxTestBoxObject box = [self boxWithData:[self handshakeWithVersion:3 numberOfChildren:4 pid:1234]
                                          fileDescriptor:nil];
    iTermMultiServerServerOriginatedMessage *decoded = box.decoded;
    XCTAssertTrue(decoded != NULL);
    if (!decoded) {
        return;
    }
    XCTAssertEqual(decoded->type, iTermMultiServerRPCTypeHandshake);
    XCTAssertEqual(decoded->payload.handshake.protocolVersion, 3);
    XCTAssertEqual(decoded->payload.handshake.numChildren, 4);
    XCTAssertEqual(decoded->payload.handshake.pid, 1234);
}

// The first successful parse is kept: later reads return the same address, and what a caller changed there is
// still there, so the message was not parsed again.
- (void)testDecodedIsParsedOnceAndKeptAtOneAddress {
    iTermMessageBoxTestBoxObject box = [self boxWithData:[self handshakeWithVersion:3 numberOfChildren:4 pid:1234]
                                          fileDescriptor:nil];
    iTermMultiServerServerOriginatedMessage *first = box.decoded;
    XCTAssertTrue(first != NULL);
    if (!first) {
        return;
    }
    first->payload.handshake.pid = 999;
    iTermMultiServerServerOriginatedMessage *second = box.decoded;
    XCTAssertTrue(second == first);
    if (second) {
        XCTAssertEqual(second->payload.handshake.pid, 999);
    }
}

// Bytes that do not start with the type's tag, and a real message cut short by one byte, both decode to nil, on
// every read.
- (void)testMalformedMessageDecodesToNilEveryTime {
    iTermMessageBoxTestBoxObject garbageBox = [self boxWithData:[self wrongTag] fileDescriptor:nil];
    XCTAssertTrue(garbageBox.decoded == NULL);
    XCTAssertTrue(garbageBox.decoded == NULL);

    NSData *handshake = [self handshakeWithVersion:3 numberOfChildren:4 pid:1234];
    NSData *truncated = [handshake subdataWithRange:NSMakeRange(0, handshake.length - 1)];
    iTermMessageBoxTestBoxObject truncatedBox = [self boxWithData:truncated fileDescriptor:nil];
    XCTAssertTrue(truncatedBox.decoded == NULL);
    XCTAssertTrue(truncatedBox.decoded == NULL);
}

// An empty message decodes as a handshake whose fields are all zero. The protocol's parser reports a tag that
// the message is too short to hold as success (iTermClientServerProtocolErrorTagTruncated is 0), and leaves each
// field as the zero it was set to.
- (void)testEmptyMessageDecodesAsAHandshakeOfZeros {
    iTermMessageBoxTestBoxObject box = [self boxWithData:[NSData data] fileDescriptor:nil];
    iTermMultiServerServerOriginatedMessage *decoded = box.decoded;
    XCTAssertTrue(decoded != NULL);
    if (!decoded) {
        return;
    }
    XCTAssertEqual(decoded->type, iTermMultiServerRPCTypeHandshake);
    XCTAssertEqual(decoded->payload.handshake.protocolVersion, 0);
    XCTAssertEqual(decoded->payload.handshake.numChildren, 0);
    XCTAssertEqual(decoded->payload.handshake.pid, 0);
}

- (void)testDecodesAChildReport {
    char *argv[] = { (char *)"login", (char *)"-fp", (char *)"user" };
    char *envp[] = { (char *)"TERM=xterm", (char *)"LANG=C" };
    iTermMultiServerServerOriginatedMessage message;
    memset(&message, 0, sizeof(message));
    message.type = iTermMultiServerRPCTypeReportChild;
    message.payload.reportChild.isLast = 1;
    message.payload.reportChild.pid = 4321;
    message.payload.reportChild.path = "/usr/bin/login";
    message.payload.reportChild.argv = argv;
    message.payload.reportChild.argc = 3;
    message.payload.reportChild.envp = envp;
    message.payload.reportChild.envc = 2;
    message.payload.reportChild.isUTF8 = 1;
    message.payload.reportChild.pwd = "/tmp";
    message.payload.reportChild.terminated = 0;
    message.payload.reportChild.tty = "/dev/ttys123";
    message.payload.reportChild.cloneState = "state";
    NSData *data = [self encodedServerMessage:&message];

    iTermMessageBoxTestBoxObject box = [self boxWithData:data fileDescriptor:@(_readFD)];
    iTermMultiServerServerOriginatedMessage *decoded = box.decoded;
    XCTAssertTrue(decoded != NULL);
    if (!decoded) {
        return;
    }
    XCTAssertEqual(decoded->type, iTermMultiServerRPCTypeReportChild);
    const iTermMultiServerReportChild *child = &decoded->payload.reportChild;
    XCTAssertEqual(child->isLast, 1);
    XCTAssertEqual(child->pid, 4321);
    XCTAssertEqualObjects(@(child->path), @"/usr/bin/login");
    XCTAssertEqual(child->argc, 3);
    if (child->argc == 3) {
        XCTAssertEqualObjects(@(child->argv[0]), @"login");
        XCTAssertEqualObjects(@(child->argv[1]), @"-fp");
        XCTAssertEqualObjects(@(child->argv[2]), @"user");
    }
    XCTAssertEqual(child->envc, 2);
    if (child->envc == 2) {
        XCTAssertEqualObjects(@(child->envp[0]), @"TERM=xterm");
        XCTAssertEqualObjects(@(child->envp[1]), @"LANG=C");
    }
    XCTAssertEqual(child->isUTF8, 1);
    XCTAssertEqualObjects(@(child->pwd), @"/tmp");
    XCTAssertEqual(child->terminated, 0);
    XCTAssertEqualObjects(@(child->tty), @"/dev/ttys123");
    XCTAssertTrue(child->cloneState != NULL);
    if (child->cloneState) {
        XCTAssertEqualObjects(@(child->cloneState), @"state");
    }
    XCTAssertEqual(child->fd, _readFD);
}

#pragma mark - The file descriptor

// A successful launch response needs the descriptor that came with the message, which the box puts where the
// parser looks for a descriptor received over the socket.
- (void)testLaunchResponseCarriesTheMessagesFileDescriptor {
    iTermMessageBoxTestBoxObject box = [self boxWithData:[self launchResponseWithPID:77] fileDescriptor:@(_readFD)];
    iTermMultiServerServerOriginatedMessage *decoded = box.decoded;
    XCTAssertTrue(decoded != NULL);
    if (!decoded) {
        return;
    }
    XCTAssertEqual(decoded->type, iTermMultiServerRPCTypeLaunch);
    XCTAssertEqual(decoded->payload.launch.status, 0);
    XCTAssertEqual(decoded->payload.launch.pid, 77);
    XCTAssertEqual(decoded->payload.launch.uniqueId, 1234ULL);
    XCTAssertEqualObjects(@(decoded->payload.launch.tty), @"/dev/ttys999");
    XCTAssertEqual(decoded->payload.launch.fd, _readFD);
}

- (void)testLaunchResponseWithoutAFileDescriptorDoesNotDecode {
    iTermMessageBoxTestBoxObject box = [self boxWithData:[self launchResponseWithPID:77] fileDescriptor:nil];
    XCTAssertTrue(box.decoded == NULL);
}

// The descriptor is converted as -[NSNumber intValue] converts: a value wider than 32 bits keeps its low 32 bits.
- (void)testFileDescriptorWiderThan32BitsKeepsItsLow32Bits {
    NSNumber *wide = @((1LL << 32) + _readFD);
    iTermMessageBoxTestBoxObject box = [self boxWithData:[self launchResponseWithPID:77] fileDescriptor:wide];
    iTermMultiServerServerOriginatedMessage *decoded = box.decoded;
    XCTAssertTrue(decoded != NULL);
    if (decoded) {
        XCTAssertEqual(decoded->payload.launch.fd, _readFD);
    }
}

// Any descriptor the message has is passed along, including descriptor 0. Nothing is closed: the box's message
// gave up ownership of the descriptor when the box read it.
- (void)testFileDescriptorZeroIsPassedAlong {
    iTermMessageBoxTestBoxObject box = [self boxWithData:[self launchResponseWithPID:77] fileDescriptor:@0];
    iTermMultiServerServerOriginatedMessage *decoded = box.decoded;
    XCTAssertTrue(decoded != NULL);
    if (decoded) {
        XCTAssertEqual(decoded->payload.launch.fd, 0);
    }
}

// Making the box reads the message's descriptor, which takes ownership of it from the message, so the message
// does not close it when it is deallocated, and neither does the box. The client that reads the message closes
// it or hands it on.
- (void)testTakesOwnershipOfTheMessagesFileDescriptor {
    __weak iTermMessageBoxTestBoxObject weakBox = nil;
    __weak iTermMessageBoxTestMessageObject weakMessage = nil;
    @autoreleasepool {
        iTermMessageBoxTestMessageObject message = [self newMessageWithData:[self launchResponseWithPID:77]
                                                             fileDescriptor:@(_readFD)];
        weakMessage = message;
        iTermMessageBoxTestBoxObject box = [self boxWithMessage:message];
        weakBox = box;
        XCTAssertTrue(box.decoded != NULL);
    }
    XCTAssertNil(weakBox);
    XCTAssertNil(weakMessage);
    XCTAssertTrue([self readEndIsOpen]);
}

#pragma mark - Deallocation

// Each box holds one initialized protocol message, which the protocol counts per thread, and frees it when it is
// deallocated, whether or not it was decoded.
- (void)testDeallocatingTheBoxFreesItsCopyOfTheMessage {
    const long before = iTermClientServerProtocolLiveMessageCountOnCurrentThread();
    __weak iTermMessageBoxTestBoxObject weakBox = nil;
    @autoreleasepool {
        iTermMessageBoxTestBoxObject box = [self boxWithData:[self handshakeWithVersion:3 numberOfChildren:4 pid:1234]
                                              fileDescriptor:nil];
        weakBox = box;
        XCTAssertEqual(iTermClientServerProtocolLiveMessageCountOnCurrentThread(), before + 1);
        XCTAssertTrue(box.decoded != NULL);
        XCTAssertEqual(iTermClientServerProtocolLiveMessageCountOnCurrentThread(), before + 1);
    }
    XCTAssertNil(weakBox);
    XCTAssertEqual(iTermClientServerProtocolLiveMessageCountOnCurrentThread(), before);
}

- (void)testDeallocatingAfterAFailedDecodeFreesItsCopyOfTheMessage {
    const long before = iTermClientServerProtocolLiveMessageCountOnCurrentThread();
    __weak iTermMessageBoxTestBoxObject weakBox = nil;
    @autoreleasepool {
        iTermMessageBoxTestBoxObject box = [self boxWithData:[self wrongTag] fileDescriptor:nil];
        weakBox = box;
        XCTAssertTrue(box.decoded == NULL);
        XCTAssertEqual(iTermClientServerProtocolLiveMessageCountOnCurrentThread(), before + 1);
    }
    XCTAssertNil(weakBox);
    XCTAssertEqual(iTermClientServerProtocolLiveMessageCountOnCurrentThread(), before);
}

@end

NS_ASSUME_NONNULL_END
