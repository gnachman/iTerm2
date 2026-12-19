//
//  iTermCursorBlinkFadePresetTests.m
//  ModernTests
//
//  Pins the named cursor blink presets: every value each preset carries and
//  its type (the values are written into the profile when a preset is chosen,
//  in both settings windows), the order the presets popups rely on, the lookup
//  by a popup item's tag, and the comparison that decides which preset the
//  current configuration matches.
//

#import <XCTest/XCTest.h>
#import <objc/runtime.h>

#import "iTermCursorBlinkFadeAnimator.h"

NS_ASSUME_NONNULL_BEGIN

// The class is declared here instead of importing its header, so these tests
// compile the same way whichever language implements the class.
@interface iTermCursorBlinkFadePreset : NSObject
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) NSTimeInterval fadeInDuration;
@property (nonatomic, readonly) NSTimeInterval fadeOutDuration;
@property (nonatomic, readonly) iTermCursorBlinkFadeCurve fadeInCurve;
@property (nonatomic, readonly) iTermCursorBlinkFadeCurve fadeOutCurve;
@property (nonatomic, readonly) NSTimeInterval visibleDwell;
@property (nonatomic, readonly) NSTimeInterval hiddenDwell;
+ (NSArray<iTermCursorBlinkFadePreset *> *)presets;
+ (nullable iTermCursorBlinkFadePreset *)presetWithTag:(NSInteger)tag;
- (BOOL)matchesFadeInDuration:(NSTimeInterval)fadeInDuration
             fadeOutDuration:(NSTimeInterval)fadeOutDuration
                 fadeInCurve:(iTermCursorBlinkFadeCurve)fadeInCurve
                fadeOutCurve:(iTermCursorBlinkFadeCurve)fadeOutCurve
                visibleDwell:(NSTimeInterval)visibleDwell
                 hiddenDwell:(NSTimeInterval)hiddenDwell;
@end

NS_ASSUME_NONNULL_END

@interface iTermCursorBlinkFadePresetTests : XCTestCase
@end

@implementation iTermCursorBlinkFadePresetTests

#pragma mark - Helpers

// Finds a preset by its name rather than its position, so that a test of one
// preset's values does not depend on the order of the list.
- (iTermCursorBlinkFadePreset *)presetNamed:(NSString *)name {
    for (iTermCursorBlinkFadePreset *preset in [iTermCursorBlinkFadePreset presets]) {
        if ([preset.name isEqualToString:name]) {
            return preset;
        }
    }
    XCTFail(@"No preset named %@", name);
    return nil;
}

// Checks every value of a preset exactly. The literals are the ones a user's
// profile receives when the preset is chosen.
- (void)assertPreset:(iTermCursorBlinkFadePreset *)preset
                name:(NSString *)name
      fadeInDuration:(NSTimeInterval)fadeInDuration
     fadeOutDuration:(NSTimeInterval)fadeOutDuration
         fadeInCurve:(iTermCursorBlinkFadeCurve)fadeInCurve
        fadeOutCurve:(iTermCursorBlinkFadeCurve)fadeOutCurve
        visibleDwell:(NSTimeInterval)visibleDwell
         hiddenDwell:(NSTimeInterval)hiddenDwell {
    XCTAssertNotNil(preset);
    XCTAssertEqualObjects(preset.name, name);
    XCTAssertEqual(preset.fadeInDuration, fadeInDuration, @"%@ fade in duration", name);
    XCTAssertEqual(preset.fadeOutDuration, fadeOutDuration, @"%@ fade out duration", name);
    XCTAssertEqual(preset.fadeInCurve, fadeInCurve, @"%@ fade in curve", name);
    XCTAssertEqual(preset.fadeOutCurve, fadeOutCurve, @"%@ fade out curve", name);
    XCTAssertEqual(preset.visibleDwell, visibleDwell, @"%@ visible dwell", name);
    XCTAssertEqual(preset.hiddenDwell, hiddenDwell, @"%@ hidden dwell", name);
}

