//
//  iTermAnimatedImageInfoTests.m
//  ModernTests
//
//  Tests of iTermAnimatedImageInfo, which chooses the frame of an animated
//  GIF to draw at a given time, and of how iTermImageInfo uses it.
//
//  An iTermImage's delays are cumulative: delays[i] is the time, in seconds
//  after the animation starts, at which frame i stops being shown. The
//  animation starts when the iTermAnimatedImageInfo is created and repeats
//  with a period equal to the last delay.
//
//  The creation time is read from the clock inside the initializer, so a
//  test cannot choose it. Most tests read the clock just before creating
//  the object and use delays of hundreds of seconds, which puts every probe
//  hundreds of seconds away from a frame boundary however long the
//  initializer takes. The boundary test instead finds the creation time
//  exactly, by bisection.
//

#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>
#import <math.h>

#import "iTermImage.h"
#import "iTermImageInfo.h"

NS_ASSUME_NONNULL_BEGIN

// The class is declared here instead of being imported, so that these tests
// see only its runtime interface: the class name and its selectors.
@interface iTermAnimatedImageInfo : NSObject
@property(nonatomic, readonly) int currentFrame;
@property(nonatomic, readonly) NSImage *currentImage;
@property(nonatomic) BOOL paused;
- (nullable instancetype)initWithImage:(nullable iTermImage *)image;
- (NSImage *)imageForFrame:(int)frame;
- (int)frameForTimestamp:(NSTimeInterval)timestamp;
@end

NS_ASSUME_NONNULL_END

@interface iTermAnimatedImageInfoTests : XCTestCase
@end

@implementation iTermAnimatedImageInfoTests

#pragma mark - Helpers

// Returns an image with the given cumulative delays and one distinct 1x1
// frame for each delay. Delays and frames are added before any
// iTermAnimatedImageInfo sees the image, as the app's decoder does.
- (iTermImage *)imageWithDelays:(NSArray<NSNumber *> *)delays {
    iTermImage *image = [[iTermImage alloc] init];
    for (NSNumber *delay in delays) {
        [image.delays addObject:delay];
        [image.images addObject:[[NSImage alloc] initWithSize:NSMakeSize(1, 1)]];
    }
    return image;
}

// Creates an iTermAnimatedImageInfo for an image with the given delays.
// *before and *after receive the clock just before and just after the
// initializer runs, so the creation time lies between them.
- (iTermAnimatedImageInfo *)infoWithDelays:(NSArray<NSNumber *> *)delays
                                     image:(iTermImage **)imageOut
                                    before:(NSTimeInterval *)before
                                     after:(NSTimeInterval *)after {
    iTermImage *image = [self imageWithDelays:delays];
    if (imageOut) {
        *imageOut = image;
    }
    *before = [NSDate timeIntervalSinceReferenceDate];
    iTermAnimatedImageInfo *info = [[iTermAnimatedImageInfo alloc] initWithImage:image];
    *after = [NSDate timeIntervalSinceReferenceDate];
    XCTAssertNotNil(info);
    return info;
}

#pragma mark - Initialization

- (void)testNilImageAndStillImageGiveNil {
    XCTAssertNil([[iTermAnimatedImageInfo alloc] initWithImage:nil]);

    // A still image has one frame and no delays.
    iTermImage *still = [[iTermImage alloc] init];
    [still.images addObject:[[NSImage alloc] initWithSize:NSMakeSize(1, 1)]];
    XCTAssertNil([[iTermAnimatedImageInfo alloc] initWithImage:still]);
}

- (void)testOneDelayGivesAnObject {
    XCTAssertNotNil([[iTermAnimatedImageInfo alloc] initWithImage:[self imageWithDelays:@[ @1000 ]]]);
}

#pragma mark - Choosing a frame

