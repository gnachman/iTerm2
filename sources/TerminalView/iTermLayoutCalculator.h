//
//  iTermLayoutCalculator.h
//  iTerm2
//
//  Created by George Nachman on 2/25/26.
//
//  Pure layout calculation logic extracted from iTermRootTerminalView for testability.
//  This class takes layout inputs (dimensions, flags) and returns frame rects
//  with no direct AppKit dependencies.
//

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

#import "iTermLayoutCalculatorTypes.h"

NS_ASSUME_NONNULL_BEGIN

/// Pure layout calculator with no AppKit dependencies.
/// All layout logic is encapsulated here for easy unit testing.
@interface iTermLayoutCalculator : NSObject

/// Calculate layout frames given input parameters.
/// This is a pure function with no side effects.
+ (iTermLayoutOutputs)calculateLayoutWithInputs:(iTermLayoutInputs)inputs;

/// Calculate the tab view frame, optionally shrinking for fullscreen tab bar.
/// This handles the case when the tab bar is a titlebar accessory that overlaps content.
+ (CGRect)tabViewFrameByShrinkingForFullScreenTabBar:(CGRect)frame
                                          withInputs:(iTermLayoutInputs)inputs
    NS_SWIFT_NAME(tabViewFrame(byShrinkingForFullScreenTabBar:with:));

/// Calculate the toolbelt frame.
+ (CGRect)toolbeltFrameWithInputs:(iTermLayoutInputs)inputs;

/// Calculate layout for hidden tab bar case.
+ (iTermLayoutOutputs)calculateLayoutWithHiddenTabBarInputs:(iTermLayoutInputs)inputs;

/// Calculate layout for visible top tab bar.
+ (iTermLayoutOutputs)calculateLayoutWithVisibleTopTabBarInputs:(iTermLayoutInputs)inputs;

/// Calculate layout for visible bottom tab bar.
+ (iTermLayoutOutputs)calculateLayoutWithVisibleBottomTabBarInputs:(iTermLayoutInputs)inputs;

/// Calculate layout for visible left tab bar.
+ (iTermLayoutOutputs)calculateLayoutWithVisibleLeftTabBarInputs:(iTermLayoutInputs)inputs;

/// Calculate layout for visible right tab bar.
+ (iTermLayoutOutputs)calculateLayoutWithVisibleRightTabBarInputs:(iTermLayoutInputs)inputs;

@end

NS_ASSUME_NONNULL_END
