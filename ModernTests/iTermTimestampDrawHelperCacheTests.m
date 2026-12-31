//
//  iTermTimestampDrawHelperCacheTests.m
//  ModernTests
//
//  iTermTimestampDrawHelper keeps formatted timestamp strings in caches shared
//  by every instance, so that drawing a screenful of timestamps formats each
//  distinct second only once. A change of the system locale must empty those
//  caches, because the format depends on the locale, and drawing must then
//  fill them again.
//

#import <XCTest/XCTest.h>

#import "iTermTimestampDrawHelper.h"

@interface iTermTimestampDrawHelperCacheTests : XCTestCase
@end

@implementation iTermTimestampDrawHelperCacheTests {
    // A fixed time, in seconds since the reference date, so that the tests
    // never depend on the clock.
    NSTimeInterval _now;
    // A whole second ten seconds before _now. Its string is cached under the
    // within-a-day format.
    NSDate *_date;
}

- (void)setUp {
    [super setUp];
    _now = 800000000;
    _date = [NSDate dateWithTimeIntervalSinceReferenceDate:_now - 10];
}

// Makes a helper that draws absolute times in the system time zone, which is
// the case that uses the shared string caches.
- (iTermTimestampDrawHelper *)helper {
    return [[iTermTimestampDrawHelper alloc] initWithBackgroundColor:[NSColor blackColor]
                                                           textColor:[NSColor whiteColor]
                                                                 now:_now
                                                  useTestingTimezone:NO
                                                           rowHeight:16
                                            rowHeightWithoutSpacing:16
                                                              retina:NO
                                                            fontInfo:nil
                                                            obscured:0];
}

- (NSString *)drawnStringForDate:(NSDate *)date {
    iTermTimestampDrawHelper *helper = [self helper];
    [helper setDate:date forLine:0];
    return [helper stringForRow:0];
}

- (void)postLocaleChange {
    [[NSNotificationCenter defaultCenter] postNotificationName:NSCurrentLocaleDidChangeNotification
                                                        object:nil];
}

// A locale change must remove the strings formatted for the old locale.
- (void)testLocaleChangeEmptiesStringCache {
    [self drawnStringForDate:_date];
    XCTAssertNotNil([iTermTimestampDrawHelper cachedStringForTestingWithDate:_date now:_now]);

    [self postLocaleChange];

    XCTAssertNil([iTermTimestampDrawHelper cachedStringForTestingWithDate:_date now:_now]);
}

// After a locale change, drawing a timestamp must cache its string again, so
// that later draws of the same second do not format it again.
- (void)testStringsAreCachedAgainAfterLocaleChange {
    [self postLocaleChange];

    NSString *drawn = [self drawnStringForDate:_date];

    XCTAssertTrue(drawn.length > 0);
    XCTAssertEqualObjects([iTermTimestampDrawHelper cachedStringForTestingWithDate:_date now:_now],
                          drawn);
}

@end