// Asks a preset whether it matches its own values with one value replaced.
// The index says which value: 0 fade in duration, 1 fade out duration,
// 2 visible dwell, 3 hidden dwell.
- (BOOL)preset:(iTermCursorBlinkFadePreset *)p matchesWithTime:(NSInteger)index replacedBy:(NSTimeInterval)value {
    return [p matchesFadeInDuration:index == 0 ? value : p.fadeInDuration
                    fadeOutDuration:index == 1 ? value : p.fadeOutDuration
                        fadeInCurve:p.fadeInCurve
                       fadeOutCurve:p.fadeOutCurve
                       visibleDwell:index == 2 ? value : p.visibleDwell
                        hiddenDwell:index == 3 ? value : p.hiddenDwell];
}

- (NSTimeInterval)timeOfPreset:(iTermCursorBlinkFadePreset *)p index:(NSInteger)index {
    switch (index) {
        case 0:
            return p.fadeInDuration;
        case 1:
            return p.fadeOutDuration;
        case 2:
            return p.visibleDwell;
        case 3:
            return p.hiddenDwell;
    }
    XCTFail(@"Bad index %@", @(index));
    return 0;
}

// For each preset, the given time value moved down and up by a tenth of a
// second must not match.
- (void)assertTimeIndexIsCompared:(NSInteger)index {
    for (iTermCursorBlinkFadePreset *p in [iTermCursorBlinkFadePreset presets]) {
        const NSTimeInterval t = [self timeOfPreset:p index:index];
        XCTAssertFalse([self preset:p matchesWithTime:index replacedBy:t + 0.1], @"%@ +0.1", p.name);
        XCTAssertFalse([self preset:p matchesWithTime:index replacedBy:t - 0.1], @"%@ -0.1", p.name);
    }
}

#pragma mark - Values of each preset

- (void)testBreathingValues {
    [self assertPreset:[self presetNamed:@"Breathing"]
                  name:@"Breathing"
        fadeInDuration:0.9
       fadeOutDuration:0.9
           fadeInCurve:iTermCursorBlinkFadeCurveEaseInOut
          fadeOutCurve:iTermCursorBlinkFadeCurveEaseInOut
          visibleDwell:0.5
           hiddenDwell:0.5];
}

- (void)testLinearValues {
    [self assertPreset:[self presetNamed:@"Linear"]
                  name:@"Linear"
        fadeInDuration:0.4
       fadeOutDuration:0.4
           fadeInCurve:iTermCursorBlinkFadeCurveLinear
          fadeOutCurve:iTermCursorBlinkFadeCurveLinear
          visibleDwell:0.7
           hiddenDwell:0.5];
}

- (void)testFastValues {
    [self assertPreset:[self presetNamed:@"Fast"]
                  name:@"Fast"
        fadeInDuration:0.2
       fadeOutDuration:0.2
           fadeInCurve:iTermCursorBlinkFadeCurveEaseInOut
          fadeOutCurve:iTermCursorBlinkFadeCurveEaseInOut
          visibleDwell:0.7
           hiddenDwell:0.2];
}

- (void)testSlowValues {
    [self assertPreset:[self presetNamed:@"Slow"]
                  name:@"Slow"
        fadeInDuration:0.5
       fadeOutDuration:0.75
           fadeInCurve:iTermCursorBlinkFadeCurveEaseInOut
          fadeOutCurve:iTermCursorBlinkFadeCurveEaseInOut
          visibleDwell:1.0
           hiddenDwell:0.2];
}

- (void)testSubtleValues {
    [self assertPreset:[self presetNamed:@"Subtle"]
                  name:@"Subtle"
        fadeInDuration:0.15
       fadeOutDuration:0.15
           fadeInCurve:iTermCursorBlinkFadeCurveEaseInOut
          fadeOutCurve:iTermCursorBlinkFadeCurveEaseInOut
          visibleDwell:0.9
           hiddenDwell:0.2];
}

