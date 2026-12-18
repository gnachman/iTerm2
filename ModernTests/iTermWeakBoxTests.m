//
//  iTermWeakBoxTests.m
//  ModernTests
//
//  Tests of iTermWeakBox, which holds one object weakly, and of the
//  NSMutableArray methods that remove boxes from an array of boxes.
//

#import <XCTest/XCTest.h>

NS_ASSUME_NONNULL_BEGIN

// The class and the categories are declared here instead of being imported,
// so that these tests see only their runtime interface: the class name and
// the selectors. The class is declared without a generic parameter because
// the Swift class that replaces it cannot have one. The factory method and
// -removeWeakBoxedObject: take nullable arguments so that a test can pass
// nil.
@interface iTermWeakBox : NSObject
@property (nullable, nonatomic, readonly, weak) id object;
+ (instancetype)boxFor:(nullable id)object;
@end

@interface NSMutableArray (WeakBox)
- (void)removeWeakBoxedObject:(nullable id)object;
- (void)pruneEmptyWeakBoxes;
@end

@interface NSArray (iTermWeakBoxTests)
- (NSArray *)arrayByStrongifyingWeakBoxes;
@end

// A referent with NSObject's identity-based equality and no special
// lifetime, so that it is freed as soon as the last strong reference goes.
// A test whose referent must stay alive until the test ends marks its local
// variable objc_precise_lifetime, because ARC may otherwise release a local
// after its last use.
@interface iTermWeakBoxTestsReferent : NSObject
@end

@implementation iTermWeakBoxTestsReferent
@end

NS_ASSUME_NONNULL_END

@interface iTermWeakBoxTests : XCTestCase
@end

@implementation iTermWeakBoxTests

// Returns a box whose referent has already been freed. The referent is made
// and released inside an autorelease pool, so that no autoreleased reference
// keeps it alive after the pool drains. The helper asserts nothing, so that a
// failure is reported by the assertion of the behavior a test is about;
// testObjectBecomesNilWhenTheReferentIsFreed covers what the helper relies on.
- (iTermWeakBox *)deadBox {
    iTermWeakBox *box;
    @autoreleasepool {
        iTermWeakBoxTestsReferent *referent = [[iTermWeakBoxTestsReferent alloc] init];
        box = [iTermWeakBox boxFor:referent];
    }
    return box;
}

#pragma mark - boxFor:

- (void)testBoxForReturnsANewBoxHoldingTheVeryObject {
    __attribute__((objc_precise_lifetime)) iTermWeakBoxTestsReferent *referent = [[iTermWeakBoxTestsReferent alloc] init];
    iTermWeakBox *first = [iTermWeakBox boxFor:referent];
    iTermWeakBox *second = [iTermWeakBox boxFor:referent];

    XCTAssertEqualObjects(NSStringFromClass([first class]), @"iTermWeakBox");
    XCTAssertTrue(first.object == referent);
    XCTAssertTrue(second.object == referent);
    // Each call makes a new box.
    XCTAssertTrue(first != second);
}

- (void)testObjectBecomesNilWhenTheReferentIsFreed {
    iTermWeakBox *box;
    __weak iTermWeakBoxTestsReferent *weakReferent;
    @autoreleasepool {
        iTermWeakBoxTestsReferent *referent = [[iTermWeakBoxTestsReferent alloc] init];
        weakReferent = referent;
        box = [iTermWeakBox boxFor:referent];
        XCTAssertTrue(box.object == referent);
    }
    // The box does not keep its referent alive.
    XCTAssertNil(weakReferent);
    XCTAssertNil(box.object);
}

- (void)testBoxForNilHoldsNil {
    iTermWeakBox *box = [iTermWeakBox boxFor:nil];
    XCTAssertNotNil(box);
    XCTAssertNil(box.object);
}

#pragma mark - removeWeakBoxedObject:

- (void)testRemoveWeakBoxedObjectRemovesOnlyTheFirstIdenticalBox {
    __attribute__((objc_precise_lifetime)) iTermWeakBoxTestsReferent *x = [[iTermWeakBoxTestsReferent alloc] init];
    __attribute__((objc_precise_lifetime)) iTermWeakBoxTestsReferent *y = [[iTermWeakBoxTestsReferent alloc] init];
    iTermWeakBox *firstX = [iTermWeakBox boxFor:x];
    iTermWeakBox *boxY = [iTermWeakBox boxFor:y];
    iTermWeakBox *secondX = [iTermWeakBox boxFor:x];
    NSMutableArray *array = [@[ firstX, boxY, secondX ] mutableCopy];

    [array removeWeakBoxedObject:x];

    // Only the first box holding x goes, and the order of the rest is kept.
    XCTAssertEqual(array.count, 2);
    XCTAssertTrue(array[0] == boxY);
    XCTAssertTrue(array[1] == secondX);
}

