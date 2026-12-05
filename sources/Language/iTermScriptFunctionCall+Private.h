//
//  iTermScriptFunctionCall+Private.h
//  iTerm2
//
//  Created by George Nachman on 5/20/18.
//

#import "iTermScriptFunctionCall.h"

NS_ASSUME_NONNULL_BEGIN

@class iTermParsedExpression;

@interface iTermScriptFunctionCall()

@property (nonatomic, copy) NSString *namespace;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *connectionKey;

- (void)performFunctionCallFromInvocation:(NSString *)invocation
                                 receiver:(NSString * _Nullable)receiver
                                    scope:(iTermVariableScope *)scope
                                  timeout:(NSTimeInterval)timeout
                       sideEffectsAllowed:(BOOL)sideEffectsAllowed
                               completion:(void (^)(id, NSError *, NSSet<NSString *> *))completion;

- (void)addParameterWithName:(NSString *)name parsedExpression:(iTermParsedExpression *)expression;

// A fresh call with the same name and argument expressions, for reusing a cached
// parse: the per-call evaluation state is not shared. Returns nil when an argument
// can contain a nested call, whose state would be shared.
- (nullable instancetype)copyForReuse;

@end

NS_ASSUME_NONNULL_END
