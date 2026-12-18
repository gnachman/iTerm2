//
//  StatusBarRPCHTMLComponentClickTests.m
//  ModernTests
//
//  A script can register a status bar component whose text is HTML. Clicking
//  it must do what clicking a plain-text script component does: run the
//  script's click handler or, when the last evaluation failed, show the
//  error with the component's window as the warning's window.
//
//  The component here is made by the same factory the app uses, from a
//  registration request whose function name cannot be parsed, so its first
//  evaluation fails at once and a click takes the error branch, which can be
//  observed without a running script. Synthetic mouse events sent through a
//  window do not drive gesture recognizers in a test, so a click is made by
//  sending the action of each click recognizer in the component's container.
//
//  The tests are in Objective-C because the protocol buffer classes and the
//  script component classes are not visible to Swift.
//

#import <XCTest/XCTest.h>

#import "Api.pbobjc.h"
#import "iTermObject.h"
#import "iTermStatusBarContainerView.h"
#import "iTermStatusBarRPCProvidedTextComponent.h"
#import "iTermVariableScope.h"
#import "iTermVariables.h"
#import "iTermWarning.h"

static NSString *const StatusBarRPCHTMLComponentClickTestsIdentifier = @"com.iterm2.tests.html-status-bar-click";

@interface StatusBarRPCHTMLComponentClickTests : XCTestCase<iTermObject, iTermWarningHandler>
@end

@implementation StatusBarRPCHTMLComponentClickTests {
    iTermVariableScope *_scope;
    id<iTermStatusBarComponent> _component;
    iTermStatusBarContainerView *_container;
    NSWindow *_window;
    NSMutableArray<NSAlert *> *_shownAlerts;
}

- (void)setUp {
    [super setUp];
    _shownAlerts = [NSMutableArray array];
    _scope = [[iTermVariableScope alloc] init];
    [_scope addVariables:[[iTermVariables alloc] initWithContext:iTermVariablesSuggestionContextNone
                                                           owner:self]
            toScopeNamed:nil];

    ITMRPCRegistrationRequest *request = [[ITMRPCRegistrationRequest alloc] init];
    // A name that is not an identifier makes the invocation fail to parse, so
    // the component's evaluation fails synchronously and it keeps the error.
    request.name = @"1";
    request.role = ITMRPCRegistrationRequest_Role_StatusBarComponent;
    request.statusBarComponentAttributes.format = ITMRPCRegistrationRequest_StatusBarComponentAttributes_Format_Html;
    request.statusBarComponentAttributes.uniqueIdentifier = StatusBarRPCHTMLComponentClickTestsIdentifier;
    request.statusBarComponentAttributes.shortDescription = @"HTML click test";

    iTermStatusBarRPCComponentFactory *factory = [[iTermStatusBarRPCComponentFactory alloc] initWithRegistrationRequest:request];
    _component = [factory newComponentWithKnobs:@{}
                                 layoutAlgorithm:iTermStatusBarLayoutAlgorithmSettingStable
                                           scope:_scope];
    _container = [[iTermStatusBarContainerView alloc] initWithComponent:_component];
    _container.frame = NSMakeRect(0, 0, 200, iTermGetStatusBarHeight());
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-10000, -10000, 200, 40)
                                          styleMask:NSWindowStyleMaskBorderless
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.releasedWhenClosed = NO;
    [_window.contentView addSubview:_container];
}

- (void)tearDown {
    [iTermWarning setWarningHandler:nil];
    [iTermWarning setSessionGuidResolver:nil];
    [iTermWarning cancelHeadlessModals];
    [iTermWarning setRunsHeadlessModals:NO];
    [_window close];
    _window = nil;
    _container = nil;
    _component = nil;
    _scope = nil;
    [super tearDown];
}

#pragma mark - iTermObject

- (iTermBuiltInFunctions *)objectMethodRegistry {
    return nil;
}

- (iTermVariableScope *)objectScope {
    return nil;
}

#pragma mark - iTermWarningHandler

