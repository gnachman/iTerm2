//
//  TmuxZoomedFloatTests.m
//  ModernTests
//
//  tmux can zoom a floating pane, and a float can be active over a zoomed tiled pane. The layouts
//  below were captured from tmux next-3.9 (with tmux PR 5668, zoomed and floating panes) for a
//  control client that opted in with `refresh-client -f new-layouts`: two tiled panes %0 and %1 and
//  a float %2, and in some, a float %3 made with new-pane -A to stay in front.
//

#import <XCTest/XCTest.h>
#import <Cocoa/Cocoa.h>

#import "PTYSession.h"
#import "PTYSplitView.h"
#import "PTYTab.h"
#import "SessionView.h"
#import "TaskNotifier.h"
#import "TmuxController.h"
#import "TmuxControllerRegistry.h"
#import "TmuxGateway.h"
#import "TmuxGatewayTestFakes.h"
#import "TmuxLayoutParser.h"

// Nothing zoomed.
static NSString *const kUnzoomed = @"{\"V\":2,\"L\":{\"t\":\"h\",\"w\":120,\"h\":40,\"x\":0,\"y\":0,\"c\":[{\"t\":\"p\",\"w\":60,\"h\":40,\"x\":0,\"y\":0,\"l\":0,\"i\":0,\"I\":\"%0\"},{\"t\":\"p\",\"w\":59,\"h\":40,\"x\":61,\"y\":0,\"l\":1,\"i\":1,\"I\":\"%1\"},{\"t\":\"p\",\"w\":28,\"h\":8,\"x\":11,\"y\":6,\"a\":true,\"i\":2,\"z\":0,\"I\":\"%2\"}]}}";

// resize-pane -Z -t %2: the float fills the window.
static NSString *const kFloatZoomed = @"{\"V\":2,\"L\":{\"t\":\"h\",\"w\":120,\"h\":40,\"x\":0,\"y\":0,\"c\":[{\"t\":\"p\",\"w\":60,\"h\":40,\"x\":0,\"y\":0,\"l\":0,\"i\":0,\"I\":\"%0\"},{\"t\":\"p\",\"w\":59,\"h\":40,\"x\":61,\"y\":0,\"l\":1,\"i\":1,\"I\":\"%1\"},{\"t\":\"p\",\"w\":28,\"h\":8,\"x\":11,\"y\":6,\"a\":true,\"i\":2,\"z\":0,\"Z\":0,\"o\":0,\"I\":\"%2\"}]}}";
static NSString *const kFloatZoomedVisible = @"{\"V\":2,\"L\":{\"t\":\"p\",\"w\":120,\"h\":40,\"x\":0,\"y\":0,\"a\":true,\"i\":2,\"Z\":0,\"o\":0,\"I\":\"%2\"}}";

// resize-pane -Z -t %0, then select-pane -t %2: the float is active over the zoomed tiled pane.
static NSString *const kFloatOverZoomedTile = @"{\"V\":2,\"L\":{\"t\":\"h\",\"w\":120,\"h\":40,\"x\":0,\"y\":0,\"c\":[{\"t\":\"p\",\"w\":60,\"h\":40,\"x\":0,\"y\":0,\"l\":0,\"i\":0,\"Z\":1,\"o\":1,\"I\":\"%0\"},{\"t\":\"p\",\"w\":59,\"h\":40,\"x\":61,\"y\":0,\"l\":1,\"i\":1,\"I\":\"%1\"},{\"t\":\"p\",\"w\":28,\"h\":8,\"x\":11,\"y\":6,\"a\":true,\"i\":2,\"z\":0,\"I\":\"%2\"}]}}";
static NSString *const kFloatOverZoomedTileVisible = @"{\"V\":2,\"L\":{\"t\":\"v\",\"w\":120,\"h\":40,\"x\":0,\"y\":0,\"c\":[{\"t\":\"p\",\"w\":120,\"h\":40,\"x\":0,\"y\":0,\"l\":0,\"i\":0,\"Z\":1,\"o\":1,\"I\":\"%0\"},{\"t\":\"p\",\"w\":28,\"h\":8,\"x\":11,\"y\":6,\"a\":true,\"i\":2,\"z\":0,\"I\":\"%2\"}]}}";

