//
//  iTermSwiftyString.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/12/18.
//

#import <Foundation/Foundation.h>
#import "iTermGenericEvaluator.h"

NS_ASSUME_NONNULL_BEGIN

@class iTermVariableReference;
@class iTermVariableScope;

// Represents a string with interpolated components like:
//   foo\(f())bar
// Nested interpolation is supported.
@interface iTermSwiftyString : iTermGenericEvaluator

@property (nonatomic, copy) NSString *swiftyString;
@property (nullable, nonatomic, readonly) NSString *evaluatedString;

- (void)evaluateSynchronously:(BOOL)synchronously
           sideEffectsAllowed:(BOOL)sideEffectsAllowed
                   withScope:(nullable iTermVariableScope *)scope
                   completion:(void (^)(NSString * _Nullable result, NSError * _Nullable error, NSSet<NSString *> * _Nullable missing))completion;

@end

// Like iTermSwiftyString, but references to undefined variables render inline as
// "[undefined variable <path>]" rather than silently evaluating to an empty string. This makes
// typos and unavailable variables obvious when authoring interpolated strings (e.g. in the
// Interpolated String status bar component).
@interface iTermAnnotatingSwiftyString : iTermSwiftyString
@end

// Like iTermSwiftyString, but a reference to an undefined variable is an evaluation error
// regardless of the laxNilPolicyInInterpolatedStrings advanced setting. Use it where a typo
// should be reported rather than rendered as an empty string. Write `name?` to allow an
// undefined value.
@interface iTermStrictSwiftyString : iTermSwiftyString
@end

@interface iTermExpressionObserver: iTermGenericEvaluator
@end

// Just stores the swifty string and does nothing else. Evaluated string will always be empty.
// Is free of side effects.
@interface iTermSwiftyStringPlaceholder : iTermSwiftyString

- (instancetype)initWithString:(NSString *)swiftyString NS_DESIGNATED_INITIALIZER;

- (instancetype)initWithScope:(nullable iTermVariableScope *)scope
                   sourcePath:(NSString *)sourcePath
              destinationPath:(nullable NSString *)destinationPath
           sideEffectsAllowed:(BOOL)sideEffectsAllowed NS_UNAVAILABLE;

- (instancetype)initWithString:(NSString *)swiftyString
                         scope:(nullable iTermVariableScope *)scope
            sideEffectsAllowed:(BOOL)sideEffectsAllowed
                      observer:(NSString *(^ _Nullable)(NSString * _Nullable newValue, NSError * _Nullable error))observer NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
