//
//  TmuxBatchedWindowSizeAdjustmentTests.m
//  ModernTests
//
//  Resizing a native window that holds N tmux windows as tabs makes tmux send N %layout-change
//  notifications. Each used to fit every tmux window to its tab right away, so one resize measured
//  N * N windows and froze the app (issue 13321). Now each asks for an adjustment soon, and the
//  tabs asked for before the main queue gets to it are adjusted together.
//

#import <XCTest/XCTest.h>
#import <Cocoa/Cocoa.h>

#import "PTYSession.h"
#import "PTYTab.h"
#import "SessionView.h"
#import "TmuxController.h"
#import "TmuxControllerRegistry.h"
#import "TmuxGateway.h"
#import "TmuxGatewayTestFakes.h"

@interface PTYTab (TmuxBatchedWindowSizeAdjustmentTests)
- (void)setTmuxWindow:(int)window;
@end

// Records adjustments instead of measuring windows, and finds tabs in a dictionary the test fills.
@interface TmuxAdjustmentRecordingController : TmuxController
@property(nonatomic, readonly) NSMutableArray<NSArray<PTYTab *> *> *adjustments;
@property(nonatomic, readonly) NSMutableDictionary<NSNumber *, PTYTab *> *tabsByWindow;
@end

@implementation TmuxAdjustmentRecordingController {
    NSMutableArray<NSArray<PTYTab *> *> *_adjustments;
    NSMutableDictionary<NSNumber *, PTYTab *> *_tabsByWindow;
}

- (NSMutableArray<NSArray<PTYTab *> *> *)adjustments {
    if (!_adjustments) {
        _adjustments = [NSMutableArray array];
    }
    return _adjustments;
}

- (NSMutableDictionary<NSNumber *, PTYTab *> *)tabsByWindow {
    if (!_tabsByWindow) {
        _tabsByWindow = [NSMutableDictionary dictionary];
    }
    return _tabsByWindow;
}

- (void)adjustWindowSizeIfNeededForTabs:(NSArray<PTYTab *> *)tabs {
    [self.adjustments addObject:tabs];
}

- (PTYTab *)window:(int)window {
    return self.tabsByWindow[@(window)];
}

@end

@interface TmuxBatchedWindowSizeAdjustmentTests : XCTestCase
@end

@implementation TmuxBatchedWindowSizeAdjustmentTests {
    TmuxFakeGatewayDelegate *_delegate;
    TmuxRecordingGateway *_gateway;
    TmuxAdjustmentRecordingController *_controller;
}

- (void)setUp {
    [super setUp];
    _delegate = [[TmuxFakeGatewayDelegate alloc] init];
    _gateway = [[TmuxRecordingGateway alloc] initWithDelegate:_delegate dcsID:@"dcs"];
    _controller = [[TmuxAdjustmentRecordingController alloc] initWithGateway:_gateway
                                                                  clientName:@"batched-adjustment-test"
                                                                     profile:@{}
                                                                profileModel:nil];
}

- (void)tearDown {
    [[TmuxControllerRegistry sharedInstance] setController:nil forClient:_controller.clientName];
    _controller = nil;
    [super tearDown];
}

// A tab for tmux window `window` that the controller knows about.
- (PTYTab *)liveTabForWindow:(int)window {
    PTYTab *tab = [self tabForWindow:window];
    _controller.tabsByWindow[@(window)] = tab;
    return tab;
}