- (void)testFrameInsideEachIntervalAndAfterWrapping {
    NSTimeInterval t0, t1;
    iTermAnimatedImageInfo *info = [self infoWithDelays:@[ @1000, @2000, @3000 ] image:NULL before:&t0 after:&t1];
    XCTAssertEqual([info frameForTimestamp:t0 + 500], 0);
    XCTAssertEqual([info frameForTimestamp:t0 + 1500], 1);
    XCTAssertEqual([info frameForTimestamp:t0 + 2500], 2);
    // The animation repeats every 3000 seconds, the last delay.
    XCTAssertEqual([info frameForTimestamp:t0 + 3500], 0);
    XCTAssertEqual([info frameForTimestamp:t0 + 4500], 1);
}

- (void)testPeriodIsTheLastDelayNotTheLargest {
    NSTimeInterval t0, t1;
    iTermAnimatedImageInfo *info = [self infoWithDelays:@[ @1000, @3000, @2000 ] image:NULL before:&t0 after:&t1];
    // With a period of 2000, offset 2500 wraps to 500, which is in frame 0.
    // A period of 3000 would leave it at 2500, in frame 1.
    XCTAssertEqual([info frameForTimestamp:t0 + 2500], 0);
}

- (void)testTimestampBeforeCreationGivesFrameZero {
    NSTimeInterval t0, t1;
    iTermAnimatedImageInfo *info = [self infoWithDelays:@[ @1000, @2000 ] image:NULL before:&t0 after:&t1];
    // The remainder of a negative offset is negative, so the first frame
    // matches. A remainder taken toward minus infinity would give 1500,
    // which is in frame 1.
    XCTAssertEqual([info frameForTimestamp:t0 - 500], 0);
}

- (void)testExactBoundaries {
    NSTimeInterval t0, t1;
    iTermAnimatedImageInfo *info = [self infoWithDelays:@[ @1000, @2000 ] image:NULL before:&t0 after:&t1];

    // Between lo and hi the frame is 1 until the offset reaches 2000, where
    // the animation wraps to frame 0. Bisecting over doubles finds the first
    // timestamp at which the frame is 0, which is exactly the creation time
    // plus 2000: near the present the spacing of doubles is about 1e-7
    // seconds, so the creation time plus a whole number of seconds is a
    // double, and the subtraction of two nearby timestamps is exact. Each
    // pass halves the number of doubles between lo and hi, about 2^33 of
    // them, so the loop ends after about 33 passes whatever
    // frameForTimestamp: returns.
    NSTimeInterval lo = t0 + 1500;
    NSTimeInterval hi = t1 + 2500;
    XCTAssertEqual([info frameForTimestamp:lo], 1);
    XCTAssertEqual([info frameForTimestamp:hi], 0);
    while (nextafter(lo, INFINITY) < hi) {
        const NSTimeInterval mid = lo + (hi - lo) / 2;
        if (mid <= lo || mid >= hi) {
            break;
        }
        if ([info frameForTimestamp:mid] == 0) {
            hi = mid;
        } else {
            lo = mid;
        }
    }
    XCTAssertEqual(nextafter(lo, INFINITY), hi);
    const NSTimeInterval creationTime = hi - 2000;
    XCTAssertGreaterThanOrEqual(creationTime, t0);
    XCTAssertLessThanOrEqual(creationTime, t1);

    XCTAssertEqual([info frameForTimestamp:creationTime], 0);
    // A frame is shown up to and including its delay.
    XCTAssertEqual([info frameForTimestamp:creationTime + 1000], 0);
    XCTAssertEqual([info frameForTimestamp:nextafter(creationTime + 1000, INFINITY)], 1);
    XCTAssertEqual([info frameForTimestamp:creationTime + 2000], 0);
}

- (void)testZeroTotalDelayAlwaysGivesFrameZero {
    NSTimeInterval t0, t1;
    iTermAnimatedImageInfo *info = [self infoWithDelays:@[ @0, @0 ] image:NULL before:&t0 after:&t1];
    // The remainder by a zero period is NaN, which matches no delay.
    XCTAssertEqual([info frameForTimestamp:t0 + 0.5], 0);
    XCTAssertEqual([info frameForTimestamp:t0 + 1000], 0);
}

