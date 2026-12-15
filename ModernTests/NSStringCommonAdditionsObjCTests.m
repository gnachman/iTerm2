//
//  NSStringCommonAdditionsObjCTests.m
//  ModernTests
//
//  Calls -stringByRemovingEnclosingBrackets and -stringByDroppingLastCharacters:
//  from Objective-C, so that the receiver and the result stay NSString objects
//  and individual UTF-16 code units (including lone surrogates) can be checked
//  with -characterAtIndex:, which a bridged Swift String could repair or hide.
//

#import <XCTest/XCTest.h>
#import <Foundation/Foundation.h>

// The methods are declared here, not imported, so that this file does not
// depend on which header or language provides them.
@interface NSString (NSStringCommonAdditionsObjCTests)
- (NSString *)stringByRemovingEnclosingBrackets;
- (NSString *)stringByDroppingLastCharacters:(NSInteger)count;
@end

@interface NSStringCommonAdditionsObjCTests : XCTestCase
@end

@implementation NSStringCommonAdditionsObjCTests

// Builds a string from UTF-16 code units, which may include a lone surrogate.
static NSString *StringFromUnits(const unichar *units, NSUInteger count) {
    return [NSString stringWithCharacters:units length:count];
}

#pragma mark - stringByDroppingLastCharacters:

// NSInteger compared with the NSUInteger length converts a negative count to a
// huge unsigned value, so every negative count gives the empty string.
- (void)testDroppingNegativeCountGivesEmptyString {
    XCTAssertEqualObjects([@"abcdef" stringByDroppingLastCharacters:-1], @"");
    XCTAssertEqualObjects([@"abcdef" stringByDroppingLastCharacters:NSIntegerMin], @"");
}

- (void)testDroppingCountsCodeUnitsNotCharacters {
    // U+1F600 is two UTF-16 code units. Dropping one leaves the high surrogate alone.
    NSString *result = [@"a\U0001F600" stringByDroppingLastCharacters:1];
    XCTAssertEqual(result.length, 2u);
    XCTAssertEqual([result characterAtIndex:0], (unichar)'a');
    XCTAssertEqual([result characterAtIndex:1], (unichar)0xD83D);

    // A decomposed é is two code units; dropping one removes only the accent.
    XCTAssertEqualObjects([@"é" stringByDroppingLastCharacters:1], @"e");
}

- (void)testDroppingFromStringWithLoneSurrogate {
    const unichar units[] = { 'a', 0xDC00, 'b' };
    NSString *result = [StringFromUnits(units, 3) stringByDroppingLastCharacters:1];
    XCTAssertEqual(result.length, 2u);
    XCTAssertEqual([result characterAtIndex:1], (unichar)0xDC00);
}

- (void)testDroppingZeroReturnsReceiverItself {
    NSString *receiver = [NSString stringWithFormat:@"%@", @"abc"];
    XCTAssertTrue([receiver stringByDroppingLastCharacters:0] == receiver);
}

#pragma mark - stringByRemovingEnclosingBrackets

- (void)testRemovingBracketsAroundLoneSurrogate {
    const unichar units[] = { '(', 0xD83D, ')' };
    NSString *result = [StringFromUnits(units, 3) stringByRemovingEnclosingBrackets];
    XCTAssertEqual(result.length, 1u);
    XCTAssertEqual([result characterAtIndex:0], (unichar)0xD83D);
}

// The opening bracket is matched as a code unit, so a combining mark that
// follows it is kept after the bracket is removed.
- (void)testRemovingBracketFollowedByCombiningMark {
    NSString *result = [@"(́x)" stringByRemovingEnclosingBrackets];
    XCTAssertEqual(result.length, 2u);
    XCTAssertEqual([result characterAtIndex:0], (unichar)0x0301);
    XCTAssertEqual([result characterAtIndex:1], (unichar)'x');
}

// U+2329 and U+232A decompose canonically to U+3008 and U+3009, which are in
// the bracket table. For a string made by Foundation, -hasPrefix: and
// -hasSuffix: compare code units literally, so the pair is kept. A string
// bridged from Swift compares differently; see
// NSStringCommonAdditionsTests.testCanonicallyEquivalentBracketsAreMatched.
- (void)testCanonicallyEquivalentBracketsAreKeptForFoundationString {
    const unichar units[] = { 0x2329, 'x', 0x232A };
    NSString *receiver = StringFromUnits(units, 3);
    XCTAssertEqualObjects([receiver stringByRemovingEnclosingBrackets], receiver);
}

- (void)testShortStringsReturnReceiverItself {
    NSString *one = [NSString stringWithFormat:@"%@", @"("];
    XCTAssertTrue([one stringByRemovingEnclosingBrackets] == one);
    NSString *empty = [NSString stringWithFormat:@"%@", @""];
    XCTAssertTrue([empty stringByRemovingEnclosingBrackets] == empty);
}

- (void)testUnbracketedStringReturnsReceiverItself {
    NSString *receiver = [NSString stringWithFormat:@"%@", @"abc"];
    XCTAssertTrue([receiver stringByRemovingEnclosingBrackets] == receiver);
}

@end