- (PTYTab *)tabForWindow:(int)window {
    PTYSession *session = [[PTYSession alloc] initSynthetic:NO];
    session.view = [[SessionView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    PTYTab *tab = [[PTYTab alloc] initWithSession:session parentWindow:nil];
    [tab setTmuxWindow:window];
    return tab;
}

// Blocks already on the main queue, including the adjustment, run before this returns.
- (void)drainMainQueue {
    XCTestExpectation *drained = [self expectationWithDescription:@"main queue drained"];
    dispatch_async(dispatch_get_main_queue(), ^{
        [drained fulfill];
    });
    [self waitForExpectations:@[ drained ] timeout:10];
}

- (void)testNothingIsAdjustedUntilTheMainQueueGetsToIt {
    [_controller adjustWindowSizeIfNeededSoonForTab:[self liveTabForWindow:1]];
    XCTAssertEqual(_controller.adjustments.count, 0u);
    [self drainMainQueue];
    XCTAssertEqual(_controller.adjustments.count, 1u);
}

- (void)testABurstOfLayoutChangesAdjustsOnceWithEachTabOnceInOrder {
    PTYTab *a = [self liveTabForWindow:1];
    PTYTab *b = [self liveTabForWindow:2];
    PTYTab *c = [self liveTabForWindow:3];
    [_controller adjustWindowSizeIfNeededSoonForTab:a];
    [_controller adjustWindowSizeIfNeededSoonForTab:b];
    [_controller adjustWindowSizeIfNeededSoonForTab:a];
    [_controller adjustWindowSizeIfNeededSoonForTab:c];
    [self drainMainQueue];
    XCTAssertEqual(_controller.adjustments.count, 1u);
    NSArray<PTYTab *> *expected = @[ a, b, c ];
    XCTAssertEqualObjects(_controller.adjustments.firstObject, expected);
}

- (void)testALaterLayoutChangeMakesAnotherAdjustment {
    PTYTab *a = [self liveTabForWindow:1];
    [_controller adjustWindowSizeIfNeededSoonForTab:a];
    [self drainMainQueue];
    [_controller adjustWindowSizeIfNeededSoonForTab:a];
    [self drainMainQueue];
    XCTAssertEqual(_controller.adjustments.count, 2u);
    XCTAssertEqualObjects(_controller.adjustments[1], @[ a ]);
}

// A tab that closed, or whose window was hidden or now has another tab, is left out.
- (void)testTabsTheControllerNoLongerHasAreLeftOut {
    PTYTab *live = [self liveTabForWindow:1];
    PTYTab *closed = [self tabForWindow:2];
    PTYTab *replaced = [self tabForWindow:3];
    [self liveTabForWindow:3];
    [_controller adjustWindowSizeIfNeededSoonForTab:closed];
    [_controller adjustWindowSizeIfNeededSoonForTab:live];
    [_controller adjustWindowSizeIfNeededSoonForTab:replaced];
    [self drainMainQueue];
    XCTAssertEqual(_controller.adjustments.count, 1u);
    XCTAssertEqualObjects(_controller.adjustments.firstObject, @[ live ]);
}

- (void)testNothingIsAdjustedWhenNoTabIsLeft {
    [_controller adjustWindowSizeIfNeededSoonForTab:[self tabForWindow:1]];
    [self drainMainQueue];
    XCTAssertEqual(_controller.adjustments.count, 0u);
}

// The layout of a zoomed window that tmux unzoomed may be about to be zoomed again, so the window
// must not be fitted to it. Its earlier request is withdrawn.
- (void)testACancelledTabIsLeftOut {
    PTYTab *a = [self liveTabForWindow:1];
    PTYTab *b = [self liveTabForWindow:2];
    [_controller adjustWindowSizeIfNeededSoonForTab:a];
    [_controller adjustWindowSizeIfNeededSoonForTab:b];
    [_controller cancelWindowSizeAdjustmentForTab:a];
    [self drainMainQueue];
    XCTAssertEqual(_controller.adjustments.count, 1u);
    XCTAssertEqualObjects(_controller.adjustments.firstObject, @[ b ]);
}

- (void)testNothingIsAdjustedAfterDetaching {
    [_controller adjustWindowSizeIfNeededSoonForTab:[self liveTabForWindow:1]];
    [_controller detach];
    [self drainMainQueue];
    XCTAssertEqual(_controller.adjustments.count, 0u);
}

@end