- (void)testRemoveWeakBoxedObjectComparesByIdentityNotEquality {
    // Two distinct strings with equal contents. The mutable copies keep them
    // from being the same constant object.
    __attribute__((objc_precise_lifetime)) NSMutableString *a = [NSMutableString stringWithString:@"same"];
    __attribute__((objc_precise_lifetime)) NSMutableString *b = [NSMutableString stringWithString:@"same"];
    XCTAssertEqualObjects(a, b);
    XCTAssertTrue(a != b);
    iTermWeakBox *boxA = [iTermWeakBox boxFor:a];
    iTermWeakBox *boxB = [iTermWeakBox boxFor:b];
    NSMutableArray *array = [@[ boxA, boxB ] mutableCopy];

    [array removeWeakBoxedObject:b];

    // The box holding a is equal to b but is not b, so it stays.
    XCTAssertEqual(array.count, 1);
    XCTAssertTrue(array[0] == boxA);
}

- (void)testRemoveWeakBoxedObjectWithNoMatchChangesNothing {
    __attribute__((objc_precise_lifetime)) iTermWeakBoxTestsReferent *x = [[iTermWeakBoxTestsReferent alloc] init];
    __attribute__((objc_precise_lifetime)) iTermWeakBoxTestsReferent *other = [[iTermWeakBoxTestsReferent alloc] init];
    iTermWeakBox *boxX = [iTermWeakBox boxFor:x];
    NSMutableArray *array = [@[ boxX ] mutableCopy];

    [array removeWeakBoxedObject:other];

    XCTAssertEqual(array.count, 1);
    XCTAssertTrue(array[0] == boxX);
}

- (void)testRemoveWeakBoxedObjectWithNilRemovesTheFirstDeadBox {
    __attribute__((objc_precise_lifetime)) iTermWeakBoxTestsReferent *x = [[iTermWeakBoxTestsReferent alloc] init];
    iTermWeakBox *live = [iTermWeakBox boxFor:x];
    iTermWeakBox *firstDead = [self deadBox];
    iTermWeakBox *secondDead = [self deadBox];
    NSMutableArray *array = [@[ live, firstDead, secondDead ] mutableCopy];

    [array removeWeakBoxedObject:nil];

    // A dead box's object is nil, so nil matches the first dead box only. The
    // live box and the second dead box stay, in their order.
    XCTAssertEqual(array.count, 2);
    XCTAssertTrue(array[0] == live);
    XCTAssertTrue(array[1] == secondDead);
}

#pragma mark - pruneEmptyWeakBoxes

- (void)testPruneEmptyWeakBoxesRemovesEveryDeadBoxAndKeepsLiveOnesInOrder {
    __attribute__((objc_precise_lifetime)) iTermWeakBoxTestsReferent *x = [[iTermWeakBoxTestsReferent alloc] init];
    __attribute__((objc_precise_lifetime)) iTermWeakBoxTestsReferent *y = [[iTermWeakBoxTestsReferent alloc] init];
    iTermWeakBox *boxX = [iTermWeakBox boxFor:x];
    iTermWeakBox *boxY = [iTermWeakBox boxFor:y];
    NSMutableArray *array = [@[ [self deadBox], boxX, [self deadBox], [self deadBox], boxY ] mutableCopy];

    [array pruneEmptyWeakBoxes];

    XCTAssertEqual(array.count, 2);
    XCTAssertTrue(array[0] == boxX);
    XCTAssertTrue(array[1] == boxY);
}

- (void)testPruneEmptyWeakBoxesOnAnEmptyArrayLeavesItEmpty {
    NSMutableArray *array = [NSMutableArray array];
    [array pruneEmptyWeakBoxes];
    XCTAssertEqual(array.count, 0);
}

#pragma mark - arrayByStrongifyingWeakBoxes

- (void)testArrayByStrongifyingWeakBoxesKeepsLiveReferentsOnly {
    __attribute__((objc_precise_lifetime)) iTermWeakBoxTestsReferent *a = [[iTermWeakBoxTestsReferent alloc] init];
    // The array holds a live box, a dead box and an element that is not a
    // box. Only the live box's referent survives: the dead box gives nil and
    // the other element is not recognized as a box, and nil results are
    // dropped.
    NSArray *array = @[ [iTermWeakBox boxFor:a], [self deadBox], @"x" ];

    NSArray *strong = [array arrayByStrongifyingWeakBoxes];

    XCTAssertEqual(strong.count, 1);
    XCTAssertTrue(strong.firstObject == a);
}

@end
