#import <XCTest/XCTest.h>
#import <objc/runtime.h>

#import "PTYSession.h"
#import "PTYTab.h"
#import "SessionView.h"
#import "VT100ScreenConfiguration.h"

@interface PTYSession (ScreenFrameTests)
- (NSRect)screenWindowFrame;
- (NSRect)screenWindowScreenFrame;
- (NSSize)screenCellSize;
- (NSRect)windowFrame;
- (VT100GridSize)theoreticalGridSize;
@end

@interface ScreenFrameTestSession : PTYSession
@property(nonatomic) NSRect testWindowFrame;
@property(nonatomic) NSRect testScreenFrame;
@property(nonatomic) BOOL useParentScreen;
@property(nonatomic) NSUInteger windowFrameReads;
@property(nonatomic) NSUInteger screenFrameReads;
@end

@implementation ScreenFrameTestSession
- (NSRect)screenWindowFrame {
    self.windowFrameReads++;
    return self.testWindowFrame;
}

- (NSRect)screenWindowScreenFrame {
    self.screenFrameReads++;
    return self.useParentScreen ? [super screenWindowScreenFrame] : self.testScreenFrame;
}

- (NSSize)screenCellSize {
    return NSMakeSize(8, 16);
}
@end

@interface ScreenFrameTestTab : PTYTab
@property(nonatomic) BOOL floating;
@property(nonatomic) NSSize floatingMaximum;
@end

@implementation ScreenFrameTestTab
- (BOOL)sessionIsFloating:(PTYSession *)session {
    return self.floating;
}

- (NSSize)sessionMaximumFloatingGridSize:(PTYSession *)session {
    return self.floatingMaximum;
}
@end

@interface ScreenFrameTestDisplay : NSObject
@property(nonatomic) NSRect visibleFrame;
@end

@implementation ScreenFrameTestDisplay
@end

@interface PTYSessionScreenFrameTests : XCTestCase
@end

@implementation PTYSessionScreenFrameTests {
    ScreenFrameTestSession *_session;
    ScreenFrameTestTab *_tab;
}

- (void)setUp {
    [super setUp];
    _session = [[ScreenFrameTestSession alloc] initSynthetic:YES];
    _session.view = [[SessionView alloc] initWithFrame:NSMakeRect(0, 0, 241, 113)];
    _tab = [[ScreenFrameTestTab alloc] initWithSession:_session parentWindow:nil];
    _session.testWindowFrame = NSMakeRect(-93, 123, 597, 385);
    _session.testScreenFrame = NSMakeRect(-200, 40, 1280, 720);
}

- (void)tearDown {
    _session = nil;
    _tab = nil;
    [super tearDown];
}

- (VT100MutableScreenConfiguration *)readConfiguration {
    _session.windowFrameReads = 0;
    _session.screenFrameReads = 0;
    return [_session screenConfiguration];
}

- (void)assertOneReadOfEachFrame {
    XCTAssertEqual(_session.windowFrameReads, 1U, @"parent window frame reads");
    XCTAssertEqual(_session.screenFrameReads, 1U, @"parent visible screen frame reads");
}

- (void)testLegacyGeometrySelectorsReadEachFrameOnce {
    _session.windowFrameReads = 0;
    _session.screenFrameReads = 0;
    XCTAssertTrue(NSEqualRects([_session windowFrame], NSMakeRect(107, 252, 597, 385)));
    [self assertOneReadOfEachFrame];

    _session.windowFrameReads = 0;
    _session.screenFrameReads = 0;
    const VT100GridSize grid = [_session theoreticalGridSize];
    XCTAssertEqual(grid.width, _session.columns + 85);
    XCTAssertEqual(grid.height, _session.rows + 20);
    [self assertOneReadOfEachFrame];
}

- (void)testOrdinarySessionReusesFramesWithinEachUpdate {
    VT100MutableScreenConfiguration *config = [self readConfiguration];
    XCTAssertTrue(NSEqualRects(config.globalWindowFrame, NSMakeRect(-93, 123, 597, 385)));
    XCTAssertTrue(NSEqualRects(config.windowFrame, NSMakeRect(107, 252, 597, 385)));
    XCTAssertEqual(config.theoreticalGridSize.width, _session.columns + 85);
    XCTAssertEqual(config.theoreticalGridSize.height, _session.rows + 20);
    [self assertOneReadOfEachFrame];

    _session.testWindowFrame = NSMakeRect(-91, 117, 600, 400);
    _session.testScreenFrame = NSMakeRect(-218, 32, 1300, 720);
    config = [self readConfiguration];
    XCTAssertTrue(NSEqualRects(config.globalWindowFrame, NSMakeRect(-91, 117, 600, 400)));
    XCTAssertTrue(NSEqualRects(config.windowFrame, NSMakeRect(127, 235, 600, 400)));
    XCTAssertEqual(config.theoreticalGridSize.width, _session.columns + 87);
    XCTAssertEqual(config.theoreticalGridSize.height, _session.rows + 20);
    [self assertOneReadOfEachFrame];
}