// The same window with a fourth pane, %3, a float made with new-pane -A to stay in front.
static NSString *const kOnTopUnzoomed = @"{\"V\":2,\"L\":{\"t\":\"h\",\"w\":120,\"h\":40,\"x\":0,\"y\":0,\"c\":[{\"t\":\"p\",\"w\":60,\"h\":40,\"x\":0,\"y\":0,\"a\":true,\"i\":0,\"I\":\"%0\"},{\"t\":\"p\",\"w\":28,\"h\":8,\"x\":41,\"y\":9,\"i\":3,\"z\":0,\"I\":\"%3\"},{\"t\":\"p\",\"w\":28,\"h\":8,\"x\":11,\"y\":6,\"i\":2,\"z\":1,\"I\":\"%2\"},{\"t\":\"p\",\"w\":59,\"h\":40,\"x\":61,\"y\":0,\"l\":0,\"i\":1,\"I\":\"%1\"}]}}";

// resize-pane -Z -t %2, then select-pane -t %3: %3 is active in front of the zoomed float.
static NSString *const kOnTopOverZoomedFloat = @"{\"V\":2,\"L\":{\"t\":\"h\",\"w\":120,\"h\":40,\"x\":0,\"y\":0,\"c\":[{\"t\":\"p\",\"w\":60,\"h\":40,\"x\":0,\"y\":0,\"l\":1,\"i\":0,\"I\":\"%0\"},{\"t\":\"p\",\"w\":28,\"h\":8,\"x\":41,\"y\":9,\"a\":true,\"i\":3,\"z\":0,\"I\":\"%3\"},{\"t\":\"p\",\"w\":28,\"h\":8,\"x\":11,\"y\":6,\"l\":0,\"i\":2,\"z\":1,\"Z\":1,\"o\":0,\"I\":\"%2\"},{\"t\":\"p\",\"w\":59,\"h\":40,\"x\":61,\"y\":0,\"l\":2,\"i\":1,\"I\":\"%1\"}]}}";
static NSString *const kOnTopOverZoomedFloatVisible = @"{\"V\":2,\"L\":{\"t\":\"v\",\"w\":120,\"h\":40,\"x\":0,\"y\":0,\"c\":[{\"t\":\"p\",\"w\":120,\"h\":40,\"x\":0,\"y\":0,\"l\":0,\"i\":2,\"Z\":1,\"o\":0,\"I\":\"%2\"},{\"t\":\"p\",\"w\":28,\"h\":8,\"x\":41,\"y\":9,\"a\":true,\"i\":3,\"z\":0,\"I\":\"%3\"}]}}";

@interface PTYTab (TmuxZoomedFloatTesting)
- (void)setTmuxWindow:(int)window;
@end

// Records which panes the tab asks tmux to toggle zoom on, without a tmux controller.
@interface TmuxZoomRecordingSession : PTYSession
@property(nonatomic, strong) NSMutableArray<NSNumber *> *zoomLog;
@end

@implementation TmuxZoomRecordingSession
- (void)toggleTmuxZoom {
    [self.zoomLog addObject:@(self.tmuxPane)];
}
@end

@interface TmuxZoomedFloatTests : XCTestCase
@end

@implementation TmuxZoomedFloatTests {
    NSMutableArray<PTYSession *> *_tmuxSessions;
    TmuxFakeGatewayDelegate *_gatewayDelegate;
    TmuxRecordingGateway *_gateway;
    TmuxController *_controller;
    // The panes the tab toggled zoom on, in order.
    NSMutableArray<NSNumber *> *_zoomLog;
}

- (void)setUp {
    [super setUp];
    _tmuxSessions = [NSMutableArray array];
    _zoomLog = [NSMutableArray array];
}

