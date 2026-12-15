//
//  iTermWebSocketFragmentationTests.m
//  ModernTests
//
//  RFC 6455 section 5.4 lets a client split one message into frames: a first
//  text or binary frame with FIN clear, zero or more continuation frames with
//  FIN clear, and a final continuation frame with FIN set. Control frames may
//  arrive between the fragments and must be handled when they arrive. These
//  tests feed such frames, as bytes in memory, to the frame builder and to a
//  WebSocket connection whose socket is replaced by a fake.
//

#import <XCTest/XCTest.h>

#include <fcntl.h>
#include <unistd.h>

#import "iTermHTTPConnection.h"
#import "iTermWebSocketConnection.h"
#import "iTermWebSocketFrame.h"

// The frame builder is written in Swift, and these tests cannot import the
// header Swift generates, so they declare the part of its interface they use.
@interface iTermWebSocketFrameBuilder : NSObject
- (void)addData:(NSData *)data frame:(void (^)(iTermWebSocketFrame *, BOOL *))frameBlock;
@end

// Encodes one frame the way a client must send it: masked, with a payload
// shorter than 126 bytes so the length fits in the second byte.
static NSData *iTermFragmentationTestFrame(BOOL fin, uint8_t opcode, NSString *payloadString) {
    NSData *payload = [payloadString dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t mask[4] = { 0x11, 0x22, 0x33, 0x44 };
    NSMutableData *data = [NSMutableData data];
    uint8_t byte = (fin ? 0x80 : 0x00) | (opcode & 0x0f);
    [data appendBytes:&byte length:1];
    byte = 0x80 | (uint8_t)payload.length;
    [data appendBytes:&byte length:1];
    [data appendBytes:mask length:4];
    const uint8_t *bytes = payload.bytes;
    for (NSUInteger i = 0; i < payload.length; i++) {
        uint8_t masked = bytes[i] ^ mask[i & 3];
        [data appendBytes:&masked length:1];
    }
    return data;
}

// Describes a frame as "opcode/fin/payload" so a whole sequence of frames can
// be compared with one assertion. A nil frame, which the builder reports for a
// protocol error, is described as "error".
static NSString *iTermFragmentationTestDescription(iTermWebSocketFrame *frame) {
    if (!frame) {
        return @"error";
    }
    NSString *payload = [[NSString alloc] initWithData:frame.payload encoding:NSUTF8StringEncoding];
    return [NSString stringWithFormat:@"%d/%@/%@", (int)frame.opcode, frame.fin ? @"fin" : @"more", payload];
}

#pragma mark - Fake connection

// A stand-in HTTP connection whose first read returns a fixed blob of frames
// and whose second read reports end of file. The connection parses the whole
// blob before it handles the end of file, because both are queued in order on
// its serial queue, so the delegate sees every frame the blob produces and
// then exactly one termination. Writes, such as the pong for a ping, are
// dropped.
@interface iTermFragmentationFakeConnection : iTermHTTPConnection
@end

@implementation iTermFragmentationFakeConnection {
    NSMutableData *_frames;
    BOOL _delivered;
}

- (instancetype)initWithFrames:(NSData *)frames {
    // /dev/null keeps the superclass's stream setup inert; all I/O is
    // overridden below.
    int fd = open("/dev/null", O_WRONLY);
    self = [super initWithFileDescriptor:fd clientAddress:nil euid:nil];
    if (self) {
        _frames = [frames mutableCopy];
    }
    return self;
}

- (NSMutableData *)readSynchronously {
    if (!_delivered) {
        _delivered = YES;
        return _frames;
    }
    return nil;
}

- (BOOL)sendResponseWithCode:(int)code reason:(NSString *)reason headers:(NSDictionary *)headers {
    return YES;
}

- (void)writeAsynchronously:(dispatch_data_t)data
                      queue:(dispatch_queue_t)queue
                 completion:(void (^)(bool done, dispatch_data_t _Nullable data, int error))completion {
    dispatch_async(queue, ^{
        completion(true, nil, 0);
    });
}

@end

// Records, in order, each frame the connection delivers and its termination.
// Every callback runs on one serial delegate queue, so the order is the order
// in which the connection produced the events.
@interface iTermFragmentationDelegate : NSObject <iTermWebSocketConnectionDelegate>
@property (nonatomic, readonly) NSMutableArray<NSString *> *events;
@property (nonatomic, copy) void (^onTerminate)(void);
@end

@implementation iTermFragmentationDelegate

- (instancetype)init {
    self = [super init];
    if (self) {
        _events = [NSMutableArray array];
    }
    return self;
}

- (void)webSocketConnectionDidTerminate:(iTermWebSocketConnection *)webSocketConnection {
    [_events addObject:@"terminated"];
    if (self.onTerminate) {
        void (^block)(void) = self.onTerminate;
        self.onTerminate = nil;
        block();
    }
}

- (void)webSocketConnection:(iTermWebSocketConnection *)webSocketConnection didReadFrame:(iTermWebSocketFrame *)frame {
    [_events addObject:iTermFragmentationTestDescription(frame)];
}

@end

#pragma mark - Tests

@interface iTermWebSocketFragmentationTests : XCTestCase
@end

@implementation iTermWebSocketFragmentationTests

// Feeds each chunk to a new frame builder in its own call and returns the
// descriptions of the frames the builder reports, in order.
- (NSArray<NSString *> *)framesFromBuilderFedChunks:(NSArray<NSData *> *)chunks {
    iTermWebSocketFrameBuilder *builder = [[iTermWebSocketFrameBuilder alloc] init];
    NSMutableArray<NSString *> *frames = [NSMutableArray array];
    for (NSData *chunk in chunks) {
        [builder addData:chunk frame:^(iTermWebSocketFrame *frame, BOOL *stop) {
            [frames addObject:iTermFragmentationTestDescription(frame)];
        }];
    }
    return frames;
}

- (NSData *)concatenate:(NSArray<NSData *> *)chunks {
    NSMutableData *data = [NSMutableData data];
    for (NSData *chunk in chunks) {
        [data appendData:chunk];
    }
    return data;
}

// A text message in three fragments becomes one finished text frame whose
// payload is the fragments' payloads joined in order. A later unfragmented
// message is reported on its own, which shows that the builder forgot the
// finished message.
- (void)testBuilderJoinsFragmentedTextMessage {
    NSData *data = [self concatenate:@[
        iTermFragmentationTestFrame(NO, iTermWebSocketOpcodeText, @"Hel"),
        iTermFragmentationTestFrame(NO, iTermWebSocketOpcodeContinuation, @"lo, "),
        iTermFragmentationTestFrame(YES, iTermWebSocketOpcodeContinuation, @"world"),
        iTermFragmentationTestFrame(YES, iTermWebSocketOpcodeText, @"next"),
    ]];
    NSArray<NSString *> *frames = [self framesFromBuilderFedChunks:@[ data ]];
    XCTAssertEqualObjects(frames, (@[ @"1/fin/Hello, world", @"1/fin/next" ]));
}

// The fragments of a binary message arrive in separate reads. The builder
// keeps the unfinished message between calls and reports it once, when the
// final fragment arrives.
- (void)testBuilderJoinsBinaryMessageFragmentsFromSeparateReads {
    NSArray<NSData *> *chunks = @[
        iTermFragmentationTestFrame(NO, iTermWebSocketOpcodeBinary, @"ab"),
        iTermFragmentationTestFrame(NO, iTermWebSocketOpcodeContinuation, @"cd"),
        iTermFragmentationTestFrame(YES, iTermWebSocketOpcodeContinuation, @"ef"),
    ];
    NSArray<NSString *> *frames = [self framesFromBuilderFedChunks:chunks];
    XCTAssertEqualObjects(frames, (@[ @"2/fin/abcdef" ]));
}

// Control frames may arrive between the fragments of a message (RFC 6455
// section 5.4). Each one is reported when it arrives, ahead of the message it
// interrupted, and does not become part of that message.
- (void)testBuilderReportsControlFramesBetweenFragmentsWhenTheyArrive {
    NSData *data = [self concatenate:@[
        iTermFragmentationTestFrame(NO, iTermWebSocketOpcodeBinary, @"ab"),
        iTermFragmentationTestFrame(YES, iTermWebSocketOpcodePing, @"p1"),
        iTermFragmentationTestFrame(NO, iTermWebSocketOpcodeContinuation, @"cd"),
        iTermFragmentationTestFrame(YES, iTermWebSocketOpcodePong, @"p2"),
        iTermFragmentationTestFrame(YES, iTermWebSocketOpcodeContinuation, @"ef"),
    ]];
    NSArray<NSString *> *frames = [self framesFromBuilderFedChunks:@[ data ]];
    XCTAssertEqualObjects(frames, (@[ @"9/fin/p1", @"10/fin/p2", @"2/fin/abcdef" ]));
}

// A new text or binary message may not begin before the fragmented message
// in progress is finished (RFC 6455 section 5.4), so the builder reports a
// protocol error and stops reading.
- (void)testBuilderReportsErrorForNewMessageInsideFragmentedMessage {
    NSData *data = [self concatenate:@[
        iTermFragmentationTestFrame(NO, iTermWebSocketOpcodeText, @"first"),
        iTermFragmentationTestFrame(YES, iTermWebSocketOpcodeText, @"second"),
        iTermFragmentationTestFrame(YES, iTermWebSocketOpcodeContinuation, @"rest"),
    ]];
    NSArray<NSString *> *frames = [self framesFromBuilderFedChunks:@[ data ]];
    XCTAssertEqualObjects(frames, (@[ @"error" ]));
}

// Runs a WebSocket connection over a fake socket that delivers `frames` and
// then reports end of file, and returns what the delegate saw, in order.
- (NSArray<NSString *> *)eventsFromConnectionReceiving:(NSData *)frames {
    iTermFragmentationFakeConnection *fake = [[iTermFragmentationFakeConnection alloc] initWithFrames:frames];

    NSMutableURLRequest *request =
        [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"ws://localhost/"]];
    request.HTTPMethod = @"GET";
    request.allHTTPHeaderFields = @{
        @"host": @"localhost",
        @"origin": @"ws://localhost/",
        @"upgrade": @"websocket",
        @"connection": @"Upgrade",
        @"sec-websocket-protocol": @"api.iterm2.com",
        @"sec-websocket-version": @"13",
        @"sec-websocket-key": @"dGhlIHNhbXBsZSBub25jZQ==",
        @"x-iterm2-library-version": @"python 0.24",
    };
    NSString *reason = nil;
    iTermWebSocketConnection *conn =
        [iTermWebSocketConnection newWebSocketConnectionForRequest:request
                                                       connection:fake
                                                           reason:&reason];
    XCTAssertNotNil(conn, @"The upgrade request should be accepted (reason=%@)", reason);

    // The connection holds its delegate and delegate queue weakly, so these
    // locals keep them alive until the wait below ends.
    iTermFragmentationDelegate *delegate = [[iTermFragmentationDelegate alloc] init];
    dispatch_queue_t delegateQueue = dispatch_queue_create("test.ws.fragmentation.delegate", NULL);
    XCTestExpectation *terminated = [self expectationWithDescription:@"connection terminated"];
    delegate.onTerminate = ^{
        [terminated fulfill];
    };
    conn.delegate = delegate;
    conn.delegateQueue = delegateQueue;

    [conn handleRequest:request completion:^{}];

    // The timeout is generous because the test proves that the events happen
    // and in which order, not how fast.
    [self waitForExpectations:@[ terminated ] timeout:10];

    __block NSArray<NSString *> *events = nil;
    dispatch_sync(delegateQueue, ^{
        events = [delegate.events copy];
    });
    (void)fake;
    (void)conn;
    return events;
}

