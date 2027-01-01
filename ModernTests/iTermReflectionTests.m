//
//  iTermReflectionTests.m
//  ModernTests
//
//  Covers how iTermReflectionMethodArgument extracts class names from object
//  type encodings. The Objective-C runtime does not parse quoted class names
//  in method type encodings, so these tests call the type-string parser
//  directly rather than going through a registered method.
//

#import <XCTest/XCTest.h>

// iTermReflectionMethodArgument is implemented in Swift. ModernTests cannot import
// iTerm2SharedARC-Swift.h, so declare what these tests use. The values match
// iTermReflectionMethodArgumentType.
typedef NS_ENUM(NSUInteger, iTermReflectionMethodArgumentType) {
    iTermReflectionMethodArgumentTypeObject = 0,
};

@interface iTermReflectionMethodArgument : NSObject
@property (nonatomic, readonly) NSString *argumentName;
@property (nonatomic, readonly) iTermReflectionMethodArgumentType type;
@property (nonatomic, readonly) NSString *className;
+ (iTermReflectionMethodArgument *)argumentForTypeString:(NSString *)typeString
                                            argumentName:(NSString *)argumentName;
@end

@interface iTermReflectionTests : XCTestCase
@end

@implementation iTermReflectionTests

- (iTermReflectionMethodArgument *)argumentForTypeString:(NSString *)typeString {
    iTermReflectionMethodArgument *argument =
        [iTermReflectionMethodArgument argumentForTypeString:typeString argumentName:@"value"];
    XCTAssertEqualObjects(argument.argumentName, @"value");
    return argument;
}

- (void)testQuotedClassNameIsExtractedWhole {
    iTermReflectionMethodArgument *argument = [self argumentForTypeString:@"@\"NSString\""];
    XCTAssertEqual(argument.type, iTermReflectionMethodArgumentTypeObject);
    XCTAssertEqualObjects(argument.className, @"NSString");
}

- (void)testSingleCharacterClassName {
    iTermReflectionMethodArgument *argument = [self argumentForTypeString:@"@\"X\""];
    XCTAssertEqual(argument.type, iTermReflectionMethodArgumentTypeObject);
    XCTAssertEqualObjects(argument.className, @"X");
}

- (void)testEmptyQuotedClassName {
    iTermReflectionMethodArgument *argument = [self argumentForTypeString:@"@\"\""];
    XCTAssertEqual(argument.type, iTermReflectionMethodArgumentTypeObject);
    XCTAssertEqualObjects(argument.className, @"");
}

- (void)testUnquotedObjectFallsBackToNSObject {
    iTermReflectionMethodArgument *argument = [self argumentForTypeString:@"@"];
    XCTAssertEqual(argument.type, iTermReflectionMethodArgumentTypeObject);
    XCTAssertEqualObjects(argument.className, @"NSObject");
}

@end
