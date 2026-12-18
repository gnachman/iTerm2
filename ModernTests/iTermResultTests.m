//
//  iTermResultTests.m
//  ModernTests
//
//  iTermResult is an immutable holder of either an object or an error. +withObject: and +withError: make one,
//  and -handleObject:error: reads it by calling exactly one of two blocks: the first with the object, or the
//  second with the error.
//
//  The class is found by name at run time and called through the protocol below, so the tests do not depend on
//  the language the class is written in or on its header. The protocol declares the blocks nullable so that a
//  test can pass nil for the block that a result never calls.
//

#import <XCTest/XCTest.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@protocol iTermResultTestsResult <NSObject>
+ (id<iTermResultTestsResult>)withObject:(id)object;
+ (id<iTermResultTestsResult>)withError:(NSError *)error;
- (void)handleObject:(nullable void (^)(id object))objectBlock
               error:(nullable void (^)(NSError *error))errorBlock;
@end

typedef id<iTermResultTestsResult> iTermResultTestsObject;

@interface iTermResultTests : XCTestCase
@end

// What one call of -handleObject:error: did: how many times each block ran, and what each block received last.
@interface iTermResultTestsCalls : NSObject
@property (nonatomic) NSInteger objectCalls;
@property (nonatomic) NSInteger errorCalls;
@property (nonatomic, strong, nullable) id lastObject;
@property (nonatomic, strong, nullable) NSError *lastError;
@end

@implementation iTermResultTestsCalls
@end

@implementation iTermResultTests

#pragma mark - Helpers

- (Class<iTermResultTestsResult>)resultClass {
    Class theClass = NSClassFromString(@"iTermResult");
    XCTAssertNotNil(theClass);
    return (Class<iTermResultTestsResult>)theClass;
}

- (iTermResultTestsObject)resultWithObject:(id)object {
    return [[self resultClass] withObject:object];
}

- (iTermResultTestsObject)resultWithError:(NSError *)error {
    return [[self resultClass] withError:error];
}

- (NSError *)newError {
    return [NSError errorWithDomain:@"com.iterm2.iTermResultTests" code:7 userInfo:@{ NSLocalizedDescriptionKey: @"Something failed" }];
}

// Calls -handleObject:error: with two blocks that record what they receive, and returns the record as it stands
// when -handleObject:error: returns. A block that ran only later, after that call returned, would not be counted,
// so the tests that read this record also check that the block ran synchronously.
- (iTermResultTestsCalls *)callsFromHandling:(iTermResultTestsObject)result {
    iTermResultTestsCalls *calls = [[iTermResultTestsCalls alloc] init];
    [result handleObject:^(id object) {
        calls.objectCalls += 1;
        calls.lastObject = object;
    } error:^(NSError *error) {
        calls.errorCalls += 1;
        calls.lastError = error;
    }];
    return calls;
}

#pragma mark - Handling

// The object block runs once, before -handleObject:error: returns, with the very object given to +withObject:
// (not a copy), and the error block does not run.
- (void)testObjectResultCallsOnlyTheObjectBlockOnceWithTheSameObject {
    NSMutableString *object = [NSMutableString stringWithString:@"payload"];
    iTermResultTestsCalls *calls = [self callsFromHandling:[self resultWithObject:object]];
    XCTAssertEqual(calls.objectCalls, 1);
    XCTAssertTrue(calls.lastObject == object, @"the object block received %p, not the stored object %p",
                  calls.lastObject, object);
    XCTAssertEqual(calls.errorCalls, 0);
}

// The error block runs once, before -handleObject:error: returns, with the very error given to +withError:, and
// the object block does not run.
- (void)testErrorResultCallsOnlyTheErrorBlockOnceWithTheSameError {
    NSError *error = [self newError];
    iTermResultTestsCalls *calls = [self callsFromHandling:[self resultWithError:error]];
    XCTAssertEqual(calls.errorCalls, 1);
    XCTAssertTrue(calls.lastError == error, @"the error block received %p, not the stored error %p",
                  calls.lastError, error);
    XCTAssertEqual(calls.objectCalls, 0);
}

// The block is chosen by which constructor made the result, not by the class of what it holds: an error given to
// +withObject: still goes to the object block.
- (void)testObjectResultHoldingAnErrorStillCallsTheObjectBlock {
    NSError *error = [self newError];
    iTermResultTestsCalls *calls = [self callsFromHandling:[self resultWithObject:error]];
    XCTAssertEqual(calls.objectCalls, 1);
    XCTAssertTrue(calls.lastObject == error);
    XCTAssertEqual(calls.errorCalls, 0);
}

// The block a result never calls may be nil.
- (void)testObjectResultAcceptsANilErrorBlock {
    NSNumber *object = @42;
    __block NSInteger objectCalls = 0;
    __block id received = nil;
    [[self resultWithObject:object] handleObject:^(id value) {
        objectCalls += 1;
        received = value;
    } error:nil];
    XCTAssertEqual(objectCalls, 1);
    XCTAssertTrue(received == object);
}

