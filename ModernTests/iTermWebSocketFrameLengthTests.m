//
//  iTermWebSocketFrameLengthTests.m
//  ModernTests
//
//  A WebSocket frame may give its payload length in 64 bits, and RFC 6455
//  section 5.2 requires the most significant bit of that length to be 0. A
//  frame whose 64-bit length has the top bit set is a protocol error: it must
//  never be read as a negative length, and the connection that receives it is
//  closed. These tests feed such frames, as bytes in memory, to the frame
//  parser, the frame builder and a connection whose socket is replaced by a
//  fake.
//
//  No test here hands a negative length to code that would copy that many
//  bytes: the parser is driven through a data source that refuses negative
//  requests, and the builder and the connection only get lengths that the
//  builder's bounds check turns into a request for more data.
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

// The header of a masked binary frame with FIN set whose payload length is
// given in 64 bits: two bytes, the eight-byte length in network order, and a
// four-byte masking key. No payload follows.
//
// The masking key's bytes, read as frames, are two complete unmasked pings
// with empty payloads. A builder that dropped the rejected length and went
// on parsing would report them as frames instead of reporting an error.
static NSData *iTermFrameLengthTestHeader(uint64_t length) {
    NSMutableData *data = [NSMutableData data];
    const uint8_t start[] = { 0x82, 0xff };
    [data appendBytes:start length:sizeof(start)];
    for (int shift = 56; shift >= 0; shift -= 8) {
        uint8_t byte = (length >> shift) & 0xff;
        [data appendBytes:&byte length:1];
    }
    const uint8_t mask[] = { 0x89, 0x00, 0x89, 0x00 };
    [data appendBytes:mask length:sizeof(mask)];
    return data;
}

// A complete masked ping frame with an empty payload.
static NSData *iTermFrameLengthTestPing(void) {
    const uint8_t ping[] = { 0x89, 0x80, 0x00, 0x00, 0x00, 0x00 };
    return [NSData dataWithBytes:ping length:sizeof(ping)];
}

#pragma mark - Fake connection

// A stand-in HTTP connection whose first read returns a fixed blob of frames.
// Its second read blocks, as a read from a quiet client would, until the
// connection is closed, and then reports end of file. So the connection
// terminates only if it closes itself.
@interface iTermFrameLengthFakeConnection : iTermHTTPConnection
@end

@implementation iTermFrameLengthFakeConnection {
    NSMutableData *_frames;
    BOOL _delivered;
    dispatch_semaphore_t _closed;
}

- (instancetype)initWithFrames:(NSData *)frames {
    // /dev/null keeps the superclass's stream setup inert; all I/O is
    // overridden below.
    int fd = open("/dev/null", O_WRONLY);
    self = [super initWithFileDescriptor:fd clientAddress:nil euid:nil];
    if (self) {
        _frames = [frames mutableCopy];
        _closed = dispatch_semaphore_create(0);
    }
    return self;
}