- (void)testNaNAndInfiniteTimestampsGiveFrameZero {
    NSTimeInterval t0, t1;
    iTermAnimatedImageInfo *info = [self infoWithDelays:@[ @1000, @2000 ] image:NULL before:&t0 after:&t1];
    XCTAssertEqual([info frameForTimestamp:NAN], 0);
    XCTAssertEqual([info frameForTimestamp:INFINITY], 0);
}

#pragma mark - Pausing

- (void)testFallThroughResetsTheRememberedFrame {
    NSTimeInterval t0, t1;
    iTermAnimatedImageInfo *info = [self infoWithDelays:@[ @1000, @2000 ] image:NULL before:&t0 after:&t1];
    XCTAssertEqual([info frameForTimestamp:t0 + 1500], 1);
    XCTAssertEqual([info frameForTimestamp:NAN], 0);
    info.paused = YES;
    XCTAssertEqual([info frameForTimestamp:t0 + 1500], 0);
}

- (void)testPausedBeforeAnyQueryGivesFrameZero {
    NSTimeInterval t0, t1;
    iTermAnimatedImageInfo *info = [self infoWithDelays:@[ @1000, @2000 ] image:NULL before:&t0 after:&t1];
    info.paused = YES;
    XCTAssertEqual([info frameForTimestamp:t0 + 1500], 0);
}

- (void)testPausedHoldsTheLastFrame {
    NSTimeInterval t0, t1;
    iTermImage *image = nil;
    iTermAnimatedImageInfo *info = [self infoWithDelays:@[ @1000, @2000 ] image:&image before:&t0 after:&t1];
    XCTAssertEqual([info frameForTimestamp:t0 + 1500], 1);
    info.paused = YES;
    XCTAssertEqual([info frameForTimestamp:t0 + 500], 1);
    XCTAssertEqual(info.currentFrame, 1);
    XCTAssertTrue(info.currentImage == image.images[1]);
    info.paused = NO;
    XCTAssertEqual([info frameForTimestamp:t0 + 500], 0);
}

- (void)testPausedReadsBack {
    iTermAnimatedImageInfo *info = [[iTermAnimatedImageInfo alloc] initWithImage:[self imageWithDelays:@[ @1000 ]]];
    XCTAssertFalse(info.paused);
    info.paused = YES;
    XCTAssertTrue(info.paused);
}

#pragma mark - The current time

- (void)testCurrentFrameUsesTheCurrentTime {
    NSTimeInterval t0, t1;
    iTermAnimatedImageInfo *info = [self infoWithDelays:@[ @0, @1000 ] image:NULL before:&t0 after:&t1];
    // Frame 0 lasts no time at all, so the frame is 1 at any moment after the
    // creation time, which is at most t1. The loop waits until the clock has
    // moved past t1, normally about a microsecond. How long it waits does not
    // change the result.
    while ([NSDate timeIntervalSinceReferenceDate] <= t1) {
    }
    XCTAssertEqual(info.currentFrame, 1);
}

#pragma mark - Images

- (void)testImageForFrame {
    NSTimeInterval t0, t1;
    iTermImage *image = nil;
    iTermAnimatedImageInfo *info = [self infoWithDelays:@[ @1000, @2000, @3000 ] image:&image before:&t0 after:&t1];
    for (int i = 0; i < 3; i++) {
        XCTAssertTrue([info imageForFrame:i] == image.images[i], @"frame %d", i);
    }
}

#pragma mark - Through iTermImageInfo

- (void)testThroughImageInfo {
    iTermImageInfo *imageInfo = [[iTermImageInfo alloc] initWithCode:1];
    iTermImage *image = [self imageWithDelays:@[ @1000, @2000 ]];
    const NSTimeInterval t0 = [NSDate timeIntervalSinceReferenceDate];
    [imageInfo setImageFromImage:image data:nil];
    XCTAssertTrue(imageInfo.animated);
    XCTAssertEqual([imageInfo frameForTimestamp:t0 + 1500], 1);
    imageInfo.paused = YES;
    XCTAssertEqual([imageInfo frameForTimestamp:t0 + 500], 1);
    XCTAssertFalse(imageInfo.animated);
}

@end
