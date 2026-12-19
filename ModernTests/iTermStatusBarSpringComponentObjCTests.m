//
//  iTermStatusBarSpringComponentObjCTests.m
//  ModernTests
//
//  +[iTermStatusBarSpringComponent springComponentWithCompressionResistance:].
//  The app's callers of this factory are Objective-C and send
//  springComponentWithCompressionResistance:, so the test sends that selector
//  from Objective-C.
//

#import <XCTest/XCTest.h>

#import "iTermStatusBarBaseComponent.h"

// iTermStatusBarSpringComponent is a Swift class, which ModernTests cannot
// see through iTerm2SharedARC-Swift.h, so it is found by name and sent the one
// class method these tests call.
@protocol iTermStatusBarSpringComponentObjCTestClass<NSObject>
+ (iTermStatusBarBaseComponent *)springComponentWithCompressionResistance:(double)compressionResistance;
@end

@interface iTermStatusBarSpringComponentObjCTests : XCTestCase
@end

@implementation iTermStatusBarSpringComponentObjCTests

// The factory method makes a spring of exactly this class, with no scope,
// whose only configuration is the compression resistance knob.
- (void)testTheFactoryMethodSetsTheCompressionResistance {
    Class springClass = NSClassFromString(@"iTermStatusBarSpringComponent");
    XCTAssertNotNil(springClass);
    iTermStatusBarBaseComponent *spring =
        [(Class<iTermStatusBarSpringComponentObjCTestClass>)springClass springComponentWithCompressionResistance:3.5];
    XCTAssertEqual([spring class], springClass);
    XCTAssertNil(spring.scope);
    NSDictionary *expected = @{ iTermStatusBarComponentConfigurationKeyKnobValues:
                                    @{ @"iTermStatusBarSpringComponentSpringConstantKey": @3.5 } };
    XCTAssertEqualObjects(spring.configuration, expected);
}

@end
