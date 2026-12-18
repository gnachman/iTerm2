//
//  iTermStatusBarLayoutAlgorithmSetting.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/19/19.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern const CGFloat iTermStatusBarViewControllerMargin;

typedef NS_ENUM(NSUInteger, iTermStatusBarLayoutAlgorithmSetting) {
    iTermStatusBarLayoutAlgorithmSettingStable = 0,
    iTermStatusBarLayoutAlgorithmSettingTightlyPacked
};

NS_ASSUME_NONNULL_END