- (void)testFloatingSessionReportsPaneSizeAndTabGrid {
    _tab.floating = YES;
    _tab.floatingMaximum = NSMakeSize(132, 47);
    VT100MutableScreenConfiguration *config = [self readConfiguration];
    XCTAssertTrue(NSEqualRects(config.globalWindowFrame, NSMakeRect(-93, 123, 597, 385)));
    XCTAssertTrue(NSEqualRects(config.windowFrame, NSMakeRect(107, 252, 241, 113)));
    XCTAssertEqual(config.theoreticalGridSize.width, 132);
    XCTAssertEqual(config.theoreticalGridSize.height, 47);
    [self assertOneReadOfEachFrame];
}

- (void)testFloatingSessionKeepsRoundedGridWhenTabGridIsUnavailable {
    _tab.floating = YES;
    VT100MutableScreenConfiguration *config = [self readConfiguration];
    XCTAssertTrue(NSEqualRects(config.windowFrame, NSMakeRect(107, 252, 241, 113)));
    XCTAssertEqual(config.theoreticalGridSize.width, _session.columns + 85);
    XCTAssertEqual(config.theoreticalGridSize.height, _session.rows + 21);
    [self assertOneReadOfEachFrame];
}

- (void)testSessionWithoutParentScreenUsesZeroVisibleFrame {
    _session.useParentScreen = YES;
    XCTAssertNil(_tab.parentWindow);
    VT100MutableScreenConfiguration *config = [self readConfiguration];
    XCTAssertTrue(NSEqualRects(config.globalWindowFrame, NSMakeRect(-93, 123, 597, 385)));
    XCTAssertTrue(NSEqualRects(config.windowFrame, NSMakeRect(-93, -508, 597, 385)));
    XCTAssertEqual(config.theoreticalGridSize.width, (int)(_session.columns - 597.0 / 8));
    XCTAssertEqual(config.theoreticalGridSize.height, (int)(_session.rows - 385.0 / 16));
    [self assertOneReadOfEachFrame];
}

- (void)testUpdateRefreshesVisibleFramesOfAllDisplays {
    ScreenFrameTestDisplay *primary = [[ScreenFrameTestDisplay alloc] init];
    primary.visibleFrame = NSMakeRect(0, 40, 1366, 700);
    ScreenFrameTestDisplay *left = [[ScreenFrameTestDisplay alloc] init];
    left.visibleFrame = NSMakeRect(-1920, 0, 1920, 1080);
    ScreenFrameTestDisplay *right = [[ScreenFrameTestDisplay alloc] init];
    right.visibleFrame = NSMakeRect(1366, 25, 800, 575);
    __block NSArray<ScreenFrameTestDisplay *> *screens = @[ primary, left ];

    const SEL selector = @selector(screens);
    Method method = class_getClassMethod(NSScreen.class, selector);
    IMP original = method_getImplementation(method);
    NSThread *testThread = NSThread.currentThread;
    IMP substitute = imp_implementationWithBlock(^NSArray *(Class screenClass) {
        if (NSThread.currentThread == testThread) {
            return screens;
        }
        return ((NSArray *(*)(Class, SEL))original)(screenClass, selector);
    });
    method_setImplementation(method, substitute);
    @try {
        VT100MutableScreenConfiguration *config = [self readConfiguration];
        XCTAssertEqualObjects(config.screenFrames, (@[
            [NSValue valueWithRect:NSMakeRect(0, 40, 1366, 700)],
            [NSValue valueWithRect:NSMakeRect(-1920, 0, 1920, 1080)],
        ]));

        primary.visibleFrame = NSMakeRect(0, 52, 1366, 688);
        screens = @[ right, left, primary ];
        config.isDirty = NO;
        config = [self readConfiguration];
        XCTAssertEqualObjects(config.screenFrames, (@[
            [NSValue valueWithRect:NSMakeRect(1366, 25, 800, 575)],
            [NSValue valueWithRect:NSMakeRect(-1920, 0, 1920, 1080)],
            [NSValue valueWithRect:NSMakeRect(0, 52, 1366, 688)],
        ]));
        XCTAssertTrue(config.isDirty);
    } @finally {
        method_setImplementation(method, original);
        imp_removeBlock(substitute);
    }
}
@end
