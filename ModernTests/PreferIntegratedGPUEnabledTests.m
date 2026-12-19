//
//  PreferIntegratedGPUEnabledTests.m
//  ModernTests
//
//  “Prefer integrated to discrete GPU” only means something on a Mac with both kinds of GPU.
//  The Advanced GPU Settings sheet disabled it elsewhere, but the generic preference binding
//  re-enabled it, so it could be toggled on a single-GPU Mac (QA finding F-254). The binding now
//  asks the same question the sheet does.
//

#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>

// The class under test, declared here rather than imported so that these tests compile against an
// implementation in either language.
@interface iTermAdvancedGPUSettingsViewController : NSViewController
+ (BOOL)canPreferIntegratedGPUWithLowPowerFlags:(NSArray<NSNumber *> *)lowPowerFlags;
@end

@interface PreferIntegratedGPUEnabledTests : XCTestCase
@end

@implementation PreferIntegratedGPUEnabledTests

- (void)testSingleDiscreteGPUCannotPreferIntegrated {
    XCTAssertFalse([iTermAdvancedGPUSettingsViewController canPreferIntegratedGPUWithLowPowerFlags:@[ @NO ]]);
}

- (void)testSingleIntegratedGPUCannotPreferIntegrated {
    XCTAssertFalse([iTermAdvancedGPUSettingsViewController canPreferIntegratedGPUWithLowPowerFlags:@[ @YES ]]);
}

- (void)testNoGPUCannotPreferIntegrated {
    XCTAssertFalse([iTermAdvancedGPUSettingsViewController canPreferIntegratedGPUWithLowPowerFlags:[NSArray array]]);
}

// A nil list, sent from Objective-C, is the same as an empty one.
- (void)testNilFlagsCannotPreferIntegrated {
    NSArray<NSNumber *> *flags = nil;
    XCTAssertFalse([iTermAdvancedGPUSettingsViewController canPreferIntegratedGPUWithLowPowerFlags:flags]);
}

- (void)testIntegratedAndDiscreteCanPreferIntegrated {
    NSArray<NSNumber *> *flags = @[ @NO, @YES ];
    XCTAssertTrue([iTermAdvancedGPUSettingsViewController canPreferIntegratedGPUWithLowPowerFlags:flags]);
}

@end
