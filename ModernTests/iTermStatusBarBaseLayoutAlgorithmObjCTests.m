//
//  iTermStatusBarBaseLayoutAlgorithmObjCTests.m
//  ModernTests
//
//  The initializer of iTermStatusBarBaseLayoutAlgorithm, sent from
//  Objective-C with the mutable array the status bar view controller keeps
//  its container views in. A call from Swift would pass a copy.
//

#import <XCTest/XCTest.h>

#import "iTermStatusBarBaseComponent.h"
#import "iTermStatusBarContainerView.h"

// iTermStatusBarSpringComponent is a Swift class, which ModernTests cannot
// see through iTerm2SharedARC-Swift.h, so it is found by name and sent the one
// class method these tests call.
@protocol iTermStatusBarSpringComponentTestClass<NSObject>
+ (iTermStatusBarBaseComponent *)springComponentWithCompressionResistance:(double)compressionResistance;
@end

@protocol iTermStatusBarBaseLayoutAlgorithmTestInterface<NSObject>
- (instancetype)initWithContainerViews:(NSArray<iTermStatusBarContainerView *> *)containerViews
                         mandatoryView:(iTermStatusBarContainerView *)mandatoryView
                        statusBarWidth:(CGFloat)statusBarWidth
                 removeEmptyComponents:(BOOL)removeEmptyComponents;
- (NSArray<iTermStatusBarContainerView *> *)unhiddenContainerViews;
@end

@interface iTermStatusBarBaseLayoutAlgorithmObjCTests : XCTestCase
@end

@implementation iTermStatusBarBaseLayoutAlgorithmObjCTests

- (iTermStatusBarContainerView *)newView {
    Class<iTermStatusBarSpringComponentTestClass> springClass =
        (Class<iTermStatusBarSpringComponentTestClass>)NSClassFromString(@"iTermStatusBarSpringComponent");
    iTermStatusBarBaseComponent *spring = [springClass springComponentWithCompressionResistance:1];
    return [[iTermStatusBarContainerView alloc] initWithComponent:spring];
}

// The status bar changes its array later; the algorithm keeps the views it
// was made with.
- (void)testTheContainerViewsAreCopied {
    iTermStatusBarContainerView *first = [self newView];
    iTermStatusBarContainerView *second = [self newView];
    NSMutableArray<iTermStatusBarContainerView *> *views = [@[ first, second ] mutableCopy];
    Class algorithmClass = NSClassFromString(@"iTermStatusBarBaseLayoutAlgorithm");
    id<iTermStatusBarBaseLayoutAlgorithmTestInterface> algorithm =
        [(id<iTermStatusBarBaseLayoutAlgorithmTestInterface>)[algorithmClass alloc] initWithContainerViews:views
                                                                                             mandatoryView:nil
                                                                                            statusBarWidth:500
                                                                                     removeEmptyComponents:NO];
    XCTAssertNotNil(algorithm);
    [views removeObjectAtIndex:0];
    XCTAssertEqualObjects([algorithm unhiddenContainerViews], (@[ first, second ]));
}

@end
