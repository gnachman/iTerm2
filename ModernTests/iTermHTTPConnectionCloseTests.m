//
//  iTermHTTPConnectionCloseTests.m
//  ModernTests
//
//  When the API server closes or aborts a connection, the client must see end
//  of file at once, without having to send anything first. The connection's
//  reader runs on the connection's queue and holds the socket's stream while it
//  waits in poll(), so releasing the stream alone neither closes the socket nor
//  wakes the reader. These tests check that the client sees end of file while
//  the connection's queue is still occupied, that an aborted WebSocket client
//  reads end of file, and that a client which starts the closing handshake
//  still receives the server's close frame before end of file.
//

#import <XCTest/XCTest.h>

#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

#import "iTermHTTPConnection.h"
#import "iTermWebSocketConnection.h"

// The delegate and delegate queue are weak on iTermWebSocketConnection, so the
// tests keep strong references to an instance of this class for their duration.
@interface iTermHTTPConnectionCloseTestsDelegate : NSObject <iTermWebSocketConnectionDelegate>
@end

@implementation iTermHTTPConnectionCloseTestsDelegate
- (void)webSocketConnectionDidTerminate:(iTermWebSocketConnection *)webSocketConnection {
}
- (void)webSocketConnection:(iTermWebSocketConnection *)webSocketConnection didReadFrame:(iTermWebSocketFrame *)frame {
}
@end

@interface iTermHTTPConnectionCloseTests : XCTestCase
@end

@implementation iTermHTTPConnectionCloseTests {
    int _peer;
    iTermHTTPConnectionCloseTestsDelegate *_delegate;
    dispatch_queue_t _delegateQueue;
}

- (void)setUp {
    [super setUp];
    _peer = -1;
}

- (void)tearDown {
    // Closing the client's end wakes any reader that is still waiting on the
    // server's end, so no reader thread outlives the test.
    if (_peer >= 0) {
        close(_peer);
        _peer = -1;
    }
    [super tearDown];
}

// Makes a connected pair of Unix domain sockets. The server's end is returned
// and the client's end is stored in _peer.
- (int)makeSocketPair {
    int fds[2];
    XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, fds), 0, @"socketpair failed: %s", strerror(errno));
    _peer = fds[1];
    return fds[0];
}

// Waits up to timeoutMillis for the client's end to become readable and
// returns whether it did. A passing test returns at once; the timeout only
// bounds how long a failing test takes.
- (BOOL)peerReadableWithin:(int)timeoutMillis {
    struct pollfd pfd = { .fd = _peer, .events = POLLIN, .revents = 0 };
    int rc;
    do {
        rc = poll(&pfd, 1, timeoutMillis);
    } while (rc == -1 && errno == EINTR);
    return rc > 0;
}

// Reads from the client's end until end of file, an error, or a read that
// does not become ready within timeoutMillis. Returns the bytes read and sets
// *sawEOF to whether a read returned 0.
- (NSData *)readPeerUntilEOFWithTimeout:(int)timeoutMillis sawEOF:(BOOL *)sawEOF {
    NSMutableData *result = [NSMutableData data];
    *sawEOF = NO;
    while ([self peerReadableWithin:timeoutMillis]) {
        char buffer[4096];
        const ssize_t n = read(_peer, buffer, sizeof(buffer));
        if (n == 0) {
            *sawEOF = YES;
            break;
        }
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            break;
        }
        [result appendBytes:buffer length:n];
    }
    return result;
}