- (NSModalResponse)warningWouldShowAlert:(NSAlert *)alert identifier:(NSString *)identifier {
    [_shownAlerts addObject:alert];
    return NSAlertFirstButtonReturn;
}

#pragma mark - Helpers

- (NSArray<NSClickGestureRecognizer *> *)clickRecognizersInView:(NSView *)view {
    NSMutableArray<NSClickGestureRecognizer *> *result = [NSMutableArray array];
    for (NSGestureRecognizer *recognizer in view.gestureRecognizers) {
        if ([recognizer isKindOfClass:[NSClickGestureRecognizer class]]) {
            [result addObject:(NSClickGestureRecognizer *)recognizer];
        }
    }
    for (NSView *subview in view.subviews) {
        [result addObjectsFromArray:[self clickRecognizersInView:subview]];
    }
    return result;
}

// Sends the action of every click recognizer in the container, as a
// recognized click would. Returns the number of recognizers found.
- (NSUInteger)click {
    NSArray<NSClickGestureRecognizer *> *recognizers = [self clickRecognizersInView:_container];
    for (NSClickGestureRecognizer *recognizer in recognizers) {
        [NSApp sendAction:recognizer.action to:recognizer.target from:recognizer];
    }
    return recognizers.count;
}

#pragma mark - Tests

// A click on the HTML component reaches its click handler, which shows the
// error kept from the failed evaluation. Showing the error asks for the
// component's view again to find its window, so a second click checks that
// doing so does not add another recognizer, which would show the error twice.
- (void)testClickShowsTheErrorOfTheFailedEvaluation {
    [iTermWarning setWarningHandler:self];
    XCTAssertEqual([self click], 1u, @"A click on the HTML component must be recognized exactly once");
    XCTAssertEqual(_shownAlerts.count, 1u);
    XCTAssertEqual([self click], 1u, @"A second click must also be recognized exactly once");
    XCTAssertEqual(_shownAlerts.count, 2u);
    NSAlert *alert = _shownAlerts.firstObject;
    XCTAssertEqualObjects(alert.messageText, @"Status Bar Script Error");
    XCTAssertTrue([alert.informativeText containsString:StatusBarRPCHTMLComponentClickTestsIdentifier],
                  @"%@", alert.informativeText);
}

// The error is attached to the window that holds the component. The HTML
// component has no text field, so the window is taken from the view it shows.
//
// A headless warning does everything a real one does except put the alert
// on screen, and a warning that has a window asks the session resolver which
// sessions that window holds, which is how the test learns the window. The
// headless warning blocks in a nested run loop until it is cancelled, so a
// run loop block cancels it once it is showing.
- (void)testErrorWarningIsAttachedToTheComponentsWindow {
    [iTermWarning setRunsHeadlessModals:YES];
    __block NSWindow *warnedWindow = nil;
    __block NSUInteger resolverCalls = 0;
    [iTermWarning setSessionGuidResolver:^NSArray<NSString *> *(NSWindow *window) {
        resolverCalls += 1;
        warnedWindow = window;
        return @[];
    }];
    __block BOOL armed = YES;
    __block void (^cancelWhenShowing)(void) = nil;
    void (^cancelWhenShowingImpl)(void) = ^{
        if (!armed) {
            return;
        }
        if ([iTermWarning showingWarning]) {
            [iTermWarning cancelHeadlessModals];
            return;
        }
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, cancelWhenShowing);
        CFRunLoopWakeUp(CFRunLoopGetMain());
    };
    cancelWhenShowing = cancelWhenShowingImpl;
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, cancelWhenShowing);
    CFRunLoopWakeUp(CFRunLoopGetMain());

    const NSUInteger recognizers = [self click];
    armed = NO;
    cancelWhenShowing = nil;

    XCTAssertEqual(recognizers, 1u, @"A click on the HTML component must be recognized exactly once");
    XCTAssertEqual(resolverCalls, 1u, @"The warning must have a window");
    XCTAssertEqual(warnedWindow, _window);
}

@end