- (void)tearDown {
    // -setTmuxPane: registers the session's task with the shared notifier.
    for (PTYSession *session in _tmuxSessions) {
        id<iTermTask> task = (id<iTermTask>)session.shell;
        if (task) {
            [[TaskNotifier sharedInstance] deregisterTask:task];
        }
    }
    _tmuxSessions = nil;
    if (_controller) {
        [[TmuxControllerRegistry sharedInstance] setController:nil forClient:_controller.clientName];
        _controller = nil;
    }
    [super tearDown];
}

- (NSMutableDictionary *)parseTreeForLayout:(NSString *)layout {
    NSMutableDictionary *tree = [[TmuxLayoutParser sharedInstance] parsedLayoutFromString:layout];
    XCTAssertNotNil(tree);
    return tree;
}

// A tmux tab showing kUnzoomed: tiled %0 and %1, and %2 floating.
- (PTYTab *)tabWithPanes:(NSArray<PTYSession *> **)panesOut {
    return [self tabWithPaneCount:3 layout:kUnzoomed panes:panesOut];
}

// A tmux tab showing `layout`, with tiled %0 and %1, and floats for the rest of the `count` panes.
- (PTYTab *)tabWithPaneCount:(int)count layout:(NSString *)layout panes:(NSArray<PTYSession *> **)panesOut {
    PTYSplitView *root = [[PTYSplitView alloc] initWithFrame:NSMakeRect(0, 0, 602, 300)];
    root.vertical = YES;
    NSMapTable<SessionView *, PTYSession *> *map = [NSMapTable strongToStrongObjectsMapTable];
    NSMutableArray<PTYSession *> *panes = [NSMutableArray array];
    for (int i = 0; i < count; i++) {
        TmuxZoomRecordingSession *session = [[TmuxZoomRecordingSession alloc] initSynthetic:NO];
        session.zoomLog = _zoomLog;
        session.view = [[SessionView alloc] initWithFrame:NSMakeRect(0, 0, 200, 300)];
        [session setTmuxPane:i];
        [_tmuxSessions addObject:session];
        [root addSubview:session.view];
        [map setObject:session forKey:session.view];
        [panes addObject:session];
    }
    PTYTab *tab = [[PTYTab alloc] initWithRoot:root sessions:map];
    _gatewayDelegate = [[TmuxFakeGatewayDelegate alloc] init];
    _gateway = [[TmuxRecordingGateway alloc] initWithDelegate:_gatewayDelegate dcsID:@"dcs"];
    _controller = [[TmuxController alloc] initWithGateway:_gateway
                                               clientName:@"zoomed-float-test"
                                                  profile:@{}
                                             profileModel:nil];
    // A tmux tab gets its controller when it is opened from a tmux layout.
    [tab setValue:_controller forKey:@"tmuxController_"];
    [tab setTmuxWindow:1];
    for (PTYSession *session in panes) {
        session.delegate = tab;
    }
    [tab setActiveSession:panes[0]];
    // tmux makes the rest floats, and the tab adopts their sessions.
    [tab setTmuxLayout:[self parseTreeForLayout:layout]
         visibleLayout:[self parseTreeForLayout:layout]
        tmuxController:_controller
                zoomed:@NO];
    XCTAssertEqualObjects([NSSet setWithArray:tab.floatingSessions],
                          [NSSet setWithArray:[panes subarrayWithRange:NSMakeRange(2, count - 2)]]);
    *panesOut = panes;
    return tab;
}

- (BOOL)isHiddenByTmux:(PTYSession *)session inTab:(PTYTab *)tab {
    // ModernTests can't import the Swift header, so read the float's state by key.
    NSObject *pane = (NSObject *)[tab floatingPaneForSession:session];
    XCTAssertNotNil(pane);
    return [[pane valueForKey:@"isHiddenByTmux"] boolValue];
}


- (BOOL)isBorderless:(PTYSession *)session inTab:(PTYTab *)tab {
    NSObject *pane = (NSObject *)[tab floatingPaneForSession:session];
    XCTAssertNotNil(pane);
    return [[pane valueForKey:@"isBorderless"] boolValue];
}

#pragma mark - A zoomed float