// Reads from the client's end until the end of the HTTP response headers.
- (NSData *)readPeerResponseHeaders {
    NSMutableData *result = [NSMutableData data];
    NSData *terminator = [@"\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding];
    while ([result rangeOfData:terminator options:0 range:NSMakeRange(0, result.length)].location == NSNotFound) {
        if (![self peerReadableWithin:10000]) {
            return nil;
        }
        char c;
        if (read(_peer, &c, 1) != 1) {
            return nil;
        }
        [result appendBytes:&c length:1];
    }
    return result;
}

- (void)writeToPeer:(const uint8_t *)bytes length:(size_t)length {
    XCTAssertEqual(write(_peer, bytes, length), (ssize_t)length, @"write to peer failed: %s", strerror(errno));
}

// Sends a WebSocket upgrade request from the client's end and has the server
// read it, as the API server does, which also starts the server's deadline
// for the response.
- (NSURLRequest *)sendAndReadUpgradeRequestOn:(iTermHTTPConnection *)http {
    NSString *requestString =
        @"GET / HTTP/1.1\r\n"
        @"Host: localhost\r\n"
        @"Origin: ws://localhost/\r\n"
        @"Upgrade: websocket\r\n"
        @"Connection: Upgrade\r\n"
        @"Sec-WebSocket-Protocol: api.iterm2.com\r\n"
        @"Sec-WebSocket-Version: 13\r\n"
        @"Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"
        @"X-iTerm2-Library-Version: python 0.24\r\n"
        @"\r\n";
    NSData *requestData = [requestString dataUsingEncoding:NSUTF8StringEncoding];
    [self writeToPeer:requestData.bytes length:requestData.length];
    __block NSURLRequest *request = nil;
    dispatch_sync(http.queue, ^{
        request = [http readRequest];
    });
    XCTAssertNotNil(request, @"the server should read the upgrade request");
    return request;
}

// Reads the server's response headers on the client's end and checks that
// they are a 101 response.
- (void)expectSwitchingProtocolsResponse {
    NSData *headers = [self readPeerResponseHeaders];
    XCTAssertNotNil(headers, @"the client should receive the upgrade response");
    NSString *headerString = [[NSString alloc] initWithData:headers encoding:NSISOLatin1StringEncoding];
    XCTAssertTrue([headerString hasPrefix:@"HTTP/1.1 101 "], @"unexpected response: %@", headerString);
}

// Makes an HTTP connection over a socket pair and takes it through a request
// and a 101 response, after which reads on it wait without a deadline, as
// they do for an upgraded WebSocket.
- (iTermHTTPConnection *)openUpgradedHTTPConnection {
    const int fd = [self makeSocketPair];
    iTermHTTPConnection *http = [[iTermHTTPConnection alloc] initWithFileDescriptor:fd
                                                                      clientAddress:nil
                                                                               euid:nil];
    [self sendAndReadUpgradeRequestOn:http];
    __block BOOL sent = NO;
    dispatch_sync(http.queue, ^{
        sent = [http sendResponseWithCode:101 reason:@"Switching Protocols" headers:@{}];
    });
    XCTAssertTrue(sent, @"the server should send the 101 response");
    [self expectSwitchingProtocolsResponse];
    return http;
}

// Makes a WebSocket connection over a socket pair, performs the upgrade, and
// reads the 101 response on the client's end so that only frames follow.
- (iTermWebSocketConnection *)openWebSocketConnection {
    const int fd = [self makeSocketPair];
    iTermHTTPConnection *http = [[iTermHTTPConnection alloc] initWithFileDescriptor:fd
                                                                      clientAddress:nil
                                                                               euid:nil];
    NSURLRequest *request = [self sendAndReadUpgradeRequestOn:http];
    NSString *reason = nil;
    iTermWebSocketConnection *conn =
        [iTermWebSocketConnection newWebSocketConnectionForRequest:request
                                                       connection:http
                                                           reason:&reason];
    XCTAssertNotNil(conn, @"the upgrade should be accepted (reason=%@)", reason);
    _delegate = [[iTermHTTPConnectionCloseTestsDelegate alloc] init];
    _delegateQueue = dispatch_queue_create("com.iterm2.test.http-close.delegate", NULL);
    conn.delegate = _delegate;
    conn.delegateQueue = _delegateQueue;
    [conn handleRequest:request completion:^{}];
    [self expectSwitchingProtocolsResponse];
    return conn;
}

// The connection's reader occupies the connection's queue while it waits for
// input. With that queue occupied, -closeConnection must still give the client
// end of file before it returns, without the client writing anything. The
// test occupies the queue with a block that waits on a semaphore, which is
// deterministic, instead of racing a real reader into poll().
- (void)testCloseConnectionGivesPeerEndOfFileWhileQueueIsOccupied {
    iTermHTTPConnection *conn = [self openUpgradedHTTPConnection];
    dispatch_semaphore_t occupying = dispatch_semaphore_create(0);
    dispatch_semaphore_t release = dispatch_semaphore_create(0);
    dispatch_async(conn.queue, ^{
        dispatch_semaphore_signal(occupying);
        dispatch_semaphore_wait(release, DISPATCH_TIME_FOREVER);
    });
    dispatch_semaphore_wait(occupying, DISPATCH_TIME_FOREVER);

    [conn closeConnection];

    // A zero timeout: the end of file must already be there.
    const BOOL readable = [self peerReadableWithin:0];
    char c;
    const ssize_t n = readable ? read(_peer, &c, 1) : -1;
    dispatch_semaphore_signal(release);

    XCTAssertTrue(readable, @"the client should see end of file as soon as the connection is closed");
    XCTAssertEqual(n, 0, @"the client should read end of file, not data or an error");
}

// A real reader waiting in -readSynchronously must return once the connection
// is closed, without the client writing anything.
- (void)testCloseConnectionWakesReader {
    iTermHTTPConnection *conn = [self openUpgradedHTTPConnection];
    // Give the reader one byte first so that it is known to be running and
    // looping back to wait for more.
    const uint8_t byte = 'x';
    [self writeToPeer:&byte length:1];

    dispatch_semaphore_t gotFirst = dispatch_semaphore_create(0);
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    __block NSData *first = nil;
    __block NSData *second = [NSData data];
    dispatch_async(conn.queue, ^{
        first = [conn readSynchronously];
        dispatch_semaphore_signal(gotFirst);
        second = [conn readSynchronously];
        dispatch_semaphore_signal(finished);
    });
    dispatch_semaphore_wait(gotFirst, DISPATCH_TIME_FOREVER);
    XCTAssertEqualObjects(first, [NSData dataWithBytes:&byte length:1]);

    [conn closeConnection];

    // A passing test returns at once; the timeout only bounds a failing one.
    const long timedOut = dispatch_semaphore_wait(finished,
                                                  dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    XCTAssertEqual(timedOut, 0, @"the reader should return after the connection is closed");
    if (!timedOut) {
        XCTAssertNil(second, @"the reader should report end of file");
    }
    BOOL sawEOF = NO;
    NSData *data = [self readPeerUntilEOFWithTimeout:5000 sawEOF:&sawEOF];
    XCTAssertEqual(data.length, 0u);
    XCTAssertTrue(sawEOF, @"the client should see end of file");
}

// A client that sends a continuation frame with no frame before it is aborted
// by the server. The client, which then only reads, must see end of file.
- (void)testAbortedWebSocketClientReadsEndOfFile {
    iTermWebSocketConnection *conn = [self openWebSocketConnection];

    // FIN with the continuation opcode, masked, zero-length payload, 4 mask bytes.
    const uint8_t continuation[] = { 0x80, 0x80, 0x00, 0x00, 0x00, 0x00 };
    [self writeToPeer:continuation length:sizeof(continuation)];

    BOOL sawEOF = NO;
    NSData *data = [self readPeerUntilEOFWithTimeout:5000 sawEOF:&sawEOF];
    XCTAssertEqual(data.length, 0u, @"the server should send nothing before closing");
    XCTAssertTrue(sawEOF, @"the aborted client should see end of file without writing anything");
    (void)conn;
}

// A client that starts the closing handshake must receive the server's close
// frame before end of file. Closing the socket right after queueing the close
// frame would lose it.
- (void)testClientInitiatedCloseReceivesCloseFrameBeforeEndOfFile {
    iTermWebSocketConnection *conn = [self openWebSocketConnection];

    // FIN with the close opcode, masked, zero-length payload, 4 mask bytes.
    const uint8_t close[] = { 0x88, 0x80, 0x00, 0x00, 0x00, 0x00 };
    [self writeToPeer:close length:sizeof(close)];

    BOOL sawEOF = NO;
    NSData *data = [self readPeerUntilEOFWithTimeout:5000 sawEOF:&sawEOF];
    // The server's close frame: FIN with the close opcode, unmasked, no payload.
    const uint8_t expected[] = { 0x88, 0x00 };
    XCTAssertEqualObjects(data, [NSData dataWithBytes:expected length:sizeof(expected)],
                          @"the client should receive exactly the server's close frame");
    XCTAssertTrue(sawEOF, @"the client should see end of file after the close frame");
    (void)conn;
}

@end
