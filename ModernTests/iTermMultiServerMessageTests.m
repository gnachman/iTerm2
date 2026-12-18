//
//  iTermMultiServerMessageTests.m
//  ModernTests
//
//  iTermMultiServerMessage holds the bytes of one message read from an iTermServer daemon socket and the file
//  descriptor that came with it, if any. Whoever reads -fileDescriptor takes ownership of the descriptor. When
//  the message is deallocated and nobody ever read -fileDescriptor, the message closes the descriptor itself, so
//  that a descriptor nobody wanted does not leak.
//
//  Each test gives the message the read end of a pipe. The read end is closed exactly when a one-byte write to
//  the write end fails with EPIPE (the write end has F_SETNOSIGPIPE, so no signal is raised). That stays true even
//  if another thread opens a file that reuses the read end's number, which a check with fcntl(F_GETFD) would not.
//

#import <XCTest/XCTest.h>
#import <errno.h>
#import <fcntl.h>
#import <unistd.h>

NS_ASSUME_NONNULL_BEGIN

// The class is found by name at run time and called through this protocol, so the tests do not depend on the
// language the class is written in or on its header.
@protocol iTermMultiServerMessageTestInterface <NSObject>
@property (nonatomic, readonly) NSData *data;
@property (nonatomic, readonly, nullable) NSNumber *fileDescriptor;
- (instancetype)initWithData:(NSData *)data fileDescriptor:(nullable NSNumber *)fileDescriptor;
@end

typedef id<iTermMultiServerMessageTestInterface> iTermMultiServerMessageTestObject;

@interface iTermMultiServerMessageTests : XCTestCase
@end

@implementation iTermMultiServerMessageTests {
    int _readFD;
    int _writeFD;
    // The read end is closed in -tearDown only when the test expects the message to have left it open, and
    // only if it is still open, so that a number another thread has reused since is never closed.
    BOOL _closeReadEndInTearDown;
}

- (void)setUp {
    [super setUp];
    int fds[2] = { -1, -1 };
    XCTAssertEqual(pipe(fds), 0, @"pipe failed with errno %d", errno);
    _readFD = fds[0];
    _writeFD = fds[1];
    XCTAssertEqual(fcntl(_writeFD, F_SETNOSIGPIPE, 1), 0, @"F_SETNOSIGPIPE failed with errno %d", errno);
    _closeReadEndInTearDown = NO;
}

- (void)tearDown {
    if (_closeReadEndInTearDown && [self readEndIsOpen]) {
        close(_readFD);
    }
    close(_writeFD);
    [super tearDown];
}

#pragma mark - Helpers

- (iTermMultiServerMessageTestObject)newMessageWithData:(NSData *)data fileDescriptor:(nullable NSNumber *)fileDescriptor {
    Class theClass = NSClassFromString(@"iTermMultiServerMessage");
    XCTAssertNotNil(theClass);
    return [(iTermMultiServerMessageTestObject)[theClass alloc] initWithData:data fileDescriptor:fileDescriptor];
}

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

// Makes a message holding the pipe's read end, lets `body` use it, and drops it inside an autorelease pool, then
// checks that the message was deallocated.
- (void)useMessageWithFileDescriptor:(nullable NSNumber *)fileDescriptor
                                body:(void (^)(iTermMultiServerMessageTestObject message))body {
    __weak iTermMultiServerMessageTestObject weakMessage = nil;
    @autoreleasepool {
        iTermMultiServerMessageTestObject message = [self newMessageWithData:[NSData data]
                                                              fileDescriptor:fileDescriptor];
        weakMessage = message;
        body(message);
        message = nil;
    }
    XCTAssertNil(weakMessage, @"the message outlived its last reference");
}

#pragma mark - Closing an unread descriptor

- (void)testUnreadDescriptorIsClosedWhenTheMessageIsDeallocated {
    [self useMessageWithFileDescriptor:@(_readFD) body:^(iTermMultiServerMessageTestObject message) {}];
    XCTAssertFalse([self readEndIsOpen]);
}

- (void)testDescriptorReadOnceIsLeftOpen {
    _closeReadEndInTearDown = YES;
    NSNumber *number = @(_readFD);
    [self useMessageWithFileDescriptor:number body:^(iTermMultiServerMessageTestObject message) {
        XCTAssertEqualObjects(message.fileDescriptor, number);
    }];
    XCTAssertTrue([self readEndIsOpen]);
}

- (void)testDescriptorReadTwiceIsLeftOpen {
    _closeReadEndInTearDown = YES;
    [self useMessageWithFileDescriptor:@(_readFD) body:^(iTermMultiServerMessageTestObject message) {
        XCTAssertEqual(message.fileDescriptor.intValue, self->_readFD);
        XCTAssertEqual(message.fileDescriptor.intValue, self->_readFD);
    }];
    XCTAssertTrue([self readEndIsOpen]);
}

// Key-value coding calls the getter, so a read by key also takes ownership.
- (void)testDescriptorReadByKeyValueCodingIsLeftOpen {
    _closeReadEndInTearDown = YES;
    [self useMessageWithFileDescriptor:@(_readFD) body:^(iTermMultiServerMessageTestObject message) {
        XCTAssertEqualObjects([(NSObject *)message valueForKey:@"fileDescriptor"], @(self->_readFD));
    }];
    XCTAssertTrue([self readEndIsOpen]);
}

// Describing the message, as logging does, does not read the descriptor.
- (void)testDescriptionDoesNotTakeTheDescriptor {
    [self useMessageWithFileDescriptor:@(_readFD) body:^(iTermMultiServerMessageTestObject message) {
        XCTAssertNotNil(message.description);
    }];
    XCTAssertFalse([self readEndIsOpen]);
}

