//
//  iTermBlockCancellerObjCTests.m
//  ModernTests
//
//  Creates iTermBlockCanceller from Objective-C with a block literal that captures local
//  variables, as the app's Objective-C callers do. Such a literal starts out on the stack, so
//  the canceller must copy it to keep it valid after the creating function returns.
//

#import <XCTest/XCTest.h>
#import <Foundation/Foundation.h>

// The class is found by name and its methods are declared here, so that this file does not
// depend on which header or language provides the class.
@protocol iTermBlockCancellerObjCTestsInterface<NSObject>
@property (nonatomic, readonly, copy) void (^block)(void);
- (instancetype)initWithBlock:(void (^)(void))block;
- (void)cancelOperation;
@end

@interface iTermBlockCancellerObjCTests : XCTestCase
@end

@implementation iTermBlockCancellerObjCTests

// Returns a canceller made with a block literal that captures the local `doubled` and the
// array `log`. The literal starts out in this function's stack frame. ARC and Swift's block
// bridging both copy a block stored in a strong reference, so this checks that the canceller
// keeps the block in one and not in an unretained reference.
static id<iTermBlockCancellerObjCTestsInterface> MakeCanceller(int value,
                                                              NSMutableArray<NSNumber *> *log) __attribute__((noinline));
static id<iTermBlockCancellerObjCTestsInterface> MakeCanceller(int value,
                                                              NSMutableArray<NSNumber *> *log) {
    Class theClass = NSClassFromString(@"iTermBlockCanceller");
    int doubled = value * 2;
    return [(id<iTermBlockCancellerObjCTestsInterface>)[theClass alloc] initWithBlock:^{
        [log addObject:@(doubled)];
    }];
}

// Uses some stack so that the frame MakeCanceller used is overwritten.
static int ScribbleOnStack(int seed) __attribute__((noinline));
static int ScribbleOnStack(int seed) {
    volatile int buffer[256];
    for (int i = 0; i < 256; i++) {
        buffer[i] = seed + i;
    }
    int sum = 0;
    for (int i = 0; i < 256; i++) {
        sum += buffer[i];
    }
    return sum;
}

- (void)testStackBlockFromObjectiveCSurvivesTheCreatingFunction {
    XCTAssertNotNil(NSClassFromString(@"iTermBlockCanceller"));
    NSMutableArray<NSNumber *> *log = [NSMutableArray array];
    id<iTermBlockCancellerObjCTestsInterface> canceller = MakeCanceller(21, log);
    XCTAssertNotEqual(ScribbleOnStack(7), 0);
    XCTAssertNotNil(canceller.block);
    [canceller cancelOperation];
    [canceller cancelOperation];
    XCTAssertEqualObjects(log, (@[ @42 ]));
    XCTAssertNil(canceller.block);
}

- (void)testNilBlockFromObjectiveC {
    Class theClass = NSClassFromString(@"iTermBlockCanceller");
    id<iTermBlockCancellerObjCTestsInterface> canceller =
        [(id<iTermBlockCancellerObjCTestsInterface>)[theClass alloc] initWithBlock:nil];
    XCTAssertNil(canceller.block);
    [canceller cancelOperation];
    XCTAssertNil(canceller.block);
}

// Objective-C code may create the canceller with -init, which leaves it without a block.
- (void)testPlainInitFromObjectiveC {
    Class theClass = NSClassFromString(@"iTermBlockCanceller");
    id<iTermBlockCancellerObjCTestsInterface> canceller = [[theClass alloc] init];
    XCTAssertNil(canceller.block);
    [canceller cancelOperation];
    XCTAssertNil(canceller.block);
}

@end
