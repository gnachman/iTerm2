//
//  iTermExpressionParser.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/20/18.
//

#import <Foundation/Foundation.h>
#import <CoreParse/CoreParse.h>
#import "iTermParsedExpressionType.h"

@class iTermParsedExpression;
@class iTermVariableScope;

// See +interpolatedStringByDisablingFunctionCalls:.
extern NSString *const iTermInterpolatedStringNoFunctionCallsMarker;

@interface iTermExpressionParser : NSObject <CPParserDelegate, CPTokeniserDelegate>

// Use this to get an instance. Only on the main thread.
// Parses strings like: foo(x:y)
+ (instancetype)callParser NS_SWIFT_NAME(callParser());

// Parses expressions, like:
// 1
// "foo \(bar)"
// [1, 2]
+ (instancetype)expressionParser NS_SWIFT_NAME(expressionParser());

- (instancetype)init NS_UNAVAILABLE;

- (iTermParsedExpression *)parse:(NSString *)invocation scope:(iTermVariableScope *)scope;

+ (iTermParsedExpression *)parsedExpressionWithInterpolatedString:(NSString *)swifty
                                                            scope:(iTermVariableScope *)scope;

// Strings get passed through escapingFunction, if nonnil.
+ (iTermParsedExpression *)parsedExpressionWithInterpolatedString:(NSString *)swifty
                                                 escapingFunction:(NSString *(^)(NSString *string))escapingFunction
                                                            scope:(iTermVariableScope *)scope
                                                           strict:(BOOL)strict;

// When annotateUndefinedVariables is YES, a reference to an undefined variable is rendered inline
// as "[undefined variable <path>]" instead of being silently replaced with an empty string. This
// makes typos and unavailable variables obvious while authoring interpolated strings.
+ (iTermParsedExpression *)parsedExpressionWithInterpolatedString:(NSString *)swifty
                                                 escapingFunction:(NSString *(^)(NSString *string))escapingFunction
                                                            scope:(iTermVariableScope *)scope
                                                           strict:(BOOL)strict
                                       annotateUndefinedVariables:(BOOL)annotateUndefinedVariables;

// An interpolated string that begins with \! may not call functions. The marker is not part of the
// string's value. Anywhere a function call occurs in the remainder, including in nested interpolated
// strings, there is an error instead. This is enforced each time the string is parsed, so it does
// not matter which variables are defined at any particular time.
//
// Returns a string that evaluates as `swifty` does but that cannot call functions. Use this for
// interpolated strings that come from an untrusted source, such as a control sequence. Doing this to
// the result again does not change it. Text that begins with \! keeps it unless it is a string this
// returned.
+ (NSString *)interpolatedStringByDisablingFunctionCalls:(NSString *)swifty;

// Like interpolatedStringByDisablingFunctionCalls:, but for a directory setting. With tmux, such a
// setting may have tmux formats, and those can run commands without calling a function. This always
// marks a string that could have one, and tmux integration does not let tmux expand formats in a
// marked directory.
+ (NSString *)untrustedDirectory:(NSString *)swifty;

// Returns a value for a directory setting that evaluates to exactly `path`, including with tmux.
+ (NSString *)directoryForLiteralPath:(NSString *)path;

// Does it begin with the marker? Use this instead of -hasPrefix:, which can fail to find the marker
// when a combining mark follows it.
+ (BOOL)functionCallsAreDisabledInInterpolatedString:(NSString *)swifty;

// Removes the marker, if there is one.
+ (NSString *)interpolatedStringByRemovingNoFunctionCallsMarker:(NSString *)swifty;

// Given an invocation like foo(x: "bar", y: [1, 2]) returns the signature like foo(x,y)
+ (NSString *)signatureForFunctionCallInvocation:(NSString *)invocation
                                           error:(out NSError *__autoreleasing *)error;

@end

