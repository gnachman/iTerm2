//
//  TmuxDeferredHiddenTabLayoutTests.m
//  ModernTests
//
//  Resizing a native window that shows many tmux windows as tabs changes the layout of every one
//  of them, and laying out a hidden tab costs as much as laying out the selected one, so a resize
//  of a window with 28 tmux tabs froze the app for about 0.6 s per step. A hidden tab's layout is
//  now kept until the tab is selected, unless the layout adds or removes panes.
//

#import <XCTest/XCTest.h>
#import <Cocoa/Cocoa.h>

#import "PseudoTerminal.h"
#import "PTYSession.h"
#import "PTYTab.h"
#import "SessionView.h"
#import "TmuxController.h"

@interface TmuxController (TmuxDeferredHiddenTabLayoutTests)
- (void)applyDeferredLayout:(NSDictionary *)deferred forWindow:(int)windowId;
@end

#pragma mark - Fakes

@interface DeferredLayoutSpyController : TmuxController
@property (nonatomic, readonly) NSMutableArray<NSString *> *appliedLayouts;
@end

@implementation DeferredLayoutSpyController

- (instancetype)initWithClientName:(NSString *)clientName {
    self = [super initWithGateway:nil clientName:clientName profile:@{} profileModel:nil];
    if (self) {
        _appliedLayouts = [NSMutableArray array];
    }
    return self;
}

- (void)applyDeferredLayout:(NSDictionary *)deferred forWindow:(int)windowId {
    [self.appliedLayouts addObject:[NSString stringWithFormat:@"@%d %@", windowId, deferred[@"layout"]]];
}

@end

@interface DeferredLayoutSpySession : PTYSession
@property (nonatomic) int spyPane;
@end

@implementation DeferredLayoutSpySession

- (int)tmuxPane {
    return self.spyPane;
}

@end

// A tmux tab whose controller, window id, panes, parent window and selection are fixed by the test.
@interface DeferredLayoutSpyTab : PTYTab
@property (nonatomic, strong) TmuxController *spyController;
@property (nonatomic) int spyWindow;
@property (nonatomic, copy) NSArray<PTYSession *> *spySessions;
@property (nonatomic) BOOL spyForeground;
@property (nonatomic, strong) NSWindowController<iTermWindowController> *spyParentWindow;
@end

@implementation DeferredLayoutSpyTab

- (BOOL)isTmuxTab {
    return self.spyController != nil;
}

- (TmuxController *)tmuxController {
    return self.spyController;
}

- (int)tmuxWindow {
    return self.spyWindow;
}

- (NSArray<PTYSession *> *)sessions {
    return self.spySessions;
}

- (BOOL)isForegroundTab {
    return self.spyForeground;
}

- (NSWindowController<iTermWindowController> *)realParentWindow {
    return self.spyParentWindow;
}

@end

#pragma mark - Tests

@interface TmuxDeferredHiddenTabLayoutTests : XCTestCase
@end

@implementation TmuxDeferredHiddenTabLayoutTests {
    DeferredLayoutSpyController *_controller;
    PseudoTerminal *_terminal;
}

- (void)setUp {
    [super setUp];
    _controller = [[DeferredLayoutSpyController alloc] initWithClientName:@"deferred-layout-test"];
    _terminal = [[PseudoTerminal alloc] initWithWindowNibName:@"PseudoTerminal"];
}

// One window with two panes side by side, %3 and %4: 80x24 split into 40x24 and 39x24.
- (NSString *)twoPaneLayoutWithWidth:(int)width {
    const int left = width / 2;
    const int right = width - left - 1;
    return [NSString stringWithFormat:@"abcd,%dx24,0,0{%dx24,0,0,3,%dx24,%d,0,4}", width, left, right, left + 1];
}