// A client sends a binary message in fragments with a ping between them. The
// connection answers the ping, delivers the joined message to its delegate,
// and stays open until the socket reports end of file.
- (void)testConnectionDeliversFragmentedMessageWithPingBetweenFragments {
    NSData *data = [self concatenate:@[
        iTermFragmentationTestFrame(NO, iTermWebSocketOpcodeBinary, @"ab"),
        iTermFragmentationTestFrame(YES, iTermWebSocketOpcodePing, @"p"),
        iTermFragmentationTestFrame(YES, iTermWebSocketOpcodeContinuation, @"cd"),
    ]];
    NSArray<NSString *> *events = [self eventsFromConnectionReceiving:data];
    XCTAssertEqualObjects(events, (@[ @"2/fin/abcd", @"terminated" ]));
}

// A continuation frame with no fragmented message in progress is a protocol
// error, so the connection closes without delivering anything.
- (void)testConnectionClosesOnContinuationWithoutMessage {
    NSData *data = [self concatenate:@[
        iTermFragmentationTestFrame(YES, iTermWebSocketOpcodeContinuation, @"cd"),
        iTermFragmentationTestFrame(YES, iTermWebSocketOpcodeBinary, @"after"),
    ]];
    NSArray<NSString *> *events = [self eventsFromConnectionReceiving:data];
    XCTAssertEqualObjects(events, (@[ @"terminated" ]));
}

@end
