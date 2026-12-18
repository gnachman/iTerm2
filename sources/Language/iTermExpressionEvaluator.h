//
//  iTermExpressionEvaluator.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 2/28/19.
//

#import <Foundation/Foundation.h>

@class iTermParsedExpression;
@class iTermVariableScope;

NS_ASSUME_NONNULL_BEGIN

@interface iTermExpressionEvaluator : NSObject
// If you access this before calling evaluateWithTimeout you get the result of the synchronous
// evaluation.
@property (nullable, nonatomic, readonly) id value;
@property (nullable, nonatomic, readonly) NSError *error;
@property (nullable, nonatomic, readonly) NSSet<NSString *> *missingValues;
@property (nonatomic) BOOL debug;
@property (nullable, nonatomic, copy) NSString *(^escapingFunction)(NSString *string);
@property (nullable, nonatomic, strong) NSDate *retryUntil;

+ (void)evaluateExpression:(NSString *)expression
                   timeout:(NSTimeInterval)timeout
        sideEffectsAllowed:(BOOL)sideEffectsAllowed
                     scope:(iTermVariableScope *)scope
                completion:(void (^)(id value, NSError *error, NSSet<NSString *> *missingValues))completion;


- (instancetype)initWithParsedExpression:(iTermParsedExpression *)parsedExpression
                              invocation:(nullable NSString *)invocation
                                   scope:(nullable iTermVariableScope *)scope NS_DESIGNATED_INITIALIZER;

- (instancetype)initWithExpressionString:(NSString *)expressionString
                                   scope:(nullable iTermVariableScope *)scope;

- (instancetype)initWithInterpolatedString:(nullable NSString *)interpolatedString
                                     scope:(nullable iTermVariableScope *)scope;

// Renders undefined variable references inline as "[undefined variable <path>]" instead of the
// empty string. Useful for surfacing typos while authoring interpolated strings.
- (instancetype)initWithInterpolatedString:(NSString *)interpolatedString
                                     scope:(nullable iTermVariableScope *)scope
                annotateUndefinedVariables:(BOOL)annotateUndefinedVariables;

// Fails on undefined references
- (instancetype)initWithStrictInterpolatedString:(NSString *)interpolatedString
                                           scope:(nullable iTermVariableScope *)scope;

- (instancetype)init NS_UNAVAILABLE;

// Evaluates an expression. If timeout is 0 then it completes synchronously without making RPCs.
// If the timeout is positive the object will live until the timer fires or the RPC completes.
// Callers do not need to retain a reference to the expression evaluator.
- (void)evaluateWithTimeout:(NSTimeInterval)timeout
         sideEffectsAllowed:(BOOL)sideEffectsAllowed
                 completion:(void (^)(iTermExpressionEvaluator *evaluator))completion;

// How an interpolated string shows a value: strings as is, numbers as
// numbers, arrays as [a, b], null as nothing, and anything else as JSON.
+ (NSString *)stringFromJSONObject:(nullable id)jsonObject;

@end

NS_ASSUME_NONNULL_END
