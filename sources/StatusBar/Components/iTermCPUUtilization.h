//
//  iTermCPUUtilization.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/19/18.
//

#import <Foundation/Foundation.h>
#import "iTermPublisher.h"

NS_ASSUME_NONNULL_BEGIN

@interface iTermLocalCPUUtilizationPublisher: iTermPublisher<NSNumber *>
+ (instancetype)sharedInstance;
@end

NS_ASSUME_NONNULL_END
