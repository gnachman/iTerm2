//
//  iTermBijectionTests.m
//  ModernTests
//
//  Tests of iTermBijection, the one-to-one map that -[NSFont it_metalFontID]
//  uses to number fonts.
//

#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// The class is declared here instead of being imported, so that these tests
// see only its runtime interface: the class name and the three selectors.
@interface iTermBijection : NSObject
- (void)link:(id)left to:(id)right;
- (nullable id)objectForLeft:(id)left;
- (nullable id)objectForRight:(id)right;
@end

// An object with NSObject's identity-based equality, which Swift does not
// convert to a value type when it crosses into Swift.
@interface iTermBijectionTestsObject : NSObject
@end

@implementation iTermBijectionTestsObject
@end

NS_ASSUME_NONNULL_END

@interface iTermBijectionTests : XCTestCase
@end

@implementation iTermBijectionTests

- (void)testLookupsAreNilBeforeAnythingIsLinked {
    iTermBijection *bijection = [[iTermBijection alloc] init];
    XCTAssertNil([bijection objectForLeft:@1]);
    XCTAssertNil([bijection objectForRight:@1]);
}

- (void)testLinkedObjectsAreFoundFromTheLeft {
    iTermBijection *bijection = [[iTermBijection alloc] init];
    iTermBijectionTestsObject *right = [[iTermBijectionTestsObject alloc] init];
    [bijection link:@7 to:right];
    // The very object that was linked comes back.
    XCTAssertTrue([bijection objectForLeft:@7] == right);
    XCTAssertNil([bijection objectForLeft:@8]);
}

- (void)testLinkedObjectsAreFoundFromTheRight {
    iTermBijection *bijection = [[iTermBijection alloc] init];
    iTermBijectionTestsObject *right = [[iTermBijectionTestsObject alloc] init];
    iTermBijectionTestsObject *other = [[iTermBijectionTestsObject alloc] init];
    [bijection link:@7 to:right];
    XCTAssertEqualObjects([bijection objectForRight:right], @7);
    XCTAssertNil([bijection objectForRight:other]);
}

- (void)testTheTwoSidesAreSeparate {
    iTermBijection *bijection = [[iTermBijection alloc] init];
    [bijection link:@"left" to:@"right"];
    XCTAssertEqualObjects([bijection objectForLeft:@"left"], @"right");
    XCTAssertEqualObjects([bijection objectForRight:@"right"], @"left");
    // A value linked on one side is not a key on the other side.
    XCTAssertNil([bijection objectForLeft:@"right"]);
    XCTAssertNil([bijection objectForRight:@"left"]);
}

- (void)testLookupUsesEqualityNotIdentity {
    iTermBijection *bijection = [[iTermBijection alloc] init];
    iTermBijectionTestsObject *right = [[iTermBijectionTestsObject alloc] init];
    NSMutableString *left = [NSMutableString stringWithString:@"abc"];
    [bijection link:left to:right];
    NSString *equalLeft = [@"ab" stringByAppendingString:@"c"];
    XCTAssertTrue([bijection objectForLeft:equalLeft] == right);
    XCTAssertTrue([bijection objectForLeft:@"abc"] == right);
}

- (void)testRelinkingALeftForgetsItsOldRight {
    iTermBijection *bijection = [[iTermBijection alloc] init];
    iTermBijectionTestsObject *first = [[iTermBijectionTestsObject alloc] init];
    iTermBijectionTestsObject *second = [[iTermBijectionTestsObject alloc] init];
    [bijection link:@1 to:first];
    [bijection link:@1 to:second];
    XCTAssertTrue([bijection objectForLeft:@1] == second);
    XCTAssertEqualObjects([bijection objectForRight:second], @1);
    XCTAssertNil([bijection objectForRight:first]);
}

- (void)testRelinkingARightForgetsItsOldLeft {
    iTermBijection *bijection = [[iTermBijection alloc] init];
    iTermBijectionTestsObject *right = [[iTermBijectionTestsObject alloc] init];
    [bijection link:@1 to:right];
    [bijection link:@2 to:right];
    XCTAssertEqualObjects([bijection objectForRight:right], @2);
    XCTAssertTrue([bijection objectForLeft:@2] == right);
    XCTAssertNil([bijection objectForLeft:@1]);
}

- (void)testLinkingTheSamePairTwiceKeepsIt {
    iTermBijection *bijection = [[iTermBijection alloc] init];
    iTermBijectionTestsObject *right = [[iTermBijectionTestsObject alloc] init];
    [bijection link:@1 to:right];
    [bijection link:@1 to:right];
    XCTAssertTrue([bijection objectForLeft:@1] == right);
    XCTAssertEqualObjects([bijection objectForRight:right], @1);
}

// A string is copied when it is linked: changing the original afterwards
// changes neither the stored value nor the key it is found by.
- (void)testAMutableStringIsStoredAsACopy {
    iTermBijection *bijection = [[iTermBijection alloc] init];
    NSMutableString *right = [NSMutableString stringWithString:@"abc"];
    [bijection link:@1 to:right];
    [right appendString:@"d"];
    XCTAssertEqualObjects([bijection objectForLeft:@1], @"abc");
    XCTAssertEqualObjects([bijection objectForRight:@"abc"], @1);
    XCTAssertNil([bijection objectForRight:right]);
}

- (void)testInstancesDoNotShareLinks {
    iTermBijection *first = [[iTermBijection alloc] init];
    iTermBijection *second = [[iTermBijection alloc] init];
    [first link:@1 to:@"one"];
    XCTAssertEqualObjects([first objectForLeft:@1], @"one");
    XCTAssertNil([second objectForLeft:@1]);
    XCTAssertNil([second objectForRight:@"one"]);
}

@end
