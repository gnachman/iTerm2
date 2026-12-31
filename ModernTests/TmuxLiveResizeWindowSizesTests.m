//
//  TmuxLiveResizeWindowSizesTests.m
//  ModernTests
//
//  With variable window sizes, resizing a native window tells tmux the new size of every tmux
//  window shown in it as a tab. tmux resizes each and sends a layout for each, and iTerm2 lays out
//  each tab. A drag resizes the window many times, so with many tabs it froze the app (issue
//  13321). During a drag only the selected tab is on screen, so only its size is sent; the others
//  keep their size in tmux, which keeps their contents correct for anything that reads them, and
//  get the new size when the drag ends.
//

#import <XCTest/XCTest.h>
#import <Cocoa/Cocoa.h>

#import "PseudoTerminal.h"
#import "PTYSession.h"
#import "PTYTab.h"
#import "SessionView.h"
#import "TmuxController.h"
#import "TmuxControllerRegistry.h"
#import "TmuxGatewayTestFakes.h"

@interface TmuxGateway (TmuxLiveResizeWindowSizesTests)
- (void)enableWrites;
@end

@interface PseudoTerminal (TmuxLiveResizeWindowSizesTests)
- (BOOL)tabShouldSizeWindow:(PTYTab *)tab;
@end

@interface TmuxController (TmuxLiveResizeWindowSizesTests)
- (void)retainWindow:(int)window withTab:(PTYTab *)tab;
- (void)releaseWindow:(int)window;
- (BOOL)tabsShouldSizeWindow:(NSWindowController<iTermWindowController> *)term;
@end

// A tmux tab whose controller, window id, native window, and wanted size are fixed by the test.
@interface TmuxLiveResizeSpyTab : PTYTab
@property (nonatomic, strong) TmuxController *spyController;
@property (nonatomic) int spyWindow;
@property (nonatomic) NSSize spySize;
@property (nonatomic, weak) NSWindowController<iTermWindowController> *spyParentWindow;
@end

@implementation TmuxLiveResizeSpyTab

- (BOOL)isTmuxTab {
    return self.spyController != nil;
}

- (BOOL)tmuxTab {
    return self.spyController != nil;
}

- (TmuxController *)tmuxController {
    return self.spyController;
}

- (int)tmuxWindow {
    return self.spyWindow;
}

- (NSSize)tmuxSize {
    return self.spySize;
}

- (NSWindowController<iTermWindowController> *)realParentWindow {
    return self.spyParentWindow;
}

@end

// A window whose tabs, current tab, and live-resize state are fixed by the test. It never loads
// its nib.
@interface TmuxLiveResizeSpyTerminal : PseudoTerminal
@property (nonatomic, copy) NSArray<PTYTab *> *spyTabs;
@property (nonatomic, weak) PTYTab *spyCurrentTab;
@property (nonatomic) BOOL spyLiveResizing;
@end

@implementation TmuxLiveResizeSpyTerminal

- (NSArray<PTYTab *> *)tabs {
    return self.spyTabs;
}

- (PTYTab *)currentTab {
    return self.spyCurrentTab;
}

- (BOOL)liveResizing {
    return self.spyLiveResizing;
}

- (BOOL)closing {
    return NO;
}

- (NSWindow *)window {
    return nil;
}

@end

@interface TmuxLiveResizeWindowSizesTests : XCTestCase
@end

@implementation TmuxLiveResizeWindowSizesTests {
    TmuxFakeGatewayDelegate *_delegate;
    TmuxRecordingGateway *_gateway;
    TmuxController *_controller;
    TmuxLiveResizeSpyTerminal *_terminal;
    NSMutableArray<PTYTab *> *_tabs;
    NSMutableArray<NSNumber *> *_retainedWindows;
}

- (void)setUp {
    [super setUp];
    _delegate = [[TmuxFakeGatewayDelegate alloc] init];
    _gateway = [[TmuxRecordingGateway alloc] initWithDelegate:_delegate dcsID:@"dcs"];
    [_gateway enableWrites];
    _gateway.minimumServerVersion = [NSDecimalNumber decimalNumberWithString:@"3.4"];
    _controller = [[TmuxController alloc] initWithGateway:_gateway
                                               clientName:@"live-resize-window-sizes-test"
                                                  profile:@{}
                                             profileModel:nil];
    // Normally set when the version is detected.
    [_controller setValue:@YES forKey:@"variableWindowSize"];
    // Doesn't load a window.
    _terminal = [[TmuxLiveResizeSpyTerminal alloc] initWithWindowNibName:@"PseudoTerminal"];
    _tabs = [NSMutableArray array];
    _retainedWindows = [NSMutableArray array];
}

