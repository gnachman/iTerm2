//
//  iTermCumulativeSumCacheCopyFromIndexTests.m
//  ModernTests
//
//  -[iTermCumulativeSumCache copyFromIndex:] must match a copy that has had its first values
//  removed one at a time. The class isn't visible to Swift, so this test is in Objective-C.
//

#import <XCTest/XCTest.h>

#import "iTermCumulativeSumCache.h"

@interface iTermCumulativeSumCacheCopyFromIndexTests : XCTestCase
@end

@implementation iTermCumulativeSumCacheCopyFromIndexTests

- (void)testCopyFromIndexMatchesCopyThenRemoveFirstValues {
    iTermCumulativeSumCache *cache = [[iTermCumulativeSumCache alloc] init];
    for (NSNumber *value in @[ @4, @3, @0, @5, @7, @2 ]) {
        [cache appendValue:value.integerValue];
    }
    // Give the source an offset, as dropping lines and then a block from the head does.
    [cache setFirstValue:1];
    [cache removeFirstValue];
    XCTAssertEqual(cache.offset, -4);

    const NSInteger count = cache.count;
    XCTAssertEqual(count, 5);
    for (NSInteger start = 0; start <= count; start++) {
        iTermCumulativeSumCache *actual = [cache copyFromIndex:start];
        iTermCumulativeSumCache *expected = [cache copy];
        for (NSInteger i = 0; i < start; i++) {
            [expected removeFirstValue];
        }
        XCTAssertEqual(actual.count, expected.count, @"start %@", @(start));
        XCTAssertEqual(actual.offset, expected.offset, @"start %@", @(start));
        XCTAssertEqual(actual.sumOfAllValues, expected.sumOfAllValues, @"start %@", @(start));
        XCTAssertEqualObjects(actual.description, expected.description, @"start %@", @(start));
        for (NSInteger i = 0; i < MIN(actual.count, expected.count); i++) {
            XCTAssertEqual([actual valueAtIndex:i], [expected valueAtIndex:i], @"start %@ index %@", @(start), @(i));
            XCTAssertEqual([actual sumAtIndex:i], [expected sumAtIndex:i], @"start %@ index %@", @(start), @(i));
            XCTAssertEqual([actual sumOfValuesInRange:NSMakeRange(0, i + 1)],
                           [expected sumOfValuesInRange:NSMakeRange(0, i + 1)],
                           @"start %@ index %@", @(start), @(i));
        }
        for (NSInteger value = -1; value <= expected.sumOfAllValues + 1; value++) {
            BOOL actualRoundUp = YES;
            BOOL expectedRoundUp = YES;
            XCTAssertEqual([actual indexContainingValue:value roundUp:&actualRoundUp],
                           [expected indexContainingValue:value roundUp:&expectedRoundUp],
                           @"start %@ value %@", @(start), @(value));
            XCTAssertEqual(actualRoundUp, expectedRoundUp, @"start %@ value %@", @(start), @(value));
        }
    }
}

- (void)testCopyFromIndexWithNoValuesLeftHasNoOffset {
    iTermCumulativeSumCache *cache = [[iTermCumulativeSumCache alloc] init];
    [cache appendValue:7];

    iTermCumulativeSumCache *empty = [cache copyFromIndex:1];
    XCTAssertEqual(empty.count, 0);
    XCTAssertEqual(empty.offset, 0);

    // The source is unchanged, and the copy starts over like a new cache.
    XCTAssertEqual(cache.count, 1);
    XCTAssertEqual(cache.sumOfAllValues, 7);
    [empty appendValue:3];
    XCTAssertEqual(empty.sumOfAllValues, 3);
    XCTAssertEqual(empty.offset, 0);
}

@end