// The values are doubles and the curves are NSIntegers, as the profile keys
// that receive them expect, and the methods take and return the same types.
- (void)testTypesOfValuesAndMethods {
    Class cls = [iTermCursorBlinkFadePreset class];
    NSDictionary<NSString *, NSString *> *instanceMethods = @{
        @"name": @"@16@0:8",
        @"fadeInDuration": @"d16@0:8",
        @"fadeOutDuration": @"d16@0:8",
        @"fadeInCurve": @"q16@0:8",
        @"fadeOutCurve": @"q16@0:8",
        @"visibleDwell": @"d16@0:8",
        @"hiddenDwell": @"d16@0:8",
        @"matchesFadeInDuration:fadeOutDuration:fadeInCurve:fadeOutCurve:visibleDwell:hiddenDwell:": @"B64@0:8d16d24q32q40d48d56",
    };
    for (NSString *selectorName in instanceMethods) {
        Method method = class_getInstanceMethod(cls, NSSelectorFromString(selectorName));
        XCTAssertTrue(method != NULL, @"%@", selectorName);
        if (method) {
            XCTAssertEqualObjects(@(method_getTypeEncoding(method)), instanceMethods[selectorName], @"%@", selectorName);
        }
    }
    NSDictionary<NSString *, NSString *> *classMethods = @{
        @"presets": @"@16@0:8",
        @"presetWithTag:": @"@24@0:8q16",
    };
    for (NSString *selectorName in classMethods) {
        Method method = class_getClassMethod(cls, NSSelectorFromString(selectorName));
        XCTAssertTrue(method != NULL, @"%@", selectorName);
        if (method) {
            XCTAssertEqualObjects(@(method_getTypeEncoding(method)), classMethods[selectorName], @"%@", selectorName);
        }
    }
    for (iTermCursorBlinkFadePreset *preset in [iTermCursorBlinkFadePreset presets]) {
        XCTAssertTrue([preset.name isKindOfClass:[NSString class]]);
    }
}

#pragma mark - The list and the lookup by tag

// The popups' items are tagged 0 to 4 in this order.
- (void)testPresetOrder {
    NSArray<NSString *> *names = [[iTermCursorBlinkFadePreset presets] valueForKey:@"name"];
    XCTAssertEqualObjects(names, (@[ @"Breathing", @"Linear", @"Fast", @"Slow", @"Subtle" ]));
}

- (void)testPresetWithTagReturnsThePresetAtThatIndex {
    NSArray<iTermCursorBlinkFadePreset *> *presets = [iTermCursorBlinkFadePreset presets];
    XCTAssertEqual(presets.count, 5u);
    for (NSInteger tag = 0; tag < (NSInteger)presets.count; tag++) {
        XCTAssertEqual([iTermCursorBlinkFadePreset presetWithTag:tag], presets[tag], @"tag %@", @(tag));
    }
}

- (void)testPresetWithNegativeTagIsNil {
    XCTAssertNil([iTermCursorBlinkFadePreset presetWithTag:-1]);
    XCTAssertNil([iTermCursorBlinkFadePreset presetWithTag:NSIntegerMin]);
}

- (void)testPresetWithTagPastTheEndIsNil {
    XCTAssertNil([iTermCursorBlinkFadePreset presetWithTag:5]);
    XCTAssertNil([iTermCursorBlinkFadePreset presetWithTag:NSIntegerMax]);
}

// The presets are made once and shared, so every request gets the same objects.
- (void)testPresetsAreMadeOnce {
    NSArray<iTermCursorBlinkFadePreset *> *first = [iTermCursorBlinkFadePreset presets];
    NSArray<iTermCursorBlinkFadePreset *> *second = [iTermCursorBlinkFadePreset presets];
    XCTAssertEqual(first.count, second.count);
    for (NSUInteger i = 0; i < MIN(first.count, second.count); i++) {
        XCTAssertEqual(first[i], second[i], @"index %@", @(i));
    }
}

// Key-value coding reaches the properties by name.
- (void)testPropertiesByKeyValueCoding {
    iTermCursorBlinkFadePreset *subtle = [self presetNamed:@"Subtle"];
    XCTAssertEqualObjects([subtle valueForKey:@"name"], @"Subtle");
    XCTAssertEqualObjects([subtle valueForKey:@"fadeOutCurve"], @(iTermCursorBlinkFadeCurveEaseInOut));
    XCTAssertEqualObjects([subtle valueForKey:@"hiddenDwell"], @0.2);
    XCTAssertEqual(strcmp([[subtle valueForKey:@"hiddenDwell"] objCType], @encode(double)), 0);
}

