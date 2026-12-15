//
//  iTermStatusBarBaseLayoutAlgorithmObjCTests.m
//  ModernTests
//
//  The initializer of iTermStatusBarBaseLayoutAlgorithm, sent from
//  Objective-C with the mutable array the status bar view controller keeps
//  its container views in. A call from Swift would pass a copy.
//

#import <XCTest/XCTest.h>

#import "iTermStatusBarContainerView.h"
#import "iTermStatusBarSpringComponent.h"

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
    iTermStatusBarSpringComponent *spring = [iTermStatusBarSpringComponent springComponentWithCompressionResistance:1];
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