- (DeferredLayoutSpyTab *)tabWithPanes:(NSArray<NSNumber *> *)panes foreground:(BOOL)foreground {
    PTYSession *first = [[PTYSession alloc] initSynthetic:NO];
    first.view = [[SessionView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    DeferredLayoutSpyTab *tab = [[DeferredLayoutSpyTab alloc] initWithSession:first parentWindow:nil];
    tab.spyController = _controller;
    tab.spyWindow = 7;
    tab.spyForeground = foreground;
    tab.spyParentWindow = _terminal;
    NSMutableArray<PTYSession *> *sessions = [NSMutableArray array];
    for (NSNumber *pane in panes) {
        DeferredLayoutSpySession *session = [[DeferredLayoutSpySession alloc] initSynthetic:YES];
        session.spyPane = pane.intValue;
        [sessions addObject:session];
    }
    tab.spySessions = sessions;
    return tab;
}

- (BOOL)defer:(NSString *)layout inTab:(PTYTab *)tab {
    return [_controller deferLayoutIfTabIsHidden:tab
                                          window:tab.tmuxWindow
                                          layout:layout
                                   visibleLayout:nil
                                          zoomed:nil
                                            only:YES];
}

// A hidden tab keeps the layout and applies it once, when it is selected.
- (void)testHiddenTabDefersUntilSelected {
    DeferredLayoutSpyTab *tab = [self tabWithPanes:@[ @3, @4 ] foreground:NO];
    NSString *layout = [self twoPaneLayoutWithWidth:100];
    XCTAssertTrue([self defer:layout inTab:tab]);
    XCTAssertEqualObjects(_controller.appliedLayouts, @[]);

    [_controller applyDeferredLayoutForTab:tab];
    XCTAssertEqualObjects(_controller.appliedLayouts, @[ [@"@7 " stringByAppendingString:layout] ]);

    [_controller applyDeferredLayoutForTab:tab];
    XCTAssertEqual(_controller.appliedLayouts.count, 1u, @"A deferred layout is applied only once");
}

// Only the newest layout of a hidden tab is applied.
- (void)testNewestDeferredLayoutWins {
    DeferredLayoutSpyTab *tab = [self tabWithPanes:@[ @3, @4 ] foreground:NO];
    XCTAssertTrue([self defer:[self twoPaneLayoutWithWidth:100] inTab:tab]);
    XCTAssertTrue([self defer:[self twoPaneLayoutWithWidth:120] inTab:tab]);
    [_controller applyDeferredLayoutForTab:tab];
    XCTAssertEqualObjects(_controller.appliedLayouts,
                          @[ [@"@7 " stringByAppendingString:[self twoPaneLayoutWithWidth:120]] ]);
}

// The selected tab is laid out at once.
- (void)testForegroundTabIsNotDeferred {
    DeferredLayoutSpyTab *tab = [self tabWithPanes:@[ @3, @4 ] foreground:YES];
    XCTAssertFalse([self defer:[self twoPaneLayoutWithWidth:100] inTab:tab]);
}

// A layout that adds a pane creates a session, so it is applied at once even in a hidden tab.
- (void)testLayoutThatChangesPanesIsNotDeferred {
    DeferredLayoutSpyTab *tab = [self tabWithPanes:@[ @3 ] foreground:NO];
    XCTAssertFalse([self defer:[self twoPaneLayoutWithWidth:100] inTab:tab]);
}

// A tab with no native window yet (being opened) is laid out at once.
- (void)testTabWithoutWindowIsNotDeferred {
    DeferredLayoutSpyTab *tab = [self tabWithPanes:@[ @3, @4 ] foreground:NO];
    tab.spyParentWindow = nil;
    XCTAssertFalse([self defer:[self twoPaneLayoutWithWidth:100] inTab:tab]);
}

// A layout applied directly (the tab was selected meanwhile) supersedes the deferred one.
- (void)testDiscardForgetsTheDeferredLayout {
    DeferredLayoutSpyTab *tab = [self tabWithPanes:@[ @3, @4 ] foreground:NO];
    XCTAssertTrue([self defer:[self twoPaneLayoutWithWidth:100] inTab:tab]);
    [_controller discardDeferredLayoutForWindow:tab.tmuxWindow];
    [_controller applyDeferredLayoutForTab:tab];
    XCTAssertEqualObjects(_controller.appliedLayouts, @[]);
}

@end