#pragma mark - Matching

- (void)testEachPresetMatchesItsOwnValues {
    for (iTermCursorBlinkFadePreset *p in [iTermCursorBlinkFadePreset presets]) {
        XCTAssertTrue([p matchesFadeInDuration:p.fadeInDuration
                               fadeOutDuration:p.fadeOutDuration
                                   fadeInCurve:p.fadeInCurve
                                  fadeOutCurve:p.fadeOutCurve
                                  visibleDwell:p.visibleDwell
                                   hiddenDwell:p.hiddenDwell], @"%@", p.name);
    }
}

- (void)testFadeInDurationIsCompared {
    [self assertTimeIndexIsCompared:0];
}

- (void)testFadeOutDurationIsCompared {
    [self assertTimeIndexIsCompared:1];
}

- (void)testVisibleDwellIsCompared {
    [self assertTimeIndexIsCompared:2];
}

- (void)testHiddenDwellIsCompared {
    [self assertTimeIndexIsCompared:3];
}

// Curves are compared exactly, including a value no curve has, which a
// hand-edited profile can hold.
- (void)testFadeInCurveIsCompared {
    for (iTermCursorBlinkFadePreset *p in [iTermCursorBlinkFadePreset presets]) {
        for (NSInteger curve = -1; curve <= 99; curve += (curve == 4 ? 95 : 1)) {
            const BOOL expected = (curve == p.fadeInCurve);
            XCTAssertEqual([p matchesFadeInDuration:p.fadeInDuration
                                    fadeOutDuration:p.fadeOutDuration
                                        fadeInCurve:(iTermCursorBlinkFadeCurve)curve
                                       fadeOutCurve:p.fadeOutCurve
                                       visibleDwell:p.visibleDwell
                                        hiddenDwell:p.hiddenDwell], expected, @"%@ curve %@", p.name, @(curve));
        }
    }
}

- (void)testFadeOutCurveIsCompared {
    for (iTermCursorBlinkFadePreset *p in [iTermCursorBlinkFadePreset presets]) {
        for (NSInteger curve = -1; curve <= 99; curve += (curve == 4 ? 95 : 1)) {
            const BOOL expected = (curve == p.fadeOutCurve);
            XCTAssertEqual([p matchesFadeInDuration:p.fadeInDuration
                                    fadeOutDuration:p.fadeOutDuration
                                        fadeInCurve:p.fadeInCurve
                                       fadeOutCurve:(iTermCursorBlinkFadeCurve)curve
                                       visibleDwell:p.visibleDwell
                                        hiddenDwell:p.hiddenDwell], expected, @"%@ curve %@", p.name, @(curve));
        }
    }
}

// Times within a thousandth of a second of the preset's match; times further
// away do not, so values that were rounded when stored still match.
- (void)testToleranceIsAThousandthOfASecond {
    for (iTermCursorBlinkFadePreset *p in [iTermCursorBlinkFadePreset presets]) {
        for (NSInteger index = 0; index < 4; index++) {
            const NSTimeInterval t = [self timeOfPreset:p index:index];
            XCTAssertTrue([self preset:p matchesWithTime:index replacedBy:t + 0.0009], @"%@ %@ +0.0009", p.name, @(index));
            XCTAssertTrue([self preset:p matchesWithTime:index replacedBy:t - 0.0009], @"%@ %@ -0.0009", p.name, @(index));
            XCTAssertFalse([self preset:p matchesWithTime:index replacedBy:t + 0.0011], @"%@ %@ +0.0011", p.name, @(index));
            XCTAssertFalse([self preset:p matchesWithTime:index replacedBy:t - 0.0011], @"%@ %@ -0.0011", p.name, @(index));
        }
    }
}

// A time that is not a number matches nothing.
- (void)testNaNDoesNotMatch {
    for (iTermCursorBlinkFadePreset *p in [iTermCursorBlinkFadePreset presets]) {
        for (NSInteger index = 0; index < 4; index++) {
            XCTAssertFalse([self preset:p matchesWithTime:index replacedBy:NAN], @"%@ %@", p.name, @(index));
        }
    }
}

@end