- (void)tearDown {
    for (NSNumber *window in _retainedWindows) {
        [_controller releaseWindow:window.intValue];
    }
    [[TmuxControllerRegistry sharedInstance] setController:nil forClient:_controller.clientName];
    _controller = nil;
    _terminal = nil;
    _tabs = nil;
    [super tearDown];
}

- (TmuxLiveResizeSpyTab *)addTabForWindow:(int)window size:(NSSize)size {
    PTYSession *session = [[PTYSession alloc] initSynthetic:NO];
    session.view = [[SessionView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    TmuxLiveResizeSpyTab *tab = [[TmuxLiveResizeSpyTab alloc] initWithSession:session parentWindow:nil];
    tab.spyController = _controller;
    tab.spyWindow = window;
    tab.spySize = size;
    tab.spyParentWindow = _terminal;
    [_controller retainWindow:window withTab:tab];
    [_retainedWindows addObject:@(window)];
    [_tabs addObject:tab];
    _terminal.spyTabs = _tabs;
    return tab;
}

- (NSString *)written {
    return [_delegate.writtenStrings componentsJoinedByString:@""];
}

- (void)clearWritten {
    [_delegate.writtenStrings removeAllObjects];
}

#pragma mark - A window resize

- (void)testOutsideALiveResizeEveryTabsSizeIsSent {
    [self addTabForWindow:1 size:NSMakeSize(100, 40)];
    TmuxLiveResizeSpyTab *current = [self addTabForWindow:2 size:NSMakeSize(100, 40)];
    [self addTabForWindow:3 size:NSMakeSize(100, 40)];
    _terminal.spyCurrentTab = current;

    [_controller windowDidResize:_terminal];

    NSString *written = [self written];
    XCTAssertTrue([written containsString:@"@1:100x40"], @"%@", written);
    XCTAssertTrue([written containsString:@"@2:100x40"], @"%@", written);
    XCTAssertTrue([written containsString:@"@3:100x40"], @"%@", written);
}

- (void)testDuringALiveResizeOnlyTheSelectedTabsSizeIsSent {
    [self addTabForWindow:1 size:NSMakeSize(100, 40)];
    TmuxLiveResizeSpyTab *current = [self addTabForWindow:2 size:NSMakeSize(100, 40)];
    [self addTabForWindow:3 size:NSMakeSize(100, 40)];
    _terminal.spyCurrentTab = current;
    _terminal.spyLiveResizing = YES;

    [_controller windowDidResize:_terminal];

    NSString *written = [self written];
    XCTAssertTrue([written containsString:@"@2:100x40"], @"%@", written);
    XCTAssertFalse([written containsString:@"@1:"], @"%@", written);
    XCTAssertFalse([written containsString:@"@3:"], @"%@", written);
}

// However the selection changes during a drag (a script, the selected tab closing), the window
// tells tmux about its size again, and the newly selected tab gets its size.
- (void)testASelectionChangeDuringALiveResizeSendsTheNewSelectedTabsSize {
    TmuxLiveResizeSpyTab *first = [self addTabForWindow:1 size:NSMakeSize(100, 40)];
    TmuxLiveResizeSpyTab *second = [self addTabForWindow:2 size:NSMakeSize(100, 40)];
    _terminal.spyCurrentTab = first;
    _terminal.spyLiveResizing = YES;
    [_controller windowDidResize:_terminal];
    [self clearWritten];

    _terminal.spyCurrentTab = second;
    [_controller windowDidResize:_terminal];

    NSString *written = [self written];
    XCTAssertTrue([written containsString:@"@2:100x40"], @"%@", written);
    XCTAssertFalse([written containsString:@"@1:"], @"%@", written);
}

- (void)testWhenTheLiveResizeEndsEveryTabsSizeIsSent {
    [self addTabForWindow:1 size:NSMakeSize(100, 40)];
    TmuxLiveResizeSpyTab *current = [self addTabForWindow:2 size:NSMakeSize(100, 40)];
    _terminal.spyCurrentTab = current;
    _terminal.spyLiveResizing = YES;
    [_controller windowDidResize:_terminal];
    [self clearWritten];

    _terminal.spyLiveResizing = NO;
    [_controller windowDidResize:_terminal];

    // The selected tab's size was already sent, and a size tmux already has isn't sent again.
    NSString *written = [self written];
    XCTAssertTrue([written containsString:@"@1:100x40"], @"%@", written);
    XCTAssertFalse([written containsString:@"@2:"], @"%@", written);
}

#pragma mark - Fitting windows to their tabs after a layout change

// Fitting windows after a layout change sends every window's size. During a drag it must not send
// the hidden tabs' sizes either, or they would be resized anyway.
- (void)testFittingDuringALiveResizeLeavesOutHiddenTabsOfThatWindow {
    [self addTabForWindow:1 size:NSMakeSize(100, 40)];
    TmuxLiveResizeSpyTab *current = [self addTabForWindow:2 size:NSMakeSize(100, 40)];
    _terminal.spyCurrentTab = current;
    _terminal.spyLiveResizing = YES;

    [_controller fitLayoutToWindows];

    NSString *written = [self written];
    XCTAssertTrue([written containsString:@"@2:100x40"], @"%@", written);
    XCTAssertFalse([written containsString:@"@1:"], @"%@", written);
}

- (void)testFittingOutsideALiveResizeSendsEveryTab {
    [self addTabForWindow:1 size:NSMakeSize(100, 40)];
    TmuxLiveResizeSpyTab *current = [self addTabForWindow:2 size:NSMakeSize(100, 40)];
    _terminal.spyCurrentTab = current;

    [_controller fitLayoutToWindows];

    NSString *written = [self written];
    XCTAssertTrue([written containsString:@"@1:100x40"], @"%@", written);
    XCTAssertTrue([written containsString:@"@2:100x40"], @"%@", written);
}

#pragma mark - Fitting the window to its tabs

// Opening or closing a tab fits the window to its largest tab. During a drag, tmux tabs take their
// size from the window, and their layouts are stale: hidden ones wait for the drag to end, and a
// newly selected one is waiting for tmux to answer. Fitting the window to them threw the drag away
// (the window jumped back to its size before the drag).
- (void)testDuringALiveResizeTmuxTabsDoNotSizeTheWindow {
    TmuxLiveResizeSpyTab *hidden = [self addTabForWindow:1 size:NSMakeSize(100, 40)];
    TmuxLiveResizeSpyTab *current = [self addTabForWindow:2 size:NSMakeSize(100, 40)];
    _terminal.spyCurrentTab = current;
    _terminal.spyLiveResizing = YES;

    XCTAssertFalse([_terminal tabShouldSizeWindow:hidden]);
    XCTAssertFalse([_terminal tabShouldSizeWindow:current]);
}

- (void)testOutsideALiveResizeTmuxTabsSizeTheWindow {
    TmuxLiveResizeSpyTab *tab = [self addTabForWindow:1 size:NSMakeSize(100, 40)];
    _terminal.spyCurrentTab = tab;

    XCTAssertTrue([_terminal tabShouldSizeWindow:tab]);
}

// Without variable window sizes every tmux window has the client's size, which follows the window
// as before, so nothing is stale.
- (void)testDuringALiveResizeTmuxTabsWithoutVariableSizesStillSizeTheWindow {
    [_controller setValue:@NO forKey:@"variableWindowSize"];
    TmuxLiveResizeSpyTab *tab = [self addTabForWindow:1 size:NSMakeSize(100, 40)];
    _terminal.spyCurrentTab = tab;
    _terminal.spyLiveResizing = YES;

    XCTAssertTrue([_terminal tabShouldSizeWindow:tab]);
}

// A tmux window opened during a drag takes the window's size instead of fitting the window to its
// own (+[PTYTab openTabWithTmuxLayout:...] asks this first).
- (void)testDuringALiveResizeANewTmuxTabDoesNotSizeTheWindow {
    _terminal.spyLiveResizing = YES;
    XCTAssertFalse([_controller tabsShouldSizeWindow:_terminal]);
    _terminal.spyLiveResizing = NO;
    XCTAssertTrue([_controller tabsShouldSizeWindow:_terminal]);
}

- (void)testDuringALiveResizeRegularTabsStillSizeTheWindow {
    TmuxLiveResizeSpyTab *regular = [self addTabForWindow:1 size:NSMakeSize(100, 40)];
    regular.spyController = nil;
    _terminal.spyCurrentTab = regular;
    _terminal.spyLiveResizing = YES;

    XCTAssertTrue([_terminal tabShouldSizeWindow:regular]);
}

@end