// The float is shown, filling the tab. It used to be hidden while a tiled pane was maximized, so
// typing went to a pane that couldn't be seen.
- (void)testZoomedFloatIsShownWithoutMaximizingATiledPane {
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithPanes:&panes];
    [tab setTmuxLayout:[self parseTreeForLayout:kFloatZoomed]
         visibleLayout:[self parseTreeForLayout:kFloatZoomedVisible]
        tmuxController:_controller
                zoomed:@YES];
    XCTAssertFalse(tab.hasMaximizedPane, @"tmux zoomed a float, not a tiled pane");
    // Its size can't be checked here: placing a float needs the tab to be in a window.
    XCTAssertFalse([self isHiddenByTmux:panes[2] inTab:tab]);
    // It has a title bar where the tiled panes have theirs, and none if they don't.
    XCTAssertEqual([self isBorderless:panes[2] inTab:tab], ![panes[0].view showTitle]);
    // Maximize Pane toggles between its zoomed and unzoomed sizes, so it shows as maximized.
    XCTAssertTrue([panes[2] textViewIsMaximized]);
}

// Right after attaching to a window whose float is zoomed, the tab has a tiled pane active. The
// float covers it, so the float becomes active, as tmux has it.
- (void)testAZoomedFloatBecomesActive {
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithPanes:&panes];
    XCTAssertEqual(tab.activeSession, panes[0]);
    [tab setTmuxLayout:[self parseTreeForLayout:kFloatZoomed]
         visibleLayout:[self parseTreeForLayout:kFloatZoomedVisible]
        tmuxController:_controller
                zoomed:@YES];
    XCTAssertEqual(tab.activeSession, panes[2]);
}

// Right after attaching, when tmux has the float in front of the zoomed float active, that float
// becomes active, not the zoomed one.
- (void)testTmuxsActiveFloatInFrontOfAZoomedFloatBecomesActive {
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithPaneCount:4 layout:kOnTopUnzoomed panes:&panes];
    XCTAssertEqual(tab.activeSession, panes[0]);
    [tab setTmuxLayout:[self parseTreeForLayout:kOnTopOverZoomedFloat]
         visibleLayout:[self parseTreeForLayout:kOnTopOverZoomedFloatVisible]
        tmuxController:_controller
                zoomed:@YES];
    XCTAssertEqual(tab.activeSession, panes[3]);
}

// A float tmux keeps in front of the zoomed float stays active.
- (void)testAFloatInFrontOfAZoomedFloatStaysActive {
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithPaneCount:4 layout:kOnTopUnzoomed panes:&panes];
    [tab setActiveSession:panes[3]];
    [tab setTmuxLayout:[self parseTreeForLayout:kOnTopOverZoomedFloat]
         visibleLayout:[self parseTreeForLayout:kOnTopOverZoomedFloatVisible]
        tmuxController:_controller
                zoomed:@YES];
    XCTAssertEqual(tab.activeSession, panes[3]);
    XCTAssertFalse([self isHiddenByTmux:panes[3] inTab:tab]);
}

// Toggling maximization in the float in front of the zoomed float unzooms the zoomed float, as it
// does for a zoomed tiled pane. Zooming this float too would cover the window with it.
- (void)testTogglingMaximizationFromAFloatInFrontOfAZoomedFloatUnzoomsIt {
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithPaneCount:4 layout:kOnTopUnzoomed panes:&panes];
    [tab setActiveSession:panes[3]];
    [tab setTmuxLayout:[self parseTreeForLayout:kOnTopOverZoomedFloat]
         visibleLayout:[self parseTreeForLayout:kOnTopOverZoomedFloatVisible]
        tmuxController:_controller
                zoomed:@YES];
    [_zoomLog removeAllObjects];
    [tab toggleMaximizeSession:panes[3]];
    XCTAssertEqualObjects(_zoomLog, @[ @2 ]);
}