- (void)testDebugDescriptionDoesNotTakeTheDescriptor {
    [self useMessageWithFileDescriptor:@(_readFD) body:^(iTermMultiServerMessageTestObject message) {
        XCTAssertNotNil(message.debugDescription);
    }];
    XCTAssertFalse([self readEndIsOpen]);
}

- (void)testReadingDataDoesNotTakeTheDescriptor {
    [self useMessageWithFileDescriptor:@(_readFD) body:^(iTermMultiServerMessageTestObject message) {
        XCTAssertEqual(message.data.length, 0);
    }];
    XCTAssertFalse([self readEndIsOpen]);
}

// The descriptor is taken from the number's intValue, which keeps the low 32 bits of a wider value.
- (void)testNumberWiderThanAnIntIsTruncatedBeforeClosing {
    const long long wide = (1LL << 32) + (long long)_readFD;
    [self useMessageWithFileDescriptor:@(wide) body:^(iTermMultiServerMessageTestObject message) {}];
    XCTAssertFalse([self readEndIsOpen]);
}

// A negative number is not a descriptor, so nothing is closed for it.
- (void)testNegativeNumberClosesNothing {
    _closeReadEndInTearDown = YES;
    [self useMessageWithFileDescriptor:@(-1) body:^(iTermMultiServerMessageTestObject message) {}];
    XCTAssertTrue([self readEndIsOpen]);
}

// Most messages arrive without a descriptor, and then the message holds nil and closes nothing when it is
// deallocated. Closing fd 0, which is what a nil number's intValue would name, is not observed here.
- (void)testNilDescriptorClosesNothing {
    _closeReadEndInTearDown = YES;
    [self useMessageWithFileDescriptor:nil body:^(iTermMultiServerMessageTestObject message) {}];
    XCTAssertTrue([self readEndIsOpen]);
}

// A nil number's intValue is 0, so a message that tested the number's value but not whether it is nil would close
// descriptor 0. This test puts the pipe's read end at descriptor 0 and closes the original number, so that the
// read end is open only as descriptor 0, then drops a message made with nil. The read end must still be open
// afterwards. Descriptor 0 is restored before the test returns.
- (void)testNilDescriptorDoesNotCloseDescriptorZero {
    // pipe() returns the lowest free numbers, so a read end at 0 means descriptor 0 was closed before the test,
    // and there is nothing to save.
    const int savedZero = (_readFD == 0) ? -1 : dup(0);
    if (_readFD != 0) {
        XCTAssertEqual(dup2(_readFD, 0), 0, @"dup2 failed with errno %d", errno);
        close(_readFD);
        _readFD = 0;
    }
    [self useMessageWithFileDescriptor:nil body:^(iTermMultiServerMessageTestObject message) {}];
    const BOOL zeroWasLeftOpen = [self readEndIsOpen];

    // Put back whatever descriptor 0 was before the test. dup2 closes the pipe's read end at 0 first, if it is
    // still there.
    if (savedZero >= 0) {
        dup2(savedZero, 0);
        close(savedZero);
    } else if (zeroWasLeftOpen) {
        close(0);
    }
    XCTAssertTrue(zeroWasLeftOpen, @"a message with a nil descriptor closed descriptor 0");
}

- (void)testNilDescriptorIsReturnedAsNil {
    _closeReadEndInTearDown = YES;
    [self useMessageWithFileDescriptor:nil body:^(iTermMultiServerMessageTestObject message) {
        XCTAssertNil(message.fileDescriptor);
    }];
    XCTAssertTrue([self readEndIsOpen]);
}

// The descriptor is closed by whichever thread drops the last reference to the message. Here that is a
// serial queue, and the test waits for the queue's block to finish before checking.
- (void)testLastReferenceDroppedOnAnotherQueueClosesTheDescriptor {
    dispatch_queue_t queue = dispatch_queue_create("com.iterm2.tests.multi-server-message", DISPATCH_QUEUE_SERIAL);
    dispatch_group_t group = dispatch_group_create();
    __weak iTermMultiServerMessageTestObject weakMessage = nil;
    @autoreleasepool {
        __block iTermMultiServerMessageTestObject holder = [self newMessageWithData:[NSData data]
                                                                     fileDescriptor:@(_readFD)];
        weakMessage = holder;
        dispatch_group_enter(group);
        dispatch_async(queue, ^{
            @autoreleasepool {
                holder = nil;
            }
            dispatch_group_leave(group);
        });
    }
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    XCTAssertNil(weakMessage);
    XCTAssertFalse([self readEndIsOpen]);
}

#pragma mark - Data and the number

- (void)testDataIsCopiedAtInitialization {
    _closeReadEndInTearDown = YES;
    NSMutableData *bytes = [[NSMutableData alloc] initWithBytes:"abc" length:3];
    iTermMultiServerMessageTestObject message = [self newMessageWithData:bytes fileDescriptor:@(_readFD)];
    [bytes appendBytes:"def" length:3];
    XCTAssertEqualObjects(message.data, [NSData dataWithBytes:"abc" length:3]);
    XCTAssertEqual(message.fileDescriptor.intValue, _readFD);
}

// A decimal number is an object on the heap, never a tagged pointer, so a different object holding the same
// value would compare unequal by identity.
- (void)testGetterReturnsTheSameNumberObject {
    _closeReadEndInTearDown = YES;
    NSNumber *number = [NSDecimalNumber decimalNumberWithMantissa:(unsigned long long)_readFD
                                                         exponent:0
                                                       isNegative:NO];
    iTermMultiServerMessageTestObject message = [self newMessageWithData:[NSData data] fileDescriptor:number];
    XCTAssertTrue(message.fileDescriptor == number);
    XCTAssertTrue(message.fileDescriptor == number);
}

@end

NS_ASSUME_NONNULL_END
