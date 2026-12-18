//
//  iTermStatusBarLayoutAlgorithm.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/19/19.
//

#import <Foundation/Foundation.h>
#import "iTermStatusBarLayoutAlgorithmSetting.h"

NS_ASSUME_NONNULL_BEGIN

@class iTermStatusBarContainerView;

@interface iTermStatusBarLayoutAlgorithm : NSObject
@property (nullable, nonatomic, strong, readonly) iTermStatusBarContainerView *mandatoryView;
@property (nonatomic) BOOL removeEmptyComponents;

+ (instancetype)layoutAlgorithmWithContainerViews:(NSArray<iTermStatusBarContainerView *> *)containerViews
                                    mandatoryView:(nullable iTermStatusBarContainerView *)mandatoryView
                                   statusBarWidth:(CGFloat)statusBarWidth
                                          setting:(iTermStatusBarLayoutAlgorithmSetting)setting
                            removeEmptyComponents:(BOOL)removeEmptyComponents;

// This is for subclasses, not clients.
- (instancetype)initWithContainerViews:(NSArray<iTermStatusBarContainerView *> *)containerViews
                         mandatoryView:(nullable iTermStatusBarContainerView *)mandatoryView
                        statusBarWidth:(CGFloat)statusBarWidth
                 removeEmptyComponents:(BOOL)removeEmptyComponents NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (NSArray<iTermStatusBarContainerView *> *)visibleContainerViews;

@end

NS_ASSUME_NONNULL_END
