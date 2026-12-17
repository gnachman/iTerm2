//
//  iTermParsedExpressionNilArgumentTests.m
//  ModernTests
//
//  Characterization tests for the iTermParsedExpression cases that Swift
//  cannot reach through the current header: nil passed where the header
//  promises an object, and a mutable string passed to a placeholder's path.
//  The classes are found by name and their methods are declared here, so that
//  this file does not depend on which header or language provides them.
//

#import <XCTest/XCTest.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@protocol iTermParsedExpressionNilArgumentTestsExpression<NSObject>
@property (nonatomic, readonly) NSUInteger expressionType;
@property (nonatomic, readonly, nullable) id object;
@property (nonatomic) BOOL optional;
@property (nonatomic, readonly) NSError *error;
- (instancetype)initWithOptionalObject:(nullable id)object;
- (instancetype)initWithErrorCode:(int)code reason:(nullable NSString *)reason;
- (id<iTermParsedExpressionNilArgumentTestsExpression>)deoptionalized;
@end

@protocol iTermParsedExpressionNilArgumentTestsPlaceholder<NSObject>
@property (nonatomic, readonly, copy) NSString *path;
- (instancetype)initWithPath:(NSString *)path;
- (instancetype)initWithPath:(NSString *)path indexExpression:(id)indexExpression;
@end

@protocol iTermParsedExpressionNilArgumentTestsSubexpression<NSObject>
- (instancetype)initWithNumber:(NSNumber *)number;
@end

NS_ASSUME_NONNULL_END

// The raw values of iTermParsedExpressionType that these tests compare with.
static const NSUInteger iTermParsedExpressionNilArgumentTestsTypeNil = 0;
static const NSUInteger iTermParsedExpressionNilArgumentTestsTypeError = 6;

@interface iTermParsedExpressionNilArgumentTests : XCTestCase
@end

@implementation iTermParsedExpressionNilArgumentTests

- (id<iTermParsedExpressionNilArgumentTestsExpression>)newExpression {
    Class theClass = NSClassFromString(@"iTermParsedExpression");
    XCTAssertNotNil(theClass);
    return (id<iTermParsedExpressionNilArgumentTestsExpression>)[theClass alloc];
}

// A nil optional object makes an optional Nil expression. It has no fallback
// error: with the optional flag cleared, deoptionalized keeps it Nil.
- (void)testInitWithNilOptionalObjectIsOptionalNilWithNoFallbackError {
    id<iTermParsedExpressionNilArgumentTestsExpression> expression = [[self newExpression] initWithOptionalObject:nil];
    XCTAssertEqual(expression.expressionType, iTermParsedExpressionNilArgumentTestsTypeNil);
    XCTAssertNil(expression.object);
    XCTAssertTrue(expression.optional);
    XCTAssertEqualObjects(expression.description, @"<Expr nil?>");

    expression.optional = NO;
    id<iTermParsedExpressionNilArgumentTestsExpression> deoptionalized = [expression deoptionalized];
    XCTAssertEqual(deoptionalized.expressionType, iTermParsedExpressionNilArgumentTestsTypeNil);
    XCTAssertFalse(deoptionalized.optional);
}

// A nil reason gives the error a generic description.
- (void)testInitWithErrorCodeAndNilReasonSaysUnknownError {
    id<iTermParsedExpressionNilArgumentTestsExpression> expression = [[self newExpression] initWithErrorCode:5 reason:nil];
    XCTAssertEqual(expression.expressionType, iTermParsedExpressionNilArgumentTestsTypeError);
    XCTAssertEqualObjects(expression.error.domain, @"com.iterm2.parser");
    XCTAssertEqual(expression.error.code, 5);
    XCTAssertEqualObjects(expression.error.localizedDescription, @"Unknown error");
}

// The placeholders copy the path, so a mutable string changed afterwards
// does not change it.
- (void)testPlaceholdersCopyTheirPath {
    NSMutableString *path = [NSMutableString stringWithString:@"a.b"];
    Class variableClass = NSClassFromString(@"iTermExpressionParserVariableReferencePlaceholder");
    Class lookupClass = NSClassFromString(@"iTermExpressionParserArrayDereferencePlaceholder");
    XCTAssertNotNil(variableClass);
    XCTAssertNotNil(lookupClass);
    Class subexpressionClass = NSClassFromString(@"iTermSubexpression");
    XCTAssertNotNil(subexpressionClass);
    id index = [(id<iTermParsedExpressionNilArgumentTestsSubexpression>)[subexpressionClass alloc] initWithNumber:@1];
    id<iTermParsedExpressionNilArgumentTestsPlaceholder> variable =
        [(id<iTermParsedExpressionNilArgumentTestsPlaceholder>)[variableClass alloc] initWithPath:path];
    id<iTermParsedExpressionNilArgumentTestsPlaceholder> lookup =
        [(id<iTermParsedExpressionNilArgumentTestsPlaceholder>)[lookupClass alloc] initWithPath:path
                                                                                indexExpression:index];
    [path setString:@"changed"];
    XCTAssertEqualObjects(variable.path, @"a.b");
    XCTAssertEqualObjects(lookup.path, @"a.b");
}

@end