- (NSMutableData *)readSynchronously {
    if (!_delivered) {
        _delivered = YES;
        return _frames;
    }
    dispatch_semaphore_wait(_closed, DISPATCH_TIME_FOREVER);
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

- (void)closeConnection {
    [super closeConnection];
    dispatch_semaphore_signal(_closed);
}

@end

@interface iTermFrameLengthDelegate : NSObject <iTermWebSocketConnectionDelegate>
@property (nonatomic) NSInteger framesRead;
@property (nonatomic, copy) void (^onTerminate)(void);
@end

@implementation iTermFrameLengthDelegate

- (void)webSocketConnectionDidTerminate:(iTermWebSocketConnection *)webSocketConnection {
    if (self.onTerminate) {
        void (^block)(void) = self.onTerminate;
        self.onTerminate = nil;
        block();
    }
}

- (void)webSocketConnection:(iTermWebSocketConnection *)webSocketConnection didReadFrame:(iTermWebSocketFrame *)frame {
    self.framesRead += 1;
}

@end

#pragma mark - Tests

@interface iTermWebSocketFrameLengthTests : XCTestCase
@end

@implementation iTermWebSocketFrameLengthTests

// Parses `bytes` with +frameWithDataSource: through a data source that serves
// the bytes in order, records the size of every request in `requests`, and
// answers NULL for a request it cannot satisfy, including any negative one.
- (iTermWebSocketFrame *)frameFromBytes:(NSData *)bytes requests:(NSMutableArray<NSNumber *> *)requests {
    NSMutableData *buffer = [bytes mutableCopy];
    __block int64_t offset = 0;
    return [iTermWebSocketFrame frameWithDataSource:^unsigned char *(int64_t bytesWanted) {
        [requests addObject:@(bytesWanted)];
        if (bytesWanted < 0 || bytesWanted > (int64_t)buffer.length - offset) {
            return NULL;
        }
        unsigned char *result = (unsigned char *)buffer.mutableBytes + offset;
        offset += bytesWanted;
        return result;
    }];
}

// Checks that parsing a frame with this 64-bit length ends without a frame
// and without asking for a negative number of payload bytes.
- (void)assertLengthIsRejected:(uint64_t)length {
    NSMutableArray<NSNumber *> *requests = [NSMutableArray array];
    iTermWebSocketFrame *frame = [self frameFromBytes:iTermFrameLengthTestHeader(length) requests:requests];
    XCTAssertNil(frame, @"length 0x%016llx", length);
    for (NSNumber *request in requests) {
        XCTAssertGreaterThanOrEqual(request.longLongValue, 0,
                                    @"length 0x%016llx led to a request for %@ bytes (all requests: %@)",
                                    length, request, requests);
    }
}

// Lengths that read as -1 and -14 as a signed number. The builder's bounds
// check lets a request for these through, and a copy of that many bytes
// would follow.
- (void)testParserNeverRequestsANegativePayloadForSmallNegativeLengths {
    [self assertLengthIsRejected:0xffffffffffffffffULL];
    [self assertLengthIsRejected:0xfffffffffffffff2ULL];
}

// Lengths that read as -15 and as the most negative 64-bit number. The
// builder's bounds check turns these into a wait for more data.
- (void)testParserNeverRequestsANegativePayloadForLargeNegativeLengths {
    [self assertLengthIsRejected:0xfffffffffffffff1ULL];
    [self assertLengthIsRejected:0x8000000000000000ULL];
}

// A guard: the largest length the protocol allows is a request for that many
// payload bytes, not an error. No upper limit applies.
- (void)testParserRequestsTheLargestAllowedLength {
    NSMutableArray<NSNumber *> *requests = [NSMutableArray array];
    iTermWebSocketFrame *frame = [self frameFromBytes:iTermFrameLengthTestHeader(0x7fffffffffffffffULL)
                                             requests:requests];
    XCTAssertNil(frame);
    XCTAssertEqualObjects(requests.lastObject, @(INT64_MAX), @"All requests: %@", requests);
}

// Feeds `data` to a new frame builder and returns, in order, "error" for each
// protocol error it reports and "frame" for each frame.
- (NSArray<NSString *> *)eventsFromBuilderFedData:(NSData *)data {
    iTermWebSocketFrameBuilder *builder = [[iTermWebSocketFrameBuilder alloc] init];
    NSMutableArray<NSString *> *events = [NSMutableArray array];
    [builder addData:data frame:^(iTermWebSocketFrame *frame, BOOL *stop) {
        [events addObject:frame ? @"frame" : @"error"];
    }];
    return events;
}

// The builder reports a protocol error for a frame whose length has its top
// bit set, and reads nothing after it. Before, it waited for more data for
// ever, buffering everything the client sent.
- (void)testBuilderReportsErrorForLengthWithTopBitSet {
    for (NSNumber *length in @[ @0x8000000000000000ULL, @0xfffffffffffffff1ULL ]) {
        NSMutableData *data = [iTermFrameLengthTestHeader(length.unsignedLongLongValue) mutableCopy];
        [data appendData:iTermFrameLengthTestPing()];
        XCTAssertEqualObjects([self eventsFromBuilderFedData:data], (@[ @"error" ]),
                              @"length 0x%016llx", length.unsignedLongLongValue);
    }
}

// A guard: a frame that says it is larger than the data so far is waited for,
// and nothing is reported yet.
- (void)testBuilderWaitsForTheRestOfALargeFrame {
    NSMutableData *data = [iTermFrameLengthTestHeader(1000) mutableCopy];
    [data appendData:iTermFrameLengthTestPing()];
    XCTAssertEqualObjects([self eventsFromBuilderFedData:data], (@[]));
}

// A client sends a frame whose length has its top bit set. The connection
// closes itself instead of waiting for the client.
- (void)testConnectionClosesOnLengthWithTopBitSet {
    NSMutableData *frames = [iTermFrameLengthTestHeader(0x8000000000000000ULL) mutableCopy];
    [frames appendData:iTermFrameLengthTestPing()];
    iTermFrameLengthFakeConnection *fake = [[iTermFrameLengthFakeConnection alloc] initWithFrames:frames];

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
    iTermFrameLengthDelegate *delegate = [[iTermFrameLengthDelegate alloc] init];
    dispatch_queue_t delegateQueue = dispatch_queue_create("test.ws.framelength.delegate", NULL);
    XCTestExpectation *terminated = [self expectationWithDescription:@"connection terminated"];
    delegate.onTerminate = ^{
        [terminated fulfill];
    };
    conn.delegate = delegate;
    conn.delegateQueue = delegateQueue;

    [conn handleRequest:request completion:^{}];

    // The timeout is generous because the test proves that the connection
    // closes, not how fast.
    [self waitForExpectations:@[ terminated ] timeout:10];

    __block NSInteger framesRead = 0;
    dispatch_sync(delegateQueue, ^{
        framesRead = delegate.framesRead;
    });
    XCTAssertEqual(framesRead, 0, @"The ping after the bad frame is not read");
    (void)fake;
    (void)conn;
}

@end
