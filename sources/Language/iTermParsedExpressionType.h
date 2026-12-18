//
//  iTermParsedExpressionType.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/1/19.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, iTermParsedExpressionType) {
    iTermParsedExpressionTypeNil,
    iTermParsedExpressionTypeArrayOfExpressions,
    iTermParsedExpressionTypeArrayOfValues,
    iTermParsedExpressionTypeString,  // This only occurs inside interpolated string parts arrays.
    iTermParsedExpressionTypeSubexpression,
    iTermParsedExpressionTypeFunctionCall,
    iTermParsedExpressionTypeError,
    iTermParsedExpressionTypeInterpolatedString,
    iTermParsedExpressionTypeReference,
    iTermParsedExpressionTypeIndirectValue,

    // These two are only produced if you request an AST from the expression parser
    iTermParsedExpressionTypeVariableReference,
    iTermParsedExpressionTypeArrayLookup,
    iTermParsedExpressionTypeFunctionCalls,

    // Note: When adding new types, also update the Python function iterm2_encode().
};

@protocol iTermExpressionParserPlaceholder<NSObject>
@property (nonatomic, readonly, copy) NSString *path;
- (iTermParsedExpressionType)expressionType;
@end

NS_ASSUME_NONNULL_END
