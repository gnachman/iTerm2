//
//  iTermWeakVariables.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/5/19.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class iTermVariables;

// A link from one iTermVariables to another that does not own its target.
// Links are never saved, and enumerations skip them to avoid cycles.
@interface iTermWeakVariables : NSObject<NSCopying, NSSecureCoding>
@property (nonatomic, nullable, weak, readonly) iTermVariables *variables;

// YES if the target is computed each time it is read rather than stored.
// See iTermComputedVariables.
@property (nonatomic, readonly) BOOL isComputed;

- (instancetype)initWithVariables:(iTermVariables *)variables NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)aDecoder NS_DESIGNATED_INITIALIZER;

// For subclasses that compute their target by overriding -variables.
- (instancetype)init NS_DESIGNATED_INITIALIZER;

@end

NS_ASSUME_NONNULL_END
