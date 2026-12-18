//
//  iTermRemoteGitStateObserverObjCTests.m
//  ModernTests
//
//  Calls iTermGitState and iTermRemoteGitStateObserver from Objective-C, as their callers do. The
//  status bar's setup window creates the git component with no scope, and that nil reaches both
//  initializers.
//

#import <XCTest/XCTest.h>

#import "iTermGitState.h"
#import "iTermVariableScope.h"
#import "iTermVariables.h"

// ModernTests cannot import iTerm2SharedARC-Swift.h, so this declares what these tests call.
@interface iTermGitState (ObjCTests)
@property (nonatomic, readonly) NSTimeInterval age;
- (nullable instancetype)initWithScope:(nullable iTermVariableScope *)scope;
@end

@interface iTermRemoteGitStateObserver : NSObject
- (nullable instancetype)initWithScope:(nullable iTermVariableScope *)scope
                                 block:(void (^_Nullable)(void))block;
@end

@interface iTermRemoteGitStateObserverObjCTests : XCTestCase
@end

@implementation iTermRemoteGitStateObserverObjCTests

- (iTermVariableScope *)scopeWithUserFrame {
    iTermVariables *variables = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextSession owner:(id<iTermObject>)self];
    iTermVariableScope *scope = [[iTermVariableScope alloc] init];
    [scope addVariables:variables toScopeNamed:nil];
    iTermVariables *user = [[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextNone owner:(id<iTermObject>)self];
    [scope setValue:user forVariableNamed:@"user"];
    return scope;
}

- (void)testStateOfANilScopeIsNil {
    XCTAssertNil([[iTermGitState alloc] initWithScope:nil]);
}

- (void)testObserverOfANilScopeNeverRunsItsBlock {
    __block NSInteger count = 0;
    iTermRemoteGitStateObserver *observer =
        [[iTermRemoteGitStateObserver alloc] initWithScope:nil block:^{
            count += 1;
        }];
    XCTAssertNotNil(observer);
    XCTAssertEqual(count, 0);
}

- (void)testObserverWithoutABlockIgnoresChanges {
    iTermVariableScope *scope = [self scopeWithUserFrame];
    iTermRemoteGitStateObserver *observer =
        [[iTermRemoteGitStateObserver alloc] initWithScope:scope block:nil];
    XCTAssertNotNil(observer);
    XCTAssertTrue([scope setValue:@"main" forVariableNamed:iTermGitStateVariableNameGitBranch]);
    XCTAssertNotNil(observer);
}

- (void)testObserverRunsABlockFromObjectiveC {
    iTermVariableScope *scope = [self scopeWithUserFrame];
    __block NSInteger count = 0;
    // The pool releases the observer's references, which the calls below autorelease.
    @autoreleasepool {
        iTermRemoteGitStateObserver *observer =
            [[iTermRemoteGitStateObserver alloc] initWithScope:scope block:^{
                count += 1;
            }];
        XCTAssertTrue([scope setValue:@"main" forVariableNamed:iTermGitStateVariableNameGitBranch]);
        XCTAssertTrue([scope setValue:@"1" forVariableNamed:iTermGitStateVariableNameGitFilesDeleted]);
        XCTAssertEqual(count, 2);
        XCTAssertNotNil(observer);
    }
    XCTAssertTrue([scope setValue:@"other" forVariableNamed:iTermGitStateVariableNameGitBranch]);
    XCTAssertEqual(count, 2);
}

- (void)testAgeFromObjectiveC {
    iTermGitState *state = [[iTermGitState alloc] init];
    state.creationTime = 0;
    const NSTimeInterval first = state.age;
    const NSTimeInterval second = state.age;
    XCTAssertGreaterThan(first, 0);
    XCTAssertGreaterThanOrEqual(second, first);
    state.creationTime = first + 1000000;
    XCTAssertLessThan(state.age, 0);
}

@end