- (void)testUnzoomingTheFloatPutsItBack {
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithPanes:&panes];
    [tab setTmuxLayout:[self parseTreeForLayout:kFloatZoomed]
         visibleLayout:[self parseTreeForLayout:kFloatZoomedVisible]
        tmuxController:_controller
                zoomed:@YES];
    [tab setTmuxLayout:[self parseTreeForLayout:kUnzoomed]
         visibleLayout:[self parseTreeForLayout:kUnzoomed]
        tmuxController:_controller
                zoomed:@NO];
    XCTAssertFalse(tab.hasMaximizedPane);
    XCTAssertFalse([self isHiddenByTmux:panes[2] inTab:tab]);
    XCTAssertFalse([self isBorderless:panes[2] inTab:tab]);
    XCTAssertFalse([panes[2] textViewIsMaximized]);
}

#pragma mark - A float active over a zoomed tiled pane

- (PTYTab *)tabWithFloatOverZoomedTile:(NSArray<PTYSession *> **)panesOut {
    PTYTab *tab = [self tabWithPanes:panesOut];
    [tab setTmuxLayout:[self parseTreeForLayout:kFloatOverZoomedTile]
         visibleLayout:[self parseTreeForLayout:kFloatOverZoomedTileVisible]
        tmuxController:_controller
                zoomed:@YES];
    XCTAssertTrue(tab.hasMaximizedPane);
    XCTAssertFalse([self isHiddenByTmux:(*panesOut)[2] inTab:tab], @"the float shows over the zoom");
    [tab setActiveSession:(*panesOut)[2]];
    [_zoomLog removeAllObjects];
    return tab;
}

// Toggling maximization with the float active unzooms the zoomed pane. It used to zoom the float
// over it.
- (void)testTogglingMaximizationFromAFloatUnzoomsTheZoomedPane {
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithFloatOverZoomedTile:&panes];
    [tab toggleMaximizeSession:panes[2]];
    XCTAssertEqualObjects(_zoomLog, @[ @0 ]);
}

// Moving to a tiled pane moves the zoom from the zoomed pane, not from the active float.
- (void)testMovingFromAFloatToATiledPaneMovesTheZoom {
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithFloatOverZoomedTile:&panes];
    [tab setActiveSessionPreservingMaximization:panes[1]];
    XCTAssertEqualObjects(_zoomLog, (@[ @0, @1 ]));
}

// A float shows over the zoomed pane, so moving to one leaves the zoom alone.
- (void)testMovingToAFloatLeavesTheZoomAlone {
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithFloatOverZoomedTile:&panes];
    [tab setActiveSession:panes[0]];
    [_zoomLog removeAllObjects];
    [tab setActiveSessionPreservingMaximization:panes[2]];
    XCTAssertEqualObjects(_zoomLog, @[]);
}

// Moving from the float back to the zoomed pane leaves the zoom as it is, rather than unzooming
// and zooming it again.
- (void)testMovingFromAFloatToTheZoomedPaneLeavesTheZoomAlone {
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithFloatOverZoomedTile:&panes];
    [tab setActiveSessionPreservingMaximization:panes[0]];
    XCTAssertEqualObjects(_zoomLog, @[]);
    XCTAssertEqual(tab.activeSession, panes[0]);
}

// Next Pane and Previous Pane pick the pane, then move the zoom from the zoomed pane to it.
- (void)testNextPaneFromAFloatMovesTheZoomFromTheZoomedPane {
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithFloatOverZoomedTile:&panes];
    [tab unmaximizeTemporarilyAndActivate:^PTYSession *{
        return panes[1];
    }];
    XCTAssertEqualObjects(_zoomLog, (@[ @0, @1 ]));
    XCTAssertEqual(tab.activeSession, panes[1]);
}

- (void)testNextPaneFromAFloatToTheZoomedPaneLeavesTheZoomAlone {
    NSArray<PTYSession *> *panes = nil;
    PTYTab *tab = [self tabWithFloatOverZoomedTile:&panes];
    [tab unmaximizeTemporarilyAndActivate:^PTYSession *{
        return panes[0];
    }];
    XCTAssertEqualObjects(_zoomLog, @[]);
}

@end