- (void)testErrorResultAcceptsANilObjectBlock {
    NSError *error = [self newError];
    __block NSInteger errorCalls = 0;
    __block NSError *received = nil;
    [[self resultWithError:error] handleObject:nil error:^(NSError *value) {
        errorCalls += 1;
        received = value;
    }];
    XCTAssertEqual(errorCalls, 1);
    XCTAssertTrue(received == error);
}

// Handling a result does not consume it: each later call runs the same block again with the same value.
- (void)testHandlingTwiceCallsTheBlockEachTimeWithTheSameValue {
    NSMutableString *object = [NSMutableString stringWithString:@"payload"];
    iTermResultTestsObject objectResult = [self resultWithObject:object];
    iTermResultTestsCalls *firstObjectCalls = [self callsFromHandling:objectResult];
    iTermResultTestsCalls *secondObjectCalls = [self callsFromHandling:objectResult];
    XCTAssertEqual(firstObjectCalls.objectCalls, 1);
    XCTAssertEqual(secondObjectCalls.objectCalls, 1);
    XCTAssertTrue(secondObjectCalls.lastObject == object);
    XCTAssertEqual(secondObjectCalls.errorCalls, 0);

    NSError *error = [self newError];
    iTermResultTestsObject errorResult = [self resultWithError:error];
    iTermResultTestsCalls *firstErrorCalls = [self callsFromHandling:errorResult];
    iTermResultTestsCalls *secondErrorCalls = [self callsFromHandling:errorResult];
    XCTAssertEqual(firstErrorCalls.errorCalls, 1);
    XCTAssertEqual(secondErrorCalls.errorCalls, 1);
    XCTAssertTrue(secondErrorCalls.lastError == error);
    XCTAssertEqual(secondErrorCalls.objectCalls, 0);
}

#pragma mark - Ownership

// A result keeps its object and its error alive after every other reference to them is gone.
- (void)testResultKeepsItsObjectAndErrorAlive {
    __weak id weakObject = nil;
    __weak NSError *weakError = nil;
    iTermResultTestsObject objectResult = nil;
    iTermResultTestsObject errorResult = nil;
    @autoreleasepool {
        NSObject *object = [[NSObject alloc] init];
        NSError *error = [NSError errorWithDomain:@"com.iterm2.iTermResultTests" code:8 userInfo:nil];
        weakObject = object;
        weakError = error;
        objectResult = [self resultWithObject:object];
        errorResult = [self resultWithError:error];
        object = nil;
        error = nil;
    }
    XCTAssertNotNil(weakObject, @"the object died while a result held it");
    XCTAssertNotNil(weakError, @"the error died while a result held it");
    XCTAssertTrue([self callsFromHandling:objectResult].lastObject == weakObject);
    XCTAssertTrue([self callsFromHandling:errorResult].lastError == weakError);
}

#pragma mark - Instances

// Each constructor call makes a new instance, even for the same object or error, and its class is named
// iTermResult.
- (void)testEachConstructorCallMakesANewInstanceOfiTermResult {
    NSMutableString *object = [NSMutableString stringWithString:@"payload"];
    iTermResultTestsObject first = [self resultWithObject:object];
    iTermResultTestsObject second = [self resultWithObject:object];
    XCTAssertTrue(first != second);
    XCTAssertEqualObjects(NSStringFromClass([first class]), @"iTermResult");
    XCTAssertEqualObjects(NSStringFromClass([second class]), @"iTermResult");

    NSError *error = [self newError];
    iTermResultTestsObject firstError = [self resultWithError:error];
    iTermResultTestsObject secondError = [self resultWithError:error];
    XCTAssertTrue(firstError != secondError);
    XCTAssertEqualObjects(NSStringFromClass([firstError class]), @"iTermResult");
    XCTAssertEqualObjects(NSStringFromClass([secondError class]), @"iTermResult");
}

#pragma mark - Description

// The description names the class, gives the instance's address as %p formats it, says which value the result
// holds, and gives that value's own description.
- (void)testDescriptionOfAnObjectResult {
    iTermResultTestsObject result = [self resultWithObject:@5];
    NSString *expected = [NSString stringWithFormat:@"<iTermResult: %p object=5>", result];
    XCTAssertEqualObjects([result description], expected);
}

- (void)testDescriptionOfAnErrorResult {
    NSError *error = [self newError];
    iTermResultTestsObject result = [self resultWithError:error];
    NSString *expected = [NSString stringWithFormat:@"<iTermResult: %p error=%@>", result, error];
    XCTAssertEqualObjects([result description], expected);
    XCTAssertTrue([[result description] containsString:@"Code=7"]);
    XCTAssertTrue([[result description] containsString:@"com.iterm2.iTermResultTests"]);
}

@end

NS_ASSUME_NONNULL_END
