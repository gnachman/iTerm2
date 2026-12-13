//
//  TmuxAllPanesSubscriptionGatingTests.m
//  ModernTests
//
//  Before 3.7, tmux checks an every-window (@*) or every-pane (%*) subscription with no session
//  while a detaching client is between leaving its session and closing its connection, and the
//  server crashes (GitLab issue 13249). iTerm2 must subscribe that way only once the server sends
//  JSON layouts, which only 3.8 and later do, well after the fix.
//

#import <XCTest/XCTest.h>

#import "TmuxController.h"
#import "TmuxControllerRegistry.h"
#import "TmuxGatewayTestFakes.h"

@interface TmuxGateway (AllPanesSubscriptionGatingTesting)
- (void)enableWrites;
@end

@interface TmuxController (AllPanesSubscriptionGatingTesting)
- (void)enableNewLayouts;
@end

// ModernTests cannot import iTerm2SharedARC-Swift.h.
@interface iTermTmuxWorkgroupAttacher : NSObject
- (instancetype)initWithController:(TmuxController *)controller;
- (void)start;
@end

@interface TmuxAllPanesSubscriptionGatingTests : XCTestCase
@end

@implementation TmuxAllPanesSubscriptionGatingTests {
    TmuxFakeGatewayDelegate *_delegate;
    TmuxRecordingGateway *_gateway;
    TmuxController *_controller;
}

- (void)setUp {
    [super setUp];
    _delegate = [[TmuxFakeGatewayDelegate alloc] init];
    _gateway = [[TmuxRecordingGateway alloc] initWithDelegate:_delegate dcsID:@"dcs"];
    [_gateway enableWrites];
    // 3.3 supports subscriptions but crashes on an every-window one at detach.
    _gateway.minimumServerVersion = [NSDecimalNumber decimalNumberWithString:@"3.3"];
    _controller = [[TmuxController alloc] initWithGateway:_gateway
                                               clientName:@"all-panes-gating-test"
                                                  profile:@{}
                                             profileModel:nil];
}

- (void)tearDown {
    [[TmuxControllerRegistry sharedInstance] setController:nil forClient:_controller.clientName];
    _controller = nil;
    [super tearDown];
}

- (NSString *)written {
    return [_delegate.writtenStrings componentsJoinedByString:@""];
}

- (BOOL)wroteSubscriptionWithTarget:(NSString *)target {
    // refresh-client -B 'name:target:format'
    NSString *needle = [NSString stringWithFormat:@":%@:", target];
    for (NSString *command in _delegate.writtenStrings) {
        if ([command hasPrefix:@"refresh-client -B "] && [command containsString:needle]) {
            return YES;
        }
    }
    return NO;
}

- (void)testNoEveryWindowOrEveryPaneSubscriptionForAServerWithoutJSONLayouts {
    [_controller enableNewLayouts];
    // A v1 layout: the server ignored new-layouts.
    [_controller didLearnLayout:@"b25d,80x24,0,0,0" forWindow:0];

    XCTAssertFalse([self wroteSubscriptionWithTarget:@"@*"], @"%@", self.written);
    XCTAssertFalse([self wroteSubscriptionWithTarget:@"%*"], @"%@", self.written);
    XCTAssertFalse(_controller.supportsFloatingPanes);
}

- (void)testEveryWindowAndEveryPaneSubscriptionsOnceTheServerSendsJSONLayouts {
    _gateway.minimumServerVersion = [NSDecimalNumber decimalNumberWithString:@"3.8"];
    [_controller enableNewLayouts];
    XCTAssertFalse([self wroteSubscriptionWithTarget:@"@*"], @"%@", self.written);

    [_controller didLearnLayout:@"{\"width\":80,\"height\":24}" forWindow:0];

    XCTAssertTrue(_controller.supportsFloatingPanes);
    XCTAssertTrue([self wroteSubscriptionWithTarget:@"@*"], @"%@", self.written);
    XCTAssertTrue([self wroteSubscriptionWithTarget:@"%*"], @"%@", self.written);
}

- (void)testWorkgroupAttacherMakesNoEveryWindowOrEveryPaneSubscriptionBefore37 {
    iTermTmuxWorkgroupAttacher *attacher = [[iTermTmuxWorkgroupAttacher alloc] initWithController:_controller];
    [attacher start];

    XCTAssertFalse([self wroteSubscriptionWithTarget:@"@*"], @"%@", self.written);
    XCTAssertFalse([self wroteSubscriptionWithTarget:@"%*"], @"%@", self.written);
}

- (void)testWorkgroupAttacherFollowsEveryWindowAndEveryPaneOn37 {
    _gateway.minimumServerVersion = [NSDecimalNumber decimalNumberWithString:@"3.7"];
    iTermTmuxWorkgroupAttacher *attacher = [[iTermTmuxWorkgroupAttacher alloc] initWithController:_controller];
    [attacher start];

    XCTAssertTrue([self wroteSubscriptionWithTarget:@"@*"], @"%@", self.written);
    XCTAssertTrue([self wroteSubscriptionWithTarget:@"%*"], @"%@", self.written);
}

@end
